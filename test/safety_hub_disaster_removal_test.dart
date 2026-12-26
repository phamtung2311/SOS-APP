import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_theme.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/presentation/screens/family_management_screen.dart';
import 'package:sos_safe_family/presentation/widgets/safety_hub_sheet.dart';

import 'helper/fake_backend_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Loại bỏ Chế độ thiên tai khỏi Safety Hub & AppState', () {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      for (final size in const [Size(360, 800), Size(390, 844)]) {
        testWidgets(
          'Safety Hub không còn Chế độ thiên tai, giữ đầy đủ tiện ích an toàn (${brightness.name}, ${size.width.toInt()}x${size.height.toInt()})',
          (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.reset);

            final appState = AppState();
            addTearDown(appState.dispose);

            await tester.pumpWidget(
              AppScope(
                state: appState,
                child: MaterialApp(
                  theme: brightness == Brightness.dark
                      ? AppTheme.darkTheme
                      : AppTheme.lightTheme,
                  home: Scaffold(
                    body: Builder(
                      builder: (ctx) => SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: SafetyToolsCatalog(
                          appState: appState,
                          navigatorContext: ctx,
                          onOpenSafeZones: () {},
                          onFitFamily: () {},
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pump();

            // Đã loại bỏ hoàn toàn Chế độ thiên tai, Vòng tin cậy và Diễn tập SOS hằng tháng
            expect(find.byKey(const Key('disaster_mode_button')), findsNothing);
            expect(find.text('Chế độ thiên tai'), findsNothing);
            expect(find.text('Tôi ổn / Điểm hẹn'), findsNothing);
            expect(
              find.byKey(const Key('safety_hub_trust_circle_tile')),
              findsNothing,
            );
            expect(find.text('Vòng tin cậy'), findsNothing);
            expect(
              find.byKey(const Key('safety_hub_sos_drill_tile')),
              findsNothing,
            );
            expect(find.text('Diễn tập SOS hằng tháng'), findsNothing);

            // Bảo toàn toàn bộ 6 công cụ nhanh (lưới 3x2 cân đối) và 6 mục bảo vệ chủ động còn lại
            expect(
              find.byKey(const Key('map_location_access_log_btn')),
              findsOneWidget,
            );
            expect(
              find.byKey(const Key('safety_tool_safe_zones')),
              findsOneWidget,
            );
            expect(
              find.byKey(const Key('dead_man_switch_btn')),
              findsOneWidget,
            );
            expect(find.byKey(const Key('family_tasks_btn')), findsOneWidget);
            expect(
              find.byKey(const Key('safety_hub_medical_btn')),
              findsOneWidget,
            );
            expect(find.byKey(const Key('fit_family_btn')), findsOneWidget);
            expect(
              find.byKey(const Key('safety_hub_protection_health_tile')),
              findsOneWidget,
            );
            expect(
              find.byKey(const Key('safety_hub_quick_trigger_tile')),
              findsOneWidget,
            );
            expect(
              find.byKey(const Key('safety_hub_offline_sms_tile')),
              findsOneWidget,
            );
            expect(
              find.byKey(const Key('safety_hub_fall_crash_tile')),
              findsOneWidget,
            );
            expect(
              find.byKey(const Key('safety_hub_dead_man_tile')),
              findsOneWidget,
            );
            expect(
              find.byKey(const Key('safety_hub_location_access_log_tile')),
              findsOneWidget,
            );

            // Không có overflow hay exception
            expect(tester.takeException(), isNull);
          },
        );
      }
    }

    testWidgets(
      'Modal Safety Hub từ nút SOS hiển thị cân đối 2x2 và không còn nút Chế độ thiên tai',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final appState = AppState();
        addTearDown(appState.dispose);

        await tester.pumpWidget(
          AppScope(
            state: appState,
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => Center(
                    child: ElevatedButton(
                      onPressed: () => showSafetyHubSheet(
                        context: ctx,
                        appState: appState,
                        onTriggerSos: () {},
                      ),
                      child: const Text('Mở hub'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Mở hub'));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('safety_hub_sheet')), findsOneWidget);
        expect(find.byKey(const Key('safety_hub_sos_btn')), findsOneWidget);
        expect(find.byKey(const Key('disaster_mode_button')), findsNothing);
        expect(find.text('Chế độ thiên tai'), findsNothing);
        expect(find.byKey(const Key('active_disaster_banner')), findsNothing);
        expect(
          find.byKey(const Key('safety_hub_trust_circle_tile')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('safety_hub_sos_drill_tile')),
          findsNothing,
        );
        expect(find.byKey(const Key('safety_hub_medical_btn')), findsOneWidget);
        expect(find.byKey(const Key('dead_man_switch_btn')), findsOneWidget);
        expect(
          find.byKey(const Key('map_location_access_log_btn')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('family_tasks_btn')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    test('AppState mặc định không gọi /disaster, /trust-circle hoặc /drills khi đăng nhập và tải gia đình', () async {
      final store = FakeBackendStore();
      final parentApi = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      store.users['demo_m1'] = {
        'uid': 'demo_m1',
        'email': 'm1@gmail.com',
        'displayName': 'Nguyễn Văn Hùng (M1)',
      };
      await parentApi.post('/api/families', {'name': 'Gia đình thử nghiệm'});

      final crypto = CryptoService();
      final appState = AppState(
        authService: AuthService(apiClient: parentApi, cryptoService: crypto),
        cryptoService: crypto,
        apiClient: parentApi,
        realtimeService: store.realtime,
      );
      addTearDown(appState.dispose);

      expect(appState.isTrustCircleEnabled, isFalse);
      expect(appState.isSosDrillEnabled, isFalse);

      parentApi.recordedCalls.clear();
      await appState.refreshFamilyData();

      final removedCalls = parentApi.recordedCalls.where((call) {
        final lower = call.path.toLowerCase();
        return lower.contains('disaster') ||
            lower.contains('trust-circle') ||
            lower.contains('/drills');
      });
      expect(removedCalls, isEmpty);
    });

    testWidgets(
      'TEST 01 & 02: Màn hình Gia đình (cả phụ huynh và con) không còn Vòng tin cậy và Diễn tập SOS, giữ nguyên thành viên và vùng an toàn',
      (tester) async {
        for (final isParent in [true, false]) {
          tester.view.physicalSize = const Size(390, 844);
          tester.view.devicePixelRatio = 1.0;

          final store = FakeBackendStore();
          final parentApi = store.clientFor(
            uid: 'demo_m1',
            email: 'm1@gmail.com',
          );
          final childApi = store.clientFor(
            uid: 'demo_m2',
            email: 'm2@gmail.com',
          );
          store.users['demo_m1'] = {
            'uid': 'demo_m1',
            'email': 'm1@gmail.com',
            'displayName': 'Nguyễn Văn Hùng (M1)',
          };
          store.users['demo_m2'] = {
            'uid': 'demo_m2',
            'email': 'm2@gmail.com',
            'displayName': 'Trần Thị Lan (M2)',
          };
          final fam = await parentApi.post('/api/families', {
            'name': 'Nhà Hạnh Phúc',
            'relation': 'Bố',
          });
          final famId = (fam['family'] as Map)['id'].toString();
          await parentApi.post('/api/families/$famId/members', {
            'uid': 'demo_m2',
            'role': 'child',
            'relation': 'Con gái',
          });

          final activeApi = isParent ? parentApi : childApi;
          final crypto = CryptoService();
          final appState = AppState(
            authService: AuthService(
              apiClient: activeApi,
              cryptoService: crypto,
            ),
            cryptoService: crypto,
            apiClient: activeApi,
            realtimeService: store.realtime,
          );
          await appState.refreshFamilyData();

          await tester.pumpWidget(
            AppScope(
              state: appState,
              child: MaterialApp(
                theme: AppTheme.lightTheme,
                home: const FamilyManagementScreen(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Không còn hai tile Vòng tin cậy & Diễn tập SOS hằng tháng
          expect(
            find.byKey(const Key('family_trust_circle_tile')),
            findsNothing,
          );
          expect(find.byKey(const Key('family_sos_drill_tile')), findsNothing);
          expect(find.text('Vòng tin cậy (SOS khẩn cấp)'), findsNothing);
          expect(find.text('Diễn tập SOS hằng tháng'), findsNothing);

          // Vẫn hiển thị đầy đủ gia đình, danh sách thành viên gộp & vùng an toàn
          expect(find.text('Nhà Hạnh Phúc'), findsOneWidget);
          expect(
            find.textContaining('Thành viên gia đình ('),
            findsOneWidget,
          );
          expect(find.byKey(const Key('family_alerts_entry')), findsOneWidget);

          // Kéo xuống cuối danh sách để xác minh phần cuối trang không còn tile cũ
          await tester.drag(find.byType(ListView), const Offset(0, -600));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const Key('family_trust_circle_tile')),
            findsNothing,
          );
          expect(find.byKey(const Key('family_sos_drill_tile')), findsNothing);
          expect(find.textContaining('PHỤ HUYNH ('), findsNothing);
          expect(find.textContaining('CON / THÀNH VIÊN KHÁC'), findsNothing);
          if (!isParent) {
            expect(
              find.byKey(const Key('child_cannot_leave_notice')),
              findsOneWidget,
            );
          }
          expect(tester.takeException(), isNull);

          await tester.pumpWidget(const SizedBox.shrink());
          appState.dispose();
          tester.view.reset();
        }
      },
    );

    test('TEST 11: Dữ liệu lịch sử sos_drill và sự kiện legacy không gây crash, không hiển thị SOS thật và không tự động gửi ack', () async {
      final store = FakeBackendStore();
      final api = store.clientFor(uid: 'demo_m2', email: 'm2@gmail.com');
      final crypto = CryptoService();
      final appState = AppState(
        authService: AuthService(apiClient: api, cryptoService: crypto),
        cryptoService: crypto,
        apiClient: api,
        realtimeService: store.realtime,
      );
      addTearDown(appState.dispose);

      final legacyDrillAlert = FamilyAlert.fromJson({
        'id': 'legacy_drill_1',
        'familyId': 'fam_legacy',
        'childUid': 'demo_m1',
        'type': 'sos_drill',
        'title': '[DIỄN TẬP AN TOÀN] Diễn tập cũ',
        'body': 'Bản ghi diễn tập lịch sử từ phiên bản trước',
        'createdAt': DateTime(2026, 12, 20, 9, 0).toIso8601String(),
      });
      expect(legacyDrillAlert.isSosDrill, isTrue);
      expect(legacyDrillAlert.isSos, isFalse);
      expect(legacyDrillAlert.typeLabel, 'Diễn tập SOS hằng tháng');

      api.recordedCalls.clear();
      expect(
        () => appState.simulateFamilyAlert({
          'id': 'legacy_drill_1',
          'familyId': 'fam_legacy',
          'childUid': 'demo_m1',
          'type': 'sos_drill',
          'title': '[DIỄN TẬP AN TOÀN] Diễn tập cũ',
          'body': 'Bản ghi lịch sử',
          'createdAt': DateTime(2026, 12, 20, 9, 0).toIso8601String(),
        }),
        returnsNormally,
      );
      expect(
        appState.familyAlerts.any((a) => a.id == 'legacy_drill_1'),
        isTrue,
      );

      // Phát sự kiện realtime legacy family:drill -> bỏ qua, không auto-ack
      store.realtime.emit('family:drill', {
        'drillId': 'drill_legacy_99',
        'familyId': 'fam_legacy',
        'type': 'sos_drill',
        'isDrill': true,
      });
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(appState.pendingEmergency, isNull);
      expect(appState.isSosActive, isFalse);
      expect(appState.activeSosDrillNotice, isNull);
      expect(
        api.recordedCalls.where((c) => c.path.contains('/drills')),
        isEmpty,
      );
    });

    test('Tương thích ngược: deserialize và nhận cảnh báo thiên tai cũ từ backend không gây crash', () {
      for (final entry in const <String, String>{
        'disaster_activated': 'Kích hoạt chế độ thiên tai',
        'disaster_safe': 'Thành viên báo tôi ổn',
        'disaster_need_help': 'Thành viên cần giúp đỡ',
        'disaster_resolved': 'Đã kết thúc chế độ thiên tai',
      }.entries) {
        final alert = FamilyAlert.fromJson({
          'id': 'legacy_${entry.key}',
          'familyId': 'fam_legacy',
          'childUid': 'demo_m1',
          'type': entry.key,
          'title': 'Cảnh báo cũ',
          'body': 'Dữ liệu thiên tai từ phiên bản cũ',
          'createdAt': DateTime(2026, 12, 26, 10, 0).toIso8601String(),
        });
        expect(alert.type, entry.key);
        expect(alert.typeLabel, entry.value);
      }

      final appState = AppState();
      addTearDown(appState.dispose);
      expect(
        () => appState.simulateFamilyAlert({
          'id': 'legacy_alert_1',
          'familyId': 'fam_legacy',
          'childUid': 'demo_m1',
          'type': 'disaster_activated',
          'title': 'Chế độ thiên tai',
          'body': 'Thông báo từ phiên bản cũ',
          'createdAt': DateTime(2026, 12, 26, 10, 0).toIso8601String(),
        }),
        returnsNormally,
      );
      expect(
        appState.familyAlerts.any((a) => a.id == 'legacy_alert_1'),
        isTrue,
      );
      expect(appState.pendingEmergency, isNull);
    });
  });
}
