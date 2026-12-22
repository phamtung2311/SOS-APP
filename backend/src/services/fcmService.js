import { getApps } from 'firebase-admin/app';
import { getMessaging } from 'firebase-admin/messaging';
import { ensureFirebaseAdmin } from '../middleware/auth.js';

const FCM_MULTICAST_BATCH_SIZE = 500;

export function createFcmService({ messagingFactory } = {}) {
  let warnedNotConfigured = false;

  async function sendSosNotification({ tokens, event, senderUid } = {}) {
    const uniqueTokens = [
      ...new Set(
        (Array.isArray(tokens) ? tokens : [])
          .filter((t) => typeof t === 'string')
          .map((t) => t.trim())
          .filter(Boolean),
      ),
    ];

    if (uniqueTokens.length === 0) {
      return { sent: 0, skipped: true };
    }

    if (!messagingFactory) {
      const adminReady = ensureFirebaseAdmin() && getApps().length > 0;
      if (!adminReady) {
        if (!warnedNotConfigured) {
          warnedNotConfigured = true;
          console.warn(
            '[fcm] Firebase Admin SDK is not configured; skipping SOS FCM push notification.',
          );
        }
        return {
          sent: 0,
          skipped: true,
          reason: 'firebase_admin_not_configured',
        };
      }
    }

    const safeEvent = event ?? {};
    const senderName = String(safeEvent.senderName || '');
    const bodySender = senderName || 'Thành viên';

    try {
      const messaging = messagingFactory ? messagingFactory() : getMessaging();
      if (!messaging || typeof messaging.sendEachForMulticast !== 'function') {
        return {
          sent: 0,
          skipped: true,
          reason: 'fcm_messaging_unavailable',
        };
      }

      let totalSent = 0;
      let totalFailed = 0;

      for (let i = 0; i < uniqueTokens.length; i += FCM_MULTICAST_BATCH_SIZE) {
        const batchTokens = uniqueTokens.slice(i, i + FCM_MULTICAST_BATCH_SIZE);
        // Zero-Knowledge invariant: never include plaintext lat/lng in FCM payload.
        const payload = {
          tokens: batchTokens,
          notification: {
            title: '🚨 CẢNH BÁO KHẨN CẤP SOS',
            body: `${bodySender} vừa phát tín hiệu SOS!`,
          },
          data: {
            type: 'sos',
            sosId: String(safeEvent.sosId ?? ''),
            senderUid: String(senderUid ?? safeEvent.senderUid ?? ''),
            senderName,
            status: String(safeEvent.status || 'active'),
          },
          android: { priority: 'high' },
        };

        const response = await messaging.sendEachForMulticast(payload);
        totalSent += Number(response?.successCount ?? batchTokens.length);
        totalFailed += Number(response?.failureCount ?? 0);
      }

      return {
        sent: totalSent,
        failed: totalFailed,
        skipped: false,
      };
    } catch (err) {
      console.warn(
        '[fcm] Failed to send SOS multicast notification:',
        err?.message ?? err,
      );
      return {
        sent: 0,
        failed: uniqueTokens.length,
        skipped: false,
        error: err?.message ?? 'fcm_send_failed',
      };
    }
  }

  async function sendGeofenceExitNotification({ tokens, event, senderUid } = {}) {
    const uniqueTokens = [
      ...new Set(
        (Array.isArray(tokens) ? tokens : [])
          .filter((t) => typeof t === 'string')
          .map((t) => t.trim())
          .filter(Boolean),
      ),
    ];

    if (uniqueTokens.length === 0) {
      return { sent: 0, skipped: true };
    }

    if (!messagingFactory) {
      const adminReady = ensureFirebaseAdmin() && getApps().length > 0;
      if (!adminReady) {
        if (!warnedNotConfigured) {
          warnedNotConfigured = true;
          console.warn(
            '[fcm] Firebase Admin SDK is not configured; skipping Geofence FCM push notification.',
          );
        }
        return {
          sent: 0,
          skipped: true,
          reason: 'firebase_admin_not_configured',
        };
      }
    }

    const safeEvent = event ?? {};
    const senderName = String(safeEvent.senderName || 'Người thân');
    const fenceName = String(safeEvent.fenceName || 'vùng an toàn');

    try {
      const messaging = messagingFactory ? messagingFactory() : getMessaging();
      if (!messaging || typeof messaging.sendEachForMulticast !== 'function') {
        return {
          sent: 0,
          skipped: true,
          reason: 'fcm_messaging_unavailable',
        };
      }

      let totalSent = 0;
      let totalFailed = 0;

      for (let i = 0; i < uniqueTokens.length; i += FCM_MULTICAST_BATCH_SIZE) {
        const batchTokens = uniqueTokens.slice(i, i + FCM_MULTICAST_BATCH_SIZE);
        // Zero-Knowledge invariant: never include plaintext lat/lng in FCM payload.
        const payload = {
          tokens: batchTokens,
          notification: {
            title: '⚠️ Cảnh báo rời vùng an toàn',
            body: `${senderName} đã rời vùng an toàn "${fenceName}" quá thời gian quy định.`,
          },
          data: {
            type: 'geofence_exit',
            eventId: String(safeEvent.eventId ?? ''),
            zoneId: String(safeEvent.zoneId ?? ''),
            fenceName,
            senderUid: String(senderUid ?? safeEvent.senderUid ?? ''),
            senderName,
            action: String(safeEvent.action ?? 'exit_distance'),
          },
          android: { priority: 'high' },
        };

        const response = await messaging.sendEachForMulticast(payload);
        totalSent += Number(response?.successCount ?? batchTokens.length);
        totalFailed += Number(response?.failureCount ?? 0);
      }

      return {
        sent: totalSent,
        failed: totalFailed,
        skipped: false,
      };
    } catch (err) {
      console.warn(
        '[fcm] Failed to send geofence exit multicast notification:',
        err?.message ?? err,
      );
      return {
        sent: 0,
        failed: uniqueTokens.length,
        skipped: false,
        error: err?.message ?? 'fcm_send_failed',
      };
    }
  }

  async function sendFamilyAlertNotification({ tokens, title, body, data = {} } = {}) {
    const uniqueTokens = [...new Set((Array.isArray(tokens) ? tokens : [])
      .filter((t) => typeof t === 'string').map((t) => t.trim()).filter(Boolean))];
    if (uniqueTokens.length === 0) return { sent: 0, skipped: true, reason: 'no_tokens' };
    if (!messagingFactory) {
      const adminReady = ensureFirebaseAdmin() && getApps().length > 0;
      if (!adminReady) return { sent: 0, skipped: true, reason: 'firebase_admin_not_configured' };
    }
    try {
      const messaging = messagingFactory ? messagingFactory() : getMessaging();
      if (!messaging || typeof messaging.sendEachForMulticast !== 'function') {
        return { sent: 0, skipped: true, reason: 'fcm_messaging_unavailable' };
      }
      const payload = {
        tokens: uniqueTokens,
        notification: { title: String(title ?? 'Cảnh báo gia đình'), body: String(body ?? '') },
        data: Object.fromEntries(Object.entries(data).map(([k, v]) => [k, String(v ?? '')])),
        android: { priority: 'high' },
      };
      const response = await messaging.sendEachForMulticast(payload);
      return { sent: Number(response?.successCount ?? 0), failed: Number(response?.failureCount ?? 0), skipped: false };
    } catch (err) {
      return { sent: 0, failed: uniqueTokens.length, skipped: false, error: err?.message ?? 'fcm_send_failed' };
    }
  }

  return {
    sendSosNotification,
    sendGeofenceExitNotification,
    sendFamilyAlertNotification,
  };
}
