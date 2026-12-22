import test from 'node:test';
import assert from 'node:assert/strict';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { makeFamily } from './helpers/family.js';

const tokens = {
  alice: { uid: 'AliceUid00000000000001', email: 'alice@example.com' },
  bob: { uid: 'BobUid0000000000000002', email: 'bob@example.com' },
};

function setup() {
  const repos = createMemoryRepositories();
  const emitted = [];
  const fcmSent = [];
  const realtime = {
    emitToUsers(uids, event, payload) {
      for (const u of new Set(uids.filter(Boolean))) {
        emitted.push({ target: `user:${u}`, event, payload });
      }
    },
  };
  const fcmService = {
    async sendSosNotification(args) {
      fcmSent.push({ kind: 'sos', ...args });
      return { sent: args?.tokens?.length ?? 0, skipped: false };
    },
    async sendGeofenceExitNotification(args) {
      fcmSent.push({ kind: 'geofence_exit', ...args });
      return { sent: args?.tokens?.length ?? 0, skipped: false };
    },
  };
  const app = createApp({
    repos,
    realtime,
    fcmService,
    tokenVerifier: async (token) => tokens[token] ?? (() => { throw new Error('invalid'); })(),
    enableRateLimit: false,
  });
  return { app, repos, emitted, fcmSent };
}

const auth = (token) => ({ Authorization: `Bearer ${token}` });

test('relation and guardian settings update only family members', async () => {
  const { app, repos } = setup();
  await makeFamily(repos, tokens.alice.uid, [
    { uid: tokens.bob.uid, role: 'child', relation: 'Anh/Chị/Em' },
  ]);
  // Alice (phụ huynh) đổi nhãn Bob -> Con; góc nhìn của Bob về Alice là Bố/Mẹ
  const res = await request(app)
    .patch(`/api/users/circle/${tokens.bob.uid}/relation`)
    .set(auth('alice'))
    .send({ relation: 'Con', isGuardian: true, alertEnabled: true });
  assert.equal(res.status, 200);
  assert.equal(res.body.settings.relation, 'Con');
  assert.equal(res.body.settings.isGuardian, true);

  const bobView = await repos.users.getCircleMemberSettings(tokens.bob.uid, tokens.alice.uid);
  assert.equal(bobView.relation, 'Bố/Mẹ');

  // Bob switches Alice to Bố (more specific) -> Alice changes Bob to Con -> Bob keeps Bố
  await request(app)
    .patch(`/api/users/circle/${tokens.alice.uid}/relation`)
    .set(auth('bob'))
    .send({ relation: 'Bố' });
  const aliceViewAfterBob = await repos.users.getCircleMemberSettings(tokens.alice.uid, tokens.bob.uid);
  assert.equal(aliceViewAfterBob.relation, 'Con');
});

test('safe zones support multiple zones per target (Home, School), update, and delete', async () => {
  const { app, repos } = setup();
  await makeFamily(repos, tokens.alice.uid, [tokens.bob.uid]);
  const home = await request(app).post('/api/geofences/zones').set(auth('alice')).send({
    targetUid: tokens.bob.uid, zoneName: 'Nhà', zoneType: 'home', radiusKm: 0.5,
    encryptedZone: 'cipher-home',
  });
  const school = await request(app).post('/api/geofences/zones').set(auth('alice')).send({
    targetUid: tokens.bob.uid, zoneName: 'Trường học', zoneType: 'school', radiusKm: 1.5,
    encryptedZone: 'cipher-school',
  });
  assert.equal(home.status, 201);
  assert.equal(school.status, 201);

  const list = await request(app).get('/api/geofences/zones').set(auth('alice'));
  assert.equal(list.status, 200);
  assert.equal(list.body.zones.length, 2);

  const patched = await request(app)
    .patch(`/api/geofences/zones/${school.body.zone.zoneId}`)
    .set(auth('alice'))
    .send({ radiusKm: 2.0, isActive: true });
  assert.equal(patched.status, 200);
  assert.equal(patched.body.zone.radiusKm, 2.0);

  const del = await request(app)
    .delete(`/api/geofences/zones/${home.body.zone.zoneId}`)
    .set(auth('alice'));
  assert.equal(del.status, 200);
});

test('siblings can block location sharing while guarded children cannot block parents', async () => {
  const { app, repos } = setup();
  const friend = { uid: 'FriendUid0000000000003', email: 'friend@example.com' };
  tokens.friend = friend;

  await makeFamily(repos, tokens.alice.uid, [
    { uid: tokens.bob.uid, role: 'child', relation: 'Con' },
    { uid: friend.uid, role: 'child', relation: 'Con' },
  ]);

  // Bob can hide location from sibling Friend
  const blockFriend = await request(app)
    .patch(`/api/users/circle/${friend.uid}/privacy`)
    .set(auth('bob'))
    .send({ canViewLocation: false });
  assert.equal(blockFriend.status, 200);

  // Alice requests guardian over Bob, Bob accepts
  const reqGuardian = await request(app)
    .post(`/api/users/circle/${tokens.bob.uid}/guardian-request`)
    .set(auth('alice'))
    .send({});
  assert.equal(reqGuardian.status, 200);
  assert.equal(reqGuardian.body.guardian.guardianStatus, 'pending');

  const acceptGuardian = await request(app)
    .post(`/api/users/circle/${tokens.alice.uid}/guardian-respond`)
    .set(auth('bob'))
    .send({ accept: true });
  assert.equal(acceptGuardian.status, 200);
  assert.equal(acceptGuardian.body.guardian.guardianLocked, true);

  // Bob cannot block Alice or remove Alice from circle
  const tryBlockParent = await request(app)
    .patch(`/api/users/circle/${tokens.alice.uid}/privacy`)
    .set(auth('bob'))
    .send({ canViewLocation: false });
  assert.equal(tryBlockParent.status, 403);

  const tryRemoveParent = await request(app)
    .delete(`/api/users/me/members/${tokens.alice.uid}`)
    .set(auth('bob'));
  assert.equal(tryRemoveParent.status, 410);

  // Bob turns off general location sharing with keepPosForGuardian: Friend sees null, Alice still sees pos
  await request(app)
    .put('/api/locations/me')
    .set(auth('bob'))
    .send({ isSharing: false, keepPosForGuardian: true, encryptedPos: 'cipher-bob-pos' });

  const friendLocs = await request(app).get('/api/locations').set(auth('friend'));
  const bobForFriend = friendLocs.body.locations.find((l) => l.uid === tokens.bob.uid);
  assert.equal(bobForFriend.isSharing, false);
  assert.equal(bobForFriend.encryptedPos, null);

  const aliceLocs = await request(app).get('/api/locations').set(auth('alice'));
  const bobForAlice = aliceLocs.body.locations.find((l) => l.uid === tokens.bob.uid);
  assert.equal(bobForAlice.isSharing, true);
  assert.equal(bobForAlice.encryptedPos, 'cipher-bob-pos');
});

test('Endpoint members V1 trả 410; xóa thành viên qua gia đình phát family:updated', async () => {
  const { app, repos, emitted } = setup();
  const eve = { uid: 'EveUid0000000000000003', email: 'eve@example.com' };
  tokens.eve = eve;

  const unconsented = await request(app)
    .post('/api/users/me/members')
    .set(auth('eve'))
    .send({ memberUid: tokens.alice.uid });
  assert.equal(unconsented.status, 410);
  assert.equal(unconsented.body.error, 'REMOVED_FAMILY_MODEL');

  const family = await makeFamily(repos, tokens.alice.uid, [tokens.bob.uid]);

  const delV1 = await request(app)
    .delete(`/api/users/me/members/${tokens.bob.uid}`)
    .set(auth('alice'));
  assert.equal(delV1.status, 410);

  const delRes = await request(app)
    .delete(`/api/families/${family.id}/members/${tokens.bob.uid}`)
    .set(auth('alice'));
  assert.equal(delRes.status, 200);
  assert.equal(delRes.body.removedUid, tokens.bob.uid);
  assert.ok(
    emitted.some(
      (e) => e.target === `user:${tokens.bob.uid}` && e.event === 'family:updated',
    ),
  );

  // Người ngoài gia đình không xóa được thành viên.
  const eveDel = await request(app)
    .delete(`/api/families/${family.id}/members/${tokens.alice.uid}`)
    .set(auth('eve'));
  assert.equal(eveDel.status, 403);
});

test('POST /api/geofence-events: người chưa vào gia đình bị 409, không phát cho guardianUid lạ', async () => {
  const { app, emitted } = setup();
  const eve = { uid: 'EveUid0000000000000003', email: 'eve@example.com' };
  tokens.eve = eve;

  // Eve is NOT in Bob's circle, yet attempts to inject Bob as guardianUid
  const res = await request(app)
    .post('/api/geofence-events')
    .set(auth('eve'))
    .send({
      eventId: 'geo-spoof-1',
      fenceName: 'FakeZone',
      action: 'exit_distance',
      encryptedEvent: 'CIPHER_GEO',
      guardianUid: tokens.bob.uid,
    });
  assert.equal(res.status, 409);
  assert.equal(res.body.error, 'FAMILY_REQUIRED');

  assert.ok(
    !emitted.some(
      (e) =>
        e.target === `user:${tokens.bob.uid}` &&
        e.event === 'geofence:event' &&
        e.payload?.eventId === 'geo-spoof-1',
    ),
  );
});

test('guardian can revoke active or pending guardianship while guarded child gets 403 GUARDIAN_LOCKED', async () => {
  const { app, repos, emitted } = setup();
  await makeFamily(repos, tokens.alice.uid, [
    { uid: tokens.bob.uid, role: 'child', relation: 'Con' },
  ]);

  // 1. Alice (Parent) requests guardianship over Bob (Child), Bob accepts
  const reqRes = await request(app)
    .post(`/api/users/circle/${tokens.bob.uid}/guardian-request`)
    .set(auth('alice'))
    .send({});
  assert.equal(reqRes.status, 200);
  assert.equal(reqRes.body.guardian.guardianStatus, 'pending');

  const acceptRes = await request(app)
    .post(`/api/users/circle/${tokens.alice.uid}/guardian-respond`)
    .set(auth('bob'))
    .send({ accept: true });
  assert.equal(acceptRes.status, 200);
  assert.equal(acceptRes.body.guardian.guardianLocked, true);

  // Alice creates a safe zone for Bob
  const zoneRes = await request(app)
    .post('/api/geofences/zones')
    .set(auth('alice'))
    .send({
      targetUid: tokens.bob.uid,
      zoneName: 'Nhà riêng',
      zoneType: 'home',
      radiusKm: 0.5,
      encryptedZone: 'cipher-home-zone',
    });
  assert.equal(zoneRes.status, 201);
  const createdZoneId = zoneRes.body.zone.zoneId;

  // 2. Bob (Child / Ward) attempts to revoke Alice's guardianship -> MUST BE 403 GUARDIAN_LOCKED
  const childTryRevoke = await request(app)
    .post(`/api/users/circle/${tokens.alice.uid}/guardian-revoke`)
    .set(auth('bob'))
    .send({});
  assert.equal(childTryRevoke.status, 403);
  assert.equal(childTryRevoke.body.error, 'GUARDIAN_LOCKED');

  // Bob also cannot send a reverse guardian request back to Alice while guarded -> 409 GUARDIAN_CONFLICT
  const childTryReverseGuard = await request(app)
    .post(`/api/users/circle/${tokens.alice.uid}/guardian-request`)
    .set(auth('bob'))
    .send({});
  assert.equal(childTryReverseGuard.status, 409);
  assert.equal(childTryReverseGuard.body.error, 'GUARDIAN_CONFLICT');

  // Bob also cannot reject an already-locked guardianship via guardian-respond
  const childTryReject = await request(app)
    .post(`/api/users/circle/${tokens.alice.uid}/guardian-respond`)
    .set(auth('bob'))
    .send({ accept: false });
  assert.equal(childTryReject.status, 403);
  assert.equal(childTryReject.body.error, 'GUARDIAN_LOCKED');

  // Safe zone and guardian lock remain intact after child's failed attempts
  const zonesBefore = await request(app).get('/api/geofences/zones').set(auth('alice'));
  assert.equal(zonesBefore.body.zones.length, 1);

  // 3. Alice (Parent / Guardian) revokes her own guardianship -> 200 OK
  const parentRevoke = await request(app)
    .post(`/api/users/circle/${tokens.bob.uid}/guardian-revoke`)
    .set(auth('alice'))
    .send({});
  assert.equal(parentRevoke.status, 200);
  assert.equal(parentRevoke.body.guardian.guardianLocked, false);
  assert.equal(parentRevoke.body.guardian.guardianStatus, 'none');
  assert.equal(parentRevoke.body.guardian.isGuardian, false);
  assert.equal(parentRevoke.body.guardian.revokedByGuardian, true);
  assert.deepEqual(parentRevoke.body.guardian.deletedZoneIds, [createdZoneId]);

  // Socket events emitted to both Alice & Bob
  assert.ok(
    emitted.some(
      (e) =>
        e.target === `user:${tokens.bob.uid}` &&
        e.event === 'circle:member_updated' &&
        e.payload?.revokedByGuardian === true,
    ),
  );
  assert.ok(
    emitted.some(
      (e) =>
        e.target === `user:${tokens.bob.uid}` &&
        e.event === 'safe_zone:deleted' &&
        e.payload?.zoneId === createdZoneId,
    ),
  );

  // Safe zone is removed and Bob can now freely disable location sharing
  const zonesAfter = await request(app).get('/api/geofences/zones').set(auth('alice'));
  assert.equal(zonesAfter.body.zones.length, 0);

  const bobNowCanBlock = await request(app)
    .patch(`/api/users/circle/${tokens.alice.uid}/privacy`)
    .set(auth('bob'))
    .send({ canViewLocation: false });
  assert.equal(bobNowCanBlock.status, 200);

  // 4. Friend/Parent cancels a pending guardian request before target accepts
  const reqAgain = await request(app)
    .post(`/api/users/circle/${tokens.bob.uid}/guardian-request`)
    .set(auth('alice'))
    .send({});
  assert.equal(reqAgain.status, 200);
  assert.equal(reqAgain.body.guardian.guardianStatus, 'pending');

  const cancelPending = await request(app)
    .post(`/api/users/circle/${tokens.bob.uid}/guardian-revoke`)
    .set(auth('alice'))
    .send({});
  assert.equal(cancelPending.status, 200);
  assert.equal(cancelPending.body.guardian.guardianStatus, 'none');
});

test('safe zones persist maxOutsideMinutes and exit_distance dispatches FCM to guardian', async () => {
  const { app, repos, fcmSent } = setup();
  await makeFamily(repos, tokens.alice.uid, [
    { uid: tokens.bob.uid, role: 'child', relation: 'Con' },
  ]);
  await repos.users.updateCircleMemberSettings(tokens.alice.uid, tokens.bob.uid, {
    isGuardian: true,
    alertEnabled: true,
  });
  await repos.users.saveFcmToken(tokens.alice.uid, 'fcm_token_alice_parent_1');

  const createRes = await request(app)
    .post('/api/geofences/zones')
    .set(auth('alice'))
    .send({
      targetUid: tokens.bob.uid,
      zoneName: 'Trường học',
      zoneType: 'school',
      encryptedZone: 'cipher_school_v1',
      radiusKm: 0.5,
      cooldownMinutes: 5,
      maxOutsideMinutes: 10,
    });
  assert.equal(createRes.status, 201);
  assert.equal(createRes.body.zone.maxOutsideMinutes, 10);

  const zoneId = createRes.body.zone.zoneId;
  const patchRes = await request(app)
    .patch(`/api/geofences/zones/${zoneId}`)
    .set(auth('alice'))
    .send({ maxOutsideMinutes: 15 });
  assert.equal(patchRes.status, 200);
  assert.equal(patchRes.body.zone.maxOutsideMinutes, 15);

  const invalidRes = await request(app)
    .patch(`/api/geofences/zones/${zoneId}`)
    .set(auth('alice'))
    .send({ maxOutsideMinutes: -3 });
  assert.equal(invalidRes.status, 400);

  const exitRes = await request(app)
    .post('/api/geofence-events')
    .set(auth('bob'))
    .send({
      fenceName: 'Trường học',
      action: 'exit_distance',
      encryptedEvent: 'cipher_exit_payload',
      guardianUid: tokens.alice.uid,
      zoneId,
      senderName: 'Bé Bob',
    });
  assert.equal(exitRes.status, 201);
  assert.equal(fcmSent.length, 1);
  assert.equal(fcmSent[0].kind, 'geofence_exit');
  assert.deepEqual(fcmSent[0].tokens, ['fcm_token_alice_parent_1']);
  assert.equal(fcmSent[0].event.fenceName, 'Trường học');
});
