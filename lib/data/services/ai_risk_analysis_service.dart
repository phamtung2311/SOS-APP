import 'dart:math' as math;
import 'package:sos_safe_family/data/models/ai_risk_assessment.dart';

/// Hợp đồng giao diện cho Dịch vụ Phân tích Rủi ro AI.
abstract class IAiRiskAnalysisService {
  AiRiskAssessment evaluate({
    required double? speedKmh,
    required double? previousSpeedKmh,
    required double? batteryLevel,
    required bool isMockGps,
    required bool isOutsideSafeZone,
    required DateTime timestamp,
    String? messageText,
  });
}

/// Kết quả phân tích NLP từ khóa nguy hiểm.
class NlpDistressResult {
  const NlpDistressResult({
    required this.matchedKeywords,
    required this.isCritical,
  });

  final List<String> matchedKeywords;
  final bool isCritical;

  bool get hasMatches => matchedKeywords.isNotEmpty;
}

/// Dịch vụ phân tích rủi ro khẩn cấp thông minh dựa trên mô hình Heuristic đa yếu tố
/// kết hợp xử lý ngôn ngữ tự nhiên (NLP) tiếng Việt.
class AiRiskAnalysisService implements IAiRiskAnalysisService {
  const AiRiskAnalysisService();

  // ---- Trọng số rủi ro chuẩn hóa ----
  static const double weightCrashHighway = 0.85; // Giảm tốc thảm họa từ >= 50 km/h xuống <= 5 km/h
  static const double weightCrashSuddenDrop = 0.65; // Giảm tốc đột ngột delta >= 40 km/h hoặc >= 40 xuống <= 5 km/h
  static const double weightCrashHardBrake = 0.35; // Phanh gấp delta >= 25 km/h khi v_prev >= 40 km/h

  static const double weightLateNightOutside = 0.60; // Ngoài vùng an toàn đêm khuya (22:00 - 05:00)
  static const double weightDaylightOutside = 0.30; // Ngoài vùng an toàn ban ngày (05:00 - 22:00)

  static const double weightDistressCritical = 0.65; // Từ khóa cầu cứu khẩn cấp ("cứu", "bắt cóc", "tai nạn"...)
  static const double weightDistressWarning = 0.40; // Từ khóa cảnh báo ("theo dõi", "nguy hiểm", "giúp với"...)

  static const double weightMockGps = 0.35; // Phát hiện định vị giả lập (Anti-Spoofing)

  static const double weightBatteryCritical = 0.35; // Pin cạn kiệt <= 5%
  static const double weightBatteryLow = 0.30; // Pin yếu < 15%

  // ---- Danh mục Từ khóa Khẩn cấp Cấp 1 (Critical) ----
  static const List<String> _criticalKeywords = [
    'cứu tôi',
    'cứu với',
    'cứu em',
    'cứu con',
    'cứu anh',
    'cứu bạn',
    'cứu mẹ',
    'cứu bố',
    'cứu',
    'bắt cóc',
    'bị bắt cóc',
    'bị cướp',
    'cướp xe',
    'cướp giật',
    'cướp',
    'tai nạn',
    'đâm xe',
    'bị đâm',
    'lật xe',
    'chảy máu',
    'bị thương nặng',
    'gãy chân',
    'gãy tay',
    'sos',
    'help me',
    'help',
    'emergency',
    'nguy hiểm tính mạng',
  ];

  // ---- Danh mục Từ khóa Cảnh báo Cấp 2 (Warning / Elevated) ----
  static const List<String> _warningKeywords = [
    'bị theo dõi',
    'theo dõi',
    'bám đuôi',
    'bị bám đuôi',
    'kẻ bám theo',
    'nguy hiểm',
    'khẩn cấp',
    'giúp với',
    'giúp tôi',
    'giúp em',
    'chết mất',
    'sợ quá',
    'hoảng loạn',
    'bị đánh',
    'bị giam',
    'gặp nạn',
    'đe dọa',
    'bị đe dọa',
  ];

  /// Danh sách ngoại lệ không kích hoạt báo động (tránh dương tính giả).
  static const List<String> _benignExceptions = [
    'nghiên cứu',
    'nghien cuu',
    'cứu trợ',
    'cuu tro',
    'cứu vãn',
    'cuu van',
    'đàn cừu',
    'dan cuu',
    'con cừu',
    'con cuu',
    'lông cừu',
    'long cuu',
    'thịt cừu',
    'thit cuu',
    'cựu sinh viên',
    'cuu sinh vien',
    'cựu chiến binh',
    'cuu chien binh',
    'cựu học sinh',
    'cuu hoc sinh',
    'cựu cán bộ',
    'cuu can bo',
    'cửu long',
    'cuu long',
    'vĩnh cửu',
    'vinh cuu',
    'cưu mang',
    'cuu mang',
  ];

  /// Chuyển đổi chuỗi tiếng Việt có dấu thành không dấu (chuẩn hóa O(N)).
  static String removeDiacritics(String str) {
    const withDiacritics =
        'àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ'
        'ÀÁẠẢÃÂẦẤẬẨẪĂẰẮẶẲẴÈÉẸẺẼÊỀẾỆỂỄÌÍỊỈĨÒÓỌỎÕÔỒỐỘỔỖƠỜỚỢỞỠÙÚỤỦŨƯỪỨỰỬỮỲÝỴỶỸĐ';
    const withoutDiacritics =
        'aaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyyd'
        'aaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyyd';

    final buffer = StringBuffer();
    for (int i = 0; i < str.length; i++) {
      final char = str[i];
      final index = withDiacritics.indexOf(char);
      if (index >= 0) {
        buffer.write(withoutDiacritics[index]);
      } else {
        buffer.write(char);
      }
    }
    return buffer.toString().replaceAll(RegExp(r'\p{M}+', unicode: true), '');
  }

  /// Chuẩn hóa văn bản: loại bỏ dấu câu, emoji, ký tự đặc biệt Unicode, chuyển chữ thường và tách từ sạch sẽ.
  static String _cleanText(String text) {
    // Giữ nguyên ký tự chữ cái, số và dấu kết hợp Unicode (\p{M}) để bảo toàn NFD decomposed text
    final cleaned = text.replaceAll(RegExp(r'[^\p{L}\p{N}\p{M}]+', unicode: true), ' ');
    // Gộp khoảng trắng liên tiếp
    return cleaned.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();
  }

  /// Phân tích nội dung tin nhắn và tìm kiếm từ khóa nguy hiểm / cầu cứu.
  static NlpDistressResult analyzeDistressKeywords(String text) {
    if (text.trim().isEmpty) {
      return const NlpDistressResult(matchedKeywords: [], isCritical: false);
    }

    String cleanedAccented = _cleanText(text);

    // Xử lý loại trừ các từ ghép vô hại để tránh dương tính giả
    for (final exception in _benignExceptions) {
      cleanedAccented = cleanedAccented.replaceAll(exception, ' ');
    }

    // Xử lý chống dương tính giả do từ đồng âm khi gõ có dấu khác nghĩa
    String textForUnaccentedCheck = cleanedAccented;
    const homophonesOfCuu = ['cựu', 'cừu', 'cửu', 'cưu'];
    for (final word in homophonesOfCuu) {
      textForUnaccentedCheck = textForUnaccentedCheck.replaceAll(RegExp('\\b$word\\b'), ' ');
    }

    // Đệm khoảng trắng 2 đầu để ranh giới từ `' ' + keyword + ' '` chính xác tuyệt đối
    final paddedAccented = ' $cleanedAccented ';
    final paddedUnaccented = ' ${removeDiacritics(textForUnaccentedCheck)} ';

    final matchedCritical = <String>{};
    for (final kw in _criticalKeywords) {
      final kwClean = _cleanText(kw);
      final kwUnaccented = removeDiacritics(kwClean);
      if (paddedAccented.contains(' $kwClean ') || paddedUnaccented.contains(' $kwUnaccented ')) {
        matchedCritical.add(kw);
      }
    }

    if (matchedCritical.isNotEmpty) {
      return NlpDistressResult(
        matchedKeywords: matchedCritical.toList(),
        isCritical: true,
      );
    }

    final matchedWarning = <String>{};
    for (final kw in _warningKeywords) {
      final kwClean = _cleanText(kw);
      final kwUnaccented = removeDiacritics(kwClean);
      if (paddedAccented.contains(' $kwClean ') || paddedUnaccented.contains(' $kwUnaccented ')) {
        matchedWarning.add(kw);
      }
    }

    return NlpDistressResult(
      matchedKeywords: matchedWarning.toList(),
      isCritical: false,
    );
  }

  @override
  AiRiskAssessment evaluate({
    required double? speedKmh,
    required double? previousSpeedKmh,
    required double? batteryLevel,
    required bool isMockGps,
    required bool isOutsideSafeZone,
    required DateTime timestamp,
    String? messageText,
  }) {
    double rawScore = 0.0;
    final factors = <String>[];

    bool hasCrash = false;
    bool hasDistressKeyword = false;
    bool hasLateNightOutside = false;
    bool hasLowBattery = false;

    // 1. Heuristic va chạm / giảm tốc đột ngột
    if (previousSpeedKmh != null && speedKmh != null && previousSpeedKmh > 0) {
      final speedDelta = previousSpeedKmh - speedKmh;

      if (previousSpeedKmh >= 50.0 && speedKmh <= 5.0) {
        rawScore += weightCrashHighway;
        hasCrash = true;
        factors.add(
          'Phát hiện giảm tốc nguy cấp: Từ ${previousSpeedKmh.toStringAsFixed(1)} km/h xuống ${speedKmh.toStringAsFixed(1)} km/h (Nghi vấn va chạm xe tốc độ cao)',
        );
      } else if (speedDelta >= 40.0 || (previousSpeedKmh >= 40.0 && speedKmh <= 5.0)) {
        rawScore += weightCrashSuddenDrop;
        hasCrash = true;
        factors.add(
          'Phát hiện giảm tốc đột ngột: Giảm ${speedDelta.toStringAsFixed(1)} km/h (từ ${previousSpeedKmh.toStringAsFixed(1)} xuống ${speedKmh.toStringAsFixed(1)} km/h, nghi vấn tai nạn)',
        );
      } else if (speedDelta >= 25.0 && previousSpeedKmh >= 30.0 && speedKmh <= 5.0) {
        rawScore += weightCrashSuddenDrop;
        hasCrash = true;
        factors.add(
          'Phát hiện giảm tốc đột ngột trong đô thị: Giảm ${speedDelta.toStringAsFixed(1)} km/h (từ ${previousSpeedKmh.toStringAsFixed(1)} xuống ${speedKmh.toStringAsFixed(1)} km/h, nghi vấn va chạm giao thông)',
        );
      } else if (speedDelta >= 25.0 && previousSpeedKmh >= 40.0) {
        rawScore += weightCrashHardBrake;
        factors.add(
          'Phát hiện phanh gấp: Giảm tốc ${speedDelta.toStringAsFixed(1)} km/h trong hành trình',
        );
      }
    }

    // 2. Heuristic vùng an toàn & đêm muộn
    if (isOutsideSafeZone) {
      final hour = timestamp.hour;
      final isLateNight = hour >= 22 || hour < 5;
      if (isLateNight) {
        rawScore += weightLateNightOutside;
        hasLateNightOutside = true;
        final timeStr =
            '${hour.toString().padLeft(2, '0')}:${timestamp.minute.toString().padLeft(2, '0')}';
        factors.add('Di chuyển ngoài vùng an toàn vào ban đêm ($timeStr)');
      } else {
        rawScore += weightDaylightOutside;
        factors.add('Đang di chuyển bên ngoài vùng an toàn đã thiết lập');
      }
    }

    // 3. Heuristic pin yếu / cạn kiệt
    if (batteryLevel != null) {
      final normBattery = batteryLevel > 1.0 ? batteryLevel / 100.0 : batteryLevel;
      if (normBattery <= 0.05) {
        rawScore += weightBatteryCritical;
        hasLowBattery = true;
        factors.add(
          'Mức pin thiết bị ở mức cạn kiệt (${(normBattery * 100).round()}%), nguy cơ mất liên lạc khẩn cấp',
        );
      } else if (normBattery < 0.15) {
        rawScore += weightBatteryLow;
        hasLowBattery = true;
        factors.add(
          'Mức pin thiết bị yếu (${(normBattery * 100).round()}%), cần bổ sung nguồn điện',
        );
      }
    }

    // 4. Heuristic GPS giả mạo (Anti-Spoofing)
    if (isMockGps) {
      rawScore += weightMockGps;
      factors.add(
        'Phát hiện tọa độ GPS giả lập (Anti-Spoofing: Tọa độ thiết bị bị can thiệp)',
      );
    }

    // 5. Heuristic NLP từ khóa khẩn cấp tiếng Việt
    if (messageText != null && messageText.trim().isNotEmpty) {
      final nlpResult = analyzeDistressKeywords(messageText);
      if (nlpResult.hasMatches) {
        hasDistressKeyword = true;
        if (nlpResult.isCritical) {
          rawScore += weightDistressCritical;
          factors.add(
            'Phát hiện từ khóa khẩn cấp trong tin nhắn: "${nlpResult.matchedKeywords.join(', ')}"',
          );
        } else {
          rawScore += weightDistressWarning;
          factors.add(
            'Phát hiện từ khóa nghi vấn nguy hiểm trong tin nhắn: "${nlpResult.matchedKeywords.join(', ')}"',
          );
        }
      }
    }

    // Điểm số chuẩn hóa clamp [0.0, 1.0]
    final double finalScore = math.min(1.0, math.max(0.0, rawScore));

    // Ánh xạ phân cấp ThreatLevel chuẩn SCOPE.md
    final ThreatLevel level;
    if (finalScore >= 0.85) {
      level = ThreatLevel.critical;
    } else if (finalScore >= 0.60) {
      level = ThreatLevel.high;
    } else if (finalScore >= 0.30) {
      level = ThreatLevel.elevated;
    } else {
      level = ThreatLevel.low;
    }

    final recommendation = _generateRecommendation(
      level: level,
      factors: factors,
      hasCrash: hasCrash,
      hasDistressKeyword: hasDistressKeyword,
      hasLateNightOutside: hasLateNightOutside,
      hasLowBattery: hasLowBattery,
      hasMockGps: isMockGps,
    );

    return AiRiskAssessment(
      level: level,
      score: double.parse(finalScore.toStringAsFixed(2)),
      contributingFactors: List.unmodifiable(factors),
      recommendation: recommendation,
      evaluatedAt: timestamp,
    );
  }

  /// Sinh chuỗi khuyến nghị bối cảnh hóa dựa trên cấp độ và yếu tố kích hoạt.
  String _generateRecommendation({
    required ThreatLevel level,
    required List<String> factors,
    required bool hasCrash,
    required bool hasDistressKeyword,
    required bool hasLateNightOutside,
    required bool hasLowBattery,
    required bool hasMockGps,
  }) {
    switch (level) {
      case ThreatLevel.critical:
        if (hasCrash) {
          return 'NGUY CẤP: Nghi vấn va chạm xe tốc độ cao! Hãy gọi ngay cấp cứu 115 và liên hệ khẩn cấp với thành viên.';
        } else if (hasDistressKeyword) {
          return 'NGUY CẤP: Phát hiện tin nhắn cầu cứu khẩn cấp! Hãy gọi ngay cho thành viên hoặc báo lực lượng chức năng 113/114.';
        } else if (hasLateNightOutside && hasMockGps) {
          return 'NGUY CẤP: Bất thường nghiêm trọng về định vị đêm muộn! Kích hoạt cuộc gọi khẩn cấp xác minh an toàn ngay.';
        } else {
          return 'NGUY CẤP: Đa yếu tố nguy cơ vượt ngưỡng an toàn! Hãy kiểm tra và can thiệp hỗ trợ thành viên ngay lập tức.';
        }

      case ThreatLevel.high:
        if (hasLateNightOutside) {
          return 'CẢNH BÁO CAO: Thành viên đang ở ngoài vùng an toàn vào đêm muộn. Thực hiện cuộc gọi thoại WebRTC để xác nhận an toàn.';
        } else if (hasDistressKeyword) {
          return 'CẢNH BÁO CAO: Nội dung tin nhắn có dấu hiệu bất thường. Hãy liên hệ với thành viên để kiểm tra tình hình.';
        } else if (hasCrash) {
          return 'CẢNH BÁO CAO: Phát hiện phương tiện giảm tốc đột ngột. Kiểm tra tình trạng di chuyển của thành viên.';
        } else {
          return 'CẢNH BÁO CAO: Kết hợp nhiều yếu tố rủi ro. Khuyến nghị liên hệ và theo dõi lộ trình liên tục.';
        }

      case ThreatLevel.elevated:
        if (hasMockGps) {
          return 'CHÚ Ý: Phát hiện tín hiệu định vị giả mạo. Tọa độ thực tế của thành viên có thể đã bị làm sai lệch.';
        } else if (hasLowBattery) {
          return 'CHÚ Ý: Thiết bị sắp cạn pin. Nhắc thành viên sạc pin hoặc chuẩn bị phương tiện liên lạc dự phòng.';
        } else if (hasLateNightOutside || factors.any((f) => f.contains('vùng an toàn'))) {
          return 'CHÚ Ý: Thành viên đang di chuyển bên ngoài vùng an toàn đã định trước.';
        } else {
          return 'CHÚ Ý: Xuất hiện yếu tố cảnh báo nhẹ. Cần duy trì theo dõi trên bản đồ.';
        }

      case ThreatLevel.low:
        return 'AN TOÀN: Mọi chỉ số an toàn trong ngưỡng bình thường.';
    }
  }
}
