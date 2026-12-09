import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/data/models/call_session.dart';
import 'package:sos_safe_family/data/models/geofence.dart';
import 'package:sos_safe_family/data/models/sos_event.dart';
import 'package:sos_safe_family/data/services/geofence_service.dart';
import 'package:sos_safe_family/data/services/replay_guard.dart';
import 'package:sos_safe_family/presentation/screens/sos_countdown_screen.dart';

import '../helper/e2e_contract_stubs.dart';
import '../helper/e2e_test_harness.dart';
import '../helper/fake_backend_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Tier 3: Cross-Feature Combinations & Pairwise Subsystem Integration', () {
    late E2ETestHarness harness;
    late FakeBackendStore store;

    setUp(() async {
      harness = E2ETestHarness();
      await harness.setUp();
      await harness.establishFamilyCircle();
      store = harness.backendStore;
    });

    tearDown(() async {
      await pumpEventQueue();
      harness.dispose();
    });

    // ------------------------------------------------------------------------
    // X1: GPS Mock Spoofing + TamperDetector + AI Contextual Risk Analysis
    // ------------------------------------------------------------------------
    test('X01: GPS Mock Spoofing kích hoạt TamperDetector và nâng điểm nguy cơ trong AI Risk', () async {
      final mockPosition = Position(
        latitude: 21.0285,
        longitude: 105.8542,
        timestamp: DateTime.now(),
        accuracy: 1.0,
        altitude: 0.0,
        altitudeAccuracy: 0.0,
        heading: 0.0,
        headingAccuracy: 0.0,
        speed: 15.0,
        speedAccuracy: 0.0,
        isMocked: true, // Vị trí giả lập
      );

      // 1. TamperDetector phát hiện
      final report = await harness.alice.tamperDetector.inspect(position: mockPosition);
      expect(report.isMockLocation, isTrue);
      expect(report.isTrusted, isFalse);

      // 2. AI Risk phân tích nguy cơ kèm cờ isMockGps
      final assessment = harness.aiRiskService.evaluate(
        speedKmh: 15.0,
        previousSpeedKmh: 15.0,
        batteryLevel: 80.0,
        isMockGps: mockPosition.isMocked,
        isOutsideSafeZone: false,
        timestamp: DateTime.now(),
      );

      expect(assessment.score, greaterThanOrEqualTo(0.30));
      expect(assessment.contributingFactors.any((f) => f.contains('giả lập') || f.contains('Anti-Spoofing') || f.contains('Mock')), isTrue);
      expect(assessment.level.isElevatedOrAbove, isTrue);
    });

    // ------------------------------------------------------------------------
    // X2: Geofence Event phát sinh trong lúc bị GPS Mock
    // ------------------------------------------------------------------------
    test('X02: Sự kiện Geofence phát sinh khi vị trí bị Mock được đánh giá và ghi nhận tự nhiên trong hệ thống', () async {
      // 1. Kiểm tra vùng an toàn ban đầu của Alice (Nhà riêng tại 21.0285, 105.8542 chưa ở bên trong)
      final initialFence = harness.alice.appState.geofences.firstWhere((f) => f.name == 'Nhà riêng');
      expect(initialFence.isInside, isFalse);

      // 2. Thiết bị Alice nhận toạ độ mới với cờ isMocked = true (GPS giả lập) tại tâm vùng an toàn
      final mockPosition = Position(
        latitude: 21.0285,
        longitude: 105.8542,
        timestamp: DateTime.now(),
        accuracy: 5.0,
        altitude: 10.0,
        altitudeAccuracy: 1.0,
        heading: 0.0,
        headingAccuracy: 1.0,
        speed: 0.0,
        speedAccuracy: 1.0,
        isMocked: true,
      );

      // Kích hoạt cập nhật vị trí tự nhiên qua AppState (đánh giá tự nhiên, không can thiệp thủ công addAuditLog)
      harness.alice.appState.updatePosition(mockPosition);

      // 3. Xác thực hệ thống tự động nhận diện và cập nhật trạng thái Geofence
      final updatedFence = harness.alice.appState.geofences.firstWhere((f) => f.name == 'Nhà riêng');
      expect(updatedFence.isInside, isTrue);

      // 4. Xác thực hệ thống tự động ghi nhận nhật ký kiểm toán (Audit Log) cho sự kiện vào vùng an toàn
      expect(
        harness.alice.appState.auditLogs.any((log) => log.contains('Đã vào vùng an toàn') && log.contains('Nhà riêng')),
        isTrue,
      );

      // 5. Xác thực hệ thống tự động nâng mức cảnh báo AI do phát hiện Mock GPS và ghi log tự nhiên
      expect(harness.alice.appState.isMockGps, isTrue);
      expect(harness.alice.appState.currentAiRisk?.level.isElevatedOrAbove, isTrue);
      expect(
        harness.alice.appState.auditLogs.any((log) => log.contains('[AI RISK]') && log.toUpperCase().contains('ELEVATED')),
        isTrue,
      );
    });

    // ------------------------------------------------------------------------
    // X3: Sudden Speed Drop Crash + AI Risk + Zero-Barrier SOS Broadcast
    // ------------------------------------------------------------------------
    test('X03: Va chạm giảm tốc đột ngột kích hoạt AI High Risk và phát sóng SOS mã hóa E2EE', () async {
      // 1. AI phát hiện giảm tốc đột ngột từ 65 km/h xuống 0 km/h (tai nạn)
      final assessment = harness.aiRiskService.evaluate(
        speedKmh: 0.0,
        previousSpeedKmh: 65.0,
        batteryLevel: 70.0,
        isMockGps: false,
        isOutsideSafeZone: true,
        timestamp: DateTime(2026, 11, 20, 23, 10),
      );

      expect(assessment.level.isHighOrAbove, isTrue);
      expect(assessment.contributingFactors.any((f) => f.contains('va chạm') || f.contains('phanh')), isTrue);

      // 2. Tự động / khẩn cấp kích hoạt SOS
      final sosEvent = await harness.alice.activateSos(
        lat: 21.0285,
        lng: 105.8542,
        isMocked: false,
      );

      expect(harness.alice.appState.isSosActive, isTrue);
      expect(sosEvent.status, equals(SosStatus.active));

      // 3. Backend MySQL nhận được bản ghi sos_events với payload mã hóa
      final doc = store.sosEvents[sosEvent.sosId];
      expect(doc, isNotNull);
      expect(doc!['encryptedEvent'], isNotEmpty);
      expect(doc['status'], equals('active'));
    });

    // ------------------------------------------------------------------------
    // X4: Active SOS Event + Emergency WebRTC VoIP Call Kết Nối Song Song
    // ------------------------------------------------------------------------
    test('X04: Kích hoạt SOS song hành với phiên đàm thoại VoIP WebRTC hai chiều', () async {
      // 1. Alice kích hoạt SOS
      final sos = await harness.alice.activateSos(
        lat: 21.0285,
        lng: 105.8542,
        isMocked: false,
      );
      expect(harness.alice.appState.isSosActive, isTrue);

      // 2. Bob nhìn thấy SOS và gọi cứu nạn cho Alice
      final callSession = await harness.bob.callService.startCall(
        callId: 'call-emergency-${sos.sosId}',
        callerUid: harness.bob.uid,
        callerName: harness.bob.displayName,
        receiverUid: harness.alice.uid,
        receiverName: harness.alice.displayName,
      );
      expect(callSession.status, equals(CallStatus.ringing));

      // 3. Alice chấp nhận cuộc gọi
      await harness.alice.callService.acceptCall(callSession.callId);

      final callDoc = store.calls[callSession.callId]!;
      final activeCall = CallSession.fromJson(callDoc);
      expect(activeCall.status, equals(CallStatus.connected));
      expect(activeCall.isLive, isTrue);

      // Cả hai trạng thái SOS và Call đều active song song không xung đột
      expect(harness.alice.appState.isSosActive, isTrue);
    });

    // ------------------------------------------------------------------------
    // X5: Journey Realtime Streaming + Geofence EXIT
    // ------------------------------------------------------------------------
    test('X05: Chia sẻ hành trình khi rời vùng an toàn (EXIT) tự động tăng nhịp stream từ 60s -> 15s', () {
      const homeFence = Geofence(
        id: 'home-fence',
        name: 'Nhà',
        centerLatitude: 21.0285,
        centerLongitude: 105.8542,
        radiusMeters: 100.0,
        isInside: true,
      );

      // 1. Khi đang ở trong nhà: nhịp 60s
      final insideInterval = harness.journeyService.calculateAdaptiveInterval(
        currentSpeedKmh: 0.0,
        batteryLevel: 85.0,
        isInsideSafeZone: homeFence.isInside,
        threatLevel: ThreatLevel.low,
      );
      expect(insideInterval, equals(60));

      // 2. Rời khỏi nhà ra đường (cách 1.2km, tốc độ 35 km/h)
      final update = GeofenceService.evaluateGeofenceUpdate(
        currentPos: const LatLng(21.0400, 105.8650),
        fences: [homeFence],
      );
      expect(update.transitions.first.isExit, isTrue);

      // Nhịp cập nhật chuyển sang 15s
      final outsideInterval = harness.journeyService.calculateAdaptiveInterval(
        currentSpeedKmh: 35.0,
        batteryLevel: 85.0,
        isInsideSafeZone: update.fences.first.isInside, // false
        threatLevel: ThreatLevel.low,
      );
      expect(outsideInterval, equals(15));
    });

    // ------------------------------------------------------------------------
    // X6: Journey Realtime Streaming + Pin Yếu Nguy Cấp (<15%)
    // ------------------------------------------------------------------------
    test('X06: Pin yếu nguy cấp (<15%) kích hoạt giãn nhịp 120s và cảnh báo trong AI Risk', () {
      // Dù tốc độ cao 55 km/h, nhưng pin còn 10%
      final interval = harness.journeyService.calculateAdaptiveInterval(
        currentSpeedKmh: 55.0,
        batteryLevel: 10.0,
        isInsideSafeZone: false,
        threatLevel: ThreatLevel.low,
      );
      expect(interval, equals(120)); // Chế độ bảo tồn năng lượng

      // AI Risk cũng ghi nhận nguy cơ pin cạn kiệt
      final risk = harness.aiRiskService.evaluate(
        speedKmh: 55.0,
        previousSpeedKmh: 55.0,
        batteryLevel: 0.10,
        isMockGps: false,
        isOutsideSafeZone: true,
        timestamp: DateTime.now(),
      );
      expect(risk.contributingFactors.any((f) => f.toLowerCase().contains('pin')), isTrue);
    });

    // ------------------------------------------------------------------------
    // X7: E2EE Chat Message + Xử lý Từ Khóa Cầu Cứu Tiếng Việt (NLP)
    // ------------------------------------------------------------------------
    test('X07: Tin nhắn E2EE chứa từ khóa nguy hiểm được giải mã và gắn nhãn cảnh báo AI', () async {
      const dangerMsg = 'Có kẻ đang bám theo tôi, cứu với!';

      // 1. Alice mã hóa gửi cho Bob
      final encryptedPayload = await harness.alice.encryptMessageTo(harness.bob, dangerMsg);

      // 2. Bob giải mã tin nhắn
      final decryptedText = await harness.bob.decryptMessageFrom(harness.alice, encryptedPayload);
      expect(decryptedText, equals(dangerMsg));

      // 3. Phân tích NLP nội dung đã giải mã
      final assessment = harness.aiRiskService.evaluate(
        speedKmh: 10.0,
        previousSpeedKmh: 10.0,
        batteryLevel: 80.0,
        isMockGps: false,
        isOutsideSafeZone: true,
        timestamp: DateTime.now(),
        messageText: decryptedText,
      );

      expect(assessment.level.isElevatedOrAbove, isTrue);
      expect(assessment.contributingFactors.any((f) => f.contains('cứu') || f.contains('khẩn cấp') || f.contains('theo')), isTrue);
    });

    // ------------------------------------------------------------------------
    // X8: Biometric Lockout + Emergency Bypass Zero-Barrier Preservation
    // ------------------------------------------------------------------------
    test('X08: Sinh trắc học bị khóa (Lock) nhưng nút SOS khẩn cấp vẫn hoạt động 100% không bị chặn', () async {
      // 1. Khóa phiên sinh trắc học
      harness.alice.biometricService.forceLock();
      expect(harness.alice.biometricService.isUnlockedThisSession, isFalse);

      // 2. Kích hoạt SOS trong trạng thái khóa sinh trắc học
      final sos = await harness.alice.activateSos(
        lat: 21.0285,
        lng: 105.8542,
        isMocked: false,
      );

      // SOS kích hoạt thành công ngay lập tức (Zero Barrier)
      expect(harness.alice.appState.isSosActive, isTrue);
      expect(sos.status, equals(SosStatus.active));
    });

    // ------------------------------------------------------------------------
    // X9: SOS Resolution + WebRTC Teardown + Audit Log Reconciliation
    // ------------------------------------------------------------------------
    test('X09: Kết thúc SOS giải phóng cuộc gọi VoIP và ghi nhận toàn vẹn vào Audit Log', () async {
      // 1. Kích hoạt SOS và bắt đầu cuộc gọi
      final sos = await harness.alice.activateSos(lat: 21.0285, lng: 105.8542);
      const callId = 'call-resolve-integration';
      await harness.bob.callService.startCall(
        callId: callId,
        callerUid: harness.bob.uid,
        callerName: harness.bob.displayName,
        receiverUid: harness.alice.uid,
        receiverName: harness.alice.displayName,
      );
      await harness.alice.callService.acceptCall(callId);

      // 2. Alice giải quyết SOS (an toàn)
      await harness.alice.resolveSos();
      await harness.bob.callService.endCall(callId);

      // 3. Trạng thái hệ thống đã phục hồi
      expect(harness.alice.appState.isSosActive, isFalse);
      final callDoc = store.calls[callId]!;
      expect(callDoc['status'], equals('ended'));

      final sosDoc = store.sosEvents[sos.sosId]!;
      expect(sosDoc['status'], equals('resolved'));

      expect(harness.alice.appState.auditLogs.any((log) => log.contains('an toàn')), isTrue);
    });

    // ------------------------------------------------------------------------
    // X10: Circle Handshake + Trao đổi khóa ECDH + Giải mã vị trí realtime
    // ------------------------------------------------------------------------
    test('X10: Kết nối vòng tròn 2 chiều hoàn tất cho phép giải mã dữ liệu vị trí lẫn nhau', () async {
      final key = SecretKey(harness.alice.pairwiseSharedKeys[harness.bob.uid]!);

      // Alice mã hóa tọa độ chia sẻ cho Bob
      final encryptedLoc = await harness.alice.crypto.encryptLocationPayload(
        lat: 21.028511,
        lng: 105.854211,
        key: key,
      );

      // Bob giải mã thành công bằng chính khóa đối xứng đã thỏa thuận
      final decryptedLoc = await harness.bob.crypto.decryptLocationPayload(
        encryptedBase64: encryptedLoc,
        key: key,
      );

      expect(decryptedLoc['lat'], closeTo(21.028511, 0.000001));
      expect(decryptedLoc['lng'], closeTo(105.854211, 0.000001));
    });

    // ------------------------------------------------------------------------
    // X11: Replay Attack Injection Không Làm Gián Đoạn Phiên Journey Stream
    // ------------------------------------------------------------------------
    test('X11: Tấn công phát lại bị ReplayGuard chặn đứng mà không ảnh hưởng luồng Journey đang chạy', () async {
      final guard = ReplayGuard();
      final now = DateTime.now();
      const validNonce = 'bm9uY2VfanN0cmVhbV8wMQ==';

      // Gói tin hành trình hợp lệ
      final res1 = guard.check(nonceBase64: validNonce, timestamp: now, now: now);
      expect(res1, equals(ReplayVerdict.accepted));

      // Kẻ tấn công phát lại cùng nonce trong khi phiên stream đang tiếp tục
      final replayRes = guard.check(nonceBase64: validNonce, timestamp: now, now: now);
      expect(replayRes, equals(ReplayVerdict.duplicateNonce));

      // Luồng stream của Alice gửi waypoint kế tiếp với nonce mới vẫn hoạt động bình thường
      const nextNonce = 'bm9uY2VfanN0cmVhbV8wMg==';
      final res2 = guard.check(nonceBase64: nextNonce, timestamp: now, now: now);
      expect(res2, equals(ReplayVerdict.accepted));
    });

    // ------------------------------------------------------------------------
    // X12: Accidental SOS Press Abort + Zero Network Transmission
    // ------------------------------------------------------------------------
    testWidgets('X12: Hủy sớm SOS trong đếm ngược không phát sinh bất kỳ gói tin mạng hay bản ghi backend nào', (tester) async {
      // Trước khi nhấn giữ: không có event nào trên backend
      final initialCount = store.sosEvents.length;

      bool confirmTriggered = false;
      bool cancelTriggered = false;

      // Khởi tạo SosCountdownScreen (màn hình đếm ngược 3s trước khi phát sóng SOS)
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SosCountdownScreen(
              totalSeconds: 3,
              onConfirm: () async {
                confirmTriggered = true;
                await harness.alice.appState.activateSos(
                  lat: 21.0285,
                  lng: 105.8542,
                  isMocked: false,
                  senderName: 'Alice',
                );
              },
              onCancel: () {
                cancelTriggered = true;
                harness.alice.appState.addAuditLog('Đã hủy kích hoạt khẩn cấp SOS trong thời gian đếm ngược 3 giây');
              },
            ),
          ),
        ),
      );
      await tester.pump();

      // Kiểm tra nút hủy đang hiển thị
      final cancelButton = find.widgetWithText(OutlinedButton, 'HỦY');
      expect(cancelButton, findsOneWidget);

      // Bấm nút HỦY ngay trong thời gian đếm ngược
      await tester.tap(cancelButton);
      await tester.pump();

      expect(cancelTriggered, isTrue);
      expect(confirmTriggered, isFalse);

      // Chờ vượt quá thời gian đếm ngược 3 giây (bơm thêm 4 giây) để đảm bảo không kích hoạt trễ
      await tester.pump(const Duration(seconds: 4));
      expect(confirmTriggered, isFalse);

      // Xác minh không có bản ghi nào được ghi vào backend
      expect(store.sosEvents.length, equals(initialCount));
      expect(harness.alice.appState.isSosActive, isFalse);
      expect(harness.alice.appState.auditLogs.first, contains('Đã hủy'));
    });
  });
}
