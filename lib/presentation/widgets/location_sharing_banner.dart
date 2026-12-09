import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';

/// Thanh trạng thái "Phát vị trí bảo mật" siêu mỏng (36dp) — Minimalist Safety
/// Guard. Thay thế banner gradient to đùng trong tab Danh bạ:
/// chấm trạng thái + nhãn + switch nhỏ gọn, nền trắng mờ, bo góc 12dp.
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
      height: 36,
      decoration: BoxDecoration(
        color: enabled
            ? const Color(0xFF10B981).withValues(alpha: 0.08)
            : AppColors.backgroundLight,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: enabled
              ? const Color(0xFF10B981).withValues(alpha: 0.25)
              : AppColors.borderLight,
          width: 1,
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: enabled ? const Color(0xFF10B981) : const Color(0xFF94A3B8),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              enabled ? 'Đang phát vị trí bảo mật' : 'Đã tạm dừng chia sẻ vị trí',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: enabled ? const Color(0xFF059669) : AppColors.textSecondary,
              ),
            ),
          ),
          Switch.adaptive(
            value: enabled,
            onChanged: onChanged,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            activeThumbColor: Colors.white,
            activeTrackColor: AppColors.emeraldGreen,
            inactiveThumbColor: Colors.white,
            inactiveTrackColor: const Color(0xFFCBD5E1),
          ),
        ],
      ),
    );
  }
}

/// Banner "Chia sẻ vị trí của tôi" — card gradient ngọc lục bảo.
///
/// Khi đang phát: nền gradient `#059669 → #10B981`, chữ trắng, icon radar
/// phát sóng trực tiếp (vòng lan tỏa) và switch cao cấp.
/// Khi tạm dừng: nền trắng mờ, chữ xám — vẫn giữ bố cục để không nhảy layout.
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
                colors: [Color(0xFF059669), Color(0xFF10B981)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              )
            : null,
        color: on ? null : AppColors.backgroundLight,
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
                            : const Color(0xFFE2E8F0),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        on ? 'Đang phát' : 'Đã tạm dừng',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: on ? Colors.white : const Color(0xFF64748B),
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
                    color: on ? Colors.white.withValues(alpha: 0.92) : const Color(0xFF64748B),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          // ---------- SWITCH CAO CẤP ----------
          Switch.adaptive(
            value: on,
            onChanged: widget.onChanged,
            activeThumbColor: Colors.white,
            activeTrackColor: const Color(0xFF047857),
            inactiveThumbColor: Colors.white,
            inactiveTrackColor: const Color(0xFFCBD5E1),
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
