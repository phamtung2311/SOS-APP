import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/theme/app_theme.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_compact_banner.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_design_tokens.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_emergency_menu.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_primary_actions.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_responder_status.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_sender_identity.dart';

/// Khung cảnh báo SOS phía người nhận (Family Pulse V3).
///
/// - Tự động mở rộng khi nhận `sosId` mới.
/// - Thu gọn mượt (AnimatedSize 250ms) thành thanh ngang 60-68dp.
/// - Không tự động đóng theo thời gian, thu gọn không xác nhận hay xóa SOS.
class SosReceiverPanel extends StatefulWidget {
  const SosReceiverPanel({
    super.key,
    required this.data,
    this.onDirections,
    this.onCall,
    this.onAck,
    this.onViewOnMap,
    this.onShareCoordinates,
    this.onToggleAudio,
    this.onOpenFamilyAlerts,
    this.onDismiss,
    this.onCycleActiveSos,
    this.navigatorKey,
    this.initiallyExpanded = true,
  });

  final SosReceiverViewData data;
  final Future<void> Function()? onDirections;
  final Future<void> Function()? onCall;
  final Future<bool> Function()? onAck;
  final VoidCallback? onViewOnMap;
  final Future<void> Function()? onShareCoordinates;
  final VoidCallback? onToggleAudio;
  final VoidCallback? onOpenFamilyAlerts;
  final VoidCallback? onDismiss;
  final VoidCallback? onCycleActiveSos;
  final GlobalKey<NavigatorState>? navigatorKey;
  final bool initiallyExpanded;

  static const Key panelKey = Key('sos_receiver_panel');
  static const Key moreMenuButtonKey = Key('sos_more_menu_button');
  static const Key collapseButtonKey = Key('sos_collapse_button');
  static const Key multiSosSwitcherKey = Key('sos_multi_switcher');

  @override
  State<SosReceiverPanel> createState() => _SosReceiverPanelState();
}

class _SosReceiverPanelState extends State<SosReceiverPanel> {
  late bool _expanded;
  bool _isSubmittingAck = false;
  bool _isCalling = false;
  bool _isModalOpen = false;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
  }

  @override
  void didUpdateWidget(covariant SosReceiverPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Khi nhận SOS mới -> luôn tự động mở rộng trở lại và reset trạng thái chờ.
    if (widget.data.sosId != oldWidget.data.sosId) {
      _expanded = true;
      _isSubmittingAck = false;
      _isCalling = false;
    }
  }

  Future<void> _handleDirections() async {
    if (!widget.data.hasValidLocation || widget.onDirections == null) return;
    final targetSosId = widget.data.sosId;
    await widget.onDirections!();
    if (mounted && _expanded && widget.data.sosId == targetSosId) {
      setState(() => _expanded = false);
    }
  }

  BuildContext get _actionContext =>
      widget.navigatorKey?.currentContext ?? context;

  Future<void> _handleCall() async {
    if (_isCalling) return;
    if (!widget.data.hasVerifiedCallerUid) {
      ScaffoldMessenger.maybeOf(_actionContext)?.showSnackBar(
        const SnackBar(
          content: Text(
            'Chưa xác định được tài khoản (UID) người gửi SOS để thực hiện cuộc gọi',
          ),
        ),
      );
      return;
    }
    if (widget.onCall == null) return;
    final targetSosId = widget.data.sosId;
    setState(() => _isCalling = true);
    try {
      await widget.onCall!();
    } finally {
      if (mounted && widget.data.sosId == targetSosId) {
        setState(() => _isCalling = false);
      }
    }
  }

  Future<void> _handleAck() async {
    if (_isSubmittingAck || widget.data.iAmResponding || widget.onAck == null) {
      return;
    }
    final targetSosId = widget.data.sosId;
    setState(() => _isSubmittingAck = true);
    try {
      final ok = await widget.onAck!();
      if (!mounted || widget.data.sosId != targetSosId) return;
      if (!ok) {
        ScaffoldMessenger.maybeOf(_actionContext)?.showSnackBar(
          const SnackBar(
            content: Text('Chưa thể xác nhận hỗ trợ, vui lòng thử lại'),
          ),
        );
      }
    } finally {
      if (mounted && widget.data.sosId == targetSosId) {
        setState(() => _isSubmittingAck = false);
      }
    }
  }

  Future<void> _openOverflowMenu() async {
    if (_isModalOpen) return;
    setState(() => _isModalOpen = true);
    var openedFollowUpSheet = false;
    try {
      await showSosEmergencyMenu(
        context: _actionContext,
        data: widget.data,
        onViewOnMap: widget.onViewOnMap,
        onShareCoordinates: widget.onShareCoordinates == null
            ? null
            : () {
                openedFollowUpSheet = true;
                _runFollowUpModal(widget.onShareCoordinates!);
              },
        onToggleAudio: widget.onToggleAudio,
        onOpenFamilyAlerts: widget.onOpenFamilyAlerts,
        onDismissConfirmed: widget.onDismiss,
      );
    } finally {
      if (mounted && !openedFollowUpSheet) {
        setState(() => _isModalOpen = false);
      }
    }
  }

  Future<void> _runFollowUpModal(Future<void> Function() action) async {
    try {
      await action();
    } finally {
      if (mounted) {
        setState(() => _isModalOpen = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final screenHeight = MediaQuery.sizeOf(context).height;
    final data = widget.data;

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
          key: SosReceiverPanel.panelKey,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(SosEmergencyTokens.panelRadius),
            boxShadow: SosEmergencyTokens.panelShadow,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(SosEmergencyTokens.panelRadius),
            child: Material(
              color: Colors.transparent,
              child: AnimatedSize(
                duration: disableAnimations
                    ? Duration.zero
                    : SosEmergencyTokens.expandDuration,
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: (_expanded && !_isModalOpen)
                    ? _buildExpandedCard(data, screenHeight)
                    : SosCompactBanner(
                        data: data,
                        isCalling: _isCalling,
                        onExpand: () => setState(() => _expanded = true),
                        onDirections: data.hasValidLocation
                            ? _handleDirections
                            : null,
                        onCall: _handleCall,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildExpandedCard(SosReceiverViewData data, double screenHeight) {
    final String? callUnavailableReason = data.hasVerifiedCallerUid
        ? null
        : 'Chưa xác định được UID người gửi để thực hiện cuộc gọi';

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: screenHeight * 0.68),
      child: SingleChildScrollView(
        physics: const ClampingScrollPhysics(),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(data),
            Container(
              decoration: const BoxDecoration(
                gradient: SosEmergencyTokens.panelGradient,
              ),
              padding: const EdgeInsets.all(SosEmergencyTokens.innerPadding),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SosSenderIdentity(
                    key: ValueKey<String>(
                      'identity_${data.sosId}_${data.senderUid ?? ""}',
                    ),
                    data: data,
                  ),
                  const SizedBox(height: SosEmergencyTokens.sectionGap),
                  SosPrimaryActions(
                    hasValidLocation: data.hasValidLocation,
                    canCall: data.hasVerifiedCallerUid && widget.onCall != null,
                    isCalling: _isCalling,
                    callUnavailableReason: callUnavailableReason,
                    onDirections: data.hasValidLocation
                        ? _handleDirections
                        : null,
                    onCall: _handleCall,
                  ),
                  if (data.canAck ||
                      data.iAmResponding ||
                      data.otherResponders.isNotEmpty) ...[
                    const SizedBox(height: SosEmergencyTokens.sectionGap),
                    SosResponderStatus(
                      iAmResponding: data.iAmResponding,
                      canAck: data.canAck,
                      isSubmitting: _isSubmittingAck,
                      otherRespondersCount: data.otherResponders.length,
                      onAck: _handleAck,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(SosReceiverViewData data) {
    return Container(
      constraints: const BoxConstraints(minHeight: 50),
      color: SosEmergencyTokens.headerRed,
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
      child: Row(
        children: [
          const SosPulseIcon(size: 22, containerSize: 34),
          const SizedBox(width: 10),
          Expanded(
            child: Semantics(
              liveRegion: true,
              header: true,
              child: Text(
                data.heading,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: AppTheme.fontFamily,
                  color: SosEmergencyTokens.textPrimary,
                  fontSize: 17.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.2,
                ),
              ),
            ),
          ),
          if (data.activeAlertsCount > 1 && widget.onCycleActiveSos != null)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: InkWell(
                key: SosReceiverPanel.multiSosSwitcherKey,
                onTap: widget.onCycleActiveSos,
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${data.activeAlertIndex + 1}/${data.activeAlertsCount}',
                    style: const TextStyle(
                      fontFamily: AppTheme.fontFamily,
                      color: SosEmergencyTokens.textPrimary,
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ),
          Semantics(
            button: true,
            label: 'Tùy chọn khẩn cấp',
            child: IconButton(
              key: SosReceiverPanel.moreMenuButtonKey,
              onPressed: _openOverflowMenu,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
              icon: const Icon(
                Icons.more_vert_rounded,
                color: SosEmergencyTokens.textPrimary,
                size: 22,
              ),
            ),
          ),
          Semantics(
            button: true,
            label: 'Thu gọn cảnh báo',
            child: IconButton(
              key: SosReceiverPanel.collapseButtonKey,
              onPressed: () => setState(() => _expanded = false),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
              icon: const Icon(
                Icons.expand_less_rounded,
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
