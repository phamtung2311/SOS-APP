import crypto from 'node:crypto';

export const GENESIS_PREV_HASH = '0'.repeat(64);

export const EVIDENCE_EVENT_TYPES = new Set([
  'SOS_CREATED',
  'LOCATION_UPDATED',
  'AUDIO_ATTACHED',
  'DURESS_ESCALATED',
  'DEAD_MAN_TRIGGERED',
  'SOS_RESOLVED',
]);

export const EVIDENCE_SIGNER_TYPES = new Set([
  'device_keystore',
  'server_watchdog',
]);

const HEX_64_RE = /^[0-9a-f]{64}$/;

const FORBIDDEN_EVIDENCE_KEYS = new Set([
  'plaintext',
  'lat',
  'lng',
  'latitude',
  'longitude',
  'audioplaintext',
  'audio_plaintext',
  'privatekey',
  'private_key',
  'passphrase',
  'password',
]);

export function findForbiddenEvidenceKey(value, visited = new Set()) {
  if (!value || typeof value !== 'object') return null;
  if (visited.has(value)) return null;
  visited.add(value);

  if (Array.isArray(value)) {
    for (const item of value) {
      const hit = findForbiddenEvidenceKey(item, visited);
      if (hit) return hit;
    }
    return null;
  }

  for (const [k, v] of Object.entries(value)) {
    if (FORBIDDEN_EVIDENCE_KEYS.has(String(k).trim().toLowerCase())) {
      return k;
    }
    const nested = findForbiddenEvidenceKey(v, visited);
    if (nested) return nested;
  }
  return null;
}

export function isValidHex64(value) {
  return typeof value === 'string' && HEX_64_RE.test(value);
}

/**
 * Chuẩn hóa timestamp về chuỗi UTC ISO-8601 (chính xác tới millisecond, ví dụ `2026-12-17T03:45:00.000Z`).
 */
export function normalizeCapturedAtIso(value) {
  if (!value) return null;
  const dt = value instanceof Date ? value : new Date(value);
  if (Number.isNaN(dt.getTime())) return null;
  return dt.toISOString();
}

/**
 * Xác thực định dạng khóa công khai X.509 SPKI Base64 thuộc đường cong EC P-256 (`prime256v1` / `secp256r1`)
 * và tính fingerprint SHA-256 (64 ký tự hex chữ thường).
 */
export function parseAndValidateP256Spki(spkiBase64) {
  if (typeof spkiBase64 !== 'string' || !spkiBase64.trim()) {
    return { valid: false, error: 'signingPublicKeySpki is required' };
  }
  try {
    const clean = spkiBase64.trim();
    const der = Buffer.from(clean, 'base64');
    if (der.length < 60 || der.toString('base64') !== clean.replace(/\s+/g, '')) {
      // Cho phép một số base64 có whitespace nhưng vẫn kiểm tra der thật qua createPublicKey
      if (der.length < 60) {
        return { valid: false, error: 'Invalid SPKI base64 length' };
      }
    }
    const publicKey = crypto.createPublicKey({
      key: der,
      format: 'der',
      type: 'spki',
    });
    if (publicKey.asymmetricKeyType !== 'ec') {
      return { valid: false, error: 'Signing key must be EC' };
    }
    const curve = publicKey.asymmetricKeyDetails?.namedCurve;
    if (curve !== 'prime256v1' && curve !== 'secp256r1') {
      return { valid: false, error: `Unsupported EC curve: ${curve}` };
    }
    const canonicalDer = publicKey.export({ format: 'der', type: 'spki' });
    const fingerprint = crypto.createHash('sha256').update(canonicalDer).digest('hex');
    return {
      valid: true,
      publicKey,
      spkiBase64: canonicalDer.toString('base64'),
      fingerprint,
    };
  } catch (err) {
    return {
      valid: false,
      error: `Invalid ECDSA P-256 SPKI key: ${err?.message ?? err}`,
    };
  }
}

/**
 * Công thức chuẩn tắc tính `payloadHash` trên ciphertext (Zero-Knowledge: Encrypt-then-Hash-then-Sign).
 *
 * `v1|event=<encryptedEvent>|loc=<encryptedLocation>|audio=<encryptedAudio>|trigger=<triggerSource>`
 */
export function buildCanonicalCiphertextString({
  encryptedEvent = '',
  encryptedLocation = '',
  encryptedAudio = '',
  triggerSource = '',
} = {}) {
  const e = encryptedEvent == null ? '' : String(encryptedEvent);
  const l = encryptedLocation == null ? '' : String(encryptedLocation);
  const a = encryptedAudio == null ? '' : String(encryptedAudio);
  const t = triggerSource == null ? '' : String(triggerSource);
  return `v1|event=${e}|loc=${l}|audio=${a}|trigger=${t}`;
}

export function computePayloadHash({
  encryptedEvent = '',
  encryptedLocation = '',
  encryptedAudio = '',
  triggerSource = '',
} = {}) {
  const canonical = buildCanonicalCiphertextString({
    encryptedEvent,
    encryptedLocation,
    encryptedAudio,
    triggerSource,
  });
  return crypto.createHash('sha256').update(Buffer.from(canonical, 'utf8')).digest('hex');
}

/**
 * Công thức chuỗi băm chuẩn tắc cho mỗi mắt xích bằng chứng SOS.
 *
 * `EVIDENCE_V1|<sosId>|<seq>|<eventType>|<senderUid>|<deviceId>|<capturedAt>|<payloadHash>|<prevHash>`
 */
export function buildCanonicalEntryString({
  sosId,
  seq,
  eventType,
  senderUid,
  deviceId,
  capturedAt,
  payloadHash,
  prevHash,
}) {
  return [
    'EVIDENCE_V1',
    String(sosId),
    String(seq),
    String(eventType),
    String(senderUid),
    String(deviceId),
    String(capturedAt),
    String(payloadHash),
    String(prevHash),
  ].join('|');
}

export function computeEntryHash(params) {
  const canonical = buildCanonicalEntryString(params);
  return crypto.createHash('sha256').update(Buffer.from(canonical, 'utf8')).digest('hex');
}

/**
 * Xác minh chữ ký ECDSA P-256 (SHA-256) theo định dạng IEEE P1363 raw 64 bytes (`r[32] || s[32]`).
 * Dữ liệu được ký: `UTF-8(entryHash)` (64 byte ASCII hex chữ thường).
 */
export function verifyEcdsaP256P1363({ entryHash, signatureBase64, spkiBase64 }) {
  if (!isValidHex64(entryHash)) return false;
  if (typeof signatureBase64 !== 'string' || !signatureBase64.trim()) return false;
  const parsed = parseAndValidateP256Spki(spkiBase64);
  if (!parsed.valid) return false;

  try {
    const sigBuf = Buffer.from(signatureBase64.trim(), 'base64');
    if (sigBuf.length !== 64) return false;
    return crypto.verify(
      'sha256',
      Buffer.from(entryHash, 'utf8'),
      {
        key: parsed.publicKey,
        dsaEncoding: 'ieee-p1363',
      },
      sigBuf,
    );
  } catch {
    return false;
  }
}

/**
 * Kiểm chứng toàn bộ chuỗi bằng chứng SOS theo đúng thứ tự `seq = 0..N-1`:
 * 1) Thứ tự liên tục `seq === index`
 * 2) Móc nối `prevHash` (`GENESIS_PREV_HASH` ở #0, bằng `entries[i-1].entryHash` ở các mắt xích sau)
 * 3) Toàn vẹn `entryHash = SHA-256(EVIDENCE_V1|...)`
 * 4) Chống chối bỏ qua chữ ký số ECDSA P-256 (IEEE P1363 64-byte)
 */
export function verifyEvidenceChain(entries) {
  const list = Array.isArray(entries) ? entries : [];
  if (list.length === 0) {
    return {
      valid: true,
      totalEntries: 0,
      brokenAtSeq: null,
      reason: null,
      entries: [],
    };
  }

  let allValid = true;
  let brokenAtSeq = null;
  let reason = null;
  const results = [];

  for (let i = 0; i < list.length; i += 1) {
    const item = list[i];
    const seq = Number(item.seq);
    const seqValid = Number.isInteger(seq) && seq === i;
    const expectedPrevHash = i === 0 ? GENESIS_PREV_HASH : list[i - 1].entryHash;
    const prevHashValid =
      typeof item.prevHash === 'string' && item.prevHash === expectedPrevHash;

    const capturedAtIso =
      typeof item.capturedAt === 'string'
        ? item.capturedAt
        : normalizeCapturedAtIso(item.capturedAt);

    const recomputedHash = capturedAtIso
      ? computeEntryHash({
          sosId: item.sosId,
          seq,
          eventType: item.eventType,
          senderUid: item.senderUid,
          deviceId: item.deviceId,
          capturedAt: capturedAtIso,
          payloadHash: item.payloadHash,
          prevHash: item.prevHash,
        })
      : '';
    const hashValid =
      isValidHex64(item.entryHash) && recomputedHash === item.entryHash;

    const signatureValid = verifyEcdsaP256P1363({
      entryHash: item.entryHash,
      signatureBase64: item.signature,
      spkiBase64: item.signingPublicKeySpki,
    });

    const entryValid = seqValid && prevHashValid && hashValid && signatureValid;
    let entryReason = null;
    if (!seqValid) {
      entryReason = 'SEQ_OUT_OF_ORDER';
    } else if (!prevHashValid) {
      entryReason = 'PREV_HASH_MISMATCH';
    } else if (!hashValid) {
      entryReason = 'ENTRY_HASH_MISMATCH';
    } else if (!signatureValid) {
      entryReason = 'INVALID_SIGNATURE';
    }

    if (!entryValid && allValid) {
      allValid = false;
      brokenAtSeq = Number.isInteger(seq) ? seq : i;
      reason = entryReason;
    }

    results.push({
      id: item.id,
      seq,
      eventType: item.eventType,
      signerType: item.signerType ?? 'device_keystore',
      seqValid,
      prevHashValid,
      hashValid,
      signatureValid,
      valid: entryValid,
      reason: entryReason,
    });
  }

  return {
    valid: allValid,
    totalEntries: list.length,
    brokenAtSeq,
    reason,
    entries: results,
  };
}

// Singleton cặp khóa ECDSA P-256 cho Server Watchdog (Dead Man's Switch khi thiết bị offline)
let cachedWatchdogIdentity = null;

export function getServerWatchdogIdentity() {
  if (cachedWatchdogIdentity) return cachedWatchdogIdentity;

  const { privateKey, publicKey } = crypto.generateKeyPairSync('ec', {
    namedCurve: 'prime256v1',
  });
  const spkiDer = publicKey.export({ format: 'der', type: 'spki' });
  const spkiBase64 = spkiDer.toString('base64');
  const fingerprint = crypto.createHash('sha256').update(spkiDer).digest('hex');

  cachedWatchdogIdentity = {
    privateKey,
    publicKey,
    spkiBase64,
    fingerprint,
  };
  return cachedWatchdogIdentity;
}

/**
 * Tạo và ký số 1 mắt xích bằng chứng bằng cặp khóa ECDSA P-256 của Server Watchdog
 * (dùng khi Dead Man's Switch kích hoạt SOS thay thiết bị đang offline).
 */
export function buildSignedWatchdogEvidence({
  sosId,
  seq = 0,
  eventType = 'DEAD_MAN_TRIGGERED',
  senderUid,
  encryptedEvent = '',
  encryptedLocation = '',
  encryptedAudio = '',
  triggerSource = 'dead_man_switch',
  prevHash = GENESIS_PREV_HASH,
  capturedAt = new Date().toISOString(),
} = {}) {
  const identity = getServerWatchdogIdentity();
  const capturedAtIso = normalizeCapturedAtIso(capturedAt) ?? new Date().toISOString();
  const deviceId = 'server-watchdog';
  const payloadHash = computePayloadHash({
    encryptedEvent,
    encryptedLocation,
    encryptedAudio,
    triggerSource,
  });
  const entryHash = computeEntryHash({
    sosId,
    seq,
    eventType,
    senderUid,
    deviceId,
    capturedAt: capturedAtIso,
    payloadHash,
    prevHash,
  });
  const signatureBuf = crypto.sign(
    'sha256',
    Buffer.from(entryHash, 'utf8'),
    {
      key: identity.privateKey,
      dsaEncoding: 'ieee-p1363',
    },
  );
  return {
    id: `ev_${crypto.randomUUID()}`,
    sosId,
    seq,
    eventType,
    senderUid,
    deviceId,
    capturedAt: capturedAtIso,
    payloadHash,
    prevHash,
    entryHash,
    signature: signatureBuf.toString('base64'),
    signerType: 'server_watchdog',
    signingPublicKeySpki: identity.spkiBase64,
    signingKeyFingerprint: identity.fingerprint,
  };
}
