import test from 'node:test';
import assert from 'node:assert/strict';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { createDeadManWatchdogService } from '../src/services/deadManWatchdogService.js';

function makeFakeVerifier() {
  return async (token) => {
    if (token === 'parent-token') {
      return { uid: 'parent_uid', email: 'parent@family.vn', name: 'Mẹ Lan' };
    }
    if (token === 'child-token') {
      return { uid: 'child_uid', email: 'child@family.vn', name: 'Bé Minh' };
    }
    if (token === 'elder-token') {
      return { uid: 'elder_uid', email: 'elder@family.vn', name: 'Bà Nội' };
    }
    if (token === 'eve-token') {
      return { uid: 'eve_uid', email: 'eve@outside.vn', name: 'Eve' };
    }
    throw new Error('INVALID_TOKEN');
  };
}

test('R2 Regression: extend() racing with processExpiredTimers() must NOT trigger extended timer', async () => {
  const repos = createMemoryRepositories();
  await repos.users.upsertProfile('parent_uid', { email: 'parent@family.vn', displayName: 'Mẹ Lan' });
  await repos.users.upsertProfile('child_uid', { email: 'child@family.vn', displayName: 'Bé Minh' });
  const fam = await repos.families.createFamily({
    id: 'fam_dms_race',
    name: 'Nhà Lan',
    createdBy: 'parent_uid',
  });
  await repos.families.addMember({ familyId: fam.id, uid: 'child_uid', role: 'child' });

  let app;
  let extendedDuringSweep = false;
  const slowFcm = {
    async sendSosNotification() {
      if (!extendedDuringSweep) {
        extendedDuringSweep = true;
        const extRes = await request(app)
          .post('/api/dead-man-switches/dms_race_t2/extend')
          .set('Authorization', 'Bearer child-token')
          .send({ addSeconds: 600 });
        assert.equal(extRes.status, 200);
      }
    },
  };

  const watchdog = createDeadManWatchdogService({ repos, fcmService: slowFcm });
  app = createApp({
    repos,
    deadManWatchdog: watchdog,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });

  await repos.deadManSwitches.create({
    id: 'dms_race_t1',
    familyId: fam.id,
    userId: 'parent_uid',
    durationSec: 60,
    expiresAt: new Date(Date.now() - 10_000).toISOString(),
    encryptedLocation: 'E2EE_1',
    encryptedNote: 'N1',
  });
  await repos.deadManSwitches.create({
    id: 'dms_race_t2',
    familyId: fam.id,
    userId: 'child_uid',
    durationSec: 60,
    expiresAt: new Date(Date.now() - 5_000).toISOString(),
    encryptedLocation: 'E2EE_2',
    encryptedNote: 'N2',
  });

  await watchdog.processExpiredTimers({ now: new Date() });

  const t2After = await repos.deadManSwitches.getById('dms_race_t2');
  const childSos = (await repos.sosEvents.listAccessible('child_uid')).filter(
    (s) => s.senderUid === 'child_uid',
  );
  assert.equal(t2After.status, 'armed', 'Extended timer must remain armed');
  assert.equal(childSos.length, 0, 'Extended timer must not create an SOS');
});

test('R2 Regression: POST /api/dead-man-switches with colliding id must not overwrite another user timer', async () => {
  const repos = createMemoryRepositories();
  await repos.users.upsertProfile('parent_uid', { email: 'parent@family.vn', displayName: 'Mẹ Lan' });
  await repos.users.upsertProfile('eve_uid', { email: 'eve@outside.vn', displayName: 'Eve' });
  await repos.families.createFamily({ id: 'fam_p', name: 'FP', createdBy: 'parent_uid' });
  await repos.families.createFamily({ id: 'fam_e', name: 'FE', createdBy: 'eve_uid' });

  const app = createApp({
    repos,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });

  const first = await request(app)
    .post('/api/dead-man-switches')
    .set('Authorization', 'Bearer parent-token')
    .send({ id: 'dms_shared_collision', durationSec: 120, encryptedLocation: 'PARENT_LOC' });
  assert.equal(first.status, 201);

  const second = await request(app)
    .post('/api/dead-man-switches')
    .set('Authorization', 'Bearer eve-token')
    .send({ id: 'dms_shared_collision', durationSec: 120, encryptedLocation: 'EVE_LOC' });
  assert.equal(second.status, 409);

  const stored = await repos.deadManSwitches.getById('dms_shared_collision');
  assert.equal(stored.userId, 'parent_uid');
});

test('R4.4 & R3.3 Regression: gps_disabled alert must be hidden from child and elder in GET /alerts', async () => {
  const repos = createMemoryRepositories();
  await repos.users.upsertProfile('parent_uid', { email: 'parent@family.vn', displayName: 'Mẹ Lan' });
  await repos.users.upsertProfile('child_uid', { email: 'child@family.vn', displayName: 'Bé Minh' });
  await repos.users.upsertProfile('elder_uid', { email: 'elder@family.vn', displayName: 'Bà Nội' });

  const fam = await repos.families.createFamily({
    id: 'fam_gps_rbac',
    name: 'Nhà Lan',
    createdBy: 'parent_uid',
  });
  await repos.families.addMember({ familyId: fam.id, uid: 'child_uid', role: 'child' });
  await repos.families.addMember({ familyId: fam.id, uid: 'elder_uid', role: 'elder' });

  const app = createApp({
    repos,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });

  const gpsOff = await request(app)
    .put('/api/users/me/protection-health')
    .set('Authorization', 'Bearer child-token')
    .send({ gpsEnabled: false, status: 'critical', issues: ['gps_disabled'] });
  assert.equal(gpsOff.status, 200);
  assert.equal(gpsOff.body.alertsCreated[0].type, 'gps_disabled');

  const childAlerts = await request(app)
    .get(`/api/families/${fam.id}/alerts`)
    .set('Authorization', 'Bearer child-token');
  assert.equal(
    childAlerts.body.alerts.some((a) => a.type === 'gps_disabled'),
    false,
    'gps_disabled must be hidden from child',
  );

  const elderAlerts = await request(app)
    .get(`/api/families/${fam.id}/alerts`)
    .set('Authorization', 'Bearer elder-token');
  assert.equal(
    elderAlerts.body.alerts.some((a) => a.type === 'gps_disabled'),
    false,
    'gps_disabled must be hidden from elder',
  );

  const parentAlerts = await request(app)
    .get(`/api/families/${fam.id}/alerts`)
    .set('Authorization', 'Bearer parent-token');
  assert.equal(
    parentAlerts.body.alerts.some((a) => a.type === 'gps_disabled'),
    true,
    'gps_disabled must be visible to parent',
  );
});

test('R4.4 Regression: elder safe-zone exit must emit safe_zone_exit family alert to parents', async () => {
  const repos = createMemoryRepositories();
  await repos.users.upsertProfile('parent_uid', { email: 'parent@family.vn', displayName: 'Mẹ Lan' });
  await repos.users.upsertProfile('elder_uid', { email: 'elder@family.vn', displayName: 'Bà Nội' });
  const fam = await repos.families.createFamily({
    id: 'fam_elder_geo',
    name: 'Nhà Lan',
    createdBy: 'parent_uid',
  });
  await repos.families.addMember({ familyId: fam.id, uid: 'elder_uid', role: 'elder' });

  const app = createApp({
    repos,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });

  const geoRes = await request(app)
    .post('/api/geofence-events')
    .set('Authorization', 'Bearer elder-token')
    .send({ encryptedEvent: 'E2EE_GEO', fenceName: 'Nhà', action: 'exit' });
  assert.equal(geoRes.status, 201);
  assert.equal(geoRes.body.familyAlerts.length, 1);
  assert.equal(geoRes.body.familyAlerts[0].type, 'safe_zone_exit');
});

test('R3.3 Regression: re-degrade after recovery must emit a new alert instead of being suppressed by resolved alert', async () => {
  const repos = createMemoryRepositories();
  await repos.users.upsertProfile('parent_uid', { email: 'parent@family.vn', displayName: 'Mẹ Lan' });
  await repos.users.upsertProfile('child_uid', { email: 'child@family.vn', displayName: 'Bé Minh' });
  const fam = await repos.families.createFamily({
    id: 'fam_ph_redeg',
    name: 'Nhà Lan',
    createdBy: 'parent_uid',
  });
  await repos.families.addMember({ familyId: fam.id, uid: 'child_uid', role: 'child' });

  const app = createApp({
    repos,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });

  const r1 = await request(app)
    .put('/api/users/me/protection-health')
    .set('Authorization', 'Bearer child-token')
    .send({ status: 'degraded', batteryOptExempt: false, gpsEnabled: true });
  assert.equal(r1.body.alertsCreated.length, 1);

  const r2 = await request(app)
    .put('/api/users/me/protection-health')
    .set('Authorization', 'Bearer child-token')
    .send({ status: 'healthy', batteryOptExempt: true, gpsEnabled: true });
  assert.equal(r2.body.alertsCreated.length, 1);
  assert.equal(r2.body.alertsCreated[0].type, 'protection_health_recovered');

  const r3 = await request(app)
    .put('/api/users/me/protection-health')
    .set('Authorization', 'Bearer child-token')
    .send({ status: 'degraded', batteryOptExempt: false, gpsEnabled: true });
  assert.equal(
    r3.body.alertsCreated.length,
    1,
    'Re-degrading after recovery should notify parents again',
  );
});

test('R2 Regression: dead-man switch endpoints return valid ISO-8601 serverNow for clock-skew compensation', async () => {
  const repos = createMemoryRepositories();
  await repos.users.upsertProfile('parent_uid', { email: 'parent@family.vn', displayName: 'Mẹ Lan' });
  await repos.families.createFamily({
    id: 'fam_dms_server_now',
    name: 'Nhà Lan',
    createdBy: 'parent_uid',
  });

  const app = createApp({
    repos,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });

  const iso8601UtcRe = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/;
  const assertValidIsoNow = (value, label) => {
    assert.equal(typeof value, 'string', `${label} serverNow must be a string`);
    assert.match(value, iso8601UtcRe, `${label} serverNow must be ISO-8601 UTC`);
    assert.ok(!Number.isNaN(Date.parse(value)), `${label} serverNow must parse cleanly`);
  };

  const activeBefore = await request(app)
    .get('/api/dead-man-switches/active')
    .set('Authorization', 'Bearer parent-token');
  assert.equal(activeBefore.status, 200);
  assertValidIsoNow(activeBefore.body.serverNow, 'GET /active (empty)');

  const armed = await request(app)
    .post('/api/dead-man-switches')
    .set('Authorization', 'Bearer parent-token')
    .send({ id: 'dms_server_now_1', durationSec: 300, encryptedLocation: 'E2EE_LOC' });
  assert.equal(armed.status, 201);
  assertValidIsoNow(armed.body.serverNow, 'POST /');

  const activeAfter = await request(app)
    .get('/api/dead-man-switches/active')
    .set('Authorization', 'Bearer parent-token');
  assert.equal(activeAfter.status, 200);
  assertValidIsoNow(activeAfter.body.serverNow, 'GET /active (armed)');

  const extended = await request(app)
    .post('/api/dead-man-switches/dms_server_now_1/extend')
    .set('Authorization', 'Bearer parent-token')
    .send({ addSeconds: 120 });
  assert.equal(extended.status, 200);
  assertValidIsoNow(extended.body.serverNow, 'POST /:id/extend');

  const checkedIn = await request(app)
    .post('/api/dead-man-switches/dms_server_now_1/checkin')
    .set('Authorization', 'Bearer parent-token');
  assert.equal(checkedIn.status, 200);
  assertValidIsoNow(checkedIn.body.serverNow, 'POST /:id/checkin');
});
