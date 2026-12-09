import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';

const VALID_RELATIONS = new Set([
  'Bố', 'Mẹ', 'Bố/Mẹ', 'Con', 'Con gái', 'Con trai', 'Ông', 'Bà', 'Ông/Bà', 'Cháu', 'Vợ', 'Chồng',
  'Anh', 'Chị', 'Anh/Chị', 'Em', 'Bạn bè', 'Người thân', 'Khác',
]);

export function createUsersRouter({ repos, realtime = null }) {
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

  router.get('/me/members', async (req, res, next) => {
    try {
      const members = await repos.users.listCircleMembers(req.uid);
      res.json({ members });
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
      realtime?.emitToUsers([req.uid, guardianUid], 'circle:member_updated', result);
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
