import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { createPostgresRepositories } from '../src/repositories/postgresRepositories.js';

// Schema Gia đình V2 bỏ hẳn bản đồ rủi ro cộng đồng (ngoài gia đình):
// file test này giữ lại để kiểm chứng việc đã bỏ, thay cho lifecycle cũ.
function makeFakeVerifier() {
  return async (token) => {
    if (token === 'alice-token') return { uid: 'alice_uid', email: 'alice@family.vn', name: 'Alice' };
    if (token === 'admin-token') return { uid: 'admin_uid', email: 'admin@atbm.vn', name: 'SOC Admin' };
    throw new Error('INVALID_TOKEN');
  };
}

test('Community risks đã bỏ: API người dùng và admin đều 410 REMOVED_FAMILY_MODEL', async () => {
  const repos = createMemoryRepositories();
  await repos.users.setRole('admin_uid', 'admin');
  const app = createApp({
    repos,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });
  const auth = (req, token) => req.set('Authorization', `Bearer ${token}`);

  for (const [method, url] of [
    ['post', '/api/community-risks'],
    ['get', '/api/community-risks'],
    ['get', '/api/community-risks/mine'],
  ]) {
    const res = await auth(request(app)[method](url), 'alice-token').send({});
    assert.equal(res.status, 410, `${method} ${url}`);
    assert.equal(res.body.error, 'REMOVED_FAMILY_MODEL');
  }
  const adminList = await auth(request(app).get('/api/admin/community-risks'), 'admin-token');
  assert.equal(adminList.status, 404);
});

test('Repository không còn communityRisks/buzzes/pairingCodes/invitations', () => {
  const memory = createMemoryRepositories();
  assert.equal(memory.communityRisks, undefined);
  assert.equal(memory.buzzes, undefined);
  assert.equal(memory.pairingCodes, undefined);
  assert.equal(memory.invitations, undefined);

  const pg = createPostgresRepositories({
    async query() { return []; },
    async ping() { return true; },
    async withTransaction(fn) { return fn(this); },
  });
  assert.equal(pg.communityRisks, undefined);
  assert.equal(pg.buzzes, undefined);
  assert.equal(pg.pairingCodes, undefined);
  assert.equal(pg.invitations, undefined);
});

test('Schema V2 chính thức không có bảng bạn bè/cộng đồng, có sos_responders + user_avatars', () => {
  const schema = fs.readFileSync(new URL('../sql/schema.sql', import.meta.url), 'utf8');
  for (const banned of [
    'CREATE TABLE IF NOT EXISTS community_risk_reports',
    'CREATE TABLE IF NOT EXISTS circle_members',
    'CREATE TABLE IF NOT EXISTS pairing_codes',
    'CREATE TABLE IF NOT EXISTS buzzes',
    'CREATE TABLE IF NOT EXISTS chats (',
    'CREATE TABLE IF NOT EXISTS messages (',
  ]) {
    assert.ok(!schema.includes(banned), banned);
  }
  for (const required of [
    'CREATE TABLE IF NOT EXISTS families',
    'CREATE TABLE IF NOT EXISTS family_members',
    'CREATE TABLE IF NOT EXISTS family_chats',
    'CREATE TABLE IF NOT EXISTS family_messages',
    'CREATE TABLE IF NOT EXISTS sos_responders',
    'CREATE TABLE IF NOT EXISTS user_avatars',
    'ghost_until',
  ]) {
    assert.ok(schema.includes(required), required);
  }
});
