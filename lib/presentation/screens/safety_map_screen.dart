import 'dart:async';

import 'package:sos_safe_family/core/backend_config.dart';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/core/theme/app_ui_kit.dart';
import 'package:sos_safe_family/data/models/ai_risk_assessment.dart';
import 'package:sos_safe_family/data/models/direction_route.dart';
import 'package:sos_safe_family/data/models/geofence.dart';
import 'package:sos_safe_family/data/models/journey_session.dart';
import 'package:sos_safe_family/data/services/directions_service.dart';
import 'package:sos_safe_family/data/services/geofence_service.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/trip_share_service.dart';
import 'package:sos_safe_family/presentation/screens/call_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_chat_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_alerts_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_management_screen.dart';
import 'package:sos_safe_family/presentation/screens/safety_timeline_screen.dart';
import 'package:sos_safe_family/presentation/widgets/ai_risk_badge.dart';
import 'package:sos_safe_family/presentation/widgets/bump_map_widgets.dart';
import 'package:sos_safe_family/presentation/widgets/direction_choice_modal.dart';
import 'package:sos_safe_family/presentation/widgets/find_my_draggable_sheet.dart';
import 'package:sos_safe_family/presentation/widgets/nickname_dialog.dart';
import 'package:sos_safe_family/presentation/widgets/safe_zone_picker_sheet.dart';

class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

/// Bí danh tương thích cho MapScreen theo tài liệu thiết kế.
typedef SafetyMapScreen = MapScreen;

class _MapScreenState extends State<MapScreen> {
  final MapController _mapController = MapController();
  final DraggableScrollableController _sheetController =
      DraggableScrollableController();
  String? _selectedMemberId;
  LatLng? _myLocation;
  bool _isLoadingLocation = false;
  bool _isMockGps = false;
  String? _dismissedAlertEventId;
  DirectionRoute? _lastFittedRoute;
  StreamSubscription<Position>? _positionStreamSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final appState = AppScope.read(context);
      if (appState.currentLocation != null && _myLocation == null) {
        setState(() {
          _myLocation = appState.currentLocation;
          _isMockGps = appState.isMockGps;
        });
      }
      appState.initSosListener();
      appState.initLocationListeners();
      _determinePosition();
      appState.refreshFamilyData();
    });
  }

  @override
  void dispose() {
    _positionStreamSub?.cancel();
    _sheetController.dispose();
    super.dispose();
  }

  Future<void> _determinePosition() async {
    setState(() => _isLoadingLocation = true);
    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Row(
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    color: Colors.amber,
                    size: 18,
                  ),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text('Vui lòng bật định vị GPS trên điện thoại'),
                  ),
                ],
              ),
            ),
          );
        }
        setState(() => _isLoadingLocation = false);
        return;
      }

      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Row(
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      color: Colors.amber,
                      size: 18,
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Ứng dụng cần quyền GPS để xác định vị trí của bạn',
                      ),
                    ),
                  ],
                ),
              ),
            );
          }
          setState(() => _isLoadingLocation = false);
          return;
        }
      }

      if (permission == LocationPermission.deniedForever) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Row(
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    color: Colors.amber,
                    size: 18,
                  ),
                  SizedBox(width: 8),
                  Expanded(child: Text('Quyền vị trí bị chặn trong Cài đặt')),
                ],
              ),
            ),
          );
        }
        setState(() => _isLoadingLocation = false);
        return;
      }

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );

      final userLoc = LatLng(position.latitude, position.longitude);
      if (mounted) {
        setState(() {
          _myLocation = userLoc;
          _isMockGps = position.isMocked;
          _isLoadingLocation = false;
        });
        // Đẩy vị trí vào AppState để đánh giá vùng an toàn + trạng thái SOS.
        AppScope.read(context).updatePosition(position);
        _mapController.move(userLoc, 16.0);
      }

      // Đăng ký stream vị trí thời gian thực (distanceFilter ~10m)
      _positionStreamSub?.cancel();
      _positionStreamSub =
          Geolocator.getPositionStream(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              distanceFilter: 10,
            ),
          ).listen(
            (pos) {
              if (!mounted) return;
              setState(() {
                _myLocation = LatLng(pos.latitude, pos.longitude);
                _isMockGps = pos.isMocked;
              });
              AppScope.read(context).updatePosition(pos);
            },
            onError: (err) {
              debugPrint('[MapScreen] Position stream error: $err');
            },
          );
    } catch (e) {
      if (mounted) {
        setState(() => _isLoadingLocation = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Chưa lấy được vị trí. Hãy kiểm tra GPS và quyền định vị.',
            ),
          ),
        );
      }
    }
  }

  /// Chọn một thành viên theo kiểu Bump: bay tới vị trí của họ và hiện thẻ
  /// thông tin nổi, không kéo sheet danh sách lên che bản đồ.
  void _selectMember(FamilyMemberItem member) {
    if (member.location != null) {
      _mapController.move(member.location!, 16.5);
    }
    setState(() => _selectedMemberId = member.id);
    final appState = AppScope.read(context);
    if (member.id.isNotEmpty && member.id != appState.currentUserUid) {
      unawaited(appState.recordLocationView(member.id, accessType: 'map_view'));
    }
  }

  void _openMemberChat(FamilyMemberItem member) {
    // Cả nhà dùng chung một nhóm chat gia đình.
    final appState = AppScope.read(context);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => FamilyChatScreen.familyGroup(
          familyId: appState.myFamily?.id,
          familyName: appState.myFamily?.name,
        ),
      ),
    );
  }

  void _showMemberBottomSheet(FamilyMemberItem member) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (context) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 42,
              height: 5,
              decoration: BoxDecoration(
                color: const Color(0xFFE0E0E0),
                borderRadius: BorderRadius.circular(100),
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Builder(
                  builder: (context) {
                    final resolvedPhoto = BackendConfig.resolvePhotoUrl(
                      member.photoUrl,
                    );
                    final hasPhoto = resolvedPhoto.isNotEmpty;
                    return CircleAvatar(
                      radius: 28,
                      backgroundColor: member.avatarColor,
                      foregroundColor: Colors.white,
                      backgroundImage:
                          hasPhoto ? NetworkImage(resolvedPhoto) : null,
                      onBackgroundImageError: hasPhoto ? (e, s) {} : null,
                      child:
                          hasPhoto
                              ? null
                              : Text(
                                member.initial,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 22,
                                ),
                              ),
                    );
                  },
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        member.displayName,
                        style: Theme.of(context).textTheme.titleLarge
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                      if (member.nickname != null &&
                          member.nickname!.trim().isNotEmpty)
                        Text(
                          '(Tên thật: ${member.name})',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: Color(0xFF757575),
                          ),
                        ),
                      Text(
                        member.relation,
                        style: TextStyle(color: Colors.grey.shade600),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            _InfoRow(
              label: 'Biệt danh',
              value:
                  (member.nickname != null &&
                      member.nickname!.trim().isNotEmpty)
                  ? member.nickname!.trim()
                  : 'Chưa đặt',
              suffix: IconButton(
                tooltip:
                    (member.nickname != null &&
                        member.nickname!.trim().isNotEmpty)
                    ? 'Đổi biệt danh'
                    : 'Đặt biệt danh',
                icon: const Icon(
                  Icons.edit_outlined,
                  size: 19,
                  color: AppColors.accentBlue,
                ),
                onPressed: () => _showNicknameDialog(member),
              ),
            ),
            _InfoRow(
              label: 'Pin',
              value: member.battery != null ? '${member.battery}%' : '—',
            ),
            _InfoRow(
              label: 'Vị trí',
              value: member.location != null
                  ? '${member.location!.latitude.toStringAsFixed(4)}, ${member.location!.longitude.toStringAsFixed(4)}'
                  : 'Chưa có dữ liệu vị trí',
            ),
            _InfoRow(
              label: 'Cập nhật',
              value: member.lastUpdated ?? 'Chưa có dữ liệu',
            ),
            _InfoRow(
              label: 'Xác thực GPS',
              value: member.isMocked
                  ? 'Phát hiện Fake GPS / Mock Location'
                  : 'GPS thực tế (Hợp lệ)',
              valueIcon: member.isMocked
                  ? Icons.warning_amber_rounded
                  : Icons.check_circle_rounded,
              valueIconColor: member.isMocked
                  ? const Color(0xFFD97706)
                  : AppColors.safeGreen,
            ),
            _InfoRow(
              label: 'Trạng thái',
              value: member.isAccepted
                  ? 'Đã kết nối bảo mật'
                  : 'Đang chờ phê duyệt',
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () {
                  Navigator.of(context).pop();
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => FamilyChatScreen(
                        memberName: member.displayName,
                        peerEmail: member.email,
                        memberId: member.id,
                        peerPhotoUrl: member.photoUrl,
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.chat_bubble_outline, size: 18),
                label: const Text('Nhắn tin bảo mật E2EE'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.accentBlue,
                  side: const BorderSide(color: AppColors.accentBlue),
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () {
                  Navigator.of(context).pop();
                  _handleMemberDirection(member, AppScope.read(context));
                },
                icon: const Icon(Icons.alt_route_rounded, size: 18),
                label: const Text('Chỉ đường tới vị trí'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.accentBlue,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _handleMemberDirection(FamilyMemberItem member, AppState appState) {
    if (member.location == null || !member.isSharing) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            !member.isSharing
                ? '${member.displayName} đang tạm dừng chia sẻ vị trí'
                : '${member.displayName} chưa có dữ liệu vị trí',
          ),
        ),
      );
      return;
    }

    showDirectionChoiceModal(
      context: context,
      member: member,
      myLocation: _myLocation ?? appState.currentLocation,
      onInAppDirections: () async {
        final myLoc = _myLocation ?? appState.currentLocation;
        if (myLoc == null) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Vui lòng bật quyền truy cập vị trí để chỉ đường'),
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
        appState.setDirectionRoute(route);
        if (route.points.length >= 2) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            _mapController.fitCamera(
              CameraFit.bounds(
                bounds: LatLngBounds.fromPoints(route.points),
                padding: const EdgeInsets.all(48),
              ),
            );
          });
        }
      },
      onGoogleMapsDirections: () {
        final directionsService = DirectionsService();
        directionsService.openGoogleMaps(
          destination: member.location!,
          origin: _myLocation ?? appState.currentLocation,
          label: member.displayName,
        );
      },
    );
  }

  /// Mở dialog đặt/đổi/xóa biệt danh cho một thành viên (ghim vị trí "Bản đồ"
  /// và card "Vòng tròn"). Dùng cùng widget [showMemberNicknameDialog] với
  /// AppBar của phòng Chat.
  void _showNicknameDialog(FamilyMemberItem member) {
    if (!mounted) return;
    showMemberNicknameDialog(context, AppScope.read(context), member);
  }

  void _showMyLocationBottomSheet() {
    if (_myLocation == null) return;
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (context) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 42,
              height: 5,
              decoration: BoxDecoration(
                color: const Color(0xFFE0E0E0),
                borderRadius: BorderRadius.circular(100),
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                const CircleAvatar(
                  radius: 28,
                  backgroundColor: AppColors.accentBlue,
                  foregroundColor: Colors.white,
                  child: Icon(Icons.person, size: 30),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Vị trí của bạn (Chính chủ)',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 18,
                        ),
                      ),
                      Text(
                        AppScope.read(context).isMyLocationSharingEnabled
                            ? 'Đang chia sẻ trong vòng tròn'
                            : 'Đã tạm dừng chia sẻ vị trí',
                        style: TextStyle(
                          color:
                              AppScope.read(context).isMyLocationSharingEnabled
                              ? Colors.grey
                              : Colors.orange,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            _InfoRow(
              label: 'Tọa độ GPS',
              value:
                  '${_myLocation!.latitude.toStringAsFixed(5)}, ${_myLocation!.longitude.toStringAsFixed(5)}',
            ),
            _InfoRow(
              label: 'Xác thực GPS',
              value: _isMockGps ? 'Phát hiện Fake GPS' : 'GPS thực tế (Hợp lệ)',
              valueIcon: _isMockGps
                  ? Icons.warning_amber_rounded
                  : Icons.check_circle_rounded,
              valueIconColor: _isMockGps
                  ? const Color(0xFFD97706)
                  : AppColors.safeGreen,
            ),
            _InfoRow(label: 'Bảo mật E2EE', value: 'Khóa AES-256 đã kích hoạt'),
          ],
        ),
      ),
    );
  }

  /// BottomSheet liệt kê các vùng an toàn kèm trạng thái vào/ra vùng.
  void _showGeofenceListSheet(BuildContext context, AppState appState) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) => AnimatedBuilder(
        animation: appState,
        builder: (context, _) {
          final List<Geofence> fences = appState.geofences;
          final List<Geofence> guardianZones = appState.guardianSafeZones;
          final myUid = appState.currentUserUid;
          return SafeArea(
            child: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 42,
                        height: 5,
                        decoration: BoxDecoration(
                          color: const Color(0xFFE0E0E0),
                          borderRadius: BorderRadius.circular(100),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Vùng an toàn',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 18,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Khoảng cách tính bằng công thức Haversine (bề mặt cầu kinh độ)',
                      style: TextStyle(color: Colors.grey, fontSize: 12),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        icon: const Icon(Icons.add_location_alt_rounded),
                        label: const Text('Thiết lập vùng an toàn mới'),
                        onPressed: () async {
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
                          final picked = await showSafeZonePickerSheet(
                            context: sheetContext,
                            targetName: options.first.name,
                            initialTargetUid: options.first.uid,
                            targetOptions: options,
                            targetMemberLocation: options.first.location,
                            myLocation: _myLocation ?? appState.currentLocation,
                          );
                          if (picked == null || !mounted) return;
                          final targetUid =
                              picked.targetUid ?? options.first.uid;
                          final member = appState.findMemberById(targetUid);
                          try {
                            if (member != null && !member.isGuardian) {
                              await appState.updateMemberRelationSettings(
                                memberUid: member.id,
                                relation: member.relation.isNotEmpty
                                    ? member.relation
                                    : 'Người thân',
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
                            );
                            if (mounted) {
                              _mapController.move(picked.center, 16.0);
                            }
                          } catch (e) {
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Row(
                                  children: [
                                    const Icon(
                                      Icons.warning_amber_rounded,
                                      color: Colors.amber,
                                      size: 18,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Không thể lưu vùng an toàn: $e',
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }
                        },
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (guardianZones.isNotEmpty) ...[
                      const Text(
                        'Vùng an toàn Giám hộ (Nhà, Trường học...)',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                          color: AppColors.accentBlue,
                        ),
                      ),
                      const SizedBox(height: 6),
                      ...guardianZones.map((zone) {
                        final isOwner = zone.guardianUid == myUid;
                        return _GeofenceTile(
                          fence: zone,
                          distanceMeters: _myLocation == null
                              ? null
                              : GeofenceService.distanceToFence(
                                  _myLocation!,
                                  zone,
                                ),
                          onToggle: isOwner
                              ? () => appState.toggleGuardianSafeZoneActive(
                                  zone.id,
                                  !zone.isEnabled,
                                )
                              : () {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Row(
                                        children: [
                                          Icon(
                                            Icons.lock_rounded,
                                            color: Colors.white,
                                            size: 18,
                                          ),
                                          SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              'Vùng an toàn do Phụ huynh giám hộ quản lý',
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                        );
                      }),
                      const Divider(height: 20),
                    ],
                    if (fences.isEmpty && guardianZones.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 20),
                        child: Text('Chưa có vùng an toàn nào.'),
                      )
                    else
                      ...fences.map(
                        (fence) => _GeofenceTile(
                          fence: fence,
                          distanceMeters: _myLocation == null
                              ? null
                              : GeofenceService.distanceToFence(
                                  _myLocation!,
                                  fence,
                                ),
                          onToggle: () => appState.toggleGeofence(fence.id),
                          onEdit: () async {
                            final picked = await showSafeZonePickerSheet(
                              context: sheetContext,
                              targetName: 'Cá nhân (Thiết bị này)',
                              initialCenter: fence.center,
                              myLocation:
                                  _myLocation ?? appState.currentLocation,
                              initialName: fence.name,
                              initialZoneType: fence.zoneType,
                              initialRadiusKm: fence.effectiveRadiusKm,
                              initialMaxOutsideMinutes: fence.maxOutsideMinutes,
                            );
                            if (picked == null || !mounted) return;
                            appState.updateGeofence(
                              fence.copyWith(
                                name: picked.name,
                                zoneType: picked.zoneType,
                                centerLatitude: picked.center.latitude,
                                centerLongitude: picked.center.longitude,
                                radiusMeters: picked.radiusKm * 1000.0,
                                radiusKm: picked.radiusKm,
                                maxOutsideMinutes: picked.maxOutsideMinutes,
                              ),
                            );
                            _mapController.move(picked.center, 16.0);
                          },
                          onDelete: () async {
                            final ok = await showDialog<bool>(
                              context: sheetContext,
                              builder: (ctx) => AlertDialog(
                                title: const Text('Xóa vùng an toàn?'),
                                content: Text(
                                  'Bạn có chắc muốn xóa vùng an toàn "${fence.name}"?',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.of(ctx).pop(false),
                                    child: const Text('Hủy'),
                                  ),
                                  FilledButton(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: const Color(0xFFDC2626),
                                    ),
                                    onPressed: () =>
                                        Navigator.of(ctx).pop(true),
                                    child: const Text('Xóa'),
                                  ),
                                ],
                              ),
                            );
                            if (ok == true) {
                              appState.deleteGeofence(fence.id);
                            }
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _fitAllFamilyMembers(AppState appState) {
    final points = <LatLng>[
      ?_myLocation,
      ...appState.familyMembers
          .where((m) => m.isAccepted && m.isSharing && m.location != null)
          .map((m) => m.location!),
    ];
    if (points.isEmpty) {
      _determinePosition();
      return;
    }
    if (points.length == 1) {
      _mapController.move(points.first, 16.0);
      return;
    }
    _mapController.fitCamera(
      CameraFit.bounds(
        bounds: LatLngBounds.fromPoints(points),
        padding: const EdgeInsets.fromLTRB(48, 80, 48, 220),
      ),
    );
  }

  /// Hiển thị hộp thoại chia sẻ hành trình bằng mã số 6 chữ số có thời hạn (60 phút).
  Future<void> _showTripShareDialog(BuildContext context) async {
    final appState = AppScope.read(context);
    final lookupCode = await showDialog<String>(
      context: context,
      builder: (_) => TripShareDialog(appState: appState),
    );
    if (lookupCode == null || !mounted) return;
    try {
      final session = await appState.lookupSharedJourneyByCode(lookupCode);
      if (!mounted) return;
      if (session == null) {
        ScaffoldMessenger.of(this.context).showSnackBar(
          const SnackBar(
            content: Text('Không tìm thấy hoặc mã đã hết hạn.'),
            backgroundColor: Color(0xFFDC2626),
          ),
        );
        return;
      }
      ScaffoldMessenger.of(this.context).showSnackBar(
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
                child: Text('Đang xem hành trình: ${session.destinationName}'),
              ),
            ],
          ),
          backgroundColor: AppColors.safeGreen,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(this.context).showSnackBar(
        SnackBar(
          content: Text('Lỗi tra cứu: $e'),
          backgroundColor: const Color(0xFFDC2626),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppState appState = AppScope.read(context);
    return AnimatedBuilder(
      animation: appState,
      builder: (context, _) => _buildScaffold(context, appState),
    );
  }

  Widget _buildScaffold(BuildContext context, AppState appState) {
    // Banner cảnh báo gia đình cho phụ huynh (con ra khỏi vùng/mất tín hiệu).
    final familyAlertBanner =
        appState.lastFamilyAlertBanner ??
        (appState.isFamilyParentAccount &&
                appState.latestFamilyAlert != null &&
                !appState.latestFamilyAlert!.isReadBy(appState.currentUserUid)
            ? appState.latestFamilyAlert
            : null);
    // 1. Focus Handling: chỉ đưa camera bản đồ tới vị trí người đó, KHÔNG tự bung khung chi tiết
    // (chỉ hiện khung thành viên khi người dùng chạm trực tiếp vào ô tròn avatar trên bản đồ).
    final focused = appState.focusedLocation;
    if (focused != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _mapController.move(focused, 16.5);
        appState.clearFocusedLocation();
      });
    }

    // 2. Active Direction Route Auto-Fit
    if (appState.activeDirectionRoute != null &&
        appState.activeDirectionRoute != _lastFittedRoute) {
      final route = appState.activeDirectionRoute!;
      _lastFittedRoute = route;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || route.points.isEmpty) return;
        _mapController.fitCamera(
          CameraFit.bounds(
            bounds: LatLngBounds.fromPoints(route.points),
            padding: const EdgeInsets.fromLTRB(56, 120, 56, 220),
          ),
        );
      });
    }

    // 3. Sync targetMemberId
    final targetMemberId =
        appState.activeDirectionRoute?.targetMemberId ??
        appState.isolatedMapMemberId;
    if (targetMemberId != null && _selectedMemberId != targetMemberId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _selectedMemberId = targetMemberId);
      });
    }

    return Scaffold(
      extendBodyBehindAppBar: true,
      body: Stack(
        children: [
          RepaintBoundary(
            child: FlutterMap(
              mapController: _mapController,
              options: MapOptions(
                initialCenter: _myLocation ?? const LatLng(21.0285, 105.8542),
                initialZoom: 15.0,
                onTap: (tapPosition, point) {
                  if (_sheetController.isAttached &&
                      _sheetController.size > 0.45) {
                    _sheetController.animateTo(
                      0.32,
                      duration: const Duration(milliseconds: 280),
                      curve: Curves.easeOutCubic,
                    );
                  }
                  if (_selectedMemberId != null) {
                    setState(() => _selectedMemberId = null);
                  }
                },
              ),
              children: [
                // Nền bản đồ tiếng Việt sắc nét; chế độ tối chuyển sang xanh đêm dịu mắt.
                TileLayer(
                  urlTemplate: 'https://mt{s}.google.com/vt/lyrs=m&hl=vi&x={x}&y={y}&z={z}',
                  subdomains: const ['0', '1', '2', '3'],
                  userAgentPackageName: 'vn.atbm.sos.sos_safe_family',
                  tileBuilder: Theme.of(context).brightness == Brightness.dark
                      ? (context, tileWidget, tile) => ColorFiltered(
                          colorFilter: const ColorFilter.matrix(<double>[
                            -0.258,
                            -0.507,
                            -0.095,
                            0,
                            230,
                            -0.255,
                            -0.502,
                            -0.093,
                            0,
                            238,
                            -0.234,
                            -0.460,
                            -0.086,
                            0,
                            248,
                            0,
                            0,
                            0,
                            1,
                            0,
                          ]),
                          child: tileWidget,
                        )
                      : null,
                ),
                // Vùng an toàn (geofence) — chỉ vẽ đường viền bán kính tính bằng mét,
                // nền trong suốt để bản đồ luôn sáng trắng rõ ràng khi phóng to bên trong.
                CircleLayer(
                  circles: [
                    if (appState.activeDirectionRoute == null) ...[
                      for (final Geofence fence in appState.geofences)
                        if (fence.isEnabled)
                          CircleMarker(
                            point: fence.center,
                            radius: fence.radiusMeters,
                            useRadiusInMeter: true,
                            color: Colors.transparent,
                            borderColor: fence.isInside
                                ? const Color(0xFF2E7D32)
                                : const Color(0xFFEF6C00),
                            borderStrokeWidth: 2.5,
                          ),
                      for (final Geofence gz in appState.guardianSafeZones)
                        if (gz.isEnabled)
                          CircleMarker(
                            point: gz.center,
                            radius: gz.effectiveRadiusMeters,
                            useRadiusInMeter: true,
                            color: Colors.transparent,
                            borderColor: AppColors.accentBlue,
                            borderStrokeWidth: 2.5,
                          ),
                    ],
                  ],
                ),
                // Tuyến đường chia sẻ hành trình thời gian thực (bản thân & người thân)
                if (appState.currentJourney != null &&
                    appState.currentJourney!.waypoints.length >= 2)
                  PolylineLayer(
                    polylines: [
                      Polyline(
                        points: appState.currentJourney!.waypoints
                            .map((w) => LatLng(w.latitude, w.longitude))
                            .toList(),
                        strokeWidth: 4.5,
                        color:
                            appState.currentJourney!.status ==
                                JourneyStatus.deviated
                            ? const Color(0xFFEF4444)
                            : AppColors.accentBlue,
                        borderStrokeWidth: 2.0,
                        borderColor: Colors.white,
                        strokeCap: StrokeCap.round,
                        strokeJoin: StrokeJoin.round,
                      ),
                    ],
                  ),
                if (appState.activePartnerJourney != null &&
                    appState.activePartnerJourney!.waypoints.length >= 2)
                  PolylineLayer(
                    polylines: [
                      Polyline(
                        points: appState.activePartnerJourney!.waypoints
                            .map((w) => LatLng(w.latitude, w.longitude))
                            .toList(),
                        strokeWidth: 4.0,
                        color:
                            appState.activePartnerJourney!.status ==
                                JourneyStatus.deviated
                            ? const Color(0xFFDC2626)
                            : const Color(0xFF7C3AED),
                        borderStrokeWidth: 2.0,
                        borderColor: Colors.white,
                        strokeCap: StrokeCap.round,
                        strokeJoin: StrokeJoin.round,
                      ),
                    ],
                  ),
                // Tuyến đường chỉ đường tới người thân
                if (appState.activeDirectionRoute != null &&
                    appState.activeDirectionRoute!.points.isNotEmpty)
                  PolylineLayer(
                    polylines: [
                      Polyline(
                        points: appState.activeDirectionRoute!.points,
                        strokeWidth: 5.0,
                        color: AppColors.accentBlue,
                        borderStrokeWidth: 2.0,
                        borderColor: Colors.white,
                        strokeCap: StrokeCap.round,
                        strokeJoin: StrokeJoin.round,
                      ),
                    ],
                  ),
                MarkerLayer(
                  markers: [
                    // Chỉ hiển thị thành viên ĐÃ ĐƯỢC CHẤP THUẬN & có dữ liệu vị trí thực tế
                    // Nếu đang ở chế độ Isolated/Navigation (targetMemberId != null), chỉ hiện đúng người đó
                    ...appState.familyMembers
                        .where(
                          (m) =>
                              m.isAccepted &&
                              m.isSharing &&
                              m.location != null &&
                              (targetMemberId == null ||
                                  m.id == targetMemberId),
                        )
                        .map((member) {
                          final bool isSelected =
                              _selectedMemberId == member.id;
                          return Marker(
                            point: member.location!,
                            width: 170,
                            height: 132,
                            alignment: const Alignment(0, -0.35),
                            child: GestureDetector(
                              onTap: () => _selectMember(member),
                              onLongPress: () => _showMemberBottomSheet(member),
                              child: BumpMemberMarker(
                                member: member,
                                selected: isSelected,
                              ),
                            ),
                          );
                        }),
                    // Ghim vị trí của chính người dùng.
                    if (_myLocation != null)
                      Marker(
                        point: _myLocation!,
                        width: 84,
                        height: 104,
                        alignment: const Alignment(0, -0.40),
                        child: GestureDetector(
                          onTap: _showMyLocationBottomSheet,
                          child: BumpOwnMarker(
                            isGhost: appState.isGhostMode,
                            photoUrl: appState.userProfile?.photoUrl,
                            initial:
                                (appState.userProfile?.displayName
                                        .trim()
                                        .isNotEmpty ??
                                    false)
                                ? appState.userProfile!.displayName
                                      .trim()[0]
                                      .toUpperCase()
                                : null,
                          ),
                        ),
                      ),
                    // Vùng an toàn giám hộ (Nhà, Trường học...)
                    for (final Geofence gz in appState.guardianSafeZones)
                      if (gz.isEnabled)
                        Marker(
                          point: gz.center,
                          width: 120,
                          height: 46,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.accentBlue,
                                  borderRadius: BorderRadius.circular(8),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Colors.black26,
                                      blurRadius: 3,
                                    ),
                                  ],
                                ),
                                child: Text(
                                  '${gz.name}${appState.findMemberById(gz.targetUid ?? '') == null ? '' : ' • ${appState.findMemberById(gz.targetUid ?? '')!.displayName}'} (${gz.effectiveRadiusMeters < 1000 ? '${gz.effectiveRadiusMeters.round()}m' : '${gz.effectiveRadiusKm.toStringAsFixed(1)}km'})',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              Icon(
                                gz.zoneType == 'home'
                                    ? Icons.home_rounded
                                    : (gz.zoneType == 'school'
                                          ? Icons.school_rounded
                                          : Icons.shield_rounded),
                                color: AppColors.accentBlue,
                                size: 20,
                              ),
                            ],
                          ),
                        ),
                    // Điểm đến của hành trình (Destination Marker)
                    if (appState.currentJourney != null)
                      Marker(
                        point: appState.currentJourney!.destinationLatLng,
                        width: 60,
                        height: 50,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.red.shade700,
                                borderRadius: BorderRadius.circular(4),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Colors.black26,
                                    blurRadius: 3,
                                  ),
                                ],
                              ),
                              child: Text(
                                appState.currentJourney!.destinationName,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const Icon(
                              Icons.location_on,
                              color: Color(0xFFEA4335),
                              size: 28,
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          // Thanh trên tối giản "Ngọn đèn nhà": chỉ 1 thẻ trạng thái + 1 nút chuông.
          if (appState.activeDirectionRoute == null)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                  child: Builder(
                    builder: (context) {
                      final palette = AppPalette.of(context);
                      final sharingMembers = appState.familyMembers
                          .where((m) => m.isAccepted && m.isSharing)
                          .toList();
                      final bool hasFamily = appState.hasFamily;
                      final bool hasAlert =
                          appState.isSosActive ||
                          (appState.lastGeofenceAlert?.isExit ?? false) ||
                          familyAlertBanner != null;

                      late final IconData statusIcon;
                      late final Color statusFg;
                      late final Color statusBg;
                      late final String titleText;
                      late final String subtitleText;

                      if (appState.isSosActive) {
                        statusIcon = Icons.sos_rounded;
                        statusFg = AppColors.danger;
                        statusBg = palette.dangerBg;
                        titleText = 'Đang có cảnh báo SOS';
                        subtitleText = 'Chạm để xem vị trí khẩn cấp';
                      } else if (!hasFamily) {
                        statusIcon = Icons.add_home_outlined;
                        statusFg = palette.goldText;
                        statusBg = palette.goldBg;
                        titleText = 'Chưa có nhà';
                        subtitleText = _myLocation == null
                            ? 'Đang lấy vị trí GPS...'
                            : (_isMockGps ? 'GPS giả lập' : 'GPS đã sẵn sàng');
                      } else if (hasAlert) {
                        statusIcon = Icons.warning_amber_rounded;
                        statusFg = AppColors.danger;
                        statusBg = palette.dangerBg;
                        titleText = 'Gia đình cần chú ý';
                        subtitleText = sharingMembers.isEmpty
                            ? 'Có cảnh báo mới'
                            : '${sharingMembers.length} người đang chia sẻ';
                      } else if (_isMockGps) {
                        statusIcon = Icons.warning_amber_rounded;
                        statusFg = palette.goldText;
                        statusBg = palette.goldBg;
                        titleText = sharingMembers.isEmpty
                            ? 'Nhà của bạn'
                            : '${sharingMembers.length} người thân';
                        subtitleText = 'Phát hiện GPS giả lập';
                      } else {
                        statusIcon = Icons.verified_user_rounded;
                        statusFg = palette.safe;
                        statusBg = palette.safeBg;
                        titleText = sharingMembers.isEmpty
                            ? 'Nhà của bạn'
                            : '${sharingMembers.length} người thân • An toàn';
                        subtitleText = _myLocation == null
                            ? 'Đang lấy vị trí GPS...'
                            : 'GPS xác thực';
                      }

                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: GestureDetector(
                              key: const Key('map_status_card'),
                              onTap: hasFamily
                                  ? () {
                                      appState.exitIsolatedMapMode();
                                      _fitAllFamilyMembers(appState);
                                    }
                                  : null,
                              child: BumpGlass(
                                radius: 18,
                                alpha: 0.98,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 10,
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 38,
                                        height: 38,
                                        decoration: BoxDecoration(
                                          color: statusBg,
                                          borderRadius: BorderRadius.circular(
                                            13,
                                          ),
                                        ),
                                        child: Icon(
                                          statusIcon,
                                          size: 20,
                                          color: statusFg,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              titleText,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w800,
                                                color: palette.textPrimary,
                                                height: 1.2,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              subtitleText,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w500,
                                                color: palette.textSecondary,
                                                height: 1.2,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          _BumpGlassCircleButton(
                            key: const Key('map_bell_btn'),
                            icon: Icons.notifications_active_outlined,
                            tooltip: 'Thông báo & Nhật ký',
                            showDot: appState.auditLogs.isNotEmpty || hasAlert,
                            dotColor: hasAlert
                                ? AppColors.danger
                                : AppColors.lanternGold,
                            onTap: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => const AuditLogScreen(),
                                ),
                              );
                            },
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          // Banner cảnh báo Con cái rời vùng an toàn (E2EE)
          if (appState.lastGeofenceAlert != null &&
              appState.lastGeofenceAlert!.isExit &&
              appState.lastGeofenceAlert!.eventId != _dismissedAlertEventId)
            Positioned(
              top: 152,
              left: 16,
              right: 16,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFFCA5A5)),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black12,
                      blurRadius: 8,
                      offset: Offset(0, 3),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.warning_rounded,
                      color: Color(0xFFDC2626),
                      size: 22,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${appState.lastGeofenceAlert!.senderName} đã rời vùng "${appState.lastGeofenceAlert!.fenceName}"',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                              color: Color(0xFF991B1B),
                            ),
                          ),
                          if (appState.lastGeofenceAlert!.distanceKm != null)
                            Text(
                              'Hiện cách ${appState.lastGeofenceAlert!.distanceKm!.toStringAsFixed(1)} km',
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: Color(0xFFB91C1C),
                              ),
                            ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        final a = appState.lastGeofenceAlert!;
                        if (a.lat != 0 || a.lng != 0) {
                          _mapController.move(LatLng(a.lat, a.lng), 15.5);
                        }
                      },
                      child: const Text(
                        'Xem',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(
                        Icons.close,
                        size: 18,
                        color: Color(0xFF991B1B),
                      ),
                      onPressed: () {
                        setState(
                          () => _dismissedAlertEventId =
                              appState.lastGeofenceAlert!.eventId,
                        );
                        appState.dismissGeofenceAlert();
                      },
                    ),
                  ],
                ),
              ),
            ),
          // Trên bản đồ chỉ giữ duy nhất nút "Về vị trí của tôi" ở góc phải (toàn bộ công cụ khác đã gom vào bảng "Công cụ an toàn" kéo từ dưới lên).
          if (!(MediaQuery.sizeOf(context).height < 640 &&
              (appState.activeDirectionRoute != null ||
                  (targetMemberId != null &&
                      targetMemberId != appState.currentUserUid))))
            Positioned(
              bottom: () {
                final dockClearance =
                    MediaQuery.viewPaddingOf(context).bottom + 104.0;
                if (appState.activeDirectionRoute != null) return 332.0;
                if (targetMemberId != null &&
                    targetMemberId != appState.currentUserUid) {
                  return 270.0;
                }
                if (_selectedMemberId != null) return 284.0;
                final textScale = MediaQuery.textScalerOf(context).scale(1.0);
                final hasFamily =
                    appState.hasFamily ||
                    appState.familyMembers.any(
                      (m) => m.isAccepted && m.isSharing,
                    );
                final baseCardHeight = hasFamily ? 268.0 : 168.0;
                final scaledCardHeight =
                    baseCardHeight + ((textScale - 1.0).clamp(0.0, 0.5) * 76.0);
                return dockClearance + scaledCardHeight + 12.0;
              }(),
              right: 14,
              child: Builder(
                builder: (context) {
                  final palette = AppPalette.of(context);
                  return Tooltip(
                    message: 'Về vị trí của tôi',
                    child: GestureDetector(
                      key: const Key('recenter_gps_btn'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () async {
                        await _determinePosition();
                        await appState.refreshLocationsNow();
                      },
                      child: BumpGlass(
                        radius: 999,
                        alpha: 0.96,
                        child: SizedBox(
                          width: 50,
                          height: 50,
                          child: Center(
                            child: _isLoadingLocation
                                ? SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.5,
                                      color: palette.isDark
                                          ? AppColors.lanternGold
                                          : AppColors.nightBlue,
                                    ),
                                  )
                                : Icon(
                                    Icons.my_location_rounded,
                                    size: 24,
                                    color: palette.isDark
                                        ? AppColors.lanternGold
                                        : AppColors.nightBlue,
                                  ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),

          // Thẻ thành viên nổi kiểu Bump khi một thành viên được chọn (đặt sát trên thanh dock, ẩn khung danh sách trùng).
          if (appState.activeDirectionRoute == null &&
              targetMemberId == null &&
              _selectedMemberId != null &&
              appState.findMemberById(_selectedMemberId!) != null)
            Positioned(
              key: const ValueKey('bump_member_card_positioned'),
              left: 14,
              right: 14,
              bottom: 108,
              child: Builder(
                builder: (context) {
                  final member = appState.findMemberById(_selectedMemberId!)!;
                  final double? distance =
                      (_myLocation != null && member.location != null)
                      ? Geolocator.distanceBetween(
                          _myLocation!.latitude,
                          _myLocation!.longitude,
                          member.location!.latitude,
                          member.location!.longitude,
                        )
                      : null;
                  return BumpMemberCard(
                    member: member,
                    distanceMeters: distance,
                    onClose: () => setState(() => _selectedMemberId = null),
                    onDirection: () => _handleMemberDirection(member, appState),
                    onChat: () => _openMemberChat(member),
                    onDetail: () => _showMemberBottomSheet(member),
                  );
                },
              ),
            ),
          if (appState.activeDirectionRoute != null) ...[
            _ActiveRouteHUD(
              appState: appState,
              route: appState.activeDirectionRoute!,
            ),
          ] else if (targetMemberId != null &&
              targetMemberId != appState.currentUserUid)
            SingleMemberMapCard(
              appState: appState,
              memberId: targetMemberId,
              myLocation: _myLocation,
              onClose: () {
                appState.exitIsolatedMapMode();
                _fitAllFamilyMembers(appState);
              },
            )
          else if (_selectedMemberId == null)
            Positioned(
              key: const ValueKey('find_my_sheet_positioned'),
              top: MediaQuery.viewPaddingOf(context).top + 82,
              left: 0,
              right: 0,
              bottom: MediaQuery.viewPaddingOf(context).bottom + 104,
              child: FindMyDraggableSheet(
                appState: appState,
                myLocation: _myLocation,
                sheetController: _sheetController,
                selectedMemberId: _selectedMemberId,
                onMemberTap: (member) {
                  if (member.location != null) {
                    _mapController.move(member.location!, 16.5);
                  }
                  setState(() => _selectedMemberId = member.id);
                },
                onMemberLocate: (member) {
                  if (member.location != null) {
                    _mapController.move(member.location!, 16.5);
                  }
                  setState(() => _selectedMemberId = member.id);
                },
                onMemberDirection: (member) =>
                    _handleMemberDirection(member, appState),
                onMemberChat: (member) => _openMemberChat(member),
                onMemberCall: (member) async {
                  if (!AppState.isUidLike(member.id)) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Chưa có UID bảo mật để thực hiện cuộc gọi',
                        ),
                      ),
                    );
                    return;
                  }
                  try {
                    final session = await appState.startVoiceCall(
                      receiverUid: member.id,
                      receiverName: member.displayName,
                      receiverPhotoUrl: member.photoUrl,
                    );
                    if (!context.mounted || session == null) return;
                    await Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) =>
                            CallScreen(session: session, isIncoming: false),
                      ),
                    );
                  } catch (e) {
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Không thể thực hiện cuộc gọi: $e'),
                        backgroundColor: const Color(0xFFDC2626),
                      ),
                    );
                  }
                },
                onGeofenceTap: (fence) {
                  _mapController.move(fence.center, 16.0);
                },
                onTripShareTap: () => _showTripShareDialog(context),
                onOpenSafeZones: () =>
                    _showGeofenceListSheet(context, appState),
                onFitFamily: () {
                  appState.exitIsolatedMapMode();
                  _fitAllFamilyMembers(appState);
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// Một dòng trong danh sách vùng an toàn.
class _GeofenceTile extends StatelessWidget {
  const _GeofenceTile({
    required this.fence,
    required this.distanceMeters,
    required this.onToggle,
    this.onEdit,
    this.onDelete,
  });

  final Geofence fence;
  final double? distanceMeters;
  final VoidCallback onToggle;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final bool inside = fence.isInside;
    final Color accent = fence.isEnabled
        ? (inside ? const Color(0xFF43A047) : const Color(0xFFEF6C00))
        : Colors.grey;

    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        radius: 22,
        backgroundColor: accent.withValues(alpha: 0.15),
        foregroundColor: accent,
        child: Icon(
          inside ? Icons.home_rounded : Icons.shield_outlined,
          size: 22,
        ),
      ),
      title: Text(
        fence.name,
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      subtitle: Text(
        'Bán kính ${fence.radiusMeters.round()}m'
        '${distanceMeters == null ? '' : ' • Cách bạn ${distanceMeters!.round()}m'}',
        style: const TextStyle(fontSize: 12),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onEdit != null)
            IconButton(
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              padding: EdgeInsets.zero,
              tooltip: 'Chỉnh sửa vùng an toàn',
              icon: const Icon(
                Icons.edit_outlined,
                size: 18,
                color: AppColors.accentBlue,
              ),
              onPressed: onEdit,
            ),
          if (onDelete != null)
            IconButton(
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              padding: EdgeInsets.zero,
              tooltip: 'Xóa vùng an toàn',
              icon: const Icon(
                Icons.delete_outline_rounded,
                size: 18,
                color: Color(0xFFEF4444),
              ),
              onPressed: onDelete,
            ),
          Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                !fence.isEnabled
                    ? 'TẮT'
                    : (inside ? 'ĐANG TRONG VÙNG' : 'Ở NGOÀI VÙNG'),
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  color: accent,
                ),
              ),
              SizedBox(
                height: 40,
                child: AppUiKit.adaptiveSwitch(
                  value: fence.isEnabled,
                  onChanged: (_) => onToggle(),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.label,
    required this.value,
    this.suffix,
    this.valueIcon,
    this.valueIconColor,
  });

  final String label;
  final String value;

  /// Widget tùy chọn hiển thị phía sau giá trị (ví dụ nút chỉnh sửa biệt danh).
  final Widget? suffix;
  final IconData? valueIcon;
  final Color? valueIconColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(color: Colors.grey.shade600)),
          Flexible(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (valueIcon != null) ...[
                  Icon(
                    valueIcon,
                    size: 16,
                    color: valueIconColor ?? AppColors.textPrimary,
                  ),
                  const SizedBox(width: 5),
                ],
                Flexible(
                  child: Text(
                    value,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                ?suffix,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

enum TripSharePublishState {
  loading,
  published,
  publishedLinkFailed,
  definiteFailure,
  unknownOutcome,
}

class TripShareDialog extends StatefulWidget {
  const TripShareDialog({
    super.key,
    this.appState,
    this.publishOverride,
    this.linkOverride,
    this.verifyOverride,
    this.revokeOverride,
  });

  final AppState? appState;
  // Hook kiểm thử widget cho các nhánh publish/link/unknown.
  final Future<TripShare> Function(TripShare share)? publishOverride;
  final Future<String?> Function(String code)? linkOverride;
  final Future<TripShareVerifyResult> Function(TripShare share)? verifyOverride;
  final Future<void> Function(String? journeyId, String? codeHash)? revokeOverride;

  @override
  State<TripShareDialog> createState() => _TripShareDialogState();
}

class _TripShareDialogState extends State<TripShareDialog> {
  final TripShareService _service = TripShareService();
  final TextEditingController _lookupCtrl = TextEditingController();
  String? _code;
  TripShare? _share;
  String? _guestShareLink;
  Timer? _countdownTimer;
  int _remainingSeconds = 3600;
  bool _isLoading = true;
  bool _persistedToBackend = false;
  String? _lookupError;
  String? _publishError;
  bool _revoked = false;
  TripSharePublishState _publishState = TripSharePublishState.loading;

  @override
  void initState() {
    super.initState();
    _initTrip();
  }

  Future<void> _initTrip() async {
    final (code, share) = await _service.createTripShare();
    _code = code;
    _share = share;
    final appState = widget.appState;
    TripShare savedShare;
    try {
      savedShare = widget.publishOverride != null
          ? await widget.publishOverride!(share)
          : await appState!.publishTripShare(share: share);
    } catch (e) {
      debugPrint('[TripShareDialog] publishTripShare failed: $e');
      if (!mounted) return;
      // Server đã phản hồi từ chối (BackendApiException/StateError chưa kết
      // nối cấu hình) = thất bại chắc chắn, được tạo mã mới khi thử lại.
      // Mất phản hồi/timeout = chưa xác định: server có thể đã ghi, không tự
      // tạo mã mới, chỉ kiểm tra/truy hồi hoặc thu hồi đúng phiên này.
      // Chỉ 4xx (server phản hồi từ chối) mới là thất bại chắc chắn.
      // 5xx có thể xảy ra SAU khi server đã ghi -> unknownOutcome.
      // Definite chỉ khi status + mã nghiệp vụ chứng minh request bị từ
      // chối trước khi ghi. 422/409 không rõ mã, 408/429/5xx/timeout đều
      // là unknownOutcome, không cho tạo lại mã.
      const definiteCodes = {
        'SHARE_EXPIRY_REQUIRED',
        'SHARE_EXPIRY_INVALID',
        'SHARE_EXPIRY_IN_PAST',
        'SHARE_EXPIRY_TOO_LONG',
        'SHARE_CODE_EXPIRED_ROTATE_REQUIRED',
        'SHARE_CODE_IN_USE',
        'JOURNEY_SHARE_CONFLICT',
        'FAMILY_REQUIRED',
      };
      final definite = e is StateError ||
          (e is BackendApiException &&
              e.code != null &&
              definiteCodes.contains(e.code) &&
              e.statusCode >= 400 &&
              e.statusCode < 500);
      setState(() {
        _publishState = definite
            ? TripSharePublishState.definiteFailure
            : TripSharePublishState.unknownOutcome;
        _publishError = definite
            ? 'Máy chủ chưa chấp nhận chia sẻ hành trình. Mã chưa có hiệu lực, vui lòng thử lại.'
            : 'Chưa xác định được kết quả do mất phản hồi. Mã có thể đã được tạo trên máy chủ; hãy kiểm tra lại hoặc thu hồi phiên này, không tạo mã mới.';
        _isLoading = false;
      });
      return;
    }
    // Đã tạo trên server. Tạo link lỗi riêng không phủ nhận mã đã hiệu lực.
    String? guestShareLink;
    var linkFailed = false;
    try {
      guestShareLink = widget.linkOverride != null
          ? await widget.linkOverride!(code)
          : await appState!.buildCurrentJourneyGuestShareLink(code);
    } catch (e) {
      debugPrint('[TripShareDialog] build link failed: $e');
      linkFailed = true;
    }
    if (mounted) {
      setState(() {
        _share = savedShare;
        _guestShareLink = guestShareLink;
        _persistedToBackend = true;
        _publishState = linkFailed
            ? TripSharePublishState.publishedLinkFailed
            : TripSharePublishState.published;
        _remainingSeconds = savedShare.remainingSecondsAt(DateTime.now());
        _isLoading = false;
      });
      _startTimer();
    }
  }

  Future<void> _verifyUnknownOutcome() async {
    final share = _share;
    if (share == null) return;
    setState(() => _isLoading = true);
    try {
      final result = widget.verifyOverride != null
          ? await widget.verifyOverride!(share)
          : await widget.appState!.verifyTripSharePublished(share);
      if (!mounted) return;
      if (result.status == TripShareVerifyStatus.unknown) {
        // Chưa thể xác minh: giữ UNKNOWN, không tạo mã mới.
        setState(() => _isLoading = false);
        return;
      }
      if (result.status == TripShareVerifyStatus.notFound) {
        setState(() {
          _publishState = TripSharePublishState.definiteFailure;
          _publishError =
              'Máy chủ không có mã này. Mã chưa có hiệu lực, vui lòng thử lại.';
          _isLoading = false;
        });
        return;
      }
      final verified = result.share!;
      setState(() {
        _share = verified;
        _persistedToBackend = true;
        _publishState = TripSharePublishState.published;
        _publishError = null;
        _remainingSeconds = verified.remainingSecondsAt(DateTime.now());
        _isLoading = false;
      });
      _startTimer();
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
    }
  }

  Future<void> _revokeShare() async {
    try {
      // Phiên unknown chưa biết journeyId: truy hồi đúng phiên trước khi
      // thu hồi, tuyệt đối không fallback hành trình hiện tại khác.
      if (_share?.tripId == null) {
        final result = widget.verifyOverride != null
            ? await widget.verifyOverride!(_share!)
            : await widget.appState!.verifyTripSharePublished(_share!);
        if (!mounted) return;
        if (result.status == TripShareVerifyStatus.unknown) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                  'Chưa xác minh được phiên chia sẻ, chưa thu hồi. Vui lòng kiểm tra lại khi có kết nối.'),
            ),
          );
          return;
        }
        if (result.status == TripShareVerifyStatus.notFound) {
          setState(() {
            _publishState = TripSharePublishState.definiteFailure;
            _publishError =
                'Máy chủ không có mã này. Mã chưa có hiệu lực, vui lòng thử lại.';
          });
          return;
        }
        _share = result.share;
      }
      if (widget.revokeOverride != null) {
        await widget.revokeOverride!(_share?.tripId, _share?.codeHash);
      } else {
        await widget.appState?.revokeTripShare(
          journeyId: _share?.tripId,
          codeHash: _share?.codeHash,
        );
      }
      if (!mounted) return;
      setState(() {
        _revoked = true;
        _persistedToBackend = false;
        _guestShareLink = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã thu hồi mã khách. Hành trình gia đình vẫn tiếp tục.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Chưa thu hồi được mã, vui lòng thử lại.')),
      );
    }
  }

  void _submitLookupCode() {
    if (widget.appState == null) return;
    final code = _lookupCtrl.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      setState(() => _lookupError = 'Vui lòng nhập đủ 6 chữ số.');
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop(code);
  }

  void _startTimer() {
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      if (_share == null) return;
      final remaining = _share!.remainingSecondsAt(DateTime.now());
      if (remaining <= 0) {
        timer.cancel();
      }
      setState(() {
        _remainingSeconds = remaining;
      });
    });
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _lookupCtrl.dispose();
    super.dispose();
  }

  String _formatDuration(int seconds) {
    final m = (seconds ~/ 60).toString().padLeft(2, '0');
    final s = (seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Row(
        children: const [
          Icon(Icons.alt_route_rounded, color: Color(0xFF2E7D32)),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Chia sẻ hành trình',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
      content: _isLoading
          ? const SizedBox(
              height: 120,
              child: Center(child: CircularProgressIndicator()),
            )
          : _publishError != null
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.error_outline_rounded,
                        color: Colors.red, size: 36),
                    const SizedBox(height: 10),
                    Text(_publishError!, textAlign: TextAlign.center),
                    const SizedBox(height: 14),
                    if (_publishState ==
                        TripSharePublishState.unknownOutcome) ...[
                      FilledButton(
                        onPressed: _verifyUnknownOutcome,
                        child: const Text('Kiểm tra lại kết quả'),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton(
                        onPressed: _revokeShare,
                        child: const Text('Thu hồi phiên này'),
                      ),
                    ] else
                      FilledButton(
                        onPressed: () {
                          setState(() {
                            _publishError = null;
                            _isLoading = true;
                          });
                          _initTrip();
                        },
                        child: const Text('Thử lại'),
                      ),
                  ],
                )
              : SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const Text(
                    'Cung cấp mã 6 chữ số này cho người thân để theo dõi vị trí tạm thời:',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: Color(0xFF546E7A)),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F8E9),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFAED581)),
                    ),
                    child: Text(
                      _code?.split('').join('  ') ?? '------',
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 28,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 4,
                        color: Color(0xFF2E7D32),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(
                        Icons.timer_outlined,
                        size: 16,
                        color: Color(0xFFE65100),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Tự hủy sau: ${_formatDuration(_remainingSeconds)}',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFFE65100),
                        ),
                      ),
                    ],
                  ),
                  if (_persistedToBackend) ...[
                    const SizedBox(height: 6),
                    const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.check_circle_rounded,
                          size: 15,
                          color: AppColors.safeGreen,
                        ),
                        SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            'Đã lưu mã băm SHA-256 lên máy chủ (không lộ mã gốc)',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.safeGreen,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (_publishState ==
                      TripSharePublishState.publishedLinkFailed) ...[
                    const SizedBox(height: 8),
                    const Text(
                      'Mã đã có hiệu lực trên máy chủ, nhưng chưa tạo được liên kết theo dõi. Hãy dùng mã 6 số ở trên.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: Colors.orange),
                    ),
                  ],
                  if (_persistedToBackend && !_revoked) ...[
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.block_rounded, size: 18),
                        label: const Text('Thu hồi mã khách'),
                        onPressed: _revokeShare,
                      ),
                    ),
                  ],
                  if (_revoked) ...[
                    const SizedBox(height: 10),
                    const Text(
                      'Mã khách đã bị thu hồi. Hành trình gia đình vẫn tiếp tục.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: Colors.red),
                    ),
                  ],
                  if (_guestShareLink != null) ...[
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.link_rounded, size: 18),
                        label: const Text('Sao chép liên kết theo dõi E2EE'),
                        onPressed: () async {
                          await Clipboard.setData(
                            ClipboardData(text: _guestShareLink!),
                          );
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Đã sao chép liên kết theo dõi E2EE (#key chỉ giải mã tại trình duyệt)',
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFECEFF1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Mã băm SHA-256 (bảo vệ trên đường truyền):',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF455A64),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _share?.codeHash ?? '',
                          style: const TextStyle(
                            fontSize: 10,
                            fontFamily: 'monospace',
                            color: Color(0xFF607D8B),
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  if (widget.appState != null) ...[
                    const SizedBox(height: 14),
                    const Divider(),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _lookupCtrl,
                            keyboardType: TextInputType.number,
                            maxLength: 6,
                            decoration: const InputDecoration(
                              isDense: true,
                              counterText: '',
                              labelText: 'Nhập mã 6 số để xem',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: _submitLookupCode,
                          child: const Text('Xem'),
                        ),
                      ],
                    ),
                    if (_lookupError != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        _lookupError!,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Colors.red,
                        ),
                      ),
                    ],
                  ],
                ],
              ),
            ),
      actions: [
        TextButton(
          onPressed: () {
            FocusManager.instance.primaryFocus?.unfocus();
            Navigator.of(context).pop();
          },
          child: const Text('Đóng'),
        ),
      ],
    );
  }
}

class _ActiveRouteHUD extends StatelessWidget {
  final AppState appState;
  final DirectionRoute route;

  const _ActiveRouteHUD({required this.appState, required this.route});

  @override
  Widget build(BuildContext context) {
    final member = appState.findMemberById(route.targetMemberId);

    return Positioned(
      bottom: 120, // Trên nút SOS
      left: 16,
      right: 16,
      child: SafeArea(
        child: Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: AppColors.borderLight),
            boxShadow: AppColors.dockShadow,
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (member != null) ...[
                      Builder(
                        builder: (context) {
                          final resolvedPhoto = BackendConfig.resolvePhotoUrl(
                            member.photoUrl,
                          );
                          final hasPhoto = resolvedPhoto.isNotEmpty;
                          return CircleAvatar(
                            radius: 16,
                            backgroundColor: member.avatarColor,
                            backgroundImage:
                                hasPhoto ? NetworkImage(resolvedPhoto) : null,
                            onBackgroundImageError:
                                hasPhoto ? (e, s) {} : null,
                            child:
                                hasPhoto
                                    ? null
                                    : Text(
                                      member.initial,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 12,
                                      ),
                                    ),
                          );
                        },
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: Text(
                        'Đang chỉ đường tới ${route.targetMemberName}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                          color: Color(0xFF656681),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (member != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(6),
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
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 2,
                  children: [
                    Text(
                      route.formattedDuration,
                      style: const TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                        color: AppColors.accentBlue,
                        letterSpacing: -0.5,
                      ),
                    ),
                    Text(
                      '• ${route.formattedDistance}',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF171730),
                      ),
                    ),
                    if (route.isOfflineFallback)
                      const Text(
                        '(Đường thẳng)',
                        style: TextStyle(
                          fontSize: 12,
                          color: Color(0xFFF59E0B),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        icon: const Icon(Icons.navigation_rounded, size: 18),
                        label: const Text(
                          'Bắt đầu đi',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.accentBlue,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: () {
                          final dest =
                              member?.location ??
                              (route.points.isNotEmpty
                                  ? route.points.last
                                  : null);
                          if (dest == null) return;
                          DirectionsService().openGoogleMaps(
                            destination: dest,
                            origin:
                                appState.currentLocation ??
                                (route.points.isNotEmpty
                                    ? route.points.first
                                    : null),
                            label:
                                member?.displayName ?? route.targetMemberName,
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ElevatedButton.icon(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        label: const Text('Kết thúc'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFFEF2F2),
                          foregroundColor: const Color(0xFFDC2626),
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: () => appState.exitIsolatedMapMode(),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class SingleMemberMapCard extends StatelessWidget {
  final AppState appState;
  final String memberId;
  final LatLng? myLocation;
  final VoidCallback onClose;

  const SingleMemberMapCard({
    super.key,
    required this.appState,
    required this.memberId,
    required this.myLocation,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final member = appState.findMemberById(memberId);
    if (member == null) return const SizedBox.shrink();

    String distanceText = '';
    if (myLocation != null && member.location != null) {
      // Chúng ta sẽ tính khoảng cách gần đúng nếu DirectionsService không có hàm static
      // Cách đơn giản nhất là dùng công thức Haversine hoặc để trống tạm thời
      distanceText = '';
    }

    return Positioned(
      bottom: 120, // Trên nút SOS
      left: 16,
      right: 16,
      child: SafeArea(
        child: Container(
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: AppColors.borderLight),
            boxShadow: AppColors.dockShadow,
          ),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Builder(
                    builder: (context) {
                      final resolvedPhoto = BackendConfig.resolvePhotoUrl(
                        member.photoUrl,
                      );
                      final hasPhoto = resolvedPhoto.isNotEmpty;
                      return CircleAvatar(
                        radius: 24,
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
                                    fontSize: 18,
                                  ),
                                ),
                      );
                    },
                  ),
                  const SizedBox(width: 12),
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
                                  fontSize: 17,
                                  color: Color(0xFF171730),
                                  letterSpacing: -0.2,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Material(
                              color: const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(20),
                              child: InkWell(
                                onTap: onClose,
                                borderRadius: BorderRadius.circular(20),
                                child: const Padding(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        'Đóng',
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xFF535471),
                                        ),
                                      ),
                                      SizedBox(width: 2),
                                      Icon(
                                        Icons.close_rounded,
                                        size: 14,
                                        color: Color(0xFF535471),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            Text(
                              member.relationLabel,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: Color(0xFF656681),
                              ),
                            ),
                            if (distanceText.isNotEmpty) ...[
                              const Text(
                                ' • ',
                                style: TextStyle(color: Color(0xFFA5A5C3)),
                              ),
                              Text(
                                'Cách $distanceText',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.accentBlue,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      icon: const Icon(Icons.navigation_rounded, size: 18),
                      label: const Text(
                        'Bắt đầu đi',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.accentBlue,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: () async {
                        final activeSos = appState.activeSos;
                        final dest =
                            member.location ??
                            ((activeSos != null &&
                                    (activeSos.lat != 0 || activeSos.lng != 0))
                                ? LatLng(activeSos.lat, activeSos.lng)
                                : null);
                        if (dest == null) return;
                        LatLng? start = myLocation ?? appState.currentLocation;
                        if (start == null) {
                          try {
                            final last =
                                await Geolocator.getLastKnownPosition();
                            if (last != null) {
                              start = LatLng(last.latitude, last.longitude);
                            }
                          } catch (_) {}
                        }
                        if (start != null) {
                          final route = await DirectionsService().getRoute(
                            start: start,
                            destination: dest,
                            targetMemberId: member.id,
                            targetMemberName: member.displayName,
                          );
                          appState.setDirectionRoute(route);
                        } else {
                          await DirectionsService().openGoogleMaps(
                            destination: dest,
                            origin: null,
                            label: member.displayName,
                          );
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.map_rounded, size: 17),
                    label: const Text('Maps'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF171730),
                      side: const BorderSide(color: Color(0xFFCBD5E1)),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 11,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () {
                      final activeSos = appState.activeSos;
                      final dest =
                          member.location ??
                          ((activeSos != null &&
                                  (activeSos.lat != 0 || activeSos.lng != 0))
                              ? LatLng(activeSos.lat, activeSos.lng)
                              : null);
                      if (dest == null) return;
                      DirectionsService().openGoogleMaps(
                        destination: dest,
                        origin: myLocation ?? appState.currentLocation,
                        label: member.displayName,
                      );
                    },
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    icon: const Icon(Icons.chat_bubble_rounded),
                    color: AppColors.accentBlue,
                    style: IconButton.styleFrom(
                      backgroundColor: AppColors.accentBlue.withValues(
                        alpha: 0.08,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => FamilyChatScreen(
                            memberName: member.displayName,
                            memberId: member.id,
                            peerEmail: member.email,
                            peerPhotoUrl: member.photoUrl,
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Nút tròn kính mờ nổi trên bản đồ (chuông thông báo — chuẩn 48×48dp dễ bấm).
class _BumpGlassCircleButton extends StatelessWidget {
  const _BumpGlassCircleButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.showDot = false,
    this.dotColor = AppColors.lanternGold,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool showDot;
  final Color dotColor;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: BumpGlass(
          radius: 999,
          alpha: 0.94,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Icon(icon, size: 23, color: palette.textPrimary),
                if (showDot)
                  Positioned(
                    top: 10,
                    right: 10,
                    child: Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: dotColor,
                        border: Border.all(color: palette.surface, width: 1.6),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
