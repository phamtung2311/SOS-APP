import crypto from 'node:crypto';
import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';
import { buildPublicGuestJourneyResponse } from '../services/guestJourneyPayload.js';

const SHA256_HEX_RE = /^[a-f0-9]{64}$/i;

function parseShareCodeHash(raw) {
  if (raw === null || raw === '') return null;
  const normalized = String(raw).trim().toLowerCase();
  if (!SHA256_HEX_RE.test(normalized)) {
    throw httpError(
      400,
      'BAD_REQUEST',
      'shareCodeHash must be a 64-character SHA-256 hex digest',
    );
  }
  return normalized;
}

function isPlainObject(value) {
  return Boolean(value) && typeof value === 'object' && !Array.isArray(value);
}

function parseOptionalRecipientKeys(raw) {
  if (raw === undefined) return undefined;
  if (raw === null) return null;
  if (!isPlainObject(raw)) {
    throw httpError(400, 'BAD_REQUEST', 'recipientKeys must be a plain object');
  }
  return raw;
}

function parseOptionalExpiresAt(raw) {
  if (raw === undefined) return undefined;
  if (raw === null || raw === '') return null;
  const d = new Date(raw);
  if (Number.isNaN(d.getTime())) {
    throw httpError(400, 'BAD_REQUEST', 'expiresAt must be a valid ISO-8601 timestamp');
  }
  return d.toISOString();
}

export function createJourneysRouter({ repos, realtime }) {
  const router = Router();

  router.get('/', async (req, res, next) => {
    try {
      const journeys = await repos.journeys.listAccessible(req.uid);
      res.json({ journeys });
    } catch (err) {
      next(err);
    }
  });

  router.get('/by-code/:codeHash', async (req, res, next) => {
    try {
      const rawHash = String(req.params.codeHash ?? '').trim().toLowerCase();
      if (!SHA256_HEX_RE.test(rawHash)) {
        return next(
          httpError(400, 'BAD_REQUEST', 'codeHash must be a 64-character SHA-256 hex digest'),
        );
      }
      const found = await repos.journeys.getByShareCodeHash(rawHash, req.uid);
      if (!found) {
        return next(httpError(404, 'NOT_FOUND', 'Shared journey not found'));
      }
      const journey = found.journey ?? found;
      const isExpired =
        found.isExpired ??
        Boolean(journey.expiresAt && Date.now() >= new Date(journey.expiresAt).getTime());

      const allowed =
        found.authorized !== undefined
          ? Boolean(found.authorized)
          : await repos.users.isCircleMember(journey.userId, req.uid);
      if (!allowed) {
        return next(httpError(403, 'FORBIDDEN', 'Not in the same family'));
      }
      if (isExpired) {
        return next(httpError(410, 'JOURNEY_EXPIRED', 'Journey share code has expired'));
      }
      if (req.uid !== journey.userId && journey.familyId) {
        try {
          await repos.locationAccessLogs?.recordAccess?.({
            familyId: journey.familyId,
            viewerUid: req.uid,
            subjectUid: journey.userId,
            accessType: 'journey_view',
          });
        } catch {
          // Best-effort access log
        }
      }
      res.json({ journey });
    } catch (err) {
      next(err);
    }
  });

  router.get('/:journeyId', async (req, res, next) => {
    try {
      const journey = await repos.journeys.getById(req.params.journeyId);
      if (!journey) return next(httpError(404, 'NOT_FOUND', 'Journey not found'));
      const allowed = await repos.users.isCircleMember(journey.userId, req.uid);
      if (!allowed) return next(httpError(403, 'FORBIDDEN', 'Not in the same family'));
      if (req.uid !== journey.userId && journey.familyId) {
        try {
          await repos.locationAccessLogs?.recordAccess?.({
            familyId: journey.familyId,
            viewerUid: req.uid,
            subjectUid: journey.userId,
            accessType: 'journey_view',
          });
        } catch {
          // Best-effort access log
        }
      }
      res.json({ journey });
    } catch (err) {
      next(err);
    }
  });

  router.post('/', async (req, res, next) => {
    try {
      const body = req.body ?? {};
      const encryptedDestination =
        typeof body.encryptedDestination === 'string' && body.encryptedDestination.trim()
          ? body.encryptedDestination.trim()
          : null;
      const destinationName = encryptedDestination ? null : (body.destinationName ?? null);
      const shareCodeHash =
        body.shareCodeHash !== undefined ? parseShareCodeHash(body.shareCodeHash) : null;
      const expiresAt = parseOptionalExpiresAt(body.expiresAt) ?? null;
      const recipientKeys = parseOptionalRecipientKeys(body.recipientKeys) ?? null;

      const familyId = await repos.families.resolveFamilyId(
        req.uid, body.familyId ? String(body.familyId).trim() : null,
      );
      if (!familyId) {
        return next(httpError(409, 'FAMILY_REQUIRED',
          'Create or join a family before sharing a journey'));
      }
      const journey = await repos.journeys.create({
        journeyId: String(body.id ?? body.journeyId ?? crypto.randomUUID()).trim(),
        familyId,
        userId: req.uid,
        destinationName,
        encryptedDestination,
        startTime: body.startTime ?? new Date().toISOString(),
        status: body.status ?? 'active',
        adaptiveIntervalSeconds: body.adaptiveIntervalSeconds ?? null,
        estimatedArrival: body.estimatedArrival ?? null,
        waypointCount: body.waypointCount ?? 0,
        encryptedWaypoints: body.encryptedWaypoints ?? null,
        nonce: body.nonce ?? null,
        mac: body.mac ?? null,
        encryptedLatestLocation: body.encryptedLatestLocation ?? null,
        recipientKeys,
        shareCodeHash,
        expiresAt,
      });

      const members = await repos.users.listCircleMemberUids(req.uid);
      realtime?.emitToUsers([req.uid, ...members], 'journey:updated', journey);
      res.status(201).json({ journey });
    } catch (err) {
      next(err);
    }
  });

  router.patch('/:journeyId', async (req, res, next) => {
    try {
      const existing = await repos.journeys.getById(req.params.journeyId);
      if (!existing) return next(httpError(404, 'NOT_FOUND', 'Journey not found'));
      if (existing.userId !== req.uid) {
        return next(httpError(403, 'FORBIDDEN', 'Only journey owner can update journey'));
      }
      const body = req.body ?? {};
      const shareCodeHash =
        body.shareCodeHash !== undefined ? parseShareCodeHash(body.shareCodeHash) : undefined;
      const expiresAt = parseOptionalExpiresAt(body.expiresAt);
      const recipientKeys = parseOptionalRecipientKeys(body.recipientKeys);

      const updated = await repos.journeys.update(existing.journeyId, {
        status: body.status,
        adaptiveIntervalSeconds: body.adaptiveIntervalSeconds,
        estimatedArrival: body.estimatedArrival,
        latestSpeed: body.latestSpeed,
        waypointCount: body.waypointCount,
        encryptedWaypoints: body.encryptedWaypoints,
        nonce: body.nonce,
        mac: body.mac,
        encryptedLatestLocation: body.encryptedLatestLocation,
        recipientKeys,
        shareCodeHash,
        expiresAt,
        cancelReason: body.cancelReason,
      });

      const members = await repos.users.listCircleMemberUids(req.uid);
      realtime?.emitToUsers([req.uid, ...members], 'journey:updated', updated);

      // Push Zero-Knowledge ciphertext + status update to public Guest room if shared
      if (updated?.shareCodeHash && realtime) {
        const guestView = repos.journeys.getPublicGuestViewByCodeHash
          ? await repos.journeys.getPublicGuestViewByCodeHash(updated.shareCodeHash)
          : { journey: updated, isExpired: false };
        const guestPayload = buildPublicGuestJourneyResponse(
          guestView ?? { journey: updated, isExpired: false },
        );
        if (guestPayload) {
          if (guestPayload.status !== 'active') {
            realtime.emitJourneyGuestEnded?.(updated.journeyId, guestPayload);
          } else {
            realtime.emitJourneyGuestUpdate?.(updated.journeyId, guestPayload);
          }
        }
      }

      res.json({ journey: updated });
    } catch (err) {
      next(err);
    }
  });

  return router;
}
