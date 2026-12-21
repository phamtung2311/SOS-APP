import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';
import { createSensitiveRateLimit } from '../middleware/rateLimit.js';

export function createPairingCodesRouter({ repos, realtime, telemetry = null } = {}) {
  const router = Router();
  const limiter = createSensitiveRateLimit({ telemetry });

  router.post('/', limiter, async (req, res, next) => {
    try {
      const body = req.body ?? {};
      const code = String(body.code ?? '').trim();
      if (!/^\d{6}$/.test(code)) {
        return next(httpError(400, 'BAD_REQUEST', 'code must be a 6-digit string'));
      }
      const expiresAt = body.expiresAt
        ? new Date(body.expiresAt)
        : new Date(Date.now() + 10 * 60 * 1000);
      if (Number.isNaN(expiresAt.getTime()) || expiresAt.getTime() <= Date.now()) {
        return next(httpError(400, 'BAD_REQUEST', 'expiresAt must be a future timestamp'));
      }

      const pairing = await repos.pairingCodes.create({
        code,
        uid: req.uid,
        name: typeof body.name === 'string' ? body.name : 'Thành viên',
        email: typeof body.email === 'string' ? body.email.trim().toLowerCase() : req.email,
        expiresAt: expiresAt.toISOString(),
      });
      res.status(201).json({ pairing });
    } catch (err) {
      next(err);
    }
  });

  router.get('/:code', limiter, async (req, res, next) => {
    try {
      const code = String(req.params.code ?? '').trim();
      const pairing = await repos.pairingCodes.getByCode(code);
      if (!pairing) {
        return next(httpError(404, 'NOT_FOUND', 'Pairing code not found'));
      }
      const isOwner = pairing.uid === req.uid;
      const isExpired = Date.now() >= new Date(pairing.expiresAt).getTime();
      if (!isOwner && (pairing.status !== 'active' || isExpired)) {
        return next(httpError(404, 'NOT_FOUND', 'Pairing code is inactive or expired'));
      }
      res.json({ pairing });
    } catch (err) {
      next(err);
    }
  });

  router.post('/:code/redeem', limiter, async (req, res, next) => {
    try {
      const code = String(req.params.code ?? '').trim();
      const result = await repos.pairingCodes.redeem(code, req.uid, req.email);
      if (result.status === 'NOT_FOUND') {
        return next(httpError(404, 'NOT_FOUND', 'Pairing code not found'));
      }
      if (result.status === 'NOT_ACTIVE') {
        return next(httpError(409, 'PAIRING_USED', 'Pairing code already used or revoked'));
      }
      if (result.status === 'EXPIRED') {
        return next(httpError(410, 'PAIRING_EXPIRED', 'Pairing code has expired'));
      }
      if (result.status === 'SELF_PAIR') {
        return next(httpError(403, 'FORBIDDEN', 'Cannot redeem your own pairing code'));
      }

      realtime?.emitToUser(result.pairing.uid, 'pairing:used', result.pairing);
      res.json({ ok: true, pairing: result.pairing });
    } catch (err) {
      next(err);
    }
  });

  router.patch('/:code', (req, res, next) => {
    const body = req.body ?? {};
    const immutableFields = ['uid', 'code', 'createdAt', 'expiresAt'];
    for (const f of immutableFields) {
      if (f in body) {
        return next(httpError(403, 'IMMUTABLE_FIELD', `Field ${f} cannot be modified`));
      }
    }
    return next(httpError(400, 'BAD_REQUEST', 'Use POST /api/pairing-codes/:code/redeem'));
  });

  router.delete('/:code', async (req, res, next) => {
    try {
      const code = String(req.params.code ?? '').trim();
      const pairing = await repos.pairingCodes.getByCode(code);
      if (!pairing) {
        return next(httpError(404, 'NOT_FOUND', 'Pairing code not found'));
      }
      if (pairing.uid !== req.uid) {
        return next(httpError(403, 'FORBIDDEN', 'Only owner can revoke pairing code'));
      }
      await repos.pairingCodes.delete(code);
      res.json({ ok: true });
    } catch (err) {
      next(err);
    }
  });

  return router;
}
