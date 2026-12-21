import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { isDemoAuthEnabled, resolveCorsOriginOption } from '../src/config/env.js';
import { createRealtimeHub } from '../src/realtime/socket.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';

function withEnv(overrides, fn) {
  const saved = {};
  for (const key of Object.keys(overrides)) {
    saved[key] = process.env[key];
    if (overrides[key] === undefined) {
      delete process.env[key];
    } else {
      process.env[key] = overrides[key];
    }
  }
  const restore = () => {
    for (const key of Object.keys(saved)) {
      if (saved[key] === undefined) {
        delete process.env[key];
      } else {
        process.env[key] = saved[key];
      }
    }
  };
  try {
    const res = fn();
    if (res && typeof res.then === 'function') {
      return res.finally(restore);
    }
    restore();
    return res;
  } catch (err) {
    restore();
    throw err;
  }
}

async function attemptSocketConnectWithToken(token) {
  const repos = createMemoryRepositories();
  const server = http.createServer();
  const realtime = createRealtimeHub({
    server,
    repos,
    tokenVerifier: async () => {
      throw new Error('INVALID_FIREBASE_TOKEN');
    },
  });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();
  const baseUrl = `http://127.0.0.1:${port}/socket.io/?EIO=4&transport=polling`;

  try {
    const openResp = await fetch(baseUrl);
    const openText = await openResp.text();
    const sidMatch = /"sid":"([^"]+)"/.exec(openText);
    assert.ok(sidMatch, `Expected Engine.IO sid, got: ${openText}`);
    const sid = sidMatch[1];

    const connectResp = await fetch(`${baseUrl}&sid=${sid}`, {
      method: 'POST',
      body: `40${JSON.stringify({ token })}`,
    });
    assert.equal(connectResp.status, 200);

    const pollResp = await fetch(`${baseUrl}&sid=${sid}`);
    return await pollResp.text();
  } finally {
    realtime.io?.close();
    await new Promise((resolve) => server.close(resolve));
  }
}

test('Task 4.2: Default ALLOW_DEMO_AUTH unset rejects demo:admin_soc (401) on REST and Socket.IO', async () => {
  await withEnv({ ALLOW_DEMO_AUTH: undefined, NODE_ENV: 'development' }, async () => {
    assert.equal(isDemoAuthEnabled(), false);

    const repos = createMemoryRepositories();
    const app = createApp({
      repos,
      tokenVerifier: async () => {
        throw new Error('INVALID_TOKEN');
      },
      enableRateLimit: false,
    });

    const meRes = await request(app)
      .get('/api/users/me')
      .set('Authorization', 'Bearer demo:admin_soc');
    assert.equal(meRes.status, 401);

    const overviewRes = await request(app)
      .get('/api/admin/overview')
      .set('Authorization', 'Bearer demo:admin_soc');
    assert.equal(overviewRes.status, 401);

    const socketPoll = await attemptSocketConnectWithToken('demo:admin_soc');
    assert.ok(
      socketPoll.includes('44') && socketPoll.includes('UNAUTHORIZED'),
      `Expected Socket.IO UNAUTHORIZED rejection, got: ${socketPoll}`,
    );
  });
});

test('Task 4.2: NODE_ENV=production forcefully rejects demo:admin_soc even when ALLOW_DEMO_AUTH=true (Fail-Closed)', async () => {
  await withEnv({ NODE_ENV: 'production', ALLOW_DEMO_AUTH: 'true' }, async () => {
    assert.equal(isDemoAuthEnabled(), false);

    const repos = createMemoryRepositories();
    const app = createApp({
      repos,
      tokenVerifier: async () => {
        throw new Error('INVALID_TOKEN');
      },
      enableRateLimit: false,
    });

    const restRes = await request(app)
      .get('/api/admin/overview')
      .set('Authorization', 'Bearer demo:admin_soc');
    assert.equal(restRes.status, 401);

    const socketPoll = await attemptSocketConnectWithToken('demo:admin_soc');
    assert.ok(
      socketPoll.includes('44') && socketPoll.includes('UNAUTHORIZED'),
      `Expected Socket.IO UNAUTHORIZED rejection in production, got: ${socketPoll}`,
    );
  });
});

test('Task 4.2: HTTP security headers strip X-Powered-By and include Helmet headers', async () => {
  const repos = createMemoryRepositories();
  const app = createApp({ repos, enableRateLimit: false });

  const res = await request(app).get('/health');
  assert.equal(res.status, 200);
  assert.equal(res.headers['x-powered-by'], undefined);
  assert.equal(res.headers['x-content-type-options'], 'nosniff');
  assert.equal(res.headers['x-frame-options'], 'DENY');
  assert.equal(res.headers['referrer-policy'], 'no-referrer');
  assert.ok(
    String(res.headers['strict-transport-security'] ?? '').includes('max-age=31536000'),
    'Expected HSTS header with max-age=31536000',
  );
});

test('Task 4.2: Production CORS refuses wildcard * with credentials and fails closed when CORS_ORIGINS is empty', async () => {
  await withEnv(
    { NODE_ENV: 'production', CORS_ORIGINS: undefined, CORS_ORIGIN: '*' },
    async () => {
      assert.equal(resolveCorsOriginOption(), false);
      const repos = createMemoryRepositories();
      const app = createApp({ repos, enableRateLimit: false });
      const res = await request(app)
        .get('/health')
        .set('Origin', 'https://evil.example.com');
      assert.equal(res.status, 200);
      assert.equal(res.headers['access-control-allow-origin'], undefined);
    },
  );

  await withEnv(
    { NODE_ENV: 'production', CORS_ORIGINS: 'https://soc.atbm.vn', CORS_ORIGIN: undefined },
    async () => {
      const repos = createMemoryRepositories();
      const app = createApp({ repos, enableRateLimit: false });

      const allowed = await request(app)
        .get('/health')
        .set('Origin', 'https://soc.atbm.vn');
      assert.equal(allowed.headers['access-control-allow-origin'], 'https://soc.atbm.vn');

      const blocked = await request(app)
        .get('/health')
        .set('Origin', 'https://evil.example.com');
      assert.equal(blocked.headers['access-control-allow-origin'], undefined);
    },
  );
});
