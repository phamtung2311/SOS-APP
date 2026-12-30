import test from 'node:test';
import assert from 'node:assert/strict';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { createFcmService } from '../src/services/fcmService.js';
import { makeFamily } from './helpers/family.js';

test('dry run skips the provider even with a registered device', async () => {
  let calls = 0;
  const service = createFcmService({ dryRun: true, messagingFactory: () => { calls++; } });
  for (const send of Object.values(service)) {
    assert.deepEqual(await send({ tokens: ['test-device'] }),
      { sent: 0, skipped: true, reason: 'fcm_dry_run' });
  }
  assert.equal(calls, 0);
});

function setup() {
  const repos = createMemoryRepositories();
  const sent = [];
  const fcmService = createFcmService({ users: repos.users, messagingFactory: () => ({
    async sendEachForMulticast(payload) {
      sent.push(payload);
      return { successCount: payload.tokens.length };
    },
  }) });
  const app = createApp({ repos, fcmService, tokenVerifier: async uid => ({ uid }) });
  const api = (method, path, uid = 'alice') => request(app)[method]('/api/' + path)
    .set('Authorization', 'Bearer ' + uid);
  return { repos, sent, api };
}

test('FCM registration, rotation, account switch, conditional device-only logout', async () => {
  const { repos, api } = setup();
  const path = 'users/me/fcm-token';
  const tokens = async uid => (await repos.users.getFcmTokensByUids([uid])).map(r => r.fcmToken).sort();
  const phone = { deviceId: 'device-A', fcmToken: 'one' };
  const tablet = { deviceId: 'device-B', fcmToken: 'two' };
  await api('put', path).send({ ...phone, expectedUid: 'bob' }).expect(409);
  await api('put', path).send({ ...phone, deviceId: [] }).expect(400);
  await api('put', path).send(phone).expect(200);
  await api('put', path).send(tablet).expect(200);
  assert.deepEqual(await tokens('alice'), ['one', 'two']);
  await api('put', path).send({ ...phone, fcmToken: 'new' }).expect(200);
  await api('post', path + '/revoke').send(phone).expect(200);
  await api('post', path + '/revoke', 'bob').send(tablet).expect(200);
  assert.deepEqual(await tokens('alice'), ['new', 'two']);
  await api('put', path, 'bob').send(tablet).expect(200);
  await api('post', path + '/revoke').send(tablet).expect(200);
  assert.deepEqual(await tokens('alice'), ['new']);
  assert.deepEqual(await tokens('bob'), ['two']);
  await api('post', path + '/revoke', 'bob').send(tablet).expect(200);
  assert.deepEqual(await tokens('bob'), []);
  assert.deepEqual(await tokens('alice'), ['new']);
  await api('get', path).expect(404);
});

test('FCM excludes sender, outsiders and plaintext from chat and calls', async () => {
  const { repos, sent, api } = setup();
  const family = await makeFamily(repos, 'alice', ['bob']);
  const chat = await repos.chats.getByFamilyId(family.id);
  for (const uid of ['alice', 'bob', 'eve']) await repos.users.saveFcmToken(uid, uid + '-token');
  await repos.users.saveFcmToken('bob', 'tablet', 'device-B');
  for (const route of ['families/' + family.id + '/chat/messages', 'chats/' + chat.chatId + '/messages']) {
    await api('post', route).send({ ciphertextBase64: 'secret', nonceBase64: 'nonce', macBase64: 'mac',
      senderName: 'privateName' }).expect(201);
  }
  await api('post', 'calls').send({ receiverUid: 'eve' }).expect(403);
  await api('post', 'calls').send({ receiverUid: 'bob', callerName: 'privateName' }).expect(201);
  assert.deepEqual(sent.map(p => p.data.type), ['chat', 'chat', 'call']);
  for (const p of sent) {
    assert.deepEqual(p.tokens.sort(), ['bob-token', 'tablet']);
    assert.doesNotMatch(JSON.stringify(p), /secret|privateName|nonce|recipientKeys/);
    assert.ok(p.android.notification.tag.length > 5);
  }
  assert.equal(sent[0].android.notification.channelId, 'chat_notifications');
  assert.equal(sent[0].data.familyId, family.id);
  assert.equal(sent[2].android.ttl, 45000);
});

test('FCM removes only terminal tokens and continues after batch failure', async () => {
  const removed = [];
  const sizes = [];
  const fcm = createFcmService({
    users: { removeInvalidFcmTokens: async tokens => removed.push(...tokens) },
    messagingFactory: () => ({ async sendEachForMulticast(p) {
      sizes.push(p.tokens.length);
      if (sizes.length === 1) throw Error('offline');
      return { successCount: 1, responses: [{ error: { code: 'messaging/registration-token-not-registered' } },
        { error: { code: 'messaging/server-unavailable' } }, { success: true }] };
    } }),
  });
  const tokens = Array.from({ length: 503 }, (_, i) => 'fake' + i);
  const result = await fcm.sendFamilyAlertNotification({ tokens: [...tokens, 'fake0'] });
  assert.deepEqual(sizes, [500, 3]);
  assert.deepEqual(removed, ['fake500']);
  assert.equal(result.sent, 1);
  assert.equal(result.failed, 502);
});

test('geofence uses stable private notification without location or fence name', async () => {
  const sent = [];
  const fcm = createFcmService({ messagingFactory: () => ({
    async sendEachForMulticast(p) { sent.push(p); return { successCount: 1 }; },
  }) });
  await fcm.sendGeofenceExitNotification({ tokens: ['a'], event: { eventId: 'e1', fenceName: 'privateZone', lat: 22 } });
  assert.equal(sent[0].android.notification.channelId, 'geofence_alerts');
  assert.equal(sent[0].android.notification.tag, 'geo:e1');
  assert.doesNotMatch(JSON.stringify(sent), /privateZone|lat"/);
});
