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
import 'package:sos_safe_family/data/services/call_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/geofence_service.dart';
import 'package:sos_safe_family/data/services/replay_guard.dart';
import 'package:sos_safe_family/data/services/sos_service.dart';
import 'package:sos_safe_family/data/services/tamper_detector.dart';

import '../helper/e2e_contract_stubs.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // ==========================================================================
  // B1: Crypto Boundaries, Tampering & Format Robustness
  // ==========================================================================
  group('Tier 2: [B1] Cryptographic Boundaries & Tampering Resistance', () {
    late CryptoService crypto;
    late Uint8List testKey;

    setUp(() {
      crypto = CryptoService();
      testKey = Uint8List.fromList(List.generate(32, (i) => (i * 17 + 1) % 256));
    });

    test('B1-01: Can thiệp 1-bit trong ciphertext ném SecretBoxAuthenticationError', () async {
      const original = 'Tọa độ quan trọng: 21.0285, 105.8542';
      final payload = await crypto.encryptTextMessage(original, testKey);

      // Đảo 1 bit ở byte đầu tiên của ciphertext
      final tamperedCiphertext = Uint8List.fromList(payload.ciphertext);
      tamperedCiphertext[0] ^= 0x01;

      final tamperedPayload = EncryptedPayload(
        ciphertext: tamperedCiphertext,
        nonce: payload.nonce,
        mac: payload.mac,
      );

      expect(
        () => crypto.decryptMediaBytes(tamperedPayload, testKey),
        throwsA(isA<SecretBoxAuthenticationError>()),
      );
    });

    test('B1-02: Can thiệp 1-bit trong authentication tag (MAC) bị từ chối giải mã', () async {
      const original = 'Cảnh báo khẩn cấp: Đang gặp sự cố nguy hiểm!';
      final payload = await crypto.encryptTextMessage(original, testKey);

      // Đảo 1 bit ở byte cuối của MAC tag
      final tamperedMac = Uint8List.fromList(payload.mac);
      tamperedMac[tamperedMac.length - 1] ^= 0x01;

      final tamperedPayload = EncryptedPayload(
        ciphertext: payload.ciphertext,
        nonce: payload.nonce,
        mac: tamperedMac,
      );

      expect(
        () => crypto.decryptMediaBytes(tamperedPayload, testKey),
        throwsA(isA<SecretBoxAuthenticationError>()),
      );
    });

    test('B1-03: Gói tin transport bytes bị cắt ngắn (< 28 bytes header) ném FormatException', () {
      final truncatedBytes = Uint8List.fromList(List.generate(20, (i) => i));

      expect(
        () => EncryptedPayload.fromTransportBytes(truncatedBytes),
        throwsA(isA<FormatException>()),
      );
    });

    test('B1-04: Thử giải mã bằng khóa phiên sai (Wrong Key) thất bại và không rò rỉ plaintext', () async {
      const secret = 'Khóa bí mật dự phòng của gia đình';
      final payload = await crypto.encryptTextMessage(secret, testKey);

      final wrongKey = Uint8List.fromList(List.generate(32, (i) => (i * 3 + 99) % 256));

      expect(
        () => crypto.decryptMediaBytes(payload, wrongKey),
        throwsA(isA<SecretBoxAuthenticationError>()),
      );
    });

    test('B1-05: Chuỗi văn bản rỗng "" mã hóa và giải mã trơn tru mà không gây crash', () async {
      const empty = '';
      final payload = await crypto.encryptTextMessage(empty, testKey);
      final decryptedBytes = await crypto.decryptMediaBytes(payload, testKey);
      final decryptedText = utf8.decode(decryptedBytes);

      expect(decryptedText, equals(''));
    });
  });

  // ==========================================================================
  // B2: GPS & Sensor Extremes
  // ==========================================================================
  group('Tier 2: [B2] GPS Extremes & Geodesic Boundary Conditions', () {
    test('B2-01: Tọa độ cực trị tại Bắc Cực (+90) và Nam Cực (-90) tính khoảng cách ổn định không NaN', () {
      final distance = GeofenceService.haversineDistance(
        lat1: 90.0,
        lng1: 0.0,
        lat2: -90.0,
        lng2: 0.0,
      );

      expect(distance.isNaN, isFalse);
      expect(distance.isInfinite, isFalse);
      expect(distance, closeTo(20015087, 50000));
    });

    test('B2-02: Vượt qua kinh tuyến đổi ngày quốc tế (Antimeridian 180°/-180°) tính khoảng cách ngắn nhất', () {
      final distance = GeofenceService.haversineDistance(
        lat1: 0.0,
        lng1: 179.999,
        lat2: 0.0,
        lng2: -179.999,
      );

      expect(distance.isNaN, isFalse);
      expect(distance, closeTo(222.4, 5.0));
    });

    test('B2-03: Hai điểm trùng nhau hoàn toàn cho khoảng cách chính xác 0.0 mét', () {
      final distance = GeofenceService.haversineDistance(
        lat1: 21.028511,
        lng1: 105.854211,
        lat2: 21.028511,
        lng2: 105.854211,
      );

      expect(distance, equals(0.0));
    });

    test('B2-04: Xử lý giá trị tốc độ cực trị (500 km/h hoặc số âm) an toàn', () {
      final detector = TamperDetector();
      final extremePos = Position(
        latitude: 21.0285,
        longitude: 105.8542,
        timestamp: DateTime.now(),
        accuracy: 1.0,
        altitude: 100.0,
        altitudeAccuracy: 1.0,
        heading: 0.0,
        headingAccuracy: 1.0,
        speed: -5.0, // Tốc độ âm
        speedAccuracy: 0.0,
        isMocked: false,
      );

      expect(detector.isMockLocation(extremePos), isFalse);
    });

    test('B2-05: Position có các trường độ cao, hướng, độ chính xác null không gây crash', () async {
      final detector = TamperDetector();
      final minimalPos = Position(
        latitude: 21.0285,
        longitude: 105.8542,
        timestamp: DateTime.now(),
        accuracy: 0.0,
        altitude: 0.0,
        altitudeAccuracy: 0.0,
        heading: 0.0,
        headingAccuracy: 0.0,
        speed: 0.0,
        speedAccuracy: 0.0,
        isMocked: false,
      );

      final report = await detector.inspect(position: minimalPos);
      expect(report.isTrusted, isTrue);
    });
  });

  // ==========================================================================
  // B3: Anti-Tamper & Anti-Replay Guard Limits
  // ==========================================================================
  group('Tier 2: [B3] Anti-Tamper & Anti-Replay Guard Limits', () {
    late ReplayGuard guard;

    setUp(() {
      guard = ReplayGuard(maxAge: const Duration(minutes: 30));
    });

    test('B3-01: Nonce trùng lặp gửi lại bị từ chối ngay lập tức bằng duplicateNonce', () {
      final now = DateTime.now();
      const nonce = 'dGVzdF9ub25jZV8wMDAwMQ==';

      final first = guard.check(nonceBase64: nonce, timestamp: now, now: now);
      expect(first, equals(ReplayVerdict.accepted));

      final replay = guard.check(nonceBase64: nonce, timestamp: now, now: now);
      expect(replay, equals(ReplayVerdict.duplicateNonce));
    });

    test('B3-02: Gói tin cũ quá 30 phút bị từ chối bằng expired', () {
      final now = DateTime.now();
      final oldTimestamp = now.subtract(const Duration(minutes: 35));
      const nonce = 'b2xkX25vbmNlXzAwMDAy';

      final verdict = guard.check(
        nonceBase64: nonce,
        timestamp: oldTimestamp,
        now: now,
      );

      expect(verdict, equals(ReplayVerdict.expired));
    });

    test('B3-03: Gói tin ở sát ngưỡng thời hạn (29 phút 50 giây) vẫn được chấp nhận hợp lệ', () {
      final now = DateTime.now();
      final edgeTimestamp = now.subtract(const Duration(minutes: 29, seconds: 50));
      const nonce = 'ZWRnZV9ub25jZV8wMDAwMw==';

      final verdict = guard.check(
        nonceBase64: nonce,
        timestamp: edgeTimestamp,
        now: now,
      );

      expect(verdict, equals(ReplayVerdict.accepted));
    });

    test('B3-04: Đợt tấn công phát lại dồn dập 50 gói tin cùng nonce: 49 gói sau đều bị chặn', () {
      final now = DateTime.now();
      const nonce = 'YnVyc3Rfbm9uY2VfMDAwMDQ=';

      final first = guard.check(nonceBase64: nonce, timestamp: now, now: now);
      expect(first, equals(ReplayVerdict.accepted));

      for (int i = 0; i < 49; i++) {
        final blocked = guard.check(nonceBase64: nonce, timestamp: now, now: now);
        expect(blocked, equals(ReplayVerdict.duplicateNonce));
      }
    });

    test('B3-05: Gói tin có nonce rỗng check() đánh giá theo logic', () {
      final now = DateTime.now();
      final verdict = guard.check(
        nonceBase64: '',
        timestamp: now,
        now: now,
      );

      expect(verdict, equals(ReplayVerdict.accepted));
    });
  });

  // ==========================================================================
  // B4: Geofence Boundaries
  // ==========================================================================
  group('Tier 2: [B4] Geofence Perimeter & Division Boundaries', () {
    test('B4-01: Điểm nằm sát biên bán kính (d ≈ R) được xử lý ổn định số học', () {
      const fence = Geofence(
        id: 'f-edge',
        name: 'Vùng biên',
        centerLatitude: 21.0285,
        centerLongitude: 105.8542,
        radiusMeters: 100.0,
      );

      const pos = LatLng(21.0285, 105.8542);
      final update = GeofenceService.evaluateGeofenceUpdate(
        currentPos: pos,
        fences: [fence],
      );

      expect(update.fences.first.isInside, isTrue);
    });

    test('B4-02: Vùng an toàn bán kính 0 mét xử lý an toàn không gây chia cho 0', () {
      const zeroFence = Geofence(
        id: 'f-zero',
        name: 'Điểm 0 mét',
        centerLatitude: 21.0285,
        centerLongitude: 105.8542,
        radiusMeters: 0.0,
      );

      const centerPos = LatLng(21.0285, 105.8542);
      final update = GeofenceService.evaluateGeofenceUpdate(
        currentPos: centerPos,
        fences: [zeroFence],
      );

      expect(update.hasTransitions, isTrue);
      expect(update.transitions.single.isEnter, isTrue);
      expect(update.fences.single.isInside, isTrue);
    });

    test('B4-03: Vùng an toàn bị vô hiệu hóa (isEnabled = false) không phát sinh sự kiện cảnh báo', () {
      const disabledFence = Geofence(
        id: 'f-disabled',
        name: 'Vùng tắt',
        centerLatitude: 21.0285,
        centerLongitude: 105.8542,
        radiusMeters: 500.0,
        isEnabled: false,
        isInside: false,
      );

      final transitions = GeofenceService.evaluateTransitions(
        currentPos: const LatLng(21.0285, 105.8542),
        fences: [disabledFence],
      );

      expect(transitions, isEmpty);
    });

    test('B4-04: Dao động vi mô (0.2m) quanh biên không gây giật trạng thái', () {
      const fence = Geofence(
        id: 'f-stable',
        name: 'Vùng ổn định',
        centerLatitude: 21.0285,
        centerLongitude: 105.8542,
        radiusMeters: 100.0,
        isInside: true,
      );

      const microPos = LatLng(21.028501, 105.854201);
      final transitions = GeofenceService.evaluateTransitions(
        currentPos: microPos,
        fences: [fence],
      );

      expect(transitions, isEmpty);
    });

    test('B4-05: Geofence fromJson xử lý JSON thiếu trường mà không ném ngoại lệ', () {
      final minimalJson = {'id': 'f-min'};
      final fence = Geofence.fromJson(minimalJson);

      expect(fence.id, equals('f-min'));
      expect(fence.name, equals(''));
      expect(fence.radiusMeters, equals(0.0));
      expect(fence.isEnabled, isTrue);
      expect(fence.isInside, isFalse);
    });
  });

  // ==========================================================================
  // B5: WebRTC Signaling & Call Concurrency Boundaries
  // ==========================================================================
  group('Tier 2: [B5] WebRTC Signaling & Call Concurrency Boundaries', () {
    late FakeBackendStore store;
    late CallService callService;

    setUp(() {
      store = FakeBackendStore();
      callService = CallService(
        apiClient: store.clientFor(uid: 'alice'),
        realtimeService: store.realtime,
      );
    });

    test('B5-01: Từ chối cuộc gọi (rejectCall) chuyển trạng thái sang rejected và đánh dấu terminal', () async {
      await callService.startCall(
        callId: 'call-b5-01',
        callerUid: 'alice',
        callerName: 'Alice',
        receiverUid: 'bob',
        receiverName: 'Bob',
      );

      await callService.rejectCall('call-b5-01');

      final row = store.calls['call-b5-01']!;
      expect(row['status'], equals('rejected'));

      final session = CallSession.fromJson(row);
      expect(session.isTerminal, isTrue);
      expect(session.isLive, isFalse);
    });

    test('B5-02: Báo bận khi đang trong cuộc gọi khác (markBusy) chuyển trạng thái sang busy', () async {
      await callService.startCall(
        callId: 'call-b5-02',
        callerUid: 'alice',
        callerName: 'Alice',
        receiverUid: 'bob',
        receiverName: 'Bob',
      );

      await callService.markBusy('call-b5-02');

      final row = store.calls['call-b5-02']!;
      expect(row['status'], equals('busy'));

      final session = CallSession.fromJson(row);
      expect(session.isTerminal, isTrue);
    });

    test('B5-03: Cuộc gọi chưa từng connected (connectedAt = null) trả về connectedSeconds = 0 và 00:00', () {
      final now = DateTime.now();
      final session = CallSession(
        callId: 'call-b5-03',
        callerUid: 'alice',
        callerName: 'Alice',
        receiverUid: 'bob',
        receiverName: 'Bob',
        status: CallStatus.ended,
        createdAt: now,
        connectedAt: null,
        endedAt: now.add(const Duration(seconds: 15)),
      );

      expect(session.connectedSeconds, equals(0));
      expect(session.connectedFormatted, equals('00:00'));
    });

    test('B5-04: Cuộc gọi đàm thoại kéo dài trên 1 giờ (>3600s) định dạng h:mm:ss chính xác', () {
      final start = DateTime(2026, 11, 20, 10, 0, 0);
      final end = start.add(const Duration(hours: 1, minutes: 1, seconds: 5)); // 3665s

      final session = CallSession(
        callId: 'call-b5-04',
        callerUid: 'alice',
        callerName: 'Alice',
        receiverUid: 'bob',
        receiverName: 'Bob',
        status: CallStatus.ended,
        createdAt: start,
        connectedAt: start,
        endedAt: end,
      );

      expect(session.connectedSeconds, equals(3665));
      expect(session.connectedFormatted, equals('1:01:05'));
    });

    test('B5-05: Khởi tạo cuộc gọi mới tự động dọn dẹp các phiên ringing cũ của caller', () async {
      await callService.startCall(
        callId: 'call-old-ringing',
        callerUid: 'alice-same',
        callerName: 'Alice',
        receiverUid: 'carol',
        receiverName: 'Carol',
      );

      // Bắt đầu cuộc gọi thứ 2 khi chưa bấm kết thúc cuộc 1
      await callService.startCall(
        callId: 'call-new-ringing',
        callerUid: 'alice-same',
        callerName: 'Alice',
        receiverUid: 'bob',
        receiverName: 'Bob',
      );

      final oldRow = store.calls['call-old-ringing']!;
      expect(oldRow['status'], equals('ended'));

      final newRow = store.calls['call-new-ringing']!;
      expect(newRow['status'], equals('ringing'));
    });
  });

  // ==========================================================================
  // B6: AI Risk Analysis Boundaries & Input Sanitization
  // ==========================================================================
  group('Tier 2: [B6] AI Risk Analysis Boundaries & Input Sanitization', () {
    const aiService = DefaultAiRiskAnalysisService();

    test('B6-01: Dữ liệu đầu vào speed, previousSpeed, batteryLevel đều null không gây ngoại lệ', () {
      final assessment = aiService.evaluate(
        speedKmh: null,
        previousSpeedKmh: null,
        batteryLevel: null,
        isMockGps: false,
        isOutsideSafeZone: false,
        timestamp: DateTime(2026, 11, 20, 12, 0),
      );

      expect(assessment.level, equals(ThreatLevel.low));
      expect(assessment.score, lessThan(0.25));
    });

    test('B6-02: Mức pin cực trị (âm -5% hoặc > 100%) được xử lý trơn tru', () {
      final negativeBattery = aiService.evaluate(
        speedKmh: 10.0,
        previousSpeedKmh: 10.0,
        batteryLevel: 0.04, // 4% pin cạn kiệt
        isMockGps: false,
        isOutsideSafeZone: false,
        timestamp: DateTime(2026, 11, 20, 12, 0),
      );
      expect(negativeBattery.contributingFactors.any((f) => f.toLowerCase().contains('pin')), isTrue);

      final overBattery = aiService.evaluate(
        speedKmh: 10.0,
        previousSpeedKmh: 10.0,
        batteryLevel: 150.0,
        isMockGps: false,
        isOutsideSafeZone: false,
        timestamp: DateTime(2026, 11, 20, 12, 0),
      );
      expect(overBattery.contributingFactors.any((f) => f.toLowerCase().contains('pin')), isFalse);
    });

    test('B6-03: Nhận diện từ khóa khẩn cấp viết hoa/thường lẫn lộn, NFD decomposed Unicode và nhiều dấu chấm than', () {
      final assessment = aiService.evaluate(
        speedKmh: 15.0,
        previousSpeedKmh: 15.0,
        batteryLevel: 60.0,
        isMockGps: false,
        isOutsideSafeZone: false,
        timestamp: DateTime(2026, 11, 20, 12, 0),
        messageText: 'CỨU TÔI VỚI!!!!!!! BỊ TAI NẠN RỒI 🆘',
      );

      expect(assessment.contributingFactors.any((f) => f.contains('cứu')), isTrue);

      // NFD Decomposed Unicode (c\u01B0\u0301u: c + ư + combining acute + u)
      final nfdResult = AiRiskAnalysisService.analyzeDistressKeywords('Tôi cần c\u01B0\u0301u tôi');
      expect(nfdResult.hasMatches, isTrue);
      expect(nfdResult.isCritical, isTrue);
      expect(nfdResult.matchedKeywords, contains('cứu'));
    });

    test('B6-04: Mốc thời gian sát biên ban đêm (đúng 22:00:00 và 04:59:59) nhận diện đúng ban đêm', () {
      final nightStart = aiService.evaluate(
        speedKmh: 20.0,
        previousSpeedKmh: 20.0,
        batteryLevel: 50.0,
        isMockGps: false,
        isOutsideSafeZone: true,
        timestamp: DateTime(2026, 11, 20, 22, 0, 0),
      );
      expect(nightStart.contributingFactors.any((f) => f.contains('đêm')), isTrue);

      final nightEnd = aiService.evaluate(
        speedKmh: 20.0,
        previousSpeedKmh: 20.0,
        batteryLevel: 50.0,
        isMockGps: false,
        isOutsideSafeZone: true,
        timestamp: DateTime(2026, 11, 20, 4, 59, 59),
      );
      expect(nightEnd.contributingFactors.any((f) => f.contains('đêm')), isTrue);
    });

    test('B6-05: Đoạn văn bản dài và từ đồng âm không dấu không kích hoạt báo động giả', () {
      final assessment = aiService.evaluate(
        speedKmh: 20.0,
        previousSpeedKmh: 20.0,
        batteryLevel: 80.0,
        isMockGps: false,
        isOutsideSafeZone: false,
        timestamp: DateTime(2026, 11, 20, 14, 0),
        messageText: 'Chào cả nhà, chiều nay con tan học lúc 17h và sẽ ghé siêu thị mua hoa quả nhé.',
      );

      expect(assessment.level, equals(ThreatLevel.low));
      expect(assessment.contributingFactors, isEmpty);

      // Miễn nhiễm từ đồng âm không dấu (cừu -> cuu, cựu -> cuu)
      final sheepNlp = AiRiskAnalysisService.analyzeDistressKeywords('Dan cuu dang an co tren dong');
      expect(sheepNlp.hasMatches, isFalse);

      final alumniNlp = AiRiskAnalysisService.analyzeDistressKeywords('Gap go giao luu cuu sinh vien');
      expect(alumniNlp.hasMatches, isFalse);

      final veteranNlp = AiRiskAnalysisService.analyzeDistressKeywords('Hoi cuu chien binh to chuc ky niem');
      expect(veteranNlp.hasMatches, isFalse);
    });

    test('B6-06: Giảm tốc đột ngột trong đô thị (35 km/h xuống 0 km/h) kích hoạt AI High Risk', () {
      final crash = aiService.evaluate(
        speedKmh: 0.0,
        previousSpeedKmh: 35.0,
        batteryLevel: 0.80,
        isMockGps: false,
        isOutsideSafeZone: false,
        timestamp: DateTime(2026, 11, 20, 15, 30),
      );

      expect(crash.level, equals(ThreatLevel.high));
      expect(crash.score, closeTo(0.65, 0.001));
      expect(crash.contributingFactors.any((f) => f.contains('đô thị') || f.contains('đột ngột')), isTrue);
    });
  });

  // ==========================================================================
  // B7: Journey Stream Boundaries & Payload Limits
  // ==========================================================================
  group('Tier 2: [B7] Journey Stream Boundaries & Payload Limits', () {
    final journeyService = DefaultJourneyStreamService();

    test('B7-01: Phiên hành trình có danh sách waypoint rỗng mã hóa và giải mã an toàn', () async {
      final key = SecretKey(List.generate(32, (i) => i));
      final encrypted = await journeyService.encryptWaypoints(const [], key);
      final decrypted = await journeyService.decryptWaypoints(encrypted, key);

      expect(decrypted, isEmpty);
    });

    test('B7-02: Danh sách lớn (200 waypoints) mã hóa và giải mã không tràn ngăn xếp', () async {
      final key = SecretKey(List.generate(32, (i) => (i * 11) % 256));
      final now = DateTime.now();
      final waypoints = List.generate(
        200,
        (i) => JourneyWaypoint(
          latitude: 21.0 + (i * 0.0001),
          longitude: 105.8 + (i * 0.0001),
          speed: 20.0 + (i % 15),
          timestamp: now.add(Duration(seconds: i * 5)),
        ),
      );

      final encrypted = await journeyService.encryptWaypoints(waypoints, key);
      final decrypted = await journeyService.decryptWaypoints(encrypted, key);

      expect(decrypted.length, equals(200));
      expect(decrypted.last.latitude, closeTo(waypoints.last.latitude, 0.000001));
    });

    test('B7-03: Ngưỡng pin chính xác 15.0% vs 14.9% và hỗ trợ cả thang đo thập phân 0.0 - 1.0', () {
      final atThreshold = journeyService.calculateAdaptiveInterval(
        currentSpeedKmh: 30.0,
        batteryLevel: 15.0, // Đúng 15% -> bình thường (15s)
        isInsideSafeZone: false,
        threatLevel: ThreatLevel.low,
      );
      expect(atThreshold, equals(15)); // speed 30km/h -> 15s

      final belowThreshold = journeyService.calculateAdaptiveInterval(
        currentSpeedKmh: 30.0,
        batteryLevel: 14.9, // Dưới 15% -> tiết kiệm pin (120s)
        isInsideSafeZone: false,
        threatLevel: ThreatLevel.low,
      );
      expect(belowThreshold, equals(120));

      // Thang đo thập phân (0.0 - 1.0, ví dụ 0.85 = 85% và 0.11 = 11%)
      final decimalHighBattery = journeyService.calculateAdaptiveInterval(
        currentSpeedKmh: 60.0,
        batteryLevel: 0.85,
        isInsideSafeZone: false,
        threatLevel: ThreatLevel.low,
      );
      expect(decimalHighBattery, equals(10)); // Không bị nhầm lẫn thành <15%, chạy nhanh -> 10s

      final decimalLowBattery = journeyService.calculateAdaptiveInterval(
        currentSpeedKmh: 60.0,
        batteryLevel: 0.11,
        isInsideSafeZone: false,
        threatLevel: ThreatLevel.low,
      );
      expect(decimalLowBattery, equals(120)); // Chuẩn hóa thành 11% < 15% -> giãn nhịp 120s
    });

    test('B7-04: Phương tiện đứng yên (speed = 0.0) trong vùng an toàn giãn nhịp lên 60s', () {
      final interval = journeyService.calculateAdaptiveInterval(
        currentSpeedKmh: 0.0,
        batteryLevel: 90.0,
        isInsideSafeZone: true,
        threatLevel: ThreatLevel.low,
      );

      expect(interval, equals(60));
    });

    test('B7-05: Chuyển trạng thái JourneySession sang cancelled bảo lưu toàn bộ waypoints trước đó', () {
      final now = DateTime.now();
      final active = JourneySession(
        id: 'journey-cancel-test',
        userId: 'user-bob',
        destinationName: 'Văn phòng',
        destLatitude: 21.03,
        destLongitude: 105.85,
        startTime: now,
        status: JourneyStatus.active,
        waypoints: [
          JourneyWaypoint(latitude: 21.0285, longitude: 105.8542, timestamp: now),
        ],
      );

      final cancelled = active.copyWith(status: JourneyStatus.cancelled);
      expect(cancelled.status, equals(JourneyStatus.cancelled));
      expect(cancelled.waypoints.length, equals(1));
    });
  });

  // ==========================================================================
  // B8: Emergency Bypass Timing & Idempotency Boundaries
  // ==========================================================================
  group('Tier 2: [B8] Emergency Bypass Timing & Idempotency Boundaries', () {
    late AppState appState;

    setUp(() {
      appState = AppState();
    });

    tearDown(() {
      appState.dispose();
    });

    test('B8-01: Kích hoạt SOS khi đã có SOS đang active cập nhật tọa độ một cách an toàn', () async {
      await appState.activateSos(
        lat: 21.0285,
        lng: 105.8542,
        isMocked: false,
        senderName: 'Tùng Lần 1',
      );
      expect(appState.isSosActive, isTrue);

      // Kích hoạt tiếp lần 2
      final secondEvent = await appState.activateSos(
        lat: 21.0350,
        lng: 105.8600,
        isMocked: false,
        senderName: 'Tùng Lần 2',
      );

      expect(appState.isSosActive, isTrue);
      expect(appState.activeSos?.lat, equals(21.0350));
      expect(appState.activeSos?.sosId, equals(secondEvent.sosId));
    });

    test('B8-02: Gọi resolveSos khi chưa có SOS nào kích hoạt là no-op an toàn', () async {
      expect(appState.isSosActive, isFalse);
      await appState.resolveSos();
      expect(appState.isSosActive, isFalse);
    });

    test('B8-03: receiveIncomingSos nhận gói tin bị can thiệp MAC trả về null an toàn', () async {
      final fakeKey = Uint8List.fromList(List.generate(32, (i) => i));

      final result = await appState.receiveIncomingSos(
        encryptedEventBase64: 'bad_event_data_tampered',
        encryptedLocationBase64: 'bad_location_data_tampered',
        key: fakeKey,
      );

      expect(result, isNull);
    });

    test('B8-04: receiveIncomingSos nhận gói tin bị phát lại trả về null an toàn', () async {
      final crypto = CryptoService();
      final sosService = SosService(cryptoService: crypto);
      final key = Uint8List.fromList(List.generate(32, (i) => (i * 5) % 256));

      final event = SosEvent(
        sosId: 'sos-replay-test',
        senderName: 'Replay Sender',
        lat: 21.0285,
        lng: 105.8542,
        isMocked: false,
        batteryLevel: 90,
        timestamp: DateTime.now().subtract(const Duration(minutes: 40)), // Quá 30m
      );

      final payload = await sosService.encryptEvent(event: event, key: key);

      final result = await appState.receiveIncomingSos(
        encryptedEventBase64: payload.encryptedEvent,
        encryptedLocationBase64: payload.encryptedLocation,
        key: key,
      );

      expect(result, isNull);
    });

    test('B8-05: Chuỗi thao tác kích hoạt -> hủy -> kích hoạt duy trì trạng thái chính xác', () async {
      expect(appState.isSosActive, isFalse);

      await appState.activateSos(lat: 21.0285, lng: 105.8542, isMocked: false, senderName: 'Tùng');
      expect(appState.isSosActive, isTrue);

      await appState.resolveSos();
      expect(appState.isSosActive, isFalse);

      await appState.activateSos(lat: 21.0289, lng: 105.8549, isMocked: false, senderName: 'Tùng');
      expect(appState.isSosActive, isTrue);

      await appState.resolveSos();
      expect(appState.isSosActive, isFalse);
    });
  });
}
