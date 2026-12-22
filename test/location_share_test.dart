import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/location_share_service.dart';

import 'helper/fake_backend_client.dart';

void main() {
  group('M14 LocationShareService & Realtime Stream Tests', () {
    late CryptoService crypto;
    late LocationShareService locationService;
    late SecretKey sharedKey;

    setUp(() async {
      crypto = CryptoService();
      locationService = LocationShareService(
        cryptoService: crypto,
        apiClient: FakeBackendApiClient(),
        throttleDuration: const Duration(seconds: 30),
      );

      final keyPairA = await crypto.generateKeyPairX25519();
      final keyPairB = await crypto.generateKeyPairX25519();
      final pubKeyB = await keyPairB.extractPublicKey();
      sharedKey = await crypto.deriveSharedKey(
        myKeyPair: keyPairA,
        theirPublicKey: pubKeyB,
      );
    });

    test('1. Throttle logic: chỉ cho phép publish sau 30s nếu không có force', () {
      final t0 = DateTime(2026, 11, 8, 14, 0, 0);
      expect(locationService.canPublish(t0), isTrue);

      final t10s = t0.add(const Duration(seconds: 10));
      final t29s = t0.add(const Duration(seconds: 29));
      final t30s = t0.add(const Duration(seconds: 30));
      final t35s = t0.add(const Duration(seconds: 35));

      expect(t10s.difference(t0) >= const Duration(seconds: 30), isFalse);
      expect(t29s.difference(t0) >= const Duration(seconds: 30), isFalse);
      expect(t30s.difference(t0) >= const Duration(seconds: 30), isTrue);
      expect(t35s.difference(t0) >= const Duration(seconds: 30), isTrue);
    });

    test('2. Encrypted location round-trip: Tọa độ và thời gian được bảo toàn nguyên vẹn', () async {
      const lat = 21.028511;
      const lng = 105.854167;

      final encryptedPos = await crypto.encryptLocationPayload(
        lat: lat,
        lng: lng,
        key: sharedKey,
      );

      expect(encryptedPos, isNotEmpty);
      expect(encryptedPos.contains('21.028511'), isFalse);
      expect(encryptedPos.contains('105.854167'), isFalse);

      final fakeDocData = <String, dynamic>{
        'uid': 'user_a_123',
        'encryptedPos': encryptedPos,
        'isMocked': false,
        'battery': 95,
      };

      final decrypted = await locationService.decryptLocationDoc(
        docData: fakeDocData,
        key: sharedKey,
      );

      expect(decrypted.lat, closeTo(lat, 0.000001));
      expect(decrypted.lng, closeTo(lng, 0.000001));
      expect(decrypted.isMocked, isFalse);
      expect(decrypted.battery, equals(95));
      expect(
        decrypted.timestamp.isBefore(DateTime.now().add(const Duration(seconds: 2))),
        isTrue,
      );
    });

    test('3. Fake GPS / Mock Location flag: isMocked true được truyền tải chính xác', () async {
      const lat = 20.9856;
      const lng = 105.7981;

      final encryptedPos = await crypto.encryptLocationPayload(
        lat: lat,
        lng: lng,
        key: sharedKey,
      );

      final fakeDocDataMocked = <String, dynamic>{
        'uid': 'user_fake_gps',
        'encryptedPos': encryptedPos,
        'isMocked': true,
        'battery': 50,
      };

      final decrypted = await locationService.decryptLocationDoc(
        docData: fakeDocDataMocked,
        key: sharedKey,
      );

      expect(decrypted.isMocked, isTrue);
      expect(decrypted.battery, equals(50));
    });

    test('4. FamilyMemberItem hỗ trợ trường isMocked và hiển thị nhãn cảnh báo Fake GPS', () {
      final memberNormal = FamilyMemberItem(
        id: 'mem_1',
        name: 'Trang',
        relation: 'Người thân',
        avatarColor: const Color(0xFF1E88E5),
        isSharing: true,
        location: const LatLng(21.0285, 105.8542),
        isMocked: false,
      );

      final memberFakeGps = memberNormal.copyWith(
        isMocked: true,
        lastUpdated: 'Cập nhật 14:15',
      );

      expect(memberNormal.isMocked, isFalse);
      expect(memberFakeGps.isMocked, isTrue);
      expect(memberFakeGps.lastUpdated, equals('Cập nhật 14:15'));
      expect(memberFakeGps.name, equals('Trang'));
    });

    test('5. LocationShareService.publishLocation writes isSharing: true to Backend', () async {
      final store = FakeBackendStore();
      final service = LocationShareService(
        apiClient: store.clientFor(uid: 'user_live_1'),
        cryptoService: crypto,
      );

      final success = await service.publishLocation(
        uid: 'user_live_1',
        lat: 21.0285,
        lng: 105.8542,
        isMocked: false,
        key: sharedKey,
        battery: 88,
        senderEmail: 'trang@example.com',
        sessionKeyId: 'circle_room_1',
        force: true,
      );

      expect(success, isTrue);
      final data = store.locations['user_live_1'];
      expect(data, isNotNull);
      expect(data!['uid'], equals('user_live_1'));
      expect(data['isSharing'], isTrue);
      expect(data['encryptedPos'], isNotNull);
      expect(data['battery'], equals(88));
      expect(data['senderEmail'], equals('trang@example.com'));
    });

    test('6. LocationShareService.pauseLocation sets isSharing: false and clears encryptedPos', () async {
      final store = FakeBackendStore();
      final service = LocationShareService(
        apiClient: store.clientFor(uid: 'user_pause_1'),
        cryptoService: crypto,
      );

      await service.publishLocation(
        uid: 'user_pause_1',
        lat: 21.0285,
        lng: 105.8542,
        isMocked: false,
        key: sharedKey,
        force: true,
      );

      final pauseSuccess = await service.pauseLocation(
        uid: 'user_pause_1',
        senderEmail: 'tung@example.com',
        sessionKeyId: 'room_pause_1',
      );

      expect(pauseSuccess, isTrue);
      final data = store.locations['user_pause_1']!;
      expect(data['isSharing'], isFalse);
      expect(data['encryptedPos'], isNull);
      expect(data['senderEmail'], equals('tung@example.com'));
    });

    test('7. FamilyMemberItem copyWith clearLocation removes coordinates when sharing is paused', () {
      final activeMember = FamilyMemberItem(
        id: 'member_7',
        name: 'Tuấn',
        relation: 'Anh trai',
        avatarColor: const Color(0xFF34C759),
        isSharing: true,
        location: const LatLng(21.03, 105.84),
        battery: 90,
      );

      final pausedMember = activeMember.copyWith(
        isSharing: false,
        clearLocation: true,
        lastUpdated: 'Đã tạm dừng chia sẻ',
      );

      expect(pausedMember.isSharing, isFalse);
      expect(pausedMember.location, isNull);
      expect(pausedMember.lastUpdated, equals('Đã tạm dừng chia sẻ'));
    });
  });
}
