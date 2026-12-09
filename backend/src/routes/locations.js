import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';

export function createLocationsRouter({ repos, realtime }) {
  const router = Router();

  router.get('/', async (req, res, next) => {
    try {
      const list = await repos.locations.listAccessible(req.uid);
      res.json({ locations: list });
    } catch (err) {
      next(err);
    }
  });

  router.put('/me', async (req, res, next) => {
    try {
      const body = req.body ?? {};
      const isSharing = body.isSharing !== false;
      const keepPosForGuardian = Boolean(body.keepPosForGuardian && body.encryptedPos);
      if (isSharing && (typeof body.encryptedPos !== 'string' || !body.encryptedPos)) {
        return next(httpError(400, 'BAD_REQUEST', 'encryptedPos is required when isSharing=true'));
      }

      const location = await repos.locations.upsert(req.uid, {
        isSharing,
        keepPosForGuardian,
        encryptedPos: (isSharing || keepPosForGuardian) ? body.encryptedPos : null,
        isMocked: Boolean(body.isMocked),
        battery: body.battery != null ? Number(body.battery) : null,
        senderEmail: body.senderEmail ?? body.email ?? req.email ?? null,
        sessionKeyId: body.sessionKeyId ?? null,
        recipientKeys: (body.recipientKeys && typeof body.recipientKeys === 'object')
          ? body.recipientKeys
          : null,
      });

      const { allowed, blocked } = await repos.locations.listAuthorizedViewerUids(req.uid, { isSharing });
      realtime?.emitToUsers([req.uid, ...allowed], 'location:updated', {
        ...location,
        isSharing: isSharing || allowed.length > 0,
      });
      if (blocked.length > 0) {
        realtime?.emitToUsers(blocked, 'location:updated', {
          ...location,
          isSharing: false,
          encryptedPos: null,
        });
      }
      res.json({ location });
    } catch (err) {
      next(err);
    }
  });

  router.get('/:uid', async (req, res, next) => {
    try {
      const targetUid = String(req.params.uid ?? '').trim();
      const allowed = await repos.users.isCircleMember(targetUid, req.uid);
      if (!allowed) {
        return next(httpError(403, 'FORBIDDEN', 'Not in target user family circle'));
      }
      const location = await repos.locations.getByUid(targetUid, req.uid);
      if (!location) {
        return next(httpError(404, 'NOT_FOUND', 'Location not found'));
      }
      res.json({ location });
    } catch (err) {
      next(err);
    }
  });

  return router;
}
