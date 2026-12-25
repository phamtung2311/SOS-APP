import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import request from 'supertest';
import { createApp } from '../src/app.js';
import { createMemoryRepositories } from '../src/repositories/memoryRepositories.js';
import { createPostgresRepositories } from '../src/repositories/postgresRepositories.js';
import { createDeadManWatchdogService } from '../src/services/deadManWatchdogService.js';
import { createSecurityTelemetryService } from '../src/services/securityTelemetryService.js';
import { makeFamily } from './helpers/family.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));

function makeFakeVerifier() {
  return async (token) => {
    if (token === 'alice-token') {
      return { uid: 'alice_uid', email: 'alice@family.vn', name: 'Alice Nguyen' };
    }
    if (token === 'bob-token') {
      return { uid: 'bob_uid', email: 'bob@family.vn', name: 'Bob Tran' };
    }
    throw new Error('INVALID_TOKEN');
  };
}

/**
 * Stateful persisted PostgreSQL-like store simulating disk persistence across restarts,
 * transactions (BEGIN/COMMIT/ROLLBACK/SAVEPOINT), row locks, and partial unique indexes.
 */
function createPersistedFakePostgresDb() {
  const store = {
    users: new Map(),
    families: new Map(),
    family_members: new Map(),
    family_chats: new Map(),
    dead_man_switches: new Map(),
    sos_events: new Map(),
    sos_evidence_ledger: new Map(),
    family_alerts: new Map(),
    security_events: new Map(),
  };

  function cloneStore() {
    const snap = {};
    for (const [k, map] of Object.entries(store)) {
      snap[k] = new Map([...map.entries()].map(([id, row]) => [id, structuredClone(row)]));
    }
    return snap;
  }

  function restoreStore(snap) {
    for (const [k, map] of Object.entries(snap)) {
      store[k] = map;
    }
  }

  let txQueue = Promise.resolve();

  function runQuery(sql, params = []) {
    const normalized = sql.replace(/\s+/g, ' ').trim();

    if (/^(BEGIN|COMMIT|ROLLBACK|SAVEPOINT|RELEASE SAVEPOINT|ROLLBACK TO SAVEPOINT)/i.test(normalized)) {
      return [];
    }
    if (/^SELECT 1$/i.test(normalized)) {
      return [{ '?column?': 1 }];
    }

    // Users
    if (/^INSERT INTO users/i.test(normalized)) {
      const [uid, email, displayName] = params;
      const existing = store.users.get(uid);
      if (!existing) {
        store.users.set(uid, {
          uid,
          email: email ?? null,
          display_name: displayName ?? 'Người dùng',
          photo_url: null,
          public_key: null,
          public_key_fingerprint: null,
          keystore_protected: true,
          role: 'user',
          account_status: 'active',
          created_at: new Date().toISOString(),
          updated_at: new Date().toISOString(),
        });
      } else {
        if (!existing.email && email) existing.email = email;
        if (existing.display_name === 'Người dùng' && displayName) {
          existing.display_name = displayName;
        }
      }
      return [structuredClone(store.users.get(uid))];
    }
    if (/^SELECT uid FROM users WHERE uid = \$1/i.test(normalized)) {
      const u = store.users.get(params[0]);
      return u ? [{ uid: u.uid }] : [];
    }
    if (/^SELECT display_name, email FROM users WHERE uid = \$1/i.test(normalized)) {
      const u = store.users.get(params[0]);
      return u ? [{ display_name: u.display_name, email: u.email }] : [];
    }
    if (/FROM users u WHERE u\.uid = \$1/i.test(normalized)) {
      const u = store.users.get(params[0]);
      return u ? [structuredClone(u)] : [];
    }

    // Families & members (matching familyPostgres.js queries)
    if (/^SELECT family_id FROM family_members WHERE family_id = \$1 AND user_uid = \$2 AND status = 'active'/i.test(normalized)) {
      const [familyId, uid] = params;
      const hit = [...store.family_members.values()].find(
        (m) => m.family_id === familyId && m.user_uid === uid && m.status === 'active',
      );
      return hit ? [{ family_id: hit.family_id }] : [];
    }
    if (/^SELECT family_id FROM family_members WHERE user_uid = \$1 AND status = 'active'/i.test(normalized)) {
      const uid = params[0];
      const matches = [...store.family_members.values()]
        .filter((m) => m.user_uid === uid && m.status === 'active');
      return matches.map((m) => ({ family_id: m.family_id }));
    }
    if (/^SELECT DISTINCT b\.user_uid FROM family_members a/i.test(normalized)) {
      const uid = params[0];
      const myFamilies = new Set(
        [...store.family_members.values()]
          .filter((m) => m.user_uid === uid && m.status === 'active')
          .map((m) => m.family_id),
      );
      const co = new Set();
      for (const m of store.family_members.values()) {
        if (myFamilies.has(m.family_id) && m.status === 'active' && m.user_uid !== uid) {
          co.add(m.user_uid);
        }
      }
      return [...co].map((u) => ({ user_uid: u }));
    }
    if (/FROM family_members fm .* WHERE fm\.family_id = \$1 AND fm\.status = 'active'/i.test(normalized)) {
      return [...store.family_members.values()]
        .filter((m) => m.family_id === params[0] && m.status === 'active')
        .map((m) => {
          const u = store.users.get(m.user_uid) ?? {};
          return { ...m, display_name: u.display_name ?? 'Thành viên', email: u.email ?? '' };
        });
    }
    if (/^SELECT MAX\(fm\.ghost_until\)/i.test(normalized) || /FROM family_members WHERE user_uid = \$1/i.test(normalized)) {
      return [];
    }
    if (/^SELECT fcm_token/i.test(normalized) || /^SELECT uid, fcm_token/i.test(normalized)) {
      return [];
    }

    // dead_man_switches
    if (/^UPDATE dead_man_switches SET status = 'cancelled'.*WHERE user_id = \$1 AND status = 'armed'/i.test(normalized)) {
      const now = new Date().toISOString();
      for (const row of store.dead_man_switches.values()) {
        if (row.user_id === params[0] && row.status === 'armed') {
          row.status = 'cancelled';
          row.resolved_at = now;
          row.updated_at = now;
        }
      }
      return [];
    }
    if (/^INSERT INTO dead_man_switches/i.test(normalized)) {
      const [
        id, familyId, userId, durationSec, gracePeriodSec,
        expiresAt, encryptedLocation, encryptedNote, recipientKeysJson,
      ] = params;
      // Enforce idx_dms_one_armed_per_user
      for (const row of store.dead_man_switches.values()) {
        if (row.user_id === userId && row.status === 'armed') {
          const err = new Error('duplicate key value violates unique constraint "idx_dms_one_armed_per_user"');
          err.code = '23505';
          throw err;
        }
      }
      const now = new Date().toISOString();
      const row = {
        id,
        family_id: familyId,
        user_id: userId,
        status: 'armed',
        duration_sec: durationSec,
        grace_period_sec: gracePeriodSec,
        expires_at: expiresAt,
        last_heartbeat_at: null,
        encrypted_location: encryptedLocation,
        encrypted_note: encryptedNote,
        recipient_keys_json: JSON.parse(recipientKeysJson),
        triggered_sos_id: null,
        created_at: now,
        updated_at: now,
        resolved_at: null,
      };
      store.dead_man_switches.set(id, row);
      return [structuredClone(row)];
    }
    if (/^SELECT \* FROM dead_man_switches WHERE id = \$1/i.test(normalized)) {
      const row = store.dead_man_switches.get(params[0]);
      return row ? [structuredClone(row)] : [];
    }
    if (/^SELECT \* FROM dead_man_switches WHERE user_id = \$1 AND status = 'armed'/i.test(normalized)) {
      const rows = [...store.dead_man_switches.values()]
        .filter((r) => r.user_id === params[0] && r.status === 'armed')
        .sort((a, b) => b.created_at.localeCompare(a.created_at));
      return rows.length ? [structuredClone(rows[0])] : [];
    }
    if (/^UPDATE dead_man_switches SET encrypted_location = COALESCE/i.test(normalized)) {
      const [id, encLoc, encNote, recKeysJson] = params;
      const row = store.dead_man_switches.get(id);
      if (!row || row.status !== 'armed') return [];
      if (encLoc !== null) row.encrypted_location = encLoc;
      if (encNote !== null) row.encrypted_note = encNote;
      if (recKeysJson !== null) row.recipient_keys_json = JSON.parse(recKeysJson);
      const now = new Date().toISOString();
      row.last_heartbeat_at = now;
      row.updated_at = now;
      return [structuredClone(row)];
    }
    if (/^UPDATE dead_man_switches SET status = 'triggered'/i.test(normalized)) {
      const row = store.dead_man_switches.get(params[0]);
      if (!row || row.status !== 'armed') return [];
      const now = new Date().toISOString();
      row.status = 'triggered';
      row.resolved_at = row.resolved_at ?? now;
      row.updated_at = now;
      return [structuredClone(row)];
    }
    if (/^UPDATE dead_man_switches SET triggered_sos_id = \$2/i.test(normalized)) {
      const [id, sosId] = params;
      const row = store.dead_man_switches.get(id);
      if (!row) return [];
      const now = new Date().toISOString();
      row.triggered_sos_id = sosId;
      row.resolved_at = row.resolved_at ?? now;
      row.updated_at = now;
      return [structuredClone(row)];
    }
    if (/^SELECT \* FROM dead_man_switches WHERE status = 'armed' AND expires_at <= \$1/i.test(normalized)) {
      const cutoff = new Date(params[0]).getTime();
      const limit = Number(params[1] ?? 100);
      return [...store.dead_man_switches.values()]
        .filter((r) => r.status === 'armed' && new Date(r.expires_at).getTime() <= cutoff)
        .sort((a, b) => new Date(a.expires_at).getTime() - new Date(b.expires_at).getTime())
        .slice(0, limit)
        .map((r) => structuredClone(r));
    }
    if (/^SELECT \* FROM dead_man_switches WHERE status = 'triggered' AND triggered_sos_id IS NULL/i.test(normalized)) {
      const limit = Number(params[0] ?? 100);
      return [...store.dead_man_switches.values()]
        .filter((r) => r.status === 'triggered' && !r.triggered_sos_id)
        .sort((a, b) => a.updated_at.localeCompare(b.updated_at))
        .slice(0, limit)
        .map((r) => structuredClone(r));
    }

    // sos_events
    if (/^SELECT s\.\*, u\.display_name AS sender_name, u\.email AS sender_email FROM sos_events s/i.test(normalized)) {
      if (normalized.includes('WHERE s.sender_uid = $1 AND s.nonce = $2')) {
        const [senderUid, nonce] = params;
        const found = [...store.sos_events.values()].find(
          (s) => s.sender_uid === senderUid && s.nonce === nonce,
        );
        if (!found) return [];
        const u = store.users.get(found.sender_uid);
        return [{ ...structuredClone(found), sender_name: u?.display_name ?? 'Thành viên', sender_email: u?.email ?? null }];
      }
      if (normalized.includes('WHERE (s.sender_uid = $1 AND s.nonce = $2) OR s.sos_id = $3')) {
        const [senderUid, nonce, sosId] = params;
        const found = [...store.sos_events.values()].find(
          (s) => (s.sender_uid === senderUid && nonce && s.nonce === nonce) || s.sos_id === sosId,
        );
        if (!found) return [];
        const u = store.users.get(found.sender_uid);
        return [{ ...structuredClone(found), sender_name: u?.display_name ?? 'Thành viên', sender_email: u?.email ?? null }];
      }
      if (normalized.includes('WHERE s.sos_id = $1')) {
        const found = store.sos_events.get(params[0]);
        if (!found) return [];
        const u = store.users.get(found.sender_uid);
        return [{ ...structuredClone(found), sender_name: u?.display_name ?? 'Thành viên', sender_email: u?.email ?? null }];
      }
    }
    if (/^INSERT INTO sos_events/i.test(normalized)) {
      const [
        sosId, familyId, senderUid, status, triggerSource,
        encryptedEvent, encryptedLocation, encryptedAudio,
        audioDurationSec, audioMimeType, nonce, sessionKeyId, recipientKeysJson,
      ] = params;
      if (store.sos_events.has(sosId)) {
        const err = new Error('duplicate sos_id');
        err.code = '23505';
        throw err;
      }
      if (nonce) {
        for (const existing of store.sos_events.values()) {
          if (existing.sender_uid === senderUid && existing.nonce === nonce) {
            const err = new Error('duplicate key value violates unique constraint "idx_sos_sender_nonce_unique"');
            err.code = '23505';
            throw err;
          }
        }
      }
      const now = new Date().toISOString();
      const row = {
        sos_id: sosId,
        family_id: familyId,
        sender_uid: senderUid,
        status,
        trigger_source: triggerSource,
        encrypted_event: encryptedEvent,
        encrypted_location: encryptedLocation,
        encrypted_audio: encryptedAudio,
        audio_duration_sec: audioDurationSec,
        audio_mime_type: audioMimeType,
        nonce,
        session_key_id: sessionKeyId,
        recipient_keys_json: JSON.parse(recipientKeysJson),
        created_at: now,
        updated_at: now,
        resolved_at: null,
      };
      store.sos_events.set(sosId, row);
      return [structuredClone(row)];
    }

    // evidence_ledger & security_events & family_alerts
    if (/^SELECT \* FROM sos_evidence_ledger WHERE sos_id = \$1 ORDER BY seq DESC LIMIT 1/i.test(normalized)) {
      const list = [...store.sos_evidence_ledger.values()]
        .filter((e) => e.sos_id === params[0])
        .sort((a, b) => b.seq - a.seq);
      return list.length ? [structuredClone(list[0])] : [];
    }
    if (/^INSERT INTO sos_evidence_ledger/i.test(normalized)) {
      const row = {
        id: params[0], sos_id: params[1], seq: params[2], event_type: params[3],
        sender_uid: params[4], device_id: params[5], captured_at: params[6],
        payload_hash: params[7], prev_hash: params[8], entry_hash: params[9],
        signature: params[10], signer_type: params[11],
        signing_public_key_spki: params[12], signing_key_fingerprint: params[13],
        created_at: new Date().toISOString(),
      };
      store.sos_evidence_ledger.set(row.id, row);
      return [structuredClone(row)];
    }
    if (/^INSERT INTO security_events/i.test(normalized)) {
      const row = {
        event_id: params[0], family_id: params[1], uid: params[2], device_id: params[3],
        event_type: params[4], severity: params[5], ip_address: params[6],
        metadata_json: JSON.parse(params[7]), created_at: new Date().toISOString(),
      };
      store.security_events.set(row.event_id, row);
      return [structuredClone(row)];
    }
    if (/^INSERT INTO family_alerts/i.test(normalized)) {
      const row = { alert_id: params[0], family_id: params[1], subject_uid: params[2], alert_type: params[3] };
      store.family_alerts.set(row.alert_id, row);
      return [row];
    }

    return [];
  }

  return {
    store,
    seedFamily(familyId, members) {
      store.families.set(familyId, { family_id: familyId, family_name: 'Gia đình Test', is_active: true });
      for (const m of members) {
        store.users.set(m.uid, {
          uid: m.uid,
          email: `${m.uid}@family.vn`,
          display_name: m.name ?? m.uid,
          role: 'user',
          account_status: 'active',
          keystore_protected: true,
          created_at: new Date().toISOString(),
          updated_at: new Date().toISOString(),
        });
        store.family_members.set(`${familyId}:${m.uid}`, {
          family_id: familyId,
          user_uid: m.uid,
          family_role: m.role ?? 'parent',
          status: 'active',
        });
      }
    },
    async query(sql, params = []) {
      return runQuery(sql, params);
    },
    async withTransaction(fn) {
      const exec = txQueue.then(async () => {
        const snapshot = cloneStore();
        let savepoints = [];
        const tx = {
          async query(sql, params = []) {
            const norm = sql.replace(/\s+/g, ' ').trim();
            if (/^SAVEPOINT\s+(\w+)/i.test(norm)) {
              const name = norm.match(/^SAVEPOINT\s+(\w+)/i)[1];
              savepoints.push({ name, snapshot: cloneStore() });
              return [];
            }
            if (/^ROLLBACK TO SAVEPOINT\s+(\w+)/i.test(norm)) {
              const name = norm.match(/^ROLLBACK TO SAVEPOINT\s+(\w+)/i)[1];
              const idx = savepoints.findLastIndex((s) => s.name === name);
              if (idx >= 0) {
                restoreStore(savepoints[idx].snapshot);
                savepoints = savepoints.slice(0, idx + 1);
              }
              return [];
            }
            if (/^RELEASE SAVEPOINT\s+(\w+)/i.test(norm)) {
              const name = norm.match(/^RELEASE SAVEPOINT\s+(\w+)/i)[1];
              const idx = savepoints.findLastIndex((s) => s.name === name);
              if (idx >= 0) savepoints.splice(idx, 1);
              return [];
            }
            return runQuery(sql, params);
          },
        };
        try {
          return await fn(tx);
        } catch (err) {
          restoreStore(snapshot);
          throw err;
        }
      });
      txQueue = exec.catch(() => undefined);
      return exec;
    },
    async ping() {
      return true;
    },
  };
}

test('Schema & migration 002 define last_heartbeat_at and DMS hardening partial indexes idempotently', () => {
  const schemaPath = path.resolve(__dirname, '../sql/schema.sql');
  const migrationPath = path.resolve(__dirname, '../sql/migrations/002_safety_suite.sql');
  const schemaSql = fs.readFileSync(schemaPath, 'utf8');
  const migrationSql = fs.readFileSync(migrationPath, 'utf8');

  for (const sql of [schemaSql, migrationSql]) {
    assert.match(sql, /last_heartbeat_at\s+TIMESTAMPTZ\s+NULL/i);
    assert.match(sql, /idx_dms_one_armed_per_user/i);
    assert.match(sql, /idx_dms_orphaned_triggered/i);
  }
  assert.match(migrationSql, /ADD COLUMN IF NOT EXISTS last_heartbeat_at/i);
  assert.match(migrationSql, /CREATE UNIQUE INDEX IF NOT EXISTS idx_dms_one_armed_per_user/i);
  assert.match(migrationSql, /CREATE INDEX IF NOT EXISTS idx_dms_orphaned_triggered/i);
});

test('DMS persists across simulated server restart and triggers SOS immediately on boot when expired', async () => {
  const persistedDb = createPersistedFakePostgresDb();
  persistedDb.seedFamily('fam_restart_1', [
    { uid: 'alice_uid', name: 'Alice Nguyen', role: 'parent' },
    { uid: 'bob_uid', name: 'Bob Tran', role: 'parent' },
  ]);

  // --- Boot 1: Arm timer + send heartbeat updating pre-deposited ciphertext ---
  const repos1 = createPostgresRepositories(persistedDb);
  const app1 = createApp({
    repos: repos1,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });

  const armRes = await request(app1)
    .post('/api/dead-man-switches')
    .set('Authorization', 'Bearer alice-token')
    .send({
      id: 'dms_restart_timer_1',
      durationSec: 120,
      gracePeriodSec: 30,
      encryptedLocation: 'E2EE_LOC_INITIAL',
      encryptedNote: 'E2EE_NOTE_INITIAL',
      recipientKeys: { bob_uid: 'WRAPPED_KEY_BOB' },
    });
  assert.equal(armRes.status, 201);
  const initialExpiry = armRes.body.timer.expiresAt;
  assert.equal(armRes.body.timer.lastHeartbeatAt, null);

  const hbRes = await request(app1)
    .patch('/api/dead-man-switches/dms_restart_timer_1/heartbeat')
    .set('Authorization', 'Bearer alice-token')
    .send({
      encryptedLocation: 'E2EE_LOC_HEARTBEAT_FRESH',
      encryptedEvent: 'E2EE_EVENT_HEARTBEAT_FRESH',
    });
  assert.equal(hbRes.status, 200);
  assert.ok(hbRes.body.timer.lastHeartbeatAt, 'Heartbeat should stamp lastHeartbeatAt');
  assert.equal(hbRes.body.timer.expiresAt, initialExpiry, 'Heartbeat MUST NOT extend expiresAt');
  assert.equal(hbRes.body.timer.encryptedLocation, 'E2EE_LOC_HEARTBEAT_FRESH');

  // --- Simulate server shutdown & time advancing past expiresAt while server is down ---
  const persistedRow = persistedDb.store.dead_man_switches.get('dms_restart_timer_1');
  persistedRow.expires_at = new Date(Date.now() - 10_000).toISOString();

  // --- Boot 2: Fresh repositories + fresh Watchdog booting with runImmediately=true ---
  const repos2 = createPostgresRepositories(persistedDb);
  const realtimeEmits = [];
  const fakeRealtime = {
    emitToUsers(uids, event, payload) {
      realtimeEmits.push({ uids, event, payload });
    },
    emitToSoc(event, payload) {
      realtimeEmits.push({ event, payload });
    },
  };
  const telemetry2 = createSecurityTelemetryService({ repos: repos2, realtime: fakeRealtime });
  const watchdog2 = createDeadManWatchdogService({
    repos: repos2,
    realtime: fakeRealtime,
    telemetry: telemetry2,
  });

  const handle = watchdog2.startWatchdog({ intervalMs: 60_000, runImmediately: true });
  const bootTriggered = await handle.readyPromise;
  handle.stop();

  assert.equal(bootTriggered.length, 1, 'Expired timer must trigger immediately on boot');
  assert.equal(persistedDb.store.sos_events.size, 1);

  const [sosRow] = [...persistedDb.store.sos_events.values()];
  assert.equal(sosRow.trigger_source, 'dead_man_switch');
  assert.equal(sosRow.encrypted_location, 'E2EE_LOC_HEARTBEAT_FRESH');
  assert.equal(sosRow.encrypted_event, 'E2EE_EVENT_HEARTBEAT_FRESH');
  assert.equal(sosRow.nonce, 'dms_trigger_dms_restart_timer_1');
  assert.deepEqual(sosRow.recipient_keys_json, { bob_uid: 'WRAPPED_KEY_BOB' });

  const timerAfter = await repos2.deadManSwitches.getById('dms_restart_timer_1');
  assert.equal(timerAfter.status, 'triggered');
  assert.equal(timerAfter.triggeredSosId, sosRow.sos_id);
  assert.ok(realtimeEmits.some((e) => e.event === 'sos:updated'));
});

test('Concurrent & repeated processExpiredTimers sweeps never emit duplicate SOS (Postgres & Memory)', async () => {
  for (const mode of ['memory', 'postgres']) {
    let repos;
    let persistedDb = null;
    if (mode === 'memory') {
      repos = createMemoryRepositories();
      await makeFamily(repos, 'alice_uid', ['bob_uid']);
    } else {
      persistedDb = createPersistedFakePostgresDb();
      persistedDb.seedFamily('fam_conc_1', [
        { uid: 'alice_uid', name: 'Alice Nguyen', role: 'parent' },
        { uid: 'bob_uid', name: 'Bob Tran', role: 'parent' },
      ]);
      repos = createPostgresRepositories(persistedDb);
    }

    const fcmCalls = [];
    const socEvents = [];
    const fakeRealtime = {
      emitToUsers() {},
      emitToSoc(event, payload) {
        socEvents.push({ event, payload });
      },
    };
    const fakeFcm = {
      async sendSosNotification(args) {
        fcmCalls.push(args);
      },
      async sendFamilyAlertNotification() {},
    };
    const telemetry = createSecurityTelemetryService({ repos, realtime: fakeRealtime });
    const watchdogA = createDeadManWatchdogService({
      repos,
      realtime: fakeRealtime,
      fcmService: fakeFcm,
      telemetry,
    });
    const watchdogB = createDeadManWatchdogService({
      repos,
      realtime: fakeRealtime,
      fcmService: fakeFcm,
      telemetry,
    });

    await repos.deadManSwitches.create({
      id: `dms_conc_${mode}`,
      userId: 'alice_uid',
      durationSec: 300,
      expiresAt: new Date(Date.now() - 5000).toISOString(),
      encryptedLocation: 'E2EE_CONC_LOC',
      encryptedNote: 'E2EE_CONC_NOTE',
      recipientKeys: { bob_uid: 'KEY' },
    });

    // Race two separate watchdog instances + repeated sweeps concurrently
    const [r1, r2, r3] = await Promise.all([
      watchdogA.processExpiredTimers({ now: new Date() }),
      watchdogB.processExpiredTimers({ now: new Date() }),
      watchdogA.processExpiredTimers({ now: new Date() }),
    ]);

    const totalTriggered = r1.length + r2.length + r3.length;
    assert.equal(totalTriggered, 1, `[${mode}] Concurrent sweeps must trigger exactly once`);
    assert.equal(fcmCalls.length, 1, `[${mode}] Exactly 1 FCM notification`);

    const followUp = await watchdogA.processExpiredTimers({ now: new Date() });
    assert.equal(followUp.length, 0);

    const accessibleSos = await repos.sosEvents.listAccessible('alice_uid');
    if (mode === 'memory') {
      assert.equal(accessibleSos.length, 1);
    } else {
      assert.equal(persistedDb.store.sos_events.size, 1);
    }
  }
});

test('Orphan recovery repairs triggered timers with triggered_sos_id IS NULL idempotently without duplicate SOS', async () => {
  const persistedDb = createPersistedFakePostgresDb();
  persistedDb.seedFamily('fam_orphan_1', [
    { uid: 'alice_uid', name: 'Alice Nguyen', role: 'parent' },
    { uid: 'bob_uid', name: 'Bob Tran', role: 'parent' },
  ]);
  const repos = createPostgresRepositories(persistedDb);
  const watchdog = createDeadManWatchdogService({ repos });

  // Case A: Crash after status='triggered' before SOS creation
  persistedDb.store.dead_man_switches.set('dms_orphan_a', {
    id: 'dms_orphan_a',
    family_id: 'fam_orphan_1',
    user_id: 'alice_uid',
    status: 'triggered',
    duration_sec: 300,
    grace_period_sec: 60,
    expires_at: new Date(Date.now() - 20_000).toISOString(),
    last_heartbeat_at: null,
    encrypted_location: 'E2EE_ORPHAN_LOC_A',
    encrypted_note: 'E2EE_ORPHAN_NOTE_A',
    recipient_keys_json: { bob_uid: 'KEY_A' },
    triggered_sos_id: null,
    created_at: new Date().toISOString(),
    updated_at: new Date().toISOString(),
    resolved_at: new Date().toISOString(),
  });

  // Case B: Crash where SOS with deterministic nonce ALREADY exists, but triggered_sos_id is still NULL
  persistedDb.store.dead_man_switches.set('dms_orphan_b', {
    id: 'dms_orphan_b',
    family_id: 'fam_orphan_1',
    user_id: 'bob_uid',
    status: 'triggered',
    duration_sec: 300,
    grace_period_sec: 60,
    expires_at: new Date(Date.now() - 10_000).toISOString(),
    last_heartbeat_at: null,
    encrypted_location: 'E2EE_ORPHAN_LOC_B',
    encrypted_note: 'E2EE_ORPHAN_NOTE_B',
    recipient_keys_json: { alice_uid: 'KEY_B' },
    triggered_sos_id: null,
    created_at: new Date().toISOString(),
    updated_at: new Date().toISOString(),
    resolved_at: new Date().toISOString(),
  });
  persistedDb.store.sos_events.set('sos_existing_b', {
    sos_id: 'sos_existing_b',
    family_id: 'fam_orphan_1',
    sender_uid: 'bob_uid',
    status: 'active',
    trigger_source: 'dead_man_switch',
    encrypted_event: 'E2EE_ORPHAN_NOTE_B',
    encrypted_location: 'E2EE_ORPHAN_LOC_B',
    encrypted_audio: null,
    audio_duration_sec: null,
    audio_mime_type: null,
    nonce: 'dms_trigger_dms_orphan_b',
    session_key_id: null,
    recipient_keys_json: { alice_uid: 'KEY_B' },
    created_at: new Date().toISOString(),
    updated_at: new Date().toISOString(),
    resolved_at: null,
  });

  const recovered = await watchdog.processExpiredTimers({ now: new Date() });
  assert.equal(recovered.length, 2);
  assert.equal(persistedDb.store.sos_events.size, 2, 'Must reuse existing SOS for orphan B and create 1 for orphan A');

  const timerA = await repos.deadManSwitches.getById('dms_orphan_a');
  const timerB = await repos.deadManSwitches.getById('dms_orphan_b');
  assert.ok(timerA.triggeredSosId);
  assert.equal(timerB.triggeredSosId, 'sos_existing_b');

  // Re-running sweep must produce 0 results and still 2 SOS total
  const secondSweep = await watchdog.processExpiredTimers({ now: new Date() });
  assert.equal(secondSweep.length, 0);
  assert.equal(persistedDb.store.sos_events.size, 2);
});

test('triggerAtomic rolls back completely on failure (Postgres & Memory)', async () => {
  // Memory rollback safety
  const memRepos = createMemoryRepositories();
  await makeFamily(memRepos, 'alice_uid', ['bob_uid']);
  await memRepos.deadManSwitches.create({
    id: 'dms_rb_mem',
    userId: 'alice_uid',
    durationSec: 300,
    expiresAt: new Date(Date.now() - 1000).toISOString(),
    encryptedLocation: 'E2EE_RB_LOC',
    encryptedNote: 'E2EE_RB_NOTE',
  });

  await assert.rejects(
    () => memRepos.deadManSwitches.triggerAtomic('dms_rb_mem', async () => {
      throw new Error('SIMULATED_FAILURE');
    }),
    /SIMULATED_FAILURE/,
  );

  const afterMemFail = await memRepos.deadManSwitches.getById('dms_rb_mem');
  assert.equal(afterMemFail.status, 'armed', 'Memory timer must roll back to armed');
  assert.equal(afterMemFail.triggeredSosId, null);
  assert.equal((await memRepos.sosEvents.listAccessible('alice_uid')).length, 0);

  // Postgres rollback safety
  const persistedDb = createPersistedFakePostgresDb();
  persistedDb.seedFamily('fam_rb_1', [{ uid: 'alice_uid', name: 'Alice', role: 'parent' }]);
  const pgRepos = createPostgresRepositories(persistedDb);
  await pgRepos.deadManSwitches.create({
    id: 'dms_rb_pg',
    familyId: 'fam_rb_1',
    userId: 'alice_uid',
    durationSec: 300,
    expiresAt: new Date(Date.now() - 1000).toISOString(),
    encryptedLocation: 'E2EE_RB_LOC',
    encryptedNote: 'E2EE_RB_NOTE',
  });

  await assert.rejects(
    () => pgRepos.deadManSwitches.triggerAtomic('dms_rb_pg', async () => {
      throw new Error('SIMULATED_PG_FAILURE');
    }),
    /SIMULATED_PG_FAILURE/,
  );

  const afterPgFail = await pgRepos.deadManSwitches.getById('dms_rb_pg');
  assert.equal(afterPgFail.status, 'armed', 'Postgres transaction must roll back to armed');
  assert.equal(afterPgFail.triggeredSosId, null);
  assert.equal(persistedDb.store.sos_events.size, 0);
});

test('Heartbeat enforces Zero-Knowledge check and updates lastHeartbeatAt without extending expiresAt', async () => {
  const repos = createMemoryRepositories();
  await makeFamily(repos, 'alice_uid', ['bob_uid']);
  const app = createApp({
    repos,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });

  const armRes = await request(app)
    .post('/api/dead-man-switches')
    .set('Authorization', 'Bearer alice-token')
    .send({
      id: 'dms_hb_zk_1',
      durationSec: 600,
      encryptedLocation: 'E2EE_LOC_1',
      encryptedEvent: 'E2EE_EVT_1',
    });
  assert.equal(armRes.status, 201);
  const originalExpiresAt = armRes.body.timer.expiresAt;
  assert.equal(armRes.body.timer.lastHeartbeatAt, null);

  // Reject JSON-encoded plaintext inside encryptedLocation / encryptedEvent
  for (const badPayload of [
    { encryptedLocation: '{"lat":21.0285,"lng":105.8542}' },
    { encryptedEvent: '{"plaintext":"help me"}' },
    { encryptedLocation: { lat: 21.0, lng: 105.8 } },
    { lat: 21.0, lng: 105.8 },
  ]) {
    const res = await request(app)
      .patch('/api/dead-man-switches/dms_hb_zk_1/heartbeat')
      .set('Authorization', 'Bearer alice-token')
      .send(badPayload);
    assert.equal(res.status, 400);
    assert.equal(res.body.error, 'ZERO_KNOWLEDGE_VIOLATION');
  }

  // Also enforce at repository layer directly
  await assert.rejects(
    () => repos.deadManSwitches.updateHeartbeat('dms_hb_zk_1', 'alice_uid', {
      encryptedLocation: '{"latitude":10.7,"longitude":106.6}',
    }),
    (err) => err.code === 'ZERO_KNOWLEDGE_VIOLATION',
  );

  // Valid ciphertext heartbeat stamps lastHeartbeatAt and preserves expiresAt
  const validHb = await request(app)
    .patch('/api/dead-man-switches/dms_hb_zk_1/heartbeat')
    .set('Authorization', 'Bearer alice-token')
    .send({
      encryptedLocation: 'E2EE_LOC_2',
      encryptedEvent: 'E2EE_EVT_2',
    });
  assert.equal(validHb.status, 200);
  assert.ok(validHb.body.timer.lastHeartbeatAt);
  assert.equal(validHb.body.timer.expiresAt, originalExpiresAt);
  assert.equal(validHb.body.timer.encryptedLocation, 'E2EE_LOC_2');
  assert.equal(validHb.body.timer.encryptedNote, 'E2EE_EVT_2');
});

test('duress-fake-cancel atomically triggers duress_pin SOS with override ciphertexts & camouflaged response', async () => {
  const persistedDb = createPersistedFakePostgresDb();
  persistedDb.seedFamily('fam_duress_1', [
    { uid: 'alice_uid', name: 'Alice Nguyen', role: 'parent' },
    { uid: 'bob_uid', name: 'Bob Tran', role: 'parent' },
  ]);
  const repos = createPostgresRepositories(persistedDb);
  const socEmits = [];
  const fakeRealtime = {
    emitToUsers() {},
    emitToSoc(event, payload) {
      socEmits.push({ event, payload });
    },
  };
  const telemetry = createSecurityTelemetryService({ repos, realtime: fakeRealtime });
  const app = createApp({
    repos,
    realtime: fakeRealtime,
    telemetryService: telemetry,
    tokenVerifier: makeFakeVerifier(),
    enableRateLimit: false,
  });

  const armRes = await request(app)
    .post('/api/dead-man-switches')
    .set('Authorization', 'Bearer alice-token')
    .send({
      id: 'dms_duress_atomic_1',
      durationSec: 900,
      encryptedLocation: 'E2EE_ARM_LOC',
      encryptedNote: 'E2EE_ARM_NOTE',
      recipientKeys: { bob_uid: 'ARM_KEY' },
    });
  assert.equal(armRes.status, 201);

  const duressRes = await request(app)
    .post('/api/dead-man-switches/dms_duress_atomic_1/duress-fake-cancel')
    .set('Authorization', 'Bearer alice-token')
    .send({
      encryptedLocation: 'E2EE_DURESS_OVERRIDE_LOC',
      encryptedEvent: 'E2EE_DURESS_OVERRIDE_EVT',
      recipientKeys: { bob_uid: 'OVERRIDE_KEY' },
    });

  assert.equal(duressRes.status, 200);
  assert.deepEqual(duressRes.body, { ok: true, status: 'cancelled' });

  const timerRow = await repos.deadManSwitches.getById('dms_duress_atomic_1');
  assert.equal(timerRow.status, 'triggered');
  assert.ok(timerRow.triggeredSosId);
  assert.equal(persistedDb.store.sos_events.size, 1);

  const sosRow = await repos.sosEvents.getById(timerRow.triggeredSosId);
  assert.equal(sosRow.triggerSource, 'duress_pin');
  assert.equal(sosRow.encryptedLocation, 'E2EE_DURESS_OVERRIDE_LOC');
  assert.equal(sosRow.encryptedEvent, 'E2EE_DURESS_OVERRIDE_EVT');
  assert.deepEqual(sosRow.recipientKeys, { bob_uid: 'OVERRIDE_KEY' });
  assert.equal(sosRow.nonce, 'dms_trigger_dms_duress_atomic_1');

  const duressSoc = socEmits.filter(
    (e) => e.event === 'soc:security_event' && e.payload.eventType === 'DURESS_SOS',
  );
  assert.equal(duressSoc.length, 1);
  assert.equal(duressSoc[0].payload.severity, 'CRITICAL');

  // Repeated duress-fake-cancel remains camouflaged & does NOT create a duplicate SOS
  const repeatRes = await request(app)
    .post('/api/dead-man-switches/dms_duress_atomic_1/duress-fake-cancel')
    .set('Authorization', 'Bearer alice-token')
    .send({ encryptedLocation: 'E2EE_SECOND_TRY' });
  assert.equal(repeatRes.status, 200);
  assert.deepEqual(repeatRes.body, { ok: true, status: 'cancelled' });
  assert.equal(persistedDb.store.sos_events.size, 1);
});
