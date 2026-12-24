import test from 'node:test';
import assert from 'node:assert/strict';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { createPostgresRepositories } from '../src/repositories/postgresRepositories.js';
import { makeFamily } from './helpers/family.js';

function makeFakeVerifier() {
  return async (token) => {
    if (token === 'parent-token') {
      return { uid: 'parent_uid', email: 'parent@family.vn', name: 'Mẹ Lan' };
    }
    if (token === 'child-token') {
      return { uid: 'child_uid', email: 'child@family.vn', name: 'Bé Minh' };
    }
    if (token === 'eve-token') {
      return { uid: 'eve_uid', email: 'eve@outside.vn', name: 'Eve Stranger' };
    }
    throw new Error('INVALID_TOKEN');
  };
}

test('GET /api/locations/me/access-logs matches before /:uid and returns owner-only logs', async () => {
  const repos = createMemoryRepositories();
  const family = await makeFamily(repos, 'parent_uid', ['child_uid']);
  await repos.users.upsertProfile('parent_uid', { email: 'parent@family.vn', displayName: 'Mẹ Lan' });
  await repos.users.upsertProfile('child_uid', { email: 'child@family.vn', displayName: 'Bé Minh' });

  const app = createApp({
    repos,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });

  // Child shares location
  await request(app)
    .put('/api/locations/me')
    .set('Authorization', 'Bearer child-token')
    .send({
      familyId: family.id,
      isSharing: true,
      encryptedPos: 'E2EE_CHILD_POS_1',
    });

  // Self view by child on GET /api/locations/child_uid must NOT log
  const selfLoc = await request(app)
    .get('/api/locations/child_uid')
    .set('Authorization', 'Bearer child-token');
  assert.equal(selfLoc.status, 200);

  // Child calls /me/access-logs -> 200 { logs: [] } (proves route is NOT swallowed by /:uid)
  const emptyLogs = await request(app)
    .get('/api/locations/me/access-logs')
    .set('Authorization', 'Bearer child-token');
  assert.equal(emptyLogs.status, 200);
  assert.deepEqual(emptyLogs.body.logs, []);

  // Parent views child's location -> automatically logs 'map_view'
  const viewLoc = await request(app)
    .get('/api/locations/child_uid')
    .set('Authorization', 'Bearer parent-token');
  assert.equal(viewLoc.status, 200);

  const childLogs = await request(app)
    .get('/api/locations/me/access-logs')
    .set('Authorization', 'Bearer child-token');
  assert.equal(childLogs.status, 200);
  assert.equal(childLogs.body.logs.length, 1);
  assert.equal(childLogs.body.logs[0].viewerUid, 'parent_uid');
  assert.equal(childLogs.body.logs[0].viewerName, 'Mẹ Lan');
  assert.equal(childLogs.body.logs[0].viewerRole, 'parent');
  assert.equal(childLogs.body.logs[0].accessType, 'map_view');

  // Owner-only privacy: parent calling /me/access-logs sees 0 logs (parent's location wasn't viewed)
  const parentLogs = await request(app)
    .get('/api/locations/me/access-logs')
    .set('Authorization', 'Bearer parent-token');
  assert.equal(parentLogs.status, 200);
  assert.deepEqual(parentLogs.body.logs, []);
});

test('GET /api/sos-events/:sosId automatically logs sos_view for non-sender family member', async () => {
  const repos = createMemoryRepositories();
  await makeFamily(repos, 'parent_uid', ['child_uid']);
  await repos.users.upsertProfile('parent_uid', { email: 'parent@family.vn', displayName: 'Mẹ Lan' });
  await repos.users.upsertProfile('child_uid', { email: 'child@family.vn', displayName: 'Bé Minh' });

  const app = createApp({
    repos,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });

  await request(app)
    .post('/api/sos-events')
    .set('Authorization', 'Bearer child-token')
    .send({
      sosId: 'sos_log_1',
      encryptedEvent: 'E2EE_EVT',
      encryptedLocation: 'E2EE_LOC',
      nonce: 'nonce_log_1',
    });

  // Sender viewing own SOS does not log
  await request(app)
    .get('/api/sos-events/sos_log_1')
    .set('Authorization', 'Bearer child-token');

  let logs = await repos.locationAccessLogs.listForSubject('child_uid');
  assert.equal(logs.length, 0);

  // Parent views child's SOS -> logs 'sos_view'
  const sosViewRes = await request(app)
    .get('/api/sos-events/sos_log_1')
    .set('Authorization', 'Bearer parent-token');
  assert.equal(sosViewRes.status, 200);

  logs = await repos.locationAccessLogs.listForSubject('child_uid');
  assert.equal(logs.length, 1);
  assert.equal(logs[0].viewerUid, 'parent_uid');
  assert.equal(logs[0].accessType, 'sos_view');
});

test('POST /api/locations/:uid/access-log enforces self-view, family RBAC, and 60s dedupe window', async () => {
  const repos = createMemoryRepositories();
  await makeFamily(repos, 'parent_uid', ['child_uid']);
  await repos.users.upsertProfile('parent_uid', { email: 'parent@family.vn', displayName: 'Mẹ Lan' });
  await repos.users.upsertProfile('child_uid', { email: 'child@family.vn', displayName: 'Bé Minh' });

  const app = createApp({
    repos,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });

  // 1. Self-view rejected with 400 SELF_VIEW_NOT_LOGGED
  const selfRes = await request(app)
    .post('/api/locations/child_uid/access-log')
    .set('Authorization', 'Bearer child-token')
    .send({ accessType: 'map_view' });
  assert.equal(selfRes.status, 400);
  assert.equal(selfRes.body.error, 'SELF_VIEW_NOT_LOGGED');

  // 2. Non-family Eve gets 403
  const eveRes = await request(app)
    .post('/api/locations/child_uid/access-log')
    .set('Authorization', 'Bearer eve-token')
    .send({ accessType: 'map_view' });
  assert.equal(eveRes.status, 403);

  // 3. Invalid accessType gets 400
  const badTypeRes = await request(app)
    .post('/api/locations/child_uid/access-log')
    .set('Authorization', 'Bearer parent-token')
    .send({ accessType: 'hack_view' });
  assert.equal(badTypeRes.status, 400);

  // 4. First explicit map_view logs -> 201; duplicate within 60s is deduplicated
  const log1 = await request(app)
    .post('/api/locations/child_uid/access-log')
    .set('Authorization', 'Bearer parent-token')
    .send({ accessType: 'map_view' });
  assert.equal(log1.status, 201);
  assert.equal(log1.body.ok, true);

  const log2 = await request(app)
    .post('/api/locations/child_uid/access-log')
    .set('Authorization', 'Bearer parent-token')
    .send({ accessType: 'map_view' });
  assert.equal(log2.status, 201);
  assert.equal(log2.body.log.logId, log1.body.log.logId);

  // Different accessType ('journey_view') creates a new entry
  const log3 = await request(app)
    .post('/api/locations/child_uid/access-log')
    .set('Authorization', 'Bearer parent-token')
    .send({ accessType: 'journey_view' });
  assert.equal(log3.status, 201);
  assert.notEqual(log3.body.log.logId, log1.body.log.logId);

  // After 61s, same accessType creates a fresh log entry
  const tFuture = new Date(Date.now() + 61_000);
  const log4 = await repos.locationAccessLogs.recordAccess({
    viewerUid: 'parent_uid',
    subjectUid: 'child_uid',
    accessType: 'map_view',
    now: tFuture,
  });
  assert.notEqual(log4.logId, log1.body.log.logId);

  const allLogs = await request(app)
    .get('/api/locations/me/access-logs')
    .set('Authorization', 'Bearer child-token');
  assert.equal(allLogs.status, 200);
  assert.equal(allLogs.body.logs.length, 3);
});

test('postgresRepositories.locationAccessLogs executes parameterized SQL cleanly', async () => {
  const queries = [];
  const fakeDb = {
    async query(sql, params = []) {
      queries.push({ sql, params });
      if (/FROM family_members a/i.test(sql)) {
        return [{ family_id: 'fam_pg_1' }];
      }
      if (/WHERE l\.viewer_uid = \$1/i.test(sql)) {
        return [];
      }
      if (/WHERE l\.log_id = \$1/i.test(sql) || /WHERE l\.subject_uid = \$1/i.test(sql)) {
        return [{
          log_id: 'lalog_pg_1',
          family_id: 'fam_pg_1',
          viewer_uid: 'parent_uid',
          viewer_name: 'Mẹ Lan',
          viewer_photo_url: null,
          viewer_db_role: 'head',
          family_relation: 'me',
          relation_label: 'Mẹ',
          access_type: 'map_view',
          created_at: new Date(),
        }];
      }
      return [];
    },
    async withTransaction(fn) {
      return fn(this);
    },
  };

  const pgRepos = createPostgresRepositories(fakeDb);
  const recorded = await pgRepos.locationAccessLogs.recordAccess({
    familyId: 'fam_pg_1',
    viewerUid: 'parent_uid',
    subjectUid: 'child_uid',
    accessType: 'map_view',
  });
  assert.equal(recorded.logId, 'lalog_pg_1');
  assert.equal(recorded.viewerRole, 'parent');
  assert.equal(recorded.viewerRelation, 'Mẹ');

  const listed = await pgRepos.locationAccessLogs.listForSubject('child_uid', { limit: 25 });
  assert.equal(listed.length, 1);
  assert.ok(queries.some((q) => q.sql.includes('INSERT INTO location_access_logs')));
  assert.ok(queries.some((q) => q.sql.includes('WHERE l.subject_uid = $1')));
});
