import crypto from 'node:crypto';
import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';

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

  router.get('/:journeyId', async (req, res, next) => {
    try {
      const journey = await repos.journeys.getById(req.params.journeyId);
      if (!journey) return next(httpError(404, 'NOT_FOUND', 'Journey not found'));
      const allowed = await repos.users.isCircleMember(journey.userId, req.uid);
      if (!allowed) return next(httpError(403, 'FORBIDDEN', 'Not in user family circle'));
      res.json({ journey });
    } catch (err) {
      next(err);
    }
  });

  router.post('/', async (req, res, next) => {
    try {
      const body = req.body ?? {};
      const journey = await repos.journeys.create({
        journeyId: String(body.id ?? body.journeyId ?? crypto.randomUUID()).trim(),
        userId: req.uid,
        destinationName: body.destinationName ?? null,
        encryptedDestination: body.encryptedDestination ?? null,
        startTime: body.startTime ?? new Date().toISOString(),
        status: body.status ?? 'active',
        adaptiveIntervalSeconds: body.adaptiveIntervalSeconds ?? null,
        estimatedArrival: body.estimatedArrival ?? null,
        waypointCount: body.waypointCount ?? 0,
        encryptedWaypoints: body.encryptedWaypoints ?? null,
        nonce: body.nonce ?? null,
        mac: body.mac ?? null,
        encryptedLatestLocation: body.encryptedLatestLocation ?? null,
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
        cancelReason: body.cancelReason,
      });

      const members = await repos.users.listCircleMemberUids(req.uid);
      realtime?.emitToUsers([req.uid, ...members], 'journey:updated', updated);
      res.json({ journey: updated });
    } catch (err) {
      next(err);
    }
  });

  return router;
}
