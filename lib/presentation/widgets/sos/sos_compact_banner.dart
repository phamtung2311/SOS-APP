import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/theme/app_theme.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_design_tokens.dart';

/// Thanh cảnh báo SOS thu gọn (~60-68dp) hiển thị:
/// [Icon SOS] [Tên người gặp nạn] [Chỉ đường] [Gọi] [Mở rộng]
class SosCompactBanner extends StatelessWidget {
  const SosCompactBanner({
    super.key,
    required this.data,
    required this.isCalling,
    required this.onExpand,
    required this.onDirections,
    required this.onCall,
  });

  final SosReceiverViewData data;
  final bool isCalling;
  final VoidCallback onExpand;
  final VoidCallback? onDirections;
  final VoidCallback? onCall;

  static const Key compactBannerKey = Key('sos_compact_banner');
  static const Key compactDirectionsKey = Key('sos_compact_directions_button');
  static const Key compactCallKey = Key('sos_compact_call_button');
  static const Key expandButtonKey = Key('sos_expand_button');

  @override
  Widget build(BuildContext context) {
    return Container(
      key: compactBannerKey,
      constraints: const BoxConstraints(minHeight: 62),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: const BoxDecoration(
        gradient: SosEmergencyTokens.panelGradient,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const SosPulseIcon(size: 20, containerSize: 34),
          const SizedBox(width: 10),
          Expanded(
            child: InkWell(
              onTap: onExpand,
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      data.senderName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: AppTheme.fontFamily,
                        color: SosEmergencyTokens.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        height: 1.15,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      data.iAmResponding
                          ? 'Bạn đang đến hỗ trợ'
                          : data.heading,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: AppTheme.fontFamily,
                        color: SosEmergencyTokens.textSecondary,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          if (data.hasValidLocation) ...[
            _CompactActionButton(
              key: compactDirectionsKey,
              tooltip: 'Chỉ đường',
              backgroundColor: SosEmergencyTokens.directionsBg,
              foregroundColor: SosEmergencyTokens.directionsText,
              icon: Icons.navigation_rounded,
              onPressed: onDirections,
            ),
            const SizedBox(width: 8),
          ],
          _CompactActionButton(
            key: compactCallKey,
            tooltip: 'Gọi',
            backgroundColor: data.hasVerifiedCallerUid
                ? SosEmergencyTokens.callGreen
                : Colors.white.withValues(alpha: 0.22),
            foregroundColor: SosEmergencyTokens.textPrimary,
            icon: Icons.call_rounded,
            isLoading: isCalling,
            onPressed: isCalling ? null : onCall,
          ),
          const SizedBox(width: 4),
          Semantics(
            button: true,
            label: 'Mở rộng cảnh báo',
            child: IconButton(
              key: expandButtonKey,
              onPressed: onExpand,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
              icon: const Icon(
                Icons.expand_more_rounded,
                color: SosEmergencyTokens.textPrimary,
                size: 24,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CompactActionButton extends StatelessWidget {
  const _CompactActionButton({
    super.key,
    required this.tooltip,
    required this.backgroundColor,
    required this.foregroundColor,
    required this.icon,
    required this.onPressed,
    this.isLoading = false,
  });

  final String tooltip;
  final Color backgroundColor;
  final Color foregroundColor;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: tooltip,
      child: Material(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(
            width: 44,
            height: 44,
            child: Center(
              child: isLoading
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          foregroundColor,
                        ),
                      ),
                    )
                  : Icon(icon, color: foregroundColor, size: 20),
            ),
          ),
        ),
      ),
    );
  }
}
