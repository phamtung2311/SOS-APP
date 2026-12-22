import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { createRealtimeHub } from '../src/realtime/socket.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { makeFamily } from './helpers/family.js';
import { createPostgresRepositories } from '../src/repositories/postgresRepositories.js';

const TOKENS = {
  'token-admin': { uid: 'AdminUid00000000000001', email: 'admin@atbm.vn', name: 'SOC Admin' },
  'token-alice': { uid: 'AliceUid00000000000001', email: 'alice@example.com', name: 'Alice' },
  'token-bob': { uid: 'BobUid0000000000000002', email: 'bob@example.com', name: 'Bob' },
};

const tokenVerifier = async (token) => {
  const user = TOKENS[token];
  if (!user) throw new Error('Invalid token');
  return user;
};

function setupApp({ enableRateLimit = false, sosRateLimitOptions } = {}) {
  const repos = createMemoryRepositories();
  const emitted = [];
  const realtime = {
    emitToUser(uid, event, payload) {
      emitted.push({ target: `user:${uid}`, event, payload });
    },
    emitToUsers(uids, event, payload) {
      for (const u of new Set(uids.filter(Boolean))) {
        emitted.push({ target: `user:${u}`, event, payload });
      }
    },
    emitToRoom(room, event, payload) {
      emitted.push({ target: room, event, payload });
    },
    emitToSoc(event, payload) {
      emitted.push({ target: 'soc:monitor', event, payload });
    },
    emitDeviceCommand(targetUid, command) {
      emitted.push({ target: `user:${targetUid}`, event: 'device:command', payload: command });
    },
  };
  const app = createApp({
    repos,
    realtime,
    tokenVerifier,
    enableRateLimit,
    sosRateLimitOptions,
  });
  return { app, repos, emitted };
}

test('Regular user calling /api/admin/* is blocked with 403 FORBIDDEN_ROLE', async () => {
  const { app } = setupApp();

  const endpoints = [
    ['get', '/api/admin/overview'],
    ['get', '/api/admin/security-events'],
    ['get', '/api/admin/sos-events'],
    ['get', '/api/admin/devices'],
    ['post', '/api/admin/users/BobUid0000000000000002/lock'],
    ['post', '/api/admin/users/BobUid0000000000000002/unlock'],
    ['post', '/api/admin/devices/BobUid0000000000000002/remote-wipe'],
  ];

  for (const [method, endpoint] of endpoints) {
    const res = await request(app)[method](endpoint)
      .set('Authorization', 'Bearer token-alice')
      .send({});
    assert.equal(res.status, 403, `Expected 403 on ${method.toUpperCase()} ${endpoint}`);
    assert.equal(res.body.error, 'FORBIDDEN_ROLE');
  }
});

test('Admin can query /overview, /security-events, /sos-events with strict Zero-Knowledge invariant', async () => {
  const { app, repos, emitted } = setupApp();
  await makeFamily(repos, 'AliceUid00000000000001', ['BobUid0000000000000002']);

  await repos.users.upsertProfile('AliceUid00000000000001', {
    email: 'alice@example.com',
    displayName: 'Alice',
  });
  await repos.users.upsertProfile('AdminUid00000000000001', {
    email: 'admin@atbm.vn',
    displayName: 'SOC Admin',
  });

  // Alice creates an encrypted SOS event
  const sosRes = await request(app)
    .post('/api/sos-events')
    .set('Authorization', 'Bearer token-alice')
    .send({
      sosId: 'sos-zk-soc-1',
      senderName: 'Alice',
      encryptedEvent: 'SECRET_CIPHERTEXT_EVENT_BLOB',
      encryptedLocation: 'SECRET_CIPHERTEXT_LOCATION_BLOB',
      encryptedAudio: 'SECRET_CIPHERTEXT_AUDIO_BLOB',
      audioDurationSec: 15,
      nonce: 'nonce-zk-1',
    });
  assert.equal(sosRes.status, 201);

  // Realtime soc:sos_alert emitted to soc:monitor must be Zero-Knowledge
  const socSosAlert = emitted.find(
    (e) => e.target === 'soc:monitor' && e.event === 'soc:sos_alert',
  );
  assert.ok(socSosAlert, 'Expected soc:sos_alert emission to soc:monitor');
  assert.equal(socSosAlert.payload.sosId, 'sos-zk-soc-1');
  assert.equal(socSosAlert.payload.hasAudio, true);
  assert.equal(socSosAlert.payload.encryptedEvent, undefined);
  assert.equal(socSosAlert.payload.encryptedLocation, undefined);
  assert.equal(socSosAlert.payload.encryptedAudio, undefined);

  // Admin queries /api/admin/sos-events
  const adminSosRes = await request(app)
    .get('/api/admin/sos-events?status=active')
    .set('Authorization', 'Bearer token-admin');
  assert.equal(adminSosRes.status, 200);
  assert.equal(adminSosRes.body.events.length, 1);
  const sosMeta = adminSosRes.body.events[0];
  assert.equal(sosMeta.sosId, 'sos-zk-soc-1');
  assert.equal(sosMeta.senderUid, 'AliceUid00000000000001');
  assert.equal(sosMeta.status, 'active');
  assert.equal(sosMeta.hasAudio, true);
  // Zero-Knowledge: neither ciphertext nor decrypted coordinates leak to Admin SOC
  const rawJson = JSON.stringify(sosMeta);
  assert.ok(!rawJson.includes('SECRET_CIPHERTEXT'));
  assert.equal(sosMeta.encryptedEvent, undefined);
  assert.equal(sosMeta.encryptedLocation, undefined);
  assert.equal(sosMeta.encryptedAudio, undefined);
  assert.equal(sosMeta.lat, undefined);
  assert.equal(sosMeta.lng, undefined);

  // Admin queries /api/admin/overview
  const overviewRes = await request(app)
    .get('/api/admin/overview')
    .set('Authorization', 'Bearer token-admin');
  assert.equal(overviewRes.status, 200);
  assert.equal(overviewRes.body.overview.totalUsers, 3); // Alice + Bob (gia đình) + Admin
  assert.equal(overviewRes.body.overview.activeSosCount, 1);
  assert.equal(overviewRes.body.overview.totalDevices, 0);
  assert.equal(typeof overviewRes.body.overview.securityEvents24h.total, 'number');

  // Admin queries /api/admin/security-events
  const secEventsRes = await request(app)
    .get('/api/admin/security-events')
    .set('Authorization', 'Bearer token-admin');
  assert.equal(secEventsRes.status, 200);
  assert.ok(Array.isArray(secEventsRes.body.events));
});

test('Registering device with frida: true automatically creates CRITICAL FRIDA_DETECTED event', async () => {
  const { app, emitted } = setupApp();

  const regRes = await request(app)
    .post('/api/devices/register')
    .set('Authorization', 'Bearer token-alice')
    .send({
      deviceId: 'dev-alice-pixel-9',
      deviceName: 'Pixel 9 Pro',
      platform: 'android',
      appVersion: '1.0.0',
      publicKeyFingerprint: 'AA:BB:CC:DD:EE:FF:00:11',
      raspFlags: {
        rooted: false,
        frida: true,
        debugger: false,
        tampered: false,
        emulator: false,
      },
    });

  assert.equal(regRes.status, 200);
  assert.equal(regRes.body.device.deviceId, 'dev-alice-pixel-9');
  assert.equal(regRes.body.device.raspFlags.frida, true);
  assert.ok(
    regRes.body.alertsTriggered.some(
      (a) => a.eventType === 'FRIDA_DETECTED' && a.severity === 'CRITICAL',
    ),
  );

  // Verify persisted in /api/admin/security-events
  const eventsRes = await request(app)
    .get('/api/admin/security-events?severity=CRITICAL&eventType=FRIDA_DETECTED')
    .set('Authorization', 'Bearer token-admin');
  assert.equal(eventsRes.status, 200);
  assert.equal(eventsRes.body.events.length, 1);
  assert.equal(eventsRes.body.events[0].deviceId, 'dev-alice-pixel-9');
  assert.equal(eventsRes.body.events[0].uid, 'AliceUid00000000000001');

  // Verify emitted to soc:monitor
  assert.ok(
    emitted.some(
      (e) =>
        e.target === 'soc:monitor' &&
        e.event === 'soc:security_event' &&
        e.payload.eventType === 'FRIDA_DETECTED' &&
        e.payload.severity === 'CRITICAL',
    ),
  );

  // Verify overview counts compromised device
  const overviewRes = await request(app)
    .get('/api/admin/overview')
    .set('Authorization', 'Bearer token-admin');
  assert.equal(overviewRes.status, 200);
  assert.equal(overviewRes.body.overview.totalDevices, 1);
  assert.equal(overviewRes.body.overview.compromisedDevices, 1);
  assert.equal(overviewRes.body.overview.securityEvents24h.bySeverity.CRITICAL, 1);
  assert.equal(overviewRes.body.overview.securityEvents24h.byType.FRIDA_DETECTED, 1);
});

test('Replayed SOS nonce automatically creates HIGH REPLAY_BLOCKED event in security_events', async () => {
  const { app, repos, emitted } = setupApp();
  await makeFamily(repos, 'AliceUid00000000000001', ['BobUid0000000000000002']);

  const first = await request(app)
    .post('/api/sos-events')
    .set('Authorization', 'Bearer token-alice')
    .send({
      sosId: 'sos-replay-soc-1',
      encryptedEvent: 'cipher-evt-1',
      encryptedLocation: 'cipher-loc-1',
      nonce: 'dup-nonce-soc-123',
    });
  assert.equal(first.status, 201);

  const replay = await request(app)
    .post('/api/sos-events')
    .set('Authorization', 'Bearer token-alice')
    .send({
      sosId: 'sos-replay-soc-2',
      encryptedEvent: 'cipher-evt-2',
      encryptedLocation: 'cipher-loc-2',
      nonce: 'dup-nonce-soc-123',
    });
  assert.equal(replay.status, 409);
  assert.equal(replay.body.error, 'DUPLICATE_SOS_NONCE');

  const secRes = await request(app)
    .get('/api/admin/security-events?eventType=REPLAY_BLOCKED')
    .set('Authorization', 'Bearer token-admin');
  assert.equal(secRes.status, 200);
  assert.equal(secRes.body.events.length, 1);
  assert.equal(secRes.body.events[0].severity, 'HIGH');
  assert.equal(secRes.body.events[0].uid, 'AliceUid00000000000001');

  assert.ok(
    emitted.some(
      (e) =>
        e.target === 'soc:monitor' &&
        e.event === 'soc:security_event' &&
        e.payload.eventType === 'REPLAY_BLOCKED',
    ),
  );
});

test('End-to-end Remote Wipe flow: Admin sends -> device polls pending -> device ACKs -> status wiped + REMOTE_WIPE_ACK logged', async () => {
  const { app, emitted } = setupApp();

  // 1. Bob registers device
  const regRes = await request(app)
    .post('/api/devices/register')
    .set('Authorization', 'Bearer token-bob')
    .send({
      deviceId: 'dev-bob-s24',
      deviceName: 'Galaxy S24',
      platform: 'android',
      appVersion: '1.0.0',
    });
  assert.equal(regRes.status, 200);
  assert.equal(regRes.body.device.status, 'active');

  // 2. Admin issues Remote Wipe command
  const wipeRes = await request(app)
    .post('/api/admin/devices/BobUid0000000000000002/remote-wipe')
    .set('Authorization', 'Bearer token-admin')
    .send({
      deviceId: 'dev-bob-s24',
      reason: 'Lost device reported by family',
    });
  assert.equal(wipeRes.status, 201);
  const cmdId = wipeRes.body.command.commandId;
  assert.equal(wipeRes.body.command.commandType, 'REMOTE_WIPE');
  assert.equal(wipeRes.body.command.status, 'pending');

  // Realtime device:command pushed to Bob
  assert.ok(
    emitted.some(
      (e) =>
        e.target === 'user:BobUid0000000000000002' &&
        e.event === 'device:command' &&
        e.payload.commandId === cmdId,
    ),
  );

  // Device status is now wipe_pending
  const myDevicesBefore = await request(app)
    .get('/api/devices/me')
    .set('Authorization', 'Bearer token-bob');
  assert.equal(myDevicesBefore.status, 200);
  assert.equal(myDevicesBefore.body.devices[0].status, 'wipe_pending');

  // 3. Device polls pending commands
  const pendingRes = await request(app)
    .get('/api/devices/commands/pending?deviceId=dev-bob-s24')
    .set('Authorization', 'Bearer token-bob');
  assert.equal(pendingRes.status, 200);
  assert.equal(pendingRes.body.commands.length, 1);
  assert.equal(pendingRes.body.commands[0].commandId, cmdId);

  // Another user (Alice) cannot ACK Bob's command
  const aliceAck = await request(app)
    .post(`/api/devices/commands/${cmdId}/ack`)
    .set('Authorization', 'Bearer token-alice')
    .send({ deviceId: 'dev-bob-s24' });
  assert.equal(aliceAck.status, 403);

  // 4. Bob's device ACKs after wiping local Keystore & SQLite
  const ackRes = await request(app)
    .post(`/api/devices/commands/${cmdId}/ack`)
    .set('Authorization', 'Bearer token-bob')
    .send({ deviceId: 'dev-bob-s24' });
  assert.equal(ackRes.status, 200);
  assert.equal(ackRes.body.command.status, 'acknowledged');
  assert.ok(ackRes.body.command.acknowledgedAt);

  // Pending commands list is now empty
  const pendingAfter = await request(app)
    .get('/api/devices/commands/pending?deviceId=dev-bob-s24')
    .set('Authorization', 'Bearer token-bob');
  assert.equal(pendingAfter.status, 200);
  assert.equal(pendingAfter.body.commands.length, 0);

  // Device status transitioned to wiped
  const adminDevicesRes = await request(app)
    .get('/api/admin/devices')
    .set('Authorization', 'Bearer token-admin');
  assert.equal(adminDevicesRes.status, 200);
  const bobDev = adminDevicesRes.body.devices.find((d) => d.deviceId === 'dev-bob-s24');
  assert.equal(bobDev.status, 'wiped');

  // Both REMOTE_WIPE_SENT and REMOTE_WIPE_ACK are logged in security_events
  const sentLogs = await request(app)
    .get('/api/admin/security-events?eventType=REMOTE_WIPE_SENT')
    .set('Authorization', 'Bearer token-admin');
  assert.equal(sentLogs.body.events.length, 1);

  const ackLogs = await request(app)
    .get('/api/admin/security-events?eventType=REMOTE_WIPE_ACK')
    .set('Authorization', 'Bearer token-admin');
  assert.equal(ackLogs.body.events.length, 1);
  assert.equal(ackLogs.body.events[0].deviceId, 'dev-bob-s24');
});

test('Locking an account blocks user API access with 403 ACCOUNT_LOCKED and prevents admin self-lock', async () => {
  const { app } = setupApp();

  // Admin cannot lock themselves
  const selfLock = await request(app)
    .post('/api/admin/users/AdminUid00000000000001/lock')
    .set('Authorization', 'Bearer token-admin')
    .send({ reason: 'mistake' });
  assert.equal(selfLock.status, 400);
  assert.equal(selfLock.body.error, 'CANNOT_LOCK_SELF');

  // Alice works normally before lock
  const beforeLock = await request(app)
    .get('/api/devices/me')
    .set('Authorization', 'Bearer token-alice');
  assert.equal(beforeLock.status, 200);

  // Admin locks Alice
  const lockRes = await request(app)
    .post('/api/admin/users/AliceUid00000000000001/lock')
    .set('Authorization', 'Bearer token-admin')
    .send({ reason: 'Compromised credentials' });
  assert.equal(lockRes.status, 200);
  assert.equal(lockRes.body.user.accountStatus, 'locked');

  // Alice is now blocked with 403 ACCOUNT_LOCKED on every API route
  const blockedRes = await request(app)
    .get('/api/devices/me')
    .set('Authorization', 'Bearer token-alice');
  assert.equal(blockedRes.status, 403);
  assert.equal(blockedRes.body.error, 'ACCOUNT_LOCKED');

  // ACCOUNT_LOCKED event recorded
  const lockEvents = await request(app)
    .get('/api/admin/security-events?eventType=ACCOUNT_LOCKED')
    .set('Authorization', 'Bearer token-admin');
  assert.equal(lockEvents.body.events.length, 1);

  // Admin unlocks Alice -> Alice can access API again
  const unlockRes = await request(app)
    .post('/api/admin/users/AliceUid00000000000001/unlock')
    .set('Authorization', 'Bearer token-admin');
  assert.equal(unlockRes.status, 200);
  assert.equal(unlockRes.body.user.accountStatus, 'active');

  const afterUnlock = await request(app)
    .get('/api/devices/me')
    .set('Authorization', 'Bearer token-alice');
  assert.equal(afterUnlock.status, 200);
});

test('POST /api/security-events enforces strict whitelist and rejects sensitive Zero-Knowledge keys', async () => {
  const { app } = setupApp();

  // Valid client report
  const okRes = await request(app)
    .post('/api/security-events')
    .set('Authorization', 'Bearer token-alice')
    .send({
      deviceId: 'dev-alice-1',
      eventType: 'FAKE_GPS',
      severity: 'HIGH',
      metadata: { provider: 'fused', mockFlag: true },
    });
  assert.equal(okRes.status, 201);
  assert.equal(okRes.body.event.eventType, 'FAKE_GPS');

  // Forbidden sensitive keys (lat/lng/plaintext/privateKey) -> 400 ZERO_KNOWLEDGE_VIOLATION
  for (const badPayload of [
    { eventType: 'FAKE_GPS', severity: 'HIGH', metadata: { lat: 21.0285, lng: 105.8542 } },
    { eventType: 'DURESS_SOS', severity: 'CRITICAL', metadata: { plaintext: 'help me' } },
    { eventType: 'BRUTE_FORCE', severity: 'HIGH', metadata: { nested: { privateKey: 'abc' } } },
  ]) {
    const res = await request(app)
      .post('/api/security-events')
      .set('Authorization', 'Bearer token-alice')
      .send(badPayload);
    assert.equal(res.status, 400);
    assert.equal(res.body.error, 'ZERO_KNOWLEDGE_VIOLATION');
  }

  // Non-whitelisted client event type (e.g., REMOTE_WIPE_SENT is server-only)
  const invalidType = await request(app)
    .post('/api/security-events')
    .set('Authorization', 'Bearer token-alice')
    .send({
      eventType: 'REMOTE_WIPE_SENT',
      severity: 'HIGH',
    });
  assert.equal(invalidType.status, 400);
  assert.equal(invalidType.body.error, 'INVALID_EVENT_TYPE');
});

test('Demo admin token demo:admin_soc can access /api/admin/overview when ALLOW_DEMO_AUTH is active', async () => {
  const prev = process.env.ALLOW_DEMO_AUTH;
  process.env.ALLOW_DEMO_AUTH = 'true';
  try {
    const { app } = setupApp();
    const res = await request(app)
      .get('/api/admin/overview')
      .set('Authorization', 'Bearer demo:admin_soc');
    assert.equal(res.status, 200);
    assert.ok(res.body.overview);
  } finally {
    if (prev === undefined) delete process.env.ALLOW_DEMO_AUTH;
    else process.env.ALLOW_DEMO_AUTH = prev;
  }
});

test('Realtime Socket.IO hub exposes emitToSoc and emitDeviceCommand helpers', async () => {
  const server = http.createServer();
  const repos = createMemoryRepositories();
  const hub = createRealtimeHub({ server, repos, tokenVerifier });
  assert.equal(typeof hub.emitToSoc, 'function');
  assert.equal(typeof hub.emitDeviceCommand, 'function');
  hub.io?.close();
});

test('postgresRepositories exposes parameterized SOC methods (devices, securityEvents, remoteCommands, sos metadata)', async () => {
  const queries = [];
  const mockDb = {
    async ping() {
      return true;
    },
    async query(sql, params) {
      queries.push({ sql, params });
      if (/FROM user_devices/i.test(sql) && /COUNT/i.test(sql)) {
        return [{ total: 3, flagged: 1 }];
      }
      if (/INSERT INTO user_devices/i.test(sql)) {
        return [{
          device_id: params[0],
          uid: params[1],
          device_name: params[2],
          platform: params[3],
          app_version: params[4],
          public_key_fingerprint: params[5],
          signing_public_key_spki: params[6],
          signing_key_fingerprint: params[7],
          is_rooted: params[8],
          rasp_flags_json: JSON.parse(params[9]),
          status: params[10],
          last_ip: params[11],
          last_seen_at: new Date().toISOString(),
          created_at: new Date().toISOString(),
        }];
      }
      if (/INSERT INTO security_events/i.test(sql)) {
        return [{
          event_id: params[0],
          uid: params[1],
          device_id: params[2],
          event_type: params[3],
          severity: params[4],
          ip_address: params[5],
          metadata_json: JSON.parse(params[6]),
          created_at: new Date().toISOString(),
        }];
      }
      if (/INSERT INTO remote_commands/i.test(sql)) {
        return [{
          command_id: params[0],
          target_uid: params[1],
          target_device_id: params[2],
          issued_by_uid: params[3],
          command_type: params[4],
          status: params[5],
          reason: params[6],
          created_at: new Date().toISOString(),
          acknowledged_at: null,
        }];
      }
      if (/FROM v_soc_sos_metadata/i.test(sql)) {
        return [{
          sos_id: 'sos-pg-1',
          family_id: 'fam-pg-1',
          sender_uid: 'AliceUid',
          sender_name: 'Alice',
          status: 'active',
          has_audio: true,
          audio_duration_sec: 15,
          created_at: new Date().toISOString(),
          updated_at: new Date().toISOString(),
          resolved_at: null,
        }];
      }
      return [];
    },
    async withTransaction(fn) {
      return fn(mockDb);
    },
  };

  const pgRepos = createPostgresRepositories(mockDb);
  const dev = await pgRepos.devices.upsertDevice({
    deviceId: 'pg-dev-1',
    uid: 'AliceUid',
    raspFlags: { frida: true },
  });
  assert.equal(dev.deviceId, 'pg-dev-1');
  assert.equal(dev.raspFlags.frida, true);

  const stats = await pgRepos.devices.getStats();
  assert.deepEqual(stats, { totalDevices: 3, rootedOrFlaggedDevices: 1 });

  const sec = await pgRepos.securityEvents.create({
    eventId: 'sec-pg-1',
    uid: 'AliceUid',
    eventType: 'FRIDA_DETECTED',
    severity: 'CRITICAL',
    metadata: { source: 'test' },
  });
  assert.equal(sec.eventId, 'sec-pg-1');

  const cmd = await pgRepos.remoteCommands.create({
    commandId: 'cmd-pg-1',
    targetUid: 'AliceUid',
    issuedByUid: 'AdminUid',
    commandType: 'REMOTE_WIPE',
  });
  assert.equal(cmd.commandId, 'cmd-pg-1');

  const sosMeta = await pgRepos.sosEvents.listAllMetadata({ status: 'active', limit: 10 });
  assert.equal(sosMeta.length, 1);
  assert.equal(sosMeta[0].sosId, 'sos-pg-1');
  assert.equal(sosMeta[0].encryptedEvent, undefined);
});

test('GET /api/users/me returns role/accountStatus and Admin can list users & issue REVOKE_SESSION', async () => {
  const { app, repos, emitted } = setupApp();

  await repos.users.upsertProfile('AliceUid00000000000001', {
    email: 'alice@example.com',
    displayName: 'Alice',
  });

  const meAlice = await request(app)
    .get('/api/users/me')
    .set('Authorization', 'Bearer token-alice');
  assert.equal(meAlice.status, 200);
  assert.equal(meAlice.body.user.role, 'user');
  assert.equal(meAlice.body.user.accountStatus, 'active');

  const meAdmin = await request(app)
    .get('/api/users/me')
    .set('Authorization', 'Bearer token-admin');
  assert.equal(meAdmin.status, 200);
  assert.equal(meAdmin.body.user.role, 'admin');

  await request(app)
    .post('/api/devices/register')
    .set('Authorization', 'Bearer token-alice')
    .send({
      deviceId: 'dev-alice-revoke-1',
      deviceName: 'Pixel 8',
      platform: 'android',
    });

  const revokeRes = await request(app)
    .post('/api/admin/devices/AliceUid00000000000001/revoke-session')
    .set('Authorization', 'Bearer token-admin')
    .send({ deviceId: 'dev-alice-revoke-1', reason: 'Suspicious login' });
  assert.equal(revokeRes.status, 201);
  assert.equal(revokeRes.body.command.commandType, 'REVOKE_SESSION');

  assert.ok(
    emitted.some(
      (e) =>
        e.target === 'user:AliceUid00000000000001' &&
        e.event === 'device:command' &&
        e.payload.commandType === 'REVOKE_SESSION',
    ),
  );

  const devicesRes = await request(app)
    .get('/api/admin/devices')
    .set('Authorization', 'Bearer token-admin');
  assert.equal(devicesRes.status, 200);
  const dev = devicesRes.body.devices.find((d) => d.deviceId === 'dev-alice-revoke-1');
  assert.equal(dev.status, 'revoked');
  assert.equal(dev.ownerEmail, 'alice@example.com');
  assert.equal(dev.lastCommand.commandType, 'REVOKE_SESSION');

  const usersRes = await request(app)
    .get('/api/admin/users')
    .set('Authorization', 'Bearer token-admin');
  assert.equal(usersRes.status, 200);
  assert.ok(usersRes.body.users.some((u) => u.uid === 'AliceUid00000000000001'));
});
