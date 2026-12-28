import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import https from 'node:https';
import os from 'node:os';
import path from 'node:path';
import request from 'supertest';
import { createApp } from '../src/app.js';
import {
  isDemoAuthEnabled,
  isProductionRuntime,
  resolveCorsOriginOption,
  resolveRuntimeEnv,
  resolveServerTransportPolicy,
  resolveTrustProxySetting,
} from '../src/config/env.js';
import { compileTrustedProxyPolicy } from '../src/config/proxyTrust.js';
import { createTransportServer } from '../src/config/tlsServer.js';
import { createRealtimeHub } from '../src/realtime/socket.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { generateLocalDemoTlsBundle } from '../scripts/generateLocalDemoTls.js';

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

test('NODE_ENV hardening: unset NODE_ENV outside test runner defaults Fail-Closed to production; typos are rejected', async () => {
  await withEnv({ NODE_ENV: undefined }, () => {
    assert.equal(resolveRuntimeEnv(undefined, { isTestRunner: false }), 'production');
    assert.equal(resolveRuntimeEnv('', { isTestRunner: false }), 'production');
    assert.equal(resolveRuntimeEnv(undefined, { isTestRunner: true }), 'test');
  });
  assert.equal(resolveRuntimeEnv('development', { isTestRunner: false }), 'development');

  for (const badEnv of ['prod', 'staging', 'dev', 'local']) {
    assert.throws(
      () => resolveRuntimeEnv(badEnv, { isTestRunner: false }),
      (err) => err && err.code === 'INVALID_NODE_ENV',
      `Expected INVALID_NODE_ENV for NODE_ENV="${badEnv}"`,
    );
    assert.equal(isProductionRuntime(badEnv, { isTestRunner: false }), true);
  }

  // Outside test runner, unset NODE_ENV forces production transport requirement, disables ALLOW_DEMO_AUTH, and locks wildcard CORS
  assert.throws(
    () =>
      resolveServerTransportPolicy({
        nodeEnv: '',
        isTestRunner: false,
        keyPath: '',
        certPath: '',
        trustProxyTls: 'false',
      }),
    (err) => err && err.code === 'PRODUCTION_TLS_REQUIRED',
  );

  await withEnv(
    {
      NODE_ENV: 'prod',
      ALLOW_DEMO_AUTH: 'true',
      CORS_ORIGINS: '*',
    },
    () => {
      assert.equal(isDemoAuthEnabled(), false);
      assert.equal(resolveCorsOriginOption(), false);
    },
  );
});

test('Production transport fails closed when neither Direct TLS nor TRUST_PROXY_TLS is configured', () => {
  assert.throws(
    () =>
      resolveServerTransportPolicy({
        nodeEnv: 'production',
        keyPath: '',
        certPath: '',
        trustProxyTls: 'false',
      }),
    (err) => err && err.code === 'PRODUCTION_TLS_REQUIRED',
  );

  assert.throws(
    () =>
      createTransportServer({
        nodeEnv: 'production',
        keyPath: '',
        certPath: '',
        trustProxyTls: '',
      }),
    (err) => err && err.code === 'PRODUCTION_TLS_REQUIRED',
  );
});

test('Incomplete or missing TLS key/cert paths fail closed instead of silently downgrading to HTTP', () => {
  assert.throws(
    () =>
      resolveServerTransportPolicy({
        nodeEnv: 'development',
        keyPath: 'C:/nonexistent/server.key.pem',
        certPath: '',
      }),
    (err) => err && err.code === 'TLS_CONFIG_INVALID',
  );

  assert.throws(
    () =>
      resolveServerTransportPolicy({
        nodeEnv: 'development',
        keyPath: 'C:/nonexistent/server.key.pem',
        certPath: 'C:/nonexistent/server.cert.pem',
      }),
    (err) => err && err.code === 'TLS_CONFIG_INVALID',
  );
});

test('Trusted proxy policy rejects wildcards, hop-counts, uniquelocal, 0.0.0.0/0, broad CIDRs, and non-loopback bind on same-host proxy', () => {
  const forbiddenTrustValues = [
    '*',
    'true',
    'false',
    '1',
    '2',
    'uniquelocal',
    'linklocal',
    '0.0.0.0',
    '0.0.0.0/0',
    '0.0.0.0/8',
    '10.0.0.0/8',
    '172.16.0.0/12',
    '172.16.10.0/255.255.255.0',
    '::',
    '::/0',
    'fc00::/7',
    'loopback,*',
    'not-an-ip',
  ];

  for (const unsafeVal of forbiddenTrustValues) {
    assert.throws(
      () => resolveTrustProxySetting(unsafeVal),
      (err) => err && err.code === 'INSECURE_TRUST_PROXY_CONFIG',
      `Expected INSECURE_TRUST_PROXY_CONFIG for TRUST_PROXY="${unsafeVal}"`,
    );
  }

  // Same-host reverse proxy MUST bind loopback (rejects 0.0.0.0 or LAN IP)
  const defaultSameHost = resolveServerTransportPolicy({
    nodeEnv: 'production',
    trustProxyTls: 'true',
    trustProxy: 'loopback',
    bindHost: '',
  });
  assert.equal(defaultSameHost.bindHost, '127.0.0.1');

  for (const badBind of ['0.0.0.0', '::', '192.168.1.10']) {
    assert.throws(
      () =>
        resolveServerTransportPolicy({
          nodeEnv: 'production',
          trustProxyTls: 'true',
          trustProxy: 'loopback',
          bindHost: badBind,
        }),
      (err) => err && err.code === 'INSECURE_REVERSE_PROXY_BIND_HOST',
      `Expected INSECURE_REVERSE_PROXY_BIND_HOST when same-host proxy binds "${badBind}"`,
    );
  }

  // Cross-host reverse proxy requires explicit BIND_HOST and narrow IP/CIDR
  assert.throws(
    () =>
      resolveServerTransportPolicy({
        nodeEnv: 'production',
        trustProxyTls: 'true',
        trustProxy: '172.20.10.0/24',
        bindHost: '',
      }),
    (err) => err && err.code === 'INSECURE_REVERSE_PROXY_BIND_HOST',
  );

  const crossHostPolicy = compileTrustedProxyPolicy({
    rawTrustProxy: '172.20.10.0/24, 10.50.1.9',
    rawBindHost: '172.20.10.20',
  });
  assert.equal(crossHostPolicy.isLoopbackOnly, false);
  assert.equal(crossHostPolicy.bindHost, '172.20.10.20');
  assert.equal(crossHostPolicy.isPeerTrusted('172.20.10.45'), true);
  assert.equal(crossHostPolicy.isPeerTrusted('::ffff:172.20.10.45'), true);
  assert.equal(crossHostPolicy.isPeerTrusted('10.50.1.9'), true);
  assert.equal(crossHostPolicy.isPeerTrusted('172.20.11.45'), false);
  assert.equal(crossHostPolicy.isPeerTrusted('127.0.0.1'), false);
});

test('Development default without TLS env vars preserves dev-http compatibility on loopback', () => {
  const policy = resolveServerTransportPolicy({
    nodeEnv: 'development',
    keyPath: '',
    certPath: '',
    trustProxyTls: 'false',
    bindHost: '',
  });
  assert.equal(policy.mode, 'dev-http');
  assert.equal(policy.useTls, false);
  assert.equal(policy.enforceHttpsRequests, false);
  assert.equal(policy.bindHost, '127.0.0.1');
});

test('REST and Socket.IO enforce identical CIDR peer policy and reject spoofed X-Forwarded-Proto from untrusted peer or appending chain', async () => {
  // 1. Trusted CIDR 127.0.0.0/24 (matches 127.0.0.1 consistently on BOTH Express and Socket.IO!)
  const cidrPolicy = resolveServerTransportPolicy({
    nodeEnv: 'production',
    trustProxyTls: 'true',
    trustProxy: '127.0.0.0/24',
    bindHost: '127.0.0.1',
  });

  const repos = createMemoryRepositories();
  let app = null;
  const server = http.createServer((req, res) => {
    if (!String(req.url ?? '').startsWith('/socket.io')) {
      app(req, res);
    }
  });
  const realtime = createRealtimeHub({
    server,
    repos,
    enforceHttps: cidrPolicy.trustProxyTls,
    trustProxySetting: cidrPolicy.trustProxyPolicy,
    tokenVerifier: async (t) => ({ uid: t, email: `${t}@atbm.vn` }),
  });
  app = createApp({
    repos,
    realtime,
    enableRateLimit: false,
    trustProxySetting: cidrPolicy.trustProxyPolicy,
    enforceHttps: cidrPolicy.trustProxyTls,
    tokenVerifier: async (t) => ({ uid: t, email: `${t}@atbm.vn` }),
  });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();
  const baseHttp = `http://127.0.0.1:${port}`;
  const pollBase = `${baseHttp}/socket.io/?EIO=4&transport=polling`;

  try {
    // A. Missing X-Forwarded-Proto: https -> 426 on BOTH REST and Socket.IO
    const restCleartext = await fetch(`${baseHttp}/health`);
    assert.equal(restCleartext.status, 426);

    const sioCleartext = await fetch(pollBase);
    assert.equal(sioCleartext.status, 426);

    // B. Appending proxy spoof (`X-Forwarded-Proto: https, http` where client sent `https` over plain HTTP) -> 426 on BOTH!
    const restSpoofChain = await fetch(`${baseHttp}/health`, {
      headers: { 'X-Forwarded-Proto': 'https, http' },
    });
    assert.equal(restSpoofChain.status, 426);

    const sioSpoofChain = await fetch(pollBase, {
      headers: { 'X-Forwarded-Proto': 'https, http' },
    });
    assert.equal(sioSpoofChain.status, 426);

    // C. Valid CIDR peer (127.0.0.1 in 127.0.0.0/24) + X-Forwarded-Proto: https -> 200 on BOTH REST and Socket.IO!
    const restSecure = await fetch(`${baseHttp}/health`, {
      headers: { 'X-Forwarded-Proto': 'https' },
    });
    assert.equal(restSecure.status, 200);

    const openSecure = await (
      await fetch(pollBase, { headers: { 'X-Forwarded-Proto': 'https' } })
    ).text();
    const sidSecure = /"sid":"([^"]+)"/.exec(openSecure)?.[1];
    assert.ok(sidSecure, `Expected sid under CIDR trust, got: ${openSecure}`);

    // Mid-session polling request with valid sid that drops X-Forwarded-Proto: https MUST ALSO be blocked with 426!
    const midSessionDowngrade = await fetch(`${pollBase}&sid=${sidSecure}`, {
      method: 'POST',
      body: '40{"token":"u_valid"}',
    });
    assert.equal(midSessionDowngrade.status, 426);

    // Secure POST + poll succeeds
    const authPost = await fetch(`${pollBase}&sid=${sidSecure}`, {
      method: 'POST',
      headers: { 'X-Forwarded-Proto': 'https' },
      body: '40{"token":"u_valid"}',
    });
    assert.equal(authPost.status, 200);
    const resSecure = await (
      await fetch(`${pollBase}&sid=${sidSecure}`, {
        headers: { 'X-Forwarded-Proto': 'https' },
      })
    ).text();
    assert.ok(resSecure.includes('40{'));
  } finally {
    realtime.io?.close();
    await new Promise((resolve) => server.close(resolve));
  }

  // 2. Untrusted peer IP (proxy configured as 172.20.10.0/24, direct caller is 127.0.0.1 forging X-Forwarded-Proto: https)
  const remoteProxyPolicy = compileTrustedProxyPolicy({
    rawTrustProxy: '172.20.10.0/24',
    rawBindHost: '127.0.0.1',
  });
  let app2 = null;
  const server2 = http.createServer((req, res) => {
    if (!String(req.url ?? '').startsWith('/socket.io')) {
      app2(req, res);
    }
  });
  const realtime2 = createRealtimeHub({
    server: server2,
    repos,
    enforceHttps: true,
    trustProxySetting: remoteProxyPolicy,
    tokenVerifier: async (t) => ({ uid: t, email: `${t}@atbm.vn` }),
  });
  app2 = createApp({
    repos,
    realtime: realtime2,
    enableRateLimit: false,
    trustProxySetting: remoteProxyPolicy,
    enforceHttps: true,
    tokenVerifier: async (t) => ({ uid: t, email: `${t}@atbm.vn` }),
  });

  await new Promise((resolve) => server2.listen(0, '127.0.0.1', resolve));
  const port2 = server2.address().port;

  try {
    const forgedRest = await fetch(`http://127.0.0.1:${port2}/health`, {
      headers: { 'X-Forwarded-Proto': 'https' },
    });
    assert.equal(forgedRest.status, 426);

    const forgedSocket = await fetch(
      `http://127.0.0.1:${port2}/socket.io/?EIO=4&transport=polling`,
      { headers: { 'X-Forwarded-Proto': 'https' } },
    );
    assert.equal(forgedSocket.status, 426);
  } finally {
    realtime2.io?.close();
    await new Promise((resolve) => server2.close(resolve));
  }
});

test('Direct TLS server (TLSv1.2+) serves both HTTPS REST and authenticated Socket.IO handshake', async () => {
  const tempDir = fs.mkdtempSync(path.join(os.tmpdir(), 'sos-tls-test-'));
  try {
    const bundle = generateLocalDemoTlsBundle(tempDir);
    const repos = createMemoryRepositories();
    const { server, policy } = createTransportServer({
      nodeEnv: 'production',
      keyPath: bundle.primary.keyPath,
      certPath: bundle.primary.certPath,
      bindHost: '127.0.0.1',
    });
    assert.equal(policy.mode, 'direct-tls');
    assert.equal(policy.useTls, true);

    let app = null;
    server.on('request', (req, res) => {
      if (!String(req.url ?? '').startsWith('/socket.io')) {
        app(req, res);
      }
    });

    const realtime = createRealtimeHub({
      server,
      repos,
      tokenVerifier: async (t) => ({ uid: t, email: `${t}@atbm.vn` }),
    });
    app = createApp({
      repos,
      realtime,
      enableRateLimit: false,
      tokenVerifier: async (t) => ({ uid: t, email: `${t}@atbm.vn` }),
    });

    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
    const { port } = server.address();
    const caPem = fs.readFileSync(bundle.caCertPath, 'utf8');

    const httpsRequest = (reqPath, { method = 'GET', body = null } = {}) =>
      new Promise((resolve, reject) => {
        const req = https.request(
          {
            host: '127.0.0.1',
            port,
            path: reqPath,
            method,
            ca: caPem,
            headers: body
              ? {
                  'Content-Type': 'text/plain;charset=UTF-8',
                  'Content-Length': Buffer.byteLength(body),
                }
              : undefined,
          },
          (res) => {
            let raw = '';
            res.setEncoding('utf8');
            res.on('data', (chunk) => {
              raw += chunk;
            });
            res.on('end', () => resolve({ status: res.statusCode, raw }));
          },
        );
        req.on('error', reject);
        if (body) req.write(body);
        req.end();
      });

    try {
      const healthBody = await httpsRequest('/health');
      assert.equal(healthBody.status, 200);
      assert.equal(JSON.parse(healthBody.raw).ok, true);

      // Verify Socket.IO over Direct TLS as well
      const sioOpen = await httpsRequest('/socket.io/?EIO=4&transport=polling');
      assert.equal(sioOpen.status, 200);
      const sid = /"sid":"([^"]+)"/.exec(sioOpen.raw)?.[1];
      assert.ok(sid);

      const sioAuth = await httpsRequest(
        `/socket.io/?EIO=4&transport=polling&sid=${sid}`,
        { method: 'POST', body: '40{"token":"tls_user"}' },
      );
      assert.equal(sioAuth.status, 200);

      const sioConfirm = await httpsRequest(
        `/socket.io/?EIO=4&transport=polling&sid=${sid}`,
      );
      assert.equal(sioConfirm.status, 200);
      assert.ok(sioConfirm.raw.includes('40{'));
    } finally {
      realtime.io?.close();
      await new Promise((resolve) => server.close(resolve));
    }
  } finally {
    fs.rmSync(tempDir, { recursive: true, force: true });
  }
});
