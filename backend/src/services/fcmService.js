import { getMessaging } from 'firebase-admin/messaging';
import { ensureFirebaseAdmin } from '../middleware/auth.js';

const DEAD = new Set(['messaging/registration-token-not-registered', 'messaging/invalid-registration-token']);

export function createFcmService({
  messagingFactory, users, dryRun = !messagingFactory && process.env.FCM_DRY_RUN === 'true',
} = {}) {
  async function send(tokens, notification, data, channelId, tag, ttl = 3600000) {
    if (dryRun) return { sent: 0, skipped: true, reason: 'fcm_dry_run' };
    const unique = [...new Set((Array.isArray(tokens) ? tokens : [])
      .filter(t => typeof t === 'string').map(t => t.trim()).filter(Boolean))];
    if (!unique.length) return { sent: 0, skipped: true };
    let messaging;
    try {
      if (!messagingFactory && !ensureFirebaseAdmin()) {
        return { sent: 0, skipped: true, reason: 'firebase_admin_not_configured' };
      }
      messaging = messagingFactory ? messagingFactory() : getMessaging();
    } catch {
      return { sent: 0, skipped: true, reason: 'firebase_admin_not_configured' };
    }
    if (!messaging?.sendEachForMulticast) {
      return { sent: 0, skipped: true, reason: 'fcm_messaging_unavailable' };
    }
    let sent = 0;
    for (let i = 0; i < unique.length; i += 500) {
      const batch = unique.slice(i, i + 500);
      try {
        const result = await messaging.sendEachForMulticast({
          tokens: batch, notification,
          data: Object.fromEntries(Object.entries(data).map(([k, v]) => [k, String(v ?? '')])),
          android: { priority: 'high', ttl, notification: {
            channelId, visibility: 'private', ...(tag ? { tag } : {}),
          } },
        });
        sent += result.successCount ?? 0;
        const dead = batch.filter((_, j) => DEAD.has(result.responses?.[j]?.error?.code));
        if (dead.length) await users?.removeInvalidFcmTokens?.(dead);
      } catch {
        // No raw provider errors: they can contain registration tokens.
        console.warn('[fcm] Multicast or token cleanup failed');
      }
    }
    return { sent, failed: unique.length - sent, skipped: false };
  }

  return {
    sendSosNotification({ tokens, event = {}, senderUid }) {
      return send(tokens, { title: '🚨 CẢNH BÁO KHẨN CẤP SOS', body: 'Một thành viên vừa phát tín hiệu SOS!' },
        { type: 'sos', sosId: event.sosId, senderUid: senderUid ?? event.senderUid, status: event.status || 'active' },
        'sos_emergency_alerts', 'sos:' + event.sosId, 300000);
    },
    sendGeofenceExitNotification({ tokens, event = {}, senderUid }) {
      return send(tokens, { title: 'Cảnh báo vùng an toàn', body: 'Một thành viên vừa rời vùng an toàn.' },
        { type: 'geofence_exit', eventId: event.eventId, zoneId: event.zoneId, senderUid: senderUid ?? event.senderUid,
          action: event.action ?? 'exit_distance' }, 'geofence_alerts', 'geo:' + event.eventId);
    },
    sendFamilyAlertNotification({ tokens, data = {} }) {
      const geo = ['safe_zone_enter', 'safe_zone_exit'].includes(data.alertType);
      const title = data.type === 'sos_drill' ? 'Diễn tập SOS' :
        data.type === 'sos_ack' ? 'Có người đang tới hỗ trợ' :
        geo ? (data.alertType === 'safe_zone_enter' ? 'Đã vào vùng an toàn' : 'Đã rời vùng an toàn') :
        'Thông báo gia đình';
      return send(tokens, { title, body: 'Mở ứng dụng để xem chi tiết.' }, data,
        geo ? 'geofence_alerts' : 'family_alerts',
        data.alertId ? 'family:' + data.alertId : undefined);
    },
    sendChatNotification({ tokens, chatId, messageId, senderUid, familyId }) {
      return send(tokens, { title: 'Tin nhắn mới', body: 'Mở ứng dụng để đọc tin nhắn được mã hóa.' },
        { type: 'chat', chatId, messageId, senderUid, familyId }, 'chat_notifications', 'chat:' + messageId);
    },
    sendCallNotification({ tokens, callId }) {
      return send(tokens, { title: 'Cuộc gọi đến', body: 'Chạm để kiểm tra cuộc gọi trong ứng dụng.' },
        { type: 'call', callId }, 'incoming_calls', 'call:' + callId, 45000);
    },
  };
}

// Dispatch only after the authorized write, independently of the HTTP response.
export async function notifyRecipients(users, uids, senderUid, send, event) {
  if (!send) return;
  try {
    const recipients = [...new Set(uids)].filter(uid => uid && uid !== senderUid);
    if (!recipients.length) return;
    const rows = await users.getFcmTokensByUids(recipients);
    const tokens = rows.filter(r => recipients.includes(r.uid)).map(r => r.fcmToken);
    if (tokens.length) await send({ ...event, tokens, senderUid });
  } catch {
    console.warn('[fcm] Could not dispatch event');
  }
}
