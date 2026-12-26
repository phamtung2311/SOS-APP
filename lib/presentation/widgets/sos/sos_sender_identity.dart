import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/backend_config.dart';
import 'package:sos_safe_family/core/theme/app_theme.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_design_tokens.dart';

/// Khối định danh người gặp nạn (Avatar 48dp + Tên + Trạng thái + Thời gian & Pin).
///
/// - Không viết hoa toàn bộ tên, không ghép thêm "GỬI SOS".
/// - Không hiển thị tọa độ GPS dạng số trên giao diện chính.
/// - Không hiển thị thông tin pin khi không có dữ liệu.
class SosSenderIdentity extends StatelessWidget {
  const SosSenderIdentity({super.key, required this.data});

  final SosReceiverViewData data;

  IconData _batteryIconFor(int level) {
    if (level <= 15) return Icons.battery_alert_rounded;
    if (level <= 30) return Icons.battery_2_bar_rounded;
    if (level <= 60) return Icons.battery_4_bar_rounded;
    if (level <= 85) return Icons.battery_5_bar_rounded;
    return Icons.battery_full_rounded;
  }

  String _initialFor(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return '?';
    return trimmed.characters.first.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final timeStr = SosEmergencyTokens.formatTimeHHmm(data.timestamp);
    final hasBattery =
        data.batteryLevel != null &&
        data.batteryLevel! >= 0 &&
        data.batteryLevel! <= 100;
    final hasMeta = timeStr.isNotEmpty || hasBattery;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        _SenderAvatar(
          photoUrl: data.senderPhotoUrl,
          initial: _initialFor(data.senderName),
          isIdentityResolved: data.isSenderIdentityResolved,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                data.senderName,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: AppTheme.fontFamily,
                  color: SosEmergencyTokens.textPrimary,
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  height: 1.2,
                  letterSpacing: -0.2,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                data.statusSubtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: AppTheme.fontFamily,
                  color: SosEmergencyTokens.textSecondary,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                ),
              ),
              if (hasMeta) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (timeStr.isNotEmpty)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.schedule_rounded,
                            size: 14,
                            color: SosEmergencyTokens.textSecondary,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            timeStr,
                            style: const TextStyle(
                              fontFamily: AppTheme.fontFamily,
                              color: SosEmergencyTokens.textSecondary,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              height: 1.2,
                            ),
                          ),
                        ],
                      ),
                    if (timeStr.isNotEmpty && hasBattery)
                      Text(
                        '|',
                        style: TextStyle(
                          fontFamily: AppTheme.fontFamily,
                          color: SosEmergencyTokens.textSecondary.withValues(
                            alpha: 0.65,
                          ),
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    if (hasBattery)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _batteryIconFor(data.batteryLevel!),
                            size: 15,
                            color: SosEmergencyTokens.textSecondary,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            '${data.batteryLevel}%',
                            style: const TextStyle(
                              fontFamily: AppTheme.fontFamily,
                              color: SosEmergencyTokens.textSecondary,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              height: 1.2,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _SenderAvatar extends StatelessWidget {
  const _SenderAvatar({
    required this.photoUrl,
    required this.initial,
    required this.isIdentityResolved,
  });

  final String? photoUrl;
  final String initial;
  final bool isIdentityResolved;

  Widget _buildFallback() {
    return Container(
      color: Colors.white.withValues(alpha: 0.18),
      alignment: Alignment.center,
      child: isIdentityResolved
          ? Text(
              initial,
              style: const TextStyle(
                fontFamily: AppTheme.fontFamily,
                color: SosEmergencyTokens.textPrimary,
                fontSize: 20,
                fontWeight: FontWeight.w800,
              ),
            )
          : const Icon(
              Icons.person_rounded,
              color: SosEmergencyTokens.textPrimary,
              size: 24,
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cleanUrl = (photoUrl ?? '').trim();
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.92),
          width: 1.8,
        ),
      ),
      child: ClipOval(
        child: cleanUrl.isNotEmpty
            ? Image.network(
                BackendConfig.resolvePhotoUrl(cleanUrl),
                width: 48,
                height: 48,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => _buildFallback(),
              )
            : _buildFallback(),
      ),
    );
  }
}
