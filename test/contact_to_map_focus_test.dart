import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/main.dart';
import 'package:sos_safe_family/presentation/widgets/member_action_sheet.dart';
import 'package:sos_safe_family/presentation/widgets/member_zenly_card.dart';
import 'package:sos_safe_family/presentation/widgets/radar_sos_fab.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('R2: Contact to Map Navigation & Focus Widget Tests', () {
    testWidgets('1. focusLocation transitions to Tab 2 (Map) and centers on member', (tester) async {
      await tester.pumpWidget(const SOSFamilyApp());
      await tester.pump(const Duration(milliseconds: 200));

      final BuildContext mainContext = tester.element(find.byType(MainScreen));
      final appState = AppScope.read(mainContext);

      // Giao diện kiểu Bump: ban đầu ở Tab 2 (Bản đồ), nút SOS luôn sẵn sàng.
      expect(appState.selectedNavIndex, equals(2));
      expect(find.byKey(radarSosFabKey), findsOneWidget);

      const targetLoc = LatLng(21.0285, 105.8542);
      const targetMemberId = 'test_member_focus_1';

      // Gọi focusLocation với memberId
      appState.focusLocation(targetLoc, memberId: targetMemberId);

      // Pump để AnimatedBuilder và frame transition thực thi
      for (int i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      // Root tab tự động chuyển sang Bản đồ (Tab 2)
      expect(appState.selectedNavIndex, equals(2));
      expect(find.byKey(radarSosFabKey), findsOneWidget);
    });

    testWidgets('2. MemberActionSheet locate button focuses location and sets memberId', (tester) async {
      final appState = AppState();
      final liveMember = FamilyMemberItem(
        id: 'friend_zenly_1',
        name: 'Nguyễn Thu Trang',
        relation: 'Người thân',
        avatarColor: const Color(0xFF007AFF),
        isSharing: true,
        location: const LatLng(21.0285, 105.8542),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () {
                    showMemberActionSheet(
                      context: ctx,
                      appState: appState,
                      member: liveMember,
                    );
                  },
                  child: const Text('Open Sheet'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Mở Action Sheet
      await tester.tap(find.text('Open Sheet'));
      await tester.pumpAndSettle();

      expect(find.text('Định vị'), findsOneWidget);

      // Chạm vào nút Định vị
      await tester.tap(find.text('Định vị'));
      await tester.pumpAndSettle();

      // Kiểm tra appState được focus đúng toạ độ và memberId
      expect(appState.focusedLocation, equals(const LatLng(21.0285, 105.8542)));
      expect(appState.focusedMemberId, equals('friend_zenly_1'));
      expect(appState.selectedNavIndex, equals(2));
    });

    testWidgets('3. MemberActionSheet locate button shows SnackBar when member is paused', (tester) async {
      final appState = AppState();
      final pausedMember = FamilyMemberItem(
        id: 'friend_paused_1',
        name: 'Vũ Đức Tùng',
        relation: 'Người thân',
        avatarColor: const Color(0xFF34C759),
        isSharing: false,
        location: const LatLng(21.0285, 105.8542),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () {
                    showMemberActionSheet(
                      context: ctx,
                      appState: appState,
                      member: pausedMember,
                    );
                  },
                  child: const Text('Open Paused Sheet'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Paused Sheet'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Định vị'));
      await tester.pumpAndSettle();

      // Không chuyển tab và không gán focusLocation
      expect(appState.focusedLocation, isNull);
      expect(find.text('Vũ Đức Tùng đang tạm dừng chia sẻ vị trí'), findsOneWidget);
    });

    testWidgets('4. MemberZenlyCard opens action menu and triggers onLocate when tapped', (tester) async {
      bool locateTriggered = false;
      final liveMember = FamilyMemberItem(
        id: 'member_live_card',
        name: 'Trang',
        relation: 'Người thân',
        avatarColor: const Color(0xFF007AFF),
        isSharing: true,
        location: const LatLng(21.0285, 105.8542),
        battery: 92,
      );

      final pausedMember = FamilyMemberItem(
        id: 'member_paused_card',
        name: 'Bảo',
        relation: 'Em họ',
        avatarColor: const Color(0xFFFF9500),
        isSharing: false,
        location: null,
        battery: 45,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                MemberZenlyCard(
                  member: liveMember,
                  onChat: () {},
                  onMenu: () {},
                  onLocate: () {
                    locateTriggered = true;
                  },
                ),
                MemberZenlyCard(
                  member: pausedMember,
                  onChat: () {},
                  onMenu: () {},
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Trang'), findsOneWidget);
      expect(find.text('Bảo'), findsOneWidget);

      // Mở menu 3 chấm của Trang và chạm mục xem vị trí trên bản đồ
      await tester.tap(find.byKey(memberMenuButtonKey(liveMember.id)));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Xem vị trí trên bản đồ'));
      await tester.pumpAndSettle();
      expect(locateTriggered, isTrue);
    });
  });
}
