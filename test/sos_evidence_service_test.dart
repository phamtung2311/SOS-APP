import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/device_mdm_service.dart';
import 'package:sos_safe_family/data/services/encrypted_local_db_service.dart';
import 'package:sos_safe_family/data/services/native_security_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/data/services/sos_evidence_service.dart';

class _InMemorySecureStorage extends SecureStorageService {
  final Map<String, String> _map = <String, String>{};
  bool wipedCalled = false;

  @override
  Future<String> getOrCreateDeviceId() async =>
      _map.putIfAbsent('device_id_v1', () => 'test-device-keystore-001');

  @override
  Future<void> wipeAllSensitiveData(String uid) async {
    wipedCalled = true;
    _map.removeWhere((k, _) => k != 'device_id_v1');
  }
}

class _TrackingNativeSecurity extends NativeSecurityService {
  _TrackingNativeSecurity();

  int deleteSigningKeyCalls = 0;

  @override
  Future<DeviceIntegrityReport> checkDeviceIntegrityReport({
    String? expectedApkSha256Override,
  }) async =>
      DeviceIntegrityReport.safe;

  @override
  Future<DeviceInfo> getDeviceInfo() async => const DeviceInfo(
        deviceModel: 'Pixel 8',
        manufacturer: 'Google',
        osVersion: '14',
        sdkInt: 34,
      );

  @override
  Future<HardwareSigningKeyInfo?> ensureSigningKeyPair({
    String alias = NativeSecurityService.defaultSigningKeyAlias,
  }) async =>
      null; // Trigger pure-Dart P-256 fallback in unit test environment

  @override
  Future<bool> deleteSigningKeyPair({
    String alias = NativeSecurityService.defaultSigningKeyAlias,
  }) async {
    deleteSigningKeyCalls += 1;
    return true;
  }
}

class _FakeEvidenceApiClient implements BackendApiClient {
  final List<Map<String, dynamic>> requests = <Map<String, dynamic>>[];
  final Map<String, List<Map<String, dynamic>>> ledgerBySosId =
      <String, List<Map<String, dynamic>>>{};
  final Map<String, Map<String, dynamic>> sosById =
      <String, Map<String, dynamic>>{};

  @override
  Future<Map<String, dynamic>> get(String path) async {
    requests.add(<String, dynamic>{'method': 'GET', 'path': path});
    final evMatch = RegExp(r'^/api/sos-events/([^/]+)/evidence$').firstMatch(path);
    if (evMatch != null) {
      final sosId = evMatch.group(1)!;
      return <String, dynamic>{
        'sosId': sosId,
        'entries': ledgerBySosId[sosId] ?? <Map<String, dynamic>>[],
      };
    }
    final sosMatch = RegExp(r'^/api/sos-events/([^/]+)$').firstMatch(path);
    if (sosMatch != null) {
      final sosId = sosMatch.group(1)!;
      return <String, dynamic>{
        'event': sosById[sosId] ?? <String, dynamic>{},
      };
    }
    return <String, dynamic>{};
  }

  @override
  Future<Map<String, dynamic>> post(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    requests.add(<String, dynamic>{
      'method': 'POST',
      'path': path,
      'body': body == null ? null : Map<String, dynamic>.from(body),
    });
    final evMatch = RegExp(r'^/api/sos-events/([^/]+)/evidence$').firstMatch(path);
    if (evMatch != null && body != null) {
      final sosId = evMatch.group(1)!;
      ledgerBySosId
          .putIfAbsent(sosId, () => <Map<String, dynamic>>[])
          .add(Map<String, dynamic>.from(body));
      return <String, dynamic>{'entry': body, 'evidenceCount': ledgerBySosId[sosId]!.length};
    }
    return <String, dynamic>{'ok': true};
  }

  @override
  Future<Map<String, dynamic>> patch(
    String path, [
    Map<String, dynamic>? body,
  ]) async =>
      <String, dynamic>{'ok': true};

  @override
  Future<Map<String, dynamic>> put(
    String path, [
    Map<String, dynamic>? body,
  ]) async =>
      <String, dynamic>{'ok': true};

  @override
  Future<void> delete(String path) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Task 3.2: SosEvidenceService (ECDSA P-256 IEEE P1363 & 2-Layer Verification)', () {
    test('creates valid 3-link chain (SOS_CREATED -> AUDIO_ATTACHED -> SOS_RESOLVED) and passes 2-layer verification', () async {
      final storage = _InMemorySecureStorage();
      final api = _FakeEvidenceApiClient();
      final service = SosEvidenceService(
        apiClientProvider: () => api,
        secureStorage: storage,
        currentUidProvider: () => 'alice_uid',
        nativeSecurity: _TrackingNativeSecurity(),
      );

      const sosId = 'sos_mobile_chain_001';
      const encEvent = 'E2EE_CIPHER_EVENT_ABC';
      const encLoc = 'E2EE_CIPHER_LOC_XYZ';
      const encAudio = 'E2EE_CIPHER_AUDIO_15S';

      // Link #0: SOS_CREATED (without audio yet)
      final e0 = await service.buildInitialSosCreatedEvidence(
        sosId: sosId,
        encryptedEvent: encEvent,
        encryptedLocation: encLoc,
        triggerSource: 'manual',
      );
      expect(e0, isNotNull);
      expect(e0!.seq, 0);
      expect(e0.prevHash, SosEvidenceService.genesisPrevHash);
      expect(e0.entryHash.length, 64);
      expect(e0.payloadHash.length, 64);
      expect(base64Decode(e0.signature).length, 64); // IEEE P1363 raw 64 bytes
      expect(base64Decode(e0.signingPublicKeySpki).length, 91); // X.509 SPKI P-256

      // Link #1: AUDIO_ATTACHED
      final e1 = await service.createSignedEntry(
        sosId: sosId,
        eventType: 'AUDIO_ATTACHED',
        encryptedAudio: encAudio,
      );
      expect(e1.seq, 1);
      expect(e1.prevHash, e0.entryHash);

      // Link #2: SOS_RESOLVED
      final e2 = await service.createSignedEntry(
        sosId: sosId,
        eventType: 'SOS_RESOLVED',
      );
      expect(e2.seq, 2);
      expect(e2.prevHash, e1.entryHash);

      // 2-Layer Verification (Layer 1: Chain + ECDSA P-256 | Layer 2: Ciphertext Binding)
      final report = await service.verifySosEvidenceBundle(
        sosId: sosId,
        entries: <SosEvidenceEntry>[e0, e1, e2],
        expectedEncryptedEvent: encEvent,
        expectedEncryptedLocation: encLoc,
        expectedEncryptedAudio: encAudio,
        expectedTriggerSource: 'manual',
      );

      expect(report.valid, isTrue);
      expect(report.totalEntries, 3);
      expect(report.brokenAtSeq, isNull);
      expect(report.ciphertextBindingChecked, isTrue);
      expect(report.ciphertextBindingValid, isTrue);
      for (final check in report.entries) {
        expect(check.seqValid, isTrue);
        expect(check.prevHashValid, isTrue);
        expect(check.hashValid, isTrue);
        expect(check.signatureValid, isTrue);
        expect(check.valid, isTrue);
      }
    });

    test('Negative Tamper Test: detects 1-byte tamper in encryptedLocation (Layer 2 Ciphertext Binding mismatch)', () async {
      final storage = _InMemorySecureStorage();
      final service = SosEvidenceService(
        apiClientProvider: () => null,
        secureStorage: storage,
        currentUidProvider: () => 'alice_uid',
        nativeSecurity: _TrackingNativeSecurity(),
      );

      const sosId = 'sos_tamper_cipher_001';
      final e0 = await service.buildInitialSosCreatedEvidence(
        sosId: sosId,
        encryptedEvent: 'ENC_EVT_OK',
        encryptedLocation: 'ENC_LOC_ORIGINAL',
        triggerSource: 'manual',
      );

      // Server or MITM swaps 1 char in encryptedLocation ciphertext
      final report = await service.verifySosEvidenceBundle(
        sosId: sosId,
        entries: <SosEvidenceEntry>[e0!],
        expectedEncryptedEvent: 'ENC_EVT_OK',
        expectedEncryptedLocation: 'ENC_LOC_ORIGINA!', // 1-byte tampered
        expectedTriggerSource: 'manual',
      );

      expect(report.valid, isFalse);
      expect(report.ciphertextBindingChecked, isTrue);
      expect(report.ciphertextBindingValid, isFalse);
      expect(report.brokenAtSeq, 0);
      expect(report.reason, 'CIPHERTEXT_PAYLOAD_MISMATCH');
      // Layer 1 chain & signature were still valid, proving Layer 2 caught the ciphertext swap!
      expect(report.entries.first.hashValid, isTrue);
      expect(report.entries.first.signatureValid, isTrue);
      expect(report.entries.first.ciphertextBindingValid, isFalse);
    });

    test('Negative Tamper Test: detects 1-byte tamper in ECDSA P-256 signature and broken prevHash', () async {
      final storage = _InMemorySecureStorage();
      final service = SosEvidenceService(
        apiClientProvider: () => null,
        secureStorage: storage,
        currentUidProvider: () => 'alice_uid',
        nativeSecurity: _TrackingNativeSecurity(),
      );

      const sosId = 'sos_tamper_sig_001';
      final e0 = await service.buildInitialSosCreatedEvidence(
        sosId: sosId,
        encryptedEvent: 'ENC_EVT',
        encryptedLocation: 'ENC_LOC',
      );
      final e1 = await service.createSignedEntry(
        sosId: sosId,
        eventType: 'SOS_RESOLVED',
      );

      // Flip 1 byte in signature of e1
      final sigBytes = Uint8List.fromList(base64Decode(e1.signature));
      sigBytes[10] ^= 0x01;
      final tamperedSigEntry = SosEvidenceEntry(
        sosId: e1.sosId,
        seq: e1.seq,
        eventType: e1.eventType,
        senderUid: e1.senderUid,
        deviceId: e1.deviceId,
        capturedAt: e1.capturedAt,
        payloadHash: e1.payloadHash,
        prevHash: e1.prevHash,
        entryHash: e1.entryHash,
        signature: base64Encode(sigBytes),
        signingPublicKeySpki: e1.signingPublicKeySpki,
        signingKeyFingerprint: e1.signingKeyFingerprint,
      );

      final sigReport = await service.verifySosEvidenceBundle(
        sosId: sosId,
        entries: <SosEvidenceEntry>[e0!, tamperedSigEntry],
      );
      expect(sigReport.valid, isFalse);
      expect(sigReport.brokenAtSeq, 1);
      expect(sigReport.reason, 'INVALID_SIGNATURE');
      expect(sigReport.entries[1].signatureValid, isFalse);

      // Tamper prevHash link
      final brokenChainEntry = SosEvidenceEntry(
        sosId: e1.sosId,
        seq: e1.seq,
        eventType: e1.eventType,
        senderUid: e1.senderUid,
        deviceId: e1.deviceId,
        capturedAt: e1.capturedAt,
        payloadHash: e1.payloadHash,
        prevHash: 'f' * 64,
        entryHash: e1.entryHash,
        signature: e1.signature,
        signingPublicKeySpki: e1.signingPublicKeySpki,
        signingKeyFingerprint: e1.signingKeyFingerprint,
      );
      final chainReport = await service.verifySosEvidenceBundle(
        sosId: sosId,
        entries: <SosEvidenceEntry>[e0, brokenChainEntry],
      );
      expect(chainReport.valid, isFalse);
      expect(chainReport.brokenAtSeq, 1);
      expect(chainReport.reason, 'PREV_HASH_MISMATCH');
      expect(chainReport.entries[1].prevHashValid, isFalse);
    });

    test('REMOTE_WIPE invokes deleteSigningKeyPair to destroy Android Keystore signing key', () async {
      final storage = _InMemorySecureStorage();
      final nativeSecurity = _TrackingNativeSecurity();
      final api = _FakeEvidenceApiClient();
      final localDb = EncryptedLocalDbService(
        crypto: CryptoService(),
        secureStorage: storage,
      );
      final evidenceService = SosEvidenceService(
        apiClientProvider: () => api,
        secureStorage: storage,
        currentUidProvider: () => 'alice_uid',
        nativeSecurity: nativeSecurity,
      );

      // Register device sends signingPublicKeySpki & signingKeyFingerprint
      bool logoutCalled = false;
      final mdm = DeviceMdmService(
        apiClientProvider: () => api,
        secureStorage: storage,
        encryptedLocalDb: localDb,
        nativeSecurity: nativeSecurity,
        currentUidProvider: () => 'alice_uid',
        signingKeyProvider: evidenceService.ensureSigningIdentity,
        onWipeSigningKey: evidenceService.deleteSigningIdentity,
        onForceWipeLogout: (_) async {
          logoutCalled = true;
        },
      );

      await mdm.registerCurrentDevice();
      final regReq = api.requests.firstWhere(
        (r) => r['path'] == '/api/devices/register',
      );
      final regBody = regReq['body'] as Map<String, dynamic>;
      expect(regBody['signingPublicKeySpki'], isA<String>());
      expect((regBody['signingKeyFingerprint'] as String).length, 64);

      // Execute REMOTE_WIPE command
      final executed = await mdm.executeCommand(<String, dynamic>{
        'commandId': 'cmd_wipe_signing_001',
        'commandType': 'REMOTE_WIPE',
        'targetDeviceId': 'test-device-keystore-001',
        'reason': 'Lost phone — wipe signing keys',
      });

      expect(executed, isTrue);
      expect(storage.wipedCalled, isTrue);
      expect(nativeSecurity.deleteSigningKeyCalls, 1);
      expect(logoutCalled, isTrue);
    });

    test('Cross-platform interoperability: verifies real Node.js crypto ECDSA P-256 IEEE P1363 vector & hashes', () async {
      final service = SosEvidenceService(
        apiClientProvider: () => null,
        secureStorage: _InMemorySecureStorage(),
        currentUidProvider: () => 'alice_uid',
        nativeSecurity: _TrackingNativeSecurity(),
      );

      const vectorEntry = SosEvidenceEntry(
        id: 'ev_e483d4f3-d855-433c-a4ca-ec6c73d68c49',
        sosId: 'sos_cross_platform_vec_001',
        seq: 0,
        eventType: 'DEAD_MAN_TRIGGERED',
        senderUid: 'alice_uid',
        deviceId: 'server-watchdog',
        capturedAt: '2026-12-17T03:45:00.000Z',
        payloadHash:
            '880f67eb725fff72895074fcfb6604316f97e050cfd54f6cd18f676925c71c74',
        prevHash: SosEvidenceService.genesisPrevHash,
        entryHash:
            '24840f860656e4de1d0a37b1842c10163dbaf8946d9e343fc2e2042f2643027b',
        signature:
            'PEe4jXd228F84c8nTC/cStpNQQSruwnAsTVmuYY3oSm3DYhHrjqtwYcNzfSrLLdWyx97tlRUb3yxsXdn9Wwa9w==',
        signerType: 'server_watchdog',
        signingPublicKeySpki:
            'MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEa+mVj3KLZ9NgBCc6NWC2g6IGVxnSNH88z/Ehv3U4sNx6wx9cdHacMFOG6tydvzU1kZCGO499NxCYk2ponywlTQ==',
        signingKeyFingerprint:
            'c38647715a51774c04e3a6d3936cb3db54d3ffac778805fcdfd67d00f8359597',
      );

      final report = await service.verifySosEvidenceBundle(
        sosId: 'sos_cross_platform_vec_001',
        entries: const <SosEvidenceEntry>[vectorEntry],
        expectedEncryptedEvent: 'ENC_EVT_XPLAT',
        expectedEncryptedLocation: 'ENC_LOC_XPLAT',
        expectedEncryptedAudio: '',
        expectedTriggerSource: 'dead_man_switch',
      );

      expect(report.valid, isTrue);
      expect(report.ciphertextBindingChecked, isTrue);
      expect(report.ciphertextBindingValid, isTrue);
      expect(report.entries.single.hashValid, isTrue);
      expect(report.entries.single.signatureValid, isTrue);
    });
  });
}
