import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/backend_config.dart';

void main() {
  group('Task 4.2 & Batch 1: Mobile Release Hardening & Network Security Config Audit', () {
    test('BackendConfig.allowDemoAuth defaults to false (Fail-Closed)', () {
      expect(BackendConfig.allowDemoAuth, isFalse);
    });

    test('AndroidManifest.xml enforces allowBackup=false, fullBackupContent=false, usesCleartextTraffic=false', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest, contains('android:allowBackup="false"'));
      expect(manifest, contains('android:fullBackupContent="false"'));
      expect(manifest, contains('android:usesCleartextTraffic="false"'));
      expect(manifest, isNot(contains('android:allowBackup="true"')));
      expect(manifest, contains('android:exported="false"'));
    });

    test('Android release build.gradle.kts enables R8 minify + resource shrinking and proguard-rules.pro exists', () {
      final gradle = File('android/app/build.gradle.kts').readAsStringSync();
      expect(gradle, contains('isMinifyEnabled = true'));
      expect(gradle, contains('isShrinkResources = true'));
      expect(gradle, contains('proguard-rules.pro'));

      final proguardFile = File('android/app/proguard-rules.pro');
      expect(proguardFile.existsSync(), isTrue);
      final proguard = proguardFile.readAsStringSync();
      expect(proguard, contains('-keep class vn.atbm.sos.sos_safe_family.**'));
      expect(proguard, contains('-keep class org.webrtc.**'));
      expect(proguard, contains('-assumenosideeffects class android.util.Log'));
    });

    test('Main & Release network_security_config.xml forbid cleartext globally and contain no unverified sample backend domain', () {
      final mainNetSec = File('android/app/src/main/res/xml/network_security_config.xml');
      final releaseNetSec = File('android/app/src/release/res/xml/network_security_config.xml');
      final debugNetSec = File('android/app/src/debug/res/xml/network_security_config.xml');

      expect(mainNetSec.existsSync(), isTrue);
      expect(releaseNetSec.existsSync(), isTrue);
      expect(debugNetSec.existsSync(), isTrue);

      for (final f in <File>[mainNetSec, releaseNetSec]) {
        final content = f.readAsStringSync();
        expect(content, contains('cleartextTrafficPermitted="false"'));
        expect(content, isNot(contains('cleartextTrafficPermitted="true"')));
        expect(content, isNot(contains('sos-api.atbm.vn')));
        expect(content, isNot(contains('<certificates src="user"')));
      }

      // Debug NSC explicitly scopes cleartext only to local dev hosts
      final debugContent = debugNetSec.readAsStringSync();
      expect(debugContent, contains('<base-config cleartextTrafficPermitted="false">'));
      expect(debugContent, contains('127.0.0.1'));
      expect(debugContent, contains('10.0.2.2'));
      expect(debugContent, isNot(contains('<certificates src="user"')));
    });
  });
}
