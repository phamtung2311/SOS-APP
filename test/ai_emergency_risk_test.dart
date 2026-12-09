import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/ai_risk_assessment.dart';
import 'package:sos_safe_family/data/services/ai_risk_analysis_service.dart';
import 'package:sos_safe_family/presentation/widgets/ai_risk_badge.dart';

Position createTestPosition({
  double lat = 21.0285,
  double lng = 105.8542,
  double speed = 0.0, // m/s
  bool isMocked = false,
}) {
  return Position(
    latitude: lat,
    longitude: lng,
    timestamp: DateTime.fromMillisecondsSinceEpoch(1700000000000),
    accuracy: 5.0,
    altitude: 10.0,
    altitudeAccuracy: 1.0,
    heading: 0.0,
    headingAccuracy: 0.0,
    speed: speed,
    speedAccuracy: 0.1,
    isMocked: isMocked,
  );
}

void main() {
  group('Nhóm 1: AiRiskAssessment Model — Đóng gói Payload & Bất biến', () {
    test('1.1: toJson chứa đủ 5 trường bắt buộc theo đặc tả interface', () {
      final now = DateTime(2026, 11, 20, 10, 30);
      final assessment = AiRiskAssessment(
        level: ThreatLevel.high,
        score: 0.75,
        contributingFactors: const ['Ra ngoài vùng bảo vệ', 'Đêm muộn'],
        recommendation: 'Hãy gọi xác minh ngay.',
        evaluatedAt: now,
      );

      final json = assessment.toJson();
      expect(json.keys, containsAll([
        'level',
        'score',
        'contributingFactors',
        'recommendation',
        'evaluatedAt',
      ]));
      expect(json['level'], equals('high'));
      expect(json['score'], equals(0.75));
      expect(json['contributingFactors'], equals(['Ra ngoài vùng bảo vệ', 'Đêm muộn']));
      expect(json['recommendation'], equals('Hãy gọi xác minh ngay.'));
      expect(json['evaluatedAt'], equals(now.millisecondsSinceEpoch));
    });

    test('1.2: ThreatLevel enum chuyển đổi chính xác wireName, helpers và label', () {
      expect(ThreatLevel.low.wireName, equals('LOW'));
      expect(ThreatLevel.elevated.wireName, equals('ELEVATED'));
      expect(ThreatLevel.high.wireName, equals('HIGH'));
      expect(ThreatLevel.critical.wireName, equals('CRITICAL'));

      expect(ThreatLevel.fromWireName('CRITICAL'), equals(ThreatLevel.critical));
      expect(ThreatLevel.fromWireName('critical'), equals(ThreatLevel.critical));
      expect(ThreatLevel.fromWireName('elevated '), equals(ThreatLevel.elevated));
      expect(ThreatLevel.fromWireName('UNKNOWN_KEY'), equals(ThreatLevel.low));
      expect(ThreatLevel.fromWireName(null), equals(ThreatLevel.low));

      expect(ThreatLevel.low.isElevatedOrAbove, isFalse);
      expect(ThreatLevel.elevated.isElevatedOrAbove, isTrue);
      expect(ThreatLevel.high.isElevatedOrAbove, isTrue);
      expect(ThreatLevel.critical.isElevatedOrAbove, isTrue);

      expect(ThreatLevel.critical.isCritical, isTrue);
      expect(ThreatLevel.high.isCritical, isFalse);
      expect(ThreatLevel.high.isHighOrAbove, isTrue);

      expect(ThreatLevel.low.label, equals('An toàn'));
      expect(ThreatLevel.elevated.label, equals('Cần lưu ý'));
      expect(ThreatLevel.high.label, equals('Nguy cơ cao'));
      expect(ThreatLevel.critical.label, equals('Khẩn cấp'));
    });

    test('1.3: toJson / fromJson round-trip bảo toàn toàn vẹn dữ liệu', () {
      final now = DateTime(2026, 11, 20, 15, 45, 12);
      final original = AiRiskAssessment(
        level: ThreatLevel.critical,
        score: 0.95,
        contributingFactors: const [
          'Giảm tốc từ 70 km/h xuống 0 km/h',
          'Từ khóa khẩn cấp: "cứu tôi"',
        ],
        recommendation: 'NGUY CẤP: Va chạm nghiêm trọng! Gọi 115 ngay.',
        evaluatedAt: now,
      );

      final json = original.toJson();
      final restored = AiRiskAssessment.fromJson(json);

      expect(restored.level, equals(original.level));
      expect((restored.score - original.score).abs() < 0.001, isTrue);
      expect(restored.contributingFactors, equals(original.contributingFactors));
      expect(restored.recommendation, equals(original.recommendation));
      expect(restored.evaluatedAt.millisecondsSinceEpoch, equals(original.evaluatedAt.millisecondsSinceEpoch));
      expect(restored, equals(original));
      expect(restored.hashCode, equals(original.hashCode));
      expect(restored.scorePercentage, equals(95));
    });

    test('1.4: fromJson chịu lỗi tốt khi thiếu trường và tự động kẹp biên độ điểm', () {
      final incompleteJson = <String, dynamic>{
        'score': 1.85, // Vượt quá 1.0, phải được clamp về 1.0
      };

      final parsed = AiRiskAssessment.fromJson(incompleteJson);
      expect(parsed.level, equals(ThreatLevel.low));
      expect(parsed.score, equals(1.0));
      expect(parsed.contributingFactors, isEmpty);
      expect(parsed.recommendation, isEmpty);
      expect(parsed.evaluatedAt, isNotNull);

      final negativeJson = <String, dynamic>{
        'score': -0.5,
      };
      final parsedNegative = AiRiskAssessment.fromJson(negativeJson);
      expect(parsedNegative.score, equals(0.0));
    });

    test('1.5: copyWith sao chép đúng trường và bảo toàn tính bất biến', () {
      final original = AiRiskAssessment.safe();
      expect(original.level, equals(ThreatLevel.low));
      expect(original.score, equals(0.0));

      final updated = original.copyWith(
        level: ThreatLevel.elevated,
        score: 0.35,
        contributingFactors: const ['Pin yếu 12%'],
      );

      expect(updated.level, equals(ThreatLevel.elevated));
      expect(updated.score, equals(0.35));
      expect(updated.contributingFactors, equals(['Pin yếu 12%']));
      expect(updated.recommendation, equals(original.recommendation));

      // Bản gốc không hề bị biến đổi (Immutability)
      expect(original.level, equals(ThreatLevel.low));
      expect(original.score, equals(0.0));
      expect(original.contributingFactors, isEmpty);
    });
  });

  group('Nhóm 2: AiRiskAnalysisService — Heuristic & Vietnamese NLP Engine', () {
    const service = AiRiskAnalysisService();
    final dayTime = DateTime(2026, 11, 20, 14, 0); // 14:00 (Ban ngày)
    final nightTime = DateTime(2026, 11, 20, 23, 30); // 23:30 (Đêm muộn)

    test('2.1 (Baseline / An toàn): Các thông số bình thường cho kết quả Low', () {
      final result = service.evaluate(
        speedKmh: 30.0,
        previousSpeedKmh: 32.0,
        batteryLevel: 0.85,
        isMockGps: false,
        isOutsideSafeZone: false,
        timestamp: dayTime,
      );

      expect(result.level, equals(ThreatLevel.low));
      expect(result.score, equals(0.0));
      expect(result.contributingFactors, isEmpty);
      expect(result.recommendation, contains('AN TOÀN'));
    });

    test('2.2 (Pin thiết bị): Đánh giá chính xác các ngưỡng pin cạn kiệt và pin yếu', () {
      // Pin <= 5%: Phạt 0.35 -> Elevated
      final criticalBattery = service.evaluate(
        speedKmh: null,
        previousSpeedKmh: null,
        batteryLevel: 0.04, // 4%
        isMockGps: false,
        isOutsideSafeZone: false,
        timestamp: dayTime,
      );
      expect(criticalBattery.level, equals(ThreatLevel.elevated));
      expect(criticalBattery.score, equals(0.35));
      expect(criticalBattery.contributingFactors.first, contains('cạn kiệt'));

      // Pin 12% (dạng phần trăm 12.0): Phạt 0.30 -> Elevated
      final lowBattery = service.evaluate(
        speedKmh: null,
        previousSpeedKmh: null,
        batteryLevel: 12.0, // 12%
        isMockGps: false,
        isOutsideSafeZone: false,
        timestamp: dayTime,
      );
      expect(lowBattery.level, equals(ThreatLevel.elevated));
      expect(lowBattery.score, equals(0.30));
      expect(lowBattery.contributingFactors.first, contains('yếu'));

      // Pin 18%: Không bị phạt
      final normalBattery = service.evaluate(
        speedKmh: null,
        previousSpeedKmh: null,
        batteryLevel: 0.18,
        isMockGps: false,
        isOutsideSafeZone: false,
        timestamp: dayTime,
      );
      expect(normalBattery.score, equals(0.0));
    });

    test('2.3 (Anti-Spoofing): Phát hiện GPS giả lập kích hoạt cảnh báo Elevated', () {
      final mockGpsResult = service.evaluate(
        speedKmh: 15.0,
        previousSpeedKmh: 15.0,
        batteryLevel: 0.70,
        isMockGps: true,
        isOutsideSafeZone: false,
        timestamp: dayTime,
      );

      expect(mockGpsResult.level, equals(ThreatLevel.elevated));
      expect(mockGpsResult.score, equals(0.35));
      expect(mockGpsResult.contributingFactors.first, contains('Anti-Spoofing'));
      expect(mockGpsResult.recommendation, contains('giả mạo'));
    });

    test('2.4 (Vùng an toàn): Ngoài vùng ban đêm (High) vs Ngoài vùng ban ngày (Elevated)', () {
      // Ngoài vùng ban đêm (23:30): Trọng số 0.60 -> High
      final nightOutside = service.evaluate(
        speedKmh: null,
        previousSpeedKmh: null,
        batteryLevel: 0.80,
        isMockGps: false,
        isOutsideSafeZone: true,
        timestamp: nightTime,
      );
      expect(nightOutside.level, equals(ThreatLevel.high));
      expect(nightOutside.score, equals(0.60));
      expect(nightOutside.contributingFactors.first, contains('ban đêm'));
      expect(nightOutside.recommendation, contains('WebRTC'));

      // Ngoài vùng lúc 03:15 sáng: Vẫn là khung giờ đêm muộn
      final earlyMorningOutside = service.evaluate(
        speedKmh: null,
        previousSpeedKmh: null,
        batteryLevel: 0.80,
        isMockGps: false,
        isOutsideSafeZone: true,
        timestamp: DateTime(2026, 11, 20, 3, 15),
      );
      expect(earlyMorningOutside.level, equals(ThreatLevel.high));

      // Ngoài vùng ban ngày (14:00): Trọng số 0.30 -> Elevated
      final dayOutside = service.evaluate(
        speedKmh: null,
        previousSpeedKmh: null,
        batteryLevel: 0.80,
        isMockGps: false,
        isOutsideSafeZone: true,
        timestamp: dayTime,
      );
      expect(dayOutside.level, equals(ThreatLevel.elevated));
      expect(dayOutside.score, equals(0.30));
    });

    test('2.5 (Va chạm & Giảm tốc): Phân biệt tai nạn cao tốc, đột ngột và phanh gấp', () {
      // Giảm tốc thảm họa đường cao tốc: từ 60 km/h xuống 0 km/h -> Trọng số 0.85 -> Critical
      final highwayCrash = service.evaluate(
        speedKmh: 0.0,
        previousSpeedKmh: 60.0,
        batteryLevel: null,
        isMockGps: false,
        isOutsideSafeZone: false,
        timestamp: dayTime,
      );
      expect(highwayCrash.level, equals(ThreatLevel.critical));
      expect(highwayCrash.score, equals(0.85));
      expect(highwayCrash.contributingFactors.first, contains('va chạm xe'));
      expect(highwayCrash.recommendation, contains('115'));

      // Giảm tốc đột ngột: delta 45 km/h (từ 55 xuống 10 km/h) -> Trọng số 0.65 -> High
      final suddenDrop = service.evaluate(
        speedKmh: 10.0,
        previousSpeedKmh: 55.0,
        batteryLevel: null,
        isMockGps: false,
        isOutsideSafeZone: false,
        timestamp: dayTime,
      );
      expect(suddenDrop.level, equals(ThreatLevel.high));
      expect(suddenDrop.score, equals(0.65));
      expect(suddenDrop.contributingFactors.first, contains('giảm tốc đột ngột'));

      // Phanh gấp mạnh: delta 28 km/h từ 45 km/h -> Trọng số 0.35 -> Elevated
      final hardBrake = service.evaluate(
        speedKmh: 17.0,
        previousSpeedKmh: 45.0,
        batteryLevel: null,
        isMockGps: false,
        isOutsideSafeZone: false,
        timestamp: dayTime,
      );
      expect(hardBrake.level, equals(ThreatLevel.elevated));
      expect(hardBrake.score, equals(0.35));
      expect(hardBrake.contributingFactors.first, contains('phanh gấp'));

      // Giảm tốc thông thường: từ 40 xuống 25 km/h (delta 15 km/h) -> Không kích hoạt
      final normalBrake = service.evaluate(
        speedKmh: 25.0,
        previousSpeedKmh: 40.0,
        batteryLevel: null,
        isMockGps: false,
        isOutsideSafeZone: false,
        timestamp: dayTime,
      );
      expect(normalBrake.score, equals(0.0));
    });

    test('2.6 (Vietnamese Distress NLP): Nhận diện từ khóa có dấu và không dấu', () {
      // Có dấu: "Cứu tôi với, tôi bị theo dõi"
      final nlpAccented = service.evaluate(
        speedKmh: null,
        previousSpeedKmh: null,
        batteryLevel: null,
        isMockGps: false,
        isOutsideSafeZone: false,
        timestamp: dayTime,
        messageText: 'Cứu tôi với, tôi bị theo dõi!',
      );
      expect(nlpAccented.level, equals(ThreatLevel.high));
      expect(nlpAccented.score, equals(0.65));
      expect(nlpAccented.contributingFactors.first, contains('từ khóa khẩn cấp'));

      // Không dấu: "cuu em voi bi bat coc roi"
      final nlpUnaccented = service.evaluate(
        speedKmh: null,
        previousSpeedKmh: null,
        batteryLevel: null,
        isMockGps: false,
        isOutsideSafeZone: false,
        timestamp: dayTime,
        messageText: 'cuu em voi bi bat coc roi',
      );
      expect(nlpUnaccented.level, equals(ThreatLevel.high));
      expect(nlpUnaccented.score, equals(0.65));
      expect(nlpUnaccented.recommendation, contains('tin nhắn'));

      // Từ khóa cảnh báo: "Hình như em đang bị kẻ bám theo" (0.40 -> Elevated)
      final nlpWarning = service.evaluate(
        speedKmh: null,
        previousSpeedKmh: null,
        batteryLevel: null,
        isMockGps: false,
        isOutsideSafeZone: false,
        timestamp: dayTime,
        messageText: 'Hình như em đang bị kẻ bám theo',
      );
      expect(nlpWarning.level, equals(ThreatLevel.elevated));
      expect(nlpWarning.score, equals(0.40));
    });

    test('2.7 (Benign Exception Filter): Không kích hoạt báo động giả với từ ghép học thuật / công tác', () {
      final safe1 = service.evaluate(
        speedKmh: null,
        previousSpeedKmh: null,
        batteryLevel: null,
        isMockGps: false,
        isOutsideSafeZone: false,
        timestamp: dayTime,
        messageText: 'Tôi đang làm đề tài nghiên cứu khoa học tại thư viện',
      );
      expect(safe1.score, equals(0.0));
      expect(safe1.level, equals(ThreatLevel.low));

      final safe2 = service.evaluate(
        speedKmh: null,
        previousSpeedKmh: null,
        batteryLevel: null,
        isMockGps: false,
        isOutsideSafeZone: false,
        timestamp: dayTime,
        messageText: 'doan thanh nien to chuc cuu tro dong bao',
      );
      expect(safe2.score, equals(0.0));
      expect(safe2.level, equals(ThreatLevel.low));
    });

    test('2.8 (Đa yếu tố phối hợp): Cộng dồn nguy cấp theo chuẩn SCOPE.md', () {
      // Chuẩn SCOPE.md: Từ khóa cầu cứu (0.65) + Ngoài vùng an toàn (0.30) + Mock GPS (0.35) -> 1.30 -> Clamp 1.0 (Critical)
      final compounding = service.evaluate(
        speedKmh: null,
        previousSpeedKmh: null,
        batteryLevel: null,
        isMockGps: true,
        isOutsideSafeZone: true,
        timestamp: dayTime,
        messageText: 'Cứu tôi với xe bị hỏng',
      );
      expect(compounding.level, equals(ThreatLevel.critical));
      expect(compounding.score, equals(1.0));
      expect(compounding.contributingFactors.length, equals(3));
      expect(compounding.recommendation, contains('113/114'));

      // Ngoài vùng ban ngày (0.30) + Pin yếu (0.30) -> 0.60 -> High
      final twoMinorFactors = service.evaluate(
        speedKmh: null,
        previousSpeedKmh: null,
        batteryLevel: 0.10,
        isMockGps: false,
        isOutsideSafeZone: true,
        timestamp: dayTime,
      );
      expect(twoMinorFactors.level, equals(ThreatLevel.high));
      expect(twoMinorFactors.score, equals(0.60));
    });

    test('2.9 (Emoji & Unicode Typographic Punctuation): Nhận diện từ khóa khẩn cấp giáp emoji và dấu câu Unicode', () {
      final emojiInputs = [
        'CỨU🚨TÔI VỚI',
        'SOS🚨tai nan xe',
        'cứu…tôi…với',
        '“cứu tôi”',
        '‘cứu tôi’',
        'cứu—tôi',
        'cứu–tôi',
        '🚨SOS🚨',
        'cứu🚨',
        'bị cướp🔪',
        '🆘cuu voi',
        'cứu😭tôi',
      ];

      for (final text in emojiInputs) {
        final nlp = AiRiskAnalysisService.analyzeDistressKeywords(text);
        expect(nlp.hasMatches, isTrue, reason: 'Phải nhận diện từ khóa trong: "$text"');
        expect(nlp.isCritical, isTrue, reason: 'Từ khóa phải là critical trong: "$text"');

        // Khi kết hợp ngoài vùng an toàn hoặc trong tình huống khẩn cấp, kích hoạt ThreatLevel.critical (score >= 0.85)
        final assessment = service.evaluate(
          speedKmh: null,
          previousSpeedKmh: null,
          batteryLevel: null,
          isMockGps: false,
          isOutsideSafeZone: true,
          timestamp: dayTime,
          messageText: text,
        );
        expect(assessment.level, equals(ThreatLevel.critical), reason: 'Phải đạt critical khi có yếu tố phối hợp: "$text"');
        expect(assessment.score, greaterThanOrEqualTo(0.85));

        // Khi đứng một mình vẫn nhận diện chuẩn xác từ khóa khẩn cấp (score 0.65, High)
        final standalone = service.evaluate(
          speedKmh: null,
          previousSpeedKmh: null,
          batteryLevel: null,
          isMockGps: false,
          isOutsideSafeZone: false,
          timestamp: dayTime,
          messageText: text,
        );
        expect(standalone.level, equals(ThreatLevel.high));
        expect(standalone.score, equals(0.65));
        expect(standalone.contributingFactors.first, contains('khẩn cấp'));
      }
    });

    test('2.9b: Từ khóa "nguy hiểm tính mạng" kích hoạt Critical Distress NLP', () {
      final inputs = [
        'Đang bị tai nạn nguy hiểm tính mạng!',
        'nguy hiem tinh mang roi moi nguoi oi',
        '⚠️ NGUY HIỂM TÍNH MẠNG',
      ];

      for (final text in inputs) {
        final nlp = AiRiskAnalysisService.analyzeDistressKeywords(text);
        expect(nlp.hasMatches, isTrue, reason: 'Phải nhận diện từ khóa trong: "$text"');
        expect(nlp.isCritical, isTrue, reason: 'Phải phân loại là Critical Distress cho: "$text"');
        expect(nlp.matchedKeywords, contains('nguy hiểm tính mạng'));

        final assessment = service.evaluate(
          speedKmh: null,
          previousSpeedKmh: null,
          batteryLevel: null,
          isMockGps: false,
          isOutsideSafeZone: true,
          timestamp: dayTime,
          messageText: text,
        );
        expect(assessment.level, equals(ThreatLevel.critical));
        expect(assessment.score, greaterThanOrEqualTo(0.85));
      }
    });

    test('2.10 (Homophone Immunity): Miễn nhiễm báo động giả với các từ đồng âm có dấu (cựu, cừu, cửu, cưu)', () {
      final benignHomophoneTexts = [
        'Hôm nay cựu sinh viên về trường',
        'Trang trại có đàn cừu',
        'Đồng bằng sông Cửu Long',
        'cưu mang người khó khăn',
        'Gia đình cưu mang trẻ em nghèo',
        'Hội cựu chiến binh họp mặt',
        'Vĩnh cửu và bền vững',
        'Áo lông cừu mùa đông',
      ];

      for (final text in benignHomophoneTexts) {
        final nlp = AiRiskAnalysisService.analyzeDistressKeywords(text);
        expect(nlp.hasMatches, isFalse, reason: 'Không được nhận diện nhầm từ khóa trong: "$text"');

        final assessment = service.evaluate(
          speedKmh: 30.0,
          previousSpeedKmh: 30.0,
          batteryLevel: 0.80,
          isMockGps: false,
          isOutsideSafeZone: false,
          timestamp: dayTime,
          messageText: text,
        );
        expect(assessment.score, equals(0.0), reason: 'Score phải là 0.0 cho: "$text"');
        expect(assessment.level, equals(ThreatLevel.low), reason: 'Level phải là low cho: "$text"');
        expect(assessment.contributingFactors, isEmpty);
        expect(assessment.recommendation, contains('AN TOÀN'));
      }
    });
  });

  group('Nhóm 3: AiRiskBadge — Hiển thị Widget & Tương tác Giao diện', () {
    testWidgets('3.1: Render badge mức Low hiển thị "An toàn", icon khiên và màu ngọc lục bảo', (tester) async {
      final assessment = AiRiskAssessment.safe();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: AiRiskBadge(assessment: assessment),
            ),
          ),
        ),
      );

      expect(find.byKey(aiRiskBadgeKey), findsOneWidget);
      expect(find.text('An toàn'), findsOneWidget);
      expect(find.text('0%'), findsOneWidget);
      expect(find.byIcon(Icons.verified_user_rounded), findsOneWidget);
    });

    testWidgets('3.2: Render badge mức Elevated hiển thị "Cần lưu ý" và icon info', (tester) async {
      final assessment = AiRiskAssessment(
        level: ThreatLevel.elevated,
        score: 0.35,
        contributingFactors: const ['Phát hiện GPS giả mạo'],
        recommendation: 'Kiểm tra lại thiết bị.',
        evaluatedAt: DateTime.now(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: AiRiskBadge(assessment: assessment),
            ),
          ),
        ),
      );

      expect(find.text('Cần lưu ý'), findsOneWidget);
      expect(find.text('35%'), findsOneWidget);
      expect(find.byIcon(Icons.info_outline_rounded), findsOneWidget);
    });

    testWidgets('3.3: Render badge mức High hiển thị "Nguy cơ cao" và icon warning', (tester) async {
      final assessment = AiRiskAssessment(
        level: ThreatLevel.high,
        score: 0.65,
        contributingFactors: const ['Ngoài vùng bảo vệ ban đêm'],
        recommendation: 'Gọi WebRTC xác minh an toàn.',
        evaluatedAt: DateTime.now(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: AiRiskBadge(assessment: assessment),
            ),
          ),
        ),
      );

      expect(find.text('Nguy cơ cao'), findsOneWidget);
      expect(find.text('65%'), findsOneWidget);
      expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
    });

    testWidgets('3.4: Render badge mức Critical hiển thị "Khẩn cấp", màu đỏ và kích hoạt hiệu ứng pulse nhấp nháy', (tester) async {
      final assessment = AiRiskAssessment(
        level: ThreatLevel.critical,
        score: 0.90,
        contributingFactors: const ['Va chạm xe tốc độ cao'],
        recommendation: 'Gọi 115 ngay lập tức.',
        evaluatedAt: DateTime.now(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: AiRiskBadge(assessment: assessment),
            ),
          ),
        ),
      );

      expect(find.text('Khẩn cấp'), findsOneWidget);
      expect(find.text('90%'), findsOneWidget);
      expect(find.byIcon(Icons.crisis_alert_rounded), findsOneWidget);
      expect(find.byKey(aiRiskBadgePulseKey), findsOneWidget);

      // Cho animation chạy một bước thời gian ngắn
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(aiRiskBadgePulseKey), findsOneWidget);
    });

    testWidgets('3.5: Chạm vào AiRiskBadge mở thành công Modal Bottom Sheet chi tiết và đóng lại', (tester) async {
      final assessment = AiRiskAssessment(
        level: ThreatLevel.high,
        score: 0.70,
        contributingFactors: const [
          'Di chuyển ngoài vùng an toàn vào ban đêm',
          'Mức pin thiết bị yếu (12%)',
        ],
        recommendation: 'Thực hiện cuộc gọi thoại WebRTC để xác nhận an toàn.',
        evaluatedAt: DateTime(2026, 11, 20, 23, 15, 30),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: AiRiskBadge(assessment: assessment),
            ),
          ),
        ),
      );

      // Bấm vào badge
      await tester.tap(find.byKey(aiRiskBadgeKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Modal Bottom Sheet hiển thị
      expect(find.byKey(aiRiskDetailSheetKey), findsOneWidget);
      expect(find.text('Phân tích Nguy cơ Khẩn cấp (AI)'), findsOneWidget);
      expect(find.text('70% / 100%'), findsOneWidget);

      // Các yếu tố rủi ro và khuyến nghị hiển thị đầy đủ
      expect(find.byKey(aiRiskFactorKey(0)), findsOneWidget);
      expect(find.byKey(aiRiskFactorKey(1)), findsOneWidget);
      expect(find.byKey(aiRiskRecommendationKey), findsOneWidget);
      expect(find.textContaining('Thực hiện cuộc gọi thoại WebRTC'), findsOneWidget);

      // Bấm nút "Đã hiểu" để đóng sheet
      await tester.tap(find.text('Đã hiểu'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(aiRiskDetailSheetKey), findsNothing);
    });
  });

  group('Nhóm 4: AppState Integration — Đánh giá Nguy cơ & Nhật ký Kiểm toán', () {
    test('4.1: AppState khởi tạo ban đầu có currentAiRisk == null và currentThreatLevel == Low', () {
      final state = AppState();
      expect(state.currentAiRisk, isNull);
      expect(state.currentThreatLevel, equals(ThreatLevel.low));
    });

    test('4.2: updatePosition với GPS giả mạo kích hoạt đánh giá AI và ghi nhận nhật ký kiểm toán', () {
      final state = AppState();
      expect(state.currentThreatLevel, equals(ThreatLevel.low));

      // Cập nhật vị trí có cờ giả mạo (isMocked = true)
      state.updatePosition(createTestPosition(isMocked: true));

      expect(state.currentThreatLevel, equals(ThreatLevel.elevated));
      expect(state.currentAiRisk, isNotNull);
      expect(state.currentAiRisk!.scorePercentage, equals(35));

      // Kiểm tra mảng auditLogs tự động ghi nhận
      final hasAiLog = state.auditLogs.any(
        (log) => log.contains('[AI RISK]') && log.contains('ELEVATED'),
      );
      expect(hasAiLog, isTrue);
    });

    test('4.3: Deduplication — Cập nhật vị trí nhiều lần cùng cấp độ không làm tràn spam nhật ký', () {
      final state = AppState();

      // Cập nhật lần 1 chuyển sang Elevated
      state.updatePosition(createTestPosition(isMocked: true));
      final logsAfterFirst = state.auditLogs.where((l) => l.contains('[AI RISK]')).length;
      expect(logsAfterFirst, equals(1));

      // Cập nhật thêm 3 lần vẫn giữ nguyên trạng thái mock GPS (cùng cấp độ Elevated)
      state.updatePosition(createTestPosition(isMocked: true));
      state.updatePosition(createTestPosition(isMocked: true));
      state.updatePosition(createTestPosition(isMocked: true));

      final logsAfterSubsequent = state.auditLogs.where((l) => l.contains('[AI RISK]')).length;
      expect(logsAfterSubsequent, equals(1)); // Không bị spam duplicate logs!
    });

    test('4.4: Đánh giá tin nhắn khẩn cấp hoặc tai nạn nâng lên Critical và hạ về Low khi an toàn', () {
      final state = AppState();

      // Giả lập phát hiện tin nhắn cầu cứu khẩn cấp kết hợp phanh tai nạn
      state.evaluateRisk(
        speedKmh: 0.0,
        previousSpeedKmh: 65.0,
        messageText: 'Cứu tôi với, tôi bị tai nạn lật xe rồi',
      );

      expect(state.currentThreatLevel, equals(ThreatLevel.critical));
      expect(state.currentAiRisk!.score, greaterThanOrEqualTo(0.85));

      final hasCriticalLog = state.auditLogs.any(
        (log) => log.contains('[AI RISK]') && log.contains('CRITICAL'),
      );
      expect(hasCriticalLog, isTrue);

      // Sau khi xử lý an toàn, đánh giá lại trạng thái bình thường
      state.evaluateRisk(
        speedKmh: 20.0,
        previousSpeedKmh: 20.0,
        batteryLevel: 0.90,
        isMockGps: false,
        isOutsideSafeZone: false,
        messageText: '',
      );

      expect(state.currentThreatLevel, equals(ThreatLevel.low));
      final hasSafeLog = state.auditLogs.any(
        (log) => log.contains('[AI RISK] Mức độ rủi ro đã hạ về bình thường'),
      );
      expect(hasSafeLog, isTrue);
    });

    test('4.5: Đánh giá tin nhắn khẩn cấp có Emoji giáp từ khóa kích hoạt Critical trong AppState', () {
      final state = AppState();
      state.evaluateRisk(
        speedKmh: null,
        previousSpeedKmh: null,
        isOutsideSafeZone: true,
        messageText: 'CỨU🚨TÔI VỚI',
      );

      expect(state.currentThreatLevel, equals(ThreatLevel.critical));
      expect(state.currentAiRisk!.score, greaterThanOrEqualTo(0.85));
      expect(state.auditLogs.any((l) => l.contains('[AI RISK]') && l.contains('CRITICAL')), isTrue);
    });
  });
}
