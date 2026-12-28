import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/backend_config.dart';
import 'package:sos_safe_family/data/models/call_session.dart';

/// Banner cuộc gọi đến nổi trên cùng màn hình.
///
/// Phẳng & tinh gọn (không shader, không blur) để tiết kiệm pin/RAM trên máy
/// Android yếu. Hai nút hành động rõ ràng: Nhận (xanh lá) & Từ chối (đỏ).
class IncomingCallBanner extends StatelessWidget {
  const IncomingCallBanner({
    super.key,
    required this.session,
    required this.onAccept,
    required this.onReject,
  });

  final CallSession session;
  final VoidCallback onAccept;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    final resolvedPhotoUrl = BackendConfig.resolvePhotoUrl(
      session.callerPhotoUrl,
    );
    final hasPhoto = resolvedPhotoUrl.isNotEmpty;

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF272745),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFF10B981), width: 1.4),
        boxShadow: const [
          BoxShadow(
            color: Color(0x40000000),
            blurRadius: 16,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: [
          // Avatar nhỏ.
          CircleAvatar(
            radius: 22,
            backgroundColor: const Color(0xFF393957),
            foregroundColor: Colors.white,
            backgroundImage: hasPhoto ? NetworkImage(resolvedPhotoUrl) : null,
            onBackgroundImageError: hasPhoto ? (e, s) {} : null,
            child: hasPhoto
                ? null
                : Text(
                    session.callerName.isNotEmpty
                        ? session.callerName.characters.first
                        : '?',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
          ),
          const SizedBox(width: 12),
          // Tên + nhãn.
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  session.callerName.isEmpty
                      ? 'Cuộc gọi đến'
                      : session.callerName,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 14.5,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                const Row(
                  children: [
                    Icon(
                      Icons.lock_rounded,
                      color: Color(0xFF34D399),
                      size: 12,
                    ),
                    SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        'Cuộc gọi thoại bảo mật E2EE',
                        style: TextStyle(color: Color(0xFF34D399), fontSize: 11),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          // Nút từ chối.
          _BannerButton(
            icon: Icons.call_end_rounded,
            color: const Color(0xFFE53935),
            tooltip: 'Từ chối',
            onTap: onReject,
          ),
          const SizedBox(width: 8),
          // Nút nhận.
          _BannerButton(
            icon: Icons.call_rounded,
            color: const Color(0xFF10B981),
            tooltip: 'Nhận cuộc gọi',
            onTap: onAccept,
          ),
        ],
      ),
    );
  }
}

/// Nút tròn nhỏ trong banner.
class _BannerButton extends StatelessWidget {
  const _BannerButton({
    required this.icon,
    required this.color,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: tooltip,
      child: Tooltip(
        message: tooltip,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Material(
            color: color,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: Icon(icon, color: Colors.white, size: 19),
            ),
          ),
        ),
      ),
    );
  }
}
