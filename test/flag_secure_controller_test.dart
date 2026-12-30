import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/flag_secure_controller.dart';

// Mock native/storage: không chứng minh FLAG_SECURE Android thật.
void main() {
  test('cold start Release ON / Debug OFF truthful', () async {
    for (final (def, expected) in [(true, true), (false, false)]) {
      final calls = <bool>[];
      final c = FlagSecureController(
        loadPreference: () async => null,
        savePreference: (_) async {},
        applyNative: (e) async { calls.add(e); return true; },
        defaultEnabled: def,
      );
      await c.initialize();
      expect(c.desired, expected);
      expect(c.applied, expected);
      expect(calls, [expected]);
    }
  });

  test('restart restores persisted choice both ways', () async {
    final store = <String, bool?>{'v': true};
    final c = FlagSecureController(
      loadPreference: () async => store['v'],
      savePreference: (e) async => store['v'] = e,
      applyNative: (_) async => true,
      defaultEnabled: false,
    );
    await c.initialize();
    expect(c.applied, isTrue);
    await c.setEnabled(false);
    final c2 = FlagSecureController(
      loadPreference: () async => store['v'],
      savePreference: (e) async => store['v'] = e,
      applyNative: (_) async => true,
      defaultEnabled: true,
    );
    await c2.initialize();
    expect(c2.desired, isFalse);
    expect(c2.appliedState, FlagSecureAppliedState.off);
  });

  test('race: late preference does not overwrite user toggle', () async {
    final loadBarrier = Completer<bool?>();
    var entered = Completer<void>();
    final calls = <bool>[];
    final c = FlagSecureController(
      loadPreference: () { entered.complete(); return loadBarrier.future; },
      savePreference: (_) async {},
      applyNative: (e) async { calls.add(e); return true; },
      defaultEnabled: true,
    );
    final init = c.initialize();
    await entered.future;
    final toggle = c.setEnabled(false);
    loadBarrier.complete(true);
    await Future.wait([init, toggle]);
    expect(c.desired, isFalse);
    expect(c.appliedState, FlagSecureAppliedState.off);
    expect(calls.last, isFalse);
  });

  test('race: stale native command does not overwrite newer choice', () async {
    final nativeBarrier = Completer<bool>();
    var nativeEntered = Completer<void>();
    var first = true;
    final c = FlagSecureController(
      loadPreference: () async => null,
      savePreference: (_) async {},
      applyNative: (e) {
        if (first) {
          first = false;
          nativeEntered.complete();
          return nativeBarrier.future;
        }
        return Future.value(true);
      },
      defaultEnabled: true,
    );
    final init = c.initialize();
    await nativeEntered.future;
    final toggle = c.setEnabled(false);
    nativeBarrier.complete(true);
    await Future.wait([init, toggle]);
    expect(c.desired, isFalse);
    expect(c.appliedState, FlagSecureAppliedState.off);
  });

  test('storage error/timeout falls back to default with error', () async {
    final c = FlagSecureController(
      loadPreference: () => Completer<bool?>().future,
      savePreference: (_) async {},
      applyNative: (_) async => true,
      defaultEnabled: true,
      timeout: const Duration(milliseconds: 50),
    );
    await c.initialize();
    expect(c.desired, isTrue);
    expect(c.applied, isTrue);
  });

  test('reapply failure moves applied to unknown, not stale true', () async {
    var ok = true;
    final c = FlagSecureController(
      loadPreference: () async => null,
      savePreference: (_) async {},
      applyNative: (_) async => ok,
      defaultEnabled: true,
    );
    await c.initialize();
    expect(c.applied, isTrue);
    ok = false;
    await c.reapply();
    expect(c.appliedState, FlagSecureAppliedState.unknown);
    expect(c.applied, isFalse);
    expect(c.error, isNotNull);
  });

  test('dispose during initialize does not throw or apply late', () async {
    final barrier = Completer<bool?>();
    final calls = <bool>[];
    final c = FlagSecureController(
      loadPreference: () => barrier.future,
      savePreference: (_) async {},
      applyNative: (e) async { calls.add(e); return true; },
      defaultEnabled: true,
    );
    final init = c.initialize();
    c.dispose();
    barrier.complete(true);
    await init;
    expect(calls, isEmpty);
  });

  test('dispose cancels pending timeout and unwinds initialize', () async {
    final calls = <bool>[];
    final c = FlagSecureController(
      // Storage không bao giờ trả lời: dispose phải hủy timer timeout,
      // initialize kết thúc ngay thay vì chờ hết timeout.
      loadPreference: () => Completer<bool?>().future,
      savePreference: (_) async {},
      applyNative: (e) async { calls.add(e); return true; },
      defaultEnabled: true,
    );
    final init = c.initialize();
    // Chờ initialize thực sự vào loadPreference/timeout.
    await Future<void>.delayed(Duration.zero);
    c.dispose();
    await init.timeout(const Duration(seconds: 1));
    expect(calls, isEmpty);
    expect(c.appliedState, FlagSecureAppliedState.unknown);
  });
}
