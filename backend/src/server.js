import { env } from './config/env.js';
import { createTransportServer } from './config/tlsServer.js';
import { createPostgresDb } from './config/db.js';
import { createPostgresRepositories } from './repositories/index.js';
import { createRealtimeHub } from './realtime/socket.js';
import { createSecurityTelemetryService } from './services/securityTelemetryService.js';
import { createDeadManWatchdogService } from './services/deadManWatchdogService.js';
import { createFamilyWatchdogService } from './services/familyWatchdogService.js';
import { createApp } from './app.js';
import { createFcmService } from './services/fcmService.js';

// Xác minh chính sách TLS Fail-Closed ngay khi khởi động trước khi mở cổng mạng.
const { server, policy } = createTransportServer();

const db = createPostgresDb();
const repos = createPostgresRepositories(db);
// Schema Gia đình V2 nạp từ backend/sql/schema.sql (bản chính thức);
// server không tự migrate nữa, chỉ kiểm tra kết nối database lúc khởi động.
await repos.users.ping().catch((err) => {
  console.warn('[SOS Backend] PostgreSQL ping failed at startup:', err?.message ?? err);
});

let appHandler = null;
server.on('request', (req, res) => {
  if (appHandler) {
    appHandler(req, res);
  }
});

const telemetryProxy = {
  recordEvent: (...args) => telemetryService?.recordEvent?.(...args),
  emitSosAlert: (...args) => telemetryService?.emitSosAlert?.(...args),
};
const realtime = createRealtimeHub({
  server,
  repos,
  telemetry: telemetryProxy,
  enforceHttps: policy.trustProxyTls,
  trustProxySetting: policy.trustProxyPolicy ?? policy.trustProxySetting,
});
const telemetryService = createSecurityTelemetryService({ repos, realtime });
const fcmService = createFcmService({ users: repos.users });
const deadManWatchdog = createDeadManWatchdogService({
  fcmService,
  repos,
  realtime,
  telemetry: telemetryService,
});
deadManWatchdog.startWatchdog({ intervalMs: 15000, runImmediately: true });
const familyWatchdog = createFamilyWatchdogService({ repos, realtime, fcmService });
familyWatchdog.startWatchdog({ intervalMs: 30000 });
appHandler = createApp({
  fcmService,
  repos,
  realtime,
  telemetryService,
  deadManWatchdog,
  familyWatchdog,
  trustProxySetting: policy.trustProxyPolicy ?? policy.trustProxySetting,
  enforceHttps: policy.trustProxyTls,
});

const scheme = policy.useTls ? 'https' : 'http';
if (policy.mode === 'dev-http' && policy.isNonLoopbackDevBind) {
  console.warn(
    `[SECURITY WARNING] Backend is running in dev-http mode bound to non-loopback address "${policy.bindHost}". Do NOT expose this port outside a trusted local test environment.`,
  );
}
server.listen(env.port, policy.bindHost, () => {
  console.log(
    `[SOS Backend] Listening on ${scheme}://${policy.bindHost}:${env.port} (Env: ${policy.nodeEnv}, TLS: ${policy.mode}, DemoAuth: ${env.allowDemoAuth ? 'enabled-dev' : 'disabled'}, TrustCircle: ${env.features.trustCircle ? 'enabled' : 'disabled'}, SosDrill: ${env.features.sosDrill ? 'enabled' : 'disabled'}, PostgreSQL: ${env.postgres.host}:${env.postgres.port}/${env.postgres.database})`,
  );
});
