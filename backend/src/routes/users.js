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
  'Anh', 'Chị', 'Anh/Chị', 'Em', 'Bạn bè', 'Người thân', 'Khác',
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
      const user = await repos.users.getByEmail(email);
      res.json({ user });
    } catch (err) {
      next(err);
    }
  });

  router.get('/me', async (req, res, next) => {
    try {
      const dbUser = await repos.users.getByUid(req.uid);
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
        },
      });
    } catch (err) {
      next(err);
    }
  });

  router.put('/me', async (req, res, next) => {
    try {
      const body = req.body ?? {};
      const user = await repos.users.upsertProfile(req.uid, {
        email: body.email ?? req.email ?? undefined,
        displayName: body.displayName,
        photoUrl: body.photoUrl,
        publicKey: body.publicKey,
        fingerprint: body.fingerprint ?? body.publicKeyFingerprint,
        keystoreProtected: body.keystoreProtected,
      });
      res.json({ user });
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
      const status = await repos.users.setGhostMode(req.uid, ghostUntil);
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

  router.post('/me/members', async (req, res, next) => {
    try {
      const memberUid = String(req.body?.memberUid ?? '').trim();
      if (!memberUid || memberUid === req.uid) {
        return next(httpError(400, 'BAD_REQUEST', 'Valid memberUid is required'));
      }
      if (typeof repos.users?.hasCircleConsent === 'function') {
        const consented = await repos.users.hasCircleConsent(req.uid, memberUid);
        if (!consented) {
          return next(
            httpError(
              403,
              'CONSENT_REQUIRED',
              'Circle membership requires an accepted invitation or redeemed pairing code',
            ),
          );
        }
      }
      await repos.users.addCircleMember(req.uid, memberUid, { bidirectional: false });
      const members = await repos.users.listCircleMemberUids(req.uid);
      res.status(200).json({ ok: true, members });
    } catch (err) {
      next(err);
    }
  });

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
      if (!settings) return next(httpError(404, 'NOT_FOUND', 'Circle member not found'));
      realtime?.emitToUsers([req.uid, memberUid], 'circle:member_updated', settings);
      res.json({ settings });
    } catch (err) { next(err); }
  });

  router.patch('/circle/:memberUid/privacy', async (req, res, next) => {
    try {
      const memberUid = String(req.params.memberUid ?? '').trim();
      if (!memberUid || memberUid === req.uid || typeof req.body?.canViewLocation !== 'boolean') {
        return next(httpError(400, 'BAD_REQUEST', 'Valid memberUid and boolean canViewLocation are required'));
      }
      const result = await repos.users.updateMemberPrivacy(req.uid, memberUid, {
        canViewLocation: req.body.canViewLocation,
      });
      if (result.notFound) {
        return next(httpError(404, 'NOT_FOUND', 'Circle member not found'));
      }
      if (result.forbidden) {
        return next(httpError(403, 'GUARDIAN_LOCKED', 'Không thể tắt chia sẻ vị trí với Phụ huynh đang giám hộ'));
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
      if (!result) return next(httpError(404, 'NOT_FOUND', 'Circle member not found'));
      if (result.forbidden && result.reason === 'GUARDIAN_CONFLICT') {
        return next(
          httpError(
            409,
            'GUARDIAN_CONFLICT',
            'Không thể gửi yêu cầu giám hộ ngược lại cho thành viên đang giám hộ bạn.',
          ),
        );
      }
      realtime?.emitToUsers([req.uid, targetUid], 'circle:guardian_request', result);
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
      if (!result) return next(httpError(404, 'NOT_FOUND', 'Circle member not found'));
      if (result.forbidden) {
        return next(
          httpError(403, 'GUARDIAN_LOCKED', 'Không thể tự gỡ quyền giám hộ đang được khóa bởi Phụ huynh'),
        );
      }
      realtime?.emitToUsers([req.uid, guardianUid], 'circle:member_updated', result);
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
      if (!result) return next(httpError(404, 'NOT_FOUND', 'Circle member not found'));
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

  router.delete('/me/members/:memberUid', async (req, res, next) => {
    try {
      const memberUid = String(req.params.memberUid ?? '').trim();
      if (!memberUid) {
        return next(httpError(400, 'BAD_REQUEST', 'memberUid is required'));
      }
      const result = await repos.users.removeCircleMember(req.uid, memberUid);
      if (result?.forbidden) {
        return next(httpError(403, 'GUARDIAN_LOCKED', 'Không thể ngắt kết nối với Phụ huynh đang giám hộ'));
      }
      realtime?.emitToUsers([req.uid, memberUid], 'circle:member_removed', {
        byUid: req.uid,
        memberUid,
      });
      res.json({ ok: true });
    } catch (err) {
      next(err);
    }
  });

  router.get('/me/fcm-token', async (req, res, next) => {
    try {
      const tokenRecord = await repos.users.getFcmToken(req.uid);
      res.json({ fcmToken: tokenRecord?.fcmToken ?? null, updatedAt: tokenRecord?.updatedAt ?? null });
    } catch (err) {
      next(err);
    }
  });

  router.put('/me/fcm-token', async (req, res, next) => {
    try {
      const fcmToken = String(req.body?.fcmToken ?? '').trim();
      if (!fcmToken) {
        return next(httpError(400, 'BAD_REQUEST', 'fcmToken is required'));
      }
      await repos.users.saveFcmToken(req.uid, fcmToken);
      res.json({ ok: true });
    } catch (err) {
      next(err);
    }
  });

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

  router.put('/:uid', (req, res, next) => {
    if (req.params.uid !== req.uid) {
      return next(httpError(403, 'FORBIDDEN', 'Cannot modify another user profile'));
    }
    return next(httpError(400, 'BAD_REQUEST', 'Use PUT /api/users/me to update own profile'));
  });

  return router;
}
