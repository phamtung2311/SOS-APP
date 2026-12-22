import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/presentation/widgets/find_my_draggable_sheet.dart';
import 'package:sos_safe_family/presentation/widgets/journey_tracker_sheet.dart';
import 'package:sos_safe_family/presentation/widgets/member_zenly_card.dart';

FamilyMemberItem _testMember({
  String id = 'm1',
  String name = 'Nguyễn Văn A',
  String? nickname,
  int? battery = 85,
  LatLng? location = const LatLng(21.0300, 105.8500),
  bool isAccepted = true,
  bool isSharing = true,
  bool isMocked = false,
}) {
  return FamilyMemberItem(
    id: id,
    name: name,
    relation: 'Bố',
    avatarColor: const Color(0xFF1E88E5),
    nickname: nickname,
    battery: battery,
    isSharing: isSharing,
    location: location,
    email: 'member@test.com',
    status: isAccepted
        ? MemberConnectionStatus.accepted
        : MemberConnectionStatus.pendingOutgoing,
    isMocked: isMocked,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('FindMyDraggableSheet — Bảng trượt Find My', () {
    testWidgets('1.1 Hiển thị ở trạng thái peek với thanh kéo handle và số lượng thành viên',
        (tester) async {
      final member = _testMember(id: 'm1', name: 'Trần Văn Nam');
      final appState = AppState();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                FindMyDraggableSheet(
                  appState: appState,
                  members: [member],
                  myLocation: const LatLng(21.0285, 105.8542),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      // Kiểm tra sự hiện diện của sheet và thanh kéo handle
      expect(find.byKey(findMySheetKey), findsOneWidget);
      expect(find.byKey(findMyHandleKey), findsOneWidget);

      // Tiêu đề peek và số lượng thành viên
      expect(find.text('Gia đình của bạn'), findsOneWidget);
      expect(find.text('1 người'), findsOneWidget);
      expect(find.text('Tất cả an toàn'), findsOneWidget);

      appState.dispose();
    });

    testWidgets('1.2 Cấu hình snapping chuẩn Aura Safety V2 [0.23, 0.54, 0.86]',
        (tester) async {
      final appState = AppState();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                FindMyDraggableSheet(
                  appState: appState,
                  myLocation: const LatLng(21.0285, 105.8542),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      final sheetFinder = find.byKey(findMySheetKey);
      expect(sheetFinder, findsOneWidget);

      final sheetWidget = tester.widget<DraggableScrollableSheet>(sheetFinder);
      expect(sheetWidget.snap, isTrue);
      expect(sheetWidget.minChildSize, 0.23);
      expect(sheetWidget.maxChildSize, 0.86);
      expect(sheetWidget.snapSizes, const [0.23, 0.54, 0.86]);

      appState.dispose();
    });

    testWidgets('1.3 Thẻ thành viên hiển thị khoảng cách Haversine chính xác từ vị trí người dùng',
        (tester) async {
      // Người dùng tại Hà Nội, người thân cách ~1.1km
      const userLoc = LatLng(21.0285, 105.8542);
      const memberLoc = LatLng(21.0385, 105.8542);
      final member = _testMember(id: 'm1', name: 'Lê Hoàng', location: memberLoc);
      final appState = AppState();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                FindMyDraggableSheet(
                  appState: appState,
                  members: [member],
                  initialChildSize: 0.54,
                  myLocation: userLoc,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Lê Hoàng'), findsOneWidget);
      expect(find.textContaining('Cách 1.1 km'), findsOneWidget);

      appState.dispose();
    });

    testWidgets('1.4 Chip pin hiển thị màu sắc và icon phân cấp (>50% xanh lá, <=20% đỏ)',
        (tester) async {
      final memberHigh = _testMember(id: 'm1', name: 'Người Pin Đầy', battery: 85);
      final memberLow = _testMember(id: 'm2', name: 'Người Pin Yếu', battery: 15);
      final appState = AppState();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                FindMyDraggableSheet(
                  appState: appState,
                  members: [memberHigh, memberLow],
                  initialChildSize: 0.54,
                  myLocation: const LatLng(21.0285, 105.8542),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('85%'), findsOneWidget);
      expect(find.text('15%'), findsOneWidget);

      // Pin 15% phải hiển thị badge peek "Pin yếu"
      expect(find.text('Pin yếu'), findsOneWidget);

      // Kiểm tra helper batteryColor
      expect(MemberZenlyCard.batteryColor(85), AppColors.emeraldGreen);
      expect(MemberZenlyCard.batteryColor(15), const Color(0xFFEF4444));

      appState.dispose();
    });

    testWidgets('1.5 Huy hiệu Fake GPS hiển thị khi thành viên có isMocked = true',
        (tester) async {
      final mockMember = _testMember(id: 'm1', name: 'Kẻ Giả Mạo', isMocked: true);
      final appState = AppState();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                FindMyDraggableSheet(
                  appState: appState,
                  members: [mockMember],
                  initialChildSize: 0.54,
                  myLocation: const LatLng(21.0285, 105.8542),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Fake GPS'), findsOneWidget);
      expect(find.text('Cảnh báo Fake GPS'), findsOneWidget);

      appState.dispose();
    });

    testWidgets('1.6 Các nút hành động nhanh (Định vị, Chat E2EE, Gọi thoại) kích hoạt callback chính xác',
        (tester) async {
      final member = _testMember(id: 'm1', name: 'Mẹ Yêu');
      final appState = AppState();

      FamilyMemberItem? locatedMember;
      FamilyMemberItem? chattedMember;
      FamilyMemberItem? calledMember;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                FindMyDraggableSheet(
                  appState: appState,
                  members: [member],
                  initialChildSize: 0.54,
                  myLocation: const LatLng(21.0285, 105.8542),
                  onMemberLocate: (m) => locatedMember = m,
                  onMemberChat: (m) => chattedMember = m,
                  onMemberCall: (m) => calledMember = m,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      // Bấm nút Định vị (cuộn vào tầm nhìn như người dùng thật)
      await tester.ensureVisible(find.byKey(findMyMemberLocateKey('m1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(findMyMemberLocateKey('m1')));
      await tester.pump();
      expect(locatedMember?.id, 'm1');

      // Bấm nút Chat E2EE
      await tester.tap(find.byKey(findMyMemberChatKey('m1')));
      await tester.pump();
      expect(chattedMember?.id, 'm1');

      // Bấm nút Gọi thoại
      await tester.tap(find.byKey(findMyMemberCallKey('m1')));
      await tester.pump();
      expect(calledMember?.id, 'm1');

      appState.dispose();
    });

    testWidgets('1.7 Tab Vùng an toàn hiển thị danh sách geofences và hỗ trợ toggle bật/tắt',
        (tester) async {
      final appState = AppState();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                FindMyDraggableSheet(
                  appState: appState,
                  initialChildSize: 0.54,
                  myLocation: const LatLng(21.0285, 105.8542),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      // Chuyển sang Tab 1: Vùng an toàn
      await tester.ensureVisible(find.byKey(findMyTabGeofencesKey));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(findMyTabGeofencesKey));
      await tester.pumpAndSettle();

      expect(find.text('Nhà riêng'), findsOneWidget);
      expect(find.textContaining('Bán kính: 100m'), findsOneWidget);

      // Thử toggle switch vùng an toàn
      final switchFinder = find.byKey(findMyGeofenceSwitchKey('fence_home'));
      expect(switchFinder, findsOneWidget);

      await tester.tap(switchFinder);
      await tester.pump();

      // Sau khi toggle, cờ isEnabled đổi từ true sang false
      expect(appState.geofences.first.isEnabled, isFalse);

      appState.dispose();
    });

    testWidgets('1.8 Hành trình đang kích hoạt hiển thị JourneyTrackerSheet nhúng với ETA và khoảng cách',
        (tester) async {
      final appState = AppState();
      await appState.startJourney(
        destinationName: 'Sân bay Nội Bài',
        destLatitude: 21.2187,
        destLongitude: 105.8042,
        estimatedArrival: DateTime.now().add(const Duration(minutes: 45)),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                FindMyDraggableSheet(
                  appState: appState,
                  myLocation: const LatLng(21.0300, 105.8500),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      // Phải có JourneyTrackerSheet nhúng
      expect(find.byKey(journeyTrackerSheetKey), findsOneWidget);
      expect(find.text('Sân bay Nội Bài'), findsOneWidget);
      expect(find.byKey(journeyEtaTextKey), findsOneWidget);
      expect(find.byKey(journeyDistanceTextKey), findsOneWidget);

      // Peek badge báo đang theo dõi lộ trình
      expect(find.text('Đang theo dõi lộ trình'), findsOneWidget);

      appState.dispose();
    });

    testWidgets('1.9 Hành trình bị lệch (deviated) hiển thị dải cảnh báo đỏ',
        (tester) async {
      final appState = AppState();
      await appState.startJourney(
        destinationName: 'Bến xe Mỹ Đình',
        destLatitude: 21.0285,
        destLongitude: 105.7780,
        estimatedArrival: DateTime.now().add(const Duration(minutes: 20)),
      );

      // Bước 1: Vị trí ban đầu
      final pos1 = Position(
        latitude: 21.0350,
        longitude: 105.8350,
        timestamp: DateTime.now(),
        accuracy: 5.0,
        altitude: 10.0,
        altitudeAccuracy: 1.0,
        heading: 45.0,
        headingAccuracy: 1.0,
        speed: 8.33,
        speedAccuracy: 0.5,
      );
      await appState.updateJourneyLocation(pos1);

      // Bước 2: Di chuyển lệch mạnh (> 1.5km)
      final posDeviated = Position(
        latitude: 21.0200,
        longitude: 105.8650,
        timestamp: DateTime.now(),
        accuracy: 5.0,
        altitude: 10.0,
        altitudeAccuracy: 1.0,
        heading: 90.0,
        headingAccuracy: 1.0,
        speed: 10.0,
        speedAccuracy: 0.5,
      );
      await appState.updateJourneyLocation(posDeviated);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                FindMyDraggableSheet(
                  appState: appState,
                  myLocation: const LatLng(21.0200, 105.8000),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(journeyDeviationWarningKey), findsOneWidget);
      expect(find.text('Lệch lộ trình'), findsOneWidget);

      appState.dispose();
    });

    testWidgets('1.10 Segmented tabs chuyển đổi mượt mà giữa các mục',
        (tester) async {
      final appState = AppState();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                FindMyDraggableSheet(
                  appState: appState,
                  members: const [],
                  geofences: const [],
                  initialChildSize: 0.54,
                  myLocation: const LatLng(21.0285, 105.8542),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      // Tab Người thân trống
      expect(find.text('Chưa có người thân nào kết nối hoặc chia sẻ vị trí.'), findsOneWidget);

      // Chuyển sang Tab Vùng an toàn
      await tester.tap(find.byKey(findMyTabGeofencesKey));
      await tester.pumpAndSettle();
      expect(find.text('Chưa thiết lập vùng an toàn nào.'), findsOneWidget);

      // Chuyển sang Tab Hành trình
      await tester.tap(find.byKey(findMyTabJourneyKey));
      await tester.pumpAndSettle();
      expect(find.text('Chưa có hành trình nào đang chạy'), findsOneWidget);
      expect(find.text('Chia sẻ hành trình mới'), findsOneWidget);

      appState.dispose();
    });

    testWidgets('1.11 Layout an toàn không RenderFlex overflow trên màn hình 390x844 (iPhone 13/14)',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final member = _testMember(
        id: 'm_responsive_390',
        name: 'Nguyễn Trường Giang',
        battery: 78,
        location: const LatLng(21.0350, 105.8500),
      );
      final appState = AppState();

      bool located = false;
      bool chatted = false;
      bool called = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                FindMyDraggableSheet(
                  appState: appState,
                  members: [member],
                  initialChildSize: 0.54,
                  myLocation: const LatLng(21.0285, 105.8542),
                  onMemberLocate: (m) => located = true,
                  onMemberChat: (m) => chatted = true,
                  onMemberCall: (m) => called = true,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Khẳng định 0 lỗi RenderFlex overflow
      expect(tester.takeException(), isNull);

      // Xác minh cả 3 nút pill hành động hiển thị và tương tác được
      final locateFinder = find.byKey(findMyMemberLocateKey(member.id));
      final chatFinder = find.byKey(findMyMemberChatKey(member.id));
      final callFinder = find.byKey(findMyMemberCallKey(member.id));

      expect(locateFinder, findsOneWidget);
      expect(chatFinder, findsOneWidget);
      expect(callFinder, findsOneWidget);

      await tester.tap(locateFinder);
      await tester.tap(chatFinder);
      await tester.tap(callFinder);

      expect(located, isTrue);
      expect(chatted, isTrue);
      expect(called, isTrue);

      appState.dispose();
    });

    testWidgets('1.12 Layout an toàn không RenderFlex overflow trên màn hình siêu hẹp 320x568 (iPhone SE)',
        (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final member = _testMember(
        id: 'm_responsive_320',
        name: 'Phạm Hồng Nhung Siêu Dài Tên',
        battery: 15,
        location: const LatLng(21.0400, 105.8500),
        isMocked: true,
      );
      final appState = AppState();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                FindMyDraggableSheet(
                  appState: appState,
                  members: [member],
                  initialChildSize: 0.54,
                  myLocation: const LatLng(21.0285, 105.8542),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Không có lỗi RenderFlex overflow
      expect(tester.takeException(), isNull);

      // Thẻ Fake GPS và 3 pill hành động đều hiển thị trơn tru
      expect(find.text('Fake GPS'), findsAtLeastNWidgets(1));
      expect(find.byKey(findMyMemberLocateKey(member.id)), findsOneWidget);
      expect(find.byKey(findMyMemberChatKey(member.id)), findsOneWidget);
      expect(find.byKey(findMyMemberCallKey(member.id)), findsOneWidget);

      appState.dispose();
    });

    testWidgets('1.13 Peek Header an toàn không tràn trên 320x568 khi có thông báo hành trình đang chạy',
        (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final appState = AppState();
      await appState.startJourney(
        destinationName: 'Trường Đại học Bách Khoa Hà Nội',
        destLatitude: 21.0050,
        destLongitude: 105.8430,
        estimatedArrival: DateTime.now().add(const Duration(minutes: 30)),
      );

      final member = _testMember(id: 'm1', name: 'Nguyễn Văn A');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                FindMyDraggableSheet(
                  appState: appState,
                  members: [member],
                  initialChildSize: 0.23,
                  myLocation: const LatLng(21.0285, 105.8542),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Khẳng định 0 lỗi RenderFlex overflow
      expect(tester.takeException(), isNull);
      expect(find.text('Đang theo dõi lộ trình'), findsOneWidget);
      expect(find.text('Gia đình của bạn'), findsOneWidget);

      appState.dispose();
    });

    testWidgets('1.14 Peek Header và Tab Vùng an toàn không tràn trên 320x568 khi có cảnh báo Fake GPS',
        (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final member = _testMember(
        id: 'm_mocked',
        name: 'Trần Văn Nam',
        isMocked: true,
      );
      final appState = AppState();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                FindMyDraggableSheet(
                  appState: appState,
                  members: [member],
                  initialChildSize: 0.23,
                  myLocation: const LatLng(21.0285, 105.8542),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Cảnh báo Fake GPS'), findsOneWidget);

      appState.dispose();
    });

    testWidgets(
        '1.15 Vuốt tiêu đề "Vòng tròn gia đình" lên (cả vuốt nhanh lẫn kéo chậm dừng chuột) giữ nguyên nấc trên, không tự tụt xuống',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final m1 = _testMember(id: 'm1', name: 'Tùng Phạm Văn');
      final m2 = _testMember(id: 'm2', name: 'Thành viên M2');
      final appState = AppState();
      final controller = DraggableScrollableController();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                FindMyDraggableSheet(
                  appState: appState,
                  sheetController: controller,
                  members: [m1, m2],
                  initialChildSize: 0.23,
                  myLocation: const LatLng(21.0285, 105.8542),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.size, closeTo(0.23, 0.01));

      // Kéo chậm (dừng chuột trước khi thả -> velocity = 0) từ 0.23 lên ~90px (< nửa quãng đường tới 0.54)
      final headerFinder = find.text('Gia đình của bạn');
      final gesture1 = await tester.startGesture(tester.getCenter(headerFinder));
      for (int i = 0; i < 6; i++) {
        await gesture1.moveBy(const Offset(0, -15));
        await tester.pump(const Duration(milliseconds: 16));
      }
      // Dừng yên 200ms mô phỏng chuột dừng lại trước khi nhả click
      await tester.pump(const Duration(milliseconds: 200));
      await gesture1.up();
      await tester.pumpAndSettle();

      // Phải chốt lên 0.54 chứ KHÔNG tự tụt về 0.23
      expect(controller.size, closeTo(0.54, 0.01));

      // Tiếp tục kéo tiêu đề "Vòng tròn gia đình" từ 0.54 lên ~100px rồi dừng chuột nhả ra
      final gesture2 = await tester.startGesture(tester.getCenter(headerFinder));
      for (int i = 0; i < 6; i++) {
        await gesture2.moveBy(const Offset(0, -17));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump(const Duration(milliseconds: 200));
      await gesture2.up();
      await tester.pumpAndSettle();

      // Phải chốt lên 0.86 chứ KHÔNG tự tụt ngược về 0.54
      expect(controller.size, closeTo(0.86, 0.01));

      // Vuốt xuống lại từ 0.86 -> 0.54 hoạt động mượt
      await tester.drag(headerFinder, const Offset(0, 120));
      await tester.pumpAndSettle();
      expect(controller.size, closeTo(0.54, 0.01));

      controller.dispose();
      appState.dispose();
    });

    testWidgets(
      '1.9 Nút ? mở bảng Hướng dẫn dùng Bản đồ gia đình và đóng bằng Đã hiểu',
      (tester) async {
        final appState = AppState();

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Stack(
                children: [
                  FindMyDraggableSheet(
                    appState: appState,
                    initialChildSize: 0.54,
                    myLocation: const LatLng(21.0285, 105.8542),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.byKey(findMyQuickGuideButtonKey), findsOneWidget);
        await tester.tap(find.byKey(findMyQuickGuideButtonKey));
        await tester.pumpAndSettle();

        expect(find.text('Hướng dẫn dùng Bản đồ gia đình'), findsOneWidget);
        expect(find.text('Nút nhóm người (góc trên phải)'), findsOneWidget);
        expect(find.text('Tab Vùng an toàn (Geofence)'), findsOneWidget);

        await tester.tap(find.text('Đã hiểu'));
        await tester.pumpAndSettle();

        expect(find.text('Hướng dẫn dùng Bản đồ gia đình'), findsNothing);
        appState.dispose();
      },
    );

    testWidgets(
      '1.10 Vùng an toàn cá nhân hiển thị ghi chú, hỗ trợ cập nhật và xóa có xác nhận',
      (tester) async {
        final appState = AppState();
        final initialCount = appState.geofences.length;
        expect(initialCount, greaterThanOrEqualTo(2));

        // Kiểm tra hàm updateGeofence trên AppState
        final first = appState.geofences.first;
        appState.updateGeofence(
          first.copyWith(name: 'Nhà mới', radiusMeters: 250, radiusKm: 0.25),
        );
        expect(appState.geofences.first.name, 'Nhà mới');
        expect(appState.geofences.first.effectiveRadiusMeters, 250);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Stack(
                children: [
                  FindMyDraggableSheet(
                    appState: appState,
                    initialChildSize: 0.86,
                    myLocation: const LatLng(21.0285, 105.8542),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();

        await tester.tap(find.byKey(findMyTabGeofencesKey));
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Chạm tên vùng để xem trên bản đồ'),
          findsOneWidget,
        );
        expect(find.text('Nhà mới'), findsOneWidget);
        expect(find.byKey(findMyGeofenceEditKey(first.id)), findsOneWidget);
        expect(find.byKey(findMyGeofenceDeleteKey(first.id)), findsOneWidget);

        // Bấm xóa -> xuất hiện hộp thoại xác nhận -> bấm Xóa
        await tester.tap(find.byKey(findMyGeofenceDeleteKey(first.id)));
        await tester.pumpAndSettle();

        expect(find.text('Xóa vùng an toàn?'), findsOneWidget);
        await tester.tap(find.text('Xóa'));
        await tester.pumpAndSettle();

        expect(appState.geofences.length, initialCount - 1);
        expect(find.text('Nhà mới'), findsNothing);

        appState.dispose();
      },
    );

    testWidgets(
      '1.11 Peek Header đổi sang Cảnh báo SOS (đỏ) thay vì Tất cả an toàn khi có SOS hoạt động',
      (tester) async {
        final appState = AppState();
        await appState.activateSos(
          lat: 21.0285,
          lng: 105.8542,
          isMocked: false,
          senderName: 'Con',
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Stack(
                children: [
                  FindMyDraggableSheet(
                    appState: appState,
                    initialChildSize: 0.54,
                    myLocation: const LatLng(21.0285, 105.8542),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('Cảnh báo SOS'), findsOneWidget);
        expect(find.text('Tất cả an toàn'), findsNothing);

        appState.dispose();
      },
    );
  });
}
