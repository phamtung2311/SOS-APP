import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/backend_config.dart';

void main() {
  group('Task 4.2: Mobile Release Hardening & Security Config Audit', () {
    test('BackendConfig.allowDemoAuth defaults to false (Fail-Closed)', () {
      expect(BackendConfig.allowDemoAuth, isFalse);
    });

    test('AndroidManifest.xml enforces allowBackup=false, fullBackupContent=false, usesCleartextTraffic=false', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest, contains('android:allowBackup="false"'));
      expect(manifest, contains('android:fullBackupContent="false"'));
      expect(manifest, contains('android:usesCleartextTraffic="false"'));
      expect(manifest, isNot(contains('android:allowBackup="true"')));
      // ForegroundService must stay exported="false"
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

    test('Release network_security_config.xml forbids cleartext traffic globally', () {
      final releaseNetSec = File(
        'android/app/src/release/res/xml/network_security_config.xml',
      );
      expect(releaseNetSec.existsSync(), isTrue);
      final content = releaseNetSec.readAsStringSync();
      expect(content, contains('cleartextTrafficPermitted="false"'));
      expect(content, isNot(contains('cleartextTrafficPermitted="true"')));
    });
  });
}
