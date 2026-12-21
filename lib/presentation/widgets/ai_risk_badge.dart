import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/data/models/ai_risk_assessment.dart';

const Key aiRiskBadgeKey = Key('ai_risk_badge');
const Key aiRiskBadgePulseKey = Key('ai_risk_badge_pulse');
const Key aiRiskDetailSheetKey = Key('ai_risk_detail_sheet');
const Key aiRiskRecommendationKey = Key('ai_risk_recommendation');
Key aiRiskFactorKey(int index) => Key('ai_risk_factor_$index');

/// Huy hiệu hiển thị mức độ rủi ro AI với 4 cấp độ phối màu trực quan,
/// hỗ trợ hiệu ứng phát sáng nhấp nhô (pulse glow) ở cấp độ Nguy cấp (Critical)
/// và mở Modal Bottom Sheet giải thích chi tiết.
class AiRiskBadge extends StatefulWidget {
  const AiRiskBadge({
    super.key,
    required this.assessment,
    this.onTap,
    this.compact = false,
    this.showPulse = true,
  });

  final AiRiskAssessment assessment;
  final VoidCallback? onTap;
  final bool compact;
  final bool showPulse;

  @override
  State<AiRiskBadge> createState() => _AiRiskBadgeState();
}

class _AiRiskBadgeState extends State<AiRiskBadge>
    with SingleTickerProviderStateMixin {
  AnimationController? _pulseController;
  Animation<double>? _glowAnimation;

  @override
  void initState() {
    super.initState();
    _setupAnimation();
  }

  @override
  void didUpdateWidget(covariant AiRiskBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.assessment.level != widget.assessment.level ||
        oldWidget.showPulse != widget.showPulse) {
      _setupAnimation();
    }
  }

  void _setupAnimation() {
    if (widget.assessment.level == ThreatLevel.critical && widget.showPulse) {
      _pulseController ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1200),
      );
      _glowAnimation = Tween<double>(begin: 0.3, end: 0.9).animate(
        CurvedAnimation(parent: _pulseController!, curve: Curves.easeInOut),
      );
      if (!_pulseController!.isAnimating) {
        _pulseController!.repeat(reverse: true);
      }
    } else {
      _pulseController?.stop();
      _pulseController?.dispose();
      _pulseController = null;
      _glowAnimation = null;
    }
  }

  @override
  void dispose() {
    _pulseController?.dispose();
    super.dispose();
  }

  Color get _primaryColor {
    switch (widget.assessment.level) {
      case ThreatLevel.low:
        return AppColors.emeraldGreen;
      case ThreatLevel.elevated:
        return const Color(0xFFF59E0B); // Amber 500
      case ThreatLevel.high:
        return const Color(0xFFEA580C); // Orange 600
      case ThreatLevel.critical:
        return const Color(0xFFB71C1C); // Crimson
    }
  }

  IconData get _icon {
    switch (widget.assessment.level) {
      case ThreatLevel.low:
        return Icons.verified_user_rounded;
      case ThreatLevel.elevated:
        return Icons.info_outline_rounded;
      case ThreatLevel.high:
        return Icons.warning_amber_rounded;
      case ThreatLevel.critical:
        return Icons.crisis_alert_rounded;
    }
  }

  String get _label {
    switch (widget.assessment.level) {
      case ThreatLevel.low:
        return 'An toàn';
      case ThreatLevel.elevated:
        return 'Cần lưu ý';
      case ThreatLevel.high:
        return 'Nguy cơ cao';
      case ThreatLevel.critical:
        return 'Khẩn cấp';
    }
  }

  void _handleTap(BuildContext context) {
    if (widget.onTap != null) {
      widget.onTap!();
    } else {
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (ctx) => _AiRiskDetailSheet(assessment: widget.assessment),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = _primaryColor;
    final scorePercent = (widget.assessment.score * 100).round();

    Widget badgeContent = Material(
      color: Colors.transparent,
      child: InkWell(
        key: aiRiskBadgeKey,
        onTap: () => _handleTap(context),
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: widget.compact
              ? const EdgeInsets.symmetric(horizontal: 7, vertical: 3.5)
              : const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: color.withValues(
              alpha: widget.assessment.level == ThreatLevel.critical ? 0.22 : 0.12,
            ),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: color.withValues(
                alpha: widget.assessment.level == ThreatLevel.critical ? 0.60 : 0.35,
              ),
              width: widget.assessment.level == ThreatLevel.critical ? 1.5 : 1.0,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(_icon, size: widget.compact ? 13 : 15, color: color),
              const SizedBox(width: 4),
              Text(
                _label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: widget.compact ? 10.5 : 11,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
              const SizedBox(width: 4),
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: widget.compact ? 5 : 6,
                  vertical: 1,
                ),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '$scorePercent%',
                  style: TextStyle(
                    fontSize: widget.compact ? 9.5 : 10.5,
                    fontWeight: FontWeight.w800,
                    color: color,
                  ),
                ),
              ),
              if (!widget.compact) ...[
                const SizedBox(width: 2),
                Icon(Icons.keyboard_arrow_down_rounded, size: 14, color: color),
              ],
            ],
          ),
        ),
      ),
    );

    if (_glowAnimation != null) {
      return AnimatedBuilder(
        key: aiRiskBadgePulseKey,
        animation: _glowAnimation!,
        builder: (context, child) {
          return Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: color.withValues(alpha: _glowAnimation!.value * 0.4),
                  blurRadius: 10,
                  spreadRadius: 1.5,
                ),
              ],
            ),
            child: child,
          );
        },
        child: badgeContent,
      );
    }

    return badgeContent;
  }
}

class _AiRiskDetailSheet extends StatelessWidget {
  const _AiRiskDetailSheet({required this.assessment});
  final AiRiskAssessment assessment;

  @override
  Widget build(BuildContext context) {
    final scorePercent = (assessment.score * 100).round();
    final timeStr =
        '${assessment.evaluatedAt.hour.toString().padLeft(2, '0')}:${assessment.evaluatedAt.minute.toString().padLeft(2, '0')}:${assessment.evaluatedAt.second.toString().padLeft(2, '0')}';

    return Container(
      key: aiRiskDetailSheetKey,
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey.shade300,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              const Icon(Icons.psychology_rounded, color: AppColors.accentBlue, size: 28),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Phân tích Nguy cơ Khẩn cấp (AI)',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.backgroundLight,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.borderLight),
                ),
                child: Text(
                  timeStr,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.backgroundLight,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.borderLight),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Điểm nguy cơ tổng hợp',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                    ),
                    Text(
                      '$scorePercent% / 100%',
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: assessment.score.clamp(0.0, 1.0),
                    backgroundColor: Colors.grey.shade200,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      assessment.level == ThreatLevel.critical
                          ? const Color(0xFFB71C1C)
                          : assessment.level == ThreatLevel.high
                              ? const Color(0xFFEA580C)
                              : assessment.level == ThreatLevel.elevated
                                  ? const Color(0xFFF59E0B)
                                  : AppColors.emeraldGreen,
                    ),
                    minHeight: 8,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Yếu tố rủi ro phát hiện:',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
          ),
          const SizedBox(height: 8),
          if (assessment.contributingFactors.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Icon(
                    Icons.check_circle_rounded,
                    size: 16,
                    color: AppColors.safeGreen,
                  ),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Không phát hiện yếu tố bất thường. Thông số an toàn.',
                      style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                    ),
                  ),
                ],
              ),
            )
          else
            ...assessment.contributingFactors.asMap().entries.map(
                  (entry) => Padding(
                    key: aiRiskFactorKey(entry.key),
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.circle, size: 8, color: Color(0xFFEA580C)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            entry.value,
                            style: const TextStyle(
                              fontSize: 13,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
          const SizedBox(height: 16),
          const Text(
            'Khuyến nghị xử lý thông minh:',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
          ),
          const SizedBox(height: 8),
          Container(
            key: aiRiskRecommendationKey,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFBFDBFE)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.tips_and_updates_rounded,
                  color: AppColors.accentBlue,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    assessment.recommendation,
                    style: const TextStyle(
                      fontSize: 13,
                      color: Color(0xFF1E3A8A),
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.textPrimary,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text('Đã hiểu', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ),
        ],
      ),
    );
  }
}
