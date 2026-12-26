import { publicBreak } from '../services/locationBreak.js';
import crypto from 'node:crypto';
import {
  AGE_GROUPS,
  BIRTH_DATE_STATUSES,
  canViewerAccessRoutineLocation,
  evaluateGuardianBirthDateConfirmation,
  evaluateGuardianshipEstablishment,
  evaluateMemberGuardianPolicy,
  evaluateOwnerLocationPrivacyChange,
} from '../services/familyGuardianPolicy.js';
import {
  circleRelationFor,
  computeDrillCadence,
  defaultRelationForRole,
  isGhostUntilActive,
  toIsoOrNull,
} from './familyShared.js';

/**
 * Repository gia đình in-memory (test) — cùng interface và ngữ nghĩa với
 * bản PostgreSQL Schema V2: thành viên active/removed, ghost chỉ phụ huynh,
 * việc nhà theo occurrence, cảnh báo chống trùng theo dedupeKey.
 */
export function createMemoryFamiliesRepo({
  usersMap,
  locationsMap,
  safeZonesMap,
  ensureUser,
  nowProvider = () => new Date(),
}) {
  const familiesMap = new Map();
  const membersMap = new Map(); // `${familyId}:${uid}` -> member
  const inviteCodesMap = new Map();
  const emailInvitesMap = new Map(); // invitationId -> record
  const alertsList = [];
  const tasksMap = new Map(); // occurrenceId -> task (API shape)
  const protectionHealthMap = new Map(); // uid -> snapshot
  const disasterSessionsMap = new Map(); // sessionId -> session
  const disasterCheckinsMap = new Map(); // `${sessionId}:${userUid}` -> checkin
  const elderCheckinsMap = new Map(); // `${familyId}:${elderUid}:${date}` -> checkin
  const drillsMap = new Map(); // drillId -> drill
  const drillReceiptsMap = new Map(); // `${drillId}:${userUid}` -> receipt

  const key = (familyId, uid) => `${familyId}:${uid}`;
  const rawMembers = (familyId) => [...membersMap.values()]
    .filter((m) => m.familyId === familyId && m.status === 'active')
    .sort((a, b) => a.joinedAt.localeCompare(b.joinedAt) || a.uid.localeCompare(b.uid));

  const publicMember = (m, familyMembers = null) => {
    if (!m) return null;
    const u = usersMap.get(m.uid) ?? {};
    const loc = locationsMap.get(m.uid) ?? null;
    const allPeers = familyMembers ?? rawMembers(m.familyId);
    const guardianPolicy = evaluateMemberGuardianPolicy({
      member: m,
      user: u,
      familyMembers: allPeers,
      now: nowProvider(),
    });
    const agedOutChild =
      m.role === 'child' && guardianPolicy.ageGroup === AGE_GROUPS.INDEPENDENT;
    return {
      ...publicBreak(m.locationBreak, nowProvider()),
      uid: m.uid,
      displayName: u.displayName ?? 'Người dùng',
      email: u.email ?? '',
      photoUrl: u.photoUrl ?? null,
      role: m.role,
      dbRole: m.dbRole,
      relation: m.relation,
      guardianUid: agedOutChild ? null : (m.guardianUid ?? null),
      guardianStatus: agedOutChild ? 'none' : (m.guardianStatus ?? 'none'),
      guardianLocked: guardianPolicy.effectiveGuardianLocked,
      canViewLocation: m.canViewLocation !== false,
      emergencyOnlySharing: guardianPolicy.emergencyOnlySharing,
      alertEnabled: m.alertEnabled !== false,
      isGhost: isGhostUntilActive(m.ghostUntil),
      ghostUntil: isGhostUntilActive(m.ghostUntil) ? m.ghostUntil : null,
      joinedAt: m.joinedAt,
      signalThresholdMinutes: Number(loc?.signalTimeoutMinutes ?? 30),
      signalLostSince: loc?.signalLostSince ?? null,
      ageGroup: guardianPolicy.ageGroup,
      guardianPolicy,
    };
  };

  const publicFamily = (family, viewerUid = null) => {
    if (!family || family.isActive === false) return null;
    const members = rawMembers(family.id);
    const mine = viewerUid ? members.find((m) => m.uid === viewerUid) : null;
    return {
      id: family.id,
      name: family.name,
      description: family.description ?? '',
      createdBy: family.createdBy,
      chatId: `chat_${family.id}`,
      signalLostThresholdMinutes: 10,
      defaultAlertScope: 'both',
      createdAt: family.createdAt,
      updatedAt: family.updatedAt,
      myRole: mine?.role ?? null,
      members: members.map((m) => publicMember(m, members)),
    };
  };

  const newMember = (familyId, uid, role, relation, dbRole = null) => ({
    familyId,
    uid,
    role,
    dbRole: dbRole ?? (role === 'parent' ? 'parent' : role === 'elder' ? 'elder' : 'child'),
    relation: relation || defaultRelationForRole(role),
    guardianUid: null,
    guardianStatus: 'none',
    guardianLocked: false,
    canViewLocation: true,
    emergencyOnlySharing: false,
    alertEnabled: true,
    ghostUntil: null,
    status: 'active',
    joinedAt: new Date().toISOString(),
  });

  const repo = {
    async readLocationBreak(id, uid) {
      return membersMap.get(key(id, uid))?.locationBreak ?? {};
    },
    async saveLocationBreak(id, uid, old, next) {
      const member = membersMap.get(key(id, uid));
      if (!member || JSON.stringify(member.locationBreak ?? {}) !== JSON.stringify(old)) return false;
      member.locationBreak = next;
      return true;
    },

    async ensureSchema() { return true; },

    async createFamily({ id, name, createdBy, relation = null }) {
      ensureUser(createdBy);
      const now = new Date().toISOString();
      const family = { id, name, createdBy, description: '', isActive: true, createdAt: now, updatedAt: now };
      familiesMap.set(id, family);
      membersMap.set(key(id, createdBy), newMember(id, createdBy, 'parent', relation, 'head'));
      return publicFamily(family, createdBy);
    },

    async getFamily(familyId, viewerUid = null) {
      return publicFamily(familiesMap.get(familyId) ?? null, viewerUid);
    },

    async listForUser(uid) {
      return [...familiesMap.values()]
        .filter((f) => f.isActive !== false
          && membersMap.get(key(f.id, uid))?.status === 'active')
        .sort((a, b) => a.createdAt.localeCompare(b.createdAt))
        .map((f) => publicFamily(f, uid));
    },

    async getMember(familyId, uid) {
      const m = membersMap.get(key(familyId, uid));
      return m && m.status === 'active' ? publicMember(m) : null;
    },

    async listMembers(familyId) {
      const members = rawMembers(familyId);
      return members.map((m) => publicMember(m, members));
    },

    async addMember({ familyId, uid, role, relation = null }) {
      const family = familiesMap.get(familyId);
      if (!family || family.isActive === false) return null;
      const existing = membersMap.get(key(familyId, uid));
      if (existing && existing.status === 'active') return { conflict: true };
      ensureUser(uid);
      const member = newMember(familyId, uid, role, relation);
      membersMap.set(key(familyId, uid), member);
      return publicMember(member);
    },

    async updateMember(familyId, uid, { role, relation } = {}) {
      const m = membersMap.get(key(familyId, uid));
      if (!m || m.status !== 'active') return null;
      if (role !== undefined) {
        m.role = role;
        m.dbRole = role === 'parent'
          ? (m.dbRole === 'head' ? 'head' : 'parent')
          : role === 'elder'
            ? 'elder'
            : 'child';
        if (role === 'child' || role === 'elder') m.ghostUntil = null;
        if (role === 'parent') {
          m.guardianLocked = false;
          m.guardianUid = null;
          m.guardianStatus = 'none';
        }
      }
      if (relation !== undefined) m.relation = relation || defaultRelationForRole(m.role);
      return publicMember(m);
    },

    async removeMember(familyId, uid) {
      const m = membersMap.get(key(familyId, uid));
      if (!m || m.status !== 'active') return null;
      const pub = publicMember(m);
      if (pub.guardianLocked) return { forbidden: true, reason: 'GUARDIAN_LOCKED', member: pub };
      m.guardianLocked = false;
      m.status = 'removed';
      m.ghostUntil = null;
      let familyDeleted = false;
      if (rawMembers(familyId).length === 0) {
        familiesMap.delete(familyId);
        for (const [code, inv] of inviteCodesMap.entries()) {
          if (inv.familyId === familyId) inviteCodesMap.delete(code);
        }
        for (const [taskId, task] of tasksMap.entries()) {
          if (task.familyId === familyId) tasksMap.delete(taskId);
        }
        for (let i = alertsList.length - 1; i >= 0; i -= 1) {
          if (alertsList[i].familyId === familyId) alertsList.splice(i, 1);
        }
        familyDeleted = true;
      }
      return { member: pub, familyDeleted };
    },

    async createInviteCode(invite) {
      if (inviteCodesMap.has(invite.code)) return null;
      const record = {
        code: invite.code,
        familyId: invite.familyId,
        role: invite.role,
        relation: invite.relation ?? null,
        createdBy: invite.createdBy,
        status: 'active',
        usedByUid: null,
        usedAt: null,
        createdAt: new Date().toISOString(),
        expiresAt: toIsoOrNull(invite.expiresAt),
      };
      inviteCodesMap.set(invite.code, record);
      return { ...record };
    },

    async getInviteCode(code) {
      const inv = inviteCodesMap.get(code);
      return inv ? { ...inv } : null;
    },

    async consumeInviteCode(code, uid) {
      const inv = inviteCodesMap.get(code);
      if (!inv || inv.status !== 'active') return null;
      if (Date.now() >= new Date(inv.expiresAt).getTime()) return null;
      inv.status = 'used';
      inv.usedByUid = uid;
      inv.usedAt = new Date().toISOString();
      return { ...inv };
    },

    async createEmailInvitation({
      familyId, invitedByUid, recipientEmail, recipientUid = null, role, relation = null, expiresAt,
    }) {
      const normEmail = String(recipientEmail ?? '').trim().toLowerCase();
      let resolvedUid = recipientUid;
      if (!resolvedUid && normEmail) {
        for (const u of usersMap.values()) {
          if (u.email && u.email.toLowerCase() === normEmail) {
            resolvedUid = u.uid;
            break;
          }
        }
      }
      if (resolvedUid && membersMap.get(key(familyId, resolvedUid))?.status === 'active') {
        return { conflict: 'ALREADY_MEMBER' };
      }
      for (const inv of emailInvitesMap.values()) {
        if (
          inv.familyId === familyId &&
          inv.status === 'pending' &&
          Date.now() < new Date(inv.expiresAt).getTime() &&
          (inv.recipientEmail === normEmail || (resolvedUid && inv.recipientUid === resolvedUid))
        ) {
          return { conflict: 'ALREADY_INVITED' };
        }
      }
      const fam = familiesMap.get(familyId);
      const inviter = usersMap.get(invitedByUid);
      const recUser = resolvedUid ? usersMap.get(resolvedUid) : null;
      const record = {
        id: `finv_${crypto.randomUUID()}`,
        familyId,
        familyName: fam?.name ?? 'Gia đình',
        invitedByUid,
        inviterName: inviter?.displayName ?? 'Phụ huynh',
        inviterEmail: inviter?.email ?? null,
        recipientUid: resolvedUid,
        recipientEmail: normEmail,
        recipientName: recUser?.displayName ?? null,
        role,
        relation: relation ?? defaultRelationForRole(role),
        status: 'pending',
        createdAt: new Date().toISOString(),
        expiresAt: toIsoOrNull(expiresAt),
      };
      emailInvitesMap.set(record.id, record);
      return { ...record };
    },

    async listIncomingInvitations(uid, email = null) {
      const normEmail = email ? String(email).trim().toLowerCase() : null;
      const now = Date.now();
      return [...emailInvitesMap.values()]
        .filter((inv) =>
          inv.status === 'pending' &&
          now < new Date(inv.expiresAt).getTime() &&
          (inv.recipientUid === uid || (normEmail && inv.recipientEmail === normEmail)))
        .sort((a, b) => b.createdAt.localeCompare(a.createdAt))
        .map((inv) => ({ ...inv }));
    },

    async listFamilyInvitations(familyId) {
      const now = Date.now();
      return [...emailInvitesMap.values()]
        .filter((inv) =>
          inv.familyId === familyId &&
          inv.status === 'pending' &&
          now < new Date(inv.expiresAt).getTime())
        .sort((a, b) => b.createdAt.localeCompare(a.createdAt))
        .map((inv) => ({ ...inv }));
    },

    async getEmailInvitationById(invitationId) {
      const inv = emailInvitesMap.get(invitationId);
      return inv ? { ...inv } : null;
    },

    async respondEmailInvitation(invitationId, uid, accept) {
      const inv = emailInvitesMap.get(invitationId);
      if (!inv || inv.status !== 'pending' || Date.now() >= new Date(inv.expiresAt).getTime()) {
        return null;
      }
      inv.status = accept ? 'accepted' : 'rejected';
      inv.recipientUid = inv.recipientUid ?? uid;
      return { ...inv };
    },

    async revokeEmailInvitation(familyId, invitationId) {
      const inv = emailInvitesMap.get(invitationId);
      if (!inv || inv.familyId !== familyId || inv.status !== 'pending') return null;
      inv.status = 'revoked';
      return { id: inv.id, recipientUid: inv.recipientUid, recipientEmail: inv.recipientEmail };
    },

    async membershipsForUser(uid) {
      return [...membersMap.values()]
        .filter((m) => m.uid === uid && m.status === 'active')
        .sort((a, b) => a.joinedAt.localeCompare(b.joinedAt))
        .map((m) => ({
          familyId: m.familyId, uid: m.uid, role: m.role, dbRole: m.dbRole, relation: m.relation,
        }));
    },

    async isChild(uid) {
      return [...membersMap.values()].some(
        (m) => m.uid === uid && m.status === 'active' && (m.role === 'child' || m.role === 'elder'),
      );
    },

    async isParent(uid) {
      return [...membersMap.values()].some(
        (m) => m.uid === uid && m.status === 'active' && m.role === 'parent',
      );
    },

    async sharedMemberships(uidA, uidB) {
      const out = [];
      for (const m of membersMap.values()) {
        if (m.uid !== uidA || m.status !== 'active') continue;
        const peer = membersMap.get(key(m.familyId, uidB));
        if (peer && peer.status === 'active') {
          out.push({ familyId: m.familyId, myRole: m.role, peerRole: peer.role });
        }
      }
      return out;
    },

    async resolveFamilyId(uid, preferredFamilyId = null) {
      const memberships = await repo.membershipsForUser(uid);
      if (preferredFamilyId) {
        return memberships.some((m) => m.familyId === preferredFamilyId)
          ? preferredFamilyId : null;
      }
      return memberships[0]?.familyId ?? null;
    },

    async resolveSharedFamilyId(uidA, uidB, preferredFamilyId = null) {
      const shared = await repo.sharedMemberships(uidA, uidB);
      if (!shared.length) return null;
      if (preferredFamilyId) {
        return shared.some((m) => m.familyId === preferredFamilyId) ? preferredFamilyId : null;
      }
      return shared[0].familyId;
    },

    async setGhost(uid, ghostUntil) {
      ensureUser(uid);
      const mine = [...membersMap.values()].filter((m) => m.uid === uid && m.status === 'active');
      if (ghostUntil) {
        const parents = mine.filter((m) => m.role === 'parent' && !m.guardianLocked);
        if (!parents.length) return null;
        for (const m of parents) m.ghostUntil = toIsoOrNull(ghostUntil);
      } else {
        for (const m of mine) m.ghostUntil = null;
      }
      return repo.getGhost(uid);
    },

    async getGhost(uid) {
      const untils = [...membersMap.values()]
        .filter((m) => m.uid === uid && m.status === 'active' && m.ghostUntil)
        .map((m) => m.ghostUntil)
        .sort();
      const until = untils[untils.length - 1] ?? null;
      const active = isGhostUntilActive(until);
      return { uid, isGhost: active, ghostUntil: active ? until : null };
    },

    async listCoMemberUids(uid) {
      const out = new Set();
      for (const m of membersMap.values()) {
        if (m.uid !== uid || m.status !== 'active') continue;
        for (const other of rawMembers(m.familyId)) {
          if (other.uid !== uid) out.add(other.uid);
        }
      }
      return [...out];
    },

    async isCoMember(ownerUid, candidateUid) {
      if (ownerUid === candidateUid) return true;
      return (await repo.sharedMemberships(ownerUid, candidateUid)).length > 0;
    },

    async listCoMembers(uid) {
      const byUid = new Map();
      for (const membership of await repo.membershipsForUser(uid)) {
        const rawList = rawMembers(membership.familyId);
        const members = rawList.map((m) => publicMember(m, rawList));
        const me = members.find((m) => m.uid === uid);
        for (const other of members) {
          if (other.uid === uid || byUid.has(other.uid)) continue;
          const u = usersMap.get(other.uid) ?? {};
          const {
            birthDate: _dob,
            birthDateStatus: _dobStatus,
            birthDateConfirmedByUid: _dobConfBy,
            birthDateConfirmedAt: _dobConfAt,
            birthDateUpdatedAt: _dobUpdAt,
            birthDateChangeCount: _dobCnt,
            ...safeUser
          } = u;
          const otherIsIndependentChild =
            other.role === 'child' && other.ageGroup === AGE_GROUPS.INDEPENDENT;
          const meLockedByOther = Boolean(
            me.guardianPolicy.effectiveGuardianLocked &&
              me.guardianPolicy.guardianUid === other.uid,
          );
          const otherLockedByMe = Boolean(
            other.guardianPolicy.effectiveGuardianLocked &&
              other.guardianPolicy.guardianUid === uid,
          );
          byUid.set(other.uid, {
            ...safeUser,
            familyId: membership.familyId,
            familyRole: other.role,
            relation: circleRelationFor(me, other),
            isGuardian: !otherIsIndependentChild && (
              (me.role === 'parent' && (other.role === 'child' || other.role === 'elder'))
              || other.guardianUid === uid
            ),
            alertEnabled: me.alertEnabled,
            canViewLocation: other.canViewLocation,
            emergencyOnlySharing: other.emergencyOnlySharing,
            isGuardedByMember: meLockedByOther,
            guardianStatus: me.guardianUid === other.uid ? me.guardianStatus : 'none',
            guardianRequestedBy: null,
            peerCanShareWithMe: canViewerAccessRoutineLocation({
              viewerUid: uid,
              subjectMember: other,
              subjectPolicy: other.guardianPolicy,
              isRoutineSharing: true,
              isGhost: other.isGhost,
            }),
            isGhost: other.isGhost,
            ghostUntil: other.ghostUntil,
            outgoingGuardianStatus: other.guardianUid === uid ? other.guardianStatus : 'none',
            outgoingGuardianLocked: otherLockedByMe,
            ageGroup: other.ageGroup,
            guardianPolicy: other.guardianPolicy,
          });
        }
      }
      return [...byUid.values()];
    },

    async getCoMemberSettings(viewerUid, targetUid) {
      const familyId = await repo.resolveSharedFamilyId(viewerUid, targetUid);
      if (!familyId) return null;
      const rawList = rawMembers(familyId);
      const viewer = publicMember(membersMap.get(key(familyId, viewerUid)), rawList);
      const target = publicMember(membersMap.get(key(familyId, targetUid)), rawList);
      const targetIsIndependentChild =
        target.role === 'child' && target.ageGroup === AGE_GROUPS.INDEPENDENT;
      const viewerLockedByTarget = Boolean(
        viewer.guardianPolicy.effectiveGuardianLocked &&
          viewer.guardianPolicy.guardianUid === targetUid,
      );
      const targetLockedByViewer = Boolean(
        target.guardianPolicy.effectiveGuardianLocked &&
          target.guardianPolicy.guardianUid === viewerUid,
      );
      return {
        userUid: viewerUid,
        memberUid: targetUid,
        familyId,
        relation: circleRelationFor(viewer, target),
        isGuardian: !targetIsIndependentChild && (
          (viewer.role === 'parent' && (target.role === 'child' || target.role === 'elder'))
          || target.guardianUid === viewerUid
        ),
        alertEnabled: viewer.alertEnabled,
        canViewLocation: target.canViewLocation,
        emergencyOnlySharing: target.emergencyOnlySharing,
        guardianLocked: viewerLockedByTarget,
        guardianStatus: viewer.guardianUid === targetUid ? viewer.guardianStatus : 'none',
        guardianRequestedBy: null,
        outgoingGuardianStatus: target.guardianUid === viewerUid ? target.guardianStatus : 'none',
        outgoingGuardianLocked: targetLockedByViewer,
        ageGroup: target.ageGroup,
        guardianPolicy: target.guardianPolicy,
      };
    },

    async canViewerSeeRoutineLocation(viewerUid, ownerUid, { isSharing = true } = {}) {
      if (!viewerUid || viewerUid === ownerUid) return true;
      const ghost = await repo.getGhost(ownerUid);
      if (ghost.isGhost) return false;
      const familyId = await repo.resolveSharedFamilyId(viewerUid, ownerUid);
      if (!familyId) return false;
      const rawList = rawMembers(familyId);
      const owner = publicMember(membersMap.get(key(familyId, ownerUid)), rawList);
      if (!owner) return false;
      return canViewerAccessRoutineLocation({
        viewerUid,
        subjectMember: owner,
        subjectPolicy: owner.guardianPolicy,
        isRoutineSharing: isSharing,
        isGhost: owner.isGhost || ghost.isGhost,
      });
    },

    async updateCoMemberSettings(viewerUid, targetUid, settings = {}) {
      const familyId = await repo.resolveSharedFamilyId(viewerUid, targetUid);
      if (!familyId) return null;
      const viewer = membersMap.get(key(familyId, viewerUid));
      const target = membersMap.get(key(familyId, targetUid));
      if (settings.relation) target.relation = settings.relation;
      if (settings.alertEnabled !== undefined) viewer.alertEnabled = Boolean(settings.alertEnabled);
      // Đổi quan hệ / cài đặt hiển thị không bao giờ tự gán guardian_uid hay mở khóa vị trí.
      if (settings.isGuardian === false) {
        if (target.guardianUid === viewerUid) {
          target.guardianUid = null;
          target.guardianStatus = 'none';
          target.guardianLocked = false;
        }
        for (const [zoneId, zone] of safeZonesMap.entries()) {
          if (zone.familyId === familyId && zone.guardianUid === viewerUid
            && zone.targetUid === targetUid) safeZonesMap.delete(zoneId);
        }
      }
      return repo.getCoMemberSettings(viewerUid, targetUid);
    },

    async updateMemberPrivacy(ownerUid, viewerUid, { canViewLocation, emergencyOnlySharing } = {}) {
      const familyId = await repo.resolveSharedFamilyId(ownerUid, viewerUid);
      if (!familyId) return { notFound: true };
      const owner = membersMap.get(key(familyId, ownerUid));
      if (!owner) return { notFound: true };
      const rawList = rawMembers(familyId);
      const ownerUser = usersMap.get(ownerUid) ?? null;

      const decision = evaluateOwnerLocationPrivacyChange({
        ownerMember: owner,
        ownerUser,
        viewerUid,
        canViewLocation,
        emergencyOnlySharing,
        familyMembers: rawList,
        now: nowProvider(),
      });

      if (!decision.allowed) {
        return {
          forbidden: true,
          status: decision.status,
          reason: decision.code,
          message: decision.message,
        };
      }

      if (canViewLocation !== undefined) {
        owner.canViewLocation = Boolean(canViewLocation);
      }
      if (emergencyOnlySharing !== undefined) {
        owner.emergencyOnlySharing = Boolean(emergencyOnlySharing);
      }
      if (decision.shouldReleaseStaleLock && (!owner.canViewLocation || owner.emergencyOnlySharing)) {
        owner.guardianLocked = false;
      }

      const refreshed = publicMember(owner, rawList);
      return {
        settings: {
          userUid: ownerUid,
          memberUid: viewerUid,
          familyId,
          canViewLocation: owner.canViewLocation,
          emergencyOnlySharing: refreshed.emergencyOnlySharing,
          guardianLocked: Boolean(
            refreshed.guardianPolicy.effectiveGuardianLocked &&
              refreshed.guardianPolicy.guardianUid === viewerUid,
          ),
          guardianStatus: refreshed.guardianUid === viewerUid ? refreshed.guardianStatus : 'none',
          ageGroup: refreshed.ageGroup,
          guardianPolicy: refreshed.guardianPolicy,
        },
      };
    },

    async updateOwnFamilySharingPolicy(familyId, ownerUid, { canViewLocation, emergencyOnlySharing } = {}) {
      const owner = membersMap.get(key(familyId, ownerUid));
      if (!owner || owner.status !== 'active') return { notFound: true };
      const rawList = rawMembers(familyId);
      const ownerUser = usersMap.get(ownerUid) ?? null;

      const decision = evaluateOwnerLocationPrivacyChange({
        ownerMember: owner,
        ownerUser,
        viewerUid: owner.guardianUid,
        canViewLocation,
        emergencyOnlySharing,
        familyMembers: rawList,
        now: nowProvider(),
      });

      if (!decision.allowed) {
        return {
          forbidden: true,
          status: decision.status,
          reason: decision.code,
          message: decision.message,
        };
      }

      if (canViewLocation !== undefined) {
        owner.canViewLocation = Boolean(canViewLocation);
      }
      if (emergencyOnlySharing !== undefined) {
        owner.emergencyOnlySharing = Boolean(emergencyOnlySharing);
      }
      if (decision.shouldReleaseStaleLock && (!owner.canViewLocation || owner.emergencyOnlySharing)) {
        owner.guardianLocked = false;
      }

      const refreshed = publicMember(owner, rawList);
      return { member: refreshed, guardianPolicy: refreshed.guardianPolicy };
    },

    async confirmMemberBirthDate(familyId, actorUid, targetUid, { expectedBirthDate } = {}) {
      const rawList = rawMembers(familyId);
      const members = rawList.map((m) => publicMember(m, rawList));
      const actorMember = members.find((m) => m.uid === actorUid);
      const targetMember = members.find((m) => m.uid === targetUid);
      const targetUser = usersMap.get(targetUid) ?? null;
      const decision = evaluateGuardianBirthDateConfirmation({
        actorMember,
        targetMember,
        targetUser,
        expectedBirthDate,
        now: nowProvider(),
      });
      if (!decision.allowed) {
        return {
          error: true,
          status: decision.status,
          code: decision.code,
          message: decision.message,
        };
      }
      usersMap.set(targetUid, {
        ...targetUser,
        birthDateStatus: BIRTH_DATE_STATUSES.GUARDIAN_CONFIRMED,
        birthDateConfirmedByUid: decision.confirmedByUid,
        birthDateConfirmedAt: decision.confirmedAt,
        updatedAt: decision.confirmedAt,
      });
      const refreshed = publicMember(membersMap.get(key(familyId, targetUid)), rawList);
      return {
        ok: true,
        confirmation: {
          uid: targetUid,
          familyId,
          birthDateStatus: BIRTH_DATE_STATUSES.GUARDIAN_CONFIRMED,
          ageGroup: refreshed.ageGroup,
          confirmedByUid: decision.confirmedByUid,
          confirmedAt: decision.confirmedAt,
        },
        member: refreshed,
      };
    },

    async hasActiveGuardianLockForUser(uid) {
      for (const m of membersMap.values()) {
        if (m.uid !== uid || m.status !== 'active') continue;
        const pub = publicMember(m);
        if (pub.guardianPolicy.effectiveGuardianLocked) return true;
      }
      return false;
    },

    async requestGuardian(guardianUid, targetUid) {
      const familyId = await repo.resolveSharedFamilyId(guardianUid, targetUid);
      if (!familyId) return null;
      const rawList = rawMembers(familyId);
      const members = rawList.map((m) => publicMember(m, rawList));
      const guardianPub = members.find((m) => m.uid === guardianUid);
      const targetPub = members.find((m) => m.uid === targetUid);
      const targetRaw = membersMap.get(key(familyId, targetUid));
      const check = evaluateGuardianshipEstablishment({
        guardianMember: guardianPub,
        targetMember: targetPub,
        targetUser: usersMap.get(targetUid) ?? null,
        familyMembers: members,
        now: nowProvider(),
      });
      if (!check.allowed) {
        return {
          forbidden: true,
          status: check.status,
          reason: check.code,
          message: check.message,
        };
      }
      const alreadyLocked = Boolean(targetPub.guardianLocked && targetPub.guardianUid === guardianUid);
      targetRaw.guardianUid = guardianUid;
      targetRaw.guardianStatus = alreadyLocked ? 'accepted' : 'pending';
      return {
        guardianUid, targetUid, familyId,
        guardianStatus: alreadyLocked ? 'active' : 'pending',
        guardianLocked: alreadyLocked,
      };
    },

    async respondGuardian(targetUid, guardianUid, accept) {
      const familyId = await repo.resolveSharedFamilyId(targetUid, guardianUid);
      if (!familyId) return null;
      const rawList = rawMembers(familyId);
      const members = rawList.map((m) => publicMember(m, rawList));
      const guardianPub = members.find((m) => m.uid === guardianUid);
      const targetPub = members.find((m) => m.uid === targetUid);
      const targetRaw = membersMap.get(key(familyId, targetUid));
      if (!targetRaw) return null;
      if (accept) {
        const check = evaluateGuardianshipEstablishment({
          guardianMember: guardianPub,
          targetMember: targetPub,
          targetUser: usersMap.get(targetUid) ?? null,
          familyMembers: members,
          now: nowProvider(),
        });
        if (!check.allowed) {
          return {
            forbidden: true,
            status: check.status,
            reason: check.code,
            message: check.message,
          };
        }
        targetRaw.guardianUid = guardianUid;
        targetRaw.guardianStatus = 'accepted';
        targetRaw.guardianLocked = Boolean(check.shouldLock);
        targetRaw.canViewLocation = true;
        targetRaw.emergencyOnlySharing = false;
        targetRaw.ghostUntil = null;
        const refreshed = publicMember(targetRaw, rawList);
        return {
          guardianUid,
          targetUid,
          familyId,
          guardianStatus: 'active',
          guardianLocked: refreshed.guardianLocked,
          canViewLocation: true,
          ageGroup: refreshed.ageGroup,
          guardianPolicy: refreshed.guardianPolicy,
        };
      }
      if (targetPub.guardianLocked) return { forbidden: true, reason: 'GUARDIAN_LOCKED' };
      targetRaw.guardianUid = null;
      targetRaw.guardianStatus = 'none';
      targetRaw.guardianLocked = false;
      return { guardianUid, targetUid, familyId, guardianStatus: 'none', guardianLocked: false };
    },

    async revokeGuardian(guardianUid, targetUid) {
      const familyId = await repo.resolveSharedFamilyId(guardianUid, targetUid);
      if (!familyId) return null;
      const guardian = membersMap.get(key(familyId, guardianUid));
      const target = membersMap.get(key(familyId, targetUid));
      const callerIsGuardian = (target.guardianUid === guardianUid
          && ['pending', 'accepted'].includes(target.guardianStatus))
        || (guardian.role === 'parent' && (target.role === 'child' || target.role === 'elder'));
      if (!callerIsGuardian) {
        if (guardian.guardianLocked && guardian.guardianUid === targetUid) {
          return { forbidden: true, reason: 'GUARDIAN_LOCKED' };
        }
        return { forbidden: true, reason: 'NOT_GUARDIAN' };
      }
      target.guardianUid = null;
      target.guardianStatus = 'none';
      target.guardianLocked = false;
      const deletedZoneIds = [];
      for (const [zoneId, zone] of safeZonesMap.entries()) {
        if (zone.familyId === familyId && zone.guardianUid === guardianUid
          && zone.targetUid === targetUid) {
          safeZonesMap.delete(zoneId);
          deletedZoneIds.push(zoneId);
        }
      }
      return {
        guardianUid, targetUid, familyId,
        guardianStatus: 'none', guardianLocked: false, isGuardian: false,
        revokedByGuardian: true, deletedZoneIds,
      };
    },

    // --- Cảnh báo gia đình ---
    async createAlert(alert) {
      const record = {
        id: alert.id,
        familyId: alert.familyId,
        childUid: alert.childUid ?? null,
        subjectUid: alert.childUid ?? alert.subjectUid ?? null,
        type: alert.type,
        notifyScope:
          alert.notifyScope ??
          (alert.type === 'protection_health_degraded' || alert.type === 'gps_disabled'
            ? 'parents_only'
            : 'both'),
        title: alert.title,
        body: alert.body ?? '',
        metadata: alert.metadata ?? {},
        dedupeKey: alert.dedupeKey ?? null,
        readBy: [],
        status: 'active',
        createdAt: toIsoOrNull(alert.createdAt) ?? new Date().toISOString(),
      };
      alertsList.unshift(record);
      const { dedupeKey, ...pub } = record;
      return structuredClone(pub);
    },

    async listAlerts(familyId, { limit = 50, viewerRole = null } = {}) {
      const safeLimit = Math.max(1, Math.min(100, Number(limit) || 50));
      return alertsList
        .filter(
          (a) =>
            a.familyId === familyId &&
            (!viewerRole || viewerRole === 'parent' || a.notifyScope !== 'parents_only'),
        )
        .slice(0, safeLimit)
        .map(({ dedupeKey, ...pub }) => structuredClone(pub));
    },

    async getAlert(familyId, alertId) {
      const a = alertsList.find((x) => x.familyId === familyId && x.id === alertId);
      if (!a) return null;
      const { dedupeKey, ...pub } = a;
      return structuredClone(pub);
    },

    async markAlertRead(familyId, alertId, uid) {
      const a = alertsList.find((x) => x.familyId === familyId && x.id === alertId);
      if (!a) return null;
      if (!a.readBy.includes(uid)) a.readBy.push(uid);
      if (a.status === 'active') a.status = 'acknowledged';
      const { dedupeKey, ...pub } = a;
      return structuredClone(pub);
    },

    async findRecentAlert({ dedupeKey, sinceIso, activeOnly = false }) {
      if (!dedupeKey) return null;
      const sinceMs = new Date(sinceIso).getTime();
      const a = alertsList.find(
        (x) =>
          x.dedupeKey === dedupeKey &&
          new Date(x.createdAt).getTime() >= sinceMs &&
          (!activeOnly || (x.status !== 'resolved' && x.status !== 'dismissed')),
      );
      if (!a) return null;
      const { dedupeKey: _ignored, ...pub } = a;
      return structuredClone(pub);
    },

    // --- Mất tín hiệu ---
    async setSignalSettings(familyId, uid, thresholdMinutes) {
      ensureUser(uid);
      const loc = locationsMap.get(uid) ?? { uid, isSharing: false, encryptedPos: null };
      loc.familyId = familyId;
      loc.signalTimeoutMinutes = thresholdMinutes;
      locationsMap.set(uid, loc);
      return repo.getMember(familyId, uid);
    },

    async listSignalMembers() {
      return [...membersMap.values()]
        .filter((m) => m.status === 'active' && (m.role === 'child' || m.role === 'elder'))
        .map((m) => {
          const loc = locationsMap.get(m.uid) ?? null;
          const u = usersMap.get(m.uid) ?? {};
          const openAlert = alertsList.find(
            (a) => a.familyId === m.familyId && a.subjectUid === m.uid
              && a.type === 'signal_lost' && a.status === 'active',
          );
          return {
            familyId: m.familyId,
            childUid: m.uid,
            displayName: u.displayName ?? 'Con',
            thresholdMinutes: Number(loc?.signalTimeoutMinutes ?? 30),
            signalLostSince: loc?.signalLostSince ?? null,
            signalAlertId: openAlert?.id ?? null,
            isSharing: loc ? Boolean(loc.isSharing) : false,
            locationUpdatedAt: loc?.lastHeartbeatAt ?? loc?.updatedAt ?? null,
          };
        });
    },

    async setSignalState(familyId, uid, { signalLostSince, signalAlertId }) {
      ensureUser(uid);
      const loc = locationsMap.get(uid) ?? { uid, isSharing: false, encryptedPos: null };
      loc.familyId = familyId;
      loc.signalLostSince = signalLostSince ?? null;
      loc.signalStatus = signalLostSince ? 'lost' : 'ok';
      if (signalAlertId) loc.lastSignalAlertAt = new Date().toISOString();
      locationsMap.set(uid, loc);
      if (!signalLostSince) {
        for (const a of alertsList) {
          if (a.familyId === familyId && a.subjectUid === uid
            && a.type === 'signal_lost' && a.status === 'active') a.status = 'resolved';
        }
      }
      return repo.getMember(familyId, uid);
    },

    // --- Việc nhà (occurrence) ---
    async createTask(task) {
      const now = new Date().toISOString();
      const dueAt = toIsoOrNull(task.dueAt);
      const record = {
        id: task.occurrenceId ?? task.id,
        occurrenceId: task.occurrenceId ?? task.id,
        taskId: task.id,
        familyId: task.familyId,
        createdBy: task.createdBy,
        assigneeUid: task.assigneeUid,
        title: task.title,
        description: task.description ?? '',
        category: task.category ?? 'chore',
        remindAt: toIsoOrNull(task.remindAt),
        dueAt,
        repeat: task.repeat ?? 'none',
        status: 'pending',
        doneAt: null,
        confirmedAt: null,
        confirmedBy: null,
        remindedAt: null,
        overdueAlertedAt: null,
        nextTaskId: null,
        createdAt: now,
        updatedAt: now,
      };
      tasksMap.set(record.id, record);
      return structuredClone(record);
    },

    async getTask(familyId, taskId) {
      const t = tasksMap.get(taskId);
      return t && t.familyId === familyId ? structuredClone(t) : null;
    },

    async listTasks(familyId) {
      return [...tasksMap.values()]
        .filter((t) => t.familyId === familyId)
        .sort((a, b) => a.createdAt.localeCompare(b.createdAt))
        .map((t) => structuredClone(t));
    },

    async updateTask(familyId, taskId, patch = {}) {
      const t = tasksMap.get(taskId);
      if (!t || t.familyId !== familyId) return null;
      const allowed = [
        'assigneeUid', 'title', 'description', 'remindAt', 'dueAt', 'repeat',
        'status', 'doneAt', 'confirmedAt', 'confirmedBy', 'remindedAt',
        'overdueAlertedAt', 'nextTaskId',
      ];
      for (const field of allowed) {
        if (field in patch) {
          t[field] = ['remindAt', 'dueAt', 'doneAt', 'confirmedAt', 'remindedAt', 'overdueAlertedAt']
            .includes(field) ? toIsoOrNull(patch[field]) : patch[field];
        }
      }
      t.updatedAt = new Date().toISOString();
      return structuredClone(t);
    },

    async deleteTask(familyId, taskId) {
      const t = tasksMap.get(taskId);
      if (!t || t.familyId !== familyId) return false;
      tasksMap.delete(taskId);
      return true;
    },

    async listWatchdogTasks() {
      return [...tasksMap.values()]
        .filter((t) => t.status === 'pending' && (Boolean(t.dueAt) || Boolean(t.remindAt)))
        .map((t) => structuredClone(t));
    },

    async spawnNextOccurrence(task) {
      if (!task || task.repeat === 'none') return null;
      const stepMs = (task.repeat === 'daily' ? 1 : 7) * 24 * 60 * 60 * 1000;
      const shift = (iso) => (iso ? new Date(new Date(iso).getTime() + stepMs).toISOString() : null);
      const nextDue = shift(task.dueAt) ?? new Date(Date.now() + stepMs).toISOString();
      const exists = [...tasksMap.values()].some(
        (t) => t.taskId === (task.taskId ?? task.id) && t.dueAt === nextDue,
      );
      if (exists) return null;
      const next = await repo.createTask({
        id: task.taskId ?? task.id,
        occurrenceId: `ftask_${crypto.randomUUID()}`,
        familyId: task.familyId,
        createdBy: task.createdBy,
        assigneeUid: task.assigneeUid,
        title: task.title,
        description: task.description,
        category: task.category,
        remindAt: shift(task.remindAt),
        dueAt: nextDue,
        repeat: task.repeat,
      });
      const current = tasksMap.get(task.id);
      if (current) current.nextTaskId = next.id;
      return next;
    },

    // --- Protection Health (R3.3) ---
    async upsertProtectionHealth(uid, data) {
      ensureUser(uid);
      const now = new Date().toISOString();
      const record = {
        uid,
        status: data.status,
        issues: Array.isArray(data.issues) ? [...data.issues] : [],
        oemManufacturer: data.oemManufacturer ?? null,
        batteryOptExempt: data.batteryOptExempt !== false,
        gpsEnabled: data.gpsEnabled !== false,
        backgroundLocationGranted: data.backgroundLocationGranted !== false,
        notificationsEnabled: data.notificationsEnabled !== false,
        backgroundServiceRunning: data.backgroundServiceRunning !== false,
        checkedAt: toIsoOrNull(data.checkedAt) ?? now,
        updatedAt: now,
      };
      protectionHealthMap.set(uid, record);
      return structuredClone(record);
    },

    async getProtectionHealth(uid) {
      const rec = protectionHealthMap.get(uid);
      return rec ? structuredClone(rec) : null;
    },

    async listProtectionHealthForFamily(familyId) {
      return rawMembers(familyId).map((m) => {
        const u = usersMap.get(m.uid) ?? {};
        const snap = protectionHealthMap.get(m.uid) ?? null;
        return {
          uid: m.uid,
          displayName: u.displayName ?? 'Người dùng',
          familyRole: m.role,
          status: snap?.status ?? 'unknown',
          issues: snap ? [...snap.issues] : [],
          oemManufacturer: snap?.oemManufacturer ?? null,
          batteryOptExempt: snap ? snap.batteryOptExempt : null,
          gpsEnabled: snap ? snap.gpsEnabled : null,
          backgroundLocationGranted: snap ? snap.backgroundLocationGranted : null,
          notificationsEnabled: snap ? snap.notificationsEnabled : null,
          backgroundServiceRunning: snap ? snap.backgroundServiceRunning : null,
          checkedAt: snap?.checkedAt ?? null,
        };
      });
    },

    async resolveProtectionHealthAlerts(familyId, subjectUid) {
      let count = 0;
      const now = new Date().toISOString();
      for (const a of alertsList) {
        if (
          a.familyId === familyId &&
          a.subjectUid === subjectUid &&
          (a.type === 'protection_health_degraded' || a.type === 'gps_disabled') &&
          (a.status === 'active' || a.status === 'acknowledged')
        ) {
          a.status = 'resolved';
          a.resolvedAt = a.resolvedAt ?? now;
          count += 1;
        }
      }
      return count;
    },

    // --- Disaster Mode (R4.3) ---
    async getDisasterOverview(familyId) {
      const activeSessions = [...disasterSessionsMap.values()]
        .filter((s) => s.familyId === familyId && s.status === 'active')
        .sort((a, b) => b.activatedAt.localeCompare(a.activatedAt));
      const activeSession = activeSessions.length ? structuredClone(activeSessions[0]) : null;
      const checkins = activeSession
        ? [...disasterCheckinsMap.values()]
            .filter((c) => c.sessionId === activeSession.sessionId)
            .sort((a, b) => b.updatedAt.localeCompare(a.updatedAt))
            .map((c) => structuredClone(c))
        : [];
      const byUid = new Map(checkins.map((c) => [c.userUid, c]));
      const members = rawMembers(familyId).map((m) => {
        const u = usersMap.get(m.uid) ?? {};
        const c = byUid.get(m.uid);
        return {
          uid: m.uid,
          displayName: u.displayName ?? 'Người dùng',
          familyRole: m.role,
          status: c?.status ?? 'unknown',
          encryptedLocation: c?.encryptedLocation ?? null,
          recipientKeys: c?.recipientKeys ? structuredClone(c.recipientKeys) : {},
          note: c?.note ?? null,
          updatedAt: c?.updatedAt ?? null,
        };
      });
      return { activeSession, checkins, members };
    },

    async activateDisasterSession({
      sessionId,
      familyId,
      activatedByUid,
      title,
      disasterType = 'general',
      meetingPointName = null,
      encryptedMeetingPoint = null,
      recipientKeys = {},
    }) {
      const now = new Date().toISOString();
      for (const s of disasterSessionsMap.values()) {
        if (s.familyId === familyId && s.status === 'active') {
          s.status = 'resolved';
          s.resolvedAt = s.resolvedAt ?? now;
          s.updatedAt = now;
        }
      }
      const record = {
        sessionId,
        familyId,
        activatedByUid,
        title,
        disasterType,
        status: 'active',
        meetingPointName,
        encryptedMeetingPoint,
        recipientKeys: structuredClone(recipientKeys ?? {}),
        activatedAt: now,
        resolvedAt: null,
        createdAt: now,
        updatedAt: now,
      };
      disasterSessionsMap.set(sessionId, record);
      return structuredClone(record);
    },

    async resolveDisasterSession(familyId) {
      const now = new Date().toISOString();
      const active = [...disasterSessionsMap.values()]
        .filter((s) => s.familyId === familyId && s.status === 'active')
        .sort((a, b) => b.activatedAt.localeCompare(a.activatedAt));
      if (!active.length) return null;
      const target = active[0];
      target.status = 'resolved';
      target.resolvedAt = now;
      target.updatedAt = now;
      return structuredClone(target);
    },

    async upsertDisasterCheckin({
      sessionId,
      familyId,
      userUid,
      status,
      encryptedLocation = null,
      recipientKeys = {},
      note = null,
    }) {
      const now = new Date().toISOString();
      const k = `${sessionId}:${userUid}`;
      const prev = disasterCheckinsMap.get(k);
      const u = usersMap.get(userUid) ?? {};
      const record = {
        sessionId,
        familyId,
        userUid,
        displayName: u.displayName ?? 'Thành viên',
        status,
        encryptedLocation: encryptedLocation ?? prev?.encryptedLocation ?? null,
        recipientKeys:
          recipientKeys && Object.keys(recipientKeys).length > 0
            ? structuredClone(recipientKeys)
            : (prev?.recipientKeys ?? {}),
        note: note ?? prev?.note ?? null,
        updatedAt: now,
      };
      disasterCheckinsMap.set(k, record);
      return structuredClone(record);
    },

    // --- Grandparent Morning Check-in (R4.4) ---
    async recordElderCheckin({ checkinId, familyId, elderUid, checkinDate, note = null }) {
      const k = `${familyId}:${elderUid}:${checkinDate}`;
      const existing = elderCheckinsMap.get(k);
      if (existing) {
        return { alreadyCheckedIn: true, checkin: structuredClone(existing) };
      }
      const u = usersMap.get(elderUid) ?? {};
      const record = {
        checkinId,
        familyId,
        elderUid,
        elderName: u.displayName ?? 'Ông/Bà',
        checkinDate,
        checkedInAt: new Date().toISOString(),
        note,
      };
      elderCheckinsMap.set(k, record);
      return { alreadyCheckedIn: false, checkin: structuredClone(record) };
    },

    async listElderCheckinsForDate(familyId, checkinDate) {
      return [...elderCheckinsMap.values()]
        .filter((c) => c.familyId === familyId && c.checkinDate === checkinDate)
        .sort((a, b) => b.checkedInAt.localeCompare(a.checkedInAt))
        .map((c) => structuredClone(c));
    },

    // --- Monthly SOS Drill (R4.6) ---
    async createSosDrill({ drillId, familyId, initiatedByUid, title, createdAt = null }) {
      const now = toIsoOrNull(createdAt) ?? new Date().toISOString();
      const drill = {
        drillId,
        familyId,
        initiatedByUid,
        title,
        status: 'active',
        isDrill: true,
        createdAt: now,
        completedAt: null,
      };
      drillsMap.set(drillId, drill);
      for (const m of rawMembers(familyId)) {
        const isInitiator = m.uid === initiatedByUid;
        drillReceiptsMap.set(`${drillId}:${m.uid}`, {
          drillId,
          familyId,
          userUid: m.uid,
          deliveredAt: isInitiator ? now : null,
          participatedAt: isInitiator ? now : null,
          healthSnapshot: null,
          deviceLabel: null,
          updatedAt: now,
        });
      }
      const report = await repo.getSosDrillReport(familyId, drillId);
      return { drill: structuredClone(drill), report };
    },

    async listSosDrills(familyId, { now = new Date() } = {}) {
      const drills = [...drillsMap.values()]
        .filter((d) => d.familyId === familyId)
        .sort((a, b) => b.createdAt.localeCompare(a.createdAt))
        .map((d) => structuredClone(d));
      const cadence = computeDrillCadence(drills, now);
      const latestReport = drills.length
        ? await repo.getSosDrillReport(familyId, drills[0].drillId, { now })
        : null;
      return { drills, latestReport, cadence };
    },

    async ackSosDrill({
      familyId,
      drillId,
      userUid,
      ackType,
      healthSnapshot = null,
      deviceLabel = null,
    }) {
      const drill = drillsMap.get(drillId);
      if (!drill || drill.familyId !== familyId) return null;
      const now = new Date().toISOString();
      const k = `${drillId}:${userUid}`;
      const prev = drillReceiptsMap.get(k);
      const receipt = {
        drillId,
        familyId,
        userUid,
        deliveredAt: prev?.deliveredAt ?? now,
        participatedAt:
          ackType === 'participated'
            ? (prev?.participatedAt ?? now)
            : (prev?.participatedAt ?? null),
        healthSnapshot: healthSnapshot ? structuredClone(healthSnapshot) : (prev?.healthSnapshot ?? null),
        deviceLabel: deviceLabel ?? prev?.deviceLabel ?? null,
        updatedAt: now,
      };
      drillReceiptsMap.set(k, receipt);

      const members = rawMembers(familyId);
      const allParticipated = members.length > 0 && members.every((m) => {
        const rec = drillReceiptsMap.get(`${drillId}:${m.uid}`);
        return Boolean(rec?.participatedAt);
      });
      if (allParticipated) {
        drill.status = 'completed';
        drill.completedAt = drill.completedAt ?? now;
      }

      const report = await repo.getSosDrillReport(familyId, drillId);
      return { receipt: structuredClone(receipt), report };
    },

    async getSosDrillReport(familyId, drillId, { now = new Date() } = {}) {
      const drill = drillsMap.get(drillId);
      if (!drill || drill.familyId !== familyId) return null;
      const members = rawMembers(familyId).map(publicMember);

      const memberEntries = [];
      const notReceivedMembers = [];
      let deliveredCount = 0;
      let participatedCount = 0;

      for (const m of members) {
        const rec = drillReceiptsMap.get(`${drillId}:${m.uid}`);
        const deliveredAt = rec?.deliveredAt ?? null;
        const participatedAt = rec?.participatedAt ?? null;
        const received = Boolean(deliveredAt || participatedAt);
        if (deliveredAt) deliveredCount += 1;
        if (participatedAt) participatedCount += 1;
        if (!received) {
          notReceivedMembers.push({
            uid: m.uid,
            displayName: m.displayName,
            familyRole: m.role,
            reason: 'NO_DELIVERY_ACK',
          });
        }
        memberEntries.push({
          uid: m.uid,
          displayName: m.displayName,
          familyRole: m.role,
          deliveredAt,
          participatedAt,
          healthSnapshot: rec?.healthSnapshot ? structuredClone(rec.healthSnapshot) : null,
          deviceLabel: rec?.deviceLabel ?? null,
          received,
        });
      }

      const drills = [...drillsMap.values()].filter((d) => d.familyId === familyId);
      const cadence = computeDrillCadence(drills, now);

      return {
        drill: structuredClone(drill),
        totalMembers: members.length,
        deliveredCount,
        participatedCount,
        notReceivedCount: notReceivedMembers.length,
        notReceivedMembers,
        members: memberEntries,
        cadence,
      };
    },
  };

  return repo;
}
