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

function isSameReciprocalGroup(existingRel, targetReciprocal) {
  const cur = (existingRel ?? '').trim();
  const target = (targetReciprocal ?? '').trim();
  if (!cur || !target) return false;
  if (cur === target) return true;
  if (target === 'Bố/Mẹ' && (cur === 'Bố' || cur === 'Mẹ')) return true;
  if (target === 'Con' && (cur === 'Con trai' || cur === 'Con gái')) return true;
  if (target === 'Ông/Bà' && (cur === 'Ông' || cur === 'Bà')) return true;
  if (target === 'Anh/Chị' && (cur === 'Anh' || cur === 'Chị')) return true;
  return false;
}

function ghostState(row) {
  const until = row?.ghost_until ? new Date(row.ghost_until) : null;
  const active = Boolean(until && until.getTime() > Date.now());
  return { isGhost: active, ghostUntil: active ? until.toISOString() : null };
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
    maxOutsideMinutes: Number(row.max_outside_minutes ?? 0),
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

function mapEvidenceLedgerRow(row) {
  if (!row) return null;
  return {
    id: row.id,
    sosId: row.sos_id,
    seq: Number(row.seq),
    eventType: row.event_type,
    senderUid: row.sender_uid,
    deviceId: row.device_id,
    capturedAt: toIso(row.captured_at),
    payloadHash: row.payload_hash,
    prevHash: row.prev_hash,
    entryHash: row.entry_hash,
    signature: row.signature,
    signerType: row.signer_type ?? 'device_keystore',
    signingPublicKeySpki: row.signing_public_key_spki ?? null,
    signingKeyFingerprint: row.signing_key_fingerprint ?? null,
    createdAt: toIso(row.created_at),
  };
}

function mapCommunityRiskRow(row) {
  if (!row) return null;
  return {
    id: row.id,
    reporterUid: row.reporter_uid,
    category: row.category,
    severity: row.severity ?? 'MEDIUM',
    title: row.title,
    description: row.description ?? '',
    lat: Number(row.lat),
    lng: Number(row.lng),
    radiusMeters: Number(row.radius_meters ?? 250),
    status: row.status ?? 'pending',
    reviewedBy: row.reviewed_by ?? null,
    reviewNote: row.review_note ?? null,
    reviewedAt: toIso(row.reviewed_at),
    expiresAt: toIso(row.expires_at),
    createdAt: toIso(row.created_at),
    updatedAt: toIso(row.updated_at),
  };
}

function mapPublicCommunityRiskRow(row) {
  if (!row) return null;
  // Privacy invariant: TUYỆT ĐỐI không trả reporter_uid / thông tin người báo cáo
  return {
    id: row.id,
    category: row.category,
    severity: row.severity ?? 'MEDIUM',
    title: row.title,
    description: row.description ?? '',
    lat: Number(row.lat),
    lng: Number(row.lng),
    radiusMeters: Number(row.radius_meters ?? 250),
    expiresAt: toIso(row.expires_at),
    createdAt: toIso(row.created_at),
  };
}

function mapSecurityEventRow(row) {
  if (!row) return null;
  return {
    eventId: row.event_id,
    uid: row.uid ?? null,
    deviceId: row.device_id ?? null,
    eventType: row.event_type,
    severity: row.severity,
    ipAddress: row.ip_address ?? null,
    metadata: parseJson(row.metadata_json, {}),
    createdAt: toIso(row.created_at),
  };
}

function mapRemoteCommandRow(row) {
  if (!row) return null;
  return {
    commandId: row.command_id,
    targetUid: row.target_uid,
    targetDeviceId: row.target_device_id ?? null,
    issuedByUid: row.issued_by_uid,
    commandType: row.command_type,
    status: row.status,
    reason: row.reason ?? null,
    createdAt: toIso(row.created_at),
    acknowledgedAt: toIso(row.acknowledged_at),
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

  let bumpSchemaPromise = null;
  const ensureBumpSchema = () => {
    if (!bumpSchemaPromise) {
      bumpSchemaPromise = (async () => {
        await db.query(`ALTER TABLE users ADD COLUMN IF NOT EXISTS ghost_until TIMESTAMPTZ NULL`);
        await db.query(`CREATE TABLE IF NOT EXISTS sos_responders (
          sos_id VARCHAR(128) NOT NULL REFERENCES sos_events(sos_id) ON DELETE CASCADE,
          responder_uid VARCHAR(128) NOT NULL,
          responder_name VARCHAR(255) NULL,
          status VARCHAR(32) NOT NULL DEFAULT 'on_my_way',
          created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
          updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
          PRIMARY KEY (sos_id, responder_uid))`);
        await db.query(`CREATE TABLE IF NOT EXISTS user_avatars (
          uid VARCHAR(128) PRIMARY KEY REFERENCES users(uid) ON DELETE CASCADE,
          content_type VARCHAR(64) NOT NULL CHECK (content_type IN ('image/jpeg', 'image/png', 'image/webp')),
          byte_size INTEGER NOT NULL CHECK (byte_size > 0 AND byte_size <= 2097152),
          sha256 VARCHAR(64) NOT NULL,
          data BYTEA NOT NULL,
          created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
          updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP)`);
        await db.query(`CREATE TABLE IF NOT EXISTS buzzes (
          buzz_id VARCHAR(128) PRIMARY KEY,
          sender_uid VARCHAR(128) NOT NULL,
          sender_name VARCHAR(255) NULL,
          recipient_uid VARCHAR(128) NOT NULL,
          message VARCHAR(280) NULL,
          created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP)`);
      })().catch((err) => { bumpSchemaPromise = null; throw err; });
    }
    return bumpSchemaPromise;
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
           photo_url = CASE
             WHEN users.photo_url LIKE '/api/avatars/%' THEN users.photo_url
             ELSE COALESCE(EXCLUDED.photo_url, users.photo_url)
           END,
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

    async countAll() {
      const rows = await db.query('SELECT COUNT(*)::int AS total FROM users');
      return Number(rows[0]?.total ?? 0);
    },

    async listAll({ limit = 200 } = {}) {
      const safeLimit = Math.min(500, Math.max(1, Number(limit) || 200));
      const rows = await db.query(
        `SELECT uid, email, display_name, role, account_status, public_key_fingerprint, created_at, updated_at
         FROM users
         ORDER BY updated_at DESC
         LIMIT $1`,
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
      await db.query(
        `UPDATE users
         SET account_status = $1,
             updated_at = CURRENT_TIMESTAMP
         WHERE uid = $2`,
        [accountStatus, uid],
      );
      return users.getByUid(uid);
    },

    async setRole(uid, role) {
      await ensureUserExists(db, uid);
      await db.query(
        `UPDATE users
         SET role = $1,
             updated_at = CURRENT_TIMESTAMP
         WHERE uid = $2`,
        [role, uid],
      );
      return users.getByUid(uid);
    },

    async setGhostMode(uid, ghostUntil) {
      await ensureBumpSchema();
      await ensureUserExists(db, uid);
      const rows = await db.query(
        `UPDATE users SET ghost_until = $1, updated_at = CURRENT_TIMESTAMP WHERE uid = $2 RETURNING ghost_until`,
        [ghostUntil ?? null, uid],
      );
      return { uid, ...ghostState(rows[0] ?? {}) };
    },
    async getGhostStatus(uid) {
      await ensureBumpSchema();
      const rows = await db.query('SELECT ghost_until FROM users WHERE uid = $1 LIMIT 1', [uid]);
      return { uid, ...ghostState(rows[0] ?? {}) };
    },
    async saveAvatar(uid, { contentType, data, sha256 }) {
      await ensureBumpSchema();
      await ensureUserExists(db, uid);
      const photoUrl = `/api/avatars/${encodeURIComponent(uid)}?v=${String(sha256).slice(0, 12)}`;
      const rows = await db.query(
        `INSERT INTO user_avatars (uid, content_type, byte_size, sha256, data)
         VALUES ($1, $2, $3, $4, $5)
         ON CONFLICT (uid) DO UPDATE SET
           content_type = EXCLUDED.content_type,
           byte_size = EXCLUDED.byte_size,
           sha256 = EXCLUDED.sha256,
           data = EXCLUDED.data,
           updated_at = CURRENT_TIMESTAMP
         RETURNING updated_at`,
        [uid, contentType, data.length, sha256, data],
      );
      await db.query(
        'UPDATE users SET photo_url = $1, updated_at = CURRENT_TIMESTAMP WHERE uid = $2',
        [photoUrl, uid],
      );
      return { uid, photoUrl, contentType, byteSize: data.length, sha256, updatedAt: toIso(rows[0]?.updated_at) };
    },
    async getAvatar(uid) {
      await ensureBumpSchema();
      const rows = await db.query(
        'SELECT uid, content_type, byte_size, sha256, data, updated_at FROM user_avatars WHERE uid = $1 LIMIT 1',
        [uid],
      );
      if (!rows.length) return null;
      const r = rows[0];
      return {
        uid: r.uid,
        contentType: r.content_type,
        byteSize: Number(r.byte_size),
        sha256: r.sha256,
        data: Buffer.isBuffer(r.data) ? r.data : Buffer.from(r.data),
        updatedAt: toIso(r.updated_at),
      };
    },
    async deleteAvatar(uid) {
      await ensureBumpSchema();
      const rows = await db.query('DELETE FROM user_avatars WHERE uid = $1 RETURNING uid', [uid]);
      await db.query(
        `UPDATE users SET photo_url = NULL, updated_at = CURRENT_TIMESTAMP
         WHERE uid = $1 AND photo_url LIKE '/api/avatars/%'`,
        [uid],
      );
      const user = await users.getByUid(uid);
      return { uid, deleted: rows.length > 0, photoUrl: user?.photoUrl ?? null };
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

    async hasCircleConsent(uidA, uidB) {
      if (!uidA || !uidB || uidA === uidB) return false;
      const rows = await db.query(
        `SELECT 1 AS ok
         FROM circle_members
         WHERE (user_uid = $1 AND member_uid = $2)
            OR (user_uid = $2 AND member_uid = $1)
         UNION ALL
         SELECT 1 AS ok
         FROM invitations
         WHERE status = 'accepted'
           AND ((sender_uid = $1 AND recipient_uid = $2)
             OR (sender_uid = $2 AND recipient_uid = $1))
         UNION ALL
         SELECT 1 AS ok
         FROM pairing_codes
         WHERE status = 'used'
           AND ((uid = $1 AND used_by_uid = $2)
             OR (uid = $2 AND used_by_uid = $1))
         LIMIT 1`,
        [uidA, uidB],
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
          const peerRows = await tx.query(
            'SELECT relation FROM circle_members WHERE user_uid = $1 AND member_uid = $2 LIMIT 1',
            [memberUid, userUid],
          );
          if (peerRows.length && !isSameReciprocalGroup(peerRows[0].relation, reciprocal)) {
            await tx.query(
              `UPDATE circle_members
               SET relation = $3
               WHERE user_uid = $1 AND member_uid = $2`,
              [memberUid, userUid, reciprocal],
            );
          }
        }
        if (settings.isGuardian === false) {
          await tx.query(
            `UPDATE circle_members
             SET guardian_locked = FALSE, guardian_status = 'none', guardian_requested_by = NULL
             WHERE user_uid = $1 AND member_uid = $2`,
            [memberUid, userUid],
          );
          await tx.query(
            'DELETE FROM guardian_safe_zones WHERE guardian_uid = $1 AND target_uid = $2',
            [userUid, memberUid],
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
        // Chặn khóa giám hộ ngược vòng tròn (nếu targetUid đang giám hộ guardianUid)
        const reverseGuard = await tx.query(
          'SELECT guardian_locked FROM circle_members WHERE user_uid = $1 AND member_uid = $2 LIMIT 1',
          [guardianUid, targetUid],
        );
        if (reverseGuard.length && Boolean(reverseGuard[0].guardian_locked)) {
          return { forbidden: true, reason: 'GUARDIAN_CONFLICT' };
        }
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
        if (!accept && rows[0].guardian_locked) {
          return { forbidden: true };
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

    async revokeGuardian(guardianUid, targetUid) {
      return db.withTransaction(async (tx) => {
        const gRows = await tx.query(
          'SELECT is_guardian, guardian_locked, guardian_status FROM circle_members WHERE user_uid = $1 AND member_uid = $2 LIMIT 1',
          [guardianUid, targetUid],
        );
        const tRows = await tx.query(
          'SELECT is_guardian, guardian_locked, guardian_status FROM circle_members WHERE user_uid = $1 AND member_uid = $2 LIMIT 1',
          [targetUid, guardianUid],
        );
        if (!gRows.length || !tRows.length) return null;

        const gRow = gRows[0];
        const tRow = tRows[0];
        const callerIsGuardian =
          Boolean(gRow.is_guardian) ||
          Boolean(tRow.guardian_locked) ||
          tRow.guardian_status === 'active' ||
          tRow.guardian_status === 'pending';

        if (!callerIsGuardian) {
          if (Boolean(gRow.guardian_locked)) {
            return { forbidden: true, reason: 'GUARDIAN_LOCKED' };
          }
          return { forbidden: true, reason: 'NOT_GUARDIAN' };
        }

        await tx.query(
          `UPDATE circle_members
           SET is_guardian = FALSE, alert_enabled = FALSE
           WHERE user_uid = $1 AND member_uid = $2`,
          [guardianUid, targetUid],
        );
        await tx.query(
          `UPDATE circle_members
           SET guardian_locked = FALSE,
               guardian_status = 'none',
               guardian_requested_by = NULL
           WHERE user_uid = $1 AND member_uid = $2`,
          [targetUid, guardianUid],
        );
        const deletedZones = await tx.query(
          'DELETE FROM guardian_safe_zones WHERE guardian_uid = $1 AND target_uid = $2 RETURNING zone_id',
          [guardianUid, targetUid],
        );
        const deletedZoneIds = deletedZones.map((r) => r.zone_id);

        return {
          guardianUid,
          targetUid,
          guardianStatus: 'none',
          guardianLocked: false,
          isGuardian: false,
          revokedByGuardian: true,
          deletedZoneIds,
        };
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
        await tx.query(
          `UPDATE invitations
           SET status = 'revoked', updated_at = CURRENT_TIMESTAMP
           WHERE status = 'accepted'
             AND ((sender_uid = $1 AND recipient_uid = $2)
               OR (sender_uid = $2 AND recipient_uid = $1))`,
          [userUid, memberUid],
        );
        await tx.query(
          `UPDATE pairing_codes
           SET status = 'revoked'
           WHERE status = 'used'
             AND ((uid = $1 AND used_by_uid = $2)
               OR (uid = $2 AND used_by_uid = $1))`,
          [userUid, memberUid],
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

    async getFcmTokensByUids(uids) {
      const uniqueUids = Array.isArray(uids)
        ? [...new Set(uids.map((u) => String(u ?? '').trim()).filter(Boolean))]
        : [];
      if (uniqueUids.length === 0) return [];
      const rows = await db.query(
        'SELECT uid, fcm_token FROM user_fcm_tokens WHERE uid = ANY($1)',
        [uniqueUids],
      );
      return rows
        .filter((r) => Boolean(r.fcm_token))
        .map((r) => ({ uid: r.uid, fcmToken: r.fcm_token }));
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
          // Dọn sạch mọi lời mời pending trùng lặp khác giữa cùng 2 người
          await tx.query(
            `UPDATE invitations
             SET status = 'accepted',
                 recipient_uid = COALESCE(recipient_uid, $2),
                 updated_at = CURRENT_TIMESTAMP
             WHERE id <> $3
               AND status = 'pending'
               AND ((sender_uid = $1 AND (recipient_uid = $2 OR LOWER(recipient_email) = LOWER($4)))
                 OR (sender_uid = $2 AND (recipient_uid = $1 OR LOWER(recipient_email) = LOWER($5))))`,
            [row.sender_uid, recipientUid, id, row.recipient_email ?? '', row.sender_email ?? ''],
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
      await ensureBumpSchema();
      const rows = await db.query(
        `SELECT l.*, u.ghost_until AS owner_ghost_until
         FROM locations l LEFT JOIN users u ON u.uid = l.uid
         WHERE l.uid = $1 LIMIT 1`,
        [uid],
      );
      if (!rows.length) return null;
      const mapped = { ...mapLocationRow(rows[0]), ...ghostState({ ghost_until: rows[0].owner_ghost_until }) };
      if (!viewerUid || viewerUid === uid) return mapped;
      if (mapped.isGhost) {
        const settings0 = await users.getCircleMemberSettings(uid, viewerUid);
        if (!settings0) return null;
        return { ...mapped, isSharing: false, encryptedPos: null, recipientKeys: null };
      }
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
      await ensureBumpSchema();
      const rows = await db.query(
        `SELECT l.*,
                cm.can_view_location AS viewer_allowed,
                cm.guardian_locked AS viewer_guardian_locked,
                u.ghost_until AS owner_ghost_until
         FROM locations l
         LEFT JOIN users u ON u.uid = l.uid
         LEFT JOIN circle_members cm
           ON cm.user_uid = l.uid AND cm.member_uid = $1
         WHERE l.uid = $1
            OR cm.member_uid IS NOT NULL`,
        [requesterUid],
      );
      return rows.map((row) => {
        const mapped = { ...mapLocationRow(row), ...ghostState({ ghost_until: row.owner_ghost_until }) };
        if (row.uid === requesterUid) return mapped;
        if (mapped.isGhost) {
          return { ...mapped, isSharing: false, encryptedPos: null, recipientKeys: null };
        }
        const isGuardian = Boolean(row.viewer_guardian_locked);
        const canView = row.viewer_allowed !== false || isGuardian;
        if (!canView || (!mapped.isSharing && !isGuardian)) {
          return { ...mapped, isSharing: false, encryptedPos: null, recipientKeys: null };
        }
        return { ...mapped, isSharing: true };
      });
    },

    async listAuthorizedViewerUids(ownerUid, { isSharing = true } = {}) {
      const ghost = await users.getGhostStatus(ownerUid).catch(() => ({ isGhost: false }));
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
        const canView = !ghost.isGhost && (r.can_view_location !== false || isGuardian);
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
          (zone_id, guardian_uid, target_uid, zone_name, zone_type, encrypted_zone, radius_km, cooldown_minutes, max_outside_minutes, is_active)
         VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10)
         ON CONFLICT (zone_id) DO UPDATE SET
           zone_name=EXCLUDED.zone_name,
           zone_type=EXCLUDED.zone_type,
           encrypted_zone=EXCLUDED.encrypted_zone,
           radius_km=EXCLUDED.radius_km,
           cooldown_minutes=EXCLUDED.cooldown_minutes,
           max_outside_minutes=EXCLUDED.max_outside_minutes,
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
          Math.max(0, Number(zone.maxOutsideMinutes ?? 0)),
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
             max_outside_minutes = COALESCE($8, max_outside_minutes),
             is_active = COALESCE($9, is_active),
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
          patch.maxOutsideMinutes === undefined ? null : Math.max(0, Number(patch.maxOutsideMinutes)),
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
           (sos_id, sender_uid, sender_name, sender_email, status, trigger_source, encrypted_event,
            encrypted_location, encrypted_audio, audio_duration_sec, audio_mime_type,
            nonce, session_key_id, recipient_keys_json)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14::jsonb)`,
        [
          evt.sosId,
          evt.senderUid,
          evt.senderName,
          evt.senderEmail ?? null,
          evt.status ?? 'active',
          evt.triggerSource ?? 'manual',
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

    async updateStatus(sosId, status, { triggerSource = null } = {}) {
      const resolved = status === 'resolved' || status === 'cancelled';
      await db.query(
        `UPDATE sos_events
         SET status = $1,
             trigger_source = COALESCE($2, trigger_source),
             resolved_at = CASE WHEN $3 THEN CURRENT_TIMESTAMP ELSE resolved_at END,
             updated_at = CURRENT_TIMESTAMP
         WHERE sos_id = $4`,
        [status, triggerSource, resolved, sosId],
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

    async listAllMetadata({ status = null, limit = 50 } = {}) {
      await ensureEvidenceSchema();
      const safeLimit = Math.min(200, Math.max(1, Number(limit) || 50));
      const params = [];
      let whereClause = '';
      if (status) {
        params.push(status);
        whereClause = `WHERE s.status = $${params.length}`;
      }
      params.push(safeLimit);
      const rows = await db.query(
        `SELECT s.sos_id, s.sender_uid, s.sender_name, s.status, s.trigger_source,
                (s.encrypted_audio IS NOT NULL AND s.encrypted_audio <> '') AS has_audio,
                s.audio_duration_sec, s.created_at, s.updated_at, s.resolved_at,
                COALESCE(ev.cnt, 0)::int AS evidence_count
         FROM sos_events s
         LEFT JOIN (
           SELECT sos_id, COUNT(*)::int AS cnt
           FROM sos_evidence_ledger
           GROUP BY sos_id
         ) ev ON ev.sos_id = s.sos_id
         ${whereClause}
         ORDER BY s.created_at DESC
         LIMIT $${params.length}`,
        params,
      );
      return rows.map((r) => {
        const evidenceCount = Number(r.evidence_count ?? 0);
        return {
          sosId: r.sos_id,
          senderUid: r.sender_uid,
          senderName: r.sender_name,
          status: r.status,
          triggerSource: r.trigger_source ?? 'manual',
          hasAudio: Boolean(r.has_audio),
          audioDurationSec: r.audio_duration_sec ?? null,
          evidenceCount,
          evidenceChainStatus: evidenceCount > 0 ? 'signed' : 'unsigned',
          createdAt: toIso(r.created_at),
          updatedAt: toIso(r.updated_at),
          resolvedAt: toIso(r.resolved_at),
        };
      });
    },

    async ackResponder(sosId, { responderUid, responderName = null }) {
      await ensureBumpSchema();
      const rows = await db.query(
        `INSERT INTO sos_responders (sos_id, responder_uid, responder_name, status)
         VALUES ($1, $2, $3, 'on_my_way')
         ON CONFLICT (sos_id, responder_uid) DO UPDATE SET
           responder_name = COALESCE(EXCLUDED.responder_name, sos_responders.responder_name),
           status = 'on_my_way',
           updated_at = CURRENT_TIMESTAMP
         RETURNING *`,
        [sosId, responderUid, responderName ?? null],
      );
      const r = rows[0];
      return {
        sosId: r.sos_id, responderUid: r.responder_uid, responderName: r.responder_name ?? null,
        status: r.status, createdAt: toIso(r.created_at), updatedAt: toIso(r.updated_at),
      };
    },
    async listResponders(sosId) {
      await ensureBumpSchema();
      const rows = await db.query(
        'SELECT * FROM sos_responders WHERE sos_id = $1 ORDER BY created_at ASC',
        [sosId],
      );
      return rows.map((r) => ({
        sosId: r.sos_id, responderUid: r.responder_uid, responderName: r.responder_name ?? null,
        status: r.status, createdAt: toIso(r.created_at), updatedAt: toIso(r.updated_at),
      }));
    },
    async countActive() {
      const rows = await db.query(
        `SELECT COUNT(*)::int AS total FROM sos_events WHERE status = 'active'`,
      );
      return Number(rows[0]?.total ?? 0);
    },
  };

  let journeysSchemaPromise = null;
  const ensureJourneysSchema = () => {
    if (!journeysSchemaPromise) {
      journeysSchemaPromise = (async () => {
        await db.query(
          `ALTER TABLE journeys
           ADD COLUMN IF NOT EXISTS recipient_keys_json JSONB NULL,
           ADD COLUMN IF NOT EXISTS share_code_hash TEXT NULL,
           ADD COLUMN IF NOT EXISTS expires_at TIMESTAMPTZ NULL`,
        );
        await db.query(
          `CREATE INDEX IF NOT EXISTS idx_journey_share_code_hash
           ON journeys (share_code_hash)
           WHERE share_code_hash IS NOT NULL`,
        );
      })().catch((err) => {
        journeysSchemaPromise = null;
        throw err;
      });
    }
    return journeysSchemaPromise;
  };

  const journeys = {
    async ensureSchema() {
      return ensureJourneysSchema();
    },

    async create(j) {
      await ensureJourneysSchema();
      const storedDestinationName = j.encryptedDestination ? null : (j.destinationName ?? null);
      await db.withTransaction(async (tx) => {
        await ensureUserExists(tx, j.userId);
        await tx.query(
          `INSERT INTO journeys
             (journey_id, user_id, destination_name, encrypted_destination, start_time, status,
              adaptive_interval_seconds, estimated_arrival, waypoint_count, encrypted_waypoints,
              nonce, mac, encrypted_latest_location, recipient_keys_json, share_code_hash, expires_at)
           VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14::jsonb, $15, $16)`,
          [
            j.journeyId,
            j.userId,
            storedDestinationName,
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
            j.recipientKeys ? JSON.stringify(j.recipientKeys) : null,
            j.shareCodeHash ?? null,
            toPgTimestamp(j.expiresAt),
          ],
        );
      });
      return journeys.getById(j.journeyId);
    },

    async getById(journeyId) {
      await ensureJourneysSchema();
      const rows = await db.query(
        'SELECT * FROM journeys WHERE journey_id = $1 LIMIT 1',
        [journeyId],
      );
      return rows.length ? mapJourneyRow(rows[0]) : null;
    },

    async getByShareCodeHash(codeHash, callerUid = null) {
      await ensureJourneysSchema();
      if (callerUid) {
        const rows = await db.query(
          `SELECT j.*,
                  (j.expires_at IS NOT NULL AND j.expires_at <= NOW()) AS is_expired,
                  (
                    j.user_id = $2
                    OR EXISTS (
                      SELECT 1 FROM circle_members cm
                      WHERE cm.user_uid = j.user_id AND cm.member_uid = $2
                    )
                  ) AS is_authorized
           FROM journeys j
           WHERE j.share_code_hash = $1
           ORDER BY
             is_authorized DESC,
             (j.expires_at IS NULL OR j.expires_at > NOW()) DESC,
             j.created_at DESC
           LIMIT 1`,
          [codeHash, callerUid],
        );
        if (!rows.length) return null;
        return {
          journey: mapJourneyRow(rows[0]),
          isExpired: Boolean(rows[0].is_expired),
          authorized: Boolean(rows[0].is_authorized),
        };
      }
      const rows = await db.query(
        `SELECT j.*, (j.expires_at IS NOT NULL AND j.expires_at <= NOW()) AS is_expired
         FROM journeys j
         WHERE j.share_code_hash = $1
         ORDER BY j.created_at DESC
         LIMIT 1`,
        [codeHash],
      );
      if (!rows.length) return null;
      return {
        journey: mapJourneyRow(rows[0]),
        isExpired: Boolean(rows[0].is_expired),
      };
    },

    async getPublicGuestViewByCodeHash(codeHash) {
      await ensureJourneysSchema();
      const rows = await db.query(
        `SELECT j.*,
                (j.expires_at IS NOT NULL AND j.expires_at <= NOW()) AS is_expired,
                u.display_name AS owner_display_name,
                l.battery AS owner_battery_level,
                EXISTS (
                  SELECT 1 FROM sos_events s
                  WHERE s.sender_uid = j.user_id AND s.status = 'active'
                ) AS has_active_sos
         FROM journeys j
         LEFT JOIN users u ON u.uid = j.user_id
         LEFT JOIN locations l ON l.uid = j.user_id
         WHERE j.share_code_hash = $1
         ORDER BY j.created_at DESC
         LIMIT 1`,
        [codeHash],
      );
      if (!rows.length) return null;
      const row = rows[0];
      return {
        journey: mapJourneyRow(row),
        ownerDisplayName: row.owner_display_name ?? null,
        batteryLevel:
          row.owner_battery_level !== null && row.owner_battery_level !== undefined
            ? Number(row.owner_battery_level)
            : null,
        hasActiveSos: Boolean(row.has_active_sos),
        isExpired: Boolean(row.is_expired),
      };
    },

    async listActiveSharedByUserId(userId) {
      await ensureJourneysSchema();
      const rows = await db.query(
        `SELECT * FROM journeys
         WHERE user_id = $1
           AND status = 'active'
           AND share_code_hash IS NOT NULL
           AND (expires_at IS NULL OR expires_at > NOW())
         ORDER BY updated_at DESC`,
        [userId],
      );
      return rows.map(mapJourneyRow);
    },

    async update(journeyId, patch) {
      await ensureJourneysSchema();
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
      if (patch.recipientKeys !== undefined) {
        params.push(patch.recipientKeys ? JSON.stringify(patch.recipientKeys) : null);
        sets.push(`recipient_keys_json = $${params.length}::jsonb`);
      }
      if (patch.shareCodeHash !== undefined) {
        mapField('share_code_hash', patch.shareCodeHash);
      }
      if (patch.expiresAt !== undefined) {
        mapField('expires_at', toPgTimestamp(patch.expiresAt));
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
      await ensureJourneysSchema();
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

  const devices = {
    async upsertDevice(data) {
      await ensureEvidenceSchema();
      await ensureUserExists(db, data.uid);
      const raspFlags =
        data.raspFlags && typeof data.raspFlags === 'object' ? data.raspFlags : {};
      const isRooted = Boolean(data.isRooted || raspFlags.rooted);
      const rows = await db.query(
        `INSERT INTO user_devices
           (device_id, uid, device_name, platform, app_version, public_key_fingerprint,
            is_rooted, rasp_flags_json, status, last_ip,
            signing_public_key_spki, signing_key_fingerprint, last_seen_at)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8::jsonb, $9, $10, $11, $12, NOW())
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
           status = CASE
             WHEN user_devices.status IN ('wipe_pending', 'revoked') THEN user_devices.status
             ELSE EXCLUDED.status
           END,
           last_ip = COALESCE(EXCLUDED.last_ip, user_devices.last_ip),
           last_seen_at = NOW()
         RETURNING *`,
        [
          data.deviceId,
          data.uid,
          data.deviceName ?? null,
          data.platform ?? 'android',
          data.appVersion ?? null,
          data.publicKeyFingerprint ?? null,
          isRooted,
          JSON.stringify(raspFlags),
          data.status ?? 'active',
          data.lastIp ?? null,
          data.signingPublicKeySpki ?? null,
          data.signingKeyFingerprint ?? null,
        ],
      );
      return mapDeviceRow(rows[0]);
    },

    async getById(deviceId) {
      const rows = await db.query(
        'SELECT * FROM user_devices WHERE device_id = $1 LIMIT 1',
        [deviceId],
      );
      return rows.length ? mapDeviceRow(rows[0]) : null;
    },

    async listByUid(uid) {
      const rows = await db.query(
        `SELECT * FROM user_devices
         WHERE uid = $1
         ORDER BY last_seen_at DESC`,
        [uid],
      );
      return rows.map(mapDeviceRow);
    },

    async listAll({ limit = 200 } = {}) {
      const safeLimit = Math.min(500, Math.max(1, Number(limit) || 200));
      const rows = await db.query(
        `SELECT d.*,
                u.email AS owner_email,
                u.display_name AS owner_display_name,
                u.account_status AS owner_account_status,
                lc.command_id AS last_cmd_id,
                lc.command_type AS last_cmd_type,
                lc.status AS last_cmd_status,
                lc.reason AS last_cmd_reason,
                lc.created_at AS last_cmd_created_at,
                lc.acknowledged_at AS last_cmd_ack_at
         FROM user_devices d
         LEFT JOIN users u ON u.uid = d.uid
         LEFT JOIN LATERAL (
           SELECT command_id, command_type, status, reason, created_at, acknowledged_at
           FROM remote_commands rc
           WHERE rc.target_uid = d.uid
             AND (rc.target_device_id IS NULL OR rc.target_device_id = d.device_id)
           ORDER BY rc.created_at DESC
           LIMIT 1
         ) lc ON TRUE
         ORDER BY d.last_seen_at DESC
         LIMIT $1`,
        [safeLimit],
      );
      return rows.map((r) => ({
        ...mapDeviceRow(r),
        ownerEmail: r.owner_email ?? null,
        ownerDisplayName: r.owner_display_name ?? null,
        ownerAccountStatus: r.owner_account_status ?? 'active',
        lastCommand: r.last_cmd_id
          ? {
              commandId: r.last_cmd_id,
              commandType: r.last_cmd_type,
              status: r.last_cmd_status,
              reason: r.last_cmd_reason ?? null,
              createdAt: toIso(r.last_cmd_created_at),
              acknowledgedAt: toIso(r.last_cmd_ack_at),
            }
          : null,
      }));
    },

    async updateStatus(deviceId, status) {
      const rows = await db.query(
        `UPDATE user_devices
         SET status = $1, last_seen_at = NOW()
         WHERE device_id = $2
         RETURNING *`,
        [status, deviceId],
      );
      return rows.length ? mapDeviceRow(rows[0]) : null;
    },

    async markUserDevicesStatus(uid, status, targetDeviceId = null) {
      if (targetDeviceId) {
        const rows = await db.query(
          `UPDATE user_devices
           SET status = $1, last_seen_at = NOW()
           WHERE uid = $2 AND device_id = $3
           RETURNING *`,
          [status, uid, targetDeviceId],
        );
        return rows.map(mapDeviceRow);
      }
      const rows = await db.query(
        `UPDATE user_devices
         SET status = $1, last_seen_at = NOW()
         WHERE uid = $2
         RETURNING *`,
        [status, uid],
      );
      return rows.map(mapDeviceRow);
    },

    async getStats() {
      const rows = await db.query(
        `SELECT
           COUNT(*)::int AS total_devices,
           COUNT(*) FILTER (
             WHERE is_rooted = TRUE
                OR COALESCE((rasp_flags_json->>'rooted')::boolean, FALSE) = TRUE
                OR COALESCE((rasp_flags_json->>'frida')::boolean, FALSE) = TRUE
                OR COALESCE((rasp_flags_json->>'debugger')::boolean, FALSE) = TRUE
                OR COALESCE((rasp_flags_json->>'tampered')::boolean, FALSE) = TRUE
                OR COALESCE((rasp_flags_json->>'emulator')::boolean, FALSE) = TRUE
           )::int AS flagged_devices
         FROM user_devices`,
      );
      return {
        totalDevices: Number(rows[0]?.total_devices ?? 0),
        rootedOrFlaggedDevices: Number(rows[0]?.flagged_devices ?? 0),
      };
    },
  };

  const securityEvents = {
    async create(evt) {
      const rows = await db.query(
        `INSERT INTO security_events
           (event_id, uid, device_id, event_type, severity, ip_address, metadata_json)
         VALUES ($1, $2, $3, $4, $5, $6, $7::jsonb)
         RETURNING *`,
        [
          evt.eventId,
          evt.uid ?? null,
          evt.deviceId ?? null,
          evt.eventType,
          evt.severity,
          evt.ipAddress ?? null,
          JSON.stringify(
            evt.metadata && typeof evt.metadata === 'object' ? evt.metadata : {},
          ),
        ],
      );
      return mapSecurityEventRow(rows[0]);
    },

    async list({ severity = null, eventType = null, limit = 50 } = {}) {
      const safeLimit = Math.min(200, Math.max(1, Number(limit) || 50));
      const conds = [];
      const params = [];
      if (severity) {
        params.push(severity);
        conds.push(`severity = $${params.length}`);
      }
      if (eventType) {
        params.push(eventType);
        conds.push(`event_type = $${params.length}`);
      }
      const whereClause = conds.length ? `WHERE ${conds.join(' AND ')}` : '';
      params.push(safeLimit);
      const rows = await db.query(
        `SELECT * FROM security_events
         ${whereClause}
         ORDER BY created_at DESC
         LIMIT $${params.length}`,
        params,
      );
      return rows.map(mapSecurityEventRow);
    },

    async getOverviewLast24h() {
      const sevRows = await db.query(
        `SELECT severity, COUNT(*)::int AS cnt
         FROM security_events
         WHERE created_at >= NOW() - INTERVAL '24 hours'
         GROUP BY severity`,
      );
      const typeRows = await db.query(
        `SELECT event_type, COUNT(*)::int AS cnt
         FROM security_events
         WHERE created_at >= NOW() - INTERVAL '24 hours'
         GROUP BY event_type`,
      );
      const bySeverity = { LOW: 0, MEDIUM: 0, HIGH: 0, CRITICAL: 0 };
      let total = 0;
      for (const r of sevRows) {
        const cnt = Number(r.cnt ?? 0);
        bySeverity[r.severity] = cnt;
        total += cnt;
      }
      const byType = {};
      for (const r of typeRows) {
        byType[r.event_type] = Number(r.cnt ?? 0);
      }
      return { total, bySeverity, byType };
    },
  };

  const remoteCommands = {
    async create(cmd) {
      await ensureUserExists(db, cmd.targetUid);
      const rows = await db.query(
        `INSERT INTO remote_commands
           (command_id, target_uid, target_device_id, issued_by_uid, command_type, status, reason)
         VALUES ($1, $2, $3, $4, $5, $6, $7)
         RETURNING *`,
        [
          cmd.commandId,
          cmd.targetUid,
          cmd.targetDeviceId ?? null,
          cmd.issuedByUid,
          cmd.commandType,
          cmd.status ?? 'pending',
          cmd.reason ?? null,
        ],
      );
      return mapRemoteCommandRow(rows[0]);
    },

    async getById(commandId) {
      const rows = await db.query(
        'SELECT * FROM remote_commands WHERE command_id = $1 LIMIT 1',
        [commandId],
      );
      return rows.length ? mapRemoteCommandRow(rows[0]) : null;
    },

    async listPendingForUser(targetUid, { deviceId = null } = {}) {
      if (deviceId) {
        const rows = await db.query(
          `SELECT * FROM remote_commands
           WHERE target_uid = $1
             AND status IN ('pending', 'delivered')
             AND (target_device_id IS NULL OR target_device_id = $2)
           ORDER BY created_at ASC`,
          [targetUid, deviceId],
        );
        return rows.map(mapRemoteCommandRow);
      }
      const rows = await db.query(
        `SELECT * FROM remote_commands
         WHERE target_uid = $1
           AND status IN ('pending', 'delivered')
         ORDER BY created_at ASC`,
        [targetUid],
      );
      return rows.map(mapRemoteCommandRow);
    },

    async acknowledge(commandId, actorUid) {
      const existing = await remoteCommands.getById(commandId);
      if (!existing) return null;
      if (existing.targetUid !== actorUid) return { forbidden: true };
      const rows = await db.query(
        `UPDATE remote_commands
         SET status = 'acknowledged',
             acknowledged_at = NOW()
         WHERE command_id = $1
         RETURNING *`,
        [commandId],
      );
      return rows.length ? mapRemoteCommandRow(rows[0]) : null;
    },
  };

  function mapDeadManSwitchRow(row) {
    if (!row) return null;
    return {
      id: row.id,
      userId: row.user_id,
      status: row.status,
      durationSec: Number(row.duration_sec),
      gracePeriodSec: Number(row.grace_period_sec ?? 60),
      expiresAt: toIso(row.expires_at),
      encryptedLocation: row.encrypted_location ?? null,
      encryptedNote: row.encrypted_note ?? null,
      recipientKeys: parseJson(row.recipient_keys_json, {}),
      triggeredSosId: row.triggered_sos_id ?? null,
      createdAt: toIso(row.created_at),
      updatedAt: toIso(row.updated_at),
      resolvedAt: toIso(row.resolved_at),
    };
  }

  let dmsSchemaPromise = null;
  const ensureDeadManSchema = () => {
    if (!dmsSchemaPromise) {
      dmsSchemaPromise = (async () => {
        await db.query(
          `ALTER TABLE sos_events ADD COLUMN IF NOT EXISTS trigger_source TEXT NOT NULL DEFAULT 'manual'`,
        );
        await db.query(
          `CREATE TABLE IF NOT EXISTS dead_man_switches (
             id TEXT PRIMARY KEY,
             user_id TEXT NOT NULL REFERENCES users(uid) ON DELETE CASCADE,
             status TEXT NOT NULL DEFAULT 'armed',
             duration_sec INTEGER NOT NULL,
             grace_period_sec INTEGER NOT NULL DEFAULT 60,
             expires_at TIMESTAMPTZ NOT NULL,
             encrypted_location TEXT NULL,
             encrypted_note TEXT NULL,
             recipient_keys_json JSONB NOT NULL DEFAULT '{}'::jsonb,
             triggered_sos_id TEXT NULL,
             created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
             updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
             resolved_at TIMESTAMPTZ NULL
           )`,
        );
      })().catch((err) => {
        dmsSchemaPromise = null;
        throw err;
      });
    }
    return dmsSchemaPromise;
  };

  const deadManSwitches = {
    async ensureSchema() {
      return ensureDeadManSchema();
    },

    async create(input) {
      await ensureDeadManSchema();
      await db.withTransaction(async (tx) => {
        await ensureUserExists(tx, input.userId);
        await tx.query(
          `UPDATE dead_man_switches
           SET status = 'cancelled', resolved_at = NOW(), updated_at = NOW()
           WHERE user_id = $1 AND status = 'armed'`,
          [input.userId],
        );
        await tx.query(
          `INSERT INTO dead_man_switches
             (id, user_id, status, duration_sec, grace_period_sec, expires_at,
              encrypted_location, encrypted_note, recipient_keys_json)
           VALUES ($1, $2, 'armed', $3, $4, $5, $6, $7, $8::jsonb)`,
          [
            input.id,
            input.userId,
            Number(input.durationSec),
            Number(input.gracePeriodSec ?? 60),
            toPgTimestamp(input.expiresAt),
            input.encryptedLocation ?? null,
            input.encryptedNote ?? null,
            JSON.stringify(input.recipientKeys ?? {}),
          ],
        );
      });
      return deadManSwitches.getById(input.id);
    },

    async getById(id) {
      await ensureDeadManSchema();
      const rows = await db.query(
        'SELECT * FROM dead_man_switches WHERE id = $1 LIMIT 1',
        [id],
      );
      return rows.length ? mapDeadManSwitchRow(rows[0]) : null;
    },

    async getActiveByUserId(userId) {
      await ensureDeadManSchema();
      const rows = await db.query(
        `SELECT * FROM dead_man_switches
         WHERE user_id = $1 AND status = 'armed'
         ORDER BY created_at DESC
         LIMIT 1`,
        [userId],
      );
      return rows.length ? mapDeadManSwitchRow(rows[0]) : null;
    },

    async updateHeartbeat(id, userId, { encryptedLocation, encryptedNote, recipientKeys }) {
      await ensureDeadManSchema();
      const existing = await deadManSwitches.getById(id);
      if (!existing) return null;
      if (existing.userId !== userId) return { forbidden: true };
      if (existing.status !== 'armed') return { notArmed: true, record: existing };

      const sets = ['updated_at = NOW()'];
      const params = [];
      if (encryptedLocation !== undefined) {
        params.push(encryptedLocation);
        sets.push(`encrypted_location = $${params.length}`);
      }
      if (encryptedNote !== undefined) {
        params.push(encryptedNote);
        sets.push(`encrypted_note = $${params.length}`);
      }
      if (recipientKeys !== undefined && recipientKeys !== null) {
        params.push(JSON.stringify(recipientKeys));
        sets.push(`recipient_keys_json = $${params.length}::jsonb`);
      }
      params.push(id, userId);
      const rows = await db.query(
        `UPDATE dead_man_switches
         SET ${sets.join(', ')}
         WHERE id = $${params.length - 1} AND user_id = $${params.length} AND status = 'armed'
         RETURNING *`,
        params,
      );
      return rows.length ? mapDeadManSwitchRow(rows[0]) : null;
    },

    async extend(id, userId, addSeconds) {
      await ensureDeadManSchema();
      const existing = await deadManSwitches.getById(id);
      if (!existing) return null;
      if (existing.userId !== userId) return { forbidden: true };
      if (existing.status !== 'armed') return { notArmed: true, record: existing };

      const rows = await db.query(
        `UPDATE dead_man_switches
         SET expires_at = GREATEST(NOW(), expires_at) + ($1 * INTERVAL '1 second'),
             duration_sec = duration_sec + $1,
             updated_at = NOW()
         WHERE id = $2 AND user_id = $3 AND status = 'armed'
         RETURNING *`,
        [Number(addSeconds), id, userId],
      );
      return rows.length ? mapDeadManSwitchRow(rows[0]) : null;
    },

    async markCheckedIn(id, userId) {
      await ensureDeadManSchema();
      const existing = await deadManSwitches.getById(id);
      if (!existing) return null;
      if (existing.userId !== userId) return { forbidden: true };
      if (existing.status !== 'armed') return { notArmed: true, record: existing };

      const rows = await db.query(
        `UPDATE dead_man_switches
         SET status = 'checked_in', resolved_at = NOW(), updated_at = NOW()
         WHERE id = $1 AND user_id = $2 AND status = 'armed'
         RETURNING *`,
        [id, userId],
      );
      return rows.length ? mapDeadManSwitchRow(rows[0]) : null;
    },

    async markCancelled(id, userId) {
      await ensureDeadManSchema();
      const existing = await deadManSwitches.getById(id);
      if (!existing) return null;
      if (existing.userId !== userId) return { forbidden: true };
      if (existing.status !== 'armed') return { notArmed: true, record: existing };

      const rows = await db.query(
        `UPDATE dead_man_switches
         SET status = 'cancelled', resolved_at = NOW(), updated_at = NOW()
         WHERE id = $1 AND user_id = $2 AND status = 'armed'
         RETURNING *`,
        [id, userId],
      );
      return rows.length ? mapDeadManSwitchRow(rows[0]) : null;
    },

    async claimAndTrigger(id, sosId) {
      await ensureDeadManSchema();
      const rows = await db.query(
        `UPDATE dead_man_switches
         SET status = 'triggered',
             triggered_sos_id = $1,
             resolved_at = NOW(),
             updated_at = NOW()
         WHERE id = $2 AND status = 'armed'
         RETURNING *`,
        [sosId, id],
      );
      return rows.length ? mapDeadManSwitchRow(rows[0]) : null;
    },

    async listExpiredArmed({ now = new Date(), limit = 100 } = {}) {
      await ensureDeadManSchema();
      const rows = await db.query(
        `SELECT * FROM dead_man_switches
         WHERE status = 'armed' AND expires_at <= $1
         ORDER BY expires_at ASC
         LIMIT $2`,
        [toPgTimestamp(now), Number(limit)],
      );
      return rows.map(mapDeadManSwitchRow);
    },
  };

  let evidenceSchemaPromise = null;
  const ensureEvidenceSchema = () => {
    if (!evidenceSchemaPromise) {
      evidenceSchemaPromise = (async () => {
        await db.query(
          `ALTER TABLE user_devices
           ADD COLUMN IF NOT EXISTS signing_public_key_spki TEXT,
           ADD COLUMN IF NOT EXISTS signing_key_fingerprint TEXT`,
        );
        await db.query(
          `CREATE TABLE IF NOT EXISTS sos_evidence_ledger (
             id TEXT PRIMARY KEY,
             sos_id VARCHAR(128) NOT NULL REFERENCES sos_events(sos_id) ON DELETE CASCADE,
             seq INTEGER NOT NULL CHECK (seq >= 0),
             event_type TEXT NOT NULL CHECK (
               event_type IN (
                 'SOS_CREATED',
                 'LOCATION_UPDATED',
                 'AUDIO_ATTACHED',
                 'DURESS_ESCALATED',
                 'DEAD_MAN_TRIGGERED',
                 'SOS_RESOLVED'
               )
             ),
             sender_uid TEXT NOT NULL,
             device_id TEXT NOT NULL,
             captured_at TIMESTAMPTZ NOT NULL,
             payload_hash TEXT NOT NULL,
             prev_hash TEXT NOT NULL,
             entry_hash TEXT NOT NULL,
             signature TEXT NOT NULL,
             signer_type TEXT NOT NULL DEFAULT 'device_keystore' CHECK (
               signer_type IN ('device_keystore', 'server_watchdog')
             ),
             signing_public_key_spki TEXT NULL,
             signing_key_fingerprint TEXT NULL,
             created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
             UNIQUE (sos_id, seq)
           )`,
        );
        await db.query(
          `CREATE INDEX IF NOT EXISTS idx_sos_evidence_ledger_sos_seq
           ON sos_evidence_ledger (sos_id, seq ASC)`,
        );
      })().catch((err) => {
        evidenceSchemaPromise = null;
        throw err;
      });
    }
    return evidenceSchemaPromise;
  };

  // Append-Only SOS Evidence Ledger (KHÔNG cung cấp update hay delete)
  const evidenceLedger = {
    async ensureSchema() {
      return ensureEvidenceSchema();
    },

    async append(entry) {
      await ensureEvidenceSchema();
      const rows = await db.query(
        `INSERT INTO sos_evidence_ledger
           (id, sos_id, seq, event_type, sender_uid, device_id, captured_at,
            payload_hash, prev_hash, entry_hash, signature, signer_type,
            signing_public_key_spki, signing_key_fingerprint)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14)
         RETURNING *`,
        [
          entry.id,
          entry.sosId,
          Number(entry.seq),
          entry.eventType,
          entry.senderUid,
          entry.deviceId,
          toPgTimestamp(entry.capturedAt),
          entry.payloadHash,
          entry.prevHash,
          entry.entryHash,
          entry.signature,
          entry.signerType ?? 'device_keystore',
          entry.signingPublicKeySpki ?? null,
          entry.signingKeyFingerprint ?? null,
        ],
      );
      return mapEvidenceLedgerRow(rows[0]);
    },

    async listBySosId(sosId) {
      await ensureEvidenceSchema();
      const rows = await db.query(
        `SELECT * FROM sos_evidence_ledger
         WHERE sos_id = $1
         ORDER BY seq ASC`,
        [sosId],
      );
      return rows.map(mapEvidenceLedgerRow);
    },

    async getLatestBySosId(sosId) {
      await ensureEvidenceSchema();
      const rows = await db.query(
        `SELECT * FROM sos_evidence_ledger
         WHERE sos_id = $1
         ORDER BY seq DESC
         LIMIT 1`,
        [sosId],
      );
      return rows.length ? mapEvidenceLedgerRow(rows[0]) : null;
    },

    async getSummaryBySosIds(sosIds = []) {
      await ensureEvidenceSchema();
      const cleanIds = Array.from(new Set((sosIds ?? []).filter(Boolean)));
      const out = {};
      for (const id of cleanIds) {
        out[id] = { evidenceCount: 0, evidenceChainStatus: 'unsigned' };
      }
      if (cleanIds.length === 0) return out;
      const rows = await db.query(
        `SELECT sos_id, COUNT(*)::int AS cnt
         FROM sos_evidence_ledger
         WHERE sos_id = ANY($1::varchar[])
         GROUP BY sos_id`,
        [cleanIds],
      );
      for (const r of rows) {
        const cnt = Number(r.cnt ?? 0);
        out[r.sos_id] = {
          evidenceCount: cnt,
          evidenceChainStatus: cnt > 0 ? 'signed' : 'unsigned',
        };
      }
      return out;
    },
  };

  let communityRiskSchemaPromise = null;
  const ensureCommunityRiskSchema = () => {
    if (!communityRiskSchemaPromise) {
      communityRiskSchemaPromise = (async () => {
        await db.query(
          `CREATE TABLE IF NOT EXISTS community_risk_reports (
             id TEXT PRIMARY KEY,
             reporter_uid TEXT NOT NULL REFERENCES users(uid) ON DELETE CASCADE,
             category TEXT NOT NULL CHECK (
               category IN ('flood', 'poor_lighting', 'accident', 'theft_robbery', 'roadblock', 'other')
             ),
             severity TEXT NOT NULL DEFAULT 'MEDIUM' CHECK (
               severity IN ('LOW', 'MEDIUM', 'HIGH', 'CRITICAL')
             ),
             title TEXT NOT NULL,
             description TEXT NOT NULL DEFAULT '',
             lat DOUBLE PRECISION NOT NULL CHECK (lat >= -90 AND lat <= 90),
             lng DOUBLE PRECISION NOT NULL CHECK (lng >= -180 AND lng <= 180),
             radius_meters INTEGER NOT NULL DEFAULT 250 CHECK (radius_meters >= 50 AND radius_meters <= 2000),
             status TEXT NOT NULL DEFAULT 'pending' CHECK (
               status IN ('pending', 'approved', 'rejected', 'revoked', 'expired')
             ),
             reviewed_by TEXT NULL,
             review_note TEXT NULL,
             reviewed_at TIMESTAMPTZ NULL,
             expires_at TIMESTAMPTZ NOT NULL,
             created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
             updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
           )`,
        );
        await db.query(
          `CREATE INDEX IF NOT EXISTS idx_community_risks_status_expires
           ON community_risk_reports (status, expires_at)`,
        );
        await db.query(
          `CREATE INDEX IF NOT EXISTS idx_community_risks_status_lat_lng
           ON community_risk_reports (status, lat, lng)`,
        );
      })().catch((err) => {
        communityRiskSchemaPromise = null;
        throw err;
      });
    }
    return communityRiskSchemaPromise;
  };

  const communityRisks = {
    async ensureSchema() {
      return ensureCommunityRiskSchema();
    },

    async create(input) {
      await ensureCommunityRiskSchema();
      await ensureUserExists(db, input.reporterUid);
      const rows = await db.query(
        `INSERT INTO community_risk_reports
           (id, reporter_uid, category, severity, title, description,
            lat, lng, radius_meters, status, expires_at)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, 'pending', $10)
         RETURNING *`,
        [
          input.id,
          input.reporterUid,
          input.category,
          input.severity ?? 'MEDIUM',
          input.title,
          input.description ?? '',
          Number(input.lat),
          Number(input.lng),
          Number(input.radiusMeters ?? 250),
          toPgTimestamp(input.expiresAt),
        ],
      );
      return mapCommunityRiskRow(rows[0]);
    },

    async getById(id) {
      await ensureCommunityRiskSchema();
      const rows = await db.query(
        'SELECT * FROM community_risk_reports WHERE id = $1 LIMIT 1',
        [id],
      );
      return rows.length ? mapCommunityRiskRow(rows[0]) : null;
    },

    async listApprovedActive({
      minLat = null,
      maxLat = null,
      minLng = null,
      maxLng = null,
      limit = 200,
    } = {}) {
      await ensureCommunityRiskSchema();
      const safeLimit = Math.min(500, Math.max(1, Number(limit) || 200));
      const conds = [`status = 'approved'`, `expires_at > NOW()`];
      const params = [];
      if (minLat !== null && minLat !== undefined) {
        params.push(Number(minLat));
        conds.push(`lat >= $${params.length}`);
      }
      if (maxLat !== null && maxLat !== undefined) {
        params.push(Number(maxLat));
        conds.push(`lat <= $${params.length}`);
      }
      if (minLng !== null && minLng !== undefined) {
        params.push(Number(minLng));
        conds.push(`lng >= $${params.length}`);
      }
      if (maxLng !== null && maxLng !== undefined) {
        params.push(Number(maxLng));
        conds.push(`lng <= $${params.length}`);
      }
      params.push(safeLimit);
      const rows = await db.query(
        `SELECT id, category, severity, title, description,
                lat, lng, radius_meters, expires_at, created_at
         FROM community_risk_reports
         WHERE ${conds.join(' AND ')}
         ORDER BY created_at DESC
         LIMIT $${params.length}`,
        params,
      );
      return rows.map(mapPublicCommunityRiskRow);
    },

    async listByReporter(uid, { limit = 100 } = {}) {
      await ensureCommunityRiskSchema();
      const safeLimit = Math.min(200, Math.max(1, Number(limit) || 100));
      const rows = await db.query(
        `SELECT * FROM community_risk_reports
         WHERE reporter_uid = $1
         ORDER BY created_at DESC
         LIMIT $2`,
        [uid, safeLimit],
      );
      return rows.map(mapCommunityRiskRow);
    },

    async listForAdmin({ status = null, category = null, limit = 200 } = {}) {
      await ensureCommunityRiskSchema();
      const safeLimit = Math.min(500, Math.max(1, Number(limit) || 200));
      const conds = [];
      const params = [];
      if (status && status !== 'all') {
        params.push(status);
        conds.push(`status = $${params.length}`);
      }
      if (category && category !== 'all') {
        params.push(category);
        conds.push(`category = $${params.length}`);
      }
      const whereClause = conds.length ? `WHERE ${conds.join(' AND ')}` : '';
      params.push(safeLimit);
      const rows = await db.query(
        `SELECT * FROM community_risk_reports
         ${whereClause}
         ORDER BY (CASE WHEN status = 'pending' THEN 0 ELSE 1 END) ASC, created_at DESC
         LIMIT $${params.length}`,
        params,
      );
      return rows.map(mapCommunityRiskRow);
    },

    async reviewReport({ id, status, reviewedBy, reviewNote = null }) {
      await ensureCommunityRiskSchema();
      const rows = await db.query(
        `UPDATE community_risk_reports
         SET status = $1,
             reviewed_by = $2,
             review_note = $3,
             reviewed_at = NOW(),
             updated_at = NOW()
         WHERE id = $4
         RETURNING *`,
        [status, reviewedBy, reviewNote ?? null, id],
      );
      return rows.length ? mapCommunityRiskRow(rows[0]) : null;
    },
  };

  const buzzes = {
    async create(buzz) {
      await ensureBumpSchema();
      const rows = await db.query(
        `INSERT INTO buzzes (buzz_id, sender_uid, sender_name, recipient_uid, message)
         VALUES ($1, $2, $3, $4, $5) RETURNING *`,
        [buzz.buzzId, buzz.senderUid, buzz.senderName ?? null, buzz.recipientUid, buzz.message ?? null],
      );
      const r = rows[0];
      return {
        buzzId: r.buzz_id, senderUid: r.sender_uid, senderName: r.sender_name ?? null,
        recipientUid: r.recipient_uid, message: r.message ?? null, createdAt: toIso(r.created_at),
      };
    },
    async listForRecipient(recipientUid, limit = 20) {
      await ensureBumpSchema();
      const rows = await db.query(
        'SELECT * FROM buzzes WHERE recipient_uid = $1 ORDER BY created_at DESC LIMIT $2',
        [recipientUid, Math.max(1, Math.min(100, Number(limit) || 20))],
      );
      return rows.map((r) => ({
        buzzId: r.buzz_id, senderUid: r.sender_uid, senderName: r.sender_name ?? null,
        recipientUid: r.recipient_uid, message: r.message ?? null, createdAt: toIso(r.created_at),
      }));
    },
  };

  return {
    users,
    buzzes,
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
    devices,
    securityEvents,
    remoteCommands,
    deadManSwitches,
    evidenceLedger,
    communityRisks,
  };
}
