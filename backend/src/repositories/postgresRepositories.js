function toPgTimestamp(value) {
  if (!value) return null;
  const d = value instanceof Date ? value : new Date(value);
  return Number.isNaN(d.getTime()) ? null : d.toISOString();
}

function toIso(value) {
  if (!value) return null;
  if (value instanceof Date) return value.toISOString();
  const str = String(value);
  const d = new Date(str);
  return Number.isNaN(d.getTime()) ? str : d.toISOString();
}

function parseJson(value, fallback = null) {
  if (value === null || value === undefined) return fallback;
  if (typeof value === 'object') return value;
  try {
    return JSON.parse(String(value));
  } catch {
    return fallback;
  }
}

function getReciprocalRelation(relation) {
  switch ((relation ?? '').trim()) {
    case 'Mẹ':
    case 'Bố':
    case 'Bố/Mẹ':
      return 'Con';
    case 'Con':
    case 'Con trai':
    case 'Con gái':
      return 'Bố/Mẹ';
    case 'Ông':
    case 'Bà':
    case 'Ông/Bà':
      return 'Cháu';
    case 'Cháu':
      return 'Ông/Bà';
    case 'Vợ':
      return 'Chồng';
    case 'Chồng':
      return 'Vợ';
    case 'Anh':
    case 'Chị':
    case 'Anh/Chị':
      return 'Em';
    case 'Em':
      return 'Anh/Chị';
    case 'Bạn bè':
      return 'Bạn bè';
    case 'Khác':
      return 'Khác';
    default:
      return 'Người thân';
  }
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
    ...(members !== undefined ? { members } : {}),
    createdAt: toIso(row.created_at),
    updatedAt: toIso(row.updated_at),
  };
}

function mapBackupRow(row) {
  if (!row) return null;
  return {
    version: row.version,
    alg: row.alg,
    iterations: Number(row.iterations),
    salt: row.salt,
    nonce: row.nonce,
    ciphertext: row.ciphertext,
    mac: row.mac,
    publicKey: row.public_key ?? '',
    publicKeyFingerprint: row.public_key_fingerprint ?? '',
    createdAt: toIso(row.created_at),
    updatedAt: toIso(row.updated_at),
  };
}

function mapPairingRow(row) {
  if (!row) return null;
  return {
    code: row.code,
    uid: row.uid,
    name: row.owner_name ?? 'Thành viên',
    email: row.owner_email ?? null,
    status: row.status,
    usedByUid: row.used_by_uid ?? null,
    usedAt: toIso(row.used_at),
    createdAt: toIso(row.created_at),
    expiresAt: toIso(row.expires_at),
  };
}

function mapInvitationRow(row) {
  if (!row) return null;
  return {
    id: row.id,
    fromUid: row.sender_uid,
    senderUid: row.sender_uid,
    fromEmail: row.sender_email ?? null,
    fromName: row.sender_name ?? null,
    fromPhotoUrl: row.sender_photo_url ?? null,
    toUid: row.recipient_uid ?? null,
    recipientUid: row.recipient_uid ?? null,
    toEmail: row.recipient_email ?? null,
    toPhotoUrl: row.recipient_photo_url ?? null,
    relation: row.relation ?? 'Người thân',
    avatarColor: row.avatar_color != null ? Number(row.avatar_color) : null,
    status: row.status,
    createdAt: toIso(row.created_at),
    updatedAt: toIso(row.updated_at),
  };
}

function mapLocationRow(row) {
  if (!row) return null;
  return {
    uid: row.uid,
    isSharing: Boolean(row.is_sharing),
    encryptedPos: row.encrypted_pos ?? null,
    isMocked: Boolean(row.is_mocked),
    battery: row.battery != null ? Number(row.battery) : null,
    senderEmail: row.sender_email ?? null,
    email: row.sender_email ?? null,
    sessionKeyId: row.session_key_id ?? null,
    recipientKeys: parseJson(row.recipient_keys_json, null),
    updatedAt: toIso(row.updated_at),
  };
}

function mapSafeZoneRow(row) {
  return {
    zoneId: row.zone_id,
    guardianUid: row.guardian_uid,
    targetUid: row.target_uid,
    zoneName: row.zone_name,
    zoneType: row.zone_type ?? 'custom',
    encryptedZone: row.encrypted_zone,
    radiusKm: Number(row.radius_km),
    cooldownMinutes: Number(row.cooldown_minutes ?? 5),
    isActive: Boolean(row.is_active),
    createdAt: toIso(row.created_at),
    updatedAt: toIso(row.updated_at),
  };
}

function mapGeofenceRow(row) {
  if (!row) return null;
  return {
    eventId: row.event_id,
    uid: row.uid,
    senderUid: row.sender_uid,
    senderName: row.sender_name,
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

function mapSosRow(row) {
  if (!row) return null;
  return {
    sosId: row.sos_id,
    senderUid: row.sender_uid,
    senderName: row.sender_name,
    senderEmail: row.sender_email ?? null,
    status: row.status,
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

function mapJourneyRow(row) {
  if (!row) return null;
  return {
    id: row.journey_id,
    journeyId: row.journey_id,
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
    cancelReason: row.cancel_reason ?? null,
    createdAt: toIso(row.created_at),
    updatedAt: toIso(row.updated_at),
    completedAt: toIso(row.completed_at),
    cancelledAt: toIso(row.cancelled_at),
  };
}

function mapChatRow(row) {
  if (!row) return null;
  return {
    chatId: row.chat_id,
    members: [row.member_a_uid, row.member_b_uid],
    typing: parseJson(row.typing_json, null),
    lastRead: parseJson(row.last_read_json, null),
    updatedAt: toIso(row.updated_at),
  };
}

function mapMessageRow(row) {
  if (!row) return null;
  return {
    id: row.msg_id,
    chatId: row.chat_id,
    senderUid: row.sender_uid,
    senderId: row.sender_id ?? row.sender_uid,
    senderName: row.sender_name ?? 'Thành viên',
    senderEmail: row.sender_email ?? null,
    senderPhotoUrl: row.sender_photo_url ?? null,
    type: row.msg_type ?? 'text',
    ciphertextBase64: row.ciphertext,
    nonceBase64: row.nonce,
    macBase64: row.mac,
    ephemeral: Boolean(row.is_ephemeral),
    ephemeralDuration: row.ephemeral_duration != null ? Number(row.ephemeral_duration) : null,
    ephemeralUntil: toIso(row.ephemeral_until),
    status: row.status ?? 'sent',
    deliveredAt: toIso(row.delivered_at),
    readAt: toIso(row.read_at),
    readBy: parseJson(row.read_by_json, []),
    createdAt: toIso(row.created_at),
  };
}

function mapCallRow(row) {
  if (!row) return null;
  return {
    callId: row.call_id,
    callerUid: row.caller_uid,
    callerName: row.caller_name,
    callerPhotoUrl: row.caller_photo_url ?? null,
    receiverUid: row.receiver_uid,
    receiverName: row.receiver_name,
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

export function createPostgresRepositories(db) {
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

  const users = {
    async ping() {
      return db.ping();
    },

    async getByUid(uid) {
      const rows = await db.query(
        'SELECT * FROM users WHERE uid = $1 LIMIT 1',
        [uid],
      );
      if (!rows.length) return null;
      const memberRows = await db.query(
        'SELECT member_uid FROM circle_members WHERE user_uid = $1',
        [uid],
      );
      return mapUserRow(rows[0], memberRows.map((r) => r.member_uid));
    },

    async getByEmail(email) {
      const normalized = email.trim().toLowerCase();
      const rows = await db.query(
        'SELECT * FROM users WHERE LOWER(email) = $1 LIMIT 1',
        [normalized],
      );
      return rows.length ? mapUserRow(rows[0]) : null;
    },

    async upsertProfile(uid, payload) {
      const normalizedEmail = payload.email ? payload.email.trim().toLowerCase() : null;
      await db.query(
        `INSERT INTO users (uid, email, display_name, photo_url, public_key, public_key_fingerprint, keystore_protected)
         VALUES ($1, $2, $3, $4, $5, $6, $7)
         ON CONFLICT (uid) DO UPDATE SET
           email = COALESCE(EXCLUDED.email, users.email),
           display_name = COALESCE(EXCLUDED.display_name, users.display_name),
           photo_url = COALESCE(EXCLUDED.photo_url, users.photo_url),
           public_key = COALESCE(EXCLUDED.public_key, users.public_key),
           public_key_fingerprint = COALESCE(EXCLUDED.public_key_fingerprint, users.public_key_fingerprint),
           keystore_protected = COALESCE(EXCLUDED.keystore_protected, users.keystore_protected),
           updated_at = CURRENT_TIMESTAMP`,
        [
          uid,
          normalizedEmail,
          payload.displayName ?? 'Người dùng',
          payload.photoUrl ?? null,
          payload.publicKey ?? null,
          payload.fingerprint ?? payload.publicKeyFingerprint ?? null,
          payload.keystoreProtected !== undefined ? Boolean(payload.keystoreProtected) : true,
        ],
      );
      return users.getByUid(uid);
    },

    async listCircleMemberUids(uid) {
      const rows = await db.query(
        'SELECT member_uid FROM circle_members WHERE user_uid = $1',
        [uid],
      );
      return rows.map((r) => r.member_uid);
    },

    async listCircleMembers(uid) {
      const rows = await db.query(
        `SELECT u.*,
                cm.relation AS my_relation,
                cm.is_guardian AS my_is_guardian,
                cm.alert_enabled AS my_alert_enabled,
                cm.can_view_location AS my_can_view_location,
                cm.guardian_locked AS my_guardian_locked,
                cm.guardian_status AS my_guardian_status,
                cm.guardian_requested_by AS my_guardian_requested_by,
                cm_peer.can_view_location AS peer_can_view_location,
                cm_peer.guardian_locked AS peer_guardian_locked,
                cm_peer.guardian_status AS peer_guardian_status
         FROM circle_members cm
         INNER JOIN users u ON u.uid = cm.member_uid
         LEFT JOIN circle_members cm_peer
           ON cm_peer.user_uid = u.uid AND cm_peer.member_uid = cm.user_uid
         WHERE cm.user_uid = $1
         ORDER BY cm.created_at ASC`,
        [uid],
      );
      return rows.map((r) => ({
        ...mapUserRow(r),
        relation: r.my_relation ?? 'Người thân',
        isGuardian: Boolean(r.my_is_guardian),
        alertEnabled: r.my_alert_enabled !== false,
        canViewLocation: r.my_can_view_location !== false,
        isGuardedByMember: Boolean(r.my_guardian_locked),
        guardianStatus: r.my_guardian_status ?? 'none',
        guardianRequestedBy: r.my_guardian_requested_by ?? null,
        peerCanShareWithMe:
          r.peer_can_view_location !== false || Boolean(r.peer_guardian_locked),
        outgoingGuardianStatus: r.peer_guardian_status ?? 'none',
        outgoingGuardianLocked: Boolean(r.peer_guardian_locked),
      }));
    },

    async isCircleMember(ownerUid, candidateUid) {
      if (ownerUid === candidateUid) return true;
      const rows = await db.query(
        'SELECT 1 AS ok FROM circle_members WHERE user_uid = $1 AND member_uid = $2 LIMIT 1',
        [ownerUid, candidateUid],
      );
      return rows.length > 0;
    },

    async getCircleMemberSettings(userUid, memberUid) {
      const rows = await db.query(
        `SELECT cm.*,
                cm_peer.guardian_locked AS peer_guardian_locked,
                cm_peer.guardian_status AS peer_guardian_status
         FROM circle_members cm
         LEFT JOIN circle_members cm_peer
           ON cm_peer.user_uid = cm.member_uid AND cm_peer.member_uid = cm.user_uid
         WHERE cm.user_uid = $1 AND cm.member_uid = $2
         LIMIT 1`,
        [userUid, memberUid],
      );
      if (!rows.length) return null;
      const r = rows[0];
      return {
        userUid: r.user_uid,
        memberUid: r.member_uid,
        relation: r.relation ?? 'Người thân',
        isGuardian: Boolean(r.is_guardian),
        alertEnabled: r.alert_enabled !== false,
        canViewLocation: r.can_view_location !== false,
        guardianLocked: Boolean(r.guardian_locked),
        guardianStatus: r.guardian_status ?? 'none',
        guardianRequestedBy: r.guardian_requested_by ?? null,
        outgoingGuardianStatus: r.peer_guardian_status ?? 'none',
        outgoingGuardianLocked: Boolean(r.peer_guardian_locked),
      };
    },

    async addCircleMember(userUid, memberUid, { bidirectional = false, relation = null } = {}) {
      await db.withTransaction(async (tx) => {
        await ensureUserExists(tx, userUid);
        await ensureUserExists(tx, memberUid);
        const effRel = relation && String(relation).trim() ? String(relation).trim() : null;
        if (effRel) {
          await tx.query(
            `INSERT INTO circle_members (user_uid, member_uid, relation)
               VALUES ($1, $2, $3)
             ON CONFLICT (user_uid, member_uid) DO UPDATE SET
               relation = CASE
                 WHEN circle_members.relation IS NULL OR circle_members.relation = 'Người thân'
                 THEN EXCLUDED.relation
                 ELSE circle_members.relation
               END`,
            [userUid, memberUid, effRel],
          );
        } else {
          await tx.query(
            `INSERT INTO circle_members (user_uid, member_uid, relation)
               VALUES ($1, $2, 'Người thân')
             ON CONFLICT (user_uid, member_uid) DO NOTHING`,
            [userUid, memberUid],
          );
        }
        if (bidirectional) {
          const peerRel = effRel ? getReciprocalRelation(effRel) : 'Người thân';
          await tx.query(
            `INSERT INTO circle_members (user_uid, member_uid, relation)
               VALUES ($1, $2, $3)
             ON CONFLICT (user_uid, member_uid) DO UPDATE SET
               relation = CASE
                 WHEN circle_members.relation IS NULL OR circle_members.relation = 'Người thân'
                 THEN EXCLUDED.relation
                 ELSE circle_members.relation
               END`,
            [memberUid, userUid, peerRel],
          );
        }
      });
    },

    async updateCircleMemberSettings(userUid, memberUid, settings = {}) {
      return db.withTransaction(async (tx) => {
        const rows = await tx.query(
          `UPDATE circle_members
           SET relation = COALESCE($3, relation),
               is_guardian = COALESCE($4, is_guardian),
               alert_enabled = COALESCE($5, alert_enabled)
           WHERE user_uid = $1 AND member_uid = $2
           RETURNING user_uid, member_uid, relation, is_guardian, alert_enabled, can_view_location, guardian_locked, guardian_status`,
          [
            userUid,
            memberUid,
            settings.relation ?? null,
            settings.isGuardian === undefined ? null : Boolean(settings.isGuardian),
            settings.alertEnabled === undefined ? null : Boolean(settings.alertEnabled),
          ],
        );
        if (!rows.length) return null;
        if (settings.relation) {
          const reciprocal = getReciprocalRelation(settings.relation);
          await tx.query(
            `UPDATE circle_members
             SET relation = $3
             WHERE user_uid = $1 AND member_uid = $2
               AND (relation IS NULL OR relation = 'Người thân' OR relation = $4)`,
            [memberUid, userUid, reciprocal, settings.relation],
          );
        }
        if (settings.isGuardian === false) {
          await tx.query(
            `UPDATE circle_members
             SET guardian_locked = FALSE, guardian_status = 'none', guardian_requested_by = NULL
             WHERE user_uid = $1 AND member_uid = $2`,
            [memberUid, userUid],
          );
        }
        return {
          userUid: rows[0].user_uid,
          memberUid: rows[0].member_uid,
          relation: rows[0].relation,
          isGuardian: rows[0].is_guardian,
          alertEnabled: rows[0].alert_enabled,
          canViewLocation: rows[0].can_view_location !== false,
          guardianLocked: Boolean(rows[0].guardian_locked),
          guardianStatus: rows[0].guardian_status ?? 'none',
        };
      });
    },

    async updateMemberPrivacy(ownerUid, viewerUid, { canViewLocation }) {
      const existing = await users.getCircleMemberSettings(ownerUid, viewerUid);
      if (!existing) return { notFound: true };
      if (existing.guardianLocked && !canViewLocation) {
        return { forbidden: true, reason: 'GUARDIAN_LOCKED' };
      }
      const rows = await db.query(
        `UPDATE circle_members
         SET can_view_location = $3
         WHERE user_uid = $1 AND member_uid = $2
         RETURNING user_uid, member_uid, can_view_location, guardian_locked, guardian_status`,
        [ownerUid, viewerUid, Boolean(canViewLocation)],
      );
      return {
        settings: {
          userUid: rows[0].user_uid,
          memberUid: rows[0].member_uid,
          canViewLocation: Boolean(rows[0].can_view_location),
          guardianLocked: Boolean(rows[0].guardian_locked),
          guardianStatus: rows[0].guardian_status ?? 'none',
        },
      };
    },

    async requestGuardian(guardianUid, targetUid) {
      return db.withTransaction(async (tx) => {
        const pair = await tx.query(
          'SELECT 1 FROM circle_members WHERE user_uid = $1 AND member_uid = $2 LIMIT 1',
          [targetUid, guardianUid],
        );
        if (!pair.length) return null;
        await tx.query(
          `UPDATE circle_members
           SET is_guardian = TRUE
           WHERE user_uid = $1 AND member_uid = $2`,
          [guardianUid, targetUid],
        );
        const rows = await tx.query(
          `UPDATE circle_members
           SET guardian_status = CASE WHEN guardian_locked = TRUE THEN 'active' ELSE 'pending' END,
               guardian_requested_by = $2
           WHERE user_uid = $1 AND member_uid = $2
           RETURNING *`,
          [targetUid, guardianUid],
        );
        return rows.length
          ? {
              guardianUid,
              targetUid,
              guardianStatus: rows[0].guardian_status,
              guardianLocked: Boolean(rows[0].guardian_locked),
            }
          : null;
      });
    },

    async respondGuardian(targetUid, guardianUid, accept) {
      return db.withTransaction(async (tx) => {
        const rows = await tx.query(
          'SELECT * FROM circle_members WHERE user_uid = $1 AND member_uid = $2 LIMIT 1',
          [targetUid, guardianUid],
        );
        if (!rows.length) return null;
        if (accept) {
          await tx.query(
            `UPDATE circle_members
             SET guardian_status = 'active',
                 guardian_locked = TRUE,
                 can_view_location = TRUE,
                 guardian_requested_by = $2
             WHERE user_uid = $1 AND member_uid = $2`,
            [targetUid, guardianUid],
          );
          await tx.query(
            `UPDATE circle_members
             SET is_guardian = TRUE
             WHERE user_uid = $1 AND member_uid = $2`,
            [guardianUid, targetUid],
          );
          return { guardianUid, targetUid, guardianStatus: 'active', guardianLocked: true, canViewLocation: true };
        }
        await tx.query(
          `UPDATE circle_members
           SET guardian_status = 'none',
               guardian_locked = FALSE,
               guardian_requested_by = NULL
           WHERE user_uid = $1 AND member_uid = $2`,
          [targetUid, guardianUid],
        );
        await tx.query(
          `UPDATE circle_members
           SET is_guardian = FALSE
           WHERE user_uid = $1 AND member_uid = $2`,
          [guardianUid, targetUid],
        );
        return { guardianUid, targetUid, guardianStatus: 'none', guardianLocked: false };
      });
    },

    async removeCircleMember(userUid, memberUid) {
      const existing = await users.getCircleMemberSettings(userUid, memberUid);
      if (existing?.guardianLocked) {
        return { forbidden: true, reason: 'GUARDIAN_LOCKED' };
      }
      await db.withTransaction(async (tx) => {
        await tx.query(
          'DELETE FROM circle_members WHERE (user_uid = $1 AND member_uid = $2) OR (user_uid = $3 AND member_uid = $4)',
          [userUid, memberUid, memberUid, userUid],
        );
        await tx.query(
          'DELETE FROM guardian_safe_zones WHERE (guardian_uid = $1 AND target_uid = $2) OR (guardian_uid = $3 AND target_uid = $4)',
          [userUid, memberUid, memberUid, userUid],
        );
      });
      return { ok: true };
    },

    async saveFcmToken(uid, fcmToken) {
      await db.withTransaction(async (tx) => {
        await ensureUserExists(tx, uid);
        await tx.query(
          `INSERT INTO user_fcm_tokens (uid, fcm_token)
           VALUES ($1, $2)
           ON CONFLICT (uid) DO UPDATE SET
             fcm_token = EXCLUDED.fcm_token,
             updated_at = CURRENT_TIMESTAMP`,
          [uid, fcmToken],
        );
      });
    },

    async getFcmToken(uid) {
      const rows = await db.query(
        'SELECT fcm_token, updated_at FROM user_fcm_tokens WHERE uid = $1 LIMIT 1',
        [uid],
      );
      if (!rows.length) return null;
      return { fcmToken: rows[0].fcm_token, updatedAt: toIso(rows[0].updated_at) };
    },
  };

  const keyBackups = {
    async getByUid(uid) {
      const rows = await db.query(
        'SELECT * FROM user_key_backups WHERE uid = $1 LIMIT 1',
        [uid],
      );
      return rows.length ? mapBackupRow(rows[0]) : null;
    },

    async upsert(uid, data, { overwriteExisting = false } = {}) {
      return db.withTransaction(async (tx) => {
        await ensureUserExists(tx, uid);
        const existing = await tx.query(
          'SELECT uid FROM user_key_backups WHERE uid = $1 FOR UPDATE',
          [uid],
        );
        if (existing.length > 0 && !overwriteExisting) {
          return { conflict: true };
        }
        await tx.query(
          `INSERT INTO user_key_backups
             (uid, version, alg, iterations, salt, nonce, ciphertext, mac, public_key, public_key_fingerprint)
           VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
           ON CONFLICT (uid) DO UPDATE SET
             version = EXCLUDED.version,
             alg = EXCLUDED.alg,
             iterations = EXCLUDED.iterations,
             salt = EXCLUDED.salt,
             nonce = EXCLUDED.nonce,
             ciphertext = EXCLUDED.ciphertext,
             mac = EXCLUDED.mac,
             public_key = EXCLUDED.public_key,
             public_key_fingerprint = EXCLUDED.public_key_fingerprint,
             updated_at = CURRENT_TIMESTAMP`,
          [
            uid,
            data.version,
            data.alg,
            Number(data.iterations),
            data.salt,
            data.nonce,
            data.ciphertext,
            data.mac,
            data.publicKey ?? '',
            data.publicKeyFingerprint ?? '',
          ],
        );
        const rows = await tx.query(
          'SELECT * FROM user_key_backups WHERE uid = $1 LIMIT 1',
          [uid],
        );
        return { conflict: false, backup: mapBackupRow(rows[0]) };
      });
    },

    async delete(uid) {
      await db.query('DELETE FROM user_key_backups WHERE uid = $1', [uid]);
    },
  };

  const pairingCodes = {
    async create({ code, uid, name, email, expiresAt }) {
      await db.withTransaction(async (tx) => {
        await ensureUserExists(tx, uid, email, name);
        await tx.query(
          `INSERT INTO pairing_codes (code, uid, owner_name, owner_email, status, expires_at)
           VALUES ($1, $2, $3, $4, 'active', $5)
           ON CONFLICT (code) DO UPDATE SET
             uid = EXCLUDED.uid,
             owner_name = EXCLUDED.owner_name,
             owner_email = EXCLUDED.owner_email,
             status = 'active',
             used_by_uid = NULL,
             used_at = NULL,
             created_at = CURRENT_TIMESTAMP,
             expires_at = EXCLUDED.expires_at`,
          [code, uid, name ?? 'Thành viên', email ?? null, toPgTimestamp(expiresAt)],
        );
      });
      return pairingCodes.getByCode(code);
    },

    async getByCode(code) {
      const rows = await db.query(
        'SELECT * FROM pairing_codes WHERE code = $1 LIMIT 1',
        [code],
      );
      return rows.length ? mapPairingRow(rows[0]) : null;
    },

    async redeem(code, redeemerUid, redeemerEmail = null) {
      return db.withTransaction(async (tx) => {
        const rows = await tx.query(
          'SELECT * FROM pairing_codes WHERE code = $1 FOR UPDATE',
          [code],
        );
        if (!rows.length) return { status: 'NOT_FOUND' };
        const row = rows[0];
        if (row.status !== 'active') return { status: 'NOT_ACTIVE' };
        const expiresAt = new Date(toIso(row.expires_at));
        if (Date.now() >= expiresAt.getTime()) return { status: 'EXPIRED' };
        if (row.uid === redeemerUid) return { status: 'SELF_PAIR' };

        await ensureUserExists(tx, redeemerUid, redeemerEmail);
        await tx.query(
          `UPDATE pairing_codes
           SET status = 'used', used_by_uid = $1, used_at = CURRENT_TIMESTAMP
           WHERE code = $2 AND status = 'active'`,
          [redeemerUid, code],
        );
        await tx.query(
          'INSERT INTO circle_members (user_uid, member_uid) VALUES ($1, $2), ($3, $4) ON CONFLICT DO NOTHING',
          [row.uid, redeemerUid, redeemerUid, row.uid],
        );
        const updated = await tx.query(
          'SELECT * FROM pairing_codes WHERE code = $1 LIMIT 1',
          [code],
        );
        return { status: 'OK', pairing: mapPairingRow(updated[0]) };
      });
    },

    async delete(code) {
      await db.query('DELETE FROM pairing_codes WHERE code = $1', [code]);
    },
  };

  const invitations = {
    async listForUser(uid, email) {
      const normalizedEmail = email ? email.trim().toLowerCase() : null;
      const rows = normalizedEmail
        ? await db.query(
            `SELECT * FROM invitations
             WHERE sender_uid = $1 OR recipient_uid = $2 OR LOWER(recipient_email) = $3
             ORDER BY created_at ASC`,
            [uid, uid, normalizedEmail],
          )
        : await db.query(
            `SELECT * FROM invitations
             WHERE sender_uid = $1 OR recipient_uid = $2
             ORDER BY created_at ASC`,
            [uid, uid],
          );
      return rows.map(mapInvitationRow);
    },

    async getById(id) {
      const rows = await db.query(
        'SELECT * FROM invitations WHERE id = $1 LIMIT 1',
        [id],
      );
      return rows.length ? mapInvitationRow(rows[0]) : null;
    },

    async create(inv) {
      await db.query(
        `INSERT INTO invitations
           (id, sender_uid, sender_email, sender_name, sender_photo_url,
            recipient_uid, recipient_email, recipient_photo_url, relation, avatar_color, status)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)`,
        [
          inv.id,
          inv.senderUid,
          inv.fromEmail ?? null,
          inv.fromName ?? null,
          inv.fromPhotoUrl ?? null,
          inv.recipientUid ?? null,
          inv.toEmail ? inv.toEmail.trim().toLowerCase() : null,
          inv.toPhotoUrl ?? null,
          inv.relation ?? 'Người thân',
          inv.avatarColor ?? null,
          inv.status ?? 'pending',
        ],
      );
      return invitations.getById(inv.id);
    },

    async updateStatus(id, status, actorUid) {
      return db.withTransaction(async (tx) => {
        const rows = await tx.query(
          'SELECT * FROM invitations WHERE id = $1 FOR UPDATE',
          [id],
        );
        if (!rows.length) return null;
        const row = rows[0];
        const recipientUid = row.recipient_uid || (actorUid !== row.sender_uid ? actorUid : null);
        await tx.query(
          `UPDATE invitations
           SET status = $1, recipient_uid = COALESCE(recipient_uid, $2), updated_at = CURRENT_TIMESTAMP
           WHERE id = $3`,
          [status, recipientUid, id],
        );
        if (status === 'accepted' && row.sender_uid && recipientUid && row.sender_uid !== recipientUid) {
          await ensureUserExists(tx, row.sender_uid, row.sender_email, row.sender_name);
          await ensureUserExists(tx, recipientUid, row.recipient_email);
          const senderRelation = row.relation ?? 'Người thân';
          const recipientRelation = getReciprocalRelation(senderRelation);
          await tx.query(
            `INSERT INTO circle_members (user_uid, member_uid, relation)
             VALUES ($1, $2, $5), ($3, $4, $6)
             ON CONFLICT (user_uid, member_uid) DO UPDATE SET relation = EXCLUDED.relation`,
            [row.sender_uid, recipientUid, recipientUid, row.sender_uid, senderRelation, recipientRelation],
          );
        }
        const updated = await tx.query(
          'SELECT * FROM invitations WHERE id = $1 LIMIT 1',
          [id],
        );
        return mapInvitationRow(updated[0]);
      });
    },

    async delete(id) {
      await db.query('DELETE FROM invitations WHERE id = $1', [id]);
    },
  };

  const locations = {
    async upsert(uid, data) {
      await db.withTransaction(async (tx) => {
        await ensureUserExists(tx, uid, data.senderEmail ?? data.email ?? null);
        const keepPosForGuardian = Boolean(data.keepPosForGuardian && data.encryptedPos);
        const storedPos = (data.isSharing || keepPosForGuardian) ? (data.encryptedPos ?? null) : null;
        const storedRecipientKeys = (data.isSharing || keepPosForGuardian) && data.recipientKeys
          ? JSON.stringify(data.recipientKeys)
          : null;
        await tx.query(
          `INSERT INTO locations (uid, is_sharing, encrypted_pos, is_mocked, battery, sender_email, session_key_id, recipient_keys_json)
           VALUES ($1, $2, $3, $4, $5, $6, $7, $8::jsonb)
           ON CONFLICT (uid) DO UPDATE SET
             is_sharing = EXCLUDED.is_sharing,
             encrypted_pos = EXCLUDED.encrypted_pos,
             is_mocked = EXCLUDED.is_mocked,
             battery = EXCLUDED.battery,
             sender_email = COALESCE(EXCLUDED.sender_email, locations.sender_email),
             session_key_id = COALESCE(EXCLUDED.session_key_id, locations.session_key_id),
             recipient_keys_json = EXCLUDED.recipient_keys_json,
             updated_at = CURRENT_TIMESTAMP`,
          [
            uid,
            Boolean(data.isSharing),
            storedPos,
            Boolean(data.isMocked),
            data.battery ?? null,
            data.senderEmail ?? data.email ?? null,
            data.sessionKeyId ?? null,
            storedRecipientKeys,
          ],
        );
      });
      return locations.getByUid(uid);
    },

    async getByUid(uid, viewerUid = null) {
      const rows = await db.query(
        'SELECT * FROM locations WHERE uid = $1 LIMIT 1',
        [uid],
      );
      if (!rows.length) return null;
      const mapped = mapLocationRow(rows[0]);
      if (!viewerUid || viewerUid === uid) return mapped;
      const settings = await users.getCircleMemberSettings(uid, viewerUid);
      if (!settings) return null;
      const isGuardian = Boolean(settings.guardianLocked);
      const allowed = (settings.canViewLocation || isGuardian) && (mapped.isSharing || isGuardian);
      if (!allowed) {
        return { ...mapped, isSharing: false, encryptedPos: null, recipientKeys: null };
      }
      return { ...mapped, isSharing: true };
    },

    async listAccessible(requesterUid) {
      const rows = await db.query(
        `SELECT l.*,
                cm.can_view_location AS viewer_allowed,
                cm.guardian_locked AS viewer_guardian_locked
         FROM locations l
         LEFT JOIN circle_members cm
           ON cm.user_uid = l.uid AND cm.member_uid = $1
         WHERE l.uid = $1
            OR cm.member_uid IS NOT NULL`,
        [requesterUid],
      );
      return rows.map((row) => {
        const mapped = mapLocationRow(row);
        if (row.uid === requesterUid) return mapped;
        const isGuardian = Boolean(row.viewer_guardian_locked);
        const canView = row.viewer_allowed !== false || isGuardian;
        if (!canView || (!mapped.isSharing && !isGuardian)) {
          return { ...mapped, isSharing: false, encryptedPos: null, recipientKeys: null };
        }
        return { ...mapped, isSharing: true };
      });
    },

    async listAuthorizedViewerUids(ownerUid, { isSharing = true } = {}) {
      const rows = await db.query(
        `SELECT member_uid, can_view_location, guardian_locked
         FROM circle_members
         WHERE user_uid = $1`,
        [ownerUid],
      );
      const allowed = [];
      const blocked = [];
      for (const r of rows) {
        const isGuardian = Boolean(r.guardian_locked);
        const canView = r.can_view_location !== false || isGuardian;
        if (canView && (isSharing || isGuardian)) {
          allowed.push(r.member_uid);
        } else {
          blocked.push(r.member_uid);
        }
      }
      return { allowed, blocked };
    },
  };

  const geofenceEvents = {
    async create(evt) {
      await db.query(
        `INSERT INTO geofence_events
           (event_id, uid, sender_uid, sender_name, sender_email, fence_name, action, encrypted_event, session_key_id, recipient_keys_json, guardian_uid, zone_id)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10::jsonb, $11, $12)`,
        [
          evt.eventId,
          evt.uid,
          evt.senderUid,
          evt.senderName,
          evt.senderEmail ?? null,
          evt.fenceName,
          evt.action,
          evt.encryptedEvent,
          evt.sessionKeyId ?? null,
          evt.recipientKeys ? JSON.stringify(evt.recipientKeys) : null,
          evt.guardianUid ?? null,
          evt.zoneId ?? null,
        ],
      );
      const rows = await db.query(
        'SELECT * FROM geofence_events WHERE event_id = $1 LIMIT 1',
        [evt.eventId],
      );
      return mapGeofenceRow(rows[0]);
    },

    async listAccessible(requesterUid, limit = 20) {
      const safeLimit = Math.max(1, Math.min(100, Number(limit) || 20));
      const rows = await db.query(
        `SELECT g.* FROM geofence_events g
         WHERE g.sender_uid = $1
            OR (
              EXISTS (
                SELECT 1 FROM circle_members cm
                WHERE cm.user_uid = g.sender_uid AND cm.member_uid = $2
              )
              AND (g.guardian_uid IS NULL OR g.guardian_uid = $2)
            )
         ORDER BY g.created_at DESC
         LIMIT $3`,
        [requesterUid, requesterUid, safeLimit],
      );
      return rows.map(mapGeofenceRow);
    },
  };

  const safeZones = {
    async listForGuardian(uid) {
      const rows = await db.query(
        `SELECT z.* FROM guardian_safe_zones z
         WHERE z.guardian_uid = $1
           AND (
             z.target_uid = $1
             OR EXISTS (
               SELECT 1 FROM circle_members cm
               WHERE cm.user_uid = $1 AND cm.member_uid = z.target_uid
             )
           )
         ORDER BY z.created_at DESC`,
        [uid],
      );
      return rows.map(mapSafeZoneRow);
    },
    async listForTarget(uid) {
      const rows = await db.query(
        `SELECT z.* FROM guardian_safe_zones z
         WHERE z.target_uid = $1
           AND z.is_active = TRUE
           AND (
             z.guardian_uid = $1
             OR EXISTS (
               SELECT 1 FROM circle_members cm
               WHERE cm.user_uid = $1 AND cm.member_uid = z.guardian_uid
             )
           )
         ORDER BY z.created_at DESC`,
        [uid],
      );
      return rows.map(mapSafeZoneRow);
    },
    async getById(zoneId) {
      const rows = await db.query('SELECT * FROM guardian_safe_zones WHERE zone_id = $1 LIMIT 1', [zoneId]);
      return rows.length ? mapSafeZoneRow(rows[0]) : null;
    },
    async upsert(zone) {
      const rows = await db.query(
        `INSERT INTO guardian_safe_zones
          (zone_id, guardian_uid, target_uid, zone_name, zone_type, encrypted_zone, radius_km, cooldown_minutes, is_active)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9)
         ON CONFLICT (zone_id) DO UPDATE SET
           zone_name=EXCLUDED.zone_name,
           zone_type=EXCLUDED.zone_type,
           encrypted_zone=EXCLUDED.encrypted_zone,
           radius_km=EXCLUDED.radius_km,
           cooldown_minutes=EXCLUDED.cooldown_minutes,
           is_active=EXCLUDED.is_active,
           updated_at=CURRENT_TIMESTAMP
         RETURNING *`,
        [
          zone.zoneId,
          zone.guardianUid,
          zone.targetUid,
          zone.zoneName,
          zone.zoneType ?? 'custom',
          zone.encryptedZone,
          zone.radiusKm,
          Number(zone.cooldownMinutes ?? 5),
          zone.isActive !== false,
        ],
      );
      return mapSafeZoneRow(rows[0]);
    },
    async update(zoneId, guardianUid, patch = {}) {
      const rows = await db.query(
        `UPDATE guardian_safe_zones
         SET zone_name = COALESCE($3, zone_name),
             zone_type = COALESCE($4, zone_type),
             encrypted_zone = COALESCE($5, encrypted_zone),
             radius_km = COALESCE($6, radius_km),
             cooldown_minutes = COALESCE($7, cooldown_minutes),
             is_active = COALESCE($8, is_active),
             updated_at = CURRENT_TIMESTAMP
         WHERE zone_id = $1 AND guardian_uid = $2
         RETURNING *`,
        [
          zoneId,
          guardianUid,
          patch.zoneName ?? null,
          patch.zoneType ?? null,
          patch.encryptedZone ?? null,
          patch.radiusKm ?? null,
          patch.cooldownMinutes ?? null,
          patch.isActive === undefined ? null : Boolean(patch.isActive),
        ],
      );
      return rows.length ? mapSafeZoneRow(rows[0]) : null;
    },
    async delete(zoneId, guardianUid) {
      const existing = await safeZones.getById(zoneId);
      if (!existing || existing.guardianUid !== guardianUid) return null;
      await db.query('DELETE FROM guardian_safe_zones WHERE zone_id = $1 AND guardian_uid = $2', [zoneId, guardianUid]);
      return existing;
    },
  };

  const sosEvents = {
    async create(evt) {
      await db.query(
        `INSERT INTO sos_events
           (sos_id, sender_uid, sender_name, sender_email, status, encrypted_event,
            encrypted_location, encrypted_audio, audio_duration_sec, audio_mime_type,
            nonce, session_key_id, recipient_keys_json)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13::jsonb)`,
        [
          evt.sosId,
          evt.senderUid,
          evt.senderName,
          evt.senderEmail ?? null,
          evt.status ?? 'active',
          evt.encryptedEvent,
          evt.encryptedLocation,
          evt.encryptedAudio ?? null,
          evt.audioDurationSec ?? null,
          evt.audioMimeType ?? null,
          evt.nonce ?? null,
          evt.sessionKeyId ?? null,
          evt.recipientKeys ? JSON.stringify(evt.recipientKeys) : null,
        ],
      );
      return sosEvents.getById(evt.sosId);
    },

    async getById(sosId) {
      const rows = await db.query(
        'SELECT * FROM sos_events WHERE sos_id = $1 LIMIT 1',
        [sosId],
      );
      return rows.length ? mapSosRow(rows[0]) : null;
    },

    async updateAudio(sosId, { encryptedAudio, audioDurationSec, audioMimeType }) {
      await db.query(
        `UPDATE sos_events
         SET encrypted_audio = $1,
             audio_duration_sec = $2,
             audio_mime_type = $3,
             updated_at = CURRENT_TIMESTAMP
         WHERE sos_id = $4`,
        [
          encryptedAudio ?? null,
          audioDurationSec ?? null,
          audioMimeType ?? null,
          sosId,
        ],
      );
      return sosEvents.getById(sosId);
    },

    async updateStatus(sosId, status) {
      const resolved = status === 'resolved' || status === 'cancelled';
      await db.query(
        `UPDATE sos_events
         SET status = $1,
             resolved_at = CASE WHEN $2 THEN CURRENT_TIMESTAMP ELSE resolved_at END,
             updated_at = CURRENT_TIMESTAMP
         WHERE sos_id = $3`,
        [status, resolved, sosId],
      );
      return sosEvents.getById(sosId);
    },

    async listAccessible(requesterUid) {
      const rows = await db.query(
        `SELECT s.* FROM sos_events s
         WHERE s.sender_uid = $1
            OR EXISTS (
              SELECT 1 FROM circle_members cm
              WHERE cm.user_uid = s.sender_uid AND cm.member_uid = $2
            )
         ORDER BY s.created_at DESC
         LIMIT 50`,
        [requesterUid, requesterUid],
      );
      return rows.map(mapSosRow);
    },
  };

  const journeys = {
    async create(j) {
      await db.withTransaction(async (tx) => {
        await ensureUserExists(tx, j.userId);
        await tx.query(
          `INSERT INTO journeys
             (journey_id, user_id, destination_name, encrypted_destination, start_time, status,
              adaptive_interval_seconds, estimated_arrival, waypoint_count, encrypted_waypoints,
              nonce, mac, encrypted_latest_location)
           VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13)`,
          [
            j.journeyId,
            j.userId,
            j.destinationName ?? null,
            j.encryptedDestination ?? null,
            toPgTimestamp(j.startTime),
            j.status ?? 'active',
            j.adaptiveIntervalSeconds ?? null,
            toPgTimestamp(j.estimatedArrival),
            j.waypointCount ?? 0,
            j.encryptedWaypoints ?? null,
            j.nonce ?? null,
            j.mac ?? null,
            j.encryptedLatestLocation ?? null,
          ],
        );
      });
      return journeys.getById(j.journeyId);
    },

    async getById(journeyId) {
      const rows = await db.query(
        'SELECT * FROM journeys WHERE journey_id = $1 LIMIT 1',
        [journeyId],
      );
      return rows.length ? mapJourneyRow(rows[0]) : null;
    },

    async update(journeyId, patch) {
      const sets = [];
      const params = [];
      const mapField = (col, val) => {
        params.push(val);
        sets.push(`${col} = $${params.length}`);
      };
      if (patch.status !== undefined) mapField('status', patch.status);
      if (patch.adaptiveIntervalSeconds !== undefined) {
        mapField('adaptive_interval_seconds', patch.adaptiveIntervalSeconds);
      }
      if (patch.estimatedArrival !== undefined) {
        mapField('estimated_arrival', toPgTimestamp(patch.estimatedArrival));
      }
      if (patch.latestSpeed !== undefined) mapField('latest_speed', patch.latestSpeed);
      if (patch.waypointCount !== undefined) mapField('waypoint_count', patch.waypointCount);
      if (patch.encryptedWaypoints !== undefined) {
        mapField('encrypted_waypoints', patch.encryptedWaypoints);
      }
      if (patch.nonce !== undefined) mapField('nonce', patch.nonce);
      if (patch.mac !== undefined) mapField('mac', patch.mac);
      if (patch.encryptedLatestLocation !== undefined) {
        mapField('encrypted_latest_location', patch.encryptedLatestLocation);
      }
      if (patch.cancelReason !== undefined) mapField('cancel_reason', patch.cancelReason);
      if (patch.status === 'completed') sets.push('completed_at = CURRENT_TIMESTAMP');
      if (patch.status === 'cancelled') sets.push('cancelled_at = CURRENT_TIMESTAMP');
      if (sets.length > 0) {
        sets.push('updated_at = CURRENT_TIMESTAMP');
        params.push(journeyId);
        await db.query(
          `UPDATE journeys SET ${sets.join(', ')} WHERE journey_id = $${params.length}`,
          params,
        );
      }
      return journeys.getById(journeyId);
    },

    async listAccessible(requesterUid) {
      const rows = await db.query(
        `SELECT j.* FROM journeys j
         WHERE j.user_id = $1
            OR EXISTS (
              SELECT 1 FROM circle_members cm
              WHERE cm.user_uid = j.user_id AND cm.member_uid = $2
            )
         ORDER BY j.updated_at DESC
         LIMIT 50`,
        [requesterUid, requesterUid],
      );
      return rows.map(mapJourneyRow);
    },
  };

  const chats = {
    async getById(chatId) {
      const rows = await db.query(
        'SELECT * FROM chats WHERE chat_id = $1 LIMIT 1',
        [chatId],
      );
      return rows.length ? mapChatRow(rows[0]) : null;
    },

    async isMember(chatId, uid) {
      const rows = await db.query(
        'SELECT 1 AS ok FROM chats WHERE chat_id = $1 AND (member_a_uid = $2 OR member_b_uid = $3) LIMIT 1',
        [chatId, uid, uid],
      );
      return rows.length > 0;
    },

    async upsertChat(chatId, members, { typing, hasTyping = false } = {}) {
      const existing = await chats.getById(chatId);
      if (!existing) {
        const sorted = [...members].sort();
        await db.query(
          `INSERT INTO chats (chat_id, member_a_uid, member_b_uid, typing_json)
           VALUES ($1, $2, $3, $4::jsonb)`,
          [chatId, sorted[0], sorted[1], hasTyping && typing ? JSON.stringify(typing) : null],
        );
        return chats.getById(chatId);
      }
      if (hasTyping) {
        await db.query(
          'UPDATE chats SET typing_json = $1::jsonb, updated_at = CURRENT_TIMESTAMP WHERE chat_id = $2',
          [typing ? JSON.stringify(typing) : null, chatId],
        );
      } else {
        await db.query(
          'UPDATE chats SET updated_at = CURRENT_TIMESTAMP WHERE chat_id = $1',
          [chatId],
        );
      }
      return chats.getById(chatId);
    },

    async listMessages(chatId) {
      const rows = await db.query(
        'SELECT * FROM messages WHERE chat_id = $1 ORDER BY created_at ASC',
        [chatId],
      );
      return rows.map(mapMessageRow);
    },

    async getMessage(chatId, msgId) {
      const rows = await db.query(
        'SELECT * FROM messages WHERE chat_id = $1 AND msg_id = $2 LIMIT 1',
        [chatId, msgId],
      );
      return rows.length ? mapMessageRow(rows[0]) : null;
    },

    async createMessage(chatId, msg) {
      await db.query(
        `INSERT INTO messages
           (msg_id, chat_id, sender_uid, sender_id, sender_name, sender_email, sender_photo_url,
            msg_type, ciphertext, nonce, mac, is_ephemeral, ephemeral_duration, ephemeral_until,
            status, read_by_json)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15, $16::jsonb)`,
        [
          msg.id,
          chatId,
          msg.senderUid,
          msg.senderId ?? msg.senderUid,
          msg.senderName ?? 'Thành viên',
          msg.senderEmail ?? null,
          msg.senderPhotoUrl ?? null,
          msg.type ?? 'text',
          msg.ciphertextBase64,
          msg.nonceBase64,
          msg.macBase64,
          Boolean(msg.ephemeral),
          msg.ephemeralDuration ?? null,
          toPgTimestamp(msg.ephemeralUntil),
          msg.status ?? 'sent',
          JSON.stringify(msg.readBy ?? []),
        ],
      );
      return chats.getMessage(chatId, msg.id);
    },

    async updateMessageStatus(chatId, msgId, { status, readByUid }) {
      return db.withTransaction(async (tx) => {
        const rows = await tx.query(
          'SELECT * FROM messages WHERE chat_id = $1 AND msg_id = $2 FOR UPDATE',
          [chatId, msgId],
        );
        if (!rows.length) return null;
        const row = rows[0];
        const readBy = parseJson(row.read_by_json, []);
        if (readByUid && !readBy.includes(readByUid)) {
          readBy.push(readByUid);
        }
        const nextStatus = status ?? row.status;
        await tx.query(
          `UPDATE messages
           SET status = $1::text,
               delivered_at = CASE WHEN $1::text = 'delivered' AND delivered_at IS NULL THEN CURRENT_TIMESTAMP ELSE delivered_at END,
               read_at = CASE WHEN $1::text = 'read' THEN CURRENT_TIMESTAMP ELSE read_at END,
               read_by_json = $2::jsonb
           WHERE chat_id = $3 AND msg_id = $4`,
          [nextStatus, JSON.stringify(readBy), chatId, msgId],
        );
        const updated = await tx.query(
          'SELECT * FROM messages WHERE chat_id = $1 AND msg_id = $2 LIMIT 1',
          [chatId, msgId],
        );
        return mapMessageRow(updated[0]);
      });
    },

    async deleteMessage(chatId, msgId) {
      await db.query(
        'DELETE FROM messages WHERE chat_id = $1 AND msg_id = $2',
        [chatId, msgId],
      );
    },
  };

  const calls = {
    async getById(callId) {
      const rows = await db.query(
        'SELECT * FROM calls WHERE call_id = $1 LIMIT 1',
        [callId],
      );
      return rows.length ? mapCallRow(rows[0]) : null;
    },

    async isParticipant(callId, uid) {
      const rows = await db.query(
        'SELECT 1 AS ok FROM calls WHERE call_id = $1 AND (caller_uid = $2 OR receiver_uid = $3) LIMIT 1',
        [callId, uid, uid],
      );
      return rows.length > 0;
    },

    async create(call) {
      await db.withTransaction(async (tx) => {
        await tx.query(
          `UPDATE calls SET status = 'ended', ended_at = CURRENT_TIMESTAMP
           WHERE caller_uid = $1 AND status = 'ringing'`,
          [call.callerUid],
        );
        await tx.query(
          `INSERT INTO calls
             (call_id, caller_uid, caller_name, caller_photo_url, receiver_uid, receiver_name,
              receiver_photo_url, status, call_type, is_encrypted,
              caller_candidates_json, receiver_candidates_json)
           VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, '[]'::jsonb, '[]'::jsonb)`,
          [
            call.callId,
            call.callerUid,
            call.callerName,
            call.callerPhotoUrl ?? null,
            call.receiverUid,
            call.receiverName,
            call.receiverPhotoUrl ?? null,
            call.status ?? 'ringing',
            call.type ?? 'voice',
            call.isEncrypted !== false,
          ],
        );
      });
      return calls.getById(call.callId);
    },

    async update(callId, patch) {
      return db.withTransaction(async (tx) => {
        const rows = await tx.query(
          'SELECT * FROM calls WHERE call_id = $1 FOR UPDATE',
          [callId],
        );
        if (!rows.length) return null;
        const row = rows[0];
        const sets = [];
        const params = [];

        if (patch.status !== undefined) {
          params.push(patch.status);
          sets.push(`status = $${params.length}`);
          if (patch.status === 'connected') {
            sets.push('connected_at = COALESCE(connected_at, CURRENT_TIMESTAMP)');
          }
          if (['ended', 'rejected', 'busy'].includes(patch.status)) {
            sets.push('ended_at = COALESCE(ended_at, CURRENT_TIMESTAMP)');
          }
        }
        if (patch.sdpOffer !== undefined) {
          params.push(patch.sdpOffer ? JSON.stringify(patch.sdpOffer) : null);
          sets.push(`sdp_offer_json = $${params.length}::jsonb`);
        }
        if (patch.sdpAnswer !== undefined) {
          params.push(patch.sdpAnswer ? JSON.stringify(patch.sdpAnswer) : null);
          sets.push(`sdp_answer_json = $${params.length}::jsonb`);
        }
        if (patch.appendCallerCandidate) {
          const list = parseJson(row.caller_candidates_json, []);
          list.push(patch.appendCallerCandidate);
          params.push(JSON.stringify(list));
          sets.push(`caller_candidates_json = $${params.length}::jsonb`);
        }
        if (patch.appendReceiverCandidate) {
          const list = parseJson(row.receiver_candidates_json, []);
          list.push(patch.appendReceiverCandidate);
          params.push(JSON.stringify(list));
          sets.push(`receiver_candidates_json = $${params.length}::jsonb`);
        }
        if (sets.length > 0) {
          params.push(callId);
          await tx.query(
            `UPDATE calls SET ${sets.join(', ')} WHERE call_id = $${params.length}`,
            params,
          );
        }
        const updated = await tx.query(
          'SELECT * FROM calls WHERE call_id = $1 LIMIT 1',
          [callId],
        );
        return mapCallRow(updated[0]);
      });
    },

    async listIncoming(receiverUid) {
      const rows = await db.query(
        `SELECT * FROM calls
         WHERE receiver_uid = $1 AND status = 'ringing'
         ORDER BY created_at DESC`,
        [receiverUid],
      );
      return rows.map(mapCallRow);
    },

    async listOutgoing(callerUid) {
      const rows = await db.query(
        `SELECT * FROM calls
         WHERE caller_uid = $1 AND status NOT IN ('ended', 'rejected', 'busy')
         ORDER BY created_at DESC`,
        [callerUid],
      );
      return rows.map(mapCallRow);
    },

    async delete(callId) {
      await db.query('DELETE FROM calls WHERE call_id = $1', [callId]);
    },
  };

  return {
    users,
    keyBackups,
    pairingCodes,
    invitations,
    locations,
    geofenceEvents,
    safeZones,
    sosEvents,
    journeys,
    chats,
    calls,
  };
}
