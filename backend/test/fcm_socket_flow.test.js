import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import request from 'supertest';
import WebSocket from 'ws';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { createFcmService } from '../src/services/fcmService.js';
import { createRealtimeHub } from '../src/realtime/socket.js';
import { makeFamily } from './helpers/family.js';

const USERS = {
  'token-alice': { uid: 'alice_uid', email: 'alice@example.test', name: 'AliceSecretName' },
  'token-bob': { uid: 'bob_uid', email: 'bob@example.test', name: 'BobSecretName' },
  'token-charlie': { uid: 'charlie_uid', email: 'charlie@example.test', name: 'CharlieSecretName' },
  'token-eve': { uid: 'eve_uid', email: 'eve@example.test', name: 'EveOutsiderName' },
};

const tokenVerifier = async (token) => {
  const user = USERS[token];
  if (!user) throw new Error('INVALID_TOKEN');
  return user;
};

/**
 * Minimal Socket.IO v4 WebSocket loopback client (no extra npm dependency).
 * Parses event frames ("42[event, payload]") and ack frames ("43<id>[...]").
 */
async function connectSocketClient(port, authToken) {
  const ws = new WebSocket(
    `ws://127.0.0.1:${port}/socket.io/?EIO=4&transport=websocket`,
  );
  const events = [];
  const ackWaiters = new Map();
  const eventWaiters = [];
  const packetQueue = [];
  const packetWaiters = [];
  let ackSeq = 0;

  function notifyEventWaiters(entry) {
    for (let i = eventWaiters.length - 1; i >= 0; i -= 1) {
      const w = eventWaiters[i];
      if (w.predicate(entry)) {
        eventWaiters.splice(i, 1);
        clearTimeout(w.timer);
        w.resolve(entry);
      }
    }
  }

  ws.on('message', (raw) => {
    const packet = raw.toString();
    if (packet === '2') {
      ws.send('3');
      return;
    }
    if (packet.startsWith('42[')) {
      try {
        const [event, payload] = JSON.parse(packet.slice(2));
        const entry = { event, payload };
        events.push(entry);
        notifyEventWaiters(entry);
      } catch {
        // Ignore malformed non-JSON frames in test client.
      }
      return;
    }
    const ackMatch = /^43(\d+)(\[[\s\S]*\])$/.exec(packet);
    if (ackMatch) {
      const id = Number(ackMatch[1]);
      const waiter = ackWaiters.get(id);
      if (waiter) {
        ackWaiters.delete(id);
        clearTimeout(waiter.timer);
        waiter.resolve(JSON.parse(ackMatch[2])[0]);
      }
      return;
    }
    const pw = packetWaiters.shift();
    if (pw) pw(packet);
    else packetQueue.push(packet);
  });

  await new Promise((resolve, reject) => {
    ws.once('open', resolve);
    ws.once('error', reject);
  });

  const nextHandshakePacket = (timeoutMs = 3000) => {
    if (packetQueue.length) return Promise.resolve(packetQueue.shift());
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        const idx = packetWaiters.indexOf(onPkt);
        if (idx !== -1) packetWaiters.splice(idx, 1);
        reject(new Error('Socket.IO handshake timeout'));
      }, timeoutMs);
      const onPkt = (pkt) => {
        clearTimeout(timer);
        resolve(pkt);
      };
      packetWaiters.push(onPkt);
    });
  };

  const openPkt = await nextHandshakePacket();
  assert.ok(openPkt.startsWith('0'), `Expected Engine.IO open packet, got: ${openPkt}`);
  ws.send(`40${JSON.stringify({ token: authToken })}`);
  const nsPkt = await nextHandshakePacket();
  assert.ok(nsPkt.startsWith('40'), `Expected Socket.IO namespace connect, got: ${nsPkt}`);

  return {
    events,
    join(room, timeoutMs = 3000) {
      ackSeq += 1;
      const id = ackSeq;
      return new Promise((resolve, reject) => {
        const timer = setTimeout(() => {
          ackWaiters.delete(id);
          reject(new Error(`Timeout waiting for join ack on ${room}`));
        }, timeoutMs);
        ackWaiters.set(id, { resolve, timer });
        ws.send(`42${id}${JSON.stringify(['join', room])}`);
      });
    },
    waitForCount(eventName, expectedCount, predicate = () => true, timeoutMs = 3000) {
      const matched = () =>
        events.filter((e) => e.event === eventName && predicate(e.payload));
      if (matched().length >= expectedCount) {
        return Promise.resolve(matched());
      }
      return new Promise((resolve, reject) => {
        const timer = setTimeout(() => {
          for (let i = eventWaiters.length - 1; i >= 0; i -= 1) {
            if (eventWaiters[i].timer === timer) eventWaiters.splice(i, 1);
          }
          reject(
            new Error(
              `Timed out waiting for ${expectedCount} "${eventName}" events (got ${matched().length})`,
            ),
          );
        }, timeoutMs);
        const check = {
          timer,
          predicate: (e) => {
            if (e.event !== eventName || !predicate(e.payload)) return false;
            return matched().length >= expectedCount;
          },
          resolve: () => resolve(matched()),
        };
        eventWaiters.push(check);
      });
    },
    async close() {
      for (const w of ackWaiters.values()) clearTimeout(w.timer);
      ackWaiters.clear();
      for (const w of eventWaiters) clearTimeout(w.timer);
      eventWaiters.length = 0;
      if (ws.readyState === WebSocket.CLOSED) return;
      await new Promise((resolve) => {
        const timer = setTimeout(resolve, 1000);
        ws.once('close', () => {
          clearTimeout(timer);
          resolve();
        });
        ws.close();
      });
    },
  };
}

async function setupLoopbackEnv({ fcmHandler } = {}) {
  const repos = createMemoryRepositories();
  const sentFcm = [];
  const fcmWaiters = [];

  function notifyFcmWaiters() {
    for (let i = fcmWaiters.length - 1; i >= 0; i -= 1) {
      const w = fcmWaiters[i];
      if (sentFcm.length >= w.count) {
        fcmWaiters.splice(i, 1);
        clearTimeout(w.timer);
        w.resolve(sentFcm.slice(0, w.count));
      }
    }
  }

  const fcmService = createFcmService({
    users: repos.users,
    messagingFactory: () => ({
      async sendEachForMulticast(payload) {
        if (fcmHandler) {
          return await fcmHandler(payload, { sentFcm, notifyFcmWaiters });
        }
        sentFcm.push(payload);
        notifyFcmWaiters();
        return { successCount: payload.tokens.length, failureCount: 0 };
      },
    }),
  });

  const server = http.createServer();
  const hub = createRealtimeHub({
    server,
    repos,
    tokenVerifier,
    enforceHttps: false,
  });

  const spy = {
    emitToRoom: [],
    emitToUsers: [],
  };
  const realtime = {
    ...hub,
    emitToRoom(room, event, payload) {
      spy.emitToRoom.push({ room, event, payload });
      return hub.emitToRoom(room, event, payload);
    },
    emitToUsers(uids, event, payload) {
      spy.emitToUsers.push({ uids: [...uids], event, payload });
      return hub.emitToUsers(uids, event, payload);
    },
  };

  const app = createApp({
    repos,
    realtime,
    fcmService,
    tokenVerifier,
    enableRateLimit: false,
    enforceHttps: false,
  });
  server.on('request', app);

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();

  const clients = [];
  async function connect(token) {
    const client = await connectSocketClient(port, token);
    clients.push(client);
    return client;
  }

  function waitForFcmCount(count, timeoutMs = 3000) {
    if (sentFcm.length >= count) return Promise.resolve(sentFcm.slice(0, count));
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        const idx = fcmWaiters.findIndex((w) => w.timer === timer);
        if (idx !== -1) fcmWaiters.splice(idx, 1);
        reject(new Error(`Timed out waiting for ${count} FCM dispatches (got ${sentFcm.length})`));
      }, timeoutMs);
      fcmWaiters.push({ count, resolve, timer });
    });
  }

  async function cleanup() {
    for (const w of fcmWaiters) clearTimeout(w.timer);
    fcmWaiters.length = 0;
    await Promise.all(clients.map((c) => c.close()));
    await new Promise((resolve) => hub.io.close(() => resolve()));
    if (server.listening) {
      await new Promise((resolve) => server.close(() => resolve()));
    }
  }

  return { repos, app, spy, sentFcm, connect, waitForFcmCount, cleanup };
}

test('Chat routes align HTTP message.id, Socket.IO loopback room+user delivery, and Zero-Knowledge FCM multicast', async () => {
  const env = await setupLoopbackEnv();
  try {
    const { repos, app, spy, sentFcm, connect, waitForFcmCount } = env;
    await repos.users.upsertProfile('alice_uid', { email: 'alice@example.test', displayName: 'AliceSecretName' });
    await repos.users.upsertProfile('bob_uid', { email: 'bob@example.test', displayName: 'BobSecretName' });
    await repos.users.upsertProfile('eve_uid', { email: 'eve@example.test', displayName: 'EveOutsiderName' });

    const family = await makeFamily(repos, 'alice_uid', ['bob_uid']);
    const chat = await repos.chats.getByFamilyId(family.id);

    // Bob has 2 devices; Alice (sender) and Eve (outsider) each have 1 device.
    await repos.users.saveFcmToken('alice_uid', 'fcm-alice-phone', 'dev-alice-1');
    await repos.users.saveFcmToken('bob_uid', 'fcm-bob-phone', 'dev-bob-1');
    await repos.users.saveFcmToken('bob_uid', 'fcm-bob-tablet', 'dev-bob-2');
    await repos.users.saveFcmToken('eve_uid', 'fcm-eve-phone', 'dev-eve-1');

    // Connect real Socket.IO clients over loopback:
    // - bobInRoom joins chat:<chatId> (in BOTH room and user:bob_uid)
    // - bobUserOnly stays only in auto-joined user:bob_uid
    // - aliceInRoom joins chat:<chatId>
    // - eveOutsider attempts to join chat:<chatId> and must be rejected
    const bobInRoom = await connect('token-bob');
    const bobUserOnly = await connect('token-bob');
    const aliceInRoom = await connect('token-alice');
    const eveOutsider = await connect('token-eve');

    assert.deepEqual(await bobInRoom.join(`chat:${chat.chatId}`), { ok: true });
    assert.deepEqual(await aliceInRoom.join(`chat:${chat.chatId}`), { ok: true });
    assert.deepEqual(await eveOutsider.join(`chat:${chat.chatId}`), {
      ok: false,
      error: 'FORBIDDEN',
    });

    const routes = [
      `/api/families/${family.id}/chat/messages`,
      `/api/chats/${chat.chatId}/messages`,
    ];

    for (let idx = 0; idx < routes.length; idx += 1) {
      const route = routes[idx];
      const spyRoomBefore = spy.emitToRoom.length;
      const spyUsersBefore = spy.emitToUsers.length;
      const bobRoomBefore = bobInRoom.events.length;
      const bobUserOnlyBefore = bobUserOnly.events.length;

      const res = await request(app)
        .post(route)
        .set('Authorization', 'Bearer token-alice')
        .send({
          ciphertextBase64: `CIPHER_SECRET_${idx}`,
          nonceBase64: `NONCE_SECRET_${idx}`,
          macBase64: `MAC_SECRET_${idx}`,
          recipientKeys: { bob_uid: `WRAPPED_KEY_SECRET_${idx}` },
          senderName: 'AliceSecretName',
        })
        .expect(201);

      const messageId = res.body.message.id;
      assert.ok(messageId && typeof messageId === 'string');

      // Wait for async notifyRecipients -> fake FCM multicast without fixed sleep.
      await waitForFcmCount(idx + 1);

      // Distinguish backend emit calls (1 emitToRoom + 1 emitToUsers) from actual client frames.
      const roomEmits = spy.emitToRoom.slice(spyRoomBefore);
      const userEmits = spy.emitToUsers.slice(spyUsersBefore);
      assert.equal(roomEmits.length, 1);
      assert.equal(roomEmits[0].room, `chat:${chat.chatId}`);
      assert.equal(roomEmits[0].event, 'chat:message');
      assert.equal(roomEmits[0].payload.id, messageId);

      assert.equal(userEmits.length, 1);
      assert.equal(userEmits[0].event, 'chat:message');
      assert.equal(userEmits[0].payload.id, messageId);
      assert.deepEqual([...userEmits[0].uids].sort(), ['alice_uid', 'bob_uid']);

      // On real Socket.IO loopback:
      // Because server calls emitToRoom AND emitToUsers separately, a client joined to BOTH
      // chat:<chatId> and user:bob_uid receives 2 identical chat:message frames with message.id,
      // while a client only in user:bob_uid receives 1 frame.
      const bobRoomFrames = await bobInRoom.waitForCount(
        'chat:message',
        2,
        (p) => p.id === messageId,
      );
      const bobUserOnlyFrames = await bobUserOnly.waitForCount(
        'chat:message',
        1,
        (p) => p.id === messageId,
      );
      assert.equal(bobInRoom.events.length - bobRoomBefore, 2);
      assert.equal(bobUserOnly.events.length - bobUserOnlyBefore, 1);
      assert.equal(bobRoomFrames[0].payload.id, messageId);
      assert.equal(bobRoomFrames[1].payload.id, messageId);
      assert.equal(bobUserOnlyFrames[0].payload.id, messageId);

      // FCM multicast verification for this message.
      const fcmPayload = sentFcm[idx];
      assert.deepEqual([...fcmPayload.tokens].sort(), ['fcm-bob-phone', 'fcm-bob-tablet']);
      assert.equal(fcmPayload.data.type, 'chat');
      assert.equal(fcmPayload.data.chatId, chat.chatId);
      assert.equal(fcmPayload.data.familyId, family.id);
      assert.equal(fcmPayload.data.messageId, messageId);
      assert.equal(fcmPayload.data.senderUid, 'alice_uid');
      assert.equal(fcmPayload.android.notification.tag, `chat:${messageId}`);
      assert.equal(fcmPayload.android.notification.channelId, 'chat_notifications');
      assert.equal(fcmPayload.android.notification.visibility, 'private');

      // Zero-Knowledge: no ciphertext, nonce, mac, recipientKeys, or personal display name.
      const serialized = JSON.stringify(fcmPayload);
      assert.doesNotMatch(
        serialized,
        /CIPHER_SECRET|NONCE_SECRET|MAC_SECRET|WRAPPED_KEY_SECRET|AliceSecretName|BobSecretName|recipientKeys|plaintext/i,
      );
    }

    assert.equal(sentFcm.length, 2);
    assert.equal(
      eveOutsider.events.filter((e) => e.event === 'chat:message').length,
      0,
      'Outsider must never receive chat:message frames',
    );
  } finally {
    await env.cleanup();
  }
});

test('Unauthorized user and invalid/plaintext payloads emit zero Socket.IO events and zero FCM pushes', async () => {
  const env = await setupLoopbackEnv();
  try {
    const { repos, app, spy, sentFcm, connect } = env;
    const family = await makeFamily(repos, 'alice_uid', ['bob_uid']);
    const chat = await repos.chats.getByFamilyId(family.id);

    await repos.users.saveFcmToken('bob_uid', 'fcm-bob-phone', 'dev-bob-1');
    const bobClient = await connect('token-bob');
    assert.deepEqual(await bobClient.join(`chat:${chat.chatId}`), { ok: true });

    // 1. Outsider Eve rejected with 403 on both routes.
    await request(app)
      .post(`/api/families/${family.id}/chat/messages`)
      .set('Authorization', 'Bearer token-eve')
      .send({ ciphertextBase64: 'c', nonceBase64: 'n', macBase64: 'm' })
      .expect(403);

    await request(app)
      .post(`/api/chats/${chat.chatId}/messages`)
      .set('Authorization', 'Bearer token-eve')
      .send({ ciphertextBase64: 'c', nonceBase64: 'n', macBase64: 'm' })
      .expect(403);

    // 2. Authorized member sending forbidden plaintext or incomplete E2EE fields -> 400.
    const zkRes = await request(app)
      .post(`/api/families/${family.id}/chat/messages`)
      .set('Authorization', 'Bearer token-alice')
      .send({ plaintext: 'forbidden text', ciphertextBase64: 'c', nonceBase64: 'n', macBase64: 'm' })
      .expect(400);
    assert.equal(zkRes.body.error, 'ZERO_KNOWLEDGE_VIOLATION');

    await request(app)
      .post(`/api/chats/${chat.chatId}/messages`)
      .set('Authorization', 'Bearer token-alice')
      .send({ ciphertextBase64: 'c' })
      .expect(400);

    // Flush microtasks via a harmless GET to confirm no delayed fire-and-forget dispatch occurred.
    await request(app)
      .get(`/api/chats/${chat.chatId}/messages`)
      .set('Authorization', 'Bearer token-bob')
      .expect(200);

    assert.equal(spy.emitToRoom.length, 0);
    assert.equal(spy.emitToUsers.length, 0);
    assert.equal(bobClient.events.length, 0);
    assert.equal(sentFcm.length, 0);
  } finally {
    await env.cleanup();
  }
});

test('FCM provider failure does not fail HTTP 201, lose message persistence, or block Socket.IO delivery', async () => {
  let rejectNotified;
  const fcmAttempted = new Promise((resolve) => {
    rejectNotified = resolve;
  });

  const env = await setupLoopbackEnv({
    fcmHandler: async (payload) => {
      rejectNotified(payload);
      throw new Error('upstream_provider_outage');
    },
  });
  try {
    const { repos, app, connect } = env;
    const family = await makeFamily(repos, 'alice_uid', ['bob_uid']);
    const chat = await repos.chats.getByFamilyId(family.id);
    await repos.users.saveFcmToken('bob_uid', 'fcm-bob-phone', 'dev-bob-1');

    const bobClient = await connect('token-bob');
    assert.deepEqual(await bobClient.join(`chat:${chat.chatId}`), { ok: true });

    const res = await request(app)
      .post(`/api/chats/${chat.chatId}/messages`)
      .set('Authorization', 'Bearer token-alice')
      .send({
        ciphertextBase64: 'CIPHER_OK',
        nonceBase64: 'NONCE_OK',
        macBase64: 'MAC_OK',
      })
      .expect(201);

    const messageId = res.body.message.id;
    const attemptedPayload = await Promise.race([
      fcmAttempted,
      new Promise((_, reject) =>
        setTimeout(() => reject(new Error('FCM provider was never attempted')), 3000),
      ),
    ]);
    assert.equal(attemptedPayload.data.messageId, messageId);
    assert.equal(attemptedPayload.android.notification.tag, `chat:${messageId}`);

    // Message is persisted and delivered over Socket.IO loopback despite FCM failure.
    const stored = await repos.chats.listMessages(chat.chatId);
    assert.ok(stored.some((m) => m.id === messageId));

    const frames = await bobClient.waitForCount('chat:message', 2, (p) => p.id === messageId);
    assert.equal(frames[0].payload.id, messageId);
  } finally {
    await env.cleanup();
  }
});

test('Family alert route (pickup-ping) aligns HTTP alert.id, Socket.IO family:alert, and FCM family:<id> tag without leaking secrets', async () => {
  const env = await setupLoopbackEnv();
  try {
    const { repos, app, spy, sentFcm, connect, waitForFcmCount } = env;
    await repos.users.upsertProfile('alice_uid', { email: 'alice@example.test', displayName: 'AliceSecretName' });
    await repos.users.upsertProfile('bob_uid', { email: 'bob@example.test', displayName: 'BobSecretName' });
    await repos.users.upsertProfile('charlie_uid', { email: 'charlie@example.test', displayName: 'CharlieSecretName' });
    await repos.users.upsertProfile('eve_uid', { email: 'eve@example.test', displayName: 'EveOutsiderName' });

    const family = await makeFamily(repos, 'alice_uid', [
      { uid: 'bob_uid', role: 'child', relation: 'Con' },
      { uid: 'charlie_uid', role: 'child', relation: 'Con' },
    ]);

    // Parent Alice has 2 devices; child Bob, sibling Charlie, outsider Eve each have 1.
    await repos.users.saveFcmToken('alice_uid', 'fcm-alice-phone', 'dev-a1');
    await repos.users.saveFcmToken('alice_uid', 'fcm-alice-tablet', 'dev-a2');
    await repos.users.saveFcmToken('bob_uid', 'fcm-bob-phone', 'dev-b1');
    await repos.users.saveFcmToken('charlie_uid', 'fcm-charlie-phone', 'dev-c1');
    await repos.users.saveFcmToken('eve_uid', 'fcm-eve-phone', 'dev-e1');

    const aliceClient = await connect('token-alice');
    const bobClient = await connect('token-bob');
    const charlieClient = await connect('token-charlie');
    const eveClient = await connect('token-eve');

    const res = await request(app)
      .post(`/api/families/${family.id}/pickup-ping`)
      .set('Authorization', 'Bearer token-bob')
      .send({
        encryptedLocation: 'E2EE_PICKUP_LOC_SECRET',
        encryptedNote: 'E2EE_PICKUP_NOTE_SECRET',
        recipientKeys: { alice_uid: 'WRAPPED_KEY_FOR_ALICE_SECRET' },
        callerLabel: 'Me',
      })
      .expect(201);

    const alertId = res.body.alert.id;
    assert.ok(alertId && typeof alertId === 'string');

    await waitForFcmCount(1);

    // Socket.IO: emitted strictly via emitToUsers to parent alice_uid -> exactly 1 frame on Alice's socket.
    const alertEmits = spy.emitToUsers.filter((e) => e.event === 'family:alert');
    assert.equal(alertEmits.length, 1);
    assert.deepEqual(alertEmits[0].uids, ['alice_uid']);
    assert.equal(alertEmits[0].payload.id, alertId);

    const aliceFrames = await aliceClient.waitForCount(
      'family:alert',
      1,
      (p) => p.id === alertId,
    );
    assert.equal(aliceFrames.length, 1);
    assert.equal(aliceFrames[0].payload.id, alertId);
    assert.equal(bobClient.events.filter((e) => e.event === 'family:alert').length, 0);
    assert.equal(charlieClient.events.filter((e) => e.event === 'family:alert').length, 0);
    assert.equal(eveClient.events.filter((e) => e.event === 'family:alert').length, 0);

    // FCM multicast: parent Alice's 2 devices only, matching family:<alertId> tag and family_alerts channel.
    const fcmPayload = sentFcm[0];
    assert.deepEqual([...fcmPayload.tokens].sort(), ['fcm-alice-phone', 'fcm-alice-tablet']);
    assert.equal(fcmPayload.data.type, 'family_alert');
    assert.equal(fcmPayload.data.alertType, 'pickup_request');
    assert.equal(fcmPayload.data.alertId, alertId);
    assert.equal(fcmPayload.data.familyId, family.id);
    assert.equal(fcmPayload.android.notification.tag, `family:${alertId}`);
    assert.equal(fcmPayload.android.notification.channelId, 'family_alerts');
    assert.equal(fcmPayload.android.notification.visibility, 'private');

    // Zero-Knowledge check: no encrypted blobs, wrapped keys, or private names in FCM payload.
    const serialized = JSON.stringify(fcmPayload);
    assert.doesNotMatch(
      serialized,
      /E2EE_PICKUP_LOC_SECRET|E2EE_PICKUP_NOTE_SECRET|WRAPPED_KEY_FOR_ALICE_SECRET|AliceSecretName|BobSecretName|CharlieSecretName/i,
    );
  } finally {
    await env.cleanup();
  }
});
