import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';
import { createGuestCodeAttemptLimiter } from '../middleware/rateLimit.js';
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
  guestCodeAttemptLimiter = null,
}) {
  const router = Router();
  const failedAttemptsByIp = new Map();
  const FAIL_WINDOW_MS = 15 * 60 * 1000;
  const BRUTE_FORCE_THRESHOLD = guestLookupRateLimitOptions.bruteForceThreshold ?? 5;

  // Quota dùng chung với Socket.IO guest:join_journey khi app truyền
  // limiter của realtime hub; đứng riêng thì tự tạo store riêng.
  const activeGuestLimiter = guestCodeAttemptLimiter ??
    createGuestCodeAttemptLimiter({
      telemetry,
      windowMs: guestLookupRateLimitOptions.windowMs,
      maxFailures:
        guestLookupRateLimitOptions.maxFailures ?? guestLookupRateLimitOptions.max,
      maxTotal: guestLookupRateLimitOptions.maxTotal,
    });
  const lookupLimiter = enableRateLimit ? activeGuestLimiter.middleware : null;

  const MAX_TRACKED_IPS = 10000;

  function pruneFailedAttempts(now) {
    for (const [key, record] of failedAttemptsByIp.entries()) {
      if (now - record.firstAt > FAIL_WINDOW_MS) failedAttemptsByIp.delete(key);
    }
    // Trần cứng chống Map tăng vô hạn khi bị quét từ nhiều IP giả.
    while (failedAttemptsByIp.size > MAX_TRACKED_IPS) {
      failedAttemptsByIp.delete(failedAttemptsByIp.keys().next().value);
    }
  }

  function recordFailedAttempt(ip) {
    const key = ip || 'anonymous';
    const now = Date.now();
    pruneFailedAttempts(now);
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
