import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/core/theme/app_theme.dart';

import 'package:sos_safe_family/main.dart';
import 'package:sos_safe_family/presentation/widgets/radar_sos_fab.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Design System — AppColors & AppTheme (Ngọn đèn nhà)', () {
    test('màu khẩn cấp SOS & Danger đúng đặc tả Ngọn đèn nhà (#E5383B)', () {
      expect(AppColors.danger, const Color(0xFFE5383B));
      expect(AppColors.sosRed, const Color(0xFFE5383B));
      expect(AppColors.dangerBg, const Color(0xFFFDECEC));
    });

    test('màu an toàn (#2E9E6B) & vàng đèn (#F2B544) đúng đặc tả Ngọn đèn nhà', () {
      expect(AppColors.safeGreen, const Color(0xFF2E9E6B));
      expect(AppColors.emeraldGreen, const Color(0xFF2E9E6B));
      expect(AppColors.safeBg, const Color(0xFFEAF7F1));
      expect(AppColors.lanternGold, const Color(0xFFF2B544));
    });

    test('màu nền trắng sương (#F5F8FA) & chữ xanh đêm (#17324D) đúng đặc tả', () {
      expect(AppColors.backgroundLight, const Color(0xFFF5F8FA));
      expect(AppColors.mistWhite, const Color(0xFFF5F8FA));
      expect(AppColors.surface, const Color(0xFFFFFFFF));
      expect(AppColors.nightBlue, const Color(0xFF17324D));
      expect(AppColors.primary, const Color(0xFF17324D));
      expect(AppColors.textPrimary, const Color(0xFF17324D));
      expect(AppColors.borderLight, const Color(0xFFD8E3EC));
      expect(AppColors.divider, const Color(0xFFE8EFF5));
    });

    test('AppTheme hỗ trợ Light & Dark Mode với font AppSans và chữ nội dung >= 14sp', () {
      final light = AppTheme.lightTheme;
      expect(light.scaffoldBackgroundColor, const Color(0xFFF5F8FA));
      expect(light.colorScheme.primary, const Color(0xFF17324D));
      expect(light.colorScheme.secondary, const Color(0xFFF2B544));
      expect(light.colorScheme.tertiary, const Color(0xFF2E9E6B));
      expect(light.colorScheme.error, const Color(0xFFE5383B));
      expect(light.colorScheme.surfaceTint, Colors.transparent);
      expect(light.textTheme.bodyMedium!.fontSize!, greaterThanOrEqualTo(14));
      expect(light.textTheme.bodyLarge!.fontSize!, greaterThanOrEqualTo(14));

      final dark = AppTheme.darkTheme;
      expect(dark.brightness, Brightness.dark);
      expect(dark.scaffoldBackgroundColor, AppColors.darkBackground);
      expect(dark.colorScheme.primary, AppColors.lanternGold);
      expect(dark.colorScheme.error, const Color(0xFFE5383B));
    });
  });

  group('RadarSosFab (Elevated Minimalist SOS)', () {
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

    testWidgets('lõi tròn 64dp màu #E5383B với viền 4dp (tổng 72dp, to nhất)',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(child: RadarSosFab(isActive: false)),
          ),
        ),
      );
      await tester.pump();

      final size = tester.getSize(find.byKey(radarSosFabKey));
      expect(size.width, 72);
      expect(size.height, 72);

      expect(find.byKey(radarPulseKey), findsNothing);
    });

    testWidgets('hiển thị icon SOS khi đang kích hoạt', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(child: RadarSosFab(isActive: true)),
          ),
        ),
      );
      await tester.pump();

      expect(find.byIcon(Icons.sos), findsOneWidget);
      expect(find.text('SOS'), findsNothing);
    });

    testWidgets('không kích hoạt long press nếu chỉ chạm ngắn', (tester) async {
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

  group('Flat Bottom Navigation Bar', () {
    testWidgets('hiển thị đủ 4 mục điều hướng và nút SOS trung tâm',
        (tester) async {
      await tester.pumpWidget(const SOSFamilyApp());
      await tester.pump();

      final dock = find.byKey(const Key('flat_bottom_nav_bar'));
      expect(
        find.descendant(of: dock, matching: find.text('Tin nhắn')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dock, matching: find.text('Gia đình')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dock, matching: find.text('Bản đồ')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dock, matching: find.text('Cá nhân')),
        findsOneWidget,
      );
      expect(find.byKey(radarSosFabKey), findsOneWidget);
    });

    testWidgets('Thanh điều hướng Xanh đêm #17324D bo góc 32dp có đổ bóng mềm',
        (tester) async {
      await tester.pumpWidget(const SOSFamilyApp());
      await tester.pump();

      final navBarFinder = find.byKey(const Key('flat_bottom_nav_bar'));
      expect(navBarFinder, findsOneWidget);

      final container = tester.widget<Container>(navBarFinder);
      final decoration = container.decoration as BoxDecoration;
      expect(decoration.color, AppColors.nightBlue);
      expect(decoration.borderRadius, BorderRadius.circular(32));
      expect(decoration.boxShadow, isNotEmpty);
    });

    testWidgets(
        'Điều hướng giữa các tab mở tức thì, không yêu cầu mã PIN khóa app',
        (tester) async {
      await tester.pumpWidget(const SOSFamilyApp());
      await tester.pump();

      await tester.tap(find.text('Cá nhân'));
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Mã PIN (6 chữ số)'), findsNothing);

      await tester.tap(find.text('Bản đồ'));
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Mã PIN (6 chữ số)'), findsNothing);

      await tester.tap(find.text('Gia đình'));
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Mã PIN (6 chữ số)'), findsNothing);

      await tester.tap(find.text('Bản đồ'));
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Mã PIN (6 chữ số)'), findsNothing);
    });

    testWidgets(
        'FAB SOS tròn đỏ luôn sẵn sàng ở trung tâm thanh điều hướng, hiển thị chữ SOS',
        (tester) async {
      await tester.pumpWidget(const SOSFamilyApp());
      await tester.pump();

      expect(find.byKey(radarSosFabKey), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(radarSosFabKey),
          matching: find.text('SOS'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Bản đồ'));
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byKey(radarSosFabKey), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(radarSosFabKey),
          matching: find.text('SOS'),
        ),
        findsOneWidget,
      );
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
