import proxyAddr from 'proxy-addr';
import { isIP } from 'node:net';

const FORBIDDEN_TRUST_PROXY_KEYWORDS = new Set([
  '*',
  'true',
  'false',
  'uniquelocal',
  'linklocal',
]);

const MIN_IPV4_CIDR_PREFIX = 16;
const MIN_IPV6_CIDR_PREFIX = 64;

const LOOPBACK_MATCHER = proxyAddr.compile(['loopback']);

function createProxyConfigError(message, code = 'INSECURE_TRUST_PROXY_CONFIG') {
  const err = new Error(`[SECURITY] ${message}`);
  err.code = code;
  return err;
}

export function isLoopbackBindAddress(rawHost) {
  const host = String(rawHost ?? '').trim().toLowerCase();
  if (!host) return false;
  if (host === 'localhost') return true;
  const unwrapped =
    host.startsWith('[') && host.endsWith(']') ? host.slice(1, -1) : host;
  try {
    return LOOPBACK_MATCHER(unwrapped, 0);
  } catch {
    return false;
  }
}

function validateAndClassifyTrustToken(rawToken) {
  const token = String(rawToken ?? '').trim();
  if (!token) {
    throw createProxyConfigError(
      'Empty entry in TRUST_PROXY configuration is not allowed.',
    );
  }

  const lower = token.toLowerCase();
  if (FORBIDDEN_TRUST_PROXY_KEYWORDS.has(lower)) {
    throw createProxyConfigError(
      `Unsafe TRUST_PROXY value ("${token}"). Wildcards, boolean true, uniquelocal, and linklocal are prohibited in reverse-proxy TLS mode.`,
    );
  }

  if (/^\d+$/.test(token)) {
    throw createProxyConfigError(
      `Unsafe numeric hop-count TRUST_PROXY ("${token}"). Hop-count trust allows direct peer spoofing of X-Forwarded-Proto; specify "loopback" or explicit proxy IP/narrow CIDR.`,
    );
  }

  if (lower === 'loopback') {
    return { normalized: 'loopback', isLoopback: true };
  }

  const slashIdx = token.indexOf('/');
  if (slashIdx !== -1) {
    if (token.indexOf('/', slashIdx + 1) !== -1) {
      throw createProxyConfigError(`Malformed CIDR in TRUST_PROXY ("${token}").`);
    }
    const ipPart = token.slice(0, slashIdx).trim();
    const prefixPart = token.slice(slashIdx + 1).trim();
    if (!ipPart || !/^\d+$/.test(prefixPart)) {
      throw createProxyConfigError(
        `Invalid CIDR prefix in TRUST_PROXY ("${token}"). Numeric prefix length is required.`,
      );
    }

    const prefixLen = Number(prefixPart);
    const isIpv6 = ipPart.includes(':');
    const maxPrefix = isIpv6 ? 128 : 32;
    const minPrefix = isIpv6 ? MIN_IPV6_CIDR_PREFIX : MIN_IPV4_CIDR_PREFIX;

    if (prefixLen < minPrefix || prefixLen > maxPrefix) {
      throw createProxyConfigError(
        `Overly broad or invalid CIDR range in TRUST_PROXY ("${token}"). Allowed prefix range is /${minPrefix}..${maxPrefix}.`,
      );
    }

    let singleMatcher;
    try {
      singleMatcher = proxyAddr.compile([`${ipPart}/${prefixLen}`]);
    } catch {
      throw createProxyConfigError(
        `Invalid IP/CIDR syntax in TRUST_PROXY ("${token}").`,
      );
    }
    // Ensure compiled matcher works without error
    void singleMatcher;

    const isLoopback = isIpv6
      ? LOOPBACK_MATCHER(ipPart, 0) && prefixLen === 128
      : LOOPBACK_MATCHER(ipPart, 0) && prefixLen >= 8;

    return { normalized: `${ipPart}/${prefixLen}`, isLoopback };
  }

  // Exact IPv4 or IPv6 literal
  if (lower === '0.0.0.0' || lower === '::' || lower === '::ffff:0.0.0.0') {
    throw createProxyConfigError(
      `Unspecified wildcard IP ("${token}") is prohibited in TRUST_PROXY.`,
    );
  }

  try {
    proxyAddr.compile([token]);
  } catch {
    throw createProxyConfigError(
      `Invalid IP literal or unsupported keyword in TRUST_PROXY ("${token}").`,
    );
  }

  const isLoopback = LOOPBACK_MATCHER(token, 0);
  return { normalized: token, isLoopback };
}

/**
 * Biên dịch và xác thực chặt cấu hình Trusted Reverse Proxy dùng chung cho cả
 * Express REST API và Engine.IO / Socket.IO:
 * - Chỉ chấp nhận `loopback`, IP proxy cụ thể, hoặc dải CIDR hẹp (IPv4 `/16../32`, IPv6 `/64../128`).
 * - Cấm hoàn toàn `*`, `true`, số hop (`1`, `2`...), `uniquelocal`, `linklocal`, `0.0.0.0/0`, `::/0`.
 * - Nếu proxy cùng máy (`isLoopbackOnly === true`), bắt buộc `bindHost` phải là loopback (`127.0.0.1` / `::1`).
 */
export function compileTrustedProxyPolicy({
  rawTrustProxy = process.env.TRUST_PROXY,
  rawBindHost = process.env.BIND_HOST,
} = {}) {
  if (typeof rawTrustProxy === 'boolean' || typeof rawTrustProxy === 'number') {
    throw createProxyConfigError(
      `Unsafe TRUST_PROXY type (${String(rawTrustProxy)}). Specify "loopback" or explicit proxy IP/CIDR.`,
    );
  }

  const trimmedRaw = String(rawTrustProxy ?? '').trim();
  const rawTokens = trimmedRaw
    ? trimmedRaw.split(',').map((item) => item.trim())
    : ['loopback'];

  if (rawTokens.length === 0) {
    throw createProxyConfigError('TRUST_PROXY cannot resolve to an empty list.');
  }

  const classified = rawTokens.map(validateAndClassifyTrustToken);
  const tokens = classified.map((item) => item.normalized);
  const isLoopbackOnly = classified.every((item) => item.isLoopback);
  const compiledSubnetMatcher = proxyAddr.compile(tokens);

  const isPeerTrusted = (rawPeerAddress) => {
    const addr = String(rawPeerAddress ?? '').trim();
    if (!addr) return false;
    try {
      return Boolean(compiledSubnetMatcher(addr, 0));
    } catch {
      return false;
    }
  };

  // Express trust proxy callback: chỉ tin cậy hop đầu tiên (hopIndex === 0, tức TCP peer trực tiếp)
  // khi địa chỉ nguồn của TCP peer khớp danh sách proxy đã xác thực.
  const expressTrustFn = (addr, hopIndex) =>
    hopIndex === 0 && isPeerTrusted(addr);

  const explicitBind = String(rawBindHost ?? '').trim();
  let bindHost;
  if (isLoopbackOnly) {
    bindHost = explicitBind || '127.0.0.1';
    if (!isLoopbackBindAddress(bindHost)) {
      throw createProxyConfigError(
        `Same-host reverse proxy (TRUST_PROXY=${tokens.join(',')}) requires loopback BIND_HOST (e.g. 127.0.0.1 or ::1), but got BIND_HOST="${bindHost}".`,
        'INSECURE_REVERSE_PROXY_BIND_HOST',
      );
    }
  } else {
    if (!explicitBind) {
      throw createProxyConfigError(
        `Cross-host reverse proxy (TRUST_PROXY=${tokens.join(',')}) requires an explicit BIND_HOST configuration.`,
        'INSECURE_REVERSE_PROXY_BIND_HOST',
      );
    }
    bindHost = explicitBind;
  }

  return {
    tokens,
    normalizedSpec: tokens.join(','),
    isLoopbackOnly,
    bindHost,
    expressTrustFn,
    isPeerTrusted,
  };
}

/**
 * Chuẩn hóa `trustProxySetting` truyền vào `createApp` / `createRealtimeHub` thành
 * cặp `{ expressTrustFn, isPeerTrusted }` nhất quán tuyệt đối.
 */
export function resolvePeerTrustEvaluator(trustProxySetting) {
  if (!trustProxySetting) {
    return null;
  }
  if (typeof trustProxySetting === 'function') {
    const isPeerTrusted = (addr) => Boolean(trustProxySetting(addr, 0));
    const expressTrustFn = (addr, hopIndex) =>
      hopIndex === 0 && isPeerTrusted(addr);
    return { expressTrustFn, isPeerTrusted };
  }
  if (
    typeof trustProxySetting === 'object' &&
    typeof trustProxySetting.isPeerTrusted === 'function' &&
    typeof trustProxySetting.expressTrustFn === 'function'
  ) {
    return trustProxySetting;
  }
  if (typeof trustProxySetting === 'string') {
    const compiled = compileTrustedProxyPolicy({
      rawTrustProxy: trustProxySetting,
      // Khi chỉ biên dịch matcher ở cấp middleware, dùng loopback cho cùng máy hoặc IP nội bộ mẫu để không chặn compile
      rawBindHost: '127.0.0.1',
    });
    return {
      expressTrustFn: compiled.expressTrustFn,
      isPeerTrusted: compiled.isPeerTrusted,
    };
  }
  throw createProxyConfigError(
    `Unsupported trustProxySetting value: ${String(trustProxySetting)}`,
  );
}

/**
 * Chính sách xác minh yêu cầu HTTPS duy nhất dùng chung cho cả Express REST API
 * và Engine.IO / Socket.IO (bao gồm cả polling request mang `sid` và WebSocket Upgrade):
 * 1. Nếu socket đã mã hóa TLS trực tiếp (`req.socket.encrypted === true`) -> Hợp lệ.
 * 2. Nếu đi qua Reverse Proxy:
 *    - Địa chỉ TCP peer trực tiếp (`req.socket.remoteAddress`) BẮT BUỘC khớp `isPeerTrusted`.
 *    - Header `X-Forwarded-Proto` do hop proxy tin cậy gắn vào (phần tử cuối cùng bên phải)
 *      BẮT BUỘC là `'https'`.
 */
export function isRequestSecureViaTrustedProxy(req, peerTrustEvaluator) {
  if (req?.socket?.encrypted || req?.connection?.encrypted) {
    return true;
  }
  if (!peerTrustEvaluator || typeof peerTrustEvaluator.isPeerTrusted !== 'function') {
    return false;
  }
  const peerAddress =
    req?.socket?.remoteAddress ?? req?.connection?.remoteAddress ?? '';
  if (!peerAddress || !peerTrustEvaluator.isPeerTrusted(peerAddress)) {
    return false;
  }

  const rawProtoHeader = req?.headers?.['x-forwarded-proto'];
  const joined = Array.isArray(rawProtoHeader)
    ? rawProtoHeader.join(',')
    : String(rawProtoHeader ?? '');
  const hops = joined
    .split(',')
    .map((part) => part.trim().toLowerCase())
    .filter(Boolean);

  if (hops.length === 0) {
    return false;
  }

  // Hop cuối cùng bên phải là giá trị do reverse proxy trực tiếp gắn vào (chống client chèn `X-Forwarded-Proto: https` giả phía trước).
  return hops[hops.length - 1] === 'https';
}

/**
 * Xác định IP client tin cậy cho REST/Socket.IO theo cùng một chính sách:
 * - Chỉ đọc X-Forwarded-For khi TCP peer trực tiếp là reverse proxy tin cậy;
 *   khi đó IP client là phần tử CUỐI của XFF (do proxy tin cậy gắn vào),
 *   không phải phần tử đầu do client tự chèn.
 * - Peer không tin cậy: bỏ qua hoàn toàn XFF, dùng địa chỉ TCP trực tiếp.
 */
export function resolveTrustedClientIp(req, peerTrustEvaluator) {
  const peerAddress =
    req?.socket?.remoteAddress ?? req?.connection?.remoteAddress ?? '';
  if (peerAddress && peerTrustEvaluator?.isPeerTrusted?.(peerAddress)) {
    const raw = req?.headers?.['x-forwarded-for'];
    const joined = Array.isArray(raw) ? raw.join(',') : String(raw ?? '');
    const hops = joined.split(',').map((part) => part.trim()).filter(Boolean);
    if (hops.length) {
      const clientIp = normalizeIpAddress(hops[hops.length - 1]);
      if (clientIp) return clientIp;
    }
  }
  return normalizeIpAddress(peerAddress) || 'anonymous';
}

/**
 * Chuẩn hóa địa chỉ IP để làm khóa rate limit nhất quán REST/Socket.IO:
 * gỡ tiền tố IPv4-mapped IPv6 (::ffff:1.2.3.4 -> 1.2.3.4), bỏ zone id,
 * chữ thường cho IPv6. Địa chỉ không hợp lệ trả về null.
 */
export function normalizeIpAddress(raw) {
  let addr = String(raw ?? '').trim().toLowerCase();
  if (!addr) return null;
  if (addr.startsWith('[') && addr.endsWith(']')) addr = addr.slice(1, -1);
  const zoneIdx = addr.indexOf('%');
  if (zoneIdx !== -1) addr = addr.slice(0, zoneIdx);
  if (addr.startsWith('::ffff:')) {
    const v4 = addr.slice('::ffff:'.length);
    if (isIP(v4) === 4) return v4;
  }
  const version = isIP(addr);
  if (!version) return null;
  if (version === 4) return addr;
  // Chuẩn hóa IPv6 tương đương (2001:0db8::1 == 2001:db8:0:0:0:0:0:1):
  // mở rộng 8 nhóm rồi nén dãy 0 dài nhất.
  let head = addr;
  let tail = '';
  if (addr.includes('.')) {
    const lastColon = addr.lastIndexOf(':');
    const v4 = addr.slice(lastColon + 1);
    if (isIP(v4) !== 4) return null;
    const [a, b, c, d] = v4.split('.').map(Number);
    head = `${addr.slice(0, lastColon)}:${((a << 8) | b).toString(16)}:${((c << 8) | d).toString(16)}`;
  }
  const [left, right] = head.split('::');
  const leftGroups = left ? left.split(':') : [];
  const rightGroups = right ? right.split(':') : [];
  const missing = 8 - leftGroups.length - rightGroups.length;
  if (missing < 0) return null;
  const groups = [
    ...leftGroups,
    ...Array(head.includes('::') ? missing : 0).fill('0'),
    ...rightGroups,
  ].map((g) => parseInt(g || '0', 16));
  if (groups.length !== 8 || groups.some((g) => Number.isNaN(g) || g > 0xffff)) {
    return null;
  }
  let bestStart = -1;
  let bestLen = 0;
  for (let i = 0; i < 8;) {
    if (groups[i] !== 0) { i += 1; continue; }
    let j = i;
    while (j < 8 && groups[j] === 0) j += 1;
    if (j - i > bestLen) { bestLen = j - i; bestStart = i; }
    i = j;
  }
  const hex = groups.map((g) => g.toString(16));
  if (bestLen < 2) return hex.join(':');
  const before = hex.slice(0, bestStart).join(':');
  const after = hex.slice(bestStart + bestLen).join(':');
  return `${before}::${after}`;

}
