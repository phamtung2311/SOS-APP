import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/data/models/geofence.dart';
import 'package:sos_safe_family/data/services/directions_service.dart';
import 'package:sos_safe_family/data/services/geofence_service.dart';
import 'package:sos_safe_family/presentation/widgets/direction_choice_modal.dart';
import 'package:sos_safe_family/presentation/widgets/journey_tracker_sheet.dart';
import 'package:sos_safe_family/presentation/widgets/member_zenly_card.dart';
import 'package:sos_safe_family/presentation/widgets/safe_zone_picker_sheet.dart';

const Key findMySheetKey = Key('find_my_draggable_sheet');
const Key findMyHandleKey = Key('find_my_handle');
const Key findMyTabMembersKey = Key('find_my_tab_members');
const Key findMyTabGeofencesKey = Key('find_my_tab_geofences');
const Key findMyTabJourneyKey = Key('find_my_tab_journey');

Key findMyMemberCardKey(String memberId) => Key('find_my_member_$memberId');
Key findMyMemberLocateKey(String memberId) => Key('find_my_locate_$memberId');
Key findMyMemberDirectionKey(String memberId) =>
    Key('find_my_direction_$memberId');
Key findMyMemberChatKey(String memberId) => Key('find_my_chat_$memberId');
Key findMyMemberCallKey(String memberId) => Key('find_my_call_$memberId');
Key findMyGeofenceTileKey(String fenceId) => Key('find_my_geofence_$fenceId');
Key findMyGeofenceSwitchKey(String fenceId) =>
    Key('find_my_geofence_switch_$fenceId');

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

  @override
  State<FindMyDraggableSheet> createState() => _FindMyDraggableSheetState();
}

class _FindMyDraggableSheetState extends State<FindMyDraggableSheet> {
  static const List<double> _snapSizes = <double>[0.14, 0.48, 0.88];

  int _selectedTab = 0; // 0: Người thân, 1: Vùng an toàn, 2: Hành trình
  DraggableScrollableController? _internalController;

  int? _activePointer;
  VelocityTracker? _velocityTracker;
  double? _dragStartSize;
  double _maxReachedSize = 0.14;
  double _minReachedSize = 0.88;
  bool _didDragSheet = false;
  Offset? _headerTapDownPos;

  DraggableScrollableController get _effectiveController =>
      widget.sheetController ??
      (_internalController ??= DraggableScrollableController());

  @override
  void didUpdateWidget(covariant FindMyDraggableSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.sheetController != null && _internalController != null) {
      _internalController!.dispose();
      _internalController = null;
    }
  }

  @override
  void dispose() {
    _internalController?.dispose();
    super.dispose();
  }

  static double _nearestSnap(double size) {
    double best = _snapSizes.first;
    for (final s in _snapSizes) {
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
  }) {
    final double delta = endSize - startSize;

    // 1. Vuốt có quán tính (velocityY < 0 là vuốt lên, velocityY > 0 là vuốt xuống)
    if (velocityY < -180.0) {
      if (velocityY < -1800.0) {
        return _snapSizes.last;
      }
      final double ref = math.max(startSize, endSize - 0.02) + 0.02;
      for (final s in _snapSizes) {
        if (s >= ref) return s;
      }
      return _snapSizes.last;
    }

    if (velocityY > 180.0) {
      if (velocityY > 1800.0) {
        return _snapSizes.first;
      }
      final double ref = math.min(startSize, endSize + 0.02) - 0.02;
      for (int i = _snapSizes.length - 1; i >= 0; i--) {
        if (_snapSizes[i] <= ref) return _snapSizes[i];
      }
      return _snapSizes.first;
    }

    // 2. Kéo chậm hoặc kéo chuột rồi dừng trước khi thả (velocityY ~ 0):
    // Dùng ngưỡng trễ theo hướng kéo để vuốt lên không bao giờ tự tụt ngược xuống.
    if (delta >= 0.04 && (maxReachedSize - endSize) < 0.04) {
      for (final s in _snapSizes) {
        if (s >= endSize - 0.01) return s;
      }
      return _snapSizes.last;
    }

    if (delta <= -0.04 && (endSize - minReachedSize) < 0.04) {
      for (int i = _snapSizes.length - 1; i >= 0; i--) {
        if (_snapSizes[i] <= endSize + 0.01) return _snapSizes[i];
      }
      return _snapSizes.first;
    }

    return _nearestSnap(endSize);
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

  void _handlePointerUp(PointerUpEvent event, ScrollController scrollController) {
    if (event.pointer != _activePointer) return;
    _velocityTracker?.addPosition(event.timeStamp, event.position);
    final double vy =
        _velocityTracker?.getVelocity().pixelsPerSecond.dy ?? 0.0;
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
          _effectiveController.size >= 0.875) {
        return;
      }
      final double endSize = _effectiveController.size;
      final double target = _resolveSnapTarget(
        startSize: startSize,
        endSize: endSize,
        maxReachedSize: maxReached,
        minReachedSize: minReached,
        velocityY: vy,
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
    final acceptedMembers =
        widget.members ??
        appState.familyMembers
            .where((m) => m.isAccepted && m.isSharing)
            .toList();
    final guardianZonesList = widget.appState.guardianSafeZones;
    final geofencesList = widget.geofences ?? appState.geofences;
    final totalZonesCount = geofencesList.length + guardianZonesList.length;

    return DraggableScrollableSheet(
      key: findMySheetKey,
      controller: _effectiveController,
      initialChildSize:
          widget.initialChildSize ?? (appState.isJourneyActive ? 0.48 : 0.14),
      minChildSize: 0.14,
      maxChildSize: 0.88,
      snap: true,
      snapSizes: _snapSizes,
      snapAnimationDuration: const Duration(milliseconds: 260),
      builder: (context, scrollController) {
        return RepaintBoundary(
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: _handlePointerDown,
            onPointerMove: _handlePointerMove,
            onPointerUp: (e) => _handlePointerUp(e, scrollController),
            onPointerCancel: _handlePointerCancel,
            child: Container(
              decoration: const BoxDecoration(
                color: Color(0xFAFFFFFF),
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(24),
                ),
                border: Border(
                  top: BorderSide(color: Color(0xFFE2E8F0), width: 1.0),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Color(0x1A000000),
                    blurRadius: 20,
                    offset: Offset(0, -4),
                  ),
                ],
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
                  scrollCacheExtent: const ScrollCacheExtent.pixels(600),
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 96),
                  children: [
                    // 1 & 2. Drag handle + Peek Header: dùng Listener thay vì GestureDetector
                    // để không tranh chấp GestureArena -> vuốt ăn ngay từ pixel đầu tiên (0px touch-slop).
                    Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: (e) => _headerTapDownPos = e.position,
                      onPointerUp: (e) {
                        final downPos = _headerTapDownPos;
                        _headerTapDownPos = null;
                        if (downPos == null || _didDragSheet) return;
                        if ((e.position - downPos).distance > 10.0) return;
                        final ctrl = _effectiveController;
                        if (!ctrl.isAttached) return;
                        final double nextSize = ctrl.size < 0.30
                            ? 0.48
                            : (ctrl.size < 0.70 ? 0.88 : 0.14);
                        ctrl.animateTo(
                          nextSize,
                          duration: const Duration(milliseconds: 260),
                          curve: Curves.easeOutCubic,
                        );
                      },
                      onPointerCancel: (_) => _headerTapDownPos = null,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Center(
                            child: Container(
                              key: findMyHandleKey,
                              width: 38,
                              height: 5,
                              margin: const EdgeInsets.only(top: 4, bottom: 8),
                              decoration: BoxDecoration(
                                color: Colors.grey.shade400,
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                          ),
                          _buildPeekHeader(acceptedMembers),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),

                    // 3. Segmented Tab Bar ("Người thân", "Vùng an toàn", "Hành trình")
                    _buildSegmentedTabs(
                      acceptedMembers.length,
                      totalZonesCount,
                      appState.isJourneyActive,
                    ),
                    const SizedBox(height: 12),

                    // 4. Nếu có hành trình đang kích hoạt -> Hero JourneyTrackerSheet
                    if (appState.isJourneyActive &&
                        appState.currentJourney != null) ...[
                      JourneyTrackerSheet(
                        journey: appState.currentJourney!,
                        onComplete: () => appState.completeJourney(),
                        onCancel: () => appState.cancelJourney(),
                      ),
                      const SizedBox(height: 12),
                    ],

                    // 5. Nội dung tab được chọn
                    if (_selectedTab == 0)
                      ..._buildMembersTab(acceptedMembers)
                    else if (_selectedTab == 1)
                      ..._buildGeofencesTab(geofencesList)
                    else
                      ..._buildJourneyTab(appState),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildPeekHeader(List<FamilyMemberItem> members) {
    final appState = widget.appState;
    final bool hasMock = members.any((m) => m.isMocked) || appState.isMockGps;
    final bool hasLowBattery = members.any(
      (m) => m.battery != null && m.battery! <= 20,
    );

    String statusLabel = 'Tất cả an toàn';
    Color statusColor = AppColors.emeraldGreen;
    IconData statusIcon = Icons.shield_rounded;

    if (appState.isJourneyActive) {
      statusLabel = 'Đang theo dõi lộ trình';
      statusColor = const Color(0xFF007AFF);
      statusIcon = Icons.directions_car_rounded;
    } else if (hasMock) {
      statusLabel = 'Cảnh báo Fake GPS';
      statusColor = const Color(0xFFEF4444);
      statusIcon = Icons.warning_amber_rounded;
    } else if (hasLowBattery) {
      statusLabel = 'Pin yếu';
      statusColor = const Color(0xFFF59E0B);
      statusIcon = Icons.battery_alert_rounded;
    }

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Vòng tròn gia đình',
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                  color: AppColors.textPrimary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                '${members.length} thành viên đang chia sẻ',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: statusColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: statusColor.withValues(alpha: 0.25),
                width: 1,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(statusIcon, size: 14, color: statusColor),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    statusLabel,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: statusColor,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSegmentedTabs(
    int memberCount,
    int geofenceCount,
    bool isJourneyActive,
  ) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          _buildTabItem(
            0,
            'Người thân ($memberCount)',
            Icons.people_alt_rounded,
            findMyTabMembersKey,
          ),
          _buildTabItem(
            1,
            'Vùng an toàn ($geofenceCount)',
            Icons.shield_rounded,
            findMyTabGeofencesKey,
          ),
          _buildTabItem(
            2,
            isJourneyActive ? 'Hành trình •' : 'Hành trình',
            Icons.route_rounded,
            findMyTabJourneyKey,
          ),
        ],
      ),
    );
  }

  Widget _buildTabItem(int index, String label, IconData icon, Key key) {
    final isSelected = _selectedTab == index;
    return Expanded(
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _selectedTab = index),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            boxShadow: isSelected
                ? const [
                    BoxShadow(
                      color: Color(0x0F000000),
                      blurRadius: 4,
                      offset: Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 15,
                color: isSelected
                    ? AppColors.accentBlue
                    : AppColors.textSecondary,
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                    color: isSelected
                        ? AppColors.accentBlue
                        : AppColors.textSecondary,
                  ),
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
        : const Color(0xFF64748B);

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
                statusZoneColor = const Color(0xFF2563EB);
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

    return Container(
      key: findMyMemberCardKey(member.id),
      margin: const EdgeInsets.symmetric(vertical: 5),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: isSelected ? AppColors.accentBlue : AppColors.borderLight,
          width: isSelected ? 1.8 : 1.0,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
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
                  CircleAvatar(
                    radius: 22,
                    backgroundColor: member.avatarColor,
                    backgroundImage:
                        (member.photoUrl != null && member.photoUrl!.isNotEmpty)
                        ? NetworkImage(member.photoUrl!)
                        : null,
                    child:
                        (member.photoUrl != null && member.photoUrl!.isNotEmpty)
                        ? null
                        : Text(
                            member.initial,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 16,
                            ),
                          ),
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
                        Flexible(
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
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            '(${member.relationLabel})',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF475569),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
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

          // Nút hành động nhanh (Định vị, Nhắn tin, Gọi thoại)
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 6,
              children: [
                if (member.location != null && member.isSharing) ...[
                  _buildActionPill(
                    key: findMyMemberLocateKey(member.id),
                    icon: Icons.my_location_rounded,
                    label: 'Định vị',
                    color: AppColors.emeraldGreen,
                    onTap: () => widget.onMemberLocate?.call(member),
                  ),
                  _buildActionPill(
                    key: findMyMemberDirectionKey(member.id),
                    icon: Icons.alt_route_rounded,
                    label: 'Chỉ đường',
                    color: const Color(0xFF2563EB),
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
                ],
                _buildActionPill(
                  key: findMyMemberChatKey(member.id),
                  icon: Icons.chat_bubble_rounded,
                  label: 'Chat E2EE',
                  color: AppColors.accentBlue,
                  onTap: () => widget.onMemberChat?.call(member),
                ),
                _buildActionPill(
                  key: findMyMemberCallKey(member.id),
                  icon: Icons.call_rounded,
                  label: 'Gọi thoại',
                  color: const Color(0xFF0068FF),
                  onTap: () => widget.onMemberCall?.call(member),
                ),
              ],
            ),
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
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: color),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11.5,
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

  Future<void> _openCreateOrEditSafeZone({Geofence? existingZone}) async {
    final appState = widget.appState;
    final accepted = appState.familyMembers
        .where((m) => m.isAccepted)
        .toList();
    if (accepted.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Vui lòng kết nối với ít nhất 1 người thân trong Danh bạ để thiết lập vùng an toàn.',
          ),
        ),
      );
      return;
    }

    final options = accepted
        .map(
          (m) => SafeZoneTargetOption(
            uid: m.id,
            name: '${m.displayName} (${m.relationLabel})',
            location: m.location,
          ),
        )
        .toList();

    final initialTargetUid = existingZone?.targetUid ?? options.first.uid;
    final matchedOpt = options.firstWhere(
      (o) => o.uid == initialTargetUid,
      orElse: () => options.first,
    );

    final picked = await showSafeZonePickerSheet(
      context: context,
      targetName: matchedOpt.name,
      initialTargetUid: matchedOpt.uid,
      targetOptions: existingZone == null ? options : null,
      initialCenter: existingZone?.center,
      targetMemberLocation: matchedOpt.location,
      myLocation: widget.myLocation ?? appState.currentLocation,
      initialName: existingZone?.name ?? '',
      initialZoneType: existingZone?.zoneType ?? 'home',
      initialRadiusKm: existingZone?.effectiveRadiusKm ?? 0.3,
    );

    if (picked == null || !mounted) return;
    final targetUid = picked.targetUid ?? matchedOpt.uid;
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
        zoneId: existingZone?.id,
        isActive: existingZone?.isEnabled ?? true,
      );
      if (!mounted) return;
      final radiusStr = picked.radiusKm < 1.0
          ? '${(picked.radiusKm * 1000).round()}m'
          : '${picked.radiusKm.toStringAsFixed(1)}km';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('✅ Đã lưu vùng an toàn "${picked.name}" ($radiusStr)'),
          backgroundColor: const Color(0xFF2E7D32),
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
          content: Text('⚠️ Không thể lưu vùng an toàn: $e'),
          backgroundColor: const Color(0xFFDC2626),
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
          padding: EdgeInsets.symmetric(vertical: 32),
          child: Center(
            child: Text(
              'Chưa thiết lập vùng an toàn nào.',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
            ),
          ),
        ),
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
              color: Color(0xFF007AFF),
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
                    color: const Color(0xFF007AFF).withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    z.zoneType == 'home'
                        ? Icons.home_rounded
                        : (z.zoneType == 'school'
                              ? Icons.school_rounded
                              : Icons.shield_rounded),
                    color: const Color(0xFF007AFF),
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
                      color: Color(0xFF007AFF),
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
                    onPressed: () => appState.deleteGuardianSafeZone(z.id),
                  ),
                  Switch.adaptive(
                    key: findMyGeofenceSwitchKey(z.id),
                    value: z.isEnabled,
                    onChanged: (v) =>
                        appState.toggleGuardianSafeZoneActive(z.id, v),
                    activeTrackColor: const Color(0xFF007AFF),
                  ),
                ] else
                  const Tooltip(
                    message: 'Vùng do Phụ huynh giám hộ quản lý',
                    child: Icon(
                      Icons.lock_outline_rounded,
                      size: 18,
                      color: Color(0xFF64748B),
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
                color: Color(0xFF64748B),
                letterSpacing: 0.4,
              ),
            ),
          ),
        );
      }
    }

    tiles.addAll(
      geofences.map((fence) {
        return Container(
          key: findMyGeofenceTileKey(fence.id),
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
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
                      (fence.isInside
                              ? AppColors.emeraldGreen
                              : const Color(0xFFFF9800))
                          .withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  fence.isInside ? Icons.shield_rounded : Icons.shield_outlined,
                  color: fence.isInside
                      ? AppColors.emeraldGreen
                      : const Color(0xFFEF6C00),
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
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
                          fontSize: 14.5,
                          color: AppColors.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Bán kính: ${fence.radiusMeters.round()}m • ${fence.isInside ? "Đang ở trong vùng" : "Ở ngoài vùng"}',
                        style: TextStyle(
                          fontSize: 12,
                          color: fence.isInside
                              ? AppColors.emeraldGreen
                              : AppColors.textSecondary,
                          fontWeight: fence.isInside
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
              Switch.adaptive(
                key: findMyGeofenceSwitchKey(fence.id),
                value: fence.isEnabled,
                onChanged: (_) => widget.appState.toggleGeofence(fence.id),
                activeTrackColor: AppColors.emeraldGreen,
              ),
            ],
          ),
        );
      }),
    );
    return tiles;
  }

  List<Widget> _buildJourneyTab(AppState appState) {
    if (appState.isJourneyActive && appState.currentJourney != null) {
      return [const SizedBox.shrink()];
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
          ],
        ),
      ),
    ];
  }
}
