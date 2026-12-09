import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';

import 'package:sos_safe_family/main.dart';
import 'package:sos_safe_family/presentation/widgets/radar_sos_fab.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Design System — AppColors', () {
    test('màu khẩn cấp & gradient đúng đặc tả', () {
      expect(AppColors.sosRed, const Color(0xFFFF3B30));
      expect(AppColors.sosGradient.colors.first, const Color(0xFFFF5252));
      expect(AppColors.sosGradient.colors.last, const Color(0xFFD32F2F));
    });

    test('màu bảo vệ / an toàn đúng đặc tả', () {
      expect(AppColors.emeraldGreen, const Color(0xFF10B981));
      expect(AppColors.accentBlue, const Color(0xFF2563EB));
    });

    test('màu giao diện đúng đặc tả', () {
      expect(AppColors.backgroundLight, const Color(0xFFF8FAFC));
      expect(AppColors.borderLight, const Color(0xFFE2E8F0));
      expect(AppColors.textPrimary, const Color(0xFF0F172A));
      expect(AppColors.textSecondary, const Color(0xFF475569));
    });

    test('softShadow đúng thông số', () {
      expect(AppColors.softShadow, hasLength(1));
      final shadow = AppColors.softShadow.first;
      expect(shadow.color, const Color(0x140F172A));
      expect(shadow.blurRadius, 20);
      expect(shadow.offset, const Offset(0, 8));
    });
  });

  group('RadarSosFab', () {
    testWidgets('hiển thị chữ SOS in hoa khi chưa kích hoạt', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(child: RadarSosFab(isActive: false)),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(radarSosFabKey), findsOneWidget);
      expect(find.byKey(sosFabButtonKey), findsOneWidget);
      expect(find.text('SOS'), findsOneWidget);
    });

    testWidgets('kích thước nút là 64dp', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(child: RadarSosFab(isActive: false)),
          ),
        ),
      );
      await tester.pump();

      final size = tester.getSize(find.byKey(radarSosFabKey));
      expect(size.width, 64);
      expect(size.height, 64);
    });

    testWidgets('hiển thị icon khoá khi đang kích hoạt SOS', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(child: RadarSosFab(isActive: true)),
          ),
        ),
      );
      await tester.pump();

      expect(find.byIcon(Icons.sos), findsOneWidget);
      // Chữ "SOS" không hiện khi đang kích hoạt (tránh trùng với icon).
      expect(find.text('SOS'), findsNothing);
    });

    testWidgets('animation radar chạy liên tục (vòng hào quang lan tỏa)',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(child: RadarSosFab(isActive: false)),
          ),
        ),
      );
      await tester.pump();

      // Vòng hào quang có mặt (key ổn định trên vòng đầu tiên).
      expect(find.byKey(radarPulseKey), findsOneWidget);

      // Vòng hào quang phải thay đổi kích thước theo thời gian (lan tỏa).
      final before = tester.getSize(find.byKey(radarPulseRingKey).first);
      await tester.pump(const Duration(milliseconds: 600));
      final after = tester.getSize(find.byKey(radarPulseRingKey).first);
      expect(before, isNot(after));
      // Vòng hào quang lớn hơn nút chính 64dp (lan tỏa ra ngoài).
      expect(after.width, greaterThan(64));
    });

    testWidgets('không phát nổ nếu chỉ chạm ngắn (không long press)',
        (tester) async {
      var longPressStarted = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: RadarSosFab(
                isActive: false,
                onLongPressStart: (_) => longPressStarted = true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byKey(sosFabButtonKey));
      await tester.pump();
      expect(longPressStarted, isFalse);
    });
  });

  group('Floating Navigation Dock', () {
    testWidgets('hiển thị đủ 4 mục điều hướng và nút SOS trung tâm', (tester) async {
      await tester.pumpWidget(const SOSFamilyApp());
      await tester.pump();

      expect(find.text('Tin nhắn'), findsOneWidget);
      expect(find.text('Danh bạ'), findsOneWidget);
      expect(find.text('Bản đồ'), findsOneWidget);
      expect(find.text('Cá nhân'), findsOneWidget);
      expect(find.byKey(radarSosFabKey), findsOneWidget);
    });

    testWidgets('Dock nổi: bo góc 28dp, nền trắng mờ & viền vi tế',
        (tester) async {
      await tester.pumpWidget(const SOSFamilyApp());
      await tester.pump();

      // Tìm container của dock (nền trắng mờ).
      final docks = find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).borderRadius ==
                BorderRadius.circular(28),
      );
      expect(docks, findsWidgets);

      final decoration =
          (docks.first.evaluate().single.widget as Container).decoration
              as BoxDecoration;
      // Nền trắng mờ 0.96
      final color = decoration.color!;
      expect(color.r, closeTo(1.0, 0.01));
      expect(color.g, closeTo(1.0, 0.01));
      expect(color.b, closeTo(1.0, 0.01));
      expect(color.a, greaterThan(0.95));
      // Viền vi tế màu #E2E8F0
      final border = decoration.border as Border;
      expect(border.top.color, AppColors.borderLight);
    });

    testWidgets('Emergency Bypass: Tab Bản đồ (index 2) mở tức thì, không rào cản',
        (tester) async {
      await tester.pumpWidget(const SOSFamilyApp());
      await tester.pump();

      // Chuyển sang tab Cá nhân (index 4) -> bị gate chặn: vì sinh trắc học
      // không khả dụng offline nên hệ thống mở hộp thoại PIN fallback
      // (tiêu đề "Bảo mật") thay vì vào thẳng tab.
      await tester.tap(find.text('Cá nhân'));
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Bảo mật'), findsOneWidget);
      expect(find.text('Mã PIN (6 chữ số)'), findsOneWidget);

      // Đóng hộp thoại PIN (Hủy) -> vẫn ở tab Tin nhắn (Zero Barrier).
      await tester.tap(find.text('Hủy'));
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Mã PIN (6 chữ số)'), findsNothing);

      // Tab Bản đồ (index 2) là Zero Barrier: chạm vào nó KHÔNG bao giờ ra
      // hộp thoại xác thực nào — người dùng khẩn cấp luôn về kịp bản đồ.
      await tester.tap(find.text('Bản đồ'));
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Mã PIN (6 chữ số)'), findsNothing);

      // Quay lại tab Danh bạ (index 1) -> gate vẫn chặn (hộp thoại PIN mở lại).
      await tester.tap(find.text('Danh bạ'));
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Mã PIN (6 chữ số)'), findsOneWidget);
      await tester.tap(find.text('Hủy'));
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      // Về lại Tab Bản đồ — mở ngay lập tức, không hộp thoại nào.
      await tester.tap(find.text('Bản đồ'));
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Mã PIN (6 chữ số)'), findsNothing);
    });

    testWidgets('FAB SOS luôn sẵn sàng ở trung tâm dock (Emergency Bypass), hiển thị chữ SOS', (tester) async {
      await tester.pumpWidget(const SOSFamilyApp());
      await tester.pump();

      // Nút SOS trung tâm sẵn sàng ngay trên thanh điều hướng ở mọi tab.
      expect(find.byKey(radarSosFabKey), findsOneWidget);
      expect(find.text('SOS'), findsOneWidget);

      // Về tab Bản đồ -> FAB Radar vẫn hiển thị ổn định.
      await tester.tap(find.text('Bản đồ'));
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byKey(radarSosFabKey), findsOneWidget);
      expect(find.text('SOS'), findsOneWidget);
    });
  });

  group('AppState — cờ SOS kích hoạt', () {
    test('kích hoạt / kết thúc SOS đổi cờ isSosActive', () async {
      final appState = AppState();
      expect(appState.isSosActive, isFalse);

      await appState.activateSos(
        senderName: 'Phạm Văn Tùng',
        lat: 21.0285,
        lng: 105.8542,
        isMocked: false,
      );
      expect(appState.isSosActive, isTrue);

      appState.resolveSos();
      expect(appState.isSosActive, isFalse);
      appState.dispose();
    });
  });
}
