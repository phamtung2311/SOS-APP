import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/app_state.dart';

import 'package:sos_safe_family/main.dart';
import 'package:sos_safe_family/presentation/screens/sos_countdown_screen.dart';
import 'package:sos_safe_family/presentation/widgets/radar_sos_fab.dart';

/// Mở hộp thoại xác nhận SOS từ nút SOS trung tâm.
Future<void> openSosConfirmDialog(WidgetTester tester) async {
  await tester.tap(find.byKey(sosFabButtonKey));
  for (int i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    if (tester.any(find.text('Phát tín hiệu khẩn cấp'))) break;
  }
  expect(find.text('Phát tín hiệu khẩn cấp'), findsOneWidget);
}

/// Đợi cho đến khi banner khẩn cấp hiện (chống pumpAndSettle vô hạn do
/// animation pulse lặp lại trong dialog).
Future<void> waitUntil(WidgetTester tester, Finder finder,
    {int maxPumps = 40}) async {
  for (int i = 0; i < maxPumps; i++) {
    await tester.pump(const Duration(milliseconds: 200));
    if (tester.any(finder)) return;
  }
  expect(finder, findsWidgets);
}

void main() {
  testWidgets('App renders the bottom navigation and main screens',
      (WidgetTester tester) async {
    await tester.pumpWidget(const SOSFamilyApp());
    await tester.pump();

    // Thanh điều hướng dưới với 4 mục chính + nút SOS trung tâm.
    expect(find.text('Tin nhắn'), findsOneWidget);
    expect(find.text('Danh bạ'), findsOneWidget);
    expect(find.text('Bản đồ'), findsOneWidget);
    expect(find.text('Cá nhân'), findsOneWidget);

    // Chạm vào mục Cá nhân để kiểm tra có gate Bảo mật
    await tester.tap(find.text('Cá nhân'));
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Bảo mật'), findsOneWidget);

    // Đóng hộp thoại PIN (Hủy) trước khi đổi tab.
    await tester.tap(find.text('Hủy'));
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // Nút SOS nổi bật (FAB Radar) sẵn sàng ở trung tâm thanh điều hướng.
    await tester.tap(find.text('Bản đồ'));
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(radarSosFabKey), findsOneWidget);
    expect(find.byKey(sosFabButtonKey), findsOneWidget);
  });

  testWidgets('Tapping the SOS button opens confirmation dialog before sending',
      (WidgetTester tester) async {
    await tester.pumpWidget(const SOSFamilyApp());
    await tester.pump();

    // Chạm nút SOS mở hộp thoại xác nhận, không gửi ngay lập tức khi bấm Hủy.
    await openSosConfirmDialog(tester);
    await tester.tap(find.text('Hủy'));
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Phát tín hiệu khẩn cấp'), findsNothing);
    expect(find.text('TRẠNG THÁI KHẨN CẤP ĐANG BẬT'), findsNothing);
  });

  testWidgets('Countdown shows 3-2-1 and HỦY', (WidgetTester tester) async {
    bool confirmed = false;
    bool cancelled = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SosCountdownScreen(
            onConfirm: () => confirmed = true,
            onCancel: () => cancelled = true,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('CHẾ ĐỘ KHẨN CẤP SẮP KÍCH HOẠT'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('HỦY'), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    expect(find.text('2'), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    expect(find.text('1'), findsOneWidget);

    await tester.tap(find.text('HỦY'));
    await tester.pump();
    expect(cancelled, isTrue);
    expect(confirmed, isFalse);
  });

  testWidgets('Confirming SOS activates the emergency banner',
      (WidgetTester tester) async {
    await tester.pumpWidget(const SOSFamilyApp());
    await tester.pump();

    await openSosConfirmDialog(tester);
    await tester.tap(find.text('Xác nhận gửi'));
    await waitUntil(tester, find.text('TRẠNG THÁI KHẨN CẤP ĐANG BẬT'));

    expect(find.text('TRẠNG THÁI KHẨN CẤP ĐANG BẬT'), findsOneWidget);
    expect(find.text('TÔI ĐÃ AN TOÀN'), findsOneWidget);
  });

  testWidgets('"TÔI ĐÃ AN TOÀN" resolves the emergency state',
      (WidgetTester tester) async {
    await tester.pumpWidget(const SOSFamilyApp());
    await tester.pump();

    await openSosConfirmDialog(tester);
    await tester.tap(find.text('Xác nhận gửi'));
    await waitUntil(tester, find.text('TRẠNG THÁI KHẨN CẤP ĐANG BẬT'));
    expect(find.text('TRẠNG THÁI KHẨN CẤP ĐANG BẬT'), findsOneWidget);

    // Bấm xác nhận an toàn → banner biến mất.
    await tester.tap(find.text('TÔI ĐÃ AN TOÀN'));
    await tester.pump();
    expect(find.text('TRẠNG THÁI KHẨN CẤP ĐANG BẬT'), findsNothing);
  });

  testWidgets('Bản đồ hiển thị vùng an toàn và danh sách vùng',
      (WidgetTester tester) async {
    await tester.pumpWidget(const SOSFamilyApp());
    await tester.pump();

    // Về tab Bản đồ (index 2) trước khi kiểm tra lớp geofence.
    await tester.tap(find.text('Bản đồ'));
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // Lớp vòng tròn geofence được vẽ trên bản đồ.
    expect(find.byType(CircleLayer), findsOneWidget);

    // Nút mở danh sách vùng an toàn.
    final geofenceBtn = find.byWidgetPredicate(
      (w) => w is FloatingActionButton && w.heroTag == 'geofence_list_btn',
    );
    expect(geofenceBtn, findsOneWidget);

    await tester.tap(geofenceBtn);
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }

    // BottomSheet hiển thị 2 vùng mẫu.
    expect(find.text('Vùng an toàn'), findsOneWidget);
    expect(find.text('Nhà riêng'), findsOneWidget);
    expect(find.text('Cơ quan / Trường học'), findsOneWidget);
  });

  test('signOut clears family member state to isolate next account', () async {
    final state = AppState();

    state.sendInvitation(name: 'Bố', relation: 'Cha');
    state.receiveIncomingInvitation(name: 'Mẹ', relation: 'Mẹ', email: 'me@example.com');

    expect(state.familyMembers, hasLength(2));

    await state.signOut();

    expect(state.familyMembers, isEmpty);
  });

  testWidgets('TopBar renders gracefully on narrow screens without overflow',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(320, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ZaloTopBar(
            onSos: () {},
            onQr: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Tìm kiếm gia đình'), findsOneWidget);
    expect(find.byIcon(Icons.search_rounded), findsOneWidget);
    expect(find.byIcon(Icons.qr_code_scanner_rounded), findsOneWidget);
    expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
