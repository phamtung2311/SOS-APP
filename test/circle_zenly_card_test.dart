import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';

import 'package:sos_safe_family/presentation/screens/contacts_screen.dart';
import 'package:sos_safe_family/presentation/widgets/location_sharing_banner.dart';
import 'package:sos_safe_family/presentation/widgets/member_action_sheet.dart';
import 'package:sos_safe_family/presentation/widgets/member_zenly_card.dart';

FamilyMemberItem _member({
  String id = 'uidTestMember000000000000',
  String name = 'Phạm Nguyên Vũ',
  String? nickname,
  int? battery,
  bool isSharing = true,
  bool isAccepted = true,
  LatLng? location,
  String? lastUpdated,
}) {
  return FamilyMemberItem(
    id: id,
    name: name,
    relation: 'Người thân',
    avatarColor: const Color(0xFF1E88E5),
    nickname: nickname,
    battery: battery,
    isSharing: isSharing,
    location: location,
    email: 'test@example.com',
    status: isAccepted
        ? MemberConnectionStatus.accepted
        : MemberConnectionStatus.pendingOutgoing,
    lastUpdated: lastUpdated,
  );
}

AppState _stateWith(FamilyMemberItem member) {
  final state = AppState();
  state.addFamilyMember(
    name: member.name,
    relation: member.relation,
    uid: member.id,
    email: member.email,
    status: member.status,
  );
  return state;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MemberZenlyCard — chip pin thông minh', () {
    test('màu chip pin theo ngưỡng: >50 xanh lá, >20 cam, <=20 đỏ', () {
      expect(MemberZenlyCard.batteryColor(80), AppColors.emeraldGreen);
      expect(MemberZenlyCard.batteryColor(51), AppColors.emeraldGreen);
      expect(MemberZenlyCard.batteryColor(30), const Color(0xFFF59E0B));
      expect(MemberZenlyCard.batteryColor(21), const Color(0xFFF59E0B));
      expect(MemberZenlyCard.batteryColor(20), const Color(0xFFEF4444));
      expect(MemberZenlyCard.batteryColor(5), const Color(0xFFEF4444));
      expect(MemberZenlyCard.batteryColor(null), const Color(0xFF94A3B8));
    });

    testWidgets('hiển thị tên biệt danh, mô tả quan hệ & nút menu 3 chấm',
        (tester) async {
      final member = _member(
        nickname: 'Tu Út',
        battery: 15,
        location: const LatLng(21.0, 105.0),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MemberZenlyCard(
              member: member,
              onChat: () {},
              onMenu: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Tu Út'), findsOneWidget);
      expect(find.textContaining('Nhấn để nhắn tin'), findsOneWidget);
      expect(
        find.byKey(memberMenuButtonKey(member.id)),
        findsOneWidget,
      );
    });

    testWidgets('thiếu vị trí vẫn hiển thị đúng thẻ thành viên an toàn', (tester) async {
      final member = _member(nickname: 'Vũ', battery: 70);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MemberZenlyCard(
              member: member,
              onChat: () {},
              onMenu: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Vũ'), findsOneWidget);
      expect(find.byKey(memberMenuButtonKey(member.id)), findsOneWidget);
    });
  });

  group('Member Action Sheet', () {
    testWidgets('header + 4 mục hành động hiện đủ', (tester) async {
      final appState = _stateWith(_member(nickname: 'Tu Út'));
      final member = _member(nickname: 'Tu Út');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showMemberActionSheet(
                  context: context,
                  appState: appState,
                  member: member,
                ),
                child: const Text('Mở sheet'),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Mở sheet'));
      await tester.pump();

      // Header
      expect(find.text('Tu Út'), findsOneWidget);
      expect(find.text('(Tên thật: Phạm Nguyên Vũ)'), findsOneWidget);
      // Các mục
      expect(find.text('Cho phép xem vị trí của tôi'), findsOneWidget);
      expect(find.text('Đổi biệt danh'), findsOneWidget);
      expect(find.text('Thông tin thiết bị'), findsOneWidget);
      expect(find.text('Ngắt kết nối bảo mật'), findsOneWidget);
      appState.dispose();
    });

    testWidgets('chọn "Ngắt kết nối" hiện hộp thoại xác nhận',
        (tester) async {
      final appState = _stateWith(_member(nickname: 'Tu Út'));
      final member = _member(nickname: 'Tu Út');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showMemberActionSheet(
                  context: context,
                  appState: appState,
                  member: member,
                ),
                child: const Text('Mở sheet'),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Mở sheet'));
      // Chờ sheet trượt lên xong trước khi thao tác (sheet không có animation lặp lại).
      await tester.pumpAndSettle();

      await tester.tap(find.text('Ngắt kết nối bảo mật'));
      // Sheet đóng + hộp thoại xác nhận hiện ra (sau post-frame).
      await tester.pumpAndSettle();
      expect(find.text('Xác nhận xóa'), findsOneWidget);

      // Hủy -> hộp thoại đóng lại (chưa xóa gì).
      await tester.tap(find.text('Hủy'));
      await tester.pumpAndSettle();
      expect(find.text('Xác nhận xóa'), findsNothing);
      appState.dispose();
    });

    testWidgets('chọn "Thông tin thiết bị" hiện chi tiết GPS & pin',
        (tester) async {
      final appState =
          _stateWith(_member(battery: 42, location: const LatLng(21.0285, 105.8542)));
      final member = _member(battery: 42, location: const LatLng(21.0285, 105.8542));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showMemberActionSheet(
                  context: context,
                  appState: appState,
                  member: member,
                ),
                child: const Text('Mở sheet'),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Mở sheet'));
      // Chờ sheet trượt lên xong trước khi thao tác.
      await tester.pumpAndSettle();

      await tester.tap(find.text('Thông tin thiết bị'));
      // Sheet đóng + hộp thoại chi tiết hiện ra (sau post-frame).
      await tester.pumpAndSettle();
      expect(find.text('Thông tin thiết bị'), findsOneWidget);
      expect(find.text('Tọa độ GPS'), findsOneWidget);
      expect(find.text('Mức pin'), findsOneWidget);
      expect(find.text('42%'), findsOneWidget);
      appState.dispose();
    });
  });

  group('LocationSharingBanner & InviteButtonPair', () {
    testWidgets('banner gradient hiện tên & switch & chip trạng thái',
        (tester) async {
      var on = true;
      bool? lastRequested;
      Widget buildBanner() => MaterialApp(
            home: Scaffold(
              body: LocationSharingBanner(
                enabled: on,
                onChanged: (v) {
                  lastRequested = v;
                  on = v;
                },
              ),
            ),
          );

      await tester.pumpWidget(buildBanner());
      await tester.pump();

      expect(find.text('Chia sẻ vị trí của tôi'), findsOneWidget);
      expect(find.text('Đang phát'), findsOneWidget);
      expect(find.byType(Switch), findsOneWidget);

      // Bấm switch -> callback yêu cầu tắt, rồi rebuild với trạng thái mới.
      await tester.tap(find.byType(Switch));
      expect(lastRequested, isFalse);
      await tester.pumpWidget(buildBanner());
      await tester.pump();
      expect(find.text('Đã tạm dừng'), findsOneWidget);
      expect(find.text('Đang phát'), findsNothing);
    });

    testWidgets('cặp nút mời hiện đủ & bấm được', (tester) async {
      var sent = false;
      var code = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InviteButtonPair(
              onSendInvite: () => sent = true,
              onShowCode: () => code = true,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Gửi lời mời'), findsOneWidget);
      expect(find.text('Mã mời'), findsOneWidget);

      await tester.tap(find.text('Mã mời'));
      await tester.pump();
      expect(code, isTrue);
      expect(sent, isFalse);
    });
  });

  group('MemberZenlyCard & ContactsScreen — Mobile Viewport Responsiveness (320dp, 360dp, 390dp)', () {
    for (final width in [320.0, 360.0, 390.0]) {
      testWidgets('MemberZenlyCard render không tràn viền trên viewport $width dp', (tester) async {
        final member = _member(
          name: 'Phạm Nguyên Vũ dài ơi là dài',
          nickname: 'Vũ Siêu Dài',
          battery: 80,
          location: const LatLng(21.0, 105.0),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: SizedBox(
                  width: width - 32,
                  child: MemberZenlyCard(
                    member: member,
                    onChat: () {},
                    onMenu: () {},
                  ),
                ),
              ),
            ),
          ),
        );

        expect(tester.takeException(), isNull, reason: 'Zero RenderFlex overflow on width $width');
        expect(find.text('Vũ Siêu Dài'), findsOneWidget);
        expect(find.byKey(memberMenuButtonKey(member.id)), findsOneWidget);
      });
    }

    testWidgets('ContactsScreen không tràn viền trên màn hình 360x640 (Section Header & Incoming Card)', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final state = AppState();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();

      state.addFamilyMember(
        name: 'Nguyễn Văn Tuấn',
        relation: 'Anh trai',
        uid: 'uidMemberTest000000000001',
        email: 'tuan@example.com',
        status: MemberConnectionStatus.accepted,
      );

      state.addFamilyMember(
        name: 'Trần Thị Mai',
        relation: 'Chị gái',
        uid: 'uidMemberTest000000000002',
        email: 'mai@example.com',
        status: MemberConnectionStatus.pendingIncoming,
      );

      await tester.pumpWidget(
        AppScope(
          state: state,
          child: const MaterialApp(
            home: CircleScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull, reason: 'Must have zero RenderFlex overflow on 360x640');
      expect(find.text('LỜI MỜI CHỜ BẠN ĐỒNG Ý (1)'), findsOneWidget);
      expect(find.text('Từ chối'), findsOneWidget);
      expect(find.text('Đồng ý chia sẻ'), findsOneWidget);
      state.dispose();
    });

    testWidgets('ContactsScreen không tràn viền trên màn hình nhỏ 320x568 iPhone SE', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final state = AppState();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();

      state.addFamilyMember(
        name: 'Nguyễn Văn Tuấn Dài Hơn Bình Thường',
        relation: 'Anh trai',
        uid: 'uidMemberTest000000000001',
        email: 'tuan@example.com',
        status: MemberConnectionStatus.accepted,
      );

      state.addFamilyMember(
        name: 'Trần Thị Mai',
        relation: 'Chị gái',
        uid: 'uidMemberTest000000000002',
        email: 'mai@example.com',
        status: MemberConnectionStatus.pendingIncoming,
      );

      await tester.pumpWidget(
        AppScope(
          state: state,
          child: const MaterialApp(
            home: CircleScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull, reason: 'Must have zero RenderFlex overflow on 320x568');
      state.dispose();
    });
  });
}
