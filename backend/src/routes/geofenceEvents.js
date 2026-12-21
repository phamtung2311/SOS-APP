import crypto from 'node:crypto';
import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';

export function createGeofenceEventsRouter({ repos, realtime, fcmService }) {
  const router = Router();

  router.get('/', async (req, res, next) => {
    try {
      const limit = Number(req.query.limit ?? 20);
      const events = await repos.geofenceEvents.listAccessible(req.uid, limit);
      res.json({ events });
    } catch (err) {
      next(err);
    }
  });

  router.post('/', async (req, res, next) => {
    try {
      const body = req.body ?? {};
      if (!body.encryptedEvent || !body.fenceName || !body.action) {
        return next(
          httpError(400, 'BAD_REQUEST', 'encryptedEvent, fenceName, and action are required'),
        );
      }
      const event = await repos.geofenceEvents.create({
        eventId: String(body.eventId ?? `geo_${crypto.randomUUID()}`).trim(),
        uid: req.uid,
        senderUid: req.uid,
        senderName: String(body.senderName ?? 'Người thân'),
        senderEmail: body.senderEmail ?? req.email ?? null,
        fenceName: String(body.fenceName),
        action: String(body.action),
        encryptedEvent: String(body.encryptedEvent),
        sessionKeyId: body.sessionKeyId ?? null,
        recipientKeys: (body.recipientKeys && typeof body.recipientKeys === 'object')
          ? body.recipientKeys
          : null,
        guardianUid: body.guardianUid ? String(body.guardianUid).trim() : null,
        zoneId: body.zoneId ? String(body.zoneId).trim() : null,
      });

      const targets = new Set([req.uid]);
      const explicitGuardianUid = body.guardianUid ? String(body.guardianUid).trim() : null;
      const isGuardianExit = String(body.action) === 'exit_distance';
      if (explicitGuardianUid) {
        const settings = await repos.users.getCircleMemberSettings(explicitGuardianUid, req.uid);
        if (settings && settings.alertEnabled !== false) {
          targets.add(explicitGuardianUid);
        }
      } else {
        const guardianZones = await repos.safeZones.listForTarget(req.uid);
        for (const zone of guardianZones) {
          const settings = await repos.users.getCircleMemberSettings(zone.guardianUid, req.uid);
          if (settings && settings.alertEnabled !== false) {
            targets.add(zone.guardianUid);
          }
        }
      }
      if (!isGuardianExit) {
        const members = await repos.users.listCircleMemberUids(req.uid);
        for (const m of members) targets.add(m);
      }
      realtime?.emitToUsers([...targets], 'geofence:event', event);

      if (isGuardianExit && fcmService?.sendGeofenceExitNotification) {
        try {
          const recipientUids = [...targets].filter((uid) => uid && uid !== req.uid);
          const tokenRows = recipientUids.length
            ? await repos.users?.getFcmTokensByUids?.(recipientUids)
            : [];
          const targetTokens = (Array.isArray(tokenRows) ? tokenRows : [])
            .filter((row) => {
              if (typeof row === 'string') return true;
              return Boolean(row && row.uid !== req.uid);
            })
            .map((row) => (typeof row === 'string' ? row : row.fcmToken ?? row.fcm_token))
            .filter((t) => typeof t === 'string' && t.trim().length > 0);

          if (targetTokens.length > 0) {
            await fcmService.sendGeofenceExitNotification({
              tokens: targetTokens,
              event,
              senderUid: req.uid,
            });
          }
        } catch (fcmErr) {
          console.warn(
            '[geofenceEvents] Non-fatal FCM dispatch failure:',
            fcmErr?.message ?? fcmErr,
          );
        }
      }

      res.status(201).json({ event });
    } catch (err) {
      next(err);
    }
  });

  return router;
}
