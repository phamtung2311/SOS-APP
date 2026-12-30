import crypto from 'node:crypto';
import { createMemoryFamiliesRepo } from './familyMemory.js';
import {
  AGE_GROUPS,
  BIRTH_DATE_STATUSES,
  evaluateSelfBirthDateUpdate,
  normalizeBirthDateStatus,
  normalizeStoredBirthDate,
  parseAndValidateBirthDate,
} from '../services/familyGuardianPolicy.js';
import { isGhostUntilActive } from './familyShared.js';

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

/**
 * Repository in-memory cho test — cùng interface/ngữ nghĩa Schema Gia đình V2
 * với bản PostgreSQL: không circle/pairing/invitation/buzz/community,
 * quan hệ = cùng gia đình, chat = nhóm gia đình, ghost chỉ phụ huynh.
 */
export function createMemoryRepositories({ nowProvider = () => new Date() } = {}) {
  const usersMap = new Map();
  const keyBackupsMap = new Map();
  const fcmTokensMap = new Map();
  const locationsMap = new Map();
  const geofenceEventsList = [];
  const safeZonesMap = new Map();
  const sosEventsMap = new Map();
  const journeysMap = new Map();
  const messagesMap = new Map(); // chatId -> Map<msgId, msg>
  const chatTypingMap = new Map(); // chatId -> typing payload
  const callsMap = new Map();
  const devicesMap = new Map();
  const securityEventsList = [];
  const remoteCommandsMap = new Map();
  const deadManSwitchesMap = new Map();
  const evidenceLedgerMap = new Map();
  const sosRespondersMap = new Map();
  const avatarsMap = new Map();
  const trustContactsMap = new Map();
  const trustGrantsMap = new Map();
  const locationAccessLogsList = [];

  const ensureUser = (uid, email = null, displayName = null) => {
    if (!usersMap.has(uid)) {
      const now = new Date().toISOString();
      usersMap.set(uid, {
        uid,
        email: email ? email.trim().toLowerCase() : '',
        displayName: displayName || 'Người dùng',
        photoUrl: null,
        publicKey: null,
        fingerprint: null,
        publicKeyFingerprint: null,
        keystoreProtected: true,
        role: 'user',
        accountStatus: 'active',
        birthDate: null,
        birthDateStatus: BIRTH_DATE_STATUSES.UNSET,
        birthDateConfirmedByUid: null,
        birthDateConfirmedAt: null,
        birthDateUpdatedAt: null,
        birthDateChangeCount: 0,
        createdAt: now,
        updatedAt: now,
      });
    } else if (displayName && usersMap.get(uid).displayName === 'Người dùng') {
      usersMap.get(uid).displayName = displayName;
    }
  };

  const families = createMemoryFamiliesRepo({
    usersMap, locationsMap, safeZonesMap, ensureUser, nowProvider,
  });

  const familyRequiredError = () => {
    const err = new Error('User must belong to a family first');
    err.code = 'FAMILY_REQUIRED';
    err.status = 409;
    return err;
  };

  const users = {
    async ping() { return true; },
    async getByUid(uid) {
      const u = usersMap.get(uid);
      if (!u) return null;
      const ghost = await families.getGhost(uid);
      return { ...u, ...ghost, members: await families.listCoMemberUids(uid) };
    },
    async getByEmail(email) {
      const norm = email.trim().toLowerCase();
      for (const u of usersMap.values()) {
        if ((u.email ?? '').toLowerCase() === norm) {
          const {
            birthDate: _dob,
            birthDateStatus: _dobStatus,
            birthDateConfirmedByUid: _dobConfBy,
            birthDateConfirmedAt: _dobConfAt,
            birthDateUpdatedAt: _dobUpdAt,
            birthDateChangeCount: _dobCnt,
            ...publicUser
          } = u;
          return publicUser;
        }
      }
      return null;
    },
    async upsertProfile(uid, payload) {
      const now = new Date().toISOString();
      const prev = usersMap.get(uid);
      usersMap.set(uid, {
        uid,
        email: payload.email ? payload.email.trim().toLowerCase() : (prev?.email ?? ''),
        displayName: payload.displayName ?? prev?.displayName ?? 'Người dùng',
        photoUrl:
          typeof prev?.photoUrl === 'string' && prev.photoUrl.startsWith('/api/avatars/')
            ? prev.photoUrl
            : (payload.photoUrl ?? prev?.photoUrl ?? null),
        publicKey: payload.publicKey ?? prev?.publicKey ?? null,
        fingerprint: payload.fingerprint ?? payload.publicKeyFingerprint ?? prev?.fingerprint ?? null,
        publicKeyFingerprint:
          payload.publicKeyFingerprint ?? payload.fingerprint ?? prev?.publicKeyFingerprint ?? null,
        keystoreProtected: payload.keystoreProtected !== undefined
          ? Boolean(payload.keystoreProtected) : (prev?.keystoreProtected ?? true),
        role: prev?.role ?? 'user',
        accountStatus: prev?.accountStatus ?? 'active',
        birthDate: prev?.birthDate ?? null,
        birthDateStatus: prev?.birthDateStatus ?? BIRTH_DATE_STATUSES.UNSET,
        birthDateConfirmedByUid: prev?.birthDateConfirmedByUid ?? null,
        birthDateConfirmedAt: prev?.birthDateConfirmedAt ?? null,
        birthDateUpdatedAt: prev?.birthDateUpdatedAt ?? null,
        birthDateChangeCount: prev?.birthDateChangeCount ?? 0,
        createdAt: prev?.createdAt ?? now,
        updatedAt: now,
      });
      return users.getByUid(uid);
    },
    async getOwnBirthDateProfile(uid) {
      const u = usersMap.get(uid);
      const birthDate = normalizeStoredBirthDate(u?.birthDate);
      const parsed = birthDate
        ? parseAndValidateBirthDate(birthDate, { now: nowProvider() })
        : { valid: false };
      const birthDateStatus = normalizeBirthDateStatus(
        u?.birthDateStatus,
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
      ensureUser(actorUid);
      const current = usersMap.get(targetUid) ?? null;
      const hasActiveGuardianLock =
        actorUid === targetUid
          ? await families.hasActiveGuardianLockForUser(targetUid)
          : false;
      const now = nowProvider();
      const decision = evaluateSelfBirthDateUpdate({
        actorUid,
        targetUid,
        currentBirthDate: current?.birthDate ?? null,
        currentBirthDateStatus: current?.birthDateStatus ?? BIRTH_DATE_STATUSES.UNSET,
        birthDateUpdatedAt: current?.birthDateUpdatedAt ?? null,
        birthDateChangeCount: current?.birthDateChangeCount ?? 0,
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
        ensureUser(targetUid);
        const prev = usersMap.get(targetUid);
        const nowIso = (now instanceof Date ? now : new Date(now)).toISOString();
        usersMap.set(targetUid, {
          ...prev,
          birthDate: decision.birthDate,
          birthDateStatus: decision.birthDateStatus,
          birthDateConfirmedByUid: null,
          birthDateConfirmedAt: null,
          birthDateUpdatedAt: nowIso,
          birthDateChangeCount: decision.nextChangeCount,
          updatedAt: nowIso,
        });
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
    async countAll() { return usersMap.size; },
    async listAll({ limit = 200 } = {}) {
      const safeLimit = Math.min(500, Math.max(1, Number(limit) || 200));
      return [...usersMap.values()]
        .sort((a, b) => b.updatedAt.localeCompare(a.updatedAt))
        .slice(0, safeLimit)
        .map((u) => ({
          uid: u.uid, email: u.email ?? '', displayName: u.displayName ?? 'Người dùng',
          role: u.role ?? 'user', accountStatus: u.accountStatus ?? 'active',
          publicKeyFingerprint: u.publicKeyFingerprint ?? null,
          createdAt: u.createdAt, updatedAt: u.updatedAt,
        }));
    },
    async setAccountStatus(uid, accountStatus) {
      ensureUser(uid);
      usersMap.set(uid, { ...usersMap.get(uid), accountStatus, updatedAt: new Date().toISOString() });
      return users.getByUid(uid);
    },
    async setRole(uid, role) {
      ensureUser(uid);
      usersMap.set(uid, { ...usersMap.get(uid), role, updatedAt: new Date().toISOString() });
      return users.getByUid(uid);
    },
    async setGhostMode(uid, ghostUntil) {
      const status = await families.setGhost(uid, ghostUntil);
      return status ?? { uid, isGhost: false, ghostUntil: null, forbidden: true };
    },
    async getGhostStatus(uid) { return families.getGhost(uid); },
    async saveAvatar(uid, { contentType, data, sha256 }) {
      ensureUser(uid);
      const now = new Date().toISOString();
      avatarsMap.set(uid, { contentType, data: Buffer.from(data), sha256, updatedAt: now });
      const photoUrl = `/api/avatars/${encodeURIComponent(uid)}?v=${String(sha256).slice(0, 12)}`;
      usersMap.set(uid, { ...usersMap.get(uid), photoUrl, updatedAt: now });
      return { uid, photoUrl, contentType, byteSize: data.length, sha256, updatedAt: now };
    },
    async getAvatar(uid) {
      const a = avatarsMap.get(uid);
      if (!a) return null;
      return {
        uid, contentType: a.contentType, data: Buffer.from(a.data), sha256: a.sha256,
        byteSize: a.data.length, updatedAt: a.updatedAt,
      };
    },
    async deleteAvatar(uid) {
      const existed = avatarsMap.delete(uid);
      const prev = usersMap.get(uid);
      if (prev && typeof prev.photoUrl === 'string'
        && prev.photoUrl.startsWith(`/api/avatars/${encodeURIComponent(uid)}`)) {
        usersMap.set(uid, { ...prev, photoUrl: null, updatedAt: new Date().toISOString() });
      }
      return { uid, deleted: existed, photoUrl: usersMap.get(uid)?.photoUrl ?? null };
    },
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
    async saveFcmToken(uid, fcmToken, deviceId = 'legacy') {
      ensureUser(uid);
      for (const [token, row] of fcmTokensMap) {
        if (row.uid === uid && row.deviceId === deviceId) fcmTokensMap.delete(token);
      }
      fcmTokensMap.set(fcmToken, { uid, deviceId, fcmToken, updatedAt: new Date().toISOString() });
    },
    async revokeFcmToken(uid, deviceId, token) {
      const row = fcmTokensMap.get(token);
      if (row?.uid === uid && row.deviceId === deviceId) fcmTokensMap.delete(token);
    },
    async removeInvalidFcmTokens(tokens) {
      for (const token of tokens) fcmTokensMap.delete(token);
    },
    async getFcmToken(uid) {
      return [...fcmTokensMap.values()].reverse().find(row => row.uid === uid) ?? null;
    },
    async getFcmTokensByUids(uids) {
      const uniqueUids = Array.isArray(uids)
        ? [...new Set(uids.map((u) => String(u ?? '').trim()).filter(Boolean))]
        : [];
      return [...fcmTokensMap.values()].filter(row => uniqueUids.includes(row.uid))
        .map(({ uid, fcmToken }) => ({ uid, fcmToken }));
    },
  };

  const keyBackups = {
    async getByUid(uid) {
      return keyBackupsMap.get(uid) ? { ...keyBackupsMap.get(uid) } : null;
    },
    async upsert(uid, data, { overwriteExisting = false } = {}) {
      ensureUser(uid);
      if (keyBackupsMap.has(uid) && !overwriteExisting) return { conflict: true };
      const now = new Date().toISOString();
      const prev = keyBackupsMap.get(uid);
      const record = {
        version: data.version, alg: data.alg, iterations: Number(data.iterations),
        salt: data.salt, nonce: data.nonce, ciphertext: data.ciphertext, mac: data.mac,
        publicKey: data.publicKey ?? '', publicKeyFingerprint: data.publicKeyFingerprint ?? '',
        createdAt: prev?.createdAt ?? now, updatedAt: now,
      };
      keyBackupsMap.set(uid, record);
      return { conflict: false, backup: { ...record } };
    },
    async delete(uid) { keyBackupsMap.delete(uid); },
  };

  async function locationView(rec, viewerUid) {
    const ghost = await families.getGhost(rec.uid);
    if (!viewerUid || viewerUid === rec.uid) return { ...rec, ...ghost };
    if (ghost.isGhost) {
      return { ...rec, isSharing: false, ...ghost, encryptedPos: null, recipientKeys: null };
    }
    const allowed = await families.canViewerSeeRoutineLocation(viewerUid, rec.uid, {
      isSharing: rec.isSharing,
    });
    if (!allowed) {
      return {
        ...rec, isSharing: false, isGhost: false, ghostUntil: null,
        encryptedPos: null, recipientKeys: null,
      };
    }
    return { ...rec, isSharing: true, isGhost: false, ghostUntil: null };
  }

  const locations = {
    async upsert(uid, data) {
      ensureUser(uid, data.senderEmail ?? data.email ?? null);
      const prev = locationsMap.get(uid) ?? {};
      const keepPos = Boolean(data.keepPosForGuardian && data.encryptedPos);
      const heartbeat = data.updatedAt
        ? new Date(data.updatedAt).toISOString() : new Date().toISOString();
      const gpsEnabled = data.gpsEnabled !== undefined ? Boolean(data.gpsEnabled) : true;
      const record = {
        ...prev,
        uid,
        familyId: data.familyId ?? prev.familyId
          ?? await families.resolveFamilyId(uid, null),
        isSharing: Boolean(data.isSharing),
        encryptedPos: (data.isSharing || keepPos) ? (data.encryptedPos ?? null) : null,
        isMocked: Boolean(data.isMocked),
        battery: data.battery ?? null,
        senderEmail: data.senderEmail ?? data.email ?? usersMap.get(uid)?.email ?? null,
        email: data.senderEmail ?? data.email ?? usersMap.get(uid)?.email ?? null,
        sessionKeyId: data.sessionKeyId ?? null,
        recipientKeys: (data.isSharing || keepPos) ? (data.recipientKeys ?? null) : null,
        gpsEnabled,
        networkStatus: data.networkStatus ?? 'online',
        signalStatus: prev.signalLostSince ? 'lost' : (data.signalStatus ?? (gpsEnabled ? 'ok' : 'gps_off')),
        signalTimeoutMinutes: prev.signalTimeoutMinutes ?? 30,
        signalLostSince: prev.signalLostSince ?? null,
        lastHeartbeatAt: heartbeat,
        updatedAt: heartbeat,
      };
      locationsMap.set(uid, record);
      return locationView(record, uid);
    },
    async getByUid(uid, viewerUid = null) {
      const rec = locationsMap.get(uid);
      if (!rec) return null;
      if (viewerUid && viewerUid !== uid
        && !(await families.isCoMember(uid, viewerUid))) return null;
      return locationView(rec, viewerUid);
    },
    async listAccessible(requesterUid) {
      const uids = new Set([requesterUid, ...(await families.listCoMemberUids(requesterUid))]);
      const out = [];
      for (const rec of locationsMap.values()) {
        if (uids.has(rec.uid)) out.push(await locationView(rec, requesterUid));
      }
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
      ensureUser(evt.senderUid, evt.senderEmail ?? null, evt.senderName ?? null);
      const familyId = evt.familyId ?? await families.resolveFamilyId(evt.senderUid, null);
      if (!familyId) throw familyRequiredError();
      const record = {
        eventId: evt.eventId,
        familyId,
        uid: evt.senderUid,
        senderUid: evt.senderUid,
        subjectUid: evt.senderUid,
        senderName: usersMap.get(evt.senderUid)?.displayName ?? evt.senderName ?? 'Người thân',
        senderEmail: evt.senderEmail ?? usersMap.get(evt.senderUid)?.email ?? null,
        fenceName: evt.fenceName,
        action: ACTION_NORMALIZE.get(String(evt.action)) ?? String(evt.action),
        encryptedEvent: evt.encryptedEvent,
        sessionKeyId: evt.sessionKeyId ?? null,
        recipientKeys: evt.recipientKeys ?? null,
        guardianUid: evt.guardianUid ?? null,
        zoneId: evt.zoneId ?? null,
        createdAt: new Date().toISOString(),
      };
      geofenceEventsList.unshift(record);
      return { ...record };
    },
    async listAccessible(requesterUid, limit = 20) {
      const out = [];
      for (const g of geofenceEventsList) {
        if (g.senderUid === requesterUid) { out.push({ ...g }); continue; }
        if (!(await families.isCoMember(g.senderUid, requesterUid))) continue;
        if (g.guardianUid && g.guardianUid !== requesterUid) continue;
        out.push({ ...g });
      }
      return out.slice(0, limit);
    },
  };

  const safeZones = {
    async listForGuardian(uid) {
      const out = [];
      for (const z of safeZonesMap.values()) {
        if (z.guardianUid === uid && await families.isCoMember(uid, z.targetUid)) {
          out.push({ ...z });
        }
      }
      return out;
    },
    async listForTarget(uid) {
      const out = [];
      for (const z of safeZonesMap.values()) {
        if (z.targetUid === uid && z.isActive && await families.isCoMember(uid, z.guardianUid)) {
          out.push({ ...z });
        }
      }
      return out;
    },
    async getById(zoneId) {
      return safeZonesMap.get(zoneId) ? { ...safeZonesMap.get(zoneId) } : null;
    },
    async upsert(zone) {
      const familyId = zone.familyId
        ?? await families.resolveSharedFamilyId(zone.guardianUid, zone.targetUid);
      if (!familyId) throw familyRequiredError();
      const now = new Date().toISOString();
      const prev = safeZonesMap.get(zone.zoneId);
      const record = {
        ...zone,
        familyId,
        zoneType: zone.zoneType ?? 'custom',
        recipientKeys: zone.recipientKeys ?? {},
        cooldownMinutes: Number(zone.cooldownMinutes ?? 5),
        maxOutsideMinutes: Math.max(0, Number(zone.maxOutsideMinutes ?? 0)),
        notifyScope: zone.notifyScope ?? 'both',
        isActive: zone.isActive ?? true,
        createdAt: prev?.createdAt ?? zone.createdAt ?? now,
        updatedAt: now,
      };
      safeZonesMap.set(record.zoneId, record);
      return { ...record };
    },
    async update(zoneId, guardianUid, patch = {}) {
      const zone = safeZonesMap.get(zoneId);
      if (!zone || zone.guardianUid !== guardianUid) return null;
      const updated = {
        ...zone,
        zoneName: patch.zoneName ?? zone.zoneName,
        zoneType: patch.zoneType ?? zone.zoneType ?? 'custom',
        encryptedZone: patch.encryptedZone ?? zone.encryptedZone,
        radiusKm: patch.radiusKm ?? zone.radiusKm,
        cooldownMinutes: patch.cooldownMinutes ?? zone.cooldownMinutes ?? 5,
        maxOutsideMinutes: patch.maxOutsideMinutes !== undefined
          ? Math.max(0, Number(patch.maxOutsideMinutes)) : (zone.maxOutsideMinutes ?? 0),
        isActive: patch.isActive ?? zone.isActive,
        updatedAt: new Date().toISOString(),
      };
      safeZonesMap.set(zoneId, updated);
      return { ...updated };
    },
    async delete(zoneId, guardianUid) {
      const zone = safeZonesMap.get(zoneId);
      if (!zone || zone.guardianUid !== guardianUid) return null;
      safeZonesMap.delete(zoneId);
      return { ...zone };
    },
  };

  const sosEvents = {
    async create(evt) {
      ensureUser(evt.senderUid, evt.senderEmail ?? null, evt.senderName ?? null);
      const familyId = evt.familyId ?? await families.resolveFamilyId(evt.senderUid, null);
      if (!familyId) throw familyRequiredError();
      if ([...sosEventsMap.values()].some(
        (s) => s.senderUid === evt.senderUid && evt.nonce && s.nonce === evt.nonce,
      )) {
        const err = new Error('Duplicate SOS nonce');
        err.code = '23505';
        throw err;
      }
      const now = new Date().toISOString();
      const record = {
        sosId: evt.sosId,
        familyId,
        senderUid: evt.senderUid,
        senderName: usersMap.get(evt.senderUid)?.displayName ?? evt.senderName ?? 'Thành viên',
        senderEmail: evt.senderEmail ?? usersMap.get(evt.senderUid)?.email ?? null,
        status: evt.status ?? 'active',
        triggerSource: evt.triggerSource ?? 'manual',
        encryptedEvent: evt.encryptedEvent,
        encryptedLocation: evt.encryptedLocation,
        encryptedAudio: evt.encryptedAudio ?? null,
        audioDurationSec: evt.audioDurationSec ?? null,
        audioMimeType: evt.audioMimeType ?? null,
        nonce: evt.nonce ?? null,
        sessionKeyId: evt.sessionKeyId ?? null,
        recipientKeys: evt.recipientKeys ?? null,
        createdAt: now,
        updatedAt: now,
        resolvedAt: null,
      };
      sosEventsMap.set(record.sosId, record);
      return { ...record };
    },
    async getById(sosId) {
      return sosEventsMap.get(sosId) ? { ...sosEventsMap.get(sosId) } : null;
    },
    async updateAudio(sosId, { encryptedAudio, audioDurationSec, audioMimeType }) {
      const record = sosEventsMap.get(sosId);
      if (!record) return null;
      record.encryptedAudio = encryptedAudio ?? null;
      record.audioDurationSec = audioDurationSec ?? null;
      record.audioMimeType = audioMimeType ?? null;
      record.updatedAt = new Date().toISOString();
      return { ...record };
    },
    async updateStatus(sosId, status, { triggerSource = null } = {}) {
      const record = sosEventsMap.get(sosId);
      if (!record) return null;
      const now = new Date().toISOString();
      record.status = status;
      if (triggerSource) record.triggerSource = triggerSource;
      record.updatedAt = now;
      if (status === 'resolved' || status === 'cancelled') record.resolvedAt = now;
      return { ...record };
    },
    async listAccessible(requesterUid) {
      const out = [];
      for (const s of sosEventsMap.values()) {
        const member = await families.getMember(s.familyId, requesterUid);
        if (member) out.push({ ...s });
      }
      return out.sort((a, b) => b.createdAt.localeCompare(a.createdAt));
    },
    async listAllMetadata({ status = null, limit = 50 } = {}) {
      const safeLimit = Math.min(200, Math.max(1, Number(limit) || 50));
      return [...sosEventsMap.values()]
        .filter((s) => (!status ? true : s.status === status))
        .sort((a, b) => b.createdAt.localeCompare(a.createdAt))
        .slice(0, safeLimit)
        .map((s) => {
          const evidenceCount = (evidenceLedgerMap.get(s.sosId) ?? []).length;
          return {
            sosId: s.sosId, familyId: s.familyId, senderUid: s.senderUid,
            senderName: s.senderName, status: s.status,
            triggerSource: s.triggerSource ?? 'manual',
            hasAudio: Boolean(s.encryptedAudio),
            audioDurationSec: s.audioDurationSec ?? null,
            evidenceCount,
            evidenceChainStatus: evidenceCount > 0 ? 'signed' : 'unsigned',
            createdAt: s.createdAt, updatedAt: s.updatedAt,
            resolvedAt: s.resolvedAt ?? null,
          };
        });
    },
    async ackResponder(sosId, { responderUid, responderName = null, familyId = null }) {
      if (!sosRespondersMap.has(sosId)) sosRespondersMap.set(sosId, new Map());
      const byUid = sosRespondersMap.get(sosId);
      const now = new Date().toISOString();
      const prev = byUid.get(responderUid);
      const record = {
        sosId,
        familyId: familyId ?? sosEventsMap.get(sosId)?.familyId ?? null,
        responderUid,
        responderName: responderName ?? prev?.responderName ?? null,
        status: 'on_my_way',
        createdAt: prev?.createdAt ?? now,
        updatedAt: now,
      };
      byUid.set(responderUid, record);
      return { ...record };
    },
    async listResponders(sosId) {
      return [...(sosRespondersMap.get(sosId)?.values() ?? [])]
        .sort((a, b) => a.createdAt.localeCompare(b.createdAt))
        .map((r) => ({ ...r }));
    },
    async countActive() {
      return [...sosEventsMap.values()].filter((s) => s.status === 'active').length;
    },
  };


  const shareCodeConflictError = () => {
    const err = new Error('Share code is already in use by an active journey');
    err.code = 'SHARE_CODE_IN_USE';
    return err;
  };
  const hasEffectiveShareCode = (j) => Boolean(
    j.shareCodeHash && j.status === 'active' && j.expiresAt &&
      Date.now() < new Date(j.expiresAt).getTime(),
  );
  const assertShareCodeUnique = (candidate, exceptJourneyId = null) => {
    if (!hasEffectiveShareCode(candidate)) return;
    for (const other of journeysMap.values()) {
      if (other.journeyId !== exceptJourneyId &&
          other.shareCodeHash === candidate.shareCodeHash &&
          hasEffectiveShareCode(other)) {
        throw shareCodeConflictError();
      }
    }
  };

  const journeys = {
    async ensureSchema() { return true; },
    async create(j) {
      ensureUser(j.userId);
      const familyId = j.familyId ?? await families.resolveFamilyId(j.userId, null);
      if (!familyId) throw familyRequiredError();
      const now = new Date().toISOString();
      const record = {
        id: j.journeyId,
        journeyId: j.journeyId,
        familyId,
        userId: j.userId,
        destinationName: j.encryptedDestination ? null : (j.destinationName ?? null),
        encryptedDestination: j.encryptedDestination ?? null,
        startTime: j.startTime ?? now,
        status: j.status ?? 'active',
        adaptiveIntervalSeconds: j.adaptiveIntervalSeconds ?? null,
        estimatedArrival: j.estimatedArrival ?? null,
        latestSpeed: null,
        waypointCount: j.waypointCount ?? 0,
        encryptedWaypoints: j.encryptedWaypoints ?? null,
        nonce: j.nonce ?? null,
        mac: j.mac ?? null,
        encryptedLatestLocation: j.encryptedLatestLocation ?? null,
        recipientKeys: j.recipientKeys ? structuredClone(j.recipientKeys) : null,
        shareCodeHash: j.shareCodeHash ?? null,
        expiresAt: j.expiresAt ? new Date(j.expiresAt).toISOString() : null,
        cancelReason: null,
        createdAt: now,
        updatedAt: now,
        completedAt: null,
        cancelledAt: null,
      };
      // Kiểm tra + ghi đồng bộ (không await ở giữa): tạo đồng thời cùng mã
      // hiệu lực chỉ một bản thắng, bản còn lại nhận SHARE_CODE_IN_USE.
      assertShareCodeUnique(record);
      journeysMap.set(record.journeyId, record);
      return structuredClone(record);
    },
    async getById(journeyId) {
      return journeysMap.get(journeyId) ? structuredClone(journeysMap.get(journeyId)) : null;
    },
    async getByShareCodeHash(codeHash, callerUid = null) {
      // Ưu tiên bản ghi hiệu lực (active + còn hạn), sau đó mới nhất: mã tái
      // sử dụng sau hết hạn không bị bản cũ hết hạn che mất.
      const effectiveRank = (j) => (j.status === 'active' && j.expiresAt &&
        Date.now() < new Date(j.expiresAt).getTime() ? 0 : 1);
      const matches = [...journeysMap.values()]
        .filter((j) => j.shareCodeHash === codeHash)
        .sort((a, b) => effectiveRank(a) - effectiveRank(b) ||
          b.createdAt.localeCompare(a.createdAt));
      if (!matches.length) return null;
      // Fail-closed: có mã mà thiếu expiresAt (bản ghi cũ) = đã hết hạn.
      const isExpiredOf = (j) => Boolean(
        j.shareCodeHash &&
          (!j.expiresAt || Date.now() >= new Date(j.expiresAt).getTime()),
      );
      if (callerUid) {
        const authorized = [];
        for (const j of matches) {
          if (await families.isCoMember(j.userId, callerUid)) authorized.push(j);
        }
        if (authorized.length) {
          const chosen = authorized.find((j) => effectiveRank(j) === 0) ?? authorized[0];
          return { journey: structuredClone(chosen), isExpired: isExpiredOf(chosen), authorized: true };
        }
        return { journey: structuredClone(matches[0]), isExpired: isExpiredOf(matches[0]), authorized: false };
      }
      return { journey: structuredClone(matches[0]), isExpired: isExpiredOf(matches[0]) };
    },
    async getPublicGuestViewByCodeHash(codeHash) {
      // Ưu tiên bản ghi hiệu lực (active + còn hạn), sau đó mới nhất: mã tái
      // sử dụng sau hết hạn không bị bản cũ hết hạn che mất.
      const effectiveRank = (j) => (j.status === 'active' && j.expiresAt &&
        Date.now() < new Date(j.expiresAt).getTime() ? 0 : 1);
      const matches = [...journeysMap.values()]
        .filter((j) => j.shareCodeHash === codeHash)
        .sort((a, b) => effectiveRank(a) - effectiveRank(b) ||
          b.createdAt.localeCompare(a.createdAt));
      if (!matches.length) return null;
      const latest = matches[0];
      return {
        journey: structuredClone(latest),
        ownerDisplayName: usersMap.get(latest.userId)?.displayName ?? null,
        batteryLevel: locationsMap.get(latest.userId)?.battery ?? null,
        hasActiveSos: [...sosEventsMap.values()].some(
          (s) => s.senderUid === latest.userId && s.status === 'active',
        ),
        isExpired: Boolean(!latest.expiresAt || Date.now() >= new Date(latest.expiresAt).getTime()),
      };
    },
    async listActiveSharedByUserId(userId) {
      return [...journeysMap.values()]
        .filter((j) => j.userId === userId && j.status === 'active' && j.shareCodeHash
          && j.expiresAt && Date.now() < new Date(j.expiresAt).getTime())
        .map((j) => structuredClone(j));
    },
    async update(journeyId, patch, guard = undefined) {
      const record = journeysMap.get(journeyId);
      if (!record) return null;
      // Chống PATCH đồng thời: trạng thái mã/hạn phải khớp lúc đọc, nếu một
      // request khác đã thu hồi/đổi mã thì từ chối thay vì ghi đè hồi sinh mã.
      if (guard) {
        const sameHash = (record.shareCodeHash ?? null) === (guard.expectedShareCodeHash ?? null);
        const recordExpiry = record.expiresAt ? new Date(record.expiresAt).getTime() : null;
        const guardExpiry = guard.expectedExpiresAt
          ? new Date(guard.expectedExpiresAt).getTime()
          : null;
        if (!sameHash || recordExpiry !== guardExpiry) return null;
      }
      const candidate = { ...record };
      for (const [k, v] of Object.entries(patch ?? {})) {
        if (v !== undefined) {
          if (k === 'expiresAt') candidate.expiresAt = v ? new Date(v).toISOString() : null;
          else if (k === 'recipientKeys') candidate.recipientKeys = v ? structuredClone(v) : null;
          else candidate[k] = v;
        }
      }
      assertShareCodeUnique(candidate, journeyId);
      Object.assign(record, candidate);
      record.updatedAt = new Date().toISOString();
      if (patch.status === 'completed') record.completedAt = record.updatedAt;
      if (patch.status === 'cancelled') record.cancelledAt = record.updatedAt;
      return structuredClone(record);
    },
    async listAccessible(requesterUid) {
      const out = [];
      for (const j of journeysMap.values()) {
        if (await families.getMember(j.familyId, requesterUid)) out.push({ ...j });
      }
      return out;
    },
  };

  async function familyChatApi(familyId) {
    const family = await families.getFamily(familyId);
    if (!family) return null;
    const chatId = family.chatId;
    return {
      chatId,
      familyId,
      chatName: family.name,
      members: family.members.map((m) => m.uid),
      typing: chatTypingMap.get(chatId) ?? null,
      lastRead: null,
      updatedAt: family.updatedAt,
    };
  }

  const directChatsMap = new Map();
  const chats = {
    async getById(chatId) {
      if (!chatId) return null;
      const id = String(chatId);
      if (id.startsWith('dm_')) {
        const direct = directChatsMap.get(id);
        if (!direct) return null;
        return {
          ...direct,
          typing: chatTypingMap.get(id) ?? null,
        };
      }
      if (!id.startsWith('chat_')) return null;
      return familyChatApi(id.slice(5));
    },
    async getByFamilyId(familyId) { return familyChatApi(familyId); },
    async getOrCreateDirectChat(familyId, uidA, uidB) {
      const pair = [String(uidA).trim(), String(uidB).trim()].sort();
      const [a, b] = pair;
      if (!a || !b || a === b) return null;
      const chatId = `dm_${familyId}_${a}_${b}`;
      if (!directChatsMap.has(chatId)) {
        directChatsMap.set(chatId, {
          chatId,
          familyId,
          chatType: 'direct',
          chatName: 'Trò chuyện riêng',
          members: [a, b],
          typing: null,
          lastRead: null,
          lastMessageAt: null,
          updatedAt: new Date().toISOString(),
        });
      }
      return chats.getById(chatId);
    },
    async isMember(chatId, uid) {
      const chat = await chats.getById(chatId);
      return Boolean(chat && chat.members.includes(uid));
    },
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
        chat = await familyChatApi(famId);
        if (!chat) return null;
      }
      if (hasTyping) {
        chatTypingMap.set(chat.chatId, typing ?? null);
        chat = await chats.getById(chat.chatId);
      }
      return chat;
    },
    async listMessages(chatId) {
      const map = messagesMap.get(chatId);
      if (!map) return [];
      return [...map.values()]
        .sort((a, b) => a.createdAt.localeCompare(b.createdAt))
        .map((m) => structuredClone(m));
    },
    async getMessage(chatId, msgId) {
      const m = messagesMap.get(chatId)?.get(msgId);
      return m ? structuredClone(m) : null;
    },
    async createMessage(chatId, msg) {
      const chat = await chats.getById(chatId);
      if (!chat) return null;
      if (!messagesMap.has(chatId)) messagesMap.set(chatId, new Map());
      const sender = msg.senderUid ? (usersMap.get(msg.senderUid) ?? {}) : {};
      const record = {
        id: msg.id,
        chatId,
        familyId: chat.familyId,
        senderUid: msg.senderUid ?? null,
        senderId: msg.senderUid ?? null,
        senderName:
          sender.displayName ??
          msg.senderName ??
          (msg.type === 'system_alert' || msg.type === 'task_notice'
            ? 'Hệ thống cảnh báo'
            : 'Thành viên'),
        senderEmail: sender.email ?? msg.senderEmail ?? null,
        senderPhotoUrl: sender.photoUrl ?? msg.senderPhotoUrl ?? null,
        type: msg.type ?? 'text',
        ciphertextBase64: msg.ciphertextBase64,
        nonceBase64: msg.nonceBase64,
        macBase64: msg.macBase64,
        recipientKeys: msg.recipientKeys ?? {},
        ephemeral: Boolean(msg.ephemeral),
        ephemeralDuration: msg.ephemeralDuration ?? null,
        ephemeralUntil: msg.ephemeralUntil ?? null,
        status: msg.status ?? 'sent',
        deliveredAt: null,
        readAt: null,
        readBy: [...(msg.readBy ?? [])],
        createdAt: new Date().toISOString(),
      };
      messagesMap.get(chatId).set(record.id, record);
      return structuredClone(record);
    },
    async updateMessageStatus(chatId, msgId, { status, readByUid }) {
      const record = messagesMap.get(chatId)?.get(msgId);
      if (!record) return null;
      if (readByUid && !record.readBy.includes(readByUid)) record.readBy.push(readByUid);
      if (status) record.status = status;
      return structuredClone(record);
    },
    async deleteMessage(chatId, msgId) {
      messagesMap.get(chatId)?.delete(msgId);
    },
  };

  const calls = {
    async getById(callId) {
      return callsMap.get(callId) ? structuredClone(callsMap.get(callId)) : null;
    },
    async isParticipant(callId, uid) {
      const c = callsMap.get(callId);
      return Boolean(c && (c.callerUid === uid || c.receiverUid === uid));
    },
    async create(call) {
      ensureUser(call.callerUid, null, call.callerName ?? null);
      ensureUser(call.receiverUid, null, call.receiverName ?? null);
      const familyId = call.familyId
        ?? await families.resolveSharedFamilyId(call.callerUid, call.receiverUid);
      if (!familyId) throw familyRequiredError();
      const now = new Date().toISOString();
      for (const existing of callsMap.values()) {
        if (existing.callerUid === call.callerUid && existing.status === 'ringing') {
          existing.status = 'ended';
          existing.endedAt = now;
        }
      }
      const record = {
        callId: call.callId,
        familyId,
        callerUid: call.callerUid,
        callerName: usersMap.get(call.callerUid)?.displayName ?? call.callerName,
        callerPhotoUrl: usersMap.get(call.callerUid)?.photoUrl ?? call.callerPhotoUrl ?? null,
        receiverUid: call.receiverUid,
        receiverName: usersMap.get(call.receiverUid)?.displayName ?? call.receiverName,
        receiverPhotoUrl: usersMap.get(call.receiverUid)?.photoUrl ?? call.receiverPhotoUrl ?? null,
        status: call.status ?? 'ringing',
        type: call.type ?? 'voice',
        isEncrypted: call.isEncrypted !== false,
        sdpOffer: null,
        sdpAnswer: null,
        callerCandidates: [],
        receiverCandidates: [],
        createdAt: now,
        connectedAt: null,
        endedAt: null,
      };
      callsMap.set(record.callId, record);
      return structuredClone(record);
    },
    async update(callId, patch) {
      const record = callsMap.get(callId);
      if (!record) return null;
      const now = new Date().toISOString();
      if (patch.status !== undefined) {
        record.status = patch.status;
        if (patch.status === 'connected' && !record.connectedAt) record.connectedAt = now;
        if (['ended', 'rejected', 'busy', 'missed'].includes(patch.status) && !record.endedAt) {
          record.endedAt = now;
        }
      }
      if (patch.sdpOffer !== undefined) record.sdpOffer = patch.sdpOffer;
      if (patch.sdpAnswer !== undefined) record.sdpAnswer = patch.sdpAnswer;
      if (patch.appendCallerCandidate) record.callerCandidates.push(patch.appendCallerCandidate);
      if (patch.appendReceiverCandidate) record.receiverCandidates.push(patch.appendReceiverCandidate);
      return structuredClone(record);
    },
    async listIncoming(receiverUid) {
      return [...callsMap.values()]
        .filter((c) => c.receiverUid === receiverUid && c.status === 'ringing')
        .sort((a, b) => b.createdAt.localeCompare(a.createdAt))
        .map((c) => structuredClone(c));
    },
    async listOutgoing(callerUid) {
      return [...callsMap.values()]
        .filter((c) => c.callerUid === callerUid
          && !['ended', 'rejected', 'busy', 'missed'].includes(c.status))
        .sort((a, b) => b.createdAt.localeCompare(a.createdAt))
        .map((c) => structuredClone(c));
    },
    async delete(callId) { callsMap.delete(callId); },
  };

  const hasRaspAlert = (device) => {
    if (device.isRooted) return true;
    const f = device.raspFlags ?? {};
    return Boolean(f.rooted || f.frida || f.debugger || f.tampered || f.emulator);
  };
  const devices = {
    async upsertDevice(data) {
      ensureUser(data.uid);
      const now = new Date().toISOString();
      const prev = devicesMap.get(data.deviceId);
      const raspFlags = data.raspFlags && typeof data.raspFlags === 'object'
        ? structuredClone(data.raspFlags) : (prev?.raspFlags ?? {});
      const record = {
        deviceId: data.deviceId,
        uid: data.uid,
        deviceName: data.deviceName ?? prev?.deviceName ?? null,
        platform: data.platform ?? prev?.platform ?? 'android',
        appVersion: data.appVersion ?? prev?.appVersion ?? null,
        publicKeyFingerprint: data.publicKeyFingerprint ?? prev?.publicKeyFingerprint ?? null,
        signingPublicKeySpki: data.signingPublicKeySpki ?? prev?.signingPublicKeySpki ?? null,
        signingKeyFingerprint: data.signingKeyFingerprint ?? prev?.signingKeyFingerprint ?? null,
        isRooted: Boolean(data.isRooted || raspFlags.rooted),
        raspFlags,
        status: prev && ['wipe_pending', 'revoked'].includes(prev.status)
          ? prev.status : (data.status ?? prev?.status ?? 'active'),
        lastIp: data.lastIp ?? prev?.lastIp ?? null,
        lastSeenAt: now,
        createdAt: prev?.createdAt ?? now,
      };
      devicesMap.set(record.deviceId, record);
      return structuredClone(record);
    },
    async getById(deviceId) {
      const d = devicesMap.get(deviceId);
      return d ? structuredClone(d) : null;
    },
    async listByUid(uid) {
      return [...devicesMap.values()]
        .filter((d) => d.uid === uid)
        .sort((a, b) => b.lastSeenAt.localeCompare(a.lastSeenAt))
        .map((d) => structuredClone(d));
    },
    async listAll({ limit = 200 } = {}) {
      const safeLimit = Math.min(500, Math.max(1, Number(limit) || 200));
      const allCommands = [...remoteCommandsMap.values()]
        .sort((a, b) => b.createdAt.localeCompare(a.createdAt));
      return [...devicesMap.values()]
        .sort((a, b) => b.lastSeenAt.localeCompare(a.lastSeenAt))
        .slice(0, safeLimit)
        .map((d) => {
          const owner = usersMap.get(d.uid);
          const lastCmd = allCommands.find(
            (c) => c.targetUid === d.uid
              && (!c.targetDeviceId || c.targetDeviceId === d.deviceId),
          ) ?? null;
          return {
            ...structuredClone(d),
            ownerEmail: owner?.email ?? null,
            ownerDisplayName: owner?.displayName ?? null,
            ownerAccountStatus: owner?.accountStatus ?? 'active',
            lastCommand: lastCmd ? structuredClone(lastCmd) : null,
          };
        });
    },
    async updateStatus(deviceId, status) {
      const rec = devicesMap.get(deviceId);
      if (!rec) return null;
      rec.status = status;
      rec.lastSeenAt = new Date().toISOString();
      return structuredClone(rec);
    },
    async markUserDevicesStatus(uid, status, targetDeviceId = null) {
      const updated = [];
      for (const rec of devicesMap.values()) {
        if (rec.uid !== uid) continue;
        if (targetDeviceId && rec.deviceId !== targetDeviceId) continue;
        rec.status = status;
        rec.lastSeenAt = new Date().toISOString();
        updated.push(structuredClone(rec));
      }
      return updated;
    },
    async getStats() {
      const all = [...devicesMap.values()];
      return {
        totalDevices: all.length,
        rootedOrFlaggedDevices: all.filter(hasRaspAlert).length,
      };
    },
  };

  const securityEvents = {
    async create(evt) {
      if (evt.uid) ensureUser(evt.uid);
      const record = {
        eventId: evt.eventId,
        familyId: evt.familyId
          ?? (evt.uid ? await families.resolveFamilyId(evt.uid, null) : null),
        uid: evt.uid ?? null,
        deviceId: evt.deviceId ?? null,
        eventType: evt.eventType,
        severity: evt.severity,
        ipAddress: evt.ipAddress ?? null,
        metadata: evt.metadata && typeof evt.metadata === 'object'
          ? structuredClone(evt.metadata) : {},
        createdAt: evt.createdAt ? new Date(evt.createdAt).toISOString() : new Date().toISOString(),
      };
      securityEventsList.unshift(record);
      return structuredClone(record);
    },
    async list({ severity = null, eventType = null, limit = 50 } = {}) {
      const safeLimit = Math.min(200, Math.max(1, Number(limit) || 50));
      return securityEventsList
        .filter((e) => (!severity ? true : e.severity === severity))
        .filter((e) => (!eventType ? true : e.eventType === eventType))
        .slice(0, safeLimit)
        .map((e) => structuredClone(e));
    },
    async getOverviewLast24h() {
      const cutoff = Date.now() - 24 * 60 * 60 * 1000;
      const bySeverity = { LOW: 0, MEDIUM: 0, HIGH: 0, CRITICAL: 0 };
      const byType = {};
      let total = 0;
      for (const e of securityEventsList) {
        if (new Date(e.createdAt).getTime() < cutoff) continue;
        total += 1;
        bySeverity[e.severity] = (bySeverity[e.severity] ?? 0) + 1;
        byType[e.eventType] = (byType[e.eventType] ?? 0) + 1;
      }
      return { total, bySeverity, byType };
    },
  };

  const remoteCommands = {
    async create(cmd) {
      ensureUser(cmd.targetUid);
      ensureUser(cmd.issuedByUid);
      const record = {
        commandId: cmd.commandId,
        targetUid: cmd.targetUid,
        targetDeviceId: cmd.targetDeviceId && devicesMap.has(cmd.targetDeviceId)
          ? cmd.targetDeviceId : null,
        issuedByUid: cmd.issuedByUid,
        commandType: cmd.commandType,
        status: cmd.status ?? 'pending',
        reason: cmd.reason ?? null,
        createdAt: new Date().toISOString(),
        acknowledgedAt: null,
      };
      remoteCommandsMap.set(record.commandId, record);
      return structuredClone(record);
    },
    async getById(commandId) {
      const c = remoteCommandsMap.get(commandId);
      return c ? structuredClone(c) : null;
    },
    async listPendingForUser(targetUid, { deviceId = null } = {}) {
      return [...remoteCommandsMap.values()]
        .filter((c) => c.targetUid === targetUid
          && ['pending', 'delivered'].includes(c.status)
          && (!deviceId || !c.targetDeviceId || c.targetDeviceId === deviceId))
        .sort((a, b) => a.createdAt.localeCompare(b.createdAt))
        .map((c) => structuredClone(c));
    },
    async acknowledge(commandId, actorUid) {
      const rec = remoteCommandsMap.get(commandId);
      if (!rec) return null;
      if (rec.targetUid !== actorUid) return { forbidden: true };
      rec.status = 'acknowledged';
      rec.acknowledgedAt = new Date().toISOString();
      return structuredClone(rec);
    },
  };

  const locationAccessLocks = new Map();
  const withLocationAccessLock = async (lockKey, fn) => {
    const prev = locationAccessLocks.get(lockKey) ?? Promise.resolve();
    const run = prev.catch(() => undefined).then(fn);
    const cleanup = run.catch(() => undefined).finally(() => {
      if (locationAccessLocks.get(lockKey) === cleanup) {
        locationAccessLocks.delete(lockKey);
      }
    });
    locationAccessLocks.set(lockKey, cleanup);
    return run;
  };

  const dmsTriggerLocks = new Map();
  const withDmsTimerLock = async (timerId, fn) => {
    const prev = dmsTriggerLocks.get(timerId) ?? Promise.resolve();
    const run = prev.catch(() => undefined).then(fn);
    const cleanup = run.catch(() => undefined).finally(() => {
      if (dmsTriggerLocks.get(timerId) === cleanup) {
        dmsTriggerLocks.delete(timerId);
      }
    });
    dmsTriggerLocks.set(timerId, cleanup);
    return run;
  };

  const deadManSwitches = {
    async ensureSchema() { return true; },
    async create(input) {
      assertZeroKnowledgeDmsField('encryptedLocation', input.encryptedLocation);
      assertZeroKnowledgeDmsField('encryptedNote', input.encryptedNote);
      assertZeroKnowledgeDmsField('encryptedEvent', input.encryptedEvent);
      ensureUser(input.userId);
      const familyId = input.familyId ?? await families.resolveFamilyId(input.userId, null);
      if (!familyId) throw familyRequiredError();
      if (deadManSwitchesMap.has(input.id)) {
        const err = new Error('Dead man switch id already exists');
        err.status = 409;
        err.statusCode = 409;
        err.code = 'DMS_ID_CONFLICT';
        throw err;
      }
      const now = new Date().toISOString();
      for (const existing of deadManSwitchesMap.values()) {
        if (existing.userId === input.userId && existing.status === 'armed') {
          existing.status = 'cancelled';
          existing.updatedAt = now;
          existing.resolvedAt = now;
        }
      }
      const noteValue = input.encryptedNote ?? input.encryptedEvent ?? null;
      const record = {
        id: input.id,
        familyId,
        userId: input.userId,
        status: 'armed',
        durationSec: Number(input.durationSec),
        gracePeriodSec: Number(input.gracePeriodSec ?? 60),
        expiresAt: new Date(input.expiresAt).toISOString(),
        lastHeartbeatAt: null,
        encryptedLocation: input.encryptedLocation ?? null,
        encryptedNote: noteValue,
        recipientKeys: input.recipientKeys ? structuredClone(input.recipientKeys) : {},
        trustCircleKeys: input.trustCircleKeys ? structuredClone(input.trustCircleKeys) : {},
        triggeredSosId: null,
        createdAt: now,
        updatedAt: now,
        resolvedAt: null,
      };
      deadManSwitchesMap.set(record.id, record);
      return structuredClone(record);
    },
    async getById(id) {
      const rec = deadManSwitchesMap.get(id);
      return rec ? structuredClone(rec) : null;
    },
    async getActiveByUserId(userId) {
      const matches = [...deadManSwitchesMap.values()]
        .filter((r) => r.userId === userId && r.status === 'armed')
        .sort((a, b) => b.createdAt.localeCompare(a.createdAt));
      return matches.length ? structuredClone(matches[0]) : null;
    },
    async updateHeartbeat(
      id,
      userId,
      { encryptedLocation, encryptedNote, encryptedEvent, recipientKeys, trustCircleKeys } = {},
    ) {
      assertZeroKnowledgeDmsField('encryptedLocation', encryptedLocation);
      assertZeroKnowledgeDmsField('encryptedNote', encryptedNote);
      assertZeroKnowledgeDmsField('encryptedEvent', encryptedEvent);
      const rec = deadManSwitchesMap.get(id);
      if (!rec) return null;
      if (rec.userId !== userId) return { forbidden: true };
      if (rec.status !== 'armed') return { notArmed: true, record: structuredClone(rec) };
      if (encryptedLocation !== undefined) rec.encryptedLocation = encryptedLocation;
      const noteValue = encryptedNote !== undefined ? encryptedNote : encryptedEvent;
      if (noteValue !== undefined) rec.encryptedNote = noteValue;
      if (recipientKeys !== undefined && recipientKeys !== null) {
        rec.recipientKeys = structuredClone(recipientKeys);
      }
      if (trustCircleKeys !== undefined && trustCircleKeys !== null) {
        rec.trustCircleKeys = structuredClone(trustCircleKeys);
      }
      const now = new Date().toISOString();
      rec.lastHeartbeatAt = now;
      rec.updatedAt = now;
      return structuredClone(rec);
    },
    async extend(id, userId, addSeconds) {
      return withDmsTimerLock(id, async () => {
        const rec = deadManSwitchesMap.get(id);
        if (!rec) return null;
        if (rec.userId !== userId) return { forbidden: true };
        if (rec.status !== 'armed') return { notArmed: true, record: structuredClone(rec) };
        const baseMs = Math.max(Date.now(), new Date(rec.expiresAt).getTime());
        rec.expiresAt = new Date(baseMs + Number(addSeconds) * 1000).toISOString();
        rec.durationSec = Number(rec.durationSec) + Number(addSeconds);
        rec.updatedAt = new Date().toISOString();
        return structuredClone(rec);
      });
    },
    async transition(id, userId, status) {
      const rec = deadManSwitchesMap.get(id);
      if (!rec) return null;
      if (rec.userId !== userId) return { forbidden: true };
      if (rec.status !== 'armed') return { notArmed: true, record: structuredClone(rec) };
      const now = new Date().toISOString();
      rec.status = status;
      rec.updatedAt = now;
      rec.resolvedAt = now;
      return structuredClone(rec);
    },
    async markCheckedIn(id, userId) { return deadManSwitches.transition(id, userId, 'checked_in'); },
    async markCancelled(id, userId) { return deadManSwitches.transition(id, userId, 'cancelled'); },
    async triggerAtomic(timerId, buildSosInput, options = {}) {
      const { enforceExpired = false, now: nowInput = new Date() } = options ?? {};
      return withDmsTimerLock(timerId, async () => {
        const current = deadManSwitchesMap.get(timerId);
        if (!current) return null;

        const isArmed = current.status === 'armed';
        const isOrphan = current.status === 'triggered' && !current.triggeredSosId;
        if (!isArmed && !isOrphan) return null;

        if (isArmed && enforceExpired) {
          const checkNowMs =
            nowInput instanceof Date ? nowInput.getTime() : new Date(nowInput).getTime();
          const expiresMs = new Date(current.expiresAt).getTime();
          if (
            Number.isFinite(checkNowMs) &&
            Number.isFinite(expiresMs) &&
            expiresMs > checkNowMs
          ) {
            return null;
          }
        }

        const prevSnapshot = structuredClone(current);
        const now = new Date().toISOString();
        const candidateClaimed = {
          ...structuredClone(current),
          status: 'triggered',
          resolvedAt: current.resolvedAt ?? now,
          updatedAt: now,
        };

        const deterministicNonce = `dms_trigger_${current.id}`;
        const existingByNonce = [...sosEventsMap.values()].find(
          (s) => s.senderUid === current.userId && s.nonce === deterministicNonce,
        );
        if (existingByNonce) {
          current.status = 'triggered';
          current.resolvedAt = current.resolvedAt ?? now;
          current.triggeredSosId = existingByNonce.sosId;
          current.updatedAt = now;
          return {
            timer: structuredClone(current),
            sosEvent: structuredClone(existingByNonce),
            recovered: isOrphan,
            reusedExistingSos: true,
          };
        }

        let createdSosId = null;
        try {
          const sosInput = typeof buildSosInput === 'function'
            ? await buildSosInput(candidateClaimed)
            : (buildSosInput ?? {});

          if (!sosInput || !sosInput.encryptedEvent || !sosInput.encryptedLocation) {
            throw new Error('triggerAtomic requires encryptedEvent and encryptedLocation');
          }

          const sosId = String(sosInput.sosId || `sos_dms_${crypto.randomUUID()}`).trim();
          const familyId = sosInput.familyId ?? current.familyId;
          if (!familyId) throw familyRequiredError();
          const senderUid = sosInput.senderUid ?? current.userId;
          const nonce = sosInput.nonce ?? deterministicNonce;

          let sosEvent = null;
          let reusedExistingSos = false;
          const duplicate = [...sosEventsMap.values()].find(
            (s) => (s.senderUid === senderUid && nonce && s.nonce === nonce) || s.sosId === sosId,
          );
          if (duplicate) {
            sosEvent = duplicate;
            reusedExistingSos = true;
          } else {
            ensureUser(senderUid, sosInput.senderEmail ?? null, sosInput.senderName ?? null);
            sosEvent = {
              sosId,
              familyId,
              senderUid,
              senderName: usersMap.get(senderUid)?.displayName ?? sosInput.senderName ?? 'Thành viên',
              senderEmail: sosInput.senderEmail ?? usersMap.get(senderUid)?.email ?? null,
              status: sosInput.status ?? 'active',
              triggerSource: sosInput.triggerSource ?? 'dead_man_switch',
              encryptedEvent: sosInput.encryptedEvent,
              encryptedLocation: sosInput.encryptedLocation,
              encryptedAudio: sosInput.encryptedAudio ?? null,
              audioDurationSec: sosInput.audioDurationSec ?? null,
              audioMimeType: sosInput.audioMimeType ?? null,
              nonce,
              sessionKeyId: sosInput.sessionKeyId ?? null,
              recipientKeys: sosInput.recipientKeys ? structuredClone(sosInput.recipientKeys) : null,
              createdAt: now,
              updatedAt: now,
              resolvedAt: null,
            };
            sosEventsMap.set(sosEvent.sosId, sosEvent);
            createdSosId = sosEvent.sosId;
          }

          current.status = 'triggered';
          current.resolvedAt = current.resolvedAt ?? now;
          current.triggeredSosId = sosEvent.sosId;
          current.updatedAt = now;

          return {
            timer: structuredClone(current),
            sosEvent: structuredClone(sosEvent),
            recovered: isOrphan,
            reusedExistingSos,
          };
        } catch (err) {
          deadManSwitchesMap.set(timerId, prevSnapshot);
          if (createdSosId) sosEventsMap.delete(createdSosId);
          throw err;
        }
      });
    },
    async claimAndTrigger(id, _sosId = null) {
      const rec = deadManSwitchesMap.get(id);
      if (!rec || rec.status !== 'armed') return null;
      const now = new Date().toISOString();
      rec.status = 'triggered';
      rec.updatedAt = now;
      rec.resolvedAt = now;
      return structuredClone(rec);
    },
    async linkTriggeredSos(id, sosId) {
      const rec = deadManSwitchesMap.get(id);
      if (!rec) return null;
      rec.triggeredSosId = sosId;
      rec.updatedAt = new Date().toISOString();
      return structuredClone(rec);
    },
    async listExpiredArmed({ now = new Date(), limit = 100 } = {}) {
      const nowMs = now instanceof Date ? now.getTime() : new Date(now).getTime();
      return [...deadManSwitchesMap.values()]
        .filter((r) => r.status === 'armed' && new Date(r.expiresAt).getTime() <= nowMs)
        .sort((a, b) => a.expiresAt.localeCompare(b.expiresAt))
        .slice(0, limit)
        .map((r) => structuredClone(r));
    },
    async listOrphanedTriggered({ limit = 100 } = {}) {
      return [...deadManSwitchesMap.values()]
        .filter((r) => r.status === 'triggered' && !r.triggeredSosId)
        .sort((a, b) => a.updatedAt.localeCompare(b.updatedAt))
        .slice(0, limit)
        .map((r) => structuredClone(r));
    },
  };

  const evidenceLedger = {
    async ensureSchema() { return true; },
    async append(entry) {
      ensureUser(entry.senderUid);
      const list = evidenceLedgerMap.get(entry.sosId) ?? [];
      if (list.some((item) => item.seq === Number(entry.seq))) {
        const err = new Error('Duplicate (sos_id, seq) in sos_evidence_ledger');
        err.code = '23505';
        throw err;
      }
      const record = {
        id: entry.id,
        sosId: entry.sosId,
        seq: Number(entry.seq),
        eventType: entry.eventType,
        senderUid: entry.senderUid,
        deviceId: entry.deviceId,
        capturedAt: new Date(entry.capturedAt).toISOString(),
        payloadHash: entry.payloadHash,
        prevHash: entry.prevHash,
        entryHash: entry.entryHash,
        signature: entry.signature,
        signerType: entry.signerType ?? 'device_keystore',
        signingPublicKeySpki: entry.signingPublicKeySpki ?? null,
        signingKeyFingerprint: entry.signingKeyFingerprint ?? null,
        createdAt: entry.createdAt
          ? new Date(entry.createdAt).toISOString() : new Date().toISOString(),
      };
      list.push(record);
      list.sort((a, b) => a.seq - b.seq);
      evidenceLedgerMap.set(entry.sosId, list);
      return structuredClone(record);
    },
    async listBySosId(sosId) {
      return (evidenceLedgerMap.get(sosId) ?? [])
        .slice()
        .sort((a, b) => a.seq - b.seq)
        .map((item) => structuredClone(item));
    },
    async getLatestBySosId(sosId) {
      const list = evidenceLedgerMap.get(sosId) ?? [];
      if (!list.length) return null;
      return structuredClone([...list].sort((a, b) => b.seq - a.seq)[0]);
    },
    async getSummaryBySosIds(sosIds = []) {
      const out = {};
      for (const sosId of sosIds) {
        const count = (evidenceLedgerMap.get(sosId) ?? []).length;
        out[sosId] = {
          evidenceCount: count,
          evidenceChainStatus: count > 0 ? 'signed' : 'unsigned',
        };
      }
      return out;
    },
  };

  function enrichTrustContact(c) {
    if (!c) return null;
    const tu = usersMap.get(c.trustedUid) ?? {};
    const ou = usersMap.get(c.ownerUid) ?? {};
    return {
      ...structuredClone(c),
      trustedDisplayName: tu.displayName ?? null,
      trustedEmail: tu.email ?? null,
      trustedPublicKey: tu.publicKey ?? null,
      ownerDisplayName: ou.displayName ?? null,
      ownerEmail: ou.email ?? null,
      ownerPublicKey: ou.publicKey ?? null,
    };
  }

  const trustCircle = {
    async listContactsForUser(uid) {
      const owned = [...trustContactsMap.values()]
        .filter((c) => c.ownerUid === uid && ['pending', 'active'].includes(c.status))
        .sort((a, b) => b.createdAt.localeCompare(a.createdAt))
        .map(enrichTrustContact);
      const incoming = [...trustContactsMap.values()]
        .filter((c) => c.trustedUid === uid && ['pending', 'active'].includes(c.status))
        .sort((a, b) => b.createdAt.localeCompare(a.createdAt))
        .map(enrichTrustContact);
      return { owned, incoming };
    },

    async getContactById(contactId) {
      return enrichTrustContact(trustContactsMap.get(contactId) ?? null);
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
      ensureUser(ownerUid);
      ensureUser(trustedUid);
      const now = new Date().toISOString();
      const existing = [...trustContactsMap.values()].find(
        (c) => c.ownerUid === ownerUid && c.trustedUid === trustedUid,
      );
      if (existing) {
        existing.familyId = familyId;
        existing.contactName = contactName;
        existing.relationshipLabel = relationshipLabel;
        existing.status = 'pending';
        existing.defaultTtlMinutes = Number(defaultTtlMinutes);
        existing.updatedAt = now;
        return enrichTrustContact(existing);
      }
      const record = {
        contactId,
        ownerUid,
        familyId,
        trustedUid,
        contactName,
        relationshipLabel,
        status: 'pending',
        defaultTtlMinutes: Number(defaultTtlMinutes),
        createdAt: now,
        updatedAt: now,
      };
      trustContactsMap.set(contactId, record);
      return enrichTrustContact(record);
    },

    async respondContact(contactId, trustedUid, action) {
      const c = trustContactsMap.get(contactId);
      if (!c) return null;
      if (c.trustedUid !== trustedUid) return { forbidden: true };
      if (c.status !== 'pending') return { notPending: true, contact: enrichTrustContact(c) };
      c.status = action === 'accept' ? 'active' : 'revoked';
      c.updatedAt = new Date().toISOString();
      return { contact: enrichTrustContact(c) };
    },

    async revokeContact(contactId, actorUid) {
      const c = trustContactsMap.get(contactId);
      if (!c) return null;
      if (c.ownerUid !== actorUid && c.trustedUid !== actorUid) return { forbidden: true };
      const now = new Date().toISOString();
      c.status = 'revoked';
      c.updatedAt = now;
      for (const g of trustGrantsMap.values()) {
        if (g.contactId === contactId && g.status === 'active') {
          g.status = 'revoked';
          g.revokedAt = now;
        }
      }
      return { ok: true, contactId };
    },

    async issueGrantsForSos({ sosId, ownerUid, trustCircleKeys = {}, now = new Date() }) {
      const nowMs = now instanceof Date ? now.getTime() : new Date(now).getTime();
      const nowIso = new Date(nowMs).toISOString();
      const owner = usersMap.get(ownerUid) ?? {};
      const grants = [];
      for (const c of trustContactsMap.values()) {
        if (c.ownerUid !== ownerUid || c.status !== 'active') continue;
        const rawKey = trustCircleKeys?.[c.trustedUid];
        const encryptedSosKey =
          typeof rawKey === 'string' && rawKey.trim() ? rawKey.trim() : null;
        const existing = [...trustGrantsMap.values()].find(
          (g) => g.contactId === c.contactId && g.sosId === sosId,
        );
        if (existing) {
          if (encryptedSosKey) existing.encryptedSosKey = encryptedSosKey;
          grants.push({
            ...structuredClone(existing),
            contactName: c.contactName,
            relationshipLabel: c.relationshipLabel,
            ownerName: owner.displayName ?? 'Người thân',
          });
          continue;
        }
        const grant = {
          grantId: `tcg_${crypto.randomUUID()}`,
          contactId: c.contactId,
          sosId,
          ownerUid,
          trustedUid: c.trustedUid,
          encryptedSosKey,
          status: 'active',
          expiresAt: new Date(nowMs + c.defaultTtlMinutes * 60 * 1000).toISOString(),
          revokedAt: null,
          createdAt: nowIso,
        };
        trustGrantsMap.set(grant.grantId, grant);
        grants.push({
          ...structuredClone(grant),
          contactName: c.contactName,
          relationshipLabel: c.relationshipLabel,
          ownerName: owner.displayName ?? 'Người thân',
        });
      }
      return grants;
    },

    async revokeGrantsForSos(sosId) {
      const now = new Date().toISOString();
      for (const g of trustGrantsMap.values()) {
        if (g.sosId === sosId && g.status === 'active') {
          g.status = 'revoked';
          g.revokedAt = g.revokedAt ?? now;
        }
      }
    },

    async listActiveFeedForTrusted(trustedUid, { now = new Date() } = {}) {
      const nowMs = now instanceof Date ? now.getTime() : new Date(now).getTime();
      const out = [];
      for (const g of trustGrantsMap.values()) {
        if (g.trustedUid !== trustedUid) continue;
        if (g.status === 'active' && new Date(g.expiresAt).getTime() <= nowMs) {
          g.status = 'expired';
        }
        if (g.status !== 'active' || new Date(g.expiresAt).getTime() <= nowMs) continue;
        const c = trustContactsMap.get(g.contactId);
        const s = sosEventsMap.get(g.sosId);
        if (!c || c.status !== 'active' || !s || s.status !== 'active') continue;
        const owner = usersMap.get(g.ownerUid) ?? {};
        out.push({
          ...structuredClone(g),
          contactName: c.contactName,
          relationshipLabel: c.relationshipLabel,
          ownerName: owner.displayName ?? s.senderName ?? 'Người thân',
          sosEvent: {
            sosId: s.sosId,
            familyId: s.familyId,
            senderUid: s.senderUid,
            senderName: owner.displayName ?? s.senderName ?? 'Người thân',
            status: s.status,
            triggerSource: s.triggerSource ?? 'manual',
            encryptedEvent: s.encryptedEvent,
            encryptedLocation: s.encryptedLocation,
            encryptedAudio: s.encryptedAudio ?? null,
            audioDurationSec: s.audioDurationSec ?? null,
            audioMimeType: s.audioMimeType ?? null,
            createdAt: s.createdAt,
            updatedAt: s.updatedAt,
          },
        });
      }
      return out.sort((a, b) => b.createdAt.localeCompare(a.createdAt));
    },

    async getGrantForSosAndTrusted(sosId, trustedUid, { now = new Date() } = {}) {
      const nowMs = now instanceof Date ? now.getTime() : new Date(now).getTime();
      const matches = [...trustGrantsMap.values()]
        .filter((g) => g.sosId === sosId && g.trustedUid === trustedUid)
        .sort((a, b) => b.createdAt.localeCompare(a.createdAt));
      if (!matches.length) return null;
      const g = matches[0];
      if (g.status === 'active' && new Date(g.expiresAt).getTime() <= nowMs) {
        g.status = 'expired';
      }
      const c = trustContactsMap.get(g.contactId);
      const s = sosEventsMap.get(g.sosId);
      if (!s) return null;
      const owner = usersMap.get(g.ownerUid) ?? {};
      return {
        grant: {
          ...structuredClone(g),
          contactStatus: c?.status ?? 'revoked',
          contactName: c?.contactName ?? null,
          relationshipLabel: c?.relationshipLabel ?? null,
          ownerName: owner.displayName ?? s.senderName ?? 'Người thân',
        },
        sosEvent: {
          sosId: s.sosId,
          familyId: s.familyId,
          senderUid: s.senderUid,
          senderName: owner.displayName ?? s.senderName ?? 'Người thân',
          status: s.status,
          triggerSource: s.triggerSource ?? 'manual',
          encryptedEvent: s.encryptedEvent,
          encryptedLocation: s.encryptedLocation,
          encryptedAudio: s.encryptedAudio ?? null,
          audioDurationSec: s.audioDurationSec ?? null,
          audioMimeType: s.audioMimeType ?? null,
          createdAt: s.createdAt,
          updatedAt: s.updatedAt,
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

      const lockKey = `${viewerUid}:${subjectUid}:${accessType}`;
      return withLocationAccessLock(lockKey, async () => {
        const resolvedFamilyId =
          familyId ?? (await families.resolveSharedFamilyId(viewerUid, subjectUid));
        if (!resolvedFamilyId) return null;

        const nowMs = now instanceof Date ? now.getTime() : new Date(now).getTime();
        const windowMs = Math.max(0, Number(dedupeWindowSeconds) || 0) * 1000;
        const findRecent = () => {
          if (windowMs <= 0) return null;
          const cutoffMs = nowMs - windowMs;
          return locationAccessLogsList.find(
            (l) =>
              l.viewerUid === viewerUid &&
              l.subjectUid === subjectUid &&
              l.accessType === accessType &&
              new Date(l.createdAt).getTime() >= cutoffMs,
          );
        };

        const recentBefore = findRecent();
        if (recentBefore) return structuredClone(recentBefore);

        const viewerUser = usersMap.get(viewerUid) ?? {};
        const viewerMember = await families.getMember(resolvedFamilyId, viewerUid);

        const recentAfter = findRecent();
        if (recentAfter) return structuredClone(recentAfter);

        const record = {
          logId: `lalog_${crypto.randomUUID()}`,
          familyId: resolvedFamilyId,
          viewerUid,
          subjectUid,
          viewerName: viewerUser.displayName ?? 'Người thân',
          viewerRelation: viewerMember?.relation ?? null,
          viewerRole: viewerMember?.role ?? null,
          viewerPhotoUrl: viewerUser.photoUrl ?? null,
          accessType,
          createdAt: new Date(nowMs).toISOString(),
        };
        locationAccessLogsList.unshift(record);
        return structuredClone(record);
      });
    },

    async listForSubject(subjectUid, { limit = 50 } = {}) {
      const safeLimit = Math.max(1, Math.min(100, Number(limit) || 50));
      return locationAccessLogsList
        .filter((l) => l.subjectUid === subjectUid)
        .sort((a, b) => b.createdAt.localeCompare(a.createdAt))
        .slice(0, safeLimit)
        .map((l) => structuredClone(l));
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
