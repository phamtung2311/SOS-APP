import crypto from 'node:crypto';
import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';
import { createSosAbuseGuard, createSosRateLimit } from '../middleware/rateLimit.js';

export function createSosEventsRouter({
  repos,
  realtime,
  enableRateLimit = true,
  sosRateLimitOptions,
} = {}) {
  const router = Router();
  const sosLimiter = createSosRateLimit(sosRateLimitOptions);
  const sosAbuseGuard = createSosAbuseGuard();
  const postMiddlewares = enableRateLimit
    ? [sosLimiter, sosAbuseGuard]
    : [sosAbuseGuard];

  router.get('/', async (req, res, next) => {
    try {
      const events = await repos.sosEvents.listAccessible(req.uid);
      res.json({ events });
    } catch (err) {
      next(err);
    }
  });

  router.get('/:sosId', async (req, res, next) => {
    try {
      const event = await repos.sosEvents.getById(req.params.sosId);
      if (!event) return next(httpError(404, 'NOT_FOUND', 'SOS event not found'));
      const allowed = await repos.users.isCircleMember(event.senderUid, req.uid);
      if (!allowed) return next(httpError(403, 'FORBIDDEN', 'Not in sender family circle'));
      res.json({ event });
    } catch (err) {
      next(err);
    }
  });

  router.post('/', ...postMiddlewares, async (req, res, next) => {
    try {
      const body = req.body ?? {};
      if (!body.encryptedEvent || !body.encryptedLocation) {
        return next(
          httpError(400, 'BAD_REQUEST', 'encryptedEvent and encryptedLocation are required'),
        );
      }
      const sosId = String(body.sosId ?? crypto.randomUUID()).trim();
      const existing = await repos.sosEvents.getById(sosId);
      if (existing) {
        return next(httpError(409, 'CONFLICT', 'SOS event with this sosId already exists'));
      }
      const event = await repos.sosEvents.create({
        sosId,
        senderUid: req.uid,
        senderName: String(body.senderName ?? 'Thành viên'),
        senderEmail: body.senderEmail ?? req.email ?? null,
        status: 'active',
        encryptedEvent: String(body.encryptedEvent),
        encryptedLocation: String(body.encryptedLocation),
        encryptedAudio:
          typeof body.encryptedAudio === 'string' && body.encryptedAudio.trim()
            ? body.encryptedAudio.trim()
            : null,
        audioDurationSec:
          Number.isFinite(Number(body.audioDurationSec)) && Number(body.audioDurationSec) > 0
            ? Math.min(60, Math.round(Number(body.audioDurationSec)))
            : null,
        audioMimeType:
          typeof body.audioMimeType === 'string' && body.audioMimeType.trim()
            ? body.audioMimeType.trim().slice(0, 64)
            : null,
        nonce: body.nonce ?? null,
        sessionKeyId: body.sessionKeyId ?? null,
        recipientKeys: body.recipientKeys && typeof body.recipientKeys === 'object'
          ? body.recipientKeys
          : null,
      });

      const members = await repos.users.listCircleMemberUids(req.uid);
      realtime?.emitToUsers([req.uid, ...members], 'sos:updated', event);
      res.status(201).json({ event });
    } catch (err) {
      if (err?.code === '23505') {
        return next(
          httpError(
            409,
            'DUPLICATE_SOS_NONCE',
            'Duplicate SOS ID or nonce detected (potential replay attack).',
          ),
        );
      }
      next(err);
    }
  });

  router.patch('/:sosId/audio', sosAbuseGuard, async (req, res, next) => {
    try {
      const existing = await repos.sosEvents.getById(req.params.sosId);
      if (!existing) return next(httpError(404, 'NOT_FOUND', 'SOS event not found'));
      if (existing.senderUid !== req.uid) {
        return next(httpError(403, 'FORBIDDEN', 'Only SOS sender can attach audio'));
      }
      const encryptedAudio =
        typeof req.body?.encryptedAudio === 'string'
          ? req.body.encryptedAudio.trim()
          : '';
      if (!encryptedAudio) {
        return next(httpError(400, 'BAD_REQUEST', 'encryptedAudio is required'));
      }
      const rawDuration = Number(req.body?.audioDurationSec);
      const audioDurationSec =
        Number.isFinite(rawDuration) && rawDuration > 0
          ? Math.min(60, Math.round(rawDuration))
          : 15;
      const audioMimeType =
        typeof req.body?.audioMimeType === 'string' && req.body.audioMimeType.trim()
          ? req.body.audioMimeType.trim().slice(0, 64)
          : 'audio/mp4';

      const updated = await repos.sosEvents.updateAudio(existing.sosId, {
        encryptedAudio,
        audioDurationSec,
        audioMimeType,
      });
      const members = await repos.users.listCircleMemberUids(req.uid);
      realtime?.emitToUsers([req.uid, ...members], 'sos:updated', updated);
      res.json({ event: updated });
    } catch (err) {
      next(err);
    }
  });

  router.patch('/:sosId', async (req, res, next) => {
    try {
      const existing = await repos.sosEvents.getById(req.params.sosId);
      if (!existing) return next(httpError(404, 'NOT_FOUND', 'SOS event not found'));
      if (existing.senderUid !== req.uid) {
        return next(httpError(403, 'FORBIDDEN', 'Only SOS sender can update status'));
      }
      const status = String(req.body?.status ?? '').trim().toLowerCase();
      if (!['active', 'resolved', 'cancelled'].includes(status)) {
        return next(httpError(400, 'BAD_REQUEST', 'Invalid SOS status'));
      }

      const updated = await repos.sosEvents.updateStatus(existing.sosId, status);
      const members = await repos.users.listCircleMemberUids(req.uid);
      realtime?.emitToUsers([req.uid, ...members], 'sos:updated', updated);
      res.json({ event: updated });
    } catch (err) {
      next(err);
    }
  });

  return router;
}
