import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/theme/app_theme.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_design_tokens.dart';

/// Hai hành động chính phía người nhận SOS:
/// - Nút A (60%): Chỉ đường (nền trắng, chữ đỏ đậm, chỉ hiện khi có tọa độ hợp lệ).
/// - Nút B (40%): Gọi (nền xanh lá đậm #087A55, chữ trắng, gọi theo UID đã xác thực).
class SosPrimaryActions extends StatelessWidget {
  const SosPrimaryActions({
    super.key,
    required this.hasValidLocation,
    required this.canCall,
    required this.isCalling,
    required this.onDirections,
    required this.onCall,
    this.callUnavailableReason,
  });

  final bool hasValidLocation;
  final bool canCall;
  final bool isCalling;
  final VoidCallback? onDirections;
  final VoidCallback? onCall;
  final String? callUnavailableReason;

  static const Key directionsButtonKey = Key('sos_primary_directions_button');
  static const Key callButtonKey = Key('sos_primary_call_button');

  @override
  Widget build(BuildContext context) {
    final callButton = FilledButton.icon(
      key: callButtonKey,
      onPressed: isCalling ? null : onCall,
      icon: isCalling
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
              ),
            )
          : const Icon(Icons.call_rounded, size: 20),
      label: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          isCalling ? 'Đang gọi...' : 'Gọi',
          maxLines: 1,
          style: const TextStyle(
            fontFamily: AppTheme.fontFamily,
            fontSize: 15.5,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
      style: FilledButton.styleFrom(
        backgroundColor: canCall
            ? SosEmergencyTokens.callGreen
            : Colors.white.withValues(alpha: 0.22),
        foregroundColor: SosEmergencyTokens.textPrimary,
        disabledBackgroundColor: SosEmergencyTokens.callGreen.withValues(
          alpha: 0.72,
        ),
        disabledForegroundColor: SosEmergencyTokens.textPrimary,
        minimumSize: const Size(0, 52),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SosEmergencyTokens.buttonRadius),
          side: canCall
              ? BorderSide.none
              : BorderSide(
                  color: Colors.white.withValues(alpha: 0.45),
                  width: 1.0,
                ),
        ),
        elevation: 0,
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasValidLocation)
          Row(
            children: [
              Expanded(
                flex: 6,
                child: FilledButton.icon(
                  key: directionsButtonKey,
                  onPressed: onDirections,
                  icon: const Icon(Icons.navigation_rounded, size: 20),
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'Chỉ đường',
                      maxLines: 1,
                      style: TextStyle(
                        fontFamily: AppTheme.fontFamily,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: SosEmergencyTokens.directionsBg,
                    foregroundColor: SosEmergencyTokens.directionsText,
                    minimumSize: const Size(0, 52),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(
                        SosEmergencyTokens.buttonRadius,
                      ),
                    ),
                    elevation: 0,
                  ),
                ),
              ),
              const SizedBox(width: SosEmergencyTokens.buttonGap),
              Expanded(flex: 4, child: callButton),
            ],
          )
        else ...[
          callButton,
          const SizedBox(height: 6),
          const Row(
            children: [
              Icon(
                Icons.location_off_rounded,
                size: 14,
                color: SosEmergencyTokens.textSecondary,
              ),
              SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Chưa có tọa độ GPS từ thiết bị người gửi',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AppTheme.fontFamily,
                    color: SosEmergencyTokens.textSecondary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ],
        if (!canCall &&
            callUnavailableReason != null &&
            callUnavailableReason!.trim().isNotEmpty) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              const Icon(
                Icons.info_outline_rounded,
                size: 14,
                color: SosEmergencyTokens.textSecondary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  callUnavailableReason!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: AppTheme.fontFamily,
                    color: SosEmergencyTokens.textSecondary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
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
