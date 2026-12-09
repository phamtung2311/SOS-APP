import 'dart:convert';
import 'dart:typed_data';

/// Lỗi bảo mật khi chứng chỉ TLS máy chủ không khớp danh sách ghim (Certificate Pinning).
class CertificatePinningException implements Exception {
  const CertificatePinningException(this.host, this.message, {this.observedPin});

  final String host;
  final String message;
  final String? observedPin;

  @override
  String toString() =>
      'CertificatePinningException(host: $host, message: $message, observedPin: $observedPin)';
}

/// Lỗi bảo mật khi ứng dụng cố kết nối HTTP không mã hóa tới máy chủ từ xa.
class InsecureTransportException implements Exception {
  const InsecureTransportException(this.uri, this.message);

  final Uri uri;
  final String message;

  @override
  String toString() => 'InsecureTransportException(uri: $uri, message: $message)';
}

/// Cấu hình Ghim Chứng Chỉ (TLS Certificate Pinning) cho tầng ứng dụng.
class CertificatePinConfig {
  const CertificatePinConfig({
    this.hostPins = const <String, Set<String>>{},
    this.allowedCleartextHosts = defaultLocalDevHosts,
    this.enforceHttpsForRemoteHosts = true,
    this.allowPinnedSelfSigned = false,
  });

  /// Các host cục bộ được phép dùng HTTP trong môi trường dev/demo (adb reverse, emulator, LAN).
  static const Set<String> defaultLocalDevHosts = <String>{
    '127.0.0.1',
    'localhost',
    '10.0.2.2',
    '192.168.0.102',
  };

  /// Bản đồ `host -> tập SHA-256 pin (Base64 hoặc Hex đã chuẩn hóa)`.
  /// Hỗ trợ wildcard dạng `*.domain.com`.
  final Map<String, Set<String>> hostPins;

  /// Danh sách host nội bộ được phép dùng HTTP khi phát triển cục bộ.
  final Set<String> allowedCleartextHosts;

  /// Bắt buộc HTTPS đối với mọi host không nằm trong [allowedCleartextHosts].
  final bool enforceHttpsForRemoteHosts;

  /// Cho phép chấp nhận chứng chỉ self-signed trong môi trường lab/demo *chỉ khi*
  /// SHA-256 của chứng chỉ đó khớp chính xác với pin đã khai báo.
  final bool allowPinnedSelfSigned;

  /// Nạp cấu hình pin từ chuỗi `--dart-define=TLS_CERT_PINS=...`.
  ///
  /// Định dạng: `host1=pinA|pinB,host2=pinC` (pin có thể là Base64 44 ký tự hoặc Hex 64 ký tự).
  factory CertificatePinConfig.fromEnvironment({
    String rawPins = const String.fromEnvironment('TLS_CERT_PINS'),
    bool enforceHttpsForRemoteHosts = true,
    bool allowPinnedSelfSigned = false,
  }) {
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
          .map(CertificatePinningService.normalizePin)
          .where((p) => p.isNotEmpty)
          .toSet();
      if (host.isNotEmpty && normalizedPins.isNotEmpty) {
        map.putIfAbsent(host, () => <String>{}).addAll(normalizedPins);
      }
    }
    return CertificatePinConfig(
      hostPins: map,
      enforceHttpsForRemoteHosts: enforceHttpsForRemoteHosts,
      allowPinnedSelfSigned: allowPinnedSelfSigned,
    );
  }

  /// Tìm tập pin áp dụng cho [host] (khớp chính xác hoặc wildcard `*.domain`).
  Set<String> pinsForHost(String host) {
    final normalizedHost = host.trim().toLowerCase();
    if (normalizedHost.isEmpty) return const <String>{};

    final exact = hostPins[normalizedHost];
    if (exact != null && exact.isNotEmpty) {
      return exact.map(CertificatePinningService.normalizePin).toSet();
    }

    for (final entry in hostPins.entries) {
      final pattern = entry.key.trim().toLowerCase();
      if (pattern.startsWith('*.')) {
        final suffix = pattern.substring(1); // `.domain.com`
        final bareDomain = pattern.substring(2);
        if (normalizedHost == bareDomain || normalizedHost.endsWith(suffix)) {
          return entry.value.map(CertificatePinningService.normalizePin).toSet();
        }
      }
    }
    return const <String>{};
  }

  bool hasPinsForHost(String host) => pinsForHost(host).isNotEmpty;

  bool isLocalDevHost(String host) =>
      allowedCleartextHosts.contains(host.trim().toLowerCase());
}

/// Dịch vụ xác minh TLS & Ghim chứng chỉ SHA-256 chống tấn công MITM.
class CertificatePinningService {
  const CertificatePinningService({
    this.config = const CertificatePinConfig(),
  });

  final CertificatePinConfig config;

  /// Chuẩn hóa chuỗi pin về dạng Base64 (loại bỏ prefix `sha256/`, dấu `:`, khoảng trắng).
  static String normalizePin(String raw) {
    var value = raw.trim();
    if (value.toLowerCase().startsWith('sha256/')) {
      value = value.substring(7).trim();
    }
    if (value.isEmpty) return '';

    // Nếu là chuỗi hex 64 ký tự (có thể kèm dấu ':') -> chuyển sang Base64 để thống nhất.
    final compactHex = value.replaceAll(':', '').replaceAll(' ', '');
    if (compactHex.length == 64 && RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(compactHex)) {
      final bytes = Uint8List(32);
      for (int i = 0; i < 32; i++) {
        bytes[i] = int.parse(compactHex.substring(i * 2, i * 2 + 2), radix: 16);
      }
      return base64Encode(bytes);
    }
    return value;
  }

  /// Tính SHA-256 đồng bộ (FIPS 180-4) trên DER bytes của chứng chỉ X.509.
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

    int rotr(int x, int n) => ((x >>> n) | ((x << (32 - n)) & 0xffffffff)) & 0xffffffff;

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
        final int s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
        final int s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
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

  /// Trả về SHA-256 pin dạng Base64 của chứng chỉ X.509 (DER bytes).
  static String computePinBase64(Uint8List derBytes) =>
      base64Encode(sha256BytesSync(derBytes));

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

  /// Kiểm tra URI có tuân thủ chính sách bảo mật đường truyền hay không.
  ///
  /// Ném [InsecureTransportException] nếu gọi `http://` ra host bên ngoài
  /// khi [CertificatePinConfig.enforceHttpsForRemoteHosts] được bật.
  void validateEndpointUri(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'https' || scheme == 'wss') return;
    if (config.isLocalDevHost(uri.host)) return;
    if (config.enforceHttpsForRemoteHosts) {
      throw InsecureTransportException(
        uri,
        'Cleartext HTTP/WS transport is prohibited for remote host "${uri.host}". Use HTTPS/WSS.',
      );
    }
  }

  /// Xác minh DER bytes của chứng chỉ máy chủ so với pin đã ghim cho [host].
  ///
  /// - Nếu [host] không khai báo pin: trả về `true` (dùng xác thực chuỗi CA mặc định của OS).
  /// - Nếu [host] có pin: chỉ trả về `true` khi SHA-256 Base64 của chứng chỉ khớp đúng một pin.
  bool verifyCertificateDer(String host, Uint8List derBytes) {
    final expectedPins = config.pinsForHost(host);
    if (expectedPins.isEmpty) return true;
    final observedPin = computePinBase64(derBytes);
    for (final pin in expectedPins) {
      if (constantTimeEquals(observedPin, pin)) {
        return true;
      }
    }
    return false;
  }

  /// Xác minh chứng chỉ và ném [CertificatePinningException] nếu không khớp.
  void assertCertificateDerValid(String host, Uint8List derBytes) {
    if (!verifyCertificateDer(host, derBytes)) {
      final observed = computePinBase64(derBytes);
      throw CertificatePinningException(
        host,
        'TLS certificate pin mismatch for host "$host". Possible MITM attack.',
        observedPin: observed,
      );
    }
  }
}
