import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/sos_event.dart';
import 'package:sos_safe_family/data/services/biometric_service.dart';
import 'package:sos_safe_family/data/services/directions_service.dart';
import 'package:sos_safe_family/presentation/screens/call_screen.dart';
import 'package:sos_safe_family/presentation/widgets/direction_choice_modal.dart';
import 'package:sos_safe_family/presentation/widgets/duress_pin_dialog.dart';
import 'package:sos_safe_family/presentation/widgets/emergency_panel.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_design_tokens.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_receiver_panel.dart';
import 'package:sos_safe_family/presentation/widgets/sos_coordinate_share_sheet.dart';

/// Khung cảnh báo SOS toàn cục cho cả hai phía:
/// - Phía người gửi: giữ nguyên luồng xác nhận an toàn / Duress PIN / ghi âm.
/// - Phía người nhận: dùng giao diện Family Pulse V3 (`SosReceiverPanel`).
class SosEmergencyBanner extends StatelessWidget {
  const SosEmergencyBanner({
    super.key,
    required this.appState,
    this.onOpenMap,
    this.navigatorKey,
    this.isOnMapScreen,
    this.onStartVoiceCall,
  });

  final AppState appState;
  final VoidCallback? onOpenMap;
  final GlobalKey<NavigatorState>? navigatorKey;
  final bool? isOnMapScreen;
  final Future<void> Function(
    String receiverUid,
    String receiverName,
    String? receiverPhotoUrl,
  )? onStartVoiceCall;

  String _formatTime(DateTime t) => SosEmergencyTokens.formatTimeHHmm(t);

  bool _resolveIsOnMapScreen() {
    if (isOnMapScreen != null) return isOnMapScreen!;
    final hasNestedRoute = navigatorKey?.currentState?.canPop() ?? false;
    return appState.selectedNavIndex == 2 && !hasNestedRoute;
  }

  @override
  Widget build(BuildContext context) {
    final SosEvent? active = appState.activeSos;
    if (active == null || active.isResolved || !appState.isSosActive) {
      return const SizedBox.shrink();
    }

    if (appState.isMySos) {
      return EmergencyPanel(
        key: ValueKey('sender_${active.sosId}'),
        heading: 'TRẠNG THÁI KHẨN CẤP ĐANG BẬT',
        child: _buildSenderBody(context, active),
      );
    }

    final verifiedUid = appState.activeSosSenderUid;
    final verifiedPhoto = appState.findVerifiedPhotoUrlByUid(verifiedUid);
    final responders = appState.sosResponders
        .map(SosResponderInfo.fromMap)
        .toList(growable: false);
    final activeIncoming = appState.activeIncomingSosEvents;
    final activeCount = activeIncoming.isEmpty ? 1 : activeIncoming.length;

    final viewData = SosReceiverViewData(
      sosId: active.sosId,
      heading: 'SOS KHẨN CẤP',
      senderName: active.senderName.trim().isEmpty
          ? 'Thành viên gia đình'
          : active.senderName.trim(),
      senderUid: verifiedUid,
      senderPhotoUrl: verifiedPhoto,
      statusSubtitle: 'Đang cần trợ giúp',
      timestamp: active.timestamp,
      batteryLevel: active.batteryLevel,
      lat: active.hasValidLocation ? active.lat : null,
      lng: active.hasValidLocation ? active.lng : null,
      hasValidLocation: active.hasValidLocation,
      hasAudio: appState.hasIncomingSosAudio || active.hasAudio,
      audioDurationSec:
          appState.incomingSosAudioDurationSec ?? active.audioDurationSec,
      isPlayingAudio: appState.isPlayingSosAudio,
      responders: responders,
      currentUserUid: appState.currentUserUid,
      iAmResponding: appState.iAmRespondingToSos,
      canAck: true,
      isOnMapScreen: _resolveIsOnMapScreen(),
      isDetailedSos: true,
      activeAlertsCount: activeCount,
      activeAlertIndex: appState.activeIncomingSosIndex,
    );

    return SosReceiverPanel(
      data: viewData,
      navigatorKey: navigatorKey,
      onDirections: active.hasValidLocation
          ? () => _openSosDirections(context, active, verifiedUid)
          : null,
      onCall: () => _handleStartCall(
        context,
        verifiedUid: verifiedUid,
        senderName: viewData.senderName,
        senderPhotoUrl: verifiedPhoto,
      ),
      onAck: () => appState.ackActiveSos(),
      onViewOnMap: active.hasValidLocation ? onOpenMap : null,
      onShareCoordinates: active.hasValidLocation
          ? () => _openShareCoordinates(context, active)
          : null,
      onToggleAudio: (appState.hasIncomingSosAudio || active.hasAudio)
          ? () {
              if (appState.isPlayingSosAudio) {
                appState.stopIncomingSosAudio();
              } else {
                appState.playIncomingSosAudio();
              }
            }
          : null,
      onDismiss: () => appState.dismissIncomingSos(sosId: active.sosId),
      onCycleActiveSos: activeCount > 1
          ? () => appState.cycleActiveIncomingSos()
          : null,
    );
  }

  Future<void> _handleStartCall(
    BuildContext context, {
    required String? verifiedUid,
    required String senderName,
    required String? senderPhotoUrl,
  }) async {
    final modalContext = navigatorKey?.currentContext ?? context;
    final messenger = ScaffoldMessenger.maybeOf(modalContext);
    final nav = navigatorKey?.currentState ?? Navigator.maybeOf(modalContext);
    final cleanUid = (verifiedUid ?? '').trim();
    final myUid = (appState.currentUserUid ?? '').trim();
    if (cleanUid.isEmpty || (myUid.isNotEmpty && cleanUid == myUid)) {
      messenger?.showSnackBar(
        const SnackBar(
          content: Text(
            'Chưa xác định được tài khoản (UID) người gửi để thực hiện cuộc gọi',
          ),
        ),
      );
      return;
    }

    if (onStartVoiceCall != null) {
      await onStartVoiceCall!(cleanUid, senderName, senderPhotoUrl);
      return;
    }

    try {
      final session = await appState.startVoiceCall(
        receiverUid: cleanUid,
        receiverName: senderName,
        receiverPhotoUrl: senderPhotoUrl,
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

  Future<void> _openSosDirections(
    BuildContext context,
    SosEvent active,
    String? verifiedUid,
  ) async {
    final modalContext = navigatorKey?.currentContext ?? context;
    if (!active.hasValidLocation) {
      if (modalContext.mounted) {
        ScaffoldMessenger.maybeOf(modalContext)?.showSnackBar(
          const SnackBar(
            content: Text('Chưa có tọa độ hợp lệ từ tín hiệu SOS để chỉ đường'),
          ),
        );
      }
      return;
    }

    final sosLocation = LatLng(active.lat, active.lng);
    final verifiedMember = appState.findVerifiedMemberByUid(verifiedUid);
    final targetMember = verifiedMember != null
        ? verifiedMember.copyWith(location: sosLocation, isSharing: true)
        : FamilyMemberItem(
            id: verifiedUid ?? active.sosId,
            name: active.senderName,
            relation: 'SOS khẩn cấp',
            avatarColor: const Color(0xFFC62828),
            location: sosLocation,
            isSharing: true,
          );

    await showDirectionChoiceModal(
      context: modalContext,
      member: targetMember,
      myLocation: appState.currentLocation,
      onInAppDirections: () async {
        navigatorKey?.currentState?.popUntil((route) => route.isFirst);
        appState.setSelectedNavIndex(2);

        LatLng? myLoc = appState.currentLocation;
        if (myLoc == null) {
          try {
            final last = await Geolocator.getLastKnownPosition();
            if (last != null) {
              myLoc = LatLng(last.latitude, last.longitude);
            }
          } catch (_) {}
        }

        if (myLoc == null) {
          appState.focusLocation(sosLocation, memberId: targetMember.id);
          final snackCtx = navigatorKey?.currentContext;
          if (snackCtx != null && snackCtx.mounted) {
            ScaffoldMessenger.maybeOf(snackCtx)?.showSnackBar(
              const SnackBar(
                content: Text(
                  'Chưa lấy được GPS của bạn để vẽ tuyến — hãy chọn Mở bằng Google Maps',
                ),
              ),
            );
          }
          return;
        }

        final route = await DirectionsService().getRoute(
          start: myLoc,
          destination: sosLocation,
          targetMemberId: targetMember.id,
          targetMemberName: active.senderName,
        );
        appState.setDirectionRoute(route);
      },
      onGoogleMapsDirections: () {
        DirectionsService().openGoogleMaps(
          destination: sosLocation,
          origin: appState.currentLocation,
          label: 'SOS: ${active.senderName}',
        );
      },
    );
  }

  Future<void> _openShareCoordinates(
    BuildContext context,
    SosEvent active,
  ) async {
    if (!active.hasValidLocation) return;
    final modalContext = navigatorKey?.currentContext ?? context;
    await showSosCoordinateShareSheet(
      context: modalContext,
      event: active,
      myLocation: appState.currentLocation,
    );
  }

  Widget _buildSenderBody(BuildContext context, SosEvent active) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: appState.isSosDelivered
                ? Text(
                    'Máy chủ đã nhận SOS • Phát lúc ${_formatTime(active.timestamp)}',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.9),
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  )
                : appState.sosError != null
                ? const Row(
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        color: Color(0xFFFFE4E8),
                        size: 16,
                      ),
                      SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Chưa gửi được tới máy chủ (Đang lưu cục bộ)',
                          style: TextStyle(
                            color: Color(0xFFFFE4E8),
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  )
                : Text(
                    'Đang gửi SOS tới máy chủ…',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.9),
                      fontSize: 14,
                    ),
                  ),
          ),
          if (appState.isRecordingSosAudio || active.hasAudio)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                children: [
                  Icon(
                    Icons.mic_rounded,
                    color: Colors.white.withValues(alpha: 0.92),
                    size: 15,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      appState.isRecordingSosAudio
                          ? 'Đang ghi âm khẩn cấp 15s (mã hóa E2EE)...'
                          : 'Đã đính kèm bản ghi âm ${active.audioDurationSec ?? 15}s (E2EE)',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.92),
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: () async {
              try {
                if (appState.biometricService.hasDuressPinSync) {
                  if (!context.mounted) return;
                  final pin = await showSixDigitPinDialog(
                    context,
                    title: 'Xác nhận tắt cảnh báo SOS',
                    subtitle: 'Nhập mã PIN 6 số để xác nhận bạn đã an toàn.',
                    confirmLabel: 'Xác nhận',
                  );
                  if (pin == null) return;
                  final outcome = await appState.resolveSosWithPin(pin);
                  if (outcome == PinVerificationOutcome.invalid &&
                      context.mounted) {
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Mã PIN không đúng. Cảnh báo SOS vẫn đang bật.',
                        ),
                        backgroundColor: Color(0xFFD32F2F),
                      ),
                    );
                  }
                  return;
                }
                await appState.resolveSos();
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    SnackBar(
                      content: Row(
                        children: [
                          const Icon(
                            Icons.error_outline_rounded,
                            color: Colors.white,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Lỗi cập nhật trạng thái an toàn: $e',
                            ),
                          ),
                        ],
                      ),
                      backgroundColor: const Color(0xFFD32F2F),
                    ),
                  );
                }
              }
            },
            icon: const Icon(Icons.check_rounded, size: 18),
            label: const Text(
              'TÔI ĐÃ AN TOÀN',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 14.5,
                letterSpacing: 0.4,
              ),
            ),
            style: FilledButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: SosEmergencyTokens.directionsText,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              minimumSize: const Size(double.infinity, 48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              elevation: 0,
            ),
          ),
        ],
      ),
    );
  }
}
