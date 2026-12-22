import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import crypto from 'node:crypto';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { makeFamily } from './helpers/family.js';
import { createPostgresRepositories } from '../src/repositories/postgresRepositories.js';
import { createRealtimeHub } from '../src/realtime/socket.js';
import { createSecurityTelemetryService } from '../src/services/securityTelemetryService.js';

function sha256Hex(str) {
  return crypto.createHash('sha256').update(str).digest('hex');
}

function makeFakeVerifier() {
  return async (token) => {
    if (token === 'alice-token') {
      return { uid: 'alice_uid', email: 'alice@family.vn', name: 'Alice Nguyen' };
    }
    if (token === 'admin-token') {
      return { uid: 'admin_uid', email: 'admin@atbm.vn', name: 'SOC Admin' };
    }
    throw new Error('INVALID_TOKEN');
  };
}

test('POST /api/public/journeys/lookup returns Zero-Knowledge ciphertext + metadata without shareCodeHash or PII', async () => {
  const repos = createMemoryRepositories();
  await makeFamily(repos, 'alice_uid', ['bob_uid']);
  const app = createApp({
    repos,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });

  await repos.users.upsertProfile('alice_uid', {
    email: 'alice@family.vn',
    displayName: 'Alice Nguyen',
  });
  await repos.locations.upsert('alice_uid', {
    isSharing: true,
    encryptedPos: 'ENC_POS_BLOB',
    battery: 84,
    isMocked: false,
  });

  const shareCode = '654321';
  const shareCodeHash = sha256Hex(shareCode);
  const futureExpiry = new Date(Date.now() + 60 * 60 * 1000).toISOString();

  const createRes = await request(app)
    .post('/api/journeys')
    .set('Authorization', 'Bearer alice-token')
    .send({
      id: 'journey-pub-1',
      encryptedDestination: 'BASE64_ENC_DEST',
      encryptedWaypoints: 'BASE64_ENC_WAYPOINTS',
      encryptedLatestLocation: 'BASE64_ENC_CURRENT',
      nonce: 'NONCE_B64',
      mac: 'MAC_B64',
      waypointCount: 3,
      shareCodeHash,
      expiresAt: futureExpiry,
      recipientKeys: { bob_uid: 'WRAPPED_KEY_FOR_BOB' },
    });
  assert.equal(createRes.status, 201);

  // Public lookup (no Authorization header!)
  const lookupRes = await request(app)
    .post('/api/public/journeys/lookup')
    .send({ shareCode });
  assert.equal(lookupRes.status, 200);
  assert.equal(lookupRes.body.journeyId, 'journey-pub-1');
  assert.equal(lookupRes.body.status, 'active');
  assert.equal(lookupRes.body.ownerDisplayName, 'Alice Nguyen');
  assert.equal(lookupRes.body.encryptedDestination, 'BASE64_ENC_DEST');
  assert.equal(lookupRes.body.encryptedWaypoints, 'BASE64_ENC_WAYPOINTS');
  assert.equal(lookupRes.body.encryptedCurrentLocation, 'BASE64_ENC_CURRENT');
  assert.equal(lookupRes.body.batteryLevel, 84);
  assert.equal(lookupRes.body.hasActiveSos, false);

  // Strict Zero-Knowledge & Least Privilege assertions
  assert.equal(lookupRes.body.shareCodeHash, undefined);
  assert.equal(lookupRes.body.userId, undefined);
  assert.equal(lookupRes.body.email, undefined);
  assert.equal(lookupRes.body.recipientKeys, undefined);
  assert.equal(lookupRes.body.destinationName, undefined);
  assert.equal(lookupRes.body.lat, undefined);
  assert.equal(lookupRes.body.lng, undefined);

  // Rejects key leakage defensively
  const leakRes = await request(app)
    .post('/api/public/journeys/lookup')
    .send({ shareCode, key: 'MUST_NEVER_BE_SENT' });
  assert.equal(leakRes.status, 400);
  assert.equal(leakRes.body.error, 'ZERO_KNOWLEDGE_VIOLATION');

  // Unknown share code returns 404
  const notFoundRes = await request(app)
    .post('/api/public/journeys/lookup')
    .send({ shareCode: '000000' });
  assert.equal(notFoundRes.status, 404);
  assert.equal(notFoundRes.body.error, 'JOURNEY_NOT_FOUND');

  // Ended journey returns status metadata only without live location stream
  await request(app)
    .patch('/api/journeys/journey-pub-1')
    .set('Authorization', 'Bearer alice-token')
    .send({ status: 'completed' });

  const endedRes = await request(app)
    .post('/api/public/journeys/lookup')
    .send({ shareCode });
  assert.equal(endedRes.status, 200);
  assert.equal(endedRes.body.status, 'completed');
  assert.ok(endedRes.body.endedAt);
  assert.equal(endedRes.body.encryptedCurrentLocation, undefined);
  assert.equal(endedRes.body.encryptedWaypoints, undefined);
});

test('POST /api/public/journeys/lookup enforces strict rate limit and emits SOC brute-force/rate-limit telemetry', async () => {
  const repos = createMemoryRepositories();
  const telemetry = createSecurityTelemetryService({ repos });
  const app = createApp({
    repos,
    telemetryService: telemetry,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: true,
    guestLookupRateLimitOptions: {
      windowMs: 60 * 1000,
      max: 4,
      bruteForceThreshold: 3,
    },
  });

  // 3 invalid codes trigger GUEST_CODE_BRUTE_FORCE
  for (let i = 1; i <= 3; i += 1) {
    const res = await request(app)
      .post('/api/public/journeys/lookup')
      .send({ shareCode: `99999${i}` });
    assert.equal(res.status, 404);
  }

  // 4th invalid code still under max=4
  const fourth = await request(app)
    .post('/api/public/journeys/lookup')
    .send({ shareCode: '999994' });
  assert.equal(fourth.status, 404);

  // 5th attempt hits rate limit -> 429 + RATE_LIMIT_HIT telemetry
  const fifth = await request(app)
    .post('/api/public/journeys/lookup')
    .send({ shareCode: '999995' });
  assert.equal(fifth.status, 429);
  assert.equal(fifth.body.error, 'GUEST_LOOKUP_RATE_LIMITED');

  const events = await repos.securityEvents.list({ limit: 20 });
  assert.ok(events.some((e) => e.eventType === 'GUEST_CODE_BRUTE_FORCE'));
  assert.ok(events.some((e) => e.eventType === 'RATE_LIMIT_HIT'));
});

test('Guest Socket.IO isolates guest from soc:monitor, joins journey room via guest:join_journey, and receives encrypted journey:update & journey:ended', async () => {
  const repos = createMemoryRepositories();
  await makeFamily(repos, 'alice_uid', ['bob_uid']);
  const server = http.createServer();
  const realtime = createRealtimeHub({
    server,
    repos,
    tokenVerifier: makeFakeVerifier(),
  });
  const app = createApp({
    repos,
    realtime,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });
  server.on('request', app);

  await repos.users.upsertProfile('alice_uid', {
    email: 'alice@family.vn',
    displayName: 'Alice Nguyen',
  });

  const shareCode = '246810';
  const shareCodeHash = sha256Hex(shareCode);
  await request(app)
    .post('/api/journeys')
    .set('Authorization', 'Bearer alice-token')
    .send({
      id: 'journey-sock-1',
      encryptedDestination: 'ENC_DEST_INIT',
      encryptedWaypoints: 'ENC_WP_INIT',
      encryptedLatestLocation: 'ENC_LOC_INIT',
      shareCodeHash,
      expiresAt: new Date(Date.now() + 3600 * 1000).toISOString(),
    });

  // Start server on ephemeral port and connect via Socket.IO HTTP long-polling (Engine.IO v4)
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();
  const baseUrl = `http://127.0.0.1:${port}/socket.io/?EIO=4&transport=polling`;

  try {
    // 1. Open Engine.IO session
    const openResp = await fetch(baseUrl);
    assert.equal(openResp.status, 200);
    const openText = await openResp.text();
    const sid = JSON.parse(openText.slice(1)).sid;
    assert.ok(sid);

    // 2. Connect Socket.IO namespace in guest mode (NO JWT)
    const connectResp = await fetch(`${baseUrl}&sid=${sid}`, {
      method: 'POST',
      body: '40{"mode":"guest"}',
    });
    assert.equal(connectResp.status, 200);

    // Drain connect ack ("40{...}")
    const ackPoll = await (await fetch(`${baseUrl}&sid=${sid}`)).text();
    assert.ok(ackPoll.startsWith('40'));

    // 3. Attempt to join soc:monitor as guest -> MUST BE REJECTED with FORBIDDEN_GUEST
    await fetch(`${baseUrl}&sid=${sid}`, {
      method: 'POST',
      body: '421["join","soc:monitor"]',
    });
    const socDenyPoll = await (await fetch(`${baseUrl}&sid=${sid}`)).text();
    assert.ok(
      socDenyPoll.includes('FORBIDDEN_GUEST'),
      `Expected FORBIDDEN_GUEST, got: ${socDenyPoll}`,
    );

    // 4. Join journey room using guest:join_journey
    await fetch(`${baseUrl}&sid=${sid}`, {
      method: 'POST',
      body: `422["guest:join_journey",{"shareCode":"${shareCode}"}]`,
    });
    const joinAckPoll = await (await fetch(`${baseUrl}&sid=${sid}`)).text();
    assert.ok(
      joinAckPoll.includes('"ok":true') && joinAckPoll.includes('journey-sock-1'),
      `Expected successful guest join ack, got: ${joinAckPoll}`,
    );

    // 5. Alice updates journey via PATCH -> Guest socket receives encrypted journey:update
    const patchRes = await request(app)
      .patch('/api/journeys/journey-sock-1')
      .set('Authorization', 'Bearer alice-token')
      .send({
        encryptedWaypoints: 'ENC_WP_UPDATED',
        encryptedLatestLocation: 'ENC_LOC_UPDATED',
        waypointCount: 5,
      });
    assert.equal(patchRes.status, 200);

    const updatePoll = await (await fetch(`${baseUrl}&sid=${sid}`)).text();
    assert.ok(
      updatePoll.includes('journey:update') &&
        updatePoll.includes('ENC_LOC_UPDATED') &&
        updatePoll.includes('ENC_WP_UPDATED'),
      `Expected encrypted journey:update, got: ${updatePoll}`,
    );

    // 6. Alice completes journey -> Guest socket receives journey:ended
    await request(app)
      .patch('/api/journeys/journey-sock-1')
      .set('Authorization', 'Bearer alice-token')
      .send({ status: 'completed' });

    const endedPoll = await (await fetch(`${baseUrl}&sid=${sid}`)).text();
    assert.ok(
      endedPoll.includes('journey:ended') && endedPoll.includes('completed'),
      `Expected journey:ended, got: ${endedPoll}`,
    );
  } finally {
    realtime.io?.close();
    await new Promise((resolve) => server.close(resolve));
  }
});

test('postgresRepositories.journeys exposes parameterized getPublicGuestViewByCodeHash and listActiveSharedByUserId', async () => {
  const queries = [];
  const fakeDb = {
    async query(sql, params = []) {
      queries.push({ sql, params });
      if (sql.includes('FROM journeys j') && sql.includes('has_active_sos')) {
        return [
          {
            journey_id: 'pg-j-1',
            user_id: 'u1',
            encrypted_destination: 'ENC_DEST',
            encrypted_waypoints: 'ENC_WP',
            encrypted_latest_location: 'ENC_LOC',
            status: 'active',
            waypoint_count: 2,
            share_code_hash: 'a'.repeat(64),
            is_expired: false,
            owner_display_name: 'PG Owner',
            owner_battery_level: 77,
            has_active_sos: true,
            created_at: new Date(),
            updated_at: new Date(),
          },
        ];
      }
      return [];
    },
    async withTransaction(fn) {
      return fn(this);
    },
  };

  const pgRepos = createPostgresRepositories(fakeDb);
  const view = await pgRepos.journeys.getPublicGuestViewByCodeHash('a'.repeat(64));
  assert.equal(view.journey.journeyId, 'pg-j-1');
  assert.equal(view.ownerDisplayName, 'PG Owner');
  assert.equal(view.batteryLevel, 77);
  assert.equal(view.hasActiveSos, true);
  assert.equal(view.isExpired, false);

  await pgRepos.journeys.listActiveSharedByUserId('u1');
  assert.ok(queries.some((q) => q.sql.includes('share_code_hash IS NOT NULL')));
});
