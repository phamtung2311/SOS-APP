import rateLimit from 'express-rate-limit';

export const apiRateLimit = rateLimit({
  windowMs: 60 * 1000,
  max: 300,
  standardHeaders: true,
  legacyHeaders: false,
  message: {
    error: 'RATE_LIMITED',
    message: 'Too many requests, please retry later.',
  },
});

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
          path: req.originalUrl,
        },
      });
      res.status(429).json({
        error: 'RATE_LIMITED',
        message: 'Too many sensitive security attempts, please wait.',
      });
    },
  });
}

export const sensitiveRateLimit = createSensitiveRateLimit();

/**
 * Giới hạn tần suất riêng cho API kích hoạt SOS (`POST /api/sos-events`).
 *
 * Mặc định: tối đa 5 lượt kích hoạt SOS trong cửa sổ 5 phút cho mỗi UID
 * (hoặc IP nếu chưa xác thực), chống spam / DoS làm phiền vòng tròn gia đình
 * nhưng vẫn đủ rộng cho tình huống khẩn cấp thật sự.
 */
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
          path: req.originalUrl,
        },
      });
      res.status(429).json({
        error: 'SOS_RATE_LIMITED',
        message: 'Too many SOS alerts sent in a short period. Please wait before retrying.',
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
    keyGenerator: (req) => req.ip || 'anonymous',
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
          path: req.originalUrl,
        },
      });
      res.status(429).json({
        error: 'GUEST_LOOKUP_RATE_LIMITED',
        message: 'Quá nhiều lượt tra cứu mã hành trình. Vui lòng thử lại sau 15 phút.',
      });
    },
  });
}

/**
 * Giới hạn tần suất gửi báo cáo điểm rủi ro cộng đồng (`POST /api/community-risks`)
 * nhằm chống spam / Map Poisoning. Mặc định: tối đa 5 báo cáo / 15 phút / UID hoặc IP.
 */
export function createCommunityRiskRateLimit({
  windowMs = 15 * 60 * 1000,
  max = 5,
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
          limiter: 'community_risk_submit',
          method: req.method,
          path: req.originalUrl,
        },
      });
      res.status(429).json({
        error: 'COMMUNITY_RISK_RATE_LIMITED',
        message: 'Bạn đã gửi quá nhiều báo cáo rủi ro. Vui lòng thử lại sau 15 phút.',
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
 * Giới hạn buzz (gọi chú ý thành viên cùng vòng): tối đa 5 buzz/phút/UID.
 * Chỉ tính buzz gửi thành công, tương tự SOS.
 */
export function createBuzzRateLimit({
  windowMs = 60 * 1000,
  max = 5,
  telemetry = null,
} = {}) {
  return rateLimit({
    windowMs,
    max,
    skipFailedRequests: true,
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
        metadata: { limiter: 'buzz', method: req.method, path: req.originalUrl },
      });
      res.status(429).json({
        error: 'BUZZ_RATE_LIMITED',
        message: 'Bạn buzz hơi nhiều rồi, chờ một phút nhé.',
      });
    },
  });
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
        metadata: { limiter: 'avatar_upload', method: req.method, path: req.originalUrl },
      });
      res.status(429).json({
        error: 'AVATAR_RATE_LIMITED',
        message: 'Bạn đổi ảnh đại diện hơi nhiều rồi, chờ một lúc nhé.',
      });
    },
  });
}
