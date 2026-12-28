import 'dotenv/config';
import fs from 'node:fs';
import {
  compileTrustedProxyPolicy,
  isLoopbackBindAddress,
} from './proxyTrust.js';

const DEFAULT_ADMIN_EMAILS = ['admin@atbm.vn', 'm1@gmail.com'];
const VALID_NODE_ENVS = new Set(['production', 'development', 'test']);

let _prodDemoBlockedWarned = false;

export function parseCsvEmails(raw) {
  return String(raw ?? '')
    .split(',')
    .map((item) => item.trim().toLowerCase())
    .filter(Boolean);
}

export function parseCorsOrigins(raw) {
  return String(raw ?? '')
    .split(',')
    .map((item) => item.trim())
    .filter(Boolean);
}

export function getAdminEmails() {
  if (process.env.ADMIN_EMAILS !== undefined) {
    return parseCsvEmails(process.env.ADMIN_EMAILS);
  }
  return [...DEFAULT_ADMIN_EMAILS];
}

/**
 * Chuẩn hóa `NODE_ENV` theo nguyên tắc Fail-Closed:
 * - Nếu không đặt `NODE_ENV`: mặc định là `'production'` khi chạy server thật
 *   (chỉ mặc định `'test'` khi chạy trực tiếp trong tiến trình `node --test`).
 * - Chỉ chấp nhận 3 giá trị hợp lệ: `'production'`, `'development'`, `'test'`.
 *   Mọi giá trị viết sai (ví dụ `'prod'`, `'staging'`, `'dev'`) đều ném lỗi `INVALID_NODE_ENV`
 *   thay vì âm thầm rơi về chế độ development.
 */
export function resolveRuntimeEnv(
  rawNodeEnv = process.env.NODE_ENV,
  { isTestRunner = Boolean(process.env.NODE_TEST_CONTEXT) } = {},
) {
  const trimmed = String(rawNodeEnv ?? '').trim().toLowerCase();
  if (!trimmed) {
    return isTestRunner ? 'test' : 'production';
  }
  if (!VALID_NODE_ENVS.has(trimmed)) {
    const err = new Error(
      `[SECURITY] Unsupported NODE_ENV="${rawNodeEnv}". Allowed values are "production", "development", or "test".`,
    );
    err.code = 'INVALID_NODE_ENV';
    throw err;
  }
  return trimmed;
}

/**
 * Kiểm tra môi trường hiện tại có phải Production hay không (Fail-Closed):
 * Chỉ trả về `false` khi `NODE_ENV` là `'development'` hoặc `'test'` hợp lệ.
 * Mọi trường hợp thiếu `NODE_ENV` (ngoài `node --test`) hoặc cấu hình lạ đều coi là Production.
 */
export function isProductionRuntime(
  rawNodeEnv = process.env.NODE_ENV,
  options = {},
) {
  try {
    const resolved = resolveRuntimeEnv(rawNodeEnv, options);
    return resolved === 'production';
  } catch {
    return true;
  }
}

/**
 * Task 4.2 — Fail-Closed Demo Auth Lock:
 * - Mặc định TẮT (`false`) khi biến `ALLOW_DEMO_AUTH` không được đặt.
 * - Khi ở Production (kể cả khi quên đặt `NODE_ENV` ngoài test runner hoặc gõ sai `NODE_ENV`):
 *   TUYỆT ĐỐI cưỡng chế `false`, kể cả khi `ALLOW_DEMO_AUTH=true` bị cấu hình nhầm.
 */
export function isDemoAuthEnabled() {
  const isProd = isProductionRuntime();
  const rawFlag = String(process.env.ALLOW_DEMO_AUTH ?? '').trim().toLowerCase();

  if (isProd) {
    if (rawFlag === 'true' && !_prodDemoBlockedWarned) {
      _prodDemoBlockedWarned = true;
      console.warn(
        '[SECURITY] ALLOW_DEMO_AUTH=true detected in production runtime — FORCED OFF (Fail-Closed). All demo: tokens are strictly rejected.',
      );
    }
    return false;
  }

  return rawFlag === 'true';
}

/**
 * Task 4.2 — CORS Hardening:
 * - Khi ở Production và `CORS_ORIGINS` (hoặc `CORS_ORIGIN`) trống hoặc `*`,
 *   từ chối Fail-Closed (`false`), tuyệt đối không mở rộng wildcard `*` kèm credentials.
 * - Khi ở `development`/`test`, giữ tương thích dev cục bộ.
 */
export function resolveCorsOriginOption() {
  const isProd = isProductionRuntime();
  const rawOrigins = process.env.CORS_ORIGINS ?? process.env.CORS_ORIGIN ?? '';
  const origins = parseCorsOrigins(rawOrigins);

  if (isProd) {
    const explicit = origins.filter((origin) => origin !== '*');
    if (explicit.length === 0) {
      return false;
    }
    return (origin, callback) => {
      // Cho phép request không có Origin (app mobile native / curl / same-origin)
      if (!origin || explicit.includes(origin)) {
        return callback(null, true);
      }
      return callback(null, false);
    };
  }

  if (origins.length === 0 || origins.includes('*')) {
    return true;
  }
  return origins;
}

/**
 * Xác thực cấu hình `TRUST_PROXY` và trả về hàm kiểm tra peer hop-0 chuẩn cho Express.
 */
export function resolveTrustProxySetting(
  rawTrustProxy = process.env.TRUST_PROXY,
  rawBindHost = process.env.BIND_HOST,
) {
  const policy = compileTrustedProxyPolicy({
    rawTrustProxy,
    rawBindHost: rawBindHost || '127.0.0.1',
  });
  return policy.expressTrustFn;
}

/**
 * Giải quyết chính sách TLS & Bind Host Fail-Closed cho Backend:
 * 1. Kiểm định `NODE_ENV` chặt chẽ (mặc định `'production'` khi chạy server thật mà quên đặt `NODE_ENV`).
 * 2. Nếu khai báo `HTTPS_KEY_PATH` hoặc `HTTPS_CERT_PATH` (ở bất kỳ môi trường nào):
 *    Bắt buộc đủ cả hai file và đọc được; nếu thiếu/sai -> dừng Fail-Closed (`TLS_CONFIG_INVALID`).
 * 3. Nếu `nodeEnv === 'production'`:
 *    Bắt buộc chạy Direct TLS (`direct-tls`) HOẶC cấu hình Reverse Proxy TLS đáng tin cậy (`TRUST_PROXY_TLS=true`):
 *    - Cấm `*`, `true`, số hop (`1`), `uniquelocal`, `linklocal`, `0.0.0.0/0`, `::/0`.
 *    - Proxy cùng máy (`TRUST_PROXY=loopback`): bắt buộc `bindHost` là loopback (`127.0.0.1` / `::1`).
 *    - Proxy khác máy (`TRUST_PROXY=<IP hoặc CIDR hẹp>`): bắt buộc chỉ định rõ `BIND_HOST` và chỉ tin nguồn khớp IP/CIDR đó.
 * 4. Nếu `development` / `test` và không đặt biến TLS: cho phép `dev-http` để giữ nguyên demo cục bộ.
 */
export function resolveServerTransportPolicy(overrides = {}) {
  const hasExplicitNodeEnvOverride = Object.prototype.hasOwnProperty.call(
    overrides,
    'nodeEnv',
  );
  const rawNodeEnv = hasExplicitNodeEnvOverride
    ? overrides.nodeEnv
    : process.env.NODE_ENV;
  const isTestRunner =
    overrides.isTestRunner !== undefined
      ? Boolean(overrides.isTestRunner)
      : !hasExplicitNodeEnvOverride && Boolean(process.env.NODE_TEST_CONTEXT);

  const nodeEnv = resolveRuntimeEnv(rawNodeEnv, { isTestRunner });

  const keyPath = String(
    overrides.keyPath ??
      process.env.HTTPS_KEY_PATH ??
      process.env.TLS_KEY_PATH ??
      '',
  ).trim();
  const certPath = String(
    overrides.certPath ??
      process.env.HTTPS_CERT_PATH ??
      process.env.TLS_CERT_PATH ??
      '',
  ).trim();
  const caPath = String(
    overrides.caPath ??
      process.env.HTTPS_CA_PATH ??
      process.env.TLS_CA_PATH ??
      '',
  ).trim();
  const trustProxyTlsRaw =
    overrides.trustProxyTls ?? process.env.TRUST_PROXY_TLS ?? '';
  const trustProxyTls =
    String(trustProxyTlsRaw).trim().toLowerCase() === 'true';
  const rawBindHost =
    overrides.bindHost !== undefined ? overrides.bindHost : process.env.BIND_HOST;

  if (keyPath || certPath) {
    if (!keyPath || !certPath) {
      const err = new Error(
        '[SECURITY] Incomplete TLS configuration: both HTTPS_KEY_PATH and HTTPS_CERT_PATH must be provided (Fail-Closed; refusing HTTP downgrade).',
      );
      err.code = 'TLS_CONFIG_INVALID';
      throw err;
    }
    if (!fs.existsSync(keyPath) || !fs.existsSync(certPath)) {
      const err = new Error(
        `[SECURITY] TLS key or certificate file does not exist (keyExists=${fs.existsSync(keyPath)}, certExists=${fs.existsSync(certPath)}). Refusing to downgrade to cleartext HTTP.`,
      );
      err.code = 'TLS_CONFIG_INVALID';
      throw err;
    }
    if (caPath && !fs.existsSync(caPath)) {
      const err = new Error(
        '[SECURITY] Configured HTTPS_CA_PATH file does not exist.',
      );
      err.code = 'TLS_CONFIG_INVALID';
      throw err;
    }
    const resolvedBindHost = String(rawBindHost ?? '').trim() || '0.0.0.0';
    return {
      nodeEnv,
      mode: 'direct-tls',
      useTls: true,
      trustProxyTls: false,
      trustProxySetting: false,
      trustProxyPolicy: null,
      enforceHttpsRequests: true,
      bindHost: resolvedBindHost,
      keyPath,
      certPath,
      caPath: caPath || null,
    };
  }

  if (nodeEnv === 'production') {
    if (!trustProxyTls) {
      const err = new Error(
        '[SECURITY] Production transport Fail-Closed: NODE_ENV=production requires either direct TLS (HTTPS_KEY_PATH + HTTPS_CERT_PATH) or an explicitly trusted TLS reverse proxy (TRUST_PROXY_TLS=true with TRUST_PROXY=loopback|<proxy_ip>|<narrow_cidr>).',
      );
      err.code = 'PRODUCTION_TLS_REQUIRED';
      throw err;
    }
    const proxyPolicy = compileTrustedProxyPolicy({
      rawTrustProxy:
        overrides.trustProxy !== undefined
          ? overrides.trustProxy
          : process.env.TRUST_PROXY,
      rawBindHost,
    });
    return {
      nodeEnv,
      mode: 'reverse-proxy-tls',
      useTls: false,
      trustProxyTls: true,
      trustProxySetting: proxyPolicy.expressTrustFn,
      trustProxyPolicy: proxyPolicy,
      enforceHttpsRequests: true,
      bindHost: proxyPolicy.bindHost,
      keyPath: '',
      certPath: '',
      caPath: null,
    };
  }

  if (trustProxyTls) {
    const proxyPolicy = compileTrustedProxyPolicy({
      rawTrustProxy:
        overrides.trustProxy !== undefined
          ? overrides.trustProxy
          : process.env.TRUST_PROXY,
      rawBindHost,
    });
    return {
      nodeEnv,
      mode: 'reverse-proxy-tls',
      useTls: false,
      trustProxyTls: true,
      trustProxySetting: proxyPolicy.expressTrustFn,
      trustProxyPolicy: proxyPolicy,
      enforceHttpsRequests: true,
      bindHost: proxyPolicy.bindHost,
      keyPath: '',
      certPath: '',
      caPath: null,
    };
  }

  const devBindHost = String(rawBindHost ?? '').trim() || '127.0.0.1';
  return {
    nodeEnv,
    mode: 'dev-http',
    useTls: false,
    trustProxyTls: false,
    trustProxySetting: false,
    trustProxyPolicy: null,
    enforceHttpsRequests: false,
    bindHost: devBindHost,
    isNonLoopbackDevBind: !isLoopbackBindAddress(devBindHost),
    keyPath: '',
    certPath: '',
    caPath: null,
  };
}

export function isTrustCircleEnabled() {
  return String(process.env.ENABLE_TRUST_CIRCLE ?? '').trim().toLowerCase() === 'true';
}

export function isSosDrillEnabled() {
  return String(process.env.ENABLE_SOS_DRILL ?? '').trim().toLowerCase() === 'true';
}

export const env = {
  get nodeEnv() {
    return resolveRuntimeEnv();
  },
  get port() {
    return Number(process.env.PORT ?? 3000);
  },
  get bindHost() {
    return process.env.BIND_HOST ?? '';
  },
  get corsOrigin() {
    return process.env.CORS_ORIGINS ?? process.env.CORS_ORIGIN ?? '';
  },
  get adminEmails() {
    return getAdminEmails();
  },
  get allowDemoAuth() {
    return isDemoAuthEnabled();
  },
  features: {
    get trustCircle() {
      return isTrustCircleEnabled();
    },
    get sosDrill() {
      return isSosDrillEnabled();
    },
  },
  tls: {
    get keyPath() {
      return process.env.HTTPS_KEY_PATH ?? process.env.TLS_KEY_PATH ?? '';
    },
    get certPath() {
      return process.env.HTTPS_CERT_PATH ?? process.env.TLS_CERT_PATH ?? '';
    },
    get caPath() {
      return process.env.HTTPS_CA_PATH ?? process.env.TLS_CA_PATH ?? '';
    },
    get trustProxyTls() {
      return String(process.env.TRUST_PROXY_TLS ?? '').trim().toLowerCase() === 'true';
    },
    get trustProxy() {
      return process.env.TRUST_PROXY ?? '';
    },
  },
  postgres: {
    connectionString: process.env.DATABASE_URL ?? '',
    host: process.env.PGHOST ?? '127.0.0.1',
    port: Number(process.env.PGPORT ?? 5432),
    database: process.env.PGDATABASE ?? 'sos_safe_family',
    user: process.env.PGUSER ?? 'postgres',
    password: process.env.PGPASSWORD ?? '',
  },
  firebaseProjectId: process.env.FIREBASE_PROJECT_ID ?? 'sos-safe-family',
  firebaseServiceAccountPath:
    process.env.FIREBASE_SERVICE_ACCOUNT_PATH ??
    process.env.GOOGLE_APPLICATION_CREDENTIALS ??
    '',
};
