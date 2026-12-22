import crypto from 'node:crypto';
import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';

export function createSafeZonesRouter({ repos, realtime }) {
  const router = Router();

  router.get('/', async (req, res, next) => {
    try {
      const zones = await repos.safeZones.listForGuardian(req.uid);
      const targetZones = await repos.safeZones.listForTarget(req.uid);
      res.json({ zones: [...zones, ...targetZones.filter((z) => z.guardianUid !== req.uid)] });
    } catch (err) { next(err); }
  });

  router.post('/', async (req, res, next) => {
    try {
      const body = req.body ?? {};
      const targetUid = String(body.targetUid ?? '').trim();
      const encryptedZone = String(body.encryptedZone ?? '').trim();
      const zoneName = String(body.zoneName ?? '').trim();
      const radiusKm = Number(body.radiusKm);
      const maxOutsideMinutes =
        body.maxOutsideMinutes !== undefined ? Number(body.maxOutsideMinutes) : 0;
      if (!targetUid || !encryptedZone || !zoneName || !Number.isFinite(radiusKm) || radiusKm <= 0 || radiusKm > 50) {
        return next(httpError(400, 'BAD_REQUEST', 'targetUid, zoneName, encryptedZone and radiusKm in (0, 50] are required'));
      }
      const zoneType = String(body.zoneType ?? 'custom').trim() || 'custom';
      if (!['home', 'school', 'tutoring', 'relative', 'hospital', 'custom'].includes(zoneType)) {
        return next(httpError(400, 'BAD_REQUEST', 'Invalid zoneType'));
      }
      if (!Number.isFinite(maxOutsideMinutes) || maxOutsideMinutes < 0 || maxOutsideMinutes > 1440) {
        return next(httpError(400, 'BAD_REQUEST', 'maxOutsideMinutes must be between 0 and 1440'));
      }
      // Chỉ phụ huynh trong cùng gia đình mới tạo vùng an toàn (trigger
      // RBAC ở CSDL chặn thêm một lớp). Tự tạo vùng cho chính mình cũng
      // phải là phụ huynh của một gia đình.
      const shared = await repos.families.sharedMemberships(req.uid, targetUid);
      const parentShared = shared.find((m) => m.myRole === 'parent'
        && (!body.familyId || m.familyId === String(body.familyId).trim()));
      if (!parentShared) {
        return next(httpError(403, 'FORBIDDEN',
          'Only a parent in the same family can create a safe zone'));
      }
      const zone = await repos.safeZones.upsert({
        zoneId: String(body.zoneId ?? `zone_${crypto.randomUUID()}`),
        familyId: parentShared.familyId,
        guardianUid: req.uid,
        targetUid,
        zoneName,
        zoneType,
        encryptedZone,
        recipientKeys: (body.recipientKeys && typeof body.recipientKeys === 'object')
          ? body.recipientKeys : {},
        radiusKm,
        cooldownMinutes: body.cooldownMinutes != null ? Number(body.cooldownMinutes) : 5,
        maxOutsideMinutes: Math.round(maxOutsideMinutes),
        isActive: body.isActive !== false,
      });
      realtime?.emitToUsers([req.uid, targetUid], 'safe_zone:updated', zone);
      res.status(201).json({ zone });
    } catch (err) { next(err); }
  });

  router.patch('/:zoneId', async (req, res, next) => {
    try {
      const zoneId = String(req.params.zoneId ?? '').trim();
      const body = req.body ?? {};
      const radiusKm = body.radiusKm !== undefined ? Number(body.radiusKm) : undefined;
      if (radiusKm !== undefined && (!Number.isFinite(radiusKm) || radiusKm <= 0)) {
        return next(httpError(400, 'BAD_REQUEST', 'radiusKm must be a positive number'));
      }
      const maxOutsideMinutes =
        body.maxOutsideMinutes !== undefined ? Number(body.maxOutsideMinutes) : undefined;
      if (
        maxOutsideMinutes !== undefined &&
        (!Number.isFinite(maxOutsideMinutes) || maxOutsideMinutes < 0 || maxOutsideMinutes > 1440)
      ) {
        return next(httpError(400, 'BAD_REQUEST', 'maxOutsideMinutes must be between 0 and 1440'));
      }
      const updated = await repos.safeZones.update(zoneId, req.uid, {
        zoneName: body.zoneName !== undefined ? String(body.zoneName).trim() : undefined,
        zoneType: body.zoneType !== undefined ? String(body.zoneType).trim() : undefined,
        encryptedZone: body.encryptedZone !== undefined ? String(body.encryptedZone).trim() : undefined,
        radiusKm,
        cooldownMinutes: body.cooldownMinutes !== undefined ? Number(body.cooldownMinutes) : undefined,
        maxOutsideMinutes:
          maxOutsideMinutes !== undefined ? Math.round(maxOutsideMinutes) : undefined,
        isActive: body.isActive !== undefined ? Boolean(body.isActive) : undefined,
      });
      if (!updated) return next(httpError(404, 'NOT_FOUND', 'Safe zone not found'));
      realtime?.emitToUsers([updated.guardianUid, updated.targetUid], 'safe_zone:updated', updated);
      res.json({ zone: updated });
    } catch (err) { next(err); }
  });

  router.delete('/:zoneId', async (req, res, next) => {
    try {
      const zoneId = String(req.params.zoneId ?? '').trim();
      const deleted = await repos.safeZones.delete(zoneId, req.uid);
      if (!deleted) return next(httpError(404, 'NOT_FOUND', 'Safe zone not found'));
      realtime?.emitToUsers([deleted.guardianUid, deleted.targetUid], 'safe_zone:deleted', {
        zoneId,
        guardianUid: deleted.guardianUid,
        targetUid: deleted.targetUid,
      });
      res.json({ ok: true });
    } catch (err) { next(err); }
  });

  return router;
}
