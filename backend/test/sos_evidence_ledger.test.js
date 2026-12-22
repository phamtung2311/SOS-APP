import test from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { makeFamily } from './helpers/family.js';
import { createPostgresRepositories } from '../src/repositories/postgresRepositories.js';
import { createSecurityTelemetryService } from '../src/services/securityTelemetryService.js';
import { createDeadManWatchdogService } from '../src/services/deadManWatchdogService.js';
import {
  GENESIS_PREV_HASH,
  computeEntryHash,
  computePayloadHash,
  verifyEvidenceChain,
} from '../src/services/evidenceLedgerService.js';

function makeFakeVerifier() {
  return async (token) => {
    if (token === 'alice-token') {
      return { uid: 'alice_uid', email: 'alice@family.vn', name: 'Alice Nguyen' };
    }
    if (token === 'bob-token') {
      return { uid: 'bob_uid', email: 'bob@family.vn', name: 'Bob Tran' };
    }
    if (token === 'eve-token') {
      return { uid: 'eve_uid', email: 'eve@outside.vn', name: 'Eve Stranger' };
    }
    if (token === 'admin-token') {
      return { uid: 'admin_uid', email: 'admin@atbm.vn', name: 'SOC Admin' };
    }
    throw new Error('INVALID_TOKEN');
  };
}

function generateDeviceP256Identity() {
  const { privateKey, publicKey } = crypto.generateKeyPairSync('ec', {
    namedCurve: 'prime256v1',
  });
  const spkiDer = publicKey.export({ format: 'der', type: 'spki' });
  const spkiBase64 = spkiDer.toString('base64');
  const fingerprint = crypto.createHash('sha256').update(spkiDer).digest('hex');
  return { privateKey, publicKey, spkiBase64, fingerprint };
}

function signEntry({
  identity,
  sosId,
  seq,
  eventType,
  senderUid,
  deviceId,
  capturedAt,
  encryptedEvent = '',
  encryptedLocation = '',
  encryptedAudio = '',
  triggerSource = 'manual',
  prevHash = GENESIS_PREV_HASH,
}) {
  const payloadHash = computePayloadHash({
    encryptedEvent,
    encryptedLocation,
    encryptedAudio,
    triggerSource,
  });
  const entryHash = computeEntryHash({
    sosId,
    seq,
    eventType,
    senderUid,
    deviceId,
    capturedAt,
    payloadHash,
    prevHash,
  });
  const sigBuf = crypto.sign('sha256', Buffer.from(entryHash, 'utf8'), {
    key: identity.privateKey,
    dsaEncoding: 'ieee-p1363',
  });
  assert.equal(sigBuf.length, 64, 'IEEE P1363 P-256 signature must be exact 64 bytes');
  return {
    sosId,
    seq,
    eventType,
    senderUid,
    deviceId,
    capturedAt,
    payloadHash,
    prevHash,
    entryHash,
    signature: sigBuf.toString('base64'),
    signingPublicKeySpki: identity.spkiBase64,
    signingKeyFingerprint: identity.fingerprint,
  };
}

test('SOS Evidence Ledger: 3-link ECDSA P-256 IEEE P1363 chain verifies valid & respects Family/Admin Zero-Knowledge RBAC', async () => {
  const repos = createMemoryRepositories();
  await repos.users.upsertProfile('alice_uid', {
    email: 'alice@family.vn',
    displayName: 'Alice Nguyen',
  });
  await repos.users.upsertProfile('bob_uid', {
    email: 'bob@family.vn',
    displayName: 'Bob Tran',
  });
  await repos.users.upsertProfile('admin_uid', {
    email: 'admin@atbm.vn',
    displayName: 'SOC Admin',
  });
  await repos.users.setRole('admin_uid', 'admin');
  await makeFamily(repos, 'alice_uid', ['bob_uid']);

  const emittedSocAlerts = [];
  const realtime = {
    emitToUsers() {},
    emitToSoc(event, payload) {
      if (event === 'soc:sos_alert') emittedSocAlerts.push(payload);
    },
  };
  const telemetry = createSecurityTelemetryService({ repos, realtime });
  const app = createApp({
    repos,
    realtime,
    telemetryService: telemetry,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });

  const deviceKey = generateDeviceP256Identity();
  const deviceId = 'android-keystore-dev-01';

  // 1. Register device with ECDSA P-256 SPKI
  const regRes = await request(app)
    .post('/api/devices/register')
    .set('Authorization', 'Bearer alice-token')
    .send({
      deviceId,
      deviceName: 'Pixel 8 Pro',
      platform: 'android',
      signingPublicKeySpki: deviceKey.spkiBase64,
      signingKeyFingerprint: deviceKey.fingerprint,
    });
  assert.equal(regRes.status, 200);
  assert.equal(regRes.body.device.signingPublicKeySpki, deviceKey.spkiBase64);
  assert.equal(regRes.body.device.signingKeyFingerprint, deviceKey.fingerprint);

  const sosId = 'sos_chain_valid_001';
  const encEvent = 'E2EE_CIPHER_EVENT_PAYLOAD_V1';
  const encLocation = 'E2EE_CIPHER_LOCATION_PAYLOAD_V1';
  const encAudio = 'E2EE_CIPHER_AUDIO_15S_PAYLOAD_V1';

  // 2. Link #0: SOS_CREATED attached atomically to POST /api/sos-events
  const entry0 = signEntry({
    identity: deviceKey,
    sosId,
    seq: 0,
    eventType: 'SOS_CREATED',
    senderUid: 'alice_uid',
    deviceId,
    capturedAt: '2026-12-17T03:45:00.000Z',
    encryptedEvent: encEvent,
    encryptedLocation: encLocation,
    encryptedAudio: '',
    triggerSource: 'manual',
    prevHash: GENESIS_PREV_HASH,
  });

  const createRes = await request(app)
    .post('/api/sos-events')
    .set('Authorization', 'Bearer alice-token')
    .send({
      sosId,
      senderName: 'Alice Nguyen',
      encryptedEvent: encEvent,
      encryptedLocation: encLocation,
      nonce: 'nonce_chain_001',
      initialEvidence: entry0,
    });
  assert.equal(createRes.status, 201);
  assert.equal(createRes.body.initialEvidence.seq, 0);

  // 3. Link #1: AUDIO_ATTACHED
  const audioPatch = await request(app)
    .patch(`/api/sos-events/${sosId}/audio`)
    .set('Authorization', 'Bearer alice-token')
    .send({
      encryptedAudio: encAudio,
      audioDurationSec: 15,
      audioMimeType: 'audio/mp4',
    });
  assert.equal(audioPatch.status, 200);

  const entry1 = signEntry({
    identity: deviceKey,
    sosId,
    seq: 1,
    eventType: 'AUDIO_ATTACHED',
    senderUid: 'alice_uid',
    deviceId,
    capturedAt: '2026-12-17T03:45:16.000Z',
    encryptedEvent: encEvent,
    encryptedLocation: encLocation,
    encryptedAudio: encAudio,
    triggerSource: 'manual',
    prevHash: entry0.entryHash,
  });
  const ev1Res = await request(app)
    .post(`/api/sos-events/${sosId}/evidence`)
    .set('Authorization', 'Bearer alice-token')
    .send(entry1);
  assert.equal(ev1Res.status, 201);
  assert.equal(ev1Res.body.evidenceCount, 2);

  // 4. Link #2: SOS_RESOLVED
  const resolveRes = await request(app)
    .patch(`/api/sos-events/${sosId}`)
    .set('Authorization', 'Bearer alice-token')
    .send({ status: 'resolved' });
  assert.equal(resolveRes.status, 200);

  const entry2 = signEntry({
    identity: deviceKey,
    sosId,
    seq: 2,
    eventType: 'SOS_RESOLVED',
    senderUid: 'alice_uid',
    deviceId,
    capturedAt: '2026-12-17T03:48:00.000Z',
    encryptedEvent: encEvent,
    encryptedLocation: encLocation,
    encryptedAudio: encAudio,
    triggerSource: 'manual',
    prevHash: entry1.entryHash,
  });
  const ev2Res = await request(app)
    .post(`/api/sos-events/${sosId}/evidence`)
    .set('Authorization', 'Bearer alice-token')
    .send(entry2);
  assert.equal(ev2Res.status, 201);
  assert.equal(ev2Res.body.evidenceCount, 3);

  // 5. Family circle member (Bob) can read & verify chain; stranger (Eve) gets 403
  const bobGet = await request(app)
    .get(`/api/sos-events/${sosId}/evidence`)
    .set('Authorization', 'Bearer bob-token');
  assert.equal(bobGet.status, 200);
  assert.equal(bobGet.body.entries.length, 3);
  assert.equal(bobGet.body.verification.valid, true);
  assert.equal(bobGet.body.verification.totalEntries, 3);

  const eveGet = await request(app)
    .get(`/api/sos-events/${sosId}/evidence`)
    .set('Authorization', 'Bearer eve-token');
  assert.equal(eveGet.status, 403);

  // 6. Admin SOC list includes evidenceCount & evidenceChainStatus (Zero-Knowledge)
  const adminList = await request(app)
    .get('/api/admin/sos-events')
    .set('Authorization', 'Bearer admin-token');
  assert.equal(adminList.status, 200);
  const sosMeta = adminList.body.events.find((e) => e.sosId === sosId);
  assert.ok(sosMeta);
  assert.equal(sosMeta.evidenceCount, 3);
  assert.equal(sosMeta.evidenceChainStatus, 'signed');
  assert.equal(sosMeta.encryptedEvent, undefined);
  assert.equal(sosMeta.encryptedLocation, undefined);
  assert.equal(sosMeta.encryptedAudio, undefined);

  // 7. Admin SOC evidence endpoint is strictly Zero-Knowledge
  const adminEv = await request(app)
    .get(`/api/admin/sos-events/${sosId}/evidence`)
    .set('Authorization', 'Bearer admin-token');
  assert.equal(adminEv.status, 200);
  assert.equal(adminEv.body.serverVerification.valid, true);
  assert.equal(adminEv.body.entries.length, 3);
  const serialized = JSON.stringify(adminEv.body);
  assert.equal(serialized.includes(encEvent), false);
  assert.equal(serialized.includes(encLocation), false);
  assert.equal(serialized.includes(encAudio), false);
  assert.equal(adminEv.body.encryptedEvent, undefined);
  assert.equal(adminEv.body.encryptedLocation, undefined);
  assert.equal(adminEv.body.encryptedAudio, undefined);

  // 8. Realtime soc:sos_alert included evidence metadata
  const latestSocAlert = emittedSocAlerts[emittedSocAlerts.length - 1];
  assert.equal(latestSocAlert.evidenceCount, 3);
  assert.equal(latestSocAlert.evidenceChainStatus, 'signed');
});

test('Negative Tamper Tests: 1-byte mutation, deleted middle link, forged signature, and Zero-Knowledge rejection', async () => {
  const repos = createMemoryRepositories();
  await makeFamily(repos, 'alice_uid', ['bob_uid']);
  const telemetry = createSecurityTelemetryService({ repos });
  const app = createApp({
    repos,
    telemetryService: telemetry,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });

  const deviceKey = generateDeviceP256Identity();
  const deviceId = 'android-keystore-tamper-dev';
  const sosId = 'sos_tamper_test_001';

  const entry0 = signEntry({
    identity: deviceKey,
    sosId,
    seq: 0,
    eventType: 'SOS_CREATED',
    senderUid: 'alice_uid',
    deviceId,
    capturedAt: '2026-12-17T04:00:00.000Z',
    encryptedEvent: 'ENC_EVT',
    encryptedLocation: 'ENC_LOC',
    prevHash: GENESIS_PREV_HASH,
  });
  const entry1 = signEntry({
    identity: deviceKey,
    sosId,
    seq: 1,
    eventType: 'AUDIO_ATTACHED',
    senderUid: 'alice_uid',
    deviceId,
    capturedAt: '2026-12-17T04:00:20.000Z',
    encryptedEvent: 'ENC_EVT',
    encryptedLocation: 'ENC_LOC',
    encryptedAudio: 'ENC_AUD',
    prevHash: entry0.entryHash,
  });
  const entry2 = signEntry({
    identity: deviceKey,
    sosId,
    seq: 2,
    eventType: 'SOS_RESOLVED',
    senderUid: 'alice_uid',
    deviceId,
    capturedAt: '2026-12-17T04:05:00.000Z',
    encryptedEvent: 'ENC_EVT',
    encryptedLocation: 'ENC_LOC',
    encryptedAudio: 'ENC_AUD',
    prevHash: entry1.entryHash,
  });

  // 1) Pure chain verification — mutate 1 byte of payloadHash at seq #1
  const tamperedPayloadHash = `${entry1.payloadHash.slice(0, 63)}${entry1.payloadHash.endsWith('0') ? '1' : '0'}`;
  const report1 = verifyEvidenceChain([
    entry0,
    { ...entry1, payloadHash: tamperedPayloadHash },
    entry2,
  ]);
  assert.equal(report1.valid, false);
  assert.equal(report1.brokenAtSeq, 1);
  assert.equal(report1.reason, 'ENTRY_HASH_MISMATCH');
  assert.equal(report1.entries[1].hashValid, false);

  // 2) Mutate capturedAt at seq #1
  const reportCaptured = verifyEvidenceChain([
    entry0,
    { ...entry1, capturedAt: '2026-12-17T04:00:21.000Z' },
    entry2,
  ]);
  assert.equal(reportCaptured.valid, false);
  assert.equal(reportCaptured.brokenAtSeq, 1);
  assert.equal(reportCaptured.reason, 'ENTRY_HASH_MISMATCH');

  // 3) Delete middle link (#1 removed) -> breaks seq & prevHash at #2
  const reportMissing = verifyEvidenceChain([entry0, entry2]);
  assert.equal(reportMissing.valid, false);
  assert.equal(reportMissing.brokenAtSeq, 2);
  assert.equal(reportMissing.entries[1].seqValid, false);
  assert.equal(reportMissing.entries[1].prevHashValid, false);

  // 4) Create SOS on API, then submit forged signature -> 400 INVALID_EVIDENCE_SIGNATURE + EVIDENCE_TAMPER_ATTEMPT telemetry
  const createRes = await request(app)
    .post('/api/sos-events')
    .set('Authorization', 'Bearer alice-token')
    .send({
      sosId,
      senderName: 'Alice',
      encryptedEvent: 'ENC_EVT',
      encryptedLocation: 'ENC_LOC',
      nonce: 'nonce_tamper_001',
      initialEvidence: entry0,
    });
  assert.equal(createRes.status, 201);

  const forgedSigBytes = Buffer.from(entry1.signature, 'base64');
  forgedSigBytes[0] ^= 0xff; // Flip 1 byte in ECDSA signature
  const forgedRes = await request(app)
    .post(`/api/sos-events/${sosId}/evidence`)
    .set('Authorization', 'Bearer alice-token')
    .send({
      ...entry1,
      signature: forgedSigBytes.toString('base64'),
    });
  assert.equal(forgedRes.status, 400);
  assert.equal(forgedRes.body.error, 'INVALID_EVIDENCE_SIGNATURE');

  // Verify HIGH telemetry EVIDENCE_TAMPER_ATTEMPT was logged
  const tamperEvents = await repos.securityEvents.list({
    eventType: 'EVIDENCE_TAMPER_ATTEMPT',
  });
  assert.ok(tamperEvents.length >= 1);
  assert.equal(tamperEvents[0].severity, 'HIGH');

  // 5) Submit wrong prevHash / skipped seq -> 409 EVIDENCE_CHAIN_CONFLICT
  const conflictRes = await request(app)
    .post(`/api/sos-events/${sosId}/evidence`)
    .set('Authorization', 'Bearer alice-token')
    .send(entry2); // seq=2 while latest is seq=0
  assert.equal(conflictRes.status, 409);
  assert.equal(conflictRes.body.error, 'EVIDENCE_CHAIN_CONFLICT');

  // 6) Submit forbidden plaintext / GPS keys -> 400 ZERO_KNOWLEDGE_VIOLATION
  for (const badPayload of [
    { ...entry1, plaintext: 'help me' },
    { ...entry1, lat: 21.0285, lng: 105.8542 },
    { ...entry1, audioPlaintext: 'raw-wav' },
    { ...entry1, privateKey: 'SECRET' },
  ]) {
    const zkRes = await request(app)
      .post(`/api/sos-events/${sosId}/evidence`)
      .set('Authorization', 'Bearer alice-token')
      .send(badPayload);
    assert.equal(zkRes.status, 400);
    assert.equal(zkRes.body.error, 'ZERO_KNOWLEDGE_VIOLATION');
  }
});

test('Server Watchdog Dead Man Switch automatically signs seq=0 DEAD_MAN_TRIGGERED evidence entry', async () => {
  const repos = createMemoryRepositories();
  await repos.users.upsertProfile('alice_uid', {
    email: 'alice@family.vn',
    displayName: 'Alice Offline',
  });
  const telemetry = createSecurityTelemetryService({ repos });
  const watchdog = createDeadManWatchdogService({ repos, telemetry });

  const family = await makeFamily(repos, 'alice_uid', ['bob_uid']);
  const pastIso = new Date(Date.now() - 10_000).toISOString();
  await repos.deadManSwitches.create({
    id: 'dms_evidence_001',
    familyId: family.id,
    userId: 'alice_uid',
    durationSec: 600,
    gracePeriodSec: 60,
    expiresAt: pastIso,
    encryptedLocation: 'E2EE_DMS_LOC_OFFLINE',
    encryptedNote: 'E2EE_DMS_NOTE_OFFLINE',
    recipientKeys: { bob_uid: 'WRAPPED_KEY' },
  });

  const triggered = await watchdog.processExpiredTimers({ now: new Date() });
  assert.equal(triggered.length, 1);
  const sosId = triggered[0].sosEvent.sosId;

  const entries = await repos.evidenceLedger.listBySosId(sosId);
  assert.equal(entries.length, 1);
  assert.equal(entries[0].seq, 0);
  assert.equal(entries[0].eventType, 'DEAD_MAN_TRIGGERED');
  assert.equal(entries[0].signerType, 'server_watchdog');
  assert.equal(entries[0].deviceId, 'server-watchdog');
  assert.equal(entries[0].prevHash, GENESIS_PREV_HASH);

  const expectedPayloadHash = computePayloadHash({
    encryptedEvent: 'E2EE_DMS_NOTE_OFFLINE',
    encryptedLocation: 'E2EE_DMS_LOC_OFFLINE',
    encryptedAudio: '',
    triggerSource: 'dead_man_switch',
  });
  assert.equal(entries[0].payloadHash, expectedPayloadHash);

  const verification = verifyEvidenceChain(entries);
  assert.equal(verification.valid, true);
  assert.equal(verification.totalEntries, 1);
  assert.equal(verification.entries[0].signatureValid, true);
});

test('postgresRepositories.evidenceLedger is strictly Append-Only and executes parameterized SQL', async () => {
  const queries = [];
  const mockDb = {
    async query(sql, params = []) {
      queries.push({ sql, params });
      if (/INSERT INTO sos_evidence_ledger/i.test(sql)) {
        return [{
          id: params[0],
          sos_id: params[1],
          seq: params[2],
          event_type: params[3],
          sender_uid: params[4],
          device_id: params[5],
          captured_at: params[6],
          payload_hash: params[7],
          prev_hash: params[8],
          entry_hash: params[9],
          signature: params[10],
          signer_type: params[11],
          signing_public_key_spki: params[12],
          signing_key_fingerprint: params[13],
          created_at: new Date().toISOString(),
        }];
      }
      if (/SELECT \* FROM sos_evidence_ledger/i.test(sql)) {
        return [{
          id: 'ev_pg_1',
          sos_id: 'sos_pg_1',
          seq: 0,
          event_type: 'SOS_CREATED',
          sender_uid: 'alice_uid',
          device_id: 'dev_pg_1',
          captured_at: '2026-12-17T03:45:00.000Z',
          payload_hash: 'a'.repeat(64),
          prev_hash: GENESIS_PREV_HASH,
          entry_hash: 'b'.repeat(64),
          signature: 'c'.repeat(88),
          signer_type: 'device_keystore',
          signing_public_key_spki: 'SPKI',
          signing_key_fingerprint: 'd'.repeat(64),
          created_at: '2026-12-17T03:45:01.000Z',
        }];
      }
      return [];
    },
    async withTransaction(fn) {
      return fn(mockDb);
    },
  };

  const pgRepos = createPostgresRepositories(mockDb);
  // Append-Only invariant: no update or delete methods exposed
  assert.equal(typeof pgRepos.evidenceLedger.update, 'undefined');
  assert.equal(typeof pgRepos.evidenceLedger.delete, 'undefined');

  const saved = await pgRepos.evidenceLedger.append({
    id: 'ev_pg_1',
    sosId: 'sos_pg_1',
    seq: 0,
    eventType: 'SOS_CREATED',
    senderUid: 'alice_uid',
    deviceId: 'dev_pg_1',
    capturedAt: '2026-12-17T03:45:00.000Z',
    payloadHash: 'a'.repeat(64),
    prevHash: GENESIS_PREV_HASH,
    entryHash: 'b'.repeat(64),
    signature: 'c'.repeat(88),
    signerType: 'device_keystore',
    signingPublicKeySpki: 'SPKI',
    signingKeyFingerprint: 'd'.repeat(64),
  });
  assert.equal(saved.id, 'ev_pg_1');
  assert.equal(saved.seq, 0);

  const list = await pgRepos.evidenceLedger.listBySosId('sos_pg_1');
  assert.equal(list.length, 1);
  assert.equal(list[0].sosId, 'sos_pg_1');
  assert.ok(queries.some((q) => /INSERT INTO sos_evidence_ledger/i.test(q.sql)));
});
