import crypto from 'node:crypto';
import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';
import { createFamilyAlert } from '../services/familyAlerts.js';

const FORBIDDEN_DISASTER_KEYS = new Set([
  'lat',
  'lng',
  'latitude',
  'longitude',
  'meetingpoint',
  'meeting_point',
]);

const VALID_CHECKIN_STATUSES = new Set(['safe', 'need_help']);

function findForbiddenDisasterKey(value, visited = new Set()) {
  if (!value || typeof value !== 'object') return null;
  if (visited.has(value)) return null;
  visited.add(value);

  if (Array.isArray(value)) {
    for (const item of value) {
      const hit = findForbiddenDisasterKey(item, visited);
      if (hit) return hit;
    }
    return null;
  }

  for (const [k, v] of Object.entries(value)) {
    if (FORBIDDEN_DISASTER_KEYS.has(String(k).trim().toLowerCase())) {
      return k;
    }
    const nested = findForbiddenDisasterKey(v, visited);
    if (nested) return nested;
  }
  return null;
}

function checkEncryptedField(fieldName, value) {
  if (value === undefined || value === null) return null;
  if (typeof value !== 'string') {
    return `${fieldName} (must be encrypted string)`;
  }
  const trimmed = value.trim();
  if (/^-?\d{1,2}\.\d+\s*,\s*-?\d{1,3}\.\d+$/.test(trimmed)) {
    return `${fieldName} (plaintext coordinates)`;
  }
  if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
    try {
      const parsed = JSON.parse(trimmed);
      const hit = findForbiddenDisasterKey(parsed);
      if (hit) return hit;
    } catch {
      // Non-JSON ciphertext string
    }
  }
  return null;
}

export function createDisasterModeRouter({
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
      throw httpError(403, 'FORBIDDEN', 'Only a parent can manage disaster mode');
    }
    return { family, me };
  }

  router.get('/families/:familyId/disaster', async (req, res, next) => {
    try {
      const { family } = await requireMember(String(req.params.familyId ?? '').trim(), req.uid);
      const overview = await repos.families.getDisasterOverview(family.id);
      res.json({ familyId: family.id, ...overview });
    } catch (err) {
      next(err);
    }
  });

  router.post('/families/:familyId/disaster/activate', async (req, res, next) => {
    try {
      const { family, me } = await requireParent(String(req.params.familyId ?? '').trim(), req.uid);
      const body = req.body ?? {};

      const forbiddenKey =
        findForbiddenDisasterKey(body) ??
        checkEncryptedField('encryptedMeetingPoint', body.encryptedMeetingPoint);
      if (forbiddenKey) {
        return next(
          httpError(
            400,
            'ZERO_KNOWLEDGE_VIOLATION',
            `Plaintext field "${forbiddenKey}" is forbidden by Zero-Knowledge policy.`,
          ),
        );
      }

      const title =
        typeof body.title === 'string' && body.title.trim()
          ? body.title.trim().slice(0, 200)
          : 'Chế độ Khẩn cấp Thiên tai';

      const disasterType =
        typeof body.disasterType === 'string' && body.disasterType.trim()
          ? body.disasterType.trim().slice(0, 64)
          : 'general';

      const meetingPointName =
        typeof body.meetingPointName === 'string' && body.meetingPointName.trim()
          ? body.meetingPointName.trim().slice(0, 255)
          : null;

      const encryptedMeetingPoint =
        typeof body.encryptedMeetingPoint === 'string' && body.encryptedMeetingPoint.trim()
          ? body.encryptedMeetingPoint.trim()
          : null;

      const recipientKeys =
        body.recipientKeys &&
        typeof body.recipientKeys === 'object' &&
        !Array.isArray(body.recipientKeys)
          ? body.recipientKeys
          : {};

      const session = await repos.families.activateDisasterSession({
        sessionId: `dis_${crypto.randomUUID()}`,
        familyId: family.id,
        activatedByUid: req.uid,
        title,
        disasterType,
        meetingPointName,
        encryptedMeetingPoint,
        recipientKeys,
      });

      const memberUids = (family.members ?? []).map((m) => m.uid);
      const otherMemberUids = memberUids.filter((u) => u !== req.uid);
      const actorName = me.displayName || req.user?.name || 'Phụ huynh';

      const alert = await createFamilyAlert({
        repos,
        realtime,
        fcmService,
        familyId: family.id,
        childUid: req.uid,
        type: 'disaster_activated',
        title: `Kích hoạt Chế độ Thiên tai: ${title}`,
        body: meetingPointName
          ? `${actorName} đã bật chế độ khẩn cấp. Điểm tập kết: ${meetingPointName}. Hãy báo trạng thái ngay!`
          : `${actorName} đã bật chế độ khẩn cấp thiên tai. Hãy báo trạng thái Tôi ổn / Cần giúp ngay!`,
        metadata: {
          sessionId: session.sessionId,
          disasterType,
          meetingPointName,
        },
        recipientUids: otherMemberUids,
      });

      realtime?.emitToUsers?.(memberUids, 'family:disaster', {
        familyId: family.id,
        action: 'activated',
        session,
        alert,
      });

      res.status(201).json({ ok: true, session });
    } catch (err) {
      next(err);
    }
  });

  router.post('/families/:familyId/disaster/resolve', async (req, res, next) => {
    try {
      const { family, me } = await requireParent(String(req.params.familyId ?? '').trim(), req.uid);
      const session = await repos.families.resolveDisasterSession(family.id);
      if (!session) {
        return next(httpError(404, 'NOT_FOUND', 'No active disaster session found'));
      }

      const memberUids = (family.members ?? []).map((m) => m.uid);
      const otherMemberUids = memberUids.filter((u) => u !== req.uid);
      const actorName = me.displayName || req.user?.name || 'Phụ huynh';

      const alert = await createFamilyAlert({
        repos,
        realtime,
        fcmService,
        familyId: family.id,
        childUid: req.uid,
        type: 'disaster_resolved',
        title: 'Đã kết thúc Chế độ Thiên tai',
        body: `${actorName} đã đánh dấu phiên khẩn cấp "${session.title}" kết thúc an toàn.`,
        metadata: { sessionId: session.sessionId },
        recipientUids: otherMemberUids,
      });

      realtime?.emitToUsers?.(memberUids, 'family:disaster', {
        familyId: family.id,
        action: 'resolved',
        session,
        alert,
      });

      res.json({ ok: true, session });
    } catch (err) {
      next(err);
    }
  });

  router.post('/families/:familyId/disaster/checkin', async (req, res, next) => {
    try {
      const { family, me } = await requireMember(String(req.params.familyId ?? '').trim(), req.uid);
      const body = req.body ?? {};

      const forbiddenKey =
        findForbiddenDisasterKey(body) ??
        checkEncryptedField('encryptedLocation', body.encryptedLocation);
      if (forbiddenKey) {
        return next(
          httpError(
            400,
            'ZERO_KNOWLEDGE_VIOLATION',
            `Plaintext field "${forbiddenKey}" is forbidden by Zero-Knowledge policy.`,
          ),
        );
      }

      const status = String(body.status ?? '').trim().toLowerCase();
      if (!VALID_CHECKIN_STATUSES.has(status)) {
        return next(httpError(400, 'BAD_REQUEST', "status must be 'safe' or 'need_help'"));
      }

      const overview = await repos.families.getDisasterOverview(family.id);
      const activeSession = overview?.activeSession;
      if (!activeSession) {
        return next(
          httpError(409, 'NO_ACTIVE_DISASTER_SESSION', 'No active disaster session for this family'),
        );
      }

      const encryptedLocation =
        typeof body.encryptedLocation === 'string' && body.encryptedLocation.trim()
          ? body.encryptedLocation.trim()
          : null;

      const recipientKeys =
        body.recipientKeys &&
        typeof body.recipientKeys === 'object' &&
        !Array.isArray(body.recipientKeys)
          ? body.recipientKeys
          : {};

      const note =
        typeof body.note === 'string' && body.note.trim()
          ? body.note.trim().slice(0, 500)
          : null;

      const checkin = await repos.families.upsertDisasterCheckin({
        sessionId: activeSession.sessionId,
        familyId: family.id,
        userUid: req.uid,
        status,
        encryptedLocation,
        recipientKeys,
        note,
      });

      const memberUids = (family.members ?? []).map((m) => m.uid);
      const otherMemberUids = memberUids.filter((u) => u !== req.uid);
      const memberName = checkin.displayName || me.displayName || req.user?.name || 'Thành viên';
      const alertType = status === 'need_help' ? 'disaster_need_help' : 'disaster_safe';

      const alert = await createFamilyAlert({
        repos,
        realtime,
        fcmService,
        familyId: family.id,
        childUid: req.uid,
        type: alertType,
        title:
          status === 'need_help'
            ? `KHẨN CẤP: ${memberName} CẦN GIÚP ĐỠ!`
            : `${memberName} đã báo TÔI ỔN`,
        body:
          note ||
          (status === 'need_help'
            ? `${memberName} vừa gửi tín hiệu CẦN GIÚP trong Chế độ Thiên tai.`
            : `${memberName} đã xác nhận an toàn trong Chế độ Thiên tai.`),
        metadata: {
          sessionId: activeSession.sessionId,
          status,
          hasEncryptedLocation: Boolean(encryptedLocation),
        },
        recipientUids: otherMemberUids,
      });

      realtime?.emitToUsers?.(memberUids, 'family:disaster', {
        familyId: family.id,
        action: 'checkin',
        sessionId: activeSession.sessionId,
        checkin,
        alert,
      });

      res.json({ ok: true, checkin, sessionId: activeSession.sessionId });
    } catch (err) {
      next(err);
    }
  });

  return router;
}
