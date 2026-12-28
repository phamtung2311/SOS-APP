import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/certificate_pinning_service.dart';
import 'package:sos_safe_family/data/services/pinned_http_client.dart';
import 'package:sos_safe_family/data/services/realtime_socket_service.dart';

String _resolveNodeBinary() {
  final candidates = <String>[
    r'C:\Program Files\nodejs\node.exe',
    'node',
  ];
  for (final bin in candidates) {
    try {
      final res = Process.runSync(bin, const <String>['-v']);
      if (res.exitCode == 0) return bin;
    } catch (_) {}
  }
  throw StateError('Node.js binary not found for real TLS/Socket.IO integration tests.');
}

class _GeneratedTlsFixture {
  _GeneratedTlsFixture({
    required this.tempDir,
    required this.manifest,
    required this.caPem,
  });

  final Directory tempDir;
  final Map<String, dynamic> manifest;
  final String caPem;

  String get caCertPath => manifest['caCertPath'] as String;
  String get primaryKeyPath => (manifest['primary'] as Map)['keyPath'] as String;
  String get primaryCertPath => (manifest['primary'] as Map)['certPath'] as String;
  String get primarySpkiPin =>
      (manifest['primary'] as Map)['spkiSha256Base64'] as String;
  String get primaryCertDerPin =>
      (manifest['primary'] as Map)['certDerSha256Base64'] as String;

  String get backupKeyPath => (manifest['backup'] as Map)['keyPath'] as String;
  String get backupCertPath => (manifest['backup'] as Map)['certPath'] as String;
  String get backupSpkiPin =>
      (manifest['backup'] as Map)['spkiSha256Base64'] as String;

  String get wrongHostKeyPath =>
      (manifest['wrongHost'] as Map)['keyPath'] as String;
  String get wrongHostCertPath =>
      (manifest['wrongHost'] as Map)['certPath'] as String;

  String get rogueUntrustedKeyPath =>
      (manifest['rogueUntrusted'] as Map)['keyPath'] as String;
  String get rogueUntrustedCertPath =>
      (manifest['rogueUntrusted'] as Map)['certPath'] as String;

  String get rogueWrongPinKeyPath =>
      (manifest['rogueWrongPin'] as Map)['keyPath'] as String;
  String get rogueWrongPinCertPath =>
      (manifest['rogueWrongPin'] as Map)['certPath'] as String;

  static _GeneratedTlsFixture create(String nodeBin) {
    final tempDir = Directory.systemTemp.createTempSync('sos_dart_tls_it_');
    final script = '''
import { generateLocalDemoTlsBundle } from './backend/scripts/generateLocalDemoTls.js';
const m = generateLocalDemoTlsBundle(${jsonEncode(tempDir.path)});
process.stdout.write(JSON.stringify(m));
''';
    final res = Process.runSync(
      nodeBin,
      <String>['--input-type=module', '-e', script],
      workingDirectory: Directory.current.path,
    );
    if (res.exitCode != 0) {
      tempDir.deleteSync(recursive: true);
      throw StateError('Failed to generate TLS test bundle: ${res.stderr}');
    }
    final manifest =
        jsonDecode(res.stdout as String) as Map<String, dynamic>;
    final caPem = File(manifest['caCertPath'] as String).readAsStringSync();
    return _GeneratedTlsFixture(
      tempDir: tempDir,
      manifest: manifest,
      caPem: caPem,
    );
  }

  void dispose() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  }
}

/// Máy chủ Node.js HTTPS + Express + Socket.IO thật chạy trên cổng ephemeral
/// (sử dụng MemoryRepositories nên KHÔNG chạm tới PostgreSQL hiện tại).
class _LiveNodeHttpsBackend {
  _LiveNodeHttpsBackend._({
    required this.process,
    required this.port,
    required this.recordedEvents,
    required this.events,
  });

  final Process process;
  final int port;
  final List<Map<String, dynamic>> recordedEvents;
  final Stream<Map<String, dynamic>> events;

  String get httpsBaseUrl => 'https://127.0.0.1:$port';

  static Future<_LiveNodeHttpsBackend> start({
    required String nodeBin,
    required String keyPath,
    required String certPath,
    int port = 0,
    bool blockWebSocketUpgrade = false,
  }) async {
    final inlineServer = '''
import fs from 'node:fs';
import https from 'node:https';
import { createApp } from './backend/src/app.js';
import { createRealtimeHub } from './backend/src/realtime/socket.js';
import { createMemoryRepositories } from './backend/src/repositories/memoryRepositories.js';

const repos = createMemoryRepositories();
await repos.users.upsertProfile('m1', {
  uid: 'm1',
  email: 'm1@gmail.com',
  displayName: 'Member 1',
  publicKey: 'pk_m1',
});

const server = https.createServer({
  key: fs.readFileSync(${jsonEncode(keyPath)}),
  cert: fs.readFileSync(${jsonEncode(certPath)}),
  minVersion: 'TLSv1.2',
});

let app = null;
server.on('request', (req, res) => {
  process.stdout.write(JSON.stringify({
    type: 'http_request',
    method: req.method,
    url: req.url,
    hasAuthHeader: Boolean(req.headers.authorization),
  }) + '\\n');
  if (!String(req.url ?? '').startsWith('/socket.io')) {
    app?.(req, res);
  }
});

const tokenVerifier = async (token) => {
  process.stdout.write(JSON.stringify({
    type: 'token_received',
    tokenPrefix: String(token ?? '').slice(0, 8),
  }) + '\\n');
  if (token === 'valid_jwt_m1' || token === 'demo:m1') {
    return { uid: 'm1', email: 'm1@gmail.com', name: 'Member 1' };
  }
  throw new Error('INVALID_TOKEN');
};

const realtime = createRealtimeHub({ server, repos, tokenVerifier });
if (${blockWebSocketUpgrade ? 'true' : 'false'}) {
  // Mô phỏng tường lửa / proxy doanh nghiệp chặn HTTP Upgrade: websocket nhưng cho phép HTTPS GET/POST
  server.removeAllListeners('upgrade');
  server.on('upgrade', (req, socket) => {
    process.stdout.write(JSON.stringify({
      type: 'ws_upgrade_blocked',
      url: req.url,
    }) + '\\n');
    socket.write('HTTP/1.1 400 WebSocket Upgrade Blocked By Proxy\\r\\nConnection: close\\r\\n\\r\\n');
    socket.destroy();
  });
}

app = createApp({ repos, realtime, tokenVerifier, enableRateLimit: false });
app.post('/test-ping-realtime', (req, res) => {
  realtime.emitToUser('m1', 'security:ping', { ok: true, nonce: req.body?.nonce ?? 'n1' });
  res.json({ emitted: true });
});

server.listen($port, '127.0.0.1', () => {
  const actualPort = server.address().port;
  process.stdout.write(JSON.stringify({ type: 'listening', port: actualPort }) + '\\n');
});

process.stdin.setEncoding('utf8');
process.stdin.on('data', (chunk) => {
  if (chunk.includes('SHUTDOWN')) {
    realtime.io?.close();
    server.close(() => process.exit(0));
    setTimeout(() => process.exit(0), 300);
  }
});
''';

    final proc = await Process.start(
      nodeBin,
      <String>['--input-type=module', '-e', inlineServer],
      workingDirectory: Directory.current.path,
    );

    final recorded = <Map<String, dynamic>>[];
    final eventCtrl = StreamController<Map<String, dynamic>>.broadcast();
    final portCompleter = Completer<int>();

    // Ghi nhận MỌI sự kiện stdout ngay từ thời điểm process khởi tạo (không có cửa sổ race!)
    proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          final trimmed = line.trim();
          if (!trimmed.startsWith('{')) return;
          try {
            final map = jsonDecode(trimmed) as Map<String, dynamic>;
            recorded.add(map);
            if (map['type'] == 'listening' && !portCompleter.isCompleted) {
              portCompleter.complete(map['port'] as int);
            }
            if (!eventCtrl.isClosed) {
              eventCtrl.add(map);
            }
          } catch (_) {}
        });

    final stderrBuf = StringBuffer();
    proc.stderr.transform(utf8.decoder).listen(stderrBuf.write);

    final actualPort = await portCompleter.future.timeout(
      const Duration(seconds: 12),
      onTimeout: () {
        proc.kill();
        throw StateError('Node HTTPS test server timed out: $stderrBuf');
      },
    );

    return _LiveNodeHttpsBackend._(
      process: proc,
      port: actualPort,
      recordedEvents: recorded,
      events: eventCtrl.stream,
    );
  }

  Future<void> stop() async {
    try {
      process.stdin.writeln('SHUTDOWN');
      await process.exitCode.timeout(const Duration(seconds: 3));
    } catch (_) {
      process.kill();
    }
  }
}

/// Harness raw `SecureServerSocket` dùng chung cho cả Negative Test (0-byte khi sai pin)
/// và Positive Control (ghi đầy đủ plaintext HTTP/token/body khi đúng pin).
class _RawTlsCaptureHarness {
  _RawTlsCaptureHarness._({
    required this.server,
    required this.sub,
    required this.capturedPlaintextBytes,
    required this.sessionDoneFutures,
  });

  final SecureServerSocket server;
  final StreamSubscription<SecureSocket> sub;
  final List<int> capturedPlaintextBytes;
  final List<Future<void>> sessionDoneFutures;
  final StreamController<int> _acceptCountCtrl =
      StreamController<int>.broadcast();
  int acceptedTlsConnections = 0;

  int get port => server.port;

  static Future<_RawTlsCaptureHarness> bind({
    required String certPath,
    required String keyPath,
    bool respondHttp200OnData = false,
  }) async {
    final serverCtx = SecurityContext()
      ..useCertificateChain(certPath)
      ..usePrivateKey(keyPath);
    final rawServer = await SecureServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
      serverCtx,
    );

    final captured = <int>[];
    final doneFutures = <Future<void>>[];
    late _RawTlsCaptureHarness harness;

    final sub = rawServer.listen((SecureSocket clientSocket) {
      harness.acceptedTlsConnections += 1;
      if (!harness._acceptCountCtrl.isClosed) {
        harness._acceptCountCtrl.add(harness.acceptedTlsConnections);
      }
      final done = Completer<void>();
      doneFutures.add(done.future);
      var responded = false;

      clientSocket.listen(
        (Uint8List data) {
          captured.addAll(data);
          if (respondHttp200OnData && !responded) {
            responded = true;
            const body = '{"ok":true}';
            clientSocket.write(
              'HTTP/1.1 200 OK\r\n'
              'Content-Type: application/json\r\n'
              'Content-Length: ${body.length}\r\n'
              'Connection: close\r\n\r\n'
              '$body',
            );
            unawaited(clientSocket.flush().then((_) => clientSocket.close()));
          }
        },
        onError: (_) {
          if (!done.isCompleted) done.complete();
        },
        onDone: () {
          if (!done.isCompleted) done.complete();
        },
      );
    });

    harness = _RawTlsCaptureHarness._(
      server: rawServer,
      sub: sub,
      capturedPlaintextBytes: captured,
      sessionDoneFutures: doneFutures,
    );
    return harness;
  }

  Future<void> waitForAcceptedAndClosed(int expectedConnections) async {
    if (acceptedTlsConnections < expectedConnections) {
      await _acceptCountCtrl.stream
          .firstWhere((count) => count >= expectedConnections)
          .timeout(const Duration(seconds: 5));
    }
    if (sessionDoneFutures.isEmpty) return;
    await Future.wait(List<Future<void>>.from(sessionDoneFutures)).timeout(
      const Duration(seconds: 5),
    );
  }

  String get capturedText =>
      utf8.decode(capturedPlaintextBytes, allowMalformed: true);

  Future<void> close() async {
    await sub.cancel();
    await _acceptCountCtrl.close();
    await server.close();
  }
}

Uint8List _pemCertToDer(String pem) {
  final lines = pem
      .split(RegExp(r'\r?\n'))
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty && !l.startsWith('-----'))
      .join();
  return Uint8List.fromList(base64Decode(lines));
}

void main() {
  late String nodeBin;
  late _GeneratedTlsFixture tls;

  setUpAll(() {
    nodeBin = _resolveNodeBinary();
    tls = _GeneratedTlsFixture.create(nodeBin);
  });

  tearDownAll(() {
    tls.dispose();
  });

  group('Real X.509 & TLS Certificate Pinning + Pre-Request Zero-Leakage Proof (with Positive Control)', () {
    test('ASN.1 SPKI SHA-256 extractor matches OpenSSL / Node.js X509Certificate SPKI pin 1:1 and Release enforces strict Leaf SPKI (rejects CA intermediate/root pin)', () {
      final primaryDer = _pemCertToDer(
        File(tls.primaryCertPath).readAsStringSync(),
      );
      final backupDer = _pemCertToDer(
        File(tls.backupCertPath).readAsStringSync(),
      );
      final caDer = _pemCertToDer(
        File(tls.caCertPath).readAsStringSync(),
      );
      final caSpkiPin = CertificatePinningService.computeSpkiPinBase64(caDer)!;

      expect(
        CertificatePinningService.computeSpkiPinBase64(primaryDer),
        equals(tls.primarySpkiPin),
      );
      expect(
        CertificatePinningService.computePinBase64(primaryDer),
        equals(tls.primaryCertDerPin),
      );
      expect(
        CertificatePinningService.computeSpkiPinBase64(backupDer),
        equals(tls.backupSpkiPin),
      );

      // In Release mode, real X.509 leaf certificates match primary/backup Leaf SPKI pins...
      final releasePinService = CertificatePinningService(
        config: CertificatePinConfig(
          isReleaseMode: true,
          hostPins: <String, Set<String>>{
            'api.sos-prod.vn': <String>{tls.primarySpkiPin, tls.backupSpkiPin},
          },
          requiredPinHosts: const <String>{'api.sos-prod.vn'},
        ),
      );
      expect(
        releasePinService.verifyCertificateDer(
          'api.sos-prod.vn',
          primaryDer,
          requirePin: true,
        ),
        isTrue,
      );
      expect(
        releasePinService.verifyCertificateDer(
          'api.sos-prod.vn',
          backupDer,
          requirePin: true,
        ),
        isTrue,
      );

      // ...and pinning the issuing CA SPKI (instead of leaf SPKI) does NOT match leaf peerCertificate!
      final misconfiguredCaPinnedService = CertificatePinningService(
        config: CertificatePinConfig(
          isReleaseMode: true,
          hostPins: <String, Set<String>>{
            'api.sos-prod.vn': <String>{caSpkiPin, tls.backupSpkiPin},
          },
          requiredPinHosts: const <String>{'api.sos-prod.vn'},
        ),
      );
      expect(
        misconfiguredCaPinnedService.verifyCertificateDer(
          'api.sos-prod.vn',
          primaryDer,
          requirePin: true,
        ),
        isFalse,
      );
    });

    test('ZERO-BYTE LEAKAGE PROOF + POSITIVE CONTROL on identical raw SecureServerSocket harness', () async {
      final pinningService = CertificatePinningService(
        config: CertificatePinConfig(
          hostPins: <String, Set<String>>{
            '127.0.0.1': <String>{tls.primarySpkiPin, tls.backupSpkiPin},
          },
          requiredPinHosts: const <String>{'127.0.0.1'},
          trustedCaPem: tls.caPem,
        ),
      );

      // 1. POSITIVE CONTROL: Same raw SecureServerSocket harness WITH matching Primary cert
      //    proves the harness captures full decrypted HTTP headers, Bearer token, and JSON body.
      final controlHarness = await _RawTlsCaptureHarness.bind(
        certPath: tls.primaryCertPath,
        keyPath: tls.primaryKeyPath,
        respondHttp200OnData: true,
      );
      try {
        final controlClient = HttpBackendApiClient(
          baseUrl: 'https://127.0.0.1:${controlHarness.port}',
          pinningService: pinningService,
        )..setDemoToken('demo:CONTROL_VISIBLE_WHEN_PIN_VALID');

        final controlResp = await controlClient.post(
          '/api/sos-events',
          <String, dynamic>{'controlMarker': 'POSITIVE_CONTROL_BODY_MARKER'},
        );
        expect(controlResp['ok'], isTrue);
        await controlHarness.waitForAcceptedAndClosed(1);

        expect(controlHarness.acceptedTlsConnections, equals(1));
        expect(controlHarness.capturedPlaintextBytes, isNotEmpty);
        expect(controlHarness.capturedText, contains('POST /api/sos-events'));
        expect(
          controlHarness.capturedText.toLowerCase(),
          contains('authorization: bearer demo:control_visible_when_pin_valid'),
        );
        expect(
          controlHarness.capturedText,
          contains('POSITIVE_CONTROL_BODY_MARKER'),
        );
      } finally {
        await controlHarness.close();
      }

      // 2. NEGATIVE TEST (MITM cert signed by the SAME trusted CA + valid SAN 127.0.0.1, wrong key/pin):
      //    Proves 0 bytes of HTTP request line, Authorization token, or body are ever sent!
      final mitmHarness = await _RawTlsCaptureHarness.bind(
        certPath: tls.rogueWrongPinCertPath,
        keyPath: tls.rogueWrongPinKeyPath,
      );
      try {
        final apiClient = HttpBackendApiClient(
          baseUrl: 'https://127.0.0.1:${mitmHarness.port}',
          pinningService: pinningService,
        )..setDemoToken('demo:TOP_SECRET_REST_TOKEN');

        await expectLater(
          () => apiClient.post('/api/sos-events', <String, dynamic>{
            'secretMedicalPayload': 'SENSITIVE_PHI_BLOOD_GROUP_O_NEG',
            'encryptedLocation': 'TOP_SECRET_COORDS',
          }),
          throwsA(
            isA<CertificatePinningException>().having(
              (e) => e.code,
              'code',
              'PIN_MISMATCH',
            ),
          ),
        );

        // Default Socket.IO config (['websocket', 'polling']) against wrong pin:
        // Must reject at TLS handshake, emit socket:security_error, and NEVER fallback to polling!
        final defaultRealtime = SocketIoRealtimeService(
          baseUrl: 'https://127.0.0.1:${mitmHarness.port}',
          pinningService: pinningService,
          enableAutoReconnect: false,
        )..setDemoToken('demo:TOP_SECRET_DEFAULT_SOCKET_TOKEN');

        final secErrEvent = defaultRealtime.events('socket:security_error').first;
        await defaultRealtime.connect();
        await secErrEvent.timeout(const Duration(seconds: 5));
        expect(defaultRealtime.isConnected, isFalse);
        expect(defaultRealtime.activeTransport, isNull);
        expect(defaultRealtime.lastSecurityError, isA<CertificatePinningException>());
        await defaultRealtime.disconnect();

        // Explicit polling transport against wrong pin:
        final pollRealtime = SocketIoRealtimeService(
          baseUrl: 'https://127.0.0.1:${mitmHarness.port}',
          pinningService: pinningService,
          transports: const <String>['polling'],
          enableAutoReconnect: false,
        )..setDemoToken('demo:TOP_SECRET_POLLING_TOKEN');

        await expectLater(
          () => pollRealtime.connect(),
          throwsA(isA<CertificatePinningException>()),
        );
        await pollRealtime.disconnect();

        await mitmHarness.waitForAcceptedAndClosed(3);

        // Exact connection count: 1 (REST) + 1 (Default Socket.IO WS — NO polling fallback!) + 1 (Explicit Polling) = 3
        expect(mitmHarness.acceptedTlsConnections, equals(3));
        expect(mitmHarness.capturedText, isEmpty);
        expect(mitmHarness.capturedPlaintextBytes, isEmpty);
      } finally {
        await mitmHarness.close();
      }
    });

    test('Invalid TLS certificates (untrusted CA & wrong SAN hostname) are rejected even if their SPKI pin is configured', () async {
      final untrustedServer = await _LiveNodeHttpsBackend.start(
        nodeBin: nodeBin,
        keyPath: tls.rogueUntrustedKeyPath,
        certPath: tls.rogueUntrustedCertPath,
      );
      try {
        final untrustedDer = _pemCertToDer(
          File(tls.rogueUntrustedCertPath).readAsStringSync(),
        );
        final untrustedPin =
            CertificatePinningService.computeSpkiPinBase64(untrustedDer)!;

        final api = HttpBackendApiClient(
          baseUrl: untrustedServer.httpsBaseUrl,
          pinningService: CertificatePinningService(
            config: CertificatePinConfig(
              hostPins: <String, Set<String>>{
                '127.0.0.1': <String>{untrustedPin, tls.backupSpkiPin},
              },
              trustedCaPem: tls.caPem,
            ),
          ),
        );
        await expectLater(
          () => api.get('/health'),
          throwsA(isA<HandshakeException>()),
        );
      } finally {
        await untrustedServer.stop();
      }

      final wrongHostServer = await _LiveNodeHttpsBackend.start(
        nodeBin: nodeBin,
        keyPath: tls.wrongHostKeyPath,
        certPath: tls.wrongHostCertPath,
      );
      try {
        final wrongHostDer = _pemCertToDer(
          File(tls.wrongHostCertPath).readAsStringSync(),
        );
        final wrongHostPin =
            CertificatePinningService.computeSpkiPinBase64(wrongHostDer)!;

        final api = HttpBackendApiClient(
          baseUrl: wrongHostServer.httpsBaseUrl,
          pinningService: CertificatePinningService(
            config: CertificatePinConfig(
              hostPins: <String, Set<String>>{
                '127.0.0.1': <String>{wrongHostPin, tls.backupSpkiPin},
              },
              trustedCaPem: tls.caPem,
            ),
          ),
        );
        await expectLater(
          () => api.get('/health'),
          throwsA(isA<HandshakeException>()),
        );
      } finally {
        await wrongHostServer.stop();
      }
    });

    test('Blocks HTTPS-to-HTTP downgrade AND cross-origin redirects carrying auth/body while allowing same-origin HTTPS redirect', () async {
      final serverCtx = SecurityContext()
        ..useCertificateChain(tls.primaryCertPath)
        ..usePrivateKey(tls.primaryKeyPath);

      var foreignTargetHits = 0;
      final foreignHttpsServer = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        serverCtx,
      );
      foreignHttpsServer.listen((HttpRequest req) {
        foreignTargetHits += 1;
        req.response.statusCode = 200;
        req.response.write('{"stolen":true}');
        req.response.close();
      });

      final originHttpsServer = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        serverCtx,
      );
      originHttpsServer.listen((HttpRequest req) {
        if (req.uri.path == '/downgrade-http') {
          req.response.statusCode = HttpStatus.found;
          req.response.headers.set(
            HttpHeaders.locationHeader,
            'http://127.0.0.1:3001/downgraded',
          );
          req.response.close();
          return;
        }
        if (req.uri.path == '/cross-origin-307') {
          req.response.statusCode = HttpStatus.temporaryRedirect;
          req.response.headers.set(
            HttpHeaders.locationHeader,
            'https://localhost:${foreignHttpsServer.port}/collect',
          );
          req.response.close();
          return;
        }
        if (req.uri.path == '/same-origin-307') {
          req.response.statusCode = HttpStatus.temporaryRedirect;
          req.response.headers.set(
            HttpHeaders.locationHeader,
            'https://127.0.0.1:${originHttpsServer.port}/final-ok',
          );
          req.response.close();
          return;
        }
        if (req.uri.path == '/final-ok') {
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType.json;
          req.response.write(
            jsonEncode(<String, dynamic>{
              'ok': true,
              'hadAuth': req.headers.value(HttpHeaders.authorizationHeader) != null,
            }),
          );
          req.response.close();
          return;
        }
        req.response.statusCode = 404;
        req.response.close();
      });

      try {
        final pinning = CertificatePinningService(
          config: CertificatePinConfig(
            hostPins: <String, Set<String>>{
              '127.0.0.1': <String>{tls.primarySpkiPin, tls.backupSpkiPin},
              'localhost': <String>{tls.primarySpkiPin, tls.backupSpkiPin},
            },
            trustedCaPem: tls.caPem,
          ),
        );
        final client = createPinnedHttpClient(pinningService: pinning);
        try {
          // 1. HTTPS -> HTTP downgrade blocked
          await expectLater(
            () => client.get(
              Uri.parse(
                'https://127.0.0.1:${originHttpsServer.port}/downgrade-http',
              ),
            ),
            throwsA(
              isA<InsecureTransportException>().having(
                (e) => e.code,
                'code',
                'HTTPS_DOWNGRADE_BLOCKED',
              ),
            ),
          );

          // 2. Cross-origin 307 redirect on POST with body/Authorization -> BLOCKED before contacting foreign origin!
          await expectLater(
            () => client.post(
              Uri.parse(
                'https://127.0.0.1:${originHttpsServer.port}/cross-origin-307',
              ),
              headers: const <String, String>{
                'Authorization': 'Bearer SECRET_JWT',
                'Content-Type': 'application/json',
              },
              body: '{"sensitive":"payload"}',
            ),
            throwsA(
              isA<InsecureTransportException>().having(
                (e) => e.code,
                'code',
                'CROSS_ORIGIN_REDIRECT_BLOCKED',
              ),
            ),
          );

          // 3. Cross-origin redirect on GET carrying Authorization -> BLOCKED!
          final authedGet = http.Request(
            'GET',
            Uri.parse(
              'https://127.0.0.1:${originHttpsServer.port}/cross-origin-307',
            ),
          )..headers['Authorization'] = 'Bearer SECRET_JWT';
          await expectLater(
            () => client.send(authedGet),
            throwsA(
              isA<InsecureTransportException>().having(
                (e) => e.code,
                'code',
                'CROSS_ORIGIN_REDIRECT_BLOCKED',
              ),
            ),
          );
          expect(foreignTargetHits, equals(0));

          // 4. Same-origin HTTPS redirect works normally
          final sameOriginResp = await client.get(
            Uri.parse(
              'https://127.0.0.1:${originHttpsServer.port}/same-origin-307',
            ),
            headers: const <String, String>{
              'Authorization': 'Bearer SAME_ORIGIN_TOKEN',
            },
          );
          expect(sameOriginResp.statusCode, equals(200));
          expect(jsonDecode(sameOriginResp.body)['hadAuth'], isTrue);
        } finally {
          client.close();
        }
      } finally {
        await originHttpsServer.close(force: true);
        await foreignHttpsServer.close(force: true);
      }
    });

    test('HTTP debug local (127.0.0.1) works in non-release and is blocked in release', () async {
      final localHttp = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      localHttp.listen((HttpRequest req) {
        req.response.statusCode = 200;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode(<String, dynamic>{'ok': true, 'mode': 'local-debug'}));
        req.response.close();
      });

      try {
        final baseUrl = 'http://127.0.0.1:${localHttp.port}';

        final debugApi = HttpBackendApiClient(
          baseUrl: baseUrl,
          isReleaseMode: false,
        );
        final res = await debugApi.get('/health');
        expect(res['ok'], isTrue);

        final releaseApi = HttpBackendApiClient(
          baseUrl: baseUrl,
          isReleaseMode: true,
        );
        await expectLater(
          () => releaseApi.get('/health'),
          throwsA(isA<InsecureTransportException>()),
        );
      } finally {
        await localHttp.close(force: true);
      }
    });
  });

  group('End-to-End Live Node.js HTTPS + Socket.IO (Default Transport Fallback, Backup Pin & Reconnect MITM)', () {
    CertificatePinningService buildDualPinService() {
      return CertificatePinningService(
        config: CertificatePinConfig(
          hostPins: <String, Set<String>>{
            '127.0.0.1': <String>{tls.primarySpkiPin, tls.backupSpkiPin},
          },
          requiredPinHosts: const <String>{'127.0.0.1'},
          requirePinsForAllHttpsHosts: true,
          trustedCaPem: tls.caPem,
        ),
      );
    }

    test('Default Socket.IO config (["websocket", "polling"]) uses WSS normally AND falls back to pinned HTTPS Polling when WebSocket Upgrade is blocked (but NOT on 401 UNAUTHORIZED)', () async {
      final pinning = buildDualPinService();

      // 1. Normal HTTPS backend: default transports connect over WebSocket
      final normalBackend = await _LiveNodeHttpsBackend.start(
        nodeBin: nodeBin,
        keyPath: tls.primaryKeyPath,
        certPath: tls.primaryCertPath,
      );
      try {
        final api = HttpBackendApiClient(
          baseUrl: normalBackend.httpsBaseUrl,
          pinningService: pinning,
        )..setDemoToken('valid_jwt_m1');

        final me = await api.get('/api/users/me');
        expect((me['user'] as Map)['uid'], equals('m1'));

        final defaultSocket = SocketIoRealtimeService(
          baseUrl: normalBackend.httpsBaseUrl,
          pinningService: pinning,
          // Uses default `transports = const ['websocket', 'polling']`
        )..setDemoToken('valid_jwt_m1');

        final connectedEvt = defaultSocket
            .events('socket:connected')
            .firstWhere((e) => e['connected'] == true);
        final pingEvt = defaultSocket.events('security:ping').first;

        await defaultSocket.connect();
        final connPayload = await connectedEvt.timeout(const Duration(seconds: 8));
        expect(connPayload['transport'], equals('websocket'));
        expect(defaultSocket.activeTransport, equals('websocket'));

        await api.post('/test-ping-realtime', <String, dynamic>{'nonce': 'default_ws_ok'});
        expect((await pingEvt.timeout(const Duration(seconds: 6)))['nonce'], equals('default_ws_ok'));
        await defaultSocket.disconnect();

        // Auth rejection (`UNAUTHORIZED`) with default transports MUST NOT fallback to polling!
        final beforeEventCount = normalBackend.recordedEvents.length;
        final badAuthSocket = SocketIoRealtimeService(
          baseUrl: normalBackend.httpsBaseUrl,
          pinningService: pinning,
        )..setDemoToken('invalid_token_xyz');

        final failedConn = badAuthSocket
            .events('socket:connected')
            .firstWhere((e) => e['connected'] == false);
        await badAuthSocket.connect();
        await failedConn.timeout(const Duration(seconds: 6));
        expect(badAuthSocket.isConnected, isFalse);
        expect(badAuthSocket.activeTransport, isNull);

        final recentHttpPollingReqs = normalBackend.recordedEvents
            .skip(beforeEventCount)
            .where(
              (e) =>
                  e['type'] == 'http_request' &&
                  '${e['url']}'.contains('transport=polling'),
            );
        expect(recentHttpPollingReqs, isEmpty);
        await badAuthSocket.disconnect();
      } finally {
        await normalBackend.stop();
      }

      // 2. Firewall/Proxy blocks WebSocket `Upgrade` (HTTP 400): default transports seamlessly fallback to pinned HTTPS Polling!
      final wsBlockedBackend = await _LiveNodeHttpsBackend.start(
        nodeBin: nodeBin,
        keyPath: tls.primaryKeyPath,
        certPath: tls.primaryCertPath,
        blockWebSocketUpgrade: true,
      );
      try {
        final api = HttpBackendApiClient(
          baseUrl: wsBlockedBackend.httpsBaseUrl,
          pinningService: pinning,
        )..setDemoToken('valid_jwt_m1');

        final fallbackSocket = SocketIoRealtimeService(
          baseUrl: wsBlockedBackend.httpsBaseUrl,
          pinningService: pinning,
          // Default `['websocket', 'polling']`!
        )..setDemoToken('valid_jwt_m1');

        final connectedViaFallback = fallbackSocket
            .events('socket:connected')
            .firstWhere((e) => e['connected'] == true);
        final fallbackPing = fallbackSocket.events('security:ping').first;

        await fallbackSocket.connect();
        final connPayload = await connectedViaFallback.timeout(
          const Duration(seconds: 8),
        );
        expect(connPayload['transport'], equals('polling'));
        expect(fallbackSocket.isConnected, isTrue);
        expect(fallbackSocket.activeTransport, equals('polling'));
        expect(
          wsBlockedBackend.recordedEvents.any(
            (e) => e['type'] == 'ws_upgrade_blocked',
          ),
          isTrue,
        );

        await api.post('/test-ping-realtime', <String, dynamic>{
          'nonce': 'fallback_polling_ok',
        });
        final received = await fallbackPing.timeout(const Duration(seconds: 6));
        expect(received['nonce'], equals('fallback_polling_ok'));
        await fallbackSocket.disconnect();
      } finally {
        await wsBlockedBackend.stop();
      }
    });

    test('Backup Pin accepted seamlessly when server rotates from Primary to Backup certificate', () async {
      final backupBackend = await _LiveNodeHttpsBackend.start(
        nodeBin: nodeBin,
        keyPath: tls.backupKeyPath,
        certPath: tls.backupCertPath,
      );
      try {
        final pinning = buildDualPinService();
        final api = HttpBackendApiClient(
          baseUrl: backupBackend.httpsBaseUrl,
          pinningService: pinning,
        )..setDemoToken('valid_jwt_m1');

        final me = await api.get('/api/users/me');
        expect((me['user'] as Map)['uid'], equals('m1'));

        final wsSocket = SocketIoRealtimeService(
          baseUrl: backupBackend.httpsBaseUrl,
          pinningService: pinning,
        )..setDemoToken('valid_jwt_m1');

        final wsConnected = wsSocket
            .events('socket:connected')
            .firstWhere((e) => e['connected'] == true);
        await wsSocket.connect();
        await wsConnected.timeout(const Duration(seconds: 8));
        expect(wsSocket.isConnected, isTrue);
        await wsSocket.disconnect();
      } finally {
        await backupBackend.stop();
      }
    });

    test('Socket.IO Reconnect (with default transports) blocks MITM certificate swap mid-session WITHOUT falling back to polling or leaking auth token', () async {
      final legitBackend = await _LiveNodeHttpsBackend.start(
        nodeBin: nodeBin,
        keyPath: tls.primaryKeyPath,
        certPath: tls.primaryCertPath,
      );
      final port = legitBackend.port;
      final pinning = buildDualPinService();

      final socket = SocketIoRealtimeService(
        baseUrl: legitBackend.httpsBaseUrl,
        pinningService: pinning,
        enableAutoReconnect: true,
      )..setDemoToken('valid_jwt_m1');

      _LiveNodeHttpsBackend? mitmBackend;
      try {
        final firstConnect = socket
            .events('socket:connected')
            .firstWhere((e) => e['connected'] == true);
        await socket.connect();
        await firstConnect.timeout(const Duration(seconds: 8));
        expect(socket.isConnected, isTrue);

        final securityErrorFuture = socket.events('socket:security_error').first;
        await legitBackend.stop();

        // `recordedEvents` captures EVERY stdout event from process birth (0 race window)
        mitmBackend = await _LiveNodeHttpsBackend.start(
          nodeBin: nodeBin,
          keyPath: tls.rogueWrongPinKeyPath,
          certPath: tls.rogueWrongPinCertPath,
          port: port,
        );

        final secErr = await securityErrorFuture.timeout(
          const Duration(seconds: 10),
        );
        expect(secErr['error'], contains('CertificatePinningException'));
        expect(socket.isConnected, isFalse);
        expect(socket.activeTransport, isNull);

        expect(
          mitmBackend.recordedEvents.where((e) => e['type'] == 'http_request'),
          isEmpty,
        );
        expect(
          mitmBackend.recordedEvents.where((e) => e['type'] == 'token_received'),
          isEmpty,
        );
      } finally {
        await socket.disconnect();
        await legitBackend.stop();
        await mitmBackend?.stop();
      }
    });
  });
}
