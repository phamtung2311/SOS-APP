import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/geofence.dart';
import 'package:sos_safe_family/data/services/geofence_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('guardian safe zone computes distance and km threshold', () {
    const fence = Geofence(
      id: 'home',
      name: 'Nhà',
      centerLatitude: 21.0285,
      centerLongitude: 105.8542,
      radiusMeters: 100,
      radiusKm: 0.5,
      guardianUid: 'parent',
      targetUid: 'child',
    );
    final position = LatLng(21.0375, 105.8542);
    expect(GeofenceService.distanceKm(position, fence), greaterThan(0.9));
    expect(GeofenceService.exceedsRadiusKm(position, fence), isTrue);
  });

  test('inside state prevents repeated transition events', () {
    const fence = Geofence(
      id: 'school',
      name: 'Trường',
      centerLatitude: 21,
      centerLongitude: 105,
      radiusMeters: 100,
      isInside: true,
    );
    final near = LatLng(21.0001, 105);
    expect(
      GeofenceService.evaluateTransitions(
        currentPos: near,
        fences: const [fence],
        hysteresisMeters: 0,
      ),
      isEmpty,
    );
  });

  test('multi-zone evaluation: safe inside school even when outside home, alerts when outside all', () {
    // Nhà ở Hồ Văn Quán (20.9752, 105.7885), bán kính 0.5 km
    // Trường ở Hồ Tây (21.0575, 105.8185), bán kính 1.0 km
    const home = Geofence(
      id: 'z_home',
      name: 'Nhà riêng',
      zoneType: 'home',
      centerLatitude: 20.9752,
      centerLongitude: 105.7885,
      radiusMeters: 500,
      radiusKm: 0.5,
      isInside: true,
    );
    const school = Geofence(
      id: 'z_school',
      name: 'Trường học',
      zoneType: 'school',
      centerLatitude: 21.0575,
      centerLongitude: 105.8185,
      radiusMeters: 1000,
      radiusKm: 1.0,
      isInside: false,
    );

    // 1. Con di chuyển đến ngay Trường học -> không báo rời vùng vì đang ở trong vùng Trường
    final atSchool = GeofenceService.evaluateGuardianZones(
      currentPos: const LatLng(21.0576, 105.8186),
      zones: const [home, school],
      now: DateTime(2026, 11, 26, 8, 0),
    );
    expect(atSchool.isAnyZoneSafe, isTrue);
    expect(atSchool.alerts, isEmpty);

    // 2. Con rời xa khỏi cả Nhà lẫn Trường (ví dụ ở Gia Lâm ~ 21.0300, 105.9200) -> kích hoạt cảnh báo
    final farAway = GeofenceService.evaluateGuardianZones(
      currentPos: const LatLng(21.0300, 105.9200),
      zones: atSchool.updatedZones,
      now: DateTime(2026, 11, 26, 8, 10),
    );
    expect(farAway.isAnyZoneSafe, isFalse);
    expect(farAway.alerts.length, 1);
    expect(farAway.alerts.first.zone.id, 'z_school');
    expect(farAway.alerts.first.distanceKm, greaterThan(5.0));

    // 3. Trong thời gian cooldown (2 phút sau) -> không spam thêm cảnh báo cho z_school
    final withinCooldown = GeofenceService.evaluateGuardianZones(
      currentPos: const LatLng(21.0320, 105.9250),
      zones: farAway.updatedZones,
      lastAlertByZoneId: {'z_school': DateTime(2026, 11, 26, 8, 10)},
      now: DateTime(2026, 11, 26, 8, 12),
    );
    expect(withinCooldown.alerts, isEmpty);
  });

  test('AppState locks privacy toggle for guarded parent while allowing toggle for friends', () async {
    final appState = AppState();
    appState.addFamilyMember(
      uid: 'ParentUid000000000001',
      name: 'Mẹ Yêu',
      relation: 'Mẹ',
      status: MemberConnectionStatus.accepted,
    );
    appState.addFamilyMember(
      uid: 'FriendUid000000000002',
      name: 'Bạn Thân',
      relation: 'Bạn bè',
      status: MemberConnectionStatus.accepted,
    );

    // Đánh dấu Mẹ đang khóa giám hộ -> Con không thể tắt chia sẻ với Mẹ
    appState.markMemberGuardedForTest('ParentUid000000000001', guarded: true);
    final tryBlockParent = await appState.toggleMemberSharing('ParentUid000000000001', false);
    expect(tryBlockParent, isFalse);
    expect(appState.hasGuardianLock, isTrue);
    expect(appState.findMemberById('ParentUid000000000001')!.canViewMyLocation, isTrue);

    // Bạn bè không bị khóa -> Con tự do tắt / bật
    final friendBlocked = await appState.toggleMemberSharing('FriendUid000000000002', false);
    expect(friendBlocked, isTrue);
    expect(appState.findMemberById('FriendUid000000000002')!.canViewMyLocation, isFalse);

    final friendAllowed = await appState.toggleMemberSharing('FriendUid000000000002', true);
    expect(friendAllowed, isTrue);
    expect(appState.findMemberById('FriendUid000000000002')!.canViewMyLocation, isTrue);
    appState.dispose();
  });
}
