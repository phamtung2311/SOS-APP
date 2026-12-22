import crypto from 'node:crypto';
import { Router } from 'express';
import { httpError } from '../middleware/errorHandler.js';
import { createBuzzRateLimit } from '../middleware/rateLimit.js';
import { createFcmService } from '../services/fcmService.js';

/**
 * Buzz (kiểu Bump): gọi chú ý một thành viên cùng vòng tròn.
 * POST /api/buzzes { recipientUid, message? } — rate limit 5/phút/người gửi
 * (chỉ tính buzz thành công). Phát Socket.IO `buzz:received` tới người nhận
 * và FCM nếu có token thiết bị.
 */
export function createBuzzesRouter({
  repos,
  realtime = null,
  fcmService = createFcmService(),
  telemetry = null,
  enableRateLimit = true,
  buzzRateLimitOptions,
} = {}) {
  const router = Router();
  const limiter = createBuzzRateLimit({ ...buzzRateLimitOptions, telemetry });
  const postMiddlewares = enableRateLimit ? [limiter] : [];

  router.post('/', ...postMiddlewares, async (req, res, next) => {
    try {
      const recipientUid = String(req.body?.recipientUid ?? '').trim();
      if (!recipientUid || recipientUid === req.uid) {
        return next(httpError(400, 'BAD_REQUEST', 'Valid recipientUid is required'));
      }
      const messageRaw = typeof req.body?.message === 'string' ? req.body.message.trim() : '';
      if (messageRaw.length > 280) {
        return next(httpError(400, 'BAD_REQUEST', 'message must be at most 280 characters'));
      }
      // Cùng vòng hai chiều: người nhận phải coi người gửi là thành viên vòng của họ
      // hoặc ngược lại (quan hệ vòng tròn trong app là hai chiều khi ghép nối).
      const inRecipientCircle = await repos.users.isCircleMember(recipientUid, req.uid);
      const inSenderCircle = await repos.users.isCircleMember(req.uid, recipientUid);
      if (!inRecipientCircle && !inSenderCircle) {
        return next(httpError(403, 'FORBIDDEN', 'Recipient is not in your family circle'));
      }
      const profile = await repos.users.getByUid(req.uid).catch(() => null);
      const buzz = await repos.buzzes.create({
        buzzId: `buzz_${crypto.randomUUID()}`,
        senderUid: req.uid,
        senderName: String(req.body?.senderName ?? profile?.displayName ?? req.user?.name ?? 'Thành viên'),
        recipientUid,
        message: messageRaw || null,
      });
      await telemetry?.recordEvent?.({
        uid: req.uid,
        eventType: 'BUZZ_SENT',
        severity: 'LOW',
        ipAddress: req.ip ?? null,
        metadata: { buzzId: buzz.buzzId, recipientUid },
      });
      realtime?.emitToUsers([recipientUid], 'buzz:received', buzz);
      let fcm = { attempted: false, sent: 0 };
      try {
        const tokenRows = await repos.users?.getFcmTokensByUids?.([recipientUid]);
        const tokens = (Array.isArray(tokenRows) ? tokenRows : [])
          .map((row) => (typeof row === 'string' ? row : row.fcmToken ?? row.fcm_token))
          .filter((t) => typeof t === 'string' && t.trim().length > 0);
        if (tokens.length > 0) {
          fcm.attempted = true;
          const result = await fcmService?.sendBuzzNotification?.({
            tokens,
            title: `${buzz.senderName} vừa buzz bạn`,
            body: buzz.message || 'Mở app để xem vị trí của họ',
            data: { type: 'buzz', buzzId: buzz.buzzId, senderUid: req.uid },
          });
          fcm.sent = result?.successCount ?? result?.sent ?? 0;
        }
      } catch {
        // FCM không bắt buộc: buzz realtime + lưu DB vẫn thành công.
      }
      res.status(201).json({ buzz, fcm });
    } catch (err) {
      next(err);
    }
  });

  router.get('/', async (req, res, next) => {
    try {
      const buzzes = await repos.buzzes.listForRecipient(req.uid, 20);
      res.json({ buzzes });
    } catch (err) {
      next(err);
    }
  });

  return router;
}
