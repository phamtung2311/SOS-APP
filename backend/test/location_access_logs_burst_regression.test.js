import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { createPostgresRepositories } from '../src/repositories/postgresRepositories.js';
import { makeFamily } from './helpers/family.js';

test('R4.7 Regression: concurrent 10x burst within 60s dedupe window must create only 1 access log row (Memory)', async () => {
  const repos = createMemoryRepositories();
  const family = await makeFamily(repos, 'parent_uid', ['child_uid']);
  await repos.users.upsertProfile('parent_uid', { displayName: 'Mẹ Lan' });
  await repos.users.upsertProfile('child_uid', { displayName: 'Bé Minh' });

  await Promise.all(
    Array.from({ length: 10 }, () =>
      repos.locationAccessLogs.recordAccess({
        familyId: family.id,
        viewerUid: 'parent_uid',
        subjectUid: 'child_uid',
        accessType: 'map_view',
      }),
    ),
  );

  const logs = await repos.locationAccessLogs.listForSubject('child_uid');
  assert.equal(logs.length, 1, `Expected 1 deduplicated row, got ${logs.length}`);
});

test('R4.7 Regression: concurrent 10x HTTP POST burst within 60s dedupe window must create only 1 access log row (Postgres async RTT)', async () => {
  const logsStore = [];
  let txQueue = Promise.resolve();
  const asyncPgDb = {
    async query(sql, params = []) {
      await new Promise((r) => setTimeout(r, 5));
      const norm = sql.replace(/\s+/g, ' ').trim();
      if (/FROM family_members a INNER JOIN family_members b ON b\.family_id = a\.family_id/i.test(norm)) {
        return [{ family_id: 'fam_pg_burst', a_role: 'head', b_role: 'child' }];
      }
      if (/FROM location_access_logs l .* WHERE l\.viewer_uid = \$1/i.test(norm)) {
        const [viewerUid, subjectUid, accessType, sinceIso] = params;
        const sinceMs = new Date(sinceIso).getTime();
        const hit = logsStore.find(
          (l) =>
            l.viewer_uid === viewerUid &&
            l.subject_uid === subjectUid &&
            l.access_type === accessType &&
            new Date(l.created_at).getTime() >= sinceMs,
        );
        return hit ? [hit] : [];
      }
      if (/^INSERT INTO location_access_logs/i.test(norm)) {
        const [logId, familyId, viewerUid, subjectUid, accessType, createdAtIso] = params;
        const row = {
          log_id: logId,
          family_id: familyId,
          viewer_uid: viewerUid,
          subject_uid: subjectUid,
          access_type: accessType,
          created_at: createdAtIso,
          viewer_name: 'Mẹ Lan',
          viewer_photo_url: null,
          viewer_db_role: 'head',
          family_relation: 'me',
          relation_label: 'Mẹ',
        };
        logsStore.push(row);
        return [row];
      }
      if (/FROM location_access_logs l .* WHERE l\.log_id = \$1/i.test(norm)) {
        return logsStore.filter((l) => l.log_id === params[0]);
      }
      if (/FROM location_access_logs l .* WHERE l\.subject_uid = \$1/i.test(norm)) {
        return logsStore.filter((l) => l.subject_uid === params[0]);
      }
      return [];
    },
    async withTransaction(fn) {
      const exec = txQueue.then(() => fn({ query: this.query.bind(this) }));
      txQueue = exec.catch(() => undefined);
      return exec;
    },
  };

  const repos = createPostgresRepositories(asyncPgDb);
  const app = createApp({
    repos,
    tokenVerifier: async (token) => {
      if (token === 'parent') return { uid: 'parent_uid', name: 'Mẹ Lan' };
      if (token === 'child') return { uid: 'child_uid', name: 'Bé Minh' };
      throw new Error('INVALID_TOKEN');
    },
    enableRateLimit: false,
  });

  const server = http.createServer(app);
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();

  try {
    const responses = await Promise.all(
      Array.from({ length: 10 }, () =>
        fetch(`http://127.0.0.1:${port}/api/locations/child_uid/access-log`, {
          method: 'POST',
          headers: {
            Authorization: 'Bearer parent',
            'Content-Type': 'application/json',
          },
          body: JSON.stringify({ familyId: 'fam_pg_burst', accessType: 'map_view' }),
        }),
      ),
    );
    assert.ok(responses.every((r) => r.status === 201));
    assert.equal(logsStore.length, 1, `Expected 1 deduplicated row, got ${logsStore.length}`);
  } finally {
    server.close();
  }
});
