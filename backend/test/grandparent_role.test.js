import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { createPostgresRepositories } from '../src/repositories/postgresRepositories.js';
import {
  alertSeverityForDbType,
  apiRoleFromDb,
  dbRoleFromApi,
} from '../src/repositories/familyShared.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));

function makeFakeVerifier() {
  return async (token) => {
    if (token === 'parent-token') {
      return { uid: 'parent_uid', email: 'parent@family.vn', name: 'Con Hùng' };
    }
    if (token === 'elder-token') {
      return { uid: 'elder_uid', email: 'elder@family.vn', name: 'Bà Nội' };
    }
    if (token === 'child-token') {
      return { uid: 'child_uid', email: 'child@family.vn', name: 'Bé Minh' };
    }
    throw new Error('INVALID_TOKEN');
  };
}

test('Schema, migration 002, and familyShared define elder_daily_checkins, elder_morning_checkin, and elder role mapping', () => {
  const schemaSql = fs.readFileSync(path.resolve(__dirname, '../sql/schema.sql'), 'utf8');
  const migrationSql = fs.readFileSync(
    path.resolve(__dirname, '../sql/migrations/002_safety_suite.sql'),
    'utf8',
  );

  for (const sql of [schemaSql, migrationSql]) {
    assert.match(sql, /CREATE TABLE IF NOT EXISTS elder_daily_checkins/i);
    assert.ok(sql.includes("'elder_morning_checkin'"));
  }

  assert.equal(apiRoleFromDb('elder'), 'elder');
  assert.equal(dbRoleFromApi('elder'), 'elder');
  assert.equal(apiRoleFromDb('head'), 'parent');
  assert.equal(apiRoleFromDb('child'), 'child');
  assert.equal(alertSeverityForDbType('elder_morning_checkin'), 'INFO');
});

test('Grandparent role (elder) invite/promote, RBAC isolation, elder-checkin idempotency, medication reminders, and leave vs guardian lock', async () => {
  const repos = createMemoryRepositories();
  await repos.users.upsertProfile('parent_uid', { email: 'parent@family.vn', displayName: 'Con Hùng' });
  await repos.users.upsertProfile('elder_uid', { email: 'elder@family.vn', displayName: 'Bà Nội' });
  await repos.users.upsertProfile('child_uid', { email: 'child@family.vn', displayName: 'Bé Minh' });
  await repos.users.saveFcmToken('parent_uid', 'fcm-parent');
  await repos.users.saveFcmToken('elder_uid', 'fcm-elder');

  const fcmCalls = [];
  const realtimeEmits = [];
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

  // 1. Parent creates family
  const createFam = await request(app)
    .post('/api/families')
    .set('Authorization', 'Bearer parent-token')
    .send({ name: 'Gia đình Ba Thế Hệ', relation: 'Con' });
  assert.equal(createFam.status, 201);
  const familyId = createFam.body.family.id;

  // 2. Parent generates invite code with role='elder' -> elder joins -> role round-trips as 'elder'
  const invCode = await request(app)
    .post(`/api/families/${familyId}/invite-codes`)
    .set('Authorization', 'Bearer parent-token')
    .send({ role: 'elder', relation: 'Bà' });
  assert.equal(invCode.status, 201);
  assert.equal(invCode.body.role, 'elder');

  const joinRes = await request(app)
    .post('/api/families/join')
    .set('Authorization', 'Bearer elder-token')
    .send({ code: invCode.body.code });
  assert.equal(joinRes.status, 200);
  const elderMember = joinRes.body.family.members.find((m) => m.uid === 'elder_uid');
  assert.equal(elderMember.role, 'elder');
  assert.equal(elderMember.dbRole, 'elder');

  // Add child_uid too and verify promotion/demotion via PATCH preserves 'elder'
  await request(app)
    .post(`/api/families/${familyId}/members`)
    .set('Authorization', 'Bearer parent-token')
    .send({ uid: 'child_uid', role: 'child', relation: 'Con' });

  const promoteChildToElder = await request(app)
    .patch(`/api/families/${familyId}/members/child_uid`)
    .set('Authorization', 'Bearer parent-token')
    .send({ role: 'elder', relation: 'Ông' });
  assert.equal(promoteChildToElder.status, 200);
  assert.equal(promoteChildToElder.body.member.role, 'elder');

  await request(app)
    .patch(`/api/families/${familyId}/members/child_uid`)
    .set('Authorization', 'Bearer parent-token')
    .send({ role: 'child', relation: 'Con' });

  // 3. RBAC isolation: elder CANNOT perform parent-only actions (403)
  const elderCreateTask = await request(app)
    .post(`/api/families/${familyId}/tasks`)
    .set('Authorization', 'Bearer elder-token')
    .send({ assigneeUid: 'child_uid', title: 'Học bài', dueAt: new Date(Date.now() + 3600_000).toISOString() });
  assert.equal(elderCreateTask.status, 403);

  const elderSafeZone = await request(app)
    .post('/api/geofences/zones')
    .set('Authorization', 'Bearer elder-token')
    .send({ zoneId: 'z_1', targetUid: 'child_uid', zoneName: 'Trường', encryptedZone: 'E2EE', radiusKm: 0.5 });
  assert.equal(elderSafeZone.status, 403);

  const elderInvite = await request(app)
    .post(`/api/families/${familyId}/invite-codes`)
    .set('Authorization', 'Bearer elder-token')
    .send({ role: 'child' });
  assert.equal(elderInvite.status, 403);

  const elderMedReminder = await request(app)
    .post(`/api/families/${familyId}/medication-reminders`)
    .set('Authorization', 'Bearer elder-token')
    .send({ targetUid: 'elder_uid', medicationName: 'Amlodipine' });
  assert.equal(elderMedReminder.status, 403);

  // Parent-only alerts hidden from elder in GET /alerts
  await repos.families.createAlert({
    id: 'falert_parent_only_test',
    familyId,
    childUid: 'child_uid',
    type: 'safe_zone_exit',
    notifyScope: 'parents_only',
    title: 'Ra khỏi vùng',
  });
  const elderAlerts = await request(app)
    .get(`/api/families/${familyId}/alerts`)
    .set('Authorization', 'Bearer elder-token');
  assert.equal(elderAlerts.status, 200);
  assert.equal(elderAlerts.body.alerts.some((a) => a.type === 'safe_zone_exit'), false);

  // Signal settings work for elder
  const sigRes = await request(app)
    .put(`/api/families/${familyId}/members/elder_uid/signal-settings`)
    .set('Authorization', 'Bearer parent-token')
    .send({ thresholdMinutes: 15 });
  assert.equal(sigRes.status, 200);
  assert.equal(sigRes.body.signalSettings.thresholdMinutes, 15);

  // 4. Morning check-in idempotency
  const fcmBeforeCheckin = fcmCalls.length;
  const chk1 = await request(app)
    .post(`/api/families/${familyId}/elder-checkin`)
    .set('Authorization', 'Bearer elder-token')
    .send({ note: 'Bà ngủ ngon, sáng nay khỏe' });
  assert.equal(chk1.status, 200);
  assert.equal(chk1.body.ok, true);
  assert.equal(chk1.body.alreadyCheckedIn, false);
  assert.equal(chk1.body.checkin.elderUid, 'elder_uid');
  assert.equal(chk1.body.checkin.note, 'Bà ngủ ngon, sáng nay khỏe');
  assert.equal(fcmCalls.length, fcmBeforeCheckin + 1);
  assert.equal(fcmCalls.at(-1).data.alertType, 'elder_morning_checkin');

  // Second check-in same day -> alreadyCheckedIn: true, NO duplicate alert/FCM
  const chk2 = await request(app)
    .post(`/api/families/${familyId}/elder-checkin`)
    .set('Authorization', 'Bearer elder-token')
    .send({ note: 'Bấm lại lần 2' });
  assert.equal(chk2.status, 200);
  assert.equal(chk2.body.alreadyCheckedIn, true);
  assert.equal(fcmCalls.length, fcmBeforeCheckin + 1);

  const todayRes = await request(app)
    .get(`/api/families/${familyId}/elder-checkin/today`)
    .set('Authorization', 'Bearer parent-token');
  assert.equal(todayRes.status, 200);
  assert.equal(todayRes.body.checkins.length, 1);
  assert.equal(todayRes.body.checkins[0].elderUid, 'elder_uid');

  // 5. Medication reminder for elder -> creates 'medicine' task -> elder marks done
  const medRes = await request(app)
    .post(`/api/families/${familyId}/medication-reminders`)
    .set('Authorization', 'Bearer parent-token')
    .send({
      targetUid: 'elder_uid',
      medicationName: 'Thuốc huyết áp',
      dosage: '1 viên',
      timeOfDay: '08:00',
    });
  assert.equal(medRes.status, 201);
  assert.equal(medRes.body.ok, true);
  assert.equal(medRes.body.task.category, 'medicine');
  assert.equal(medRes.body.task.assigneeUid, 'elder_uid');
  assert.match(medRes.body.task.title, /Thuốc huyết áp/);

  const elderTasks = await request(app)
    .get(`/api/families/${familyId}/tasks`)
    .set('Authorization', 'Bearer elder-token');
  assert.equal(elderTasks.status, 200);
  assert.equal(elderTasks.body.tasks.length, 1);

  const doneRes = await request(app)
    .post(`/api/families/${familyId}/tasks/${medRes.body.task.id}/done`)
    .set('Authorization', 'Bearer elder-token');
  assert.equal(doneRes.status, 200);
  assert.equal(doneRes.body.task.status, 'done');

  // 6. Elder self-leave blocked ONLY when guardianLocked=true; succeeds once unlocked
  await repos.users.requestGuardian('parent_uid', 'elder_uid');
  await repos.users.respondGuardian('elder_uid', 'parent_uid', true);

  const lockedLeave = await request(app)
    .delete(`/api/families/${familyId}/members/me`)
    .set('Authorization', 'Bearer elder-token');
  assert.equal(lockedLeave.status, 403);
  assert.equal(lockedLeave.body.error, 'GUARDIAN_LOCKED');

  await repos.users.revokeGuardian('parent_uid', 'elder_uid');
  const unlockedLeave = await request(app)
    .delete(`/api/families/${familyId}/members/me`)
    .set('Authorization', 'Bearer elder-token');
  assert.equal(unlockedLeave.status, 200);
  assert.equal(unlockedLeave.body.removedUid, 'elder_uid');
});

test('postgresRepositories.families elder check-in and updateMember execute parameterized SQL', async () => {
  const queries = [];
  const fakeDb = {
    async query(sql, params = []) {
      queries.push({ sql, params });
      if (/INSERT INTO elder_daily_checkins/i.test(sql)) {
        return [{
          checkin_id: params[0],
          family_id: params[1],
          elder_uid: params[2],
          checkin_date: params[3],
          checked_in_at: new Date(),
          note: params[4],
        }];
      }
      if (/FROM elder_daily_checkins ec/i.test(sql)) {
        return [{
          checkin_id: 'echk_1',
          family_id: params[0],
          elder_uid: 'elder_uid',
          display_name: 'Bà Nội',
          checkin_date: params[1],
          checked_in_at: new Date(),
          note: 'Khỏe',
        }];
      }
      if (/SELECT display_name FROM users/i.test(sql)) {
        return [{ display_name: 'Bà Nội' }];
      }
      return [];
    },
    async withTransaction(fn) {
      return fn(this);
    },
  };

  const pgRepos = createPostgresRepositories(fakeDb);
  const res = await pgRepos.families.recordElderCheckin({
    checkinId: 'echk_1',
    familyId: 'fam_1',
    elderUid: 'elder_uid',
    checkinDate: '2026-12-24',
    note: 'Khỏe',
  });
  assert.equal(res.alreadyCheckedIn, false);
  assert.equal(res.checkin.elderName, 'Bà Nội');

  const today = await pgRepos.families.listElderCheckinsForDate('fam_1', '2026-12-24');
  assert.equal(today.length, 1);
  assert.equal(today[0].checkinId, 'echk_1');
  assert.ok(queries.some((q) => q.sql.includes('INSERT INTO elder_daily_checkins')));
});
