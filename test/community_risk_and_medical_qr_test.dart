import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/community_risk_service.dart';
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
  }) async =>
      null; // Use pure-Dart P-256 fallback in test VM
}

class _RecordingApiClient implements BackendApiClient {
  final List<String> getPaths = <String>[];

  @override
  Future<Map<String, dynamic>> get(String path) async {
    getPaths.add(path);
    return <String, dynamic>{
      'risks': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'risk_1',
          'category': 'flood',
          'severity': 'HIGH',
          'title': 'Ngập sâu ngã tư',
          'description': 'Nước dâng 50cm',
          'lat': 21.0285,
          'lng': 105.8542,
          'radiusMeters': 300,
          'expiresAt': '2026-12-24T00:00:00.000Z',
          'createdAt': '2026-12-17T00:00:00.000Z',
        },
      ],
    };
  }

  @override
  Future<Map<String, dynamic>> post(String path, [Map<String, dynamic>? body]) async =>
      <String, dynamic>{'ok': true};

  @override
  Future<Map<String, dynamic>> patch(String path, [Map<String, dynamic>? body]) async =>
      <String, dynamic>{'ok': true};

  @override
  Future<Map<String, dynamic>> put(String path, [Map<String, dynamic>? body]) async =>
      <String, dynamic>{'ok': true};

  @override
  Future<void> delete(String path) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Task 4.1: Privacy-Preserving Community Risk Map & Local Route Hazards', () {
    test('quantizes viewport to coarse 0.05-degree grid before calling GET /api/community-risks', () async {
      final api = _RecordingApiClient();
      final service = CommunityRiskService(apiClientProvider: () => api);

      final coarse = CommunityRiskService.quantizeCoarseBoundingBox(
        minLat: 21.0281,
        maxLat: 21.0299,
        minLng: 105.8531,
        maxLng: 105.8549,
      );
      expect(coarse.minLat, 21.0);
      expect(coarse.maxLat, 21.05);
      expect(coarse.minLng, 105.85);
      expect(coarse.maxLng, 105.9);

      final risks = await service.fetchApprovedRisksForViewport(
        minLat: 21.0281,
        maxLat: 21.0299,
        minLng: 105.8531,
        maxLng: 105.8549,
      );
      expect(risks, hasLength(1));
      expect(api.getPaths.single,
          '/api/community-risks?minLat=21.0&maxLat=21.05&minLng=105.85&maxLng=105.9');
    });

    test('evaluateRouteHazards computes point-to-segment Haversine locally and detects intersected hazards only', () {
      // Straight route from (21.0200, 105.8500) -> (21.0400, 105.8500) (~2.2km north)
      const route = <LatLng>[
        LatLng(21.0200, 105.8500),
        LatLng(21.0300, 105.8500),
        LatLng(21.0400, 105.8500),
      ];

      // Risk A: ~50m east of the route midpoint -> INSIDE 200m radius
      const nearFlood = CommunityRiskPoint(
        id: 'risk_near_flood',
        category: 'flood',
        severity: 'HIGH',
        title: 'Ngập sâu đoạn giữa',
        lat: 21.0250,
        lng: 105.8505,
        radiusMeters: 200,
        expiresAt: '2026-12-24T00:00:00.000Z',
        createdAt: '2026-12-17T00:00:00.000Z',
      );

      // Risk B: right on segment 1 with CRITICAL severity -> INSIDE 150m radius
      const criticalAccident = CommunityRiskPoint(
        id: 'risk_critical_acc',
        category: 'accident',
        severity: 'CRITICAL',
        title: 'Tai nạn nghiêm trọng',
        lat: 21.0350,
        lng: 105.8501,
        radiusMeters: 150,
        expiresAt: '2026-12-24T00:00:00.000Z',
        createdAt: '2026-12-17T00:00:00.000Z',
      );

      // Risk C: ~2.5km away -> OUTSIDE 300m radius
      const farRisk = CommunityRiskPoint(
        id: 'risk_far',
        category: 'poor_lighting',
        severity: 'CRITICAL',
        title: 'Điểm ở xa không liên quan',
        lat: 21.0300,
        lng: 105.8750,
        radiusMeters: 300,
        expiresAt: '2026-12-24T00:00:00.000Z',
        createdAt: '2026-12-17T00:00:00.000Z',
      );

      final warnings = CommunityRiskService.evaluateRouteHazards(
        route,
        const <CommunityRiskPoint>[nearFlood, farRisk, criticalAccident],
      );

      expect(warnings, hasLength(2));
      // Sorted by severity CRITICAL -> HIGH
      expect(warnings[0].risk.id, 'risk_critical_acc');
      expect(warnings[0].distanceMeters, lessThan(25));
      expect(warnings[1].risk.id, 'risk_near_flood');
      expect(warnings[1].distanceMeters, lessThan(100));
    });
  });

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
      expect(bundle.qrUrl.startsWith('http://localhost:5173/medical#v=1&d='), isTrue);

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
      final ok = await EmergencyMedicalService.parseAndVerifyMedicalQr(bundle.qrUrl);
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
          await EmergencyMedicalService.parseAndVerifyMedicalQr(tamperedDataUrl);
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
      expect(storage.store.containsKey('emergency_medical_profile_v1'), isFalse);
      final reloaded = await medicalService.loadProfile();
      expect(reloaded.isConfigured, isFalse);
    });
  });
}
