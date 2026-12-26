import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/core/theme/app_theme.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_design_tokens.dart';

const Key sosEmergencyMenuSheetKey = Key('sos_emergency_menu_sheet');
const Key sosMenuViewMapKey = Key('sos_menu_view_map');
const Key sosMenuShareCoordsKey = Key('sos_menu_share_coords');
const Key sosMenuCopyCoordsKey = Key('sos_menu_copy_coords');
const Key sosMenuAudioKey = Key('sos_menu_audio');
const Key sosMenuRespondersKey = Key('sos_menu_responders');
const Key sosMenuFamilyAlertsKey = Key('sos_menu_family_alerts');
const Key sosMenuDismissKey = Key('sos_menu_dismiss');
const Key sosDismissConfirmButtonKey = Key('sos_dismiss_confirm_button');

/// Mở menu hành động phụ của khung cảnh báo SOS bằng ModalBottomSheet.
Future<void> showSosEmergencyMenu({
  required BuildContext context,
  required SosReceiverViewData data,
  VoidCallback? onViewOnMap,
  VoidCallback? onShareCoordinates,
  VoidCallback? onToggleAudio,
  VoidCallback? onOpenFamilyAlerts,
  VoidCallback? onDismissConfirmed,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) {
      final palette = AppPalette.of(sheetContext);
      final showMapAction =
          !data.isOnMapScreen && data.hasValidLocation && onViewOnMap != null;
      final showLocationActions = data.hasValidLocation;
      final showAudioAction = data.hasAudio && onToggleAudio != null;

      return Material(
        key: sosEmergencyMenuSheetKey,
        color: palette.surface,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          side: BorderSide(color: palette.border, width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: palette.border,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Tùy chọn khẩn cấp',
                          style: TextStyle(
                            fontFamily: AppTheme.fontFamily,
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: palette.textPrimary,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(sheetContext).pop(),
                        icon: Icon(
                          Icons.close_rounded,
                          color: palette.textSecondary,
                        ),
                        tooltip: 'Đóng menu',
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                if (showMapAction)
                  _MenuActionTile(
                    key: sosMenuViewMapKey,
                    icon: Icons.map_rounded,
                    iconColor: palette.accent,
                    iconBg: palette.accentBg,
                    title: 'Xem vị trí trên bản đồ',
                    subtitle: 'Đưa bản đồ tới vị trí tín hiệu SOS',
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      onViewOnMap();
                    },
                  ),
                if (showLocationActions && onShareCoordinates != null)
                  _MenuActionTile(
                    key: sosMenuShareCoordsKey,
                    icon: Icons.share_location_rounded,
                    iconColor: SosEmergencyTokens.headerRed,
                    iconBg: palette.dangerBg,
                    title: 'Chia sẻ tọa độ',
                    subtitle: 'Gửi nhanh tọa độ cho người hỗ trợ hoặc 113',
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      onShareCoordinates();
                    },
                  ),
                if (showLocationActions && data.formattedCoordinates != null)
                  _MenuActionTile(
                    key: sosMenuCopyCoordsKey,
                    icon: Icons.content_copy_rounded,
                    iconColor: palette.textPrimary,
                    iconBg: palette.surfaceSubtle,
                    title: 'Sao chép tọa độ',
                    subtitle: 'Sao chép tọa độ GPS vào bộ nhớ tạm',
                    onTap: () async {
                      final coords = data.formattedCoordinates!;
                      await Clipboard.setData(ClipboardData(text: coords));
                      if (sheetContext.mounted) {
                        Navigator.of(sheetContext).pop();
                      }
                      messenger?.showSnackBar(
                        SnackBar(content: Text('Đã sao chép tọa độ: $coords')),
                      );
                    },
                  ),
                if (showAudioAction)
                  _MenuActionTile(
                    key: sosMenuAudioKey,
                    icon: data.isPlayingAudio
                        ? Icons.stop_circle_rounded
                        : Icons.graphic_eq_rounded,
                    iconColor: palette.accent,
                    iconBg: palette.accentBg,
                    title: data.isPlayingAudio
                        ? 'Dừng phát ghi âm SOS'
                        : 'Nghe ghi âm SOS',
                    subtitle: data.audioDurationSec != null
                        ? 'Bản ghi âm khẩn cấp ${data.audioDurationSec} giây (E2EE)'
                        : 'Phát bản ghi âm đính kèm từ thiết bị gửi',
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      onToggleAudio();
                    },
                  ),
                _MenuActionTile(
                  key: sosMenuRespondersKey,
                  icon: Icons.groups_rounded,
                  iconColor: palette.safe,
                  iconBg: palette.safeBg,
                  title: 'Xem danh sách người đang hỗ trợ',
                  subtitle: data.responders.isEmpty
                      ? 'Chưa có thành viên nào xác nhận'
                      : '${data.responders.length} thành viên đang đến hỗ trợ',
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    _showRespondersDialog(context, data);
                  },
                ),
                if (onOpenFamilyAlerts != null)
                  _MenuActionTile(
                    key: sosMenuFamilyAlertsKey,
                    icon: Icons.notifications_active_rounded,
                    iconColor: palette.goldText,
                    iconBg: palette.goldBg,
                    title: 'Xem cảnh báo gia đình',
                    subtitle: 'Mở danh sách cảnh báo của gia đình',
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      onOpenFamilyAlerts();
                    },
                  ),
                if (onDismissConfirmed != null) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Divider(color: palette.divider, height: 1),
                  ),
                  _MenuActionTile(
                    key: sosMenuDismissKey,
                    icon: Icons.check_circle_outline_rounded,
                    iconColor: palette.danger,
                    iconBg: palette.dangerBg,
                    title: 'Tôi đã hỗ trợ',
                    subtitle: 'Ẩn cảnh báo trên máy của bạn',
                    onTap: () async {
                      Navigator.of(sheetContext).pop();
                      final confirmed = await _confirmDismissSos(
                        context,
                        senderName: data.senderName,
                      );
                      if (confirmed == true) {
                        onDismissConfirmed();
                      }
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );
}

Future<bool?> _confirmDismissSos(
  BuildContext context, {
  required String senderName,
}) {
  final palette = AppPalette.of(context);
  return showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: palette.surface,
      title: Text(
        'Xác nhận đã hỗ trợ?',
        style: TextStyle(
          fontFamily: AppTheme.fontFamily,
          fontWeight: FontWeight.w800,
          color: palette.textPrimary,
        ),
      ),
      content: Text(
        'Thao tác này chỉ ẩn khung cảnh báo trên máy của bạn và không tự kết thúc trạng thái SOS của $senderName.',
        style: TextStyle(
          fontFamily: AppTheme.fontFamily,
          color: palette.textSecondary,
          height: 1.4,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Quay lại'),
        ),
        FilledButton(
          key: sosDismissConfirmButtonKey,
          style: FilledButton.styleFrom(
            backgroundColor: SosEmergencyTokens.headerRed,
            foregroundColor: Colors.white,
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          ),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Tôi đã hỗ trợ'),
        ),
      ],
    ),
  );
}

Future<void> _showRespondersDialog(
  BuildContext context,
  SosReceiverViewData data,
) {
  final palette = AppPalette.of(context);
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      backgroundColor: palette.surface,
      title: Text(
        'Người đang đến hỗ trợ',
        style: TextStyle(
          fontFamily: AppTheme.fontFamily,
          fontWeight: FontWeight.w800,
          color: palette.textPrimary,
        ),
      ),
      content: data.responders.isEmpty
          ? Text(
              'Chưa có thành viên nào xác nhận đang đến hỗ trợ.',
              style: TextStyle(
                fontFamily: AppTheme.fontFamily,
                color: palette.textSecondary,
              ),
            )
          : SizedBox(
              width: double.maxFinite,
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: data.responders.length,
                separatorBuilder: (_, _) =>
                    Divider(color: palette.divider, height: 1),
                itemBuilder: (_, index) {
                  final responder = data.responders[index];
                  final isMe =
                      data.currentUserUid != null &&
                      responder.uid.isNotEmpty &&
                      responder.uid == data.currentUserUid;
                  final timeStr = SosEmergencyTokens.formatTimeHHmm(
                    responder.ackedAt,
                  );
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      backgroundColor: palette.safeBg,
                      foregroundColor: palette.safe,
                      child: const Icon(Icons.directions_run_rounded, size: 18),
                    ),
                    title: Text(
                      isMe
                          ? 'Bạn (${responder.displayName})'
                          : responder.displayName,
                      style: TextStyle(
                        fontFamily: AppTheme.fontFamily,
                        fontWeight: FontWeight.w700,
                        color: palette.textPrimary,
                      ),
                    ),
                    subtitle: timeStr.isNotEmpty
                        ? Text(
                            'Xác nhận lúc $timeStr',
                            style: TextStyle(
                              fontFamily: AppTheme.fontFamily,
                              color: palette.textSecondary,
                              fontSize: 13,
                            ),
                          )
                        : null,
                  );
                },
              ),
            ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('Đóng'),
        ),
      ],
    ),
  );
}

class _MenuActionTile extends StatelessWidget {
  const _MenuActionTile({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.iconBg,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color iconColor;
  final Color iconBg;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return ListTile(
      onTap: onTap,
      dense: true,
      visualDensity: VisualDensity.compact,
      contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 0),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      leading: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: iconBg,
          borderRadius: BorderRadius.circular(11),
        ),
        alignment: Alignment.center,
        child: Icon(icon, color: iconColor, size: 20),
      ),
      title: Text(
        title,
        style: TextStyle(
          fontFamily: AppTheme.fontFamily,
          fontSize: 14.5,
          fontWeight: FontWeight.w700,
          color: palette.textPrimary,
        ),
      ),
      subtitle: Text(
        subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontFamily: AppTheme.fontFamily,
          fontSize: 12.5,
          color: palette.textSecondary,
        ),
      ),
    );
  }
}
