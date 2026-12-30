// Đợt 2.1 — Thời hạn bắt buộc cho mã chia sẻ hành trình + chống brute-force.
// Dữ liệu giả, memory repository, máy chủ loopback cô lập. Không gọi SOS thật.
import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import crypto from 'node:crypto';
import request from 'supertest';
import WebSocket from 'ws';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { makeFamily } from './helpers/family.js';
import { createRealtimeHub } from '../src/realtime/socket.js';
import { resolveTrustedClientIp } from '../src/config/proxyTrust.js';

const sha256Hex = (s) => crypto.createHash('sha256').update(s).digest('hex');
const ALICE = 'Bearer alice-token';
const BOB = 'Bearer bob-token';
const EVE = 'Bearer eve-token';

function verifier() {
  return async (token) => {
    const map = {
      'alice-token': 'alice_uid',
      'bob-token': 'bob_uid',
      'eve-token': 'eve_uid',
    };
    if (map[token]) return { uid: map[token], email: `${map[token]}@family.vn` };
    throw new Error('INVALID_TOKEN');
  };
}

async function setupApp(options = {}) {
  const repos = createMemoryRepositories();
  await makeFamily(repos, 'alice_uid', ['bob_uid']);
  const app = createApp({
    repos,
    tokenVerifier: verifier(),
    enableRateLimit: false,
    ...options,
  });
  return { repos, app };
}

async function createShared(app, { id, code = '135790', expiresAt, omitExpiry = false }) {
  const body = {
    id,
    encryptedDestination: 'ENC_DEST',
    encryptedLatestLocation: 'ENC_LOC',
    shareCodeHash: sha256Hex(code),
  };
  if (!omitExpiry) body.expiresAt = expiresAt;
  return request(app).post('/api/journeys').set('Authorization', ALICE).send(body);
}

test('1+3. Valid code works; omitted expiry gets backend default 60 minutes', async () => {
  const { app } = await setupApp();
  const before = Date.now();
  const res = await createShared(app, { id: 'j-default-ttl', omitExpiry: true });
  assert.equal(res.status, 201);
  const expiresMs = new Date(res.body.journey.expiresAt).getTime();
  assert.ok(expiresMs >= before + 59 * 60 * 1000);
  assert.ok(expiresMs <= Date.now() + 61 * 60 * 1000);

  const lookup = await request(app)
    .post('/api/public/journeys/lookup')
    .send({ shareCode: '135790' });
  assert.equal(lookup.status, 200);
  assert.equal(lookup.body.status, 'active');
  assert.equal(lookup.body.encryptedCurrentLocation, 'ENC_LOC');
});

test('3+5. Explicit null, malformed, past and over-long expiry are rejected', async () => {
  const { app } = await setupApp();
  const cases = [
    [null, 'SHARE_EXPIRY_REQUIRED'],
    ['', 'SHARE_EXPIRY_REQUIRED'],
    ['not-a-date', 'SHARE_EXPIRY_INVALID'],
    [1234567890, 'SHARE_EXPIRY_INVALID'],
    [new Date(Date.now() - 1000).toISOString(), 'SHARE_EXPIRY_IN_PAST'],
    [new Date(Date.now() + 25 * 3600 * 1000).toISOString(), 'SHARE_EXPIRY_TOO_LONG'],
  ];
  for (const [i, [expiresAt, code]] of cases.entries()) {
    const res = await createShared(app, { id: `j-bad-${i}`, expiresAt });
    assert.equal(res.status, 400, `case ${code}`);
    assert.equal(res.body.error, code);
  }
  // Exactly at the 24h ceiling is accepted.
  const ok = await createShared(app, {
    id: 'j-max-ttl',
    code: '222222',
    expiresAt: new Date(Date.now() + 24 * 3600 * 1000 - 5000).toISOString(),
  });
  assert.equal(ok.status, 201);
});

test('2+4. Expired code rejected; update cannot clear expiry while code active', async () => {
  const { app, repos } = await setupApp();
  const created = await createShared(app, {
    id: 'j-exp',
    expiresAt: new Date(Date.now() + 3600 * 1000).toISOString(),
  });
  assert.equal(created.status, 201);

  // Cannot delete expiry while the code is active.
  const clear = await request(app)
    .patch('/api/journeys/j-exp')
    .set('Authorization', ALICE)
    .send({ expiresAt: null });
  assert.equal(clear.status, 400);
  assert.equal(clear.body.error, 'SHARE_EXPIRY_REQUIRED');

  // Cannot extend beyond the ceiling or into the past.
  for (const [expiresAt, code] of [
    [new Date(Date.now() + 48 * 3600 * 1000).toISOString(), 'SHARE_EXPIRY_TOO_LONG'],
    [new Date(Date.now() - 1000).toISOString(), 'SHARE_EXPIRY_IN_PAST'],
  ]) {
    const res = await request(app)
      .patch('/api/journeys/j-exp')
      .set('Authorization', ALICE)
      .send({ expiresAt });
    assert.equal(res.status, 400);
    assert.equal(res.body.error, code);
  }

  // Force expiry in the repository, then every read path must fail closed.
  await repos.journeys.update('j-exp', {
    expiresAt: new Date(Date.now() - 1000).toISOString(),
  });
  const lookup = await request(app)
    .post('/api/public/journeys/lookup')
    .send({ shareCode: '135790' });
  assert.equal(lookup.body.status, 'expired');
  assert.equal(lookup.body.encryptedCurrentLocation, undefined);

  const byCode = await request(app)
    .get(`/api/journeys/by-code/${sha256Hex('135790')}`)
    .set('Authorization', BOB);
  assert.equal(byCode.status, 410);
  assert.equal(byCode.body.error, 'SHARE_CODE_EXPIRED');

  // Owner can still complete the expired journey (update not touching share).
  const complete = await request(app)
    .patch('/api/journeys/j-exp')
    .set('Authorization', ALICE)
    .send({ status: 'completed' });
  assert.equal(complete.status, 200);
});

test('legacy record with code but no expiry is fail-closed everywhere', async () => {
  const { app, repos } = await setupApp();
  const family = await repos.families.resolveFamilyId('alice_uid', null);
  await repos.journeys.create({
    journeyId: 'j-legacy',
    familyId: family,
    userId: 'alice_uid',
    status: 'active',
    encryptedLatestLocation: 'ENC_LEGACY',
    shareCodeHash: sha256Hex('999888'),
    expiresAt: null,
  });

  const lookup = await request(app)
    .post('/api/public/journeys/lookup')
    .send({ shareCode: '999888' });
  assert.equal(lookup.body.status, 'expired');
  assert.equal(lookup.body.encryptedCurrentLocation, undefined);

  const byCode = await request(app)
    .get(`/api/journeys/by-code/${sha256Hex('999888')}`)
    .set('Authorization', BOB);
  assert.equal(byCode.status, 410);

  const active = await repos.journeys.listActiveSharedByUserId('alice_uid');
  assert.equal(active.some((j) => j.journeyId === 'j-legacy'), false);
});

test('6. Journey without share code still works; revoke and rotate kill old code', async () => {
  const { app } = await setupApp();
  const plain = await request(app)
    .post('/api/journeys')
    .set('Authorization', ALICE)
    .send({ id: 'j-plain', encryptedDestination: 'ENC_DEST' });
  assert.equal(plain.status, 201);
  assert.equal(plain.body.journey.shareCodeHash, null);
  assert.equal(plain.body.journey.expiresAt, null);

  await createShared(app, {
    id: 'j-rotate',
    code: '111111',
    expiresAt: new Date(Date.now() + 3600 * 1000).toISOString(),
  });
  // Rotate code without sending expiry: backend assigns a fresh default TTL.
  const rotated = await request(app)
    .patch('/api/journeys/j-rotate')
    .set('Authorization', ALICE)
    .send({ shareCodeHash: sha256Hex('222333') });
  assert.equal(rotated.status, 200);
  assert.ok(new Date(rotated.body.journey.expiresAt).getTime() > Date.now());

  const oldLookup = await request(app)
    .post('/api/public/journeys/lookup')
    .send({ shareCode: '111111' });
  assert.equal(oldLookup.status, 404);
  const newLookup = await request(app)
    .post('/api/public/journeys/lookup')
    .send({ shareCode: '222333' });
  assert.equal(newLookup.body.status, 'active');

  // Revoke: clearing the code also clears expiry and kills guest access.
  const revoked = await request(app)
    .patch('/api/journeys/j-rotate')
    .set('Authorization', ALICE)
    .send({ shareCodeHash: null });
  assert.equal(revoked.status, 200);
  assert.equal(revoked.body.journey.shareCodeHash, null);
  assert.equal(revoked.body.journey.expiresAt, null);
  const afterRevoke = await request(app)
    .post('/api/public/journeys/lookup')
    .send({ shareCode: '222333' });
  assert.equal(afterRevoke.status, 404);
});

// --- Socket.IO guest helpers (Engine.IO polling, no extra dependency) ---
async function guestSocket(port) {
  const ws = new WebSocket(
    `ws://127.0.0.1:${port}/socket.io/?EIO=4&transport=websocket`,
  );
  const queue = [];
  const waiters = [];
  ws.on('message', (data) => {
    const packet = data.toString();
    if (packet === '2') { ws.send('3'); return; } // engine.io ping -> pong
    const waiter = waiters.shift();
    if (waiter) waiter(packet);
    else queue.push(packet);
  });
  await new Promise((resolve, reject) => {
    ws.once('open', resolve);
    ws.once('error', reject);
  });
  let ackId = 0;
  async function nextPacket(timeoutMs = 10000) {
    if (queue.length) return queue.shift();
    return new Promise((resolve) => {
      const waiter = (packet) => { clearTimeout(timer); resolve(packet); };
      const timer = setTimeout(() => {
        const idx = waiters.indexOf(waiter);
        if (idx !== -1) waiters.splice(idx, 1);
        resolve('NO_PACKET');
      }, timeoutMs);
      waiters.push(waiter);
    });
  }
  async function pollUntil(predicate, timeoutMs = 10000) {
    const deadline = Date.now() + timeoutMs;
    let seen = '';
    while (Date.now() < deadline) {
      const packet = await nextPacket(Math.max(100, deadline - Date.now()));
      if (packet === 'NO_PACKET') break;
      seen += packet;
      if (predicate(packet)) return packet;
    }
    return seen || 'NO_PACKET';
  }
  await nextPacket(); // engine.io open packet
  ws.send('40{"mode":"guest"}');
  await pollUntil((packet) => packet.startsWith('40'));
  return {
    async join(code) {
      ackId += 1;
      const id = ackId;
      ws.send(`42${id}["guest:join_journey",{"shareCode":"${code}"}]`);
      return pollUntil((packet) => packet.includes(`43${id}[`));
    },
    async poll(timeoutMs = 10000) {
      return nextPacket(timeoutMs);
    },
    close() { ws.close(); },
  };
}

async function setupRealtime(options = {}) {
  const repos = createMemoryRepositories();
  await makeFamily(repos, 'alice_uid', ['bob_uid']);
  const server = http.createServer();
  const realtime = createRealtimeHub({
    server,
    repos,
    tokenVerifier: verifier(),
    ...options,
  });
  const app = createApp({
    repos,
    realtime,
    tokenVerifier: verifier(),
    enableRateLimit: false,
  });
  server.on('request', app);
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  return { repos, app, server, realtime, port: server.address().port };
}

test('7+8. Connected guest is evicted at expiry; reconnect after expiry rejected', async () => {
  const { app, server, realtime, port } = await setupRealtime();
  try {
    await createShared(app, {
      id: 'j-sock-exp',
      code: '456456',
      expiresAt: new Date(Date.now() + 1200).toISOString(),
    });
    const guest = await guestSocket(port);
    const joinAck = await guest.join('456456');
    assert.ok(joinAck.includes('"ok":true'), joinAck);

    // Wait past expiry: server must push journey:ended expired on its own.
    await new Promise((resolve) => setTimeout(resolve, 1600));
    const endedPoll = await guest.poll();
    assert.ok(
      endedPoll.includes('journey:ended') && endedPoll.includes('expired'),
      endedPoll,
    );

    // Owner location update after expiry must not reach the evicted guest.
    await request(app)
      .patch('/api/journeys/j-sock-exp')
      .set('Authorization', ALICE)
      .send({ encryptedLatestLocation: 'ENC_AFTER_EXPIRY' });

    // Reconnect with the expired code is rejected.
    const guest2 = await guestSocket(port);
    const rejoinAck = await guest2.join('456456');
    assert.ok(rejoinAck.includes('"ok":false'), rejoinAck);
    assert.ok(rejoinAck.includes('JOURNEY_ENDED'), rejoinAck);
  } finally {
    realtime.io?.close();
    await new Promise((resolve) => server.close(resolve));
  }
});

test('9. Revoking the code evicts connected guest immediately', async () => {
  const { app, server, realtime, port } = await setupRealtime();
  try {
    await createShared(app, {
      id: 'j-sock-revoke',
      code: '777111',
      expiresAt: new Date(Date.now() + 3600 * 1000).toISOString(),
    });
    const guest = await guestSocket(port);
    assert.ok((await guest.join('777111')).includes('"ok":true'));

    await request(app)
      .patch('/api/journeys/j-sock-revoke')
      .set('Authorization', ALICE)
      .send({ shareCodeHash: null });

    const poll = await guest.poll();
    assert.ok(poll.includes('journey:ended') && poll.includes('revoked'), poll);
  } finally {
    realtime.io?.close();
    await new Promise((resolve) => server.close(resolve));
  }
});

test('10+12+13. REST by-code and Socket.IO guest join rate limits; recovery; independent user', async () => {
  // REST by-code: 3 failures allowed, 4th blocked with 429 + retryAfterSeconds.
  const { app } = await setupApp({
    enableRateLimit: true,
    byCodeRateLimitOptions: { windowMs: 1500, max: 3 },
    guestLookupRateLimitOptions: { windowMs: 1500, max: 3 },
  });
  for (let i = 0; i < 3; i += 1) {
    const res = await request(app)
      .get(`/api/journeys/by-code/${sha256Hex(`00000${i}`)}`)
      .set('Authorization', EVE);
    assert.equal(res.status, 404);
  }
  const blocked = await request(app)
    .get(`/api/journeys/by-code/${sha256Hex('000009')}`)
    .set('Authorization', EVE);
  assert.equal(blocked.status, 429);
  assert.equal(blocked.body.error, 'CODE_ATTEMPT_RATE_LIMITED');
  assert.ok(blocked.body.retryAfterSeconds >= 1);

  // Independent user (different UID) is not locked by Eve's failures.
  const bobRes = await request(app)
    .get(`/api/journeys/by-code/${sha256Hex('000009')}`)
    .set('Authorization', BOB);
  assert.equal(bobRes.status, 404);

  // Counter recovers after the window.
  await new Promise((resolve) => setTimeout(resolve, 1700));
  const recovered = await request(app)
    .get(`/api/journeys/by-code/${sha256Hex('000009')}`)
    .set('Authorization', EVE);
  assert.equal(recovered.status, 404);

  // Socket.IO guest join: failures counted, structured RATE_LIMITED ack.
  const rt = await setupRealtime({ guestJoinMaxAttempts: 3, guestJoinWindowMs: 60 * 1000 });
  try {
    const guest = await guestSocket(rt.port);
    for (let i = 0; i < 3; i += 1) {
      const ack = await guest.join(`10000${i}`);
      assert.ok(ack.includes('JOURNEY_NOT_FOUND'), ack);
    }
    const limited = await guest.join('100009');
    assert.ok(limited.includes('RATE_LIMITED'), limited);
    assert.ok(limited.includes('retryAfterSeconds'), limited);
  } finally {
    rt.realtime.io?.close();
    await new Promise((resolve) => rt.server.close(resolve));
  }
});

test('11. Family join code brute-force is rate limited per UID+IP', async () => {
  const { app } = await setupApp({
    enableRateLimit: true,
    familyJoinRateLimitOptions: { windowMs: 60 * 1000, max: 3 },
  });
  for (let i = 0; i < 3; i += 1) {
    const res = await request(app)
      .post('/api/families/join')
      .set('Authorization', EVE)
      .send({ code: `30000${i}` });
    assert.equal(res.status, 404);
  }
  const blocked = await request(app)
    .post('/api/families/join')
    .set('Authorization', EVE)
    .send({ code: '300009' });
  assert.equal(blocked.status, 429);
  assert.equal(blocked.body.error, 'CODE_ATTEMPT_RATE_LIMITED');

  const bobRes = await request(app)
    .post('/api/families/join')
    .set('Authorization', BOB)
    .send({ code: '300009' });
  assert.equal(bobRes.status, 404);
  assert.equal(bobRes.body.error, 'INVITE_NOT_FOUND');
});

test('14. Trusted-proxy client IP resolution is consistent and spoof-resistant', () => {
  const loopbackTrust = { isPeerTrusted: (addr) => addr === '127.0.0.1' };
  const mkReq = (peer, xff) => ({
    socket: { remoteAddress: peer },
    headers: xff ? { 'x-forwarded-for': xff } : {},
  });
  // Untrusted peer: XFF ignored entirely.
  assert.equal(
    resolveTrustedClientIp(mkReq('203.0.113.9', '1.2.3.4'), loopbackTrust),
    '203.0.113.9',
  );
  // Trusted proxy peer: last XFF hop (appended by the proxy), not client-forged first.
  assert.equal(
    resolveTrustedClientIp(mkReq('127.0.0.1', '1.2.3.4, 198.51.100.7'), loopbackTrust),
    '198.51.100.7',
  );
  // No evaluator / no XFF: direct peer address.
  assert.equal(resolveTrustedClientIp(mkReq('127.0.0.1'), null), '127.0.0.1');
});

// --- Đợt 2.1.1: khắc phục review Codex ---

test('H-01. Expired/legacy code cannot be revived; valid extension works; rejected PATCH keeps data', async () => {
  const { app, repos } = await setupApp();
  await createShared(app, {
    id: 'j-revive',
    code: '121212',
    expiresAt: new Date(Date.now() + 3600 * 1000).toISOString(),
  });
  await repos.journeys.update('j-revive', {
    expiresAt: new Date(Date.now() - 1000).toISOString(),
  });
  const before = await repos.journeys.getById('j-revive');

  // Absent expiry, explicit new expiry, and reactivation all refuse revival.
  for (const body of [
    { shareCodeHash: sha256Hex('121212') },
    { expiresAt: new Date(Date.now() + 3600 * 1000).toISOString() },
    { status: 'active' },
  ]) {
    const res = await request(app)
      .patch('/api/journeys/j-revive')
      .set('Authorization', ALICE)
      .send(body);
    // status:'active' on already-active journey is not reactivation; it is a
    // no-op update and must not revive the code either (lookup stays expired).
    if (body.status) {
      assert.equal(res.status, 200);
    } else {
      assert.equal(res.status, 400);
      assert.equal(res.body.error, 'SHARE_CODE_EXPIRED_ROTATE_REQUIRED');
    }
  }
  const after = await repos.journeys.getById('j-revive');
  assert.equal(after.shareCodeHash, before.shareCodeHash);
  assert.equal(after.expiresAt, before.expiresAt);
  const lookup = await request(app)
    .post('/api/public/journeys/lookup')
    .send({ shareCode: '121212' });
  assert.equal(lookup.body.status, 'expired');

  // Rotating to a genuinely new code without expiry gets the 60m default.
  const rotated = await request(app)
    .patch('/api/journeys/j-revive')
    .set('Authorization', ALICE)
    .send({ shareCodeHash: sha256Hex('343434') });
  assert.equal(rotated.status, 200);
  assert.ok(new Date(rotated.body.journey.expiresAt).getTime() > Date.now());

  // Valid extension of a live code saves the exact expiresAt.
  const newExpiry = new Date(Date.now() + 2 * 3600 * 1000).toISOString();
  const extended = await request(app)
    .patch('/api/journeys/j-revive')
    .set('Authorization', ALICE)
    .send({ expiresAt: newExpiry });
  assert.equal(extended.status, 200);
  assert.equal(extended.body.journey.expiresAt, newExpiry);

  // Legacy null-expiry code: touching share without rotating is refused.
  const family = await repos.families.resolveFamilyId('alice_uid', null);
  await repos.journeys.create({
    journeyId: 'j-legacy-2', familyId: family, userId: 'alice_uid',
    status: 'active', shareCodeHash: sha256Hex('565656'), expiresAt: null,
  });
  const legacyPatch = await request(app)
    .patch('/api/journeys/j-legacy-2')
    .set('Authorization', ALICE)
    .send({ expiresAt: new Date(Date.now() + 3600 * 1000).toISOString() });
  assert.equal(legacyPatch.status, 400);
  assert.equal(legacyPatch.body.error, 'SHARE_CODE_EXPIRED_ROTATE_REQUIRED');
});

test('H-04/M6. Timezone required, invalid calendar rejected, UTC+7 equals UTC instant', async () => {
  const { app } = await setupApp();
  for (const expiresAt of [
    '2027-01-01T10:00:00', // naive local, no timezone
    '2027-02-30T10:00:00Z', // invalid calendar day
    '2027-01-01T24:00:00Z', // invalid hour
  ]) {
    const res = await createShared(app, { id: `j-tz-${expiresAt}`, expiresAt });
    assert.equal(res.status, 400, expiresAt);
    assert.equal(res.body.error, 'SHARE_EXPIRY_INVALID');
  }
  // Client in UTC+7 sends +07:00 offset; stored instant must match UTC.
  const expiryUtcMs = Date.now() + 60 * 60 * 1000;
  const plus7 = new Date(expiryUtcMs + 7 * 3600 * 1000)
    .toISOString().replace('Z', '+07:00');
  const res = await createShared(app, { id: 'j-tz-ok', code: '787878', expiresAt: plus7 });
  assert.equal(res.status, 201);
  assert.equal(new Date(res.body.journey.expiresAt).getTime(),
    Math.floor(expiryUtcMs / 1000) * 1000 + (expiryUtcMs % 1000));
});

test('M8. By-code after completed: member 410, non-member 403', async () => {
  const { app } = await setupApp();
  await createShared(app, {
    id: 'j-done', code: '909090',
    expiresAt: new Date(Date.now() + 3600 * 1000).toISOString(),
  });
  await request(app).patch('/api/journeys/j-done')
    .set('Authorization', ALICE).send({ status: 'completed' });
  const member = await request(app)
    .get(`/api/journeys/by-code/${sha256Hex('909090')}`)
    .set('Authorization', BOB);
  assert.equal(member.status, 410);
  assert.equal(member.body.error, 'SHARE_JOURNEY_ENDED');
  const outsider = await request(app)
    .get(`/api/journeys/by-code/${sha256Hex('909090')}`)
    .set('Authorization', EVE);
  assert.equal(outsider.status, 403);
});

test('M7. Concurrent PATCH share changes: one wins, final state stays in policy', async () => {
  const { app, repos } = await setupApp();
  await createShared(app, {
    id: 'j-race', code: '135135',
    expiresAt: new Date(Date.now() + 3600 * 1000).toISOString(),
  });
  const [a, b] = await Promise.all([
    request(app).patch('/api/journeys/j-race')
      .set('Authorization', ALICE).send({ shareCodeHash: null }),
    request(app).patch('/api/journeys/j-race')
      .set('Authorization', ALICE)
      .send({ expiresAt: new Date(Date.now() + 2 * 3600 * 1000).toISOString() }),
  ]);
  const statuses = [a.status, b.status].sort();
  assert.ok(statuses[0] === 200 && (statuses[1] === 200 || statuses[1] === 409),
    `statuses=${statuses}`);
  const final = await repos.journeys.getById('j-race');
  // Never hash-without-expiry, whatever order won.
  assert.ok(!final.shareCodeHash || final.expiresAt);
  // Stale guard at repository level is refused outright.
  const stale = await repos.journeys.update('j-race',
    { expiresAt: new Date(Date.now() + 3600 * 1000).toISOString() },
    { expectedShareCodeHash: 'f'.repeat(64), expectedExpiresAt: null });
  assert.equal(stale, null);
});

test('H-02. Concurrent guest joins cannot exceed the limit (slow repository)', async () => {
  const rt = await setupRealtime({ guestJoinMaxAttempts: 3, guestJoinWindowMs: 60 * 1000 });
  try {
    const original = rt.repos.journeys.getPublicGuestViewByCodeHash;
    rt.repos.journeys.getPublicGuestViewByCodeHash = async (hash) => {
      await new Promise((resolve) => setTimeout(resolve, 300));
      return original(hash);
    };
    const guests = await Promise.all(
      Array.from({ length: 6 }, () => guestSocket(rt.port)),
    );
    const acks = await Promise.all(guests.map((g, i) => g.join(`20000${i}`)));
    const notFound = acks.filter((a) => a.includes('JOURNEY_NOT_FOUND')).length;
    const limited = acks.filter((a) => a.includes('RATE_LIMITED')).length;
    assert.equal(notFound, 3, acks.join(' | '));
    assert.equal(limited, 3, acks.join(' | '));
  } finally {
    rt.realtime.io?.close();
    await new Promise((resolve) => rt.server.close(resolve));
  }
});

test('H-03. Guest receives update before expiry (positive control), none after', async () => {
  const { app, server, realtime, port } = await setupRealtime();
  try {
    await createShared(app, {
      id: 'j-pos', code: '246246',
      expiresAt: new Date(Date.now() + 1500).toISOString(),
    });
    const guest = await guestSocket(port);
    assert.ok((await guest.join('246246')).includes('"ok":true'));
    await request(app).patch('/api/journeys/j-pos')
      .set('Authorization', ALICE)
      .send({ encryptedLatestLocation: 'ENC_BEFORE_EXPIRY' });
    const before = await guest.poll();
    assert.ok(before.includes('journey:update') && before.includes('ENC_BEFORE_EXPIRY'), before);

    await new Promise((resolve) => setTimeout(resolve, 1800));
    const ended = await guest.poll();
    assert.ok(ended.includes('journey:ended') && ended.includes('expired'), ended);

    await request(app).patch('/api/journeys/j-pos')
      .set('Authorization', ALICE)
      .send({ encryptedLatestLocation: 'ENC_AFTER_EXPIRY' });
    const after = await guest.poll(1200);
    assert.ok(!String(after).includes('ENC_AFTER_EXPIRY'), String(after));
  } finally {
    realtime.io?.close();
    await new Promise((resolve) => server.close(resolve));
  }
});

test('H-03. TTL shorten evicts sooner; TTL lengthen keeps guest; old timer does not kill new share', async () => {
  const { app, server, realtime, port } = await setupRealtime();
  try {
    // Shorten: 30s -> 1.2s, guest must be evicted at the new expiry.
    await createShared(app, {
      id: 'j-short', code: '111222',
      expiresAt: new Date(Date.now() + 30 * 1000).toISOString(),
    });
    const g1 = await guestSocket(port);
    assert.ok((await g1.join('111222')).includes('"ok":true'));
    await request(app).patch('/api/journeys/j-short')
      .set('Authorization', ALICE)
      .send({ expiresAt: new Date(Date.now() + 1200).toISOString() });
    await g1.poll(); // journey:update with new TTL
    await new Promise((resolve) => setTimeout(resolve, 1500));
    const ended = await g1.poll();
    assert.ok(ended.includes('journey:ended') && ended.includes('expired'), ended);

    // Lengthen: 1.2s -> 30s before expiry; guest survives past old expiry.
    await createShared(app, {
      id: 'j-long', code: '333444',
      expiresAt: new Date(Date.now() + 1200).toISOString(),
    });
    const g2 = await guestSocket(port);
    assert.ok((await g2.join('333444')).includes('"ok":true'));
    await request(app).patch('/api/journeys/j-long')
      .set('Authorization', ALICE)
      .send({ expiresAt: new Date(Date.now() + 30 * 1000).toISOString() });
    await g2.poll();
    await new Promise((resolve) => setTimeout(resolve, 1500));
    await request(app).patch('/api/journeys/j-long')
      .set('Authorization', ALICE)
      .send({ encryptedLatestLocation: 'ENC_STILL_ALIVE' });
    const alive = await g2.poll();
    assert.ok(alive.includes('ENC_STILL_ALIVE'), alive);

    // Rotate on same socket: old timer must not evict the new share.
    await createShared(app, {
      id: 'j-timer', code: '555666',
      expiresAt: new Date(Date.now() + 1200).toISOString(),
    });
    const g3 = await guestSocket(port);
    assert.ok((await g3.join('555666')).includes('"ok":true'));
    await request(app).patch('/api/journeys/j-timer')
      .set('Authorization', ALICE)
      .send({ shareCodeHash: sha256Hex('777888') });
    const revoked = await g3.poll();
    assert.ok(revoked.includes('journey:ended'), revoked);
    assert.ok((await g3.join('777888')).includes('"ok":true'));
    await new Promise((resolve) => setTimeout(resolve, 1500));
    await request(app).patch('/api/journeys/j-timer')
      .set('Authorization', ALICE)
      .send({ encryptedLatestLocation: 'ENC_NEW_SHARE' });
    const newShare = await g3.poll();
    assert.ok(newShare.includes('ENC_NEW_SHARE'), newShare);
  } finally {
    realtime.io?.close();
    await new Promise((resolve) => server.close(resolve));
  }
});

test('H-03. Cancel evicts connected guest', async () => {
  const { app, server, realtime, port } = await setupRealtime();
  try {
    await createShared(app, {
      id: 'j-cancel', code: '999000',
      expiresAt: new Date(Date.now() + 3600 * 1000).toISOString(),
    });
    const guest = await guestSocket(port);
    assert.ok((await guest.join('999000')).includes('"ok":true'));
    await request(app).patch('/api/journeys/j-cancel')
      .set('Authorization', ALICE)
      .send({ status: 'cancelled' });
    const poll = await guest.poll();
    assert.ok(poll.includes('journey:ended') && poll.includes('cancelled'), poll);
  } finally {
    realtime.io?.close();
    await new Promise((resolve) => server.close(resolve));
  }
});

test('Socket rate limit recovers after window', async () => {
  const rt = await setupRealtime({ guestJoinMaxAttempts: 2, guestJoinWindowMs: 1200 });
  try {
    const guest = await guestSocket(rt.port);
    assert.ok((await guest.join('400001')).includes('JOURNEY_NOT_FOUND'));
    assert.ok((await guest.join('400002')).includes('JOURNEY_NOT_FOUND'));
    assert.ok((await guest.join('400003')).includes('RATE_LIMITED'));
    await new Promise((resolve) => setTimeout(resolve, 1400));
    assert.ok((await guest.join('400004')).includes('JOURNEY_NOT_FOUND'));
  } finally {
    rt.realtime.io?.close();
    await new Promise((resolve) => rt.server.close(resolve));
  }
});

test('Trusted proxy integration: REST IP limiter and Socket guest IP use forwarded client', async () => {
  // REST: loopback peer trusted, XFF last hop is the client IP for IP limiter.
  const { app } = await setupApp({
    enableRateLimit: true,
    trustProxySetting: 'loopback',
    enforceHttps: false,
    byCodeRateLimitOptions: { windowMs: 60 * 1000, max: 10, ipMax: 2 },
  });
  for (const token of [EVE, BOB]) {
    const res = await request(app)
      .get(`/api/journeys/by-code/${sha256Hex('606060')}`)
      .set('Authorization', token)
      .set('X-Forwarded-For', '9.9.9.9, 198.51.100.23');
    assert.equal(res.status, 404);
  }
  const blocked = await request(app)
    .get(`/api/journeys/by-code/${sha256Hex('606060')}`)
    .set('Authorization', ALICE)
    .set('X-Forwarded-For', '1.1.1.1, 198.51.100.23');
  assert.equal(blocked.status, 429);
  // A different forwarded client IP is independent.
  const other = await request(app)
    .get(`/api/journeys/by-code/${sha256Hex('606060')}`)
    .set('Authorization', ALICE)
    .set('X-Forwarded-For', '198.51.100.24');
  assert.equal(other.status, 404);
});

// --- Đợt 2.1.2 ---

test('Unique effective code: concurrent create one wins 201 other 409; reuse after expiry', async () => {
  const { app, repos } = await setupApp();
  const expiry = new Date(Date.now() + 3600 * 1000).toISOString();
  const [a, b] = await Promise.all([
    createShared(app, { id: 'j-dup-a', code: '654321', expiresAt: expiry }),
    createShared(app, { id: 'j-dup-b', code: '654321', expiresAt: expiry }),
  ]);
  assert.deepEqual([a.status, b.status].sort(), [201, 409]);
  const conflict = a.status === 409 ? a : b;
  assert.equal(conflict.body.error, 'SHARE_CODE_IN_USE');

  // Rotate another journey onto the same live code also conflicts.
  await createShared(app, { id: 'j-dup-c', code: '111000', expiresAt: expiry });
  const rotate = await request(app).patch('/api/journeys/j-dup-c')
    .set('Authorization', ALICE)
    .send({ shareCodeHash: sha256Hex('654321'), expiresAt: expiry });
  assert.equal(rotate.status, 409);
  assert.equal(rotate.body.error, 'SHARE_CODE_IN_USE');

  // After the holder expires, the code can be reused.
  const holderId = a.status === 201 ? 'j-dup-a' : 'j-dup-b';
  await repos.journeys.update(holderId, {
    expiresAt: new Date(Date.now() - 1000).toISOString(),
  });
  const reuse = await request(app).patch('/api/journeys/j-dup-c')
    .set('Authorization', ALICE)
    .send({ shareCodeHash: sha256Hex('654321'), expiresAt: expiry });
  assert.equal(reuse.status, 200);
  const lookup = await request(app)
    .post('/api/public/journeys/lookup')
    .send({ shareCode: '654321' });
  assert.equal(lookup.body.journeyId, 'j-dup-c');
});

test('Barrier: guest update in-flight while revoke lands delivers no update packet', async () => {
  const { app, server, realtime, port, repos } = await setupRealtime();
  try {
    await createShared(app, {
      id: 'j-barrier', code: '222111',
      expiresAt: new Date(Date.now() + 3600 * 1000).toISOString(),
    });
    const guest = await guestSocket(port);
    assert.ok((await guest.join('222111')).includes('"ok":true'));
    // Positive control first.
    await request(app).patch('/api/journeys/j-barrier')
      .set('Authorization', ALICE)
      .send({ encryptedLatestLocation: 'ENC_OK' });
    assert.ok((await guest.poll()).includes('ENC_OK'));

    // Barrier inside hub revalidation: hold getById, revoke meanwhile.
    const originalGetById = repos.journeys.getById;
    let releaseBarrier;
    const barrier = new Promise((resolve) => { releaseBarrier = resolve; });
    let barrierArmed = true;
    repos.journeys.getById = async (id) => {
      if (barrierArmed && id === 'j-barrier') {
        barrierArmed = false;
        await barrier;
      }
      return originalGetById(id);
    };
    const updatePromise = realtime.emitJourneyGuestUpdate('j-barrier', {
      journeyId: 'j-barrier', status: 'active',
      expiresAt: new Date(Date.now() + 3600 * 1000).toISOString(),
      encryptedCurrentLocation: 'ENC_SHOULD_NOT_ARRIVE',
    }, { expectedShareCodeHash: sha256Hex('222111') });
    await new Promise((resolve) => setTimeout(resolve, 100));
    await request(app).patch('/api/journeys/j-barrier')
      .set('Authorization', ALICE)
      .send({ shareCodeHash: null, expectedShareCodeHash: sha256Hex('222111') });
    releaseBarrier();
    await updatePromise;
    repos.journeys.getById = originalGetById;

    const packets = [];
    let packet = await guest.poll(1500);
    while (packet !== 'NO_PACKET') {
      packets.push(packet);
      packet = await guest.poll(500);
    }
    const joined = packets.join('|');
    assert.ok(joined.includes('journey:ended'), joined);
    assert.ok(!joined.includes('ENC_SHOULD_NOT_ARRIVE'), joined);
    assert.ok(!joined.includes('journey:update'), joined);
  } finally {
    realtime.io?.close();
    await new Promise((resolve) => server.close(resolve));
  }
});

test('Revoke with stale expected hash is 409 and keeps current code', async () => {
  const { app } = await setupApp();
  await createShared(app, {
    id: 'j-expect', code: '333222',
    expiresAt: new Date(Date.now() + 3600 * 1000).toISOString(),
  });
  const stale = await request(app).patch('/api/journeys/j-expect')
    .set('Authorization', ALICE)
    .send({ shareCodeHash: null, expectedShareCodeHash: sha256Hex('999999') });
  assert.equal(stale.status, 409);
  const lookup = await request(app)
    .post('/api/public/journeys/lookup')
    .send({ shareCode: '333222' });
  assert.equal(lookup.body.status, 'active');
});

// --- Đợt 2.1.3 regression ---
test('HIGH-01 reuse after expiry: lookup returns effective journey both creation orders', async () => {
  for (const order of ['A-first', 'B-first']) {
    const { app, repos } = await setupApp();
    const expiry = new Date(Date.now() + 3600 * 1000).toISOString();
    const code = order === 'A-first' ? '101010' : '202020';
    const first = order === 'A-first' ? 'jA' : 'jB';
    const second = order === 'A-first' ? 'jB' : 'jA';
    // First-created journey exists without code; second uses code then expires.
    await request(app).post('/api/journeys').set('Authorization', ALICE)
      .send({ id: `${first}-${order}`, encryptedDestination: 'ENC' });
    await createShared(app, { id: `${second}-${order}`, code, expiresAt: expiry });
    await repos.journeys.update(`${second}-${order}`, {
      expiresAt: new Date(Date.now() - 1000).toISOString(),
    });
    // First-created journey now legitimately takes the code.
    const take = await request(app).patch(`/api/journeys/${first}-${order}`)
      .set('Authorization', ALICE)
      .send({ shareCodeHash: sha256Hex(code), expiresAt: expiry });
    assert.equal(take.status, 200, order);
    const lookup = await request(app)
      .post('/api/public/journeys/lookup').send({ shareCode: code });
    assert.equal(lookup.body.status, 'active', order);
    assert.equal(lookup.body.journeyId, `${first}-${order}`, order);
    const byCode = await request(app)
      .get(`/api/journeys/by-code/${sha256Hex(code)}`)
      .set('Authorization', BOB);
    assert.equal(byCode.status, 200, order);
    assert.equal(byCode.body.journey.journeyId, `${first}-${order}`, order);
  }
});

test('HIGH-02 barrier rotate: new guest never receives prior-session payload', async () => {
  const { app, server, realtime, port, repos } = await setupRealtime();
  try {
    await createShared(app, {
      id: 'j-session', code: '121212',
      expiresAt: new Date(Date.now() + 3600 * 1000).toISOString(),
    });
    const guestA = await guestSocket(port);
    assert.ok((await guestA.join('121212')).includes('"ok":true'));
    await request(app).patch('/api/journeys/j-session')
      .set('Authorization', ALICE)
      .send({ encryptedLatestLocation: 'ENC_CONTROL_A' });
    assert.ok((await guestA.poll()).includes('ENC_CONTROL_A'));

    const originalGetById = repos.journeys.getById;
    let releaseBarrier;
    const barrier = new Promise((resolve) => { releaseBarrier = resolve; });
    let armed = true;
    let signalEntered;
    const barrierEntered = new Promise((resolve) => { signalEntered = resolve; });
    repos.journeys.getById = async (id) => {
      if (armed && id === 'j-session') {
        armed = false;
        signalEntered();
        await barrier;
      }
      return originalGetById(id);
    };
    const staleUpdate = realtime.emitJourneyGuestUpdate('j-session', {
      journeyId: 'j-session', status: 'active',
      expiresAt: new Date(Date.now() + 3600 * 1000).toISOString(),
      encryptedCurrentLocation: 'ENC_PRIOR_SESSION',
    }, { expectedShareCodeHash: sha256Hex('121212') });
    await barrierEntered; // chắc chắn đã vào barrier, không delay cố định
    // Rotate + guest B joins with new code while stale update is held.
    await request(app).patch('/api/journeys/j-session')
      .set('Authorization', ALICE)
      .send({ shareCodeHash: sha256Hex('343434') });
    let endedA = '';
    for (let i = 0; i < 5 && !endedA.includes('journey:ended'); i += 1) {
      endedA += await guestA.poll(2000);
    }
    assert.ok(endedA.includes('journey:ended'), endedA);
    const guestB = await guestSocket(port);
    assert.ok((await guestB.join('343434')).includes('"ok":true'));
    releaseBarrier();
    await staleUpdate;
    repos.journeys.getById = originalGetById;

    const packetsB = [];
    let packet = await guestB.poll(800);
    while (packet !== 'NO_PACKET') {
      packetsB.push(packet);
      packet = await guestB.poll(300);
    }
    assert.ok(!packetsB.join('|').includes('ENC_PRIOR_SESSION'), packetsB.join('|'));

    // B still receives legitimate new-session control.
    const controlRes = await request(app).patch('/api/journeys/j-session')
      .set('Authorization', ALICE)
      .send({ encryptedLatestLocation: 'ENC_CONTROL_B' });
    assert.equal(controlRes.status, 200);
    let controlB = '';
    for (let i = 0; i < 5 && !controlB.includes('ENC_CONTROL_B'); i += 1) {
      controlB += await guestB.poll(2000);
    }
    assert.ok(controlB.includes('ENC_CONTROL_B'), controlB);
  } finally {
    realtime.io?.close();
    await new Promise((resolve) => server.close(resolve));
  }
});

// --- Đợt 2.1.4 regression ---
test('Stale expired payload does not end new valid guest session', async () => {
  const { app, server, realtime, port } = await setupRealtime();
  try {
    await createShared(app, {
      id: 'j-stale-ended', code: '565656',
      expiresAt: new Date(Date.now() + 3600 * 1000).toISOString(),
    });
    const guestB = await guestSocket(port);
    assert.ok((await guestB.join('565656')).includes('"ok":true'));
    // Payload phiên cũ đã hết hạn, expected hash của phiên cũ.
    await realtime.emitJourneyGuestUpdate('j-stale-ended', {
      journeyId: 'j-stale-ended', status: 'active',
      expiresAt: new Date(Date.now() - 1000).toISOString(),
      encryptedCurrentLocation: 'ENC_STALE_EXPIRED',
    }, { expectedShareCodeHash: sha256Hex('999888') });
    const packets = [];
    let packet = await guestB.poll(600);
    while (packet !== 'NO_PACKET') {
      packets.push(packet);
      packet = await guestB.poll(300);
    }
    assert.ok(!packets.join('|').includes('journey:ended'), packets.join('|'));
    assert.ok(!packets.join('|').includes('ENC_STALE_EXPIRED'), packets.join('|'));
    // B vẫn nhận update hợp lệ kế tiếp.
    await request(app).patch('/api/journeys/j-stale-ended')
      .set('Authorization', ALICE)
      .send({ encryptedLatestLocation: 'ENC_B_STILL_ALIVE' });
    let control = '';
    for (let i = 0; i < 5 && !control.includes('ENC_B_STILL_ALIVE'); i += 1) {
      control += await guestB.poll(2000);
    }
    assert.ok(control.includes('ENC_B_STILL_ALIVE'), control);
    // Revoke hợp lệ vẫn kết thúc đúng phiên.
    await request(app).patch('/api/journeys/j-stale-ended')
      .set('Authorization', ALICE)
      .send({ shareCodeHash: null, expectedShareCodeHash: sha256Hex('565656') });
    let ended = '';
    for (let i = 0; i < 5 && !ended.includes('journey:ended'); i += 1) {
      ended += await guestB.poll(2000);
    }
    assert.ok(ended.includes('journey:ended'), ended);
  } finally {
    realtime.io?.close();
    await new Promise((resolve) => server.close(resolve));
  }
});

// --- Đợt 2.1.5 regression ---
test('Stale PATCH expired lookup does not end new guest session B', async () => {
  const { app, server, realtime, port, repos } = await setupRealtime();
  try {
    await createShared(app, {
      id: 'j-patch-stale', code: '676767',
      expiresAt: new Date(Date.now() + 3600 * 1000).toISOString(),
    });
    const guestA = await guestSocket(port);
    assert.ok((await guestA.join('676767')).includes('"ok":true'));

    const originalView = repos.journeys.getPublicGuestViewByCodeHash;
    let releaseBarrier;
    let signalEntered;
    const barrier = new Promise((resolve) => { releaseBarrier = resolve; });
    const barrierEntered = new Promise((resolve) => { signalEntered = resolve; });
    let armed = true;
    repos.journeys.getPublicGuestViewByCodeHash = async (hash) => {
      if (armed && hash === sha256Hex('676767')) {
        armed = false;
        // Chụp kết quả lookup phiên A trước khi rotate, giữ bằng barrier.
        const view = await originalView(hash);
        signalEntered();
        await barrier;
        return { ...view, isExpired: true };
      }
      return originalView(hash);
    };
    const patchA = (async () => request(app).patch('/api/journeys/j-patch-stale')
      .set('Authorization', ALICE)
      .send({ encryptedLatestLocation: 'ENC_A_OLD' }))();
    await barrierEntered;

    // Rotate sang B, B tham gia và nhận newBefore.
    const rotate = await request(app).patch('/api/journeys/j-patch-stale')
      .set('Authorization', ALICE)
      .send({ shareCodeHash: sha256Hex('787878') });
    assert.equal(rotate.status, 200);
    assert.equal(rotate.body.journey.shareCodeHash, sha256Hex('787878'));
    const guestB = await guestSocket(port);
    assert.ok((await guestB.join('787878')).includes('"ok":true'));
    await request(app).patch('/api/journeys/j-patch-stale')
      .set('Authorization', ALICE)
      .send({ encryptedLatestLocation: 'ENC_NEW_BEFORE' });
    let before = '';
    for (let i = 0; i < 5 && !before.includes('ENC_NEW_BEFORE'); i += 1) {
      before += await guestB.poll(2000);
    }
    assert.ok(before.includes('ENC_NEW_BEFORE'), before);

    releaseBarrier();
    const patchARes = await patchA;
    assert.equal(patchARes.status, 200);
    repos.journeys.getPublicGuestViewByCodeHash = originalView;

    const packets = [];
    let packet = await guestB.poll(600);
    while (packet !== 'NO_PACKET') {
      packets.push(packet);
      packet = await guestB.poll(300);
    }
    assert.ok(!packets.join('|').includes('journey:ended'), packets.join('|'));
    assert.ok(!packets.join('|').includes('ENC_A_OLD'), packets.join('|'));

    await request(app).patch('/api/journeys/j-patch-stale')
      .set('Authorization', ALICE)
      .send({ encryptedLatestLocation: 'ENC_NEW_AFTER' });
    let after = '';
    for (let i = 0; i < 5 && !after.includes('ENC_NEW_AFTER'); i += 1) {
      after += await guestB.poll(2000);
    }
    assert.ok(after.includes('ENC_NEW_AFTER'), after);

    // Thu hồi B thực sự phát ended.
    await request(app).patch('/api/journeys/j-patch-stale')
      .set('Authorization', ALICE)
      .send({ shareCodeHash: null, expectedShareCodeHash: sha256Hex('787878') });
    let ended = '';
    for (let i = 0; i < 5 && !ended.includes('journey:ended'); i += 1) {
      ended += await guestB.poll(2000);
    }
    assert.ok(ended.includes('journey:ended'), ended);
  } finally {
    realtime.io?.close();
    await new Promise((resolve) => server.close(resolve));
  }
});
