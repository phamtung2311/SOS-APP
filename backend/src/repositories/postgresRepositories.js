import crypto from 'node:crypto';
import { createPostgresFamiliesRepo } from './familyPostgres.js';
import {
  AGE_GROUPS,
  BIRTH_DATE_STATUSES,
  evaluateSelfBirthDateUpdate,
  normalizeBirthDateStatus,
  normalizeStoredBirthDate,
  parseAndValidateBirthDate,
} from '../services/familyGuardianPolicy.js';
import {
  apiRoleFromDb,
  isGhostUntilActive,
  relationLabelFor,
  toIsoOrNull,
} from './familyShared.js';

/**
 * Repository PostgreSQL theo Schema Gia đình V2 (backend/sql/schema.sql).
 * Không còn circle_members/pairing/invitations/buzz/community_risks:
 * quan hệ "cùng vòng" = cùng một gia đình (family_members active),
 * chat = nhóm gia đình (family_chats/family_messages), gọi = family_calls.
 * Schema nạp từ file SQL chính thức, code không tự migrate nữa.
 */
function toIso(value) {
  return toIsoOrNull(value);
}
function parseJson(value, fallback = null) {
  if (value === null || value === undefined) return fallback;
  if (typeof value === 'object') return value;
  try { return JSON.parse(String(value)); } catch { return fallback; }
}
function ghostState(row) {
  const until = row?.ghost_until ?? null;
  const active = isGhostUntilActive(until);
  return { isGhost: active, ghostUntil: active ? toIso(until) : null };
}
function mapUserRow(row, members = undefined) {
  if (!row) return null;
  return {
    uid: row.uid,
    email: row.email ?? '',
    displayName: row.display_name ?? 'Người dùng',
    photoUrl: row.photo_url ?? null,
    publicKey: row.public_key ?? null,
    fingerprint: row.public_key_fingerprint ?? null,
    publicKeyFingerprint: row.public_key_fingerprint ?? null,
    keystoreProtected: Boolean(row.keystore_protected),
    role: row.role ?? 'user',
    accountStatus: row.account_status ?? 'active',
    ...ghostState(row),
    ...(members !== undefined ? { members } : {}),
    createdAt: toIso(row.created_at),
    updatedAt: toIso(row.updated_at),
  };
}
const USER_SELECT = `SELECT u.*,
  (SELECT MAX(fm.ghost_until) FROM family_members fm
    WHERE fm.user_uid = u.uid AND fm.status = 'active') AS ghost_until
  FROM users u`;

function mapLocationRow(row) {
  if (!row) return null;
  return {
    uid: row.uid,
    familyId: row.family_id ?? null,
    isSharing: Boolean(row.is_sharing),
    encryptedPos: row.encrypted_pos ?? null,
    isMocked: Boolean(row.is_mocked),
    battery: row.battery != null ? Number(row.battery) : null,
    senderEmail: row.sender_email ?? null,
    email: row.sender_email ?? null,
    sessionKeyId: row.session_key_id ?? null,
    recipientKeys: parseJson(row.recipient_keys_json, null),
    gpsEnabled: row.gps_enabled !== false,
    networkStatus: row.network_status ?? 'online',
    signalStatus: row.signal_status ?? 'ok',
    lastHeartbeatAt: toIso(row.last_heartbeat_at),
    signalLostSince: toIso(row.signal_lost_since),
    signalTimeoutMinutes: Number(row.signal_timeout_minutes ?? 30),
    updatedAt: toIso(row.updated_at),
  };
}
const LOCATION_SELECT = `SELECT l.*, u.email AS sender_email
  FROM locations l INNER JOIN users u ON u.uid = l.uid`;

function mapSafeZoneRow(row) {
  return {
    zoneId: row.zone_id,
    familyId: row.family_id,
    guardianUid: row.guardian_uid,
    targetUid: row.target_uid,
    zoneName: row.zone_name,
    zoneType: row.zone_type ?? 'custom',
    encryptedZone: row.encrypted_zone,
    recipientKeys: parseJson(row.recipient_keys_json, {}),
    radiusKm: Number(row.radius_km),
    cooldownMinutes: Number(row.cooldown_minutes ?? 5),
    maxOutsideMinutes: Number(row.max_outside_minutes ?? 0),
    notifyScope: row.notify_scope ?? 'both',
    isActive: Boolean(row.is_active),
    createdAt: toIso(row.created_at),
    updatedAt: toIso(row.updated_at),
  };
}

function mapGeofenceRow(row) {
  if (!row) return null;
  return {
    eventId: row.event_id,
    familyId: row.family_id,
    uid: row.subject_uid,
    senderUid: row.subject_uid,
    subjectUid: row.subject_uid,
    senderName: row.sender_name ?? 'Người thân',
    senderEmail: row.sender_email ?? null,
    fenceName: row.fence_name,
    action: row.action,
    encryptedEvent: row.encrypted_event,
    sessionKeyId: row.session_key_id ?? null,
    recipientKeys: parseJson(row.recipient_keys_json, null),
    guardianUid: row.guardian_uid ?? null,
    zoneId: row.zone_id ?? null,
    createdAt: toIso(row.created_at),
  };
}
const GEOFENCE_SELECT = `SELECT g.*, u.display_name AS sender_name, u.email AS sender_email
  FROM geofence_events g INNER JOIN users u ON u.uid = g.subject_uid`;

function mapSosRow(row) {
  if (!row) return null;
  return {
    sosId: row.sos_id,
    familyId: row.family_id,
    senderUid: row.sender_uid,
    senderName:
      row.sender_name ??
      (row.msg_type === 'system_alert' || row.msg_type === 'task_notice'
        ? 'Hệ thống cảnh báo'
        : 'Thành viên'),
    senderEmail: row.sender_email ?? null,
    status: row.status,
    triggerSource: row.trigger_source ?? 'manual',
    encryptedEvent: row.encrypted_event,
    encryptedLocation: row.encrypted_location,
    encryptedAudio: row.encrypted_audio ?? null,
    audioDurationSec: row.audio_duration_sec ?? null,
    audioMimeType: row.audio_mime_type ?? null,
    nonce: row.nonce ?? null,
    sessionKeyId: row.session_key_id ?? null,
    recipientKeys: parseJson(row.recipient_keys_json, null),
    createdAt: toIso(row.created_at),
    updatedAt: toIso(row.updated_at),
    resolvedAt: toIso(row.resolved_at),
  };
}
const SOS_SELECT = `SELECT s.*, u.display_name AS sender_name, u.email AS sender_email
  FROM sos_events s INNER JOIN users u ON u.uid = s.sender_uid`;

function mapJourneyRow(row) {
  if (!row) return null;
  return {
    id: row.journey_id,
    journeyId: row.journey_id,
    familyId: row.family_id ?? null,
    userId: row.user_id,
    destinationName: row.destination_name ?? null,
    encryptedDestination: row.encrypted_destination ?? null,
    startTime: toIso(row.start_time),
    status: row.status,
    adaptiveIntervalSeconds:
      row.adaptive_interval_seconds != null ? Number(row.adaptive_interval_seconds) : null,
    estimatedArrival: toIso(row.estimated_arrival),
    latestSpeed: row.latest_speed != null ? Number(row.latest_speed) : null,
    waypointCount: Number(row.waypoint_count ?? 0),
    encryptedWaypoints: row.encrypted_waypoints ?? null,
    nonce: row.nonce ?? null,
    mac: row.mac ?? null,
    encryptedLatestLocation: row.encrypted_latest_location ?? null,
    recipientKeys: parseJson(row.recipient_keys_json, null),
    shareCodeHash: row.share_code_hash ?? null,
    expiresAt: toIso(row.expires_at),
    cancelReason: row.cancel_reason ?? null,
    createdAt: toIso(row.created_at),
    updatedAt: toIso(row.updated_at),
    completedAt: toIso(row.completed_at),
    cancelledAt: toIso(row.cancelled_at),
  };
}

function mapMessageRow(row) {
  if (!row) return null;
  const readBy = parseJson(row.read_by_json, []);
  return {
    id: row.msg_id,
    chatId: row.chat_id,
    familyId: row.family_id,
    senderUid: row.sender_uid,
    senderId: row.sender_uid,
    senderName:
      row.sender_name ??
      (row.msg_type === 'system_alert' || row.msg_type === 'task_notice'
        ? 'Hệ thống cảnh báo'
        : 'Thành viên'),
    senderEmail: row.sender_email ?? null,
    senderPhotoUrl: row.sender_photo_url ?? null,
    type: row.msg_type ?? 'text',
    ciphertextBase64: row.ciphertext,
    nonceBase64: row.nonce,
    macBase64: row.mac,
    recipientKeys: parseJson(row.recipient_keys_json, {}),
    ephemeral: Boolean(row.is_ephemeral),
    ephemeralDuration: row.ephemeral_duration != null ? Number(row.ephemeral_duration) : null,
    ephemeralUntil: toIso(row.ephemeral_until),
    status: row.status ?? 'sent',
    deliveredAt: null,
    readAt: null,
    readBy: Array.isArray(readBy) ? readBy : Object.keys(readBy ?? {}),
    createdAt: toIso(row.created_at),
  };
}
const MESSAGE_SELECT = `SELECT m.*, u.display_name AS sender_name,
    u.email AS sender_email, u.photo_url AS sender_photo_url
  FROM family_messages m LEFT JOIN users u ON u.uid = m.sender_uid`;

function mapCallRow(row) {
  if (!row) return null;
  return {
    callId: row.call_id,
    familyId: row.family_id,
    callerUid: row.caller_uid,
    callerName: row.caller_name ?? 'Người gọi',
    callerPhotoUrl: row.caller_photo_url ?? null,
    receiverUid: row.receiver_uid,
    receiverName: row.receiver_name ?? 'Người nhận',
    receiverPhotoUrl: row.receiver_photo_url ?? null,
    status: row.status,
    type: row.call_type ?? 'voice',
    isEncrypted: Boolean(row.is_encrypted),
    sdpOffer: parseJson(row.sdp_offer_json, null),
    sdpAnswer: parseJson(row.sdp_answer_json, null),
    callerCandidates: parseJson(row.caller_candidates_json, []),
    receiverCandidates: parseJson(row.receiver_candidates_json, []),
    createdAt: toIso(row.created_at),
    connectedAt: toIso(row.connected_at),
    endedAt: toIso(row.ended_at),
  };
}
const CALL_SELECT = `SELECT c.*, cu.display_name AS caller_name, cu.photo_url AS caller_photo_url,
    ru.display_name AS receiver_name, ru.photo_url AS receiver_photo_url
  FROM family_calls c
  INNER JOIN users cu ON cu.uid = c.caller_uid
  INNER JOIN users ru ON ru.uid = c.receiver_uid`;

function mapDeviceRow(row) {
  if (!row) return null;
  return {
    deviceId: row.device_id,
    uid: row.uid,
    deviceName: row.device_name ?? null,
    platform: row.platform ?? 'android',
    appVersion: row.app_version ?? null,
    publicKeyFingerprint: row.public_key_fingerprint ?? null,
    signingPublicKeySpki: row.signing_public_key_spki ?? null,
    signingKeyFingerprint: row.signing_key_fingerprint ?? null,
    isRooted: Boolean(row.is_rooted),
    raspFlags: parseJson(row.rasp_flags_json, {}),
    status: row.status ?? 'active',
    lastIp: row.last_ip ?? null,
    lastSeenAt: toIso(row.last_seen_at),
    createdAt: toIso(row.created_at),
  };
}

const FORBIDDEN_DMS_KEYS = new Set([
  'lat',
  'lng',
  'latitude',
  'longitude',
  'plaintext',
  'noteplaintext',
  'note_plaintext',
  'pin',
  'duresspin',
  'duress_pin',
  'privatekey',
  'private_key',
  'password',
  'passphrase',
]);

function findForbiddenDmsPayloadKey(value, visited = new Set()) {
  if (!value || typeof value !== 'object') return null;
  if (visited.has(value)) return null;
  visited.add(value);
  if (Array.isArray(value)) {
    for (const item of value) {
      const hit = findForbiddenDmsPayloadKey(item, visited);
      if (hit) return hit;
    }
    return null;
  }
  for (const [k, v] of Object.entries(value)) {
    if (FORBIDDEN_DMS_KEYS.has(String(k).trim().toLowerCase())) return k;
    const nested = findForbiddenDmsPayloadKey(v, visited);
    if (nested) return nested;
  }
  return null;
}

function assertZeroKnowledgeDmsField(fieldName, value) {
  if (value === undefined || value === null) return;
  if (typeof value !== 'string') {
    const err = new Error(`Zero-Knowledge violation: ${fieldName} must be an encrypted string`);
    err.status = 400;
    err.code = 'ZERO_KNOWLEDGE_VIOLATION';
    throw err;
  }
  const trimmed = value.trim();
  if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
    try {
      const parsed = JSON.parse(trimmed);
      const hit = findForbiddenDmsPayloadKey(parsed);
      if (hit) {
        const err = new Error(`Zero-Knowledge violation: plaintext field "${hit}" is forbidden in ${fieldName}`);
        err.status = 400;
        err.code = 'ZERO_KNOWLEDGE_VIOLATION';
        throw err;
      }
    } catch (err) {
      if (err?.code === 'ZERO_KNOWLEDGE_VIOLATION') throw err;
    }
  }
}

function mapDmsRow(row) {
  if (!row) return null;
  return {
    id: row.id,
    familyId: row.family_id ?? null,
    userId: row.user_id,
    status: row.status,
    durationSec: Number(row.duration_sec),
    gracePeriodSec: Number(row.grace_period_sec ?? 60),
    expiresAt: toIso(row.expires_at),
    lastHeartbeatAt: toIso(row.last_heartbeat_at),
    encryptedLocation: row.encrypted_location ?? null,
    encryptedNote: row.encrypted_note ?? null,
    recipientKeys: parseJson(row.recipient_keys_json, {}),
    trustCircleKeys: parseJson(row.trust_circle_keys_json, {}),
    triggeredSosId: row.triggered_sos_id ?? null,
    createdAt: toIso(row.created_at),
    updatedAt: toIso(row.updated_at),
    resolvedAt: toIso(row.resolved_at),
  };
}

export function createPostgresRepositories(db, { nowProvider = () => new Date() } = {}) {
  const ensureUserExists = async (executor, uid, email = null, displayName = null) => {
    await executor.query(
      `INSERT INTO users (uid, email, display_name)
       VALUES ($1, $2, $3)
       ON CONFLICT (uid) DO UPDATE SET
         email = COALESCE(users.email, EXCLUDED.email),
         display_name = CASE
           WHEN users.display_name = 'Người dùng' AND EXCLUDED.display_name IS NOT NULL
           THEN EXCLUDED.display_name
           ELSE users.display_name
         END`,
      [uid, email || null, displayName || 'Người dùng'],
    );
  };

  const families = createPostgresFamiliesRepo({ db, ensureUserExists, nowProvider });

  const familyRequiredError = () => {
    const err = new Error('User must belong to a family first');
    err.code = 'FAMILY_REQUIRED';
    err.status = 409;
    return err;
  };

  const users = {
    async ping() { return db.ping(); },

    async getByUid(uid) {
      const rows = await db.query(`${USER_SELECT} WHERE u.uid = $1 LIMIT 1`, [uid]);
      if (!rows.length) return null;
      const members = await families.listCoMemberUids(uid).catch(() => []);
      return mapUserRow(rows[0], members);
    },

    async getByEmail(email) {
      const rows = await db.query(
        `${USER_SELECT} WHERE LOWER(u.email) = LOWER($1) LIMIT 1`,
        [String(email).trim()],
      );
      return rows.length ? mapUserRow(rows[0]) : null;
    },

    async upsertProfile(uid, payload) {
      const existing = await db.query('SELECT photo_url FROM users WHERE uid = $1', [uid]);
      const keepAvatar = typeof existing[0]?.photo_url === 'string'
        && existing[0].photo_url.startsWith('/api/avatars/');
      const rows = await db.query(
        `INSERT INTO users (uid, email, display_name, photo_url, public_key,
                            public_key_fingerprint, keystore_protected)
         VALUES ($1, $2, COALESCE($3, 'Người dùng'), $4, $5, $6, COALESCE($7, TRUE))
         ON CONFLICT (uid) DO UPDATE SET
           email = COALESCE(EXCLUDED.email, users.email),
           display_name = COALESCE($3, users.display_name),
           photo_url = CASE WHEN $8 THEN users.photo_url
                            ELSE COALESCE(EXCLUDED.photo_url, users.photo_url) END,
           public_key = COALESCE(EXCLUDED.public_key, users.public_key),
           public_key_fingerprint = COALESCE(EXCLUDED.public_key_fingerprint, users.public_key_fingerprint),
           keystore_protected = COALESCE($7, users.keystore_protected)
         RETURNING *`,
        [
          uid,
          payload.email ? String(payload.email).trim().toLowerCase() : null,
          payload.displayName ?? null,
          payload.photoUrl ?? null,
          payload.publicKey ?? null,
          payload.fingerprint ?? payload.publicKeyFingerprint ?? null,
          payload.keystoreProtected !== undefined ? Boolean(payload.keystoreProtected) : null,
          keepAvatar,
        ],
      );
      const ghost = await families.getGhost(uid).catch(() => ({ isGhost: false, ghostUntil: null }));
      return { ...mapUserRow(rows[0]), ...ghost };
    },

    async countAll() {
      const rows = await db.query('SELECT COUNT(*)::int AS n FROM users');
      return Number(rows[0]?.n ?? 0);
    },

    async listAll({ limit = 200 } = {}) {
      const safeLimit = Math.min(500, Math.max(1, Number(limit) || 200));
      const rows = await db.query(
        'SELECT * FROM users ORDER BY updated_at DESC LIMIT $1',
        [safeLimit],
      );
      return rows.map((r) => ({
        uid: r.uid,
        email: r.email ?? '',
        displayName: r.display_name ?? 'Người dùng',
        role: r.role ?? 'user',
        accountStatus: r.account_status ?? 'active',
        publicKeyFingerprint: r.public_key_fingerprint ?? null,
        createdAt: toIso(r.created_at),
        updatedAt: toIso(r.updated_at),
      }));
    },

    async setAccountStatus(uid, accountStatus) {
      await ensureUserExists(db, uid);
      await db.query('UPDATE users SET account_status = $2 WHERE uid = $1', [uid, accountStatus]);
      return users.getByUid(uid);
    },

    async setRole(uid, role) {
      await ensureUserExists(db, uid);
      await db.query('UPDATE users SET role = $2 WHERE uid = $1', [uid, role]);
      return users.getByUid(uid);
    },

    // Ghost phụ huynh: family_members.ghost_until (xem familyPostgres.setGhost).
    async setGhostMode(uid, ghostUntil) {
      const status = await families.setGhost(uid, ghostUntil);
      return status ?? { uid, isGhost: false, ghostUntil: null, forbidden: true };
    },
    async getGhostStatus(uid) {
      return families.getGhost(uid);
    },

    async saveAvatar(uid, { contentType, data, sha256 }) {
      await ensureUserExists(db, uid);
      const rows = await db.query(
        `INSERT INTO user_avatars (uid, content_type, byte_size, sha256, data)
         VALUES ($1, $2, $3, $4, $5)
         ON CONFLICT (uid) DO UPDATE SET
           content_type = EXCLUDED.content_type, byte_size = EXCLUDED.byte_size,
           sha256 = EXCLUDED.sha256, data = EXCLUDED.data
         RETURNING uid, content_type, byte_size, sha256, updated_at`,
        [uid, contentType, data.length, sha256, data],
      );
      const photoUrl = `/api/avatars/${encodeURIComponent(uid)}?v=${String(sha256).slice(0, 12)}`;
      await db.query('UPDATE users SET photo_url = $2 WHERE uid = $1', [uid, photoUrl]);
      return {
        uid, photoUrl, contentType: rows[0].content_type,
        byteSize: Number(rows[0].byte_size), sha256: rows[0].sha256,
        updatedAt: toIso(rows[0].updated_at),
      };
    },

    async getAvatar(uid) {
      const rows = await db.query('SELECT * FROM user_avatars WHERE uid = $1 LIMIT 1', [uid]);
      if (!rows.length) return null;
      const r = rows[0];
      return {
        uid: r.uid, contentType: r.content_type, data: r.data,
        sha256: r.sha256, byteSize: Number(r.byte_size), updatedAt: toIso(r.updated_at),
      };
    },

    async deleteAvatar(uid) {
      const rows = await db.query('DELETE FROM user_avatars WHERE uid = $1 RETURNING uid', [uid]);
      await db.query(
        `UPDATE users SET photo_url = NULL
         WHERE uid = $1 AND photo_url LIKE '/api/avatars/%'`,
        [uid],
      );
      const user = await db.query('SELECT photo_url FROM users WHERE uid = $1', [uid]);
      return { uid, deleted: rows.length > 0, photoUrl: user[0]?.photo_url ?? null };
    },

    // "Circle" V1 = thành viên cùng gia đình V2.
    async listCircleMemberUids(uid) { return families.listCoMemberUids(uid); },
    async listCircleMembers(uid) { return families.listCoMembers(uid); },
    async isCircleMember(ownerUid, candidateUid) {
      return families.isCoMember(ownerUid, candidateUid);
    },
    async getCircleMemberSettings(userUid, memberUid) {
      return families.getCoMemberSettings(userUid, memberUid);
    },
    async updateCircleMemberSettings(userUid, memberUid, settings = {}) {
      return families.updateCoMemberSettings(userUid, memberUid, settings);
    },
    async updateMemberPrivacy(ownerUid, viewerUid, opts) {
      return families.updateMemberPrivacy(ownerUid, viewerUid, opts);
    },
    async requestGuardian(guardianUid, targetUid) {
      return families.requestGuardian(guardianUid, targetUid);
    },
    async respondGuardian(targetUid, guardianUid, accept) {
      return families.respondGuardian(targetUid, guardianUid, accept);
    },
    async revokeGuardian(guardianUid, targetUid) {
      return families.revokeGuardian(guardianUid, targetUid);
    },

    async getOwnBirthDateProfile(uid) {
      const rows = await db.query(
        `SELECT uid, birth_date, birth_date_status, birth_date_confirmed_by_uid,
                birth_date_confirmed_at, birth_date_updated_at, birth_date_change_count
         FROM users WHERE uid = $1 LIMIT 1`,
        [uid],
      );
      if (!rows.length) {
        return {
          uid,
          birthDate: null,
          birthDateStatus: BIRTH_DATE_STATUSES.UNSET,
          ageGroup: AGE_GROUPS.UNKNOWN,
          isBirthDateConfirmed: false,
        };
      }
      const r = rows[0];
      const birthDate = normalizeStoredBirthDate(r.birth_date);
      const parsed = birthDate
        ? parseAndValidateBirthDate(birthDate, { now: nowProvider() })
        : { valid: false };
      const birthDateStatus = normalizeBirthDateStatus(
        r.birth_date_status,
        parsed.valid,
      );
      return {
        uid,
        birthDate: parsed.valid ? birthDate : null,
        birthDateStatus,
        ageGroup: parsed.valid ? parsed.ageGroup : AGE_GROUPS.UNKNOWN,
        isBirthDateConfirmed:
          parsed.valid && birthDateStatus === BIRTH_DATE_STATUSES.GUARDIAN_CONFIRMED,
      };
    },

    async setOwnBirthDate(actorUid, targetUid, rawBirthDate) {
      await ensureUserExists(db, actorUid);
      const rows = await db.query(
        `SELECT uid, birth_date, birth_date_status, birth_date_updated_at, birth_date_change_count
         FROM users WHERE uid = $1 LIMIT 1`,
        [targetUid],
      );
      const current = rows[0] ?? null;
      const hasActiveGuardianLock =
        actorUid === targetUid
          ? await families.hasActiveGuardianLockForUser(targetUid)
          : false;
      const now = nowProvider();
      const decision = evaluateSelfBirthDateUpdate({
        actorUid,
        targetUid,
        currentBirthDate: current?.birth_date ?? null,
        currentBirthDateStatus: current?.birth_date_status ?? BIRTH_DATE_STATUSES.UNSET,
        birthDateUpdatedAt: current?.birth_date_updated_at ?? null,
        birthDateChangeCount: current?.birth_date_change_count ?? 0,
        hasActiveGuardianLock,
        rawBirthDate,
        now,
      });

      if (!decision.allowed) {
        return {
          error: true,
          status: decision.status,
          code: decision.code,
          message: decision.message,
        };
      }

      if (!decision.unchanged) {
        const nowIso = (now instanceof Date ? now : new Date(now)).toISOString();
        await db.query(
          `UPDATE users
           SET birth_date = $2::date,
               birth_date_status = $3,
               birth_date_confirmed_by_uid = NULL,
               birth_date_confirmed_at = NULL,
               birth_date_updated_at = $4::timestamptz,
               birth_date_change_count = $5
           WHERE uid = $1`,
          [
            targetUid,
            decision.birthDate,
            decision.birthDateStatus,
            nowIso,
            decision.nextChangeCount,
          ],
        );
      }

      return {
        ok: true,
        unchanged: Boolean(decision.unchanged),
        profile: {
          uid: targetUid,
          birthDate: decision.birthDate,
          birthDateStatus: decision.birthDateStatus,
          ageGroup: decision.ageGroup,
          isBirthDateConfirmed:
            decision.birthDateStatus === BIRTH_DATE_STATUSES.GUARDIAN_CONFIRMED,
        },
      };
    },

    async saveFcmToken(uid, fcmToken, deviceId = 'legacy') {
      await ensureUserExists(db, uid);
      await db.withTransaction(async (tx) => {
        await tx.query('SELECT pg_advisory_xact_lock(hashtext($1))', [fcmToken]);
        await tx.query('DELETE FROM user_fcm_tokens WHERE fcm_token=$1 AND (uid<>$2 OR device_id<>$3)',
          [fcmToken, uid, deviceId]);
        await tx.query(
          `INSERT INTO user_fcm_tokens(uid, device_id, fcm_token) VALUES ($1,$2,$3)
           ON CONFLICT (uid, device_id) DO UPDATE SET fcm_token=EXCLUDED.fcm_token, enabled=TRUE`,
          [uid, deviceId, fcmToken]);
      });
    },
    async revokeFcmToken(uid, deviceId, token) {
      await db.query('DELETE FROM user_fcm_tokens WHERE uid=$1 AND device_id=$2 AND fcm_token=$3',
        [uid, deviceId, token]);
    },
    async removeInvalidFcmTokens(tokens) {
      await db.query('DELETE FROM user_fcm_tokens WHERE fcm_token = ANY($1)', [tokens]);
    },
    async getFcmToken(uid) {
      const rows = await db.query(
        'SELECT fcm_token, updated_at FROM user_fcm_tokens WHERE uid = $1 AND enabled ORDER BY updated_at DESC LIMIT 1',
        [uid],
      );
      return rows.length
        ? { fcmToken: rows[0].fcm_token, updatedAt: toIso(rows[0].updated_at) }
        : null;
    },
    async getFcmTokensByUids(uids) {
      const uniqueUids = Array.isArray(uids)
        ? [...new Set(uids.map((u) => String(u ?? '').trim()).filter(Boolean))]
        : [];
      if (!uniqueUids.length) return [];
      const rows = await db.query(
        'SELECT uid, fcm_token FROM user_fcm_tokens WHERE uid = ANY($1) AND enabled',
        [uniqueUids],
      );
      return rows.map((r) => ({ uid: r.uid, fcmToken: r.fcm_token }));
    },
  };

  const keyBackups = {
    async getByUid(uid) {
      const rows = await db.query('SELECT * FROM user_key_backups WHERE uid = $1 LIMIT 1', [uid]);
      if (!rows.length) return null;
      const r = rows[0];
      return {
        version: r.version, alg: r.alg, iterations: Number(r.iterations),
        salt: r.salt, nonce: r.nonce, ciphertext: r.ciphertext, mac: r.mac,
        publicKey: r.public_key ?? '', publicKeyFingerprint: r.public_key_fingerprint ?? '',
        createdAt: toIso(r.created_at), updatedAt: toIso(r.updated_at),
      };
    },
    async upsert(uid, data, { overwriteExisting = false } = {}) {
      await ensureUserExists(db, uid);
      const existing = await keyBackups.getByUid(uid);
      if (existing && !overwriteExisting) return { conflict: true };
      await db.query(
        `INSERT INTO user_key_backups
           (uid, version, alg, iterations, salt, nonce, ciphertext, mac,
            public_key, public_key_fingerprint)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10)
         ON CONFLICT (uid) DO UPDATE SET
           version = EXCLUDED.version, alg = EXCLUDED.alg,
           iterations = EXCLUDED.iterations, salt = EXCLUDED.salt,
           nonce = EXCLUDED.nonce, ciphertext = EXCLUDED.ciphertext,
           mac = EXCLUDED.mac, public_key = EXCLUDED.public_key,
           public_key_fingerprint = EXCLUDED.public_key_fingerprint`,
        [
          uid, data.version, data.alg, Number(data.iterations), data.salt, data.nonce,
          data.ciphertext, data.mac, data.publicKey ?? '', data.publicKeyFingerprint ?? '',
        ],
      );
      return { conflict: false, backup: await keyBackups.getByUid(uid) };
    },
    async delete(uid) {
      await db.query('DELETE FROM user_key_backups WHERE uid = $1', [uid]);
    },
  };

  async function locationView(row, viewerUid) {
    const loc = mapLocationRow(row);
    if (!viewerUid || viewerUid === loc.uid) {
      const ghost = await families.getGhost(loc.uid);
      return { ...loc, ...ghost };
    }
    const ghost = await families.getGhost(loc.uid);
    if (ghost.isGhost) {
      return { ...loc, isSharing: false, ...ghost, encryptedPos: null, recipientKeys: null };
    }
    const allowed = await families.canViewerSeeRoutineLocation(viewerUid, loc.uid, {
      isSharing: loc.isSharing,
    });
    if (!allowed) {
      return {
        ...loc, isSharing: false, isGhost: false, ghostUntil: null,
        encryptedPos: null, recipientKeys: null,
      };
    }
    return { ...loc, isSharing: true, isGhost: false, ghostUntil: null };
  }

  const locations = {
    async upsert(uid, data) {
      await ensureUserExists(db, uid, data.senderEmail ?? data.email ?? null);
      const familyId = await families.resolveFamilyId(uid, data.familyId ?? null)
        .catch(() => null);
      const keepPos = Boolean(data.keepPosForGuardian && data.encryptedPos);
      const heartbeat = toIso(data.updatedAt) ?? new Date().toISOString();
      const gpsEnabled = data.gpsEnabled !== undefined ? Boolean(data.gpsEnabled) : true;
      const signalStatus = data.signalStatus
        ?? (gpsEnabled ? 'ok' : 'gps_off');
      const rows = await db.query(
        `INSERT INTO locations
           (uid, family_id, is_sharing, encrypted_pos, is_mocked, battery,
            session_key_id, recipient_keys_json, gps_enabled, network_status,
            signal_status, last_heartbeat_at, updated_at)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8::jsonb,$9,$10,$11,$12,$12)
         ON CONFLICT (uid) DO UPDATE SET
           family_id = COALESCE(EXCLUDED.family_id, locations.family_id),
           is_sharing = EXCLUDED.is_sharing,
           encrypted_pos = EXCLUDED.encrypted_pos,
           is_mocked = EXCLUDED.is_mocked,
           battery = EXCLUDED.battery,
           session_key_id = EXCLUDED.session_key_id,
           recipient_keys_json = EXCLUDED.recipient_keys_json,
           gps_enabled = EXCLUDED.gps_enabled,
           network_status = EXCLUDED.network_status,
           signal_status = CASE WHEN locations.signal_lost_since IS NOT NULL
                                THEN locations.signal_status
                                ELSE EXCLUDED.signal_status END,
           last_heartbeat_at = EXCLUDED.last_heartbeat_at,
           updated_at = EXCLUDED.updated_at
         RETURNING *`,
        [
          uid, familyId, Boolean(data.isSharing),
          (data.isSharing || keepPos) ? (data.encryptedPos ?? null) : null,
          Boolean(data.isMocked),
          data.battery != null ? Number(data.battery) : null,
          data.sessionKeyId ?? null,
          JSON.stringify((data.isSharing || keepPos) ? (data.recipientKeys ?? {}) : {}),
          gpsEnabled,
          ['online', 'poor', 'offline'].includes(data.networkStatus) ? data.networkStatus : 'online',
          ['ok', 'weak', 'gps_off', 'lost'].includes(signalStatus) ? signalStatus : 'ok',
          heartbeat,
        ],
      );
      const emailRow = await db.query('SELECT email FROM users WHERE uid = $1', [uid]);
      return locationView({ ...rows[0], sender_email: emailRow[0]?.email ?? null }, uid);
    },

    async getByUid(uid, viewerUid = null) {
      const rows = await db.query(`${LOCATION_SELECT} WHERE l.uid = $1 LIMIT 1`, [uid]);
      if (!rows.length) return null;
      if (viewerUid && viewerUid !== uid
        && !(await families.isCoMember(uid, viewerUid))) return null;
      return locationView(rows[0], viewerUid);
    },

    async listAccessible(requesterUid) {
      const uids = [requesterUid, ...(await families.listCoMemberUids(requesterUid))];
      const rows = await db.query(
        `${LOCATION_SELECT} WHERE l.uid = ANY($1)`,
        [[...new Set(uids)]],
      );
      const out = [];
      for (const row of rows) out.push(await locationView(row, requesterUid));
      return out;
    },

    async listAuthorizedViewerUids(ownerUid, { isSharing = true } = {}) {
      const ids = await families.listCoMemberUids(ownerUid);
      const ghost = await families.getGhost(ownerUid);
      if (ghost.isGhost) return { allowed: [], blocked: ids };
      const allowed = [];
      const blocked = [];
      for (const memberUid of ids) {
        const ok = await families.canViewerSeeRoutineLocation(memberUid, ownerUid, {
          isSharing,
        });
        if (ok) allowed.push(memberUid);
        else blocked.push(memberUid);
      }
      return { allowed, blocked };
    },
  };

  const ACTION_NORMALIZE = new Map([
    ['left', 'exit'], ['exit_zone', 'exit'], ['entered', 'enter'], ['enter_zone', 'enter'],
  ]);
  const geofenceEvents = {
    async create(evt) {
      await ensureUserExists(db, evt.senderUid, evt.senderEmail ?? null, evt.senderName ?? null);
      const familyId = evt.familyId
        ?? await families.resolveFamilyId(evt.senderUid, null);
      if (!familyId) throw familyRequiredError();
      let zoneId = evt.zoneId ?? null;
      if (zoneId) {
        const z = await db.query('SELECT zone_id FROM family_safe_zones WHERE zone_id = $1', [zoneId]);
        if (!z.length) zoneId = null;
      }
      let guardianUid = evt.guardianUid ?? null;
      if (guardianUid && !(await families.getMember(familyId, guardianUid))) {
        guardianUid = null;
      }
      const action = ACTION_NORMALIZE.get(String(evt.action)) ?? String(evt.action);
      const rows = await db.query(
        `INSERT INTO geofence_events
           (event_id, family_id, zone_id, subject_uid, guardian_uid, fence_name,
            action, encrypted_event, session_key_id, recipient_keys_json)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10::jsonb)
         RETURNING *`,
        [
          evt.eventId, familyId, zoneId, evt.senderUid, guardianUid, evt.fenceName,
          action, evt.encryptedEvent, evt.sessionKeyId ?? null,
          JSON.stringify(evt.recipientKeys ?? {}),
        ],
      );
      const userRow = await db.query(
        'SELECT display_name, email FROM users WHERE uid = $1', [evt.senderUid],
      );
      const mapped = mapGeofenceRow({
        ...rows[0],
        sender_name: userRow[0]?.display_name ?? evt.senderName,
        sender_email: userRow[0]?.email ?? evt.senderEmail ?? null,
      });
      // Giữ zoneId client gửi trong response (dedupe cảnh báo), dù FK lưu NULL
      // khi vùng chưa tồn tại trong CSDL.
      return { ...mapped, zoneId: evt.zoneId ?? mapped.zoneId };
    },

    async listAccessible(requesterUid, limit = 20) {
      const safeLimit = Math.max(1, Math.min(100, Number(limit) || 20));
      const rows = await db.query(
        `${GEOFENCE_SELECT}
         WHERE g.subject_uid = $1
            OR (EXISTS (SELECT 1 FROM family_members fm
                        WHERE fm.family_id = g.family_id AND fm.user_uid = $1
                          AND fm.status = 'active')
                AND (g.guardian_uid IS NULL OR g.guardian_uid = $1))
         ORDER BY g.created_at DESC LIMIT $2`,
        [requesterUid, safeLimit],
      );
      return rows.map(mapGeofenceRow);
    },
  };

  const safeZones = {
    async listForGuardian(uid) {
      const rows = await db.query(
        `SELECT z.* FROM family_safe_zones z
         WHERE z.guardian_uid = $1
           AND EXISTS (SELECT 1 FROM family_members fm
                       WHERE fm.family_id = z.family_id AND fm.user_uid = z.target_uid
                         AND fm.status = 'active')
         ORDER BY z.created_at ASC`,
        [uid],
      );
      return rows.map(mapSafeZoneRow);
    },
    async listForTarget(uid) {
      const rows = await db.query(
        `SELECT z.* FROM family_safe_zones z
         WHERE z.target_uid = $1 AND z.is_active = TRUE
           AND EXISTS (SELECT 1 FROM family_members fm
                       WHERE fm.family_id = z.family_id AND fm.user_uid = z.guardian_uid
                         AND fm.status = 'active')
         ORDER BY z.created_at ASC`,
        [uid],
      );
      return rows.map(mapSafeZoneRow);
    },
    async getById(zoneId) {
      const rows = await db.query(
        'SELECT * FROM family_safe_zones WHERE zone_id = $1 LIMIT 1', [zoneId],
      );
      return rows.length ? mapSafeZoneRow(rows[0]) : null;
    },
    async upsert(zone) {
      const familyId = zone.familyId
        ?? await families.resolveSharedFamilyId(zone.guardianUid, zone.targetUid);
      if (!familyId) throw familyRequiredError();
      const rows = await db.query(
        `INSERT INTO family_safe_zones
           (zone_id, family_id, guardian_uid, target_uid, zone_name, zone_type,
            encrypted_zone, recipient_keys_json, radius_km, cooldown_minutes,
            max_outside_minutes, notify_scope, is_active)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8::jsonb,$9,$10,$11,$12,$13)
         ON CONFLICT (zone_id) DO UPDATE SET
           zone_name = EXCLUDED.zone_name, zone_type = EXCLUDED.zone_type,
           encrypted_zone = EXCLUDED.encrypted_zone,
           recipient_keys_json = EXCLUDED.recipient_keys_json,
           radius_km = EXCLUDED.radius_km,
           cooldown_minutes = EXCLUDED.cooldown_minutes,
           max_outside_minutes = EXCLUDED.max_outside_minutes,
           notify_scope = EXCLUDED.notify_scope, is_active = EXCLUDED.is_active
         RETURNING *`,
        [
          zone.zoneId, familyId, zone.guardianUid, zone.targetUid, zone.zoneName,
          zone.zoneType ?? 'custom', zone.encryptedZone,
          JSON.stringify(zone.recipientKeys ?? {}), Number(zone.radiusKm),
          Number(zone.cooldownMinutes ?? 5), Number(zone.maxOutsideMinutes ?? 0),
          zone.notifyScope ?? 'both', zone.isActive !== false,
        ],
      );
      return mapSafeZoneRow(rows[0]);
    },
    async update(zoneId, guardianUid, patch = {}) {
      const sets = [];
      const vals = [];
      const cols = {
        zoneName: 'zone_name', zoneType: 'zone_type', encryptedZone: 'encrypted_zone',
        radiusKm: 'radius_km', cooldownMinutes: 'cooldown_minutes',
        maxOutsideMinutes: 'max_outside_minutes', isActive: 'is_active',
      };
      for (const [key, col] of Object.entries(cols)) {
        if (patch[key] !== undefined) { vals.push(patch[key]); sets.push(`${col} = $${vals.length}`); }
      }
      if (!sets.length) {
        const zone = await safeZones.getById(zoneId);
        return zone && zone.guardianUid === guardianUid ? zone : null;
      }
      vals.push(zoneId, guardianUid);
      const rows = await db.query(
        `UPDATE family_safe_zones SET ${sets.join(', ')}
         WHERE zone_id = $${vals.length - 1} AND guardian_uid = $${vals.length}
         RETURNING *`,
        vals,
      );
      return rows.length ? mapSafeZoneRow(rows[0]) : null;
    },
    async delete(zoneId, guardianUid) {
      const rows = await db.query(
        'DELETE FROM family_safe_zones WHERE zone_id = $1 AND guardian_uid = $2 RETURNING *',
        [zoneId, guardianUid],
      );
      return rows.length ? mapSafeZoneRow(rows[0]) : null;
    },
  };

  const sosEvents = {
    async create(evt) {
      await ensureUserExists(db, evt.senderUid, evt.senderEmail ?? null, evt.senderName ?? null);
      const familyId = evt.familyId
        ?? await families.resolveFamilyId(evt.senderUid, null);
      if (!familyId) throw familyRequiredError();
      const rows = await db.query(
        `INSERT INTO sos_events
           (sos_id, family_id, sender_uid, status, trigger_source, encrypted_event,
            encrypted_location, encrypted_audio, audio_duration_sec, audio_mime_type,
            nonce, session_key_id, recipient_keys_json)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13::jsonb)
         RETURNING *`,
        [
          evt.sosId, familyId, evt.senderUid, evt.status ?? 'active',
          evt.triggerSource ?? 'manual', evt.encryptedEvent, evt.encryptedLocation,
          evt.encryptedAudio ?? null, evt.audioDurationSec ?? null,
          evt.audioMimeType ?? null, evt.nonce ?? null, evt.sessionKeyId ?? null,
          JSON.stringify(evt.recipientKeys ?? {}),
        ],
      );
      const userRow = await db.query(
        'SELECT display_name, email FROM users WHERE uid = $1', [evt.senderUid],
      );
      return mapSosRow({
        ...rows[0],
        sender_name: userRow[0]?.display_name ?? evt.senderName,
        sender_email: userRow[0]?.email ?? evt.senderEmail ?? null,
      });
    },
    async getById(sosId) {
      const rows = await db.query(`${SOS_SELECT} WHERE s.sos_id = $1 LIMIT 1`, [sosId]);
      return rows.length ? mapSosRow(rows[0]) : null;
    },
    async updateAudio(sosId, { encryptedAudio, audioDurationSec, audioMimeType }) {
      await db.query(
        `UPDATE sos_events SET encrypted_audio = $2, audio_duration_sec = $3,
           audio_mime_type = $4 WHERE sos_id = $1`,
        [sosId, encryptedAudio ?? null, audioDurationSec ?? null, audioMimeType ?? null],
      );
      return sosEvents.getById(sosId);
    },
    async updateStatus(sosId, status, { triggerSource = null } = {}) {
      await db.query(
        `UPDATE sos_events
         SET status = $2::text,
             trigger_source = COALESCE($3::text, trigger_source),
             resolved_at = CASE WHEN $2::text IN ('resolved', 'cancelled')
                                THEN CURRENT_TIMESTAMP ELSE resolved_at END
         WHERE sos_id = $1`,
        [sosId, status, triggerSource],
      );
      return sosEvents.getById(sosId);
    },
    async listAccessible(requesterUid) {
      const rows = await db.query(
        `${SOS_SELECT}
         WHERE EXISTS (SELECT 1 FROM family_members fm
                       WHERE fm.family_id = s.family_id AND fm.user_uid = $1
                         AND fm.status = 'active')
         ORDER BY s.created_at DESC LIMIT 100`,
        [requesterUid],
      );
      return rows.map(mapSosRow);
    },
    async listAllMetadata({ status = null, limit = 50 } = {}) {
      const safeLimit = Math.min(200, Math.max(1, Number(limit) || 50));
      const rows = await db.query(
        `SELECT v.*, u.display_name AS sender_name, s.updated_at
         FROM v_soc_sos_metadata v
         INNER JOIN sos_events s ON s.sos_id = v.sos_id
         INNER JOIN users u ON u.uid = v.sender_uid
         WHERE ($1::text IS NULL OR v.status = $1)
         ORDER BY v.created_at DESC LIMIT $2`,
        [status, safeLimit],
      );
      return rows.map((r) => ({
        sosId: r.sos_id,
        familyId: r.family_id,
        senderUid: r.sender_uid,
        senderName: r.sender_name ?? 'Thành viên',
        status: r.status,
        triggerSource: r.trigger_source ?? 'manual',
        hasAudio: Boolean(r.has_audio),
        audioDurationSec: r.audio_duration_sec ?? null,
        evidenceCount: Number(r.evidence_entry_count ?? 0),
        evidenceChainStatus: Number(r.evidence_entry_count ?? 0) > 0 ? 'signed' : 'unsigned',
        createdAt: toIso(r.created_at),
        updatedAt: toIso(r.updated_at),
        resolvedAt: toIso(r.resolved_at),
      }));
    },
    async ackResponder(sosId, { responderUid, responderName = null, familyId = null }) {
      const sos = await sosEvents.getById(sosId);
      const famId = familyId ?? sos?.familyId;
      const rows = await db.query(
        `INSERT INTO sos_responders (sos_id, family_id, responder_uid, responder_name, status)
         VALUES ($1, $2, $3, $4, 'on_my_way')
         ON CONFLICT (sos_id, responder_uid) DO UPDATE SET
           responder_name = COALESCE(EXCLUDED.responder_name, sos_responders.responder_name),
           status = 'on_my_way'
         RETURNING *`,
        [sosId, famId, responderUid, responderName],
      );
      const r = rows[0];
      return {
        sosId: r.sos_id, familyId: r.family_id, responderUid: r.responder_uid,
        responderName: r.responder_name ?? null, status: r.status,
        createdAt: toIso(r.created_at), updatedAt: toIso(r.updated_at),
      };
    },
    async listResponders(sosId) {
      const rows = await db.query(
        'SELECT * FROM sos_responders WHERE sos_id = $1 ORDER BY created_at ASC',
        [sosId],
      );
      return rows.map((r) => ({
        sosId: r.sos_id, familyId: r.family_id, responderUid: r.responder_uid,
        responderName: r.responder_name ?? null, status: r.status,
        createdAt: toIso(r.created_at), updatedAt: toIso(r.updated_at),
      }));
    },
    async countActive() {
      const rows = await db.query(
        "SELECT COUNT(*)::int AS n FROM sos_events WHERE status = 'active'",
      );
      return Number(rows[0]?.n ?? 0);
    },
  };


  const shareCodeConflictError = () => {
    const err = new Error('Share code is already in use by an active journey');
    err.code = 'SHARE_CODE_IN_USE';
    return err;
  };
  // Khóa advisory theo hash trong transaction: tạo/đổi mã đồng thời cùng mã
  // hiệu lực được tuần tự hóa, kiểm tra xung đột + ghi là nguyên tử.
  async function lockAndAssertShareCodeUnique(tx, hash, exceptJourneyId = null) {
    if (!hash) return;
    await tx.query('SELECT pg_advisory_xact_lock(hashtext($1))', [hash]);
    const rows = await tx.query(
      `SELECT journey_id FROM journeys
       WHERE share_code_hash = $1 AND status = 'active'
         AND expires_at IS NOT NULL AND expires_at > CURRENT_TIMESTAMP
         AND ($2::text IS NULL OR journey_id <> $2)
       LIMIT 1`,
      [hash, exceptJourneyId],
    );
    if (rows.length) throw shareCodeConflictError();
  }
  const journeys = {
    async ensureSchema() { return true; },
    async create(j) {
      await ensureUserExists(db, j.userId);
      const familyId = j.familyId ?? await families.resolveFamilyId(j.userId, null);
      if (!familyId) throw familyRequiredError();
      const storedDestinationName = j.encryptedDestination ? null : (j.destinationName ?? null);
      const insert = async (tx) => {
        if (j.shareCodeHash && (j.status ?? 'active') === 'active' &&
            j.expiresAt && Date.now() < new Date(j.expiresAt).getTime()) {
          await lockAndAssertShareCodeUnique(tx, j.shareCodeHash);
        }
        return tx.query(
        `INSERT INTO journeys
           (journey_id, family_id, user_id, destination_name, encrypted_destination,
            start_time, status, adaptive_interval_seconds, estimated_arrival,
            waypoint_count, encrypted_waypoints, nonce, mac,
            encrypted_latest_location, recipient_keys_json, share_code_hash, expires_at)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15::jsonb,$16,$17)
         RETURNING *`,
        [
          j.journeyId, familyId, j.userId, storedDestinationName,
          j.encryptedDestination ?? null, toIso(j.startTime) ?? new Date().toISOString(),
          j.status ?? 'active', j.adaptiveIntervalSeconds ?? null,
          toIso(j.estimatedArrival), Number(j.waypointCount ?? 0),
          j.encryptedWaypoints ?? null, j.nonce ?? null, j.mac ?? null,
          j.encryptedLatestLocation ?? null, JSON.stringify(j.recipientKeys ?? {}),
          j.shareCodeHash ?? null, toIso(j.expiresAt),
        ],
        );
      };
      const rows = (j.shareCodeHash && db.withTransaction)
        ? await db.withTransaction(insert)
        : await insert(db);
      return mapJourneyRow(rows[0]);
    },
    async getById(journeyId) {
      const rows = await db.query(
        'SELECT * FROM journeys WHERE journey_id = $1 LIMIT 1', [journeyId],
      );
      return rows.length ? mapJourneyRow(rows[0]) : null;
    },
    async getByShareCodeHash(codeHash, callerUid = null) {
      const rows = await db.query(
        `SELECT * FROM journeys WHERE share_code_hash = $1
         ORDER BY (status = 'active' AND expires_at IS NOT NULL
                   AND expires_at > CURRENT_TIMESTAMP) DESC,
                  created_at DESC LIMIT 20`,
        [codeHash],
      );
      if (!rows.length) return null;
      const pick = async (candidates) => {
        // Fail-closed: bản ghi cũ có mã mà expires_at NULL không còn hiệu lực.
        const active = candidates.find(
          (r) => r.expires_at && Date.now() < new Date(r.expires_at).getTime(),
        );
        return active ?? candidates[0];
      };
      if (callerUid) {
        const authorized = [];
        for (const row of rows) {
          if (await families.isCoMember(row.user_id, callerUid)) authorized.push(row);
        }
        if (authorized.length) {
          const chosen = await pick(authorized);
          return {
            journey: mapJourneyRow(chosen),
            isExpired: Boolean(!chosen.expires_at
              || Date.now() >= new Date(chosen.expires_at).getTime()),
            authorized: true,
          };
        }
        const first = rows[0];
        return {
          journey: mapJourneyRow(first),
          isExpired: Boolean(!first.expires_at
            || Date.now() >= new Date(first.expires_at).getTime()),
          authorized: false,
        };
      }
      const latest = rows[0];
      return {
        journey: mapJourneyRow(latest),
        isExpired: Boolean(!latest.expires_at
          || Date.now() >= new Date(latest.expires_at).getTime()),
      };
    },
    async getPublicGuestViewByCodeHash(codeHash) {
      const rows = await db.query(
        `SELECT j.*, u.display_name AS owner_display_name, l.battery AS owner_battery_level,
           EXISTS (SELECT 1 FROM sos_events s
                   WHERE s.sender_uid = j.user_id AND s.status = 'active') AS has_active_sos,
           (j.expires_at IS NULL OR j.expires_at <= CURRENT_TIMESTAMP) AS is_expired
         FROM journeys j
         INNER JOIN users u ON u.uid = j.user_id
         LEFT JOIN locations l ON l.uid = j.user_id
         WHERE j.share_code_hash = $1
         ORDER BY (j.status = 'active' AND j.expires_at IS NOT NULL
                   AND j.expires_at > CURRENT_TIMESTAMP) DESC,
                  j.created_at DESC LIMIT 1`,
        [codeHash],
      );
      if (!rows.length) return null;
      const r = rows[0];
      return {
        journey: mapJourneyRow(r),
        ownerDisplayName: r.owner_display_name ?? null,
        batteryLevel: r.owner_battery_level != null ? Number(r.owner_battery_level) : null,
        hasActiveSos: Boolean(r.has_active_sos),
        isExpired: Boolean(r.is_expired),
      };
    },
    async listActiveSharedByUserId(userId) {
      const rows = await db.query(
        `SELECT * FROM journeys
         WHERE user_id = $1 AND status = 'active' AND share_code_hash IS NOT NULL
           AND expires_at IS NOT NULL AND expires_at > CURRENT_TIMESTAMP
         ORDER BY created_at DESC`,
        [userId],
      );
      return rows.map(mapJourneyRow);
    },
    async update(journeyId, patch, guard = undefined) {
      const run = async (tx) => {
      const cols = {
        status: 'status', adaptiveIntervalSeconds: 'adaptive_interval_seconds',
        estimatedArrival: 'estimated_arrival', latestSpeed: 'latest_speed',
        waypointCount: 'waypoint_count', encryptedWaypoints: 'encrypted_waypoints',
        nonce: 'nonce', mac: 'mac', encryptedLatestLocation: 'encrypted_latest_location',
        shareCodeHash: 'share_code_hash', cancelReason: 'cancel_reason',
      };
      const sets = [];
      const vals = [];
      for (const [key, col] of Object.entries(cols)) {
        if (patch[key] !== undefined) {
          vals.push(key === 'estimatedArrival' ? toIso(patch[key]) : patch[key]);
          sets.push(`${col} = $${vals.length}`);
        }
      }
      if (patch.recipientKeys !== undefined) {
        vals.push(JSON.stringify(patch.recipientKeys ?? {}));
        sets.push(`recipient_keys_json = $${vals.length}::jsonb`);
      }
      if (patch.expiresAt !== undefined) {
        vals.push(toIso(patch.expiresAt));
        sets.push(`expires_at = $${vals.length}`);
      }
      if (patch.status === 'completed') sets.push('completed_at = CURRENT_TIMESTAMP');
      if (patch.status === 'cancelled') sets.push('cancelled_at = CURRENT_TIMESTAMP');
      if (sets.length) {
        vals.push(journeyId);
        let where = `journey_id = $${vals.length}`;
        if (guard) {
          // Điều kiện nguyên tử chống PATCH đồng thời thu hồi/đổi mã.
          vals.push(guard.expectedShareCodeHash ?? null);
          where += ` AND share_code_hash IS NOT DISTINCT FROM $${vals.length}`;
          vals.push(guard.expectedExpiresAt ?? null);
          where += ` AND date_trunc('milliseconds', expires_at) IS NOT DISTINCT FROM date_trunc('milliseconds', $${vals.length}::timestamptz)`;
        }
        const rows = await tx.query(
          `UPDATE journeys SET ${sets.join(', ')} WHERE ${where} RETURNING journey_id`,
          vals,
        );
        if (guard && !rows.length) return null;
      } else if (guard) {
        const currentRows = await tx.query(
          'SELECT * FROM journeys WHERE journey_id = $1 LIMIT 1', [journeyId],
        );
        const current = currentRows.length ? mapJourneyRow(currentRows[0]) : null;
        if (!current) return null;
        const sameHash = (current.shareCodeHash ?? null) === (guard.expectedShareCodeHash ?? null);
        const curExpiry = current.expiresAt ? new Date(current.expiresAt).getTime() : null;
        const guardExpiry = guard.expectedExpiresAt
          ? new Date(guard.expectedExpiresAt).getTime()
          : null;
        if (!sameHash || curExpiry !== guardExpiry) return null;
        return current;
      }
      const finalRows = await tx.query(
        'SELECT * FROM journeys WHERE journey_id = $1 LIMIT 1', [journeyId],
      );
      return finalRows.length ? mapJourneyRow(finalRows[0]) : null;
      };
      const touchesCode = patch.shareCodeHash !== undefined || guard;
      if (!touchesCode || !db.withTransaction) return run(db);
      return db.withTransaction(async (tx) => {
        const curRows = await tx.query(
          'SELECT * FROM journeys WHERE journey_id = $1 FOR UPDATE', [journeyId],
        );
        if (!curRows.length) return null;
        const cur = mapJourneyRow(curRows[0]);
        const finalHash = patch.shareCodeHash !== undefined
          ? patch.shareCodeHash : cur.shareCodeHash;
        const finalStatus = patch.status !== undefined ? patch.status : cur.status;
        const finalExpiry = patch.expiresAt !== undefined
          ? patch.expiresAt : cur.expiresAt;
        if (finalHash && finalStatus === 'active' && finalExpiry &&
            Date.now() < new Date(finalExpiry).getTime()) {
          await lockAndAssertShareCodeUnique(tx, finalHash, journeyId);
        }
        return run(tx);
      });
    },
    async listAccessible(requesterUid) {
      const rows = await db.query(
        `SELECT * FROM journeys j
         WHERE EXISTS (SELECT 1 FROM family_members fm
                       WHERE fm.family_id = j.family_id AND fm.user_uid = $1
                         AND fm.status = 'active')
         ORDER BY j.created_at DESC LIMIT 100`,
        [requesterUid],
      );
      return rows.map(mapJourneyRow);
    },
  };

  async function chatRowToApi(row) {
    if (!row) return null;
    const isDirect = row.chat_type === 'direct';
    let memberUids;
    if (isDirect) {
      memberUids = [row.participant_a_uid, row.participant_b_uid].filter(Boolean);
    } else {
      const members = await families.listMembers(row.family_id);
      memberUids = members.map((m) => m.uid);
    }
    const typing = parseJson(row.typing_json, null);
    return {
      chatId: row.chat_id,
      familyId: row.family_id,
      chatType: isDirect ? 'direct' : 'group',
      chatName: row.chat_name,
      members: memberUids,
      typing: typing && Object.keys(typing).length ? typing : null,
      lastRead: parseJson(row.last_read_json, null),
      lastMessageAt: toIso(row.last_message_at),
      updatedAt: toIso(row.updated_at),
    };
  }

  const chats = {
    async getById(chatId) {
      const rows = await db.query(
        'SELECT * FROM family_chats WHERE chat_id = $1 LIMIT 1', [chatId],
      );
      return rows.length ? chatRowToApi(rows[0]) : null;
    },
    async getByFamilyId(familyId) {
      const rows = await db.query(
        "SELECT * FROM family_chats WHERE family_id = $1 AND chat_type = 'group' LIMIT 1",
        [familyId],
      );
      return rows.length ? chatRowToApi(rows[0]) : null;
    },
    async getOrCreateDirectChat(familyId, uidA, uidB) {
      const pair = [String(uidA).trim(), String(uidB).trim()].sort();
      const [a, b] = pair;
      if (!a || !b || a === b) return null;
      const pairKey = `${a}__${b}`;
      const chatId = `dm_${familyId}_${a}_${b}`;
      const existing = await db.query(
        "SELECT * FROM family_chats WHERE family_id = $1 AND chat_type = 'direct' AND direct_pair_key = $2 LIMIT 1",
        [familyId, pairKey],
      );
      if (existing.length) return chatRowToApi(existing[0]);
      const inserted = await db.query(
        `INSERT INTO family_chats
           (chat_id, family_id, chat_type, direct_pair_key, participant_a_uid, participant_b_uid, chat_name)
         VALUES ($1, $2, 'direct', $3, $4, $5, $6)
         ON CONFLICT (chat_id) DO UPDATE SET updated_at = CURRENT_TIMESTAMP
         RETURNING *`,
        [chatId, familyId, pairKey, a, b, 'Trò chuyện riêng'],
      );
      return inserted.length ? chatRowToApi(inserted[0]) : null;
    },
    async isMember(chatId, uid) {
      const chat = await chats.getById(chatId);
      return Boolean(chat && chat.members.includes(uid));
    },
    // Chat duy nhất của gia đình: chatId/members client gửi chỉ để định vị
    // gia đình chung; phòng thật là family_chats của gia đình đó.
    async upsertChat(chatId, members, { typing, hasTyping = false, familyId = null } = {}) {
      let chat = chatId ? await chats.getById(chatId) : null;
      if (!chat) {
        let famId = familyId;
        if (!famId && Array.isArray(members) && members.length >= 2) {
          famId = await families.resolveSharedFamilyId(members[0], members[1]);
        }
        if (!famId && Array.isArray(members) && members.length === 1) {
          famId = await families.resolveFamilyId(members[0], null);
        }
        if (!famId) return null;
        chat = await chats.getByFamilyId(famId);
        if (!chat) return null;
      }
      if (hasTyping) {
        await db.query(
          'UPDATE family_chats SET typing_json = $2::jsonb WHERE chat_id = $1',
          [chat.chatId, JSON.stringify(typing ?? {})],
        );
        chat = await chats.getById(chat.chatId);
      }
      return chat;
    },
    async listMessages(chatId) {
      const rows = await db.query(
        `${MESSAGE_SELECT} WHERE m.chat_id = $1 ORDER BY m.created_at ASC LIMIT 500`,
        [chatId],
      );
      return rows.map(mapMessageRow);
    },
    async getMessage(chatId, msgId) {
      const rows = await db.query(
        `${MESSAGE_SELECT} WHERE m.chat_id = $1 AND m.msg_id = $2 LIMIT 1`,
        [chatId, msgId],
      );
      return rows.length ? mapMessageRow(rows[0]) : null;
    },
    async createMessage(chatId, msg) {
      const chat = await chats.getById(chatId);
      if (!chat) return null;
      const rows = await db.query(
        `INSERT INTO family_messages
           (msg_id, chat_id, family_id, sender_uid, msg_type, ciphertext, nonce, mac,
            recipient_keys_json, is_ephemeral, ephemeral_duration, ephemeral_until,
            status, read_by_json)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9::jsonb,$10,$11,$12,$13,$14::jsonb)
         RETURNING *`,
        [
          msg.id, chatId, chat.familyId, msg.senderUid,
          ['text', 'image', 'audio', 'location_pin', 'system_alert', 'task_notice']
            .includes(msg.type) ? msg.type : 'text',
          msg.ciphertextBase64, msg.nonceBase64, msg.macBase64,
          JSON.stringify(msg.recipientKeys ?? {}),
          Boolean(msg.ephemeral), msg.ephemeralDuration ?? null,
          toIso(msg.ephemeralUntil), msg.status ?? 'sent',
          JSON.stringify(msg.readBy ?? []),
        ],
      );
      await db.query(
        'UPDATE family_chats SET last_message_at = CURRENT_TIMESTAMP WHERE chat_id = $1',
        [chatId],
      );
      const userRow = msg.senderUid
        ? await db.query(
            'SELECT display_name, email, photo_url FROM users WHERE uid = $1',
            [msg.senderUid],
          )
        : [];
      return mapMessageRow({
        ...rows[0],
        sender_name: userRow[0]?.display_name ?? msg.senderName ?? null,
        sender_email: userRow[0]?.email ?? msg.senderEmail ?? null,
        sender_photo_url: userRow[0]?.photo_url ?? msg.senderPhotoUrl ?? null,
      });
    },
    async updateMessageStatus(chatId, msgId, { status, readByUid }) {
      const current = await chats.getMessage(chatId, msgId);
      if (!current) return null;
      const readBy = [...current.readBy];
      if (readByUid && !readBy.includes(readByUid)) readBy.push(readByUid);
      await db.query(
        `UPDATE family_messages
         SET status = COALESCE($3, status), read_by_json = $4::jsonb
         WHERE chat_id = $1 AND msg_id = $2`,
        [chatId, msgId, status ?? null, JSON.stringify(readBy)],
      );
      return chats.getMessage(chatId, msgId);
    },
    async deleteMessage(chatId, msgId) {
      await db.query(
        'DELETE FROM family_messages WHERE chat_id = $1 AND msg_id = $2',
        [chatId, msgId],
      );
    },
  };

  const calls = {
    async getById(callId) {
      const rows = await db.query(`${CALL_SELECT} WHERE c.call_id = $1 LIMIT 1`, [callId]);
      return rows.length ? mapCallRow(rows[0]) : null;
    },
    async isParticipant(callId, uid) {
      const call = await calls.getById(callId);
      return Boolean(call && (call.callerUid === uid || call.receiverUid === uid));
    },
    async create(call) {
      await ensureUserExists(db, call.callerUid, null, call.callerName ?? null);
      await ensureUserExists(db, call.receiverUid, null, call.receiverName ?? null);
      const familyId = call.familyId
        ?? await families.resolveSharedFamilyId(call.callerUid, call.receiverUid);
      if (!familyId) throw familyRequiredError();
      await db.query(
        `UPDATE family_calls SET status = 'ended', ended_at = CURRENT_TIMESTAMP
         WHERE caller_uid = $1 AND status = 'ringing'`,
        [call.callerUid],
      );
      await db.query(
        `INSERT INTO family_calls
           (call_id, family_id, caller_uid, receiver_uid, status, call_type, is_encrypted)
         VALUES ($1,$2,$3,$4,'ringing',$5,$6)`,
        [
          call.callId, familyId, call.callerUid, call.receiverUid,
          call.type === 'video' ? 'video' : 'voice', call.isEncrypted !== false,
        ],
      );
      return calls.getById(call.callId);
    },
    async update(callId, patch) {
      const current = await calls.getById(callId);
      if (!current) return null;
      const sets = [];
      const vals = [];
      if (patch.status !== undefined) {
        vals.push(patch.status);
        sets.push(`status = $${vals.length}`);
        if (patch.status === 'connected') sets.push('connected_at = COALESCE(connected_at, CURRENT_TIMESTAMP)');
        if (['ended', 'rejected', 'busy', 'missed'].includes(patch.status)) {
          sets.push('ended_at = COALESCE(ended_at, CURRENT_TIMESTAMP)');
        }
      }
      if (patch.sdpOffer !== undefined) {
        vals.push(JSON.stringify(patch.sdpOffer ?? null));
        sets.push(`sdp_offer_json = $${vals.length}::jsonb`);
      }
      if (patch.sdpAnswer !== undefined) {
        vals.push(JSON.stringify(patch.sdpAnswer ?? null));
        sets.push(`sdp_answer_json = $${vals.length}::jsonb`);
      }
      if (patch.appendCallerCandidate) {
        vals.push(JSON.stringify([patch.appendCallerCandidate]));
        sets.push(`caller_candidates_json = caller_candidates_json || $${vals.length}::jsonb`);
      }
      if (patch.appendReceiverCandidate) {
        vals.push(JSON.stringify([patch.appendReceiverCandidate]));
        sets.push(`receiver_candidates_json = receiver_candidates_json || $${vals.length}::jsonb`);
      }
      if (sets.length) {
        vals.push(callId);
        await db.query(
          `UPDATE family_calls SET ${sets.join(', ')} WHERE call_id = $${vals.length}`,
          vals,
        );
      }
      return calls.getById(callId);
    },
    async listIncoming(receiverUid) {
      const rows = await db.query(
        `${CALL_SELECT} WHERE c.receiver_uid = $1 AND c.status = 'ringing'
         ORDER BY c.created_at DESC`,
        [receiverUid],
      );
      return rows.map(mapCallRow);
    },
    async listOutgoing(callerUid) {
      const rows = await db.query(
        `${CALL_SELECT} WHERE c.caller_uid = $1
           AND c.status NOT IN ('ended', 'rejected', 'busy', 'missed')
         ORDER BY c.created_at DESC`,
        [callerUid],
      );
      return rows.map(mapCallRow);
    },
    async delete(callId) {
      await db.query('DELETE FROM family_calls WHERE call_id = $1', [callId]);
    },
  };

  const devices = {
    async upsertDevice(data) {
      await ensureUserExists(db, data.uid);
      const raspFlags = data.raspFlags && typeof data.raspFlags === 'object' ? data.raspFlags : {};
      const rows = await db.query(
        `INSERT INTO user_devices
           (device_id, uid, device_name, platform, app_version,
            public_key_fingerprint, signing_public_key_spki, signing_key_fingerprint,
            is_rooted, rasp_flags_json, status, last_ip, last_seen_at)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10::jsonb,$11,$12,CURRENT_TIMESTAMP)
         ON CONFLICT (device_id) DO UPDATE SET
           uid = EXCLUDED.uid,
           device_name = COALESCE(EXCLUDED.device_name, user_devices.device_name),
           platform = COALESCE(EXCLUDED.platform, user_devices.platform),
           app_version = COALESCE(EXCLUDED.app_version, user_devices.app_version),
           public_key_fingerprint = COALESCE(EXCLUDED.public_key_fingerprint, user_devices.public_key_fingerprint),
           signing_public_key_spki = COALESCE(EXCLUDED.signing_public_key_spki, user_devices.signing_public_key_spki),
           signing_key_fingerprint = COALESCE(EXCLUDED.signing_key_fingerprint, user_devices.signing_key_fingerprint),
           is_rooted = EXCLUDED.is_rooted,
           rasp_flags_json = EXCLUDED.rasp_flags_json,
           status = CASE WHEN user_devices.status IN ('wipe_pending', 'revoked')
                         THEN user_devices.status ELSE EXCLUDED.status END,
           last_ip = COALESCE(EXCLUDED.last_ip, user_devices.last_ip),
           last_seen_at = CURRENT_TIMESTAMP
         RETURNING *`,
        [
          data.deviceId, data.uid, data.deviceName ?? null,
          ['android', 'ios', 'web'].includes(data.platform) ? data.platform : 'android',
          data.appVersion ?? null, data.publicKeyFingerprint ?? null,
          data.signingPublicKeySpki ?? null, data.signingKeyFingerprint ?? null,
          Boolean(data.isRooted || raspFlags.rooted), JSON.stringify(raspFlags),
          data.status ?? 'active', data.lastIp ?? null,
        ],
      );
      return mapDeviceRow(rows[0]);
    },
    async getById(deviceId) {
      const rows = await db.query(
        'SELECT * FROM user_devices WHERE device_id = $1 LIMIT 1', [deviceId],
      );
      return rows.length ? mapDeviceRow(rows[0]) : null;
    },
    async listByUid(uid) {
      const rows = await db.query(
        'SELECT * FROM user_devices WHERE uid = $1 ORDER BY last_seen_at DESC', [uid],
      );
      return rows.map(mapDeviceRow);
    },
    async listAll({ limit = 200 } = {}) {
      const safeLimit = Math.min(500, Math.max(1, Number(limit) || 200));
      const rows = await db.query(
        `SELECT d.*, u.email AS owner_email, u.display_name AS owner_display_name,
           u.account_status AS owner_account_status
         FROM user_devices d INNER JOIN users u ON u.uid = d.uid
         ORDER BY d.last_seen_at DESC LIMIT $1`,
        [safeLimit],
      );
      const out = [];
      for (const r of rows) {
        const cmds = await db.query(
          `SELECT * FROM remote_commands
           WHERE target_uid = $1 AND (target_device_id IS NULL OR target_device_id = $2)
           ORDER BY created_at DESC LIMIT 1`,
          [r.uid, r.device_id],
        );
        out.push({
          ...mapDeviceRow(r),
          ownerEmail: r.owner_email ?? null,
          ownerDisplayName: r.owner_display_name ?? null,
          ownerAccountStatus: r.owner_account_status ?? 'active',
          lastCommand: cmds.length ? mapRemoteCommandRow(cmds[0]) : null,
        });
      }
      return out;
    },
    async updateStatus(deviceId, status) {
      const rows = await db.query(
        `UPDATE user_devices SET status = $2, last_seen_at = CURRENT_TIMESTAMP
         WHERE device_id = $1 RETURNING *`,
        [deviceId, status],
      );
      return rows.length ? mapDeviceRow(rows[0]) : null;
    },
    async markUserDevicesStatus(uid, status, targetDeviceId = null) {
      const rows = await db.query(
        `UPDATE user_devices SET status = $2, last_seen_at = CURRENT_TIMESTAMP
         WHERE uid = $1 AND ($3::text IS NULL OR device_id = $3) RETURNING *`,
        [uid, status, targetDeviceId],
      );
      return rows.map(mapDeviceRow);
    },
    async getStats() {
      const rows = await db.query(
        `SELECT COUNT(*)::int AS total,
           COUNT(*) FILTER (WHERE is_rooted = TRUE OR status <> 'active')::int AS flagged
         FROM user_devices`,
      );
      return {
        totalDevices: Number(rows[0]?.total ?? 0),
        rootedOrFlaggedDevices: Number(rows[0]?.flagged ?? 0),
      };
    },
  };

  function mapSecurityEventRow(r) {
    return {
      eventId: r.event_id,
      familyId: r.family_id ?? null,
      uid: r.uid ?? null,
      deviceId: r.device_id ?? null,
      eventType: r.event_type,
      severity: r.severity,
      ipAddress: r.ip_address ?? null,
      metadata: parseJson(r.metadata_json, {}),
      createdAt: toIso(r.created_at),
    };
  }
  const securityEvents = {
    async create(evt) {
      if (evt.uid) await ensureUserExists(db, evt.uid).catch(() => null);
      const familyId = evt.familyId
        ?? (evt.uid ? await families.resolveFamilyId(evt.uid, null).catch(() => null) : null);
      const rows = await db.query(
        `INSERT INTO security_events
           (event_id, family_id, uid, device_id, event_type, severity, ip_address, metadata_json)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8::jsonb) RETURNING *`,
        [
          evt.eventId, familyId, evt.uid ?? null, evt.deviceId ?? null,
          evt.eventType, evt.severity, evt.ipAddress ?? null,
          JSON.stringify(evt.metadata ?? {}),
        ],
      );
      return mapSecurityEventRow(rows[0]);
    },
    async list({ severity = null, eventType = null, limit = 50 } = {}) {
      const safeLimit = Math.min(200, Math.max(1, Number(limit) || 50));
      const rows = await db.query(
        `SELECT * FROM security_events
         WHERE ($1::text IS NULL OR severity = $1)
           AND ($2::text IS NULL OR event_type = $2)
         ORDER BY created_at DESC LIMIT $3`,
        [severity, eventType, safeLimit],
      );
      return rows.map(mapSecurityEventRow);
    },
    async getOverviewLast24h() {
      const rows = await db.query(
        `SELECT severity, event_type, COUNT(*)::int AS n FROM security_events
         WHERE created_at >= CURRENT_TIMESTAMP - INTERVAL '24 hours'
         GROUP BY severity, event_type`,
      );
      const bySeverity = { LOW: 0, MEDIUM: 0, HIGH: 0, CRITICAL: 0 };
      const byType = {};
      let total = 0;
      for (const r of rows) {
        total += Number(r.n);
        bySeverity[r.severity] = (bySeverity[r.severity] ?? 0) + Number(r.n);
        byType[r.event_type] = (byType[r.event_type] ?? 0) + Number(r.n);
      }
      return { total, bySeverity, byType };
    },
  };

  function mapRemoteCommandRow(r) {
    return {
      commandId: r.command_id,
      targetUid: r.target_uid,
      targetDeviceId: r.target_device_id ?? null,
      issuedByUid: r.issued_by_uid,
      commandType: r.command_type,
      status: r.status,
      reason: r.reason ?? null,
      createdAt: toIso(r.created_at),
      acknowledgedAt: toIso(r.acknowledged_at),
    };
  }
  const remoteCommands = {
    async create(cmd) {
      await ensureUserExists(db, cmd.targetUid);
      await ensureUserExists(db, cmd.issuedByUid);
      let targetDeviceId = cmd.targetDeviceId ?? null;
      if (targetDeviceId) {
        const dev = await db.query(
          'SELECT device_id FROM user_devices WHERE device_id = $1', [targetDeviceId],
        );
        if (!dev.length) targetDeviceId = null;
      }
      const rows = await db.query(
        `INSERT INTO remote_commands
           (command_id, target_uid, target_device_id, issued_by_uid, command_type, status, reason)
         VALUES ($1,$2,$3,$4,$5,$6,$7) RETURNING *`,
        [
          cmd.commandId, cmd.targetUid, targetDeviceId, cmd.issuedByUid,
          cmd.commandType, cmd.status ?? 'pending', cmd.reason ?? null,
        ],
      );
      return mapRemoteCommandRow(rows[0]);
    },
    async getById(commandId) {
      const rows = await db.query(
        'SELECT * FROM remote_commands WHERE command_id = $1 LIMIT 1', [commandId],
      );
      return rows.length ? mapRemoteCommandRow(rows[0]) : null;
    },
    async listPendingForUser(targetUid, { deviceId = null } = {}) {
      const rows = await db.query(
        `SELECT * FROM remote_commands
         WHERE target_uid = $1 AND status IN ('pending', 'delivered')
           AND ($2::text IS NULL OR target_device_id IS NULL OR target_device_id = $2)
         ORDER BY created_at ASC`,
        [targetUid, deviceId],
      );
      return rows.map(mapRemoteCommandRow);
    },
    async acknowledge(commandId, actorUid) {
      const current = await remoteCommands.getById(commandId);
      if (!current) return null;
      if (current.targetUid !== actorUid) return { forbidden: true };
      const rows = await db.query(
        `UPDATE remote_commands SET status = 'acknowledged',
           acknowledged_at = CURRENT_TIMESTAMP
         WHERE command_id = $1 RETURNING *`,
        [commandId],
      );
      return mapRemoteCommandRow(rows[0]);
    },
  };

  const deadManSwitches = {
    async ensureSchema() { return true; },
    async create(input) {
      assertZeroKnowledgeDmsField('encryptedLocation', input.encryptedLocation);
      assertZeroKnowledgeDmsField('encryptedNote', input.encryptedNote);
      assertZeroKnowledgeDmsField('encryptedEvent', input.encryptedEvent);
      const familyId = input.familyId
        ?? await families.resolveFamilyId(input.userId, null);
      if (!familyId) throw familyRequiredError();
      const noteValue = input.encryptedNote ?? input.encryptedEvent ?? null;
      return db.withTransaction(async (tx) => {
        await ensureUserExists(tx, input.userId);
        await tx.query('SELECT uid FROM users WHERE uid = $1 FOR UPDATE', [input.userId]);
        await tx.query(
          `UPDATE dead_man_switches SET status = 'cancelled',
             resolved_at = CURRENT_TIMESTAMP
           WHERE user_id = $1 AND status = 'armed'`,
          [input.userId],
        );
        try {
          const rows = await tx.query(
            `INSERT INTO dead_man_switches
               (id, family_id, user_id, status, duration_sec, grace_period_sec,
                expires_at, encrypted_location, encrypted_note, recipient_keys_json,
                trust_circle_keys_json)
             VALUES ($1,$2,$3,'armed',$4,$5,$6,$7,$8,$9::jsonb,$10::jsonb)
             ON CONFLICT (id) DO NOTHING
             RETURNING *`,
            [
              input.id, familyId, input.userId, Number(input.durationSec),
              Number(input.gracePeriodSec ?? 60), toIso(input.expiresAt),
              input.encryptedLocation ?? null, noteValue,
              JSON.stringify(input.recipientKeys ?? {}),
              JSON.stringify(input.trustCircleKeys ?? {}),
            ],
          );
          if (!rows.length) {
            const conflict = new Error('Dead man switch id already exists');
            conflict.status = 409;
            conflict.statusCode = 409;
            conflict.code = 'DMS_ID_CONFLICT';
            throw conflict;
          }
          return mapDmsRow(rows[0]);
        } catch (err) {
          if (err?.code === '23505') {
            const conflict = new Error('Dead man switch id already exists');
            conflict.status = 409;
            conflict.statusCode = 409;
            conflict.code = 'DMS_ID_CONFLICT';
            throw conflict;
          }
          throw err;
        }
      });
    },
    async getById(id) {
      const rows = await db.query(
        'SELECT * FROM dead_man_switches WHERE id = $1 LIMIT 1', [id],
      );
      return rows.length ? mapDmsRow(rows[0]) : null;
    },
    async getActiveByUserId(userId) {
      const rows = await db.query(
        `SELECT * FROM dead_man_switches WHERE user_id = $1 AND status = 'armed'
         ORDER BY created_at DESC LIMIT 1`,
        [userId],
      );
      return rows.length ? mapDmsRow(rows[0]) : null;
    },
    async updateHeartbeat(
      id,
      userId,
      { encryptedLocation, encryptedNote, encryptedEvent, recipientKeys, trustCircleKeys } = {},
    ) {
      assertZeroKnowledgeDmsField('encryptedLocation', encryptedLocation);
      assertZeroKnowledgeDmsField('encryptedNote', encryptedNote);
      assertZeroKnowledgeDmsField('encryptedEvent', encryptedEvent);
      const current = await deadManSwitches.getById(id);
      if (!current) return null;
      if (current.userId !== userId) return { forbidden: true };
      if (current.status !== 'armed') return { notArmed: true, record: current };
      const noteValue = encryptedNote !== undefined ? encryptedNote : encryptedEvent;
      const rows = await db.query(
        `UPDATE dead_man_switches SET
           encrypted_location = COALESCE($2, encrypted_location),
           encrypted_note = COALESCE($3, encrypted_note),
           recipient_keys_json = COALESCE($4::jsonb, recipient_keys_json),
           trust_circle_keys_json = COALESCE($5::jsonb, trust_circle_keys_json),
           last_heartbeat_at = CURRENT_TIMESTAMP
         WHERE id = $1 AND status = 'armed' RETURNING *`,
        [
          id, encryptedLocation ?? null, noteValue ?? null,
          recipientKeys ? JSON.stringify(recipientKeys) : null,
          trustCircleKeys ? JSON.stringify(trustCircleKeys) : null,
        ],
      );
      if (!rows.length) {
        const latest = await deadManSwitches.getById(id);
        return latest ? { notArmed: true, record: latest } : null;
      }
      return mapDmsRow(rows[0]);
    },
    async extend(id, userId, addSeconds) {
      const current = await deadManSwitches.getById(id);
      if (!current) return null;
      if (current.userId !== userId) return { forbidden: true };
      if (current.status !== 'armed') return { notArmed: true, record: current };
      const baseMs = Math.max(Date.now(), new Date(current.expiresAt).getTime());
      const rows = await db.query(
        `UPDATE dead_man_switches
         SET expires_at = $2, duration_sec = duration_sec + $3
         WHERE id = $1 AND status = 'armed' RETURNING *`,
        [id, new Date(baseMs + Number(addSeconds) * 1000).toISOString(), Number(addSeconds)],
      );
      return rows.length ? mapDmsRow(rows[0]) : { notArmed: true, record: await deadManSwitches.getById(id) };
    },
    async markCheckedIn(id, userId) {
      return deadManSwitches.transition(id, userId, 'checked_in');
    },
    async markCancelled(id, userId) {
      return deadManSwitches.transition(id, userId, 'cancelled');
    },
    async transition(id, userId, status) {
      const current = await deadManSwitches.getById(id);
      if (!current) return null;
      if (current.userId !== userId) return { forbidden: true };
      if (current.status !== 'armed') return { notArmed: true, record: current };
      const rows = await db.query(
        `UPDATE dead_man_switches SET status = $2, resolved_at = CURRENT_TIMESTAMP
         WHERE id = $1 AND status = 'armed' RETURNING *`,
        [id, status],
      );
      return rows.length ? mapDmsRow(rows[0]) : { notArmed: true, record: await deadManSwitches.getById(id) };
    },
    async triggerAtomic(timerId, buildSosInput, options = {}) {
      const { enforceExpired = false, now: nowInput = new Date() } = options ?? {};
      return db.withTransaction(async (tx) => {
        const lockedRows = await tx.query(
          'SELECT * FROM dead_man_switches WHERE id = $1 FOR UPDATE',
          [timerId],
        );
        if (!lockedRows.length) return null;
        const row = lockedRows[0];

        const isArmed = row.status === 'armed';
        const isOrphan = row.status === 'triggered' && !row.triggered_sos_id;
        if (!isArmed && !isOrphan) return null;

        if (isArmed && enforceExpired) {
          const checkNowMs =
            nowInput instanceof Date ? nowInput.getTime() : new Date(nowInput).getTime();
          const expiresMs = new Date(row.expires_at).getTime();
          if (
            Number.isFinite(checkNowMs) &&
            Number.isFinite(expiresMs) &&
            expiresMs > checkNowMs
          ) {
            return null;
          }
        }

        let claimedRow = row;
        if (isArmed) {
          const claimedRows = await tx.query(
            `UPDATE dead_man_switches
             SET status = 'triggered',
                 resolved_at = COALESCE(resolved_at, CURRENT_TIMESTAMP)
             WHERE id = $1 AND status = 'armed'
             RETURNING *`,
            [timerId],
          );
          if (!claimedRows.length) return null;
          claimedRow = claimedRows[0];
        }

        const claimedTimer = mapDmsRow(claimedRow);
        const deterministicNonce = `dms_trigger_${claimedTimer.id}`;

        const existingSosRows = await tx.query(
          `${SOS_SELECT} WHERE s.sender_uid = $1 AND s.nonce = $2 LIMIT 1`,
          [claimedTimer.userId, deterministicNonce],
        );
        if (existingSosRows.length) {
          const existingSos = mapSosRow(existingSosRows[0]);
          const linkedRows = await tx.query(
            `UPDATE dead_man_switches
             SET triggered_sos_id = $2,
                 resolved_at = COALESCE(resolved_at, CURRENT_TIMESTAMP)
             WHERE id = $1
             RETURNING *`,
            [claimedTimer.id, existingSos.sosId],
          );
          return {
            timer: linkedRows.length
              ? mapDmsRow(linkedRows[0])
              : { ...claimedTimer, triggeredSosId: existingSos.sosId },
            sosEvent: existingSos,
            recovered: isOrphan,
            reusedExistingSos: true,
          };
        }

        const sosInput = typeof buildSosInput === 'function'
          ? await buildSosInput(claimedTimer)
          : (buildSosInput ?? {});

        if (!sosInput || !sosInput.encryptedEvent || !sosInput.encryptedLocation) {
          throw new Error('triggerAtomic requires encryptedEvent and encryptedLocation');
        }

        const sosId = String(sosInput.sosId || `sos_dms_${crypto.randomUUID()}`).trim();
        const familyId = sosInput.familyId ?? claimedTimer.familyId;
        if (!familyId) throw familyRequiredError();
        const senderUid = sosInput.senderUid ?? claimedTimer.userId;
        const nonce = sosInput.nonce ?? deterministicNonce;

        await ensureUserExists(
          tx,
          senderUid,
          sosInput.senderEmail ?? null,
          sosInput.senderName ?? null,
        );

        let insertedSos = null;
        let reusedExistingSos = false;

        await tx.query('SAVEPOINT sp_dms_sos_insert');
        try {
          const sosRows = await tx.query(
            `INSERT INTO sos_events
               (sos_id, family_id, sender_uid, status, trigger_source, encrypted_event,
                encrypted_location, encrypted_audio, audio_duration_sec, audio_mime_type,
                nonce, session_key_id, recipient_keys_json)
             VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13::jsonb)
             RETURNING *`,
            [
              sosId,
              familyId,
              senderUid,
              sosInput.status ?? 'active',
              sosInput.triggerSource ?? 'dead_man_switch',
              sosInput.encryptedEvent,
              sosInput.encryptedLocation,
              sosInput.encryptedAudio ?? null,
              sosInput.audioDurationSec ?? null,
              sosInput.audioMimeType ?? null,
              nonce,
              sosInput.sessionKeyId ?? null,
              JSON.stringify(sosInput.recipientKeys ?? {}),
            ],
          );
          await tx.query('RELEASE SAVEPOINT sp_dms_sos_insert');
          const userRows = await tx.query(
            'SELECT display_name, email FROM users WHERE uid = $1',
            [senderUid],
          );
          insertedSos = mapSosRow({
            ...sosRows[0],
            sender_name: userRows[0]?.display_name ?? sosInput.senderName,
            sender_email: userRows[0]?.email ?? sosInput.senderEmail ?? null,
          });
        } catch (err) {
          await tx.query('ROLLBACK TO SAVEPOINT sp_dms_sos_insert');
          if (err?.code === '23505') {
            const dupRows = await tx.query(
              `${SOS_SELECT} WHERE (s.sender_uid = $1 AND s.nonce = $2) OR s.sos_id = $3 LIMIT 1`,
              [senderUid, nonce, sosId],
            );
            if (!dupRows.length) throw err;
            insertedSos = mapSosRow(dupRows[0]);
            reusedExistingSos = true;
          } else {
            throw err;
          }
        }

        const linkedRows = await tx.query(
          `UPDATE dead_man_switches
           SET triggered_sos_id = $2,
               resolved_at = COALESCE(resolved_at, CURRENT_TIMESTAMP)
           WHERE id = $1
           RETURNING *`,
          [claimedTimer.id, insertedSos.sosId],
        );

        return {
          timer: linkedRows.length
            ? mapDmsRow(linkedRows[0])
            : { ...claimedTimer, triggeredSosId: insertedSos.sosId },
          sosEvent: insertedSos,
          recovered: isOrphan,
          reusedExistingSos,
        };
      });
    },
    // triggered_sos_id là FK tới sos_events: chỉ gắn sau khi SOS đã tạo
    // (linkTriggeredSos), claim chỉ đổi trạng thái để chống kích hoạt trùng.
    async claimAndTrigger(id, _sosId = null) {
      const rows = await db.query(
        `UPDATE dead_man_switches
         SET status = 'triggered', resolved_at = CURRENT_TIMESTAMP
         WHERE id = $1 AND status = 'armed' RETURNING *`,
        [id],
      );
      return rows.length ? mapDmsRow(rows[0]) : null;
    },
    async linkTriggeredSos(id, sosId) {
      const rows = await db.query(
        `UPDATE dead_man_switches SET triggered_sos_id = $2
         WHERE id = $1 RETURNING *`,
        [id, sosId],
      );
      return rows.length ? mapDmsRow(rows[0]) : null;
    },
    async listExpiredArmed({ now = new Date(), limit = 100 } = {}) {
      const rows = await db.query(
        `SELECT * FROM dead_man_switches
         WHERE status = 'armed' AND expires_at <= $1
         ORDER BY expires_at ASC LIMIT $2`,
        [toIso(now), Math.max(1, Math.min(500, Number(limit) || 100))],
      );
      return rows.map(mapDmsRow);
    },
    async listOrphanedTriggered({ limit = 100 } = {}) {
      const rows = await db.query(
        `SELECT * FROM dead_man_switches
         WHERE status = 'triggered' AND triggered_sos_id IS NULL
         ORDER BY updated_at ASC LIMIT $1`,
        [Math.max(1, Math.min(500, Number(limit) || 100))],
      );
      return rows.map(mapDmsRow);
    },
  };

  const evidenceLedger = {
    async ensureSchema() { return true; },
    async append(entry) {
      await ensureUserExists(db, entry.senderUid);
      const rows = await db.query(
        `INSERT INTO sos_evidence_ledger
           (id, sos_id, seq, event_type, sender_uid, device_id, captured_at,
            payload_hash, prev_hash, entry_hash, signature, signer_type,
            signing_public_key_spki, signing_key_fingerprint)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14)
         RETURNING *`,
        [
          entry.id, entry.sosId, Number(entry.seq), entry.eventType, entry.senderUid,
          entry.deviceId, toIso(entry.capturedAt), entry.payloadHash, entry.prevHash,
          entry.entryHash, entry.signature, entry.signerType ?? 'device_keystore',
          entry.signingPublicKeySpki ?? null, entry.signingKeyFingerprint ?? null,
        ],
      );
      return mapEvidenceRow(rows[0]);
    },
    async listBySosId(sosId) {
      const rows = await db.query(
        'SELECT * FROM sos_evidence_ledger WHERE sos_id = $1 ORDER BY seq ASC',
        [sosId],
      );
      return rows.map(mapEvidenceRow);
    },
    async getLatestBySosId(sosId) {
      const rows = await db.query(
        'SELECT * FROM sos_evidence_ledger WHERE sos_id = $1 ORDER BY seq DESC LIMIT 1',
        [sosId],
      );
      return rows.length ? mapEvidenceRow(rows[0]) : null;
    },
    async getSummaryBySosIds(sosIds = []) {
      const out = {};
      if (!sosIds.length) return out;
      const rows = await db.query(
        `SELECT sos_id, COUNT(*)::int AS n FROM sos_evidence_ledger
         WHERE sos_id = ANY($1) GROUP BY sos_id`,
        [sosIds],
      );
      for (const sosId of sosIds) {
        const hit = rows.find((r) => r.sos_id === sosId);
        const count = Number(hit?.n ?? 0);
        out[sosId] = {
          evidenceCount: count,
          evidenceChainStatus: count > 0 ? 'signed' : 'unsigned',
        };
      }
      return out;
    },
  };
  function mapEvidenceRow(r) {
    return {
      id: r.id, sosId: r.sos_id, seq: Number(r.seq), eventType: r.event_type,
      senderUid: r.sender_uid, deviceId: r.device_id, capturedAt: toIso(r.captured_at),
      payloadHash: r.payload_hash, prevHash: r.prev_hash, entryHash: r.entry_hash,
      signature: r.signature, signerType: r.signer_type ?? 'device_keystore',
      signingPublicKeySpki: r.signing_public_key_spki ?? null,
      signingKeyFingerprint: r.signing_key_fingerprint ?? null,
      createdAt: toIso(r.created_at),
    };
  }

  function mapTrustContactRow(r) {
    if (!r) return null;
    return {
      contactId: r.contact_id,
      ownerUid: r.owner_uid,
      familyId: r.family_id,
      trustedUid: r.trusted_uid,
      contactName: r.contact_name,
      relationshipLabel: r.relationship_label,
      status: r.status,
      defaultTtlMinutes: Number(r.default_ttl_minutes ?? 120),
      trustedDisplayName: r.trusted_display_name ?? null,
      trustedEmail: r.trusted_email ?? null,
      trustedPublicKey: r.trusted_public_key ?? null,
      ownerDisplayName: r.owner_display_name ?? null,
      ownerEmail: r.owner_email ?? null,
      ownerPublicKey: r.owner_public_key ?? null,
      createdAt: toIso(r.created_at),
      updatedAt: toIso(r.updated_at),
    };
  }

  function mapTrustGrantRow(r) {
    if (!r) return null;
    return {
      grantId: r.grant_id,
      contactId: r.contact_id,
      sosId: r.sos_id,
      ownerUid: r.owner_uid,
      trustedUid: r.trusted_uid,
      encryptedSosKey: r.encrypted_sos_key ?? null,
      status: r.status,
      expiresAt: toIso(r.expires_at),
      revokedAt: toIso(r.revoked_at),
      createdAt: toIso(r.created_at),
      contactName: r.contact_name ?? null,
      relationshipLabel: r.relationship_label ?? null,
      ownerName: r.owner_name ?? null,
    };
  }

  const TRUST_CONTACT_SELECT = `
    SELECT c.*,
           tu.display_name AS trusted_display_name,
           tu.email AS trusted_email,
           tu.public_key AS trusted_public_key,
           ou.display_name AS owner_display_name,
           ou.email AS owner_email,
           ou.public_key AS owner_public_key
    FROM trust_circle_contacts c
    INNER JOIN users tu ON tu.uid = c.trusted_uid
    INNER JOIN users ou ON ou.uid = c.owner_uid`;

  const trustCircle = {
    async listContactsForUser(uid) {
      const ownedRows = await db.query(
        `${TRUST_CONTACT_SELECT}
         WHERE c.owner_uid = $1 AND c.status IN ('pending', 'active')
         ORDER BY c.created_at DESC`,
        [uid],
      );
      const incomingRows = await db.query(
        `${TRUST_CONTACT_SELECT}
         WHERE c.trusted_uid = $1 AND c.status IN ('pending', 'active')
         ORDER BY c.created_at DESC`,
        [uid],
      );
      return {
        owned: ownedRows.map(mapTrustContactRow),
        incoming: incomingRows.map(mapTrustContactRow),
      };
    },

    async getContactById(contactId) {
      const rows = await db.query(
        `${TRUST_CONTACT_SELECT} WHERE c.contact_id = $1 LIMIT 1`,
        [contactId],
      );
      return rows.length ? mapTrustContactRow(rows[0]) : null;
    },

    async createOrReactivateContact({
      contactId,
      ownerUid,
      familyId,
      trustedUid,
      contactName,
      relationshipLabel = 'Hàng xóm / Người thân',
      defaultTtlMinutes = 120,
    }) {
      await ensureUserExists(db, ownerUid);
      await ensureUserExists(db, trustedUid);
      const rows = await db.query(
        `INSERT INTO trust_circle_contacts
           (contact_id, owner_uid, family_id, trusted_uid, contact_name,
            relationship_label, status, default_ttl_minutes)
         VALUES ($1, $2, $3, $4, $5, $6, 'pending', $7)
         ON CONFLICT (owner_uid, trusted_uid) DO UPDATE SET
           family_id = EXCLUDED.family_id,
           contact_name = EXCLUDED.contact_name,
           relationship_label = EXCLUDED.relationship_label,
           status = 'pending',
           default_ttl_minutes = EXCLUDED.default_ttl_minutes
         RETURNING contact_id`,
        [
          contactId,
          ownerUid,
          familyId,
          trustedUid,
          contactName,
          relationshipLabel,
          Number(defaultTtlMinutes),
        ],
      );
      return trustCircle.getContactById(rows[0].contact_id);
    },

    async respondContact(contactId, trustedUid, action) {
      const current = await trustCircle.getContactById(contactId);
      if (!current) return null;
      if (current.trustedUid !== trustedUid) return { forbidden: true };
      if (current.status !== 'pending') return { notPending: true, contact: current };
      const nextStatus = action === 'accept' ? 'active' : 'revoked';
      await db.query(
        'UPDATE trust_circle_contacts SET status = $2 WHERE contact_id = $1',
        [contactId, nextStatus],
      );
      return { contact: await trustCircle.getContactById(contactId) };
    },

    async revokeContact(contactId, actorUid) {
      const current = await trustCircle.getContactById(contactId);
      if (!current) return null;
      if (current.ownerUid !== actorUid && current.trustedUid !== actorUid) {
        return { forbidden: true };
      }
      await db.withTransaction(async (tx) => {
        await tx.query(
          "UPDATE trust_circle_contacts SET status = 'revoked' WHERE contact_id = $1",
          [contactId],
        );
        await tx.query(
          `UPDATE trust_circle_grants
           SET status = 'revoked', revoked_at = CURRENT_TIMESTAMP
           WHERE contact_id = $1 AND status = 'active'`,
          [contactId],
        );
      });
      return { ok: true, contactId };
    },

    async issueGrantsForSos({ sosId, ownerUid, trustCircleKeys = {}, now = new Date() }) {
      const activeContacts = await db.query(
        `SELECT * FROM trust_circle_contacts
         WHERE owner_uid = $1 AND status = 'active'`,
        [ownerUid],
      );
      const nowMs = now instanceof Date ? now.getTime() : new Date(now).getTime();
      const grants = [];
      for (const c of activeContacts) {
        const ttlMin = Number(c.default_ttl_minutes ?? 120);
        const expiresAt = new Date(nowMs + ttlMin * 60 * 1000).toISOString();
        const rawKey = trustCircleKeys?.[c.trusted_uid];
        const encryptedSosKey =
          typeof rawKey === 'string' && rawKey.trim() ? rawKey.trim() : null;
        const rows = await db.query(
          `INSERT INTO trust_circle_grants
             (grant_id, contact_id, sos_id, owner_uid, trusted_uid, encrypted_sos_key, status, expires_at)
           VALUES ($1, $2, $3, $4, $5, $6, 'active', $7::timestamptz)
           ON CONFLICT (contact_id, sos_id) DO UPDATE SET
             encrypted_sos_key = COALESCE(EXCLUDED.encrypted_sos_key, trust_circle_grants.encrypted_sos_key)
           RETURNING *`,
          [
            `tcg_${crypto.randomUUID()}`,
            c.contact_id,
            sosId,
            ownerUid,
            c.trusted_uid,
            encryptedSosKey,
            expiresAt,
          ],
        );
        grants.push(mapTrustGrantRow({
          ...rows[0],
          contact_name: c.contact_name,
          relationship_label: c.relationship_label,
        }));
      }
      return grants;
    },

    async revokeGrantsForSos(sosId) {
      await db.query(
        `UPDATE trust_circle_grants
         SET status = 'revoked', revoked_at = COALESCE(revoked_at, CURRENT_TIMESTAMP)
         WHERE sos_id = $1 AND status = 'active'`,
        [sosId],
      );
    },

    async listActiveFeedForTrusted(trustedUid, { now = new Date() } = {}) {
      const nowIso = toIso(now) ?? new Date().toISOString();
      await db.query(
        `UPDATE trust_circle_grants
         SET status = 'expired'
         WHERE trusted_uid = $1 AND status = 'active' AND expires_at <= $2::timestamptz`,
        [trustedUid, nowIso],
      );
      const rows = await db.query(
        `SELECT g.*,
                c.contact_name, c.relationship_label,
                ou.display_name AS owner_name,
                s.family_id AS sos_family_id, s.sender_uid, s.status AS sos_status,
                s.trigger_source, s.encrypted_event, s.encrypted_location,
                s.encrypted_audio, s.audio_duration_sec, s.audio_mime_type,
                s.created_at AS sos_created_at, s.updated_at AS sos_updated_at
         FROM trust_circle_grants g
         INNER JOIN trust_circle_contacts c ON c.contact_id = g.contact_id
         INNER JOIN users ou ON ou.uid = g.owner_uid
         INNER JOIN sos_events s ON s.sos_id = g.sos_id
         WHERE g.trusted_uid = $1
           AND g.status = 'active'
           AND g.expires_at > $2::timestamptz
           AND c.status = 'active'
           AND s.status = 'active'
         ORDER BY g.created_at DESC`,
        [trustedUid, nowIso],
      );
      return rows.map((r) => ({
        ...mapTrustGrantRow(r),
        sosEvent: {
          sosId: r.sos_id,
          familyId: r.sos_family_id,
          senderUid: r.sender_uid,
          senderName: r.owner_name ?? 'Người thân',
          status: r.sos_status,
          triggerSource: r.trigger_source ?? 'manual',
          encryptedEvent: r.encrypted_event,
          encryptedLocation: r.encrypted_location,
          encryptedAudio: r.encrypted_audio ?? null,
          audioDurationSec: r.audio_duration_sec ?? null,
          audioMimeType: r.audio_mime_type ?? null,
          createdAt: toIso(r.sos_created_at),
          updatedAt: toIso(r.sos_updated_at),
        },
      }));
    },

    async getGrantForSosAndTrusted(sosId, trustedUid, { now = new Date() } = {}) {
      const nowIso = toIso(now) ?? new Date().toISOString();
      await db.query(
        `UPDATE trust_circle_grants
         SET status = 'expired'
         WHERE sos_id = $1 AND trusted_uid = $2 AND status = 'active' AND expires_at <= $3::timestamptz`,
        [sosId, trustedUid, nowIso],
      );
      const rows = await db.query(
        `SELECT g.*,
                c.contact_name, c.relationship_label, c.status AS contact_status,
                ou.display_name AS owner_name,
                s.family_id AS sos_family_id, s.sender_uid, s.status AS sos_status,
                s.trigger_source, s.encrypted_event, s.encrypted_location,
                s.encrypted_audio, s.audio_duration_sec, s.audio_mime_type,
                s.created_at AS sos_created_at, s.updated_at AS sos_updated_at
         FROM trust_circle_grants g
         INNER JOIN trust_circle_contacts c ON c.contact_id = g.contact_id
         INNER JOIN users ou ON ou.uid = g.owner_uid
         INNER JOIN sos_events s ON s.sos_id = g.sos_id
         WHERE g.sos_id = $1 AND g.trusted_uid = $2
         ORDER BY g.created_at DESC LIMIT 1`,
        [sosId, trustedUid],
      );
      if (!rows.length) return null;
      const r = rows[0];
      return {
        grant: {
          ...mapTrustGrantRow(r),
          contactStatus: r.contact_status,
        },
        sosEvent: {
          sosId: r.sos_id,
          familyId: r.sos_family_id,
          senderUid: r.sender_uid,
          senderName: r.owner_name ?? 'Người thân',
          status: r.sos_status,
          triggerSource: r.trigger_source ?? 'manual',
          encryptedEvent: r.encrypted_event,
          encryptedLocation: r.encrypted_location,
          encryptedAudio: r.encrypted_audio ?? null,
          audioDurationSec: r.audio_duration_sec ?? null,
          audioMimeType: r.audio_mime_type ?? null,
          createdAt: toIso(r.sos_created_at),
          updatedAt: toIso(r.sos_updated_at),
        },
      };
    },
  };

  const VALID_LOCATION_ACCESS_TYPES = new Set([
    'map_view',
    'sos_view',
    'journey_view',
    'safe_zone_check',
  ]);

  function mapLocationAccessLogRow(r) {
    if (!r) return null;
    return {
      logId: r.log_id,
      familyId: r.family_id,
      viewerUid: r.viewer_uid,
      viewerName: r.viewer_name ?? 'Người thân',
      viewerRelation: r.viewer_db_role
        ? relationLabelFor(r.family_relation, r.relation_label)
        : null,
      viewerRole: r.viewer_db_role ? apiRoleFromDb(r.viewer_db_role) : null,
      viewerPhotoUrl: r.viewer_photo_url ?? null,
      accessType: r.access_type,
      createdAt: toIso(r.created_at),
    };
  }

  const ACCESS_LOG_SELECT = `
    SELECT l.*,
           u.display_name AS viewer_name,
           u.photo_url AS viewer_photo_url,
           fm.family_role AS viewer_db_role,
           fm.family_relation,
           fm.relation_label
    FROM location_access_logs l
    INNER JOIN users u ON u.uid = l.viewer_uid
    LEFT JOIN family_members fm
      ON fm.family_id = l.family_id AND fm.user_uid = l.viewer_uid`;

  const locationAccessLogs = {
    async recordAccess({
      familyId = null,
      viewerUid,
      subjectUid,
      accessType = 'map_view',
      dedupeWindowSeconds = 60,
      now = new Date(),
    } = {}) {
      if (!viewerUid || !subjectUid || viewerUid === subjectUid) return null;
      if (!VALID_LOCATION_ACCESS_TYPES.has(accessType)) return null;

      const resolvedFamilyId =
        familyId ?? (await families.resolveSharedFamilyId(viewerUid, subjectUid));
      if (!resolvedFamilyId) return null;

      const nowMs = now instanceof Date ? now.getTime() : new Date(now).getTime();
      const windowSec = Math.max(0, Number(dedupeWindowSeconds) || 0);

      return db.withTransaction(async (tx) => {
        await tx.query(
          "SELECT pg_advisory_xact_lock(hashtext($1 || ':' || $2 || ':' || $3))",
          [viewerUid, subjectUid, accessType],
        );

        if (windowSec > 0) {
          const sinceIso = new Date(nowMs - windowSec * 1000).toISOString();
          const recent = await tx.query(
            `${ACCESS_LOG_SELECT}
             WHERE l.viewer_uid = $1
               AND l.subject_uid = $2
               AND l.access_type = $3
               AND l.created_at >= $4::timestamptz
             ORDER BY l.created_at DESC LIMIT 1`,
            [viewerUid, subjectUid, accessType, sinceIso],
          );
          if (recent.length) {
            return mapLocationAccessLogRow(recent[0]);
          }
        }

        const logId = `lalog_${crypto.randomUUID()}`;
        const createdAtIso = new Date(nowMs).toISOString();
        await tx.query(
          `INSERT INTO location_access_logs
             (log_id, family_id, viewer_uid, subject_uid, access_type, created_at)
           VALUES ($1, $2, $3, $4, $5, $6::timestamptz)`,
          [logId, resolvedFamilyId, viewerUid, subjectUid, accessType, createdAtIso],
        );
        const inserted = await tx.query(
          `${ACCESS_LOG_SELECT} WHERE l.log_id = $1 LIMIT 1`,
          [logId],
        );
        return inserted.length
          ? mapLocationAccessLogRow(inserted[0])
          : {
              logId,
              familyId: resolvedFamilyId,
              viewerUid,
              viewerName: 'Người thân',
              viewerRelation: null,
              viewerRole: null,
              viewerPhotoUrl: null,
              accessType,
              createdAt: createdAtIso,
            };
      });
    },

    async listForSubject(subjectUid, { limit = 50 } = {}) {
      const safeLimit = Math.max(1, Math.min(100, Number(limit) || 50));
      const rows = await db.query(
        `${ACCESS_LOG_SELECT}
         WHERE l.subject_uid = $1
         ORDER BY l.created_at DESC
         LIMIT $2`,
        [subjectUid, safeLimit],
      );
      return rows.map(mapLocationAccessLogRow);
    },
  };

  return {
    users,
    families,
    keyBackups,
    locations,
    geofenceEvents,
    safeZones,
    sosEvents,
    journeys,
    chats,
    calls,
    devices,
    securityEvents,
    remoteCommands,
    deadManSwitches,
    evidenceLedger,
    trustCircle,
    locationAccessLogs,
  };
}
