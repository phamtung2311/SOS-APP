import 'dotenv/config';

const DEFAULT_ADMIN_EMAILS = ['admin@atbm.vn', 'm1@gmail.com'];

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
 * Task 4.2 — Fail-Closed Demo Auth Lock:
 * - Mặc định TẮT (`false`) khi biến `ALLOW_DEMO_AUTH` không được đặt.
 * - Khi `NODE_ENV === 'production'`: TUYỆT ĐỐI cưỡng chế `false`, kể cả khi
 *   `ALLOW_DEMO_AUTH=true` bị cấu hình nhầm, kèm cảnh báo bảo mật rõ ràng.
 */
export function isDemoAuthEnabled() {
  const nodeEnv = String(process.env.NODE_ENV ?? 'development').trim().toLowerCase();
  const rawFlag = String(process.env.ALLOW_DEMO_AUTH ?? '').trim().toLowerCase();

  if (nodeEnv === 'production') {
    if (rawFlag === 'true' && !_prodDemoBlockedWarned) {
      _prodDemoBlockedWarned = true;
      console.warn(
        '[SECURITY] ALLOW_DEMO_AUTH=true detected while NODE_ENV=production — FORCED OFF (Fail-Closed). All demo: tokens are strictly rejected.',
      );
    }
    return false;
  }

  return rawFlag === 'true';
}

/**
 * Task 4.2 — CORS Hardening:
 * - Khi `NODE_ENV === 'production'` và `CORS_ORIGINS` (hoặc `CORS_ORIGIN`) trống hoặc `*`,
 *   từ chối Fail-Closed (`false`), tuyệt đối không mở rộng wildcard `*` kèm credentials.
 * - Khi ở `development`/`test`, giữ tương thích dev cục bộ.
 */
export function resolveCorsOriginOption() {
  const nodeEnv = String(process.env.NODE_ENV ?? 'development').trim().toLowerCase();
  const rawOrigins = process.env.CORS_ORIGINS ?? process.env.CORS_ORIGIN ?? '';
  const origins = parseCorsOrigins(rawOrigins);

  if (nodeEnv === 'production') {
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
 * Cấu hình bật/tắt tập trung các tính năng mở rộng ngoài phạm vi sản phẩm hiện tại.
 * Mặc định TẮT (`false`) để tinh gọn ứng dụng tập trung vào gia đình;
 * có thể kích hoạt lại sau này bằng biến môi trường:
 * - `ENABLE_TRUST_CIRCLE=true`
 * - `ENABLE_SOS_DRILL=true`
 */
export function isTrustCircleEnabled() {
  return String(process.env.ENABLE_TRUST_CIRCLE ?? '').trim().toLowerCase() === 'true';
}

export function isSosDrillEnabled() {
  return String(process.env.ENABLE_SOS_DRILL ?? '').trim().toLowerCase() === 'true';
}

export const env = {
  nodeEnv: process.env.NODE_ENV ?? 'development',
  port: Number(process.env.PORT ?? 3000),
  corsOrigin: process.env.CORS_ORIGINS ?? process.env.CORS_ORIGIN ?? '',
  adminEmails: getAdminEmails(),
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
    keyPath: process.env.HTTPS_KEY_PATH ?? process.env.TLS_KEY_PATH ?? '',
    certPath: process.env.HTTPS_CERT_PATH ?? process.env.TLS_CERT_PATH ?? '',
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
