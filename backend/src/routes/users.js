import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';
import { createAvatarRateLimit } from '../middleware/rateLimit.js';
import {
  MAX_AVATAR_BYTES,
  decodeAvatarBase64,
  sha256Hex,
  sniffAvatarImageType,
} from '../services/avatarImage.js';

const VALID_RELATIONS = new Set([
  'Bố', 'Mẹ', 'Bố/Mẹ', 'Con', 'Con gái', 'Con trai', 'Ông', 'Bà', 'Ông/Bà', 'Cháu', 'Vợ', 'Chồng',
  'Anh', 'Chị', 'Anh/Chị', 'Em', 'Người thân', 'Khác',
]);

export function createUsersRouter({
  repos,
  realtime = null,
  telemetry = null,
  enableRateLimit = true,
  avatarRateLimitOptions,
} = {}) {
  const router = Router();

  router.get('/by-email', async (req, res, next) => {
    try {
      const email = String(req.query.email ?? '').trim().toLowerCase();
      if (!email) {
        return next(httpError(400, 'BAD_REQUEST', 'email query parameter is required'));
      }
      const rawUser = await repos.users.getByEmail(email);
      const user = rawUser
        ? {
            uid: rawUser.uid,
            email: rawUser.email,
            displayName: rawUser.displayName,
            photoUrl: rawUser.photoUrl ?? null,
            publicKey: rawUser.publicKey ?? null,
            fingerprint: rawUser.fingerprint ?? null,
            publicKeyFingerprint: rawUser.publicKeyFingerprint ?? null,
            keystoreProtected: Boolean(rawUser.keystoreProtected),
          }
        : null;
      res.json({ user });
    } catch (err) {
      next(err);
    }
  });

  router.get('/me', async (req, res, next) => {
    try {
      const dbUser = await repos.users.getByUid(req.uid);
      const dobProfile = await repos.users.getOwnBirthDateProfile?.(req.uid);
      res.json({
        user: {
          uid: req.uid,
          email: req.email ?? dbUser?.email ?? '',
          displayName: dbUser?.displayName ?? req.user?.name ?? 'Người dùng',
          photoUrl: dbUser?.photoUrl ?? null,
          publicKeyFingerprint: dbUser?.publicKeyFingerprint ?? null,
          role: req.user?.role ?? req.role ?? 'user',
          accountStatus: req.user?.accountStatus ?? dbUser?.accountStatus ?? 'active',
          isGhost: Boolean(dbUser?.isGhost),
          ghostUntil: dbUser?.ghostUntil ?? null,
          birthDate: dobProfile?.birthDate ?? null,
          birthDateStatus: dobProfile?.birthDateStatus ?? 'unset',
          ageGroup: dobProfile?.ageGroup ?? 'unknown',
          isBirthDateConfirmed: Boolean(dobProfile?.isBirthDateConfirmed),
        },
      });
    } catch (err) {
      next(err);
    }
  });

  router.put('/me', async (req, res, next) => {
    try {
      const body = req.body ?? {};
      if (body.birthDate !== undefined) {
        const dobResult = await repos.users.setOwnBirthDate?.(
          req.uid,
          req.uid,
          body.birthDate,
        );
        if (dobResult?.error) {
          return next(httpError(dobResult.status ?? 400, dobResult.code, dobResult.message));
        }
      }
      const user = await repos.users.upsertProfile(req.uid, {
        email: body.email ?? req.email ?? undefined,
        displayName: body.displayName,
        photoUrl: body.photoUrl,
        publicKey: body.publicKey,
        fingerprint: body.fingerprint ?? body.publicKeyFingerprint,
        keystoreProtected: body.keystoreProtected,
      });
      const dobProfile = await repos.users.getOwnBirthDateProfile?.(req.uid);
      const {
        birthDate: _rawDob,
        birthDateStatus: _rawStatus,
        birthDateConfirmedByUid: _rawBy,
        birthDateConfirmedAt: _rawAt,
        birthDateUpdatedAt: _rawUpd,
        birthDateChangeCount: _rawCnt,
        ...safeUser
      } = user ?? {};
      res.json({
        user: {
          ...safeUser,
          birthDate: dobProfile?.birthDate ?? null,
          birthDateStatus: dobProfile?.birthDateStatus ?? 'unset',
          ageGroup: dobProfile?.ageGroup ?? 'unknown',
          isBirthDateConfirmed: Boolean(dobProfile?.isBirthDateConfirmed),
        },
      });
    } catch (err) {
      next(err);
    }
  });

  // Cập nhật ngày sinh có kiểm soát cho CHÍNH chủ tài khoản (không ghi ngày sinh vào log).
  router.put('/me/birth-date', async (req, res, next) => {
    try {
      const result = await repos.users.setOwnBirthDate?.(
        req.uid,
        req.uid,
        req.body?.birthDate,
      );
      if (!result) {
        return next(httpError(501, 'NOT_IMPLEMENTED', 'Birth date policy service unavailable'));
      }
      if (result.error) {
        return next(httpError(result.status ?? 400, result.code, result.message));
      }
      const familyId = await repos.families.resolveFamilyId(req.uid);
      if (familyId) {
        const members = await repos.families.listForUser(req.uid);
        const family = members.find(f => f.id === familyId);
        if (family) realtime?.emitToUsers(family.members.map(m => m.uid), 'family:privacy', { familyId });
      }
      res.json({ birthDateProfile: result.profile, unchanged: Boolean(result.unchanged) });
    } catch (err) {
      next(err);
    }
  });

  // Đổi ảnh đại diện của CHÍNH mình. Body JSON: { imageBase64 } (chấp nhận
  // tiền tố data URL). Server tự nhận diện định dạng bằng magic bytes,
  // giới hạn 2MB sau nén, tên/URL do server sinh. Tài khoản bị khóa đã bị
  // auth middleware chặn 403 ACCOUNT_LOCKED trước khi tới đây.
  const avatarUploadGuard = enableRateLimit
    ? createAvatarRateLimit({ telemetry, ...avatarRateLimitOptions })
    : (req, res, next) => next();

  router.post('/me/avatar', avatarUploadGuard, async (req, res, next) => {
    try {
      const buffer = decodeAvatarBase64(req.body?.imageBase64);
      if (!buffer) {
        return next(httpError(400, 'INVALID_IMAGE', 'imageBase64 is required and must be valid base64'));
      }
      if (buffer.length > MAX_AVATAR_BYTES) {
        return next(httpError(413, 'PAYLOAD_TOO_LARGE', 'Avatar image must be at most 2MB'));
      }
      const contentType = sniffAvatarImageType(buffer);
      if (!contentType) {
        return next(httpError(400, 'INVALID_IMAGE', 'Only JPEG, PNG or WebP images are accepted'));
      }
      const saved = await repos.users.saveAvatar(req.uid, {
        contentType,
        data: buffer,
        sha256: sha256Hex(buffer),
      });
      const members = await repos.users.listCircleMemberUids(req.uid);
      realtime?.emitToUsers([req.uid, ...members], 'profile:updated', {
        uid: req.uid,
        photoUrl: saved.photoUrl,
      });
      res.status(201).json({ avatar: saved });
    } catch (err) {
      next(err);
    }
  });

  // Xóa ảnh tự tải lên: photoUrl về null (client hiện chữ cái, hoặc lần
  // đồng bộ hồ sơ Google tiếp theo sẽ nạp lại ảnh Google).
  router.delete('/me/avatar', avatarUploadGuard, async (req, res, next) => {
    try {
      const result = await repos.users.deleteAvatar(req.uid);
      const members = await repos.users.listCircleMemberUids(req.uid);
      realtime?.emitToUsers([req.uid, ...members], 'profile:updated', {
        uid: req.uid,
        photoUrl: result.photoUrl,
      });
      res.json({ avatar: result });
    } catch (err) {
      next(err);
    }
  });

  router.get('/me/members', async (req, res, next) => {
    try {
      const members = await repos.users.listCircleMembers(req.uid);
      res.json({ members });
    } catch (err) {
      next(err);
    }
  });

  // Ghost mode: ẩn vị trí tạm thời. Body: { durationMinutes } để bật
  // (1..1440), { durationMinutes: 0 } hoặc { enabled: false } để tắt.
  router.put('/me/ghost', async (req, res, next) => {
    try {
      const body = req.body ?? {};
      let ghostUntil = null;
      if (body.enabled !== false) {
        const minutes = Number(body.durationMinutes ?? 60);
        if (!Number.isFinite(minutes) || minutes < 0 || minutes > 1440) {
          return next(httpError(400, 'BAD_REQUEST', 'durationMinutes must be between 0 and 1440'));
        }
        if (minutes > 0) ghostUntil = new Date(Date.now() + minutes * 60 * 1000).toISOString();
      }
      // Ghost chỉ dành cho phụ huynh trong gia đình (family_members.ghost_until,
      // trigger CSDL chặn trẻ/guardian_locked). Tắt ghost luôn được phép.
      if (ghostUntil && (await repos.families?.isChild?.(req.uid))
        && !(await repos.families?.isParent?.(req.uid))) {
        return next(
          httpError(403, 'CHILD_GHOST_FORBIDDEN', 'A child cannot hide location from parents'),
        );
      }
      const status = await repos.users.setGhostMode(req.uid, ghostUntil);
      if (ghostUntil && status?.forbidden) {
        return next(
          httpError(403, 'GHOST_PARENT_ONLY', 'Only a parent in a family can hide location temporarily'),
        );
      }
      const members = await repos.users.listCircleMemberUids(req.uid);
      realtime?.emitToUsers([req.uid, ...members], 'ghost:updated', {
        uid: req.uid,
        isGhost: status.isGhost,
        ghostUntil: status.ghostUntil,
      });
      // Khi bật ghost, báo ngay cho vòng tròn rằng vị trí đã ẩn (không kèm tọa độ).
      if (status.isGhost) {
        realtime?.emitToUsers(members, 'location:updated', {
          uid: req.uid,
          isSharing: false,
          isGhost: true,
          ghostUntil: status.ghostUntil,
          encryptedPos: null,
          recipientKeys: null,
        });
      }
      res.json({ ghost: status });
    } catch (err) {
      next(err);
    }
  });

  router.get('/me/ghost', async (req, res, next) => {
    try {
      const status = await repos.users.getGhostStatus(req.uid);
      res.json({ ghost: status });
    } catch (err) {
      next(err);
    }
  });

  // Thêm thành viên kiểu bạn bè đã bỏ: dùng POST /api/families/:id/members
  // hoặc mã mời gia đình. Endpoint cũ trả 410 rõ ràng.
  router.post('/me/members', (req, res, next) =>
    next(httpError(410, 'REMOVED_FAMILY_MODEL',
      'Use POST /api/families/:familyId/members or a family invite code')));
  router.delete('/me/members/:memberUid', (req, res, next) =>
    next(httpError(410, 'REMOVED_FAMILY_MODEL',
      'Use DELETE /api/families/:familyId/members/:uid')));

  router.patch('/circle/:memberUid/relation', async (req, res, next) => {
    try {
      const memberUid = String(req.params.memberUid ?? '').trim();
      const relation = String(req.body?.relation ?? 'Người thân').trim();
      if (!memberUid || memberUid === req.uid || !VALID_RELATIONS.has(relation)) {
        return next(httpError(400, 'BAD_REQUEST', 'Valid memberUid and relation are required'));
      }
      const settings = await repos.users.updateCircleMemberSettings(req.uid, memberUid, {
        relation,
        isGuardian: req.body?.isGuardian,
        alertEnabled: req.body?.alertEnabled,
      });
      if (!settings) return next(httpError(404, 'NOT_FOUND', 'Family member not found'));
      realtime?.emitToUsers([req.uid, memberUid], 'circle:member_updated', settings);
      res.json({ settings });
    } catch (err) { next(err); }
  });

  router.patch('/circle/:memberUid/privacy', async (req, res, next) => {
    try {
      const memberUid = String(req.params.memberUid ?? '').trim();
      const hasCanView = typeof req.body?.canViewLocation === 'boolean';
      const hasEmergencyOnly = typeof req.body?.emergencyOnlySharing === 'boolean';
      if (!memberUid || memberUid === req.uid || (!hasCanView && !hasEmergencyOnly)) {
        return next(
          httpError(
            400,
            'BAD_REQUEST',
            'Valid memberUid and boolean canViewLocation or emergencyOnlySharing are required',
          ),
        );
      }
      const result = await repos.users.updateMemberPrivacy(req.uid, memberUid, {
        canViewLocation: hasCanView ? req.body.canViewLocation : undefined,
        emergencyOnlySharing: hasEmergencyOnly ? req.body.emergencyOnlySharing : undefined,
      });
      if (result.notFound) {
        return next(httpError(404, 'NOT_FOUND', 'Family member not found'));
      }
      if (result.forbidden) {
        return next(
          httpError(
            result.status ?? 403,
            result.reason ?? 'GUARDIAN_LOCKED',
            result.message ?? 'Không thể tắt chia sẻ vị trí với Phụ huynh đang giám hộ',
          ),
        );
      }
      realtime?.emitToUsers([req.uid, memberUid], 'circle:privacy_updated', result.settings);
      res.json({ settings: result.settings });
    } catch (err) { next(err); }
  });

  router.post('/circle/:memberUid/guardian-request', async (req, res, next) => {
    try {
      const targetUid = String(req.params.memberUid ?? '').trim();
      if (!targetUid || targetUid === req.uid) {
        return next(httpError(400, 'BAD_REQUEST', 'Valid memberUid is required'));
      }
      const result = await repos.users.requestGuardian(req.uid, targetUid);
      if (!result) return next(httpError(404, 'NOT_FOUND', 'Family member not found'));
      if (result.forbidden) {
        return next(
          httpError(
            result.status ?? (result.reason === 'GUARDIAN_CONFLICT' ? 409 : 403),
            result.reason ?? 'FORBIDDEN',
            result.message ??
              'Không thể thiết lập yêu cầu giám hộ đối với thành viên này.',
          ),
        );
      }
      realtime?.emitToUsers([req.uid, targetUid], 'circle:guardian_request', result);
      realtime?.emitToUsers([req.uid, targetUid], 'family:privacy', {});
      res.json({ guardian: result });
    } catch (err) { next(err); }
  });

  router.post('/circle/:memberUid/guardian-respond', async (req, res, next) => {
    try {
      const guardianUid = String(req.params.memberUid ?? '').trim();
      if (!guardianUid || guardianUid === req.uid || typeof req.body?.accept !== 'boolean') {
        return next(httpError(400, 'BAD_REQUEST', 'Valid memberUid and boolean accept are required'));
      }
      const result = await repos.users.respondGuardian(req.uid, guardianUid, req.body.accept);
      if (!result) return next(httpError(404, 'NOT_FOUND', 'Family member not found'));
      if (result.forbidden) {
        return next(
          httpError(
            result.status ?? 403,
            result.reason ?? 'GUARDIAN_LOCKED',
            result.message ?? 'Không thể thay đổi trạng thái giám hộ hiện tại',
          ),
        );
      }
      realtime?.emitToUsers([req.uid, guardianUid], 'circle:member_updated', result);
      realtime?.emitToUsers([req.uid, guardianUid], 'family:privacy', {});
      res.json({ guardian: result });
    } catch (err) { next(err); }
  });

  router.post('/circle/:memberUid/guardian-revoke', async (req, res, next) => {
    try {
      const targetUid = String(req.params.memberUid ?? '').trim();
      if (!targetUid || targetUid === req.uid) {
        return next(httpError(400, 'BAD_REQUEST', 'Valid memberUid is required'));
      }
      const result = await repos.users.revokeGuardian(req.uid, targetUid);
      if (!result) return next(httpError(404, 'NOT_FOUND', 'Family member not found'));
      if (result.forbidden) {
        if (result.reason === 'GUARDIAN_LOCKED') {
          return next(
            httpError(
              403,
              'GUARDIAN_LOCKED',
              'Người được giám hộ không thể hủy tư cách của Người giám hộ. Chỉ Người giám hộ mới có quyền hủy.',
            ),
          );
        }
        return next(
          httpError(
            403,
            'NOT_GUARDIAN',
            'Bạn không phải Người giám hộ của thành viên này.',
          ),
        );
      }
      realtime?.emitToUsers([req.uid, targetUid], 'circle:member_updated', result);
      realtime?.emitToUsers([req.uid, targetUid], 'family:privacy', {});
      for (const zoneId of result.deletedZoneIds ?? []) {
        realtime?.emitToUsers([req.uid, targetUid], 'safe_zone:deleted', {
          zoneId,
          guardianUid: req.uid,
          targetUid,
        });
      }
      res.json({ guardian: result });
    } catch (err) { next(err); }
  });

  function fcmRegistration(revoke) {
    return async (req, res, next) => {
      try {
        const { fcmToken, deviceId, expectedUid } = req.body ?? {};
        if (expectedUid !== undefined && expectedUid !== req.uid) {
          return next(httpError(409, 'SESSION_CHANGED', 'Account changed'));
        }
        if (typeof fcmToken !== 'string' || !/^[!-~]{1,2048}$/.test(fcmToken) ||
            ((deviceId !== undefined || revoke) &&
             (typeof deviceId !== 'string' || !/^[a-zA-Z0-9_-]{8,128}$/.test(deviceId)))) {
          return next(httpError(400, 'BAD_REQUEST', 'Invalid device or registration token'));
        }
        if (revoke) await repos.users.revokeFcmToken(req.uid, deviceId, fcmToken);
        else await repos.users.saveFcmToken(req.uid, fcmToken, deviceId);
        res.json({ ok: true });
      } catch (err) {
        next(err);
      }
    };
  }
  router.put('/me/fcm-token', fcmRegistration(false));
  router.post('/me/fcm-token/revoke', fcmRegistration(true));

  router.get('/:uid', async (req, res, next) => {
    try {
      const targetUid = String(req.params.uid ?? '').trim();
      const user = await repos.users.getByUid(targetUid);
      if (!user) {
        return next(httpError(404, 'NOT_FOUND', 'User not found'));
      }
      // Only return public profile fields; expose members only to owner
      const response = {
        uid: user.uid,
        email: user.email,
        displayName: user.displayName,
        photoUrl: user.photoUrl,
        publicKey: user.publicKey,
        fingerprint: user.fingerprint,
        publicKeyFingerprint: user.publicKeyFingerprint,
        keystoreProtected: user.keystoreProtected,
        ...(targetUid === req.uid ? { members: user.members ?? [] } : {}),
      };
      res.json({ user: response });
    } catch (err) {
      next(err);
    }
  });

  router.put('/:uid/birth-date', (req, res, next) => {
    if (req.params.uid !== req.uid) {
      return next(
        httpError(
          403,
          'BIRTH_DATE_OWNER_ONLY',
          'Không được phép chỉnh sửa ngày sinh của thành viên khác.',
        ),
      );
    }
    return next(
      httpError(400, 'BAD_REQUEST', 'Use PUT /api/users/me/birth-date to update own birth date'),
    );
  });

  router.put('/:uid', (req, res, next) => {
    if (req.params.uid !== req.uid) {
      return next(httpError(403, 'FORBIDDEN', 'Cannot modify another user profile'));
    }
    return next(httpError(400, 'BAD_REQUEST', 'Use PUT /api/users/me to update own profile'));
  });

  return router;
}
