import crypto from 'node:crypto';
import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';
import { createFamilyAlert } from '../services/familyAlerts.js';

const VALID_ACK_TYPES = new Set(['delivered', 'participated']);
const DRILL_BANNER = '[DIỄN TẬP AN TOÀN]';

export function createSosDrillsRouter({
  repos,
  realtime = null,
  fcmService = null,
} = {}) {
  const router = Router();

  async function requireMember(familyId, uid) {
    const family = await repos.families.getFamily(familyId, uid);
    if (!family) throw httpError(404, 'NOT_FOUND', 'Family not found');
    const me = family.members.find((m) => m.uid === uid);
    if (!me) throw httpError(403, 'FORBIDDEN', 'Not a member of this family');
    return { family, me };
  }

  async function requireParent(familyId, uid) {
    const { family, me } = await requireMember(familyId, uid);
    if (me.role !== 'parent') {
      throw httpError(403, 'FORBIDDEN', 'Only a parent can initiate an SOS drill');
    }
    return { family, me };
  }

  router.get('/families/:familyId/drills', async (req, res, next) => {
    try {
      const { family } = await requireMember(String(req.params.familyId ?? '').trim(), req.uid);
      const data = await repos.families.listSosDrills(family.id);
      res.json({ familyId: family.id, ...data });
    } catch (err) {
      next(err);
    }
  });

  router.post('/families/:familyId/drills', async (req, res, next) => {
    try {
      const { family, me } = await requireParent(String(req.params.familyId ?? '').trim(), req.uid);
      const rawTitle =
        typeof req.body?.title === 'string' && req.body.title.trim()
          ? req.body.title.trim().slice(0, 180)
          : 'Diễn tập SOS hằng tháng';
      const title = rawTitle.startsWith(DRILL_BANNER)
        ? rawTitle
        : `${DRILL_BANNER} ${rawTitle}`;

      const { drill, report } = await repos.families.createSosDrill({
        drillId: `drill_${crypto.randomUUID()}`,
        familyId: family.id,
        initiatedByUid: req.uid,
        title,
      });

      const memberUids = (family.members ?? []).map((m) => m.uid);
      const otherMemberUids = memberUids.filter((u) => u !== req.uid);
      const actorName = me.displayName || req.user?.name || 'Phụ huynh';

      realtime?.emitToUsers?.(memberUids, 'family:drill', {
        isDrill: true,
        type: 'sos_drill',
        banner: DRILL_BANNER,
        drillId: drill.drillId,
        familyId: family.id,
        title: drill.title,
        initiatedByUid: req.uid,
        createdAt: drill.createdAt,
      });

      await createFamilyAlert({
        repos,
        realtime,
        fcmService,
        familyId: family.id,
        childUid: req.uid,
        type: 'sos_drill',
        title: `${DRILL_BANNER} Diễn tập SOS hằng tháng`,
        body: `${actorName} vừa phát bài diễn tập kiểm tra sẵn sàng thiết bị. Đây KHÔNG phải SOS thật.`,
        metadata: { isDrill: true, drillId: drill.drillId },
        recipientUids: otherMemberUids,
        skipFcm: true,
      }).catch(() => null);

      try {
        const tokenRows = otherMemberUids.length
          ? await repos.users?.getFcmTokensByUids?.(otherMemberUids)
          : [];
        const tokens = (Array.isArray(tokenRows) ? tokenRows : [])
          .map((row) => (typeof row === 'string' ? row : row.fcmToken ?? row.fcm_token))
          .filter((t) => typeof t === 'string' && t.trim().length > 0);
        if (tokens.length > 0) {
          await fcmService?.sendFamilyAlertNotification?.({
            tokens,
            title: `${DRILL_BANNER} Diễn tập SOS hằng tháng`,
            body: `${actorName} mời cả nhà xác nhận đã nhận thông báo diễn tập.`,
            data: {
              type: 'sos_drill',
              isDrill: 'true',
              drillId: drill.drillId,
              familyId: family.id,
            },
          });
        }
      } catch {
        // Non-fatal FCM failure
      }

      res.status(201).json({ ok: true, drill, report });
    } catch (err) {
      next(err);
    }
  });

  router.post('/families/:familyId/drills/:drillId/ack', async (req, res, next) => {
    try {
      const { family } = await requireMember(String(req.params.familyId ?? '').trim(), req.uid);
      const drillId = String(req.params.drillId ?? '').trim();
      const ackType = String(req.body?.ackType ?? '').trim().toLowerCase();
      if (!VALID_ACK_TYPES.has(ackType)) {
        return next(
          httpError(400, 'BAD_REQUEST', "ackType must be 'delivered' or 'participated'"),
        );
      }

      const rawHealth = req.body?.healthSnapshot;
      const healthSnapshot =
        rawHealth && typeof rawHealth === 'object' && !Array.isArray(rawHealth)
          ? rawHealth
          : null;

      const deviceLabel =
        typeof req.body?.deviceLabel === 'string' && req.body.deviceLabel.trim()
          ? req.body.deviceLabel.trim().slice(0, 120)
          : null;

      const result = await repos.families.ackSosDrill({
        familyId: family.id,
        drillId,
        userUid: req.uid,
        ackType,
        healthSnapshot,
        deviceLabel,
      });
      if (!result) return next(httpError(404, 'NOT_FOUND', 'SOS drill not found'));

      const memberUids = (family.members ?? []).map((m) => m.uid);
      realtime?.emitToUsers?.(memberUids, 'family:drill_ack', {
        isDrill: true,
        familyId: family.id,
        drillId,
        userUid: req.uid,
        ackType,
        receipt: result.receipt,
        report: result.report,
      });

      res.json({ ok: true, receipt: result.receipt, report: result.report });
    } catch (err) {
      next(err);
    }
  });

  router.get('/families/:familyId/drills/:drillId/report', async (req, res, next) => {
    try {
      const { family } = await requireMember(String(req.params.familyId ?? '').trim(), req.uid);
      const drillId = String(req.params.drillId ?? '').trim();
      const report = await repos.families.getSosDrillReport(family.id, drillId);
      if (!report) return next(httpError(404, 'NOT_FOUND', 'SOS drill not found'));
      res.json(report);
    } catch (err) {
      next(err);
    }
  });

  return router;
}
