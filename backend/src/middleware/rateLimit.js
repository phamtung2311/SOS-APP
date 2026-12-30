import crypto from 'node:crypto';
import rateLimit from 'express-rate-limit';
import { normalizeIpAddress } from '../config/proxyTrust.js';

// Route template (không chứa codeHash/query) cho telemetry.
function routeTemplate(req) {
  const path = req.route?.path;
  return typeof path === 'string' ? `${req.baseUrl ?? ''}${path}` : (req.baseUrl ?? '');
}

function clientIpKey(req) {
  return normalizeIpAddress(req.ip) || 'anonymous';
}

function sendRateLimited(res, { error, message, retryAfter }) {
  const seconds = Math.max(1, Math.ceil(Number(retryAfter) || 1));
  res.setHeader('Retry-After', String(seconds));
  return res.status(429).json({
    error,
    message,
    retryAfterSeconds: seconds,
  });
}

/**
 * Hành động an toàn/khẩn cấp không được bị quota global (theo IP) chặn vì
 * hoạt động khác như chat: phát SOS vẫn có limiter SOS riêng 5 lần/5 phút/UID,
 * còn hủy/xác nhận an toàn, ack, nhận/kết thúc cuộc gọi và check-in an toàn
 * phải luôn đi qua được. Chỉ miễn quota global, không miễn auth/RBAC.
 */
export function isSafetyExemptFromGlobalLimit(req) {
  const method = String(req.method ?? '').toUpperCase();
  const path = String(req.path ?? req.url ?? '').split('?')[0];
  const body = req.body ?? {};
  if (method === 'POST' && /^\/api\/sos-events\/?$/.test(path)) return true;
  if (method === 'POST' && /^\/api\/sos-events\/[^/]+\/ack\/?$/.test(path)) return true;
  if (method === 'PATCH' && /^\/api\/sos-events\/[^/]+\/?$/.test(path)) {
    return ['resolved', 'cancelled'].includes(String(body.status ?? '').toLowerCase());
  }
  if (method === 'PATCH' && /^\/api\/calls\/[^/]+\/?$/.test(path)) {
    const status = String(body.status ?? '').toLowerCase();
    const hasSignaling = 'sdpOffer' in body || 'sdpAnswer' in body ||
      'appendCallerCandidate' in body || 'appendReceiverCandidate' in body;
    return ['connected', 'ended', 'rejected', 'busy'].includes(status) && !hasSignaling;
  }
  if (method === 'POST' &&
      /^\/api\/dead-man-switches\/[^/]+\/(checkin|cancel|duress-fake-cancel)\/?$/.test(path)) {
    return true;
  }
  if (method === 'POST' && /^\/api\/families\/[^/]+\/elder-checkin\/?$/.test(path)) return true;
  if (method === 'POST' && /^\/api\/families\/[^/]+\/drills\/[^/]+\/ack\/?$/.test(path)) {
    return true;
  }
  if (method === 'POST' &&
      /^\/api\/families\/[^/]+\/disaster\/(resolve|checkin)\/?$/.test(path)) {
    return true;
  }
  return false;
}

export function createApiRateLimit({
  windowMs = 60 * 1000,
  max = 300,
  telemetry = null,
} = {}) {
  return rateLimit({
    windowMs,
    max,
    standardHeaders: true,
    legacyHeaders: false,
    keyGenerator: (req) => clientIpKey(req),
    validate: false,
    skip: (req) => isSafetyExemptFromGlobalLimit(req),
    handler: async (req, res) => {
      const seconds = retryAfterSeconds(req) ?? Math.ceil(windowMs / 1000);
      try {
        await telemetry?.recordEvent?.({
          uid: req.uid ?? null,
          eventType: 'RATE_LIMIT_HIT',
          severity: 'MEDIUM',
          ipAddress: clientIpKey(req),
          metadata: { limiter: 'api_global', method: req.method },
        });
      } catch {
        // Telemetry không được chặn phản hồi 429.
      }
      return sendRateLimited(res, {
        error: 'RATE_LIMITED',
        message: 'Too many requests, please retry later.',
        retryAfter: seconds,
      });
    },
  });
}

export const apiRateLimit = createApiRateLimit();

export function createSensitiveRateLimit({
  windowMs = 15 * 60 * 1000,
  max = 30,
  telemetry = null,
} = {}) {
  return rateLimit({
    windowMs,
    max,
    standardHeaders: true,
    legacyHeaders: false,
    keyGenerator: (req) => req.uid || req.ip || 'anonymous',
    validate: false,
    handler: async (req, res) => {
      await telemetry?.recordEvent?.({
        uid: req.uid ?? null,
        eventType: 'RATE_LIMIT_HIT',
        severity: 'MEDIUM',
        ipAddress: req.ip ?? null,
        metadata: {
          limiter: 'sensitive',
          method: req.method,
          path: routeTemplate(req),
        },
      });
      return sendRateLimited(res, {
        error: 'RATE_LIMITED',
        message: 'Too many sensitive security attempts, please wait.',
        retryAfter: retryAfterSeconds(req) ?? Math.ceil(windowMs / 1000),
      });
    },
  });
}

export const sensitiveRateLimit = createSensitiveRateLimit();

function retryAfterSeconds(req) {
  const reset = req.rateLimit?.resetTime;
  if (!reset) return null;
  return Math.max(1, Math.ceil((new Date(reset).getTime() - Date.now()) / 1000));
}

/**
 * Giới hạn chống brute-force mã 6 số cho các endpoint đã xác thực
 * (GET /api/journeys/by-code/:codeHash, POST /api/families/join).
 * - Hai giới hạn độc lập: theo UID (mặc định 10) và theo IP tin cậy (mặc định 30,
 *   cao hơn để tránh khóa nhầm NAT dùng chung). req.ip đã qua chính sách proxyTrust.
 * - Chỉ tính lần thất bại (skipSuccessfulRequests): dùng đúng mã không ăn quota,
 *   không khóa vĩnh viễn người dùng hợp lệ; hết cửa sổ bộ đếm tự phục hồi
 *   (express-rate-limit tự thu hồi bản ghi hết hạn).
 * - Mặc định 10 lần thất bại / 15 phút, khớp limiter public guest lookup.
 */
export function createCodeAttemptRateLimit({
  windowMs = 15 * 60 * 1000,
  max = 10,
  ipMax = 30,
  telemetry = null,
  limiterName = 'code_attempt',
} = {}) {
  const makeLimiter = ({ limit, keyGenerator, scope }) => rateLimit({
    windowMs,
    max: limit,
    skipSuccessfulRequests: true,
    standardHeaders: true,
    legacyHeaders: false,
    keyGenerator,
    validate: false,
    handler: async (req, res) => {
      await telemetry?.recordEvent?.({
        uid: req.uid ?? null,
        eventType: 'RATE_LIMIT_HIT',
        severity: 'HIGH',
        ipAddress: clientIpKey(req),
        metadata: {
          limiter: limiterName,
          scope,
          method: req.method,
          path: routeTemplate(req),
        },
      });
      return sendRateLimited(res, {
        error: 'CODE_ATTEMPT_RATE_LIMITED',
        message: 'Quá nhiều lượt thử mã không thành công. Vui lòng thử lại sau.',
        retryAfter: retryAfterSeconds(req) ?? Math.ceil(windowMs / 1000),
      });
    },
  });
  // Hai giới hạn độc lập: UID chặn một tài khoản vét mã từ nhiều IP;
  // IP (trần cao hơn) chặn một nguồn vét qua nhiều tài khoản mà không khóa
  // nhầm nhiều người dùng hợp lệ sau cùng NAT.
  return [
    makeLimiter({
      limit: max,
      scope: 'uid',
      keyGenerator: (req) => `uid:${req.uid || 'anonymous'}`,
    }),
    makeLimiter({
      limit: ipMax,
      scope: 'ip',
      keyGenerator: (req) => `ip:${clientIpKey(req)}`,
    }),
  ];
}
export function createSosRateLimit({
  windowMs = 5 * 60 * 1000,
  max = 5,
  telemetry = null,
} = {}) {
  return rateLimit({
    windowMs,
    max,
    // Chỉ tính lượt phát SOS THÀNH CÔNG (HTTP < 400) vào quota: các lần bị
    // từ chối (validation 400, replay 409, payload 413...) không được khóa
    // SOS thật trong tình huống khẩn cấp. Chống spam vẫn giữ: phát thành
    // công quá `max` lần trong cửa sổ vẫn bị 429.
    skipFailedRequests: true,
    standardHeaders: true,
    legacyHeaders: false,
    keyGenerator: (req) => req.uid || req.ip || 'anonymous',
    validate: false,
    handler: async (req, res) => {
      await telemetry?.recordEvent?.({
        uid: req.uid ?? null,
        eventType: 'RATE_LIMIT_HIT',
        severity: 'MEDIUM',
        ipAddress: req.ip ?? null,
        metadata: {
          limiter: 'sos',
          method: req.method,
          path: routeTemplate(req),
        },
      });
      return sendRateLimited(res, {
        error: 'SOS_RATE_LIMITED',
        message: 'Too many SOS alerts sent in a short period. Please wait before retrying.',
        retryAfter: retryAfterSeconds(req) ?? Math.ceil(windowMs / 1000),
      });
    },
  });
}

export const sosRateLimit = createSosRateLimit();

/**
 * Giới hạn tần suất chặt cho API tra cứu hành trình công khai (`POST /api/public/journeys/lookup`)
 * nhằm chống vét cạn mã chia sẻ 6 chữ số (Anti-Brute-Force).
 * Mặc định: tối đa 10 lần / 15 phút / IP.
 */
export function createGuestLookupRateLimit({
  windowMs = 15 * 60 * 1000,
  max = 10,
  telemetry = null,
} = {}) {
  return rateLimit({
    windowMs,
    max,
    standardHeaders: true,
    legacyHeaders: false,
    keyGenerator: (req) => clientIpKey(req),
    validate: false,
    handler: async (req, res) => {
      await telemetry?.recordEvent?.({
        uid: null,
        eventType: 'RATE_LIMIT_HIT',
        severity: 'HIGH',
        ipAddress: req.ip ?? null,
        metadata: {
          limiter: 'guest_journey_lookup',
          method: req.method,
          path: routeTemplate(req),
        },
      });
      return sendRateLimited(res, {
        error: 'GUEST_LOOKUP_RATE_LIMITED',
        message: 'Quá nhiều lượt tra cứu mã hành trình. Vui lòng thử lại sau 15 phút.',
        retryAfter: retryAfterSeconds(req) ?? Math.ceil(windowMs / 1000),
      });
    },
  });
}

/**
 * Middleware chống lạm dụng API SOS:
 * 1. Giới hạn kích thước payload mã hóa (tránh memory exhaustion / payload bomb).
 * 2. Chống phát lại (replay) theo `nonce` trong cửa sổ TTL ở tầng server.
 */
export function createSosAbuseGuard({
  nonceTtlMs = 10 * 60 * 1000,
  maxEventChars = 64 * 1024,
  maxLocationChars = 16 * 1024,
  maxAudioChars = 4 * 1024 * 1024,
  telemetry = null,
} = {}) {
  const seenNonces = new Map();

  function pruneExpired(now) {
    for (const [key, expiresAt] of seenNonces.entries()) {
      if (expiresAt <= now) {
        seenNonces.delete(key);
      }
    }
  }

  return async function sosAbuseGuard(req, res, next) {
    const body = req.body ?? {};
    if (
      typeof body.encryptedEvent === 'string' &&
      body.encryptedEvent.length > maxEventChars
    ) {
      await telemetry?.recordEvent?.({
        uid: req.uid ?? null,
        eventType: 'RATE_LIMIT_HIT',
        severity: 'MEDIUM',
        ipAddress: req.ip ?? null,
        metadata: {
          reason: 'encryptedEvent_too_large',
          length: body.encryptedEvent.length,
          maxAllowed: maxEventChars,
        },
      });
      return res.status(413).json({
        error: 'PAYLOAD_TOO_LARGE',
        message: 'encryptedEvent exceeds maximum allowed size.',
      });
    }
    if (
      typeof body.encryptedLocation === 'string' &&
      body.encryptedLocation.length > maxLocationChars
    ) {
      await telemetry?.recordEvent?.({
        uid: req.uid ?? null,
        eventType: 'RATE_LIMIT_HIT',
        severity: 'MEDIUM',
        ipAddress: req.ip ?? null,
        metadata: {
          reason: 'encryptedLocation_too_large',
          length: body.encryptedLocation.length,
          maxAllowed: maxLocationChars,
        },
      });
      return res.status(413).json({
        error: 'PAYLOAD_TOO_LARGE',
        message: 'encryptedLocation exceeds maximum allowed size.',
      });
    }
    if (
      typeof body.encryptedAudio === 'string' &&
      body.encryptedAudio.length > maxAudioChars
    ) {
      await telemetry?.recordEvent?.({
        uid: req.uid ?? null,
        eventType: 'RATE_LIMIT_HIT',
        severity: 'MEDIUM',
        ipAddress: req.ip ?? null,
        metadata: {
          reason: 'encryptedAudio_too_large',
          length: body.encryptedAudio.length,
          maxAllowed: maxAudioChars,
        },
      });
      return res.status(413).json({
        error: 'PAYLOAD_TOO_LARGE',
        message: 'encryptedAudio exceeds maximum allowed size.',
      });
    }

    const nonce = typeof body.nonce === 'string' ? body.nonce.trim() : '';
    if (nonce) {
      const now = Date.now();
      pruneExpired(now);
      const scopedNonce = `${req.uid || 'anon'}:${nonce}`;
      if (seenNonces.has(scopedNonce)) {
        await telemetry?.recordEvent?.({
          uid: req.uid ?? null,
          eventType: 'REPLAY_BLOCKED',
          severity: 'HIGH',
          ipAddress: req.ip ?? null,
          metadata: {
            source: 'sos_abuse_guard',
            sosId: body.sosId ?? null,
          },
        });
        return res.status(409).json({
          error: 'DUPLICATE_SOS_NONCE',
          message: 'Duplicate SOS nonce detected (potential replay attack).',
        });
      }
      seenNonces.set(scopedNonce, now + nonceTtlMs);
    }

    return next();
  };
}

/**
 * Giới hạn tải ảnh đại diện: tối đa 20 lần/giờ/UID, tính mọi lần gọi
 * (kể cả file bị từ chối) để chống lạm dụng băng thông/lưu trữ.
 */
export function createAvatarRateLimit({
  windowMs = 60 * 60 * 1000,
  max = 20,
  telemetry = null,
} = {}) {
  return rateLimit({
    windowMs,
    max,
    standardHeaders: true,
    legacyHeaders: false,
    keyGenerator: (req) => req.uid || req.ip || 'anonymous',
    validate: false,
    handler: async (req, res) => {
      await telemetry?.recordEvent?.({
        uid: req.uid ?? null,
        eventType: 'RATE_LIMIT_HIT',
        severity: 'LOW',
        ipAddress: req.ip ?? null,
        metadata: { limiter: 'avatar_upload', method: req.method, path: routeTemplate(req) },
      });
      return sendRateLimited(res, {
        error: 'AVATAR_RATE_LIMITED',
        message: 'Bạn đổi ảnh đại diện hơi nhiều rồi, chờ một lúc nhé.',
        retryAfter: retryAfterSeconds(req) ?? Math.ceil(windowMs / 1000),
      });
    },
  });
}

/**
 * Quota store bộ nhớ dùng chung cho REST và Socket.IO trong cùng một
 * instance backend. Đây là giới hạn single-instance: chạy nhiều instance
 * sau load balancer cần store dùng chung (ví dụ Redis) ở đợt sau, nếu không
 * mỗi instance có bộ đếm riêng.
 *
 * - Đặt chỗ đồng bộ (synchronous) trước mọi thao tác async của handler nên
 *   request đồng thời không vượt ngưỡng.
 * - Nhiều giới hạn của cùng một hành động được kiểm tra nguyên tử: một
 *   giới hạn bị vượt thì không giới hạn nào bị trừ quota.
 * - Bản ghi hết cửa sổ được dọn định kỳ khi truy cập; số khóa có trần cứng
 *   để Map không tăng vô hạn khi bị quét nhiều UID/IP/người nhận.
 */
export function createMemoryRateLimitStore({
  maxKeys = 50_000,
  nowProvider = () => Date.now(),
} = {}) {
  const records = new Map();
  let lastPruneAt = 0;

  function prune(now, force = false) {
    if (!force && now - lastPruneAt < 60_000 && records.size <= maxKeys) return;
    lastPruneAt = now;
    for (const [key, record] of records.entries()) {
      if (record.inFlight === 0 && now - record.windowStart >= record.windowMs) {
        records.delete(key);
      }
    }
    while (records.size > maxKeys) {
      records.delete(records.keys().next().value);
    }
  }

  function recordFor(key, windowMs, now) {
    let record = records.get(key);
    if (record && record.inFlight === 0 && now - record.windowStart >= windowMs) {
      records.delete(key);
      record = null;
    }
    if (!record) {
      record = { windowStart: now, windowMs, count: 0, inFlight: 0 };
      records.set(key, record);
    } else {
      // Đưa khóa vừa dùng xuống cuối để việc cắt trần bỏ khóa cũ nhất trước.
      records.delete(key);
      record.windowMs = windowMs;
      records.set(key, record);
    }
    return record;
  }

  function retryFor(record, now) {
    return Math.max(1, Math.ceil((record.windowStart + record.windowMs - now) / 1000));
  }

  return {
    nowProvider,
    size() {
      return records.size;
    },
    pruneExpired() {
      prune(nowProvider(), true);
    },
    clear() {
      records.clear();
    },
    /**
     * Đặt chỗ quota cho một hành động. entries: [{key, windowMs, max}].
     * Trả {ok, retryAfterSeconds, blockedScope} và chỉ trừ quota khi ok.
     */
    reserve(entries) {
      const now = nowProvider();
      prune(now);
      const prepared = entries.map((entry) => ({
        ...entry,
        record: recordFor(entry.key, entry.windowMs, now),
      }));
      let retryAfterSeconds = 0;
      let blockedScope = null;
      for (const entry of prepared) {
        if (entry.record.count + entry.record.inFlight >= entry.max) {
          const retry = retryFor(entry.record, now);
          if (retry >= retryAfterSeconds) {
            retryAfterSeconds = retry;
            blockedScope = entry.scope ?? null;
          }
        }
      }
      if (blockedScope !== null || retryAfterSeconds > 0) {
        prune(now, records.size > maxKeys);
        return { ok: false, retryAfterSeconds, blockedScope };
      }
      for (const entry of prepared) entry.record.count += 1;
      prune(now, records.size > maxKeys);
      return {
        ok: true,
        retryAfterSeconds: 0,
        blockedScope: null,
        // Hoàn quota cho scope chỉ tính thất bại khi handler thành công.
        // Chỉ hoàn đúng bản ghi/cửa sổ đã đặt chỗ, không âm bộ đếm.
        refund(scopes) {
          const wanted = new Set(scopes ?? []);
          for (const entry of prepared) {
            if (!wanted.has(entry.scope)) continue;
            if (records.get(entry.key) === entry.record) {
              entry.record.count = Math.max(0, entry.record.count - 1);
            }
          }
        },
      };
    },
    /**
     * Quota mã guest dùng chung REST lookup + Socket guest join:
     * - Thất bại: tối đa maxFailures/windowMs/IP (giữ ngưỡng 2.1.5).
     * - Tổng lượt: tối đa maxTotal/windowMs/IP (mặc định 120) để nhiều guest
     *   cùng NAT/reconnect hợp lệ không bị khóa, nhưng lookup/join đúng mã
     *   liên tục vẫn không spam vô hạn endpoint/phòng guest.
     * Lượt đang xử lý được đặt chỗ vào quota thất bại trước await; thành
     * công thì hoàn chỗ thất bại, thất bại thì chuyển thành lần sai đã ghi.
     */
    reserveGuestCodeAttempt(ip, { windowMs, maxFailures, maxTotal }) {
      const now = nowProvider();
      prune(now);
      const safeIp = normalizeIpAddress(ip) || 'anonymous';
      const failure = recordFor(`guest_code:failure:ip:${safeIp}`, windowMs, now);
      const total = recordFor(`guest_code:total:ip:${safeIp}`, windowMs, now);
      const failureUsed = failure.count + failure.inFlight;
      if (failureUsed >= maxFailures || total.count >= maxTotal) {
        return {
          ok: false,
          retryAfterSeconds: Math.max(
            failureUsed >= maxFailures ? retryFor(failure, now) : 0,
            total.count >= maxTotal ? retryFor(total, now) : 0,
            1,
          ),
          blockedScope: failureUsed >= maxFailures ? 'failure' : 'total',
          release: () => {},
        };
      }
      total.count += 1;
      failure.inFlight += 1;
      let released = false;
      return {
        ok: true,
        retryAfterSeconds: 0,
        blockedScope: null,
        release(success) {
          if (released) return;
          released = true;
          failure.inFlight = Math.max(0, failure.inFlight - 1);
          if (!success) failure.count += 1;
        },
      };
    },
  };
}

function hashKeyPart(value) {
  return crypto.createHash('sha256').update(String(value ?? '')).digest('hex').slice(0, 32);
}

function authenticatedUidKey(req) {
  // req.uid do auth middleware gán từ token đã xác thực; không đọc UID từ body/query.
  return req.uid ? `uid:${req.uid}` : `ip:${clientIpKey(req)}`;
}

function recipientEmailKey(req) {
  const email = String(req.body?.email ?? '').trim().toLowerCase();
  return `recipient:${hashKeyPart(email || 'invalid')}`;
}

function pairKey(req, other) {
  return `pair:${req.uid || clientIpKey(req)}:${hashKeyPart(other || 'invalid')}`;
}

const MINUTE = 60_000;
const HOUR = 60 * MINUTE;

/**
 * Bảng limiter chống spam cho endpoint đã xác thực. Middleware này chạy sau
 * auth trong app.js nên mọi khóa UID đều là UID đã xác thực. SOS chính,
 * family join, journey by-code/guest lookup, key backup, security event và
 * avatar giữ limiter chuyên biệt hiện có, không nằm trong bảng này.
 *
 * Ngưỡng location/geofence/SOS phụ: location hợp lệ theo adaptive interval
 * khoảng 10 giây (journey có thể nhanh hơn) nên 60/phút/UID vẫn rộng;
 * geofence enter/exit hợp lệ thưa và cảnh báo đã dedupe 10 phút nên
 * 10/phút + 30/10 phút chặn flap/spam mà không chặn cảnh báo đầu tiên;
 * pickup-ping phát alert/FCM tới phụ huynh nên 2/phút + 5/10 phút;
 * evidence SOS có thể ghi nhiều entry trong một vụ nên để 120/phút.
 */
/**
 * Thu hồi thuần túy: chỉ shareCodeHash=null + expectedShareCodeHash đúng
 * định dạng, không kèm bất kỳ trường mutation nào khác. Request lợi dụng
 * nhãn revoke để đổi trạng thái/vị trí/hạn/mã mới không được tách quota.
 */
export function isPureJourneyShareRevoke(req) {
  const body = req.body ?? {};
  const keys = Object.keys(body);
  return body.shareCodeHash === null &&
    typeof body.expectedShareCodeHash === 'string' &&
    /^[0-9a-f]{64}$/i.test(body.expectedShareCodeHash) &&
    keys.every((key) => key === 'shareCodeHash' || key === 'expectedShareCodeHash');
}

function antiSpamRules() {
  const uid = (scope, windowMs, max) => ({
    scope, windowMs, max, key: (req) => authenticatedUidKey(req),
  });
  return [
    {
      name: 'family_create', error: 'FAMILY_CREATE_RATE_LIMITED',
      method: 'POST', pattern: /^\/families\/?$/, pathLabel: '/families',
      limits: [uid('uid', HOUR, 5)],
    },
    {
      name: 'invite_code', error: 'INVITE_CODE_RATE_LIMITED',
      method: 'POST', pattern: /^\/families\/[^/]+\/invite-codes\/?$/,
      pathLabel: '/families/:familyId/invite-codes',
      limits: [uid('uid', 10 * MINUTE, 5)],
    },
    {
      name: 'family_invitation', error: 'FAMILY_INVITATION_RATE_LIMITED',
      method: 'POST', pattern: /^\/families\/[^/]+\/invitations\/?$/,
      pathLabel: '/families/:familyId/invitations',
      limits: [
        uid('uid', 15 * MINUTE, 10),
        {
          scope: 'pair', windowMs: 15 * MINUTE, max: 3,
          key: (req) => pairKey(req, String(req.body?.email ?? '').trim().toLowerCase()),
        },
        {
          scope: 'recipient', windowMs: 15 * MINUTE, max: 10,
          key: (req) => recipientEmailKey(req),
        },
      ],
    },
    {
      name: 'family_member_add', error: 'FAMILY_MEMBER_ADD_RATE_LIMITED',
      method: 'POST', pattern: /^\/families\/[^/]+\/members\/?$/,
      pathLabel: '/families/:familyId/members',
      limits: [
        uid('uid', 15 * MINUTE, 20),
        {
          scope: 'pair', windowMs: 15 * MINUTE, max: 3,
          key: (req) => pairKey(req, String(req.body?.uid ?? '').trim()),
        },
      ],
    },
    {
      name: 'family_invitation_respond', error: 'FAMILY_INVITATION_RESPOND_RATE_LIMITED',
      method: 'POST', pattern: /^\/families\/invitations\/[^/]+\/respond\/?$/,
      pathLabel: '/families/invitations/:invitationId/respond',
      limits: [uid('uid', 15 * MINUTE, 30)],
    },
    {
      // Hai đường gửi tin (family chat và chats) dùng chung một quota UID.
      name: 'chat_message', error: 'CHAT_RATE_LIMITED',
      method: 'POST',
      pattern: /^\/(?:families\/[^/]+\/chat\/messages|chats\/[^/]+\/messages)\/?$/,
      pathLabel: '/chat/messages',
      limits: [uid('burst', 10_000, 30), uid('minute', MINUTE, 120)],
    },
    {
      name: 'chat_typing', error: 'CHAT_TYPING_RATE_LIMITED',
      method: 'PUT', pattern: /^\/chats\/[^/]+\/?$/, pathLabel: '/chats/:chatId',
      skip: (req) => !('typing' in (req.body ?? {})),
      limits: [uid('uid', MINUTE, 60)],
    },
    {
      name: 'chat_message_modify', error: 'CHAT_MESSAGE_MODIFY_RATE_LIMITED',
      methods: ['PATCH', 'DELETE'],
      pattern: /^\/chats\/[^/]+\/messages\/[^/]+\/?$/,
      pathLabel: '/chats/:chatId/messages/:msgId',
      limits: [uid('uid', MINUTE, 180)],
    },
    {
      name: 'call_create', error: 'CALL_RATE_LIMITED',
      method: 'POST', pattern: /^\/calls\/?$/, pathLabel: '/calls',
      limits: [
        uid('uid', MINUTE, 5),
        {
          scope: 'pair', windowMs: MINUTE, max: 3,
          key: (req) => pairKey(req, String(req.body?.receiverUid ?? '').trim()),
        },
      ],
    },
    {
      // Signaling WebRTC (SDP/ICE) có thể nhiều gói; nhận/kết thúc/từ chối/
      // bận không kèm signaling thì không tính quota này.
      name: 'call_signaling', error: 'CALL_SIGNALING_RATE_LIMITED',
      method: 'PATCH', pattern: /^\/calls\/[^/]+\/?$/, pathLabel: '/calls/:callId',
      skip: (req) => {
        const body = req.body ?? {};
        const status = String(body.status ?? '').toLowerCase();
        const hasSignaling = 'sdpOffer' in body || 'sdpAnswer' in body ||
          'appendCallerCandidate' in body || 'appendReceiverCandidate' in body;
        return ['connected', 'ended', 'rejected', 'busy'].includes(status) && !hasSignaling;
      },
      limits: [uid('uid', MINUTE, 180)],
    },
    {
      name: 'location_update', error: 'LOCATION_RATE_LIMITED',
      method: 'PUT', pattern: /^\/locations\/me\/?$/, pathLabel: '/locations/me',
      limits: [uid('uid', MINUTE, 60)],
    },
    {
      name: 'location_access_log', error: 'LOCATION_ACCESS_LOG_RATE_LIMITED',
      method: 'POST', pattern: /^\/locations\/[^/]+\/access-log\/?$/,
      pathLabel: '/locations/:uid/access-log',
      limits: [uid('uid', MINUTE, 30)],
    },
    {
      name: 'geofence_event', error: 'GEOFENCE_RATE_LIMITED',
      method: 'POST', pattern: /^\/geofence-events\/?$/, pathLabel: '/geofence-events',
      limits: [uid('burst', MINUTE, 10), uid('window', 10 * MINUTE, 30)],
    },
    {
      name: 'safe_zone_mutation', error: 'SAFE_ZONE_RATE_LIMITED',
      methods: ['POST', 'PATCH', 'DELETE'],
      pattern: /^\/geofences\/zones(?:\/[^/]+)?\/?$/,
      pathLabel: '/geofences/zones',
      limits: [uid('uid', HOUR, 30)],
    },
    {
      name: 'pickup_ping', error: 'PICKUP_PING_RATE_LIMITED',
      method: 'POST', pattern: /^\/families\/[^/]+\/pickup-ping\/?$/,
      pathLabel: '/families/:familyId/pickup-ping',
      limits: [uid('burst', MINUTE, 2), uid('window', 10 * MINUTE, 5)],
    },
    {
      name: 'family_task_create', error: 'FAMILY_TASK_RATE_LIMITED',
      method: 'POST',
      pattern: /^\/families\/[^/]+\/(?:tasks|medication-reminders)\/?$/,
      pathLabel: '/families/:familyId/tasks',
      limits: [uid('uid', HOUR, 60)],
    },
    {
      // Miễn global IP ở isSafetyExemptFromGlobalLimit; anti-spam riêng vẫn
      // hoạt động nhưng dedup theo gia đình và quota UID chỉ tính thất bại,
      // nên check-in thành công ở gia đình mới không bị khóa bởi lượt cũ.
      name: 'elder_checkin', error: 'ELDER_CHECKIN_RATE_LIMITED',
      method: 'POST', pattern: /^\/families\/[^/]+\/elder-checkin\/?$/,
      pathLabel: '/families/:familyId/elder-checkin',
      refundScopesOnSuccess: ['uid_failure'],
      limits: [
        {
          scope: 'family', windowMs: HOUR, max: 30,
          key: (req) => pairKey(req, String(req.path).split('/')[2] ?? ''),
        },
        uid('uid_failure', HOUR, 30),
      ],
    },
    {
      name: 'journey_create', error: 'JOURNEY_CREATE_RATE_LIMITED',
      method: 'POST', pattern: /^\/journeys\/?$/, pathLabel: '/journeys',
      limits: [uid('uid', HOUR, 20)],
    },
    {
      // Thu hồi thuần túy có quota riêng rộng hơn và không bị quota
      // tạo/rotate đã hết chặn; handler vẫn kiểm tra auth/owner/expected hash.
      name: 'journey_share_revoke', error: 'JOURNEY_SHARE_REVOKE_RATE_LIMITED',
      method: 'PATCH', pattern: /^\/journeys\/[^/]+\/?$/,
      pathLabel: '/journeys/:journeyId',
      skip: (req) => !isPureJourneyShareRevoke(req),
      limits: [uid('uid', 10 * MINUTE, 60)],
    },
    {
      // Chỉ giới hạn tạo/rotate mã chia sẻ; cập nhật vị trí hành trình
      // (PATCH không có shareCodeHash) và thu hồi thuần túy không bị quota này.
      name: 'journey_share_mutation', error: 'JOURNEY_SHARE_RATE_LIMITED',
      method: 'PATCH', pattern: /^\/journeys\/[^/]+\/?$/,
      pathLabel: '/journeys/:journeyId',
      skip: (req) => !('shareCodeHash' in (req.body ?? {})) ||
        isPureJourneyShareRevoke(req),
      limits: [uid('uid', 10 * MINUTE, 20)],
    },
    {
      // Miễn global IP; anti-spam riêng dedup theo sự kiện và quota UID chỉ
      // tính ack thất bại. Ack thành công cho SOS mới không bị khóa bởi
      // các ack thành công trước đó.
      name: 'sos_ack', error: 'SOS_ACK_RATE_LIMITED',
      method: 'POST', pattern: /^\/sos-events\/[^/]+\/ack\/?$/,
      pathLabel: '/sos-events/:sosId/ack',
      refundScopesOnSuccess: ['uid_failure'],
      limits: [
        {
          scope: 'event', windowMs: MINUTE, max: 10,
          key: (req) => pairKey(req, String(req.path).split('/')[2] ?? ''),
        },
        uid('uid_failure', MINUTE, 30),
      ],
    },
    {
      name: 'sos_audio', error: 'SOS_AUDIO_RATE_LIMITED',
      method: 'PATCH', pattern: /^\/sos-events\/[^/]+\/audio\/?$/,
      pathLabel: '/sos-events/:sosId/audio',
      limits: [uid('uid', 10 * MINUTE, 10)],
    },
    {
      name: 'sos_evidence', error: 'SOS_EVIDENCE_RATE_LIMITED',
      method: 'POST', pattern: /^\/sos-events\/[^/]+\/evidence\/?$/,
      pathLabel: '/sos-events/:sosId/evidence',
      limits: [
        uid('uid', MINUTE, 120),
        {
          scope: 'sos', windowMs: MINUTE, max: 120,
          key: (req) => pairKey(req, String(req.path).split('/')[2] ?? ''),
        },
      ],
    },
    {
      // Kích hoạt lại SOS bị giới hạn; resolved/cancelled luôn qua.
      name: 'sos_reactivate', error: 'SOS_REACTIVATE_RATE_LIMITED',
      method: 'PATCH', pattern: /^\/sos-events\/[^/]+\/?$/,
      pathLabel: '/sos-events/:sosId',
      skip: (req) => String(req.body?.status ?? '').toLowerCase() !== 'active',
      limits: [uid('uid', 5 * MINUTE, 10)],
    },
    {
      name: 'user_by_email', error: 'USER_LOOKUP_RATE_LIMITED',
      method: 'GET', pattern: /^\/users\/by-email\/?$/, pathLabel: '/users/by-email',
      limits: [uid('uid', 15 * MINUTE, 30)],
    },
    {
      name: 'guardian_request', error: 'GUARDIAN_REQUEST_RATE_LIMITED',
      method: 'POST', pattern: /^\/users\/circle\/[^/]+\/guardian-request\/?$/,
      pathLabel: '/users/circle/:memberUid/guardian-request',
      limits: [
        uid('uid', 15 * MINUTE, 10),
        {
          scope: 'pair', windowMs: 15 * MINUTE, max: 3,
          key: (req) => pairKey(req, String(req.path).split('/')[3] ?? ''),
        },
      ],
    },
    {
      name: 'device_register', error: 'DEVICE_REGISTER_RATE_LIMITED',
      method: 'POST', pattern: /^\/devices\/register\/?$/, pathLabel: '/devices/register',
      limits: [uid('uid', HOUR, 20)],
    },
    {
      name: 'device_register', error: 'DEVICE_REGISTER_RATE_LIMITED',
      method: 'PUT', pattern: /^\/users\/me\/fcm-token\/?$/, pathLabel: '/users/me/fcm-token',
      limits: [uid('uid', HOUR, 20)],
    },
    {
      name: 'fcm_revoke', error: 'FCM_REVOKE_RATE_LIMITED',
      method: 'POST', pattern: /^\/users\/me\/fcm-token\/revoke\/?$/, pathLabel: '/users/me/fcm-token/revoke',
      limits: [uid('uid', MINUTE, 30)],
    },
    {
      name: 'dead_man_create', error: 'DEAD_MAN_CREATE_RATE_LIMITED',
      method: 'POST', pattern: /^\/dead-man-switches\/?$/,
      pathLabel: '/dead-man-switches',
      limits: [uid('uid', HOUR, 10)],
    },
    {
      name: 'dead_man_heartbeat', error: 'DEAD_MAN_HEARTBEAT_RATE_LIMITED',
      method: 'PATCH', pattern: /^\/dead-man-switches\/[^/]+\/heartbeat\/?$/,
      pathLabel: '/dead-man-switches/:id/heartbeat',
      limits: [uid('uid', MINUTE, 60)],
    },
    {
      name: 'dead_man_extend', error: 'DEAD_MAN_EXTEND_RATE_LIMITED',
      method: 'POST', pattern: /^\/dead-man-switches\/[^/]+\/extend\/?$/,
      pathLabel: '/dead-man-switches/:id/extend',
      limits: [uid('uid', HOUR, 20)],
    },
    {
      name: 'protection_health', error: 'PROTECTION_HEALTH_RATE_LIMITED',
      method: 'PUT', pattern: /^\/users\/me\/protection-health\/?$/,
      pathLabel: '/users/me/protection-health',
      limits: [uid('uid', MINUTE, 60)],
    },
    {
      name: 'disaster_activate', error: 'DISASTER_ACTIVATE_RATE_LIMITED',
      method: 'POST', pattern: /^\/families\/[^/]+\/disaster\/activate\/?$/,
      pathLabel: '/families/:familyId/disaster/activate',
      limits: [uid('uid', HOUR, 5)],
    },
    {
      name: 'sos_drill_create', error: 'SOS_DRILL_RATE_LIMITED',
      method: 'POST', pattern: /^\/families\/[^/]+\/drills\/?$/,
      pathLabel: '/families/:familyId/drills',
      limits: [uid('uid', HOUR, 5)],
    },
    {
      name: 'trust_circle_contact', error: 'TRUST_CIRCLE_RATE_LIMITED',
      method: 'POST', pattern: /^\/trust-circle\/contacts\/?$/,
      pathLabel: '/trust-circle/contacts',
      limits: [uid('uid', 15 * MINUTE, 10)],
    },
    {
      name: 'admin_mutation', error: 'ADMIN_RATE_LIMITED',
      method: 'POST',
      pattern: /^\/admin\/(?:users\/[^/]+\/(?:lock|unlock)|devices\/[^/]+\/(?:remote-wipe|revoke-session))\/?$/,
      pathLabel: '/admin/mutation',
      limits: [uid('uid', 15 * MINUTE, 30)],
    },
  ];
}

/**
 * Middleware chống spam sau auth. options ghi đè theo tên limiter và scope,
 * ví dụ { invite_code: { uid: { max: 2, windowMs: 1000 } } } cho test;
 * production dùng ngưỡng mặc định trong bảng rule.
 */
export function createAntiSpamRateLimit({
  store = createMemoryRateLimitStore(),
  telemetry = null,
  options = {},
} = {}) {
  const rules = antiSpamRules();
  return async function antiSpamRateLimit(req, res, next) {
    const method = String(req.method ?? '').toUpperCase();
    const path = String(req.path ?? '').split('?')[0];
    const rule = rules.find((candidate) => {
      const methods = candidate.methods ?? [candidate.method];
      return methods.includes(method) && candidate.pattern.test(path) &&
        !(candidate.skip?.(req));
    });
    if (!rule) return next();

    const entries = rule.limits.map((limit) => {
      const override = options?.[rule.name]?.[limit.scope] ?? {};
      return {
        scope: limit.scope,
        windowMs: override.windowMs ?? limit.windowMs,
        max: override.max ?? limit.max,
        key: `${rule.name}:${limit.scope}:${limit.key(req)}`,
      };
    });
    // Đặt chỗ đồng bộ trước handler async: request đồng thời không vượt
    // ngưỡng và request bị chặn không tạo side effect nào.
    const reservation = store.reserve(entries);
    if (reservation.ok) {
      if (rule.refundScopesOnSuccess?.length) {
        let settled = false;
        const settle = () => {
          if (settled) return;
          settled = true;
          if (res.statusCode < 400) {
            reservation.refund?.(rule.refundScopesOnSuccess);
          }
        };
        res.once('finish', settle);
        res.once('close', settle);
      }
      return next();
    }

    try {
      await telemetry?.recordEvent?.({
        uid: req.uid ?? null,
        eventType: 'RATE_LIMIT_HIT',
        severity: 'MEDIUM',
        ipAddress: clientIpKey(req),
        metadata: {
          limiter: rule.name,
          scope: reservation.blockedScope,
          method,
          path: rule.pathLabel,
        },
      });
    } catch {
      // Telemetry không được chặn phản hồi 429.
    }
    return sendRateLimited(res, {
      error: rule.error,
      message: 'Bạn thao tác hơi nhanh, vui lòng thử lại sau.',
      retryAfter: reservation.retryAfterSeconds,
    });
  };
}

/**
 * Limiter mã guest dùng chung một quota cho REST public lookup và Socket.IO
 * guest:join_journey, khóa theo IP tin cậy (req.ip của REST đã qua
 * proxyTrust; socket dùng resolveTrustedClientIp cùng chính sách).
 */
export function createGuestCodeAttemptLimiter({
  store = createMemoryRateLimitStore(),
  telemetry = null,
  windowMs = 15 * MINUTE,
  maxFailures = 10,
  maxTotal = 120,
} = {}) {
  const config = { windowMs, maxFailures, maxTotal };
  return {
    store,
    config,
    reserve(ip) {
      return store.reserveGuestCodeAttempt(ip, config);
    },
    middleware(req, res, next) {
      const reservation = store.reserveGuestCodeAttempt(clientIpKey(req), config);
      if (!reservation.ok) {
        Promise.resolve(telemetry?.recordEvent?.({
          uid: null,
          eventType: 'RATE_LIMIT_HIT',
          severity: 'HIGH',
          ipAddress: clientIpKey(req),
          metadata: {
            limiter: 'guest_journey_lookup',
            scope: reservation.blockedScope,
            method: req.method,
            path: '/public/journeys/lookup',
          },
        })).catch(() => null);
        return sendRateLimited(res, {
          error: 'GUEST_LOOKUP_RATE_LIMITED',
          message: 'Quá nhiều lượt tra cứu mã hành trình. Vui lòng thử lại sau.',
          retryAfter: reservation.retryAfterSeconds,
        });
      }
      let released = false;
      const release = () => {
        if (released) return;
        released = true;
        reservation.release(res.statusCode < 400);
      };
      res.once('finish', release);
      res.once('close', release);
      return next();
    },
  };
}
