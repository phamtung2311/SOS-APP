import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/core/theme/app_theme.dart';

import 'package:sos_safe_family/main.dart';
import 'package:sos_safe_family/presentation/widgets/radar_sos_fab.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Design System — AppColors & AppTheme (Aura Safety V2)', () {
    test('màu khẩn cấp SOS & Danger đúng đặc tả Aura Safety V2', () {
      expect(AppColors.danger, const Color(0xFFEF4444));
      expect(AppColors.sosRed, const Color(0xFFEF4444));
      expect(AppColors.dangerBg, const Color(0xFFFEF2F2));
    });

    test('màu bảo vệ / an toàn & accent đúng đặc tả V2', () {
      expect(AppColors.safeGreen, const Color(0xFF10B981));
      expect(AppColors.emeraldGreen, const Color(0xFF10B981));
      expect(AppColors.safeBg, const Color(0xFFECFDF5));
      expect(AppColors.accentBlue, const Color(0xFF2563EB));
    });

    test('màu nền, bề mặt, chữ & viền đúng đặc tả V2', () {
      expect(AppColors.backgroundLight, const Color(0xFFF2F4F8));
      expect(AppColors.surface, const Color(0xFFFFFFFF));
      expect(AppColors.primary, const Color(0xFF0F172A));
      expect(AppColors.textPrimary, const Color(0xFF0F172A));
      expect(AppColors.textSecondary, const Color(0xFF64748B));
      expect(AppColors.iconInactive, const Color(0xFF94A3B8));
      expect(AppColors.borderLight, const Color(0xFFE2E8F0));
      expect(AppColors.divider, const Color(0xFFF1F5F9));
    });

    test('AppTheme dùng Deep Indigo-Blue làm primary, font AppSans và triệt tiêu tonal tint hồng', () {
      final theme = AppTheme.lightTheme;
      expect(theme.scaffoldBackgroundColor, const Color(0xFFF2F4F8));
      expect(theme.colorScheme.primary, const Color(0xFF2563EB));
      expect(theme.colorScheme.surface, const Color(0xFFFFFFFF));
      expect(theme.colorScheme.surfaceTint, Colors.transparent);
      expect(theme.colorScheme.error, const Color(0xFFEF4444));
      expect(theme.dialogTheme.backgroundColor, const Color(0xFFFFFFFF));
      expect(theme.dialogTheme.surfaceTintColor, Colors.transparent);
      expect(theme.cardTheme.color, const Color(0xFFFFFFFF));
      expect(theme.cardTheme.elevation, 0);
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

    testWidgets('lõi tròn 56dp màu #DC2626 với viền trắng dày 4dp (tổng 64dp)',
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
      expect(size.width, 64);
      expect(size.height, 64);

      // Không còn vòng radar pulse gây cắt mép.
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

    testWidgets('Floating Pill Dock nổi bo góc 34dp (kiểu Bump) có đổ bóng mềm',
        (tester) async {
      await tester.pumpWidget(const SOSFamilyApp());
      await tester.pump();

      final navBarFinder = find.byKey(const Key('flat_bottom_nav_bar'));
      expect(navBarFinder, findsOneWidget);

      final container = tester.widget<Container>(navBarFinder);
      final decoration = container.decoration as BoxDecoration;
      expect(decoration.color, const Color(0xFF111318).withValues(alpha: 0.92));
      expect(decoration.borderRadius, BorderRadius.circular(34));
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
        'FAB Trung tâm An toàn luôn sẵn sàng ở trung tâm thanh điều hướng, hiển thị icon khiên',
        (tester) async {
      await tester.pumpWidget(const SOSFamilyApp());
      await tester.pump();

      expect(find.byKey(radarSosFabKey), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(radarSosFabKey),
          matching: find.byIcon(Icons.shield_rounded),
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
          matching: find.byIcon(Icons.shield_rounded),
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
