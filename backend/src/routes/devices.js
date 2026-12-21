import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';
import { parseAndValidateP256Spki } from '../services/evidenceLedgerService.js';

function normalizeRaspFlags(raw) {
  const src = raw && typeof raw === 'object' && !Array.isArray(raw) ? raw : {};
  return {
    rooted: Boolean(src.rooted),
    frida: Boolean(src.frida),
    debugger: Boolean(src.debugger),
    tampered: Boolean(src.tampered),
    emulator: Boolean(src.emulator),
  };
}

export function createDevicesRouter({ repos, telemetry = null }) {
  const router = Router();

  router.post('/register', async (req, res, next) => {
    try {
      const body = req.body ?? {};
      const deviceId = String(body.deviceId ?? body.device_id ?? '').trim();
      if (!deviceId || deviceId.length > 256) {
        return next(httpError(400, 'BAD_REQUEST', 'Valid deviceId is required'));
      }

      const raspFlags = normalizeRaspFlags(body.raspFlags ?? body.rasp_flags);
      const isRooted = Boolean(body.isRooted ?? body.is_rooted ?? raspFlags.rooted);
      if (isRooted) {
        raspFlags.rooted = true;
      }

      const rawSpki = body.signingPublicKeySpki ?? body.signing_public_key_spki ?? null;
      const rawSigningFp =
        body.signingKeyFingerprint ?? body.signing_key_fingerprint ?? null;
      let signingPublicKeySpki = null;
      let signingKeyFingerprint = null;
      if (typeof rawSpki === 'string' && rawSpki.trim()) {
        const parsedSpki = parseAndValidateP256Spki(rawSpki);
        if (!parsedSpki.valid) {
          return next(
            httpError(400, 'INVALID_SIGNING_KEY', parsedSpki.error || 'Invalid ECDSA P-256 SPKI'),
          );
        }
        if (
          typeof rawSigningFp === 'string' &&
          rawSigningFp.trim() &&
          rawSigningFp.trim().toLowerCase() !== parsedSpki.fingerprint
        ) {
          return next(
            httpError(
              400,
              'INVALID_SIGNING_KEY',
              'signingKeyFingerprint does not match SHA-256(signingPublicKeySpki)',
            ),
          );
        }
        signingPublicKeySpki = parsedSpki.spkiBase64;
        signingKeyFingerprint = parsedSpki.fingerprint;
      }

      const device = await repos.devices.upsertDevice({
        deviceId,
        uid: req.uid,
        deviceName: body.deviceName ?? body.device_name ?? null,
        platform: body.platform ?? 'android',
        appVersion: body.appVersion ?? body.app_version ?? null,
        publicKeyFingerprint:
          body.publicKeyFingerprint ?? body.public_key_fingerprint ?? null,
        signingPublicKeySpki,
        signingKeyFingerprint,
        isRooted,
        raspFlags,
        status: 'active',
        lastIp: req.ip ?? null,
      });

      const alertsTriggered = [];
      const raspAlerts = [
        { flag: raspFlags.frida, eventType: 'FRIDA_DETECTED', severity: 'CRITICAL' },
        { flag: raspFlags.tampered, eventType: 'APK_TAMPERED', severity: 'CRITICAL' },
        { flag: raspFlags.debugger, eventType: 'DEBUGGER_DETECTED', severity: 'HIGH' },
        { flag: isRooted || raspFlags.rooted, eventType: 'ROOT_DETECTED', severity: 'HIGH' },
      ];

      for (const alert of raspAlerts) {
        if (!alert.flag) continue;
        const evt = await telemetry?.recordEvent?.({
          uid: req.uid,
          deviceId: device.deviceId,
          eventType: alert.eventType,
          severity: alert.severity,
          ipAddress: req.ip ?? null,
          metadata: {
            source: 'device_register',
            platform: device.platform,
            appVersion: device.appVersion,
            raspFlags,
          },
        });
        if (evt) alertsTriggered.push(evt);
      }

      res.status(200).json({ device, alertsTriggered });
    } catch (err) {
      next(err);
    }
  });

  router.get('/me', async (req, res, next) => {
    try {
      const devices = await repos.devices.listByUid(req.uid);
      res.json({ devices });
    } catch (err) {
      next(err);
    }
  });

  router.get('/commands/pending', async (req, res, next) => {
    try {
      const deviceId = req.query.deviceId ? String(req.query.deviceId).trim() : null;
      const commands = await repos.remoteCommands.listPendingForUser(req.uid, { deviceId });
      res.json({ commands });
    } catch (err) {
      next(err);
    }
  });

  router.post('/commands/:commandId/ack', async (req, res, next) => {
    try {
      const commandId = String(req.params.commandId ?? '').trim();
      if (!commandId) {
        return next(httpError(400, 'BAD_REQUEST', 'commandId is required'));
      }

      const result = await repos.remoteCommands.acknowledge(commandId, req.uid);
      if (!result) {
        return next(httpError(404, 'NOT_FOUND', 'Remote command not found'));
      }
      if (result.forbidden) {
        return next(
          httpError(403, 'FORBIDDEN', 'Not authorized to acknowledge this remote command'),
        );
      }

      const bodyDeviceId = req.body?.deviceId ?? req.body?.device_id ?? null;
      const resolvedDeviceId =
        result.targetDeviceId ??
        (typeof bodyDeviceId === 'string' && bodyDeviceId.trim() ? bodyDeviceId.trim() : null);

      const nextDeviceStatus =
        result.commandType === 'REMOTE_WIPE' ? 'wiped' : 'revoked';
      await repos.devices.markUserDevicesStatus(req.uid, nextDeviceStatus, resolvedDeviceId);

      await telemetry?.recordEvent?.({
        uid: req.uid,
        deviceId: resolvedDeviceId,
        eventType: 'REMOTE_WIPE_ACK',
        severity: 'MEDIUM',
        ipAddress: req.ip ?? null,
        metadata: {
          commandId: result.commandId,
          commandType: result.commandType,
          deviceStatus: nextDeviceStatus,
        },
      });

      res.json({ ok: true, command: result });
    } catch (err) {
      next(err);
    }
  });

  return router;
}
