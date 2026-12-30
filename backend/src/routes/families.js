import { breakDecision, publicBreak } from '../services/locationBreak.js';
import crypto from 'node:crypto';
import { Router } from 'express';
import { notifyRecipients } from '../services/fcmService.js';
import { httpError } from '../middleware/errorHandler.js';
import { createFamilyAlert } from '../services/familyAlerts.js';
import { createCodeAttemptRateLimit } from '../middleware/rateLimit.js';

const ROLES = new Set(['parent', 'child', 'elder']);
const REPEATS = new Set(['none', 'daily', 'weekly']);
const TASK_STATUSES = new Set(['pending', 'done', 'confirmed', 'overdue']);
const INVITE_TTL_MS = 10 * 60 * 1000;

function roleDisplayLabel(role) {
  if (role === 'parent') return 'Phụ huynh';
  if (role === 'elder') return 'Ông/Bà';
  return 'Con';
}

function todayVietnamDateString(now = new Date()) {
  return new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Ho_Chi_Minh' }).format(now);
}

/**
 * Gia đình (Schema V2): tạo nhà, mời bằng mã 6 số (CSDL lưu hash), quản lý
 * thành viên/vai trò, nhóm chat gia đình, cảnh báo, ngưỡng mất tín hiệu và
 * việc nhà (occurrence + reminder). Phụ huynh (parent) quản trị; con (child)
 * nhận việc/cảnh báo. Ngoài gia đình bị 403 ở mọi endpoint theo familyId.
 */
export function createFamiliesRouter({
  repos,
  realtime = null,
  fcmService = null,
  telemetry = null,
  enableRateLimit = true,
  joinRateLimitOptions = {},
} = {}) {
  const router = Router();

  const badRequest = (msg) => httpError(400, 'BAD_REQUEST', msg);

  function parseRelation(value) {
    if (value === undefined || value === null) return null;
    const relation = String(value).trim();
    if (!relation || relation.length > 64) throw badRequest('relation must be 1-64 characters');
    return relation;
  }

  function parseRole(value, { required = true } = {}) {
    if (value === undefined || value === null) {
      if (required) throw badRequest("role must be 'parent', 'child', or 'elder'");
      return null;
    }
    const role = String(value).trim();
    if (!ROLES.has(role)) throw badRequest("role must be 'parent', 'child', or 'elder'");
    return role;
  }

  function parseOptionalTime(value, field) {
    if (value === undefined) return undefined;
    if (value === null) return null;
    const d = new Date(value);
    if (Number.isNaN(d.getTime())) throw badRequest(`${field} must be a valid ISO timestamp`);
    return d.toISOString();
  }

  async function requireFamily(familyId, uid) {
    const family = await repos.families.getFamily(familyId, uid);
    if (!family) throw httpError(404, 'NOT_FOUND', 'Family not found');
    return family;
  }

  async function requireMember(familyId, uid) {
    const family = await requireFamily(familyId, uid);
    const me = family.members.find((m) => m.uid === uid);
    if (!me) throw httpError(403, 'FORBIDDEN', 'Not a member of this family');
    return { family, me };
  }

  async function requireParent(familyId, uid) {
    const { family, me } = await requireMember(familyId, uid);
    if (me.role !== 'parent') {
      throw httpError(403, 'FORBIDDEN', 'Only a parent can do this');
    }
    return { family, me };
  }

  // Nạp tên/email từ token nếu hồ sơ chưa đồng bộ, để danh sách thành viên
  // không hiện placeholder 'Người dùng' ngay sau khi tạo/tham gia nhà.
  async function ensureOwnProfile(req) {
    try {
      const existing = await repos.users.getByUid(req.uid);
      const needsName = !existing?.displayName || existing.displayName === 'Người dùng';
      const needsEmail = !existing?.email;
      if ((needsName && req.user?.name) || (needsEmail && req.email)) {
        await repos.users.upsertProfile(req.uid, {
          displayName: needsName ? req.user?.name : undefined,
          email: needsEmail ? req.email : undefined,
        });
      }
    } catch {
      // Không chặn luồng gia đình vì đồng bộ hồ sơ.
    }
  }

  async function emitFamilyUpdated(familyId, extraUids = []) {
    const family = await repos.families.getFamily(familyId).catch(() => null);
    const uids = new Set([...(family?.members.map((m) => m.uid) ?? []), ...extraUids]);
    realtime?.emitToUsers([...uids], 'family:updated', { family });
    return family;
  }

  // --- Tạo / liệt kê gia đình ---
  router.post('/', async (req, res, next) => {
    try {
      const name = String(req.body?.name ?? '').trim();
      if (!name || name.length > 160) {
        return next(badRequest('name is required (max 160 characters)'));
      }
      const relation = parseRelation(req.body?.relation);
      await ensureOwnProfile(req);
      const family = await repos.families.createFamily({
        id: `fam_${crypto.randomUUID()}`,
        name,
        createdBy: req.uid,
        relation,
      });
      realtime?.emitToUsers([req.uid], 'family:updated', { family });
      res.status(201).json({ family });
    } catch (err) {
      next(err);
    }
  });

  router.get('/me', async (req, res, next) => {
    try {
      const families = await repos.families.listForUser(req.uid);
      for (const family of families) {
        const member = family.members.find(m => m.uid === req.uid);
        if (member?.locationPaused) {
          const state = await repos.families.readLocationBreak(family.id, req.uid);
          member.hideEmergencyPosition = state.mode === 'off';
        }
      }
      res.json({ families });
    } catch (err) {
      next(err);
    }
  });

  // --- Lời mời trực tiếp theo Email (Chấp nhận / Từ chối) ---
  router.get('/invitations/incoming', async (req, res, next) => {
    try {
      const invitations = await repos.families.listIncomingInvitations(req.uid, req.email);
      res.json({ invitations });
    } catch (err) {
      next(err);
    }
  });

  router.post('/invitations/:invitationId/respond', async (req, res, next) => {
    try {
      const invitationId = String(req.params.invitationId ?? '').trim();
      const accept = req.body?.accept === true;
      const existing = await repos.families.getEmailInvitationById(invitationId);
      if (!existing) return next(httpError(404, 'INVITE_NOT_FOUND', 'Invitation not found'));
      if (existing.status !== 'pending') {
        return next(httpError(409, 'INVITE_USED', 'Invitation already responded or revoked'));
      }
      if (Date.now() >= new Date(existing.expiresAt).getTime()) {
        return next(httpError(400, 'INVITE_EXPIRED', 'Invitation has expired'));
      }
      const normEmail = req.email ? String(req.email).trim().toLowerCase() : null;
      const isRecipient =
        existing.recipientUid === req.uid ||
        (normEmail && existing.recipientEmail && existing.recipientEmail.toLowerCase() === normEmail);
      if (!isRecipient) {
        return next(httpError(403, 'FORBIDDEN', 'This invitation is not addressed to you'));
      }

      await ensureOwnProfile(req);
      const responded = await repos.families.respondEmailInvitation(invitationId, req.uid, accept);
      if (!responded) {
        return next(httpError(409, 'INVITE_USED', 'Invitation already responded or expired'));
      }

      let family = null;
      if (accept) {
        const already = await repos.families.getMember(existing.familyId, req.uid);
        if (!already) {
          await repos.families.addMember({
            familyId: existing.familyId,
            uid: req.uid,
            role: existing.role,
            relation: existing.relation,
          });
        }
        family = await repos.families.getFamily(existing.familyId, req.uid);
        await emitFamilyUpdated(existing.familyId, [req.uid, existing.invitedByUid]);
        const joinedMember = family?.members?.find((m) => m.uid === req.uid);
        const joinedName = joinedMember?.displayName || req.displayName || 'Thành viên mới';
        const roleText = roleDisplayLabel(existing.role);
        const relText = existing.relation ? ` (${existing.relation})` : '';
        await createFamilyAlert({
          repos,
          realtime,
          fcmService,
          familyId: existing.familyId,
          childUid: req.uid,
          type: 'member_joined',
          title: `${joinedName} đã gia nhập gia đình`,
          body: `Đã tham gia gia đình "${family?.name ?? ''}" với vai trò ${roleText}${relText}.`,
          metadata: { memberUid: req.uid, role: existing.role, via: 'email_invitation' },
          recipientUids: (family?.members ?? []).filter((m) => m.uid !== req.uid).map((m) => m.uid),
        }).catch(() => null);
      } else {
        realtime?.emitToUsers([req.uid, existing.invitedByUid], 'family:invitation', {
          invitation: responded,
        });
      }
      res.json({ invitation: responded, family });
    } catch (err) {
      next(err);
    }
  });

  // Tham gia bằng mã mời 6 số (dùng 1 lần, TTL 10 phút).
  // Limiter riêng chống brute-force: chỉ tính lần nhập sai/thất bại theo UID+IP.
  const joinLimiter = enableRateLimit
    ? createCodeAttemptRateLimit({
        limiterName: 'family_join_code',
        telemetry,
        ...joinRateLimitOptions,
      })
    : null;
  router.post('/join', ...(joinLimiter ?? []), async (req, res, next) => {
    try {
      const code = String(req.body?.code ?? '').trim();
      if (!/^\d{6}$/.test(code)) return next(badRequest('code must be a 6-digit string'));
      const invite = await repos.families.getInviteCode(code);
      if (!invite) return next(httpError(404, 'INVITE_NOT_FOUND', 'Invite code not found'));
      if (invite.status !== 'active') {
        return next(httpError(409, 'INVITE_USED', 'Invite code already used or revoked'));
      }
      if (Date.now() >= new Date(invite.expiresAt).getTime()) {
        return next(httpError(400, 'INVITE_EXPIRED', 'Invite code has expired'));
      }
      const already = await repos.families.getMember(invite.familyId, req.uid);
      if (already) {
        return next(httpError(409, 'ALREADY_MEMBER', 'Already a member of this family'));
      }
      await ensureOwnProfile(req);
      const consumed = await repos.families.consumeInviteCode(code, req.uid);
      if (!consumed) {
        return next(httpError(409, 'INVITE_USED', 'Invite code already used or revoked'));
      }
      const member = await repos.families.addMember({
        familyId: invite.familyId,
        uid: req.uid,
        role: invite.role,
        relation: invite.relation,
      });
      if (!member || member.conflict) {
        return next(httpError(409, 'ALREADY_MEMBER', 'Already a member of this family'));
      }
      const family = await repos.families.getFamily(invite.familyId, req.uid);
      await emitFamilyUpdated(invite.familyId);
      const joinedMember = family?.members?.find((m) => m.uid === req.uid);
      const joinedName = joinedMember?.displayName || req.displayName || 'Thành viên mới';
      const roleText = roleDisplayLabel(invite.role);
      const relText = invite.relation ? ` (${invite.relation})` : '';
      await createFamilyAlert({
        repos,
        realtime,
        fcmService,
        familyId: invite.familyId,
        childUid: req.uid,
        type: 'member_joined',
        title: `${joinedName} đã gia nhập gia đình`,
        body: `Đã tham gia gia đình "${family?.name ?? ''}" qua mã mời với vai trò ${roleText}${relText}.`,
        metadata: { memberUid: req.uid, role: invite.role, via: 'invite_code' },
        recipientUids: (family?.members ?? []).filter((m) => m.uid !== req.uid).map((m) => m.uid),
      }).catch(() => null);
      res.json({ family });
    } catch (err) {
      next(err);
    }
  });

  router.get('/:familyId', async (req, res, next) => {
    try {
      const { family } = await requireMember(req.params.familyId, req.uid);
      res.json({ family });
    } catch (err) {
      next(err);
    }
  });

  // --- Mã mời ---
  router.post('/:familyId/invite-codes', async (req, res, next) => {
    try {
      const { family } = await requireParent(req.params.familyId, req.uid);
      const role = parseRole(req.body?.role);
      const relation = parseRelation(req.body?.relation);
      const expiresAt = new Date(Date.now() + INVITE_TTL_MS).toISOString();
      let invite = null;
      for (let attempt = 0; attempt < 20 && !invite; attempt += 1) {
        const code = String(crypto.randomInt(0, 1000000)).padStart(6, '0');
        invite = await repos.families.createInviteCode({
          code,
          familyId: family.id,
          role,
          relation,
          createdBy: req.uid,
          expiresAt,
        });
      }
      if (!invite) return next(httpError(500, 'INTERNAL_ERROR', 'Could not generate invite code'));
      res.status(201).json({
        code: invite.code,
        expiresAt: invite.expiresAt,
        role: invite.role,
        relation: invite.relation,
        familyId: family.id,
      });
    } catch (err) {
      next(err);
    }
  });

  // --- Gửi / xem / hủy lời mời trực tiếp theo Email ---
  router.get('/:familyId/invitations', async (req, res, next) => {
    try {
      const { family } = await requireParent(req.params.familyId, req.uid);
      const invitations = await repos.families.listFamilyInvitations(family.id);
      res.json({ invitations });
    } catch (err) {
      next(err);
    }
  });

  router.post('/:familyId/invitations', async (req, res, next) => {
    try {
      const { family } = await requireParent(req.params.familyId, req.uid);
      const email = String(req.body?.email ?? '').trim().toLowerCase();
      if (!email || !email.includes('@')) {
        return next(badRequest('Valid recipient email is required'));
      }
      if (req.email && email === String(req.email).trim().toLowerCase()) {
        return next(badRequest('Cannot invite yourself'));
      }
      const role = parseRole(req.body?.role ?? 'child');
      const relation = parseRelation(req.body?.relation);
      const expiresAt = new Date(Date.now() + 7 * 24 * 60 * 60 * 1000).toISOString();
      await ensureOwnProfile(req);
      const created = await repos.families.createEmailInvitation({
        familyId: family.id,
        invitedByUid: req.uid,
        recipientEmail: email,
        role,
        relation,
        expiresAt,
      });
      if (created?.conflict === 'ALREADY_MEMBER') {
        return next(httpError(409, 'ALREADY_MEMBER', 'Người này đã là thành viên trong gia đình'));
      }
      if (created?.conflict === 'ALREADY_INVITED') {
        return next(httpError(409, 'ALREADY_INVITED', 'Đã gửi lời mời đang chờ phản hồi cho email này'));
      }
      if (!created) return next(httpError(500, 'INTERNAL_ERROR', 'Could not create invitation'));

      const notifyUids = [req.uid];
      if (created.recipientUid) notifyUids.push(created.recipientUid);
      realtime?.emitToUsers(notifyUids, 'family:invitation', { invitation: created });
      res.status(201).json({ invitation: created });
    } catch (err) {
      next(err);
    }
  });

  router.delete('/:familyId/invitations/:invitationId', async (req, res, next) => {
    try {
      const { family } = await requireParent(req.params.familyId, req.uid);
      const revoked = await repos.families.revokeEmailInvitation(
        family.id,
        String(req.params.invitationId ?? '').trim(),
      );
      if (!revoked) return next(httpError(404, 'NOT_FOUND', 'Invitation not found'));
      const notifyUids = [req.uid];
      if (revoked.recipientUid) notifyUids.push(revoked.recipientUid);
      realtime?.emitToUsers(notifyUids, 'family:invitation', { revokedId: revoked.id });
      res.json({ ok: true, id: revoked.id });
    } catch (err) {
      next(err);
    }
  });

  // --- Thành viên ---
  router.post('/:familyId/members', async (req, res, next) => {
    try {
      const { family } = await requireParent(req.params.familyId, req.uid);
      const uid = String(req.body?.uid ?? '').trim();
      if (!uid) return next(badRequest('uid is required'));
      const role = parseRole(req.body?.role ?? 'child');
      const relation = parseRelation(req.body?.relation);
      const member = await repos.families.addMember({ familyId: family.id, uid, role, relation });
      if (!member) return next(httpError(404, 'NOT_FOUND', 'Family not found'));
      if (member.conflict) {
        return next(httpError(409, 'ALREADY_MEMBER', 'Already a member of this family'));
      }
      await emitFamilyUpdated(family.id);
      res.status(201).json({ member });
    } catch (err) {
      next(err);
    }
  });

  router.patch('/:familyId/members/:uid', async (req, res, next) => {
    try {
      const { family } = await requireParent(req.params.familyId, req.uid);
      const targetUid = String(req.params.uid ?? '').trim();
      const target = family.members.find((m) => m.uid === targetUid);
      if (!target) return next(httpError(404, 'NOT_FOUND', 'Family member not found'));
      const role = req.body?.role === undefined ? undefined : parseRole(req.body.role);
      const relation =
        req.body?.relation === undefined ? undefined : parseRelation(req.body.relation);
      if (role === undefined && relation === undefined) {
        return next(badRequest('role or relation is required'));
      }
      if (target.role === 'parent' && role && role !== 'parent') {
        const parents = family.members.filter((m) => m.role === 'parent');
        if (parents.length <= 1) {
          return next(
            httpError(409, 'LAST_PARENT', 'Cannot demote the last parent of the family'),
          );
        }
      }
      const member = await repos.families.updateMember(family.id, targetUid, { role, relation });
      await emitFamilyUpdated(family.id);
      const nextRoleText = roleDisplayLabel(member?.role ?? target.role);
      const nextRelText = member?.relation ? ` (${member.relation})` : '';
      await createFamilyAlert({
        repos,
        realtime,
        fcmService,
        familyId: family.id,
        childUid: targetUid,
        type: 'member_role_changed',
        title: `Đã cập nhật vai trò của ${target.displayName ?? 'thành viên'}`,
        body: `Vai trò hiện tại: ${nextRoleText}${nextRelText}.`,
        metadata: { memberUid: targetUid, role: member?.role ?? target.role },
        recipientUids: family.members.filter((m) => m.uid !== req.uid).map((m) => m.uid),
      }).catch(() => null);
      res.json({ member });
    } catch (err) {
      next(err);
    }
  });

  router.delete('/:familyId/members/:uid', async (req, res, next) => {
    try {
      const familyId = req.params.familyId;
      const rawTarget = String(req.params.uid ?? '').trim();
      const isSelfLeave = rawTarget === 'me' || rawTarget === req.uid;
      const targetUid = isSelfLeave ? req.uid : rawTarget;

      let family;
      if (isSelfLeave) {
        ({ family } = await requireMember(familyId, req.uid));
      } else {
        ({ family } = await requireParent(familyId, req.uid));
      }
      const target = family.members.find((m) => m.uid === targetUid);
      if (!target) return next(httpError(404, 'NOT_FOUND', 'Family member not found'));

      // Ràng buộc bảo vệ trẻ em: tài khoản con vị thành niên / chưa xác định tuổi không tự rời gia đình;
      // thành viên đã từ đủ 18 tuổi (independent) không bị khóa cưỡng chế theo vai trò con.
      if (isSelfLeave && target.role === 'child' && target.ageGroup !== 'independent') {
        return next(
          httpError(
            403,
            'CHILD_CANNOT_LEAVE',
            'Tài khoản con không thể tự rời khỏi gia đình. Chỉ phụ huynh mới có quyền quản lý thành viên.',
          ),
        );
      }

      // Phụ huynh cuối cùng không được rời/bị xóa khi nhà còn thành viên khác;
      // thành viên duy nhất rời thì gia đình bị xóa theo.
      if (target.role === 'parent' && family.members.length > 1) {
        const parents = family.members.filter((m) => m.role === 'parent');
        if (parents.length <= 1) {
          return next(
            httpError(409, 'LAST_PARENT', 'The last parent cannot leave while members remain'),
          );
        }
      }
      const result = await repos.families.removeMember(familyId, targetUid);
      if (result?.forbidden) {
        return next(httpError(403, 'GUARDIAN_LOCKED',
          'Cannot remove a guardian-locked member before the guardian unlocks'));
      }
      await emitFamilyUpdated(familyId, family.members.map((m) => m.uid));
      if (!result?.familyDeleted) {
        const remaining = family.members.filter((m) => m.uid !== targetUid);
        const actorUid = remaining.some((m) => m.uid === req.uid)
          ? req.uid
          : remaining[0]?.uid;
        if (actorUid) {
          await createFamilyAlert({
            repos,
            realtime,
            fcmService,
            familyId,
            childUid: actorUid,
            type: 'member_removed',
            title: isSelfLeave
              ? `${target.displayName ?? 'Thành viên'} đã rời gia đình`
              : `${target.displayName ?? 'Thành viên'} đã được xóa khỏi gia đình`,
            body: `${target.displayName ?? 'Thành viên'} không còn trong gia đình "${family.name}".`,
            metadata: { removedUid: targetUid, isSelfLeave },
            recipientUids: remaining.filter((m) => m.uid !== req.uid).map((m) => m.uid),
          }).catch(() => null);
        }
      }
      res.json({ ok: true, removedUid: targetUid, familyDeleted: Boolean(result?.familyDeleted) });
    } catch (err) {
      next(err);
    }
  });

  // --- Ngưỡng mất tín hiệu theo con ---
  router.put('/:familyId/members/:uid/signal-settings', async (req, res, next) => {
    try {
      const { family } = await requireParent(req.params.familyId, req.uid);
      const targetUid = String(req.params.uid ?? '').trim();
      const target = family.members.find((m) => m.uid === targetUid);
      if (!target) return next(httpError(404, 'NOT_FOUND', 'Family member not found'));
      if (target.role !== 'child' && target.role !== 'elder') {
        return next(badRequest('Signal settings only apply to a child or elder member'));
      }
      const threshold = Number(req.body?.thresholdMinutes);
      if (
        !Number.isInteger(threshold) ||
        threshold < 0 ||
        threshold > 1440
      ) {
        return next(badRequest('thresholdMinutes must be 0 (off) or between 1 and 1440'));
      }
      const member = await repos.families.setSignalSettings(family.id, targetUid, threshold);
      res.json({
        signalSettings: { familyId: family.id, uid: targetUid, thresholdMinutes: threshold },
        member,
      });
    } catch (err) {
      next(err);
    }
  });

  // --- Chính sách giám hộ theo độ tuổi & xác nhận ngày sinh có kiểm soát (Giai đoạn 1/3) ---
  // Only the owner and their current guardian can read a pending request.
  router.get('/:familyId/location-break', async (req, res, next) => {
    try {
      const { family, me } = await requireMember(req.params.familyId, req.uid);
      const requests = [];
      let own = {};
      for (const m of family.members) {
        if (m.uid !== req.uid && !(me.role === 'parent' &&
            m.guardianPolicy?.guardianUid === req.uid &&
            m.guardianPolicy.requiresGuardianApprovalForRoutinePause)) continue;
        const b = await repos.families.readLocationBreak(family.id, m.uid);
        if (b.until && Date.parse(b.until) <= Date.now()) continue;
        if (m.uid === req.uid) own = b;
        else if (b.mode === 'request' && b.guardian === req.uid) {
          requests.push({ uid: m.uid, id: b.id, minutes: b.minutes });
        }
      }
      res.json({ own, requests });
    } catch (err) { next(err); }
  });

  router.post('/:familyId/location-break', async (req, res, next) => {
    try {
      const { family, me } = await requireMember(req.params.familyId, req.uid);
      const body = req.body ?? {};
      const owner = family.members.find(m => m.uid === (body.uid ?? req.uid));
      if (!owner) throw httpError(404, 'NOT_FOUND', 'Không tìm thấy thành viên.');
      const previous = await repos.families.readLocationBreak(family.id, owner.uid);
      const value = breakDecision({ actor: me, owner, previous, body });
      if (!await repos.families.saveLocationBreak(family.id, owner.uid, previous, value)) {
        throw httpError(409, 'STALE', 'Dữ liệu vừa thay đổi. Hãy tải lại.');
      }
      const recipients = family.members.map(m => m.uid);
      if (publicBreak(value).locationPaused) {
        realtime?.emitToUsers(recipients.filter(id => id !== owner.uid), 'location:updated',
          { uid: owner.uid, isSharing: false, encryptedPos: null });
      }
      realtime?.emitToUsers(recipients, 'family:privacy', { familyId: family.id });
      const p = owner.guardianPolicy;
      const decision = req.uid !== owner.uid;
      const request = value.mode === 'request';
      const notify = request || (body.action === 'pause' && p.notifyGuardianOnRoutinePause);
      const recipient = decision ? owner.uid : notify ? p.guardianUid : null;
      if (recipient) {
        const message = decision
          ? (body.action === 'approve' ? 'Yêu cầu tạm dừng đã được đồng ý.' : 'Yêu cầu tạm dừng đã bị từ chối.')
          : request ? `${owner.displayName} xin tạm dừng ${value.minutes} phút. Mở Quyền riêng tư & Giám hộ để phản hồi.`
          : `${owner.displayName} đã tạm dừng chia sẻ vị trí.`;
        const data = { type: 'family_privacy', familyId: family.id };
        realtime?.emitToUsers([recipient], 'family:privacy-notice', { ...data, message });
        try {
          const rows = await repos.users.getFcmTokensByUids([recipient]);
          const tokens = rows.map(r => typeof r === 'string' ? r : r.fcmToken ?? r.fcm_token).filter(Boolean);
          if (tokens.length) await fcmService?.sendFamilyAlertNotification?.({
            tokens, title: 'Chia sẻ vị trí', body: message, data,
          });
        } catch { /* The pending request remains available in the privacy screen. */ }
      }
      res.json({ ok: true });
    } catch (err) { next(err); }
  });

  router.get('/:familyId/members/:uid/guardian-policy', async (req, res, next) => {
    try {
      const { family } = await requireMember(req.params.familyId, req.uid);
      const rawTarget = String(req.params.uid ?? '').trim();
      const targetUid = rawTarget === 'me' ? req.uid : rawTarget;
      const target = family.members.find((m) => m.uid === targetUid);
      if (!target) return next(httpError(404, 'NOT_FOUND', 'Family member not found'));
      res.json({
        familyId: family.id,
        uid: target.uid,
        role: target.role,
        relation: target.relation,
        ageGroup: target.ageGroup ?? 'unknown',
        guardianPolicy: target.guardianPolicy ?? null,
      });
    } catch (err) {
      next(err);
    }
  });

  router.patch('/:familyId/members/me/sharing-policy', async (req, res, next) => {
    try {
      const { family } = await requireMember(req.params.familyId, req.uid);
      const hasCanView = typeof req.body?.canViewLocation === 'boolean';
      const hasEmergencyOnly = typeof req.body?.emergencyOnlySharing === 'boolean';
      if (!hasCanView && !hasEmergencyOnly) {
        return next(
          badRequest('boolean canViewLocation or emergencyOnlySharing is required'),
        );
      }
      const result = await repos.families.updateOwnFamilySharingPolicy?.(
        family.id,
        req.uid,
        {
          canViewLocation: hasCanView ? req.body.canViewLocation : undefined,
          emergencyOnlySharing: hasEmergencyOnly ? req.body.emergencyOnlySharing : undefined,
        },
      );
      if (!result || result.notFound) {
        return next(httpError(404, 'NOT_FOUND', 'Family member not found'));
      }
      if (result.forbidden) {
        return next(
          httpError(
            result.status ?? 403,
            result.reason ?? 'GUARDIAN_LOCKED',
            result.message ?? 'Không thể thay đổi chính sách chia sẻ vị trí hiện tại.',
          ),
        );
      }
      await emitFamilyUpdated(family.id);
      res.json({
        member: result.member,
        guardianPolicy: result.guardianPolicy,
      });
    } catch (err) {
      next(err);
    }
  });

  const blockForeignBirthDateEdit = async (req, res, next) => {
    try {
      const { family, me } = await requireMember(req.params.familyId, req.uid);
      const rawTarget = String(req.params.uid ?? '').trim();
      const targetUid = rawTarget === 'me' ? req.uid : rawTarget;
      const target = family.members.find((m) => m.uid === targetUid);
      if (!target) return next(httpError(404, 'NOT_FOUND', 'Family member not found'));
      if (targetUid === req.uid) {
        return next(
          badRequest('Use PUT /api/users/me/birth-date to update your own birth date'),
        );
      }
      if (me.role !== 'parent') {
        return next(httpError(403, 'FORBIDDEN', 'Only account owner can set their birth date'));
      }
      if (target.ageGroup === 'independent') {
        return next(
          httpError(
            403,
            'ADULT_BIRTH_DATE_PROTECTED',
            'Không cho phép phụ huynh chỉnh sửa ngày sinh của người trưởng thành để áp đặt giám hộ.',
          ),
        );
      }
      return next(
        httpError(
          403,
          'BIRTH_DATE_OWNER_ONLY',
          'Không cho phép chỉnh sửa ngày sinh của thành viên khác; phụ huynh chỉ xác nhận ngày sinh đã khai báo.',
        ),
      );
    } catch (err) {
      next(err);
    }
  };

  router.put('/:familyId/members/:uid/birth-date', blockForeignBirthDateEdit);
  router.patch('/:familyId/members/:uid/birth-date', blockForeignBirthDateEdit);

  router.post('/:familyId/members/:uid/birth-date/confirm', async (req, res, next) => {
    try {
      const { family } = await requireMember(req.params.familyId, req.uid);
      const targetUid = String(req.params.uid ?? '').trim();
      const result = await repos.families.confirmMemberBirthDate?.(
        family.id,
        req.uid,
        targetUid,
        { expectedBirthDate: req.body?.birthDate },
      );
      if (!result) {
        return next(httpError(501, 'NOT_IMPLEMENTED', 'Birth date confirmation unavailable'));
      }
      if (result.error) {
        return next(httpError(result.status ?? 403, result.code, result.message));
      }
      await emitFamilyUpdated(family.id);
      realtime?.emitToUsers(family.members.map(m => m.uid), 'family:privacy', { familyId: family.id });
      res.json({
        confirmation: result.confirmation,
        member: result.member,
      });
    } catch (err) {
      next(err);
    }
  });

  // --- Cảnh báo ---
  const PARENT_ONLY_ALERT_TYPES = new Set([
    'safe_zone_exit',
    'safe_zone_enter',
    'task_done',
    'task_overdue',
    'protection_health_degraded',
    'gps_disabled',
    'pickup_request',
  ]);

  router.get('/:familyId/alerts', async (req, res, next) => {
    try {
      const { family, me } = await requireMember(req.params.familyId, req.uid);
      let alerts = await repos.families.listAlerts(family.id, {
        limit: Number(req.query.limit ?? 50),
        viewerRole: me.role,
      });
      if (me.role !== 'parent') {
        alerts = alerts.filter((a) => {
          if (a.notifyScope === 'parents_only') return false;
          if (PARENT_ONLY_ALERT_TYPES.has(a.type)) return false;
          if (
            (a.type === 'signal_lost' || a.type === 'signal_recovered') &&
            a.childUid === req.uid
          ) {
            return false;
          }
          if (a.type === 'member_joined' && a.childUid === req.uid) return false;
          if (
            (a.type === 'task_assigned' ||
              a.type === 'task_reminder' ||
              a.type === 'task_confirmed') &&
            a.childUid &&
            a.childUid !== req.uid
          ) {
            return false;
          }
          return true;
        });
      }
      res.json({ alerts });
    } catch (err) {
      next(err);
    }
  });

  router.post('/:familyId/alerts/:alertId/read', async (req, res, next) => {
    try {
      const { family } = await requireMember(req.params.familyId, req.uid);
      const alert = await repos.families.markAlertRead(family.id, req.params.alertId, req.uid);
      if (!alert) return next(httpError(404, 'NOT_FOUND', 'Alert not found'));
      res.json({ alert });
    } catch (err) {
      next(err);
    }
  });

  // --- "Đón con với" (Discreet Fake-Call + Parent Location Ping, R4.1) ---
  const FORBIDDEN_PICKUP_KEYS = new Set([
    'lat',
    'lng',
    'latitude',
    'longitude',
    'note',
    'message',
    'plaintext',
    'noteplaintext',
    'note_plaintext',
    'locationplaintext',
    'address',
  ]);

  function findForbiddenPickupKey(value, visited = new Set()) {
    if (!value || typeof value !== 'object') return null;
    if (visited.has(value)) return null;
    visited.add(value);
    if (Array.isArray(value)) {
      for (const item of value) {
        const hit = findForbiddenPickupKey(item, visited);
        if (hit) return hit;
      }
      return null;
    }
    for (const [k, v] of Object.entries(value)) {
      if (FORBIDDEN_PICKUP_KEYS.has(String(k).trim().toLowerCase())) return k;
      const nested = findForbiddenPickupKey(v, visited);
      if (nested) return nested;
    }
    return null;
  }

  function checkEncryptedStringField(fieldName, value) {
    if (value === undefined || value === null) return null;
    if (typeof value !== 'string') {
      return `${fieldName} (must be encrypted string)`;
    }
    const trimmed = value.trim();
    if (/^-?\d{1,2}\.\d+\s*,\s*-?\d{1,3}\.\d+$/.test(trimmed)) {
      return `${fieldName} (plaintext coordinates)`;
    }
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        const parsed = JSON.parse(trimmed);
        const hit = findForbiddenPickupKey(parsed);
        if (hit) return hit;
      } catch {
        // Non-JSON ciphertext string
      }
    }
    return null;
  }

  router.post('/:familyId/pickup-ping', async (req, res, next) => {
    try {
      const { family, me } = await requireMember(req.params.familyId, req.uid);
      const body = req.body ?? {};

      const forbiddenKey =
        findForbiddenPickupKey(body) ??
        checkEncryptedStringField('encryptedLocation', body.encryptedLocation) ??
        checkEncryptedStringField('encryptedNote', body.encryptedNote);
      if (forbiddenKey) {
        return next(
          httpError(
            400,
            'ZERO_KNOWLEDGE_VIOLATION',
            `Plaintext field "${forbiddenKey}" is forbidden by Zero-Knowledge policy.`,
          ),
        );
      }

      const encryptedLocation =
        typeof body.encryptedLocation === 'string' ? body.encryptedLocation.trim() : '';
      if (!encryptedLocation) {
        return next(badRequest('encryptedLocation is required'));
      }

      const encryptedNote =
        typeof body.encryptedNote === 'string' && body.encryptedNote.trim()
          ? body.encryptedNote.trim()
          : null;

      const recipientKeys =
        body.recipientKeys &&
        typeof body.recipientKeys === 'object' &&
        !Array.isArray(body.recipientKeys)
          ? body.recipientKeys
          : {};

      const callerLabel =
        typeof body.callerLabel === 'string' && body.callerLabel.trim()
          ? body.callerLabel.trim().slice(0, 64)
          : 'Mẹ';

      const profile = await repos.users.getByUid(req.uid).catch(() => null);
      const requesterName = profile?.displayName || me.displayName || req.user?.name || 'Thành viên';

      const alert = await repos.families.createAlert({
        id: `falert_${crypto.randomUUID()}`,
        familyId: family.id,
        childUid: req.uid,
        type: 'pickup_request',
        notifyScope: 'parents_only',
        title: `${requesterName} gửi yêu cầu Đón con với`,
        body: 'Yêu cầu đón an toàn kèm vị trí mã hóa E2EE.',
        metadata: {
          callerLabel,
          encryptedLocation,
          encryptedNote,
          recipientKeys,
          requesterUid: req.uid,
          requesterName,
        },
      });

      const parentUids = (family.members ?? [])
        .filter((m) => m.role === 'parent' && m.uid !== req.uid)
        .map((m) => m.uid);

      if (parentUids.length > 0) {
        realtime?.emitToUsers?.(parentUids, 'family:alert', alert);
        try {
          const tokenRows = await repos.users?.getFcmTokensByUids?.(parentUids);
          const tokens = (Array.isArray(tokenRows) ? tokenRows : [])
            .map((row) => (typeof row === 'string' ? row : row.fcmToken ?? row.fcm_token))
            .filter((t) => typeof t === 'string' && t.trim().length > 0);
          if (tokens.length > 0) {
            await fcmService?.sendFamilyAlertNotification?.({
              tokens,
              title: alert.title,
              body: alert.body,
              data: {
                type: 'family_alert',
                alertType: 'pickup_request',
                alertId: alert.id,
                familyId: family.id,
                childUid: req.uid,
              },
            });
          }
        } catch {
          // Non-fatal FCM failure
        }
      }

      res.status(201).json({ ok: true, alert });
    } catch (err) {
      next(err);
    }
  });

  // --- Việc nhà ---
  function parseTaskFields(body, { partial = false } = {}) {
    const out = {};
    if (!partial || body.title !== undefined) {
      const title = String(body.title ?? '').trim();
      if (!title || title.length > 200) throw badRequest('title is required (max 200 characters)');
      out.title = title;
    }
    if (body.description !== undefined) {
      const description = String(body.description ?? '');
      if (description.length > 1000) throw badRequest('description must be at most 1000 characters');
      out.description = description;
    } else if (!partial) {
      out.description = '';
    }
    const remindAt = parseOptionalTime(body.remindAt, 'remindAt');
    if (remindAt !== undefined) out.remindAt = remindAt;
    else if (!partial) out.remindAt = null;
    const dueAt = parseOptionalTime(body.dueAt, 'dueAt');
    if (dueAt !== undefined) out.dueAt = dueAt;
    else if (!partial) out.dueAt = null;
    if (body.category !== undefined) {
      const category = String(body.category).trim();
      if (!['meal', 'chore', 'study', 'medicine', 'sleep', 'errand', 'other'].includes(category)) {
        throw badRequest('Invalid task category');
      }
      out.category = category;
    } else if (!partial) {
      out.category = 'chore';
    }
    if (body.repeat !== undefined) {
      const repeat = String(body.repeat).trim();
      if (!REPEATS.has(repeat)) throw badRequest("repeat must be 'none', 'daily' or 'weekly'");
      out.repeat = repeat;
    } else if (!partial) {
      out.repeat = 'none';
    }
    if (out.remindAt && out.dueAt && out.remindAt > out.dueAt) {
      throw badRequest('remindAt must not be after dueAt');
    }
    return out;
  }

  const spawnNextOccurrence = (task) => repos.families.spawnNextOccurrence(task);

  function taskAudienceUids(family, assigneeUid, extraUids = []) {
    const uids = new Set(
      (family.members ?? [])
        .filter((m) => m.role === 'parent')
        .map((m) => m.uid),
    );
    if (assigneeUid) uids.add(assigneeUid);
    for (const u of extraUids) {
      if (u) uids.add(u);
    }
    return [...uids];
  }

  function parentAssignerLabel(member) {
    const rel = typeof member?.relation === 'string' ? member.relation.trim() : '';
    if (rel && rel.toLowerCase() !== 'phụ huynh' && rel.toLowerCase() !== 'parent') {
      return rel;
    }
    const name = typeof member?.displayName === 'string' ? member.displayName.trim() : '';
    return name || 'Bố mẹ';
  }

  router.post('/:familyId/tasks', async (req, res, next) => {
    try {
      const { family } = await requireParent(req.params.familyId, req.uid);
      const assigneeUid = String(req.body?.assigneeUid ?? '').trim();
      const assignee = family.members.find((m) => m.uid === assigneeUid);
      if (!assignee) return next(httpError(404, 'NOT_FOUND', 'Assignee is not a family member'));
      if (assignee.role !== 'child' && assignee.role !== 'elder') {
        return next(badRequest('Tasks can only be assigned to a child or elder member'));
      }
      const fields = parseTaskFields(req.body ?? {});
      const task = await repos.families.createTask({
        id: `ftask_${crypto.randomUUID()}`,
        familyId: family.id,
        createdBy: req.uid,
        assigneeUid,
        ...fields,
      });
      realtime?.emitToUsers(taskAudienceUids(family, assigneeUid), 'family:task', { task });
      const parentMember = family.members.find((m) => m.uid === req.uid);
      const callerLabel = parentAssignerLabel(parentMember);
      const remindHint = task.remindAt
        ? ` lúc ${new Date(task.remindAt).toLocaleTimeString('vi-VN', { hour: '2-digit', minute: '2-digit', timeZone: 'Asia/Ho_Chi_Minh' })}`
        : '';
      const noteHint = task.description ? ` — ${task.description.trim()}` : '';
      await createFamilyAlert({
        repos,
        realtime,
        fcmService,
        familyId: family.id,
        childUid: assigneeUid,
        type: 'task_assigned',
        title: `${callerLabel} giao việc cho con`,
        body: `${task.title}${remindHint} nhé!${noteHint}`,
        metadata: { taskId: task.id, assigneeUid },
        recipientUids: [assigneeUid],
      }).catch(() => null);
      res.status(201).json({ task });
    } catch (err) {
      next(err);
    }
  });

  router.get('/:familyId/tasks', async (req, res, next) => {
    try {
      const { family, me } = await requireMember(req.params.familyId, req.uid);
      let tasks = await repos.families.listTasks(family.id);
      if (me.role !== 'parent') tasks = tasks.filter((t) => t.assigneeUid === req.uid);
      const status = req.query.status ? String(req.query.status).trim() : null;
      if (status) {
        if (!TASK_STATUSES.has(status)) return next(badRequest('Invalid status filter'));
        tasks = tasks.filter((t) => t.status === status);
      }
      const date = req.query.date ? String(req.query.date).trim() : null;
      if (date) {
        if (!/^\d{4}-\d{2}-\d{2}$/.test(date)) return next(badRequest('date must be YYYY-MM-DD'));
        tasks = tasks.filter((t) => (t.dueAt ?? t.remindAt ?? '').startsWith(date));
      }
      if (req.query.assigneeUid) {
        tasks = tasks.filter((t) => t.assigneeUid === String(req.query.assigneeUid).trim());
      }
      res.json({ tasks });
    } catch (err) {
      next(err);
    }
  });

  router.patch('/:familyId/tasks/:taskId', async (req, res, next) => {
    try {
      const { family } = await requireParent(req.params.familyId, req.uid);
      const task = await repos.families.getTask(family.id, req.params.taskId);
      if (!task) return next(httpError(404, 'NOT_FOUND', 'Task not found'));
      if (task.status === 'done' || task.status === 'confirmed') {
        return next(httpError(409, 'TASK_CLOSED', 'Cannot edit a done/confirmed task'));
      }
      const patch = parseTaskFields(req.body ?? {}, { partial: true });
      if (req.body?.assigneeUid !== undefined) {
        const assigneeUid = String(req.body.assigneeUid).trim();
        const assignee = family.members.find((m) => m.uid === assigneeUid);
        if (!assignee || (assignee.role !== 'child' && assignee.role !== 'elder')) {
          return next(badRequest('Tasks can only be assigned to a child or elder member'));
        }
        patch.assigneeUid = assigneeUid;
      }
      // Đổi giờ nhắc sang tương lai -> cho phép nhắc lại; gia hạn việc quá hạn
      // -> về pending và cho phép báo quá hạn lại ở kỳ hạn mới.
      if (patch.remindAt && new Date(patch.remindAt).getTime() > Date.now()) {
        patch.remindedAt = null;
      }
      if (task.status === 'overdue' && patch.dueAt && new Date(patch.dueAt).getTime() > Date.now()) {
        patch.status = 'pending';
        patch.overdueAlertedAt = null;
      }
      const updated = await repos.families.updateTask(family.id, task.id, patch);
      realtime?.emitToUsers(taskAudienceUids(family, updated.assigneeUid), 'family:task', { task: updated });
      if (task.assigneeUid && task.assigneeUid !== updated.assigneeUid) {
        realtime?.emitToUsers([task.assigneeUid], 'family:task', {
          task: null,
          deletedTaskId: updated.id,
        });
        const parentMember = family.members.find((m) => m.uid === req.uid);
        const callerLabel = parentAssignerLabel(parentMember);
        await createFamilyAlert({
          repos,
          realtime,
          fcmService,
          familyId: family.id,
          childUid: updated.assigneeUid,
          type: 'task_assigned',
          title: `${callerLabel} giao việc cho con`,
          body: `${updated.title} nhé!`,
          metadata: { taskId: updated.id, assigneeUid: updated.assigneeUid },
          recipientUids: [updated.assigneeUid],
        }).catch(() => null);
      }
      res.json({ task: updated });
    } catch (err) {
      next(err);
    }
  });

  // Hủy việc = xóa (enum status theo hợp đồng không có 'cancelled').
  router.delete('/:familyId/tasks/:taskId', async (req, res, next) => {
    try {
      const { family } = await requireParent(req.params.familyId, req.uid);
      const existing = await repos.families.getTask(family.id, req.params.taskId);
      if (!existing) return next(httpError(404, 'NOT_FOUND', 'Task not found'));
      const deleted = await repos.families.deleteTask(family.id, req.params.taskId);
      if (!deleted) return next(httpError(404, 'NOT_FOUND', 'Task not found'));
      realtime?.emitToUsers(taskAudienceUids(family, existing.assigneeUid), 'family:task', {
        task: null,
        deletedTaskId: req.params.taskId,
      });
      res.json({ ok: true });
    } catch (err) {
      next(err);
    }
  });

  router.post('/:familyId/tasks/:taskId/done', async (req, res, next) => {
    try {
      const { family } = await requireMember(req.params.familyId, req.uid);
      const task = await repos.families.getTask(family.id, req.params.taskId);
      if (!task) return next(httpError(404, 'NOT_FOUND', 'Task not found'));
      if (task.assigneeUid !== req.uid) {
        return next(httpError(403, 'FORBIDDEN', 'Only the assigned child can mark this task done'));
      }
      if (task.status !== 'pending' && task.status !== 'overdue') {
        return next(httpError(409, 'TASK_CLOSED', 'Task is already done/confirmed'));
      }
      const updated = await repos.families.updateTask(family.id, task.id, {
        status: 'done',
        doneAt: new Date().toISOString(),
      });
      const nextTask = await spawnNextOccurrence(updated);
      const child = family.members.find((m) => m.uid === req.uid);
      const childName = child?.displayName?.trim() || 'Con';
      const alert = await createFamilyAlert({
        repos,
        realtime,
        fcmService,
        familyId: family.id,
        childUid: req.uid,
        type: 'task_done',
        title: `${childName} đã làm xong việc`,
        body: `${task.title}.`,
        metadata: { taskId: task.id },
        recipientUids: family.members.filter((m) => m.role === 'parent').map((m) => m.uid),
      });
      realtime?.emitToUsers(taskAudienceUids(family, task.assigneeUid), 'family:task', {
        task: updated,
        nextTask,
        alert,
      });
      res.json({ task: updated, nextTask });
    } catch (err) {
      next(err);
    }
  });

  router.post('/:familyId/tasks/:taskId/confirm', async (req, res, next) => {
    try {
      const { family } = await requireParent(req.params.familyId, req.uid);
      const task = await repos.families.getTask(family.id, req.params.taskId);
      if (!task) return next(httpError(404, 'NOT_FOUND', 'Task not found'));
      if (task.status !== 'done') {
        return next(httpError(409, 'TASK_NOT_DONE', 'Only a done task can be confirmed'));
      }
      const updated = await repos.families.updateTask(family.id, task.id, {
        status: 'confirmed',
        confirmedAt: new Date().toISOString(),
        confirmedBy: req.uid,
      });
      const nextTask = await spawnNextOccurrence(updated);
      realtime?.emitToUsers(taskAudienceUids(family, task.assigneeUid), 'family:task', {
        task: updated,
        nextTask,
      });
      const parentMember = family.members.find((m) => m.uid === req.uid);
      const parentName = parentMember?.displayName ?? 'Bố mẹ';
      await createFamilyAlert({
        repos,
        realtime,
        fcmService,
        familyId: family.id,
        childUid: task.assigneeUid,
        type: 'task_confirmed',
        title: 'Bố mẹ khen con giỏi lắm!',
        body: `${parentName} đã xem và khen con hoàn thành "${task.title}" rất tốt!`,
        metadata: { taskId: task.id, assigneeUid: task.assigneeUid },
        recipientUids: [task.assigneeUid],
      }).catch(() => null);
      res.json({ task: updated, nextTask });
    } catch (err) {
      next(err);
    }
  });

  // --- Nhóm chat gia đình (family_chats/family_messages E2EE) ---
  router.get('/:familyId/chat', async (req, res, next) => {
    try {
      const { family } = await requireMember(req.params.familyId, req.uid);
      const chat = await repos.chats.getByFamilyId(family.id);
      res.json({ chat });
    } catch (err) { next(err); }
  });

  router.get('/:familyId/chat/messages', async (req, res, next) => {
    try {
      const { family } = await requireMember(req.params.familyId, req.uid);
      const chat = await repos.chats.getByFamilyId(family.id);
      const messages = await repos.chats.listMessages(chat.chatId);
      res.json({ chat, messages });
    } catch (err) { next(err); }
  });

  router.post('/:familyId/chat/messages', async (req, res, next) => {
    try {
      const { family } = await requireMember(req.params.familyId, req.uid);
      const body = req.body ?? {};
      if ('plaintext' in body && body.plaintext !== null && body.plaintext !== undefined) {
        return next(httpError(400, 'ZERO_KNOWLEDGE_VIOLATION',
          'Plaintext message content is forbidden on server'));
      }
      if (!body.ciphertextBase64 || !body.nonceBase64 || !body.macBase64) {
        return next(badRequest('ciphertextBase64, nonceBase64, and macBase64 are required'));
      }
      const chat = await repos.chats.getByFamilyId(family.id);
      const message = await repos.chats.createMessage(chat.chatId, {
        id: String(body.id ?? crypto.randomUUID()).trim(),
        senderUid: req.uid,
        senderName: body.senderName ?? 'Thành viên',
        senderEmail: body.senderEmail ?? req.email ?? null,
        senderPhotoUrl: body.senderPhotoUrl ?? null,
        type: ['text', 'image', 'audio', 'location_pin'].includes(body.type) ? body.type : 'text',
        ciphertextBase64: String(body.ciphertextBase64),
        nonceBase64: String(body.nonceBase64),
        macBase64: String(body.macBase64),
        recipientKeys: (body.recipientKeys && typeof body.recipientKeys === 'object')
          ? body.recipientKeys : {},
        ephemeral: Boolean(body.ephemeral),
        ephemeralDuration: body.ephemeralDuration != null ? Number(body.ephemeralDuration) : null,
        ephemeralUntil: body.ephemeralUntil ?? null,
        status: 'sent',
        readBy: [],
      });
      realtime?.emitToRoom?.(`chat:${chat.chatId}`, 'chat:message', message);
      realtime?.emitToUsers(chat.members, 'chat:message', message);
      void notifyRecipients(repos.users, chat.members, req.uid, fcmService?.sendChatNotification,
        { chatId: chat.chatId, messageId: message.id, familyId: family.id });
      res.status(201).json({ chat, message });
    } catch (err) { next(err); }
  });

  // --- Vai trò Ông/Bà (R4.4): Chào buổi sáng & Nhắc uống thuốc ---
  router.post('/:familyId/elder-checkin', async (req, res, next) => {
    try {
      const { family, me } = await requireMember(req.params.familyId, req.uid);
      const checkinDate = todayVietnamDateString();
      const note =
        typeof req.body?.note === 'string' && req.body.note.trim()
          ? req.body.note.trim().slice(0, 300)
          : null;

      const result = await repos.families.recordElderCheckin({
        checkinId: `echk_${crypto.randomUUID()}`,
        familyId: family.id,
        elderUid: req.uid,
        checkinDate,
        note,
      });

      if (!result.alreadyCheckedIn) {
        const elderName = result.checkin.elderName || me.displayName || 'Ông/Bà';
        const parentUids = family.members
          .filter((m) => m.role === 'parent' && m.uid !== req.uid)
          .map((m) => m.uid);
        const alert = await createFamilyAlert({
          repos,
          realtime,
          fcmService,
          familyId: family.id,
          childUid: req.uid,
          type: 'elder_morning_checkin',
          title: `${elderName} đã chào buổi sáng`,
          body: note
            ? `${elderName} báo bình an hôm nay: "${note}"`
            : `${elderName} đã bấm xác nhận sức khỏe bình an hôm nay.`,
          metadata: {
            checkinId: result.checkin.checkinId,
            checkinDate,
            elderUid: req.uid,
          },
          recipientUids: parentUids,
        }).catch(() => null);

        realtime?.emitToUsers(
          family.members.map((m) => m.uid),
          'family:elder_checkin',
          { familyId: family.id, checkin: result.checkin, alert },
        );
      }

      res.json({
        ok: true,
        alreadyCheckedIn: result.alreadyCheckedIn,
        checkin: result.checkin,
      });
    } catch (err) {
      next(err);
    }
  });

  router.get('/:familyId/elder-checkin/today', async (req, res, next) => {
    try {
      const { family } = await requireMember(req.params.familyId, req.uid);
      const date = todayVietnamDateString();
      const checkins = await repos.families.listElderCheckinsForDate(family.id, date);
      res.json({ familyId: family.id, date, checkins });
    } catch (err) {
      next(err);
    }
  });

  router.post('/:familyId/medication-reminders', async (req, res, next) => {
    try {
      const { family, me } = await requireParent(req.params.familyId, req.uid);
      const body = req.body ?? {};
      const targetUid = String(body.targetUid ?? '').trim();
      if (!targetUid) return next(badRequest('targetUid is required'));
      const target = family.members.find((m) => m.uid === targetUid);
      if (!target) return next(httpError(404, 'NOT_FOUND', 'Target user is not a family member'));
      if (target.role !== 'elder' && target.role !== 'child') {
        return next(badRequest('Medication reminders can only target an elder or child member'));
      }

      const medicationName = String(body.medicationName ?? '').trim();
      if (!medicationName || medicationName.length > 160) {
        return next(badRequest('medicationName is required (max 160 characters)'));
      }
      const dosage =
        typeof body.dosage === 'string' && body.dosage.trim()
          ? body.dosage.trim().slice(0, 100)
          : null;
      const timeOfDay =
        typeof body.timeOfDay === 'string' && body.timeOfDay.trim()
          ? body.timeOfDay.trim().slice(0, 16)
          : null;

      let dueAt = parseOptionalTime(body.dueAt, 'dueAt');
      if (!dueAt) {
        if (timeOfDay && /^([01]?\d|2[0-3]):([0-5]\d)$/.test(timeOfDay)) {
          const [hh, mm] = timeOfDay.split(':').map((n) => n.padStart(2, '0'));
          const todayStr = todayVietnamDateString();
          let candidate = new Date(`${todayStr}T${hh}:${mm}:00+07:00`);
          if (candidate.getTime() <= Date.now()) {
            candidate = new Date(candidate.getTime() + 24 * 60 * 60 * 1000);
          }
          dueAt = candidate.toISOString();
        } else {
          dueAt = new Date(Date.now() + 30 * 60 * 1000).toISOString();
        }
      }

      const repeat = body.repeat !== undefined
        ? (REPEATS.has(String(body.repeat).trim()) ? String(body.repeat).trim() : null)
        : (timeOfDay ? 'daily' : 'none');
      if (!repeat) return next(badRequest("repeat must be 'none', 'daily' or 'weekly'"));

      const title = dosage
        ? `Uống thuốc: ${medicationName} (${dosage})`
        : `Uống thuốc: ${medicationName}`;
      const descParts = [];
      if (dosage) descParts.push(`Liều lượng: ${dosage}`);
      if (timeOfDay) descParts.push(`Giờ uống: ${timeOfDay}`);
      const description = descParts.join(' • ');

      const task = await repos.families.createTask({
        id: `ftask_${crypto.randomUUID()}`,
        familyId: family.id,
        createdBy: req.uid,
        assigneeUid: targetUid,
        title: title.slice(0, 200),
        description,
        category: 'medicine',
        remindAt: dueAt,
        dueAt,
        repeat,
      });

      realtime?.emitToUsers(family.members.map((m) => m.uid), 'family:task', { task });
      const parentName = me.displayName ?? 'Con cháu';
      await createFamilyAlert({
        repos,
        realtime,
        fcmService,
        familyId: family.id,
        childUid: targetUid,
        type: 'task_assigned',
        title: 'Nhắc lịch uống thuốc',
        body: `${parentName} nhắc: ${title}`,
        metadata: { taskId: task.id, assigneeUid: targetUid, category: 'medicine' },
        recipientUids: [targetUid],
      }).catch(() => null);

      res.status(201).json({ ok: true, task });
    } catch (err) {
      next(err);
    }
  });

  return router;
}
