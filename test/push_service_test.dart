import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/notification_service.dart';
import 'package:sos_safe_family/data/services/push_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';

class _Gateway extends PushGateway {
  final incoming = StreamController<RemoteMessage>.broadcast(sync: true);
  final taps = StreamController<RemoteMessage>.broadcast(sync: true);
  final tokens = StreamController<String>.broadcast(sync: true);
  bool allowed = true;
  int deleted = 0;
  Completer<String?>? pending;
  RemoteMessage? launch;

  @override
  Stream<RemoteMessage> get messages => incoming.stream;
  @override
  Stream<RemoteMessage> get opened => taps.stream;
  @override
  Stream<String> get refresh => tokens.stream;
  @override
  Future<String?> token() async =>
      pending == null ? 'first' : await pending!.future;
  @override
  Future<bool> permission() async => allowed;
  @override
  Future<RemoteMessage?> initial() async => launch;
  @override
  Future<void> invalidate() async {
    deleted++;
  }
}

class _Api implements BackendApiClient {
  final writes = <Map<String, dynamic>>[];
  final revoked = <Map<String, dynamic>>[];
  bool offline = false;
  @override
  Future<Map<String, dynamic>> put(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    expect(path, '/api/users/me/fcm-token');
    writes.add(body!);
    if (offline) throw StateError('offline');
    return {};
  }

  @override
  Future<Map<String, dynamic>> post(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    expect(path, '/api/users/me/fcm-token/revoke');
    revoked.add(body!);
    if (offline) throw StateError('offline');
    return {};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Storage extends SecureStorageService {
  @override
  Future<String> getOrCreateDeviceId() async => 'device-A';
}

void main() {
  late _Gateway gateway;
  late _Api api;
  late PushService push;
  setUp(() {
    gateway = _Gateway();
    api = _Api();
    push = PushService(gateway: gateway, apiClient: api, storage: _Storage());
  });
  tearDown(() async {
    push.dispose();
    await gateway.incoming.close();
    await gateway.taps.close();
    await gateway.tokens.close();
  });
  test('rotation, same-token refresh and scoped logout', () async {
    await push.initialize(currentUserUid: 'alice');
    gateway.tokens.add('next');
    gateway.tokens.add('next');
    await Future<void>.delayed(Duration.zero);
    expect(api.writes.map((e) => e['fcmToken']), ['first', 'next']);
    await push.unregister('alice');
    expect(api.revoked.single, {
      'expectedUid': 'alice',
      'deviceId': 'device-A',
      'fcmToken': 'next',
    });
    expect(gateway.deleted, 1);
    gateway.tokens.add('late');
    expect(api.writes.length, 2);
    expect(push.fcmToken, isNull);
  });
  test(
    'reconnect synchronizes only a failed registration for this account',
    () async {
      api.offline = true;
      await push.initialize(currentUserUid: 'alice');
      api.offline = false;
      await push.syncAfterReconnect('bob');
      expect(api.writes.length, 1);
      await push.syncAfterReconnect('alice');
      await push.syncAfterReconnect('alice');
      expect(api.writes.length, 2);
    },
  );
  test('offline revocation still invalidates device token', () async {
    await push.initialize(currentUserUid: 'alice');
    api.offline = true;
    await push.unregister('alice');
    expect(gateway.deleted, 1);
    expect(api.revoked.length, 1);
  });
  test('permission denied never registers a token', () async {
    gateway.allowed = false;
    await push.initialize(currentUserUid: 'alice');
    expect(api.writes, isEmpty);
    expect(gateway.deleted, 1);
  });
  test('stale token future after account switch cannot register', () async {
    final pending = Completer<String?>();
    gateway.pending = pending;
    final early = push.initialize(currentUserUid: 'alice');
    await Future<void>.delayed(Duration.zero);
    gateway.pending = null;
    await push.initialize(currentUserUid: 'bob');
    pending.complete('old');
    await early;
    expect(api.writes.single['expectedUid'], 'bob');
    expect(push.fcmToken, 'first');
  });
  test('refresh while awaiting initial token takes precedence', () async {
    gateway.pending = Completer<String?>();
    final init = push.initialize(currentUserUid: 'alice');
    await Future<void>.delayed(Duration.zero);
    gateway.tokens.add('rotated');
    gateway.pending!.complete('old');
    await init;
    expect(api.writes.single['fcmToken'], 'rotated');
  });
  test('cold start and tap deduplicate separately from foreground', () async {
    const message = RemoteMessage(messageId: 'event', data: {'type': 'chat'});
    gateway.launch = message;
    int foreground = 0, opened = 0;
    await push.initialize(
      currentUserUid: 'alice',
      onForegroundMessage: (_) => foreground++,
      onMessageOpenedApp: (_) => opened++,
    );
    gateway.taps.add(message);
    gateway.incoming.add(message);
    gateway.incoming.add(message);
    expect([foreground, opened], [1, 1]);
    await push.unregister('alice');
    gateway.taps.add(const RemoteMessage(messageId: 'late'));
    expect(opened, 1);
  });
  test(
    'only known events route to trusted tabs, all Android channels exist',
    () {
      for (final type in ['sos', 'sos_ack', 'geofence_exit']) {
        expect(pushDestination({'type': type}), 2);
      }
      expect(
        pushDestination({
          'type': 'family_alert',
          'alertType': 'safe_zone_enter',
        }),
        2,
      );
      expect(pushDestination({'type': 'family_alert'}), 1);
      expect(pushDestination({'type': 'chat'}), 0);
      expect(pushDestination({'type': 'call'}), 0);
      expect(pushDestination({'type': 'https://invalid.example'}), isNull);
      expect(NotificationService.channels.map((e) => e.id).toSet(), {
        'sos_emergency_alerts',
        'geofence_alerts',
        'family_alerts',
        'chat_notifications',
        'incoming_calls',
      });
    },
  );
}
