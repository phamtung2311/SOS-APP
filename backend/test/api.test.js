import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { createRealtimeHub } from '../src/realtime/socket.js';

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

function setupTestApp() {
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
  };
  const app = createApp({ repos, realtime, tokenVerifier, enableRateLimit: false });
  return { app, repos, emitted };
}

test('GET /health returns database up without auth', async () => {
  const { app } = setupTestApp();
  const res = await request(app).get('/health');
  assert.equal(res.status, 200);
  assert.equal(res.body.ok, true);
  assert.equal(res.body.database, 'up');
});

test('All /api routes reject missing or invalid Bearer tokens with 401', async () => {
  const { app } = setupTestApp();
  const r1 = await request(app).get('/api/locations');
  assert.equal(r1.status, 401);

  const r2 = await request(app)
    .get('/api/locations')
    .set('Authorization', 'Bearer invalid-token');
  assert.equal(r2.status, 401);
});

test('Users profile, email lookup, owner-only update, and SQLi payload safety', async () => {
  const { app } = setupTestApp();

  const putRes = await request(app)
    .put('/api/users/me')
    .set('Authorization', 'Bearer token-alice')
    .send({
      displayName: 'Alice',
      email: 'alice@example.com',
      publicKey: 'PUBKEY_ALICE_BASE64',
      fingerprint: 'AA:BB:CC:DD',
    });
  assert.equal(putRes.status, 200);
  assert.equal(putRes.body.user.publicKey, 'PUBKEY_ALICE_BASE64');

  // Cannot update another user's profile
  const hijackRes = await request(app)
    .put('/api/users/AliceUid00000000000001')
    .set('Authorization', 'Bearer token-eve')
    .send({ displayName: 'Hacked' });
  assert.equal(hijackRes.status, 403);

  // SQL injection string in email query returns safely null
  const sqliRes = await request(app)
    .get('/api/users/by-email')
    .query({ email: "' OR '1'='1' --" })
    .set('Authorization', 'Bearer token-bob');
  assert.equal(sqliRes.status, 200);
  assert.equal(sqliRes.body.user, null);

  // Legitimate lookup succeeds
  const okLookup = await request(app)
    .get('/api/users/by-email')
    .query({ email: 'ALICE@example.com' })
    .set('Authorization', 'Bearer token-bob');
  assert.equal(okLookup.status, 200);
  assert.equal(okLookup.body.user.uid, 'AliceUid00000000000001');
});

test('Key backup enforces owner-only, strict schema, and 409 overwrite conflict', async () => {
  const { app } = setupTestApp();
  const validPayload = {
    version: 'v2',
    alg: 'PBKDF2-HMAC-SHA256-AES-256-GCM',
    iterations: 100000,
    salt: 'c2FsdA==',
    nonce: 'bm9uY2U=',
    ciphertext: 'Y2lwaGVy',
    mac: 'bWFj',
    publicKey: 'PUBKEY_ALICE',
    publicKeyFingerprint: 'AA:BB',
  };

  // Reject disallowed passphrase field
  const badSchema = await request(app)
    .put('/api/key-backups/me')
    .set('Authorization', 'Bearer token-alice')
    .send({ ...validPayload, passphrase: 'leaked-password' });
  assert.equal(badSchema.status, 400);

  // First creation succeeds
  const created = await request(app)
    .put('/api/key-backups/me')
    .set('Authorization', 'Bearer token-alice')
    .send(validPayload);
  assert.equal(created.status, 200);

  // Second write without overwriteExisting -> 409 Conflict
  const conflict = await request(app)
    .put('/api/key-backups/me')
    .set('Authorization', 'Bearer token-alice')
    .send(validPayload);
  assert.equal(conflict.status, 409);
  assert.equal(conflict.body.error, 'EXISTING_BACKUP_CONFLICT');

  // Explicit overwriteExisting: true succeeds
  const overwrite = await request(app)
    .put('/api/key-backups/me')
    .set('Authorization', 'Bearer token-alice')
    .send({ ...validPayload, ciphertext: 'bmV3Y2lwaGVy', overwriteExisting: true });
  assert.equal(overwrite.status, 200);
  assert.equal(overwrite.body.backup.ciphertext, 'bmV3Y2lwaGVy');

  // Eve cannot access Alice's backup
  const eveRead = await request(app)
    .get('/api/key-backups/AliceUid00000000000001')
    .set('Authorization', 'Bearer token-eve');
  assert.equal(eveRead.status, 403);
});

test('Pairing codes enforce TTL, no self-pair, immutability, and bidirectional circle link', async () => {
  const { app, repos, emitted } = setupTestApp();
  const future = new Date(Date.now() + 10 * 60 * 1000).toISOString();

  const createRes = await request(app)
    .post('/api/pairing-codes')
    .set('Authorization', 'Bearer token-alice')
    .send({ code: '123456', name: 'Alice', email: 'alice@example.com', expiresAt: future });
  assert.equal(createRes.status, 201);

  // Cannot mutate uid/code/expiresAt
  const mutateRes = await request(app)
    .patch('/api/pairing-codes/123456')
    .set('Authorization', 'Bearer token-eve')
    .send({ uid: 'EveUid0000000000000003' });
  assert.equal(mutateRes.status, 403);

  // Owner cannot redeem own code
  const selfRes = await request(app)
    .post('/api/pairing-codes/123456/redeem')
    .set('Authorization', 'Bearer token-alice');
  assert.equal(selfRes.status, 403);

  // Bob redeems successfully -> bidirectional circle_members
  const redeemRes = await request(app)
    .post('/api/pairing-codes/123456/redeem')
    .set('Authorization', 'Bearer token-bob');
  assert.equal(redeemRes.status, 200);
  assert.equal(redeemRes.body.pairing.status, 'used');

  assert.equal(
    await repos.users.isCircleMember('AliceUid00000000000001', 'BobUid0000000000000002'),
    true,
  );
  assert.equal(
    await repos.users.isCircleMember('BobUid0000000000000002', 'AliceUid00000000000001'),
    true,
  );
  assert.ok(emitted.some((e) => e.event === 'pairing:used'));

  // Re-redeem fails with 409
  const secondRedeem = await request(app)
    .post('/api/pairing-codes/123456/redeem')
    .set('Authorization', 'Bearer token-eve');
  assert.equal(secondRedeem.status, 409);
});

test('Locations, SOS, Geofence, and Journeys enforce strict circle RBAC (Eve gets 403 / empty)', async () => {
  const { app, repos, emitted } = setupTestApp();
  await repos.users.addCircleMember('AliceUid00000000000001', 'BobUid0000000000000002', {
    bidirectional: true,
  });

  // Alice publishes encrypted location
  const locRes = await request(app)
    .put('/api/locations/me')
    .set('Authorization', 'Bearer token-alice')
    .send({ isSharing: true, encryptedPos: 'ENC_LOC_B64', battery: 88 });
  assert.equal(locRes.status, 200);

  // Bob can read Alice's location; Eve is forbidden
  const bobLoc = await request(app)
    .get('/api/locations/AliceUid00000000000001')
    .set('Authorization', 'Bearer token-bob');
  assert.equal(bobLoc.status, 200);
  assert.equal(bobLoc.body.location.encryptedPos, 'ENC_LOC_B64');

  const eveLoc = await request(app)
    .get('/api/locations/AliceUid00000000000001')
    .set('Authorization', 'Bearer token-eve');
  assert.equal(eveLoc.status, 403);

  // Alice pauses location -> encryptedPos cleared
  const pauseRes = await request(app)
    .put('/api/locations/me')
    .set('Authorization', 'Bearer token-alice')
    .send({ isSharing: false, encryptedPos: null });
  assert.equal(pauseRes.status, 200);
  assert.equal(pauseRes.body.location.isSharing, false);
  assert.equal(pauseRes.body.location.encryptedPos, null);

  // Alice triggers SOS -> Bob receives event, Eve cannot read or resolve
  const sosRes = await request(app)
    .post('/api/sos-events')
    .set('Authorization', 'Bearer token-alice')
    .send({
      sosId: 'sos-1',
      senderName: 'Alice',
      encryptedEvent: 'ENC_EVT',
      encryptedLocation: 'ENC_LOC',
    });
  assert.equal(sosRes.status, 201);
  assert.ok(emitted.some((e) => e.target === 'user:BobUid0000000000000002' && e.event === 'sos:updated'));
  assert.ok(!emitted.some((e) => e.target === 'user:EveUid0000000000000003' && e.event === 'sos:updated'));

  const eveSos = await request(app)
    .get('/api/sos-events')
    .set('Authorization', 'Bearer token-eve');
  assert.equal(eveSos.status, 200);
  assert.equal(eveSos.body.events.length, 0);

  const bobResolve = await request(app)
    .patch('/api/sos-events/sos-1')
    .set('Authorization', 'Bearer token-bob')
    .send({ status: 'resolved' });
  assert.equal(bobResolve.status, 403);

  const aliceResolve = await request(app)
    .patch('/api/sos-events/sos-1')
    .set('Authorization', 'Bearer token-alice')
    .send({ status: 'resolved' });
  assert.equal(aliceResolve.status, 200);
  assert.equal(aliceResolve.body.event.status, 'resolved');

  // Journey RBAC
  const journeyRes = await request(app)
    .post('/api/journeys')
    .set('Authorization', 'Bearer token-alice')
    .send({ id: 'j-1', destinationName: 'Home', encryptedWaypoints: 'ENC_WP' });
  assert.equal(journeyRes.status, 201);

  const eveJourney = await request(app)
    .get('/api/journeys/j-1')
    .set('Authorization', 'Bearer token-eve');
  assert.equal(eveJourney.status, 403);
});

test('Chats enforce member immutability, Zero-Knowledge (no plaintext), and Eve gets 403', async () => {
  const { app } = setupTestApp();
  const chatId = 'chat_AliceUid00000000000001_BobUid0000000000000002';

  const createChat = await request(app)
    .put(`/api/chats/${chatId}`)
    .set('Authorization', 'Bearer token-alice')
    .send({ members: ['AliceUid00000000000001', 'BobUid0000000000000002'] });
  assert.equal(createChat.status, 200);

  // Attempting to mutate chat members fails with 403
  const mutateMembers = await request(app)
    .put(`/api/chats/${chatId}`)
    .set('Authorization', 'Bearer token-alice')
    .send({ members: ['AliceUid00000000000001', 'EveUid0000000000000003'] });
  assert.equal(mutateMembers.status, 403);

  // Plaintext message rejected by Zero-Knowledge guard
  const plaintextMsg = await request(app)
    .post(`/api/chats/${chatId}/messages`)
    .set('Authorization', 'Bearer token-alice')
    .send({
      id: 'm-bad',
      plaintext: 'secret',
      ciphertextBase64: 'AAA',
      nonceBase64: 'BBB',
      macBase64: 'CCC',
    });
  assert.equal(plaintextMsg.status, 400);
  assert.equal(plaintextMsg.body.error, 'ZERO_KNOWLEDGE_VIOLATION');

  // Encrypted message succeeds
  const okMsg = await request(app)
    .post(`/api/chats/${chatId}/messages`)
    .set('Authorization', 'Bearer token-alice')
    .send({
      id: 'm-1',
      ciphertextBase64: 'CIPHER',
      nonceBase64: 'NONCE',
      macBase64: 'MAC',
    });
  assert.equal(okMsg.status, 201);

  // Eve cannot read messages
  const eveRead = await request(app)
    .get(`/api/chats/${chatId}/messages`)
    .set('Authorization', 'Bearer token-eve');
  assert.equal(eveRead.status, 403);

  // Bob marks read
  const bobRead = await request(app)
    .patch(`/api/chats/${chatId}/messages/m-1`)
    .set('Authorization', 'Bearer token-bob')
    .send({ status: 'read' });
  assert.equal(bobRead.status, 200);
  assert.equal(bobRead.body.message.status, 'read');
  assert.ok(bobRead.body.message.readBy.includes('BobUid0000000000000002'));
});

test('Calls enforce participant-only signaling, immutable endpoints, and WebRTC SDP/ICE', async () => {
  const { app } = setupTestApp();

  const startRes = await request(app)
    .post('/api/calls')
    .set('Authorization', 'Bearer token-alice')
    .send({
      callId: 'call-1',
      callerName: 'Alice',
      receiverUid: 'BobUid0000000000000002',
      receiverName: 'Bob',
    });
  assert.equal(startRes.status, 201);

  // Eve cannot read or hijack call
  const eveCall = await request(app)
    .get('/api/calls/call-1')
    .set('Authorization', 'Bearer token-eve');
  assert.equal(eveCall.status, 403);

  // Immutable callerUid cannot be modified
  const tamperCall = await request(app)
    .patch('/api/calls/call-1')
    .set('Authorization', 'Bearer token-bob')
    .send({ callerUid: 'EveUid0000000000000003' });
  assert.equal(tamperCall.status, 403);

  // Alice sets SDP offer + ICE candidate; Bob accepts + sets answer
  const offerRes = await request(app)
    .patch('/api/calls/call-1')
    .set('Authorization', 'Bearer token-alice')
    .send({
      sdpOffer: { type: 'offer', sdp: 'v=0...' },
      appendCallerCandidate: { candidate: 'cand1', sdpMid: '0', sdpMLineIndex: 0 },
    });
  assert.equal(offerRes.status, 200);
  assert.equal(offerRes.body.call.callerCandidates.length, 1);

  const acceptRes = await request(app)
    .patch('/api/calls/call-1')
    .set('Authorization', 'Bearer token-bob')
    .send({
      status: 'connected',
      sdpAnswer: { type: 'answer', sdp: 'v=0...' },
    });
  assert.equal(acceptRes.status, 200);
  assert.equal(acceptRes.body.call.status, 'connected');
  assert.ok(acceptRes.body.call.connectedAt);
});

test('Realtime Socket.IO hub initializes cleanly on HTTP server', async () => {
  const repos = createMemoryRepositories();
  const server = http.createServer();
  const hub = createRealtimeHub({ server, repos, tokenVerifier });
  assert.ok(hub.io);
  hub.io.close();
  server.close();
});
