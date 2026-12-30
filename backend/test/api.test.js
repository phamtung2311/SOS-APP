import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { createPostgresRepositories } from '../src/repositories/postgresRepositories.js';
import { createRealtimeHub } from '../src/realtime/socket.js';
import { makeFamily } from './helpers/family.js';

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

test('Pairing bạn bè đã bỏ (410); mã mời gia đình thay thế và gắn vai trò', async () => {
  const { app, repos } = setupTestApp();

  for (const [method, url] of [
    ['post', '/api/pairing-codes'],
    ['post', '/api/invitations'],
    ['post', '/api/buzzes'],
    ['get', '/api/community-risks'],
  ]) {
    const res = await request(app)[method](url)
      .set('Authorization', 'Bearer ' + 'token-' + 'alice')
      .send({});
    assert.equal(res.status, 410, `${method} ${url}`);
    assert.equal(res.body.error, 'REMOVED_FAMILY_MODEL');
  }

  const fam = await request(app)
    .post('/api/families')
    .set('Authorization', 'Bearer ' + 'token-' + 'alice')
    .send({ name: 'Nhà Alice' });
  assert.equal(fam.status, 201);
  const invite = await request(app)
    .post(`/api/families/${fam.body.family.id}/invite-codes`)
    .set('Authorization', 'Bearer ' + 'token-' + 'alice')
    .send({ role: 'child', relation: 'Con' });
  assert.equal(invite.status, 201);
  assert.match(invite.body.code, /^\d{6}$/);

  const joined = await request(app)
    .post('/api/families/join')
    .set('Authorization', 'Bearer ' + 'token-' + 'bob')
    .send({ code: invite.body.code });
  assert.equal(joined.status, 200);
  assert.equal(joined.body.family.myRole, 'child');
  assert.equal(
    await repos.users.isCircleMember('AliceUid00000000000001', 'BobUid0000000000000002'),
    true,
  );
  const reuse = await request(app)
    .post('/api/families/join')
    .set('Authorization', 'Bearer ' + 'token-' + 'bob')
    .send({ code: invite.body.code });
  assert.equal(reuse.status, 409);
});

test('Locations, SOS, Geofence, and Journeys enforce strict circle RBAC (Eve gets 403 / empty)', async () => {
  const { app, repos, emitted } = setupTestApp();
  await makeFamily(repos, 'AliceUid00000000000001', ['BobUid0000000000000002']);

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

test('Family group chat enforces member immutability, Zero-Knowledge (no plaintext), and Eve gets 403', async () => {
  const { app } = setupTestApp();

  // Quy tắc mới (gia đình): chỉ chat khi cùng một gia đình.
  const fam = await request(app)
    .post('/api/families')
    .set('Authorization', 'Bearer token-alice')
    .send({ name: 'Nhà Alice' });
  assert.equal(fam.status, 201);
  const addBob = await request(app)
    .post(`/api/families/${fam.body.family.id}/members`)
    .set('Authorization', 'Bearer token-alice')
    .send({ uid: 'BobUid0000000000000002', role: 'child' });
  assert.equal(addBob.status, 201);
  const chatId = fam.body.family.chatId;
  assert.ok(chatId.startsWith('chat_'));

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
  const { app, repos } = setupTestApp();
  await makeFamily(repos, 'AliceUid00000000000001', ['BobUid0000000000000002']);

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

test('Journeys enforce Zero-Knowledge destination stripping, shareCodeHash validation, and GET /by-code/:codeHash RBAC + expiry', async () => {
  const { app, repos } = setupTestApp();
  await makeFamily(repos, 'AliceUid00000000000001', ['BobUid0000000000000002']);

  const validHash = 'a'.repeat(64);
  const futureIso = new Date(Date.now() + 60 * 60 * 1000).toISOString();

  // Rejects plaintext 6-digit code in shareCodeHash
  const badHashRes = await request(app)
    .post('/api/journeys')
    .set('Authorization', 'Bearer token-alice')
    .send({
      id: 'j-bad-hash',
      encryptedDestination: 'ENC_DEST',
      shareCodeHash: '123456',
      expiresAt: futureIso,
    });
  assert.equal(badHashRes.status, 400);

  // Zero-Knowledge: strips destinationName when encryptedDestination is provided
  const createRes = await request(app)
    .post('/api/journeys')
    .set('Authorization', 'Bearer token-alice')
    .send({
      id: 'j-share-1',
      destinationName: 'Should Be Stripped',
      encryptedDestination: 'ENC_DEST_CIPHER',
      encryptedWaypoints: 'ENC_WP',
      shareCodeHash: validHash.toUpperCase(),
      expiresAt: futureIso,
    });
  assert.equal(createRes.status, 201);
  assert.equal(createRes.body.journey.destinationName, null);
  assert.equal(createRes.body.journey.encryptedDestination, 'ENC_DEST_CIPHER');
  assert.equal(createRes.body.journey.shareCodeHash, validHash);
  assert.equal(createRes.body.journey.expiresAt, futureIso);

  // Circle member Bob resolves active journey by SHA-256 codeHash
  const bobLookup = await request(app)
    .get(`/api/journeys/by-code/${validHash}`)
    .set('Authorization', 'Bearer token-bob');
  assert.equal(bobLookup.status, 200);
  assert.equal(bobLookup.body.journey.journeyId, 'j-share-1');
  assert.equal(bobLookup.body.journey.destinationName, null);

  // Non-member Eve gets 403
  const eveLookup = await request(app)
    .get(`/api/journeys/by-code/${validHash}`)
    .set('Authorization', 'Bearer token-eve');
  assert.equal(eveLookup.status, 403);

  // Invalid format gets 400; unknown SHA-256 gets 404
  const invalidLookup = await request(app)
    .get('/api/journeys/by-code/123456')
    .set('Authorization', 'Bearer token-bob');
  assert.equal(invalidLookup.status, 400);

  const missingLookup = await request(app)
    .get(`/api/journeys/by-code/${'b'.repeat(64)}`)
    .set('Authorization', 'Bearer token-bob');
  assert.equal(missingLookup.status, 404);

  // Đợt 2.1: PATCH đặt expiresAt vào quá khứ bị backend từ chối.
  const expiredIso = new Date(Date.now() - 60 * 1000).toISOString();
  const rotatedHash = 'c'.repeat(64);
  const patchPastRes = await request(app)
    .patch('/api/journeys/j-share-1')
    .set('Authorization', 'Bearer token-alice')
    .send({ shareCodeHash: rotatedHash, expiresAt: expiredIso });
  assert.equal(patchPastRes.status, 400);
  assert.equal(patchPastRes.body.error, 'SHARE_EXPIRY_IN_PAST');

  // Đổi mã hợp lệ rồi ép hết hạn ở repository: Bob nhận 410, Eve nhận 403.
  const patchRes = await request(app)
    .patch('/api/journeys/j-share-1')
    .set('Authorization', 'Bearer token-alice')
    .send({ shareCodeHash: rotatedHash, expiresAt: futureIso });
  assert.equal(patchRes.status, 200);
  assert.equal(patchRes.body.journey.shareCodeHash, rotatedHash);
  await repos.journeys.update('j-share-1', { expiresAt: expiredIso });

  const bobExpired = await request(app)
    .get(`/api/journeys/by-code/${rotatedHash}`)
    .set('Authorization', 'Bearer token-bob');
  assert.equal(bobExpired.status, 410);
  assert.equal(bobExpired.body.error, 'SHARE_CODE_EXPIRED');

  const eveExpired = await request(app)
    .get(`/api/journeys/by-code/${rotatedHash}`)
    .set('Authorization', 'Bearer token-eve');
  assert.equal(eveExpired.status, 403);
});

test('postgresRepositories.journeys (V2) strips destination_name and queries by share_code_hash', async () => {
  const queries = [];
  const mockRow = {
    journey_id: 'pg-j-1',
    family_id: 'fam-pg-1',
    user_id: 'AliceUid00000000000001',
    destination_name: null,
    encrypted_destination: 'ENC_DEST',
    start_time: '2026-12-15T13:00:00.000Z',
    status: 'active',
    adaptive_interval_seconds: 10,
    estimated_arrival: null,
    latest_speed: null,
    waypoint_count: 1,
    encrypted_waypoints: 'ENC_WP',
    nonce: 'n',
    mac: 'm',
    encrypted_latest_location: 'ENC_LOC',
    recipient_keys_json: { BobUid0000000000000002: { wrappedKey: 'k' } },
    share_code_hash: 'd'.repeat(64),
    expires_at: new Date(Date.now() + 60 * 60 * 1000).toISOString(),
    cancel_reason: null,
    created_at: '2026-12-15T13:00:00.000Z',
    updated_at: '2026-12-15T13:00:00.000Z',
    completed_at: null,
    cancelled_at: null,
    is_expired: false,
    is_authorized: true,
  };
  const mockDb = {
    async ping() {
      return true;
    },
    async query(sql, params = []) {
      queries.push({ sql, params });
      if (/INSERT INTO journeys/i.test(sql)) {
        return [mockRow];
      }
      if (/FROM family_members/i.test(sql)) {
        return [{ family_id: 'fam-pg-1', a_role: 'head', b_role: 'child' }];
      }
      if (/SELECT/i.test(sql) && /FROM journeys/i.test(sql)) {
        return [mockRow];
      }
      return [];
    },
    async withTransaction(fn) {
      return fn(mockDb);
    },
  };

  const pgRepos = createPostgresRepositories(mockDb);
  const created = await pgRepos.journeys.create({
    journeyId: 'pg-j-1',
    familyId: 'fam-pg-1',
    userId: 'AliceUid00000000000001',
    destinationName: 'Plaintext Should Not Persist',
    encryptedDestination: 'ENC_DEST',
    recipientKeys: { BobUid0000000000000002: { wrappedKey: 'k' } },
    shareCodeHash: 'd'.repeat(64),
    expiresAt: '2026-12-15T14:00:00.000Z',
  });

  assert.equal(created.destinationName, null);
  assert.equal(created.shareCodeHash, 'd'.repeat(64));
  assert.deepEqual(created.recipientKeys, { BobUid0000000000000002: { wrappedKey: 'k' } });
  assert.ok(!queries.some((q) => /ALTER TABLE/i.test(q.sql)), 'không tự migrate nữa');
  const insertQ = queries.find((q) => /INSERT INTO journeys/i.test(q.sql));
  assert.ok(insertQ);
  assert.equal(insertQ.params[1], 'fam-pg-1');
  assert.equal(insertQ.params[3], null);
  assert.equal(insertQ.params[14], JSON.stringify({ BobUid0000000000000002: { wrappedKey: 'k' } }));
  assert.equal(insertQ.params[15], 'd'.repeat(64));

  const found = await pgRepos.journeys.getByShareCodeHash('d'.repeat(64));
  assert.equal(found.journey.journeyId, 'pg-j-1');
  assert.equal(found.isExpired, false);

  const foundWithCaller = await pgRepos.journeys.getByShareCodeHash('d'.repeat(64), 'BobUid0000000000000002');
  assert.equal(foundWithCaller.journey.journeyId, 'pg-j-1');
  assert.equal(foundWithCaller.authorized, true);
});

test('Journeys persist, return, and emit recipientKeys, and resist cross-user shareCodeHash shadowing', async () => {
  const { app, repos, emitted } = setupTestApp();
  await makeFamily(repos, 'AliceUid00000000000001', ['BobUid0000000000000002']);

  const sharedHash = 'e'.repeat(64);
  const futureIso = new Date(Date.now() + 60 * 60 * 1000).toISOString();
  const recipientKeys = {
    BobUid0000000000000002: { wrappedKey: 'WRAPPED_KEY_BOB', nonce: 'n1', mac: 'm1' },
  };

  // Invalid recipientKeys rejected
  const badKeysRes = await request(app)
    .post('/api/journeys')
    .set('Authorization', 'Bearer token-alice')
    .send({
      id: 'j-rk-bad',
      encryptedDestination: 'ENC_DEST',
      recipientKeys: ['not-a-plain-object'],
    });
  assert.equal(badKeysRes.status, 400);

  // Alice creates journey with recipientKeys and shareCodeHash
  const aliceCreate = await request(app)
    .post('/api/journeys')
    .set('Authorization', 'Bearer token-alice')
    .send({
      id: 'j-alice-shared',
      encryptedDestination: 'ENC_ALICE_DEST',
      encryptedWaypoints: 'ENC_ALICE_WP',
      recipientKeys,
      shareCodeHash: sharedHash,
      expiresAt: futureIso,
    });
  assert.equal(aliceCreate.status, 201);
  assert.deepEqual(aliceCreate.body.journey.recipientKeys, recipientKeys);
  assert.ok(
    emitted.some(
      (e) =>
        e.target === 'user:BobUid0000000000000002' &&
        e.event === 'journey:updated' &&
        e.payload.journeyId === 'j-alice-shared' &&
        e.payload.recipientKeys?.BobUid0000000000000002?.wrappedKey === 'WRAPPED_KEY_BOB',
    ),
  );

  // Đợt 2.1.2: Eve tạo hành trình với CÙNG shareCodeHash đang hiệu lực bị
  // từ chối 409 SHARE_CODE_IN_USE (mã hiệu lực duy nhất toàn hệ thống).
  await makeFamily(repos, 'EveUid0000000000000003', []);
  await new Promise((r) => setTimeout(r, 5));
  const eveShadow = await request(app)
    .post('/api/journeys')
    .set('Authorization', 'Bearer token-eve')
    .send({
      id: 'j-eve-shadow',
      encryptedDestination: 'ENC_EVE_DEST',
      shareCodeHash: sharedHash,
      expiresAt: futureIso,
    });
  assert.equal(eveShadow.status, 409);
  assert.equal(eveShadow.body.error, 'SHARE_CODE_IN_USE');

  // Bob (Alice's circle member) MUST still resolve Alice's journey instead of getting shadowed by Eve's 403
  const bobResolve = await request(app)
    .get(`/api/journeys/by-code/${sharedHash}`)
    .set('Authorization', 'Bearer token-bob');
  assert.equal(bobResolve.status, 200);
  assert.equal(bobResolve.body.journey.journeyId, 'j-alice-shared');
  assert.deepEqual(bobResolve.body.journey.recipientKeys, recipientKeys);

  // PATCH updates recipientKeys and emits updated payload
  const updatedKeys = {
    BobUid0000000000000002: { wrappedKey: 'WRAPPED_KEY_BOB_V2', nonce: 'n2', mac: 'm2' },
  };
  const patchRes = await request(app)
    .patch('/api/journeys/j-alice-shared')
    .set('Authorization', 'Bearer token-alice')
    .send({ recipientKeys: updatedKeys });
  assert.equal(patchRes.status, 200);
  assert.deepEqual(patchRes.body.journey.recipientKeys, updatedKeys);
  assert.ok(
    emitted.some(
      (e) =>
        e.target === 'user:BobUid0000000000000002' &&
        e.event === 'journey:updated' &&
        e.payload.recipientKeys?.BobUid0000000000000002?.wrappedKey === 'WRAPPED_KEY_BOB_V2',
    ),
  );
});
