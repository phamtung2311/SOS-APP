import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { alertSeverityForDbType, alertTypeToDb } from '../src/repositories/familyShared.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));

function makeFakeVerifier() {
  return async (token) => {
    if (token === 'parent-token') {
      return { uid: 'parent_uid', email: 'parent@family.vn', name: 'Mẹ Lan' };
    }
    if (token === 'child1-token') {
      return { uid: 'child1_uid', email: 'child1@family.vn', name: 'Bé Minh' };
    }
    if (token === 'child2-token') {
      return { uid: 'child2_uid', email: 'child2@family.vn', name: 'Bé An' };
    }
    if (token === 'eve-token') {
      return { uid: 'eve_uid', email: 'eve@outside.vn', name: 'Eve Stranger' };
    }
    throw new Error('INVALID_TOKEN');
  };
}

async function setupFamilyWithSibling(repos) {
  await repos.users.upsertProfile('parent_uid', { email: 'parent@family.vn', displayName: 'Mẹ Lan' });
  await repos.users.upsertProfile('child1_uid', { email: 'child1@family.vn', displayName: 'Bé Minh' });
  await repos.users.upsertProfile('child2_uid', { email: 'child2@family.vn', displayName: 'Bé An' });

  await repos.users.saveFcmToken('parent_uid', 'fcm-parent-token');
  await repos.users.saveFcmToken('child1_uid', 'fcm-child1-token');
  await repos.users.saveFcmToken('child2_uid', 'fcm-child2-token');

  const family = await repos.families.createFamily({
    id: 'fam_pickup_1',
    name: 'Nhà Lan',
    createdBy: 'parent_uid',
    relation: 'Mẹ',
  });
  await repos.families.addMember({ familyId: family.id, uid: 'child1_uid', role: 'child', relation: 'Con' });
  await repos.families.addMember({ familyId: family.id, uid: 'child2_uid', role: 'child', relation: 'Con' });
  return family;
}

test('Schema, migration 002, and familyShared define pickup_request alert type', () => {
  const schemaSql = fs.readFileSync(path.resolve(__dirname, '../sql/schema.sql'), 'utf8');
  const migrationSql = fs.readFileSync(
    path.resolve(__dirname, '../sql/migrations/002_safety_suite.sql'),
    'utf8',
  );
  assert.match(schemaSql, /'pickup_request'/);
  assert.match(migrationSql, /'pickup_request'/);
  assert.equal(alertTypeToDb('pickup_request'), 'pickup_request');
  assert.equal(alertSeverityForDbType('pickup_request'), 'HIGH');
});

test('POST /api/families/:familyId/pickup-ping enforces Zero-Knowledge, parent-only routing, sibling isolation, and 403 RBAC', async () => {
  const repos = createMemoryRepositories();
  const family = await setupFamilyWithSibling(repos);

  const realtimeEmits = [];
  const fcmCalls = [];
  const fakeRealtime = {
    emitToUsers(uids, event, payload) {
      realtimeEmits.push({ uids, event, payload });
    },
    emitToSoc() {},
  };
  const fakeFcm = {
    async sendFamilyAlertNotification(args) {
      fcmCalls.push(args);
    },
  };

  const app = createApp({
    repos,
    realtime: fakeRealtime,
    fcmService: fakeFcm,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });

  // 1. Non-member Eve gets 403
  const eveRes = await request(app)
    .post(`/api/families/${family.id}/pickup-ping`)
    .set('Authorization', 'Bearer eve-token')
    .send({ encryptedLocation: 'E2EE_LOC_1' });
  assert.equal(eveRes.status, 403);

  // 2. Reject plaintext lat/lng/latitude/longitude/note/message & raw coordinates with 400 ZERO_KNOWLEDGE_VIOLATION
  for (const badBody of [
    { encryptedLocation: 'E2EE_LOC', lat: 21.0285, lng: 105.8542 },
    { encryptedLocation: 'E2EE_LOC', latitude: 21.0285, longitude: 105.8542 },
    { encryptedLocation: 'E2EE_LOC', note: 'Come get me now' },
    { encryptedLocation: 'E2EE_LOC', message: 'Help' },
    { encryptedLocation: '21.0285, 105.8542' },
    { encryptedLocation: '{"lat":21.0285,"lng":105.8542}' },
    { encryptedLocation: { lat: 21.0285 } },
  ]) {
    const res = await request(app)
      .post(`/api/families/${family.id}/pickup-ping`)
      .set('Authorization', 'Bearer child1-token')
      .send(badBody);
    assert.equal(res.status, 400);
    assert.equal(res.body.error, 'ZERO_KNOWLEDGE_VIOLATION');
  }

  // 3. Encrypted payload succeeds with 201 and delivers ONLY to parent_uid
  const okRes = await request(app)
    .post(`/api/families/${family.id}/pickup-ping`)
    .set('Authorization', 'Bearer child1-token')
    .send({
      encryptedLocation: 'E2EE_PICKUP_LOC_CIPHER',
      encryptedNote: 'E2EE_PICKUP_NOTE_CIPHER',
      recipientKeys: { parent_uid: 'WRAPPED_KEY_FOR_PARENT' },
      callerLabel: 'Mẹ',
    });

  assert.equal(okRes.status, 201);
  assert.equal(okRes.body.ok, true);
  assert.equal(okRes.body.alert.type, 'pickup_request');
  assert.equal(okRes.body.alert.notifyScope, 'parents_only');
  assert.equal(okRes.body.alert.metadata.callerLabel, 'Mẹ');
  assert.equal(okRes.body.alert.metadata.encryptedLocation, 'E2EE_PICKUP_LOC_CIPHER');
  assert.equal(okRes.body.alert.metadata.encryptedNote, 'E2EE_PICKUP_NOTE_CIPHER');
  assert.deepEqual(okRes.body.alert.metadata.recipientKeys, { parent_uid: 'WRAPPED_KEY_FOR_PARENT' });

  // Socket.IO & FCM dispatched strictly to parent_uid (not child1_uid or sibling child2_uid)
  const socketEmit = realtimeEmits.find(
    (e) => e.event === 'family:alert' && e.payload.type === 'pickup_request',
  );
  assert.ok(socketEmit);
  assert.deepEqual(socketEmit.uids, ['parent_uid']);

  assert.equal(fcmCalls.length, 1);
  assert.deepEqual(fcmCalls[0].tokens, ['fcm-parent-token']);

  // 4. Sibling child2_uid & requester child1_uid do NOT see pickup_request in GET /alerts, while parent sees it
  const siblingAlerts = await request(app)
    .get(`/api/families/${family.id}/alerts`)
    .set('Authorization', 'Bearer child2-token');
  assert.equal(siblingAlerts.status, 200);
  assert.equal(
    siblingAlerts.body.alerts.some((a) => a.type === 'pickup_request'),
    false,
  );

  const parentAlerts = await request(app)
    .get(`/api/families/${family.id}/alerts`)
    .set('Authorization', 'Bearer parent-token');
  assert.equal(parentAlerts.status, 200);
  assert.equal(
    parentAlerts.body.alerts.some((a) => a.type === 'pickup_request'),
    true,
  );
});
