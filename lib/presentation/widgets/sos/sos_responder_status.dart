import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/theme/app_theme.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_design_tokens.dart';

/// Khu vực phản hồi hỗ trợ:
/// - Chưa xác nhận: nút toàn chiều rộng "Tôi đang đến" (chống bấm liên tục, có loading).
/// - Đã xác nhận: xóa nút, thay bằng dòng trạng thái gọn "Bạn đang đến hỗ trợ"
///   hoặc "Bạn và N người khác đang đến hỗ trợ".
class SosResponderStatus extends StatelessWidget {
  const SosResponderStatus({
    super.key,
    required this.iAmResponding,
    required this.canAck,
    required this.isSubmitting,
    required this.otherRespondersCount,
    required this.onAck,
  });

  final bool iAmResponding;
  final bool canAck;
  final bool isSubmitting;
  final int otherRespondersCount;
  final VoidCallback? onAck;

  static const Key ackButtonKey = Key('sos_ack_button');
  static const Key respondingStatusKey = Key('sos_responding_status');
  static const Key otherRespondersStatusKey = Key('sos_other_responders_status');

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final duration = disableAnimations
        ? Duration.zero
        : SosEmergencyTokens.statusSwitchDuration;

    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      child: iAmResponding
          ? _buildConfirmedStatus()
          : _buildPendingSection(),
    );
  }

  Widget _buildConfirmedStatus() {
    final label = otherRespondersCount > 0
        ? 'Bạn và $otherRespondersCount người khác đang đến hỗ trợ'
        : 'Bạn đang đến hỗ trợ';

    return Container(
      key: respondingStatusKey,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.check_circle_rounded,
            size: 18,
            color: SosEmergencyTokens.textPrimary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamily: AppTheme.fontFamily,
                color: SosEmergencyTokens.textPrimary,
                fontSize: 14,
                fontWeight: FontWeight.w700,
                height: 1.25,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPendingSection() {
    if (!canAck && otherRespondersCount == 0) {
      return const SizedBox.shrink(key: ValueKey<String>('sos_no_ack'));
    }

    return Column(
      key: const ValueKey<String>('sos_pending_ack'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (canAck)
          OutlinedButton.icon(
            key: ackButtonKey,
            onPressed: isSubmitting ? null : onAck,
            icon: isSubmitting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                    ),
                  )
                : const Icon(Icons.directions_run_rounded, size: 20),
            label: Text(
              isSubmitting ? 'Đang xác nhận...' : 'Tôi đang đến',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamily: AppTheme.fontFamily,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            style: OutlinedButton.styleFrom(
              backgroundColor: Colors.white.withValues(alpha: 0.14),
              foregroundColor: SosEmergencyTokens.textPrimary,
              disabledForegroundColor: SosEmergencyTokens.textPrimary,
              side: BorderSide(
                color: Colors.white.withValues(alpha: 0.88),
                width: 1.25,
              ),
              minimumSize: const Size(double.infinity, 48),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(
                  SosEmergencyTokens.buttonRadius,
                ),
              ),
            ),
          ),
        if (otherRespondersCount > 0) ...[
          if (canAck) const SizedBox(height: 8),
          Row(
            key: otherRespondersStatusKey,
            children: [
              const Icon(
                Icons.groups_rounded,
                size: 16,
                color: SosEmergencyTokens.textSecondary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '$otherRespondersCount người đang đến hỗ trợ',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: AppTheme.fontFamily,
                    color: SosEmergencyTokens.textSecondary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
