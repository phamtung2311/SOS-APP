import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';

/// Dịch vụ tạo và kiểm chứng liên kết chia sẻ hành trình E2EE cho Web Guest
/// (`/track/<shareCode>#key=<base64url>`).
///
/// Theo chuẩn RFC 3986, phần URL fragment (`#key=...`) không bao giờ được
/// trình duyệt gửi lên Backend. Khóa 32-byte AES-256-GCM khớp 100% với
/// `webCryptoService.ts` trên `web-portal/`.
class JourneyShareLinkService {
  JourneyShareLinkService({
    String? webPortalBaseUrl,
    Random? random,
    AesGcm? aesGcm,
  })  : _webPortalBaseUrl = _normalizeBaseUrl(
          webPortalBaseUrl ?? defaultWebPortalBaseUrl,
        ),
        _random = random ?? Random.secure(),
        _aesGcm = aesGcm ?? AesGcm.with256bits();

  static const String defaultWebPortalBaseUrl = String.fromEnvironment(
    'WEB_PORTAL_URL',
    defaultValue: 'http://localhost:5173',
  );

  static const int keyLengthBytes = 32;
  static const int nonceLengthBytes = 12;
  static const int macLengthBytes = 16;

  final String _webPortalBaseUrl;
  final Random _random;
  final AesGcm _aesGcm;

  String get webPortalBaseUrl => _webPortalBaseUrl;

  static String _normalizeBaseUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return 'http://localhost:5173';
    return trimmed.replaceFirst(RegExp(r'/+$'), '');
  }

  /// Sinh khóa đối xứng AES-256 (32 bytes) bằng CSPRNG của hệ điều hành.
  Uint8List generateJourneyKeyBytes() {
    return Uint8List.fromList(
      List<int>.generate(keyLengthBytes, (_) => _random.nextInt(256)),
    );
  }

  /// Mã hóa khóa 32 bytes sang `base64url` không padding (khớp `webCryptoService.ts`).
  String encodeKeyBase64Url(Uint8List rawKeyBytes) {
    if (rawKeyBytes.length != keyLengthBytes) {
      throw ArgumentError(
        'Journey AES-256 key must be exactly $keyLengthBytes bytes '
        '(got ${rawKeyBytes.length}).',
      );
    }
    return base64UrlEncode(rawKeyBytes).replaceAll('=', '');
  }

  /// Giải mã khóa `base64url` thành mảng 32 bytes (Fail-Closed nếu sai độ dài).
  Uint8List decodeKeyBase64Url(String base64UrlKey) {
    final clean = base64UrlKey.trim();
    if (clean.isEmpty) {
      throw const FormatException('Empty base64url journey key.');
    }
    final normalized = base64Url.normalize(clean);
    final bytes = Uint8List.fromList(base64Url.decode(normalized));
    if (bytes.length != keyLengthBytes) {
      throw FormatException(
        'Invalid journey key length: expected $keyLengthBytes bytes, got ${bytes.length}.',
      );
    }
    return bytes;
  }

  /// Trích xuất 32 bytes nguyên thủy từ [SecretKey] của phiên hành trình.
  Future<Uint8List> extractRawKeyBytes(SecretKey journeyKey) async {
    final bytes = Uint8List.fromList(await journeyKey.extractBytes());
    if (bytes.length != keyLengthBytes) {
      throw FormatException(
        'Invalid SecretKey length: expected $keyLengthBytes bytes, got ${bytes.length}.',
      );
    }
    return bytes;
  }

  /// Lắp ráp liên kết theo dõi E2EE chuẩn: `<WEB_PORTAL_URL>/track/<shareCode>#key=<base64url>`.
  String buildGuestShareUrl({
    required String shareCode,
    required Uint8List rawKeyBytes,
    String? webPortalBaseUrl,
  }) {
    final cleanCode = shareCode.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(cleanCode)) {
      throw ArgumentError('shareCode must be a 6-digit numeric string.');
    }
    final base = webPortalBaseUrl != null
        ? _normalizeBaseUrl(webPortalBaseUrl)
        : _webPortalBaseUrl;
    final keyParam = encodeKeyBase64Url(rawKeyBytes);
    return '$base/track/$cleanCode#key=$keyParam';
  }

  /// Lắp ráp liên kết theo dõi E2EE trực tiếp từ [SecretKey] của phiên hành trình.
  Future<String> buildGuestShareUrlFromSecretKey({
    required String shareCode,
    required SecretKey journeyKey,
    String? webPortalBaseUrl,
  }) async {
    final rawKeyBytes = await extractRawKeyBytes(journeyKey);
    return buildGuestShareUrl(
      shareCode: shareCode,
      rawKeyBytes: rawKeyBytes,
      webPortalBaseUrl: webPortalBaseUrl,
    );
  }

  /// Mã hóa payload JSON sang đúng wire format `Base64(nonce[12] || mac[16] || ciphertext[N])`
  /// tương thích 100% với `webCryptoService.ts` (`crypto.subtle.decrypt`).
  Future<String> encryptJsonForGuest({
    required Object jsonValue,
    required Uint8List rawKeyBytes,
  }) async {
    if (rawKeyBytes.length != keyLengthBytes) {
      throw ArgumentError('AES-256 key must be exactly $keyLengthBytes bytes.');
    }
    final nonce = Uint8List.fromList(
      List<int>.generate(nonceLengthBytes, (_) => _random.nextInt(256)),
    );
    final plaintext = utf8.encode(jsonEncode(jsonValue));
    final secretBox = await _aesGcm.encrypt(
      plaintext,
      secretKey: SecretKey(rawKeyBytes),
      nonce: nonce,
    );
    final payload = EncryptedPayload(
      ciphertext: Uint8List.fromList(secretBox.cipherText),
      nonce: Uint8List.fromList(secretBox.nonce),
      mac: Uint8List.fromList(secretBox.mac.bytes),
    );
    return base64Encode(payload.toTransportBytes());
  }

  /// Giải mã lại payload wire format (Fail-Closed: ném lỗi nếu sai khóa hoặc bị sửa byte).
  Future<Object?> decryptJsonForGuest({
    required String transportBase64,
    required Uint8List rawKeyBytes,
  }) async {
    if (rawKeyBytes.length != keyLengthBytes) {
      throw ArgumentError('AES-256 key must be exactly $keyLengthBytes bytes.');
    }
    final transport = Uint8List.fromList(base64Decode(transportBase64));
    final parsed = EncryptedPayload.fromTransportBytes(transport);
    final secretBox = SecretBox(
      parsed.ciphertext,
      nonce: parsed.nonce,
      mac: Mac(parsed.mac),
    );
    final clearBytes = await _aesGcm.decrypt(
      secretBox,
      secretKey: SecretKey(rawKeyBytes),
    );
    return jsonDecode(utf8.decode(clearBytes));
  }
}
