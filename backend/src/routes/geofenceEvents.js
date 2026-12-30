import { publicBreak } from '../services/locationBreak.js';
import crypto from 'node:crypto';
import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';
import { createFamilyAlert } from '../services/familyAlerts.js';

const EXIT_ACTIONS = new Set(['exit', 'exit_distance', 'left', 'exit_zone']);
const ENTER_ACTIONS = new Set(['enter', 'entered', 'enter_zone']);
const ALERT_DEDUPE_WINDOW_MS = 10 * 60 * 1000;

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
      const validActions = new Set([
        'enter', 'exit', 'exit_distance', 'outside_too_long',
        'left', 'exit_zone', 'entered', 'enter_zone',
      ]);
      if (!validActions.has(String(body.action))) {
        return next(httpError(400, 'BAD_REQUEST', 'Invalid geofence action'));
      }
      const memberships = await repos.families.membershipsForUser(req.uid);
      const ownMembership =
        memberships.find((m) => m.role === 'child' || m.role === 'elder') ?? memberships[0];
      if (!ownMembership) {
        return next(httpError(409, 'FAMILY_REQUIRED',
          'Join or create a family before sending geofence events'));
      }
      const pause = await repos.families.readLocationBreak(ownMembership.familyId, req.uid);
      if (publicBreak(pause).locationPaused) {
        return res.status(204).end();
      }
      if (body.guardianUid
        && !(await repos.families.getMember(ownMembership.familyId, String(body.guardianUid).trim()))) {
        return next(httpError(403, 'NOT_SAME_FAMILY',
          'guardianUid is not a member of your family'));
      }
      const event = await repos.geofenceEvents.create({
        familyId: ownMembership.familyId,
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

      const notifiedGuardians = new Set();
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
            const delivery = await fcmService.sendGeofenceExitNotification({
              tokens: targetTokens,
              event,
              senderUid: req.uid,
            });
            if (delivery?.sent > 0 && !delivery.failed) {
              for (const uid of recipientUids) notifiedGuardians.add(uid);
            }
          }
        } catch (fcmErr) {
          console.warn(
            '[geofenceEvents] Non-fatal FCM dispatch failure:',
            fcmErr?.message ?? fcmErr,
          );
        }
      }

      // Con ra/vào vùng an toàn -> cảnh báo gia đình cho phụ huynh.
      // Chống spam: cùng con + vùng + loại trong 10 phút chỉ một cảnh báo,
      // lần sau trả lại cảnh báo cũ với deduped=true, không phát realtime/FCM lại.
      const familyAlerts = [];
      const action = String(body.action);
      const alertType = EXIT_ACTIONS.has(action)
        ? 'safe_zone_exit'
        : ENTER_ACTIONS.has(action)
          ? 'safe_zone_enter'
          : null;
      if (alertType && repos.families?.membershipsForUser) {
        const memberships = await repos.families.membershipsForUser(req.uid);
        for (const m of memberships.filter((x) => x.role === 'child' || x.role === 'elder')) {
          const zoneKey = event.zoneId || event.fenceName;
          const dedupeKey = `${m.familyId}:${req.uid}:${alertType}:${zoneKey}`;
          const recent = await repos.families.findRecentAlert({
            dedupeKey,
            sinceIso: new Date(Date.now() - ALERT_DEDUPE_WINDOW_MS).toISOString(),
          });
          if (recent) {
            familyAlerts.push({ ...recent, deduped: true });
            continue;
          }
          const members = await repos.families.listMembers(m.familyId);
          const child = members.find((x) => x.uid === req.uid);
          const childName = child?.displayName || event.senderName || 'Con';
          const alert = await createFamilyAlert({
            repos,
            realtime,
            fcmService,
            familyId: m.familyId,
            childUid: req.uid,
            type: alertType,
            excludePushUids: notifiedGuardians,
            title:
              alertType === 'safe_zone_exit'
                ? 'Con đã rời vùng an toàn'
                : 'Con đã vào vùng an toàn',
            body:
              alertType === 'safe_zone_exit'
                ? `${childName} đã rời khỏi vùng an toàn "${event.fenceName}".`
                : `${childName} đã vào vùng an toàn "${event.fenceName}".`,
            metadata: {
              zoneId: event.zoneId ?? null,
              fenceName: event.fenceName,
              action,
              eventId: event.eventId,
            },
            dedupeKey,
            recipientUids: members.filter((x) => x.role === 'parent').map((x) => x.uid),
          });
          familyAlerts.push({ ...alert, deduped: false });
        }
      }

      res.status(201).json({ event, familyAlerts });
    } catch (err) {
      next(err);
    }
  });

  return router;
}
