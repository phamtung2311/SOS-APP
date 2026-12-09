import test from 'node:test';
import assert from 'node:assert/strict';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';

const TOKENS = {
  'token-alice': { uid: 'AliceUid00000000000001', email: 'alice@example.com' },
  'token-bob': { uid: 'BobUid0000000000000002', email: 'bob@example.com' },
  'token-eve': { uid: 'EveUid0000000000000003', email: 'eve@example.com' },
};

const tokenVerifier = async (token) => {
  const user = TOKENS[token];
  if (!user) throw new Error('Invalid token');
  return user;
};

function setupApp({ enableRateLimit = true, sosRateLimitOptions } = {}) {
  const repos = createMemoryRepositories();
  const emitted = [];
  const realtime = {
    emitToUsers(uids, event, payload) {
      for (const u of new Set(uids.filter(Boolean))) {
        emitted.push({ target: `user:${u}`, event, payload });
      }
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

test('SOS API enforces dedicated rate limit (429 SOS_RATE_LIMITED) per UID', async () => {
  const { app } = setupApp({
    enableRateLimit: true,
    sosRateLimitOptions: { windowMs: 60 * 1000, max: 3 },
  });

  for (let i = 1; i <= 3; i++) {
    const res = await request(app)
      .post('/api/sos-events')
      .set('Authorization', 'Bearer token-alice')
      .send({
        sosId: `sos-rate-${i}`,
        encryptedEvent: `cipher-evt-${i}`,
        encryptedLocation: `cipher-loc-${i}`,
        nonce: `nonce-unique-${i}`,
      });
    assert.equal(res.status, 201);
  }

  // Request thứ 4 trong cùng cửa sổ bị chặn 429
  const blocked = await request(app)
    .post('/api/sos-events')
    .set('Authorization', 'Bearer token-alice')
    .send({
      sosId: 'sos-rate-4',
      encryptedEvent: 'cipher-evt-4',
      encryptedLocation: 'cipher-loc-4',
      nonce: 'nonce-unique-4',
    });
  assert.equal(blocked.status, 429);
  assert.equal(blocked.body.error, 'SOS_RATE_LIMITED');

  // Người dùng khác (Bob) không bị ảnh hưởng bởi quota của Alice
  const bobRes = await request(app)
    .post('/api/sos-events')
    .set('Authorization', 'Bearer token-bob')
    .send({
      sosId: 'sos-bob-1',
      encryptedEvent: 'cipher-bob-evt',
      encryptedLocation: 'cipher-bob-loc',
      nonce: 'nonce-bob-1',
    });
  assert.equal(bobRes.status, 201);
});

test('SOS API blocks replayed nonce (409) and oversized payload (413)', async () => {
  const { app } = setupApp({ enableRateLimit: false });

  const first = await request(app)
    .post('/api/sos-events')
    .set('Authorization', 'Bearer token-alice')
    .send({
      sosId: 'sos-replay-1',
      encryptedEvent: 'cipher-evt',
      encryptedLocation: 'cipher-loc',
      nonce: 'reused-nonce-abc',
    });
  assert.equal(first.status, 201);

  const replay = await request(app)
    .post('/api/sos-events')
    .set('Authorization', 'Bearer token-alice')
    .send({
      sosId: 'sos-replay-2',
      encryptedEvent: 'cipher-evt-2',
      encryptedLocation: 'cipher-loc-2',
      nonce: 'reused-nonce-abc',
    });
  assert.equal(replay.status, 409);
  assert.equal(replay.body.error, 'DUPLICATE_SOS_NONCE');

  const huge = await request(app)
    .post('/api/sos-events')
    .set('Authorization', 'Bearer token-alice')
    .send({
      sosId: 'sos-huge-1',
      encryptedEvent: 'A'.repeat(70 * 1024),
      encryptedLocation: 'cipher-loc',
      nonce: 'nonce-huge-1',
    });
  assert.equal(huge.status, 413);
  assert.equal(huge.body.error, 'PAYLOAD_TOO_LARGE');
});

test('SOS encrypted audio attachment enforces sender-only write and circle-only read', async () => {
  const { app, repos, emitted } = setupApp({ enableRateLimit: false });
  await repos.users.upsertProfile('AliceUid00000000000001', {
    email: 'alice@example.com',
    displayName: 'Alice',
  });
  await repos.users.upsertProfile('BobUid0000000000000002', {
    email: 'bob@example.com',
    displayName: 'Bob',
  });
  await repos.users.addCircleMember(
    'AliceUid00000000000001',
    'BobUid0000000000000002',
    { bidirectional: true, relation: 'Người thân' },
  );

  const created = await request(app)
    .post('/api/sos-events')
    .set('Authorization', 'Bearer token-alice')
    .send({
      sosId: 'sos-audio-1',
      encryptedEvent: 'cipher-evt',
      encryptedLocation: 'cipher-loc',
      nonce: 'nonce-audio-1',
    });
  assert.equal(created.status, 201);

  // Eve không phải sender -> bị chặn 403
  const evePatch = await request(app)
    .patch('/api/sos-events/sos-audio-1/audio')
    .set('Authorization', 'Bearer token-eve')
    .send({
      encryptedAudio: 'base64-aes256gcm-audio',
      audioDurationSec: 15,
      audioMimeType: 'audio/mp4',
    });
  assert.equal(evePatch.status, 403);

  // Alice đính kèm bản ghi âm E2EE
  const alicePatch = await request(app)
    .patch('/api/sos-events/sos-audio-1/audio')
    .set('Authorization', 'Bearer token-alice')
    .send({
      encryptedAudio: 'base64-aes256gcm-audio-blob',
      audioDurationSec: 15,
      audioMimeType: 'audio/mp4',
    });
  assert.equal(alicePatch.status, 200);
  assert.equal(alicePatch.body.event.encryptedAudio, 'base64-aes256gcm-audio-blob');
  assert.equal(alicePatch.body.event.audioDurationSec, 15);
  assert.equal(alicePatch.body.event.audioMimeType, 'audio/mp4');

  // Bob (trong vòng tròn gia đình) đọc được encryptedAudio
  const bobGet = await request(app)
    .get('/api/sos-events/sos-audio-1')
    .set('Authorization', 'Bearer token-bob');
  assert.equal(bobGet.status, 200);
  assert.equal(bobGet.body.event.encryptedAudio, 'base64-aes256gcm-audio-blob');

  // Eve (ngoài vòng tròn) bị chặn 403
  const eveGet = await request(app)
    .get('/api/sos-events/sos-audio-1')
    .set('Authorization', 'Bearer token-eve');
  assert.equal(eveGet.status, 403);

  // Realtime event đã bắn sang Bob sau khi attach audio
  assert.ok(
    emitted.some(
      (e) =>
        e.target === 'user:BobUid0000000000000002' &&
        e.event === 'sos:updated' &&
        e.payload.encryptedAudio === 'base64-aes256gcm-audio-blob',
    ),
  );
});
