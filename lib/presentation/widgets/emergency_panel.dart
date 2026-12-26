import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_theme.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/presentation/screens/call_screen.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_design_tokens.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_receiver_panel.dart';

/// Khung cảnh báo khẩn cấp dùng chung (hiện dùng cho phía người gửi SOS).
class EmergencyPanel extends StatefulWidget {
  const EmergencyPanel({super.key, required this.heading, required this.child});
  final String heading;
  final Widget child;

  @override
  State<EmergencyPanel> createState() => _EmergencyPanelState();
}

class _EmergencyPanelState extends State<EmergencyPanel> {
  bool expanded = true;

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          SosEmergencyTokens.outerPadding,
          8,
          SosEmergencyTokens.outerPadding,
          0,
        ),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(SosEmergencyTokens.panelRadius),
            boxShadow: SosEmergencyTokens.panelShadow,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(SosEmergencyTokens.panelRadius),
            child: Material(
              color: Colors.transparent,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * 0.58,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Material(
                        color: SosEmergencyTokens.headerRed,
                        child: InkWell(
                          onTap: () => setState(() => expanded = !expanded),
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 50),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            child: Row(
                              children: [
                                const SosPulseIcon(size: 22, containerSize: 34),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Semantics(
                                    liveRegion: true,
                                    header: true,
                                    child: Text(
                                      widget.heading,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontFamily: AppTheme.fontFamily,
                                        color: SosEmergencyTokens.textPrimary,
                                        fontWeight: FontWeight.w800,
                                        fontSize: 17,
                                      ),
                                    ),
                                  ),
                                ),
                                Icon(
                                  expanded
                                      ? Icons.expand_less_rounded
                                      : Icons.expand_more_rounded,
                                  semanticLabel: expanded
                                      ? 'Thu gọn cảnh báo'
                                      : 'Mở cảnh báo',
                                  color: SosEmergencyTokens.textPrimary,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      AnimatedSize(
                        duration: disableAnimations
                            ? Duration.zero
                            : SosEmergencyTokens.expandDuration,
                        curve: Curves.easeOutCubic,
                        alignment: Alignment.topCenter,
                        child: expanded
                            ? Container(
                                width: double.infinity,
                                decoration: const BoxDecoration(
                                  gradient: SosEmergencyTokens.panelGradient,
                                ),
                                child: widget.child,
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Khung cảnh báo khi mới chỉ nhận được thông báo SOS gia đình (`FamilyAlert`),
/// chưa nhận được gói sự kiện SOS chi tiết (Trạng thái A).
///
/// Dùng chung cấu trúc Family Pulse V3 (`SosReceiverPanel`) để trải nghiệm nhất quán.
class FamilyEmergencyPanel extends StatelessWidget {
  const FamilyEmergencyPanel({
    super.key,
    required this.alert,
    required this.onDetails,
    this.appState,
    this.navigatorKey,
    this.onCall,
    this.onDismiss,
  });

  final FamilyAlert alert;
  final VoidCallback onDetails;
  final AppState? appState;
  final GlobalKey<NavigatorState>? navigatorKey;
  final Future<void> Function()? onCall;
  final VoidCallback? onDismiss;

  String _extractSenderName() {
    final cleanUid = alert.childUid.trim();
    if (cleanUid.isNotEmpty && appState != null) {
      final verified = appState!.findVerifiedMemberByUid(cleanUid);
      if (verified != null && verified.displayName.trim().isNotEmpty) {
        return verified.displayName.trim();
      }
    }
    final metaName = (alert.metadata['senderName']?.toString() ?? '').trim();
    if (metaName.isNotEmpty) return metaName;

    final body = alert.body.trim();
    if (body.isNotEmpty) {
      final markers = <String>[
        ' vừa phát SOS',
        ' đã phát SOS',
        ' cần trợ giúp',
        ' không phản hồi',
      ];
      for (final marker in markers) {
        final idx = body.indexOf(marker);
        if (idx > 0) {
          final candidate = body.substring(0, idx).trim();
          if (candidate.isNotEmpty) return candidate;
        }
      }
      return body;
    }
    return alert.title.trim().isNotEmpty ? alert.title.trim() : 'Thành viên gia đình';
  }

  @override
  Widget build(BuildContext context) {
    final cleanUid = alert.childUid.trim();
    final verifiedUid = cleanUid.isNotEmpty ? cleanUid : null;
    final senderName = _extractSenderName();
    final photoUrl = appState?.findVerifiedPhotoUrlByUid(verifiedUid);

    final rawLat = (alert.metadata['lat'] as num?)?.toDouble();
    final rawLng = (alert.metadata['lng'] as num?)?.toDouble();
    final hasValidLocation = rawLat != null &&
        rawLng != null &&
        rawLat.isFinite &&
        rawLng.isFinite &&
        (rawLat != 0 || rawLng != 0) &&
        rawLat.abs() <= 90 &&
        rawLng.abs() <= 180;

    final sosId = (alert.metadata['sosId']?.toString() ?? '').trim();
    final effectiveId = sosId.isNotEmpty ? sosId : alert.id;
    final isDeadMan = alert.type == 'dead_man_triggered';

    final viewData = SosReceiverViewData(
      sosId: effectiveId,
      heading: isDeadMan ? 'KHÔNG PHẢN HỒI' : 'SOS KHẨN CẤP',
      senderName: senderName,
      senderUid: verifiedUid,
      senderPhotoUrl: photoUrl,
      statusSubtitle: isDeadMan
          ? 'Không phản hồi kiểm tra an toàn'
          : 'Đang cần trợ giúp',
      timestamp: alert.createdAt,
      batteryLevel: (alert.metadata['batteryLevel'] as num?)?.toInt(),
      lat: hasValidLocation ? rawLat : null,
      lng: hasValidLocation ? rawLng : null,
      hasValidLocation: hasValidLocation,
      hasAudio: false,
      responders: const [],
      currentUserUid: appState?.currentUserUid,
      iAmResponding: false,
      canAck: false,
      isOnMapScreen: false,
      isDetailedSos: false,
    );

    return SosReceiverPanel(
      data: viewData,
      navigatorKey: navigatorKey,
      onCall: onCall ??
          (appState != null && verifiedUid != null
              ? () => _startCall(
                    context,
                    appState: appState!,
                    uid: verifiedUid,
                    senderName: senderName,
                    photoUrl: photoUrl,
                  )
              : null),
      onOpenFamilyAlerts: onDetails,
      onDismiss: onDismiss ??
          (appState != null
              ? () => appState!.hideEmergencyNotice(alert.id)
              : null),
    );
  }

  Future<void> _startCall(
    BuildContext context, {
    required AppState appState,
    required String uid,
    required String senderName,
    required String? photoUrl,
  }) async {
    final modalContext = navigatorKey?.currentContext ?? context;
    final messenger = ScaffoldMessenger.maybeOf(modalContext);
    final nav = navigatorKey?.currentState ?? Navigator.maybeOf(modalContext);
    try {
      final session = await appState.startVoiceCall(
        receiverUid: uid,
        receiverName: senderName,
        receiverPhotoUrl: photoUrl,
      );
      if (session == null) {
        messenger?.showSnackBar(
          const SnackBar(
            content: Text('Không thể khởi tạo cuộc gọi tới người gửi SOS lúc này'),
          ),
        );
        return;
      }
      if (nav == null || !nav.mounted) return;
      await nav.push(
        MaterialPageRoute<void>(
          builder: (_) => CallScreen(session: session, isIncoming: false),
        ),
      );
    } catch (e) {
      messenger?.showSnackBar(
        SnackBar(
          content: Text('Không thể thực hiện cuộc gọi: $e'),
          backgroundColor: const Color(0xFFDC2626),
        ),
      );
    }
  }
}
