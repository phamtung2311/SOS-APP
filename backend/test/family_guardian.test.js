import test from 'node:test';
import assert from 'node:assert/strict';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';

const tokens = {
  alice: { uid: 'AliceUid00000000000001', email: 'alice@example.com' },
  bob: { uid: 'BobUid0000000000000002', email: 'bob@example.com' },
};

function setup() {
  const repos = createMemoryRepositories();
  const app = createApp({
    repos,
    tokenVerifier: async (token) => tokens[token] ?? (() => { throw new Error('invalid'); })(),
    enableRateLimit: false,
  });
  return { app, repos };
}

const auth = (token) => ({ Authorization: `Bearer ${token}` });

test('relation and guardian settings update only circle members', async () => {
  const { app, repos } = setup();
  await repos.users.addCircleMember(tokens.alice.uid, tokens.bob.uid);
  const res = await request(app)
    .patch(`/api/users/circle/${tokens.bob.uid}/relation`)
    .set(auth('alice'))
    .send({ relation: 'Con', isGuardian: true, alertEnabled: true });
  assert.equal(res.status, 200);
  assert.equal(res.body.settings.relation, 'Con');
  assert.equal(res.body.settings.isGuardian, true);
});

test('safe zones support multiple zones per target (Home, School), update, and delete', async () => {
  const { app, repos } = setup();
  await repos.users.addCircleMember(tokens.alice.uid, tokens.bob.uid);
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

test('friends can block location sharing while guarded children cannot block parents', async () => {
  const { app, repos } = setup();
  const friend = { uid: 'FriendUid0000000000003', email: 'friend@example.com' };
  tokens.friend = friend;

  await repos.users.addCircleMember(tokens.alice.uid, tokens.bob.uid, { bidirectional: true, relation: 'Con' });
  await repos.users.addCircleMember(tokens.bob.uid, friend.uid, { bidirectional: true, relation: 'Bạn bè' });

  // Bob (friend) can hide location from Friend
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
  assert.equal(tryRemoveParent.status, 403);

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
