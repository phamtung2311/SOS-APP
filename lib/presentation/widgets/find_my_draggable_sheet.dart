import 'dart:async';

import 'package:sos_safe_family/core/backend_config.dart';

import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/core/theme/app_ui_kit.dart';
import 'package:sos_safe_family/data/models/geofence.dart';
import 'package:sos_safe_family/data/services/directions_service.dart';
import 'package:sos_safe_family/data/services/geofence_service.dart';
import 'package:sos_safe_family/presentation/widgets/direction_choice_modal.dart';
import 'package:sos_safe_family/presentation/widgets/journey_tracker_sheet.dart';
import 'package:sos_safe_family/presentation/widgets/bump_map_widgets.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/presentation/screens/family_alerts_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_management_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_tasks_screen.dart';
import 'package:sos_safe_family/presentation/widgets/member_zenly_card.dart';
import 'package:sos_safe_family/presentation/widgets/safe_zone_picker_sheet.dart';
import 'package:sos_safe_family/presentation/widgets/safety_hub_sheet.dart';

const Key findMySheetKey = Key('find_my_draggable_sheet');
const Key findMyHandleKey = Key('find_my_handle');
const Key findMyTabToolsKey = Key('find_my_tab_tools');
const Key findMyTabMembersKey = Key('find_my_tab_members');
const Key findMyTabGeofencesKey = Key('find_my_tab_geofences');
const Key findMyTabJourneyKey = Key('find_my_tab_journey');
const Key findMyQuickGuideButtonKey = Key('find_my_quick_guide_button');
const Key findMyStartJourneyButtonKey = Key('find_my_start_journey_button');
const Key findMyLookupTripCodeButtonKey = Key(
  'find_my_lookup_trip_code_button',
);

Key findMyMemberCardKey(String memberId) => Key('find_my_member_$memberId');
Key findMyMemberLocateKey(String memberId) => Key('find_my_locate_$memberId');
Key findMyMemberDirectionKey(String memberId) =>
    Key('find_my_direction_$memberId');
Key findMyMemberChatKey(String memberId) => Key('find_my_chat_$memberId');
Key findMyMemberCallKey(String memberId) => Key('find_my_call_$memberId');
Key findMyGeofenceTileKey(String fenceId) => Key('find_my_geofence_$fenceId');
Key findMyGeofenceSwitchKey(String fenceId) =>
    Key('find_my_geofence_switch_$fenceId');
Key findMyGeofenceEditKey(String fenceId) =>
    Key('find_my_geofence_edit_$fenceId');
Key findMyGeofenceDeleteKey(String fenceId) =>
    Key('find_my_geofence_delete_$fenceId');

/// Bảng trượt Find My (Apple Maps & Zenly style) với hiệu ứng kính mờ glassmorphism.
///
/// Hỗ trợ 3 nấc trượt snap mượt mà:
/// - Thu gọn (Peek: 0.14): Hiển thị thanh kéo, tóm tắt người thân & trạng thái an toàn.
/// - Nửa màn hình (Half: 0.48): Hiển thị thẻ người thân, khoảng cách Haversine, pin và nút hành động.
/// - Mở rộng (Full: 0.88): Hiển thị đầy đủ danh sách, quản lý vùng an toàn và hành trình.
class FindMyDraggableSheet extends StatefulWidget {
  const FindMyDraggableSheet({
    super.key,
    required this.appState,
    required this.myLocation,
    this.sheetController,
    this.initialChildSize,
    this.selectedMemberId,
    this.members,
    this.geofences,
    this.onMemberTap,
    this.onMemberLocate,
    this.onMemberDirection,
    this.onMemberChat,
    this.onMemberCall,
    this.onGeofenceTap,
    this.onTripShareTap,
    this.onOpenSafeZones,
    this.onFitFamily,
  });

  final AppState appState;
  final LatLng? myLocation;
  final DraggableScrollableController? sheetController;
  final double? initialChildSize;
  final String? selectedMemberId;
  final List<FamilyMemberItem>? members;
  final List<Geofence>? geofences;
  final ValueChanged<FamilyMemberItem>? onMemberTap;
  final ValueChanged<FamilyMemberItem>? onMemberLocate;
  final ValueChanged<FamilyMemberItem>? onMemberDirection;
  final ValueChanged<FamilyMemberItem>? onMemberChat;
  final ValueChanged<FamilyMemberItem>? onMemberCall;
  final ValueChanged<Geofence>? onGeofenceTap;
  final VoidCallback? onTripShareTap;
  final VoidCallback? onOpenSafeZones;
  final VoidCallback? onFitFamily;

  @override
  State<FindMyDraggableSheet> createState() => _FindMyDraggableSheetState();
}

class _FindMyDraggableSheetState extends State<FindMyDraggableSheet> {
  static const double _halfSize = 0.62;
  static const double _fullSize = 0.96;

  List<double> _snapSizesFor(
    BuildContext context, {
    required bool hasFamily,
    required double maxHeight,
  }) {
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final double basePx = hasFamily ? 268.0 : 168.0;
    final double neededPx = basePx + ((textScale - 1.0).clamp(0.0, 0.5) * 76.0);
    final double safeMax = maxHeight > 120 ? maxHeight : 680.0;
    final double peek = (neededPx / safeMax).clamp(0.20, 0.52);
    final double half = math.max(_halfSize, peek + 0.16).clamp(peek + 0.08, 0.80);
    return <double>[peek, half, _fullSize];
  }

  int _selectedTab = 0; // 0: Công cụ an toàn, 1: Người thân, 2: Vùng an toàn, 3: Hành trình
  DraggableScrollableController? _internalController;
  late double _currentExtent;
  late final ValueNotifier<bool> _showTabsNotifier;
  double _activePeekThreshold = 0.36;

  int? _activePointer;
  VelocityTracker? _velocityTracker;
  double? _dragStartSize;
  double _maxReachedSize = 0.24;
  double _minReachedSize = _fullSize;
  bool _didDragSheet = false;
  Offset? _headerTapDownPos;

  DraggableScrollableController get _effectiveController =>
      widget.sheetController ??
      (_internalController ??= DraggableScrollableController());

  double get _resolvedInitialChildSize =>
      (widget.initialChildSize ??
              (widget.appState.isJourneyActive ? _halfSize : 0.24))
          .clamp(0.20, _fullSize)
          .toDouble();

  @override
  void initState() {
    super.initState();
    _currentExtent = _resolvedInitialChildSize;
    _showTabsNotifier = ValueNotifier<bool>(
      _currentExtent >= _activePeekThreshold,
    );
    _effectiveController.addListener(_onControllerExtentChanged);
  }

  void _onControllerExtentChanged() {
    if (!_effectiveController.isAttached) return;
    _updateExtent(_effectiveController.size);
  }

  void _updateExtent(double extent) {
    _currentExtent = extent;
    final bool showTabs = _currentExtent >= _activePeekThreshold;
    if (_showTabsNotifier.value == showTabs) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _showTabsNotifier.value != showTabs) {
          _showTabsNotifier.value = showTabs;
        }
      });
    } else {
      _showTabsNotifier.value = showTabs;
    }
  }

  @override
  void didUpdateWidget(covariant FindMyDraggableSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sheetController != widget.sheetController) {
      oldWidget.sheetController?.removeListener(_onControllerExtentChanged);
      if (widget.sheetController != null && _internalController != null) {
        _internalController!.removeListener(_onControllerExtentChanged);
        _internalController!.dispose();
        _internalController = null;
      }
      _effectiveController.addListener(_onControllerExtentChanged);
    }
  }

  @override
  void dispose() {
    widget.sheetController?.removeListener(_onControllerExtentChanged);
    _internalController?.removeListener(_onControllerExtentChanged);
    _internalController?.dispose();
    _showTabsNotifier.dispose();
    super.dispose();
  }

  static double _nearestSnap(double size, List<double> snaps) {
    double best = snaps.first;
    for (final s in snaps) {
      if ((size - s).abs() < (size - best).abs()) {
        best = s;
      }
    }
    return best;
  }

  static double _resolveSnapTarget({
    required double startSize,
    required double endSize,
    required double maxReachedSize,
    required double minReachedSize,
    required double velocityY,
    required List<double> snaps,
  }) {
    final double delta = endSize - startSize;

    // 1. Vuốt có quán tính (velocityY < 0 là vuốt lên, velocityY > 0 là vuốt xuống)
    if (velocityY < -180.0) {
      if (velocityY < -1800.0) {
        return snaps.last;
      }
      final double ref = math.max(startSize, endSize - 0.02) + 0.02;
      for (final s in snaps) {
        if (s >= ref) return s;
      }
      return snaps.last;
    }

    if (velocityY > 180.0) {
      if (velocityY > 1800.0) {
        return snaps.first;
      }
      final double ref = math.min(startSize, endSize + 0.02) - 0.02;
      for (int i = snaps.length - 1; i >= 0; i--) {
        if (snaps[i] <= ref) return snaps[i];
      }
      return snaps.first;
    }

    if (delta >= 0.04 && (maxReachedSize - endSize) < 0.04) {
      for (final s in snaps) {
        if (s >= endSize - 0.01) return s;
      }
      return snaps.last;
    }

    if (delta <= -0.04 && (endSize - minReachedSize) < 0.04) {
      for (int i = snaps.length - 1; i >= 0; i--) {
        if (snaps[i] <= endSize + 0.01) return snaps[i];
      }
      return snaps.first;
    }

    return _nearestSnap(endSize, snaps);
  }

  void _resetPointerTracking() {
    _activePointer = null;
    _velocityTracker = null;
    _dragStartSize = null;
    _didDragSheet = false;
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (_activePointer != null) return;
    _activePointer = event.pointer;
    _velocityTracker = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.position);
    if (_effectiveController.isAttached) {
      final current = _effectiveController.size;
      _dragStartSize = current;
      _maxReachedSize = current;
      _minReachedSize = current;
    } else {
      _dragStartSize = null;
    }
    _didDragSheet = false;
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (event.pointer != _activePointer) return;
    _velocityTracker?.addPosition(event.timeStamp, event.position);
    final start = _dragStartSize;
    if (start != null && _effectiveController.isAttached) {
      final current = _effectiveController.size;
      if (current > _maxReachedSize) _maxReachedSize = current;
      if (current < _minReachedSize) _minReachedSize = current;
      if ((current - start).abs() > 0.004) {
        _didDragSheet = true;
      }
    }
  }

  void _handlePointerUp(
    PointerUpEvent event,
    ScrollController scrollController,
    List<double> snaps,
  ) {
    if (event.pointer != _activePointer) return;
    _velocityTracker?.addPosition(event.timeStamp, event.position);
    final double vy = _velocityTracker?.getVelocity().pixelsPerSecond.dy ?? 0.0;
    final double? startSize = _dragStartSize;
    final double maxReached = _maxReachedSize;
    final double minReached = _minReachedSize;
    final bool didDrag = _didDragSheet;
    _resetPointerTracking();

    if (!didDrag || startSize == null) return;

    scheduleMicrotask(() {
      if (!mounted || !_effectiveController.isAttached) return;
      if (scrollController.hasClients &&
          scrollController.offset > 1.0 &&
          _effectiveController.size >= snaps.last - 0.01) {
        return;
      }
      final double endSize = _effectiveController.size;
      final double target = _resolveSnapTarget(
        startSize: startSize,
        endSize: endSize,
        maxReachedSize: maxReached,
        minReachedSize: minReached,
        velocityY: vy,
        snaps: snaps,
      );
      if ((endSize - target).abs() < 0.003) return;
      _effectiveController.animateTo(
        target,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    });
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (event.pointer != _activePointer) return;
    _resetPointerTracking();
  }

  @override
  Widget build(BuildContext context) {
    final appState = widget.appState;

    return LayoutBuilder(
      builder: (context, constraints) {
        final bool hasFamily = appState.hasFamily ||
            (widget.members?.isNotEmpty ?? false) ||
            appState.familyMembers.any((m) => m.isAccepted && m.isSharing);
        final snaps = _snapSizesFor(
          context,
          hasFamily: hasFamily,
          maxHeight: constraints.maxHeight,
        );
        final double minSize = snaps.first;
        final double halfSize = snaps[1];
        _activePeekThreshold = (minSize + 0.08).clamp(0.28, 0.60);
        final double initialSize = (widget.initialChildSize ??
                (widget.appState.isJourneyActive ? halfSize : minSize))
            .clamp(minSize, _fullSize)
            .toDouble();

        return NotificationListener<DraggableScrollableNotification>(
          onNotification: (notification) {
            _updateExtent(notification.extent);
            return false;
          },
          child: DraggableScrollableSheet(
            key: findMySheetKey,
            controller: _effectiveController,
            initialChildSize: initialSize,
            minChildSize: minSize,
            maxChildSize: _fullSize,
            snap: true,
            snapSizes: snaps,
            snapAnimationDuration: const Duration(milliseconds: 260),
            builder: (context, scrollController) {
              final palette = AppPalette.of(context);
              return AnimatedBuilder(
                animation: appState,
                builder: (context, _) {
                  final acceptedMembers =
                      widget.members ??
                      appState.familyMembers
                          .where((m) => m.isAccepted && m.isSharing)
                          .toList();
                  final guardianZonesList = appState.guardianSafeZones;
                  final geofencesList = widget.geofences ?? appState.geofences;
                  final totalZonesCount =
                      geofencesList.length + guardianZonesList.length;

                  return RepaintBoundary(
                    child: Listener(
                      behavior: HitTestBehavior.translucent,
                      onPointerDown: _handlePointerDown,
                      onPointerMove: _handlePointerMove,
                      onPointerUp: (e) =>
                          _handlePointerUp(e, scrollController, snaps),
                      onPointerCancel: _handlePointerCancel,
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: palette.surface.withValues(alpha: 0.98),
                          borderRadius: BorderRadius.circular(28),
                          border: Border.all(
                            color: palette.border,
                            width: 1.1,
                          ),
                          boxShadow: palette.cardShadow,
                        ),
                        clipBehavior: Clip.hardEdge,
                        child: ScrollConfiguration(
                          behavior: ScrollConfiguration.of(context).copyWith(
                            dragDevices: const {
                              PointerDeviceKind.touch,
                              PointerDeviceKind.mouse,
                              PointerDeviceKind.trackpad,
                              PointerDeviceKind.stylus,
                              PointerDeviceKind.unknown,
                            },
                          ),
                          child: ListView(
                            controller: scrollController,
                            physics: const ClampingScrollPhysics(),
                            scrollCacheExtent: const ScrollCacheExtent.pixels(
                              600,
                            ),
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
                            children: [
                              Listener(
                                behavior: HitTestBehavior.opaque,
                                onPointerDown: (e) =>
                                    _headerTapDownPos = e.position,
                                onPointerUp: (e) {
                                  final downPos = _headerTapDownPos;
                                  _headerTapDownPos = null;
                                  if (downPos == null || _didDragSheet) return;
                                  if ((e.position - downPos).distance > 10.0) {
                                    return;
                                  }
                                  final ctrl = _effectiveController;
                                  if (!ctrl.isAttached) return;
                                  final double nextSize =
                                      ctrl.size < _activePeekThreshold
                                      ? halfSize
                                      : (ctrl.size < 0.80
                                            ? _fullSize
                                            : minSize);
                                  ctrl.animateTo(
                                    nextSize,
                                    duration: const Duration(milliseconds: 260),
                                    curve: Curves.easeOutCubic,
                                  );
                                },
                                onPointerCancel: (_) =>
                                    _headerTapDownPos = null,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Center(
                                      child: Container(
                                        key: findMyHandleKey,
                                        width: 42,
                                        height: 4.5,
                                        margin: const EdgeInsets.only(
                                          top: 2,
                                          bottom: 10,
                                        ),
                                        decoration: BoxDecoration(
                                          color: palette.border,
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                        ),
                                      ),
                                    ),
                                    _buildPeekHeader(acceptedMembers),
                                  ],
                                ),
                              ),
                              ValueListenableBuilder<bool>(
                                valueListenable: _showTabsNotifier,
                                builder: (context, showTabs, _) {
                                  if (!showTabs) {
                                    return const SizedBox.shrink();
                                  }
                                  return Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      const SizedBox(height: 14),
                                      _buildSegmentedTabs(
                                        acceptedMembers.length,
                                        totalZonesCount,
                                        appState.isJourneyActive,
                                      ),
                                      const SizedBox(height: 14),
                                      if (appState.isJourneyActive &&
                                          appState.currentJourney != null) ...[
                                        JourneyTrackerSheet(
                                          journey: appState.currentJourney!,
                                          onComplete: () =>
                                              appState.completeJourney(),
                                          onCancel: () =>
                                              appState.cancelJourney(),
                                        ),
                                        const SizedBox(height: 12),
                                      ],
                                      if (_selectedTab == 0)
                                        SafetyToolsCatalog(
                                          appState: appState,
                                          navigatorContext: context,
                                          onOpenSafeZones:
                                              widget.onOpenSafeZones,
                                          onFitFamily: widget.onFitFamily,
                                        )
                                      else if (_selectedTab == 1)
                                        ..._buildMembersTab(acceptedMembers)
                                      else if (_selectedTab == 2)
                                        ..._buildGeofencesTab(geofencesList)
                                      else
                                        ..._buildJourneyTab(appState),
                                    ],
                                  );
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        );
      },
    );
  }

  void _expandToSafetyTools() {
    setState(() => _selectedTab = 0);
    if (_effectiveController.isAttached) {
      _effectiveController.animateTo(
        _fullSize,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Widget _buildPeekHeader(List<FamilyMemberItem> members) {
    final appState = widget.appState;
    final palette = AppPalette.of(context);
    final bool hasFamily = appState.hasFamily || members.isNotEmpty;

    // Khi chưa có gia đình (và không có SOS khẩn cấp): KHÔNG báo "Tất cả an toàn",
    // chỉ hiện 1 nút rõ "Tạo nhà hoặc nhập mã mời" kèm thanh kéo gọn mở bảng "Công cụ an toàn".
    if (!hasFamily && !appState.isSosActive) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FilledButton.icon(
            key: const Key('family_setup_entry'),
            onPressed: () => appState.setSelectedNavIndex(1),
            icon: const Icon(Icons.add_home_rounded, size: 22),
            label: const Text(
              'Tạo nhà hoặc nhập mã mời',
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w800,
              ),
            ),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.accentBlue,
              foregroundColor: Colors.white,
              minimumSize: const Size(double.infinity, 54),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
            ),
          ),
          const SizedBox(height: 10),
          _buildPullUpSafetyToolsCue(palette),
        ],
      );
    }

    final bool hasMock = members.any((m) => m.isMocked) || appState.isMockGps;
    final bool hasLowBattery = members.any(
      (m) => m.battery != null && m.battery! <= 20,
    );
    final bool hasGeofenceExitAlert =
        appState.lastGeofenceAlert != null &&
        appState.lastGeofenceAlert!.isExit;

    String statusLabel = 'Tất cả an toàn';
    Color statusColor = palette.safe;
    Color statusBg = palette.safeBg;
    IconData statusIcon = Icons.verified_user_rounded;

    if (appState.isSosActive) {
      statusLabel = 'Cảnh báo SOS';
      statusColor = AppColors.danger;
      statusBg = palette.dangerBg;
      statusIcon = Icons.sos_rounded;
    } else if (appState.isFamilyParentAccount &&
        appState.latestFamilyAlert != null &&
        !appState.latestFamilyAlert!.isReadBy(appState.currentUserUid)) {
      statusLabel = 'Cảnh báo';
      statusColor = AppColors.danger;
      statusBg = palette.dangerBg;
      statusIcon = Icons.warning_amber_rounded;
    } else if (hasGeofenceExitAlert) {
      statusLabel = 'Rời vùng an toàn';
      statusColor = AppColors.danger;
      statusBg = palette.dangerBg;
      statusIcon = Icons.warning_amber_rounded;
    } else if (appState.isJourneyActive) {
      statusLabel = 'Đang theo dõi';
      statusColor = palette.isDark ? palette.gold : AppColors.nightBlue;
      statusBg = palette.isDark ? palette.goldBg : palette.accentBg;
      statusIcon = Icons.directions_car_rounded;
    } else if (hasMock) {
      statusLabel = 'GPS giả lập';
      statusColor = palette.goldText;
      statusBg = palette.goldBg;
      statusIcon = Icons.warning_amber_rounded;
    } else if (hasLowBattery) {
      statusLabel = 'Pin yếu';
      statusColor = palette.goldText;
      statusBg = palette.goldBg;
      statusIcon = Icons.battery_alert_rounded;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 6,
              children: [
                Text(
                  'Nhà của bạn',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 17,
                    letterSpacing: -0.2,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${members.length} người',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: palette.textSecondary,
                  ),
                ),
              ],
            ),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 6,
              children: [
                StatusPill(
                  label: statusLabel,
                  icon: statusIcon,
                  foregroundColor: statusColor,
                  backgroundColor: statusBg,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  iconSize: 15,
                  fontSize: 14,
                ),
                const SizedBox(width: 6),
                Tooltip(
                  message: 'Hướng dẫn sử dụng Bản đồ gia đình',
                  child: Material(
                    color: palette.surfaceSubtle,
                    shape: const CircleBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: findMyQuickGuideButtonKey,
                      onTap: _showQuickGuideSheet,
                      customBorder: const CircleBorder(),
                      child: SizedBox(
                        width: 34,
                        height: 34,
                        child: Icon(
                          Icons.help_outline_rounded,
                          size: 19,
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
        if (members.isNotEmpty)
          ValueListenableBuilder<bool>(
            valueListenable: _showTabsNotifier,
            builder: (context, showTabs, _) {
              if (showTabs) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 10),
                child: BumpNearbyCarousel(
                  members: members,
                  selectedMemberId: widget.selectedMemberId,
                  distanceLabelOf: _distanceLabelOf,
                  sosSenderName: appState.isSosActive
                      ? appState.activeSos?.senderName
                      : null,
                  onMemberTap: (member) => widget.onMemberTap?.call(member),
                ),
              );
            },
          ),
        const SizedBox(height: 10),
        _buildPullUpSafetyToolsCue(palette),
        if (appState.isFamilyParentAccount) ...[
          const SizedBox(height: 8),
          _buildGhostToggle(appState),
        ],
        _buildFamilySummary(appState),
      ],
    );
  }

  Widget _buildPullUpSafetyToolsCue(AppPalette palette) {
    return ValueListenableBuilder<bool>(
      valueListenable: _showTabsNotifier,
      builder: (context, showTabs, _) {
        if (showTabs) return const SizedBox.shrink();
        return Material(
          color: palette.surfaceSubtle,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            key: const Key('open_safety_tools_cue'),
            onTap: _expandToSafetyTools,
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              child: Row(
                children: [
                  Icon(
                    Icons.shield_outlined,
                    size: 20,
                    color: palette.accent,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Công cụ an toàn',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                  Text(
                    'Kéo lên',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: palette.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.keyboard_double_arrow_up_rounded,
                    size: 22,
                    color: palette.textSecondary,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// Cảnh báo gần nhất (phụ huynh) + việc nhà hôm nay + lối vào gia đình,
  /// hiện gọn ngay trên thẻ gia đình ở màn hình chính.
  Widget _buildFamilySummary(AppState appState) {
    final alert =
        appState.lastFamilyAlertBanner ??
        (appState.isFamilyParentAccount &&
                appState.latestFamilyAlert != null &&
                !appState.latestFamilyAlert!.isReadBy(appState.currentUserUid)
            ? appState.latestFamilyAlert
            : null);
    final upcoming = appState.upcomingTodayFamilyTasks;
    final children = <Widget>[];

    if (!appState.hasFamily) {
      children.add(
        _familySummaryRow(
          key: const Key('family_setup_entry'),
          icon: Icons.family_restroom_rounded,
          color: AppColors.accentBlue,
          title: 'Tạo gia đình hoặc nhập mã mời',
          subtitle: 'Thêm con/phụ huynh để nhận cảnh báo và giao việc nhà',
          onTap: () => appState.setSelectedNavIndex(1),
        ),
      );
    }
    if (alert != null) {
      children.add(
        _familySummaryRow(
          key: const Key('family_alert_summary'),
          icon: alert.isSignalLost
              ? Icons.signal_cellular_off_rounded
              : Icons.warning_amber_rounded,
          color: AppColors.danger,
          title: alert.title,
          subtitle: alert.body.isNotEmpty ? alert.body : alert.typeLabel,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const FamilyAlertsScreen()),
          ),
        ),
      );
    }
    if (upcoming.isNotEmpty) {
      final first = upcoming.first;
      children.add(
        _familySummaryRow(
          key: const Key('family_tasks_summary'),
          icon: Icons.checklist_rounded,
          color: AppColors.safeGreen,
          title:
              'Việc nhà hôm nay: ${first.title}'
              '${first.remindAt != null ? ' ${familyTimeLabel(first.remindAt)}' : ''}'
              '${upcoming.length > 1 ? ' · +${upcoming.length - 1} việc' : ''}',
          subtitle: appState.isFamilyParentAccount
              ? 'Chạm để xem việc đã giao cho con'
              : 'Chạm để xem việc bố mẹ giao cho bạn',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const FamilyTasksScreen()),
          ),
        ),
      );
    }
    if (children.isEmpty) return const SizedBox.shrink();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final child in children) ...[const SizedBox(height: 8), child],
      ],
    );
  }

  Widget _familySummaryRow({
    required Key key,
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    final palette = AppPalette.of(context);
    return Material(
      color: color.withValues(alpha: palette.isDark ? 0.18 : 0.10),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        key: key,
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            children: [
              Icon(icon, size: 21, color: color),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: palette.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGhostToggle(AppState appState) {
    final ghost = appState.isGhostMode;
    final remaining = appState.ghostRemaining;
    final label = ghost
        ? 'Đang ẩn vị trí${remaining != null ? ' · còn ${remaining.inHours > 0 ? '${remaining.inHours} giờ ${remaining.inMinutes % 60} phút' : '${remaining.inMinutes} phút'}' : ''}'
        : 'Tạm ẩn vị trí';
    return Material(
      color: ghost
          ? const Color(0xFF7C3AED).withValues(alpha: 0.14)
          : BumpStyle.ink.withValues(alpha: 0.05),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        key: const Key('ghost_mode_toggle'),
        borderRadius: BorderRadius.circular(18),
        onTap: () async {
          if (ghost) {
            await appState.setGhostMode(null);
            return;
          }
          final choice = await showModalBottomSheet<Duration>(
            context: context,
            builder: (ctx) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const ListTile(
                    title: Text('Ẩn vị trí trong bao lâu?'),
                    subtitle: Text(
                      'Người thân sẽ thấy bạn đang ẩn vị trí. SOS vẫn gửi bình thường.',
                    ),
                  ),
                  for (final d in const [
                    Duration(minutes: 30),
                    Duration(hours: 1),
                    Duration(hours: 4),
                    Duration(hours: 8),
                  ])
                    ListTile(
                      leading: const Icon(Icons.visibility_off_rounded),
                      title: Text(
                        d.inMinutes < 60
                            ? '${d.inMinutes} phút'
                            : '${d.inHours} giờ',
                      ),
                      onTap: () => Navigator.pop(ctx, d),
                    ),
                ],
              ),
            ),
          );
          if (choice != null) await appState.setGhostMode(choice);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          child: Row(
            children: [
              Icon(
                ghost ? Icons.visibility_off_rounded : Icons.visibility_rounded,
                size: 18,
                color: ghost ? const Color(0xFF7C3AED) : BumpStyle.inkSoft,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: ghost ? const Color(0xFF7C3AED) : BumpStyle.ink,
                  ),
                ),
              ),
              Transform.scale(
                scale: 0.82,
                child: Switch.adaptive(
                  value: ghost,
                  onChanged: (_) async {
                    if (ghost) {
                      await appState.setGhostMode(null);
                    } else {
                      await appState.setGhostMode(const Duration(hours: 1));
                    }
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String? _distanceLabelOf(FamilyMemberItem member) {
    final mine = widget.myLocation;
    final theirs = member.location;
    if (mine == null || theirs == null) return null;
    final meters = const Distance().as(LengthUnit.Meter, mine, theirs);
    if (meters < 1000) return '${meters.round()} m';
    return '${(meters / 1000).toStringAsFixed(1)} km';
  }

  /// Mở bảng hướng dẫn nhanh các biểu tượng & chức năng trên màn hình Bản đồ.
  void _showQuickGuideSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(ctx).size.height * 0.82,
        ),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                width: 38,
                height: 4.5,
                decoration: BoxDecoration(
                  color: const Color(0xFFD1D1D6),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 8),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppColors.accentBlue.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.menu_book_rounded,
                        color: AppColors.accentBlue,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Hướng dẫn dùng Bản đồ gia đình',
                            style: TextStyle(
                              fontSize: 16.5,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          Text(
                            'Giải thích nhanh các nút & chức năng an toàn',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
                  children: [
                    _buildGuideItem(
                      icon: Icons.groups_rounded,
                      color: AppColors.accentBlue,
                      title: 'Nút nhóm người (góc trên phải)',
                      desc: 'Thu phóng bản đồ để xem vị trí của toàn bộ thành viên gia đình cùng lúc.',
                    ),
                    _buildGuideItem(
                      icon: Icons.near_me_rounded,
                      color: AppColors.accentBlue,
                      title: 'Nút mũi tên định vị (góc trên phải)',
                      desc: 'Cập nhật GPS thực tế của bạn và đồng bộ vị trí mới nhất của người thân.',
                    ),
                    _buildGuideItem(
                      icon: Icons.notifications_outlined,
                      color: const Color(0xFFEF6C00),
                      title: 'Nút chuông thông báo',
                      desc: 'Xem lại nhật ký cảnh báo SOS, sự kiện ra/vào vùng an toàn và lời mời kết nối.',
                    ),
                    _buildGuideItem(
                      icon: Icons.shield_rounded,
                      color: AppColors.emeraldGreen,
                      title: 'Tab Vùng an toàn (Geofence)',
                      desc: 'Khoanh vùng Nhà riêng, Trường học... Chạm tên vùng để xem trên bản đồ, gạt công tắc để bật/tắt cảnh báo tự động, bấm biểu tượng Sửa hoặc Xóa ở bên phải.',
                    ),
                    _buildGuideItem(
                      icon: Icons.alt_route_rounded,
                      color: const Color(0xFF2E7D32),
                      title: 'Tab Hành trình',
                      desc: 'Chia sẻ chuyến đi theo thời gian thực hoặc tạo mã 6 số có thời hạn (60 phút) để người thân theo dõi đến khi bạn tới nơi an toàn.',
                    ),
                    _buildGuideItem(
                      icon: Icons.sos_rounded,
                      color: const Color(0xFFDC2626),
                      title: 'Nút đỏ SOS ở thanh dưới',
                      desc: 'Gửi cảnh báo khẩn cấp kèm vị trí GPS & ghi âm ngắn được mã hóa đầu cuối (E2EE) tới toàn bộ vòng tròn gia đình.',
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 6, 18, 14),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('Đã hiểu'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGuideItem({
    required IconData icon,
    required Color color,
    required String title,
    required String desc,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.borderLight),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 18, color: color),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  desc,
                  style: const TextStyle(
                    fontSize: 12.5,
                    height: 1.35,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSegmentedTabs(
    int memberCount,
    int geofenceCount,
    bool isJourneyActive,
  ) {
    final palette = AppPalette.of(context);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          _buildTabItem(
            0,
            'Công cụ an toàn',
            Icons.shield_outlined,
            findMyTabToolsKey,
            palette,
          ),
          const SizedBox(width: 8),
          _buildTabItem(
            1,
            'Người thân ($memberCount)',
            Icons.people_alt_rounded,
            findMyTabMembersKey,
            palette,
          ),
          const SizedBox(width: 8),
          _buildTabItem(
            2,
            'Vùng an toàn ($geofenceCount)',
            Icons.shield_rounded,
            findMyTabGeofencesKey,
            palette,
          ),
          const SizedBox(width: 8),
          _buildTabItem(
            3,
            isJourneyActive ? 'Hành trình •' : 'Hành trình',
            Icons.route_rounded,
            findMyTabJourneyKey,
            palette,
          ),
        ],
      ),
    );
  }

  Widget _buildTabItem(
    int index,
    String label,
    IconData icon,
    Key key,
    AppPalette palette,
  ) {
    final isSelected = _selectedTab == index;
    return Material(
      color: isSelected
          ? (palette.isDark ? AppColors.lanternGold : AppColors.nightBlue)
          : palette.surfaceSubtle,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        key: key,
        borderRadius: BorderRadius.circular(14),
        onTap: () => setState(() => _selectedTab = index),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 18,
                color: isSelected
                    ? (palette.isDark ? AppColors.nightBlue : AppColors.lanternGold)
                    : palette.textSecondary,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: isSelected
                      ? (palette.isDark ? AppColors.nightBlue : Colors.white)
                      : palette.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildMembersTab(List<FamilyMemberItem> members) {
    if (members.isEmpty) {
      return [
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 32),
          child: Center(
            child: Text(
              'Chưa có người thân nào kết nối hoặc chia sẻ vị trí.',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
            ),
          ),
        ),
      ];
    }

    return members.map((member) => _buildFindMyMemberCard(member)).toList();
  }

  Widget _buildFindMyMemberCard(FamilyMemberItem member) {
    final bool isSelected = widget.selectedMemberId == member.id;
    final LatLng? loc = member.location;

    // Tính khoảng cách Haversine từ vị trí người dùng
    String distanceStr = 'Chưa có vị trí';
    if (!member.isSharing) {
      distanceStr = 'Đã tạm dừng chia sẻ';
    } else if (widget.myLocation != null && loc != null) {
      final double distM = GeofenceService.distanceBetween(
        widget.myLocation!,
        loc,
      );
      if (distM < 1000) {
        distanceStr = 'Cách ${distM.round()} m';
      } else {
        distanceStr = 'Cách ${(distM / 1000.0).toStringAsFixed(1)} km';
      }
    }

    // Nhận diện trạng thái vùng an toàn
    String statusZone = distanceStr;
    IconData statusZoneIcon = !member.isSharing
        ? Icons.location_off_rounded
        : Icons.near_me_rounded;
    Color statusZoneColor = !member.isSharing
        ? const Color(0xFFF59E0B)
        : const Color(0xFF656681);

    final guardianZonesForMember = widget.appState.guardianSafeZones
        .where(
          (z) =>
              z.isEnabled &&
              (z.targetUid == member.id || z.guardianUid == member.id),
        )
        .toList();
    final personalFences = widget.geofences ?? widget.appState.geofences;

    if (member.isSharing && loc != null) {
      Geofence? insideZone;
      for (final z in guardianZonesForMember) {
        if (GeofenceService.distanceToFence(loc, z) <=
            z.effectiveRadiusMeters) {
          insideZone = z;
          break;
        }
      }
      if (insideZone != null) {
        statusZone = 'Đang ở ${insideZone.name} • $distanceStr';
        statusZoneIcon = insideZone.zoneType == 'school'
            ? Icons.school_rounded
            : Icons.home_rounded;
        statusZoneColor = AppColors.emeraldGreen;
      } else {
        final targetZones = guardianZonesForMember
            .where((z) => z.targetUid == member.id)
            .toList();
        if (targetZones.isNotEmpty) {
          final nearest = targetZones.first;
          final distKm = GeofenceService.distanceKm(loc, nearest);
          statusZone =
              'Ngoài vùng ${nearest.name} (${distKm.toStringAsFixed(1)}km) • $distanceStr';
          statusZoneIcon = Icons.warning_amber_rounded;
          statusZoneColor = const Color(0xFFD97706);
        } else {
          for (final fence in personalFences) {
            if (fence.isEnabled && GeofenceService.isInsideFence(loc, fence)) {
              final nameLower = fence.name.toLowerCase();
              if (nameLower.contains('nhà') || nameLower.contains('home')) {
                statusZone = 'Ở Nhà • $distanceStr';
                statusZoneIcon = Icons.home_rounded;
                statusZoneColor = AppColors.emeraldGreen;
              } else if (nameLower.contains('trường') ||
                  nameLower.contains('school')) {
                statusZone = 'Trường học • $distanceStr';
                statusZoneIcon = Icons.school_rounded;
                statusZoneColor = AppColors.accentBlue;
              } else if (nameLower.contains('cơ quan') ||
                  nameLower.contains('work')) {
                statusZone = 'Cơ quan • $distanceStr';
                statusZoneIcon = Icons.business_rounded;
                statusZoneColor = const Color(0xFF7C3AED);
              } else {
                statusZone = '${fence.name} • $distanceStr';
                statusZoneIcon = Icons.shield_rounded;
                statusZoneColor = AppColors.emeraldGreen;
              }
              break;
            }
          }
        }
      }
    }

    final palette = AppPalette.of(context);
    return Container(
      key: findMyMemberCardKey(member.id),
      margin: const EdgeInsets.symmetric(vertical: 5),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.background,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isSelected ? AppColors.lanternGold : palette.border,
          width: isSelected ? 1.8 : 1.0,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // Avatar tròn với chấm online
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Builder(
                    builder: (context) {
                      final resolvedPhoto = BackendConfig.resolvePhotoUrl(
                        member.photoUrl,
                      );
                      final hasPhoto = resolvedPhoto.isNotEmpty;
                      return CircleAvatar(
                        radius: 22,
                        backgroundColor: member.avatarColor,
                        backgroundImage:
                            hasPhoto ? NetworkImage(resolvedPhoto) : null,
                        onBackgroundImageError: hasPhoto ? (e, s) {} : null,
                        child:
                            hasPhoto
                                ? null
                                : Text(
                                  member.initial,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 16,
                                  ),
                                ),
                      );
                    },
                  ),
                  Positioned(
                    right: -1,
                    bottom: -1,
                    child: Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: member.isMocked
                            ? const Color(0xFFEF4444)
                            : AppColors.emeraldGreen,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 12),

              // Thông tin người thân
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            member.displayName,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                              color: AppColors.textPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceSubtle,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            member.relationLabel,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF535471),
                            ),
                          ),
                        ),
                        if (member.isMocked) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEE2E2),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text(
                              'Fake GPS',
                              style: TextStyle(
                                fontSize: 9.5,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFFDC2626),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        // Chip vùng ngữ cảnh hoặc khoảng cách
                        Icon(
                          statusZoneIcon,
                          size: 12.5,
                          color: statusZoneColor,
                        ),
                        const SizedBox(width: 3.5),
                        Flexible(
                          child: Text(
                            statusZone,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: statusZoneColor,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        // Chip pin với màu phân cấp
                        Icon(
                          MemberZenlyCard.batteryIcon(member.battery),
                          size: 13,
                          color: MemberZenlyCard.batteryColor(member.battery),
                        ),
                        const SizedBox(width: 2.5),
                        Text(
                          member.battery != null
                              ? '${member.battery}%'
                              : 'Pin —',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: MemberZenlyCard.batteryColor(member.battery),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Hàng 4 nút hành động nhanh trên đúng 1 hàng ngang đều nhau
          Row(
            children: [
              if (member.location != null && member.isSharing) ...[
                Expanded(
                  child: _buildActionPill(
                    key: findMyMemberLocateKey(member.id),
                    icon: Icons.my_location_rounded,
                    label: 'Định vị',
                    color: AppColors.emeraldGreen,
                    onTap: () => widget.onMemberLocate?.call(member),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildActionPill(
                    key: findMyMemberDirectionKey(member.id),
                    icon: Icons.alt_route_rounded,
                    label: 'Chỉ đường',
                    color: AppColors.accentBlue,
                    onTap: () {
                      if (widget.onMemberDirection != null) {
                        widget.onMemberDirection!(member);
                      } else {
                        showDirectionChoiceModal(
                          context: context,
                          member: member,
                          myLocation:
                              widget.myLocation ??
                              widget.appState.currentLocation,
                          onInAppDirections: () async {
                            final myLoc =
                                widget.myLocation ??
                                widget.appState.currentLocation;
                            if (myLoc == null) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Vui lòng bật quyền truy cập vị trí để chỉ đường',
                                  ),
                                ),
                              );
                              return;
                            }
                            final directionsService = DirectionsService();
                            final route = await directionsService.getRoute(
                              start: myLoc,
                              destination: member.location!,
                              targetMemberId: member.id,
                              targetMemberName: member.displayName,
                            );
                            widget.appState.setDirectionRoute(route);
                          },
                          onGoogleMapsDirections: () {
                            final directionsService = DirectionsService();
                            directionsService.openGoogleMaps(
                              destination: member.location!,
                              origin:
                                  widget.myLocation ??
                                  widget.appState.currentLocation,
                              label: member.displayName,
                            );
                          },
                        );
                      }
                    },
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: _buildActionPill(
                  key: findMyMemberChatKey(member.id),
                  icon: Icons.chat_bubble_rounded,
                  label: 'Nhắn tin',
                  color: AppColors.accentBlue,
                  onTap: () => widget.onMemberChat?.call(member),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildActionPill(
                  key: findMyMemberCallKey(member.id),
                  icon: Icons.call_rounded,
                  label: 'Gọi',
                  color: const Color(0xFF0068FF),
                  onTap: () => widget.onMemberCall?.call(member),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildActionPill({
    Key? key,
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Material(
      key: key,
      color: color.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static const String _personalTargetUid = '__personal_self__';

  Future<bool> _confirmDeleteGeofence(String name) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Xóa vùng an toàn?'),
        content: Text(
          'Bạn có chắc muốn xóa vùng an toàn "$name"? '
          'Ứng dụng sẽ ngừng cảnh báo tự động cho khu vực này.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Xóa'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  Future<void> _openEditPersonalGeofence(Geofence fence) async {
    final appState = widget.appState;
    final picked = await showSafeZonePickerSheet(
      context: context,
      targetName: 'Cá nhân (Thiết bị này)',
      initialCenter: fence.center,
      myLocation: widget.myLocation ?? appState.currentLocation,
      initialName: fence.name,
      initialZoneType: fence.zoneType,
      initialRadiusKm: fence.effectiveRadiusKm,
      initialMaxOutsideMinutes: fence.maxOutsideMinutes,
    );
    if (picked == null || !mounted) return;

    final updated = fence.copyWith(
      name: picked.name,
      zoneType: picked.zoneType,
      centerLatitude: picked.center.latitude,
      centerLongitude: picked.center.longitude,
      radiusMeters: picked.radiusKm * 1000.0,
      radiusKm: picked.radiusKm,
      maxOutsideMinutes: picked.maxOutsideMinutes,
    );
    appState.updateGeofence(updated);

    final radiusStr = _formatZoneRadius(updated);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(
              Icons.check_circle_rounded,
              color: Colors.white,
              size: 18,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Đã cập nhật vùng an toàn "${updated.name}" ($radiusStr)',
              ),
            ),
          ],
        ),
        backgroundColor: AppColors.safeGreen,
      ),
    );
    widget.onGeofenceTap?.call(updated);
  }

  Future<void> _openCreateOrEditSafeZone({Geofence? existingZone}) async {
    final appState = widget.appState;
    final accepted = appState.familyMembers.where((m) => m.isAccepted).toList();

    final personalOption = SafeZoneTargetOption(
      uid: _personalTargetUid,
      name: 'Cá nhân (Thiết bị này)',
      location: widget.myLocation ?? appState.currentLocation,
    );

    final memberOptions = accepted
        .map(
          (m) => SafeZoneTargetOption(
            uid: m.id,
            name: '${m.displayName} (${m.relationLabel})',
            location: m.location,
          ),
        )
        .toList();

    // Khi tạo mới: cho phép chọn cả Cá nhân lẫn các người thân đã kết nối.
    final allOptions = existingZone == null
        ? <SafeZoneTargetOption>[...memberOptions, personalOption]
        : memberOptions;

    final initialTargetUid =
        existingZone?.targetUid ??
        (allOptions.isNotEmpty ? allOptions.first.uid : _personalTargetUid);
    final matchedOpt = allOptions.firstWhere(
      (o) => o.uid == initialTargetUid,
      orElse: () => personalOption,
    );

    final picked = await showSafeZonePickerSheet(
      context: context,
      targetName: matchedOpt.name,
      initialTargetUid: matchedOpt.uid,
      targetOptions: existingZone == null && allOptions.length > 1
          ? allOptions
          : null,
      initialCenter: existingZone?.center,
      targetMemberLocation: matchedOpt.location,
      myLocation: widget.myLocation ?? appState.currentLocation,
      initialName: existingZone?.name ?? '',
      initialZoneType: existingZone?.zoneType ?? 'home',
      initialRadiusKm: existingZone?.effectiveRadiusKm ?? 0.3,
    );

    if (picked == null || !mounted) return;
    final targetUid = picked.targetUid ?? matchedOpt.uid;

    if (existingZone == null && targetUid == _personalTargetUid) {
      final created = Geofence(
        id: 'fence_${DateTime.now().millisecondsSinceEpoch}',
        name: picked.name,
        zoneType: picked.zoneType,
        centerLatitude: picked.center.latitude,
        centerLongitude: picked.center.longitude,
        radiusMeters: picked.radiusKm * 1000.0,
        radiusKm: picked.radiusKm,
        isEnabled: true,
      );
      appState.addGeofence(created);
      final radiusStr = _formatZoneRadius(created);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(
                Icons.check_circle_rounded,
                color: Colors.white,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Đã thêm vùng an toàn "${created.name}" ($radiusStr)',
                ),
              ),
            ],
          ),
          backgroundColor: AppColors.safeGreen,
        ),
      );
      widget.onGeofenceTap?.call(created);
      return;
    }

    final member = appState.findMemberById(targetUid);
    try {
      if (member != null && !member.isGuardian) {
        await appState.updateMemberRelationSettings(
          memberUid: member.id,
          relation: member.relation.isNotEmpty ? member.relation : 'Người thân',
          isGuardian: true,
          alertEnabled: true,
        );
      }
      await appState.saveGuardianSafeZone(
        targetUid: targetUid,
        zoneName: picked.name,
        zoneType: picked.zoneType,
        lat: picked.center.latitude,
        lng: picked.center.longitude,
        radiusKm: picked.radiusKm,
        maxOutsideMinutes: picked.maxOutsideMinutes,
        zoneId: existingZone?.id,
        isActive: existingZone?.isEnabled ?? true,
      );
      if (!mounted) return;
      final radiusStr = picked.radiusKm < 1.0
          ? '${(picked.radiusKm * 1000).round()}m'
          : '${picked.radiusKm.toStringAsFixed(1)}km';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(
                Icons.check_circle_rounded,
                color: Colors.white,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Đã lưu vùng an toàn "${picked.name}" ($radiusStr)',
                ),
              ),
            ],
          ),
          backgroundColor: AppColors.safeGreen,
        ),
      );
      widget.onGeofenceTap?.call(
        Geofence(
          id: existingZone?.id ?? 'temp',
          name: picked.name,
          centerLatitude: picked.center.latitude,
          centerLongitude: picked.center.longitude,
          radiusMeters: picked.radiusKm * 1000.0,
          radiusKm: picked.radiusKm,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(
                Icons.warning_amber_rounded,
                color: Colors.white,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(child: Text('Không thể lưu vùng an toàn: $e')),
            ],
          ),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  static String _formatZoneRadius(Geofence z) {
    final m = z.effectiveRadiusMeters.round();
    if (m < 1000) return '${m}m';
    return '${z.effectiveRadiusKm.toStringAsFixed(1)} km';
  }

  List<Widget> _buildGeofencesTab(List<Geofence> geofences) {
    final appState = widget.appState;
    final hintBanner = Container(
      margin: const EdgeInsets.only(top: 10, bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: AppColors.accentBlueBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFBFDBFE)),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(
              Icons.info_outline_rounded,
              size: 16,
              color: Color(0xFF1D4ED8),
            ),
          ),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Chạm tên vùng để xem trên bản đồ. Gạt công tắc để bật/tắt cảnh báo tự động khi ra/vào vùng, dùng nút Sửa hoặc Xóa ở bên phải.',
              style: TextStyle(
                fontSize: 12,
                height: 1.35,
                color: Color(0xFF1E3A8A),
              ),
            ),
          ),
        ],
      ),
    );
    final addButton = Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: FilledButton.icon(
        onPressed: () => _openCreateOrEditSafeZone(),
        icon: const Icon(Icons.add_location_alt_rounded),
        label: const Text('Thiết lập vùng an toàn mới'),
      ),
    );
    final guardianZones = appState.guardianSafeZones;
    if (geofences.isEmpty && guardianZones.isEmpty) {
      return [
        addButton,
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 20),
          child: Center(
            child: Text(
              'Chưa thiết lập vùng an toàn nào.',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
            ),
          ),
        ),
        hintBanner,
      ];
    }

    final myUid = appState.currentUserUid;
    final tiles = <Widget>[addButton];

    if (guardianZones.isNotEmpty) {
      tiles.add(
        const Padding(
          padding: EdgeInsets.only(top: 2, bottom: 6),
          child: Text(
            'VÙNG AN TOÀN GIÁM HỘ (NHÀ, TRƯỜNG HỌC)',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: AppColors.accentBlue,
              letterSpacing: 0.4,
            ),
          ),
        ),
      );
      for (final z in guardianZones) {
        final isOwner = z.guardianUid == myUid;
        final target = z.targetUid != null
            ? appState.findMemberById(z.targetUid!)
            : null;
        final owner = z.guardianUid != null
            ? appState.findMemberById(z.guardianUid!)
            : null;
        final radiusStr = _formatZoneRadius(z);
        final subLabel = isOwner
            ? 'Giám sát ${target?.displayName ?? 'Con'} • Bán kính $radiusStr'
            : 'Do ${owner?.displayName ?? 'Phụ huynh'} đặt • Bán kính $radiusStr';
        tiles.add(
          Container(
            key: findMyGeofenceTileKey(z.id),
            margin: const EdgeInsets.symmetric(vertical: 4),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFBFDBFE), width: 1),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppColors.accentBlue.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    z.zoneType == 'home'
                        ? Icons.home_rounded
                        : (z.zoneType == 'school'
                              ? Icons.school_rounded
                              : Icons.shield_rounded),
                    color: AppColors.accentBlue,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => widget.onGeofenceTap?.call(z),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${z.name}${target != null ? " • ${target.displayName}" : ""}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
                            color: AppColors.textPrimary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subLabel,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (isOwner) ...[
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Sửa vùng an toàn',
                    icon: const Icon(
                      Icons.edit_outlined,
                      size: 18,
                      color: AppColors.accentBlue,
                    ),
                    onPressed: () => _openCreateOrEditSafeZone(existingZone: z),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    tooltip: 'Xóa vùng an toàn',
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      size: 18,
                      color: Color(0xFFEF4444),
                    ),
                    onPressed: () async {
                      final ok = await _confirmDeleteGeofence(z.name);
                      if (ok) {
                        await appState.deleteGuardianSafeZone(z.id);
                      }
                    },
                  ),
                  AppUiKit.adaptiveSwitch(
                    key: findMyGeofenceSwitchKey(z.id),
                    value: z.isEnabled,
                    onChanged: (v) =>
                        appState.toggleGuardianSafeZoneActive(z.id, v),
                  ),
                ] else
                  const Tooltip(
                    message: 'Vùng do Phụ huynh giám hộ quản lý',
                    child: Icon(
                      Icons.lock_outline_rounded,
                      size: 18,
                      color: Color(0xFF656681),
                    ),
                  ),
              ],
            ),
          ),
        );
      }
      if (geofences.isNotEmpty) {
        tiles.add(
          const Padding(
            padding: EdgeInsets.only(top: 10, bottom: 6),
            child: Text(
              'VÙNG AN TOÀN CÁ NHÂN',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: Color(0xFF656681),
                letterSpacing: 0.4,
              ),
            ),
          ),
        );
      }
    }

    tiles.addAll(
      geofences.map((fence) {
        final radiusStr = _formatZoneRadius(fence);
        final statusText = !fence.isEnabled
            ? 'Đã tắt cảnh báo'
            : (fence.isInside ? 'Đang ở trong vùng' : 'Ở ngoài vùng');
        return Container(
          key: findMyGeofenceTileKey(fence.id),
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.borderLight, width: 1),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color:
                      (!fence.isEnabled
                              ? const Color(0xFFA5A5C3)
                              : (fence.isInside
                                    ? AppColors.emeraldGreen
                                    : const Color(0xFFFF9800)))
                          .withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  fence.isInside ? Icons.shield_rounded : Icons.shield_outlined,
                  color: !fence.isEnabled
                      ? const Color(0xFFA5A5C3)
                      : (fence.isInside
                            ? AppColors.emeraldGreen
                            : const Color(0xFFEF6C00)),
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => widget.onGeofenceTap?.call(fence),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        fence.name,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          color: AppColors.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Bán kính: $radiusStr • $statusText',
                        style: TextStyle(
                          fontSize: 12,
                          color: !fence.isEnabled
                              ? AppColors.textSecondary
                              : (fence.isInside
                                    ? AppColors.emeraldGreen
                                    : AppColors.textSecondary),
                          fontWeight: fence.isEnabled && fence.isInside
                              ? FontWeight.w600
                              : FontWeight.normal,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ),
              IconButton(
                key: findMyGeofenceEditKey(fence.id),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                padding: EdgeInsets.zero,
                tooltip: 'Chỉnh sửa vùng an toàn',
                icon: const Icon(
                  Icons.edit_outlined,
                  size: 18,
                  color: AppColors.accentBlue,
                ),
                onPressed: () => _openEditPersonalGeofence(fence),
              ),
              IconButton(
                key: findMyGeofenceDeleteKey(fence.id),
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                padding: EdgeInsets.zero,
                tooltip: 'Xóa vùng an toàn',
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  size: 18,
                  color: Color(0xFFEF4444),
                ),
                onPressed: () async {
                  final ok = await _confirmDeleteGeofence(fence.name);
                  if (!ok || !mounted) return;
                  widget.appState.deleteGeofence(fence.id);
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Row(
                        children: [
                          const Icon(
                            Icons.delete_outline_rounded,
                            color: Colors.white,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text('Đã xóa vùng an toàn "${fence.name}"'),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              AppUiKit.adaptiveSwitch(
                key: findMyGeofenceSwitchKey(fence.id),
                value: fence.isEnabled,
                onChanged: (_) => widget.appState.toggleGeofence(fence.id),
              ),
            ],
          ),
        );
      }),
    );
    tiles.add(hintBanner);
    return tiles;
  }

  Future<void> _openStartJourneyDialog(AppState appState) async {
    final origin =
        widget.myLocation ??
        appState.currentLocation ??
        const LatLng(21.0285, 105.8542);
    final zones = [...appState.guardianSafeZones, ...appState.geofences];

    final picked = await showDialog<({String name, double lat, double lng})>(
      context: context,
      builder: (_) => _StartJourneyDialog(origin: origin, zones: zones),
    );
    if (picked == null || !mounted) return;
    try {
      await appState.startJourney(
        destinationName: picked.name,
        destLatitude: picked.lat,
        destLongitude: picked.lng,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(
                Icons.alt_route_rounded,
                color: Colors.white,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Đã bật theo dõi hành trình E2EE tới "${picked.name}"',
                ),
              ),
            ],
          ),
          backgroundColor: AppColors.accentBlue,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Không thể bắt đầu hành trình: $e'),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  Future<void> _openLookupTripCodeDialog(AppState appState) async {
    final code = await showDialog<String>(
      context: context,
      builder: (_) => const _LookupTripCodeDialog(),
    );
    if (code == null || !mounted) return;
    try {
      final session = await appState.lookupSharedJourneyByCode(code);
      if (!mounted) return;
      if (session == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Mã không hợp lệ hoặc đã hết hạn.'),
            backgroundColor: AppColors.danger,
          ),
        );
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(
                Icons.check_circle_rounded,
                color: Colors.white,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Đã kết nối tới hành trình: ${session.destinationName}',
                ),
              ),
            ],
          ),
          backgroundColor: AppColors.safeGreen,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Không tìm thấy hành trình: $e'),
          backgroundColor: const Color(0xFFDC2626),
        ),
      );
    }
  }

  List<Widget> _buildJourneyTab(AppState appState) {
    final partnerCards = appState.circleJourneys
        .map(
          (j) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: JourneyTrackerSheet(
              journey: j,
              onComplete: null,
              onCancel: null,
            ),
          ),
        )
        .toList();

    if (appState.isJourneyActive && appState.currentJourney != null) {
      return [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: widget.onTripShareTap,
              icon: const Icon(Icons.qr_code_2_rounded, size: 17),
              label: const Text('Tạo mã 6 số (60 phút)'),
            ),
            OutlinedButton.icon(
              key: findMyLookupTripCodeButtonKey,
              onPressed: () => _openLookupTripCodeDialog(appState),
              icon: const Icon(Icons.search_rounded, size: 17),
              label: const Text('Xem bằng mã 6 số'),
            ),
          ],
        ),
        if (partnerCards.isNotEmpty) ...[
          const SizedBox(height: 12),
          const Text(
            'HÀNH TRÌNH CỦA NGƯỜI THÂN',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: Color(0xFF656681),
              letterSpacing: 0.4,
            ),
          ),
          const SizedBox(height: 8),
          ...partnerCards,
        ],
      ];
    }

    return [
      Container(
        margin: const EdgeInsets.symmetric(vertical: 8),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.borderLight, width: 1),
        ),
        child: Column(
          children: [
            const Icon(
              Icons.alt_route_rounded,
              size: 44,
              color: Color(0xFF2E7D32),
            ),
            const SizedBox(height: 10),
            const Text(
              'Chưa có hành trình nào đang chạy',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 15,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Chia sẻ hành trình với người thân để gia đình nhận thông báo khi bạn đến nơi an toàn.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 16),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: findMyStartJourneyButtonKey,
                  onPressed: () => _openStartJourneyDialog(appState),
                  icon: const Icon(Icons.navigation_rounded, size: 18),
                  label: const Text('Bắt đầu hành trình E2EE'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.accentBlue,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
                FilledButton.icon(
                  onPressed: widget.onTripShareTap,
                  icon: const Icon(Icons.share_location_rounded, size: 18),
                  label: const Text('Chia sẻ hành trình mới'),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF2E7D32),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
                OutlinedButton.icon(
                  key: findMyLookupTripCodeButtonKey,
                  onPressed: () => _openLookupTripCodeDialog(appState),
                  icon: const Icon(Icons.pin_outlined, size: 17),
                  label: const Text('Nhập mã 6 số'),
                ),
              ],
            ),
          ],
        ),
      ),
      if (partnerCards.isNotEmpty) ...[
        const SizedBox(height: 8),
        const Text(
          'HÀNH TRÌNH CỦA NGƯỜI THÂN',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: Color(0xFF656681),
            letterSpacing: 0.4,
          ),
        ),
        const SizedBox(height: 8),
        ...partnerCards,
      ],
    ];
  }
}

class _StartJourneyDialog extends StatefulWidget {
  const _StartJourneyDialog({required this.origin, required this.zones});

  final LatLng origin;
  final List<Geofence> zones;

  @override
  State<_StartJourneyDialog> createState() => _StartJourneyDialogState();
}

class _StartJourneyDialogState extends State<_StartJourneyDialog> {
  late final TextEditingController _destCtrl;
  late double _destLat;
  late double _destLng;
  String _selectedPresetId = '_custom';

  @override
  void initState() {
    super.initState();
    _destCtrl = TextEditingController(text: 'Nhà riêng');
    _destLat = widget.origin.latitude + 0.01;
    _destLng = widget.origin.longitude + 0.01;
  }

  @override
  void dispose() {
    _destCtrl.dispose();
    super.dispose();
  }

  void _close([({String name, double lat, double lng})? result]) {
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Bắt đầu hành trình E2EE'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Tuyến đường và điểm đến được mã hóa đầu cuối AES-256-GCM trước khi truyền lên máy chủ.',
              style: TextStyle(fontSize: 12.5, color: Color(0xFF656681)),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _destCtrl,
              decoration: const InputDecoration(
                labelText: 'Tên điểm đến',
                prefixIcon: Icon(Icons.flag_outlined),
                border: OutlineInputBorder(),
              ),
            ),
            if (widget.zones.isNotEmpty) ...[
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: _selectedPresetId,
                decoration: const InputDecoration(
                  labelText: 'Chọn nhanh từ Vùng an toàn',
                  border: OutlineInputBorder(),
                ),
                items: [
                  const DropdownMenuItem(
                    value: '_custom',
                    child: Text('Điểm đến cách hiện tại ~1.5 km'),
                  ),
                  ...widget.zones.map(
                    (z) => DropdownMenuItem(value: z.id, child: Text(z.name)),
                  ),
                ],
                onChanged: (val) {
                  if (val == null) return;
                  setState(() {
                    _selectedPresetId = val;
                    if (val != '_custom') {
                      final z = widget.zones.firstWhere((e) => e.id == val);
                      _destCtrl.text = z.name;
                      _destLat = z.center.latitude;
                      _destLng = z.center.longitude;
                    } else {
                      _destLat = widget.origin.latitude + 0.01;
                      _destLng = widget.origin.longitude + 0.01;
                    }
                  });
                },
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => _close(), child: const Text('Hủy')),
        FilledButton.icon(
          onPressed: () {
            final destName = _destCtrl.text.trim().isEmpty
                ? 'Điểm đến an toàn'
                : _destCtrl.text.trim();
            _close((name: destName, lat: _destLat, lng: _destLng));
          },
          icon: const Icon(Icons.alt_route_rounded, size: 18),
          label: const Text('Bắt đầu'),
        ),
      ],
    );
  }
}

class _LookupTripCodeDialog extends StatefulWidget {
  const _LookupTripCodeDialog();

  @override
  State<_LookupTripCodeDialog> createState() => _LookupTripCodeDialogState();
}

class _LookupTripCodeDialogState extends State<_LookupTripCodeDialog> {
  late final TextEditingController _codeCtrl;
  String? _error;

  @override
  void initState() {
    super.initState();
    _codeCtrl = TextEditingController();
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    super.dispose();
  }

  void _close([String? code]) {
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop(code);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Theo dõi bằng mã 6 số'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Nhập mã 6 số do người thân chia sẻ. Ứng dụng chỉ gửi mã băm SHA-256 lên máy chủ.',
            style: TextStyle(fontSize: 12.5, color: Color(0xFF656681)),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _codeCtrl,
            keyboardType: TextInputType.number,
            maxLength: 6,
            decoration: const InputDecoration(
              labelText: 'Mã 6 chữ số',
              counterText: '',
              border: OutlineInputBorder(),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: const TextStyle(color: Colors.red, fontSize: 12),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(onPressed: () => _close(), child: const Text('Đóng')),
        FilledButton(
          onPressed: () {
            final code = _codeCtrl.text.trim();
            if (!RegExp(r'^\d{6}$').hasMatch(code)) {
              setState(() => _error = 'Vui lòng nhập đúng 6 chữ số.');
              return;
            }
            _close(code);
          },
          child: const Text('Xem hành trình'),
        ),
      ],
    );
  }
}
