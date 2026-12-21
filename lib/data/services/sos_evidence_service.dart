import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/native_security_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';

/// Một mắt xích bằng chứng SOS trong sổ cái Append-Only (`sos_evidence_ledger`).
///
/// Tuân thủ bất biến Zero-Knowledge: chỉ chứa `payloadHash` (SHA-256 của ciphertext),
/// chuỗi băm `prevHash` -> `entryHash`, chữ ký số ECDSA P-256 (IEEE P1363 raw 64 bytes Base64),
/// và snapshot khóa công khai SPKI tại thời điểm ký.
class SosEvidenceEntry {
  const SosEvidenceEntry({
    this.id = '',
    required this.sosId,
    required this.seq,
    required this.eventType,
    required this.senderUid,
    required this.deviceId,
    required this.capturedAt,
    required this.payloadHash,
    required this.prevHash,
    required this.entryHash,
    required this.signature,
    this.signerType = 'device_keystore',
    required this.signingPublicKeySpki,
    required this.signingKeyFingerprint,
    this.createdAt,
  });

  final String id;
  final String sosId;
  final int seq;
  final String eventType;
  final String senderUid;
  final String deviceId;
  final String capturedAt;
  final String payloadHash;
  final String prevHash;
  final String entryHash;
  final String signature;
  final String signerType;
  final String signingPublicKeySpki;
  final String signingKeyFingerprint;
  final String? createdAt;

  Map<String, dynamic> toJson() => <String, dynamic>{
        if (id.isNotEmpty) 'id': id,
        'sosId': sosId,
        'seq': seq,
        'eventType': eventType,
        'senderUid': senderUid,
        'deviceId': deviceId,
        'capturedAt': capturedAt,
        'payloadHash': payloadHash,
        'prevHash': prevHash,
        'entryHash': entryHash,
        'signature': signature,
        'signerType': signerType,
        'signingPublicKeySpki': signingPublicKeySpki,
        'signingKeyFingerprint': signingKeyFingerprint,
        if (createdAt != null) 'createdAt': createdAt,
      };

  factory SosEvidenceEntry.fromJson(Map<String, dynamic> json) {
    return SosEvidenceEntry(
      id: (json['id'] ?? '').toString(),
      sosId: (json['sosId'] ?? json['sos_id'] ?? '').toString(),
      seq: (json['seq'] as num?)?.toInt() ?? 0,
      eventType: (json['eventType'] ?? json['event_type'] ?? '').toString(),
      senderUid: (json['senderUid'] ?? json['sender_uid'] ?? '').toString(),
      deviceId: (json['deviceId'] ?? json['device_id'] ?? '').toString(),
      capturedAt: (json['capturedAt'] ?? json['captured_at'] ?? '').toString(),
      payloadHash: (json['payloadHash'] ?? json['payload_hash'] ?? '').toString(),
      prevHash: (json['prevHash'] ?? json['prev_hash'] ?? '').toString(),
      entryHash: (json['entryHash'] ?? json['entry_hash'] ?? '').toString(),
      signature: (json['signature'] ?? '').toString(),
      signerType:
          (json['signerType'] ?? json['signer_type'] ?? 'device_keystore')
              .toString(),
      signingPublicKeySpki:
          (json['signingPublicKeySpki'] ?? json['signing_public_key_spki'] ?? '')
              .toString(),
      signingKeyFingerprint: (json['signingKeyFingerprint'] ??
              json['signing_key_fingerprint'] ??
              '')
          .toString(),
      createdAt: (json['createdAt'] ?? json['created_at'])?.toString(),
    );
  }
}

/// Kết quả kiểm chứng chi tiết từng mắt xích bằng chứng SOS.
class EvidenceEntryCheckResult {
  const EvidenceEntryCheckResult({
    required this.entry,
    required this.seqValid,
    required this.prevHashValid,
    required this.hashValid,
    required this.signatureValid,
    required this.ciphertextBindingChecked,
    required this.ciphertextBindingValid,
    this.reason,
  });

  final SosEvidenceEntry entry;
  final bool seqValid;
  final bool prevHashValid;
  final bool hashValid;
  final bool signatureValid;
  final bool ciphertextBindingChecked;
  final bool ciphertextBindingValid;
  final String? reason;

  bool get valid =>
      seqValid &&
      prevHashValid &&
      hashValid &&
      signatureValid &&
      (!ciphertextBindingChecked || ciphertextBindingValid);
}

/// Báo cáo kết quả kiểm chứng toàn vẹn 2 tầng cho một phiên SOS.
class EvidenceVerificationReport {
  const EvidenceVerificationReport({
    required this.sosId,
    required this.valid,
    required this.totalEntries,
    required this.entries,
    this.brokenAtSeq,
    this.reason,
    this.ciphertextBindingChecked = false,
    this.ciphertextBindingValid = true,
    this.errorMessage,
  });

  final String sosId;
  final bool valid;
  final int totalEntries;
  final List<EvidenceEntryCheckResult> entries;
  final int? brokenAtSeq;
  final String? reason;
  final bool ciphertextBindingChecked;
  final bool ciphertextBindingValid;
  final String? errorMessage;

  bool get hasEvidence => totalEntries > 0;
}

class _ChainHeadState {
  _ChainHeadState({
    required this.lastSeq,
    required this.lastEntryHash,
    this.encryptedEvent = '',
    this.encryptedLocation = '',
    this.encryptedAudio = '',
    this.triggerSource = 'manual',
  });

  int lastSeq;
  String lastEntryHash;
  String encryptedEvent;
  String encryptedLocation;
  String encryptedAudio;
  String triggerSource;
}

/// Dịch vụ **Bằng chứng SOS có chữ ký số phần cứng & chuỗi băm bất biến (Task 3.2)**.
///
/// Cách ly hoàn toàn khỏi `AppState`:
/// - Ký số ECDSA P-256 (`secp256r1`, SHA-256, IEEE P1363 raw 64-byte) qua **Android Keystore**
///   (`NativeSecurityService`); tự động fallback thuần Dart trong môi trường Unit Test / non-Android.
/// - Duy trì chuỗi băm `prevHash` -> `entryHash` theo đúng công thức chuẩn tắc `EVIDENCE_V1|...`.
/// - Kiểm chứng toàn vẹn 2 tầng cho thành viên gia đình:
///   1) Tầng 1: Chuỗi băm `seq`, `prevHash`, `entryHash` + Chữ ký số ECDSA P-256.
///   2) Tầng 2: Gắn kết ciphertext (`SHA-256(canonicalCiphertext) === payloadHash`).
class SosEvidenceService {
  SosEvidenceService({
    required BackendApiClient? Function() apiClientProvider,
    required SecureStorageService secureStorage,
    required String? Function() currentUidProvider,
    NativeSecurityService? nativeSecurity,
    DateTime Function()? clock,
    bool allowPureDartFallback = true,
  })  : _resolveApi = apiClientProvider,
        _storage = secureStorage,
        _resolveUid = currentUidProvider,
        _nativeSecurity = nativeSecurity ?? const NativeSecurityService(),
        _clock = clock ?? DateTime.now,
        _pureDartFallbackEnabled = allowPureDartFallback;

  static const String genesisPrevHash =
      '0000000000000000000000000000000000000000000000000000000000000000';

  final BackendApiClient? Function() _resolveApi;
  final SecureStorageService _storage;
  final String? Function() _resolveUid;
  final NativeSecurityService _nativeSecurity;
  final DateTime Function() _clock;
  final bool _pureDartFallbackEnabled;

  static final Sha256 _sha256 = Sha256();

  HardwareSigningKeyInfo? _cachedNativeKeyInfo;
  _PureDartP256KeyPair? _fallbackKeyPair;
  final Map<String, _ChainHeadState> _chainHeads = <String, _ChainHeadState>{};

  // ---------------------------------------------------------------------------
  // Công thức băm chuẩn tắc (Khớp 100% Backend Node.js & Web Crypto API)
  // ---------------------------------------------------------------------------

  /// Chuẩn hóa timestamp về UTC ISO-8601 độ chính xác millisecond (`2026-12-17T03:45:00.000Z`).
  static String formatCanonicalUtcIso(DateTime dt) {
    return DateTime.fromMillisecondsSinceEpoch(
      dt.millisecondsSinceEpoch,
      isUtc: true,
    ).toIso8601String();
  }

  /// `v1|event=<encryptedEvent>|loc=<encryptedLocation>|audio=<encryptedAudio>|trigger=<triggerSource>`
  static String buildCanonicalCiphertextString({
    String? encryptedEvent,
    String? encryptedLocation,
    String? encryptedAudio,
    String? triggerSource,
  }) {
    final e = encryptedEvent ?? '';
    final l = encryptedLocation ?? '';
    final a = encryptedAudio ?? '';
    final t = triggerSource ?? '';
    return 'v1|event=$e|loc=$l|audio=$a|trigger=$t';
  }

  static Future<String> computePayloadHash({
    String? encryptedEvent,
    String? encryptedLocation,
    String? encryptedAudio,
    String? triggerSource,
  }) async {
    final canonical = buildCanonicalCiphertextString(
      encryptedEvent: encryptedEvent,
      encryptedLocation: encryptedLocation,
      encryptedAudio: encryptedAudio,
      triggerSource: triggerSource,
    );
    return _sha256Hex(utf8.encode(canonical));
  }

  /// `EVIDENCE_V1|<sosId>|<seq>|<eventType>|<senderUid>|<deviceId>|<capturedAt>|<payloadHash>|<prevHash>`
  static String buildCanonicalEntryString({
    required String sosId,
    required int seq,
    required String eventType,
    required String senderUid,
    required String deviceId,
    required String capturedAt,
    required String payloadHash,
    required String prevHash,
  }) {
    return 'EVIDENCE_V1|$sosId|$seq|$eventType|$senderUid|$deviceId|$capturedAt|$payloadHash|$prevHash';
  }

  static Future<String> computeEntryHash({
    required String sosId,
    required int seq,
    required String eventType,
    required String senderUid,
    required String deviceId,
    required String capturedAt,
    required String payloadHash,
    required String prevHash,
  }) async {
    final canonical = buildCanonicalEntryString(
      sosId: sosId,
      seq: seq,
      eventType: eventType,
      senderUid: senderUid,
      deviceId: deviceId,
      capturedAt: capturedAt,
      payloadHash: payloadHash,
      prevHash: prevHash,
    );
    return _sha256Hex(utf8.encode(canonical));
  }

  static Future<String> _sha256Hex(List<int> bytes) async {
    final digest = await _sha256.hash(bytes);
    return _bytesToHex(digest.bytes);
  }

  static String _bytesToHex(List<int> bytes) {
    final sb = StringBuffer();
    for (final b in bytes) {
      sb.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  // ---------------------------------------------------------------------------
  // Quản lý cặp khóa ký số ECDSA P-256 (Android Keystore + Fallback Unit Test)
  // ---------------------------------------------------------------------------

  /// Đảm bảo tồn tại cặp khóa ký số ECDSA P-256 trong Android Keystore (tách biệt với X25519).
  Future<HardwareSigningKeyInfo?> ensureSigningIdentity() async {
    if (_cachedNativeKeyInfo != null) {
      return _cachedNativeKeyInfo;
    }
    final nativeKey = await _nativeSecurity.ensureSigningKeyPair();
    if (nativeKey != null && nativeKey.publicKeySpkiBase64.isNotEmpty) {
      _cachedNativeKeyInfo = nativeKey;
      return nativeKey;
    }
    if (!_pureDartFallbackEnabled) {
      return null;
    }
    _fallbackKeyPair ??= await _P256Ecdsa.generateKeyPair();
    return HardwareSigningKeyInfo(
      publicKeySpkiBase64: _fallbackKeyPair!.spkiBase64,
      fingerprintSha256: _fallbackKeyPair!.fingerprintHex,
      algorithm: 'ECDSA_P256_SHA256',
      hardwareBacked: false,
    );
  }

  /// Xóa cặp khóa ký số trong Android Keystore & dọn sạch cache (bắt buộc gọi khi `REMOTE_WIPE`).
  Future<bool> deleteSigningIdentity() async {
    _cachedNativeKeyInfo = null;
    _fallbackKeyPair = null;
    _chainHeads.clear();
    return _nativeSecurity.deleteSigningKeyPair();
  }

  Future<String> _signEntryHashHex(String entryHashHex) async {
    final identity = await ensureSigningIdentity();
    if (identity == null) {
      throw StateError('No ECDSA P-256 signing identity available');
    }
    if (_cachedNativeKeyInfo != null) {
      final nativeSig = await _nativeSecurity.signEvidenceHash(
        entryHashHex: entryHashHex,
      );
      if (nativeSig != null && nativeSig.isNotEmpty) {
        return nativeSig;
      }
    }
    if (!_pureDartFallbackEnabled) {
      throw StateError('Native Android Keystore signing unavailable');
    }
    _fallbackKeyPair ??= await _P256Ecdsa.generateKeyPair();
    final sigBytes = await _P256Ecdsa.signP1363(
      messageBytes: utf8.encode(entryHashHex),
      privateKeyD: _fallbackKeyPair!.privateKeyD,
    );
    return base64Encode(sigBytes);
  }

  /// Ký bất kỳ chuỗi băm SHA-256 64 ký tự hex (`digestHex`) bằng cặp khóa phần cứng
  /// ECDSA P-256 Android Keystore (tái sử dụng cho Hồ sơ Y tế Khẩn cấp QR — Task 4.1).
  Future<({String signatureBase64, String spkiBase64, String fingerprintHex})>
      signDigestHexWithHardwareKey(String digestHex) async {
    if (digestHex.length != 64) {
      throw ArgumentError('digestHex must be a 64-character lowercase SHA-256 hex string');
    }
    final identity = await ensureSigningIdentity();
    if (identity == null) {
      throw StateError('No ECDSA P-256 signing identity available');
    }
    final signatureBase64 = await _signEntryHashHex(digestHex);
    return (
      signatureBase64: signatureBase64,
      spkiBase64: identity.publicKeySpkiBase64,
      fingerprintHex: identity.fingerprintSha256,
    );
  }

  // ---------------------------------------------------------------------------
  // Tạo & Nộp mắt xích bằng chứng theo vòng đời SOS
  // ---------------------------------------------------------------------------

  /// Tạo mắt xích bằng chứng kế tiếp cho [sosId] (tự động nối `seq` và `prevHash`),
  /// tính `payloadHash` trên ciphertext, `entryHash`, và ký ECDSA P-256 (IEEE P1363).
  Future<SosEvidenceEntry> createSignedEntry({
    required String sosId,
    required String eventType,
    String? senderUidOverride,
    String? deviceIdOverride,
    String? encryptedEvent,
    String? encryptedLocation,
    String? encryptedAudio,
    String? triggerSource,
    DateTime? capturedAt,
  }) async {
    final identity = await ensureSigningIdentity();
    if (identity == null) {
      throw StateError('Unable to initialize ECDSA P-256 signing key');
    }

    final senderUid = (senderUidOverride ?? _resolveUid() ?? '').trim();
    if (senderUid.isEmpty) {
      throw StateError('senderUid is required to sign SOS evidence');
    }
    final deviceId = (deviceIdOverride != null && deviceIdOverride.trim().isNotEmpty)
        ? deviceIdOverride.trim()
        : await _storage.getOrCreateDeviceId();

    final head = _chainHeads[sosId];
    final int nextSeq = head == null ? 0 : head.lastSeq + 1;
    final String prevHash = head == null ? genesisPrevHash : head.lastEntryHash;

    final effEvent = encryptedEvent ?? head?.encryptedEvent ?? '';
    final effLocation = encryptedLocation ?? head?.encryptedLocation ?? '';
    final effAudio = encryptedAudio ?? head?.encryptedAudio ?? '';
    final effTrigger = triggerSource ?? head?.triggerSource ?? 'manual';

    final capturedAtIso = formatCanonicalUtcIso(capturedAt ?? _clock());
    final payloadHash = await computePayloadHash(
      encryptedEvent: effEvent,
      encryptedLocation: effLocation,
      encryptedAudio: effAudio,
      triggerSource: effTrigger,
    );
    final entryHash = await computeEntryHash(
      sosId: sosId,
      seq: nextSeq,
      eventType: eventType,
      senderUid: senderUid,
      deviceId: deviceId,
      capturedAt: capturedAtIso,
      payloadHash: payloadHash,
      prevHash: prevHash,
    );
    final signature = await _signEntryHashHex(entryHash);

    final entry = SosEvidenceEntry(
      sosId: sosId,
      seq: nextSeq,
      eventType: eventType,
      senderUid: senderUid,
      deviceId: deviceId,
      capturedAt: capturedAtIso,
      payloadHash: payloadHash,
      prevHash: prevHash,
      entryHash: entryHash,
      signature: signature,
      signerType: 'device_keystore',
      signingPublicKeySpki: identity.publicKeySpkiBase64,
      signingKeyFingerprint: identity.fingerprintSha256,
    );

    _chainHeads[sosId] = _ChainHeadState(
      lastSeq: nextSeq,
      lastEntryHash: entryHash,
      encryptedEvent: effEvent,
      encryptedLocation: effLocation,
      encryptedAudio: effAudio,
      triggerSource: effTrigger,
    );

    return entry;
  }

  /// Khởi tạo mắt xích đầu tiên (`seq = 0`, `SOS_CREATED`) để đính kèm nguyên tử
  /// vào `initialEvidence` của `POST /api/sos-events`.
  Future<SosEvidenceEntry?> buildInitialSosCreatedEvidence({
    required String sosId,
    required String encryptedEvent,
    required String encryptedLocation,
    String? encryptedAudio,
    String triggerSource = 'manual',
    String? senderUidOverride,
  }) async {
    try {
      _chainHeads.remove(sosId);
      return await createSignedEntry(
        sosId: sosId,
        eventType: 'SOS_CREATED',
        senderUidOverride: senderUidOverride,
        encryptedEvent: encryptedEvent,
        encryptedLocation: encryptedLocation,
        encryptedAudio: encryptedAudio ?? '',
        triggerSource: triggerSource,
      );
    } catch (e) {
      debugPrint('[SosEvidenceService] buildInitialSosCreatedEvidence skipped: $e');
      return null;
    }
  }

  /// Đồng bộ đầu chuỗi hiện tại từ Backend nếu bộ đệm RAM chưa có (ví dụ sau khi mở lại app).
  Future<void> _hydrateChainHeadIfNeeded(String sosId) async {
    if (_chainHeads.containsKey(sosId)) return;
    final api = _resolveApi();
    if (api == null) return;
    try {
      final evResp = await api.get('/api/sos-events/$sosId/evidence');
      final rawEntries = evResp['entries'];
      SosEvidenceEntry? latest;
      if (rawEntries is List && rawEntries.isNotEmpty) {
        final parsed = rawEntries
            .whereType<Map>()
            .map((m) => SosEvidenceEntry.fromJson(Map<String, dynamic>.from(m)))
            .toList()
          ..sort((a, b) => a.seq.compareTo(b.seq));
        if (parsed.isNotEmpty) {
          latest = parsed.last;
        }
      }

      String encEvent = '';
      String encLoc = '';
      String encAudio = '';
      String trigger = 'manual';
      try {
        final sosResp = await api.get('/api/sos-events/$sosId');
        final rawEvent = sosResp['event'];
        if (rawEvent is Map) {
          encEvent = (rawEvent['encryptedEvent'] ?? '').toString();
          encLoc = (rawEvent['encryptedLocation'] ?? '').toString();
          encAudio = (rawEvent['encryptedAudio'] ?? '').toString();
          trigger = (rawEvent['triggerSource'] ?? 'manual').toString();
        }
      } catch (_) {}

      if (latest != null) {
        _chainHeads[sosId] = _ChainHeadState(
          lastSeq: latest.seq,
          lastEntryHash: latest.entryHash,
          encryptedEvent: encEvent,
          encryptedLocation: encLoc,
          encryptedAudio: encAudio,
          triggerSource: trigger,
        );
      }
    } catch (e) {
      debugPrint('[SosEvidenceService] _hydrateChainHeadIfNeeded skipped: $e');
    }
  }

  /// Tạo mắt xích kế tiếp và đẩy lên `POST /api/sos-events/:sosId/evidence`.
  Future<SosEvidenceEntry?> appendAndUploadEvidence({
    required String sosId,
    required String eventType,
    String? encryptedEvent,
    String? encryptedLocation,
    String? encryptedAudio,
    String? triggerSource,
  }) async {
    final api = _resolveApi();
    if (api == null) return null;
    try {
      await _hydrateChainHeadIfNeeded(sosId);
      final entry = await createSignedEntry(
        sosId: sosId,
        eventType: eventType,
        encryptedEvent: encryptedEvent,
        encryptedLocation: encryptedLocation,
        encryptedAudio: encryptedAudio,
        triggerSource: triggerSource,
      );
      await api.post('/api/sos-events/$sosId/evidence', entry.toJson());
      return entry;
    } catch (e) {
      debugPrint('[SosEvidenceService] appendAndUploadEvidence ($eventType) error: $e');
      return null;
    }
  }

  Future<SosEvidenceEntry?> recordAudioAttached({
    required String sosId,
    required String encryptedAudio,
  }) =>
      appendAndUploadEvidence(
        sosId: sosId,
        eventType: 'AUDIO_ATTACHED',
        encryptedAudio: encryptedAudio,
      );

  Future<SosEvidenceEntry?> recordDuressEscalated({
    required String sosId,
  }) =>
      appendAndUploadEvidence(
        sosId: sosId,
        eventType: 'DURESS_ESCALATED',
        triggerSource: 'duress_pin',
      );

  Future<SosEvidenceEntry?> recordSosResolved({
    required String sosId,
  }) =>
      appendAndUploadEvidence(
        sosId: sosId,
        eventType: 'SOS_RESOLVED',
      );

  // ---------------------------------------------------------------------------
  // Kiểm chứng toàn vẹn 2 tầng (Tầng 1: Chain + ECDSA P-256 | Tầng 2: Ciphertext Binding)
  // ---------------------------------------------------------------------------

  /// Xác minh chữ ký ECDSA P-256 (IEEE P1363 raw 64-byte) trực tiếp bằng toán học đường cong P-256.
  static Future<bool> verifyEcdsaP256P1363({
    required String entryHash,
    required String signatureBase64,
    required String spkiBase64,
  }) async {
    if (entryHash.length != 64) return false;
    try {
      final sigBytes = Uint8List.fromList(base64Decode(signatureBase64.trim()));
      final spkiBytes = Uint8List.fromList(base64Decode(spkiBase64.trim()));
      if (sigBytes.length != 64) return false;
      return await _P256Ecdsa.verifyP1363(
        messageBytes: utf8.encode(entryHash),
        signature64: sigBytes,
        spkiDer: spkiBytes,
      );
    } catch (_) {
      return false;
    }
  }

  /// Kiểm chứng toàn vẹn 2 tầng cho danh sách mắt xích bằng chứng của một phiên SOS:
  /// - Tầng 1: Kiểm tra thứ tự `seq = 0..N-1`, móc nối `prevHash`, tính lại `entryHash`,
  ///   và xác minh chữ ký số **ECDSA P-256** (IEEE P1363) bằng `signingPublicKeySpki`.
  /// - Tầng 2 (Ciphertext Binding): Nếu cung cấp ciphertext của bản ghi SOS hiện tại
  ///   (`expectedEncryptedEvent`, `expectedEncryptedLocation`, `expectedEncryptedAudio`, `expectedTriggerSource`),
  ///   tính lại `SHA-256(canonicalCiphertext)` và đối chiếu với `payloadHash` của mắt xích mới nhất
  ///   để chứng minh máy chủ không tráo đổi gói E2EE trước khi giải mã.
  Future<EvidenceVerificationReport> verifySosEvidenceBundle({
    required String sosId,
    required List<SosEvidenceEntry> entries,
    String? expectedEncryptedEvent,
    String? expectedEncryptedLocation,
    String? expectedEncryptedAudio,
    String? expectedTriggerSource,
  }) async {
    if (entries.isEmpty) {
      return EvidenceVerificationReport(
        sosId: sosId,
        valid: false,
        totalEntries: 0,
        entries: const <EvidenceEntryCheckResult>[],
        reason: 'NO_EVIDENCE_ENTRIES',
      );
    }

    final bool shouldCheckCiphertext =
        (expectedEncryptedEvent != null && expectedEncryptedEvent.isNotEmpty) ||
            (expectedEncryptedLocation != null &&
                expectedEncryptedLocation.isNotEmpty);

    String? expectedCurrentPayloadHash;
    String? expectedPreAudioPayloadHash;
    if (shouldCheckCiphertext) {
      expectedCurrentPayloadHash = await computePayloadHash(
        encryptedEvent: expectedEncryptedEvent ?? '',
        encryptedLocation: expectedEncryptedLocation ?? '',
        encryptedAudio: expectedEncryptedAudio ?? '',
        triggerSource: expectedTriggerSource ?? 'manual',
      );
      if (expectedEncryptedAudio != null && expectedEncryptedAudio.isNotEmpty) {
        expectedPreAudioPayloadHash = await computePayloadHash(
          encryptedEvent: expectedEncryptedEvent ?? '',
          encryptedLocation: expectedEncryptedLocation ?? '',
          encryptedAudio: '',
          triggerSource: expectedTriggerSource ?? 'manual',
        );
      }
    }

    bool allValid = true;
    bool overallCiphertextOk = true;
    int? brokenAtSeq;
    String? firstReason;
    final checks = <EvidenceEntryCheckResult>[];

    for (int i = 0; i < entries.length; i++) {
      final entry = entries[i];
      final bool seqValid = entry.seq == i;
      final String expectedPrev =
          i == 0 ? genesisPrevHash : entries[i - 1].entryHash;
      final bool prevHashValid = entry.prevHash == expectedPrev;

      final recomputed = await computeEntryHash(
        sosId: entry.sosId,
        seq: entry.seq,
        eventType: entry.eventType,
        senderUid: entry.senderUid,
        deviceId: entry.deviceId,
        capturedAt: entry.capturedAt,
        payloadHash: entry.payloadHash,
        prevHash: entry.prevHash,
      );
      final bool hashValid = recomputed == entry.entryHash;
      final bool sigValid = await verifyEcdsaP256P1363(
        entryHash: entry.entryHash,
        signatureBase64: entry.signature,
        spkiBase64: entry.signingPublicKeySpki,
      );

      bool bindingChecked = false;
      bool bindingValid = true;
      if (shouldCheckCiphertext && expectedCurrentPayloadHash != null) {
        final bool isLatest = i == entries.length - 1;
        if (isLatest) {
          bindingChecked = true;
          bindingValid = entry.payloadHash == expectedCurrentPayloadHash;
        } else if (entry.eventType == 'SOS_CREATED' &&
            expectedPreAudioPayloadHash != null) {
          bindingChecked = true;
          bindingValid = entry.payloadHash == expectedPreAudioPayloadHash ||
              entry.payloadHash == expectedCurrentPayloadHash;
        } else if (entry.eventType == 'AUDIO_ATTACHED') {
          bindingChecked = true;
          bindingValid = entry.payloadHash == expectedCurrentPayloadHash;
        }
        if (bindingChecked && !bindingValid) {
          overallCiphertextOk = false;
        }
      }

      String? reason;
      if (!seqValid) {
        reason = 'SEQ_OUT_OF_ORDER';
      } else if (!prevHashValid) {
        reason = 'PREV_HASH_MISMATCH';
      } else if (!hashValid) {
        reason = 'ENTRY_HASH_MISMATCH';
      } else if (!sigValid) {
        reason = 'INVALID_SIGNATURE';
      } else if (bindingChecked && !bindingValid) {
        reason = 'CIPHERTEXT_PAYLOAD_MISMATCH';
      }

      final check = EvidenceEntryCheckResult(
        entry: entry,
        seqValid: seqValid,
        prevHashValid: prevHashValid,
        hashValid: hashValid,
        signatureValid: sigValid,
        ciphertextBindingChecked: bindingChecked,
        ciphertextBindingValid: bindingValid,
        reason: reason,
      );
      checks.add(check);

      if (!check.valid && allValid) {
        allValid = false;
        brokenAtSeq = entry.seq;
        firstReason = reason;
      }
    }

    return EvidenceVerificationReport(
      sosId: sosId,
      valid: allValid,
      totalEntries: entries.length,
      entries: checks,
      brokenAtSeq: brokenAtSeq,
      reason: firstReason,
      ciphertextBindingChecked: shouldCheckCiphertext,
      ciphertextBindingValid: overallCiphertextOk,
    );
  }

  /// Tải chuỗi bằng chứng từ `GET /api/sos-events/:sosId/evidence` + ciphertext live
  /// từ `GET /api/sos-events/:sosId` và chạy kiểm chứng độc lập 2 tầng trên thiết bị.
  Future<EvidenceVerificationReport> fetchAndVerifySosEvidence(
    String sosId, {
    String? encryptedEvent,
    String? encryptedLocation,
    String? encryptedAudio,
    String? triggerSource,
  }) async {
    final api = _resolveApi();
    if (api == null) {
      return EvidenceVerificationReport(
        sosId: sosId,
        valid: false,
        totalEntries: 0,
        entries: const <EvidenceEntryCheckResult>[],
        reason: 'API_UNAVAILABLE',
        errorMessage: 'Chưa kết nối tới máy chủ để tải chuỗi bằng chứng.',
      );
    }

    try {
      final evResp = await api.get('/api/sos-events/$sosId/evidence');
      final rawEntries = evResp['entries'];
      final entries = <SosEvidenceEntry>[];
      if (rawEntries is List) {
        for (final item in rawEntries) {
          if (item is Map) {
            entries.add(
              SosEvidenceEntry.fromJson(Map<String, dynamic>.from(item)),
            );
          }
        }
      }

      String? effEvent = encryptedEvent;
      String? effLocation = encryptedLocation;
      String? effAudio = encryptedAudio;
      String? effTrigger = triggerSource;

      if ((effEvent == null || effEvent.isEmpty) &&
          (effLocation == null || effLocation.isEmpty)) {
        try {
          final sosResp = await api.get('/api/sos-events/$sosId');
          final rawEvent = sosResp['event'];
          if (rawEvent is Map) {
            effEvent = (rawEvent['encryptedEvent'] ?? '').toString();
            effLocation = (rawEvent['encryptedLocation'] ?? '').toString();
            effAudio = (rawEvent['encryptedAudio'] ?? '').toString();
            effTrigger = (rawEvent['triggerSource'] ?? 'manual').toString();
          }
        } catch (_) {
          // Tiếp tục kiểm chứng tầng 1 nếu không lấy được ciphertext live
        }
      }

      return await verifySosEvidenceBundle(
        sosId: sosId,
        entries: entries,
        expectedEncryptedEvent: effEvent,
        expectedEncryptedLocation: effLocation,
        expectedEncryptedAudio: effAudio,
        expectedTriggerSource: effTrigger,
      );
    } catch (e) {
      return EvidenceVerificationReport(
        sosId: sosId,
        valid: false,
        totalEntries: 0,
        entries: const <EvidenceEntryCheckResult>[],
        reason: 'FETCH_ERROR',
        errorMessage: 'Không thể tải chuỗi bằng chứng: $e',
      );
    }
  }

  void clearSessionCache() {
    _chainHeads.clear();
  }
}

// =============================================================================
// Pure-Dart NIST P-256 (secp256r1) ECDSA Engine (IEEE P1363 64-byte + X.509 SPKI)
// =============================================================================

class _PureDartP256KeyPair {
  const _PureDartP256KeyPair({
    required this.privateKeyD,
    required this.spkiBytes,
    required this.spkiBase64,
    required this.fingerprintHex,
  });

  final BigInt privateKeyD;
  final Uint8List spkiBytes;
  final String spkiBase64;
  final String fingerprintHex;
}

class _EcPoint {
  const _EcPoint(this.x, this.y, {this.isInfinity = false});

  static final _EcPoint infinity = _EcPoint(BigInt.zero, BigInt.zero, isInfinity: true);

  final BigInt x;
  final BigInt y;
  final bool isInfinity;
}

class _P256Ecdsa {
  static final BigInt p = BigInt.parse(
    'ffffffff00000001000000000000000000000000ffffffffffffffffffffffff',
    radix: 16,
  );
  static final BigInt a = p - BigInt.from(3);
  static final BigInt b = BigInt.parse(
    '5ac635d8aa3a93e7b3ebbd55769886bc651d06b0cc53b0f63bce3c3e27d2604b',
    radix: 16,
  );
  static final BigInt n = BigInt.parse(
    'ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551',
    radix: 16,
  );
  static final BigInt gx = BigInt.parse(
    '6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296',
    radix: 16,
  );
  static final BigInt gy = BigInt.parse(
    '4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5',
    radix: 16,
  );
  static final _EcPoint generator = _EcPoint(gx, gy);

  // Standard X.509 SubjectPublicKeyInfo header (27 bytes) for uncompressed EC P-256 (91 bytes total)
  static const List<int> _spkiHeader = <int>[
    0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2a, 0x86,
    0x48, 0xce, 0x3d, 0x02, 0x01, 0x06, 0x08, 0x2a,
    0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07, 0x03,
    0x42, 0x00, 0x04,
  ];

  static final Sha256 _sha256 = Sha256();
  static final Random _rng = Random.secure();

  static BigInt _modP(BigInt v) {
    final r = v % p;
    return r.isNegative ? r + p : r;
  }

  static BigInt _modN(BigInt v) {
    final r = v % n;
    return r.isNegative ? r + n : r;
  }

  static bool _isOnCurve(_EcPoint pt) {
    if (pt.isInfinity) return false;
    if (pt.x < BigInt.zero || pt.x >= p || pt.y < BigInt.zero || pt.y >= p) {
      return false;
    }
    final lhs = _modP(pt.y * pt.y);
    final rhs = _modP((pt.x * pt.x * pt.x) + (a * pt.x) + b);
    return lhs == rhs;
  }

  static _EcPoint _pointDouble(_EcPoint pt) {
    if (pt.isInfinity || pt.y == BigInt.zero) return _EcPoint.infinity;
    final num = _modP(BigInt.from(3) * pt.x * pt.x + a);
    final den = _modP(BigInt.two * pt.y).modInverse(p);
    final lambda = _modP(num * den);
    final rx = _modP(lambda * lambda - BigInt.two * pt.x);
    final ry = _modP(lambda * (pt.x - rx) - pt.y);
    return _EcPoint(rx, ry);
  }

  static _EcPoint _pointAdd(_EcPoint p1, _EcPoint p2) {
    if (p1.isInfinity) return p2;
    if (p2.isInfinity) return p1;
    if (p1.x == p2.x) {
      if (_modP(p1.y + p2.y) == BigInt.zero) {
        return _EcPoint.infinity;
      }
      return _pointDouble(p1);
    }
    final num = _modP(p2.y - p1.y);
    final den = _modP(p2.x - p1.x).modInverse(p);
    final lambda = _modP(num * den);
    final rx = _modP(lambda * lambda - p1.x - p2.x);
    final ry = _modP(lambda * (p1.x - rx) - p1.y);
    return _EcPoint(rx, ry);
  }

  static _EcPoint _scalarMul(BigInt k, _EcPoint pt) {
    var scalar = _modN(k);
    if (scalar == BigInt.zero || pt.isInfinity) return _EcPoint.infinity;
    var result = _EcPoint.infinity;
    var addend = pt;
    while (scalar > BigInt.zero) {
      if (scalar.isOdd) {
        result = _pointAdd(result, addend);
      }
      addend = _pointDouble(addend);
      scalar >>= 1;
    }
    return result;
  }

  static BigInt _bytesToBigInt(List<int> bytes) {
    var result = BigInt.zero;
    for (final b in bytes) {
      result = (result << 8) | BigInt.from(b & 0xff);
    }
    return result;
  }

  static Uint8List _bigIntToFixed32(BigInt value) {
    final out = Uint8List(32);
    var v = value;
    for (int i = 31; i >= 0; i--) {
      out[i] = (v & BigInt.from(0xff)).toInt();
      v >>= 8;
    }
    return out;
  }

  static BigInt _randomScalar() {
    while (true) {
      final bytes = List<int>.generate(32, (_) => _rng.nextInt(256));
      final candidate = _bytesToBigInt(bytes);
      if (candidate >= BigInt.one && candidate < n) {
        return candidate;
      }
    }
  }

  static Uint8List _encodeSpki(_EcPoint pub) {
    final xBytes = _bigIntToFixed32(pub.x);
    final yBytes = _bigIntToFixed32(pub.y);
    return Uint8List.fromList(<int>[..._spkiHeader, ...xBytes, ...yBytes]);
  }

  static _EcPoint? _decodeSpki(Uint8List der) {
    if (der.length != 91) return null;
    for (int i = 0; i < _spkiHeader.length; i++) {
      if (der[i] != _spkiHeader[i]) return null;
    }
    final qx = _bytesToBigInt(der.sublist(27, 59));
    final qy = _bytesToBigInt(der.sublist(59, 91));
    final q = _EcPoint(qx, qy);
    return _isOnCurve(q) ? q : null;
  }

  static Future<_PureDartP256KeyPair> generateKeyPair() async {
    final d = _randomScalar();
    final pub = _scalarMul(d, generator);
    final spki = _encodeSpki(pub);
    final digest = await _sha256.hash(spki);
    final fp = digest.bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    return _PureDartP256KeyPair(
      privateKeyD: d,
      spkiBytes: spki,
      spkiBase64: base64Encode(spki),
      fingerprintHex: fp,
    );
  }

  static Future<Uint8List> signP1363({
    required List<int> messageBytes,
    required BigInt privateKeyD,
  }) async {
    final hash = await _sha256.hash(messageBytes);
    final z = _bytesToBigInt(hash.bytes);
    while (true) {
      final k = _randomScalar();
      final rPt = _scalarMul(k, generator);
      final r = _modN(rPt.x);
      if (r == BigInt.zero) continue;
      final s = _modN(k.modInverse(n) * _modN(z + _modN(r * privateKeyD)));
      if (s == BigInt.zero) continue;
      final out = Uint8List(64);
      out.setAll(0, _bigIntToFixed32(r));
      out.setAll(32, _bigIntToFixed32(s));
      return out;
    }
  }

  static Future<bool> verifyP1363({
    required List<int> messageBytes,
    required Uint8List signature64,
    required Uint8List spkiDer,
  }) async {
    if (signature64.length != 64) return false;
    final q = _decodeSpki(spkiDer);
    if (q == null) return false;

    final r = _bytesToBigInt(signature64.sublist(0, 32));
    final s = _bytesToBigInt(signature64.sublist(32, 64));
    if (r < BigInt.one || r >= n || s < BigInt.one || s >= n) {
      return false;
    }

    final hash = await _sha256.hash(messageBytes);
    final z = _bytesToBigInt(hash.bytes);
    final w = s.modInverse(n);
    final u1 = _modN(z * w);
    final u2 = _modN(r * w);
    final pt = _pointAdd(_scalarMul(u1, generator), _scalarMul(u2, q));
    if (pt.isInfinity) return false;
    return _modN(pt.x) == r;
  }
}
