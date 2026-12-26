import crypto from 'node:crypto';
import { Router } from 'express';
import { env } from '../config/env.js';
import { httpError } from '../middleware/errorHandler.js';

const FORBIDDEN_DMS_KEYS = new Set([
  'lat',
  'lng',
  'latitude',
  'longitude',
  'plaintext',
  'noteplaintext',
  'note_plaintext',
  'pin',
  'duresspin',
  'duress_pin',
  'privatekey',
  'private_key',
  'password',
  'passphrase',
]);

function findForbiddenDmsKey(value, visited = new Set()) {
  if (!value || typeof value !== 'object') return null;
  if (visited.has(value)) return null;
  visited.add(value);

  if (Array.isArray(value)) {
    for (const item of value) {
      const hit = findForbiddenDmsKey(item, visited);
      if (hit) return hit;
    }
    return null;
  }

  for (const [k, v] of Object.entries(value)) {
    if (FORBIDDEN_DMS_KEYS.has(String(k).trim().toLowerCase())) {
      return k;
    }
    const nested = findForbiddenDmsKey(v, visited);
    if (nested) return nested;
  }
  return null;
}

const ZERO_KNOWLEDGE_CIPHERTEXT_FIELDS = ['encryptedLocation', 'encryptedNote', 'encryptedEvent'];

function findCiphertextFieldViolation(body) {
  if (!body || typeof body !== 'object') return null;
  for (const field of ZERO_KNOWLEDGE_CIPHERTEXT_FIELDS) {
    const val = body[field];
    if (val === undefined || val === null) continue;
    if (typeof val !== 'string') {
      return `${field} (non-string ciphertext)`;
    }
    const trimmed = val.trim();
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        const parsed = JSON.parse(trimmed);
        const hit = findForbiddenDmsKey(parsed);
        if (hit) return hit;
      } catch {
        // Non-JSON ciphertext string
      }
    }
  }
  return null;
}

function rejectPlaintextGuard(req, _res, next) {
  const forbiddenKey = findForbiddenDmsKey(req.body) ?? findCiphertextFieldViolation(req.body);
  if (forbiddenKey) {
    return next(
      httpError(
        400,
        'ZERO_KNOWLEDGE_VIOLATION',
        `Sensitive plaintext field "${forbiddenKey}" is forbidden by Zero-Knowledge policy.`,
      ),
    );
  }
  return next();
}

export function createDeadManSwitchesRouter({
  repos,
  watchdog,
  enableTrustCircle = env.features.trustCircle,
}) {
  const router = Router();
  router.use(rejectPlaintextGuard);

  router.get('/active', async (req, res, next) => {
    try {
      const timer = await repos.deadManSwitches.getActiveByUserId(req.uid);
      res.json({ timer: timer ?? null, serverNow: new Date().toISOString() });
    } catch (err) {
      next(err);
    }
  });

  /**
   * Owner-only exact timer status reconciliation endpoint.
   *
   * - Enforces authentication + timer ownership (403 FORBIDDEN for non-owners).
   * - Returns ONLY minimal reconciliation metadata (no ciphertext, recipientKeys, location, or notes).
   * - Preserves Duress PIN camouflage: if triggered covertly via `duress_pin`, returns
   *   `status: 'cancelled'` with no `triggeredSosId`, indistinguishable from a normal cancel.
   */
  router.get('/:id/status', async (req, res, next) => {
    try {
      const timer = await repos.deadManSwitches.getById(req.params.id);
      if (!timer) {
        return next(httpError(404, 'NOT_FOUND', 'Dead man switch timer not found'));
      }
      if (timer.userId !== req.uid) {
        return next(httpError(403, 'FORBIDDEN', 'Only timer owner can view timer status'));
      }

      let isDuressCamouflage = false;
      if (timer.status === 'triggered') {
        const triggeredSosId =
          typeof timer.triggeredSosId === 'string' ? timer.triggeredSosId.trim() : '';
        if (triggeredSosId.startsWith('sos_duress_')) {
          isDuressCamouflage = true;
        } else if (triggeredSosId && typeof repos.sosEvents?.getById === 'function') {
          const linkedSos = await repos.sosEvents.getById(triggeredSosId);
          if (linkedSos?.triggerSource === 'duress_pin') {
            isDuressCamouflage = true;
          }
        }
      }

      const publicStatus = isDuressCamouflage ? 'cancelled' : timer.status;
      res.json({
        timer: {
          id: timer.id,
          status: publicStatus,
          durationSec: timer.durationSec,
          gracePeriodSec: timer.gracePeriodSec,
          expiresAt: timer.expiresAt,
          lastHeartbeatAt: timer.lastHeartbeatAt ?? null,
          resolvedAt: timer.resolvedAt ?? null,
          updatedAt: timer.updatedAt ?? null,
          ...(publicStatus === 'triggered' && timer.triggeredSosId
            ? { triggeredSosId: timer.triggeredSosId }
            : {}),
        },
        serverNow: new Date().toISOString(),
      });
    } catch (err) {
      next(err);
    }
  });

  router.post('/', async (req, res, next) => {
    try {
      const body = req.body ?? {};
      const durationSec = Math.round(Number(body.durationSec));
      if (!Number.isFinite(durationSec) || durationSec < 60 || durationSec > 86400) {
        return next(
          httpError(
            400,
            'INVALID_DURATION',
            'durationSec must be between 60 and 86400 seconds.',
          ),
        );
      }

      const rawGrace = body.gracePeriodSec !== undefined ? Math.round(Number(body.gracePeriodSec)) : 60;
      const gracePeriodSec =
        Number.isFinite(rawGrace) && rawGrace >= 10 && rawGrace <= 600 ? rawGrace : 60;

      const recipientKeys =
        body.recipientKeys && typeof body.recipientKeys === 'object' && !Array.isArray(body.recipientKeys)
          ? body.recipientKeys
          : {};
      const trustCircleKeys =
        enableTrustCircle &&
        body.trustCircleKeys &&
        typeof body.trustCircleKeys === 'object' &&
        !Array.isArray(body.trustCircleKeys)
          ? body.trustCircleKeys
          : {};

      const familyId = await repos.families.resolveFamilyId(
        req.uid, body.familyId ? String(body.familyId).trim() : null,
      );
      if (!familyId) {
        return next(httpError(409, 'FAMILY_REQUIRED',
          'Create or join a family before arming a dead man switch'));
      }
      const expiresAt = new Date(Date.now() + durationSec * 1000).toISOString();
      const rawNote = body.encryptedNote !== undefined ? body.encryptedNote : body.encryptedEvent;
      const rawId =
        typeof body.id === 'string'
          ? body.id.trim()
          : body.id != null
            ? String(body.id).trim()
            : '';
      const timerId = rawId || `dms_${crypto.randomUUID()}`;
      if (rawId) {
        const existing = await repos.deadManSwitches.getById(timerId);
        if (existing) {
          return next(
            httpError(409, 'DMS_ID_CONFLICT', 'Dead man switch id already exists'),
          );
        }
      }
      const timer = await repos.deadManSwitches.create({
        id: timerId,
        familyId,
        userId: req.uid,
        durationSec,
        gracePeriodSec,
        expiresAt,
        encryptedLocation:
          typeof body.encryptedLocation === 'string' && body.encryptedLocation.trim()
            ? body.encryptedLocation.trim()
            : null,
        encryptedNote:
          typeof rawNote === 'string' && rawNote.trim()
            ? rawNote.trim()
            : null,
        recipientKeys,
        trustCircleKeys,
      });

      res.status(201).json({ timer, serverNow: new Date().toISOString() });
    } catch (err) {
      if (err?.code === 'DMS_ID_CONFLICT' || err?.code === '23505') {
        return next(
          httpError(409, 'DMS_ID_CONFLICT', 'Dead man switch id already exists'),
        );
      }
      next(err);
    }
  });

  router.patch('/:id/heartbeat', async (req, res, next) => {
    try {
      const body = req.body ?? {};
      const rawNote = body.encryptedNote !== undefined ? body.encryptedNote : body.encryptedEvent;
      const result = await repos.deadManSwitches.updateHeartbeat(req.params.id, req.uid, {
        encryptedLocation:
          body.encryptedLocation !== undefined
            ? typeof body.encryptedLocation === 'string' && body.encryptedLocation.trim()
              ? body.encryptedLocation.trim()
              : null
            : undefined,
        encryptedNote:
          rawNote !== undefined
            ? typeof rawNote === 'string' && rawNote.trim()
              ? rawNote.trim()
              : null
            : undefined,
        recipientKeys:
          body.recipientKeys && typeof body.recipientKeys === 'object' && !Array.isArray(body.recipientKeys)
            ? body.recipientKeys
            : undefined,
        trustCircleKeys:
          enableTrustCircle &&
          body.trustCircleKeys &&
          typeof body.trustCircleKeys === 'object' &&
          !Array.isArray(body.trustCircleKeys)
            ? body.trustCircleKeys
            : undefined,
      });
      if (!result) return next(httpError(404, 'NOT_FOUND', 'Dead man switch timer not found'));
      if (result.forbidden) return next(httpError(403, 'FORBIDDEN', 'Only timer owner can send heartbeat'));
      if (result.notArmed) return next(httpError(409, 'TIMER_NOT_ARMED', 'Timer is no longer armed'));
      res.json({ timer: result });
    } catch (err) {
      next(err);
    }
  });

  router.post('/:id/extend', async (req, res, next) => {
    try {
      const addSeconds = Math.round(Number(req.body?.addSeconds));
      if (!Number.isFinite(addSeconds) || addSeconds < 60 || addSeconds > 43200) {
        return next(
          httpError(
            400,
            'INVALID_EXTENSION',
            'addSeconds must be between 60 and 43200 seconds.',
          ),
        );
      }
      const result = await repos.deadManSwitches.extend(req.params.id, req.uid, addSeconds);
      if (!result) return next(httpError(404, 'NOT_FOUND', 'Dead man switch timer not found'));
      if (result.forbidden) return next(httpError(403, 'FORBIDDEN', 'Only timer owner can extend timer'));
      if (result.notArmed) return next(httpError(409, 'TIMER_NOT_ARMED', 'Timer is no longer armed'));
      res.json({ timer: result, serverNow: new Date().toISOString() });
    } catch (err) {
      next(err);
    }
  });

  router.post('/:id/checkin', async (req, res, next) => {
    try {
      const result = await repos.deadManSwitches.markCheckedIn(req.params.id, req.uid);
      if (!result) return next(httpError(404, 'NOT_FOUND', 'Dead man switch timer not found'));
      if (result.forbidden) return next(httpError(403, 'FORBIDDEN', 'Only timer owner can check in'));
      if (result.notArmed) return next(httpError(409, 'TIMER_NOT_ARMED', 'Timer is no longer armed'));
      res.json({ ok: true, timer: result, serverNow: new Date().toISOString() });
    } catch (err) {
      next(err);
    }
  });

  router.post('/:id/cancel', async (req, res, next) => {
    try {
      const result = await repos.deadManSwitches.markCancelled(req.params.id, req.uid);
      if (!result) return next(httpError(404, 'NOT_FOUND', 'Dead man switch timer not found'));
      if (result.forbidden) return next(httpError(403, 'FORBIDDEN', 'Only timer owner can cancel timer'));
      if (result.notArmed) return next(httpError(409, 'TIMER_NOT_ARMED', 'Timer is no longer armed'));
      res.json({ ok: true, status: 'cancelled', timer: result });
    } catch (err) {
      next(err);
    }
  });

  /**
   * Covert Duress PIN endpoint:
   * - Internally transitions timer to `triggered`, creates `sos_events` with `triggerSource: 'duress_pin'`,
   *   notifies family circle + Mini-SOC (`DURESS_SOS` CRITICAL).
   * - Returns HTTP 200 `{ ok: true, status: 'cancelled' }` to maintain UI camouflage under coercion.
   */
  router.post('/:id/duress-fake-cancel', async (req, res, next) => {
    try {
      const existing = await repos.deadManSwitches.getById(req.params.id);
      if (!existing) return next(httpError(404, 'NOT_FOUND', 'Dead man switch timer not found'));
      if (existing.userId !== req.uid) {
        return next(httpError(403, 'FORBIDDEN', 'Only timer owner can invoke duress cancel'));
      }

      const body = req.body ?? {};
      if (existing.status === 'armed') {
        await watchdog.triggerTimer({
          timer: existing,
          triggerSource: 'duress_pin',
          overrideEncryptedLocation: body.encryptedLocation,
          overrideEncryptedNote: body.encryptedNote,
          overrideEncryptedEvent: body.encryptedEvent,
          overrideRecipientKeys: body.recipientKeys,
          overrideTrustCircleKeys: enableTrustCircle ? body.trustCircleKeys : undefined,
          ipAddress: req.ip ?? null,
        });
      }

      // Disguised response matching normal cancel
      res.status(200).json({ ok: true, status: 'cancelled' });
    } catch (err) {
      next(err);
    }
  });

  return router;
}
