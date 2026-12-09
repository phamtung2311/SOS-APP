import pg from 'pg';
import { env } from './env.js';

const { Pool } = pg;

let _pool = null;

export function getPool() {
  if (!_pool) {
    _pool = new Pool(
      env.postgres.connectionString
        ? {
            connectionString: env.postgres.connectionString,
            max: 10,
          }
        : {
            host: env.postgres.host,
            port: env.postgres.port,
            database: env.postgres.database,
            user: env.postgres.user,
            password: env.postgres.password,
            max: 10,
          },
    );
  }
  return _pool;
}

export function createPostgresDb(customPool) {
  const activePool = customPool ?? getPool();
  return {
    async query(sql, params = []) {
      const result = await activePool.query(sql, params);
      return result.rows;
    },
    async withTransaction(fn) {
      const client = await activePool.connect();
      try {
        await client.query('BEGIN');
        const tx = {
          async query(sql, params = []) {
            const result = await client.query(sql, params);
            return result.rows;
          },
        };
        const result = await fn(tx);
        await client.query('COMMIT');
        return result;
      } catch (err) {
        await client.query('ROLLBACK');
        throw err;
      } finally {
        client.release();
      }
    },
    async ping() {
      await activePool.query('SELECT 1');
      return true;
    },
    async close() {
      await activePool.end();
    },
  };
}

export const query = (sql, params = []) => getPool().query(sql, params);
