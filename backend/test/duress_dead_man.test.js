import test from 'node:test';
import assert from 'node:assert/strict';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { makeFamily } from './helpers/family.js';
import { createPostgresRepositories } from '../src/repositories/postgresRepositories.js';
import { createSecurityTelemetryService } from '../src/services/securityTelemetryService.js';
import { createDeadManWatchdogService } from '../src/services/deadManWatchdogService.js';

function makeFakeVerifier() {
  return async (token) => {
    if (token === 'alice-token') {
      return { uid: 'alice_uid', email: 'alice@family.vn', name: 'Alice Nguyen' };
    }
    if (token === 'bob-token') {
      return { uid: 'bob_uid', email: 'bob@family.vn', name: 'Bob Tran' };
    }
    if (token === 'admin-token') {
      return { uid: 'admin_uid', email: 'admin@atbm.vn', name: 'SOC Admin' };
    }
    throw new Error('INVALID_TOKEN');
  };
}

test('Dead Man Switch rejects plaintext lat/lng/pin/notePlaintext with 400 ZERO_KNOWLEDGE_VIOLATION', async () => {
  const repos = createMemoryRepositories();
  const app = createApp({
    repos,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });

  for (const forbiddenBody of [
    { durationSec: 900, lat: 21.0285, lng: 105.8542 },
    { durationSec: 900, notePlaintext: 'Going home late' },
    { durationSec: 900, pin: '123456' },
    { durationSec: 900, duressPin: '999999' },
    { durationSec: 900, nested: { latitude: 10.7 } },
  ]) {
    const res = await request(app)
      .post('/api/dead-man-switches')
      .set('Authorization', 'Bearer alice-token')
      .send(forbiddenBody);
    assert.equal(res.status, 400);
    assert.equal(res.body.error, 'ZERO_KNOWLEDGE_VIOLATION');
  }
});

test('Dead Man Switch full lifecycle: arm -> active -> heartbeat -> extend -> checkin & cancel (owner-only)', async () => {
  const repos = createMemoryRepositories();
  await makeFamily(repos, 'alice_uid', ['bob_uid']);
  const app = createApp({
    repos,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });

  // 1. Arm timer
  const armRes = await request(app)
    .post('/api/dead-man-switches')
    .set('Authorization', 'Bearer alice-token')
    .send({
      durationSec: 900,
      gracePeriodSec: 60,
      encryptedLocation: 'E2EE_LOC_1',
      encryptedNote: 'E2EE_NOTE_1',
      recipientKeys: { bob_uid: 'WRAPPED_KEY_1' },
    });
  assert.equal(armRes.status, 201);
  const timerId = armRes.body.timer.id;
  assert.equal(armRes.body.timer.status, 'armed');
  assert.equal(armRes.body.timer.encryptedLocation, 'E2EE_LOC_1');

  // 2. Get active
  const activeRes = await request(app)
    .get('/api/dead-man-switches/active')
    .set('Authorization', 'Bearer alice-token');
  assert.equal(activeRes.status, 200);
  assert.equal(activeRes.body.timer.id, timerId);

  // 3. Non-owner Bob gets 403 on heartbeat/extend/checkin
  const bobHeartbeat = await request(app)
    .patch(`/api/dead-man-switches/${timerId}/heartbeat`)
    .set('Authorization', 'Bearer bob-token')
    .send({ encryptedLocation: 'E2EE_BOB' });
  assert.equal(bobHeartbeat.status, 403);

  // 4. Owner heartbeat updates ciphertext
  const hbRes = await request(app)
    .patch(`/api/dead-man-switches/${timerId}/heartbeat`)
    .set('Authorization', 'Bearer alice-token')
    .send({ encryptedLocation: 'E2EE_LOC_2' });
  assert.equal(hbRes.status, 200);
  assert.equal(hbRes.body.timer.encryptedLocation, 'E2EE_LOC_2');

  // 5. Extend +900s
  const prevExpiry = new Date(hbRes.body.timer.expiresAt).getTime();
  const extRes = await request(app)
    .post(`/api/dead-man-switches/${timerId}/extend`)
    .set('Authorization', 'Bearer alice-token')
    .send({ addSeconds: 900 });
  assert.equal(extRes.status, 200);
  assert.ok(new Date(extRes.body.timer.expiresAt).getTime() > prevExpiry);
  assert.equal(extRes.body.timer.durationSec, 1800);

  // 6. Check-in safe
  const checkinRes = await request(app)
    .post(`/api/dead-man-switches/${timerId}/checkin`)
    .set('Authorization', 'Bearer alice-token');
  assert.equal(checkinRes.status, 200);
  assert.equal(checkinRes.body.timer.status, 'checked_in');
  assert.ok(checkinRes.body.timer.resolvedAt);

  // Active is now null
  const afterCheckin = await request(app)
    .get('/api/dead-man-switches/active')
    .set('Authorization', 'Bearer alice-token');
  assert.equal(afterCheckin.body.timer, null);

  // 7. Arm second timer and cancel
  const arm2 = await request(app)
    .post('/api/dead-man-switches')
    .set('Authorization', 'Bearer alice-token')
    .send({ durationSec: 600, encryptedLocation: 'E2EE_LOC_3' });
  assert.equal(arm2.status, 201);

  const cancelRes = await request(app)
    .post(`/api/dead-man-switches/${arm2.body.timer.id}/cancel`)
    .set('Authorization', 'Bearer alice-token');
  assert.equal(cancelRes.status, 200);
  assert.equal(cancelRes.body.status, 'cancelled');
  assert.equal(cancelRes.body.timer.status, 'cancelled');
});

test('Server Watchdog (processExpiredTimers) triggers Zero-Knowledge SOS idempotently when phone goes offline', async () => {
  const repos = createMemoryRepositories();
  const socEmits = [];
  const userEmits = [];
  const fakeRealtime = {
    emitToSoc(event, payload) {
      socEmits.push({ event, payload });
    },
    emitToUsers(uids, event, payload) {
      userEmits.push({ uids, event, payload });
    },
  };
  const fcmCalls = [];
  const fakeFcm = {
    async sendSosNotification(args) {
      fcmCalls.push(args);
    },
  };
  const telemetry = createSecurityTelemetryService({ repos, realtime: fakeRealtime });
  const watchdog = createDeadManWatchdogService({
    repos,
    realtime: fakeRealtime,
    fcmService: fakeFcm,
    telemetry,
  });

  await repos.users.upsertProfile('alice_uid', {
    email: 'alice@family.vn',
    displayName: 'Alice Nguyen',
  });
  await repos.users.upsertProfile('bob_uid', {
    email: 'bob@family.vn',
    displayName: 'Bob Tran',
  });
  await makeFamily(repos, 'alice_uid', ['bob_uid']);
  await repos.users.saveFcmToken('bob_uid', 'fcm-bob-token');

  // Create armed timer that expires 5 seconds in the past (simulating dead battery/offline phone)
  const pastExpiry = new Date(Date.now() - 5000).toISOString();
  const armed = await repos.deadManSwitches.create({
    id: 'dms-expired-1',
    userId: 'alice_uid',
    durationSec: 900,
    gracePeriodSec: 60,
    expiresAt: pastExpiry,
    encryptedLocation: 'E2EE_PRE_DEPOSITED_LOC',
    encryptedNote: 'E2EE_PRE_DEPOSITED_NOTE',
    recipientKeys: { bob_uid: 'WRAPPED_KEY_FOR_BOB' },
  });

  // First sweep triggers SOS
  const firstRun = await watchdog.processExpiredTimers({ now: new Date() });
  assert.equal(firstRun.length, 1);
  const createdSos = firstRun[0].sosEvent;
  assert.equal(createdSos.triggerSource, 'dead_man_switch');
  assert.equal(createdSos.encryptedLocation, 'E2EE_PRE_DEPOSITED_LOC');
  assert.equal(createdSos.encryptedEvent, 'E2EE_PRE_DEPOSITED_NOTE');
  assert.deepEqual(createdSos.recipientKeys, { bob_uid: 'WRAPPED_KEY_FOR_BOB' });

  // Timer is now marked triggered with linked sosId
  const refreshedTimer = await repos.deadManSwitches.getById(armed.id);
  assert.equal(refreshedTimer.status, 'triggered');
  assert.equal(refreshedTimer.triggeredSosId, createdSos.sosId);

  // Family & SOC notifications dispatched (Zero-Knowledge)
  assert.ok(userEmits.some((e) => e.event === 'sos:updated' && e.uids.includes('bob_uid')));
  assert.equal(fcmCalls.length, 1);
  assert.deepEqual(fcmCalls[0].tokens, ['fcm-bob-token']);

  const socSos = socEmits.find((e) => e.event === 'soc:sos_alert');
  assert.ok(socSos);
  assert.equal(socSos.payload.triggerSource, 'dead_man_switch');
  assert.equal(socSos.payload.encryptedLocation, undefined);
  assert.equal(socSos.payload.encryptedEvent, undefined);

  const socSec = socEmits.find(
    (e) => e.event === 'soc:security_event' && e.payload.eventType === 'DEAD_MAN_TRIGGERED',
  );
  assert.ok(socSec);
  assert.equal(socSec.payload.severity, 'CRITICAL');

  // Second sweep MUST be strictly idempotent (zero duplicate SOS)
  const secondRun = await watchdog.processExpiredTimers({ now: new Date() });
  assert.equal(secondRun.length, 0);
});

test('Duress fake cancel & POST /api/sos-events triggerSource=duress_pin emit DURESS_SOS CRITICAL and appear in Admin SOC metadata', async () => {
  const repos = createMemoryRepositories();
  await makeFamily(repos, 'alice_uid', ['bob_uid']);
  const socEmits = [];
  const fakeRealtime = {
    emitToSoc(event, payload) {
      socEmits.push({ event, payload });
    },
    emitToUsers() {},
  };
  const telemetry = createSecurityTelemetryService({ repos, realtime: fakeRealtime });
  const app = createApp({
    repos,
    realtime: fakeRealtime,
    telemetryService: telemetry,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });

  await repos.users.upsertProfile('admin_uid', {
    email: 'admin@atbm.vn',
    displayName: 'SOC Admin',
    role: 'admin',
  });

  // 1. Arm timer, then invoke duress-fake-cancel
  const armRes = await request(app)
    .post('/api/dead-man-switches')
    .set('Authorization', 'Bearer alice-token')
    .send({
      durationSec: 900,
      encryptedLocation: 'E2EE_DURESS_LOC',
      encryptedNote: 'E2EE_DURESS_NOTE',
    });
  assert.equal(armRes.status, 201);

  const fakeCancelRes = await request(app)
    .post(`/api/dead-man-switches/${armRes.body.timer.id}/duress-fake-cancel`)
    .set('Authorization', 'Bearer alice-token')
    .send({ encryptedLocation: 'E2EE_DURESS_LOC_FRESH' });

  // Response camouflaged as normal cancellation
  assert.equal(fakeCancelRes.status, 200);
  assert.deepEqual(fakeCancelRes.body, { ok: true, status: 'cancelled' });

  // 2. Direct SOS with triggerSource = 'duress_pin'
  const duressSosRes = await request(app)
    .post('/api/sos-events')
    .set('Authorization', 'Bearer alice-token')
    .send({
      sosId: 'sos-direct-duress-1',
      senderName: 'Alice Nguyen',
      triggerSource: 'duress_pin',
      encryptedEvent: 'E2EE_EVT_DURESS',
      encryptedLocation: 'E2EE_LOC_DURESS',
      nonce: 'nonce-duress-1',
    });
  assert.equal(duressSosRes.status, 201);
  assert.equal(duressSosRes.body.event.triggerSource, 'duress_pin');

  // 3. Admin SOC sees triggerSource metadata & DURESS_SOS CRITICAL events without any ciphertext
  const adminSos = await request(app)
    .get('/api/admin/sos-events')
    .set('Authorization', 'Bearer admin-token');
  assert.equal(adminSos.status, 200);
  assert.equal(adminSos.body.events.length, 2);
  for (const item of adminSos.body.events) {
    assert.equal(item.triggerSource, 'duress_pin');
    assert.equal(item.encryptedEvent, undefined);
    assert.equal(item.encryptedLocation, undefined);
  }

  const duressEvents = socEmits.filter(
    (e) => e.event === 'soc:security_event' && e.payload.eventType === 'DURESS_SOS',
  );
  assert.equal(duressEvents.length, 2);
  assert.equal(duressEvents[0].payload.severity, 'CRITICAL');
});

test('postgresRepositories.deadManSwitches executes parameterized SQL safely', async () => {
  const queries = [];
  const fakeDb = {
    async query(sql, params = []) {
      queries.push({ sql, params });
      if (sql.includes('RETURNING *') || sql.includes('FROM dead_man_switches')) {
        return [
          {
            id: 'dms-pg-1',
            family_id: 'fam-pg-1',
            user_id: 'alice_uid',
            status: 'armed',
            duration_sec: 900,
            grace_period_sec: 60,
            expires_at: new Date(),
            encrypted_location: 'E2EE_LOC',
            encrypted_note: 'E2EE_NOTE',
            recipient_keys_json: { bob_uid: 'KEY' },
            triggered_sos_id: null,
            created_at: new Date(),
            updated_at: new Date(),
            resolved_at: null,
          },
        ];
      }
      return [];
    },
    async withTransaction(fn) {
      return fn(this);
    },
  };

  const pgRepos = createPostgresRepositories(fakeDb);
  const created = await pgRepos.deadManSwitches.create({
    id: 'dms-pg-1',
    familyId: 'fam-pg-1',
    userId: 'alice_uid',
    durationSec: 900,
    expiresAt: new Date(Date.now() + 900000).toISOString(),
    encryptedLocation: 'E2EE_LOC',
    encryptedNote: 'E2EE_NOTE',
    recipientKeys: { bob_uid: 'KEY' },
  });
  assert.equal(created.id, 'dms-pg-1');
  assert.equal(created.status, 'armed');

  await pgRepos.deadManSwitches.listExpiredArmed({ now: new Date() });
  await pgRepos.deadManSwitches.claimAndTrigger('dms-pg-1', 'sos-pg-1');

  assert.ok(queries.some((q) => q.sql.includes('INSERT INTO dead_man_switches')));
  assert.ok(queries.some((q) => q.sql.includes("WHERE id = $1 AND status = 'armed'")));
});

test('TEST 29 & 30 (Backend): GET /api/dead-man-switches/:id/status enforces owner-only RBAC, minimal Zero-Knowledge fields, exact terminal statuses, and Duress PIN camouflage', async () => {
  const repos = createMemoryRepositories();
  await makeFamily(repos, 'alice_uid', ['bob_uid']);
  const watchdog = createDeadManWatchdogService({ repos });
  const app = createApp({
    repos,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });

  // 1. Arm timer A -> status returns armed with minimal fields (NO ciphertext/recipientKeys)
  const armA = await request(app)
    .post('/api/dead-man-switches')
    .set('Authorization', 'Bearer alice-token')
    .send({
      durationSec: 900,
      gracePeriodSec: 60,
      encryptedLocation: 'SECRET_E2EE_LOC_A',
      encryptedNote: 'SECRET_E2EE_NOTE_A',
      recipientKeys: { bob_uid: 'SECRET_WRAPPED_KEY' },
    });
  assert.equal(armA.status, 201);
  const timerAId = armA.body.timer.id;

  const ownerArmed = await request(app)
    .get(`/api/dead-man-switches/${timerAId}/status`)
    .set('Authorization', 'Bearer alice-token');
  assert.equal(ownerArmed.status, 200);
  assert.equal(ownerArmed.body.timer.id, timerAId);
  assert.equal(ownerArmed.body.timer.status, 'armed');
  assert.equal(ownerArmed.body.timer.encryptedLocation, undefined);
  assert.equal(ownerArmed.body.timer.encryptedNote, undefined);
  assert.equal(ownerArmed.body.timer.recipientKeys, undefined);
  assert.equal(ownerArmed.body.timer.trustCircleKeys, undefined);
  assert.ok(ownerArmed.body.serverNow);

  // TEST 29: Non-owner Bob MUST receive 403 FORBIDDEN; unknown ID returns 404
  const bobRead = await request(app)
    .get(`/api/dead-man-switches/${timerAId}/status`)
    .set('Authorization', 'Bearer bob-token');
  assert.equal(bobRead.status, 403);
  assert.equal(bobRead.body.error, 'FORBIDDEN');

  const missingRead = await request(app)
    .get('/api/dead-man-switches/dms_non_existent/status')
    .set('Authorization', 'Bearer alice-token');
  assert.equal(missingRead.status, 404);

  // 2. Check-in A -> status returns checked_in
  await request(app)
    .post(`/api/dead-man-switches/${timerAId}/checkin`)
    .set('Authorization', 'Bearer alice-token')
    .expect(200);
  const afterCheckin = await request(app)
    .get(`/api/dead-man-switches/${timerAId}/status`)
    .set('Authorization', 'Bearer alice-token');
  assert.equal(afterCheckin.status, 200);
  assert.equal(afterCheckin.body.timer.status, 'checked_in');

  // 3. Arm timer B -> normal watchdog expiry -> status returns triggered + triggeredSosId
  const pastExpiry = new Date(Date.now() - 5000).toISOString();
  const expiredB = await repos.deadManSwitches.create({
    id: 'dms-status-triggered-b',
    familyId: await repos.families.resolveFamilyId('alice_uid', null),
    userId: 'alice_uid',
    durationSec: 60,
    gracePeriodSec: 30,
    expiresAt: pastExpiry,
    encryptedLocation: 'SECRET_LOC_B',
  });
  await watchdog.processExpiredTimers({ now: new Date() });

  const afterTrigger = await request(app)
    .get(`/api/dead-man-switches/${expiredB.id}/status`)
    .set('Authorization', 'Bearer alice-token');
  assert.equal(afterTrigger.status, 200);
  assert.equal(afterTrigger.body.timer.status, 'triggered');
  assert.ok(afterTrigger.body.timer.triggeredSosId);
  assert.equal(afterTrigger.body.timer.encryptedLocation, undefined);

  // 4. TEST 30: Arm timer C -> duress-fake-cancel -> status MUST camouflage as 'cancelled' with NO triggeredSosId!
  const armC = await request(app)
    .post('/api/dead-man-switches')
    .set('Authorization', 'Bearer alice-token')
    .send({ durationSec: 900, encryptedLocation: 'SECRET_DURESS_LOC_C' });
  assert.equal(armC.status, 201);
  const timerCId = armC.body.timer.id;

  const duressRes = await request(app)
    .post(`/api/dead-man-switches/${timerCId}/duress-fake-cancel`)
    .set('Authorization', 'Bearer alice-token')
    .send({ encryptedLocation: 'SECRET_DURESS_LOC_C_LIVE' });
  assert.equal(duressRes.status, 200);
  assert.deepEqual(duressRes.body, { ok: true, status: 'cancelled' });

  // Internally DB timer is triggered with duress SOS, but status endpoint MUST camouflage as cancelled
  const internalC = await repos.deadManSwitches.getById(timerCId);
  assert.equal(internalC.status, 'triggered');

  const statusC = await request(app)
    .get(`/api/dead-man-switches/${timerCId}/status`)
    .set('Authorization', 'Bearer alice-token');
  assert.equal(statusC.status, 200);
  assert.equal(statusC.body.timer.id, timerCId);
  assert.equal(statusC.body.timer.status, 'cancelled');
  assert.equal(statusC.body.timer.triggeredSosId, undefined);
  assert.equal(statusC.body.timer.encryptedLocation, undefined);
  assert.equal(JSON.stringify(statusC.body).includes('duress'), false);
});
