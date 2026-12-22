/**
 * In-memory implementation of the repository interface used strictly for
 * automated unit/integration tests (`node --test`) when MySQL is not running.
 */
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

export function createMemoryRepositories() {
  const usersMap = new Map();
  const circleMembers = new Map(); // userUid -> Set<memberUid>
  const keyBackupsMap = new Map();
  const fcmTokensMap = new Map();
  const pairingCodesMap = new Map();
  const invitationsMap = new Map();
  const locationsMap = new Map();
  const geofenceEventsList = [];
  const safeZonesMap = new Map();
  const circleMemberSettings = new Map();
  const sosEventsMap = new Map();
  const journeysMap = new Map();
  const chatsMap = new Map();
  const messagesMap = new Map(); // chatId -> Map<msgId, msg>
  const callsMap = new Map();
  const devicesMap = new Map();
  const securityEventsList = [];
  const remoteCommandsMap = new Map();
  const deadManSwitchesMap = new Map();
  const evidenceLedgerMap = new Map(); // sosId -> Array<entry> (Append-Only)
  const communityRisksMap = new Map(); // id -> CommunityRiskReport
  const sosRespondersMap = new Map(); // sosId -> Map<uid, responder>
  const buzzesList = [];
  const avatarsMap = new Map(); // uid -> { contentType, data, sha256, updatedAt }
  const isGhostActive = (u) => Boolean(u?.ghostUntil && new Date(u.ghostUntil).getTime() > Date.now());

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
        ghostUntil: null,
        createdAt: now,
        updatedAt: now,
      });
    }
  };

  const linkCircle = (a, b) => {
    if (!a || !b || a === b) return;
    ensureUser(a);
    ensureUser(b);
    if (!circleMembers.has(a)) circleMembers.set(a, new Set());
    circleMembers.get(a).add(b);
  };

  const isCircleMember = (ownerUid, candidateUid) => {
    if (ownerUid === candidateUid) return true;
    return circleMembers.get(ownerUid)?.has(candidateUid) ?? false;
  };

  const users = {
    async ping() {
      return true;
    },
    async getByUid(uid) {
      const u = usersMap.get(uid);
      if (!u) return null;
      return { ...u, members: Array.from(circleMembers.get(uid) ?? []) };
    },
    async getByEmail(email) {
      const norm = email.trim().toLowerCase();
      for (const u of usersMap.values()) {
        if ((u.email ?? '').toLowerCase() === norm) return { ...u };
      }
      return null;
    },
    async upsertProfile(uid, payload) {
      const now = new Date().toISOString();
      const prev = usersMap.get(uid);
      const next = {
        uid,
        email: payload.email ? payload.email.trim().toLowerCase() : (prev?.email ?? ''),
        displayName: payload.displayName ?? prev?.displayName ?? 'Người dùng',
        photoUrl:
          typeof prev?.photoUrl === 'string' && prev.photoUrl.startsWith('/api/avatars/')
            ? prev.photoUrl
            : (payload.photoUrl ?? prev?.photoUrl ?? null),
        publicKey: payload.publicKey ?? prev?.publicKey ?? null,
        fingerprint:
          payload.fingerprint ?? payload.publicKeyFingerprint ?? prev?.fingerprint ?? null,
        publicKeyFingerprint:
          payload.publicKeyFingerprint ?? payload.fingerprint ?? prev?.publicKeyFingerprint ?? null,
        keystoreProtected:
          payload.keystoreProtected !== undefined
            ? Boolean(payload.keystoreProtected)
            : (prev?.keystoreProtected ?? true),
        role: prev?.role ?? 'user',
        accountStatus: prev?.accountStatus ?? 'active',
        createdAt: prev?.createdAt ?? now,
        updatedAt: now,
      };
      usersMap.set(uid, next);
      return users.getByUid(uid);
    },
    async countAll() {
      return usersMap.size;
    },
    async listAll({ limit = 200 } = {}) {
      const safeLimit = Math.min(500, Math.max(1, Number(limit) || 200));
      return Array.from(usersMap.values())
        .sort((a, b) => b.updatedAt.localeCompare(a.updatedAt))
        .slice(0, safeLimit)
        .map((u) => ({
          uid: u.uid,
          email: u.email ?? '',
          displayName: u.displayName ?? 'Người dùng',
          role: u.role ?? 'user',
          accountStatus: u.accountStatus ?? 'active',
          publicKeyFingerprint: u.publicKeyFingerprint ?? null,
          createdAt: u.createdAt,
          updatedAt: u.updatedAt,
        }));
    },
    async setAccountStatus(uid, accountStatus) {
      ensureUser(uid);
      const prev = usersMap.get(uid);
      const next = {
        ...prev,
        accountStatus,
        updatedAt: new Date().toISOString(),
      };
      usersMap.set(uid, next);
      return users.getByUid(uid);
    },
    async setRole(uid, role) {
      ensureUser(uid);
      const prev = usersMap.get(uid);
      const next = {
        ...prev,
        role,
        updatedAt: new Date().toISOString(),
      };
      usersMap.set(uid, next);
      return users.getByUid(uid);
    },
    async setGhostMode(uid, ghostUntil) {
      ensureUser(uid);
      const prev = usersMap.get(uid);
      usersMap.set(uid, { ...prev, ghostUntil: ghostUntil ?? null, updatedAt: new Date().toISOString() });
      const u = usersMap.get(uid);
      return { uid, isGhost: isGhostActive(u), ghostUntil: isGhostActive(u) ? u.ghostUntil : null };
    },
    async getGhostStatus(uid) {
      const u = usersMap.get(uid);
      return { uid, isGhost: isGhostActive(u), ghostUntil: isGhostActive(u) ? u.ghostUntil : null };
    },
    async saveAvatar(uid, { contentType, data, sha256 }) {
      ensureUser(uid);
      const now = new Date().toISOString();
      avatarsMap.set(uid, { contentType, data: Buffer.from(data), sha256, updatedAt: now });
      const photoUrl = `/api/avatars/${encodeURIComponent(uid)}?v=${String(sha256).slice(0, 12)}`;
      const prev = usersMap.get(uid);
      usersMap.set(uid, { ...prev, photoUrl, updatedAt: now });
      return { uid, photoUrl, contentType, byteSize: data.length, sha256, updatedAt: now };
    },
    async getAvatar(uid) {
      const a = avatarsMap.get(uid);
      if (!a) return null;
      return { uid, contentType: a.contentType, data: Buffer.from(a.data), sha256: a.sha256, byteSize: a.data.length, updatedAt: a.updatedAt };
    },
    async deleteAvatar(uid) {
      const existed = avatarsMap.delete(uid);
      const prev = usersMap.get(uid);
      if (prev && typeof prev.photoUrl === 'string' && prev.photoUrl.startsWith(`/api/avatars/${encodeURIComponent(uid)}`)) {
        usersMap.set(uid, { ...prev, photoUrl: null, updatedAt: new Date().toISOString() });
      }
      return { uid, deleted: existed, photoUrl: usersMap.get(uid)?.photoUrl ?? null };
    },
    async listCircleMemberUids(uid) {
      return Array.from(circleMembers.get(uid) ?? []);
    },
    async listCircleMembers(uid) {
      const ids = Array.from(circleMembers.get(uid) ?? []);
      return ids
        .map((id) => usersMap.get(id))
        .filter(Boolean)
        .map((u) => {
          const mine = circleMemberSettings.get(`${uid}:${u.uid}`) ?? {};
          const peer = circleMemberSettings.get(`${u.uid}:${uid}`) ?? {};
          return {
            ...u,
            relation: mine.relation ?? 'Người thân',
            isGuardian: Boolean(mine.isGuardian),
            alertEnabled: mine.alertEnabled !== false,
            canViewLocation: mine.canViewLocation !== false,
            isGuardedByMember: Boolean(mine.guardianLocked),
            guardianStatus: mine.guardianStatus ?? 'none',
            guardianRequestedBy: mine.guardianRequestedBy ?? null,
            peerCanShareWithMe:
              peer.canViewLocation !== false || Boolean(peer.guardianLocked),
            isGhost: isGhostActive(u),
            ghostUntil: isGhostActive(u) ? u.ghostUntil : null,
            outgoingGuardianStatus: peer.guardianStatus ?? 'none',
            outgoingGuardianLocked: Boolean(peer.guardianLocked),
          };
        });
    },
    async isCircleMember(ownerUid, candidateUid) {
      return isCircleMember(ownerUid, candidateUid);
    },
    async hasCircleConsent(uidA, uidB) {
      if (!uidA || !uidB || uidA === uidB) return false;
      if (isCircleMember(uidA, uidB) || isCircleMember(uidB, uidA)) return true;
      for (const inv of invitationsMap.values()) {
        if (
          inv.status === 'accepted' &&
          ((inv.senderUid === uidA && inv.recipientUid === uidB) ||
            (inv.senderUid === uidB && inv.recipientUid === uidA))
        ) {
          return true;
        }
      }
      for (const p of pairingCodesMap.values()) {
        if (
          p.status === 'used' &&
          ((p.uid === uidA && p.usedByUid === uidB) ||
            (p.uid === uidB && p.usedByUid === uidA))
        ) {
          return true;
        }
      }
      return false;
    },
    async addCircleMember(userUid, memberUid, { bidirectional = false, relation = null } = {}) {
      linkCircle(userUid, memberUid);
      const cur = circleMemberSettings.get(`${userUid}:${memberUid}`) ?? {};
      const effRel = relation && String(relation).trim() ? String(relation).trim() : null;
      circleMemberSettings.set(`${userUid}:${memberUid}`, {
        relation: effRel && (!cur.relation || cur.relation === 'Người thân')
          ? effRel
          : (cur.relation ?? effRel ?? 'Người thân'),
        isGuardian: cur.isGuardian ?? false,
        alertEnabled: cur.alertEnabled ?? true,
        canViewLocation: cur.canViewLocation ?? true,
        guardianLocked: cur.guardianLocked ?? false,
        guardianStatus: cur.guardianStatus ?? 'none',
        guardianRequestedBy: cur.guardianRequestedBy ?? null,
      });
      if (bidirectional) {
        linkCircle(memberUid, userUid);
        const peerCur = circleMemberSettings.get(`${memberUid}:${userUid}`) ?? {};
        const peerRel = effRel ? getReciprocalRelation(effRel) : 'Người thân';
        circleMemberSettings.set(`${memberUid}:${userUid}`, {
          relation: (!peerCur.relation || peerCur.relation === 'Người thân')
            ? peerRel
            : peerCur.relation,
          isGuardian: peerCur.isGuardian ?? false,
          alertEnabled: peerCur.alertEnabled ?? true,
          canViewLocation: peerCur.canViewLocation ?? true,
          guardianLocked: peerCur.guardianLocked ?? false,
          guardianStatus: peerCur.guardianStatus ?? 'none',
          guardianRequestedBy: peerCur.guardianRequestedBy ?? null,
        });
      }
    },
    async updateCircleMemberSettings(userUid, memberUid, settings = {}) {
      if (!isCircleMember(userUid, memberUid)) return null;
      const key = `${userUid}:${memberUid}`;
      const cur = circleMemberSettings.get(key) ?? {};
      const next = {
        ...cur,
        relation: settings.relation ?? cur.relation ?? 'Người thân',
        isGuardian: settings.isGuardian ?? cur.isGuardian ?? false,
        alertEnabled: settings.alertEnabled ?? cur.alertEnabled ?? true,
        canViewLocation: cur.canViewLocation ?? true,
        guardianLocked: cur.guardianLocked ?? false,
        guardianStatus: cur.guardianStatus ?? 'none',
      };
      circleMemberSettings.set(key, next);
      if (settings.relation) {
        const peerKey = `${memberUid}:${userUid}`;
        const peerCur = circleMemberSettings.get(peerKey) ?? {};
        const reciprocal = getReciprocalRelation(settings.relation);
        if (!isSameReciprocalGroup(peerCur.relation, reciprocal)) {
          circleMemberSettings.set(peerKey, {
            ...peerCur,
            relation: reciprocal,
          });
        }
      }
      if (settings.isGuardian === false) {
        const peerKey = `${memberUid}:${userUid}`;
        const peerCur = circleMemberSettings.get(peerKey) ?? {};
        circleMemberSettings.set(peerKey, {
          ...peerCur,
          guardianLocked: false,
          guardianStatus: 'none',
          guardianRequestedBy: null,
        });
        for (const [zoneId, zone] of safeZonesMap.entries()) {
          if (zone.guardianUid === userUid && zone.targetUid === memberUid) {
            safeZonesMap.delete(zoneId);
          }
        }
      }
      return { userUid, memberUid, ...next };
    },
    async getCircleMemberSettings(userUid, memberUid) {
      if (!isCircleMember(userUid, memberUid)) return null;
      const cur = circleMemberSettings.get(`${userUid}:${memberUid}`) ?? {};
      const peer = circleMemberSettings.get(`${memberUid}:${userUid}`) ?? {};
      return {
        userUid,
        memberUid,
        relation: cur.relation ?? 'Người thân',
        isGuardian: Boolean(cur.isGuardian),
        alertEnabled: cur.alertEnabled !== false,
        canViewLocation: cur.canViewLocation !== false,
        guardianLocked: Boolean(cur.guardianLocked),
        guardianStatus: cur.guardianStatus ?? 'none',
        guardianRequestedBy: cur.guardianRequestedBy ?? null,
        outgoingGuardianStatus: peer.guardianStatus ?? 'none',
        outgoingGuardianLocked: Boolean(peer.guardianLocked),
      };
    },
    async updateMemberPrivacy(ownerUid, viewerUid, { canViewLocation }) {
      const existing = await users.getCircleMemberSettings(ownerUid, viewerUid);
      if (!existing) return { notFound: true };
      if (existing.guardianLocked && !canViewLocation) {
        return { forbidden: true, reason: 'GUARDIAN_LOCKED' };
      }
      const key = `${ownerUid}:${viewerUid}`;
      const cur = circleMemberSettings.get(key) ?? {};
      const next = { ...cur, canViewLocation: Boolean(canViewLocation) };
      circleMemberSettings.set(key, next);
      return {
        settings: {
          userUid: ownerUid,
          memberUid: viewerUid,
          canViewLocation: Boolean(canViewLocation),
          guardianLocked: Boolean(next.guardianLocked),
          guardianStatus: next.guardianStatus ?? 'none',
        },
      };
    },
    async requestGuardian(guardianUid, targetUid) {
      if (!isCircleMember(targetUid, guardianUid)) return null;
      const gKey = `${guardianUid}:${targetUid}`;
      const gCur = circleMemberSettings.get(gKey) ?? {};
      if (gCur.guardianLocked) {
        return { forbidden: true, reason: 'GUARDIAN_CONFLICT' };
      }
      circleMemberSettings.set(gKey, { ...gCur, isGuardian: true });
      const tKey = `${targetUid}:${guardianUid}`;
      const tCur = circleMemberSettings.get(tKey) ?? {};
      const nextStatus = tCur.guardianLocked ? 'active' : 'pending';
      circleMemberSettings.set(tKey, {
        ...tCur,
        guardianStatus: nextStatus,
        guardianRequestedBy: guardianUid,
      });
      return {
        guardianUid,
        targetUid,
        guardianStatus: nextStatus,
        guardianLocked: Boolean(tCur.guardianLocked),
      };
    },
    async respondGuardian(targetUid, guardianUid, accept) {
      if (!isCircleMember(targetUid, guardianUid)) return null;
      const tKey = `${targetUid}:${guardianUid}`;
      const tCur = circleMemberSettings.get(tKey) ?? {};
      const gKey = `${guardianUid}:${targetUid}`;
      const gCur = circleMemberSettings.get(gKey) ?? {};
      if (accept) {
        circleMemberSettings.set(tKey, {
          ...tCur,
          guardianStatus: 'active',
          guardianLocked: true,
          canViewLocation: true,
          guardianRequestedBy: guardianUid,
        });
        circleMemberSettings.set(gKey, { ...gCur, isGuardian: true });
        return {
          guardianUid,
          targetUid,
          guardianStatus: 'active',
          guardianLocked: true,
          canViewLocation: true,
        };
      }
      if (!accept && tCur.guardianLocked) {
        return { forbidden: true };
      }
      circleMemberSettings.set(tKey, {
        ...tCur,
        guardianStatus: 'none',
        guardianLocked: false,
        guardianRequestedBy: null,
      });
      circleMemberSettings.set(gKey, { ...gCur, isGuardian: false });
      return { guardianUid, targetUid, guardianStatus: 'none', guardianLocked: false };
    },
    async revokeGuardian(guardianUid, targetUid) {
      if (!isCircleMember(guardianUid, targetUid) || !isCircleMember(targetUid, guardianUid)) {
        return null;
      }
      const gKey = `${guardianUid}:${targetUid}`;
      const gCur = circleMemberSettings.get(gKey) ?? {};
      const tKey = `${targetUid}:${guardianUid}`;
      const tCur = circleMemberSettings.get(tKey) ?? {};

      const callerIsGuardian =
        Boolean(gCur.isGuardian) ||
        Boolean(tCur.guardianLocked) ||
        tCur.guardianStatus === 'active' ||
        tCur.guardianStatus === 'pending';

      if (!callerIsGuardian) {
        if (Boolean(gCur.guardianLocked)) {
          return { forbidden: true, reason: 'GUARDIAN_LOCKED' };
        }
        return { forbidden: true, reason: 'NOT_GUARDIAN' };
      }

      circleMemberSettings.set(gKey, {
        ...gCur,
        isGuardian: false,
        alertEnabled: false,
      });
      circleMemberSettings.set(tKey, {
        ...tCur,
        guardianLocked: false,
        guardianStatus: 'none',
        guardianRequestedBy: null,
      });

      const deletedZoneIds = [];
      for (const [zoneId, zone] of safeZonesMap.entries()) {
        if (zone.guardianUid === guardianUid && zone.targetUid === targetUid) {
          safeZonesMap.delete(zoneId);
          deletedZoneIds.push(zoneId);
        }
      }

      return {
        guardianUid,
        targetUid,
        guardianStatus: 'none',
        guardianLocked: false,
        isGuardian: false,
        revokedByGuardian: true,
        deletedZoneIds,
      };
    },
    async removeCircleMember(userUid, memberUid) {
      const existing = await users.getCircleMemberSettings(userUid, memberUid);
      if (existing?.guardianLocked) {
        return { forbidden: true, reason: 'GUARDIAN_LOCKED' };
      }
      circleMembers.get(userUid)?.delete(memberUid);
      circleMembers.get(memberUid)?.delete(userUid);
      circleMemberSettings.delete(`${userUid}:${memberUid}`);
      circleMemberSettings.delete(`${memberUid}:${userUid}`);
      for (const [zoneId, zone] of safeZonesMap.entries()) {
        if (
          (zone.guardianUid === userUid && zone.targetUid === memberUid) ||
          (zone.guardianUid === memberUid && zone.targetUid === userUid)
        ) {
          safeZonesMap.delete(zoneId);
        }
      }
      const now = new Date().toISOString();
      for (const inv of invitationsMap.values()) {
        if (
          inv.status === 'accepted' &&
          ((inv.senderUid === userUid && inv.recipientUid === memberUid) ||
            (inv.senderUid === memberUid && inv.recipientUid === userUid))
        ) {
          inv.status = 'revoked';
          inv.updatedAt = now;
        }
      }
      for (const p of pairingCodesMap.values()) {
        if (
          p.status === 'used' &&
          ((p.uid === userUid && p.usedByUid === memberUid) ||
            (p.uid === memberUid && p.usedByUid === userUid))
        ) {
          p.status = 'revoked';
        }
      }
      return { ok: true };
    },
    async saveFcmToken(uid, fcmToken) {
      ensureUser(uid);
      fcmTokensMap.set(uid, { fcmToken, updatedAt: new Date().toISOString() });
    },
    async getFcmToken(uid) {
      return fcmTokensMap.get(uid) ?? null;
    },
    async getFcmTokensByUids(uids) {
      const uniqueUids = Array.isArray(uids)
        ? [...new Set(uids.map((u) => String(u ?? '').trim()).filter(Boolean))]
        : [];
      const results = [];
      for (const uid of uniqueUids) {
        const rec = fcmTokensMap.get(uid);
        if (rec?.fcmToken) {
          results.push({ uid, fcmToken: rec.fcmToken });
        }
      }
      return results;
    },
  };

  const keyBackups = {
    async getByUid(uid) {
      return keyBackupsMap.get(uid) ? { ...keyBackupsMap.get(uid) } : null;
    },
    async upsert(uid, data, { overwriteExisting = false } = {}) {
      if (keyBackupsMap.has(uid) && !overwriteExisting) {
        return { conflict: true };
      }
      const now = new Date().toISOString();
      const prev = keyBackupsMap.get(uid);
      const record = {
        version: data.version,
        alg: data.alg,
        iterations: Number(data.iterations),
        salt: data.salt,
        nonce: data.nonce,
        ciphertext: data.ciphertext,
        mac: data.mac,
        publicKey: data.publicKey ?? '',
        publicKeyFingerprint: data.publicKeyFingerprint ?? '',
        createdAt: prev?.createdAt ?? now,
        updatedAt: now,
      };
      keyBackupsMap.set(uid, record);
      return { conflict: false, backup: { ...record } };
    },
    async delete(uid) {
      keyBackupsMap.delete(uid);
    },
  };

  const pairingCodes = {
    async create({ code, uid, name, email, expiresAt }) {
      ensureUser(uid, email, name);
      const record = {
        code,
        uid,
        name: name ?? 'Thành viên',
        email: email ?? null,
        status: 'active',
        usedByUid: null,
        usedAt: null,
        createdAt: new Date().toISOString(),
        expiresAt: new Date(expiresAt).toISOString(),
      };
      pairingCodesMap.set(code, record);
      return { ...record };
    },
    async getByCode(code) {
      return pairingCodesMap.get(code) ? { ...pairingCodesMap.get(code) } : null;
    },
    async redeem(code, redeemerUid, redeemerEmail = null) {
      const record = pairingCodesMap.get(code);
      if (!record) return { status: 'NOT_FOUND' };
      if (record.status !== 'active') return { status: 'NOT_ACTIVE' };
      if (Date.now() >= new Date(record.expiresAt).getTime()) return { status: 'EXPIRED' };
      if (record.uid === redeemerUid) return { status: 'SELF_PAIR' };
      ensureUser(redeemerUid, redeemerEmail);
      record.status = 'used';
      record.usedByUid = redeemerUid;
      record.usedAt = new Date().toISOString();
      linkCircle(record.uid, redeemerUid);
      linkCircle(redeemerUid, record.uid);
      return { status: 'OK', pairing: { ...record } };
    },
    async delete(code) {
      pairingCodesMap.delete(code);
    },
  };

  const invitations = {
    async listForUser(uid, email) {
      const norm = email ? email.trim().toLowerCase() : null;
      return Array.from(invitationsMap.values())
        .filter(
          (i) =>
            i.senderUid === uid ||
            i.recipientUid === uid ||
            (norm && (i.toEmail ?? '').toLowerCase() === norm),
        )
        .sort((a, b) => a.createdAt.localeCompare(b.createdAt))
        .map((i) => ({ ...i }));
    },
    async getById(id) {
      return invitationsMap.get(id) ? { ...invitationsMap.get(id) } : null;
    },
    async create(inv) {
      const now = new Date().toISOString();
      const record = {
        id: inv.id,
        fromUid: inv.senderUid,
        senderUid: inv.senderUid,
        fromEmail: inv.fromEmail ?? null,
        fromName: inv.fromName ?? null,
        fromPhotoUrl: inv.fromPhotoUrl ?? null,
        toUid: inv.recipientUid ?? null,
        recipientUid: inv.recipientUid ?? null,
        toEmail: inv.toEmail ? inv.toEmail.trim().toLowerCase() : null,
        toPhotoUrl: inv.toPhotoUrl ?? null,
        relation: inv.relation ?? 'Người thân',
        avatarColor: inv.avatarColor ?? null,
        status: inv.status ?? 'pending',
        createdAt: now,
        updatedAt: now,
      };
      invitationsMap.set(record.id, record);
      return { ...record };
    },
    async updateStatus(id, status, actorUid) {
      const record = invitationsMap.get(id);
      if (!record) return null;
      record.status = status;
      if (!record.recipientUid && actorUid !== record.senderUid) {
        record.recipientUid = actorUid;
        record.toUid = actorUid;
      }
      record.updatedAt = new Date().toISOString();
      if (status === 'accepted' && record.senderUid && record.recipientUid) {
        const senderRel = record.relation ?? 'Người thân';
        const recipientRel = getReciprocalRelation(senderRel);
        await users.addCircleMember(record.senderUid, record.recipientUid, {
          bidirectional: false,
          relation: senderRel,
        });
        await users.addCircleMember(record.recipientUid, record.senderUid, {
          bidirectional: false,
          relation: recipientRel,
        });
      }
      return { ...record };
    },
    async delete(id) {
      invitationsMap.delete(id);
    },
  };

  const locations = {
    async upsert(uid, data) {
      ensureUser(uid, data.senderEmail ?? data.email ?? null);
      const keepPosForGuardian = Boolean(data.keepPosForGuardian && data.encryptedPos);
      const record = {
        uid,
        isSharing: Boolean(data.isSharing),
        encryptedPos: (data.isSharing || keepPosForGuardian) ? (data.encryptedPos ?? null) : null,
        isMocked: Boolean(data.isMocked),
        battery: data.battery ?? null,
        senderEmail: data.senderEmail ?? data.email ?? null,
        email: data.senderEmail ?? data.email ?? null,
        sessionKeyId: data.sessionKeyId ?? null,
        recipientKeys: (data.isSharing || keepPosForGuardian) ? (data.recipientKeys ?? null) : null,
        updatedAt: new Date().toISOString(),
      };
      locationsMap.set(uid, record);
      return { ...record };
    },
    async getByUid(uid, viewerUid = null) {
      const rec = locationsMap.get(uid);
      if (!rec) return null;
      const owner = usersMap.get(uid);
      const ghost = isGhostActive(owner);
      if (!viewerUid || viewerUid === uid) return { ...rec, isGhost: ghost, ghostUntil: ghost ? owner.ghostUntil : null };
      if (!isCircleMember(uid, viewerUid)) return null;
      if (ghost) return { ...rec, isSharing: false, isGhost: true, ghostUntil: owner.ghostUntil, encryptedPos: null, recipientKeys: null };
      const s = circleMemberSettings.get(`${uid}:${viewerUid}`) ?? {};
      const isGuardian = Boolean(s.guardianLocked);
      const canView = s.canViewLocation !== false || isGuardian;
      if (!canView || (!rec.isSharing && !isGuardian)) {
        return { ...rec, isSharing: false, isGhost: false, ghostUntil: null, encryptedPos: null, recipientKeys: null };
      }
      return { ...rec, isSharing: true, isGhost: false, ghostUntil: null };
    },
    async listAccessible(requesterUid) {
      return Array.from(locationsMap.values())
        .filter((l) => isCircleMember(l.uid, requesterUid))
        .map((l) => {
          const owner = usersMap.get(l.uid);
          const ghost = isGhostActive(owner);
          if (l.uid === requesterUid) return { ...l, isGhost: ghost, ghostUntil: ghost ? owner.ghostUntil : null };
          if (ghost) return { ...l, isSharing: false, isGhost: true, ghostUntil: owner.ghostUntil, encryptedPos: null, recipientKeys: null };
          const s = circleMemberSettings.get(`${l.uid}:${requesterUid}`) ?? {};
          const isGuardian = Boolean(s.guardianLocked);
          const canView = s.canViewLocation !== false || isGuardian;
          if (!canView || (!l.isSharing && !isGuardian)) {
            return { ...l, isSharing: false, isGhost: false, ghostUntil: null, encryptedPos: null, recipientKeys: null };
          }
          return { ...l, isSharing: true, isGhost: false, ghostUntil: null };
        });
    },
    async listAuthorizedViewerUids(ownerUid, { isSharing = true } = {}) {
      const ids = Array.from(circleMembers.get(ownerUid) ?? []);
      if (isGhostActive(usersMap.get(ownerUid))) {
        return { allowed: [], blocked: ids.filter((id) => id !== ownerUid) };
      }
      const allowed = [];
      const blocked = [];
      for (const memberUid of ids) {
        if (memberUid === ownerUid) continue;
        const s = circleMemberSettings.get(`${ownerUid}:${memberUid}`) ?? {};
        const isGuardian = Boolean(s.guardianLocked);
        const canView = s.canViewLocation !== false || isGuardian;
        if (canView && (isSharing || isGuardian)) {
          allowed.push(memberUid);
        } else {
          blocked.push(memberUid);
        }
      }
      return { allowed, blocked };
    },
  };

  const geofenceEvents = {
    async create(evt) {
      const record = {
        ...evt,
        recipientKeys: evt.recipientKeys ?? null,
        guardianUid: evt.guardianUid ?? null,
        zoneId: evt.zoneId ?? null,
        createdAt: new Date().toISOString(),
      };
      geofenceEventsList.unshift(record);
      return { ...record };
    },
    async listAccessible(requesterUid, limit = 20) {
      return geofenceEventsList
        .filter((g) => {
          if (g.senderUid === requesterUid) return true;
          if (!isCircleMember(g.senderUid, requesterUid)) return false;
          if (g.guardianUid && g.guardianUid !== requesterUid) return false;
          return true;
        })
        .slice(0, limit)
        .map((g) => ({ ...g }));
    },
  };

  const safeZones = {
    async listForGuardian(uid) {
      return Array.from(safeZonesMap.values())
        .filter((z) => z.guardianUid === uid && isCircleMember(uid, z.targetUid))
        .map((z) => ({ ...z }));
    },
    async listForTarget(uid) {
      return Array.from(safeZonesMap.values())
        .filter((z) => z.targetUid === uid && z.isActive && isCircleMember(uid, z.guardianUid))
        .map((z) => ({ ...z }));
    },
    async getById(zoneId) {
      return safeZonesMap.get(zoneId) ? { ...safeZonesMap.get(zoneId) } : null;
    },
    async upsert(zone) {
      const now = new Date().toISOString();
      const record = {
        ...zone,
        zoneType: zone.zoneType ?? 'custom',
        cooldownMinutes: Number(zone.cooldownMinutes ?? 5),
        maxOutsideMinutes: Math.max(0, Number(zone.maxOutsideMinutes ?? 0)),
        isActive: zone.isActive ?? true,
        createdAt: zone.createdAt ?? now,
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
        maxOutsideMinutes:
          patch.maxOutsideMinutes !== undefined
            ? Math.max(0, Number(patch.maxOutsideMinutes))
            : (zone.maxOutsideMinutes ?? 0),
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
      const now = new Date().toISOString();
      const record = {
        sosId: evt.sosId,
        senderUid: evt.senderUid,
        senderName: evt.senderName,
        senderEmail: evt.senderEmail ?? null,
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
      return Array.from(sosEventsMap.values())
        .filter((s) => isCircleMember(s.senderUid, requesterUid))
        .sort((a, b) => b.createdAt.localeCompare(a.createdAt))
        .map((s) => ({ ...s }));
    },
    async listAllMetadata({ status = null, limit = 50 } = {}) {
      const safeLimit = Math.min(200, Math.max(1, Number(limit) || 50));
      return Array.from(sosEventsMap.values())
        .filter((s) => (!status ? true : s.status === status))
        .sort((a, b) => b.createdAt.localeCompare(a.createdAt))
        .slice(0, safeLimit)
        .map((s) => {
          const chain = evidenceLedgerMap.get(s.sosId) ?? [];
          const evidenceCount = chain.length;
          return {
            sosId: s.sosId,
            senderUid: s.senderUid,
            senderName: s.senderName,
            status: s.status,
            triggerSource: s.triggerSource ?? 'manual',
            hasAudio: Boolean(s.encryptedAudio),
            audioDurationSec: s.audioDurationSec ?? null,
            evidenceCount,
            evidenceChainStatus: evidenceCount > 0 ? 'signed' : 'unsigned',
            createdAt: s.createdAt,
            updatedAt: s.updatedAt,
            resolvedAt: s.resolvedAt ?? null,
          };
        });
    },
    async ackResponder(sosId, { responderUid, responderName = null }) {
      if (!sosRespondersMap.has(sosId)) sosRespondersMap.set(sosId, new Map());
      const byUid = sosRespondersMap.get(sosId);
      const now = new Date().toISOString();
      const prev = byUid.get(responderUid);
      const record = {
        sosId,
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
      return Array.from(sosRespondersMap.get(sosId)?.values() ?? [])
        .sort((a, b) => a.createdAt.localeCompare(b.createdAt))
        .map((r) => ({ ...r }));
    },
    async countActive() {
      let count = 0;
      for (const s of sosEventsMap.values()) {
        if (s.status === 'active') count += 1;
      }
      return count;
    },
  };

  const journeys = {
    async create(j) {
      const now = new Date().toISOString();
      const storedDestinationName = j.encryptedDestination ? null : (j.destinationName ?? null);
      const record = {
        id: j.journeyId,
        journeyId: j.journeyId,
        userId: j.userId,
        destinationName: storedDestinationName,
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
      journeysMap.set(record.journeyId, record);
      return structuredClone(record);
    },
    async getById(journeyId) {
      return journeysMap.get(journeyId) ? structuredClone(journeysMap.get(journeyId)) : null;
    },
    async getByShareCodeHash(codeHash, callerUid = null) {
      const matches = Array.from(journeysMap.values())
        .filter((j) => j.shareCodeHash === codeHash)
        .sort((a, b) => b.createdAt.localeCompare(a.createdAt));
      if (!matches.length) return null;
      if (callerUid) {
        const authorizedMatches = matches.filter((j) => isCircleMember(j.userId, callerUid));
        if (authorizedMatches.length > 0) {
          const activeAuthorized = authorizedMatches.find(
            (j) => !j.expiresAt || Date.now() < new Date(j.expiresAt).getTime(),
          );
          const chosen = activeAuthorized ?? authorizedMatches[0];
          const isExpired = Boolean(
            chosen.expiresAt && Date.now() >= new Date(chosen.expiresAt).getTime(),
          );
          return { journey: structuredClone(chosen), isExpired, authorized: true };
        }
        const first = matches[0];
        const isExpired = Boolean(
          first.expiresAt && Date.now() >= new Date(first.expiresAt).getTime(),
        );
        return { journey: structuredClone(first), isExpired, authorized: false };
      }
      const latest = matches[0];
      const isExpired = Boolean(
        latest.expiresAt && Date.now() >= new Date(latest.expiresAt).getTime(),
      );
      return { journey: structuredClone(latest), isExpired };
    },
    async getPublicGuestViewByCodeHash(codeHash) {
      const matches = Array.from(journeysMap.values())
        .filter((j) => j.shareCodeHash === codeHash)
        .sort((a, b) => b.createdAt.localeCompare(a.createdAt));
      if (!matches.length) return null;
      const latest = matches[0];
      const isExpired = Boolean(
        latest.expiresAt && Date.now() >= new Date(latest.expiresAt).getTime(),
      );
      const owner = usersMap.get(latest.userId) ?? null;
      const ownerLoc = locationsMap.get(latest.userId) ?? null;
      const hasActiveSos = Array.from(sosEventsMap.values()).some(
        (s) => s.senderUid === latest.userId && s.status === 'active',
      );
      return {
        journey: structuredClone(latest),
        ownerDisplayName: owner?.displayName ?? null,
        batteryLevel: ownerLoc?.battery ?? ownerLoc?.batteryLevel ?? null,
        hasActiveSos,
        isExpired,
      };
    },
    async listActiveSharedByUserId(userId) {
      return Array.from(journeysMap.values())
        .filter(
          (j) =>
            j.userId === userId &&
            j.status === 'active' &&
            Boolean(j.shareCodeHash) &&
            (!j.expiresAt || Date.now() < new Date(j.expiresAt).getTime()),
        )
        .map((j) => structuredClone(j));
    },
    async update(journeyId, patch) {
      const record = journeysMap.get(journeyId);
      if (!record) return null;
      for (const [k, v] of Object.entries(patch ?? {})) {
        if (v !== undefined) {
          if (k === 'expiresAt') {
            record.expiresAt = v ? new Date(v).toISOString() : null;
          } else if (k === 'recipientKeys') {
            record.recipientKeys = v ? structuredClone(v) : null;
          } else {
            record[k] = v;
          }
        }
      }
      record.updatedAt = new Date().toISOString();
      if (patch.status === 'completed') record.completedAt = record.updatedAt;
      if (patch.status === 'cancelled') record.cancelledAt = record.updatedAt;
      return structuredClone(record);
    },
    async listAccessible(requesterUid) {
      return Array.from(journeysMap.values())
        .filter((j) => isCircleMember(j.userId, requesterUid))
        .map((j) => ({ ...j }));
    },
  };

  const chats = {
    async getById(chatId) {
      return chatsMap.get(chatId) ? structuredClone(chatsMap.get(chatId)) : null;
    },
    async isMember(chatId, uid) {
      const c = chatsMap.get(chatId);
      return Boolean(c && c.members.includes(uid));
    },
    async upsertChat(chatId, members, { typing, hasTyping = false } = {}) {
      let c = chatsMap.get(chatId);
      if (!c) {
        c = {
          chatId,
          members: [...members].sort(),
          typing: hasTyping ? (typing ?? null) : null,
          lastRead: null,
          updatedAt: new Date().toISOString(),
        };
        chatsMap.set(chatId, c);
      } else {
        if (hasTyping) c.typing = typing ?? null;
        c.updatedAt = new Date().toISOString();
      }
      return structuredClone(c);
    },
    async listMessages(chatId) {
      const map = messagesMap.get(chatId);
      if (!map) return [];
      return Array.from(map.values())
        .sort((a, b) => a.createdAt.localeCompare(b.createdAt))
        .map((m) => structuredClone(m));
    },
    async getMessage(chatId, msgId) {
      const m = messagesMap.get(chatId)?.get(msgId);
      return m ? structuredClone(m) : null;
    },
    async createMessage(chatId, msg) {
      if (!messagesMap.has(chatId)) messagesMap.set(chatId, new Map());
      const record = {
        id: msg.id,
        chatId,
        senderUid: msg.senderUid,
        senderId: msg.senderId ?? msg.senderUid,
        senderName: msg.senderName ?? 'Thành viên',
        senderEmail: msg.senderEmail ?? null,
        senderPhotoUrl: msg.senderPhotoUrl ?? null,
        type: msg.type ?? 'text',
        ciphertextBase64: msg.ciphertextBase64,
        nonceBase64: msg.nonceBase64,
        macBase64: msg.macBase64,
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
      if (readByUid && !record.readBy.includes(readByUid)) {
        record.readBy.push(readByUid);
      }
      if (status) record.status = status;
      if (status === 'delivered' && !record.deliveredAt) {
        record.deliveredAt = new Date().toISOString();
      }
      if (status === 'read') {
        record.readAt = new Date().toISOString();
      }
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
      const now = new Date().toISOString();
      for (const existing of callsMap.values()) {
        if (existing.callerUid === call.callerUid && existing.status === 'ringing') {
          existing.status = 'ended';
          existing.endedAt = now;
        }
      }
      const record = {
        callId: call.callId,
        callerUid: call.callerUid,
        callerName: call.callerName,
        callerPhotoUrl: call.callerPhotoUrl ?? null,
        receiverUid: call.receiverUid,
        receiverName: call.receiverName,
        receiverPhotoUrl: call.receiverPhotoUrl ?? null,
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
        if (['ended', 'rejected', 'busy'].includes(patch.status) && !record.endedAt) {
          record.endedAt = now;
        }
      }
      if (patch.sdpOffer !== undefined) record.sdpOffer = patch.sdpOffer;
      if (patch.sdpAnswer !== undefined) record.sdpAnswer = patch.sdpAnswer;
      if (patch.appendCallerCandidate) record.callerCandidates.push(patch.appendCallerCandidate);
      if (patch.appendReceiverCandidate) {
        record.receiverCandidates.push(patch.appendReceiverCandidate);
      }
      return structuredClone(record);
    },
    async listIncoming(receiverUid) {
      return Array.from(callsMap.values())
        .filter((c) => c.receiverUid === receiverUid && c.status === 'ringing')
        .sort((a, b) => b.createdAt.localeCompare(a.createdAt))
        .map((c) => structuredClone(c));
    },
    async listOutgoing(callerUid) {
      return Array.from(callsMap.values())
        .filter(
          (c) => c.callerUid === callerUid && !['ended', 'rejected', 'busy'].includes(c.status),
        )
        .sort((a, b) => b.createdAt.localeCompare(a.createdAt))
        .map((c) => structuredClone(c));
    },
    async delete(callId) {
      callsMap.delete(callId);
    },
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
      const preservedStatus =
        prev && (prev.status === 'wipe_pending' || prev.status === 'revoked')
          ? prev.status
          : (data.status ?? prev?.status ?? 'active');
      const raspFlags =
        data.raspFlags && typeof data.raspFlags === 'object'
          ? structuredClone(data.raspFlags)
          : (prev?.raspFlags ?? {});
      const record = {
        deviceId: data.deviceId,
        uid: data.uid,
        deviceName: data.deviceName ?? prev?.deviceName ?? null,
        platform: data.platform ?? prev?.platform ?? 'android',
        appVersion: data.appVersion ?? prev?.appVersion ?? null,
        publicKeyFingerprint:
          data.publicKeyFingerprint ?? prev?.publicKeyFingerprint ?? null,
        signingPublicKeySpki:
          data.signingPublicKeySpki ?? prev?.signingPublicKeySpki ?? null,
        signingKeyFingerprint:
          data.signingKeyFingerprint ?? prev?.signingKeyFingerprint ?? null,
        isRooted: Boolean(data.isRooted || raspFlags.rooted),
        raspFlags,
        status: preservedStatus,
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
      return Array.from(devicesMap.values())
        .filter((d) => d.uid === uid)
        .sort((a, b) => b.lastSeenAt.localeCompare(a.lastSeenAt))
        .map((d) => structuredClone(d));
    },
    async listAll({ limit = 200 } = {}) {
      const safeLimit = Math.min(500, Math.max(1, Number(limit) || 200));
      const allCommands = Array.from(remoteCommandsMap.values()).sort((a, b) =>
        b.createdAt.localeCompare(a.createdAt),
      );
      return Array.from(devicesMap.values())
        .sort((a, b) => b.lastSeenAt.localeCompare(a.lastSeenAt))
        .slice(0, safeLimit)
        .map((d) => {
          const owner = usersMap.get(d.uid);
          const lastCmd =
            allCommands.find(
              (c) =>
                c.targetUid === d.uid &&
                (!c.targetDeviceId || c.targetDeviceId === d.deviceId),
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
      const now = new Date().toISOString();
      for (const rec of devicesMap.values()) {
        if (rec.uid !== uid) continue;
        if (targetDeviceId && rec.deviceId !== targetDeviceId) continue;
        rec.status = status;
        rec.lastSeenAt = now;
        updated.push(structuredClone(rec));
      }
      return updated;
    },
    async getStats() {
      let totalDevices = 0;
      let rootedOrFlaggedDevices = 0;
      for (const d of devicesMap.values()) {
        totalDevices += 1;
        if (hasRaspAlert(d)) rootedOrFlaggedDevices += 1;
      }
      return { totalDevices, rootedOrFlaggedDevices };
    },
  };

  const securityEvents = {
    async create(evt) {
      const record = {
        eventId: evt.eventId,
        uid: evt.uid ?? null,
        deviceId: evt.deviceId ?? null,
        eventType: evt.eventType,
        severity: evt.severity,
        ipAddress: evt.ipAddress ?? null,
        metadata:
          evt.metadata && typeof evt.metadata === 'object'
            ? structuredClone(evt.metadata)
            : {},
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
        if (e.severity in bySeverity) {
          bySeverity[e.severity] += 1;
        } else {
          bySeverity[e.severity] = (bySeverity[e.severity] ?? 0) + 1;
        }
        byType[e.eventType] = (byType[e.eventType] ?? 0) + 1;
      }
      return { total, bySeverity, byType };
    },
  };

  const remoteCommands = {
    async create(cmd) {
      ensureUser(cmd.targetUid);
      const record = {
        commandId: cmd.commandId,
        targetUid: cmd.targetUid,
        targetDeviceId: cmd.targetDeviceId ?? null,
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
      return Array.from(remoteCommandsMap.values())
        .filter((c) => {
          if (c.targetUid !== targetUid) return false;
          if (c.status !== 'pending' && c.status !== 'delivered') return false;
          if (deviceId && c.targetDeviceId && c.targetDeviceId !== deviceId) return false;
          return true;
        })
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

  const deadManSwitches = {
    async create(input) {
      const now = new Date().toISOString();
      // Cancel any existing armed timer for this user (at most 1 armed timer per user)
      for (const existing of deadManSwitchesMap.values()) {
        if (existing.userId === input.userId && existing.status === 'armed') {
          existing.status = 'cancelled';
          existing.updatedAt = now;
          existing.resolvedAt = now;
        }
      }
      const record = {
        id: input.id,
        userId: input.userId,
        status: 'armed',
        durationSec: Number(input.durationSec),
        gracePeriodSec: Number(input.gracePeriodSec ?? 60),
        expiresAt: new Date(input.expiresAt).toISOString(),
        encryptedLocation: input.encryptedLocation ?? null,
        encryptedNote: input.encryptedNote ?? null,
        recipientKeys: input.recipientKeys ? structuredClone(input.recipientKeys) : {},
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
      const matches = Array.from(deadManSwitchesMap.values())
        .filter((r) => r.userId === userId && r.status === 'armed')
        .sort((a, b) => b.createdAt.localeCompare(a.createdAt));
      return matches.length ? structuredClone(matches[0]) : null;
    },
    async updateHeartbeat(id, userId, { encryptedLocation, encryptedNote, recipientKeys }) {
      const rec = deadManSwitchesMap.get(id);
      if (!rec) return null;
      if (rec.userId !== userId) return { forbidden: true };
      if (rec.status !== 'armed') return { notArmed: true, record: structuredClone(rec) };
      if (encryptedLocation !== undefined) rec.encryptedLocation = encryptedLocation;
      if (encryptedNote !== undefined) rec.encryptedNote = encryptedNote;
      if (recipientKeys !== undefined && recipientKeys !== null) {
        rec.recipientKeys = structuredClone(recipientKeys);
      }
      rec.updatedAt = new Date().toISOString();
      return structuredClone(rec);
    },
    async extend(id, userId, addSeconds) {
      const rec = deadManSwitchesMap.get(id);
      if (!rec) return null;
      if (rec.userId !== userId) return { forbidden: true };
      if (rec.status !== 'armed') return { notArmed: true, record: structuredClone(rec) };
      const baseMs = Math.max(Date.now(), new Date(rec.expiresAt).getTime());
      rec.expiresAt = new Date(baseMs + Number(addSeconds) * 1000).toISOString();
      rec.durationSec = Number(rec.durationSec) + Number(addSeconds);
      rec.updatedAt = new Date().toISOString();
      return structuredClone(rec);
    },
    async markCheckedIn(id, userId) {
      const rec = deadManSwitchesMap.get(id);
      if (!rec) return null;
      if (rec.userId !== userId) return { forbidden: true };
      if (rec.status !== 'armed') return { notArmed: true, record: structuredClone(rec) };
      const now = new Date().toISOString();
      rec.status = 'checked_in';
      rec.updatedAt = now;
      rec.resolvedAt = now;
      return structuredClone(rec);
    },
    async markCancelled(id, userId) {
      const rec = deadManSwitchesMap.get(id);
      if (!rec) return null;
      if (rec.userId !== userId) return { forbidden: true };
      if (rec.status !== 'armed') return { notArmed: true, record: structuredClone(rec) };
      const now = new Date().toISOString();
      rec.status = 'cancelled';
      rec.updatedAt = now;
      rec.resolvedAt = now;
      return structuredClone(rec);
    },
    async claimAndTrigger(id, sosId) {
      const rec = deadManSwitchesMap.get(id);
      if (!rec || rec.status !== 'armed') return null;
      const now = new Date().toISOString();
      rec.status = 'triggered';
      rec.triggeredSosId = sosId;
      rec.updatedAt = now;
      rec.resolvedAt = now;
      return structuredClone(rec);
    },
    async listExpiredArmed({ now = new Date(), limit = 100 } = {}) {
      const nowMs = now instanceof Date ? now.getTime() : new Date(now).getTime();
      return Array.from(deadManSwitchesMap.values())
        .filter((r) => r.status === 'armed' && new Date(r.expiresAt).getTime() <= nowMs)
        .sort((a, b) => a.expiresAt.localeCompare(b.expiresAt))
        .slice(0, limit)
        .map((r) => structuredClone(r));
    },
  };

  // Append-Only SOS Evidence Ledger (KHÔNG cung cấp update hay delete)
  const evidenceLedger = {
    async append(entry) {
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
          ? new Date(entry.createdAt).toISOString()
          : new Date().toISOString(),
      };
      list.push(record);
      list.sort((a, b) => a.seq - b.seq);
      evidenceLedgerMap.set(entry.sosId, list);
      return structuredClone(record);
    },
    async listBySosId(sosId) {
      const list = evidenceLedgerMap.get(sosId) ?? [];
      return list
        .slice()
        .sort((a, b) => a.seq - b.seq)
        .map((item) => structuredClone(item));
    },
    async getLatestBySosId(sosId) {
      const list = evidenceLedgerMap.get(sosId) ?? [];
      if (list.length === 0) return null;
      const sorted = list.slice().sort((a, b) => b.seq - a.seq);
      return structuredClone(sorted[0]);
    },
    async getSummaryBySosIds(sosIds = []) {
      const out = {};
      for (const sosId of sosIds) {
        const list = evidenceLedgerMap.get(sosId) ?? [];
        out[sosId] = {
          evidenceCount: list.length,
          evidenceChainStatus: list.length > 0 ? 'signed' : 'unsigned',
        };
      }
      return out;
    },
  };

  const toPublicRiskView = (r) => ({
    id: r.id,
    category: r.category,
    severity: r.severity,
    title: r.title,
    description: r.description,
    lat: r.lat,
    lng: r.lng,
    radiusMeters: r.radiusMeters,
    expiresAt: r.expiresAt,
    createdAt: r.createdAt,
  });

  const communityRisks = {
    async create(input) {
      ensureUser(input.reporterUid);
      const now = new Date().toISOString();
      const record = {
        id: input.id,
        reporterUid: input.reporterUid,
        category: input.category,
        severity: input.severity ?? 'MEDIUM',
        title: input.title,
        description: input.description ?? '',
        lat: Number(input.lat),
        lng: Number(input.lng),
        radiusMeters: Number(input.radiusMeters ?? 250),
        status: 'pending',
        reviewedBy: null,
        reviewNote: null,
        reviewedAt: null,
        expiresAt: new Date(input.expiresAt).toISOString(),
        createdAt: now,
        updatedAt: now,
      };
      communityRisksMap.set(record.id, record);
      return structuredClone(record);
    },
    async getById(id) {
      const rec = communityRisksMap.get(id);
      return rec ? structuredClone(rec) : null;
    },
    async listApprovedActive({
      minLat = null,
      maxLat = null,
      minLng = null,
      maxLng = null,
      limit = 200,
    } = {}) {
      const nowMs = Date.now();
      const safeLimit = Math.min(500, Math.max(1, Number(limit) || 200));
      return Array.from(communityRisksMap.values())
        .filter((r) => r.status === 'approved' && new Date(r.expiresAt).getTime() > nowMs)
        .filter((r) => (minLat === null ? true : r.lat >= Number(minLat)))
        .filter((r) => (maxLat === null ? true : r.lat <= Number(maxLat)))
        .filter((r) => (minLng === null ? true : r.lng >= Number(minLng)))
        .filter((r) => (maxLng === null ? true : r.lng <= Number(maxLng)))
        .sort((a, b) => b.createdAt.localeCompare(a.createdAt))
        .slice(0, safeLimit)
        .map(toPublicRiskView);
    },
    async listByReporter(uid, { limit = 100 } = {}) {
      const safeLimit = Math.min(200, Math.max(1, Number(limit) || 100));
      return Array.from(communityRisksMap.values())
        .filter((r) => r.reporterUid === uid)
        .sort((a, b) => b.createdAt.localeCompare(a.createdAt))
        .slice(0, safeLimit)
        .map((r) => structuredClone(r));
    },
    async listForAdmin({ status = null, category = null, limit = 200 } = {}) {
      const safeLimit = Math.min(500, Math.max(1, Number(limit) || 200));
      return Array.from(communityRisksMap.values())
        .filter((r) => (!status || status === 'all' ? true : r.status === status))
        .filter((r) => (!category || category === 'all' ? true : r.category === category))
        .sort((a, b) => {
          if (a.status === 'pending' && b.status !== 'pending') return -1;
          if (a.status !== 'pending' && b.status === 'pending') return 1;
          return b.createdAt.localeCompare(a.createdAt);
        })
        .slice(0, safeLimit)
        .map((r) => structuredClone(r));
    },
    async reviewReport({ id, status, reviewedBy, reviewNote = null }) {
      const rec = communityRisksMap.get(id);
      if (!rec) return null;
      const now = new Date().toISOString();
      rec.status = status;
      rec.reviewedBy = reviewedBy;
      rec.reviewNote = reviewNote ?? null;
      rec.reviewedAt = now;
      rec.updatedAt = now;
      return structuredClone(rec);
    },
  };

  const buzzes = {
    async create(buzz) {
      const record = { ...buzz, createdAt: new Date().toISOString() };
      buzzesList.unshift(record);
      return { ...record };
    },
    async listForRecipient(recipientUid, limit = 20) {
      return buzzesList.filter((b) => b.recipientUid === recipientUid).slice(0, limit).map((b) => ({ ...b }));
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
