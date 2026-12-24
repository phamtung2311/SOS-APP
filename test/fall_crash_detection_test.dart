import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/fall_crash_detector.dart';
import 'package:sos_safe_family/data/services/fall_crash_service.dart';
import 'package:sos_safe_family/data/services/push_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/data/services/sos_audio_service.dart';
import 'package:sos_safe_family/presentation/screens/fall_crash_countdown_screen.dart';

import 'fixtures/fall_crash_dataset.dart';
import 'helper/fake_backend_client.dart';

class _InMemoryFlutterSecureStorage extends FlutterSecureStorage {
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
  }) async => _store[key];

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _store.remove(key);

  @override
  Future<Map<String, String>> readAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => Map<String, String>.from(_store);

  @override
  Future<void> deleteAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => _store.clear();
}

class _NoopPushService extends PushService {
  @override
  Future<void> initialize({
    required String? currentUserUid,
    void Function(RemoteMessage message)? onForegroundMessage,
    void Function(RemoteMessage message)? onMessageOpenedApp,
  }) async {}

  @override
  void dispose() {}
}

class _SilentAudioBackend implements SosAudioHardwareBackend {
  @override
  Future<bool> playAudio(Uint8List bytes) async => true;

  @override
  void setOnPlaybackCompleted(VoidCallback? callback) {}

  @override
  Future<bool> startRecording({required int maxSeconds}) async => false;

  @override
  Future<void> stopAudio() async {}

  @override
  Future<Uint8List?> stopRecording() async => null;
}

class _FakeSensorStreamTransport implements SensorStreamTransport {
  final StreamController<SensorSample> _controller =
      StreamController<SensorSample>.broadcast();
  int hapticStartCount = 0;
  int hapticStopCount = 0;

  void emitSample(SensorSample sample) {
    _controller.add(sample);
  }

  @override
  Stream<SensorSample> get sensorStream => _controller.stream;

  @override
  Future<Map<String, dynamic>> getSensorCapabilities() async =>
      const <String, dynamic>{
        'hasAccelerometer': true,
        'hasGyroscope': true,
        'targetRateHz': 50,
      };

  @override
  Future<bool> triggerHapticAlert() async {
    hapticStartCount++;
    return true;
  }

  @override
  Future<bool> stopHapticAlert() async {
    hapticStopCount++;
    return true;
  }

  Future<void> dispose() => _controller.close();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('R3.4: Fall & Motorbike Crash Detector Benchmark (50 Hz dataset)', () {
    test('achieves FPR <= 5.0% and FNR <= 5.0% across 27 labeled scenarios including stationary hard-floor drop', () {
      final dataset = buildFallCrashBenchmarkDataset();
      expect(dataset.length, greaterThanOrEqualTo(24));

      var tp = 0;
      var fp = 0;
      var tn = 0;
      var fn = 0;
      final misclassified = <String>[];

      for (final scenario in dataset) {
        final detector = FallCrashDetector();
        FallCrashDetectionEvent? detected;
        for (final s in scenario.samples) {
          final res = detector.processSample(s);
          if (res != null) {
            detected ??= res;
          }
        }

        final isPositiveExpected = scenario.expectedKind != null;
        final isPositivePredicted = detected != null;

        if (isPositiveExpected && isPositivePredicted) {
          if (detected.kind == scenario.expectedKind) {
            tp++;
          } else {
            fn++;
            misclassified.add(
              '${scenario.id}: expected ${scenario.expectedKind}, got ${detected.kind}',
            );
          }
        } else if (isPositiveExpected && !isPositivePredicted) {
          fn++;
          misclassified.add(
            '${scenario.id}: expected ${scenario.expectedKind}, got null (FN)',
          );
        } else if (!isPositiveExpected && isPositivePredicted) {
          fp++;
          misclassified.add(
            '${scenario.id}: expected null, got ${detected.kind} (FP, reason=${detected.reason})',
          );
        } else {
          tn++;
        }
      }

      final fpr = (fp + tn) == 0 ? 0.0 : fp / (fp + tn);
      final fnr = (fn + tp) == 0 ? 0.0 : fn / (fn + tp);

      // In báo cáo benchmark chính xác từ tập thử
      debugPrint(
        '[FallCrashBenchmark] total=${dataset.length} TP=$tp FP=$fp TN=$tn FN=$fn '
        'FPR=${(fpr * 100).toStringAsFixed(2)}% FNR=${(fnr * 100).toStringAsFixed(2)}%',
      );
      if (misclassified.isNotEmpty) {
        debugPrint('[FallCrashBenchmark] Misclassified: $misclassified');
      }

      expect(misclassified, isEmpty);
      expect(fpr, lessThanOrEqualTo(0.05));
      expect(fnr, lessThanOrEqualTo(0.05));
    });
  });

  group('R3.4: FallCrashService countdown, cancel & AppState auto-SOS', () {
    test('starts haptic alert & countdown on detection, cancels cleanly with "TÔI ỔN — HỦY", and auto-triggers SOS on expiry', () async {
      final store = FakeBackendStore();
      final api = store.clientFor(uid: 'demo_m1', email: 'm1@gmail.com');
      final transport = _FakeSensorStreamTransport();
      final fallService = FallCrashService(transport: transport);
      final storage = SecureStorageService(
        storage: _InMemoryFlutterSecureStorage(),
      );
      final crypto = CryptoService();

      final appState = AppState(
        authService: AuthService(
          apiClient: api,
          cryptoService: crypto,
          secureStorage: storage,
        ),
        cryptoService: crypto,
        apiClient: api,
        realtimeService: store.realtime,
        secureStorage: storage,
        pushService: _NoopPushService(),
        sosAudioService: SosAudioService(backend: _SilentAudioBackend()),
        fallCrashService: fallService,
        batteryLevelReader: () async => 85,
      );

      await appState.signInWithTestAccount(
        email: 'm1@gmail.com',
        displayName: 'An',
        uid: 'demo_m1',
      );
      await appState.createFamily('Gia đình An', relation: 'Con');
      store.enforceFamilyForSos = true;

      // Opt-in + shorten countdown to 10s (minimum allowed)
      await fallService.setEnabled(true);
      await fallService.setCountdownSeconds(10);

      // Feed a fall scenario through stream -> triggers countdown
      final fallScenario = buildFallCrashBenchmarkDataset().firstWhere(
        (s) => s.id == 'pos_forward_fall',
      );
      for (final sample in fallScenario.samples) {
        transport.emitSample(sample);
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(fallService.isCountdownActive, isTrue);
      expect(fallService.activeEvent?.kind, 'fall_detection');
      expect(transport.hapticStartCount, 1);

      // User cancels -> stops haptic and does NOT dispatch SOS
      await fallService.cancelCountdown();
      expect(fallService.isCountdownActive, isFalse);
      expect(transport.hapticStopCount, 1);
      expect(store.sosEvents, isEmpty);

      // Now simulate motorbike crash countdown & triggerNow (equivalent to 0s expiry)
      final crashEvent = FallCrashDetectionEvent(
        kind: 'crash_detection',
        detectedAtMs: DateTime.now().millisecondsSinceEpoch,
        peakG: 5.2,
        peakOmegaRadS: 4.5,
        reason: 'crash_high_g_still',
      );
      fallService.startCountdownForEvent(crashEvent);
      expect(fallService.isCountdownActive, isTrue);
      expect(transport.hapticStartCount, 2);

      await fallService.triggerNow();
      expect(fallService.isCountdownActive, isFalse);
      expect(transport.hapticStopCount, 2);
      expect(store.sosEvents.length, 1);
      expect(store.sosEvents.values.first['triggerSource'], 'crash_detection');

      appState.dispose();
      await transport.dispose();
    });

    testWidgets('FallCrashCountdownScreen renders countdown and cancels via "TÔI ỔN — HỦY"', (
      WidgetTester tester,
    ) async {
      final transport = _FakeSensorStreamTransport();
      var autoSosCount = 0;
      final service = FallCrashService(
        transport: transport,
        onAutoSos: (_) async => autoSosCount++,
      );
      await service.setCountdownSeconds(15);
      service.startCountdownForEvent(
        const FallCrashDetectionEvent(
          kind: 'fall_detection',
          detectedAtMs: 1000,
          peakG: 3.3,
          peakOmegaRadS: 2.9,
          reason: 'free_fall_impact_still',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: FallCrashCountdownScreen(service: service),
        ),
      );
      await tester.pump();

      expect(find.text('PHÁT HIỆN NGÃ BẤT THƯỜNG'), findsOneWidget);
      expect(find.text('TÔI ỔN — HỦY'), findsOneWidget);
      expect(find.text('GỬI SOS NGAY'), findsOneWidget);

      await tester.tap(find.byKey(const Key('fall_crash_cancel_btn')));
      await tester.pumpAndSettle();

      expect(service.isCountdownActive, isFalse);
      expect(autoSosCount, 0);

      service.dispose();
      await transport.dispose();
    });
  });
}
