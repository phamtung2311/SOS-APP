import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { ensureFirebaseAdmin } from '../src/middleware/auth.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { makeFamily } from './helpers/family.js';
import { createPostgresRepositories } from '../src/repositories/postgresRepositories.js';
import { createFcmService } from '../src/services/fcmService.js';

const TOKENS = {
  'token-alice': { uid: 'AliceUid00000000000001', email: 'alice@example.com' },
  'token-bob': { uid: 'BobUid0000000000000002', email: 'bob@example.com' },
  'token-charlie': { uid: 'CharlieUid000000000004', email: 'charlie@example.com' },
  'token-eve': { uid: 'EveUid0000000000000003', email: 'eve@example.com' },
};

const tokenVerifier = async (token) => {
  const user = TOKENS[token];
  if (!user) throw new Error('Invalid token');
  return user;
};

function setupApp({ enableRateLimit = true, sosRateLimitOptions, fcmService, repos: customRepos } = {}) {
  const repos = customRepos ?? createMemoryRepositories();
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
    fcmService,
    tokenVerifier,
    enableRateLimit,
    sosRateLimitOptions,
  });
  return { app, repos, emitted };
}

test('SOS API enforces dedicated rate limit (429 SOS_RATE_LIMITED) per UID', async () => {
  const { app, repos } = setupApp({
    enableRateLimit: true,
    sosRateLimitOptions: { windowMs: 60 * 1000, max: 3 },
  });
  await makeFamily(repos, 'AliceUid00000000000001', ['BobUid0000000000000002']);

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
  const { app, repos } = setupApp({ enableRateLimit: false });
  await makeFamily(repos, 'AliceUid00000000000001', ['BobUid0000000000000002']);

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

test('SOS encrypted audio attachment enforces sender-only write and family-only read', async () => {
  const { app, repos, emitted } = setupApp({ enableRateLimit: false });
  await repos.users.upsertProfile('AliceUid00000000000001', {
    email: 'alice@example.com',
    displayName: 'Alice',
  });
  await repos.users.upsertProfile('BobUid0000000000000002', {
    email: 'bob@example.com',
    displayName: 'Bob',
  });
  await makeFamily(repos, 'AliceUid00000000000001', ['BobUid0000000000000002']);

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

test('POST /api/sos-events dispatches Zero-Knowledge FCM multicast excluding sender and non-family tokens', async () => {
  const multicastPayloads = [];
  const fcmService = createFcmService({
    messagingFactory: () => ({
      async sendEachForMulticast(payload) {
        multicastPayloads.push(payload);
        return { successCount: payload.tokens.length, failureCount: 0 };
      },
    }),
  });

  const { app, repos, emitted } = setupApp({
    enableRateLimit: false,
    fcmService,
  });

  await repos.users.upsertProfile('AliceUid00000000000001', {
    email: 'alice@example.com',
    displayName: 'Alice',
  });
  await repos.users.upsertProfile('BobUid0000000000000002', {
    email: 'bob@example.com',
    displayName: 'Bob',
  });
  await repos.users.upsertProfile('CharlieUid000000000004', {
    email: 'charlie@example.com',
    displayName: 'Charlie',
  });
  await repos.users.upsertProfile('EveUid0000000000000003', {
    email: 'eve@example.com',
    displayName: 'Eve',
  });

  await makeFamily(repos, 'AliceUid00000000000001', [
    'BobUid0000000000000002',
    'CharlieUid000000000004',
  ]);

  await repos.users.saveFcmToken('AliceUid00000000000001', 'fcm-token-alice');
  await repos.users.saveFcmToken('BobUid0000000000000002', 'fcm-token-bob');
  await repos.users.saveFcmToken('CharlieUid000000000004', 'fcm-token-charlie');
  await repos.users.saveFcmToken('EveUid0000000000000003', 'fcm-token-eve');

  const res = await request(app)
    .post('/api/sos-events')
    .set('Authorization', 'Bearer token-alice')
    .send({
      sosId: 'sos-fcm-1',
      senderName: 'Alice',
      encryptedEvent: 'cipher-evt-fcm',
      encryptedLocation: 'cipher-loc-fcm',
      nonce: 'nonce-fcm-1',
    });

  assert.equal(res.status, 201);
  assert.equal(multicastPayloads.length, 1);

  const sent = multicastPayloads[0];
  assert.deepEqual(sent.tokens.sort(), ['fcm-token-bob', 'fcm-token-charlie']);
  assert.ok(!sent.tokens.includes('fcm-token-alice'));
  assert.ok(!sent.tokens.includes('fcm-token-eve'));

  assert.equal(sent.notification.title, '🚨 CẢNH BÁO KHẨN CẤP SOS');
  assert.equal(sent.notification.body, 'Một thành viên vừa phát tín hiệu SOS!');
  assert.deepEqual(sent.data, {
    type: 'sos',
    sosId: 'sos-fcm-1',
    senderUid: 'AliceUid00000000000001',
    status: 'active',
  });
  assert.deepEqual(sent.android, { priority: 'high', ttl: 300000,
    notification: { channelId: 'sos_emergency_alerts', visibility: 'private', tag: 'sos:sos-fcm-1' } });

  // Zero-Knowledge invariant: no plaintext lat/lng anywhere in FCM payload
  const serialized = JSON.stringify(sent).toLowerCase();
  assert.ok(!serialized.includes('"lat"'));
  assert.ok(!serialized.includes('"lng"'));
  assert.ok(!serialized.includes('latitude'));
  assert.ok(!serialized.includes('longitude'));

  assert.ok(
    emitted.some(
      (e) => e.target === 'user:BobUid0000000000000002' && e.event === 'sos:updated',
    ),
  );
});

test('FCM service deduplicates tokens and excludes sender rows defensively', async () => {
  const multicastPayloads = [];
  const fcmService = createFcmService({
    messagingFactory: () => ({
      async sendEachForMulticast(payload) {
        multicastPayloads.push(payload);
        return { successCount: payload.tokens.length, failureCount: 0 };
      },
    }),
  });

  const baseRepos = createMemoryRepositories();
  await makeFamily(baseRepos, 'AliceUid00000000000001', ['BobUid0000000000000002']);
  // Simulate a repository returning sender row + duplicate tokens
  baseRepos.users.listCircleMemberUids = async () => [
    'AliceUid00000000000001',
    'BobUid0000000000000002',
  ];
  baseRepos.users.getFcmTokensByUids = async () => [
    { uid: 'AliceUid00000000000001', fcmToken: 'fcm-token-alice' },
    { uid: 'BobUid0000000000000002', fcmToken: 'fcm-token-bob' },
    { uid: 'CharlieUid000000000004', fcmToken: 'fcm-token-bob' },
    { uid: 'EmptyUid', fcmToken: '   ' },
  ];

  const { app } = setupApp({
    enableRateLimit: false,
    fcmService,
    repos: baseRepos,
  });

  const res = await request(app)
    .post('/api/sos-events')
    .set('Authorization', 'Bearer token-alice')
    .send({
      sosId: 'sos-fcm-dedupe-1',
      senderName: 'Alice',
      encryptedEvent: 'cipher-evt',
      encryptedLocation: 'cipher-loc',
      nonce: 'nonce-fcm-dedupe-1',
    });

  assert.equal(res.status, 201);
  assert.equal(multicastPayloads.length, 1);
  assert.deepEqual(multicastPayloads[0].tokens, ['fcm-token-bob']);
});

test('POST /api/sos-events succeeds gracefully when Firebase Admin is not configured or messaging throws', async () => {
  // Simulate initialization failure independently of the developer's credentials.
  const unconfiguredService = createFcmService({
    messagingFactory() { throw new Error('Firebase unavailable'); },
  });
  const skipResult = await unconfiguredService.sendSosNotification({
    tokens: ['fcm-token-bob'],
    event: { sosId: 'sos-skip-unit', senderName: 'Alice', status: 'active' },
    senderUid: 'AliceUid00000000000001',
  });
  assert.deepEqual(skipResult, {
    sent: 0,
    skipped: true,
    reason: 'firebase_admin_not_configured',
  });

  const { app: appUnconfigured, repos: reposUnconfigured } = setupApp({
    enableRateLimit: false,
    fcmService: unconfiguredService,
  });
  await makeFamily(reposUnconfigured, 'AliceUid00000000000001', ['BobUid0000000000000002']);
  await reposUnconfigured.users.saveFcmToken('BobUid0000000000000002', 'fcm-token-bob');

  const resUnconfigured = await request(appUnconfigured)
    .post('/api/sos-events')
    .set('Authorization', 'Bearer token-alice')
    .send({
      sosId: 'sos-fcm-unconfigured',
      senderName: 'Alice',
      encryptedEvent: 'cipher-evt',
      encryptedLocation: 'cipher-loc',
      nonce: 'nonce-fcm-unconfigured',
    });
  assert.equal(resUnconfigured.status, 201);

  // 2. Messaging throws an error at send time
  const failingService = createFcmService({
    messagingFactory: () => ({
      async sendEachForMulticast() {
        throw new Error('FCM upstream outage');
      },
    }),
  });
  const { app: appFailing, repos: reposFailing, emitted } = setupApp({
    enableRateLimit: false,
    fcmService: failingService,
  });
  await makeFamily(reposFailing, 'AliceUid00000000000001', ['BobUid0000000000000002']);
  await reposFailing.users.saveFcmToken('BobUid0000000000000002', 'fcm-token-bob');

  const resFailing = await request(appFailing)
    .post('/api/sos-events')
    .set('Authorization', 'Bearer token-alice')
    .send({
      sosId: 'sos-fcm-fail',
      senderName: 'Alice',
      encryptedEvent: 'cipher-evt',
      encryptedLocation: 'cipher-loc',
      nonce: 'nonce-fcm-fail',
    });
  assert.equal(resFailing.status, 201);
  assert.ok(
    emitted.some(
      (e) => e.target === 'user:BobUid0000000000000002' && e.event === 'sos:updated',
    ),
  );
});

test('POST /api/sos-events remains compatible with minimal mock repo lacking getFcmTokensByUids', async () => {
  const repos = createMemoryRepositories();
  delete repos.users.getFcmTokensByUids;
  await makeFamily(repos, 'AliceUid00000000000001', ['BobUid0000000000000002']);

  const { app } = setupApp({
    enableRateLimit: false,
    repos,
  });

  const res = await request(app)
    .post('/api/sos-events')
    .set('Authorization', 'Bearer token-alice')
    .send({
      sosId: 'sos-minimal-repo',
      encryptedEvent: 'cipher-evt',
      encryptedLocation: 'cipher-loc',
      nonce: 'nonce-minimal-repo',
    });
  assert.equal(res.status, 201);
});

test('ensureFirebaseAdmin handles malformed service account JSON without throwing', async () => {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'sos-sa-test-'));
  const badJsonPath = path.join(tmpDir, 'bad-service-account.json');
  fs.writeFileSync(badJsonPath, '{not-valid-json', 'utf8');

  const prev = process.env.FIREBASE_SERVICE_ACCOUNT_PATH;
  process.env.FIREBASE_SERVICE_ACCOUNT_PATH = badJsonPath;
  try {
    assert.equal(ensureFirebaseAdmin(), false);
  } finally {
    if (prev === undefined) {
      delete process.env.FIREBASE_SERVICE_ACCOUNT_PATH;
    } else {
      process.env.FIREBASE_SERVICE_ACCOUNT_PATH = prev;
    }
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

test('postgresRepositories.users.getFcmTokensByUids queries parameterized ANY($1)', async () => {
  const queries = [];
  const mockDb = {
    async ping() {
      return true;
    },
    async query(sql, params) {
      queries.push({ sql, params });
      return [
        { uid: 'BobUid', fcm_token: 'tok-bob' },
        { uid: 'CharlieUid', fcm_token: 'tok-charlie' },
      ];
    },
    async withTransaction(fn) {
      return fn(mockDb);
    },
  };

  const pgRepos = createPostgresRepositories(mockDb);
  assert.deepEqual(await pgRepos.users.getFcmTokensByUids([]), []);
  assert.equal(queries.length, 0);

  const rows = await pgRepos.users.getFcmTokensByUids(['BobUid', 'CharlieUid', 'BobUid']);
  assert.equal(queries.length, 1);
  assert.match(queries[0].sql, /SELECT uid, fcm_token FROM user_fcm_tokens WHERE uid = ANY\(\$1\)/i);
  assert.deepEqual(queries[0].params, [['BobUid', 'CharlieUid']]);
  assert.deepEqual(rows, [
    { uid: 'BobUid', fcmToken: 'tok-bob' },
    { uid: 'CharlieUid', fcmToken: 'tok-charlie' },
  ]);
});
