import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/backend_config.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';

void main() {
  late HttpServer server;
  late HttpBackendApiClient api;
  late List<String> received;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    received = [];
    api = HttpBackendApiClient(
      baseUrl: 'http://127.0.0.1:${server.port}',
      isReleaseMode: false,
      timeout: const Duration(milliseconds: 500),
    );
    server.listen((request) async {
      await request.drain<void>();
      received.add(request.method);
      // Simulate a completed operation whose first response never arrives.
      if (received.length == 1) return;
      request.response.write('{"ok":true}');
      await request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
  });

  for (final method in ['POST', 'PUT', 'PATCH', 'DELETE']) {
    test('$method is not replayed after a lost response', () async {
      const path = '/test-only';
      const body = {'example': true};
      final operation = switch (method) {
        'POST' => api.post(path, body),
        'PUT' => api.put(path, body),
        'PATCH' => api.patch(path, body),
        'DELETE' => api.delete(path),
        _ => throw StateError(method),
      };
      await expectLater(operation, throwsA(isA<TimeoutException>()));
      expect(received, [method]);
      expect((await api.get('/health'))['ok'], isTrue);
      expect(received, [method, 'GET']);
    });
  }

  test('GET recovers from a lost response', () async {
    expect((await api.get('/health'))['ok'], isTrue);
    expect(received, ['GET', 'GET']);
  });

  test('concurrent requests survive a GET retry (pool not closed)', () async {
    final concServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final seen = <String>[];
    var hungOnce = false;
    concServer.listen((request) async {
      await request.drain<void>();
      seen.add(request.method);
      if (!hungOnce && request.uri.path == '/a') {
        hungOnce = true;
        return; // hang only the first GET /a; its retry must succeed
      }
      request.response.write('{"ok":true}');
      await request.response.close();
    });
    final concApi = HttpBackendApiClient(
      baseUrl: 'http://127.0.0.1:${concServer.port}',
      isReleaseMode: false,
      timeout: const Duration(milliseconds: 400),
    );
    try {
      final results = await Future.wait([
        concApi.get('/a'),
        concApi.get('/b'),
        concApi.post('/c', {'x': 1}),
      ]);
      expect(results.every((r) => r['ok'] == true), isTrue);
      expect(seen.where((m) => m == 'POST').length, 1);
      expect(seen.length, 4); // 3 initial + 1 GET retry
    } finally {
      await concServer.close(force: true);
    }
  });

  test('401 without a Firebase user does not replay a write', () async {
    final authServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var posts = 0;
    authServer.listen((request) async {
      await request.drain<void>();
      posts++;
      request.response.statusCode = 401;
      request.response.write('{"message":"unauthorized"}');
      await request.response.close();
    });
    final authApi = HttpBackendApiClient(
      baseUrl: 'http://127.0.0.1:${authServer.port}',
      isReleaseMode: false,
      timeout: const Duration(seconds: 2),
    );
    try {
      await expectLater(
        authApi.post('/sos-events', {'x': 1}),
        throwsA(isA<BackendApiException>()),
      );
      expect(posts, 1);
    } finally {
      await authServer.close(force: true);
    }
  });

  test('TLS handshake failure on GET is not retried', () async {
    final rawServer = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    var accepts = 0;
    final sub = rawServer.listen((socket) {
      accepts++;
      // TLS fatal alert + close: handshake fails immediately.
      socket.add([0x15, 0x03, 0x03, 0x00, 0x02, 0x02, 0x28]);
      socket.destroy();
    });
    final tlsApi = HttpBackendApiClient(
      baseUrl: 'https://127.0.0.1:${rawServer.port}',
      isReleaseMode: false,
      timeout: const Duration(seconds: 3),
    );
    try {
      await expectLater(tlsApi.get('/health'), throwsA(anything));
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(accepts, 1);
    } finally {
      await sub.cancel();
      await rawServer.close();
    }
  });

  test('debug: first POST probes GET /health first and writes once', () async {
    BackendConfig.resetResolvedBaseUrlForTesting();
    HttpServer debugServer;
    try {
      debugServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 3001);
    } on SocketException {
      markTestSkipped('Port 3001 is in use on this machine');
      return;
    }
    final seen = <String>[];
    debugServer.listen((request) async {
      await request.drain<void>();
      seen.add('${request.method} ${request.uri.path}');
      request.response.write('{"ok":true}');
      await request.response.close();
    });
    final debugApi = HttpBackendApiClient(
      isReleaseMode: false,
      timeout: const Duration(seconds: 3),
    );
    try {
      expect(BackendConfig.needsLocalProbe, isTrue);
      final res = await debugApi.post('/sos-events', {'x': 1});
      expect(res['ok'], isTrue);
      expect(seen, ['GET /health', 'POST /sos-events']);
    } finally {
      BackendConfig.resetResolvedBaseUrlForTesting();
      await debugServer.close(force: true);
    }
  });
}
