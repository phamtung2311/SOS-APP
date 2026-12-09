import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/data/models/call_session.dart';
import 'package:sos_safe_family/data/models/encrypted_sos_payload.dart';
import 'package:sos_safe_family/data/models/geofence.dart';
import 'package:sos_safe_family/data/models/sos_event.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/geofence_service.dart';
import 'package:sos_safe_family/data/services/replay_guard.dart';
import 'package:sos_safe_family/data/services/sos_service.dart';
import 'package:sos_safe_family/presentation/screens/sos_countdown_screen.dart';

import '../helper/e2e_contract_stubs.dart';
import '../helper/e2e_test_harness.dart';
import '../helper/fake_backend_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Tier 4: Real-World Multi-Device Mission Scenarios (S1 - S5)', () {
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

    // ========================================================================
    // S1: Critical Incident Lifecycle (Night Ride -> Crash -> AI -> SOS -> Call -> Safe)
    // ========================================================================
    test('Scenario S1: Vòng đời cứu nạn ban đêm trọn vẹn (Khởi hành -> Tai nạn -> AI phân tích -> Phát SOS -> Gọi cứu hộ -> An toàn)', () async {
      // --- Giai đoạn 1: Alice khởi hành ban đêm (23:15) từ trường về nhà ---
      final departureTime = DateTime(2026, 11, 20, 23, 15, 0);
      final journey = JourneySession(
        id: 'journey-night-01',
        userId: harness.alice.uid,
        destinationName: 'Nhà riêng',
        destLatitude: 21.0285,
        destLongitude: 105.8542,
        startTime: departureTime,
        status: JourneyStatus.active,
      );
      expect(journey.status, equals(JourneyStatus.active));

      // --- Giai đoạn 2: Rời vùng an toàn trường học (Geofence EXIT) ---
      const schoolFence = Geofence(
        id: 'fence-school',
        name: 'Trường học',
        centerLatitude: 20.9806,
        centerLongitude: 105.7958,
        radiusMeters: 200.0,
        isInside: true,
      );

      // Điểm di chuyển ra ngoài cách 800m
      final geoUpdate = GeofenceService.evaluateGeofenceUpdate(
        currentPos: const LatLng(20.9880, 105.8030),
        fences: [schoolFence],
      );
      expect(geoUpdate.hasTransitions, isTrue);
      expect(geoUpdate.transitions.first.isExit, isTrue);
      expect(geoUpdate.fences.first.isInside, isFalse);

      // --- Giai đoạn 3 & 4: Xe chạy 55 km/h giảm tốc đột ngột về 0 km/h (Va chạm) & AI phân tích ---
      final incidentTime = DateTime(2026, 11, 20, 23, 28, 0);
      final aiAssessment = harness.aiRiskService.evaluate(
        speedKmh: 0.0,
        previousSpeedKmh: 55.0, // Tụt tốc độ đột ngột
        batteryLevel: 68.0,
        isMockGps: false,
        isOutsideSafeZone: true, // Ngoài vùng an toàn đêm khuya
        timestamp: incidentTime,
      );

      // AI phân tích đánh giá nguy cơ cao / nguy cấp và khuyến nghị SOS
      expect(aiAssessment.level.isHighOrAbove, isTrue);
      expect(aiAssessment.contributingFactors.any((f) => f.contains('va chạm') || f.contains('phanh')), isTrue);
      expect(aiAssessment.recommendation, isNotEmpty);

      // --- Giai đoạn 5: Kích hoạt khẩn cấp SOS không rào cản (Zero-Barrier) ---
      final sosEvent = await harness.alice.activateSos(
        lat: 20.9880,
        lng: 105.8030,
        isMocked: false,
      );

      expect(harness.alice.appState.isSosActive, isTrue);
      expect(harness.alice.appState.activeSos?.sosId, equals(sosEvent.sosId));

      // Dữ liệu được mã hóa E2EE và gửi lên backend `sos_events`
      final sosDoc = store.sosEvents[sosEvent.sosId];
      expect(sosDoc, isNotNull);
      expect(sosDoc!['encryptedEvent'], isNotEmpty);
      expect(sosDoc['encryptedLocation'], isNotEmpty);

      // --- Giai đoạn 6: Người thân (Bob) nhận và giải mã tọa độ SOS ---
      final sessId = sosDoc['sessionKeyId'] as String?;
      final sessionKey = await harness.bob.appState.resolveSosSessionKey(
        targetUid: harness.alice.uid,
        sessionKeyId: sessId,
        recipientKeys:
            sosDoc['recipientKeys'] as Map<String, dynamic>?,
      );

      final sosService = SosService(cryptoService: harness.bob.crypto);
      final decryptedSos = await sosService.handleIncomingSos(
        encryptedPayload: EncryptedSosPayload(
          event: SosEvent.fromJson(const <String, dynamic>{}),
          encryptedEvent: sosDoc['encryptedEvent'] as String,
          encryptedLocation: sosDoc['encryptedLocation'] as String,
        ),
        sharedKey: SecretKey(sessionKey),
      );

      expect(decryptedSos.senderName, equals(harness.alice.displayName));
      expect(decryptedSos.lat, closeTo(20.9880, 0.0001));
      expect(decryptedSos.lng, closeTo(105.8030, 0.0001));

      // --- Giai đoạn 7: Bob kết nối cuộc gọi VoIP 2 chiều tức thì qua WebRTC ---
      final callId = 'call-s1-${sosEvent.sosId}';
      final callSession = await harness.bob.callService.startCall(
        callId: callId,
        callerUid: harness.bob.uid,
        callerName: harness.bob.displayName,
        receiverUid: harness.alice.uid,
        receiverName: harness.alice.displayName,
      );
      expect(callSession.status, equals(CallStatus.ringing));

      // Alice bắt máy
      await harness.alice.callService.acceptCall(callId);
      final connectedCallDoc = store.calls[callId]!;
      expect(connectedCallDoc['status'], equals('connected'));

      // --- Giai đoạn 8: Xác nhận an toàn và kết thúc sự cố ---
      await harness.alice.resolveSos();
      await harness.bob.callService.endCall(callId);

      expect(harness.alice.appState.isSosActive, isFalse);

      final finalSosDoc = store.sosEvents[sosEvent.sosId]!;
      expect(finalSosDoc['status'], equals('resolved'));

      final finalCallDoc = store.calls[callId]!;
      expect(finalCallDoc['status'], equals('ended'));

      // Ghi nhận đầy đủ vào audit trail
      expect(harness.alice.appState.auditLogs.any((l) => l.contains('an toàn')), isTrue);
    });

    // ========================================================================
    // S2: Adversarial Cyber Attack Mitigation & Replay Defense
    // ========================================================================
    test('Scenario S2: Phòng thủ và vô hiệu hóa tấn công mạng (MITM sửa gói tin, phát lại cũ, trùng nonce, Mock GPS)', () async {
      final key = Uint8List.fromList(List.generate(32, (i) => (i * 3 + 7) % 256));

      // 1. Kẻ tấn công chặn bắt gói tin hợp lệ
      final legitimateEvent = SosEvent(
        sosId: 'sos-s2-atk',
        senderName: 'Alice Pham',
        lat: 21.0285,
        lng: 105.8542,
        isMocked: false,
        batteryLevel: 92,
        timestamp: DateTime.now(),
      );

      final encryptedWire = await harness.alice.crypto.encryptTextMessage(
        jsonEncode(legitimateEvent.toJson()),
        key,
      );

      // --- Đợt tấn công 1: Sửa đổi 1 byte trong ciphertext (Tampering) ---
      final tamperedCiphertext = Uint8List.fromList(encryptedWire.ciphertext);
      tamperedCiphertext[0] ^= 0xFF; // Đảo toàn bộ 8 bit byte đầu
      final tamperedPayload = EncryptedPayload(
        ciphertext: tamperedCiphertext,
        nonce: encryptedWire.nonce,
        mac: encryptedWire.mac,
      );

      // AES-256-GCM từ chối xác thực MAC
      expect(
        () => harness.bob.crypto.decryptMediaBytes(tamperedPayload, key),
        throwsA(isA<SecretBoxAuthenticationError>()),
      );

      // --- Đợt tấn công 2: Phát lại ngay lập tức (Duplicate Nonce Replay) ---
      final guard = ReplayGuard();
      final now = DateTime.now();
      final nonceB64 = encryptedWire.nonceBase64;

      final firstPass = guard.check(nonceBase64: nonceB64, timestamp: now, now: now);
      expect(firstPass, equals(ReplayVerdict.accepted));

      final duplicateReplay = guard.check(nonceBase64: nonceB64, timestamp: now, now: now);
      expect(duplicateReplay, equals(ReplayVerdict.duplicateNonce));

      // --- Đợt tấn công 3: Phát lại gói tin cũ sau 35 phút (Expired Replay) ---
      final expiredPacket = guard.check(
        nonceBase64: 'b2xkX2F0dGFja19ub25jZQ==',
        timestamp: now.subtract(const Duration(minutes: 35)), // > 30 phút TTL
        now: now,
      );
      expect(expiredPacket, equals(ReplayVerdict.expired));

      // --- Đợt tấn công 4: Dùng ứng dụng Mock GPS giả mạo tọa độ ---
      final fakeGpsPos = Position(
        latitude: 21.0285,
        longitude: 105.8542,
        timestamp: now,
        accuracy: 1.0,
        altitude: 0.0,
        altitudeAccuracy: 0.0,
        heading: 0.0,
        headingAccuracy: 0.0,
        speed: 0.0,
        speedAccuracy: 0.0,
        isMocked: true, // Mocked
      );

      final tamperReport = await harness.alice.tamperDetector.inspect(position: fakeGpsPos);
      expect(tamperReport.isMockLocation, isTrue);
      expect(tamperReport.isTrusted, isFalse);
    });

    // ========================================================================
    // S3: Interactive Multi-Device Family Coordination
    // ========================================================================
    test('Scenario S3: Điều phối gia đình 3 thiết bị (Mẹ, Bố, Con Gái: Mật mã riêng tư, biệt danh, hành trình)', () async {
      // 1. Kiểm tra thỏa thuận khóa ECDH theo cặp giữa 3 thành viên
      expect(harness.alice.pairwiseSharedKeys[harness.bob.uid], isNotNull);
      expect(harness.alice.pairwiseSharedKeys[harness.carol.uid], isNotNull);
      expect(harness.bob.pairwiseSharedKeys[harness.carol.uid], isNotNull);

      // 2. Mẹ gửi tin nhắn riêng tư cho Con Gái Carol
      const momToCarol = 'Con gái tan học chưa, mẹ đang trên đường đón nhé!';
      final encMomMsg = await harness.alice.encryptMessageTo(harness.carol, momToCarol);

      final decCarolMsg = await harness.carol.decryptMessageFrom(harness.alice, encMomMsg);
      expect(decCarolMsg, equals(momToCarol));

      // 3. Carol bắt đầu chia sẻ hành trình đến trường
      final journeyKey = SecretKey(harness.carol.pairwiseSharedKeys[harness.alice.uid]!);
      final waypoints = [
        JourneyWaypoint(latitude: 21.0285, longitude: 105.8542, speed: 20.0, timestamp: DateTime.now()),
        JourneyWaypoint(latitude: 21.0310, longitude: 105.8580, speed: 25.0, timestamp: DateTime.now()),
      ];

      final encWaypoints = await harness.journeyService.encryptWaypoints(waypoints, journeyKey);

      // Cả Mẹ (Alice) đều giải mã được hành trình của con
      final decWaypoints = await harness.journeyService.decryptWaypoints(encWaypoints, journeyKey);
      expect(decWaypoints.length, equals(2));
      expect(decWaypoints.first.latitude, closeTo(21.0285, 0.0001));

      // 4. Carol tới trường (ENTER School Geofence)
      const schoolFence = Geofence(
        id: 'school-carol',
        name: 'Trường học Carol',
        centerLatitude: 21.0310,
        centerLongitude: 105.8580,
        radiusMeters: 100.0,
        isInside: false,
      );

      final update = GeofenceService.evaluateGeofenceUpdate(
        currentPos: const LatLng(21.0310, 105.8580),
        fences: [schoolFence],
      );
      expect(update.hasTransitions, isTrue);
      expect(update.transitions.first.isEnter, isTrue);
    });

    // ========================================================================
    // S4: Accidental SOS Press & Recovery
    // ========================================================================
    testWidgets('Scenario S4: Nhấn nhầm SOS trong túi và hủy kịp thời trong 3 giây đếm ngược không phát báo động giả', (tester) async {
      // 1. Kiểm tra số lượng sự kiện ban đầu trên backend
      final initialCount = store.sosEvents.length;

      bool confirmTriggered = false;
      bool cancelTriggered = false;

      // 2. Người dùng nhấn giữ SOS 2.5s -> Hệ thống kích hoạt màn hình đếm ngược SosCountdownScreen (3 giây)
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
                harness.alice.appState.addAuditLog(
                  'Người dùng đã bấm [HỦY] trên màn hình đếm ngược SOS — hủy bỏ khẩn cấp',
                );
              },
            ),
          ),
        ),
      );
      await tester.pump();

      // Xác nhận widget đếm ngược đang hiển thị số 3 và nút HỦY
      expect(find.text('3'), findsOneWidget);
      final cancelButton = find.widgetWithText(OutlinedButton, 'HỦY');
      expect(cancelButton, findsOneWidget);

      // Đếm ngược trôi qua 1 giây -> đồng hồ hiển thị 2
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('2'), findsOneWidget);

      // Người dùng phát hiện bấm nhầm trong túi và bấm [HỦY]
      await tester.tap(cancelButton);
      await tester.pump();

      // Xác thực callback onCancel đã được kích hoạt, onConfirm không được gọi
      expect(cancelTriggered, isTrue);
      expect(confirmTriggered, isFalse);

      // Cho thời gian trôi thêm 5 giây để kiểm tra Timer đếm ngược đã thực sự bị hủy triệt để
      await tester.pump(const Duration(seconds: 5));
      expect(confirmTriggered, isFalse);

      // 3. Xác thực không có bất kỳ SOS event nào phát tán lên backend
      expect(store.sosEvents.length, equals(initialCount));

      // 4. Thiết bị của Alice và Bob đều ở trạng thái bình thường (không bị kích hoạt SOS)
      expect(harness.alice.appState.isSosActive, isFalse);
      expect(harness.bob.appState.isSosActive, isFalse);
      expect(harness.alice.appState.auditLogs.first, contains('hủy bỏ'));
    });

    // ========================================================================
    // S5: Adaptive Battery Conservation Streaming
    // ========================================================================
    test('Scenario S5: Tối ưu năng lượng thích ứng khi pin xuống thấp (<15%) trong chuyến đi dài', () {
      // 1. Ban đầu pin khỏe (85%), xe chạy 60 km/h -> nhịp lấy mẫu nhanh 10 giây
      final fastInterval = harness.journeyService.calculateAdaptiveInterval(
        currentSpeedKmh: 60.0,
        batteryLevel: 85.0,
        isInsideSafeZone: false,
        threatLevel: ThreatLevel.low,
      );
      expect(fastInterval, equals(10));

      // 2. Di chuyển đường dài liên tục, pin giảm xuống 11% (< 15%)
      final conservedInterval = harness.journeyService.calculateAdaptiveInterval(
        currentSpeedKmh: 60.0,
        batteryLevel: 11.0, // Pin yếu
        isInsideSafeZone: false,
        threatLevel: ThreatLevel.low,
      );
      // Thuật toán thích ứng tự động giãn nhịp lên 120s để bảo tồn nguồn
      expect(conservedInterval, equals(120));

      // 3. AI Risk cảnh báo pin yếu kèm khuyến nghị
      final risk = harness.aiRiskService.evaluate(
        speedKmh: 60.0,
        previousSpeedKmh: 60.0,
        batteryLevel: 0.11,
        isMockGps: false,
        isOutsideSafeZone: true,
        timestamp: DateTime.now(),
      );
      expect(risk.contributingFactors.any((f) => f.toLowerCase().contains('pin')), isTrue);
      expect(risk.level.isElevatedOrAbove, isTrue);
    });
  });
}
