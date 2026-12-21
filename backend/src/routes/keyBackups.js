import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';
import { createSensitiveRateLimit } from '../middleware/rateLimit.js';

const ALLOWED_BACKUP_FIELDS = new Set([
  'version',
  'alg',
  'iterations',
  'salt',
  'nonce',
  'ciphertext',
  'mac',
  'publicKey',
  'publicKeyFingerprint',
  'overwriteExisting',
]);

const REQUIRED_STRING_FIELDS = ['version', 'alg', 'salt', 'nonce', 'ciphertext', 'mac'];

export function createKeyBackupsRouter({ repos, telemetry = null } = {}) {
  const router = Router();
  const limiter = createSensitiveRateLimit({ telemetry });

  router.get('/me', async (req, res, next) => {
    try {
      const backup = await repos.keyBackups.getByUid(req.uid);
      res.json({ exists: Boolean(backup), backup });
    } catch (err) {
      next(err);
    }
  });

  router.put('/me', limiter, async (req, res, next) => {
    try {
      const body = req.body ?? {};
      for (const key of Object.keys(body)) {
        if (!ALLOWED_BACKUP_FIELDS.has(key)) {
          return next(httpError(400, 'INVALID_SCHEMA', `Disallowed field in backup payload: ${key}`));
        }
      }
      for (const field of REQUIRED_STRING_FIELDS) {
        if (typeof body[field] !== 'string' || body[field].trim().length === 0) {
          return next(httpError(400, 'INVALID_SCHEMA', `Missing or invalid field: ${field}`));
        }
      }
      const iterations = Number(body.iterations);
      if (!Number.isInteger(iterations) || iterations < 10000) {
        return next(httpError(400, 'INVALID_SCHEMA', 'iterations must be an integer >= 10000'));
      }

      const overwriteExisting = body.overwriteExisting === true;
      const result = await repos.keyBackups.upsert(
        req.uid,
        {
          version: body.version,
          alg: body.alg,
          iterations,
          salt: body.salt,
          nonce: body.nonce,
          ciphertext: body.ciphertext,
          mac: body.mac,
          publicKey: typeof body.publicKey === 'string' ? body.publicKey : '',
          publicKeyFingerprint:
            typeof body.publicKeyFingerprint === 'string' ? body.publicKeyFingerprint : '',
        },
        { overwriteExisting },
      );

      if (result.conflict) {
        return next(
          httpError(
            409,
            'EXISTING_BACKUP_CONFLICT',
            'Key backup already exists. Set overwriteExisting=true to replace it.',
          ),
        );
      }

      res.status(200).json({ ok: true, backup: result.backup });
    } catch (err) {
      next(err);
    }
  });

  router.delete('/me', async (req, res, next) => {
    try {
      await repos.keyBackups.delete(req.uid);
      res.json({ ok: true });
    } catch (err) {
      next(err);
    }
  });

  router.all('/:uid', (req, res, next) => {
    if (req.params.uid !== req.uid) {
      return next(httpError(403, 'FORBIDDEN', 'Key backups are strictly owner-only'));
    }
    return next(httpError(400, 'BAD_REQUEST', 'Use /api/key-backups/me'));
  });

  return router;
}
