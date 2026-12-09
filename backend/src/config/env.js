import 'dotenv/config';

export const env = {
  nodeEnv: process.env.NODE_ENV ?? 'development',
  port: Number(process.env.PORT ?? 3000),
  corsOrigin: process.env.CORS_ORIGIN ?? '*',
  tls: {
    keyPath: process.env.TLS_KEY_PATH ?? '',
    certPath: process.env.TLS_CERT_PATH ?? '',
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
