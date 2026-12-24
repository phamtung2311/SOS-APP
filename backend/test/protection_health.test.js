import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { createPostgresRepositories } from '../src/repositories/postgresRepositories.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));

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

async function setupParentAndChildFamily(repos) {
  await repos.users.upsertProfile('parent_uid', {
    email: 'parent@family.vn',
    displayName: 'Mẹ Lan',
  });
  await repos.users.upsertProfile('child_uid', {
    email: 'child@family.vn',
    displayName: 'Bé Minh',
  });
  await repos.users.saveFcmToken('parent_uid', 'fcm-parent-token');
  await repos.users.saveFcmToken('child_uid', 'fcm-child-token');

  const family = await repos.families.createFamily({
    id: 'fam_health_1',
    name: 'Nhà Lan',
    createdBy: 'parent_uid',
    relation: 'Mẹ',
  });
  await repos.families.addMember({
    familyId: family.id,
    uid: 'child_uid',
    role: 'child',
    relation: 'Con',
  });
  return family;
}

test('Schema & migration 002 define protection_health_snapshots and health alert types', () => {
  const schemaSql = fs.readFileSync(path.resolve(__dirname, '../sql/schema.sql'), 'utf8');
  const migrationSql = fs.readFileSync(
    path.resolve(__dirname, '../sql/migrations/002_safety_suite.sql'),
    'utf8',
  );

  for (const sql of [schemaSql, migrationSql]) {
    assert.match(sql, /CREATE TABLE IF NOT EXISTS protection_health_snapshots/i);
    assert.match(sql, /'protection_health_degraded'/);
    assert.match(sql, /'protection_health_recovered'/);
    assert.match(sql, /'geofence_exit'/);
  }
});

test('PUT /api/users/me/protection-health deduplicates degraded alerts (30m cooldown), isolates child from parent-only alert, and emits recovery', async () => {
  const repos = createMemoryRepositories();
  const family = await setupParentAndChildFamily(repos);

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

  // 1. Child reports degraded (Xiaomi battery killer + missing background location)
  const degRes = await request(app)
    .put('/api/users/me/protection-health')
    .set('Authorization', 'Bearer child-token')
    .send({
      status: 'degraded',
      issues: ['battery_optimization_active', 'background_location_missing'],
      oemManufacturer: 'xiaomi',
      batteryOptExempt: false,
      gpsEnabled: true,
      backgroundLocationGranted: false,
      notificationsEnabled: true,
      backgroundServiceRunning: true,
    });
  assert.equal(degRes.status, 200);
  assert.equal(degRes.body.ok, true);
  assert.equal(degRes.body.snapshot.status, 'degraded');
  assert.equal(degRes.body.snapshot.oemManufacturer, 'xiaomi');
  assert.equal(degRes.body.alertsCreated.length, 1);
  assert.equal(degRes.body.alertsCreated[0].type, 'protection_health_degraded');

  // Realtime & FCM sent ONLY to parent_uid, never child_uid
  const alertEmit = realtimeEmits.find(
    (e) => e.event === 'family:alert' && e.payload.type === 'protection_health_degraded',
  );
  assert.ok(alertEmit);
  assert.deepEqual(alertEmit.uids, ['parent_uid']);
  assert.equal(fcmCalls.length, 1);
  assert.deepEqual(fcmCalls[0].tokens, ['fcm-parent-token']);

  // Child cannot see parent-only protection_health_degraded alert, while parent sees it
  const childAlerts = await request(app)
    .get(`/api/families/${family.id}/alerts`)
    .set('Authorization', 'Bearer child-token');
  assert.equal(childAlerts.status, 200);
  assert.equal(
    childAlerts.body.alerts.some((a) => a.type === 'protection_health_degraded'),
    false,
  );

  const parentAlerts = await request(app)
    .get(`/api/families/${family.id}/alerts`)
    .set('Authorization', 'Bearer parent-token');
  assert.equal(parentAlerts.status, 200);
  assert.equal(
    parentAlerts.body.alerts.some((a) => a.type === 'protection_health_degraded'),
    true,
  );

  // 2. Repeated degraded report within 30 minutes is deduplicated
  const repeatDegRes = await request(app)
    .put('/api/users/me/protection-health')
    .set('Authorization', 'Bearer child-token')
    .send({
      status: 'degraded',
      issues: ['battery_optimization_active'],
      oemManufacturer: 'xiaomi',
      batteryOptExempt: false,
      gpsEnabled: true,
    });
  assert.equal(repeatDegRes.status, 200);
  assert.equal(repeatDegRes.body.alertsCreated.length, 0);

  // 3. Critical report with GPS off creates distinct gps_disabled alert
  const critRes = await request(app)
    .put('/api/users/me/protection-health')
    .set('Authorization', 'Bearer child-token')
    .send({
      status: 'critical',
      issues: ['gps_disabled'],
      oemManufacturer: 'xiaomi',
      batteryOptExempt: false,
      gpsEnabled: false,
      backgroundLocationGranted: false,
      notificationsEnabled: true,
      backgroundServiceRunning: false,
    });
  assert.equal(critRes.status, 200);
  assert.equal(critRes.body.alertsCreated.length, 1);
  assert.equal(critRes.body.alertsCreated[0].type, 'gps_disabled');

  // 4. Child recovers to healthy -> resolves prior alerts and emits protection_health_recovered
  const recRes = await request(app)
    .put('/api/users/me/protection-health')
    .set('Authorization', 'Bearer child-token')
    .send({
      status: 'healthy',
      issues: [],
      oemManufacturer: 'xiaomi',
      batteryOptExempt: true,
      gpsEnabled: true,
      backgroundLocationGranted: true,
      notificationsEnabled: true,
      backgroundServiceRunning: true,
    });
  assert.equal(recRes.status, 200);
  assert.equal(recRes.body.snapshot.status, 'healthy');
  assert.equal(recRes.body.alertsCreated.length, 1);
  assert.equal(recRes.body.alertsCreated[0].type, 'protection_health_recovered');

  // Subsequent healthy heartbeat does not emit duplicate recovery alert
  const recRepeat = await request(app)
    .put('/api/users/me/protection-health')
    .set('Authorization', 'Bearer child-token')
    .send({
      status: 'healthy',
      issues: [],
      oemManufacturer: 'xiaomi',
    });
  assert.equal(recRepeat.status, 200);
  assert.equal(recRepeat.body.alertsCreated.length, 0);
});

test('GET /api/families/:familyId/protection-health enforces family RBAC and returns unknown for unreported members', async () => {
  const repos = createMemoryRepositories();
  const family = await setupParentAndChildFamily(repos);
  const app = createApp({
    repos,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });

  // Only child reports health; parent has not reported yet
  await request(app)
    .put('/api/users/me/protection-health')
    .set('Authorization', 'Bearer child-token')
    .send({
      status: 'degraded',
      issues: ['notifications_disabled'],
      oemManufacturer: 'oppo',
      notificationsEnabled: false,
    });

  // Non-member Eve gets 403
  const eveRes = await request(app)
    .get(`/api/families/${family.id}/protection-health`)
    .set('Authorization', 'Bearer eve-token');
  assert.equal(eveRes.status, 403);

  // Member Parent gets 200 with both members
  const famRes = await request(app)
    .get(`/api/families/${family.id}/protection-health`)
    .set('Authorization', 'Bearer parent-token');
  assert.equal(famRes.status, 200);
  assert.equal(famRes.body.familyId, family.id);
  assert.equal(famRes.body.members.length, 2);

  const parentEntry = famRes.body.members.find((m) => m.uid === 'parent_uid');
  const childEntry = famRes.body.members.find((m) => m.uid === 'child_uid');

  assert.equal(parentEntry.status, 'unknown');
  assert.deepEqual(parentEntry.issues, []);
  assert.equal(parentEntry.familyRole, 'parent');

  assert.equal(childEntry.status, 'degraded');
  assert.deepEqual(childEntry.issues, ['notifications_disabled']);
  assert.equal(childEntry.oemManufacturer, 'oppo');
  assert.equal(childEntry.notificationsEnabled, false);
  assert.equal(childEntry.familyRole, 'child');
});

test('postgresRepositories.families protection health methods execute parameterized SQL', async () => {
  const queries = [];
  const fakeDb = {
    async query(sql, params = []) {
      queries.push({ sql, params });
      if (/INSERT INTO protection_health_snapshots/i.test(sql)) {
        return [{
          user_uid: params[0],
          status: params[1],
          issues_json: ['battery_optimization_active'],
          oem_manufacturer: 'vivo',
          battery_opt_exempt: false,
          gps_enabled: true,
          background_location_granted: true,
          notifications_enabled: true,
          background_service_running: true,
          checked_at: new Date(),
          updated_at: new Date(),
        }];
      }
      if (/FROM family_members fm/i.test(sql)) {
        return [{
          user_uid: 'child_uid',
          family_role: 'child',
          display_name: 'Bé Minh',
          health_status: 'degraded',
          issues_json: ['battery_optimization_active'],
          oem_manufacturer: 'vivo',
          battery_opt_exempt: false,
          gps_enabled: true,
          background_location_granted: true,
          notifications_enabled: true,
          background_service_running: true,
          checked_at: new Date(),
        }];
      }
      return [];
    },
    async withTransaction(fn) {
      return fn(this);
    },
  };

  const pgRepos = createPostgresRepositories(fakeDb);
  const upserted = await pgRepos.families.upsertProtectionHealth('child_uid', {
    status: 'degraded',
    issues: ['battery_optimization_active'],
    oemManufacturer: 'vivo',
    batteryOptExempt: false,
  });
  assert.equal(upserted.status, 'degraded');
  assert.equal(upserted.oemManufacturer, 'vivo');

  const list = await pgRepos.families.listProtectionHealthForFamily('fam_1');
  assert.equal(list.length, 1);
  assert.equal(list[0].uid, 'child_uid');
  assert.equal(list[0].status, 'degraded');

  await pgRepos.families.resolveProtectionHealthAlerts('fam_1', 'child_uid');
  assert.ok(queries.some((q) => q.sql.includes('INSERT INTO protection_health_snapshots')));
  assert.ok(queries.some((q) => q.sql.includes('LEFT JOIN protection_health_snapshots')));
  assert.ok(queries.some((q) => q.sql.includes("SET status = 'resolved'")));
});
