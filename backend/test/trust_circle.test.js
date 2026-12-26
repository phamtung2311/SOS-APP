import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { createPostgresRepositories } from '../src/repositories/postgresRepositories.js';
import { createDeadManWatchdogService } from '../src/services/deadManWatchdogService.js';
import { makeFamily } from './helpers/family.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));

function makeFakeVerifier() {
  return async (token) => {
    if (token === 'alice-token') {
      return { uid: 'alice_uid', email: 'alice@family.vn', name: 'Alice Nguyen' };
    }
    if (token === 'bob-token') {
      return { uid: 'bob_uid', email: 'bob@family.vn', name: 'Bob Tran' };
    }
    if (token === 'neighbor-token') {
      return { uid: 'neighbor_uid', email: 'bac.hai@neighbor.vn', name: 'Bác Hai Hàng Xóm' };
    }
    throw new Error('INVALID_TOKEN');
  };
}

test('Schema & migration 002 define trust_circle_contacts (without family_members FK on trusted_uid), trust_circle_grants, and DMS trust_circle_keys_json', () => {
  const schemaSql = fs.readFileSync(path.resolve(__dirname, '../sql/schema.sql'), 'utf8');
  const migrationSql = fs.readFileSync(
    path.resolve(__dirname, '../sql/migrations/002_safety_suite.sql'),
    'utf8',
  );

  for (const sql of [schemaSql, migrationSql]) {
    assert.match(sql, /CREATE TABLE IF NOT EXISTS trust_circle_contacts/i);
    assert.match(sql, /CREATE TABLE IF NOT EXISTS trust_circle_grants/i);
    assert.match(sql, /trust_circle_keys_json/i);
  }

  // Verify trust_circle_contacts block does NOT reference family_members(family_id, trusted_uid)
  const contactsBlockMatch = schemaSql.match(/CREATE TABLE IF NOT EXISTS trust_circle_contacts\s*\(([\s\S]*?)\);/i);
  assert.ok(contactsBlockMatch);
  assert.equal(/family_members/i.test(contactsBlockMatch[1]), false);
});

test('Trust Circle invite/accept isolates non-family trusted contact from normal locations/family APIs and issues auto-expiring SOS-only grants', async () => {
  const repos = createMemoryRepositories();
  const family = await makeFamily(repos, 'alice_uid', ['bob_uid']);
  await repos.users.upsertProfile('alice_uid', {
    email: 'alice@family.vn',
    displayName: 'Alice Nguyen',
    publicKey: 'ALICE_X25519_PUB',
  });
  await repos.users.upsertProfile('neighbor_uid', {
    email: 'bac.hai@neighbor.vn',
    displayName: 'Bác Hai Hàng Xóm',
    publicKey: 'NEIGHBOR_X25519_PUB',
  });

  // Alice has a normal shared family location
  await repos.locations.upsert('alice_uid', {
    familyId: family.id,
    isSharing: true,
    encryptedPos: 'E2EE_NORMAL_FAMILY_LOC',
    recipientKeys: { bob_uid: 'KEY_BOB' },
  });

  const realtimeEmits = [];
  const fakeRealtime = {
    emitToUsers(uids, event, payload) {
      realtimeEmits.push({ uids, event, payload });
    },
    emitToSoc() {},
  };

  const app = createApp({
    repos,
    realtime: fakeRealtime,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
    enableTrustCircle: true,
  });

  // 1. Alice invites non-family neighbor Bác Hai
  const invRes = await request(app)
    .post('/api/trust-circle/contacts')
    .set('Authorization', 'Bearer alice-token')
    .send({
      trustedEmail: 'bac.hai@neighbor.vn',
      contactName: 'Bác Hai',
      relationshipLabel: 'Hàng xóm tin cậy',
      defaultTtlMinutes: 60,
    });
  assert.equal(invRes.status, 201);
  assert.equal(invRes.body.ok, true);
  assert.equal(invRes.body.contact.status, 'pending');
  assert.equal(invRes.body.contact.trustedPublicKey, 'NEIGHBOR_X25519_PUB');
  const contactId = invRes.body.contact.contactId;

  // 2. Neighbor sees incoming invite and accepts
  const listNeighbor = await request(app)
    .get('/api/trust-circle/contacts')
    .set('Authorization', 'Bearer neighbor-token');
  assert.equal(listNeighbor.status, 200);
  assert.equal(listNeighbor.body.incoming.length, 1);
  assert.equal(listNeighbor.body.incoming[0].ownerPublicKey, 'ALICE_X25519_PUB');

  const acceptRes = await request(app)
    .post(`/api/trust-circle/contacts/${contactId}/respond`)
    .set('Authorization', 'Bearer neighbor-token')
    .send({ action: 'accept' });
  assert.equal(acceptRes.status, 200);
  assert.equal(acceptRes.body.contact.status, 'active');

  // 3. Strict isolation: active trusted neighbor STILL gets 403 on normal locations & family APIs
  const locRes = await request(app)
    .get('/api/locations/alice_uid')
    .set('Authorization', 'Bearer neighbor-token');
  assert.equal(locRes.status, 403);

  const famRes = await request(app)
    .get(`/api/families/${family.id}`)
    .set('Authorization', 'Bearer neighbor-token');
  assert.equal(famRes.status, 403);

  // 4. Alice triggers SOS with trustCircleKeys -> neighbor gets auto-expiring grant & reads feed
  const sosRes = await request(app)
    .post('/api/sos-events')
    .set('Authorization', 'Bearer alice-token')
    .send({
      sosId: 'sos_tc_1',
      triggerSource: 'manual',
      encryptedEvent: 'E2EE_SOS_EVENT_TC',
      encryptedLocation: 'E2EE_SOS_LOC_TC',
      nonce: 'nonce_tc_1',
      recipientKeys: { bob_uid: 'BOB_KEY' },
      trustCircleKeys: { neighbor_uid: 'WRAPPED_SOS_KEY_FOR_NEIGHBOR' },
    });
  assert.equal(sosRes.status, 201);

  assert.ok(
    realtimeEmits.some(
      (e) => e.event === 'trust_circle:sos' && e.uids.includes('neighbor_uid'),
    ),
  );

  const feedRes = await request(app)
    .get('/api/trust-circle/sos-feed')
    .set('Authorization', 'Bearer neighbor-token');
  assert.equal(feedRes.status, 200);
  assert.equal(feedRes.body.grants.length, 1);
  assert.equal(feedRes.body.grants[0].encryptedSosKey, 'WRAPPED_SOS_KEY_FOR_NEIGHBOR');

  const detailRes = await request(app)
    .get('/api/trust-circle/sos-feed/sos_tc_1')
    .set('Authorization', 'Bearer neighbor-token');
  assert.equal(detailRes.status, 200);
  assert.equal(detailRes.body.grant.encryptedSosKey, 'WRAPPED_SOS_KEY_FOR_NEIGHBOR');
  assert.equal(detailRes.body.sosEvent.encryptedLocation, 'E2EE_SOS_LOC_TC');

  // 5. Expiry check: once grant expires, feed hides it and detail returns 403 TRUST_GRANT_EXPIRED
  const expiredView = await repos.trustCircle.getGrantForSosAndTrusted('sos_tc_1', 'neighbor_uid', {
    now: new Date(Date.now() + 61 * 60 * 1000),
  });
  assert.equal(expiredView.grant.status, 'expired');

  const afterExpiryDetail = await request(app)
    .get('/api/trust-circle/sos-feed/sos_tc_1')
    .set('Authorization', 'Bearer neighbor-token');
  assert.equal(afterExpiryDetail.status, 403);
  assert.equal(afterExpiryDetail.body.error, 'TRUST_GRANT_EXPIRED');

  // 6. Second SOS -> resolving SOS immediately revokes trust_circle_grants
  const sos2Res = await request(app)
    .post('/api/sos-events')
    .set('Authorization', 'Bearer alice-token')
    .send({
      sosId: 'sos_tc_2',
      triggerSource: 'manual',
      encryptedEvent: 'E2EE_SOS_EVENT_TC2',
      encryptedLocation: 'E2EE_SOS_LOC_TC2',
      nonce: 'nonce_tc_2',
      trustCircleKeys: { neighbor_uid: 'WRAPPED_KEY_2' },
    });
  assert.equal(sos2Res.status, 201);

  const resolveRes = await request(app)
    .patch('/api/sos-events/sos_tc_2')
    .set('Authorization', 'Bearer alice-token')
    .send({ status: 'resolved' });
  assert.equal(resolveRes.status, 200);

  const revokedDetail = await request(app)
    .get('/api/trust-circle/sos-feed/sos_tc_2')
    .set('Authorization', 'Bearer neighbor-token');
  assert.equal(revokedDetail.status, 403);
  assert.equal(revokedDetail.body.error, 'TRUST_GRANT_EXPIRED');
});

test('DMS Watchdog trigger issues trust_circle_grants using persisted trustCircleKeys', async () => {
  const repos = createMemoryRepositories();
  await makeFamily(repos, 'alice_uid', ['bob_uid']);
  await repos.users.upsertProfile('neighbor_uid', {
    email: 'bac.hai@neighbor.vn',
    displayName: 'Bác Hai Hàng Xóm',
  });

  const watchdog = createDeadManWatchdogService({
    repos,
    enableTrustCircle: true,
  });
  const app = createApp({
    repos,
    deadManWatchdog: watchdog,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
    enableTrustCircle: true,
  });

  const inv = await request(app)
    .post('/api/trust-circle/contacts')
    .set('Authorization', 'Bearer alice-token')
    .send({ trustedUid: 'neighbor_uid', contactName: 'Bác Hai', defaultTtlMinutes: 90 });
  await request(app)
    .post(`/api/trust-circle/contacts/${inv.body.contact.contactId}/respond`)
    .set('Authorization', 'Bearer neighbor-token')
    .send({ action: 'accept' });

  // Arm DMS with initial trustCircleKeys, then update via heartbeat
  const armRes = await request(app)
    .post('/api/dead-man-switches')
    .set('Authorization', 'Bearer alice-token')
    .send({
      id: 'dms_tc_1',
      durationSec: 120,
      encryptedLocation: 'E2EE_DMS_LOC',
      encryptedNote: 'E2EE_DMS_NOTE',
      trustCircleKeys: { neighbor_uid: 'INITIAL_TC_KEY' },
    });
  assert.equal(armRes.status, 201);

  const hbRes = await request(app)
    .patch('/api/dead-man-switches/dms_tc_1/heartbeat')
    .set('Authorization', 'Bearer alice-token')
    .send({
      encryptedLocation: 'E2EE_DMS_LOC_FRESH',
      trustCircleKeys: { neighbor_uid: 'FRESH_TC_KEY' },
    });
  assert.equal(hbRes.status, 200);

  // Trigger via future sweep time
  const triggered = await watchdog.processExpiredTimers({
    now: new Date(Date.now() + 180 * 1000),
  });
  assert.equal(triggered.length, 1);
  const sosId = triggered[0].sosEvent.sosId;

  const feedRes = await request(app)
    .get(`/api/trust-circle/sos-feed/${sosId}`)
    .set('Authorization', 'Bearer neighbor-token');
  assert.equal(feedRes.status, 200);
  assert.equal(feedRes.body.grant.encryptedSosKey, 'FRESH_TC_KEY');
  assert.equal(feedRes.body.sosEvent.encryptedLocation, 'E2EE_DMS_LOC_FRESH');
});

test('postgresRepositories.trustCircle executes parameterized SQL safely', async () => {
  const queries = [];
  const fakeDb = {
    async query(sql, params = []) {
      queries.push({ sql, params });
      if (/INSERT INTO trust_circle_contacts/i.test(sql)) {
        return [{ contact_id: params[0] }];
      }
      if (/FROM trust_circle_contacts/i.test(sql)) {
        return [{
          contact_id: 'tcc_1',
          owner_uid: 'alice_uid',
          family_id: 'fam_1',
          trusted_uid: 'neighbor_uid',
          contact_name: 'Bác Hai',
          relationship_label: 'Hàng xóm',
          status: 'active',
          default_ttl_minutes: 120,
          trusted_display_name: 'Bác Hai',
          trusted_email: 'hai@neighbor.vn',
          trusted_public_key: 'PUB_HAI',
          owner_display_name: 'Alice',
          owner_email: 'alice@family.vn',
          owner_public_key: 'PUB_ALICE',
          created_at: new Date(),
          updated_at: new Date(),
        }];
      }
      if (/INSERT INTO trust_circle_grants/i.test(sql)) {
        return [{
          grant_id: params[0],
          contact_id: params[1],
          sos_id: params[2],
          owner_uid: params[3],
          trusted_uid: params[4],
          encrypted_sos_key: params[5],
          status: 'active',
          expires_at: params[6],
          revoked_at: null,
          created_at: new Date(),
        }];
      }
      return [];
    },
    async withTransaction(fn) {
      return fn(this);
    },
  };

  const pgRepos = createPostgresRepositories(fakeDb);
  const contact = await pgRepos.trustCircle.createOrReactivateContact({
    contactId: 'tcc_1',
    ownerUid: 'alice_uid',
    familyId: 'fam_1',
    trustedUid: 'neighbor_uid',
    contactName: 'Bác Hai',
  });
  assert.equal(contact.contactId, 'tcc_1');

  const grants = await pgRepos.trustCircle.issueGrantsForSos({
    sosId: 'sos_1',
    ownerUid: 'alice_uid',
    trustCircleKeys: { neighbor_uid: 'WRAPPED_KEY' },
  });
  assert.equal(grants.length, 1);
  assert.equal(grants[0].encryptedSosKey, 'WRAPPED_KEY');

  await pgRepos.trustCircle.revokeGrantsForSos('sos_1');
  assert.ok(queries.some((q) => q.sql.includes('INSERT INTO trust_circle_contacts')));
  assert.ok(queries.some((q) => q.sql.includes('INSERT INTO trust_circle_grants')));
  assert.ok(queries.some((q) => q.sql.includes("UPDATE trust_circle_grants")));
});

test('TEST 08 & 09 (Default config disabled): blocks Trust Circle endpoints, ignores legacy trustCircleKeys on SOS/DMS/Watchdog, preserves family SOS and legacy grant revocation', async () => {
  const repos = createMemoryRepositories();
  const family = await makeFamily(repos, 'alice_uid', ['bob_uid']);
  await repos.users.upsertProfile('alice_uid', {
    email: 'alice@family.vn',
    displayName: 'Alice Nguyen',
    publicKey: 'ALICE_X25519_PUB',
  });
  await repos.users.upsertProfile('neighbor_uid', {
    email: 'bac.hai@neighbor.vn',
    displayName: 'Bác Hai Hàng Xóm',
    publicKey: 'NEIGHBOR_X25519_PUB',
  });

  // Historical active Trust Circle contact already stored in DB before feature was disabled
  const contact = await repos.trustCircle.createOrReactivateContact({
    contactId: 'tcc_hist_1',
    ownerUid: 'alice_uid',
    familyId: family.id,
    trustedUid: 'neighbor_uid',
    contactName: 'Bác Hai',
    defaultTtlMinutes: 60,
  });
  await repos.trustCircle.respondContact(contact.contactId, 'neighbor_uid', 'accept');

  const realtimeEmits = [];
  const fakeRealtime = {
    emitToUsers(uids, event, payload) {
      realtimeEmits.push({ uids, event, payload });
    },
    emitToSoc() {},
  };

  // Default createApp() & default watchdog (Trust Circle disabled by default)
  const watchdog = createDeadManWatchdogService({ repos, realtime: fakeRealtime });
  const app = createApp({
    repos,
    realtime: fakeRealtime,
    deadManWatchdog: watchdog,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });

  // 1. Trust Circle endpoints return 404 FEATURE_DISABLED
  const listRes = await request(app)
    .get('/api/trust-circle/contacts')
    .set('Authorization', 'Bearer alice-token');
  assert.equal(listRes.status, 404);
  assert.equal(listRes.body.error, 'FEATURE_DISABLED');

  const invRes = await request(app)
    .post('/api/trust-circle/contacts')
    .set('Authorization', 'Bearer alice-token')
    .send({ trustedUid: 'neighbor_uid', contactName: 'Bác Hai' });
  assert.equal(invRes.status, 404);
  assert.equal(invRes.body.error, 'FEATURE_DISABLED');

  // 2. Legacy client sends trustCircleKeys in POST /api/sos-events -> NO grant, NO trust_circle:sos, family Bob STILL gets SOS
  const sosRes = await request(app)
    .post('/api/sos-events')
    .set('Authorization', 'Bearer alice-token')
    .send({
      sosId: 'sos_disabled_tc_1',
      triggerSource: 'manual',
      encryptedEvent: 'E2EE_SOS_EVENT_FAM',
      encryptedLocation: 'E2EE_SOS_LOC_FAM',
      nonce: 'nonce_disabled_tc_1',
      recipientKeys: { bob_uid: 'BOB_FAMILY_KEY' },
      trustCircleKeys: { neighbor_uid: 'LEGACY_WRAPPED_TC_KEY' },
    });
  assert.equal(sosRes.status, 201);
  assert.deepEqual(sosRes.body.event.recipientKeys, { bob_uid: 'BOB_FAMILY_KEY' });
  assert.ok(
    realtimeEmits.some(
      (e) => e.event === 'sos:updated' && e.uids.includes('bob_uid'),
    ),
  );
  assert.equal(
    realtimeEmits.some((e) => e.event === 'trust_circle:sos'),
    false,
  );
  const grantsAfterManual = await repos.trustCircle.listActiveFeedForTrusted('neighbor_uid');
  assert.equal(grantsAfterManual.length, 0);

  // 3. Old timer already persisted in DB with trustCircleKeys -> Watchdog triggers family SOS ONLY, NO Trust Circle grant
  await repos.deadManSwitches.create({
    id: 'dms_legacy_tc_keys',
    familyId: family.id,
    userId: 'alice_uid',
    durationSec: 60,
    gracePeriodSec: 30,
    expiresAt: new Date(Date.now() - 5000).toISOString(),
    encryptedLocation: 'E2EE_DMS_LOC',
    encryptedNote: 'E2EE_DMS_NOTE',
    recipientKeys: { bob_uid: 'BOB_DMS_KEY' },
    trustCircleKeys: { neighbor_uid: 'OLD_STORED_TC_KEY' },
  });
  const swept = await watchdog.processExpiredTimers({ now: new Date() });
  assert.equal(swept.length, 1);
  assert.equal(
    realtimeEmits.some((e) => e.event === 'trust_circle:sos'),
    false,
  );
  const grantsAfterWatchdog = await repos.trustCircle.listActiveFeedForTrusted('neighbor_uid');
  assert.equal(grantsAfterWatchdog.length, 0);

  // 4. Legacy client sending trustCircleKeys to POST /api/dead-man-switches is stripped
  const dmsPost = await request(app)
    .post('/api/dead-man-switches')
    .set('Authorization', 'Bearer alice-token')
    .send({
      id: 'dms_new_client_legacy_payload',
      durationSec: 120,
      encryptedLocation: 'E2EE_LOC',
      recipientKeys: { bob_uid: 'BOB_KEY_2' },
      trustCircleKeys: { neighbor_uid: 'SHOULD_NOT_PERSIST' },
    });
  assert.equal(dmsPost.status, 201);
  const storedTimer = await repos.deadManSwitches.getById('dms_new_client_legacy_payload');
  assert.deepEqual(storedTimer.trustCircleKeys, {});
  assert.deepEqual(storedTimer.recipientKeys, { bob_uid: 'BOB_KEY_2' });

  // 5. Historical grant revocation on SOS resolve still works when feature is disabled
  await repos.trustCircle.issueGrantsForSos({
    sosId: 'sos_disabled_tc_1',
    ownerUid: 'alice_uid',
    trustCircleKeys: { neighbor_uid: 'HISTORICAL_PRE_DISABLE_GRANT' },
  });
  assert.equal(
    (await repos.trustCircle.listActiveFeedForTrusted('neighbor_uid')).length,
    1,
  );
  const resolveRes = await request(app)
    .patch('/api/sos-events/sos_disabled_tc_1')
    .set('Authorization', 'Bearer alice-token')
    .send({ status: 'resolved' });
  assert.equal(resolveRes.status, 200);
  assert.equal(
    (await repos.trustCircle.listActiveFeedForTrusted('neighbor_uid')).length,
    0,
  );
});
