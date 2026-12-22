import 'dart:async';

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
import 'package:sos_safe_family/data/services/community_risk_service.dart';
import 'package:sos_safe_family/data/services/directions_service.dart';
import 'package:sos_safe_family/data/services/geofence_service.dart';
import 'package:sos_safe_family/data/services/trip_share_service.dart';
import 'package:sos_safe_family/presentation/screens/call_screen.dart';
import 'package:sos_safe_family/presentation/screens/dead_man_switch_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_chat_screen.dart';
import 'package:sos_safe_family/presentation/screens/safety_timeline_screen.dart';
import 'package:sos_safe_family/presentation/widgets/ai_risk_badge.dart';
import 'package:sos_safe_family/presentation/widgets/bump_map_widgets.dart';
import 'package:sos_safe_family/presentation/widgets/direction_choice_modal.dart';
import 'package:sos_safe_family/presentation/widgets/find_my_draggable_sheet.dart';
import 'package:sos_safe_family/presentation/widgets/nickname_dialog.dart';
import 'package:sos_safe_family/presentation/widgets/report_risk_sheet.dart';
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
                  Expanded(
                    child: Text('Quyền vị trí bị chặn trong Cài đặt'),
                  ),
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
  }

  void _openMemberChat(FamilyMemberItem member) {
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
                      ? NetworkImage(member.photoUrl!)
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
              value: _isMockGps
                  ? 'Phát hiện Fake GPS'
                  : 'GPS thực tế (Hợp lệ)',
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
                                  name:
                                      '${m.displayName} (${m.relationLabel})',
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

  Color _riskSeverityColor(String severity) {
    return switch (severity.toUpperCase()) {
      'CRITICAL' => const Color(0xFFDC2626),
      'HIGH' => const Color(0xFFEA580C),
      'MEDIUM' => const Color(0xFFD97706),
      _ => const Color(0xFF0284C7),
    };
  }

  /// Cảnh báo rủi ro dọc tuyến đường tính toán 100% cục bộ trên thiết bị (Client-Side Geometry).
  Widget _buildRouteHazardBanner(AppState appState) {
    final route = appState.activeDirectionRoute;
    if (route == null || route.points.isEmpty) {
      return const SizedBox.shrink();
    }
    final warnings = CommunityRiskService.evaluateRouteHazards(
      route.points,
      appState.communityRiskService.approvedRisks,
    );
    if (warnings.isEmpty) return const SizedBox.shrink();

    final summary = warnings
        .take(2)
        .map(
          (w) =>
              '${w.risk.categoryLabel} — ${w.distanceMeters.round()}m',
        )
        .join(', ');

    return Positioned(
      top: MediaQuery.of(context).padding.top + 68,
      left: 16,
      right: 16,
      child: Material(
        elevation: 6,
        borderRadius: BorderRadius.circular(14),
        color: const Color(0xFFFEF2F2),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFF87171), width: 1.4),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.warning_amber_rounded,
                color: Color(0xFFDC2626),
                size: 22,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Cảnh báo: Tuyến đường đi qua ${warnings.length} vùng rủi ro đã xác minh ($summary)',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF991B1B),
                    height: 1.3,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppState appState = AppScope.read(context);
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[
        appState,
        appState.communityRiskService,
      ]),
      builder: (context, _) => _buildScaffold(context, appState),
    );
  }

  Widget _buildScaffold(BuildContext context, AppState appState) {
    // 1. Focus Handling
    final focused = appState.focusedLocation;
    final focusedMemberId = appState.focusedMemberId;
    if (focused != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _mapController.move(focused, 16.5);
        if (focusedMemberId != null) {
          setState(() => _selectedMemberId = focusedMemberId);
          if (appState.activeDirectionRoute == null && appState.isolatedMapMemberId == null && _sheetController.isAttached) {
            _sheetController.animateTo(
              0.48,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOutCubic,
            );
          }
        }
        appState.clearFocusedLocation();
      });
    }

    // 2. Active Direction Route Auto-Fit
    if (appState.activeDirectionRoute != null && appState.activeDirectionRoute != _lastFittedRoute) {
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
    final targetMemberId = appState.activeDirectionRoute?.targetMemberId ?? appState.isolatedMapMemberId;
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
              TileLayer(
                urlTemplate:
                    'https://mt1.google.com/vt/lyrs=m&hl=vi&x={x}&y={y}&z={z}',
                userAgentPackageName: 'vn.atbm.sos.sos_safe_family',
              ),
              // Vùng an toàn (geofence) — vòng tròn bán kính tính bằng mét.
              // Viền xanh khi đang ở trong vùng, viền cam khi ở ngoài; nền mờ
              // bán trong suốt để vẫn thấy được bản đồ bên dưới.
              CircleLayer(
                circles: [
                  if (appState.activeDirectionRoute == null) ...[
                    for (final Geofence fence in appState.geofences)
                      if (fence.isEnabled)
                        CircleMarker(
                          point: fence.center,
                          radius: fence.radiusMeters,
                          useRadiusInMeter: true,
                          color:
                              (fence.isInside
                                      ? const Color(0xFF43A047)
                                      : const Color(0xFFFF9800))
                                  .withValues(alpha: 0.2),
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
                          color: const Color(0xFF007AFF).withValues(alpha: 0.14),
                          borderColor: const Color(0xFF007AFF),
                          borderStrokeWidth: 2.5,
                        ),
                  ],
                  // Task 4.1: Vòng bán kính điểm rủi ro cộng đồng đã được Mini-SOC kiểm duyệt
                  if (appState.communityRiskService.isLayerVisible)
                    for (final CommunityRiskPoint risk
                        in appState.communityRiskService.approvedRisks)
                      CircleMarker(
                        point: risk.location,
                        radius: risk.radiusMeters.toDouble(),
                        useRadiusInMeter: true,
                        color: _riskSeverityColor(risk.severity)
                            .withValues(alpha: 0.18),
                        borderColor: _riskSeverityColor(risk.severity),
                        borderStrokeWidth: 2.0,
                      ),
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
              // Tuyến đường chỉ đường tới bạn bè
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
                  // Task 4.1: Marker điểm rủi ro cộng đồng đã duyệt (ẩn danh người báo cáo)
                  if (appState.communityRiskService.isLayerVisible)
                    ...appState.communityRiskService.approvedRisks.map((risk) {
                      final color = _riskSeverityColor(risk.severity);
                      return Marker(
                        point: risk.location,
                        width: 36,
                        height: 36,
                        child: GestureDetector(
                          onTap: () {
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
                                        '${risk.categoryLabel} (${risk.severity}): ${risk.title} • Bán kính ${risk.radiusMeters}m',
                                      ),
                                    ),
                                  ],
                                ),
                                duration: const Duration(seconds: 4),
                              ),
                            );
                          },
                          child: Container(
                            decoration: BoxDecoration(
                              color: color,
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 2),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x33000000),
                                  blurRadius: 6,
                                ),
                              ],
                            ),
                            child: const Icon(
                              Icons.warning_amber_rounded,
                              color: Colors.white,
                              size: 18,
                            ),
                          ),
                        ),
                      );
                    }),
                  // Chỉ hiển thị thành viên ĐÃ ĐƯỢC CHẤP THUẬN & có dữ liệu vị trí thực tế
                  // Nếu đang ở chế độ Isolated/Navigation (targetMemberId != null), chỉ hiện đúng người đó
                  ...appState.familyMembers
                      .where(
                        (m) =>
                            m.isAccepted && m.isSharing && m.location != null &&
                            (targetMemberId == null || m.id == targetMemberId),
                      )
                      .map((member) {
                        final bool isSelected = _selectedMemberId == member.id;
                        return Marker(
                          point: member.location!,
                          width: 64,
                          height: 64,
                          child: GestureDetector(
                            onTap: () => _selectMember(member),
                            onLongPress: () => _showMemberBottomSheet(member),
                            child: Stack(
                              alignment: Alignment.center,
                              clipBehavior: Clip.none,
                              children: [
                                if (isSelected)
                                  Container(
                                    width: 62,
                                    height: 62,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: const Color(0xFF007AFF),
                                        width: 3.5,
                                      ),
                                      boxShadow: const [
                                        BoxShadow(
                                          color: Color(0x66007AFF),
                                          blurRadius: 10,
                                          spreadRadius: 2,
                                        ),
                                      ],
                                    ),
                                  ),
                                Container(
                                  width: 50,
                                  height: 50,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: member.avatarColor,
                                    border: Border.all(
                                      color: member.isMocked
                                          ? const Color(0xFFFF9800)
                                          : Colors.white,
                                      width: member.isMocked ? 3.5 : 3,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: member.isMocked
                                            ? const Color(0x66FF9800)
                                            : const Color(0x44000000),
                                        blurRadius: 8,
                                        offset: const Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: ClipOval(
                                    child:
                                        (member.photoUrl != null &&
                                            member.photoUrl!.isNotEmpty)
                                        ? Image.network(
                                            member.photoUrl!,
                                            fit: BoxFit.cover,
                                            errorBuilder:
                                                (context, error, stackTrace) =>
                                                    Center(
                                                      child: Text(
                                                        member.initial,
                                                        style: const TextStyle(
                                                          color: Colors.white,
                                                          fontWeight:
                                                              FontWeight.bold,
                                                          fontSize: 18,
                                                        ),
                                                      ),
                                                    ),
                                          )
                                        : Center(
                                            child: Text(
                                              member.initial,
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontWeight: FontWeight.bold,
                                                fontSize: 18,
                                              ),
                                            ),
                                          ),
                                  ),
                                ),
                                if (member.isMocked)
                                  Positioned(
                                    bottom: -2,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 1.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFFF9800),
                                        borderRadius: BorderRadius.circular(4),
                                        boxShadow: const [
                                          BoxShadow(
                                            color: Colors.black26,
                                            blurRadius: 3,
                                          ),
                                        ],
                                      ),
                                      child: const Text(
                                        'Fake GPS',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 9,
                                          fontWeight: FontWeight.w900,
                                          letterSpacing: 0.3,
                                        ),
                                      ),
                                    ),
                                  ),
                                // Nhãn tên (ưu tiên biệt danh) hiển thị dưới marker
                                Positioned(
                                  bottom: -18,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 1.5,
                                    ),
                                    constraints: const BoxConstraints(
                                      maxWidth: 150,
                                    ),
                                    decoration: BoxDecoration(
                                      color: isSelected
                                          ? const Color(0xFF007AFF)
                                          : Colors.white,
                                      borderRadius: BorderRadius.circular(8),
                                      boxShadow: const [
                                        BoxShadow(
                                          color: Colors.black12,
                                          blurRadius: 3,
                                        ),
                                      ],
                                    ),
                                    child: Text(
                                      '${member.displayName} (${member.relationLabel})',
                                      textAlign: TextAlign.center,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: isSelected
                                            ? Colors.white
                                            : const Color(0xFF18191F),
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }),
                  // User's own live GPS marker — Find My Avatar Pin
                  if (_myLocation != null)
                    Marker(
                      point: _myLocation!,
                      width: 72,
                      height: 82,
                      child: GestureDetector(
                        onTap: _showMyLocationBottomSheet,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Stack(
                              alignment: Alignment.center,
                              children: [
                                Container(
                                  width: 54,
                                  height: 54,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: AppColors.accentBlue
                                        .withValues(alpha: 0.16),
                                  ),
                                ),
                                Container(
                                  width: 42,
                                  height: 42,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: AppColors.brandGradient,
                                    border: Border.all(
                                      color: Colors.white,
                                      width: 3.5,
                                    ),
                                    boxShadow: const [
                                      BoxShadow(
                                        color: Color(0x402563EB),
                                        blurRadius: 12,
                                        offset: Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: const Center(
                                    child: Icon(
                                      Icons.person_rounded,
                                      color: Colors.white,
                                      size: 22,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.surface.withValues(alpha: 0.96),
                                borderRadius: BorderRadius.circular(10),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x180F172A),
                                    blurRadius: 6,
                                    offset: Offset(0, 2),
                                  ),
                                ],
                              ),
                              child: const Text(
                                'Bạn',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.primary,
                                ),
                              ),
                            ),
                          ],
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
                                BoxShadow(color: Colors.black26, blurRadius: 3),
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
          // Floating Map Chrome (Top Bar): Status Capsule bên trái + 2 nút tròn nổi bên phải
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
                            final effectiveRisk =
                                appState.currentAiRisk ??
                                AiRiskAssessment(
                                  score: 0.0,
                                  level: ThreatLevel.low,
                                  contributingFactors: const <String>[],
                                  recommendation:
                                      'Tình trạng bình thường. Tiếp tục duy trì bảo vệ định vị.',
                                  evaluatedAt: DateTime.now(),
                                );
                            return Align(
                              alignment: Alignment.centerLeft,
                              child: Container(
                                padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
                                decoration: BoxDecoration(
                                  color: AppColors.surface.withValues(alpha: 0.94),
                                  borderRadius: BorderRadius.circular(24),
                                  boxShadow: AppColors.ambientShadow,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 8,
                                      height: 8,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: _isMockGps
                                            ? AppColors.warningAmber
                                            : AppColors.safeGreen,
                                      ),
                                    ),
                                    const SizedBox(width: 7),
                                    Flexible(
                                      child: Text(
                                        _myLocation == null
                                            ? 'Đang lấy GPS...'
                                            : (_isMockGps
                                                ? 'GPS giả lập'
                                                : 'GPS xác thực'),
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: _isMockGps
                                              ? const Color(0xFFB45309)
                                              : AppColors.textPrimary,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      width: 1,
                                      height: 16,
                                      color: AppColors.borderLight,
                                    ),
                                    const SizedBox(width: 6),
                                    AiRiskBadge(
                                      assessment: effectiveRisk,
                                      compact: true,
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      AppUiKit.floatingCircleButton(
                        icon: Icons.notifications_none_rounded,
                        tooltip: 'Thông báo & Nhật ký',
                        size: 42,
                        iconColor: const Color(0xFF1E293B),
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
                      AppUiKit.floatingCircleButton(
                        key: const Key('fit_family_btn'),
                        icon: Icons.groups_rounded,
                        tooltip: 'Xem toàn bộ gia đình',
                        size: 42,
                        iconColor: const Color(0xFF1E293B),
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
          // Hàng avatar bạn bè nổi kiểu Bump, ngay dưới thanh trạng thái.
          if (appState.activeDirectionRoute == null)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.only(top: 58),
                  child: BumpFriendRail(
                    members: appState.familyMembers
                        .where((m) => m.isAccepted && m.isSharing)
                        .toList(),
                    selectedMemberId: _selectedMemberId,
                    onMemberTap: _selectMember,
                    onMemberLongPress: _showMemberBottomSheet,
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
                      ? 280
                      : MediaQuery.sizeOf(context).height * 0.25),
              right: 14,
              child: Container(
              decoration: BoxDecoration(
                color: AppColors.surface.withValues(alpha: 0.96),
                borderRadius: BorderRadius.circular(18),
                boxShadow: AppColors.ambientShadow,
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
                      Container(width: 42, height: 1, color: AppColors.divider),
                      Tooltip(
                        message: 'Lớp điểm rủi ro cộng đồng',
                        child: InkWell(
                          key: const Key('community_risk_layer_btn'),
                          onTap: () async {
                            appState.communityRiskService
                                .toggleLayerVisibility();
                            if (appState.communityRiskService.isLayerVisible) {
                              final center =
                                  _myLocation ??
                                  const LatLng(21.0285, 105.8542);
                              await appState.communityRiskService
                                  .fetchApprovedRisksForViewport(
                                    minLat: center.latitude - 0.04,
                                    maxLat: center.latitude + 0.04,
                                    minLng: center.longitude - 0.04,
                                    maxLng: center.longitude + 0.04,
                                  );
                              if (mounted) setState(() {});
                            }
                          },
                          child: Container(
                            width: 42,
                            height: 42,
                            color: appState.communityRiskService.isLayerVisible
                                ? const Color(0xFFFFF7ED)
                                : Colors.transparent,
                            alignment: Alignment.center,
                            child: Icon(
                              Icons.warning_amber_rounded,
                              size: 20,
                              color:
                                  appState.communityRiskService.isLayerVisible
                                  ? const Color(0xFFEA580C)
                                  : AppColors.iconNeutral,
                            ),
                          ),
                        ),
                      ),
                      Container(width: 42, height: 1, color: AppColors.divider),
                      Tooltip(
                        message: 'Báo cáo điểm rủi ro',
                        child: InkWell(
                          key: const Key('report_community_risk_btn'),
                          onTap: () async {
                            final targetLoc =
                                _myLocation ?? const LatLng(21.0285, 105.8542);
                            final submitted = await showReportRiskSheet(
                              context: context,
                              communityRiskService:
                                  appState.communityRiskService,
                              initialLocation: targetLoc,
                            );
                            if (submitted != null && context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Row(
                                    children: [
                                      Icon(
                                        Icons.check_circle_rounded,
                                        color: Colors.white,
                                        size: 18,
                                      ),
                                      SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          'Đã gửi báo cáo rủi ro chờ hệ thống kiểm duyệt an toàn.',
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }
                          },
                          child: const SizedBox(
                            width: 42,
                            height: 42,
                            child: Icon(
                              Icons.add_location_alt_outlined,
                              size: 20,
                              color: AppColors.iconNeutral,
                            ),
                          ),
                        ),
                      ),
                      Container(width: 42, height: 1, color: AppColors.divider),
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
                      Container(width: 42, height: 1, color: AppColors.divider),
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
          
          // Thẻ thành viên nổi kiểu Bump khi một thành viên được chọn.
          if (appState.activeDirectionRoute == null &&
              targetMemberId == null &&
              _selectedMemberId != null &&
              appState.findMemberById(_selectedMemberId!) != null)
            Positioned(
              // Key ổn định để việc hiện/ẩn thẻ không làm lệch element của
              // sheet bên dưới (tránh lỗi controller gắn hai lần).
              key: const ValueKey('bump_member_card_positioned'),
              left: 14,
              right: 72,
              bottom: MediaQuery.sizeOf(context).height * 0.23 + 12,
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
                    onClose: () =>
                        setState(() => _selectedMemberId = null),
                    onDirection: () =>
                        _handleMemberDirection(member, appState),
                    onChat: () => _openMemberChat(member),
                    onDetail: () => _showMemberBottomSheet(member),
                  );
                },
              ),
            ),
          if (appState.activeDirectionRoute != null) ...[
            _buildRouteHazardBanner(appState),
            _ActiveRouteHUD(
              appState: appState,
              route: appState.activeDirectionRoute!,
            ),
          ] else if (targetMemberId != null && targetMemberId != appState.currentUserUid)
            SingleMemberMapCard(
              appState: appState,
              memberId: targetMemberId,
              myLocation: _myLocation,
              onClose: () {
                appState.exitIsolatedMapMode();
                _fitAllFamilyMembers(appState);
              },
            )
          else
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
              onMemberChat: (member) {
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
            onMemberCall: (member) async {
              if (!AppState.isUidLike(member.id)) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Chưa có UID bảo mật để thực hiện cuộc gọi'),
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
                        style: const TextStyle(fontSize: 11.5, color: Colors.red),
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

  const _ActiveRouteHUD({
    required this.appState,
    required this.route,
  });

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
                            ? NetworkImage(member.photoUrl!)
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
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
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
                            label: member?.displayName ?? route.targetMemberName,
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
                        ? NetworkImage(member.photoUrl!)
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
                                  padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text('Đóng', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF475569))),
                                      SizedBox(width: 2),
                                      Icon(Icons.close_rounded, size: 14, color: Color(0xFF475569)),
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
                              const Text(' • ', style: TextStyle(color: Color(0xFF94A3B8))),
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
                            final last = await Geolocator.getLastKnownPosition();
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
                      backgroundColor: const Color(0xFF007AFF).withValues(alpha: 0.08),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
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
