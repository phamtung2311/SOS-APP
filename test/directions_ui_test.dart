import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/direction_route.dart';
import 'package:sos_safe_family/presentation/screens/safety_map_screen.dart';
import 'package:sos_safe_family/presentation/widgets/direction_choice_modal.dart';
import 'package:sos_safe_family/presentation/widgets/find_my_draggable_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('R3: Directions UI Widget Tests', () {
    const startLoc = LatLng(21.0285, 105.8542);
    const destLoc = LatLng(21.0370, 105.8340);

    final testMember = FamilyMemberItem(
      id: 'member_dir_1',
      name: 'Thu Trang',
      relation: 'Người thân',
      avatarColor: const Color(0xFF007AFF),
      isSharing: true,
      location: destLoc,
    );

    testWidgets('1. DirectionChoiceModal renders both navigation options and calls callbacks', (tester) async {
      bool inAppTriggered = false;
      bool googleMapsTriggered = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () {
                    showDirectionChoiceModal(
                      context: ctx,
                      member: testMember,
                      myLocation: startLoc,
                      onInAppDirections: () {
                        inAppTriggered = true;
                      },
                      onGoogleMapsDirections: () {
                        googleMapsTriggered = true;
                      },
                    );
                  },
                  child: const Text('Mở Modal'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Mở modal
      await tester.tap(find.text('Mở Modal'));
      await tester.pumpAndSettle();

      expect(find.byKey(directionModalKey), findsOneWidget);
      expect(find.text('Chỉ đường tới Thu Trang'), findsOneWidget);
      expect(find.byKey(directionInAppOptionKey), findsOneWidget);
      expect(find.byKey(directionGoogleMapsOptionKey), findsOneWidget);

      // Chạm chọn "Chỉ đường trong ứng dụng"
      await tester.tap(find.byKey(directionInAppOptionKey));
      await tester.pumpAndSettle();

      expect(inAppTriggered, isTrue);
      expect(find.byKey(directionModalKey), findsNothing);

      // Mở lại modal để thử nghiệm tuỳ chọn Google Maps
      await tester.tap(find.text('Mở Modal'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(directionGoogleMapsOptionKey));
      await tester.pumpAndSettle();

      expect(googleMapsTriggered, isTrue);
      expect(find.byKey(directionModalKey), findsNothing);
    });

    testWidgets('2. FindMyDraggableSheet displays "Chỉ đường" pill for active friends', (tester) async {
      final appState = AppState();
      bool directionPillTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                FindMyDraggableSheet(
                  appState: appState,
                  myLocation: startLoc,
                  members: [testMember],
                  initialChildSize: 0.48,
                  onMemberDirection: (m) {
                    directionPillTapped = true;
                  },
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(findMyMemberDirectionKey(testMember.id)), findsOneWidget);
      expect(find.text('Chỉ đường'), findsOneWidget);

      // Sheet kiểu Bump nổi trên dock (margin đáy) nên ở khung test thấp
      // nút có thể nằm dưới mép sheet: cuộn vào tầm nhìn như người dùng thật.
      await tester.ensureVisible(find.byKey(findMyMemberDirectionKey(testMember.id)));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(findMyMemberDirectionKey(testMember.id)));
      await tester.pumpAndSettle();

      expect(directionPillTapped, isTrue);
    });

    testWidgets('3. MapScreen renders _ActiveRouteHUD when activeDirectionRoute exists and close button clears route', (tester) async {
      final appState = AppState();
      final activeRoute = DirectionRoute(
        targetMemberId: 'member_dir_1',
        targetMemberName: 'Thu Trang',
        startLocation: startLoc,
        destinationLocation: destLoc,
        points: const [startLoc, destLoc],
        distanceMeters: 1500,
        durationSeconds: 360,
      );

      appState.setDirectionRoute(activeRoute);

      await tester.pumpWidget(
        MaterialApp(
          home: AppScope(
            state: appState,
            child: const MapScreen(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      // Kiểm tra HUD xuất hiện với thông tin tuyến đường
      expect(find.text('Đang chỉ đường tới Thu Trang'), findsOneWidget);
      expect(find.text('~6 phút'), findsOneWidget);
      expect(find.text('• 1.5 km'), findsOneWidget);
      expect(find.text('Bắt đầu đi'), findsOneWidget);
      expect(find.text('Kết thúc'), findsOneWidget);

      // Chạm nút đóng (Kết thúc)
      await tester.tap(find.text('Kết thúc'));
      await tester.pump(const Duration(milliseconds: 200));

      // Tuyến đường được giải phóng khỏi appState
      expect(appState.activeDirectionRoute, isNull);
      expect(find.text('Đang chỉ đường tới Thu Trang'), findsNothing);
    });
  });
}
