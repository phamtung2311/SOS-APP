import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';
import { createSensitiveRateLimit } from '../middleware/rateLimit.js';
import {
  CLIENT_REPORTABLE_EVENT_TYPES,
  SEVERITY_LEVELS,
  findForbiddenSensitiveKey,
} from '../services/securityTelemetryService.js';

export function createSecurityEventsRouter({
  telemetry,
  enableRateLimit = true,
} = {}) {
  const router = Router();
  const limiter = createSensitiveRateLimit({
    windowMs: 15 * 60 * 1000,
    max: 60,
    telemetry,
  });

  const middlewares = enableRateLimit ? [limiter] : [];

  router.post('/', ...middlewares, async (req, res, next) => {
    try {
      const body = req.body ?? {};

      // Zero-Knowledge enforcement: reject sensitive plaintext/location/key fields anywhere in payload
      const forbiddenKey = findForbiddenSensitiveKey(body);
      if (forbiddenKey) {
        return next(
          httpError(
            400,
            'ZERO_KNOWLEDGE_VIOLATION',
            `Disallowed sensitive field in security event payload: ${forbiddenKey}`,
          ),
        );
      }

      const eventType = String(body.eventType ?? body.event_type ?? '')
        .trim()
        .toUpperCase();
      if (!CLIENT_REPORTABLE_EVENT_TYPES.has(eventType)) {
        return next(
          httpError(400, 'INVALID_EVENT_TYPE', `Unsupported security event type: ${eventType}`),
        );
      }

      const severity = String(body.severity ?? '')
        .trim()
        .toUpperCase();
      if (!SEVERITY_LEVELS.has(severity)) {
        return next(
          httpError(400, 'INVALID_SEVERITY', `Unsupported severity level: ${severity}`),
        );
      }

      const rawMeta = body.metadata;
      if (
        rawMeta !== undefined &&
        (rawMeta === null || typeof rawMeta !== 'object' || Array.isArray(rawMeta))
      ) {
        return next(httpError(400, 'BAD_REQUEST', 'metadata must be a plain object'));
      }

      const deviceId = body.deviceId ?? body.device_id ?? null;
      const event = await telemetry.recordEvent({
        uid: req.uid,
        deviceId: deviceId ? String(deviceId).trim() : null,
        eventType,
        severity,
        ipAddress: req.ip ?? null,
        metadata: rawMeta ?? {},
      });

      res.status(201).json({ event });
    } catch (err) {
      next(err);
    }
  });

  return router;
}
