import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/geofence.dart';
import 'package:sos_safe_family/data/services/geofence_service.dart';
import 'package:sos_safe_family/presentation/screens/member_detail_screen.dart';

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

  test('maxOutsideMinutes delays alert until exceeded and resets when re-entering safe zone', () {
    const home = Geofence(
      id: 'z_home_timed',
      name: 'Nhà riêng',
      zoneType: 'home',
      centerLatitude: 20.9752,
      centerLongitude: 105.7885,
      radiusMeters: 500,
      radiusKm: 0.5,
      isInside: true,
      maxOutsideMinutes: 5,
      cooldownMinutes: 5,
    );
    const insidePos = LatLng(20.9753, 105.7886);
    const outsidePos = LatLng(21.0300, 105.9200);
    final outsideSince = <String, DateTime>{};
    final lastAlerts = <String, DateTime>{};

    // t = 08:00: Con vừa rời khỏi vùng -> ghi nhận mốc outsideSince, chưa cảnh báo
    final t0 = GeofenceService.evaluateGuardianZones(
      currentPos: outsidePos,
      zones: const [home],
      outsideSinceByZoneId: outsideSince,
      lastAlertByZoneId: lastAlerts,
      now: DateTime(2026, 12, 21, 8, 0),
    );
    expect(t0.isAnyZoneSafe, isFalse);
    expect(t0.alerts, isEmpty);
    expect(outsideSince['z_home_timed'], DateTime(2026, 12, 21, 8, 0));

    // t = 08:04 (mới 4 phút < 5 phút): vẫn chưa cảnh báo
    final t4 = GeofenceService.evaluateGuardianZones(
      currentPos: outsidePos,
      zones: t0.updatedZones,
      outsideSinceByZoneId: outsideSince,
      lastAlertByZoneId: lastAlerts,
      now: DateTime(2026, 12, 21, 8, 4),
    );
    expect(t4.alerts, isEmpty);

    // t = 08:04:30: Con quay lại vùng an toàn trước hạn -> reset outsideSince
    final returned = GeofenceService.evaluateGuardianZones(
      currentPos: insidePos,
      zones: t4.updatedZones,
      outsideSinceByZoneId: outsideSince,
      lastAlertByZoneId: lastAlerts,
      now: DateTime(2026, 12, 21, 8, 4, 30),
    );
    expect(returned.isAnyZoneSafe, isTrue);
    expect(outsideSince.containsKey('z_home_timed'), isFalse);

    // t = 08:10: Con rời vùng lần nữa -> tính lại từ 08:10, chưa cảnh báo
    final leaveAgain = GeofenceService.evaluateGuardianZones(
      currentPos: outsidePos,
      zones: returned.updatedZones,
      outsideSinceByZoneId: outsideSince,
      lastAlertByZoneId: lastAlerts,
      now: DateTime(2026, 12, 21, 8, 10),
    );
    expect(leaveAgain.alerts, isEmpty);
    expect(outsideSince['z_home_timed'], DateTime(2026, 12, 21, 8, 10));

    // t = 08:15 (đủ 5 phút ở ngoài vùng): kích hoạt cảnh báo!
    final overdue = GeofenceService.evaluateGuardianZones(
      currentPos: outsidePos,
      zones: leaveAgain.updatedZones,
      outsideSinceByZoneId: outsideSince,
      lastAlertByZoneId: lastAlerts,
      now: DateTime(2026, 12, 21, 8, 15),
    );
    expect(overdue.alerts.length, 1);
    expect(overdue.alerts.first.zone.id, 'z_home_timed');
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
      relation: 'Người thân',
      status: MemberConnectionStatus.accepted,
    );

    // Đánh dấu Mẹ đang khóa giám hộ -> Con không thể tắt chia sẻ với Mẹ
    appState.markMemberGuardedForTest('ParentUid000000000001', guarded: true);
    final tryBlockParent = await appState.toggleMemberSharing('ParentUid000000000001', false);
    expect(tryBlockParent, isFalse);
    expect(appState.hasGuardianLock, isTrue);
    expect(appState.findMemberById('ParentUid000000000001')!.canViewMyLocation, isTrue);

    // Người thân không bị khóa -> Con tự do tắt / bật
    final friendBlocked = await appState.toggleMemberSharing('FriendUid000000000002', false);
    expect(friendBlocked, isTrue);
    expect(appState.findMemberById('FriendUid000000000002')!.canViewMyLocation, isFalse);

    final friendAllowed = await appState.toggleMemberSharing('FriendUid000000000002', true);
    expect(friendAllowed, isTrue);
    expect(appState.findMemberById('FriendUid000000000002')!.canViewMyLocation, isTrue);
    appState.dispose();
  });

  test('AppState.revokeGuardianRole allows Guardian to revoke but blocks guarded Child', () async {
    final appState = AppState();
    appState.addFamilyMember(
      uid: 'ChildUid0000000000001',
      name: 'Bé Bi',
      relation: 'Con',
      status: MemberConnectionStatus.accepted,
    );
    appState.addFamilyMember(
      uid: 'ParentUid000000000002',
      name: 'Bố Hùng',
      relation: 'Bố',
      status: MemberConnectionStatus.accepted,
    );

    // 1. Khi tôi là Người giám hộ của Bé Bi -> được phép hủy tư cách giám hộ
    appState.markOutgoingGuardianForTest(
      'ChildUid0000000000001',
      isGuardian: true,
      locked: true,
      status: 'active',
    );
    await appState.revokeGuardianRole('ChildUid0000000000001');
    final childAfter = appState.findMemberById('ChildUid0000000000001')!;
    expect(childAfter.isGuardian, isFalse);
    expect(childAfter.outgoingGuardianLocked, isFalse);
    expect(childAfter.outgoingGuardianStatus, 'none');

    // 2. Khi tôi là Con đang bị Bố Hùng giám hộ -> KHÔNG được phép hủy tư cách của Bố
    appState.markMemberGuardedForTest('ParentUid000000000002', guarded: true);
    await expectLater(
      () => appState.revokeGuardianRole('ParentUid000000000002'),
      throwsA(isA<StateError>()),
    );
    expect(
      appState.findMemberById('ParentUid000000000002')!.isGuardedByMember,
      isTrue,
    );

    appState.dispose();
  });

  testWidgets('MemberDetailScreen shows revoke button for Guardian and locked notice (no revoke) for Child', (
    WidgetTester tester,
  ) async {
    final appState = AppState();
    appState.addFamilyMember(
      uid: 'ChildUid0000000000001',
      name: 'Bé Bi',
      relation: 'Con',
      status: MemberConnectionStatus.accepted,
    );
    appState.markOutgoingGuardianForTest(
      'ChildUid0000000000001',
      isGuardian: true,
      locked: true,
      status: 'active',
    );

    // A. Màn hình phía Người giám hộ: có nút Hủy tư cách người giám hộ
    final child = appState.findMemberById('ChildUid0000000000001')!;
    await tester.pumpWidget(
      AppScope(
        state: appState,
        child: MaterialApp(home: MemberDetailScreen(member: child)),
      ),
    );
    await tester.pumpAndSettle();

    final revokeBtn = find.byKey(const Key('revoke_guardian_button'));
    expect(revokeBtn, findsOneWidget);
    expect(find.byKey(const Key('guarded_by_member_lock_card')), findsNothing);

    await tester.ensureVisible(revokeBtn);
    await tester.tap(revokeBtn);
    await tester.pumpAndSettle();
    expect(find.text('Hủy tư cách người giám hộ?'), findsOneWidget);

    await tester.tap(find.text('Xác nhận hủy'));
    await tester.pumpAndSettle();
    expect(appState.findMemberById('ChildUid0000000000001')!.outgoingGuardianLocked, isFalse);
    expect(find.byKey(const Key('revoke_guardian_button')), findsNothing);

    // B. Màn hình phía Con cái đang bị giám hộ: có thẻ khóa, KHÔNG có nút hủy tư cách giám hộ
    appState.addFamilyMember(
      uid: 'ParentUid000000000002',
      name: 'Bố Hùng',
      relation: 'Bố',
      status: MemberConnectionStatus.accepted,
    );
    appState.markMemberGuardedForTest('ParentUid000000000002', guarded: true);
    final parent = appState.findMemberById('ParentUid000000000002')!;

    await tester.pumpWidget(
      AppScope(
        state: appState,
        child: MaterialApp(home: MemberDetailScreen(member: parent)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('guarded_by_member_lock_card')), findsOneWidget);
    expect(find.byKey(const Key('revoke_guardian_button')), findsNothing);
    expect(find.byKey(const Key('cancel_guardian_request_button')), findsNothing);

    appState.dispose();
  });
}
