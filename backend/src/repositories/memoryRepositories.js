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
        photoUrl: payload.photoUrl ?? prev?.photoUrl ?? null,
        publicKey: payload.publicKey ?? prev?.publicKey ?? null,
        fingerprint:
          payload.fingerprint ?? payload.publicKeyFingerprint ?? prev?.fingerprint ?? null,
        publicKeyFingerprint:
          payload.publicKeyFingerprint ?? payload.fingerprint ?? prev?.publicKeyFingerprint ?? null,
        keystoreProtected:
          payload.keystoreProtected !== undefined
            ? Boolean(payload.keystoreProtected)
            : (prev?.keystoreProtected ?? true),
        createdAt: prev?.createdAt ?? now,
        updatedAt: now,
      };
      usersMap.set(uid, next);
      return users.getByUid(uid);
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
            outgoingGuardianStatus: peer.guardianStatus ?? 'none',
            outgoingGuardianLocked: Boolean(peer.guardianLocked),
          };
        });
    },
    async isCircleMember(ownerUid, candidateUid) {
      return isCircleMember(ownerUid, candidateUid);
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
        if (!peerCur.relation || peerCur.relation === 'Người thân' || peerCur.relation === settings.relation) {
          circleMemberSettings.set(peerKey, {
            ...peerCur,
            relation: getReciprocalRelation(settings.relation),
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
      circleMemberSettings.set(tKey, {
        ...tCur,
        guardianStatus: 'none',
        guardianLocked: false,
        guardianRequestedBy: null,
      });
      circleMemberSettings.set(gKey, { ...gCur, isGuardian: false });
      return { guardianUid, targetUid, guardianStatus: 'none', guardianLocked: false };
    },
    async removeCircleMember(userUid, memberUid) {
      const existing = await users.getCircleMemberSettings(userUid, memberUid);
      if (existing?.guardianLocked) {
        return { forbidden: true, reason: 'GUARDIAN_LOCKED' };
      }
      circleMembers.get(userUid)?.delete(memberUid);
      circleMembers.get(memberUid)?.delete(userUid);
      return { ok: true };
    },
    async saveFcmToken(uid, fcmToken) {
      ensureUser(uid);
      fcmTokensMap.set(uid, { fcmToken, updatedAt: new Date().toISOString() });
    },
    async getFcmToken(uid) {
      return fcmTokensMap.get(uid) ?? null;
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
      if (!viewerUid || viewerUid === uid) return { ...rec };
      if (!isCircleMember(uid, viewerUid)) return null;
      const s = circleMemberSettings.get(`${uid}:${viewerUid}`) ?? {};
      const isGuardian = Boolean(s.guardianLocked);
      const canView = s.canViewLocation !== false || isGuardian;
      if (!canView || (!rec.isSharing && !isGuardian)) {
        return { ...rec, isSharing: false, encryptedPos: null, recipientKeys: null };
      }
      return { ...rec, isSharing: true };
    },
    async listAccessible(requesterUid) {
      return Array.from(locationsMap.values())
        .filter((l) => isCircleMember(l.uid, requesterUid))
        .map((l) => {
          if (l.uid === requesterUid) return { ...l };
          const s = circleMemberSettings.get(`${l.uid}:${requesterUid}`) ?? {};
          const isGuardian = Boolean(s.guardianLocked);
          const canView = s.canViewLocation !== false || isGuardian;
          if (!canView || (!l.isSharing && !isGuardian)) {
            return { ...l, isSharing: false, encryptedPos: null, recipientKeys: null };
          }
          return { ...l, isSharing: true };
        });
    },
    async listAuthorizedViewerUids(ownerUid, { isSharing = true } = {}) {
      const ids = Array.from(circleMembers.get(ownerUid) ?? []);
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
    async updateStatus(sosId, status) {
      const record = sosEventsMap.get(sosId);
      if (!record) return null;
      const now = new Date().toISOString();
      record.status = status;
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
  };

  const journeys = {
    async create(j) {
      const now = new Date().toISOString();
      const record = {
        id: j.journeyId,
        journeyId: j.journeyId,
        userId: j.userId,
        destinationName: j.destinationName ?? null,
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
        cancelReason: null,
        createdAt: now,
        updatedAt: now,
        completedAt: null,
        cancelledAt: null,
      };
      journeysMap.set(record.journeyId, record);
      return { ...record };
    },
    async getById(journeyId) {
      return journeysMap.get(journeyId) ? { ...journeysMap.get(journeyId) } : null;
    },
    async update(journeyId, patch) {
      const record = journeysMap.get(journeyId);
      if (!record) return null;
      Object.assign(record, patch, { updatedAt: new Date().toISOString() });
      if (patch.status === 'completed') record.completedAt = record.updatedAt;
      if (patch.status === 'cancelled') record.cancelledAt = record.updatedAt;
      return { ...record };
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
