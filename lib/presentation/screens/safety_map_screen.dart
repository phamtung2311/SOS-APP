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
import 'package:sos_safe_family/data/services/trip_share_service.dart';
import 'package:sos_safe_family/presentation/screens/call_screen.dart';
import 'package:sos_safe_family/presentation/screens/dead_man_switch_screen.dart';
import 'package:sos_safe_family/presentation/screens/disaster_mode_screen.dart';
import 'package:sos_safe_family/presentation/screens/fake_call_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_chat_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_alerts_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_management_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_tasks_screen.dart';
import 'package:sos_safe_family/presentation/screens/location_access_log_screen.dart';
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
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Không thể lấy vị trí: $e')));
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
                CircleAvatar(
                  radius: 28,
                  backgroundColor: member.avatarColor,
                  foregroundColor: Colors.white,
                  backgroundImage:
                      (member.photoUrl != null && member.photoUrl!.isNotEmpty)
                      ? NetworkImage(
                          BackendConfig.resolvePhotoUrl(member.photoUrl!),
                        )
                      : null,
                  onBackgroundImageError:
                      (member.photoUrl != null && member.photoUrl!.isNotEmpty)
                      ? (e, s) {}
                      : null,
                  child:
                      (member.photoUrl != null && member.photoUrl!.isNotEmpty)
                      ? null
                      : Text(
                          member.initial,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 22,
                          ),
                        ),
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
                  color: Color(0xFF1E88E5),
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
                  foregroundColor: const Color(0xFF1E88E5),
                  side: const BorderSide(color: Color(0xFF1E88E5)),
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
                  backgroundColor: const Color(0xFF007AFF),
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
                  backgroundColor: Color(0xFF007AFF),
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
                          color: Color(0xFF007AFF),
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
      builder: (_) => _TripShareDialog(appState: appState),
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
                      _sheetController.size > 0.20) {
                    _sheetController.animateTo(
                      0.14,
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
                // Nền bản đồ tiếng Việt sắc nét (không yêu cầu API key).
                TileLayer(
                  urlTemplate:
                      'https://mt{s}.google.com/vt/lyrs=m&hl=vi&x={x}&y={y}&z={z}',
                  subdomains: const ['0', '1', '2', '3'],
                  userAgentPackageName: 'vn.atbm.sos.sos_safe_family',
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
                            borderColor: const Color(0xFF007AFF),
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
                            : const Color(0xFF007AFF),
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
                        color: const Color(0xFF2563EB),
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
                                  color: const Color(0xFF007AFF),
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
                                color: const Color(0xFF007AFF),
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
          // Thanh trên kính mờ: chồng avatar gia đình + trạng thái an toàn
          // bên trái, thông báo và xem toàn bộ gia đình bên phải.
          if (appState.activeDirectionRoute == null)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Builder(
                          builder: (context) {
                            final sharingMembers = appState.familyMembers
                                .where((m) => m.isAccepted && m.isSharing)
                                .toList();
                            return Align(
                              alignment: Alignment.centerLeft,
                              child: BumpGlass(
                                radius: 999,
                                alpha: 0.90,
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    8,
                                    6,
                                    8,
                                    6,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (sharingMembers.isNotEmpty) ...[
                                        SizedBox(
                                          width:
                                              30 +
                                              (sharingMembers.length.clamp(
                                                        1,
                                                        3,
                                                      ) -
                                                      1) *
                                                  20.0,
                                          height: 30,
                                          child: Stack(
                                            clipBehavior: Clip.none,
                                            children: [
                                              for (
                                                int i = 0;
                                                i <
                                                    sharingMembers.length.clamp(
                                                      0,
                                                      3,
                                                    );
                                                i++
                                              )
                                                Positioned(
                                                  left: i * 20.0,
                                                  child: BumpAvatar(
                                                    member: sharingMembers[i],
                                                    size: 30,
                                                    showStatusDot: false,
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                      ],
                                      Column(
                                        mainAxisSize: MainAxisSize.min,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            sharingMembers.isEmpty
                                                ? 'Chưa có người thân'
                                                : '${sharingMembers.length} người thân',
                                            style: const TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w800,
                                              color: BumpStyle.ink,
                                              height: 1.15,
                                            ),
                                          ),
                                          Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Container(
                                                width: 6,
                                                height: 6,
                                                decoration: BoxDecoration(
                                                  shape: BoxShape.circle,
                                                  color: _isMockGps
                                                      ? const Color(0xFFF59E0B)
                                                      : BumpStyle.live,
                                                ),
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                _myLocation == null
                                                    ? 'Đang lấy GPS...'
                                                    : (_isMockGps
                                                          ? 'GPS giả lập'
                                                          : 'GPS xác thực'),
                                                style: const TextStyle(
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: BumpStyle.inkSoft,
                                                  height: 1.15,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      _BumpGlassCircleButton(
                        icon: Icons.notifications_none_rounded,
                        tooltip: 'Thông báo & Nhật ký',
                        showDot: appState.auditLogs.isNotEmpty,
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const AuditLogScreen(),
                            ),
                          );
                        },
                      ),
                      const SizedBox(width: 8),
                      _BumpGlassCircleButton(
                        key: const Key('fit_family_btn'),
                        icon: Icons.groups_rounded,
                        tooltip: 'Xem toàn bộ gia đình',
                        onTap: () {
                          appState.exitIsolatedMapMode();
                          _fitAllFamilyMembers(appState);
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          // Ghi nguồn dữ liệu bản đồ.
          if (appState.activeDirectionRoute == null &&
              _selectedMemberId == null)
            Positioned(
              left: 18,
              bottom: MediaQuery.sizeOf(context).height * 0.23 + 8,
              child: Text(
                '© Google Maps',
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w600,
                  color: BumpStyle.inkSoft.withValues(alpha: 0.75),
                ),
              ),
            ),
          // Nút kín đáo "Đón con với" + "Chế độ thiên tai" phía dưới trái
          if (appState.activeDirectionRoute == null &&
              _selectedMemberId == null)
            Positioned(
              left: 14,
              bottom: MediaQuery.sizeOf(context).height * 0.25 + 24,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Material(
                    color: Colors.white.withValues(alpha: 0.94),
                    elevation: 3,
                    borderRadius: BorderRadius.circular(999),
                    child: InkWell(
                      key: const Key('map_location_access_log_btn'),
                      borderRadius: BorderRadius.circular(999),
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const LocationAccessLogScreen(),
                          ),
                        );
                      },
                      child: const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 9,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.visibility_rounded,
                              size: 17,
                              color: AppColors.accentBlue,
                            ),
                            SizedBox(width: 6),
                            Text(
                              'Ai đã xem vị trí',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Material(
                    color: appState.activeDisasterSession?.isActive == true
                        ? AppColors.dangerBg
                        : Colors.white.withValues(alpha: 0.94),
                    elevation: 3,
                    borderRadius: BorderRadius.circular(999),
                    child: InkWell(
                      key: const Key('disaster_mode_button'),
                      borderRadius: BorderRadius.circular(999),
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const DisasterModeScreen(),
                          ),
                        );
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 9,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.thunderstorm_rounded,
                              size: 17,
                              color:
                                  appState.activeDisasterSession?.isActive ==
                                      true
                                  ? AppColors.danger
                                  : AppColors.warningAmber,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Chế độ thiên tai',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color:
                                    appState.activeDisasterSession?.isActive ==
                                        true
                                    ? AppColors.danger
                                    : AppColors.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Material(
                    color: Colors.white.withValues(alpha: 0.94),
                    elevation: 3,
                    borderRadius: BorderRadius.circular(999),
                    child: InkWell(
                      key: const Key('pickup_ping_button'),
                      borderRadius: BorderRadius.circular(999),
                      onTap: () => _showPickupPingSheet(context, appState),
                      child: const Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.phone_in_talk_rounded,
                              size: 18,
                              color: AppColors.accentBlue,
                            ),
                            SizedBox(width: 6),
                            Text(
                              'Đón con với',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (appState.activeDisasterSession?.isActive == true)
            Positioned(
              top: 104,
              left: 16,
              right: 16,
              child: Material(
                key: const Key('active_disaster_banner'),
                color: AppColors.dangerBg,
                borderRadius: BorderRadius.circular(14),
                elevation: 2,
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const DisasterModeScreen(),
                      ),
                    );
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.thunderstorm_rounded,
                          color: AppColors.danger,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Chế độ thiên tai đang bật: ${appState.activeDisasterSession!.meetingPointName} — Bấm báo Tôi ổn / Cần giúp',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.danger,
                            ),
                          ),
                        ),
                      ],
                    ),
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
          // Thanh công cụ bản đồ thống nhất bên cạnh phải phía trên DraggableSheet / thẻ thành viên
          if (!(MediaQuery.sizeOf(context).height < 640 &&
              (appState.activeDirectionRoute != null ||
                  (targetMemberId != null &&
                      targetMemberId != appState.currentUserUid))))
            Positioned(
              bottom: appState.activeDirectionRoute != null
                  ? 332
                  : ((targetMemberId != null &&
                            targetMemberId != appState.currentUserUid)
                        ? 260
                        : (_selectedMemberId != null
                              ? 258
                              : MediaQuery.sizeOf(context).height * 0.25)),
              right: 14,
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.88),
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.7),
                  ),
                  boxShadow: BumpStyle.floatShadow,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: Material(
                    color: Colors.transparent,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 42,
                          height: 42,
                          child: FloatingActionButton.small(
                            heroTag: 'geofence_list_btn',
                            elevation: 0,
                            focusElevation: 0,
                            hoverElevation: 0,
                            highlightElevation: 0,
                            disabledElevation: 0,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            backgroundColor: Colors.transparent,
                            foregroundColor: const Color(0xFF1E293B),
                            shape: const RoundedRectangleBorder(
                              borderRadius: BorderRadius.vertical(
                                top: Radius.circular(18),
                              ),
                            ),
                            tooltip: 'Vùng an toàn',
                            onPressed: () =>
                                _showGeofenceListSheet(context, appState),
                            child: const Icon(Icons.shield_outlined, size: 20),
                          ),
                        ),
                        Container(
                          width: 42,
                          height: 1,
                          color: AppColors.divider,
                        ),
                        Tooltip(
                          message: 'Hẹn giờ Check-in an toàn',
                          child: InkWell(
                            key: const Key('dead_man_switch_btn'),
                            onTap: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) =>
                                      DeadManSwitchScreen(appState: appState),
                                ),
                              );
                            },
                            child: Container(
                              width: 42,
                              height: 42,
                              color: appState.deadManSwitchService.isArmed
                                  ? AppColors.dangerBg
                                  : Colors.transparent,
                              alignment: Alignment.center,
                              child: Icon(
                                Icons.timer_outlined,
                                size: 20,
                                color: appState.deadManSwitchService.isArmed
                                    ? AppColors.danger
                                    : const Color(0xFF1E293B),
                              ),
                            ),
                          ),
                        ),
                        Container(
                          width: 42,
                          height: 1,
                          color: AppColors.divider,
                        ),
                        Tooltip(
                          message: 'Việc nhà',
                          child: InkWell(
                            key: const Key('family_tasks_btn'),
                            onTap: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => const FamilyTasksScreen(),
                                ),
                              );
                            },
                            child: const SizedBox(
                              width: 42,
                              height: 42,
                              child: Center(
                                child: Icon(
                                  Icons.checklist_rounded,
                                  size: 20,
                                  color: Color(0xFF1E293B),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Container(
                          width: 42,
                          height: 1,
                          color: AppColors.divider,
                        ),
                        Tooltip(
                          message: 'Về vị trí tôi',
                          child: InkWell(
                            key: const Key('recenter_gps_btn'),
                            onTap: () async {
                              await _determinePosition();
                              await appState.refreshLocationsNow();
                            },
                            child: SizedBox(
                              width: 42,
                              height: 42,
                              child: Center(
                                child: _isLoadingLocation
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: AppColors.accentBlue,
                                        ),
                                      )
                                    : const Icon(
                                        CupertinoIcons.location_fill,
                                        size: 19,
                                        color: AppColors.accentBlue,
                                      ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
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
            Positioned.fill(
              key: const ValueKey('find_my_sheet_positioned'),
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
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _showPickupPingSheet(
    BuildContext context,
    AppState appState,
  ) async {
    var selectedCaller = 'Mẹ';
    var selectedDelaySec = 0;
    final noteCtrl = TextEditingController();

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          key: const Key('pickup_ping_sheet'),
          padding: EdgeInsets.fromLTRB(
            20,
            20,
            20,
            20 + MediaQuery.viewInsetsOf(ctx).bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Row(
                children: [
                  Icon(
                    Icons.phone_in_talk_rounded,
                    color: AppColors.accentBlue,
                  ),
                  SizedBox(width: 8),
                  Text(
                    'Đón con với (Cuộc gọi giả)',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              const Text(
                'Tạo cuộc gọi giả để bạn có cớ rời đi kín đáo, đồng thời gửi vị trí mã hóa tới bố mẹ.',
                style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 14),
              const Text(
                'Người gọi hiển thị',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: ['Mẹ', 'Bố', 'Anh/Chị']
                    .map(
                      (label) => ChoiceChip(
                        label: Text(label),
                        selected: selectedCaller == label,
                        onSelected: (_) =>
                            setModalState(() => selectedCaller = label),
                      ),
                    )
                    .toList(),
              ),
              const SizedBox(height: 12),
              const Text(
                'Độ trễ đổ chuông',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [0, 5, 15]
                    .map(
                      (sec) => ChoiceChip(
                        label: Text(sec == 0 ? 'Ngay (0s)' : '${sec}s'),
                        selected: selectedDelaySec == sec,
                        onSelected: (_) =>
                            setModalState(() => selectedDelaySec = sec),
                      ),
                    )
                    .toList(),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('pickup_ping_note_field'),
                controller: noteCtrl,
                decoration: const InputDecoration(
                  labelText: 'Ghi chú kín cho bố mẹ (tùy chọn)',
                  hintText: 'VD: Đang ở cổng trường / quán cà phê...',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                key: const Key('pickup_ping_confirm_btn'),
                onPressed: () async {
                  final delay = Duration(seconds: selectedDelaySec);
                  final note = noteCtrl.text.trim();
                  Navigator.of(ctx).pop();
                  unawaited(
                    appState.triggerPickupPing(
                      callerLabel: selectedCaller,
                      delay: delay,
                      note: note.isEmpty ? null : note,
                    ),
                  );
                  if (delay > Duration.zero) {
                    if (context.mounted) {
                      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                        SnackBar(
                          content: Text(
                            'Cuộc gọi từ $selectedCaller sẽ đến sau ${delay.inSeconds}s.',
                          ),
                          duration: const Duration(seconds: 2),
                        ),
                      );
                    }
                    await Future<void>.delayed(delay);
                  }
                  if (!context.mounted) return;
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          FakeCallScreen(callerLabel: selectedCaller),
                    ),
                  );
                },
                icon: const Icon(Icons.call_rounded),
                label: const Text('Bắt đầu cuộc gọi giả & báo vị trí'),
              ),
            ],
          ),
        ),
      ),
    );
    noteCtrl.dispose();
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
                color: Color(0xFF007AFF),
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

class _TripShareDialog extends StatefulWidget {
  const _TripShareDialog({this.appState});

  final AppState? appState;

  @override
  State<_TripShareDialog> createState() => _TripShareDialogState();
}

class _TripShareDialogState extends State<_TripShareDialog> {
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

  @override
  void initState() {
    super.initState();
    _initTrip();
  }

  Future<void> _initTrip() async {
    final (code, share) = await _service.createTripShare();
    TripShare savedShare = share;
    bool persisted = false;
    final appState = widget.appState;
    String? guestShareLink;
    if (appState != null) {
      try {
        savedShare = await appState.publishTripShare(share: share);
        persisted = true;
        guestShareLink = await appState.buildCurrentJourneyGuestShareLink(code);
      } catch (e) {
        debugPrint('[TripShareDialog] publishTripShare skipped: $e');
      }
    }
    if (mounted) {
      setState(() {
        _code = code;
        _share = savedShare;
        _guestShareLink = guestShareLink;
        _persistedToBackend = persisted;
        _remainingSeconds = savedShare.remainingSecondsAt(DateTime.now());
        _isLoading = false;
      });
      _startTimer();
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
                      CircleAvatar(
                        radius: 16,
                        backgroundColor: member.avatarColor,
                        backgroundImage: member.photoUrl?.isNotEmpty == true
                            ? NetworkImage(
                                BackendConfig.resolvePhotoUrl(member.photoUrl!),
                              )
                            : null,
                        child: member.photoUrl?.isNotEmpty == true
                            ? null
                            : Text(
                                member.initial,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12,
                                ),
                              ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: Text(
                        'Đang chỉ đường tới ${route.targetMemberName}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                          color: Color(0xFF64748B),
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
                            color: Color(0xFF475569),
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
                        color: Color(0xFF2563EB),
                        letterSpacing: -0.5,
                      ),
                    ),
                    Text(
                      '• ${route.formattedDistance}',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF0F172A),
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
                          backgroundColor: const Color(0xFF2563EB),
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
                  CircleAvatar(
                    radius: 24,
                    backgroundColor: member.avatarColor,
                    backgroundImage: member.photoUrl?.isNotEmpty == true
                        ? NetworkImage(
                            BackendConfig.resolvePhotoUrl(member.photoUrl!),
                          )
                        : null,
                    child: member.photoUrl?.isNotEmpty == true
                        ? null
                        : Text(
                            member.initial,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                              fontSize: 18,
                            ),
                          ),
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
                                  color: Color(0xFF0F172A),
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
                                          color: Color(0xFF475569),
                                        ),
                                      ),
                                      SizedBox(width: 2),
                                      Icon(
                                        Icons.close_rounded,
                                        size: 14,
                                        color: Color(0xFF475569),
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
                                color: Color(0xFF64748B),
                              ),
                            ),
                            if (distanceText.isNotEmpty) ...[
                              const Text(
                                ' • ',
                                style: TextStyle(color: Color(0xFF94A3B8)),
                              ),
                              Text(
                                'Cách $distanceText',
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF007AFF),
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
                        backgroundColor: const Color(0xFF2563EB),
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
                      foregroundColor: const Color(0xFF0F172A),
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
                    color: const Color(0xFF007AFF),
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xFF007AFF)
                          .withValues(alpha: 0.08),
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

/// Nút tròn kính mờ nổi trên bản đồ (thông báo, xem toàn bộ gia đình).
class _BumpGlassCircleButton extends StatelessWidget {
  const _BumpGlassCircleButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.showDot = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool showDot;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: BumpGlass(
          radius: 999,
          alpha: 0.90,
          child: SizedBox(
            width: 44,
            height: 44,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Icon(icon, size: 21, color: BumpStyle.ink),
                if (showDot)
                  Positioned(
                    top: 10,
                    right: 10,
                    child: Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: BumpStyle.danger,
                        border: Border.all(color: Colors.white, width: 1.5),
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
