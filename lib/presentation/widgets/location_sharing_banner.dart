import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/core/theme/app_ui_kit.dart';

/// Thanh trạng thái "Phát vị trí bảo mật" siêu gọn (36dp) — Minimalist Safety
/// Guard. Chấm trạng thái + nhãn + switch thống nhất, nền sạch bo góc 12dp.
class SlimLocationStatusBar extends StatelessWidget {
  const SlimLocationStatusBar({
    super.key,
    required this.enabled,
    required this.onChanged,
  });

  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 54),
      decoration: BoxDecoration(
        gradient: enabled ? AppColors.heroGradient : null,
        color: enabled ? null : AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: enabled
            ? const [
                BoxShadow(
                  color: Color(0x220B132B),
                  blurRadius: 18,
                  offset: Offset(0, 8),
                ),
              ]
            : AppColors.ambientShadow,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: enabled
                  ? AppColors.safeGreen.withValues(alpha: 0.22)
                  : AppColors.surfaceSubtle,
            ),
            alignment: Alignment.center,
            child: Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: enabled ? AppColors.safeGreen : AppColors.iconInactive,
                shape: BoxShape.circle,
                boxShadow: enabled
                    ? const [
                        BoxShadow(
                          color: Color(0x8810B981),
                          blurRadius: 8,
                          spreadRadius: 1,
                        ),
                      ]
                    : null,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  enabled
                      ? 'Đang bảo vệ & chia sẻ vị trí'
                      : 'Đã tạm dừng chia sẻ vị trí',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: enabled ? Colors.white : AppColors.textPrimary,
                  ),
                ),
                Text(
                  enabled
                      ? 'Mã hóa đầu cuối trực tuyến'
                      : 'Bật để người thân thấy vị trí của bạn',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: enabled
                        ? Colors.white.withValues(alpha: 0.72)
                        : AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          AppUiKit.adaptiveSwitch(
            value: enabled,
            onChanged: onChanged,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ],
      ),
    );
  }
}

/// Banner "Chia sẻ vị trí của tôi" — card gradient ngọc lục bảo.
///
/// Khi đang phát: nền gradient `#059669 → #10B981`, chữ trắng, icon radar
/// phát sóng trực tiếp (vòng lan tỏa) và switch thống nhất.
/// Khi tạm dừng: nền trắng sạch, chữ xám — vẫn giữ bố cục để không nhảy layout.
class LocationSharingBanner extends StatefulWidget {
  const LocationSharingBanner({
    super.key,
    required this.enabled,
    required this.onChanged,
  });

  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  State<LocationSharingBanner> createState() => _LocationSharingBannerState();
}

class _LocationSharingBannerState extends State<LocationSharingBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    )..repeat();
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.enabled;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOut,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        gradient: on
            ? const LinearGradient(
                colors: [AppColors.safeGreen, Color(0xFF10B981)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              )
            : null,
        color: on ? null : AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: on ? Colors.transparent : AppColors.borderLight,
          width: 1.2,
        ),
        boxShadow: on
            ? const [
                BoxShadow(
                  color: Color(0x3310B981),
                  blurRadius: 18,
                  offset: Offset(0, 8),
                ),
              ]
            : AppColors.softShadow,
      ),
      child: Row(
        children: [
          // ---------- ICON RADAR PHÁT SÓNG ----------
          _RadarPulseIcon(
            enabled: on,
            controller: _pulseController,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        'Chia sẻ vị trí của tôi',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14.5,
                          color: on ? Colors.white : AppColors.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: on
                            ? Colors.white.withValues(alpha: 0.22)
                            : AppColors.borderLight,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        on ? 'Đang phát' : 'Đã tạm dừng',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: on ? Colors.white : AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  on
                      ? 'Ủy quyền 2 chiều & Mã hóa E2EE X25519'
                      : 'Tạm dừng chia sẻ tọa độ tới người thân',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: on
                        ? Colors.white.withValues(alpha: 0.92)
                        : AppColors.textSecondary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          // ---------- SWITCH THỐNG NHẤT ----------
          AppUiKit.adaptiveSwitch(
            value: on,
            onChanged: widget.onChanged,
          ),
        ],
      ),
    );
  }
}

/// Icon radar có vòng sóng lan tỏa khi đang phát.
class _RadarPulseIcon extends StatelessWidget {
  const _RadarPulseIcon({required this.enabled, required this.controller});

  final bool enabled;
  final AnimationController controller;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 44,
      height: 44,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          if (enabled)
            AnimatedBuilder(
              animation: controller,
              builder: (context, _) {
                final t = controller.value;
                final scale = 0.6 + 0.9 * t;
                final opacity = (1.0 - t) * 0.5;
                // `Transform.scale` không tham gia vào layout nên vòng sóng
                // lan tỏa được ra ngoài khung 44dp mà không gây lỗi
                // overflow constraint (khác với `OverflowBox`).
                return Positioned.fill(
                  child: Transform.scale(
                    scale: scale,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: opacity),
                          width: 2,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: enabled
                  ? Colors.white.withValues(alpha: 0.22)
                  : const Color(0xFFE2E8F0),
              shape: BoxShape.circle,
            ),
            child: Icon(
              enabled ? Icons.sensors_rounded : Icons.sensors_off_rounded,
              color: enabled ? Colors.white : const Color(0xFF64748B),
              size: 22,
            ),
          ),
        ],
      ),
    );
  }
}

/// Cặp nút "Gửi lời mời" & "Mã mời" — bo góc 18dp phong cách iOS.
class InviteButtonPair extends StatelessWidget {
  const InviteButtonPair({
    super.key,
    required this.onSendInvite,
    required this.onShowCode,
  });

  final VoidCallback onSendInvite;
  final VoidCallback onShowCode;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: 52,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF3B82F6), AppColors.accentBlue],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(18),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x332563EB),
                    blurRadius: 14,
                    offset: Offset(0, 6),
                  ),
                ],
              ),
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: onSendInvite,
                  borderRadius: BorderRadius.circular(18),
                  child: const Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.person_add_alt_1_rounded,
                          color: Colors.white,
                          size: 20,
                        ),
                        SizedBox(width: 8),
                        Text(
                          'Gửi lời mời',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 14.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: SizedBox(
            height: 52,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: AppColors.borderLight, width: 1.2),
                boxShadow: AppColors.softShadow,
              ),
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: onShowCode,
                  borderRadius: BorderRadius.circular(18),
                  child: const Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.vpn_key_rounded,
                          color: AppColors.accentBlue,
                          size: 19,
                        ),
                        SizedBox(width: 8),
                        Text(
                          'Mã mời',
                          style: TextStyle(
                            color: AppColors.accentBlue,
                            fontWeight: FontWeight.w700,
                            fontSize: 14.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
