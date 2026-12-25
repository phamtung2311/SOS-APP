import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import pg from 'pg';
import { env } from '../src/config/env.js';

const { Client } = pg;
const __dirname = path.dirname(fileURLToPath(import.meta.url));
const schemaPath = path.resolve(__dirname, '../sql/schema.sql');
const migrationsDir = path.resolve(__dirname, '../sql/migrations');

async function main() {
  const schemaSql = fs.readFileSync(schemaPath, 'utf8');

  if (!env.postgres.connectionString) {
    const adminClient = new Client({
      host: env.postgres.host,
      port: env.postgres.port,
      database: 'postgres',
      user: env.postgres.user,
      password: env.postgres.password,
    });
    await adminClient.connect();
    try {
      const dbName = env.postgres.database;
      if (!/^[a-zA-Z0-9_]+$/.test(dbName)) {
        throw new Error(`Invalid PGDATABASE identifier: ${dbName}`);
      }
      const exists = await adminClient.query(
        'SELECT 1 FROM pg_database WHERE datname = $1',
        [dbName],
      );
      if (exists.rowCount === 0) {
        await adminClient.query(`CREATE DATABASE "${dbName}"`);
        console.log(`[db:init] Created database "${dbName}"`);
      } else {
        console.log(`[db:init] Database "${dbName}" already exists`);
      }
    } finally {
      await adminClient.end();
    }
  }

  const targetClient = new Client(
    env.postgres.connectionString
      ? { connectionString: env.postgres.connectionString }
      : {
          host: env.postgres.host,
          port: env.postgres.port,
          database: env.postgres.database,
          user: env.postgres.user,
          password: env.postgres.password,
        },
  );
  await targetClient.connect();
  try {
    await targetClient.query(schemaSql);
    if (fs.existsSync(migrationsDir)) {
      const migrationFiles = fs
        .readdirSync(migrationsDir)
        .filter((f) => f.endsWith('.sql'))
        .sort();
      for (const file of migrationFiles) {
        const sql = fs.readFileSync(path.join(migrationsDir, file), 'utf8');
        await targetClient.query(sql);
        console.log(`[db:init] Applied migration: ${file}`);
      }
    }
    const tables = await targetClient.query(
      `SELECT tablename FROM pg_tables WHERE schemaname = 'public' ORDER BY tablename`,
    );
    console.log(
      `[db:init] Schema applied successfully (${tables.rowCount} tables): ${tables.rows.map((r) => r.tablename).join(', ')}`,
    );
  } finally {
    await targetClient.end();
  }
}

main().catch((err) => {
  console.error('[db:init] Failed:', err.message);
  process.exit(1);
});
