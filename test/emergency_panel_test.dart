import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_theme.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/data/models/sos_event.dart';
import 'package:sos_safe_family/main.dart';
import 'package:sos_safe_family/presentation/screens/sos_countdown_screen.dart';
import 'package:sos_safe_family/presentation/widgets/emergency_panel.dart';

Map<String, dynamic> notice(String id, [String type = 'sos_emergency']) => {
  'id': '$type-$id',
  'familyId': 'home',
  'childUid': 'other',
  'type': type,
  'title': 'SOS',
  'body': 'Nguyễn Văn Hùng vừa phát SOS khẩn cấp.',
  'metadata': {'sosId': id},
};

class Receiver extends AppState {
  Receiver(this.lat);
  final double lat;
  @override
  SosEvent get activeSos => SosEvent(
    sosId: 'a',
    senderName: 'Hùng',
    lat: lat,
    lng: 0,
    isMocked: false,
    timestamp: DateTime(2026),
  );
  @override
  bool get isSosActive => true;
}

void main() {
  testWidgets(
    'SOS is visible above a nested route and disappears when resolved',
    (t) async {
      final state = AppState();
      addTearDown(state.dispose);
      final nav = GlobalKey<NavigatorState>();
      await t.pumpWidget(
        AppScope(
          state: state,
          child: MaterialApp(
            navigatorKey: nav,
            home: const Scaffold(),
            builder: (_, child) => MessengerNotificationOverlay(child: child!),
          ),
        ),
      );
      nav.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Nhật ký')),
        ),
      );
      await t.pumpAndSettle();
      state.simulateFamilyAlert(notice('1'));
      await t.pump();
      expect(find.text('SOS KHẨN CẤP'), findsOneWidget);
      expect(find.textContaining('Nguyễn Văn Hùng'), findsOneWidget);
      state.simulateFamilyAlert(notice('1', 'sos_resolved'));
      await t.pump();
      expect(find.text('SOS KHẨN CẤP'), findsNothing);
      expect(find.text('Nhật ký'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );

  TestWidgetsFlutterBinding.ensureInitialized();
  test('An ordinary alert cannot overwrite SOS, matching resolution clears only one event', () {
    final state = AppState();
    addTearDown(state.dispose);
    state.simulateFamilyAlert(notice('1'));
    state.simulateFamilyAlert(notice('2'));
    state.simulateFamilyAlert(notice('3', 'task_done'));
    expect(state.pendingEmergency?.id, 'sos_emergency-2');
    state.simulateFamilyAlert(notice('2', 'sos_resolved'));
    expect(state.pendingEmergency?.id, 'sos_emergency-1');
    state.simulateFamilyAlert(notice('2'));
    expect(state.pendingEmergency?.id, 'sos_emergency-1');
    state.clearIncomingSos('1');
    expect(state.pendingEmergency, isNull);
  });
  test('Drill stays separate from emergency', () {
    final state = AppState();
    addTearDown(state.dispose);
    state.simulateFamilyAlert(notice('a', 'sos_drill'));
    expect(state.pendingEmergency, isNull);
  });
  testWidgets('Family warning can collapse, a new signal expands again', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 568);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    int opened = 0;
    Widget panel(String id) => MaterialApp(
      home: Scaffold(
        body: FamilyEmergencyPanel(
          alert: FamilyAlert.fromJson(notice(id)),
          onDetails: () => opened++,
        ),
      ),
    );
    await t.pumpWidget(panel('1'));
    await t.tap(find.text('SOS KHẨN CẤP'));
    await t.pump();
    expect(find.text('Xem cảnh báo gia đình'), findsNothing);
    await t.pumpWidget(panel('2'));
    await t.tap(find.text('Xem cảnh báo gia đình'));
    expect(opened, 1);
    expect(t.takeException(), isNull);
  });
  for (final lat in [0.0, 21.0, 91.0]) {
    testWidgets('Receiver map controls with latitude $lat', (t) async {
      final state = Receiver(lat);
      addTearDown(state.dispose);
      bool opened = false;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SosEmergencyBanner(
              appState: state,
              onOpenMap: () => opened = true,
            ),
          ),
        ),
      );
      expect(find.text('HÙNG GỬI SOS'), findsOneWidget);
      final helped = t.widget<OutlinedButton>(find.bySubtype<OutlinedButton>());
      expect(helped.style!.backgroundColor!.resolve({}), Colors.transparent);
      expect(find.text('Chỉ đường'), lat != 21 ? findsNothing : findsOneWidget);
      if (lat == 21) {
        await t.tap(find.text('Mở bản đồ'));
        expect(opened, true);
      } else {
        expect(find.text('Mở bản đồ'), findsNothing);
      }
    });
  }
  for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
    testWidgets(
      'Cancel is legible and stops countdown in ${theme.brightness}',
      (t) async {
        int confirmed = 0, cancelled = 0;
        await t.pumpWidget(
          MaterialApp(
            theme: theme,
            home: SosCountdownScreen(
              onConfirm: () => confirmed++,
              onCancel: () => cancelled++,
            ),
          ),
        );
        final button = t.widget<OutlinedButton>(
          find.bySubtype<OutlinedButton>(),
        );
        final bg = button.style!.backgroundColor!.resolve({})!;
        final fg = button.style!.foregroundColor!.resolve({})!;
        expect(
          (bg.computeLuminance() + .05) / (fg.computeLuminance() + .05),
          greaterThan(4.5),
        );
        await t.tap(find.text('HỦY'));
        await t.pump(const Duration(seconds: 4));
        expect(cancelled, 1);
        expect(confirmed, 0);
      },
    );
  }
}
