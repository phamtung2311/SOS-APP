import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/certificate_pinning_service.dart';
import 'package:sos_safe_family/data/services/pinned_http_client_io.dart';
import 'package:sos_safe_family/data/services/realtime_socket_service.dart';

String _resolveNodeBinary() {
  for (final bin in <String>[r'C:\Program Files\nodejs\node.exe', 'node']) {
    try {
      if (Process.runSync(bin, const <String>['-v']).exitCode == 0) {
        return bin;
      }
    } catch (_) {}
  }
  throw StateError('Node.js binary not found');
}

void main() {
  group('Global PinnedBackendHttpOverrides Regression (main.dart startup flow)', () {
    HttpOverrides? savedGlobalOverrides;

    setUp(() {
      savedGlobalOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
    });

    tearDown(() {
      HttpOverrides.global = savedGlobalOverrides;
    });

    test('installPinnedBackendHttpOverrides + HttpClient() & HttpBackendApiClient do NOT recurse or double-apply pinning', () async {
      var globalProviderCallCount = 0;

      installPinnedBackendHttpOverrides(
        pinningServiceProvider: () {
          globalProviderCallCount += 1;
          return CertificatePinningService(
            config: CertificatePinConfig(isReleaseMode: false),
          );
        },
      );

      expect(HttpOverrides.current, isA<PinnedBackendHttpOverrides>());

      final localServer = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      localServer.listen((HttpRequest req) {
        req.response.statusCode = 200;
        req.response.headers.contentType = ContentType.json;
        req.response.write('{"ok":true,"source":"local"}');
        req.response.close();
      });

      try {
        // 1. Implicit `HttpClient()` (exact path used by Flutter `NetworkImage` / `Image.network`):
        //    Previously caused infinite recursion -> StackOverflowError!
        final implicitClient = HttpClient();
        expect(isPinnedDartIoHttpClientConfigured(implicitClient), isTrue);
        expect(globalProviderCallCount, equals(1));

        final req = await implicitClient.getUrl(
          Uri.parse('http://127.0.0.1:${localServer.port}/api/avatars/demo_m1'),
        );
        final resp = await req.close();
        final body = await utf8.decodeStream(resp);
        expect(resp.statusCode, equals(200));
        expect(jsonDecode(body)['ok'], isTrue);

        // Remote cleartext HTTP through implicit `HttpClient()` is still strictly blocked!
        await expectLater(
          () => implicitClient.getUrl(
            Uri.parse('http://evil.example.com/avatar.png'),
          ),
          throwsA(isA<InsecureTransportException>()),
        );
        implicitClient.close(force: true);

        // 2. Explicit `createPinnedHttpClient` / `HttpBackendApiClient` / `SocketIoRealtimeService`
        //    while `HttpOverrides.global` is active MUST NOT invoke `PinnedBackendHttpOverrides`
        //    a second time (zero double-configuration)!
        final countBeforeExplicit = globalProviderCallCount;
        final apiClient = HttpBackendApiClient(
          baseUrl: 'http://127.0.0.1:${localServer.port}',
          isReleaseMode: false,
        );
        final apiRes = await apiClient.get('/health');
        expect(apiRes['ok'], isTrue);
        expect(globalProviderCallCount, equals(countBeforeExplicit));

        final socketService = SocketIoRealtimeService(
          baseUrl: 'http://127.0.0.1:${localServer.port}',
          isReleaseMode: false,
          enableAutoReconnect: false,
        );
        await socketService.disconnect();
        expect(globalProviderCallCount, equals(countBeforeExplicit));
      } finally {
        await localServer.close(force: true);
      }
    });

    test('Global PinnedBackendHttpOverrides still enforces pre-request TLS Certificate Pinning (0-byte leak on wrong pin)', () async {
      final nodeBin = _resolveNodeBinary();
      final tempDir = Directory.systemTemp.createTempSync('sos_override_tls_');
      try {
        final genRes = Process.runSync(
          nodeBin,
          <String>[
            '--input-type=module',
            '-e',
            "import { generateLocalDemoTlsBundle } from './backend/scripts/generateLocalDemoTls.js'; "
                "process.stdout.write(JSON.stringify(generateLocalDemoTlsBundle(${jsonEncode(tempDir.path)})));",
          ],
          workingDirectory: Directory.current.path,
        );
        expect(genRes.exitCode, equals(0), reason: '${genRes.stderr}');
        final manifest =
            jsonDecode(genRes.stdout as String) as Map<String, dynamic>;
        final caPem = File(manifest['caCertPath'] as String).readAsStringSync();
        final primaryPin =
            (manifest['primary'] as Map)['spkiSha256Base64'] as String;
        final backupPin =
            (manifest['backup'] as Map)['spkiSha256Base64'] as String;
        final primaryCertPath =
            (manifest['primary'] as Map)['certPath'] as String;
        final primaryKeyPath =
            (manifest['primary'] as Map)['keyPath'] as String;
        final wrongPinCertPath =
            (manifest['rogueWrongPin'] as Map)['certPath'] as String;
        final wrongPinKeyPath =
            (manifest['rogueWrongPin'] as Map)['keyPath'] as String;

        installPinnedBackendHttpOverrides(
          pinningServiceProvider: () => CertificatePinningService(
            config: CertificatePinConfig(
              isReleaseMode: false,
              hostPins: <String, Set<String>>{
                '127.0.0.1': <String>{primaryPin, backupPin},
              },
              requiredPinHosts: const <String>{'127.0.0.1'},
              trustedCaPem: caPem,
            ),
          ),
        );

        // A. Valid pinned HTTPS server via implicit `HttpClient()` -> succeeds
        final validCtx = SecurityContext()
          ..useCertificateChain(primaryCertPath)
          ..usePrivateKey(primaryKeyPath);
        final validHttps = await HttpServer.bindSecure(
          InternetAddress.loopbackIPv4,
          0,
          validCtx,
        );
        validHttps.listen((HttpRequest req) {
          req.response.statusCode = 200;
          req.response.write('AVATAR_PNG_OK');
          req.response.close();
        });

        // B. Wrong-pin MITM server (trusted CA + valid SAN 127.0.0.1, wrong SPKI) -> rejected before sending HTTP!
        final mitmCtx = SecurityContext()
          ..useCertificateChain(wrongPinCertPath)
          ..usePrivateKey(wrongPinKeyPath);
        final mitmRawServer = await SecureServerSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
          mitmCtx,
        );
        final leakedBytes = <int>[];
        final mitmSub = mitmRawServer.listen((SecureSocket sock) {
          sock.listen(leakedBytes.addAll, onError: (_) {});
        });

        final implicitClient = HttpClient();
        try {
          final okReq = await implicitClient.getUrl(
            Uri.parse('https://127.0.0.1:${validHttps.port}/api/avatars/m1'),
          );
          final okResp = await okReq.close();
          expect(await utf8.decodeStream(okResp), equals('AVATAR_PNG_OK'));

          await expectLater(
            () => implicitClient.getUrl(
              Uri.parse(
                'https://127.0.0.1:${mitmRawServer.port}/api/avatars/m1',
              ),
            ),
            throwsA(
              isA<CertificatePinningException>().having(
                (e) => e.code,
                'code',
                'PIN_MISMATCH',
              ),
            ),
          );
          expect(leakedBytes, isEmpty);
        } finally {
          implicitClient.close(force: true);
          await validHttps.close(force: true);
          await mitmSub.cancel();
          await mitmRawServer.close();
        }
      } finally {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      }
    });
  });
}
