import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/data/services/emergency_medical_service.dart';
import 'package:sos_safe_family/data/services/native_security_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/data/services/sos_evidence_service.dart';

class _InMemoryStorage extends SecureStorageService {
  final Map<String, String> store = <String, String>{};

  @override
  Future<String> getOrCreateDeviceId() async => 'dev-task-4-1';

  @override
  Future<void> saveEmergencyMedicalProfileJson(String jsonString) async {
    store['emergency_medical_profile_v1'] = jsonString;
  }

  @override
  Future<String?> getEmergencyMedicalProfileJson() async =>
      store['emergency_medical_profile_v1'];

  @override
  Future<void> deleteEmergencyMedicalProfile() async {
    store.remove('emergency_medical_profile_v1');
  }

  @override
  Future<void> wipeAllSensitiveData(String uid) async {
    await super.wipeAllSensitiveData(uid);
    store.remove('emergency_medical_profile_v1');
  }
}

class _StubNativeSecurity extends NativeSecurityService {
  const _StubNativeSecurity();

  @override
  Future<HardwareSigningKeyInfo?> ensureSigningKeyPair({
    String alias = NativeSecurityService.defaultSigningKeyAlias,
  }) async => null; // Use pure-Dart P-256 fallback in test VM
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Task 4.1: Emergency Medical QR (Least Privilege, ECDSA P-256 & Zero-Server-PHI)', () {
    test('enforces Least Privilege, signs ECDSA P-256 QR fragment, detects 1-byte tamper, and wipes on REMOTE_WIPE', () async {
      final storage = _InMemoryStorage();
      final evidenceService = SosEvidenceService(
        apiClientProvider: () => null,
        secureStorage: storage,
        currentUidProvider: () => 'alice_uid',
        nativeSecurity: const _StubNativeSecurity(),
      );
      final medicalService = EmergencyMedicalService(
        secureStorage: storage,
        evidenceService: evidenceService,
        webPortalBaseUrl: 'http://localhost:5173',
      );

      const profile = EmergencyMedicalProfile(
        displayName: 'Nguyễn Thị Alice',
        bloodType: 'O+',
        allergies: 'Dị ứng Penicillin',
        medicalConditions: 'Hen suyễn nhẹ',
        medications: 'SECRET_MEDICATION_DO_NOT_EXPORT',
        emergencyContactName: 'Nguyễn Văn Bố',
        emergencyContactPhone: '0901234567',
        criticalNotes: 'SECRET_NOTE_DO_NOT_EXPORT',
        visibility: EmergencyQrVisibilityConfig(
          showBloodType: true,
          showAllergies: true,
          showConditions: true,
          showMedications: false, // TẮT -> không được xuất hiện trong QR
          showEmergencyContact: true,
          showNotes: false, // TẮT -> không được xuất hiện trong QR
          allowLockScreenBypass: true,
        ),
      );

      await medicalService.saveProfile(profile);
      expect(storage.store.containsKey('emergency_medical_profile_v1'), isTrue);

      final bundle = await medicalService.generateSignedMedicalQr();
      expect(
        bundle.qrUrl.startsWith('http://localhost:5173/medical#v=1&d='),
        isTrue,
      );

      // Least Privilege verification: disabled fields MUST NOT appear anywhere in payload or QR URL
      expect(bundle.payloadMap['bt'], 'O+');
      expect(bundle.payloadMap['al'], 'Dị ứng Penicillin');
      expect(bundle.payloadMap['cd'], 'Hen suyễn nhẹ');
      expect(bundle.payloadMap['ec'], 'Nguyễn Văn Bố');
      expect(bundle.payloadMap['ep'], '0901234567');
      expect(bundle.payloadMap.containsKey('md'), isFalse);
      expect(bundle.payloadMap.containsKey('nt'), isFalse);
      expect(bundle.qrUrl.contains('SECRET_MEDICATION'), isFalse);
      expect(bundle.qrUrl.contains('SECRET_NOTE'), isFalse);

      // Offline ECDSA P-256 verification succeeds
      final ok = await EmergencyMedicalService.parseAndVerifyMedicalQr(
        bundle.qrUrl,
      );
      expect(ok.valid, isTrue);
      expect(ok.payload?['bt'], 'O+');
      expect(ok.payload?['al'], 'Dị ứng Penicillin');
      expect(ok.keyFingerprint?.length, 64);

      // Negative Tamper Test 1: flip 1 char in `d=` payload
      final tamperedChar = bundle.dataBase64Url.endsWith('A') ? 'B' : 'A';
      final tamperedData =
          '${bundle.dataBase64Url.substring(0, bundle.dataBase64Url.length - 1)}$tamperedChar';
      final tamperedDataUrl =
          'http://localhost:5173/medical#v=1&d=$tamperedData&sig=${bundle.signatureBase64Url}&pk=${bundle.publicKeySpkiBase64Url}';
      final tamperDataRes =
          await EmergencyMedicalService.parseAndVerifyMedicalQr(
            tamperedDataUrl,
          );
      expect(tamperDataRes.valid, isFalse);
      expect(tamperDataRes.payload, isNull);

      // Negative Tamper Test 2: flip 1 char in `sig=`
      final badSigChar = bundle.signatureBase64Url.endsWith('A') ? 'B' : 'A';
      final tamperedSig =
          '${bundle.signatureBase64Url.substring(0, bundle.signatureBase64Url.length - 1)}$badSigChar';
      final tamperedSigUrl =
          'http://localhost:5173/medical#v=1&d=${bundle.dataBase64Url}&sig=$tamperedSig&pk=${bundle.publicKeySpkiBase64Url}';
      final tamperSigRes =
          await EmergencyMedicalService.parseAndVerifyMedicalQr(tamperedSigUrl);
      expect(tamperSigRes.valid, isFalse);
      expect(tamperSigRes.payload, isNull);

      // REMOTE_WIPE clears local medical PHI completely
      await storage.wipeAllSensitiveData('alice_uid');
      expect(
        storage.store.containsKey('emergency_medical_profile_v1'),
        isFalse,
      );
      final reloaded = await medicalService.loadProfile();
      expect(reloaded.isConfigured, isFalse);
    });
  });
}
