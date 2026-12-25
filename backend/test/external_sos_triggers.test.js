import test from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { createSecurityTelemetryService } from '../src/services/securityTelemetryService.js';
import {
  GENESIS_PREV_HASH,
  computeEntryHash,
  computePayloadHash,
} from '../src/services/evidenceLedgerService.js';
import { makeFamily } from './helpers/family.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));

function makeFakeVerifier() {
  return async (token) => {
    if (token === 'alice-token') {
      return { uid: 'alice_uid', email: 'alice@family.vn', name: 'Alice Nguyen' };
    }
    if (token === 'bob-token') {
      return { uid: 'bob_uid', email: 'bob@family.vn', name: 'Bob Tran' };
    }
    if (token === 'loner-token') {
      return { uid: 'loner_uid', email: 'loner@family.vn', name: 'No Family' };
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

function signGenesisEvidence({
  identity,
  sosId,
  senderUid,
  deviceId,
  capturedAt,
  encryptedEvent,
  encryptedLocation,
  triggerSource,
}) {
  const payloadHash = computePayloadHash({
    encryptedEvent,
    encryptedLocation,
    encryptedAudio: '',
    triggerSource,
  });
  const entryHash = computeEntryHash({
    sosId,
    seq: 0,
    eventType: 'SOS_CREATED',
    senderUid,
    deviceId,
    capturedAt,
    payloadHash,
    prevHash: GENESIS_PREV_HASH,
  });
  const sigBuf = crypto.sign('sha256', Buffer.from(entryHash, 'utf8'), {
    key: identity.privateKey,
    dsaEncoding: 'ieee-p1363',
  });
  return {
    seq: 0,
    eventType: 'SOS_CREATED',
    deviceId,
    capturedAt,
    payloadHash,
    prevHash: GENESIS_PREV_HASH,
    entryHash,
    signature: sigBuf.toString('base64'),
    signingPublicKeySpki: identity.spkiBase64,
    signingKeyFingerprint: identity.fingerprint,
  };
}

test('Schema & migration 002 allow external & sensor SOS trigger sources', () => {
  const schemaSql = fs.readFileSync(path.resolve(__dirname, '../sql/schema.sql'), 'utf8');
  const migrationSql = fs.readFileSync(
    path.resolve(__dirname, '../sql/migrations/002_safety_suite.sql'),
    'utf8',
  );
  for (const source of [
    'widget',
    'quick_tile',
    'wearable',
    'bluetooth_button',
    'fall_detection',
    'crash_detection',
  ]) {
    assert.ok(schemaSql.includes(`'${source}'`), `schema.sql missing ${source}`);
    assert.ok(migrationSql.includes(`'${source}'`), `002_safety_suite.sql missing ${source}`);
  }
});

test('POST /api/sos-events accepts widget, quick_tile, wearable, bluetooth_button with E2EE, WORM evidence, family RBAC, and anti-replay', async () => {
  const repos = createMemoryRepositories();
  await makeFamily(repos, 'alice_uid', ['bob_uid']);
  await repos.users.upsertProfile('admin_uid', {
    email: 'admin@atbm.vn',
    displayName: 'SOC Admin',
    role: 'admin',
  });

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
  const telemetry = createSecurityTelemetryService({ repos, realtime: fakeRealtime });
  const app = createApp({
    repos,
    realtime: fakeRealtime,
    telemetryService: telemetry,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });

  const identity = generateDeviceP256Identity();
  const externalSources = ['widget', 'quick_tile', 'wearable', 'bluetooth_button'];

  for (const source of externalSources) {
    const sosId = `sos_ext_${source}_1`;
    const nonce = `nonce_ext_${source}_1`;
    const encryptedEvent = `E2EE_EVENT_${source.toUpperCase()}`;
    const encryptedLocation = `E2EE_LOC_${source.toUpperCase()}`;
    const capturedAt = new Date().toISOString();

    const initialEvidence = signGenesisEvidence({
      identity,
      sosId,
      senderUid: 'alice_uid',
      deviceId: 'dev_pixel_9',
      capturedAt,
      encryptedEvent,
      encryptedLocation,
      triggerSource: source,
    });

    const res = await request(app)
      .post('/api/sos-events')
      .set('Authorization', 'Bearer alice-token')
      .send({
        sosId,
        senderName: 'Alice Nguyen',
        triggerSource: source,
        encryptedEvent,
        encryptedLocation,
        nonce,
        recipientKeys: { bob_uid: `WRAPPED_${source}` },
        initialEvidence,
      });

    assert.equal(res.status, 201, `Expected 201 for triggerSource=${source}`);
    assert.equal(res.body.event.triggerSource, source);
    assert.equal(res.body.event.encryptedEvent, encryptedEvent);
    assert.equal(res.body.event.encryptedLocation, encryptedLocation);
    assert.deepEqual(res.body.event.recipientKeys, { bob_uid: `WRAPPED_${source}` });
    assert.ok(res.body.initialEvidence);
    assert.equal(res.body.initialEvidence.seq, 0);

    // Family member Bob can verify WORM evidence ledger
    const evRes = await request(app)
      .get(`/api/sos-events/${sosId}/evidence`)
      .set('Authorization', 'Bearer bob-token');
    assert.equal(evRes.status, 200);
    assert.equal(evRes.body.verification.valid, true);
    assert.equal(evRes.body.verification.totalEntries, 1);

    // Anti-replay: replaying same nonce is blocked with 409 DUPLICATE_SOS_NONCE + REPLAY_BLOCKED telemetry
    const replayRes = await request(app)
      .post('/api/sos-events')
      .set('Authorization', 'Bearer alice-token')
      .send({
        sosId: `${sosId}_replay`,
        senderName: 'Alice Nguyen',
        triggerSource: source,
        encryptedEvent,
        encryptedLocation,
        nonce,
      });
    assert.equal(replayRes.status, 409);
    assert.equal(replayRes.body.error, 'DUPLICATE_SOS_NONCE');
  }

  // Family requirement: user without a family gets 409 FAMILY_REQUIRED
  const lonerRes = await request(app)
    .post('/api/sos-events')
    .set('Authorization', 'Bearer loner-token')
    .send({
      sosId: 'sos_loner_widget',
      triggerSource: 'widget',
      encryptedEvent: 'E2EE_LONER_EVT',
      encryptedLocation: 'E2EE_LONER_LOC',
      nonce: 'nonce_loner_1',
    });
  assert.equal(lonerRes.status, 409);
  assert.equal(lonerRes.body.error, 'FAMILY_REQUIRED');

  // Unsupported triggerSource returns 400 BAD_REQUEST
  const badSourceRes = await request(app)
    .post('/api/sos-events')
    .set('Authorization', 'Bearer alice-token')
    .send({
      sosId: 'sos_bad_src',
      triggerSource: 'unknown_hack',
      encryptedEvent: 'E2EE_BAD_EVT',
      encryptedLocation: 'E2EE_BAD_LOC',
      nonce: 'nonce_bad_1',
    });
  assert.equal(badSourceRes.status, 400);

  // Admin SOC sees metadata only (zero plaintext/ciphertext leakage)
  const adminRes = await request(app)
    .get('/api/admin/sos-events')
    .set('Authorization', 'Bearer admin-token');
  assert.equal(adminRes.status, 200);
  const seenSources = new Set(adminRes.body.events.map((e) => e.triggerSource));
  for (const source of externalSources) {
    assert.ok(seenSources.has(source), `Admin SOC missing triggerSource=${source}`);
  }
  for (const evt of adminRes.body.events) {
    assert.equal(evt.encryptedEvent, undefined);
    assert.equal(evt.encryptedLocation, undefined);
  }

  const replaySecurityEvents = socEmits.filter(
    (e) => e.event === 'soc:security_event' && e.payload.eventType === 'REPLAY_BLOCKED',
  );
  assert.equal(replaySecurityEvents.length, externalSources.length);
});
