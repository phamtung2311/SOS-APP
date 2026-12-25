import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/biometric_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/dead_man_switch_service.dart';
import 'package:sos_safe_family/data/services/duress_pin_service.dart';
import 'package:sos_safe_family/data/services/fall_crash_detector.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/presentation/screens/fake_call_screen.dart';

const double _g = FallCrashThresholds.standardGravityMs2;

SensorSample _sample(
  int tsMs, {
  double g = 1.0,
  double omega = 0.04,
  double? speedKmh,
}) =>
    SensorSample(
      timestampMs: tsMs,
      ax: 0,
      ay: 0,
      az: g * _g,
      gx: omega,
      gy: 0,
      gz: 0,
      speedMps: speedKmh == null ? null : speedKmh / 3.6,
    );

List<SensorSample> _buildFrames(
  List<(double g, double omega, double? speedKmh)> frames, {
  int startTsMs = 1000,
  int stepMs = 20,
}) {
  final out = <SensorSample>[];
  var ts = startTsMs;
  for (final f in frames) {
    out.add(_sample(ts, g: f.$1, omega: f.$2, speedKmh: f.$3));
    ts += stepMs;
  }
  return out;
}

void _appendSteady(
  List<(double, double, double?)> list,
  int count, {
  double g = 1.0,
  double omega = 0.04,
  double? speedKmh,
}) {
  for (var i = 0; i < count; i++) {
    list.add((g, omega, speedKmh));
  }
}

FallCrashDetectionEvent? _runDetector(List<SensorSample> samples) {
  final d = FallCrashDetector();
  FallCrashDetectionEvent? hit;
  for (final s in samples) {
    final res = d.processSample(s);
    if (res != null) hit ??= res;
  }
  return hit;
}

class _InMemSecureStorage extends FlutterSecureStorage {
  final Map<String, String> _store = <String, String>{};

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    if (value == null) {
      _store.remove(key);
    } else {
      _store[key] = value;
    }
  }

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      _store[key];

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      _store.remove(key);

  @override
  Future<Map<String, String>> readAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      Map<String, String>.from(_store);

  @override
  Future<void> deleteAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      _store.clear();
}

class _SkewServerApi implements BackendApiClient {
  _SkewServerApi(this.serverNow);
  final DateTime serverNow;
  Map<String, dynamic>? activeTimer;

  @override
  Future<Map<String, dynamic>> get(String path) async {
    if (path == '/api/dead-man-switches/active') {
      return <String, dynamic>{
        'timer': activeTimer,
        'serverNow': serverNow.toIso8601String(),
      };
    }
    return <String, dynamic>{};
  }

  @override
  Future<Map<String, dynamic>> post(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    if (path == '/api/dead-man-switches') {
      final durationSec = (body?['durationSec'] as num?)?.toInt() ?? 300;
      activeTimer = <String, dynamic>{
        'id': 'dms_skew_reg_1',
        'status': 'armed',
        'durationSec': durationSec,
        'gracePeriodSec': (body?['gracePeriodSec'] as num?)?.toInt() ?? 60,
        'expiresAt':
            serverNow.add(Duration(seconds: durationSec)).toIso8601String(),
      };
      return <String, dynamic>{
        'timer': activeTimer,
        'serverNow': serverNow.toIso8601String(),
      };
    }
    if (path.endsWith('/extend')) {
      final addSec = (body?['addSeconds'] as num?)?.toInt() ?? 300;
      final prevExp = DateTime.parse(activeTimer!['expiresAt'] as String);
      activeTimer = <String, dynamic>{
        ...?activeTimer,
        'durationSec': (activeTimer!['durationSec'] as int) + addSec,
        'expiresAt': prevExp.add(Duration(seconds: addSec)).toIso8601String(),
      };
      return <String, dynamic>{
        'timer': activeTimer,
        'serverNow': serverNow.toIso8601String(),
      };
    }
    return <String, dynamic>{'ok': true};
  }

  @override
  Future<Map<String, dynamic>> patch(
    String path, [
    Map<String, dynamic>? body,
  ]) async =>
      <String, dynamic>{'timer': activeTimer};

  @override
  Future<Map<String, dynamic>> put(
    String path, [
    Map<String, dynamic>? body,
  ]) async =>
      <String, dynamic>{};

  @override
  Future<void> delete(String path) async {}
}

class _ThrowingRingtonePlayer implements FakeCallRingtonePlayer {
  @override
  Future<void> startIncomingRingtone() async {}

  @override
  Future<void> stop() async => throw StateError('Audio backend failure');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Challenger Regression Probes (Reproducible Edge-Case Bugs)', () {
    test('R3.4: rejects phone fumble-drop (preOmega >= 1.8) with elastic micro-bounce and 5s stillness', () {
      final frames = <(double, double, double?)>[];
      _appendSteady(frames, 20, g: 1.0, omega: 0.2);
      _appendSteady(frames, 20, g: 0.15, omega: 1.9);
      frames.addAll([
        (3.2, 2.6, null),
        (2.1, 2.1, null),
        (1.85, 1.5, null),
        (0.9, 0.8, null),
        (1.85, 1.2, null),
      ]);
      _appendSteady(frames, 250, g: 1.0, omega: 0.02);

      expect(_runDetector(_buildFrames(frames)), isNull);
    });

    test('R3.4: rejects hard-floor phone drop whose micro-bounce occurs at +260ms (after 240ms impact window)', () {
      final frames = <(double, double, double?)>[];
      _appendSteady(frames, 20, g: 1.0, omega: 0.15);
      _appendSteady(frames, 20, g: 0.12, omega: 0.8);
      frames.addAll([
        (3.5, 2.6, null),
        (2.1, 2.0, null),
        (1.85, 1.4, null),
        (0.9, 0.7, null),
      ]);
      _appendSteady(frames, 9, g: 1.0, omega: 0.2);
      frames.addAll([
        (2.2, 1.8, null),
        (1.7, 1.2, null),
      ]);
      _appendSteady(frames, 250, g: 1.0, omega: 0.02);

      expect(_runDetector(_buildFrames(frames)), isNull);
    });

    test('R3.4: rejects motorbike 4.3g pothole when rider continues riding at 28 km/h', () {
      final frames = <(double, double, double?)>[];
      _appendSteady(frames, 30, g: 1.02, omega: 0.2, speedKmh: 30.0);
      frames.addAll([
        (2.4, 2.0, 28.0),
        (4.3, 2.8, 26.0),
        (2.5, 1.9, 27.0),
        (1.85, 1.1, 28.0),
      ]);
      _appendSteady(frames, 240, g: 1.05, omega: 0.25, speedKmh: 28.0);

      expect(_runDetector(_buildFrames(frames)), isNull);
    });

    test('R3.4: detects 60ms >= 1.8g fall pulse when leading 1.80g sample precedes 2.60g trigger', () {
      final frames = <(double, double, double?)>[];
      _appendSteady(frames, 25);
      _appendSteady(frames, 6, g: 0.35, omega: 2.8);
      frames.addAll([
        (1.80, 2.40, null),
        (2.60, 2.40, null),
        (1.80, 2.0, null),
      ]);
      _appendSteady(frames, 240);

      expect(_runDetector(_buildFrames(frames))?.kind, 'fall_detection');
    });

    test('R2: armTimer & extendTimer adjust expiresAt for device clock > server clock (+10m skew)', () async {
      final serverNow = DateTime.utc(2026, 12, 24, 10, 0, 0);
      final deviceNow = serverNow.add(const Duration(minutes: 10));
      final api = _SkewServerApi(serverNow);
      final storage = SecureStorageService(storage: _InMemSecureStorage());
      final crypto = CryptoService();
      final bio = BiometricService(secureStorage: storage, cryptoService: crypto);
      final duress = DuressPinService(biometricService: bio);

      var prematureExpiryCalls = 0;
      late final DeadManSwitchService dms;
      dms = DeadManSwitchService(
        apiProvider: () => api,
        biometricService: bio,
        duressPinService: duress,
        cryptoService: crypto,
        clock: () => deviceNow,
        onLocalExpiryFallback: (timer) async {
          prematureExpiryCalls++;
          await dms.handleServerBackedExpiry(timer);
        },
      );

      await dms.armTimer(duration: const Duration(minutes: 5));
      expect(dms.remainingDuration.inSeconds, closeTo(300, 2));

      await Future<void>.delayed(const Duration(milliseconds: 1200));
      expect(prematureExpiryCalls, 0);

      await dms.extendTimer(const Duration(minutes: 5));
      expect(dms.remainingDuration.inSeconds, closeTo(600, 2));

      dms.dispose();
    });

    testWidgets('R4.1: FakeCallScreen still transitions to live call timer if ringtonePlayer.stop() throws', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: FakeCallScreen(
            callerLabel: 'Mẹ',
            ringtonePlayer: _ThrowingRingtonePlayer(),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.byKey(const Key('fake_call_accept_btn')));
      await tester.pump();
      expect(find.byKey(const Key('fake_call_timer_text')), findsOneWidget);
    });
  });
}
