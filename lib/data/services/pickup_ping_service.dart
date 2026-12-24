import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';

/// Kết quả gửi tín hiệu kín đáo **"Đón con với" (R4.1)**.
///
/// Dù mạng lỗi (`pingSent == false`, `offlineFallback == true`), cuộc gọi giả
/// vẫn phải mở đúng hẹn để con luôn có cớ rời khỏi tình huống khó chịu.
@immutable
class PickupPingResult {
  const PickupPingResult({
    required this.pingSent,
    required this.offlineFallback,
    required this.callerLabel,
    required this.encryptedLocation,
    this.encryptedNote,
    this.errorMessage,
  });

  final bool pingSent;
  final bool offlineFallback;
  final String callerLabel;
  final String encryptedLocation;
  final String? encryptedNote;
  final String? errorMessage;
}

typedef PickupParentKeyWrapper = Future<Map<String, String>> Function(
  Uint8List rawKey,
);

/// Dịch vụ gửi yêu cầu **"Đón con với" (R4.1)** mã hóa E2EE cho phụ huynh.
class PickupPingService {
  PickupPingService({
    required this.apiProvider,
    CryptoService? cryptoService,
    this.wrapKeyForParents,
    DateTime Function()? clock,
  })  : _crypto = cryptoService ?? CryptoService(),
        _clock = clock ?? DateTime.now;

  final BackendApiClient? Function() apiProvider;
  final CryptoService _crypto;
  PickupParentKeyWrapper? wrapKeyForParents;
  final DateTime Function() _clock;

  Uint8List _generateSessionKey32() {
    final rng = Random.secure();
    return Uint8List.fromList(List<int>.generate(32, (_) => rng.nextInt(256)));
  }

  /// Mã hóa vị trí + ghi chú tùy chọn và gửi tới `POST /api/families/:familyId/pickup-ping`.
  /// Nếu mất mạng hoặc lỗi backend, tự fallback êm để cuộc gọi giả vẫn chạy.
  Future<PickupPingResult> sendPickupPing({
    required String? familyId,
    required double lat,
    required double lng,
    double? accuracy,
    required String callerLabel,
    String? note,
  }) async {
    final cleanLabel =
        callerLabel.trim().isEmpty ? 'Mẹ' : callerLabel.trim();
    final rawKey = _generateSessionKey32();
    final secretKey = SecretKey(rawKey);
    final nowIso = _clock().toUtc().toIso8601String();

    final encryptedLocation = await _crypto.encryptLocationPayload(
      lat: lat,
      lng: lng,
      key: secretKey,
      extra: <String, dynamic>{
        'accuracy': ?accuracy,
        'timestamp': nowIso,
        'type': 'pickup_request',
      },
    );

    String? encryptedNote;
    final cleanNote = note?.trim() ?? '';
    if (cleanNote.isNotEmpty) {
      final enc = await _crypto.encryptTextMessage(
        jsonEncode(<String, dynamic>{
          'note': cleanNote,
          'callerLabel': cleanLabel,
          'timestamp': nowIso,
        }),
        rawKey,
      );
      encryptedNote = base64Encode(enc.toTransportBytes());
    }

    final recipientKeys =
        await wrapKeyForParents?.call(rawKey) ?? const <String, String>{};

    final api = apiProvider();
    final cleanFamilyId = familyId?.trim() ?? '';
    if (api == null || cleanFamilyId.isEmpty) {
      return PickupPingResult(
        pingSent: false,
        offlineFallback: true,
        callerLabel: cleanLabel,
        encryptedLocation: encryptedLocation,
        encryptedNote: encryptedNote,
        errorMessage: 'offline_or_no_family',
      );
    }

    try {
      await api.post('/api/families/$cleanFamilyId/pickup-ping', <String, dynamic>{
        'encryptedLocation': encryptedLocation,
        'encryptedNote': ?encryptedNote,
        if (recipientKeys.isNotEmpty) 'recipientKeys': recipientKeys,
        'callerLabel': cleanLabel,
      });
      return PickupPingResult(
        pingSent: true,
        offlineFallback: false,
        callerLabel: cleanLabel,
        encryptedLocation: encryptedLocation,
        encryptedNote: encryptedNote,
      );
    } catch (e) {
      debugPrint('[PickupPingService] offline/network fallback: $e');
      return PickupPingResult(
        pingSent: false,
        offlineFallback: true,
        callerLabel: cleanLabel,
        encryptedLocation: encryptedLocation,
        encryptedNote: encryptedNote,
        errorMessage: e.toString(),
      );
    }
  }
}
