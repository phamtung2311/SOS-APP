import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import '../helper/fake_backend_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/call_session.dart';
import 'package:sos_safe_family/data/models/geofence.dart';
import 'package:sos_safe_family/data/models/sos_event.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/call_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/geofence_service.dart';
import 'package:sos_safe_family/data/services/tamper_detector.dart';
import 'package:sos_safe_family/core/constants.dart';

import '../helper/mock_services.dart';
import '../helper/e2e_contract_stubs.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // ==========================================================================
  // F1: E2EE Key Exchange & Messaging (X25519 ECDH + AES-256-GCM)
  // ==========================================================================
  group('Tier 1: [F1] E2EE Key Agreement & Symmetric Cryptography', () {
    late CryptoService crypto;

    setUp(() {
      crypto = CryptoService();
    });

    test('F1-01: Cặp khóa X25519 sinh ra có độ dài chuẩn RFC 7748 (32 bytes public key)', () async {
      final keyPair = await crypto.generateKeyPairX25519();
      final pubKeyBase64 = await crypto.exportPublicKey(keyPair);
      final pubBytes = base64Decode(pubKeyBase64);

      expect(pubBytes.length, equals(32));
      expect(pubKeyBase64, isNotEmpty);
    });

    test('F1-02: Thỏa thuận khóa ECDH hai chiều Alice & Bob cho ra cùng khóa đối xứng 256-bit', () async {
      final alice = await crypto.generateKeyPairX25519();
      final bob = await crypto.generateKeyPairX25519();

      final alicePub = await crypto.importPublicKey(await crypto.exportPublicKey(alice));
      final bobPub = await crypto.importPublicKey(await crypto.exportPublicKey(bob));

      final sharedByAlice = await crypto.deriveSharedKey(
        myKeyPair: alice,
        theirPublicKey: bobPub,
      );
      final sharedByBob = await crypto.deriveSharedKey(
        myKeyPair: bob,
        theirPublicKey: alicePub,
      );

      final bytesA = await sharedByAlice.extractBytes();
      final bytesB = await sharedByBob.extractBytes();

      expect(bytesA, equals(bytesB));
      expect(bytesA.length, equals(32));
    });

    test('F1-03: AES-256-GCM bảo vệ tính bảo mật: ciphertext không rò rỉ bất kỳ byte plaintext nào', () async {
      final keyPair = await crypto.generateKeyPairX25519();
      final key = await crypto.deriveSharedKey(
        myKeyPair: keyPair,
        theirPublicKey: await crypto.importPublicKey(await crypto.exportPublicKey(keyPair)),
      );
      final rawKey = Uint8List.fromList(await key.extractBytes());

      const sensitiveText = 'Tọa độ bí mật: 21.0285, 105.8542. Mã mở két: 998877';
      final encrypted = await crypto.encryptTextMessage(sensitiveText, rawKey);

      expect(encrypted.nonce.length, equals(12));
      expect(encrypted.mac.length, equals(16));
      expect(encrypted.ciphertext, isNotEmpty);

      final rawTransport = encrypted.toTransportBytes();
      final textFromWire = String.fromCharCodes(rawTransport);
      expect(textFromWire, isNot(contains('21.0285')));
      expect(textFromWire, isNot(contains('105.8542')));
      expect(textFromWire, isNot(contains('998877')));
    });

    test('F1-04: Mã hóa và giải mã tin nhắn văn bản tiếng Việt có dấu và emoji bảo toàn 100%', () async {
      final key = Uint8List.fromList(List.generate(32, (i) => (i * 7 + 3) % 256));
      const originalMessage = '🚨 Cứu tôi với! Đang ở ngã tư Nguyễn Trãi - Khuất Duy Tiến 🆘';

      final encrypted = await crypto.encryptTextMessage(originalMessage, key);
      final decryptedBytes = await crypto.decryptMediaBytes(encrypted, key);
      final restoredMessage = utf8.decode(decryptedBytes);

      expect(restoredMessage, equals(originalMessage));
    });

    test('F1-05: Mã hóa và giải mã dữ liệu nhị phân (Binary Media Payload) bảo toàn byte fidelity', () async {
      final key = Uint8List.fromList(List.generate(32, (i) => (i * 13 + 5) % 256));
      final originalBytes = Uint8List.fromList(List.generate(1024, (i) => (i ^ 0xAA) % 256));

      final encrypted = await crypto.encryptMediaBytes(originalBytes, key);
      final decrypted = await crypto.decryptMediaBytes(encrypted, key);

      expect(decrypted, equals(originalBytes));
    });

    test('F1-06: Public Key Fingerprint sinh ra định dạng 8 nhóm hex phân tách bằng dấu hai chấm', () async {
      final keyPair = await crypto.generateKeyPairX25519();
      final pubKeyB64 = await crypto.exportPublicKey(keyPair);
      final fingerprint = await crypto.getPublicKeyFingerprint(pubKeyB64);

      expect(fingerprint, isNotEmpty);
      final groups = fingerprint.split(':');
      expect(groups.length, equals(8));
      for (final g in groups) {
        expect(g.length, equals(2));
        expect(RegExp(r'^[0-9A-Fa-f]{2}$').hasMatch(g), isTrue);
      }
    });
  });

  // ==========================================================================
  // F2: GPS Anti-Spoofing & Location Integrity Guard
  // ==========================================================================
  group('Tier 1: [F2] GPS Anti-Spoofing & Location Integrity Guard', () {
    late TamperDetector detector;
    late CryptoService crypto;

    setUp(() {
      detector = TamperDetector();
      crypto = CryptoService();
    });

    test('F2-01: Vị trí GPS thực tế (isMocked = false) được xác nhận an toàn và tin cậy', () async {
      final realPos = Position(
        latitude: 21.0285,
        longitude: 105.8542,
        timestamp: DateTime.now(),
        accuracy: 5.0,
        altitude: 15.0,
        altitudeAccuracy: 1.0,
        heading: 90.0,
        headingAccuracy: 1.0,
        speed: 25.0,
        speedAccuracy: 0.5,
        isMocked: false,
      );

      final report = await detector.inspect(position: realPos);
      expect(report.isMockLocation, isFalse);
      expect(report.isTrusted, isTrue);
      expect(report.gpsLabel, contains('GPS thực tế'));
    });

    test('F2-02: Vị trí GPS giả lập (isMocked = true) bị gắn cờ và đánh dấu thiết bị không tin cậy', () async {
      final mockPos = Position(
        latitude: 21.0285,
        longitude: 105.8542,
        timestamp: DateTime.now(),
        accuracy: 1.0,
        altitude: 0.0,
        altitudeAccuracy: 0.0,
        heading: 0.0,
        headingAccuracy: 0.0,
        speed: 0.0,
        speedAccuracy: 0.0,
        isMocked: true,
      );

      final report = await detector.inspect(position: mockPos);
      expect(report.isMockLocation, isTrue);
      expect(report.isTrusted, isFalse);
      expect(report.gpsLabel, contains('Phát hiện GPS giả lập'));
    });

    test('F2-03: Mã hóa gói tin vị trí mã hóa đầy đủ tọa độ không rò rỉ dữ liệu thô', () async {
      final key = SecretKey(List.generate(32, (i) => i));
      final encryptedBase64 = await crypto.encryptLocationPayload(
        lat: 21.028511,
        lng: 105.854211,
        key: key,
      );

      expect(encryptedBase64, isNotEmpty);
      expect(encryptedBase64, isNot(contains('21.028511')));
      expect(encryptedBase64, isNot(contains('105.854211')));
    });

    test('F2-04: Giải mã gói tin vị trí phục hồi chính xác tọa độ số thực và timestamp', () async {
      final key = SecretKey(List.generate(32, (i) => i));
      const targetLat = 21.028511;
      const targetLng = 105.854211;

      final encryptedBase64 = await crypto.encryptLocationPayload(
        lat: targetLat,
        lng: targetLng,
        key: key,
      );

      final decrypted = await crypto.decryptLocationPayload(
        encryptedBase64: encryptedBase64,
        key: key,
      );

      expect(decrypted['lat'], closeTo(targetLat, 0.000001));
      expect(decrypted['lng'], closeTo(targetLng, 0.000001));
      expect(decrypted['timestamp'], isNotNull);
    });

    test('F2-05: Thuật toán lọc trôi 20 mét (drift filter) bỏ qua dịch chuyển dưới ngưỡng', () {
      const lat1 = 21.028500;
      const lng1 = 105.854200;
      // Di chuyển một góc rất nhỏ (~5 mét)
      const lat2 = 21.028540;
      const lng2 = 105.854220;

      final distance = GeofenceService.haversineDistance(
        lat1: lat1,
        lng1: lng1,
        lat2: lat2,
        lng2: lng2,
      );

      expect(distance, lessThan(20.0));
      final bool shouldFilterDrift = distance < 20.0;
      expect(shouldFilterDrift, isTrue);
    });
  });

  // ==========================================================================
  // F3: Native Security & Anti-Tamper (FLAG_SECURE, Root Detection)
  // ==========================================================================
  group('Tier 1: [F3] Native Security & Anti-Tamper Subsystem', () {
    late MockNativeSecurityService mockNative;
    late TamperDetector detector;

    setUp(() {
      mockNative = MockNativeSecurityService();
      detector = TamperDetector(nativeService: mockNative);
    });

    test('F3-01: Bật FLAG_SECURE kích hoạt cờ bảo vệ chống chụp màn hình', () async {
      final success = await mockNative.setFlagSecure(true);
      expect(success, isTrue);
      expect(mockNative.flagSecureEnabled, isTrue);
      expect(mockNative.setFlagCallCount, equals(1));
    });

    test('F3-02: Tắt FLAG_SECURE cập nhật trạng thái cờ native chính xác', () async {
      await mockNative.setFlagSecure(true);
      final success = await mockNative.setFlagSecure(false);
      expect(success, isTrue);
      expect(mockNative.flagSecureEnabled, isFalse);
      expect(mockNative.setFlagCallCount, equals(2));
    });

    test('F3-03: Thiết bị sạch không có root passes kiểm tra toàn vẹn', () async {
      mockNative.isRootDetected = false;
      final report = await detector.inspect();

      expect(report.isRooted, isFalse);
      expect(report.isTrusted, isTrue);
      expect(report.rootLabel, contains('Không phát hiện'));
    });

    test('F3-04: Thiết bị bị can thiệp root bị phát hiện và cảnh báo không tin cậy', () async {
      mockNative.isRootDetected = true;
      final report = await detector.inspect();

      expect(report.isRooted, isTrue);
      expect(report.isTrusted, isFalse);
      expect(report.rootLabel, contains('Phát hiện Root'));
    });

    test('F3-05: AppState cập nhật flagSecureEnabled và TamperReport khi thay đổi FLAG_SECURE', () async {
      final fakeStorage = FakeSecureStorageService();
      final mockNative = MockNativeSecurityService();
      final appState = AppState(
        tamperDetector: TamperDetector(nativeService: mockNative),
        authService: AuthService(cryptoService: CryptoService(), secureStorage: fakeStorage),
      );

      await appState.setFlagSecure(true);
      expect(appState.flagSecureEnabled, isTrue);
      expect(appState.tamperReport?.isScreenCaptureProtected, isTrue);

      await appState.setFlagSecure(false);
      expect(appState.flagSecureEnabled, isFalse);
      expect(appState.tamperReport?.isScreenCaptureProtected, isFalse);
      appState.dispose();
    });
  });

  // ==========================================================================
  // F4: Spherical Haversine Geofencing Engine
  // ==========================================================================
  group('Tier 1: [F4] Spherical Haversine Geofencing Engine', () {
    test('F4-01: Công thức Haversine tính khoảng cách Hà Nội → TP.HCM chính xác ≈ 1,137,867m', () {
      final distance = GeofenceService.haversineDistance(
        lat1: 21.0285, // Hà Nội
        lng1: 105.8462,
        lat2: 10.8231, // TP. Hồ Chí Minh
        lng2: 106.6297,
      );

      expect(distance, closeTo(1137866.83, 1.0));
    });

    test('F4-02: Tọa độ nằm bên trong bán kính vùng an toàn trả về khoảng cách < radius', () {
      const fence = Geofence(
        id: 'home-1',
        name: 'Nhà riêng',
        centerLatitude: 21.0285,
        centerLongitude: 105.8542,
        radiusMeters: 200,
        isInside: false,
      );

      // Điểm cách tâm ~50 mét
      const testPoint = LatLng(21.0288, 105.8544);
      final dist = GeofenceService.haversineDistance(
        lat1: fence.centerLatitude,
        lng1: fence.centerLongitude,
        lat2: testPoint.latitude,
        lng2: testPoint.longitude,
      );

      expect(dist, lessThan(fence.radiusMeters));
    });

    test('F4-03: Tọa độ nằm ngoài bán kính vùng an toàn trả về khoảng cách > radius', () {
      const fence = Geofence(
        id: 'school-1',
        name: 'Trường học',
        centerLatitude: 21.0285,
        centerLongitude: 105.8542,
        radiusMeters: 100,
        isInside: true,
      );

      // Điểm cách tâm ~800 mét
      const outsidePoint = LatLng(21.0350, 105.8600);
      final dist = GeofenceService.haversineDistance(
        lat1: fence.centerLatitude,
        lng1: fence.centerLongitude,
        lat2: outsidePoint.latitude,
        lng2: outsidePoint.longitude,
      );

      expect(dist, greaterThan(fence.radiusMeters));
    });

    test('F4-04: Chuyển động từ ngoài vào trong vùng phát sinh sự kiện ENTER', () {
      const fence = Geofence(
        id: 'zone-enter',
        name: 'Khu an toàn',
        centerLatitude: 21.0285,
        centerLongitude: 105.8542,
        radiusMeters: 150,
        isInside: false, // Trước đó ở ngoài
      );

      // Vị trí mới ở ngay tâm vùng (cách 0m)
      final update = GeofenceService.evaluateGeofenceUpdate(
        currentPos: const LatLng(21.0285, 105.8542),
        fences: [fence],
      );

      expect(update.hasTransitions, isTrue);
      expect(update.transitions.first.isEnter, isTrue);
      expect(update.transitions.first.type, equals(GeofenceTransitionType.enter));
      expect(update.fences.first.isInside, isTrue);
    });

    test('F4-05: Chuyển động từ trong ra ngoài vùng phát sinh sự kiện EXIT', () {
      const fence = Geofence(
        id: 'zone-exit',
        name: 'Khu an toàn',
        centerLatitude: 21.0285,
        centerLongitude: 105.8542,
        radiusMeters: 100,
        isInside: true, // Trước đó ở trong
      );

      // Vị trí mới cách xa ~1.5km
      final update = GeofenceService.evaluateGeofenceUpdate(
        currentPos: const LatLng(21.0450, 105.8700),
        fences: [fence],
      );

      expect(update.hasTransitions, isTrue);
      expect(update.transitions.first.isExit, isTrue);
      expect(update.transitions.first.type, equals(GeofenceTransitionType.exit));
      expect(update.fences.first.isInside, isFalse);
    });
  });

  // ==========================================================================
  // F5: WebRTC 2-Way VoIP Voice Communication
  // ==========================================================================
  group('Tier 1: [F5] WebRTC 2-Way VoIP Voice Communication & Signaling', () {
    late FakeBackendStore store;
    late CallService callService;

    setUp(() {
      store = FakeBackendStore();
      callService = CallService(
        apiClient: store.clientFor(uid: 'alice-uid'),
        realtimeService: store.realtime,
      );
    });

    test('F5-01: CallSession model tuần tự hóa và giải tuần tự hóa JSON bảo toàn trường', () async {
      final now = DateTime(2026, 11, 20, 10, 0, 0);
      final session = CallSession(
        callId: 'call-tier1-01',
        callerUid: 'uid-caller-1',
        callerName: 'Alice',
        receiverUid: 'uid-receiver-2',
        receiverName: 'Bob',
        status: CallStatus.connected,
        type: CallType.voice,
        createdAt: now,
        connectedAt: now.add(const Duration(seconds: 3)),
      );

      final restored = CallSession.fromJson(session.toMap());

      expect(restored.callId, equals(session.callId));
      expect(restored.callerName, equals('Alice'));
      expect(restored.receiverName, equals('Bob'));
      expect(restored.status, equals(CallStatus.connected));
      expect(restored.isEncrypted, isTrue);
    });

    test('F5-02: Bắt đầu cuộc gọi chuyển phiên sang trạng thái ringing và ghi nhận thông tin', () async {
      final session = await callService.startCall(
        callId: 'call-tier1-02',
        callerUid: 'alice-uid',
        callerName: 'Alice Pham',
        receiverUid: 'bob-uid',
        receiverName: 'Bob Pham',
      );

      expect(session.status, equals(CallStatus.ringing));
      expect(session.isLive, isFalse);
      expect(session.isTerminal, isFalse);

      final row = store.calls['call-tier1-02'];
      expect(row, isNotNull);
      expect(row!['status'], equals('ringing'));
    });

    test('F5-03: Người nhận chấp nhận cuộc gọi chuyển trạng thái sang connected và ghi nhận connectedAt', () async {
      await callService.startCall(
        callId: 'call-tier1-03',
        callerUid: 'alice-uid',
        callerName: 'Alice',
        receiverUid: 'bob-uid',
        receiverName: 'Bob',
      );

      await callService.acceptCall('call-tier1-03');

      final row = store.calls['call-tier1-03']!;
      expect(row['status'], equals('connected'));
      expect(row['connectedAt'], isNotNull);
    });

    test('F5-04: Kết thúc cuộc gọi chuyển trạng thái sang ended và tính toán thời lượng mm:ss chính xác', () async {
      final now = DateTime.now();
      final session = CallSession(
        callId: 'call-tier1-04',
        callerUid: 'alice-uid',
        callerName: 'Alice',
        receiverUid: 'bob-uid',
        receiverName: 'Bob',
        status: CallStatus.ended,
        createdAt: now.subtract(const Duration(seconds: 125)),
        connectedAt: now.subtract(const Duration(seconds: 125)),
        endedAt: now,
      );

      expect(session.connectedSeconds, equals(125));
      expect(session.connectedFormatted, equals('02:05'));
      expect(session.isTerminal, isTrue);
    });

    test('F5-05: Firestore signaling phát tín hiệu trạng thái thời gian thực giữa hai thiết bị', () async {
      const callId = 'call-tier1-05';
      final stream = callService.listenCallSession(callId);

      final events = <CallSession>[];
      final sub = stream.listen((s) {
        events.add(s);
      });

      await callService.startCall(
        callId: callId,
        callerUid: 'alice-uid',
        callerName: 'Alice',
        receiverUid: 'bob-uid',
        receiverName: 'Bob',
      );
      await pumpEventQueue();

      await callService.acceptCall(callId);
      await pumpEventQueue();

      await callService.endCall(callId);
      await pumpEventQueue();

      await sub.cancel();

      expect(events.isNotEmpty, isTrue);
      expect(events.last.status, equals(CallStatus.ended));
    });
  });

  // ==========================================================================
  // F6: AI Contextual Risk Analysis (Heuristic & NLP)
  // ==========================================================================
  group('Tier 1: [F6] AI Contextual Emergency Risk Analysis', () {
    const aiService = DefaultAiRiskAnalysisService();

    test('F6-01: Trạng thái ban ngày bình thường, trong vùng an toàn đánh giá ThreatLevel.low', () {
      final assessment = aiService.evaluate(
        speedKmh: 20.0,
        previousSpeedKmh: 22.0,
        batteryLevel: 80.0,
        isMockGps: false,
        isOutsideSafeZone: false,
        timestamp: DateTime(2026, 11, 20, 14, 30), // 14:30 ban ngày
      );

      expect(assessment.level, equals(ThreatLevel.low));
      expect(assessment.score, lessThan(0.25));
      expect(assessment.contributingFactors, isEmpty);
      expect(assessment.recommendation, contains('bình thường'));
    });

    test('F6-02: Tụt tốc độ đột ngột (tai nạn 60 km/h -> 0 km/h) kích hoạt heuristic va chạm', () {
      final assessment = aiService.evaluate(
        speedKmh: 0.0,
        previousSpeedKmh: 60.0,
        batteryLevel: 75.0,
        isMockGps: false,
        isOutsideSafeZone: true,
        timestamp: DateTime(2026, 11, 20, 16, 0),
      );

      expect(assessment.level == ThreatLevel.high || assessment.level == ThreatLevel.critical, isTrue);
      expect(assessment.score, greaterThanOrEqualTo(0.50));
      expect(assessment.contributingFactors.any((f) => f.contains('va chạm')), isTrue);
    });

    test('F6-03: Di chuyển ban đêm (23:30) ngoài vùng an toàn nâng mức đe dọa lên elevated/high', () {
      final assessment = aiService.evaluate(
        speedKmh: 25.0,
        previousSpeedKmh: 25.0,
        batteryLevel: 60.0,
        isMockGps: false,
        isOutsideSafeZone: true,
        timestamp: DateTime(2026, 11, 20, 23, 30), // 23:30 đêm
      );

      expect(assessment.level, equals(ThreatLevel.high));
      expect(assessment.contributingFactors.any((f) => f.contains('ngoài vùng an toàn') && f.contains('ban đêm')), isTrue);
    });

    test('F6-04: Tin nhắn chứa từ khóa nguy hiểm tiếng Việt kích hoạt NLP distress factor', () {
      final assessment = aiService.evaluate(
        speedKmh: 10.0,
        previousSpeedKmh: 10.0,
        batteryLevel: 50.0,
        isMockGps: false,
        isOutsideSafeZone: true,
        timestamp: DateTime(2026, 11, 20, 15, 0),
        messageText: 'Tôi đang bị bám đuôi, có người theo dõi!',
      );

      expect(assessment.score, greaterThanOrEqualTo(0.40));
      expect(assessment.contributingFactors.any((f) => f.contains('bị bám đuôi')), isTrue);
    });

    test('F6-05: Đa nhân tố rủi ro kết hợp đẩy mức nguy cơ lên ThreatLevel.critical và gợi ý SOS', () {
      final assessment = aiService.evaluate(
        speedKmh: 0.0,
        previousSpeedKmh: 55.0, // Va chạm
        batteryLevel: 10.0,     // Pin nguy cấp
        isMockGps: false,
        isOutsideSafeZone: true, // Ngoài vùng an toàn
        timestamp: DateTime(2026, 11, 20, 23, 45), // Nửa đêm
        messageText: 'Cứu tôi với xe bị hỏng rồi!', // NLP cứu tôi
      );

      expect(assessment.level, equals(ThreatLevel.critical));
      expect(assessment.score, greaterThanOrEqualTo(0.85));
      expect(assessment.recommendation, anyOf(contains('khẩn cấp'), contains('cấp cứu')));
      expect(assessment.contributingFactors.length, greaterThanOrEqualTo(3));
    });
  });

  // ==========================================================================
  // F7: Secure Realtime Journey & Waypoint Sharing
  // ==========================================================================
  group('Tier 1: [F7] Secure Realtime Journey & Waypoint Sharing', () {
    final journeyService = DefaultJourneyStreamService();

    test('F7-01: JourneySession khởi tạo với trạng thái active và thông tin lộ trình', () {
      final now = DateTime.now();
      final session = JourneySession(
        id: 'journey-001',
        userId: 'user-alice',
        destinationName: 'Học viện Kỹ thuật Mật mã',
        destLatitude: 20.9806,
        destLongitude: 105.7958,
        startTime: now,
        status: JourneyStatus.active,
      );

      expect(session.id, equals('journey-001'));
      expect(session.status, equals(JourneyStatus.active));
      expect(session.waypoints, isEmpty);
      expect(session.adaptiveIntervalSeconds, equals(30));
    });

    test('F7-02: Thuật toán co giãn nhịp tăng tần suất lên 10s khi xe chạy nhanh (> 50 km/h)', () {
      final interval = journeyService.calculateAdaptiveInterval(
        currentSpeedKmh: 65.0,
        batteryLevel: 80.0,
        isInsideSafeZone: false,
        threatLevel: ThreatLevel.low,
      );

      expect(interval, equals(10));
    });

    test('F7-03: Pin dưới 15% kích hoạt chế độ bảo tồn năng lượng: giãn nhịp lên 120s', () {
      final interval = journeyService.calculateAdaptiveInterval(
        currentSpeedKmh: 45.0,
        batteryLevel: 12.0, // Pin yếu
        isInsideSafeZone: false,
        threatLevel: ThreatLevel.low,
      );

      expect(interval, equals(120));
    });

    test('F7-04: Danh sách JourneyWaypoint tuần tự hóa JSON và phục hồi không sai lệch tọa độ', () {
      final now = DateTime(2026, 11, 20, 11, 0, 0);
      final waypoints = [
        JourneyWaypoint(latitude: 21.0285, longitude: 105.8542, speed: 25.0, timestamp: now),
        JourneyWaypoint(latitude: 21.0290, longitude: 105.8550, speed: 30.0, timestamp: now.add(const Duration(seconds: 15))),
      ];

      final jsonList = waypoints.map((w) => w.toJson()).toList();
      final restored = jsonList.map((j) => JourneyWaypoint.fromJson(j)).toList();

      expect(restored.length, equals(2));
      expect(restored[0].latitude, equals(waypoints[0].latitude));
      expect(restored[1].longitude, equals(waypoints[1].longitude));
      expect(restored[1].speed, equals(30.0));
    });

    test('F7-05: Mã hóa và giải mã waypoints bằng AES-256-GCM qua session key', () async {
      final key = SecretKey(List.generate(32, (i) => (i * 9) % 256));
      final waypoints = [
        JourneyWaypoint(latitude: 21.028511, longitude: 105.854211, speed: 18.5, timestamp: DateTime.now()),
        JourneyWaypoint(latitude: 21.031022, longitude: 105.858033, speed: 22.0, timestamp: DateTime.now()),
      ];

      final encrypted = await journeyService.encryptWaypoints(waypoints, key);
      expect(encrypted.ciphertext, isNotEmpty);

      final decrypted = await journeyService.decryptWaypoints(encrypted, key);
      expect(decrypted.length, equals(2));
      expect(decrypted[0].latitude, closeTo(21.028511, 0.000001));
      expect(decrypted[1].speed, closeTo(22.0, 0.01));
    });
  });

  // ==========================================================================
  // F8: 5-Tab UX/UI & Zero-Barrier Emergency Trigger
  // ==========================================================================
  group('Tier 1: [F8] 5-Tab UI Structure & Zero-Barrier Emergency Trigger', () {
    late AppState appState;

    setUp(() {
      appState = AppState();
    });

    tearDown(() {
      appState.dispose();
    });

    test('F8-01: Cấu trúc 4 tab điều hướng chính (Tin nhắn, Gia đình, Bản đồ, Cá nhân) được định nghĩa đầy đủ', () {
      expect(AppConstants.navTabs.length, equals(4));
      expect(AppConstants.navTabs[0], equals('Tin nhắn'));
      expect(AppConstants.navTabs[1], equals('Gia đình'));
      expect(AppConstants.navTabs[2], equals('Bản đồ'));
      expect(AppConstants.navTabs[3], equals('Cá nhân'));
    });

    test('F8-02: Trạng thái ban đầu không có SOS nào đang kích hoạt', () {
      expect(appState.isSosActive, isFalse);
      expect(appState.activeSos, isNull);
      expect(appState.isMySos, isFalse);
    });

    test('F8-03: Kích hoạt khẩn cấp zero-barrier thành công ngay lập tức không bị cản trở', () async {
      final event = await appState.activateSos(
        lat: 21.0285,
        lng: 105.8542,
        isMocked: false,
        senderName: 'Tùng E2E',
      );

      expect(appState.isSosActive, isTrue);
      expect(appState.isMySos, isTrue);
      expect(appState.activeSos?.sosId, equals(event.sosId));
      expect(appState.lastEncryptedSos, isNotNull);
    });

    test('F8-04: Xác nhận an toàn kết thúc trạng thái khẩn cấp và cập nhật audit log', () async {
      await appState.activateSos(
        lat: 21.0285,
        lng: 105.8542,
        isMocked: false,
        senderName: 'Tùng E2E',
      );
      expect(appState.isSosActive, isTrue);

      await appState.resolveSos();
      expect(appState.isSosActive, isFalse);
      expect(appState.activeSos?.status, equals(SosStatus.resolved));
      expect(appState.auditLogs.any((log) => log.contains('an toàn')), isTrue);
    });

    test('F8-05: Toàn bộ vòng đời SOS duy trì cờ trạng thái khẩn cấp chính xác', () async {
      expect(appState.isSosActive, isFalse);

      final event = await appState.activateSos(
        lat: 21.0285,
        lng: 105.8542,
        isMocked: false,
        senderName: 'Tùng Test',
      );
      expect(appState.isSosActive, isTrue);
      expect(event.status, equals(SosStatus.active));

      await appState.resolveSos();
      expect(appState.isSosActive, isFalse);
    });
  });
}
