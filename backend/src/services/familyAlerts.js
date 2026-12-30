import crypto from 'node:crypto';

/**
 * Tạo cảnh báo gia đình + phát realtime 'family:alert' tới mọi thành viên
 * và FCM tới recipientUids (mặc định phụ huynh). FCM là best-effort: chưa cấu
 * hình Firebase Admin / chưa có token thì bỏ qua, cảnh báo vẫn lưu + realtime.
 */
export async function createFamilyAlert({
  repos,
  realtime = null,
  fcmService = null,
  familyId,
  childUid = null,
  type,
  notifyScope = null,
  title,
  body = '',
  metadata = {},
  dedupeKey = null,
  recipientUids = null,
  createdAt = null,
  skipFcm = false,
  excludePushUids = null,
}) {
  const alert = await repos.families.createAlert({
    id: `falert_${crypto.randomUUID()}`,
    familyId,
    childUid,
    type,
    ...(notifyScope ? { notifyScope } : {}),
    title,
    body,
    metadata,
    dedupeKey,
    createdAt,
  });

  const members = await repos.families.listMembers(familyId).catch(() => []);
  const targets =
    recipientUids ??
    members.filter((m) => m.role === 'parent').map((m) => m.uid);

  if (targets.length > 0) {
    realtime?.emitToUsers(targets, 'family:alert', alert);
  }
  try {
    const pushTargets = targets.filter(uid => !excludePushUids?.has(uid));
    const tokenRows = !skipFcm && pushTargets.length
      ? await repos.users?.getFcmTokensByUids?.(pushTargets)
      : [];
    const tokens = (Array.isArray(tokenRows) ? tokenRows : [])
      .map((row) => (typeof row === 'string' ? row : row.fcmToken ?? row.fcm_token))
      .filter((t) => typeof t === 'string' && t.trim().length > 0);
    if (tokens.length > 0) {
      const send =
        fcmService?.sendFamilyAlertNotification;
      await send?.call(fcmService, {
        tokens,
        title,
        body,
        data: { type: 'family_alert', alertType: type, alertId: alert.id, familyId, childUid: childUid ?? '' },
      });
    }
  } catch {
    // Push không bắt buộc: cảnh báo đã lưu DB + realtime.
  }
  return alert;
}
