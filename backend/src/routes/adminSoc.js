import crypto from 'node:crypto';
import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';
import { requireRole } from '../middleware/rbac.js';
import {
  SECURITY_EVENT_TYPES,
  SEVERITY_LEVELS,
} from '../services/securityTelemetryService.js';
import { verifyEvidenceChain } from '../services/evidenceLedgerService.js';
import {
  VALID_RISK_CATEGORIES,
  VALID_RISK_FILTER_STATUSES,
  VALID_RISK_REVIEW_STATUSES,
  sanitizeRiskText,
} from './communityRisks.js';

export function createAdminSocRouter({ repos, realtime = null, telemetry = null }) {
  const router = Router();
  router.use(requireRole('admin'));

  router.get('/overview', async (req, res, next) => {
    try {
      const [totalUsers, deviceStats, activeSosCount, securityEvents24h] = await Promise.all([
        repos.users.countAll(),
        repos.devices.getStats(),
        repos.sosEvents.countActive(),
        repos.securityEvents.getOverviewLast24h(),
      ]);

      res.json({
        overview: {
          totalUsers,
          totalDevices: deviceStats.totalDevices,
          rootedDevices: deviceStats.rootedOrFlaggedDevices,
          compromisedDevices: deviceStats.rootedOrFlaggedDevices,
          activeSosCount,
          securityEvents24h,
        },
      });
    } catch (err) {
      next(err);
    }
  });

  router.get('/security-events', async (req, res, next) => {
    try {
      const rawSeverity = req.query.severity
        ? String(req.query.severity).trim().toUpperCase()
        : null;
      const rawEventType = req.query.eventType
        ? String(req.query.eventType).trim().toUpperCase()
        : null;
      const limit = Number(req.query.limit ?? 50);

      if (rawSeverity && !SEVERITY_LEVELS.has(rawSeverity)) {
        return next(httpError(400, 'BAD_REQUEST', `Invalid severity filter: ${rawSeverity}`));
      }
      if (rawEventType && !SECURITY_EVENT_TYPES.has(rawEventType)) {
        return next(httpError(400, 'BAD_REQUEST', `Invalid eventType filter: ${rawEventType}`));
      }

      const events = await repos.securityEvents.list({
        severity: rawSeverity,
        eventType: rawEventType,
        limit,
      });
      res.json({ events });
    } catch (err) {
      next(err);
    }
  });

  router.get('/sos-events', async (req, res, next) => {
    try {
      const rawStatus = req.query.status ? String(req.query.status).trim().toLowerCase() : null;
      if (rawStatus && !['active', 'resolved', 'cancelled'].includes(rawStatus)) {
        return next(httpError(400, 'BAD_REQUEST', `Invalid SOS status filter: ${rawStatus}`));
      }
      const limit = Number(req.query.limit ?? 50);
      // Zero-Knowledge invariant: ONLY status metadata, never ciphertext or decrypted content
      const events = await repos.sosEvents.listAllMetadata({
        status: rawStatus,
        limit,
      });
      res.json({ events });
    } catch (err) {
      next(err);
    }
  });

  router.get('/sos-events/:sosId/evidence', async (req, res, next) => {
    try {
      const sosId = String(req.params.sosId ?? '').trim();
      const event = await repos.sosEvents.getById(sosId);
      if (!event) {
        return next(httpError(404, 'NOT_FOUND', 'SOS event not found'));
      }
      const entries = await repos.evidenceLedger.listBySosId(sosId);
      const serverVerification = verifyEvidenceChain(entries);
      // Zero-Knowledge invariant: TUYỆT ĐỐI KHÔNG chứa encryptedEvent/encryptedLocation/encryptedAudio hay plaintext
      res.json({
        sosId: event.sosId,
        triggerSource: event.triggerSource ?? 'manual',
        status: event.status,
        entries,
        serverVerification,
      });
    } catch (err) {
      next(err);
    }
  });

  router.get('/devices', async (req, res, next) => {
    try {
      const limit = Number(req.query.limit ?? 200);
      const devices = await repos.devices.listAll({ limit });
      res.json({ devices });
    } catch (err) {
      next(err);
    }
  });

  router.get('/users', async (req, res, next) => {
    try {
      const limit = Number(req.query.limit ?? 200);
      const users =
        typeof repos.users.listAll === 'function'
          ? await repos.users.listAll({ limit })
          : [];
      res.json({ users });
    } catch (err) {
      next(err);
    }
  });

  router.post('/users/:uid/lock', async (req, res, next) => {
    try {
      const targetUid = String(req.params.uid ?? '').trim();
      if (!targetUid) {
        return next(httpError(400, 'BAD_REQUEST', 'Target uid is required'));
      }
      if (targetUid === req.uid) {
        return next(
          httpError(400, 'CANNOT_LOCK_SELF', 'Administrator cannot lock their own account'),
        );
      }

      const user = await repos.users.setAccountStatus(targetUid, 'locked');
      const reason =
        typeof req.body?.reason === 'string' && req.body.reason.trim()
          ? req.body.reason.trim().slice(0, 256)
          : 'Locked by SOC administrator';

      await telemetry?.recordEvent?.({
        uid: targetUid,
        eventType: 'ACCOUNT_LOCKED',
        severity: 'HIGH',
        ipAddress: req.ip ?? null,
        metadata: {
          lockedByUid: req.uid,
          reason,
        },
      });

      res.json({ ok: true, user });
    } catch (err) {
      next(err);
    }
  });

  router.post('/users/:uid/unlock', async (req, res, next) => {
    try {
      const targetUid = String(req.params.uid ?? '').trim();
      if (!targetUid) {
        return next(httpError(400, 'BAD_REQUEST', 'Target uid is required'));
      }
      const user = await repos.users.setAccountStatus(targetUid, 'active');
      res.json({ ok: true, user });
    } catch (err) {
      next(err);
    }
  });

  router.post('/devices/:uid/remote-wipe', async (req, res, next) => {
    try {
      const targetUid = String(req.params.uid ?? '').trim();
      if (!targetUid) {
        return next(httpError(400, 'BAD_REQUEST', 'Target uid is required'));
      }
      const rawDeviceId = req.body?.deviceId ?? req.body?.targetDeviceId ?? null;
      const targetDeviceId =
        typeof rawDeviceId === 'string' && rawDeviceId.trim() ? rawDeviceId.trim() : null;
      const reason =
        typeof req.body?.reason === 'string' && req.body.reason.trim()
          ? req.body.reason.trim().slice(0, 256)
          : 'Remote wipe initiated by SOC administrator';

      const command = await repos.remoteCommands.create({
        commandId: `cmd_${crypto.randomUUID()}`,
        targetUid,
        targetDeviceId,
        issuedByUid: req.uid,
        commandType: 'REMOTE_WIPE',
        status: 'pending',
        reason,
      });

      await repos.devices.markUserDevicesStatus(targetUid, 'wipe_pending', targetDeviceId);

      if (typeof realtime?.emitDeviceCommand === 'function') {
        realtime.emitDeviceCommand(targetUid, command);
      } else {
        realtime?.emitToUser?.(targetUid, 'device:command', command);
      }

      await telemetry?.recordEvent?.({
        uid: targetUid,
        deviceId: targetDeviceId,
        eventType: 'REMOTE_WIPE_SENT',
        severity: 'HIGH',
        ipAddress: req.ip ?? null,
        metadata: {
          commandId: command.commandId,
          issuedByUid: req.uid,
          reason,
        },
      });

      res.status(201).json({ command });
    } catch (err) {
      next(err);
    }
  });

  router.post('/devices/:uid/revoke-session', async (req, res, next) => {
    try {
      const targetUid = String(req.params.uid ?? '').trim();
      if (!targetUid) {
        return next(httpError(400, 'BAD_REQUEST', 'Target uid is required'));
      }
      const rawDeviceId = req.body?.deviceId ?? req.body?.targetDeviceId ?? null;
      const targetDeviceId =
        typeof rawDeviceId === 'string' && rawDeviceId.trim() ? rawDeviceId.trim() : null;
      const reason =
        typeof req.body?.reason === 'string' && req.body.reason.trim()
          ? req.body.reason.trim().slice(0, 256)
          : 'Session revoked by SOC administrator';

      const command = await repos.remoteCommands.create({
        commandId: `cmd_${crypto.randomUUID()}`,
        targetUid,
        targetDeviceId,
        issuedByUid: req.uid,
        commandType: 'REVOKE_SESSION',
        status: 'pending',
        reason,
      });

      await repos.devices.markUserDevicesStatus(targetUid, 'revoked', targetDeviceId);

      if (typeof realtime?.emitDeviceCommand === 'function') {
        realtime.emitDeviceCommand(targetUid, command);
      } else {
        realtime?.emitToUser?.(targetUid, 'device:command', command);
      }

      res.status(201).json({ command });
    } catch (err) {
      next(err);
    }
  });

  // ---------------------------------------------------------------------------
  // Task 4.1: Kiểm duyệt điểm rủi ro cộng đồng (Chống spam / Map Poisoning)
  // ---------------------------------------------------------------------------

  router.get('/community-risks', async (req, res, next) => {
    try {
      const rawStatus = req.query.status
        ? String(req.query.status).trim().toLowerCase()
        : 'all';
      if (!VALID_RISK_FILTER_STATUSES.has(rawStatus)) {
        return next(httpError(400, 'BAD_REQUEST', `Invalid status filter: ${rawStatus}`));
      }
      const rawCategory = req.query.category
        ? String(req.query.category).trim().toLowerCase()
        : 'all';
      if (rawCategory !== 'all' && !VALID_RISK_CATEGORIES.has(rawCategory)) {
        return next(httpError(400, 'BAD_REQUEST', `Invalid category filter: ${rawCategory}`));
      }
      const limit = Number(req.query.limit ?? 200);
      const reports = await repos.communityRisks.listForAdmin({
        status: rawStatus === 'all' ? null : rawStatus,
        category: rawCategory === 'all' ? null : rawCategory,
        limit,
      });
      res.json({ reports });
    } catch (err) {
      next(err);
    }
  });

  router.patch('/community-risks/:id/review', async (req, res, next) => {
    try {
      const id = String(req.params.id ?? '').trim();
      if (!id) {
        return next(httpError(400, 'BAD_REQUEST', 'Report id is required'));
      }
      const status = String(req.body?.status ?? '').trim().toLowerCase();
      if (!VALID_RISK_REVIEW_STATUSES.has(status)) {
        return next(
          httpError(400, 'BAD_REQUEST', 'status must be approved, rejected, or revoked'),
        );
      }
      const reviewNote = sanitizeRiskText(req.body?.reviewNote ?? '', 250) || null;

      const updated = await repos.communityRisks.reviewReport({
        id,
        status,
        reviewedBy: req.uid,
        reviewNote,
      });
      if (!updated) {
        return next(httpError(404, 'NOT_FOUND', 'Community risk report not found'));
      }

      if (status === 'approved' || status === 'revoked') {
        realtime?.emitCommunityRiskUpdate?.({
          action: status,
          risk: {
            id: updated.id,
            category: updated.category,
            severity: updated.severity,
            title: updated.title,
            description: updated.description,
            lat: updated.lat,
            lng: updated.lng,
            radiusMeters: updated.radiusMeters,
            expiresAt: updated.expiresAt,
            createdAt: updated.createdAt,
          },
        });
      }

      await telemetry?.recordEvent?.({
        uid: updated.reporterUid,
        eventType: 'COMMUNITY_RISK_REVIEWED',
        severity: 'LOW',
        ipAddress: req.ip ?? null,
        metadata: {
          reportId: updated.id,
          category: updated.category,
          decision: status,
          reviewedBy: req.uid,
        },
      });

      res.json({ report: updated });
    } catch (err) {
      next(err);
    }
  });

  return router;
}
