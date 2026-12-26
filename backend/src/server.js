import fs from 'node:fs';
import http from 'node:http';
import https from 'node:https';
import { env } from './config/env.js';
import { createPostgresDb } from './config/db.js';
import { createPostgresRepositories } from './repositories/index.js';
import { createRealtimeHub } from './realtime/socket.js';
import { createSecurityTelemetryService } from './services/securityTelemetryService.js';
import { createDeadManWatchdogService } from './services/deadManWatchdogService.js';
import { createFamilyWatchdogService } from './services/familyWatchdogService.js';
import { createApp } from './app.js';

const db = createPostgresDb();
const repos = createPostgresRepositories(db);
// Schema Gia đình V2 nạp từ backend/sql/schema.sql (bản chính thức);
// server không tự migrate nữa, chỉ kiểm tra kết nối database lúc khởi động.
await repos.users.ping().catch((err) => {
  console.warn('[SOS Backend] PostgreSQL ping failed at startup:', err?.message ?? err);
});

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
const telemetryProxy = {
  recordEvent: (...args) => telemetryService?.recordEvent?.(...args),
  emitSosAlert: (...args) => telemetryService?.emitSosAlert?.(...args),
};
const realtime = createRealtimeHub({ server, repos, telemetry: telemetryProxy });
const telemetryService = createSecurityTelemetryService({ repos, realtime });
const deadManWatchdog = createDeadManWatchdogService({
  repos,
  realtime,
  telemetry: telemetryService,
});
deadManWatchdog.startWatchdog({ intervalMs: 15000, runImmediately: true });
const familyWatchdog = createFamilyWatchdogService({ repos, realtime });
familyWatchdog.startWatchdog({ intervalMs: 30000 });
const app = createApp({ repos, realtime, telemetryService, deadManWatchdog, familyWatchdog });

server.on('request', app);

const scheme = useTls ? 'https' : 'http';
server.listen(env.port, '0.0.0.0', () => {
  console.log(
    `[SOS Backend] Listening on ${scheme}://0.0.0.0:${env.port} (TLS: ${useTls ? 'enabled' : 'dev-http'}, DemoAuth: ${env.allowDemoAuth ? 'enabled-dev' : 'disabled'}, TrustCircle: ${env.features.trustCircle ? 'enabled' : 'disabled'}, SosDrill: ${env.features.sosDrill ? 'enabled' : 'disabled'}, PostgreSQL: ${env.postgres.host}:${env.postgres.port}/${env.postgres.database})`,
  );
});
