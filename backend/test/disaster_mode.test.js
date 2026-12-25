import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { createPostgresRepositories } from '../src/repositories/postgresRepositories.js';
import { alertSeverityForDbType } from '../src/repositories/familyShared.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));

function makeFakeVerifier() {
  return async (token) => {
    if (token === 'parent-token') {
      return { uid: 'parent_uid', email: 'parent@family.vn', name: 'Bố Hùng' };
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

async function setupFamily(repos) {
  await repos.users.upsertProfile('parent_uid', { email: 'parent@family.vn', displayName: 'Bố Hùng' });
  await repos.users.upsertProfile('child_uid', { email: 'child@family.vn', displayName: 'Bé Minh' });
  await repos.users.saveFcmToken('parent_uid', 'fcm-parent');
  await repos.users.saveFcmToken('child_uid', 'fcm-child');

  const family = await repos.families.createFamily({
    id: 'fam_disaster_1',
    name: 'Gia đình Hùng',
    createdBy: 'parent_uid',
    relation: 'Bố',
  });
  await repos.families.addMember({
    familyId: family.id,
    uid: 'child_uid',
    role: 'child',
    relation: 'Con',
  });
  return family;
}

test('Schema, migration 002, and familyShared define disaster mode tables and alert types', () => {
  const schemaSql = fs.readFileSync(path.resolve(__dirname, '../sql/schema.sql'), 'utf8');
  const migrationSql = fs.readFileSync(
    path.resolve(__dirname, '../sql/migrations/002_safety_suite.sql'),
    'utf8',
  );

  for (const sql of [schemaSql, migrationSql]) {
    assert.match(sql, /CREATE TABLE IF NOT EXISTS family_disaster_sessions/i);
    assert.match(sql, /CREATE TABLE IF NOT EXISTS family_disaster_checkins/i);
    for (const type of [
      'disaster_activated',
      'disaster_safe',
      'disaster_need_help',
      'disaster_resolved',
    ]) {
      assert.ok(sql.includes(`'${type}'`), `Missing ${type}`);
    }
  }
  assert.equal(alertSeverityForDbType('disaster_activated'), 'HIGH');
  assert.equal(alertSeverityForDbType('disaster_safe'), 'INFO');
  assert.equal(alertSeverityForDbType('disaster_need_help'), 'CRITICAL');
  assert.equal(alertSeverityForDbType('disaster_resolved'), 'INFO');
});

test('Disaster mode enforces parent RBAC, Zero-Knowledge guard, safe/need_help check-ins, and alerts', async () => {
  const repos = createMemoryRepositories();
  const family = await setupFamily(repos);

  const realtimeEmits = [];
  const fcmCalls = [];
  const fakeRealtime = {
    emitToUsers(uids, event, payload) {
      realtimeEmits.push({ uids, event, payload });
    },
    emitToSoc() {},
  };
  const fakeFcm = {
    async sendFamilyAlertNotification(args) {
      fcmCalls.push(args);
    },
  };

  const app = createApp({
    repos,
    realtime: fakeRealtime,
    fcmService: fakeFcm,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });

  // 1. Non-member Eve gets 403
  const eveGet = await request(app)
    .get(`/api/families/${family.id}/disaster`)
    .set('Authorization', 'Bearer eve-token');
  assert.equal(eveGet.status, 403);

  // 2. Child cannot activate or resolve disaster mode (403)
  const childActivate = await request(app)
    .post(`/api/families/${family.id}/disaster/activate`)
    .set('Authorization', 'Bearer child-token')
    .send({ title: 'Bão số 5', disasterType: 'storm' });
  assert.equal(childActivate.status, 403);

  const childResolve = await request(app)
    .post(`/api/families/${family.id}/disaster/resolve`)
    .set('Authorization', 'Bearer child-token');
  assert.equal(childResolve.status, 403);

  // 3. Check-in before active session returns 409 NO_ACTIVE_DISASTER_SESSION
  const earlyCheckin = await request(app)
    .post(`/api/families/${family.id}/disaster/checkin`)
    .set('Authorization', 'Bearer child-token')
    .send({ status: 'safe' });
  assert.equal(earlyCheckin.status, 409);
  assert.equal(earlyCheckin.body.error, 'NO_ACTIVE_DISASTER_SESSION');

  // 4. Zero-Knowledge guard rejects plaintext coords / meetingPoint on activate
  for (const badBody of [
    { title: 'Bão', lat: 21.02, lng: 105.85 },
    { title: 'Bão', meetingPoint: { lat: 21.02, lng: 105.85 } },
    { title: 'Bão', encryptedMeetingPoint: '21.0285,105.8542' },
    { title: 'Bão', encryptedMeetingPoint: '{"latitude":21.02,"longitude":105.85}' },
  ]) {
    const res = await request(app)
      .post(`/api/families/${family.id}/disaster/activate`)
      .set('Authorization', 'Bearer parent-token')
      .send(badBody);
    assert.equal(res.status, 400);
    assert.equal(res.body.error, 'ZERO_KNOWLEDGE_VIOLATION');
  }

  // 5. Parent activates disaster mode -> 201 + disaster_activated alert + FCM to child
  const actRes = await request(app)
    .post(`/api/families/${family.id}/disaster/activate`)
    .set('Authorization', 'Bearer parent-token')
    .send({
      title: 'Bão lớn khu vực Hà Nội',
      disasterType: 'storm',
      meetingPointName: 'Trường Tiểu học Chu Văn An',
      encryptedMeetingPoint: 'E2EE_MEETING_POINT_CIPHER',
      recipientKeys: { child_uid: 'WRAPPED_MEETING_KEY' },
    });
  assert.equal(actRes.status, 201);
  assert.equal(actRes.body.ok, true);
  assert.equal(actRes.body.session.status, 'active');
  assert.equal(actRes.body.session.meetingPointName, 'Trường Tiểu học Chu Văn An');
  assert.equal(actRes.body.session.encryptedMeetingPoint, 'E2EE_MEETING_POINT_CIPHER');

  assert.ok(
    realtimeEmits.some(
      (e) => e.event === 'family:disaster' && e.payload.action === 'activated',
    ),
  );
  assert.equal(fcmCalls.at(-1).data.alertType, 'disaster_activated');
  assert.deepEqual(fcmCalls.at(-1).tokens, ['fcm-child']);

  // 6. Zero-Knowledge guard rejects plaintext coords on checkin
  const badCheckin = await request(app)
    .post(`/api/families/${family.id}/disaster/checkin`)
    .set('Authorization', 'Bearer child-token')
    .send({ status: 'safe', lat: 21.0, lng: 105.8 });
  assert.equal(badCheckin.status, 400);
  assert.equal(badCheckin.body.error, 'ZERO_KNOWLEDGE_VIOLATION');

  // 7. Child checks in 'need_help' -> CRITICAL alert + FCM to parent
  const helpRes = await request(app)
    .post(`/api/families/${family.id}/disaster/checkin`)
    .set('Authorization', 'Bearer child-token')
    .send({
      status: 'need_help',
      encryptedLocation: 'E2EE_CHILD_LOC_HELP',
      recipientKeys: { parent_uid: 'WRAPPED_CHILD_KEY' },
      note: 'Nước dâng cao ở tầng 1',
    });
  assert.equal(helpRes.status, 200);
  assert.equal(helpRes.body.ok, true);
  assert.equal(helpRes.body.checkin.status, 'need_help');
  assert.equal(helpRes.body.sessionId, actRes.body.session.sessionId);
  assert.equal(fcmCalls.at(-1).data.alertType, 'disaster_need_help');
  assert.deepEqual(fcmCalls.at(-1).tokens, ['fcm-parent']);

  // 8. Child updates checkin to 'safe' -> INFO alert
  const safeRes = await request(app)
    .post(`/api/families/${family.id}/disaster/checkin`)
    .set('Authorization', 'Bearer child-token')
    .send({
      status: 'safe',
      encryptedLocation: 'E2EE_CHILD_LOC_SAFE',
      note: 'Đã lên nhà bác an toàn',
    });
  assert.equal(safeRes.status, 200);
  assert.equal(safeRes.body.checkin.status, 'safe');
  assert.equal(fcmCalls.at(-1).data.alertType, 'disaster_safe');

  // 9. GET /disaster reflects activeSession + per-member check-in status (parent still unknown)
  const overviewRes = await request(app)
    .get(`/api/families/${family.id}/disaster`)
    .set('Authorization', 'Bearer parent-token');
  assert.equal(overviewRes.status, 200);
  assert.equal(overviewRes.body.activeSession.sessionId, actRes.body.session.sessionId);
  assert.equal(overviewRes.body.members.length, 2);
  const childMember = overviewRes.body.members.find((m) => m.uid === 'child_uid');
  const parentMember = overviewRes.body.members.find((m) => m.uid === 'parent_uid');
  assert.equal(childMember.status, 'safe');
  assert.equal(parentMember.status, 'unknown');

  // 10. Parent resolves disaster mode -> 200 + disaster_resolved alert
  const resolveRes = await request(app)
    .post(`/api/families/${family.id}/disaster/resolve`)
    .set('Authorization', 'Bearer parent-token');
  assert.equal(resolveRes.status, 200);
  assert.equal(resolveRes.body.session.status, 'resolved');
  assert.equal(fcmCalls.at(-1).data.alertType, 'disaster_resolved');

  const afterResolve = await request(app)
    .get(`/api/families/${family.id}/disaster`)
    .set('Authorization', 'Bearer child-token');
  assert.equal(afterResolve.status, 200);
  assert.equal(afterResolve.body.activeSession, null);
});

test('postgresRepositories.families disaster mode methods execute parameterized SQL cleanly', async () => {
  const queries = [];
  const fakeDb = {
    async query(sql, params = []) {
      queries.push({ sql, params });
      if (/INSERT INTO family_disaster_sessions/i.test(sql)) {
        return [{
          session_id: params[0],
          family_id: params[1],
          activated_by_uid: params[2],
          title: params[3],
          disaster_type: params[4],
          status: 'active',
          meeting_point_name: params[5],
          encrypted_meeting_point: params[6],
          recipient_keys_json: {},
          activated_at: new Date(),
          resolved_at: null,
          created_at: new Date(),
          updated_at: new Date(),
        }];
      }
      if (/INSERT INTO family_disaster_checkins/i.test(sql)) {
        return [{
          session_id: params[0],
          family_id: params[1],
          user_uid: params[2],
          status: params[3],
          encrypted_location: params[4],
          recipient_keys_json: {},
          note: params[6],
          updated_at: new Date(),
        }];
      }
      if (/UPDATE family_disaster_sessions/i.test(sql) && /RETURNING \*/i.test(sql)) {
        return [{
          session_id: 'dis_1',
          family_id: params[0],
          activated_by_uid: 'parent_uid',
          title: 'Bão',
          disaster_type: 'storm',
          status: 'resolved',
          meeting_point_name: null,
          encrypted_meeting_point: null,
          recipient_keys_json: {},
          activated_at: new Date(),
          resolved_at: new Date(),
          created_at: new Date(),
          updated_at: new Date(),
        }];
      }
      return [];
    },
    async withTransaction(fn) {
      return fn(this);
    },
  };

  const pgRepos = createPostgresRepositories(fakeDb);
  const session = await pgRepos.families.activateDisasterSession({
    sessionId: 'dis_1',
    familyId: 'fam_1',
    activatedByUid: 'parent_uid',
    title: 'Bão số 3',
    disasterType: 'storm',
  });
  assert.equal(session.sessionId, 'dis_1');
  assert.equal(session.status, 'active');

  const checkin = await pgRepos.families.upsertDisasterCheckin({
    sessionId: 'dis_1',
    familyId: 'fam_1',
    userUid: 'child_uid',
    status: 'safe',
    encryptedLocation: 'E2EE_LOC',
  });
  assert.equal(checkin.status, 'safe');

  await pgRepos.families.getDisasterOverview('fam_1');
  const resolved = await pgRepos.families.resolveDisasterSession('fam_1');
  assert.equal(resolved.status, 'resolved');

  assert.ok(queries.some((q) => q.sql.includes('INSERT INTO family_disaster_sessions')));
  assert.ok(queries.some((q) => q.sql.includes('INSERT INTO family_disaster_checkins')));
});
