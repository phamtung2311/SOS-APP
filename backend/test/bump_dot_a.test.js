import test from 'node:test';
import assert from 'node:assert/strict';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';

const TOKENS = {
  'token-alice': { uid: 'alice', email: 'alice@example.com', name: 'Alice' },
  'token-bob': { uid: 'bob', email: 'bob@example.com', name: 'Bob' },
  'token-eve': { uid: 'eve', email: 'eve@example.com', name: 'Eve' },
};
const tokenVerifier = async (token) => {
  const user = TOKENS[token];
  if (!user) throw new Error('Invalid token');
  return user;
};

function setupApp(opts = {}) {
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
    enableRateLimit: true,
    sosRateLimitOptions: { windowMs: 60 * 1000, max: 5 },
    buzzRateLimitOptions: { windowMs: 60 * 1000, max: 5 },
    ...opts,
  });
  return { app, repos, emitted };
}

const auth = (req, who) => req.set('Authorization', `Bearer token-${who}`);
const sosBody = (i) => ({
  sosId: `sos-a-${i}`,
  encryptedEvent: `cipher-evt-${i}`,
  encryptedLocation: `cipher-loc-${i}`,
  nonce: `nonce-a-${i}`,
});

test('Đợt A1: rate limit SOS chỉ tính lần phát thành công', async () => {
  const { app } = setupApp();
  // 8 lần gửi lỗi (thiếu trường / payload quá khổ / trigger sai) không khóa quota.
  for (let i = 0; i < 4; i++) {
    const bad = await auth(request(app).post('/api/sos-events'), 'alice').send({ sosId: `bad-${i}` });
    assert.equal(bad.status, 400);
  }
  for (let i = 0; i < 2; i++) {
    const big = await auth(request(app).post('/api/sos-events'), 'alice').send({
      ...sosBody(`big-${i}`),
      encryptedEvent: 'x'.repeat(70 * 1024),
    });
    assert.equal(big.status, 413);
  }
  for (let i = 0; i < 2; i++) {
    const trig = await auth(request(app).post('/api/sos-events'), 'alice').send({
      ...sosBody(`trig-${i}`),
      triggerSource: 'sai',
    });
    assert.equal(trig.status, 400);
  }
  // Replay trùng nonce cũng không tính.
  const first = await auth(request(app).post('/api/sos-events'), 'alice').send(sosBody(1));
  assert.equal(first.status, 201);
  const replay = await auth(request(app).post('/api/sos-events'), 'alice').send(sosBody(1));
  assert.equal(replay.status, 409);
  // Đủ 5 lần thành công vẫn qua, lần thứ 6 mới 429.
  for (let i = 2; i <= 5; i++) {
    const res = await auth(request(app).post('/api/sos-events'), 'alice').send(sosBody(i));
    assert.equal(res.status, 201, `SOS thành công thứ ${i}`);
  }
  const sixth = await auth(request(app).post('/api/sos-events'), 'alice').send(sosBody(6));
  assert.equal(sixth.status, 429);
  assert.equal(sixth.body.error, 'SOS_RATE_LIMITED');
});

test('Đợt A2: Tôi đang tới (ack SOS) phân quyền + idempotent + realtime', async () => {
  const { app, repos, emitted } = setupApp();
  await repos.users.addCircleMember('alice', 'bob', { bidirectional: true });
  const created = await auth(request(app).post('/api/sos-events'), 'alice').send(sosBody('ack'));
  assert.equal(created.status, 201);

  const ack = await auth(request(app).post('/api/sos-events/sos-a-ack/ack'), 'bob').send({});
  assert.equal(ack.status, 201);
  assert.equal(ack.body.responder.responderUid, 'bob');
  assert.equal(ack.body.responders.length, 1);

  // Ack lại: không trùng, cập nhật thời gian.
  const ack2 = await auth(request(app).post('/api/sos-events/sos-a-ack/ack'), 'bob').send({});
  assert.equal(ack2.status, 201);
  assert.equal(ack2.body.responders.length, 1);

  // Ngoài vòng bị 403; người gửi tự ack bị 400; SOS không tồn tại 404.
  const eve = await auth(request(app).post('/api/sos-events/sos-a-ack/ack'), 'eve').send({});
  assert.equal(eve.status, 403);
  const self = await auth(request(app).post('/api/sos-events/sos-a-ack/ack'), 'alice').send({});
  assert.equal(self.status, 400);
  const missing = await auth(request(app).post('/api/sos-events/khong-co/ack'), 'bob').send({});
  assert.equal(missing.status, 404);

  // GET chi tiết trả responders; realtime sos:ack tới người gửi.
  const detail = await auth(request(app).get('/api/sos-events/sos-a-ack'), 'alice');
  assert.equal(detail.status, 200);
  assert.equal(detail.body.responders[0].responderUid, 'bob');
  assert.ok(emitted.some((e) => e.event === 'sos:ack' && e.target === 'user:alice'));

  // SOS đã resolved thì ack bị 409.
  const resolved = await auth(request(app).patch('/api/sos-events/sos-a-ack'), 'alice')
    .send({ status: 'resolved' });
  assert.equal(resolved.status, 200);
  const late = await auth(request(app).post('/api/sos-events/sos-a-ack/ack'), 'bob').send({});
  assert.equal(late.status, 409);
});

test('Đợt A3: Buzz cùng vòng, ngoài vòng 403, rate limit, realtime', async () => {
  const { app, repos, emitted } = setupApp();
  await repos.users.addCircleMember('alice', 'bob', { bidirectional: true });

  const ok = await auth(request(app).post('/api/buzzes'), 'alice')
    .send({ recipientUid: 'bob', message: 'Ê, gần nhau nè' });
  assert.equal(ok.status, 201);
  assert.equal(ok.body.buzz.recipientUid, 'bob');
  assert.ok(emitted.some((e) => e.event === 'buzz:received' && e.target === 'user:bob'));

  const outside = await auth(request(app).post('/api/buzzes'), 'alice')
    .send({ recipientUid: 'eve' });
  assert.equal(outside.status, 403);
  const self = await auth(request(app).post('/api/buzzes'), 'alice')
    .send({ recipientUid: 'alice' });
  assert.equal(self.status, 400);

  // Lỗi không tính quota; 4 buzz thành công nữa đủ 5, buzz thứ 6 bị 429.
  for (let i = 0; i < 4; i++) {
    const res = await auth(request(app).post('/api/buzzes'), 'alice')
      .send({ recipientUid: 'bob' });
    assert.equal(res.status, 201);
  }
  const sixth = await auth(request(app).post('/api/buzzes'), 'alice')
    .send({ recipientUid: 'bob' });
  assert.equal(sixth.status, 429);
  assert.equal(sixth.body.error, 'BUZZ_RATE_LIMITED');

  const inbox = await auth(request(app).get('/api/buzzes'), 'bob');
  assert.equal(inbox.status, 200);
  assert.equal(inbox.body.buzzes.length, 5);
});

test('Đợt A4: Ghost mode ẩn vị trí với người khác, SOS vẫn gửi được', async () => {
  const { app, repos, emitted } = setupApp();
  await repos.users.addCircleMember('alice', 'bob', { bidirectional: true });
  await auth(request(app).put('/api/users/me'), 'alice')
    .send({ displayName: 'Alice', email: 'alice@example.com' });
  const putLoc = await auth(request(app).put('/api/locations/me'), 'alice')
    .send({ isSharing: true, encryptedPos: 'cipher-pos-1', battery: 80 });
  assert.equal(putLoc.status, 200);

  const before = await auth(request(app).get('/api/locations/alice'), 'bob');
  assert.equal(before.body.location.encryptedPos, 'cipher-pos-1');

  const ghost = await auth(request(app).put('/api/users/me/ghost'), 'alice')
    .send({ durationMinutes: 60 });
  assert.equal(ghost.status, 200);
  assert.equal(ghost.body.ghost.isGhost, true);
  assert.ok(ghost.body.ghost.ghostUntil);
  assert.ok(emitted.some((e) => e.event === 'ghost:updated' && e.target === 'user:bob'));

  const during = await auth(request(app).get('/api/locations/alice'), 'bob');
  assert.equal(during.body.location.isGhost, true);
  assert.equal(during.body.location.encryptedPos, null);
  assert.equal(during.body.location.isSharing, false);

  const list = await auth(request(app).get('/api/locations'), 'bob');
  const aliceLoc = list.body.locations.find((l) => l.uid === 'alice');
  assert.equal(aliceLoc.encryptedPos, null);
  assert.equal(aliceLoc.isGhost, true);

  const members = await auth(request(app).get('/api/users/me/members'), 'bob');
  const aliceMember = members.body.members.find((m) => m.uid === 'alice');
  assert.equal(aliceMember.isGhost, true);

  // Chính chủ vẫn thấy vị trí + trạng thái ghost của mình.
  const mine = await auth(request(app).get('/api/locations/alice'), 'alice');
  assert.equal(mine.body.location.encryptedPos, 'cipher-pos-1');
  const myGhost = await auth(request(app).get('/api/users/me/ghost'), 'alice');
  assert.equal(myGhost.body.ghost.isGhost, true);

  // Cập nhật vị trí khi ghost: người khác không nhận realtime kèm tọa độ.
  emitted.length = 0;
  await auth(request(app).put('/api/locations/me'), 'alice')
    .send({ isSharing: true, encryptedPos: 'cipher-pos-2', battery: 79 });
  const bobLocEvents = emitted.filter(
    (e) => e.event === 'location:updated' && e.target === 'user:bob',
  );
  assert.ok(bobLocEvents.length >= 1);
  assert.ok(bobLocEvents.every((e) => !e.payload.encryptedPos));

  // SOS khi ghost vẫn phát được và bob thấy.
  const sos = await auth(request(app).post('/api/sos-events'), 'alice').send(sosBody('ghost'));
  assert.equal(sos.status, 201);
  const bobSos = await auth(request(app).get('/api/sos-events/sos-a-ghost'), 'bob');
  assert.equal(bobSos.status, 200);

  // Tắt ghost → thấy lại vị trí.
  const off = await auth(request(app).put('/api/users/me/ghost'), 'alice')
    .send({ enabled: false });
  assert.equal(off.body.ghost.isGhost, false);
  const after = await auth(request(app).get('/api/locations/alice'), 'bob');
  assert.equal(after.body.location.encryptedPos, 'cipher-pos-2');
  assert.equal(after.body.location.isGhost, false);
});
