import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';
import { createGuestLookupRateLimit } from '../middleware/rateLimit.js';
import {
  buildPublicGuestJourneyResponse,
  hashShareCode,
  SHARE_CODE_RE,
} from '../services/guestJourneyPayload.js';

export function createPublicJourneysRouter({
  repos,
  telemetry = null,
  enableRateLimit = true,
  guestLookupRateLimitOptions = {},
}) {
  const router = Router();
  const failedAttemptsByIp = new Map();
  const FAIL_WINDOW_MS = 15 * 60 * 1000;
  const BRUTE_FORCE_THRESHOLD = guestLookupRateLimitOptions.bruteForceThreshold ?? 5;

  const lookupLimiter = enableRateLimit
    ? createGuestLookupRateLimit({
        ...guestLookupRateLimitOptions,
        telemetry,
      })
    : null;

  function recordFailedAttempt(ip) {
    const key = ip || 'anonymous';
    const now = Date.now();
    const existing = failedAttemptsByIp.get(key);
    if (!existing || now - existing.firstAt > FAIL_WINDOW_MS) {
      failedAttemptsByIp.set(key, { count: 1, firstAt: now });
      return 1;
    }
    existing.count += 1;
    return existing.count;
  }

  function clearFailedAttempts(ip) {
    failedAttemptsByIp.delete(ip || 'anonymous');
  }

  const lookupHandler = async (req, res, next) => {
    try {
      const body = req.body ?? {};
      if (
        Object.prototype.hasOwnProperty.call(body, 'key') ||
        Object.prototype.hasOwnProperty.call(body, 'decryptionKey') ||
        Object.prototype.hasOwnProperty.call(body, 'fragment')
      ) {
        return next(
          httpError(
            400,
            'ZERO_KNOWLEDGE_VIOLATION',
            'Decryption key must never be transmitted to the backend server.',
          ),
        );
      }

      const shareCode = String(body.shareCode ?? '').trim();
      if (!SHARE_CODE_RE.test(shareCode)) {
        return next(
          httpError(400, 'INVALID_SHARE_CODE', 'shareCode must be a 6-digit numeric code.'),
        );
      }

      const codeHash = hashShareCode(shareCode);
      const found = await repos.journeys.getPublicGuestViewByCodeHash(codeHash);

      if (!found) {
        const failedCount = recordFailedAttempt(req.ip);
        if (failedCount >= BRUTE_FORCE_THRESHOLD) {
          await telemetry?.recordEvent?.({
            uid: null,
            eventType: 'GUEST_CODE_BRUTE_FORCE',
            severity: 'HIGH',
            ipAddress: req.ip ?? null,
            metadata: {
              source: 'public_journey_lookup',
              failedAttempts: failedCount,
            },
          });
        }
        return next(httpError(404, 'JOURNEY_NOT_FOUND', 'Shared journey not found.'));
      }

      clearFailedAttempts(req.ip);
      const guestPayload = buildPublicGuestJourneyResponse(found);
      res.json(guestPayload);
    } catch (err) {
      next(err);
    }
  };

  if (lookupLimiter) {
    router.post('/lookup', lookupLimiter, lookupHandler);
  } else {
    router.post('/lookup', lookupHandler);
  }

  return router;
}
