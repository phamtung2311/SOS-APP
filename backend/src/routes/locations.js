import { publicBreak } from '../services/locationBreak.js';
import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';

const VALID_ACCESS_TYPES = new Set([
  'map_view',
  'sos_view',
  'journey_view',
  'safe_zone_check',
]);

export function createLocationsRouter({ repos, realtime, familyWatchdog = null }) {
  const router = Router();

  router.get('/', async (req, res, next) => {
    try {
      const list = await repos.locations.listAccessible(req.uid);
      res.json({ locations: list });
    } catch (err) {
      next(err);
    }
  });

  // Register static /me/access-logs BEFORE /:uid so Express never treats 'me' as :uid
  router.get('/me/access-logs', async (req, res, next) => {
    try {
      const logs =
        (await repos.locationAccessLogs?.listForSubject?.(req.uid, {
          limit: req.query.limit,
        })) ?? [];
      res.json({ logs });
    } catch (err) {
      next(err);
    }
  });

  router.post('/:uid/access-log', async (req, res, next) => {
    try {
      const targetUid = String(req.params.uid ?? '').trim();
      if (!targetUid) {
        return next(httpError(400, 'BAD_REQUEST', 'Target uid is required'));
      }
      if (targetUid === req.uid) {
        return next(
          httpError(400, 'SELF_VIEW_NOT_LOGGED', 'Self location views are not logged'),
        );
      }
      const allowed = await repos.users.isCircleMember(targetUid, req.uid);
      if (!allowed) {
        return next(httpError(403, 'FORBIDDEN', 'Not in the same family as target user'));
      }

      const rawType = req.body?.accessType ?? 'map_view';
      const accessType = String(rawType).trim();
      if (!VALID_ACCESS_TYPES.has(accessType)) {
        return next(
          httpError(
            400,
            'BAD_REQUEST',
            "accessType must be 'map_view', 'sos_view', 'journey_view', or 'safe_zone_check'",
          ),
        );
      }

      const log = await repos.locationAccessLogs?.recordAccess?.({
        familyId: req.body?.familyId ? String(req.body.familyId).trim() : null,
        viewerUid: req.uid,
        subjectUid: targetUid,
        accessType,
      });
      res.status(201).json({ ok: true, log });
    } catch (err) {
      next(err);
    }
  });

  router.put('/me', async (req, res, next) => {
    try {
      const body = req.body ?? {};
      const fid = await repos.families?.resolveFamilyId?.(req.uid);
      if (fid && publicBreak(await repos.families.readLocationBreak(fid, req.uid)).locationPaused) {
        return res.json({ location: { uid: req.uid, isSharing: false, encryptedPos: null } });
      }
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
        familyId: body.familyId ? String(body.familyId).trim() : null,
        gpsEnabled: body.gpsEnabled !== undefined ? Boolean(body.gpsEnabled) : undefined,
        networkStatus: body.networkStatus ?? undefined,
        signalStatus: body.signalStatus ?? undefined,
      });

      const { allowed, blocked } = await repos.locations.listAuthorizedViewerUids(req.uid, { isSharing });
      realtime?.emitToUsers([req.uid, ...allowed], 'location:updated', {
        ...location,
        isSharing: isSharing || allowed.length > 0,
      });
      // Vị trí vừa cập nhật: nếu đang có cảnh báo mất tín hiệu thì khôi phục ngay.
      if (isSharing) {
        await familyWatchdog?.onLocationUpdated?.(req.uid).catch(() => null);
      }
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
        return next(httpError(403, 'FORBIDDEN', 'Not in the same family as target user'));
      }
      const location = await repos.locations.getByUid(targetUid, req.uid);
      if (!location) {
        return next(httpError(404, 'NOT_FOUND', 'Location not found'));
      }
      if (req.uid !== targetUid && location.encryptedPos) {
        await repos.locationAccessLogs?.recordAccess?.({
          familyId: location.familyId ?? null,
          viewerUid: req.uid,
          subjectUid: targetUid,
          accessType: 'map_view',
        }).catch(() => null);
      }
      res.json({ location });
    } catch (err) {
      next(err);
    }
  });

  return router;
}
