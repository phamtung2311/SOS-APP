import 'package:flutter/foundation.dart';

/// Các cấp độ đe dọa / nguy cơ được AI phân tích từ đa yếu tố ngữ cảnh.
enum ThreatLevel {
  /// Nguy cơ thấp (< 0.30): Các chỉ số an toàn, di chuyển bình thường.
  low,

  /// Cần chú ý / Cần lưu ý (0.30 <= score < 0.60): Xuất hiện yếu tố rủi ro đơn lẻ.
  elevated,

  /// Nguy cơ cao (0.60 <= score < 0.85): Đa yếu tố kết hợp hoặc yếu tố rủi ro cao.
  high,

  /// Nguy cấp / Khẩn cấp (>= 0.85): Dấu hiệu khẩn cấp nghiêm trọng, đe dọa an toàn tính mạng.
  critical;

  /// Chuỗi hiển thị tiếng Việt trên giao diện người dùng.
  String get label => switch (this) {
        ThreatLevel.low => 'An toàn',
        ThreatLevel.elevated => 'Cần lưu ý',
        ThreatLevel.high => 'Nguy cơ cao',
        ThreatLevel.critical => 'Khẩn cấp',
      };

  bool get isElevatedOrAbove => this != ThreatLevel.low;
  bool get isHighOrAbove => this == ThreatLevel.high || this == ThreatLevel.critical;
  bool get isCritical => this == ThreatLevel.critical;

  /// Tên định dạng chuẩn hóa dùng cho lưu trữ và truyền tải mạng.
  String get wireName => name.toUpperCase();

  /// Chuyển đổi an toàn từ chuỗi (không phân biệt hoa thường).
  static ThreatLevel fromWireName(String? value) {
    if (value == null) return ThreatLevel.low;
    return switch (value.trim().toUpperCase()) {
      'CRITICAL' => ThreatLevel.critical,
      'HIGH' => ThreatLevel.high,
      'ELEVATED' => ThreatLevel.elevated,
      'LOW' => ThreatLevel.low,
      _ => ThreatLevel.low,
    };
  }
}

/// Kết quả đánh giá mức độ nguy hiểm ngữ cảnh của người dùng/thành viên.
@immutable
class AiRiskAssessment {
  const AiRiskAssessment({
    required this.level,
    required this.score,
    required this.contributingFactors,
    required this.recommendation,
    required this.evaluatedAt,
  });

  /// Cấp độ nguy cơ.
  final ThreatLevel level;

  /// Điểm số nguy hiểm chuẩn hóa từ 0.0 (an toàn tuyệt đối) đến 1.0 (cực kỳ nguy cấp).
  final double score;

  /// Danh sách các yếu tố ngữ cảnh cấu thành điểm số nguy hiểm.
  final List<String> contributingFactors;

  /// Khuyến nghị hành động rõ ràng bằng tiếng Việt cho người dùng và người thân.
  final String recommendation;

  /// Thời điểm thực hiện đánh giá.
  final DateTime evaluatedAt;

  /// Điểm số quy đổi dạng phần trăm (0 - 100) phục vụ hiển thị UI.
  int get scorePercentage => (score * 100).round();

  /// Đóng gói đối tượng thành Map JSON.
  Map<String, dynamic> toJson() => {
        'level': level.name,
        'score': double.parse(score.toStringAsFixed(2)),
        'contributingFactors': List<String>.from(contributingFactors),
        'recommendation': recommendation,
        'evaluatedAt': evaluatedAt.millisecondsSinceEpoch,
      };

  /// Khôi phục đối tượng từ Map JSON.
  factory AiRiskAssessment.fromJson(Map<String, dynamic> json) {
    final rawLevel = json['level'] as String?;
    final level = ThreatLevel.values.firstWhere(
      (e) => e.name.toLowerCase() == (rawLevel ?? '').toLowerCase(),
      orElse: () => ThreatLevel.fromWireName(rawLevel),
    );

    final rawScore = (json['score'] as num?)?.toDouble() ?? 0.0;
    final score = rawScore.clamp(0.0, 1.0);

    final rawFactors = json['contributingFactors'];
    final List<String> factors = rawFactors is List
        ? rawFactors.map((e) => e.toString()).toList()
        : const <String>[];

    final recommendation = json['recommendation'] as String? ?? '';

    final dynamic rawEvaluated = json['evaluatedAt'];
    DateTime evaluatedAt;
    if (rawEvaluated is int) {
      evaluatedAt = DateTime.fromMillisecondsSinceEpoch(rawEvaluated);
    } else if (rawEvaluated is String) {
      evaluatedAt = DateTime.tryParse(rawEvaluated) ?? DateTime.now();
    } else {
      evaluatedAt = DateTime.now();
    }

    return AiRiskAssessment(
      level: level,
      score: score,
      contributingFactors: List.unmodifiable(factors),
      recommendation: recommendation,
      evaluatedAt: evaluatedAt,
    );
  }

  /// Khởi tạo trạng thái an toàn mặc định.
  factory AiRiskAssessment.safe() => AiRiskAssessment(
        level: ThreatLevel.low,
        score: 0.0,
        contributingFactors: const [],
        recommendation: 'AN TOÀN: Mọi chỉ số an toàn trong ngưỡng bình thường.',
        evaluatedAt: DateTime.now(),
      );

  AiRiskAssessment copyWith({
    ThreatLevel? level,
    double? score,
    List<String>? contributingFactors,
    String? recommendation,
    DateTime? evaluatedAt,
  }) {
    return AiRiskAssessment(
      level: level ?? this.level,
      score: score ?? this.score,
      contributingFactors: contributingFactors ?? this.contributingFactors,
      recommendation: recommendation ?? this.recommendation,
      evaluatedAt: evaluatedAt ?? this.evaluatedAt,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AiRiskAssessment &&
          runtimeType == other.runtimeType &&
          level == other.level &&
          (score - other.score).abs() < 0.001 &&
          listEquals(contributingFactors, other.contributingFactors) &&
          recommendation == other.recommendation &&
          evaluatedAt.millisecondsSinceEpoch == other.evaluatedAt.millisecondsSinceEpoch;

  @override
  int get hashCode => Object.hash(
        level,
        (score * 100).round(),
        Object.hashAll(contributingFactors),
        recommendation,
        evaluatedAt.millisecondsSinceEpoch,
      );

  @override
  String toString() =>
      'AiRiskAssessment(level: ${level.name}, score: ${score.toStringAsFixed(2)}, factors: ${contributingFactors.length}, recommendation: $recommendation)';
}
