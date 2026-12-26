import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { createPostgresRepositories } from '../src/repositories/postgresRepositories.js';
import { alertSeverityForDbType, computeDrillCadence } from '../src/repositories/familyShared.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));

function makeFakeVerifier() {
  return async (token) => {
    if (token === 'parent-token') {
      return { uid: 'parent_uid', email: 'parent@family.vn', name: 'Mẹ Lan' };
    }
    if (token === 'child1-token') {
      return { uid: 'child1_uid', email: 'child1@family.vn', name: 'Bé Minh' };
    }
    if (token === 'child2-token') {
      return { uid: 'child2_uid', email: 'child2@family.vn', name: 'Bé An' };
    }
    if (token === 'eve-token') {
      return { uid: 'eve_uid', email: 'eve@outside.vn', name: 'Eve Stranger' };
    }
    throw new Error('INVALID_TOKEN');
  };
}

async function setupThreeMemberFamily(repos) {
  await repos.users.upsertProfile('parent_uid', { email: 'parent@family.vn', displayName: 'Mẹ Lan' });
  await repos.users.upsertProfile('child1_uid', { email: 'child1@family.vn', displayName: 'Bé Minh' });
  await repos.users.upsertProfile('child2_uid', { email: 'child2@family.vn', displayName: 'Bé An' });
  await repos.users.saveFcmToken('parent_uid', 'fcm-parent');
  await repos.users.saveFcmToken('child1_uid', 'fcm-child1');
  await repos.users.saveFcmToken('child2_uid', 'fcm-child2');

  const family = await repos.families.createFamily({
    id: 'fam_drill_1',
    name: 'Nhà Lan',
    createdBy: 'parent_uid',
    relation: 'Mẹ',
  });
  await repos.families.addMember({ familyId: family.id, uid: 'child1_uid', role: 'child', relation: 'Con' });
  await repos.families.addMember({ familyId: family.id, uid: 'child2_uid', role: 'child', relation: 'Con' });
  return family;
}

test('Schema, migration 002, and familyShared define sos_drills, sos_drill_receipts, and sos_drill alert', () => {
  const schemaSql = fs.readFileSync(path.resolve(__dirname, '../sql/schema.sql'), 'utf8');
  const migrationSql = fs.readFileSync(
    path.resolve(__dirname, '../sql/migrations/002_safety_suite.sql'),
    'utf8',
  );

  for (const sql of [schemaSql, migrationSql]) {
    assert.match(sql, /CREATE TABLE IF NOT EXISTS sos_drills/i);
    assert.match(sql, /CREATE TABLE IF NOT EXISTS sos_drill_receipts/i);
    assert.ok(sql.includes("'sos_drill'"));
  }
  assert.equal(alertSeverityForDbType('sos_drill'), 'INFO');
});

test('Monthly SOS Drill isolates from sos_events/evidenceLedger, broadcasts [DIỄN TẬP AN TOÀN], and tracks delivered/participated/notReceivedMembers', async () => {
  const repos = createMemoryRepositories();
  const family = await setupThreeMemberFamily(repos);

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
    enableSosDrill: true,
  });

  // 1. Before any drill, cadence.isDue is true
  const preList = await request(app)
    .get(`/api/families/${family.id}/drills`)
    .set('Authorization', 'Bearer parent-token');
  assert.equal(preList.status, 200);
  assert.equal(preList.body.drills.length, 0);
  assert.equal(preList.body.cadence.isDue, true);
  assert.equal(preList.body.cadence.lastDrillAt, null);

  // 2. Child and non-member cannot initiate drill (403)
  const childInit = await request(app)
    .post(`/api/families/${family.id}/drills`)
    .set('Authorization', 'Bearer child1-token')
    .send({});
  assert.equal(childInit.status, 403);

  const eveInit = await request(app)
    .post(`/api/families/${family.id}/drills`)
    .set('Authorization', 'Bearer eve-token')
    .send({});
  assert.equal(eveInit.status, 403);

  // 3. Parent initiates drill -> 201, labeled [DIỄN TẬP AN TOÀN] & isDrill: true, 0 sos_events created
  const initRes = await request(app)
    .post(`/api/families/${family.id}/drills`)
    .set('Authorization', 'Bearer parent-token')
    .send({ title: 'Diễn tập tháng 12' });
  assert.equal(initRes.status, 201);
  assert.equal(initRes.body.ok, true);
  assert.equal(initRes.body.drill.isDrill, true);
  assert.match(initRes.body.drill.title, /\[DIỄN TẬP AN TOÀN\]/);

  const drillId = initRes.body.drill.drillId;

  // Verify sos_events & evidenceLedger remain strictly untouched
  const allSos = await repos.sosEvents.listAccessible('parent_uid');
  assert.equal(allSos.length, 0, 'Drills MUST NEVER create sos_events rows');

  // Verify Socket.IO & FCM drill payload
  const socketDrill = realtimeEmits.find((e) => e.event === 'family:drill');
  assert.ok(socketDrill);
  assert.equal(socketDrill.payload.isDrill, true);
  assert.equal(socketDrill.payload.type, 'sos_drill');
  assert.equal(socketDrill.payload.banner, '[DIỄN TẬP AN TOÀN]');

  assert.equal(fcmCalls.length, 1);
  assert.equal(fcmCalls[0].data.type, 'sos_drill');
  assert.equal(fcmCalls[0].data.isDrill, 'true');
  assert.match(fcmCalls[0].title, /\[DIỄN TẬP AN TOÀN\]/);
  assert.deepEqual(fcmCalls[0].tokens.sort(), ['fcm-child1', 'fcm-child2']);

  // 4. child1 auto-acks 'delivered', then taps 'participated' with healthSnapshot; child2 never receives
  const delivRes = await request(app)
    .post(`/api/families/${family.id}/drills/${drillId}/ack`)
    .set('Authorization', 'Bearer child1-token')
    .send({ ackType: 'delivered', deviceLabel: 'Pixel 7' });
  assert.equal(delivRes.status, 200);
  assert.ok(delivRes.body.receipt.deliveredAt);
  assert.equal(delivRes.body.receipt.participatedAt, null);

  const partRes = await request(app)
    .post(`/api/families/${family.id}/drills/${drillId}/ack`)
    .set('Authorization', 'Bearer child1-token')
    .send({
      ackType: 'participated',
      healthSnapshot: { status: 'healthy', gpsEnabled: true },
      deviceLabel: 'Pixel 7',
    });
  assert.equal(partRes.status, 200);
  assert.ok(partRes.body.receipt.participatedAt);
  assert.deepEqual(partRes.body.receipt.healthSnapshot, { status: 'healthy', gpsEnabled: true });

  // 5. Report shows totalMembers=3, deliveredCount=2, participatedCount=2, notReceivedCount=1 (child2_uid)
  const reportRes = await request(app)
    .get(`/api/families/${family.id}/drills/${drillId}/report`)
    .set('Authorization', 'Bearer parent-token');
  assert.equal(reportRes.status, 200);
  assert.equal(reportRes.body.totalMembers, 3);
  assert.equal(reportRes.body.deliveredCount, 2);
  assert.equal(reportRes.body.participatedCount, 2);
  assert.equal(reportRes.body.notReceivedCount, 1);
  assert.equal(reportRes.body.notReceivedMembers.length, 1);
  assert.equal(reportRes.body.notReceivedMembers[0].uid, 'child2_uid');
  assert.equal(reportRes.body.notReceivedMembers[0].reason, 'NO_DELIVERY_ACK');

  // 6. Cadence after drill: isDue=false now, nextRecommendedAt = +30d, isDue=true at +31d
  assert.equal(reportRes.body.cadence.isDue, false);
  const lastMs = new Date(reportRes.body.cadence.lastDrillAt).getTime();
  const nextMs = new Date(reportRes.body.cadence.nextRecommendedAt).getTime();
  assert.equal(nextMs - lastMs, 30 * 24 * 60 * 60 * 1000);

  const dueAfter30Days = computeDrillCadence(
    [{ createdAt: reportRes.body.cadence.lastDrillAt }],
    new Date(lastMs + 30 * 24 * 60 * 60 * 1000),
  );
  assert.equal(dueAfter30Days.isDue, true);

  // Confirm sos_events is still 0 after entire drill lifecycle
  assert.equal((await repos.sosEvents.listAccessible('parent_uid')).length, 0);
});

test('postgresRepositories.families SOS drill methods execute parameterized SQL cleanly', async () => {
  const queries = [];
  const fakeDb = {
    async query(sql, params = []) {
      queries.push({ sql, params });
      if (/INSERT INTO sos_drills/i.test(sql)) {
        return [{
          drill_id: params[0],
          family_id: params[1],
          initiated_by_uid: params[2],
          title: params[3],
          status: 'active',
          is_drill: true,
          created_at: new Date(),
          completed_at: null,
        }];
      }
      if (/FROM sos_drills WHERE family_id = \$1 AND drill_id = \$2/i.test(sql)) {
        return [{
          drill_id: 'drill_1',
          family_id: params[0],
          initiated_by_uid: 'parent_uid',
          title: '[DIỄN TẬP AN TOÀN] Test',
          status: 'active',
          is_drill: true,
          created_at: new Date(),
          completed_at: null,
        }];
      }
      if (/INSERT INTO sos_drill_receipts/i.test(sql) && /RETURNING \*/i.test(sql)) {
        return [{
          drill_id: params[0],
          family_id: params[1],
          user_uid: params[2],
          delivered_at: new Date(),
          participated_at: params[3] ? new Date() : null,
          health_snapshot_json: null,
          device_label: params[5],
          updated_at: new Date(),
        }];
      }
      if (/FROM family_members fm/i.test(sql)) {
        return [
          { user_uid: 'parent_uid', family_role: 'head', display_name: 'Mẹ', status: 'active' },
          { user_uid: 'child_uid', family_role: 'child', display_name: 'Con', status: 'active' },
        ];
      }
      if (/FROM sos_drill_receipts WHERE drill_id = \$1/i.test(sql)) {
        return [
          { drill_id: 'drill_1', user_uid: 'parent_uid', delivered_at: new Date(), participated_at: new Date() },
        ];
      }
      return [];
    },
    async withTransaction(fn) {
      return fn(this);
    },
  };

  const pgRepos = createPostgresRepositories(fakeDb);
  const created = await pgRepos.families.createSosDrill({
    drillId: 'drill_1',
    familyId: 'fam_1',
    initiatedByUid: 'parent_uid',
    title: '[DIỄN TẬP AN TOÀN] Test',
  });
  assert.equal(created.drill.drillId, 'drill_1');
  assert.equal(created.report.notReceivedCount, 1);
  assert.equal(created.report.notReceivedMembers[0].uid, 'child_uid');

  const acked = await pgRepos.families.ackSosDrill({
    familyId: 'fam_1',
    drillId: 'drill_1',
    userUid: 'child_uid',
    ackType: 'participated',
    deviceLabel: 'Galaxy A54',
  });
  assert.equal(acked.receipt.userUid, 'child_uid');
  assert.ok(queries.some((q) => q.sql.includes('INSERT INTO sos_drills')));
  assert.ok(queries.some((q) => q.sql.includes('INSERT INTO sos_drill_receipts')));
});

test('TEST 10 (Default config disabled): blocks all SOS Drill endpoints and emits zero drill socket/FCM events', async () => {
  const repos = createMemoryRepositories();
  const family = await setupThreeMemberFamily(repos);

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

  // Default createApp() has enableSosDrill = false
  const app = createApp({
    repos,
    realtime: fakeRealtime,
    fcmService: fakeFcm,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });

  const listRes = await request(app)
    .get(`/api/families/${family.id}/drills`)
    .set('Authorization', 'Bearer parent-token');
  assert.equal(listRes.status, 404);
  assert.equal(listRes.body.error, 'FEATURE_DISABLED');

  const createRes = await request(app)
    .post(`/api/families/${family.id}/drills`)
    .set('Authorization', 'Bearer parent-token')
    .send({ title: 'Diễn tập khi đã tắt' });
  assert.equal(createRes.status, 404);
  assert.equal(createRes.body.error, 'FEATURE_DISABLED');

  const ackRes = await request(app)
    .post(`/api/families/${family.id}/drills/drill_1/ack`)
    .set('Authorization', 'Bearer child1-token')
    .send({ ackType: 'delivered' });
  assert.equal(ackRes.status, 404);
  assert.equal(ackRes.body.error, 'FEATURE_DISABLED');

  assert.equal(realtimeEmits.length, 0);
  assert.equal(fcmCalls.length, 0);
});
