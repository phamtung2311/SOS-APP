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

export const sensitiveRateLimit = rateLimit({
  windowMs: 15 * 60 * 1000,
  max: 30,
  standardHeaders: true,
  legacyHeaders: false,
  message: {
    error: 'RATE_LIMITED',
    message: 'Too many sensitive security attempts, please wait.',
  },
});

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
} = {}) {
  return rateLimit({
    windowMs,
    max,
    standardHeaders: true,
    legacyHeaders: false,
    keyGenerator: (req) => req.uid || req.ip || 'anonymous',
    validate: false,
    message: {
      error: 'SOS_RATE_LIMITED',
      message: 'Too many SOS alerts sent in a short period. Please wait before retrying.',
    },
  });
}

export const sosRateLimit = createSosRateLimit();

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
} = {}) {
  const seenNonces = new Map();

  function pruneExpired(now) {
    for (const [key, expiresAt] of seenNonces.entries()) {
      if (expiresAt <= now) {
        seenNonces.delete(key);
      }
    }
  }

  return function sosAbuseGuard(req, res, next) {
    const body = req.body ?? {};
    if (
      typeof body.encryptedEvent === 'string' &&
      body.encryptedEvent.length > maxEventChars
    ) {
      return res.status(413).json({
        error: 'PAYLOAD_TOO_LARGE',
        message: 'encryptedEvent exceeds maximum allowed size.',
      });
    }
    if (
      typeof body.encryptedLocation === 'string' &&
      body.encryptedLocation.length > maxLocationChars
    ) {
      return res.status(413).json({
        error: 'PAYLOAD_TOO_LARGE',
        message: 'encryptedLocation exceeds maximum allowed size.',
      });
    }
    if (
      typeof body.encryptedAudio === 'string' &&
      body.encryptedAudio.length > maxAudioChars
    ) {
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
