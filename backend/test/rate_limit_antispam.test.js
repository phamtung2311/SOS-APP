// Đợt 2.2 — Chống brute-force và spam backend.
// Dữ liệu giả, memory repository, loopback. Không Firebase/SMS/SOS thật:
// FCM và telemetry đều là mock trong bộ nhớ.
import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import crypto from 'node:crypto';
import request from 'supertest';
import WebSocket from 'ws';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { createRealtimeHub } from '../src/realtime/socket.js';
import { createMemoryRateLimitStore } from '../src/middleware/rateLimit.js';
import { makeFamily } from './helpers/family.js';

const TOKENS = {
  'mom-token': { uid: 'mom_uid', email: 'mom@example.com', name: 'Mẹ' },
  'dad-token': { uid: 'dad_uid', email: 'dad@example.com', name: 'Bố' },
  'kid-token': { uid: 'kid_uid', email: 'kid@example.com', name: 'Con' },
  'eve-token': { uid: 'eve_uid', email: 'eve@example.com', name: 'Eve' },
};
const tokenVerifier = async (token) => {
  const user = TOKENS[token];
  if (!user) throw new Error('INVALID_TOKEN');
  return user;
};
const auth = (req, who) => req.set('Authorization', `Bearer ${who}-token`);

async function setupApp(options = {}) {
  const repos = createMemoryRepositories();
  const family = await makeFamily(repos, 'mom_uid', [
    { uid: 'dad_uid', role: 'parent' },
    { uid: 'kid_uid', role: 'child' },
  ]);
  const emitted = [];
  const realtime = {
    emitToUser: (uid, event, payload) => emitted.push({ uid, event, payload }),
    emitToUsers: (uids, event, payload) => emitted.push({ uids, event, payload }),
    emitToRoom: (room, event, payload) => emitted.push({ room, event, payload }),
  };
  const telemetryEvents = [];
  const app = createApp({
    repos,
    realtime,
    tokenVerifier,
    fcmService: {
      sendFamilyAlertNotification: async () => ({ successCount: 0 }),
      sendGeofenceExitNotification: async () => ({ successCount: 0 }),
      sendSosNotification: async () => ({ successCount: 0 }),
    },
    telemetryService: {
      recordEvent: async (event) => { telemetryEvents.push(event); },
      emitSosAlert: async () => null,
    },
    enableRateLimit: true,
    ...options,
  });
  return { app, repos, family, emitted, telemetryEvents };
}

const chatBody = (id) => ({
  id,
  ciphertextBase64: 'Y2lwaGVy',
  nonceBase64: 'bm9uY2U=',
  macBase64: 'bWFj',
});

test('invite code: đúng ngưỡng 5/10 phút/UID, vượt bị 429 + Retry-After, UID khác độc lập', async () => {
  const { app, family } = await setupApp();
  for (let i = 0; i < 5; i += 1) {
    const res = await auth(request(app).post(`/api/families/${family.id}/invite-codes`), 'mom')
      .send({ role: 'child' });
    assert.equal(res.status, 201, `lượt ${i + 1}`);
  }
  const blocked = await auth(request(app).post(`/api/families/${family.id}/invite-codes`), 'mom')
    .send({ role: 'child', uid: 'dad_uid' }); // UID tự khai trong body không đổi quota
  assert.equal(blocked.status, 429);
  assert.equal(blocked.body.error, 'INVITE_CODE_RATE_LIMITED');
  assert.ok(Number(blocked.headers['retry-after']) >= 1);
  assert.ok(blocked.body.retryAfterSeconds >= 1);
  assert.equal(blocked.body.code, undefined);

  const dad = await auth(request(app).post(`/api/families/${family.id}/invite-codes`), 'dad')
    .send({ role: 'child' });
  assert.equal(dad.status, 201);
});

test('family invitation: giới hạn theo UID, cặp gửi-nhận và người nhận; chặn không tạo side effect', async () => {
  const { app, repos, family } = await setupApp();
  // Cùng người nhận: 3 lượt đầu vào handler (1 tạo + 2 conflict), lượt 4 bị quota cặp chặn.
  for (let i = 0; i < 3; i += 1) {
    const res = await auth(request(app).post(`/api/families/${family.id}/invitations`), 'mom')
      .send({ email: 'target@example.com', role: 'child' });
    assert.ok([201, 409].includes(res.status), `lượt ${i + 1}: ${res.status}`);
  }
  const before = await repos.families.listFamilyInvitations(family.id);
  const pairBlocked = await auth(request(app).post(`/api/families/${family.id}/invitations`), 'mom')
    .send({ email: 'target@example.com', role: 'child' });
  assert.equal(pairBlocked.status, 429);
  assert.equal(pairBlocked.body.error, 'FAMILY_INVITATION_RATE_LIMITED');
  const after = await repos.families.listFamilyInvitations(family.id);
  assert.equal(after.length, before.length);

  // Thêm 7 người nhận khác = đủ 10/15 phút/UID, lượt 11 bị chặn theo UID.
  for (let i = 0; i < 7; i += 1) {
    const res = await auth(request(app).post(`/api/families/${family.id}/invitations`), 'mom')
      .send({ email: `person${i}@example.com`, role: 'child' });
    assert.equal(res.status, 201);
  }
  const uidBlocked = await auth(request(app).post(`/api/families/${family.id}/invitations`), 'mom')
    .send({ email: 'another@example.com', role: 'child' });
  assert.equal(uidBlocked.status, 429);

  // Người nhận có trần riêng xuyên UID gửi (ghi đè ngưỡng nhỏ để test nhanh).
  const small = await setupApp({
    antiSpamRateLimitOptions: {
      family_invitation: { recipient: { max: 2, windowMs: 60_000 } },
    },
  });
  await auth(request(small.app).post(`/api/families/${small.family.id}/invitations`), 'mom')
    .send({ email: 'shared@example.com', role: 'child' });
  await auth(request(small.app).post(`/api/families/${small.family.id}/invitations`), 'dad')
    .send({ email: 'shared@example.com', role: 'child' });
  const recipientBlocked = await auth(
    request(small.app).post(`/api/families/${small.family.id}/invitations`), 'mom',
  ).send({ email: 'shared@example.com', role: 'child' });
  assert.equal(recipientBlocked.status, 429);
});

test('chat: hai đường gửi tin dùng chung quota 30/10 giây/UID, chặn không lưu tin', async () => {
  const { app, repos, family } = await setupApp();
  const chat = await repos.chats.getByFamilyId(family.id);
  for (let i = 0; i < 30; i += 1) {
    const path = i % 2 === 0
      ? `/api/families/${family.id}/chat/messages`
      : `/api/chats/${chat.chatId}/messages`;
    const res = await auth(request(app).post(path), 'mom').send(chatBody(`msg-${i}`));
    assert.equal(res.status, 201, `tin ${i + 1}`);
  }
  const blocked = await auth(request(app).post(`/api/chats/${chat.chatId}/messages`), 'mom')
    .send(chatBody('msg-blocked'));
  assert.equal(blocked.status, 429);
  assert.equal(blocked.body.error, 'CHAT_RATE_LIMITED');
  assert.ok(Number(blocked.headers['retry-after']) >= 1);
  assert.equal((await repos.chats.listMessages(chat.chatId)).length, 30);

  const kid = await auth(request(app).post(`/api/chats/${chat.chatId}/messages`), 'kid')
    .send(chatBody('msg-kid'));
  assert.equal(kid.status, 201);
});

test('chat: quota phút độc lập với quota burst', async () => {
  const { app, repos, family } = await setupApp({
    antiSpamRateLimitOptions: {
      chat_message: {
        burst: { max: 100, windowMs: 10_000 },
        minute: { max: 3, windowMs: 60_000 },
      },
    },
  });
  const chat = await repos.chats.getByFamilyId(family.id);
  for (let i = 0; i < 3; i += 1) {
    const res = await auth(request(app).post(`/api/chats/${chat.chatId}/messages`), 'mom')
      .send(chatBody(`minute-${i}`));
    assert.equal(res.status, 201);
  }
  const blocked = await auth(request(app).post(`/api/chats/${chat.chatId}/messages`), 'mom')
    .send(chatBody('minute-blocked'));
  assert.equal(blocked.status, 429);
});

test('call: 5/phút/UID, tối đa 3/phút tới cùng người nhận; nhận/kết thúc không bị chặn', async () => {
  const { app, emitted } = await setupApp();
  let firstCallId = null;
  for (let i = 0; i < 3; i += 1) {
    const res = await auth(request(app).post('/api/calls'), 'mom')
      .send({ receiverUid: 'kid_uid' });
    assert.equal(res.status, 201);
    firstCallId ??= res.body.call.callId;
  }
  const pairBlocked = await auth(request(app).post('/api/calls'), 'mom')
    .send({ receiverUid: 'kid_uid' });
  assert.equal(pairBlocked.status, 429);
  assert.equal(pairBlocked.body.error, 'CALL_RATE_LIMITED');
  // Repository gộp cuộc gọi ringing cùng cặp; đếm sự kiện phát ra để
  // chứng minh lượt bị chặn không tạo side effect.
  assert.equal(emitted.filter((entry) => entry.event === 'call:updated').length, 6);

  for (let i = 0; i < 2; i += 1) {
    const res = await auth(request(app).post('/api/calls'), 'mom')
      .send({ receiverUid: 'dad_uid' });
    assert.equal(res.status, 201);
  }
  const uidBlocked = await auth(request(app).post('/api/calls'), 'mom')
    .send({ receiverUid: 'dad_uid' });
  assert.equal(uidBlocked.status, 429);

  // Người nhận vẫn nhận cuộc gọi, người gọi vẫn kết thúc được dù đã hết quota tạo.
  const accepted = await auth(request(app).patch(`/api/calls/${firstCallId}`), 'kid')
    .send({ status: 'connected' });
  assert.equal(accepted.status, 200);
  const ended = await auth(request(app).patch(`/api/calls/${firstCallId}`), 'mom')
    .send({ status: 'ended' });
  assert.equal(ended.status, 200);

  const kidCall = await auth(request(app).post('/api/calls'), 'kid')
    .send({ receiverUid: 'mom_uid' });
  assert.equal(kidCall.status, 201);
});

test('location/geofence/pickup-ping có limiter riêng theo UID', async () => {
  const { app, repos, family } = await setupApp({
    antiSpamRateLimitOptions: {
      location_update: { uid: { max: 2, windowMs: 60_000 } },
      geofence_event: {
        burst: { max: 2, windowMs: 60_000 },
        window: { max: 10, windowMs: 600_000 },
      },
      pickup_ping: {
        burst: { max: 1, windowMs: 60_000 },
        window: { max: 5, windowMs: 600_000 },
      },
    },
  });
  for (let i = 0; i < 2; i += 1) {
    const res = await auth(request(app).put('/api/locations/me'), 'kid')
      .send({ isSharing: true, encryptedPos: `ENC_${i}` });
    assert.equal(res.status, 200);
  }
  const locationBlocked = await auth(request(app).put('/api/locations/me'), 'kid')
    .send({ isSharing: true, encryptedPos: 'ENC_BLOCKED' });
  assert.equal(locationBlocked.status, 429);
  assert.equal(locationBlocked.body.error, 'LOCATION_RATE_LIMITED');

  const geoBody = (id) => ({
    eventId: id, encryptedEvent: 'ENC_GEO', fenceName: 'Nhà', action: 'exit',
  });
  for (let i = 0; i < 2; i += 1) {
    const res = await auth(request(app).post('/api/geofence-events'), 'kid')
      .send(geoBody(`geo-${i}`));
    assert.equal(res.status, 201);
  }
  const geoBlocked = await auth(request(app).post('/api/geofence-events'), 'kid')
    .send(geoBody('geo-blocked'));
  assert.equal(geoBlocked.status, 429);
  assert.equal(geoBlocked.body.error, 'GEOFENCE_RATE_LIMITED');

  const ping = () => auth(request(app).post(`/api/families/${family.id}/pickup-ping`), 'kid')
    .send({ encryptedLocation: 'ENC_PICKUP' });
  assert.equal((await ping()).status, 201);
  const alertsBefore = (await repos.families.listAlerts(family.id)).length;
  const pingBlocked = await ping();
  assert.equal(pingBlocked.status, 429);
  assert.equal(pingBlocked.body.error, 'PICKUP_PING_RATE_LIMITED');
  assert.equal((await repos.families.listAlerts(family.id)).length, alertsBefore);
});

test('hết cửa sổ quota tự phục hồi', async () => {
  let now = 1_700_000_000_000;
  const { app, family } = await setupApp({
    antiSpamRateLimitOptions: {
      nowProvider: () => now,
      invite_code: { uid: { max: 2, windowMs: 1000 } },
    },
  });
  for (let i = 0; i < 2; i += 1) {
    const res = await auth(request(app).post(`/api/families/${family.id}/invite-codes`), 'mom')
      .send({ role: 'child' });
    assert.equal(res.status, 201);
  }
  const blocked = await auth(request(app).post(`/api/families/${family.id}/invite-codes`), 'mom')
    .send({ role: 'child' });
  assert.equal(blocked.status, 429);
  now += 1001;
  const recovered = await auth(request(app).post(`/api/families/${family.id}/invite-codes`), 'mom')
    .send({ role: 'child' });
  assert.equal(recovered.status, 201);
});

test('request đồng thời không vượt ngưỡng và không tạo side effect thừa', async () => {
  const { app, emitted } = await setupApp({
    antiSpamRateLimitOptions: {
      call_create: {
        uid: { max: 3, windowMs: 60_000 },
        pair: { max: 10, windowMs: 60_000 },
      },
    },
  });
  const responses = await Promise.all(
    Array.from({ length: 10 }, () =>
      auth(request(app).post('/api/calls'), 'mom').send({ receiverUid: 'kid_uid' })),
  );
  assert.equal(responses.filter((res) => res.status === 201).length, 3);
  assert.equal(responses.filter((res) => res.status === 429).length, 7);
  // Repository gộp cuộc gọi ringing cùng cặp; đếm sự kiện phát ra để
  // chứng minh lượt bị chặn không tạo side effect.
  assert.equal(emitted.filter((entry) => entry.event === 'call:updated').length, 6);
});

test('IP giả mạo không né được quota UID', async () => {
  const { app, family } = await setupApp({
    antiSpamRateLimitOptions: {
      invite_code: { uid: { max: 2, windowMs: 60_000 } },
    },
  });
  for (let i = 0; i < 2; i += 1) {
    const res = await auth(request(app).post(`/api/families/${family.id}/invite-codes`), 'mom')
      .set('X-Forwarded-For', `203.0.113.${i + 1}`)
      .send({ role: 'child' });
    assert.equal(res.status, 201);
  }
  const blocked = await auth(request(app).post(`/api/families/${family.id}/invite-codes`), 'mom')
    .set('X-Forwarded-For', '198.51.100.99')
    .send({ role: 'child' });
  assert.equal(blocked.status, 429);
});

test('chat spam không chiếm quota SOS; SOS, ack và hủy vẫn qua', async () => {
  const { app } = await setupApp({
    antiSpamRateLimitOptions: {
      chat_message: {
        burst: { max: 2, windowMs: 10_000 },
        minute: { max: 2, windowMs: 60_000 },
      },
    },
  });
  const familyRes = await auth(request(app).get('/api/families/me'), 'mom');
  const familyId = familyRes.body.families[0].id;
  for (let i = 0; i < 2; i += 1) {
    const res = await auth(request(app).post(`/api/families/${familyId}/chat/messages`), 'mom')
      .send(chatBody(`sos-chat-${i}`));
    assert.equal(res.status, 201);
  }
  const chatBlocked = await auth(request(app).post(`/api/families/${familyId}/chat/messages`), 'mom')
    .send(chatBody('sos-chat-blocked'));
  assert.equal(chatBlocked.status, 429);

  const sos = await auth(request(app).post('/api/sos-events'), 'mom').send({
    sosId: 'sos-antispam-1',
    encryptedEvent: 'cipher-event',
    encryptedLocation: 'cipher-location',
    nonce: 'nonce-antispam-1',
  });
  assert.equal(sos.status, 201);
  const ack = await auth(request(app).post('/api/sos-events/sos-antispam-1/ack'), 'kid')
    .send({});
  assert.equal(ack.status, 201);
  const cancelled = await auth(request(app).patch('/api/sos-events/sos-antispam-1'), 'mom')
    .send({ status: 'cancelled' });
  assert.equal(cancelled.status, 200);
});

test('quota store: nguyên tử nhiều giới hạn, dọn hết hạn và trần số khóa', () => {
  let now = 1_000_000;
  const store = createMemoryRateLimitStore({
    maxKeys: 3,
    nowProvider: () => now,
  });
  const entries = [
    { scope: 'a', key: 'a:1', windowMs: 1000, max: 1 },
    { scope: 'b', key: 'b:1', windowMs: 1000, max: 10 },
  ];
  assert.equal(store.reserve(entries).ok, true);
  const blocked = store.reserve(entries);
  assert.equal(blocked.ok, false);
  assert.equal(blocked.blockedScope, 'a');
  // Lượt bị chặn không trừ quota b: b vẫn còn đủ 9 lượt sau lượt đầu.
  for (let i = 0; i < 9; i += 1) {
    assert.equal(store.reserve([entries[1]]).ok, true);
  }
  assert.equal(store.reserve([entries[1]]).ok, false);

  now += 1001;
  store.pruneExpired();
  assert.equal(store.size(), 0);
  for (let i = 0; i < 10; i += 1) {
    store.reserve([{ scope: 'x', key: `x:${i}`, windowMs: 60_000, max: 1 }]);
  }
  assert.ok(store.size() <= 3);
});

async function socketClient(port, authPayload) {
  const ws = new WebSocket(`ws://127.0.0.1:${port}/socket.io/?EIO=4&transport=websocket`);
  const queue = [];
  const waiters = [];
  ws.on('message', (data) => {
    const packet = data.toString();
    if (packet === '2') { ws.send('3'); return; }
    const waiter = waiters.shift();
    if (waiter) waiter(packet);
    else queue.push(packet);
  });
  await new Promise((resolve, reject) => {
    ws.once('open', resolve);
    ws.once('error', reject);
  });
  let ackId = 0;
  async function nextPacket(timeoutMs = 5000) {
    if (queue.length) return queue.shift();
    return new Promise((resolve) => {
      const waiter = (packet) => { clearTimeout(timer); resolve(packet); };
      const timer = setTimeout(() => resolve('NO_PACKET'), timeoutMs);
      waiters.push(waiter);
    });
  }
  async function pollUntil(predicate) {
    const deadline = Date.now() + 5000;
    let seen = '';
    while (Date.now() < deadline) {
      const packet = await nextPacket(Math.max(100, deadline - Date.now()));
      if (packet === 'NO_PACKET') break;
      seen += packet;
      if (predicate(packet)) return packet;
    }
    return seen || 'NO_PACKET';
  }
  await nextPacket();
  ws.send(`40${JSON.stringify(authPayload)}`);
  await pollUntil((packet) => packet.startsWith('40'));
  return {
    async emit(event, payload) {
      ackId += 1;
      const id = ackId;
      ws.send(`42${id}${JSON.stringify([event, payload])}`);
      return pollUntil((packet) => packet.includes(`43${id}[`));
    },
    close() { ws.close(); },
  };
}

test('REST guest lookup và Socket guest join dùng chung quota thất bại', async () => {
  const repos = createMemoryRepositories();
  await makeFamily(repos, 'mom_uid', ['kid_uid']);
  const server = http.createServer();
  const realtime = createRealtimeHub({
    server,
    repos,
    tokenVerifier,
    guestJoinMaxAttempts: 3,
    guestJoinWindowMs: 60_000,
    socketJoinMaxPerMinute: 2,
  });
  const app = createApp({
    repos,
    realtime,
    tokenVerifier,
    enableRateLimit: true,
  });
  server.on('request', app);
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();
  const guest = await socketClient(port, { mode: 'guest' });
  const member = await socketClient(port, { token: 'mom-token' });
  try {
    for (let i = 0; i < 2; i += 1) {
      const res = await request(app).post('/api/public/journeys/lookup')
        .send({ shareCode: `10000${i}` });
      assert.equal(res.status, 404);
    }
    const socketFail = await guest.emit('guest:join_journey', { shareCode: '100002' });
    assert.ok(socketFail.includes('JOURNEY_NOT_FOUND'), socketFail);
    const socketBlocked = await guest.emit('guest:join_journey', { shareCode: '100003' });
    assert.ok(socketBlocked.includes('RATE_LIMITED'), socketBlocked);
    assert.ok(socketBlocked.includes('GUEST_CODE_RATE_LIMITED'), socketBlocked);
    assert.ok(socketBlocked.includes('retryAfterSeconds'), socketBlocked);
    const restBlocked = await request(app).post('/api/public/journeys/lookup')
      .send({ shareCode: '100004' });
    assert.equal(restBlocked.status, 429);
    assert.equal(restBlocked.body.error, 'GUEST_LOOKUP_RATE_LIMITED');
    assert.ok(Number(restBlocked.headers['retry-after']) >= 1);

    // Socket đã xác thực: join phòng cũng có quota riêng theo UID.
    assert.ok((await member.emit('join', 'invalid-room')).includes('FORBIDDEN'));
    assert.ok((await member.emit('join', 'invalid-room')).includes('FORBIDDEN'));
    const joinBlocked = await member.emit('join', 'invalid-room');
    assert.ok(joinBlocked.includes('SOCKET_JOIN_RATE_LIMITED'), joinBlocked);
  } finally {
    guest.close();
    member.close();
    realtime.io?.close();
    await new Promise((resolve) => server.close(resolve));
  }
});

test('trusted proxy: guest quota theo IP cuối XFF, IP khác độc lập', async () => {
  const { app } = await setupApp({
    trustProxySetting: 'loopback',
    enforceHttps: false,
    guestLookupRateLimitOptions: { windowMs: 60_000, max: 2 },
  });
  for (let i = 0; i < 2; i += 1) {
    const res = await request(app).post('/api/public/journeys/lookup')
      .set('X-Forwarded-For', '9.9.9.9, 198.51.100.23')
      .send({ shareCode: `20000${i}` });
    assert.equal(res.status, 404);
  }
  const blocked = await request(app).post('/api/public/journeys/lookup')
    .set('X-Forwarded-For', '1.1.1.1, 198.51.100.23')
    .send({ shareCode: '200009' });
  assert.equal(blocked.status, 429);
  const otherIp = await request(app).post('/api/public/journeys/lookup')
    .set('X-Forwarded-For', '198.51.100.24')
    .send({ shareCode: '200009' });
  assert.equal(otherIp.status, 404);
});

const sha256Hex = (value) => crypto.createHash('sha256').update(value).digest('hex');

test('2.2.1 revoke thuần túy không bị quota rotate đã hết chặn; sai phiên vẫn 409', async () => {
  const { app } = await setupApp({
    antiSpamRateLimitOptions: {
      journey_share_mutation: { uid: { max: 2, windowMs: 600_000 } },
    },
  });
  const created = await auth(request(app).post('/api/journeys'), 'mom').send({
    id: 'j-revoke-221',
    encryptedDestination: 'ENC_DEST',
    encryptedLatestLocation: 'ENC_LOC',
    shareCodeHash: sha256Hex('111222'),
  });
  assert.equal(created.status, 201);
  for (const code of ['333444', '555666']) {
    const rotated = await auth(request(app).patch('/api/journeys/j-revoke-221'), 'mom')
      .send({ shareCodeHash: sha256Hex(code) });
    assert.equal(rotated.status, 200);
  }
  const rotateBlocked = await auth(request(app).patch('/api/journeys/j-revoke-221'), 'mom')
    .send({ shareCodeHash: sha256Hex('777888') });
  assert.equal(rotateBlocked.status, 429);
  assert.equal(rotateBlocked.body.error, 'JOURNEY_SHARE_RATE_LIMITED');

  // Lợi dụng nhãn revoke kèm mutation khác vẫn chịu quota rotate.
  const abuse = await auth(request(app).patch('/api/journeys/j-revoke-221'), 'mom').send({
    shareCodeHash: null,
    expectedShareCodeHash: sha256Hex('555666'),
    status: 'completed',
  });
  assert.equal(abuse.status, 429);

  const wrongSession = await auth(request(app).patch('/api/journeys/j-revoke-221'), 'mom')
    .send({ shareCodeHash: null, expectedShareCodeHash: sha256Hex('111222') });
  assert.equal(wrongSession.status, 409);
  assert.equal(wrongSession.body.error, 'JOURNEY_SHARE_CONFLICT');

  const revoked = await auth(request(app).patch('/api/journeys/j-revoke-221'), 'mom')
    .send({ shareCodeHash: null, expectedShareCodeHash: sha256Hex('555666') });
  assert.equal(revoked.status, 200);
  assert.equal(revoked.body.journey.shareCodeHash, null);
  const guest = await request(app).post('/api/public/journeys/lookup')
    .send({ shareCode: '555666' });
  assert.equal(guest.status, 404);
});

test('2.2.1 SOS ack/elder checkin dedup theo sự kiện/gia đình, không khóa xác nhận mới', async () => {
  const { app, repos, family } = await setupApp({
    antiSpamRateLimitOptions: {
      sos_ack: {
        event: { max: 2, windowMs: 60_000 },
        uid_failure: { max: 2, windowMs: 60_000 },
      },
      elder_checkin: {
        family: { max: 2, windowMs: 3_600_000 },
        uid_failure: { max: 2, windowMs: 3_600_000 },
      },
    },
  });
  for (const sosId of ['sos-221-a', 'sos-221-b']) {
    const sos = await auth(request(app).post('/api/sos-events'), 'mom').send({
      sosId,
      encryptedEvent: 'cipher-event',
      encryptedLocation: 'cipher-location',
      nonce: `nonce-${sosId}`,
    });
    assert.equal(sos.status, 201);
  }
  for (let i = 0; i < 2; i += 1) {
    const ack = await auth(request(app).post('/api/sos-events/sos-221-a/ack'), 'kid').send({});
    assert.equal(ack.status, 201);
  }
  const sameEventBlocked = await auth(
    request(app).post('/api/sos-events/sos-221-a/ack'), 'kid',
  ).send({});
  assert.equal(sameEventBlocked.status, 429);
  assert.equal(sameEventBlocked.body.error, 'SOS_ACK_RATE_LIMITED');
  const newEventAck = await auth(request(app).post('/api/sos-events/sos-221-b/ack'), 'kid')
    .send({});
  assert.equal(newEventAck.status, 201);

  // Quota UID chỉ tính ack thất bại: 2 lượt fake qua handler, lượt 3 bị chặn.
  for (const sosId of ['sos-fake-1', 'sos-fake-2']) {
    const fake = await auth(request(app).post(`/api/sos-events/${sosId}/ack`), 'kid').send({});
    assert.equal(fake.status, 404);
  }
  const fakeBlocked = await auth(request(app).post('/api/sos-events/sos-fake-3/ack'), 'kid')
    .send({});
  assert.equal(fakeBlocked.status, 429);

  for (let i = 0; i < 2; i += 1) {
    const checkin = await auth(
      request(app).post(`/api/families/${family.id}/elder-checkin`), 'mom',
    ).send({});
    assert.equal(checkin.status, 200);
  }
  const sameFamilyBlocked = await auth(
    request(app).post(`/api/families/${family.id}/elder-checkin`), 'mom',
  ).send({});
  assert.equal(sameFamilyBlocked.status, 429);
  const secondFamily = await makeFamily(repos, 'mom_uid', [
    { uid: 'kid_uid', role: 'child' },
  ]);
  const newFamilyCheckin = await auth(
    request(app).post(`/api/families/${secondFamily.id}/elder-checkin`), 'mom',
  ).send({});
  assert.equal(newFamilyCheckin.status, 200);
});

test('2.2.1 health mặc định rộng hơn 60/phút/IP cho nhiều thiết bị cùng NAT', async () => {
  const { app } = await setupApp();
  for (let i = 0; i < 65; i += 1) {
    const res = await request(app).get('/health');
    assert.equal(res.status, 200, `health ${i + 1}`);
  }
});

test('2.2.1 guest đúng mã vượt trần tổng cũ 30 vẫn qua; brute-force thất bại vẫn bị khóa', async () => {
  const { app } = await setupApp();
  const created = await auth(request(app).post('/api/journeys'), 'mom').send({
    id: 'j-guest-221',
    encryptedDestination: 'ENC_DEST',
    encryptedLatestLocation: 'ENC_LOC',
    shareCodeHash: sha256Hex('123456'),
  });
  assert.equal(created.status, 201);
  for (let i = 0; i < 35; i += 1) {
    const res = await request(app).post('/api/public/journeys/lookup')
      .send({ shareCode: '123456' });
    assert.equal(res.status, 200, `lookup đúng ${i + 1}`);
  }
  for (let i = 0; i < 10; i += 1) {
    const res = await request(app).post('/api/public/journeys/lookup')
      .send({ shareCode: `90000${i}` });
    assert.equal(res.status, 404, `lookup sai ${i + 1}`);
  }
  const blocked = await request(app).post('/api/public/journeys/lookup')
    .send({ shareCode: '900099' });
  assert.equal(blocked.status, 429);
  assert.equal(blocked.body.error, 'GUEST_LOOKUP_RATE_LIMITED');
});
