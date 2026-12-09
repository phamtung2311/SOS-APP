import fs from 'node:fs';
import http from 'node:http';
import https from 'node:https';
import { env } from './config/env.js';
import { createPostgresDb } from './config/db.js';
import { createPostgresRepositories } from './repositories/index.js';
import { createRealtimeHub } from './realtime/socket.js';
import { createApp } from './app.js';

const db = createPostgresDb();
const repos = createPostgresRepositories(db);

const useTls =
  Boolean(env.tls.keyPath && env.tls.certPath) &&
  fs.existsSync(env.tls.keyPath) &&
  fs.existsSync(env.tls.certPath);

const server = useTls
  ? https.createServer({
      key: fs.readFileSync(env.tls.keyPath),
      cert: fs.readFileSync(env.tls.certPath),
      minVersion: 'TLSv1.2',
    })
  : http.createServer();

// Giữ kết nối keep-alive lâu hơn idleTimeout của Dart HttpClient (15s) để tránh lỗi Connection closed trên Android Emulator
server.keepAliveTimeout = 65000;
server.headersTimeout = 66000;
server.requestTimeout = 30000;
const realtime = createRealtimeHub({ server, repos });
const app = createApp({ repos, realtime });

server.on('request', app);

const scheme = useTls ? 'https' : 'http';
server.listen(env.port, '0.0.0.0', () => {
  console.log(
    `[SOS Backend] Listening on ${scheme}://0.0.0.0:${env.port} (TLS: ${useTls ? 'enabled' : 'dev-http'}, PostgreSQL: ${env.postgres.host}:${env.postgres.port}/${env.postgres.database})`,
  );
});
