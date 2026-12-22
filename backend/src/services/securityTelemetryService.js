import crypto from 'node:crypto';

export const SECURITY_EVENT_TYPES = new Set([
  'ROOT_DETECTED',
  'FRIDA_DETECTED',
  'DEBUGGER_DETECTED',
  'APK_TAMPERED',
  'FAKE_GPS',
  'REPLAY_BLOCKED',
  'RATE_LIMIT_HIT',
  'BRUTE_FORCE',
  'GUEST_CODE_BRUTE_FORCE',
  'DURESS_SOS',
  'DEAD_MAN_TRIGGERED',
  'EVIDENCE_TAMPER_ATTEMPT',
  'COMMUNITY_RISK_REVIEWED',
  'REMOTE_WIPE_SENT',
  'REMOTE_WIPE_ACK',
  'ACCOUNT_LOCKED',
  'BUZZ_SENT',
]);

export const CLIENT_REPORTABLE_EVENT_TYPES = new Set([
  'FAKE_GPS',
  'ROOT_DETECTED',
  'FRIDA_DETECTED',
  'DEBUGGER_DETECTED',
  'APK_TAMPERED',
  'REPLAY_BLOCKED',
  'BRUTE_FORCE',
  'DURESS_SOS',
]);

export const SEVERITY_LEVELS = new Set(['LOW', 'MEDIUM', 'HIGH', 'CRITICAL']);

const FORBIDDEN_KEYS_LOWER = new Set([
  'plaintext',
  'lat',
  'lng',
  'latitude',
  'longitude',
  'privatekey',
  'private_key',
  'passphrase',
  'password',
  'ciphertext',
  'encryptedpos',
  'encrypted_pos',
  'encryptedevent',
  'encrypted_event',
  'encryptedlocation',
  'encrypted_location',
  'encryptedaudio',
  'encrypted_audio',
]);

/**
 * Kiểm tra đệ quy xem đối tượng có chứa các trường nhạy cảm vi phạm Zero-Knowledge hay không.
 */
export function findForbiddenSensitiveKey(value, visited = new Set()) {
  if (!value || typeof value !== 'object') return null;
  if (visited.has(value)) return null;
  visited.add(value);

  if (Array.isArray(value)) {
    for (const item of value) {
      const hit = findForbiddenSensitiveKey(item, visited);
      if (hit) return hit;
    }
    return null;
  }

  for (const [k, v] of Object.entries(value)) {
    if (FORBIDDEN_KEYS_LOWER.has(String(k).trim().toLowerCase())) {
      return k;
    }
    const nested = findForbiddenSensitiveKey(v, visited);
    if (nested) return nested;
  }
  return null;
}

/**
 * Dịch vụ ghi nhận Telemetry an ninh (Zero-Knowledge) vào `security_events`
 * và đẩy realtime lên phòng Socket.IO `soc:monitor`.
 */
export function createSecurityTelemetryService({ repos = null, realtime = null } = {}) {
  async function recordEvent({
    uid = null,
    deviceId = null,
    eventType,
    severity = 'MEDIUM',
    ipAddress = null,
    metadata = {},
  }) {
    const normalizedType = String(eventType ?? '').trim().toUpperCase();
    const normalizedSeverity = String(severity ?? 'MEDIUM').trim().toUpperCase();
    if (!SECURITY_EVENT_TYPES.has(normalizedType)) {
      throw new Error(`Unsupported security event type: ${normalizedType}`);
    }
    if (!SEVERITY_LEVELS.has(normalizedSeverity)) {
      throw new Error(`Unsupported security severity: ${normalizedSeverity}`);
    }

    const safeMetadata =
      metadata && typeof metadata === 'object' && !Array.isArray(metadata)
        ? metadata
        : {};
    const eventPayload = {
      eventId: `sec_${crypto.randomUUID()}`,
      uid: uid ? String(uid) : null,
      deviceId: deviceId ? String(deviceId) : null,
      eventType: normalizedType,
      severity: normalizedSeverity,
      ipAddress: ipAddress ? String(ipAddress) : null,
      metadata: safeMetadata,
      createdAt: new Date().toISOString(),
    };

    let saved = eventPayload;
    if (typeof repos?.securityEvents?.create === 'function') {
      try {
        saved = await repos.securityEvents.create(eventPayload);
      } catch (err) {
        console.warn('[soc-telemetry] Failed to persist security event:', err?.message ?? err);
      }
    }

    try {
      realtime?.emitToSoc?.('soc:security_event', saved);
    } catch (err) {
      console.warn('[soc-telemetry] Failed to emit soc:security_event:', err?.message ?? err);
    }

    return saved;
  }

  /**
   * Đẩy cảnh báo SOS lên phòng SOC `soc:monitor` dưới dạng Zero-Knowledge:
   * CHỈ gửi metadata trạng thái, tuyệt đối KHÔNG kèm ciphertext hay tọa độ giải mã.
   */
  function emitSosAlert(sosEvent, { evidenceCount, evidenceChainStatus } = {}) {
    if (!sosEvent || !realtime?.emitToSoc) return;
    const resolvedCount =
      Number.isFinite(Number(evidenceCount))
        ? Number(evidenceCount)
        : Number.isFinite(Number(sosEvent.evidenceCount))
          ? Number(sosEvent.evidenceCount)
          : undefined;
    const resolvedChainStatus =
      evidenceChainStatus ??
      sosEvent.evidenceChainStatus ??
      (resolvedCount !== undefined ? (resolvedCount > 0 ? 'signed' : 'unsigned') : undefined);
    const zkAlert = {
      sosId: sosEvent.sosId,
      senderUid: sosEvent.senderUid,
      senderName: sosEvent.senderName,
      status: sosEvent.status ?? 'active',
      triggerSource: sosEvent.triggerSource ?? 'manual',
      hasAudio: Boolean(sosEvent.encryptedAudio || sosEvent.hasAudio),
      createdAt: sosEvent.createdAt ?? new Date().toISOString(),
      ...(resolvedCount !== undefined ? { evidenceCount: resolvedCount } : {}),
      ...(resolvedChainStatus !== undefined ? { evidenceChainStatus: resolvedChainStatus } : {}),
    };
    realtime.emitToSoc('soc:sos_alert', zkAlert);
  }

  return {
    recordEvent,
    emitSosAlert,
  };
}
