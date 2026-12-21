import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:sos_safe_family/data/services/journey_share_link_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/data/services/sos_evidence_service.dart';

/// Bộ công tắc **Đặc quyền tối thiểu (Least Privilege)** quyết định trường thông tin y tế
/// nào được phép xuất hiện trên Thẻ Khẩn Cấp & Mã QR công khai.
class EmergencyQrVisibilityConfig {
  const EmergencyQrVisibilityConfig({
    this.showBloodType = true,
    this.showAllergies = true,
    this.showConditions = false,
    this.showMedications = false,
    this.showEmergencyContact = true,
    this.showNotes = false,
    this.allowLockScreenBypass = true,
  });

  final bool showBloodType;
  final bool showAllergies;
  final bool showConditions;
  final bool showMedications;
  final bool showEmergencyContact;
  final bool showNotes;
  final bool allowLockScreenBypass;

  EmergencyQrVisibilityConfig copyWith({
    bool? showBloodType,
    bool? showAllergies,
    bool? showConditions,
    bool? showMedications,
    bool? showEmergencyContact,
    bool? showNotes,
    bool? allowLockScreenBypass,
  }) {
    return EmergencyQrVisibilityConfig(
      showBloodType: showBloodType ?? this.showBloodType,
      showAllergies: showAllergies ?? this.showAllergies,
      showConditions: showConditions ?? this.showConditions,
      showMedications: showMedications ?? this.showMedications,
      showEmergencyContact: showEmergencyContact ?? this.showEmergencyContact,
      showNotes: showNotes ?? this.showNotes,
      allowLockScreenBypass:
          allowLockScreenBypass ?? this.allowLockScreenBypass,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'showBloodType': showBloodType,
        'showAllergies': showAllergies,
        'showConditions': showConditions,
        'showMedications': showMedications,
        'showEmergencyContact': showEmergencyContact,
        'showNotes': showNotes,
        'allowLockScreenBypass': allowLockScreenBypass,
      };

  factory EmergencyQrVisibilityConfig.fromJson(Map<String, dynamic> json) {
    return EmergencyQrVisibilityConfig(
      showBloodType: json['showBloodType'] != false,
      showAllergies: json['showAllergies'] != false,
      showConditions: json['showConditions'] == true,
      showMedications: json['showMedications'] == true,
      showEmergencyContact: json['showEmergencyContact'] != false,
      showNotes: json['showNotes'] == true,
      allowLockScreenBypass: json['allowLockScreenBypass'] != false,
    );
  }
}

/// Hồ sơ Y tế Khẩn cấp lưu 100% cục bộ trong Android Keystore (**Zero-Server-PHI**).
class EmergencyMedicalProfile {
  const EmergencyMedicalProfile({
    this.displayName = '',
    this.bloodType = 'Không rõ',
    this.allergies = '',
    this.medicalConditions = '',
    this.medications = '',
    this.emergencyContactName = '',
    this.emergencyContactPhone = '',
    this.criticalNotes = '',
    this.visibility = const EmergencyQrVisibilityConfig(),
  });

  static const List<String> bloodTypeOptions = <String>[
    'Không rõ',
    'A+',
    'A-',
    'B+',
    'B-',
    'AB+',
    'AB-',
    'O+',
    'O-',
  ];

  final String displayName;
  final String bloodType;
  final String allergies;
  final String medicalConditions;
  final String medications;
  final String emergencyContactName;
  final String emergencyContactPhone;
  final String criticalNotes;
  final EmergencyQrVisibilityConfig visibility;

  bool get isConfigured =>
      displayName.trim().isNotEmpty ||
      (bloodType.isNotEmpty && bloodType != 'Không rõ') ||
      allergies.trim().isNotEmpty ||
      medicalConditions.trim().isNotEmpty ||
      medications.trim().isNotEmpty ||
      emergencyContactPhone.trim().isNotEmpty ||
      criticalNotes.trim().isNotEmpty;

  EmergencyMedicalProfile copyWith({
    String? displayName,
    String? bloodType,
    String? allergies,
    String? medicalConditions,
    String? medications,
    String? emergencyContactName,
    String? emergencyContactPhone,
    String? criticalNotes,
    EmergencyQrVisibilityConfig? visibility,
  }) {
    return EmergencyMedicalProfile(
      displayName: displayName ?? this.displayName,
      bloodType: bloodType ?? this.bloodType,
      allergies: allergies ?? this.allergies,
      medicalConditions: medicalConditions ?? this.medicalConditions,
      medications: medications ?? this.medications,
      emergencyContactName: emergencyContactName ?? this.emergencyContactName,
      emergencyContactPhone:
          emergencyContactPhone ?? this.emergencyContactPhone,
      criticalNotes: criticalNotes ?? this.criticalNotes,
      visibility: visibility ?? this.visibility,
    );
  }

  Map<String, dynamic> toStorageJson() => <String, dynamic>{
        'displayName': _clampText(displayName, 80),
        'bloodType': bloodTypeOptions.contains(bloodType) ? bloodType : 'Không rõ',
        'allergies': _clampText(allergies, 120),
        'medicalConditions': _clampText(medicalConditions, 120),
        'medications': _clampText(medications, 120),
        'emergencyContactName': _clampText(emergencyContactName, 80),
        'emergencyContactPhone': _clampText(emergencyContactPhone, 32),
        'criticalNotes': _clampText(criticalNotes, 120),
        'visibility': visibility.toJson(),
      };

  factory EmergencyMedicalProfile.fromStorageJson(Map<String, dynamic> json) {
    final visRaw = json['visibility'];
    return EmergencyMedicalProfile(
      displayName: (json['displayName'] ?? '').toString(),
      bloodType: (json['bloodType'] ?? 'Không rõ').toString(),
      allergies: (json['allergies'] ?? '').toString(),
      medicalConditions: (json['medicalConditions'] ?? '').toString(),
      medications: (json['medications'] ?? '').toString(),
      emergencyContactName: (json['emergencyContactName'] ?? '').toString(),
      emergencyContactPhone: (json['emergencyContactPhone'] ?? '').toString(),
      criticalNotes: (json['criticalNotes'] ?? '').toString(),
      visibility: visRaw is Map
          ? EmergencyQrVisibilityConfig.fromJson(
              Map<String, dynamic>.from(visRaw),
            )
          : const EmergencyQrVisibilityConfig(),
    );
  }

  static String _clampText(String raw, int maxLen) {
    final trimmed = raw.trim();
    return trimmed.length <= maxLen ? trimmed : trimmed.substring(0, maxLen);
  }
}

/// Gói QR Y tế đã được ký số phần cứng ECDSA P-256, đặt toàn bộ payload trong RFC 3986 Fragment (`#...`).
class SignedMedicalQrBundle {
  const SignedMedicalQrBundle({
    required this.qrUrl,
    required this.dataBase64Url,
    required this.signatureBase64Url,
    required this.publicKeySpkiBase64Url,
    required this.digestHex,
    required this.keyFingerprint,
    required this.payloadMap,
  });

  final String qrUrl;
  final String dataBase64Url;
  final String signatureBase64Url;
  final String publicKeySpkiBase64Url;
  final String digestHex;
  final String keyFingerprint;
  final Map<String, dynamic> payloadMap;
}

/// Kết quả xác minh ngoại tuyến một chuỗi QR Y tế Khẩn cấp.
class MedicalQrVerificationResult {
  const MedicalQrVerificationResult({
    required this.valid,
    this.reason,
    this.payload,
    this.keyFingerprint,
    this.digestHex,
  });

  final bool valid;
  final String? reason;
  final Map<String, dynamic>? payload;
  final String? keyFingerprint;
  final String? digestHex;
}

/// Dịch vụ **Hồ sơ Y tế Khẩn cấp QR — Least Privilege & Zero-Server-PHI (Task 4.1)**.
///
/// - **TUYỆT ĐỐI không gửi dữ liệu y tế lên Backend hay PostgreSQL.**
/// - Toàn bộ hồ sơ được mã hóa cục bộ trong Android Keystore (`SecureStorageService`)
///   và bị xóa sạch khi nhận lệnh `REMOTE_WIPE`.
/// - Chỉ đưa vào QR những trường người dùng bật công tắc Least Privilege.
/// - Ký payload bằng cặp khóa phần cứng ECDSA P-256 (`SosEvidenceService`) theo công thức:
///   `digestHex = SHA-256(UTF-8("MEDICAL_QR_V1|" + dataBase64Url))`
///   và gắn toàn bộ vào URL Fragment:
///   `<WEB_PORTAL_URL>/medical#v=1&d=<dataBase64Url>&sig=<sigBase64Url>&pk=<pkBase64Url>`.
class EmergencyMedicalService extends ChangeNotifier {
  EmergencyMedicalService({
    required SecureStorageService secureStorage,
    required SosEvidenceService evidenceService,
    String? webPortalBaseUrl,
    DateTime Function()? clock,
  })  : _storage = secureStorage,
        _signerService = evidenceService,
        _webPortalBaseUrl = _normalizeBaseUrl(
          webPortalBaseUrl ?? JourneyShareLinkService.defaultWebPortalBaseUrl,
        ),
        _clock = clock ?? DateTime.now;

  static const String qrDomainPrefix = 'MEDICAL_QR_V1|';
  static final Sha256 _sha256 = Sha256();

  final SecureStorageService _storage;
  final SosEvidenceService _signerService;
  final String _webPortalBaseUrl;
  final DateTime Function() _clock;

  EmergencyMedicalProfile _profile = const EmergencyMedicalProfile();
  bool _loaded = false;

  EmergencyMedicalProfile get profile => _profile;
  bool get isLoaded => _loaded;
  bool get allowLockScreenBypass =>
      _profile.isConfigured && _profile.visibility.allowLockScreenBypass;

  static String _normalizeBaseUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return 'http://localhost:5173';
    return trimmed.replaceFirst(RegExp(r'/+$'), '');
  }

  static String _toBase64UrlNoPad(List<int> bytes) =>
      base64UrlEncode(bytes).replaceAll('=', '');

  static Uint8List _fromBase64Url(String raw) =>
      Uint8List.fromList(base64Url.decode(base64Url.normalize(raw.trim())));

  static Future<String> computeMedicalDigestHex(String dataBase64Url) async {
    final hash = await _sha256.hash(utf8.encode('$qrDomainPrefix$dataBase64Url'));
    final sb = StringBuffer();
    for (final b in hash.bytes) {
      sb.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  /// Tải hồ sơ y tế mã hóa cục bộ từ Android Keystore.
  Future<EmergencyMedicalProfile> loadProfile() async {
    try {
      final raw = await _storage.getEmergencyMedicalProfileJson();
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          _profile = EmergencyMedicalProfile.fromStorageJson(
            Map<String, dynamic>.from(decoded),
          );
        }
      } else {
        _profile = const EmergencyMedicalProfile();
      }
    } catch (e) {
      debugPrint('[EmergencyMedicalService] loadProfile fallback: $e');
      _profile = const EmergencyMedicalProfile();
    }
    _loaded = true;
    notifyListeners();
    return _profile;
  }

  /// Lưu hồ sơ y tế cục bộ vào Android Keystore (Zero-Server-PHI).
  Future<void> saveProfile(EmergencyMedicalProfile nextProfile) async {
    final sanitized = EmergencyMedicalProfile.fromStorageJson(
      nextProfile.toStorageJson(),
    );
    await _storage.saveEmergencyMedicalProfileJson(
      jsonEncode(sanitized.toStorageJson()),
    );
    _profile = sanitized;
    _loaded = true;
    notifyListeners();
  }

  /// Xóa sạch hồ sơ y tế cục bộ.
  Future<void> clearProfile() async {
    await _storage.deleteEmergencyMedicalProfile();
    _profile = const EmergencyMedicalProfile();
    _loaded = true;
    notifyListeners();
  }

  /// Xây dựng payload JSON tối giản tuân thủ tuyệt đối **Nguyên tắc Đặc quyền tối thiểu (Least Privilege)**.
  /// Chỉ các trường người dùng bật `true` mới được đưa vào QR.
  Map<String, dynamic> buildLeastPrivilegePayload(
    EmergencyMedicalProfile profile, {
    DateTime? timestamp,
  }) {
    final v = profile.visibility;
    final payload = <String, dynamic>{
      'v': 1,
    };

    final name = profile.displayName.trim();
    if (name.isNotEmpty) {
      payload['n'] = name.length <= 80 ? name : name.substring(0, 80);
    }
    if (v.showBloodType &&
        profile.bloodType.trim().isNotEmpty &&
        profile.bloodType != 'Không rõ') {
      payload['bt'] = profile.bloodType.trim();
    }
    if (v.showAllergies && profile.allergies.trim().isNotEmpty) {
      final val = profile.allergies.trim();
      payload['al'] = val.length <= 120 ? val : val.substring(0, 120);
    }
    if (v.showConditions && profile.medicalConditions.trim().isNotEmpty) {
      final val = profile.medicalConditions.trim();
      payload['cd'] = val.length <= 120 ? val : val.substring(0, 120);
    }
    if (v.showMedications && profile.medications.trim().isNotEmpty) {
      final val = profile.medications.trim();
      payload['md'] = val.length <= 120 ? val : val.substring(0, 120);
    }
    if (v.showEmergencyContact) {
      final ecName = profile.emergencyContactName.trim();
      final ecPhone = profile.emergencyContactPhone.trim();
      if (ecName.isNotEmpty) {
        payload['ec'] = ecName.length <= 80 ? ecName : ecName.substring(0, 80);
      }
      if (ecPhone.isNotEmpty) {
        payload['ep'] =
            ecPhone.length <= 32 ? ecPhone : ecPhone.substring(0, 32);
      }
    }
    if (v.showNotes && profile.criticalNotes.trim().isNotEmpty) {
      final val = profile.criticalNotes.trim();
      payload['nt'] = val.length <= 120 ? val : val.substring(0, 120);
    }
    payload['ts'] = SosEvidenceService.formatCanonicalUtcIso(
      timestamp ?? _clock(),
    );
    return payload;
  }

  /// Sinh liên kết QR tự chứa (RFC 3986 Fragment `#v=1&d=...&sig=...&pk=...`)
  /// được ký số bằng cặp khóa phần cứng ECDSA P-256 trong Android Keystore.
  Future<SignedMedicalQrBundle> generateSignedMedicalQr({
    EmergencyMedicalProfile? profileOverride,
    String? webPortalBaseUrlOverride,
    DateTime? timestamp,
  }) async {
    final targetProfile = profileOverride ?? _profile;
    final payloadMap = buildLeastPrivilegePayload(
      targetProfile,
      timestamp: timestamp,
    );
    final dataBase64Url = _toBase64UrlNoPad(utf8.encode(jsonEncode(payloadMap)));
    final digestHex = await computeMedicalDigestHex(dataBase64Url);

    final signed = await _signerService.signDigestHexWithHardwareKey(digestHex);
    final sigBytes = base64Decode(signed.signatureBase64);
    final spkiBytes = base64Decode(signed.spkiBase64);
    final sigBase64Url = _toBase64UrlNoPad(sigBytes);
    final pkBase64Url = _toBase64UrlNoPad(spkiBytes);

    final base = webPortalBaseUrlOverride != null
        ? _normalizeBaseUrl(webPortalBaseUrlOverride)
        : _webPortalBaseUrl;
    final qrUrl =
        '$base/medical#v=1&d=$dataBase64Url&sig=$sigBase64Url&pk=$pkBase64Url';

    return SignedMedicalQrBundle(
      qrUrl: qrUrl,
      dataBase64Url: dataBase64Url,
      signatureBase64Url: sigBase64Url,
      publicKeySpkiBase64Url: pkBase64Url,
      digestHex: digestHex,
      keyFingerprint: signed.fingerprintHex,
      payloadMap: payloadMap,
    );
  }

  /// Phân tích và xác minh ngoại tuyến chữ ký ECDSA P-256 trên chuỗi QR Y tế Khẩn cấp (Fail-Closed).
  static Future<MedicalQrVerificationResult> parseAndVerifyMedicalQr(
    String qrContent,
  ) async {
    final trimmed = qrContent.trim();
    final hashIdx = trimmed.indexOf('#');
    if (hashIdx < 0 || hashIdx >= trimmed.length - 1) {
      return const MedicalQrVerificationResult(
        valid: false,
        reason: 'MISSING_FRAGMENT',
      );
    }

    final fragment = trimmed.substring(hashIdx + 1);
    final params = Uri.splitQueryString(fragment);
    final v = params['v'];
    final d = params['d'] ?? '';
    final sig = params['sig'] ?? '';
    final pk = params['pk'] ?? '';

    if (v != '1' || d.isEmpty || sig.isEmpty || pk.isEmpty) {
      return const MedicalQrVerificationResult(
        valid: false,
        reason: 'INVALID_FRAGMENT_PARAMETERS',
      );
    }

    try {
      final digestHex = await computeMedicalDigestHex(d);
      final sigBytes = _fromBase64Url(sig);
      final spkiBytes = _fromBase64Url(pk);
      if (sigBytes.length != 64) {
        return const MedicalQrVerificationResult(
          valid: false,
          reason: 'INVALID_SIGNATURE_LENGTH',
        );
      }

      final sigOk = await SosEvidenceService.verifyEcdsaP256P1363(
        entryHash: digestHex,
        signatureBase64: base64Encode(sigBytes),
        spkiBase64: base64Encode(spkiBytes),
      );
      if (!sigOk) {
        return MedicalQrVerificationResult(
          valid: false,
          reason: 'INVALID_SIGNATURE',
          digestHex: digestHex,
        );
      }

      final decodedBytes = _fromBase64Url(d);
      final decodedJson = jsonDecode(utf8.decode(decodedBytes));
      if (decodedJson is! Map) {
        return const MedicalQrVerificationResult(
          valid: false,
          reason: 'INVALID_PAYLOAD_JSON',
        );
      }

      final fpDigest = await _sha256.hash(spkiBytes);
      final fpHex = fpDigest.bytes
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();

      return MedicalQrVerificationResult(
        valid: true,
        payload: Map<String, dynamic>.from(decodedJson),
        keyFingerprint: fpHex,
        digestHex: digestHex,
      );
    } catch (_) {
      return const MedicalQrVerificationResult(
        valid: false,
        reason: 'MALFORMED_QR_PAYLOAD',
      );
    }
  }
}
