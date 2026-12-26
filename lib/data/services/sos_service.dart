import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:sos_safe_family/data/models/encrypted_sos_payload.dart';
import 'package:sos_safe_family/data/models/sos_event.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/replay_guard.dart';

/// Dịch vụ đóng gói & mã hóa sự kiện SOS khẩn cấp.
///
/// Luồng: `SosEvent` → JSON → AES-256-GCM (nonce ngẫu nhiên 12 byte + MAC
/// 128 bit) → base64. Toạ độ gốc không bao giờ tồn tại trong payload gửi đi.
class SosService {
  SosService({CryptoService? cryptoService, ReplayGuard? replayGuard})
    : _crypto = cryptoService ?? CryptoService(),
      _replayGuard = replayGuard ?? ReplayGuard();

  final CryptoService _crypto;

  /// Bộ nhớ chống phát lại dùng chung cho mọi gói tin đến.
  final ReplayGuard _replayGuard;

  /// Bộ nhớ chống phát lại (để lớp trên có thể theo dõi / reset nếu cần).
  ReplayGuard get replayGuard => _replayGuard;

  /// Mã hóa toàn bộ sự kiện SOS (tùy chọn đính kèm bản ghi âm khẩn cấp E2EE).
  ///
  /// [key] là khóa phiên 32 byte đã thỏa thuận qua ECDH X25519.
  Future<EncryptedSosPayload> encryptEvent({
    required SosEvent event,
    required Uint8List key,
    Uint8List? audioBytes,
    int? audioDurationSec,
    String audioMimeType = 'audio/mp4',
  }) async {
    final secretKey = SecretKey(key);
    final effectiveEvent = (audioBytes != null && audioBytes.isNotEmpty)
        ? event.copyWith(
            hasAudio: true,
            audioDurationSec: audioDurationSec ?? event.audioDurationSec ?? 15,
            audioMimeType: audioMimeType,
          )
        : event;

    // 1) Mã hóa toàn bộ payload sự kiện.
    final encryptedEvent = await _crypto.encryptTextMessage(
      jsonEncode(effectiveEvent.toJson()),
      key,
    );

    // 2) Mã hóa riêng cặp toạ độ bằng API chuyên dụng.
    final encryptedLocation = await _crypto.encryptLocationPayload(
      lat: effectiveEvent.lat,
      lng: effectiveEvent.lng,
      key: secretKey,
    );

    // 3) Mã hóa bản ghi âm SOS bằng AES-256-GCM nếu có.
    String? encryptedAudio;
    if (audioBytes != null && audioBytes.isNotEmpty) {
      final encAudio = await _crypto.encryptMediaBytes(audioBytes, key);
      encryptedAudio = base64Encode(encAudio.toTransportBytes());
    }

    return EncryptedSosPayload(
      event: effectiveEvent,
      // Định dạng vận chuyển: nonce(12) || mac(16) || ciphertext — giống
      // `encryptLocationPayload`, để bên nhận có thể giải mã độc lập.
      encryptedEvent: base64Encode(encryptedEvent.toTransportBytes()),
      encryptedLocation: encryptedLocation,
      encryptedAudio: encryptedAudio,
      audioDurationSec: effectiveEvent.audioDurationSec,
      audioMimeType: effectiveEvent.audioMimeType,
      sentAt: DateTime.now(),
    );
  }

  /// Giải mã bản ghi âm đính kèm SOS bằng khóa phiên E2EE.
  Future<Uint8List> decryptSosAudio({
    required String encryptedAudioBase64,
    required Uint8List key,
  }) async {
    final wire = EncryptedPayload.fromTransportBytes(
      base64Decode(encryptedAudioBase64),
    );
    return _crypto.decryptMediaBytes(wire, key);
  }

  /// Xử lý một gói tin SOS **đến** — điểm kiểm soát chống tấn công.
  ///
  /// Thứ tự kiểm tra là **cố ý** sắp xếp theo chi phí tăng dần:
  ///
  ///  1. **[ReplayGuard.evaluate]** — kiểm tra Nonce Registry và thời hạn
  ///     *trước khi giải mã*. Nếu gói tin bị phát lại (nonce trùng) hoặc quá
  ///     hạn, hàm ném [ReplayAttackException] **ngay lập tức** — không tốn
  ///     công giải mã, vừa chặn spam vừa bảo vệ CPU.
  ///  2. **Giải mã AES-256-GCM** — AEAD tự kiểm tra MAC; gói tin bị can thiệp
  ///     sẽ ném `SecretBoxAuthenticationError`.
  ///  3. **Đối chiếu timestamp** trong ciphertext đã xác thực với thời điểm
  ///     nhận, để chặn trường hợp `sentAt` trên wire bị kẻ tấn công sửa.
  ///
  /// Trả về [SosEvent] đã giải mã khi gói tin hợp lệ.
  Future<SosEvent> handleIncomingSos({
    required EncryptedSosPayload encryptedPayload,
    required SecretKey sharedKey,
    DateTime? receiveTime,
    String? fallbackSosId,
    String? fallbackSenderUid,
    String? fallbackSenderName,
    String? fallbackTriggerSource,
    DateTime? fallbackTimestamp,
  }) async {
    final DateTime now = receiveTime ?? DateTime.now();

    // (1) Chống phát lại — trước khi giải mã.
    final verdict = _replayGuard.checkFreshness(encryptedPayload, now: now);
    if (verdict != ReplayVerdict.accepted) {
      throw ReplayAttackException(verdict);
    }

    // (2) Giải mã payload sự kiện — AEAD kiểm tra MAC.
    final EncryptedPayload wire = EncryptedPayload.fromTransportBytes(
      base64Decode(encryptedPayload.encryptedEvent),
    );
    final Uint8List keyBytes = Uint8List.fromList(
      await sharedKey.extractBytes(),
    );
    final String plaintext = await _crypto.decryptTextMessage(wire, keyBytes);
    final Object? decoded = jsonDecode(plaintext);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Decoded SOS payload is not a JSON object.');
    }
    SosEvent event = SosEvent.fromJson(decoded);

    // Giải mã vị trí trước để thu thập cả triggerSource trong location ciphertext (nếu có).
    Map<String, dynamic> location = const <String, dynamic>{};
    final encLoc = encryptedPayload.encryptedLocation.trim();
    if (encLoc.isNotEmpty && encLoc != 'E2EE_LOCATION_UNAVAILABLE') {
      location = await _crypto.decryptLocationPayload(
        encryptedBase64: encLoc,
        key: sharedKey,
      );
    }

    final decodedSource =
        (decoded['triggerSource'] ?? decoded['trigger_source'])
            ?.toString()
            .trim();
    final decodedType = decoded['type']?.toString().trim().toLowerCase();
    final locationSource =
        (location['triggerSource'] ?? location['trigger_source'])
            ?.toString()
            .trim();
    final cleanFallbackSource = (fallbackTriggerSource ?? '').trim();

    // Ưu tiên nguồn sự kiện có cấu trúc từ server envelope khi là watchdog/duress,
    // sau đó lấy từ ciphertext sự kiện hoặc vị trí.
    final String? effectiveTriggerSource =
        (cleanFallbackSource == 'dead_man_switch' ||
            cleanFallbackSource == 'duress_pin')
        ? cleanFallbackSource
        : (decodedSource != null && decodedSource.isNotEmpty)
        ? decodedSource
        : (decodedType == 'dead_man_switch'
              ? 'dead_man_switch'
              : (locationSource != null && locationSource.isNotEmpty)
              ? locationSource
              : (cleanFallbackSource.isNotEmpty ? cleanFallbackSource : null));

    final isServerWatchdogSource =
        effectiveTriggerSource == 'dead_man_switch' ||
        effectiveTriggerSource == 'duress_pin';

    // (3) Đối chiếu timestamp đã xác thực.
    // Với SOS từ Server Watchdog (Dead Man's Switch / Duress), ciphertext được mã hóa
    // sẵn từ lúc bật hẹn giờ (có thể 15 phút – 24 giờ trước), nên đối chiếu độ tươi
    // theo mốc kích hoạt của máy chủ (`fallbackTimestamp`) nếu có.
    final DateTime freshnessTimestamp =
        (isServerWatchdogSource && fallbackTimestamp != null)
        ? fallbackTimestamp
        : event.timestamp;
    if (now.difference(freshnessTimestamp) > _replayGuard.maxAge ||
        freshnessTimestamp.difference(now) > _replayGuard.maxClockSkew) {
      throw const ReplayAttackException(ReplayVerdict.expired);
    }

    _replayGuard.commit(encryptedPayload.nonceBase64, now: now);

    final cleanFallbackSosId = (fallbackSosId ?? '').trim();
    final cleanFallbackUid = (fallbackSenderUid ?? '').trim();
    final cleanFallbackName = (fallbackSenderName ?? '').trim();

    final effectiveSosId = event.sosId.trim().isNotEmpty
        ? event.sosId.trim()
        : cleanFallbackSosId;
    final effectiveSenderUid = (event.senderUid ?? '').trim().isNotEmpty
        ? event.senderUid!.trim()
        : (cleanFallbackUid.isNotEmpty ? cleanFallbackUid : null);
    final effectiveSenderName = event.senderName.trim().isNotEmpty
        ? event.senderName.trim()
        : cleanFallbackName;
    final effectiveTimestamp =
        (isServerWatchdogSource && fallbackTimestamp != null)
        ? fallbackTimestamp
        : (event.timestamp.millisecondsSinceEpoch > 0
              ? event.timestamp
              : (fallbackTimestamp ?? now));

    return event.copyWith(
      sosId: effectiveSosId,
      senderUid: effectiveSenderUid,
      senderName: effectiveSenderName,
      triggerSource: effectiveTriggerSource,
      timestamp: effectiveTimestamp,
      lat: (location['lat'] as num?)?.toDouble() ?? event.lat,
      lng: (location['lng'] as num?)?.toDouble() ?? event.lng,
    );
  }

  /// Nhận & xác thực một gói tin SOS đến từ máy chủ / thành viên khác.
  ///
  /// Phiên bản gọn gàng dựa trên [handleIncomingSos], nhận trực tiếp hai
  /// chuỗi ciphertext từ dạng wire thay vì đối tượng [EncryptedSosPayload].
  Future<SosEvent> receiveSos({
    required String encryptedEventBase64,
    required String encryptedLocationBase64,
    required Uint8List key,
    DateTime? now,
  }) async {
    return handleIncomingSos(
      encryptedPayload: EncryptedSosPayload(
        event: SosEvent.fromJson(const <String, dynamic>{}),
        encryptedEvent: encryptedEventBase64,
        encryptedLocation: encryptedLocationBase64,
        // `sentAt` không nằm trong ciphertext — dùng thời điểm nhận như
        // mốc tham chiếu; bước (3) của `handleIncomingSos` sẽ đối chiếu
        // timestamp đã xác thực bên trong payload.
        sentAt: now,
      ),
      sharedKey: SecretKey(key),
      receiveTime: now,
    );
  }
}
