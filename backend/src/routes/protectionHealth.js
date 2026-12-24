import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';
import { createFamilyAlert } from '../services/familyAlerts.js';

const VALID_HEALTH_STATUSES = new Set(['healthy', 'degraded', 'critical']);
const COOLDOWN_MS = 30 * 60 * 1000;

export function createProtectionHealthRouter({
  repos,
  realtime = null,
  fcmService = null,
} = {}) {
  const router = Router();

  router.put('/users/me/protection-health', async (req, res, next) => {
    try {
      const body = req.body ?? {};
      const gpsEnabled = body.gpsEnabled !== undefined ? Boolean(body.gpsEnabled) : true;
      const batteryOptExempt =
        body.batteryOptExempt !== undefined ? Boolean(body.batteryOptExempt) : true;
      const backgroundLocationGranted =
        body.backgroundLocationGranted !== undefined
          ? Boolean(body.backgroundLocationGranted)
          : true;
      const notificationsEnabled =
        body.notificationsEnabled !== undefined ? Boolean(body.notificationsEnabled) : true;
      const backgroundServiceRunning =
        body.backgroundServiceRunning !== undefined
          ? Boolean(body.backgroundServiceRunning)
          : true;

      let status;
      if (body.status !== undefined && body.status !== null) {
        status = String(body.status).trim().toLowerCase();
        if (!VALID_HEALTH_STATUSES.has(status)) {
          return next(
            httpError(
              400,
              'BAD_REQUEST',
              "status must be 'healthy', 'degraded', or 'critical'",
            ),
          );
        }
      } else if (!gpsEnabled) {
        status = 'critical';
      } else if (
        !batteryOptExempt ||
        !backgroundLocationGranted ||
        !notificationsEnabled ||
        !backgroundServiceRunning
      ) {
        status = 'degraded';
      } else {
        status = 'healthy';
      }

      const rawIssues = Array.isArray(body.issues) ? body.issues : [];
      const issues = rawIssues
        .map((item) => String(item ?? '').trim())
        .filter((s) => s.length > 0)
        .slice(0, 32)
        .map((s) => s.slice(0, 128));

      const oemManufacturer =
        typeof body.oemManufacturer === 'string' && body.oemManufacturer.trim()
          ? body.oemManufacturer.trim().slice(0, 64)
          : null;

      let checkedAt = new Date().toISOString();
      if (body.checkedAt !== undefined && body.checkedAt !== null) {
        const parsed = new Date(body.checkedAt);
        if (Number.isNaN(parsed.getTime())) {
          return next(httpError(400, 'BAD_REQUEST', 'checkedAt must be a valid ISO timestamp'));
        }
        checkedAt = parsed.toISOString();
      }

      const prevSnapshot = await repos.families.getProtectionHealth?.(req.uid);
      const snapshot = await repos.families.upsertProtectionHealth(req.uid, {
        status,
        issues,
        oemManufacturer,
        batteryOptExempt,
        gpsEnabled,
        backgroundLocationGranted,
        notificationsEnabled,
        backgroundServiceRunning,
        checkedAt,
      });

      const myFamilies = (await repos.families.listForUser(req.uid)) ?? [];
      const profile = await repos.users.getByUid(req.uid).catch(() => null);
      const memberName = profile?.displayName || req.user?.name || 'Thành viên';
      const alertsCreated = [];

      for (const family of myFamilies) {
        const parentUids = (family.members ?? [])
          .filter((m) => m.role === 'parent' && m.uid !== req.uid)
          .map((m) => m.uid);

        if (snapshot.status === 'degraded' || snapshot.status === 'critical') {
          const alertType = !snapshot.gpsEnabled ? 'gps_disabled' : 'protection_health_degraded';
          const dedupeKey = `health:${family.id}:${req.uid}:${alertType}`;
          const sinceIso = new Date(Date.now() - COOLDOWN_MS).toISOString();
          const recent = await repos.families.findRecentAlert?.({
            dedupeKey,
            sinceIso,
            activeOnly: true,
          });

          if (!recent) {
            const title = !snapshot.gpsEnabled
              ? `${memberName} đã tắt GPS`
              : `Cảnh báo bảo vệ thiết bị của ${memberName}`;
            const detail =
              issues.length > 0
                ? issues.join(', ')
                : !snapshot.gpsEnabled
                  ? 'GPS đang bị tắt trên thiết bị.'
                  : 'Quyền vị trí nền, thông báo hoặc tối ưu hóa pin đang hạn chế bảo vệ.';
            const alert = await createFamilyAlert({
              repos,
              realtime,
              fcmService,
              familyId: family.id,
              childUid: req.uid,
              type: alertType,
              notifyScope: 'parents_only',
              title,
              body: detail,
              metadata: {
                status: snapshot.status,
                issues: snapshot.issues,
                oemManufacturer: snapshot.oemManufacturer,
                gpsEnabled: snapshot.gpsEnabled,
                batteryOptExempt: snapshot.batteryOptExempt,
                backgroundLocationGranted: snapshot.backgroundLocationGranted,
                notificationsEnabled: snapshot.notificationsEnabled,
                backgroundServiceRunning: snapshot.backgroundServiceRunning,
              },
              dedupeKey,
              recipientUids: parentUids,
            });
            alertsCreated.push(alert);
          }
        } else {
          const resolvedCount =
            (await repos.families.resolveProtectionHealthAlerts?.(family.id, req.uid)) ?? 0;
          const wasDegraded =
            prevSnapshot &&
            (prevSnapshot.status === 'degraded' || prevSnapshot.status === 'critical');

          if (wasDegraded || resolvedCount > 0) {
            const alert = await createFamilyAlert({
              repos,
              realtime,
              fcmService,
              familyId: family.id,
              childUid: req.uid,
              type: 'protection_health_recovered',
              title: `${memberName} đã khôi phục trạng thái bảo vệ`,
              body: 'GPS, quyền nền và tối ưu pin trên thiết bị đã sẵn sàng bảo vệ.',
              metadata: {
                status: snapshot.status,
                oemManufacturer: snapshot.oemManufacturer,
              },
              recipientUids: parentUids,
            });
            alertsCreated.push(alert);
          }
        }
      }

      res.json({ ok: true, snapshot, alertsCreated });
    } catch (err) {
      next(err);
    }
  });

  router.get('/families/:familyId/protection-health', async (req, res, next) => {
    try {
      const familyId = String(req.params.familyId ?? '').trim();
      const family = await repos.families.getFamily(familyId, req.uid);
      if (!family) return next(httpError(404, 'NOT_FOUND', 'Family not found'));
      const me = family.members.find((m) => m.uid === req.uid);
      if (!me) return next(httpError(403, 'FORBIDDEN', 'Not a member of this family'));

      const members = await repos.families.listProtectionHealthForFamily(family.id);
      res.json({ familyId: family.id, members });
    } catch (err) {
      next(err);
    }
  });

  return router;
}
