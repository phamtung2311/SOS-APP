import fs from 'node:fs';
import http from 'node:http';
import https from 'node:https';
import { resolveServerTransportPolicy } from './env.js';

/**
 * Tạo HTTP hoặc HTTPS server tuân thủ chính sách Fail-Closed của môi trường.
 */
export function createTransportServer(policyOverrides = {}) {
  const policy = resolveServerTransportPolicy(policyOverrides);

  const server = policy.useTls
    ? https.createServer({
        key: fs.readFileSync(policy.keyPath),
        cert: fs.readFileSync(policy.certPath),
        ...(policy.caPath ? { ca: fs.readFileSync(policy.caPath) } : {}),
        minVersion: 'TLSv1.2',
      })
    : http.createServer();

  // Giữ kết nối keep-alive lâu hơn idleTimeout của Dart HttpClient (15s)
  server.keepAliveTimeout = 65000;
  server.headersTimeout = 66000;
  server.requestTimeout = 30000;

  return { server, policy };
}
