import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kReleaseMode;

/// Lỗi bảo mật khi chứng chỉ TLS máy chủ thiếu ghim, dùng pin mẫu không hợp lệ,
/// hoặc không khớp danh sách ghim (Certificate Pinning).
class CertificatePinningException implements Exception {
  const CertificatePinningException(
    this.host,
    this.message, {
    this.observedPin,
    this.observedSpkiPin,
    this.code = 'PIN_VALIDATION_FAILED',
  });

  final String host;
  final String message;
  final String? observedPin;
  final String? observedSpkiPin;
  final String code;

  @override
  String toString() =>
      'CertificatePinningException(code: $code, host: $host, message: $message, '
      'observedSpkiPin: $observedSpkiPin, observedPin: $observedPin)';
}

/// Lỗi bảo mật khi ứng dụng cố kết nối HTTP/WS không mã hóa trái chính sách.
class InsecureTransportException implements Exception {
  const InsecureTransportException(
    this.uri,
    this.message, {
    this.code = 'INSECURE_TRANSPORT',
  });

  final Uri uri;
  final String message;
  final String code;

  @override
  String toString() =>
      'InsecureTransportException(code: $code, uri: $uri, message: $message)';
}

enum CertificatePinTarget {
  /// Mặc định: ưu tiên khớp chuẩn SPKI SHA-256 (tương thích Android NSC / RFC 7469)
  /// và hỗ trợ chứng chỉ X.509 DER SHA-256 đã ghim trực tiếp.
  spkiOrCert,

  /// Chỉ khớp SHA-256 trên SubjectPublicKeyInfo (SPKI) DER.
  spkiOnly,

  /// Chỉ khớp SHA-256 trên toàn bộ X.509 Certificate DER.
  certOnly,
}

class ParsedCertificatePin {
  const ParsedCertificatePin({
    required this.digestBase64,
    required this.target,
  });

  final String digestBase64;
  final CertificatePinTarget target;
}

/// Cấu hình Ghim Chứng Chỉ (TLS Certificate Pinning) cho tầng ứng dụng.
class CertificatePinConfig {
  CertificatePinConfig({
    Map<String, Set<String>> hostPins = const <String, Set<String>>{},
    Set<String> allowedCleartextHosts = defaultLocalDevHosts,
    bool enforceHttpsForRemoteHosts = true,
    bool allowPinnedSelfSigned = false,
    this.isReleaseMode = kReleaseMode,
    Set<String> requiredPinHosts = const <String>{},
    this.requirePinsForAllHttpsHosts = false,
    String? trustedCaPem,
  }) : hostPins = _sanitizeHostPinsMap(hostPins),
       // Bản Release luôn cấm hoàn toàn cleartext HTTP trên MỌI host (kể cả loopback/LAN),
       // cưỡng chế HTTPS, tắt self-signed callback và tắt custom demo CA.
       allowedCleartextHosts = isReleaseMode
           ? const <String>{}
           : Set<String>.unmodifiable(
               allowedCleartextHosts.map((h) => h.trim().toLowerCase()),
             ),
       enforceHttpsForRemoteHosts = isReleaseMode || enforceHttpsForRemoteHosts,
       allowPinnedSelfSigned = !isReleaseMode && allowPinnedSelfSigned,
       requiredPinHosts = Set<String>.unmodifiable(
         requiredPinHosts
             .map((h) => h.trim().toLowerCase())
             .where((h) => h.isNotEmpty),
       ),
       trustedCaPem = isReleaseMode ||
               trustedCaPem == null ||
               trustedCaPem.trim().isEmpty
           ? null
           : trustedCaPem;

  /// Các host cục bộ chỉ được phép dùng HTTP trong môi trường debug
  /// (adb reverse và Android Emulator NAT — KHÔNG chứa IP LAN hard-code).
  static const Set<String> defaultLocalDevHosts = <String>{
    '127.0.0.1',
    'localhost',
    '10.0.2.2',
  };

  /// Các pin Root CA công cộng từng xuất hiện trong cấu hình mẫu (ISRG Root X1,
  /// GTS Root R1, GlobalSign Root CA). Không được phép dùng làm pin máy chủ
  /// backend trong bản Release vì bất kỳ chứng chỉ nào cùng Root CA đều vượt qua.
  static const Set<String> unverifiedPublicRootSamplePins = <String>{
    'C5+lpZ7tcVwmwQIMcRtPbsQtWLABXhQzejna0wHFr8M=', // Let's Encrypt ISRG Root X1
    'hxqRlPTu1bMS/0DITB1SSu0vd4u/8l8TjPgfaAp63Gc=', // Google Trust Services Root R1
    'K87oWBWM9UZfyddvDfoxL+8lpNyoUB2ptGtn0fv6G2Q=', // GlobalSign Root CA
  };

  /// Bản đồ `host -> tập SHA-256 pin (giữ thứ tự: phần tử đầu là Primary Pin,
  /// các phần tử sau là Backup Pin)`. Hỗ trợ wildcard dạng `*.domain.com`.
  final Map<String, Set<String>> hostPins;

  /// Danh sách host nội bộ được phép dùng HTTP khi debug cục bộ.
  /// Trong bản Release luôn rỗng (`{}`).
  final Set<String> allowedCleartextHosts;

  /// Bắt buộc HTTPS/WSS đối với mọi host không nằm trong [allowedCleartextHosts].
  final bool enforceHttpsForRemoteHosts;

  /// Chỉ dành cho unit test / lab phi-release: cho phép chứng chỉ self-signed
  /// *chỉ khi* còn hạn, đúng hostname/IP và khớp chính xác SHA-256 pin.
  /// Trong bản Release luôn cưỡng chế `false`.
  final bool allowPinnedSelfSigned;

  /// Cờ chế độ phát hành (mặc định theo hằng biên dịch [kReleaseMode]).
  final bool isReleaseMode;

  /// Danh sách các host bắt buộc phải có cấu hình pin (Fail-Closed nếu thiếu).
  final Set<String> requiredPinHosts;

  /// Nếu `true`, mọi kết nối HTTPS qua client này đều bắt buộc phải có pin.
  final bool requirePinsForAllHttpsHosts;

  /// Chứng chỉ Root CA PEM riêng cho môi trường Demo HTTPS cục bộ (phi-release).
  /// Trong bản Release luôn bị khóa về `null`.
  final String? trustedCaPem;

  static Map<String, Set<String>> _sanitizeHostPinsMap(
    Map<String, Set<String>> rawMap,
  ) {
    final sanitized = <String, Set<String>>{};
    for (final entry in rawMap.entries) {
      final host = entry.key.trim().toLowerCase();
      if (host.isEmpty) continue;
      final validPins = <String>{};
      for (final rawPin in entry.value) {
        final canonical = CertificatePinningService.normalizePinWithPrefix(
          rawPin,
        );
        if (canonical.isNotEmpty) {
          validPins.add(canonical);
        }
      }
      if (validPins.isNotEmpty) {
        sanitized[host] = Set<String>.unmodifiable(validPins);
      }
    }
    return Map<String, Set<String>>.unmodifiable(sanitized);
  }

  /// Nạp cấu hình pin từ biến môi trường `--dart-define`:
  /// - `TLS_CERT_PINS`: `host1=primaryPin|backupPin,host2=pinC`
  /// - Hoặc `TLS_PRIMARY_PIN` + `TLS_BACKUP_PIN` gắn với host của `API_BASE_URL`
  /// - `REQUIRE_CERT_PINNING`: cưỡng chế fail-closed ngay cả ở bản debug/demo HTTPS
  /// - `DEMO_TLS_CA_PEM_B64`: Base64 của file PEM Demo Root CA cục bộ (chỉ nhận khi `!isReleaseMode`)
  factory CertificatePinConfig.fromEnvironment({
    String rawPins = const String.fromEnvironment('TLS_CERT_PINS'),
    String apiBaseUrl = const String.fromEnvironment('API_BASE_URL'),
    String primaryPin = const String.fromEnvironment('TLS_PRIMARY_PIN'),
    String backupPin = const String.fromEnvironment('TLS_BACKUP_PIN'),
    bool? requireCertPinning,
    String demoTlsCaPemBase64 = const String.fromEnvironment(
      'DEMO_TLS_CA_PEM_B64',
    ),
    bool enforceHttpsForRemoteHosts = true,
    bool allowPinnedSelfSigned = false,
    bool isReleaseMode = kReleaseMode,
    Set<String>? requiredPinHosts,
  }) {
    const envRequirePinning = bool.fromEnvironment(
      'REQUIRE_CERT_PINNING',
      defaultValue: false,
    );
    final effectiveRequirePinning = requireCertPinning ?? envRequirePinning;

    final map = <String, Set<String>>{};
    for (final entry in rawPins.split(',')) {
      final trimmed = entry.trim();
      if (trimmed.isEmpty) continue;
      final eqIndex = trimmed.indexOf('=');
      if (eqIndex <= 0 || eqIndex >= trimmed.length - 1) continue;
      final host = trimmed.substring(0, eqIndex).trim().toLowerCase();
      final pinsPart = trimmed.substring(eqIndex + 1).trim();
      final normalizedPins = pinsPart
          .split('|')
          .map(CertificatePinningService.normalizePinWithPrefix)
          .where((p) => p.isNotEmpty)
          .toSet();
      if (host.isNotEmpty && normalizedPins.isNotEmpty) {
        map.putIfAbsent(host, () => <String>{}).addAll(normalizedPins);
      }
    }

    String? apiHost;
    if (apiBaseUrl.trim().isNotEmpty) {
      final parsedApi = Uri.tryParse(apiBaseUrl.trim());
      if (parsedApi != null && parsedApi.host.trim().isNotEmpty) {
        apiHost = parsedApi.host.trim().toLowerCase();
      }
    }

    if (apiHost != null) {
      final directPins = <String>[primaryPin, backupPin]
          .map(CertificatePinningService.normalizePinWithPrefix)
          .where((p) => p.isNotEmpty)
          .toList();
      if (directPins.isNotEmpty) {
        map.putIfAbsent(apiHost, () => <String>{}).addAll(directPins);
      }
    }

    final resolvedRequiredHosts = <String>{
      ...?requiredPinHosts,
      if ((isReleaseMode || effectiveRequirePinning) && apiHost != null)
        apiHost,
    };

    String? resolvedDemoCaPem;
    if (!isReleaseMode && demoTlsCaPemBase64.trim().isNotEmpty) {
      try {
        resolvedDemoCaPem = utf8.decode(
          base64Decode(demoTlsCaPemBase64.trim()),
        );
      } catch (_) {
        resolvedDemoCaPem = null;
      }
    }

    return CertificatePinConfig(
      hostPins: map,
      enforceHttpsForRemoteHosts: enforceHttpsForRemoteHosts,
      allowPinnedSelfSigned: allowPinnedSelfSigned,
      isReleaseMode: isReleaseMode,
      requiredPinHosts: resolvedRequiredHosts,
      requirePinsForAllHttpsHosts: effectiveRequirePinning,
      trustedCaPem: resolvedDemoCaPem,
    );
  }

  /// Tìm tập pin đã chuẩn hóa (kèm prefix `spki:`/`cert:` nếu có) cho [host].
  List<ParsedCertificatePin> parsedPinsForHost(String host) {
    final rawSet = _rawPinEntriesForHost(host);
    if (rawSet.isEmpty) return const <ParsedCertificatePin>[];
    final result = <ParsedCertificatePin>[];
    for (final item in rawSet) {
      final parsed = CertificatePinningService.tryParsePin(item);
      if (parsed != null) {
        result.add(parsed);
      }
    }
    return List<ParsedCertificatePin>.unmodifiable(result);
  }

  Set<String> _rawPinEntriesForHost(String host) {
    final normalizedHost = host.trim().toLowerCase();
    if (normalizedHost.isEmpty) return const <String>{};

    final exact = hostPins[normalizedHost];
    if (exact != null && exact.isNotEmpty) {
      return exact;
    }

    for (final entry in hostPins.entries) {
      final pattern = entry.key.trim().toLowerCase();
      if (pattern.startsWith('*.')) {
        final suffix = pattern.substring(1); // `.domain.com`
        final bareDomain = pattern.substring(2);
        if (normalizedHost == bareDomain || normalizedHost.endsWith(suffix)) {
          return entry.value;
        }
      }
    }
    return const <String>{};
  }

  /// Tìm tập SHA-256 digest (Base64 44 ký tự) áp dụng cho [host].
  Set<String> pinsForHost(String host) =>
      parsedPinsForHost(host).map((p) => p.digestBase64).toSet();

  /// Trả về Primary Pin (Base64) của [host], hoặc `null` nếu chưa cấu hình.
  String? primaryPinForHost(String host) {
    final pins = parsedPinsForHost(host);
    return pins.isEmpty ? null : pins.first.digestBase64;
  }

  /// Trả về danh sách Backup Pin (Base64) của [host].
  List<String> backupPinsForHost(String host) {
    final pins = parsedPinsForHost(host);
    if (pins.length <= 1) return const <String>[];
    return pins.skip(1).map((p) => p.digestBase64).toList(growable: false);
  }

  bool hasPinsForHost(String host) => parsedPinsForHost(host).isNotEmpty;

  bool requiresPinForHost(String host) {
    final normalizedHost = host.trim().toLowerCase();
    if (normalizedHost.isEmpty) return isReleaseMode || requirePinsForAllHttpsHosts;
    if (requirePinsForAllHttpsHosts) return true;
    if (requiredPinHosts.contains(normalizedHost)) return true;
    for (final pattern in requiredPinHosts) {
      if (pattern.startsWith('*.')) {
        final suffix = pattern.substring(1);
        final bare = pattern.substring(2);
        if (normalizedHost == bare || normalizedHost.endsWith(suffix)) {
          return true;
        }
      }
    }
    return false;
  }

  bool isLocalDevHost(String host) =>
      !isReleaseMode && allowedCleartextHosts.contains(host.trim().toLowerCase());
}

/// Dịch vụ xác minh TLS & Ghim chứng chỉ SHA-256 chống tấn công MITM.
class CertificatePinningService {
  const CertificatePinningService({
    CertificatePinConfig? config,
  }) : _explicitConfig = config;

  final CertificatePinConfig? _explicitConfig;

  CertificatePinConfig get config => _explicitConfig ?? CertificatePinConfig();

  /// Phân tích và xác thực một chuỗi pin SHA-256 (Base64 32-byte hoặc Hex 64 ký tự).
  /// Từ chối các giá trị rác, độ dài khác 32 byte, hoặc toàn byte `0x00` / `0xFF`.
  static ParsedCertificatePin? tryParsePin(String raw) {
    var value = raw.trim();
    if (value.isEmpty) return null;

    var target = CertificatePinTarget.spkiOrCert;
    final lower = value.toLowerCase();
    if (lower.startsWith('spki:')) {
      target = CertificatePinTarget.spkiOnly;
      value = value.substring(5).trim();
    } else if (lower.startsWith('cert:')) {
      target = CertificatePinTarget.certOnly;
      value = value.substring(5).trim();
    }

    if (value.toLowerCase().startsWith('sha256/')) {
      value = value.substring(7).trim();
    }
    if (value.isEmpty) return null;

    final upperCheck = value.toUpperCase();
    if (upperCheck.contains('PLACEHOLDER') ||
        upperCheck.contains('SAMPLE') ||
        upperCheck.contains('TODO') ||
        upperCheck.contains('CHANGEME')) {
      return null;
    }

    Uint8List? decodedBytes;
    final compactHex = value.replaceAll(':', '').replaceAll(' ', '');
    if (compactHex.length == 64 &&
        RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(compactHex)) {
      decodedBytes = Uint8List(32);
      for (int i = 0; i < 32; i++) {
        decodedBytes[i] = int.parse(
          compactHex.substring(i * 2, i * 2 + 2),
          radix: 16,
        );
      }
    } else {
      try {
        final normalizedB64 = base64.normalize(value);
        final rawDecoded = base64Decode(normalizedB64);
        if (rawDecoded.length == 32) {
          decodedBytes = Uint8List.fromList(rawDecoded);
        }
      } catch (_) {
        decodedBytes = null;
      }
    }

    if (decodedBytes == null || decodedBytes.length != 32) {
      return null;
    }

    final allZeros = decodedBytes.every((b) => b == 0x00);
    final allOnes = decodedBytes.every((b) => b == 0xFF);
    if (allZeros || allOnes) {
      return null;
    }

    return ParsedCertificatePin(
      digestBase64: base64Encode(decodedBytes),
      target: target,
    );
  }

  /// Chuẩn hóa chuỗi pin về dạng Base64 44 ký tự (trả về `''` nếu không phải SHA-256 hợp lệ).
  static String normalizePin(String raw) =>
      tryParsePin(raw)?.digestBase64 ?? '';

  /// Chuẩn hóa chuỗi pin giữ lại tiền tố `spki:` hoặc `cert:` nếu người vận hành chỉ định rõ.
  static String normalizePinWithPrefix(String raw) {
    final parsed = tryParsePin(raw);
    if (parsed == null) return '';
    return switch (parsed.target) {
      CertificatePinTarget.spkiOnly => 'spki:${parsed.digestBase64}',
      CertificatePinTarget.certOnly => 'cert:${parsed.digestBase64}',
      CertificatePinTarget.spkiOrCert => parsed.digestBase64,
    };
  }

  static bool isUnverifiedSamplePin(String raw) {
    final normalized = normalizePin(raw);
    return normalized.isNotEmpty &&
        CertificatePinConfig.unverifiedPublicRootSamplePins.contains(
          normalized,
        );
  }

  /// Trích xuất khối ASN.1 DER `SubjectPublicKeyInfo` (SPKI) từ chứng chỉ X.509 DER
  /// theo chuẩn RFC 5280 Mục 4.1 để đồng bộ 1:1 với Android `network_security_config.xml`.
  /// Trả về `null` nếu dữ liệu đầu vào không phải cấu trúc X.509 ASN.1 DER hợp lệ.
  static Uint8List? extractSpkiDer(Uint8List certDer) {
    final outer = _readDerElement(certDer, 0, certDer.length);
    if (outer == null || outer.tag != 0x30) return null;

    final tbs = _readDerElement(certDer, outer.valueStart, outer.tlvEnd);
    if (tbs == null || tbs.tag != 0x30) return null;

    var cursor = tbs.valueStart;
    final tbsEnd = tbs.tlvEnd;

    // 1. Optional [0] EXPLICIT Version (tag 0xA0)
    final firstField = _readDerElement(certDer, cursor, tbsEnd);
    if (firstField == null) return null;
    if (firstField.tag == 0xA0) {
      cursor = firstField.tlvEnd;
    }

    // 2..6: serialNumber (0x02), signature (0x30), issuer (0x30),
    // validity (0x30), subject (0x30)
    const expectedTags = <int>[0x02, 0x30, 0x30, 0x30, 0x30];
    for (final expectedTag in expectedTags) {
      final elem = _readDerElement(certDer, cursor, tbsEnd);
      if (elem == null || elem.tag != expectedTag) return null;
      cursor = elem.tlvEnd;
    }

    // 7. subjectPublicKeyInfo (SEQUENCE 0x30)
    final spki = _readDerElement(certDer, cursor, tbsEnd);
    if (spki == null || spki.tag != 0x30) return null;

    return Uint8List.sublistView(certDer, spki.tlvStart, spki.tlvEnd);
  }

  static ({int tag, int tlvStart, int valueStart, int tlvEnd})? _readDerElement(
    Uint8List bytes,
    int offset,
    int limit,
  ) {
    if (offset < 0 || offset + 2 > limit || limit > bytes.length) return null;
    final tlvStart = offset;
    final tag = bytes[offset++];
    final firstLen = bytes[offset++];

    int length;
    if ((firstLen & 0x80) == 0) {
      length = firstLen;
    } else {
      final numBytes = firstLen & 0x7F;
      // DER cấm indefinite length (numBytes == 0); chứng chỉ X.509 không vượt 4 byte length.
      if (numBytes == 0 || numBytes > 4 || offset + numBytes > limit) {
        return null;
      }
      length = 0;
      for (int i = 0; i < numBytes; i++) {
        length = (length << 8) | bytes[offset++];
      }
    }

    final valueStart = offset;
    final tlvEnd = valueStart + length;
    if (length < 0 || tlvEnd > limit) return null;
    return (
      tag: tag,
      tlvStart: tlvStart,
      valueStart: valueStart,
      tlvEnd: tlvEnd,
    );
  }

  /// Tính SHA-256 đồng bộ (FIPS 180-4).
  static Uint8List sha256BytesSync(Uint8List data) {
    const List<int> k = <int>[
      0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
      0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
      0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
      0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
      0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
      0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
      0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
      0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ];

    int rotr(int x, int n) =>
        ((x >>> n) | ((x << (32 - n)) & 0xffffffff)) & 0xffffffff;

    final int bitLen = data.length * 8;
    final int paddedLen = ((data.length + 9 + 63) ~/ 64) * 64;
    final Uint8List padded = Uint8List(paddedLen);
    padded.setAll(0, data);
    padded[data.length] = 0x80;

    final ByteData bd = ByteData.sublistView(padded);
    final int highBits = (bitLen ~/ 0x100000000) & 0xffffffff;
    final int lowBits = bitLen & 0xffffffff;
    bd.setUint32(paddedLen - 8, highBits, Endian.big);
    bd.setUint32(paddedLen - 4, lowBits, Endian.big);

    int h0 = 0x6a09e667;
    int h1 = 0xbb67ae85;
    int h2 = 0x3c6ef372;
    int h3 = 0xa54ff53a;
    int h4 = 0x510e527f;
    int h5 = 0x9b05688c;
    int h6 = 0x1f83d9ab;
    int h7 = 0x5be0cd19;

    final Uint32List w = Uint32List(64);
    for (int offset = 0; offset < paddedLen; offset += 64) {
      for (int i = 0; i < 16; i++) {
        w[i] = bd.getUint32(offset + i * 4, Endian.big);
      }
      for (int i = 16; i < 64; i++) {
        final int s0 =
            rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
        final int s1 =
            rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
      }

      int a = h0, b = h1, c = h2, d = h3, e = h4, f = h5, g = h6, h = h7;
      for (int i = 0; i < 64; i++) {
        final int s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
        final int ch = (e & f) ^ ((~e & 0xffffffff) & g);
        final int temp1 = (h + s1 + ch + k[i] + w[i]) & 0xffffffff;
        final int s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
        final int maj = (a & b) ^ (a & c) ^ (b & c);
        final int temp2 = (s0 + maj) & 0xffffffff;

        h = g;
        g = f;
        f = e;
        e = (d + temp1) & 0xffffffff;
        d = c;
        c = b;
        b = a;
        a = (temp1 + temp2) & 0xffffffff;
      }

      h0 = (h0 + a) & 0xffffffff;
      h1 = (h1 + b) & 0xffffffff;
      h2 = (h2 + c) & 0xffffffff;
      h3 = (h3 + d) & 0xffffffff;
      h4 = (h4 + e) & 0xffffffff;
      h5 = (h5 + f) & 0xffffffff;
      h6 = (h6 + g) & 0xffffffff;
      h7 = (h7 + h) & 0xffffffff;
    }

    final Uint8List out = Uint8List(32);
    final ByteData outView = ByteData.sublistView(out);
    outView.setUint32(0, h0, Endian.big);
    outView.setUint32(4, h1, Endian.big);
    outView.setUint32(8, h2, Endian.big);
    outView.setUint32(12, h3, Endian.big);
    outView.setUint32(16, h4, Endian.big);
    outView.setUint32(20, h5, Endian.big);
    outView.setUint32(24, h6, Endian.big);
    outView.setUint32(28, h7, Endian.big);
    return out;
  }

  /// Trả về SHA-256 pin dạng Base64 của toàn bộ DER bytes được truyền vào.
  static String computePinBase64(Uint8List derBytes) =>
      base64Encode(sha256BytesSync(derBytes));

  /// Trả về SHA-256 SPKI pin dạng Base64 (chuẩn RFC 7469 & Android Network Security Config)
  /// từ chứng chỉ X.509 DER. Trả về `null` nếu [certDer] không phải X.509 ASN.1 hợp lệ.
  static String? computeSpkiPinBase64(Uint8List certDer) {
    final spki = extractSpkiDer(certDer);
    if (spki == null) return null;
    return base64Encode(sha256BytesSync(spki));
  }

  /// Trả về SHA-256 fingerprint dạng Hex viết hoa cách nhau bằng dấu `:`.
  static String computeFingerprintHex(Uint8List derBytes) {
    final digest = sha256BytesSync(derBytes);
    return digest
        .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
        .join(':');
  }

  /// So sánh chuỗi theo thời gian hằng (chống timing side-channel).
  static bool constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (int i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  /// Kiểm tra cấu hình pin cho [host] trước khi mở socket kết nối.
  ///
  /// Trong bản Release (`isReleaseMode == true`):
  /// - Từ chối các pin Root CA công cộng mẫu chưa xác minh (`UNVERIFIED_SAMPLE_PIN`).
  /// - Từ chối pin chỉ khớp toàn bộ chứng chỉ (`cert:...`) vì Release yêu cầu chuẩn
  ///   Leaf SPKI SHA-256 (`RELEASE_SPKI_PIN_REQUIRED`).
  /// - Khi [requirePin] hoặc host bắt buộc ghim: yêu cầu **ít nhất 2 SPKI pin hợp lệ
  ///   và khác nhau** (Primary Leaf SPKI + Backup Leaf SPKI) để chống tự khóa kết nối
  ///   khi xoay vòng khóa (`BACKUP_PIN_REQUIRED`).
  void assertHostPinConfigured(String host, {bool requirePin = false}) {
    final cfg = config;
    final mustHavePin = requirePin || cfg.requiresPinForHost(host);
    final configuredPins = cfg.parsedPinsForHost(host);

    if (mustHavePin && configuredPins.isEmpty) {
      throw CertificatePinningException(
        host,
        'Missing TLS certificate pin configuration for host "$host" (Fail-Closed). '
        'Provide verified primary and backup leaf SPKI pins via '
        '--dart-define=TLS_CERT_PINS=$host=<primary_spki>|<backup_spki>.',
        code: 'PIN_MISSING',
      );
    }

    if (cfg.isReleaseMode && configuredPins.isNotEmpty) {
      final distinctSpkiDigests = <String>{};
      for (final pin in configuredPins) {
        if (pin.target == CertificatePinTarget.certOnly) {
          throw CertificatePinningException(
            host,
            'Certificate-DER pin ("cert:...") is not permitted in release mode for "$host". '
            'Configure leaf SPKI SHA-256 pins.',
            code: 'RELEASE_SPKI_PIN_REQUIRED',
          );
        }
        if (CertificatePinConfig.unverifiedPublicRootSamplePins.contains(
          pin.digestBase64,
        )) {
          throw CertificatePinningException(
            host,
            'Unverified sample / public Root CA pin is prohibited for backend host "$host" in release mode.',
            code: 'UNVERIFIED_SAMPLE_PIN',
          );
        }
        distinctSpkiDigests.add(pin.digestBase64);
      }

      if (mustHavePin && distinctSpkiDigests.length < 2) {
        throw CertificatePinningException(
          host,
          'Release mode requires at least two distinct leaf SPKI SHA-256 pins '
          '(primary + backup) for host "$host" (found ${distinctSpkiDigests.length}).',
          code: 'BACKUP_PIN_REQUIRED',
        );
      }
    }
  }

  /// Kiểm tra URI có tuân thủ chính sách bảo mật đường truyền và cấu hình pin hay không.
  ///
  /// - Trong bản Release: CẤM tuyệt đối `http://` và `ws://` trên mọi host (kể cả loopback/LAN).
  /// - Trong bản Debug: chỉ cho phép `http://` và `ws://` tới host cục bộ trong `allowedCleartextHosts`.
  /// - Nếu [requirePin] hoặc host nằm trong `requiredPinHosts`: từ chối ngay nếu thiếu pin.
  void validateEndpointUri(Uri uri, {bool requirePin = false}) {
    final cfg = config;
    final scheme = uri.scheme.toLowerCase();
    final isSecure = scheme == 'https' || scheme == 'wss';

    if (!isSecure) {
      if (scheme != 'http' && scheme != 'ws') {
        throw InsecureTransportException(
          uri,
          'Unsupported or insecure transport scheme "$scheme" for "$uri". Use HTTPS/WSS.',
          code: 'UNSUPPORTED_SCHEME',
        );
      }
      if (cfg.isReleaseMode) {
        throw InsecureTransportException(
          uri,
          'Cleartext HTTP/WS transport ("$uri") is strictly prohibited in release builds.',
          code: 'RELEASE_CLEARTEXT_FORBIDDEN',
        );
      }
      if (!cfg.isLocalDevHost(uri.host) && cfg.enforceHttpsForRemoteHosts) {
        throw InsecureTransportException(
          uri,
          'Cleartext HTTP/WS transport is prohibited for remote host "${uri.host}". Use HTTPS/WSS.',
          code: 'REMOTE_CLEARTEXT_FORBIDDEN',
        );
      }
      return;
    }

    assertHostPinConfigured(uri.host, requirePin: requirePin);
  }

  /// Xác minh DER bytes của chứng chỉ máy chủ so với Primary/Backup Pin đã ghim cho [host].
  ///
  /// - Nếu thiếu pin và (`requirePin == true` hoặc `config.requiresPinForHost(host)`): trả về `false` (Fail-Closed).
  /// - Trong bản Release, nếu pin cấu hình là Root CA mẫu chưa xác minh: trả về `false` (Fail-Closed).
  /// - Hỗ trợ đồng bộ cả SPKI SHA-256 (chuẩn Android NSC / OpenSSL) và Certificate DER SHA-256.
  bool verifyCertificateDer(
    String host,
    Uint8List derBytes, {
    bool requirePin = false,
  }) {
    final cfg = config;
    final mustHavePin = requirePin || cfg.requiresPinForHost(host);
    final expectedPins = cfg.parsedPinsForHost(host);
    if (expectedPins.isEmpty) {
      return !mustHavePin;
    }

    final observedCertPin = computePinBase64(derBytes);
    final observedSpkiPin = computeSpkiPinBase64(derBytes);

    if (cfg.isReleaseMode) {
      final distinctDigests = <String>{};
      for (final pin in expectedPins) {
        if (pin.target == CertificatePinTarget.certOnly) {
          return false;
        }
        if (CertificatePinConfig.unverifiedPublicRootSamplePins.contains(
          pin.digestBase64,
        )) {
          return false;
        }
        distinctDigests.add(pin.digestBase64);
      }
      if (mustHavePin && distinctDigests.length < 2) {
        return false;
      }
      // Trong bản Release, chứng chỉ TLS thật bắt buộc trích xuất được ASN.1 SPKI
      // và chỉ đối chiếu theo Leaf SPKI SHA-256.
      if (observedSpkiPin == null) {
        return false;
      }
      var matchedReleaseSpki = false;
      for (final digest in distinctDigests) {
        if (constantTimeEquals(observedSpkiPin, digest)) {
          matchedReleaseSpki = true;
        }
      }
      return matchedReleaseSpki;
    }

    var matched = false;
    for (final pin in expectedPins) {
      switch (pin.target) {
        case CertificatePinTarget.spkiOnly:
          if (observedSpkiPin != null &&
              constantTimeEquals(observedSpkiPin, pin.digestBase64)) {
            matched = true;
          }
        case CertificatePinTarget.certOnly:
          if (constantTimeEquals(observedCertPin, pin.digestBase64)) {
            matched = true;
          }
        case CertificatePinTarget.spkiOrCert:
          if (observedSpkiPin != null &&
              constantTimeEquals(observedSpkiPin, pin.digestBase64)) {
            matched = true;
          }
          if (constantTimeEquals(observedCertPin, pin.digestBase64)) {
            matched = true;
          }
      }
    }
    return matched;
  }

  /// Xác minh chứng chỉ máy chủ và ném [CertificatePinningException] chi tiết nếu thất bại.
  void assertCertificateDerValid(
    String host,
    Uint8List derBytes, {
    bool requirePin = false,
  }) {
    assertHostPinConfigured(host, requirePin: requirePin);
    if (!verifyCertificateDer(host, derBytes, requirePin: requirePin)) {
      final observedCert = computePinBase64(derBytes);
      final observedSpki = computeSpkiPinBase64(derBytes);
      throw CertificatePinningException(
        host,
        'TLS certificate pin mismatch for host "$host". Possible MITM attack.',
        observedPin: observedCert,
        observedSpkiPin: observedSpki,
        code: 'PIN_MISMATCH',
      );
    }
  }
}
