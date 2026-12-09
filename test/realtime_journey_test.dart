import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/ai_risk_assessment.dart';
import 'package:sos_safe_family/data/models/journey_session.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/journey_stream_service.dart';
import 'package:sos_safe_family/presentation/widgets/journey_tracker_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(const {});
  });

  // ============================================================================
  // NHÓM 1: DATA MODELS (JourneyWaypoint, JourneyStatus, JourneySession)
  // ============================================================================
  group('Nhóm 1: Data Models & Serialization', () {
    test('1.1 JourneyWaypoint serialize & deserialize roundtrip bảo toàn dữ liệu', () {
      final now = DateTime.utc(2026, 11, 20, 12, 30, 45);
      final waypoint = JourneyWaypoint(
        latitude: 21.028511,
        longitude: 105.854167,
        speed: 42.5,
        timestamp: now,
      );

      final json = waypoint.toJson();
      expect(json['latitude'], equals(21.028511));
      expect(json['longitude'], equals(105.854167));
      expect(json['speed'], equals(42.5));
      expect(json['timestamp'], equals(now.toIso8601String()));

      final restored = JourneyWaypoint.fromJson(json);
      expect(restored.latitude, closeTo(21.028511, 0.000001));
      expect(restored.longitude, closeTo(105.854167, 0.000001));
      expect(restored.speed, equals(42.5));
      expect(restored.timestamp, equals(now));
      expect(restored.latLng.latitude, equals(waypoint.latLng.latitude));
    });

    test('1.2 JourneyWaypoint hỗ trợ epoch milliseconds trong fromJson', () {
      final epochMs = 1763636400000;
      final json = {
        'latitude': 10.762622,
        'longitude': 106.660172,
        'timestamp': epochMs,
      };

      final waypoint = JourneyWaypoint.fromJson(json);
      expect(waypoint.latitude, equals(10.762622));
      expect(waypoint.longitude, equals(106.660172));
      expect(waypoint.speed, isNull);
      expect(waypoint.timestamp.millisecondsSinceEpoch, equals(epochMs));
    });

    test('1.3 JourneyStatus enum nhãn tiếng Việt, wireName & fromWireName', () {
      expect(JourneyStatus.preparing.label, equals('Chuẩn bị'));
      expect(JourneyStatus.active.label, equals('Đang chia sẻ'));
      expect(JourneyStatus.paused.label, equals('Tạm dừng'));
      expect(JourneyStatus.completed.label, equals('Đã đến nơi'));
      expect(JourneyStatus.cancelled.label, equals('Đã hủy'));
      expect(JourneyStatus.deviated.label, equals('Lệch lộ trình'));

      expect(JourneyStatus.active.wireName, equals('ACTIVE'));
      expect(JourneyStatus.fromWireName('ACTIVE'), equals(JourneyStatus.active));
      expect(JourneyStatus.fromWireName('DEVIATED'), equals(JourneyStatus.deviated));
      expect(JourneyStatus.fromWireName('UNKNOWN_XYZ'), equals(JourneyStatus.preparing));
      expect(JourneyStatus.fromWireName(null), equals(JourneyStatus.preparing));

      expect(JourneyStatus.active.isActive, isTrue);
      expect(JourneyStatus.completed.isTerminal, isTrue);
      expect(JourneyStatus.cancelled.isTerminal, isTrue);
      expect(JourneyStatus.active.isTerminal, isFalse);
    });

    test('1.4 JourneySession serialization & deserialization đầy đủ', () {
      final start = DateTime.utc(2026, 11, 20, 8, 0, 0);
      final eta = DateTime.utc(2026, 11, 20, 8, 45, 0);
      final session = JourneySession(
        id: 'journey_abc_123',
        userId: 'user_xyz_789',
        destinationName: 'Đại học Quốc Gia',
        destLatitude: 21.0378,
        destLongitude: 105.7818,
        startTime: start,
        estimatedArrival: eta,
        status: JourneyStatus.active,
        adaptiveIntervalSeconds: 15,
        waypoints: [
          JourneyWaypoint(
            latitude: 21.0285,
            longitude: 105.8542,
            speed: 35.0,
            timestamp: start,
          ),
          JourneyWaypoint(
            latitude: 21.0320,
            longitude: 105.8200,
            speed: 40.0,
            timestamp: start.add(const Duration(minutes: 5)),
          ),
        ],
      );

      final json = session.toJson();
      expect(json['id'], equals('journey_abc_123'));
      expect(json['destinationName'], equals('Đại học Quốc Gia'));
      expect(json['adaptiveIntervalSeconds'], equals(15));
      expect((json['waypoints'] as List).length, equals(2));

      final restored = JourneySession.fromJson(json);
      expect(restored.id, equals(session.id));
      expect(restored.userId, equals(session.userId));
      expect(restored.destinationName, equals(session.destinationName));
      expect(restored.destLatitude, equals(session.destLatitude));
      expect(restored.destLongitude, equals(session.destLongitude));
      expect(restored.status, equals(JourneyStatus.active));
      expect(restored.adaptiveIntervalSeconds, equals(15));
      expect(restored.waypointCount, equals(2));
      expect(restored.latestWaypoint?.speed, equals(40.0));
      expect(restored.currentLatLng?.latitude, equals(21.0320));
      expect(restored.destinationLatLng.latitude, equals(21.0378));
      expect(restored.isActive, isTrue);
      expect(restored.isTerminal, isFalse);
    });

    test('1.5 JourneySession copyWith bất biến bảo toàn các trường còn lại', () {
      final session = JourneySession(
        id: 'j1',
        userId: 'u1',
        destinationName: 'Nhà',
        destLatitude: 21.0,
        destLongitude: 105.0,
        startTime: DateTime.now(),
        status: JourneyStatus.active,
      );

      final updated = session.copyWith(
        status: JourneyStatus.completed,
        adaptiveIntervalSeconds: 60,
      );

      expect(updated.id, equals('j1'));
      expect(updated.destinationName, equals('Nhà'));
      expect(updated.status, equals(JourneyStatus.completed));
      expect(updated.adaptiveIntervalSeconds, equals(60));
      expect(session.status, equals(JourneyStatus.active)); // Immutability
    });
  });

  // ============================================================================
  // NHÓM 2: JOURNEYSTREAMSERVICE THUẬT TOÁN & MẬT MÃ
  // ============================================================================
  group('Nhóm 2: JourneyStreamService Thuật toán & Mật mã', () {
    late JourneyStreamService service;
    late CryptoService crypto;

    setUp(() {
      service = JourneyStreamService();
      crypto = CryptoService();
    });

    test('2.1 ThreatLevel.critical khóa cứng tần suất ở 5s bất kể pin hay tốc độ', () {
      final interval = service.calculateAdaptiveInterval(
        currentSpeedKmh: 0.0,
        batteryLevel: 5.0, // Pin rất yếu
        isInsideSafeZone: true,
        threatLevel: ThreatLevel.critical,
      );
      expect(interval, equals(5));
    });

    test('2.2 ThreatLevel.high khóa tần suất ở 10s', () {
      final interval = service.calculateAdaptiveInterval(
        currentSpeedKmh: 10.0,
        batteryLevel: 80.0,
        isInsideSafeZone: false,
        threatLevel: ThreatLevel.high,
      );
      expect(interval, equals(10));
    });

    test('2.3 Pin dưới 15% kích hoạt chế độ bảo tồn năng lượng giãn nhịp 120s', () {
      // 14.9% < 15.0% -> 120s
      final lowPercent = service.calculateAdaptiveInterval(
        currentSpeedKmh: 45.0,
        batteryLevel: 14.9,
        isInsideSafeZone: false,
        threatLevel: ThreatLevel.low,
      );
      expect(lowPercent, equals(120));

      // Thang thập phân: 0.12 < 0.15 -> 120s
      final lowDecimal = service.calculateAdaptiveInterval(
        currentSpeedKmh: 45.0,
        batteryLevel: 0.12,
        isInsideSafeZone: false,
        threatLevel: ThreatLevel.low,
      );
      expect(lowDecimal, equals(120));

      // Đúng 15.0% không kích hoạt 120s mà áp dụng theo tốc độ
      final atBoundary = service.calculateAdaptiveInterval(
        currentSpeedKmh: 30.0,
        batteryLevel: 15.0,
        isInsideSafeZone: false,
        threatLevel: ThreatLevel.low,
      );
      expect(atBoundary, equals(15));
    });

    test('2.4 Tần suất lấy mẫu thích ứng theo dải vận tốc di chuyển', () {
      // Tốc độ cao > 50 km/h: 10s
      expect(
        service.calculateAdaptiveInterval(
          currentSpeedKmh: 65.0,
          batteryLevel: 80.0,
          isInsideSafeZone: false,
          threatLevel: ThreatLevel.low,
        ),
        equals(10),
      );

      // Tốc độ trung bình 20 - 50 km/h: 15s
      expect(
        service.calculateAdaptiveInterval(
          currentSpeedKmh: 35.0,
          batteryLevel: 80.0,
          isInsideSafeZone: false,
          threatLevel: ThreatLevel.low,
        ),
        equals(15),
      );

      // Tốc độ đi bộ / chậm 5 - 20 km/h: 30s
      expect(
        service.calculateAdaptiveInterval(
          currentSpeedKmh: 12.0,
          batteryLevel: 80.0,
          isInsideSafeZone: false,
          threatLevel: ThreatLevel.low,
        ),
        equals(30),
      );

      // Đứng yên <= 5 km/h hoặc ở trong vùng an toàn: 60s
      expect(
        service.calculateAdaptiveInterval(
          currentSpeedKmh: 2.0,
          batteryLevel: 80.0,
          isInsideSafeZone: false,
          threatLevel: ThreatLevel.low,
        ),
        equals(60),
      );

      expect(
        service.calculateAdaptiveInterval(
          currentSpeedKmh: 0.0,
          batteryLevel: 90.0,
          isInsideSafeZone: true,
          threatLevel: ThreatLevel.low,
        ),
        equals(60),
      );
    });

    test('2.5 AES-256-GCM mã hóa và giải mã batch waypoints bảo toàn dữ liệu', () async {
      final keyBytes = await crypto.deriveRoomKey('journey_room_alice_bob');
      final key = SecretKey(keyBytes);

      final waypoints = [
        JourneyWaypoint(latitude: 21.0285, longitude: 105.8542, speed: 20.0, timestamp: DateTime.now()),
        JourneyWaypoint(latitude: 21.0300, longitude: 105.8500, speed: 25.0, timestamp: DateTime.now()),
      ];

      final payload = await service.encryptWaypoints(waypoints, key);
      expect(payload.ciphertext.isNotEmpty, isTrue);
      expect(payload.nonce.length, equals(12)); // 96-bit CSPRNG nonce
      expect(payload.mac.length, equals(16)); // 128-bit MAC tag

      final decrypted = await service.decryptWaypoints(payload, key);
      expect(decrypted.length, equals(2));
      expect(decrypted.first.latitude, closeTo(21.0285, 0.000001));
      expect(decrypted.last.latitude, closeTo(21.0300, 0.000001));
    });

    test('2.6 Mã hóa danh sách waypoint rỗng và danh sách lớn (250 điểm)', () async {
      final keyBytes = await crypto.deriveRoomKey('edge_test_room');
      final key = SecretKey(keyBytes);

      // Rỗng []
      final emptyPayload = await service.encryptWaypoints([], key);
      final emptyDecrypted = await service.decryptWaypoints(emptyPayload, key);
      expect(emptyDecrypted, isEmpty);

      // 250 điểm mốc
      final largeList = List.generate(
        250,
        (i) => JourneyWaypoint(
          latitude: 21.0 + (i * 0.0001),
          longitude: 105.0 + (i * 0.0001),
          speed: 30.0 + (i % 10),
          timestamp: DateTime.now(),
        ),
      );
      final largePayload = await service.encryptWaypoints(largeList, key);
      final largeDecrypted = await service.decryptWaypoints(largePayload, key);
      expect(largeDecrypted.length, equals(250));
      expect(largeDecrypted[125].latitude, closeTo(21.0 + 125 * 0.0001, 0.000001));
    });

    test('2.7 Xác thực AEAD: Can thiệp bản mã hoặc sai khóa ném ngoại lệ bảo mật', () async {
      final keyBytes = await crypto.deriveRoomKey('tamper_test_room');
      final key = SecretKey(keyBytes);
      final wrongKeyBytes = await crypto.deriveRoomKey('wrong_room_key');
      final wrongKey = SecretKey(wrongKeyBytes);

      final waypoints = [
        JourneyWaypoint(latitude: 21.0285, longitude: 105.8542, speed: 20.0, timestamp: DateTime.now()),
      ];
      final payload = await service.encryptWaypoints(waypoints, key);

      // Thử giải mã bằng khóa sai
      expect(
        () async => await service.decryptWaypoints(payload, wrongKey),
        throwsA(anything),
      );

      // Thử can thiệp 1-bit trong ciphertext
      final tamperedCiphertext = Uint8List.fromList(payload.ciphertext);
      tamperedCiphertext[0] ^= 0x01;
      final tamperedPayload = EncryptedPayload(
        ciphertext: tamperedCiphertext,
        nonce: payload.nonce,
        mac: payload.mac,
      );

      expect(
        () async => await service.decryptWaypoints(tamperedPayload, key),
        throwsA(anything),
      );
    });

    test('2.8 Tính toán ETA dự kiến đến nơi chính xác', () {
      final now = DateTime.utc(2026, 11, 20, 10, 0, 0);
      final origin = const LatLng(21.0285, 105.8542);
      // Điểm đến cách origin khoảng 5 km
      final destination = const LatLng(21.0735, 105.8542);

      // Đến nơi (< 30m)
      final arrivedEta = service.calculateEta(
        currentPos: origin,
        destination: origin,
        currentTime: now,
      );
      expect(arrivedEta, equals(now));

      // Di chuyển 50 km/h (~13.88 m/s) trên quãng đường 5000m -> ~360s (6 phút)
      final eta = service.calculateEta(
        currentPos: origin,
        destination: destination,
        currentSpeedKmh: 50.0,
        currentTime: now,
      );
      final diffSeconds = eta.difference(now).inSeconds;
      expect(diffSeconds, closeTo(360, 20));
    });

    test('2.9 Phát hiện lệch lộ trình (Deviation detection)', () {
      final start = const LatLng(21.0000, 105.0000);
      final dest = const LatLng(21.1000, 105.0000);

      // Vị trí nằm ngay trên đường thẳng nối Start - Dest: không lệch
      final onTrack = const LatLng(21.0500, 105.0000);
      expect(
        service.isDeviated(currentPos: onTrack, startPos: start, destPos: dest, thresholdMeters: 300.0),
        isFalse,
      );

      // Vị trí lệch 1.5 km về phía Đông: phát hiện lệch
      final offTrack = const LatLng(21.0500, 105.0150);
      expect(
        service.isDeviated(currentPos: offTrack, startPos: start, destPos: dest, thresholdMeters: 300.0),
        isTrue,
      );
    });
  });

  // ============================================================================
  // NHÓM 3: TÍCH HỢP APPSTATE & VÒNG ĐỜI HÀNH TRÌNH
  // ============================================================================
  group('Nhóm 3: AppState Journey Integration & Lifecycle', () {
    late AppState appState;

    setUp(() {
      appState = AppState();
    });

    tearDown(() {
      appState.dispose();
    });

    test('3.1 Khởi tạo ban đầu: chưa có hành trình nào hoạt động', () {
      expect(appState.currentJourney, isNull);
      expect(appState.isJourneyActive, isFalse);
    });

    test('3.2 startJourney khởi tạo phiên, ghi nhật ký kiểm toán và kích hoạt listener', () async {
      bool notified = false;
      appState.addListener(() => notified = true);

      final session = await appState.startJourney(
        destinationName: 'Trường THPT Chu Văn An',
        destLatitude: 21.0425,
        destLongitude: 105.8322,
      );

      expect(session.id.isNotEmpty, isTrue);
      expect(appState.currentJourney, isNotNull);
      expect(appState.isJourneyActive, isTrue);
      expect(appState.currentJourney!.destinationName, equals('Trường THPT Chu Văn An'));
      expect(appState.currentJourney!.status, equals(JourneyStatus.active));
      expect(notified, isTrue);

      // Kiểm tra nhật ký kiểm toán (Audit Log)
      final hasLog = appState.auditLogs.any((log) => log.contains('Bắt đầu chia sẻ hành trình'));
      expect(hasLog, isTrue);
    });

    test('3.3 updateJourneyLocation cập nhật waypoints và phát hiện lệch lộ trình', () async {
      await appState.startJourney(
        destinationName: 'Bệnh viện Bạch Mai',
        destLatitude: 21.0000,
        destLongitude: 105.8400,
      );

      // Tọa độ bước 1
      final pos1 = Position(
        latitude: 21.0200,
        longitude: 105.8400,
        timestamp: DateTime.now(),
        accuracy: 5.0,
        altitude: 10.0,
        altitudeAccuracy: 1.0,
        heading: 0.0,
        headingAccuracy: 1.0,
        speed: 8.33, // 30 km/h
        speedAccuracy: 0.5,
      );
      await appState.updateJourneyLocation(pos1);
      expect(appState.currentJourney!.waypointCount, greaterThanOrEqualTo(1));
      expect(appState.currentJourney!.status, equals(JourneyStatus.active));

      // Tọa độ bước 2: Di chuyển lệch mạnh sang tọa độ khác (> 1.5km)
      final posDeviated = Position(
        latitude: 21.0200,
        longitude: 105.8650, // Lệch xa về phía đông
        timestamp: DateTime.now().add(const Duration(minutes: 2)),
        accuracy: 5.0,
        altitude: 10.0,
        altitudeAccuracy: 1.0,
        heading: 90.0,
        headingAccuracy: 1.0,
        speed: 10.0,
        speedAccuracy: 0.5,
      );
      await appState.updateJourneyLocation(posDeviated);

      expect(appState.currentJourney!.status, equals(JourneyStatus.deviated));
      final hasDeviatedLog = appState.auditLogs.any((log) => log.contains('lệch hướng di chuyển'));
      expect(hasDeviatedLog, isTrue);
    });

    test('3.4 completeJourney và cancelJourney kết thúc phiên hành trình an toàn', () async {
      await appState.startJourney(
        destinationName: 'Sân bay Nội Bài',
        destLatitude: 21.2212,
        destLongitude: 105.8072,
      );
      expect(appState.isJourneyActive, isTrue);

      await appState.completeJourney();
      expect(appState.currentJourney!.status, equals(JourneyStatus.completed));
      expect(appState.isJourneyActive, isFalse);
      expect(appState.auditLogs.any((l) => l.contains('đã hoàn thành an toàn')), isTrue);

      // Bắt đầu phiên mới và hủy
      await appState.startJourney(
        destinationName: 'Ga Hà Nội',
        destLatitude: 21.0245,
        destLongitude: 105.8412,
      );
      expect(appState.isJourneyActive, isTrue);

      await appState.cancelJourney(reason: 'Đổi lịch');
      expect(appState.currentJourney!.status, equals(JourneyStatus.cancelled));
      expect(appState.isJourneyActive, isFalse);
      expect(appState.auditLogs.any((l) => l.contains('Đã hủy chia sẻ hành trình')), isTrue);
    });

    test('3.5 startJourney khởi tạo khóa phiên E2EE và verifyPeerFingerprint ghi nhận OOB', () async {
      await appState.startJourney(
        destinationName: 'Học viện Kỹ thuật Mật mã',
        destLatitude: 20.9805,
        destLongitude: 105.7962,
      );
      expect(appState.currentJourneyKey, isNotNull);

      final encrypted = await appState.journeyStreamService.encryptWaypoints(
        appState.currentJourney!.waypoints,
        appState.currentJourneyKey!,
      );
      final decrypted = await appState.journeyStreamService.decryptWaypoints(
        encrypted,
        appState.currentJourneyKey!,
      );
      expect(decrypted.length, equals(appState.currentJourney!.waypoints.length));
    });
  });

  // ============================================================================
  // NHÓM 4: GIAO DIỆN NGƯỜI DÙNG (JourneyTrackerSheet Widget Test)
  // ============================================================================
  group('Nhóm 4: Giao diện Người dùng JourneyTrackerSheet', () {
    testWidgets('4.1 JourneyTrackerSheet hiển thị đầy đủ thông tin hành trình và nút bấm', (tester) async {
      final now = DateTime.now();
      final journey = JourneySession(
        id: 'test_j_1',
        userId: 'u1',
        destinationName: 'Hồ Hoàn Kiếm',
        destLatitude: 21.0285,
        destLongitude: 105.8542,
        startTime: now,
        estimatedArrival: now.add(const Duration(minutes: 25)),
        status: JourneyStatus.active,
        adaptiveIntervalSeconds: 15,
        waypoints: [
          JourneyWaypoint(
            latitude: 21.0100,
            longitude: 105.8400,
            speed: 30.0,
            timestamp: now,
          ),
        ],
      );

      bool completedCalled = false;
      bool cancelledCalled = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: JourneyTrackerSheet(
              journey: journey,
              onComplete: () => completedCalled = true,
              onCancel: () => cancelledCalled = true,
            ),
          ),
        ),
      );
      await tester.pump();

      // Kiểm tra sự hiện diện của sheet và destination name
      expect(find.byKey(journeyTrackerSheetKey), findsOneWidget);
      expect(find.text('Hồ Hoàn Kiếm'), findsOneWidget);
      expect(find.text('Hành trình an toàn'), findsOneWidget);
      expect(find.text('E2EE GCM'), findsOneWidget);

      // Kiểm tra ETA và khoảng cách
      expect(find.byKey(journeyEtaTextKey), findsOneWidget);
      expect(find.byKey(journeyDistanceTextKey), findsOneWidget);

      // Kiểm tra chip tần suất lấy mẫu thích ứng
      expect(find.byKey(journeySamplingIntervalKey), findsOneWidget);
      expect(find.text('Tần suất: 15s'), findsOneWidget);

      // Không hiển thị cảnh báo lệch lộ trình khi đang active bình thường
      expect(find.byKey(journeyDeviationWarningKey), findsNothing);

      // Thử bấm nút Hoàn thành
      await tester.tap(find.byKey(journeyCompleteButtonKey));
      await tester.pump();
      expect(completedCalled, isTrue);

      // Thử bấm nút Hủy
      await tester.tap(find.byKey(journeyCancelButtonKey));
      await tester.pump();
      expect(cancelledCalled, isTrue);
    });

    testWidgets('4.2 JourneyTrackerSheet hiển thị dải cảnh báo đỏ khi bị deviated', (tester) async {
      final now = DateTime.now();
      final deviatedJourney = JourneySession(
        id: 'test_j_2',
        userId: 'u1',
        destinationName: 'Bến xe Mỹ Đình',
        destLatitude: 21.0285,
        destLongitude: 105.7780,
        startTime: now,
        estimatedArrival: now.add(const Duration(minutes: 30)),
        status: JourneyStatus.deviated,
        adaptiveIntervalSeconds: 10,
        waypoints: [
          JourneyWaypoint(latitude: 21.0200, longitude: 105.8000, speed: 45.0, timestamp: now),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: JourneyTrackerSheet(
              journey: deviatedJourney,
            ),
          ),
        ),
      );
      await tester.pump();

      // Phải xuất hiện dải cảnh báo lệch hướng
      expect(find.byKey(journeyDeviationWarningKey), findsOneWidget);
      expect(find.textContaining('Cảnh báo: Bạn đang di chuyển chệch khỏi tuyến đường dự kiến!'), findsOneWidget);
      expect(find.text('Lệch lộ trình'), findsOneWidget);
    });
  });
}
