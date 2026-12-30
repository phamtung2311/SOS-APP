import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/notification_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';

/// No arbitrary URLs or routes from push payloads. Tabs fetch authorized state.
int? pushDestination(Map<String, dynamic> data) {
  if (data['type'] == 'family_alert' &&
      const {'safe_zone_enter', 'safe_zone_exit'}.contains(data['alertType'])) {
    return 2;
  }
  return switch (data['type']) {
    'chat' || 'call' => 0,
    'family_alert' ||
    'family_privacy' ||
    'family_invite' ||
    'trust_circle_invite' => 1,
    'sos' || 'sos_ack' || 'geofence_exit' => 2,
    _ => null,
  };
}

/// Thin adapter so tests never request permissions or contact Firebase.
class PushGateway {
  PushGateway([this._instance]);
  final FirebaseMessaging? _instance;
  FirebaseMessaging get _client => _instance ?? FirebaseMessaging.instance;
  Stream<RemoteMessage> get messages => FirebaseMessaging.onMessage;
  Stream<RemoteMessage> get opened => FirebaseMessaging.onMessageOpenedApp;
  // Backend currently uses Admin SDK registration tokens, not installation IDs.
  Stream<String> get refresh => _client.onTokenRefresh;
  Future<String?> token() => _client.getToken();
  Future<void> invalidate() => _client.deleteToken();
  Future<RemoteMessage?> initial() => _client.getInitialMessage();
  Future<bool> permission() async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      final granted = await NotificationService.instance
          .requestAndroidPermission();
      if (granted != null) return granted;
    }
    final status = (await _client.requestPermission()).authorizationStatus;
    return status == AuthorizationStatus.authorized ||
        status == AuthorizationStatus.provisional;
  }
}

class PushService {
  PushService({
    FirebaseMessaging? firebaseMessaging,
    BackendApiClient? apiClient,
    SecureStorageService? storage,
    PushGateway? gateway,
  }) : _gateway = gateway ?? PushGateway(firebaseMessaging),
       _api = apiClient ?? HttpBackendApiClient.shared,
       _storage = storage ?? SecureStorageService();

  final PushGateway _gateway;
  final BackendApiClient _api;
  final SecureStorageService _storage;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  int _generation = 0;
  String? _uid, _deviceId, _token, _registered;
  String? get fcmToken => _token;
  bool _disposed = false;
  Future<void> _pending = Future.value();
  final _seen = <String>{};

  bool _active(int generation) => !_disposed && generation == _generation;
  bool _first(RemoteMessage message, bool opened) {
    final id = message.messageId;
    if (id == null) return true;
    if (!_seen.add('$opened:$id')) return false;
    if (_seen.length > 128) _seen.remove(_seen.first);
    return true;
  }

  Future<void> initialize({
    required String? currentUserUid,
    void Function(RemoteMessage message)? onForegroundMessage,
    void Function(RemoteMessage message)? onMessageOpenedApp,
  }) async {
    if (_disposed) return;
    final generation = ++_generation;
    await _cancelListeners();
    if (!_active(generation)) return;
    if (_uid != currentUserUid) {
      _seen.clear();
      _token = null;
      _registered = null;
      _deviceId = null;
    }
    _uid = currentUserUid;
    if (currentUserUid == null || currentUserUid.isEmpty) return;
    void open(RemoteMessage message) {
      if (_active(generation) && _first(message, true)) {
        onMessageOpenedApp?.call(message);
      }
    }

    try {
      _subscriptions.add(
        _gateway.messages.listen((message) {
          if (_active(generation) && _first(message, false)) {
            onForegroundMessage?.call(message);
          }
        }),
      );
      _subscriptions.add(_gateway.opened.listen(open));
      final initial = await _gateway.initial();
      if (!_active(generation)) return;
      if (initial != null) open(initial);
      final allowed = await _gateway.permission();
      if (!_active(generation)) return;
      if (!allowed) {
        await unregister(currentUserUid);
        return;
      }
      final device = await _storage.getOrCreateDeviceId();
      if (!_active(generation)) return;
      _deviceId = device;
      var refreshed = false;
      _subscriptions.add(
        _gateway.refresh.listen(
          (token) {
            if (!_active(generation)) return;
            refreshed = true;
            unawaited(_register(generation, currentUserUid, device, token));
          },
          onError: (Object _) => debugPrint('[FCM] Token refresh unavailable'),
        ),
      );
      final token = await _gateway.token();
      if (_active(generation) && !refreshed && token != null) {
        await _register(generation, currentUserUid, device, token);
      }
    } catch (_) {
      debugPrint('[FCM] Registration unavailable');
    }
  }

  Future<void> _register(
    int generation,
    String uid,
    String device,
    String token,
  ) {
    if (token.isEmpty) return Future.value();
    _token = token;
    return _pending = _pending.then((_) async {
      if (!_active(generation) || _token != token || _registered == token) {
        return;
      }
      try {
        await _api.put('/api/users/me/fcm-token', {
          'expectedUid': uid,
          'deviceId': device,
          'fcmToken': token,
        });
        if (_active(generation)) _registered = token;
      } catch (_) {
        debugPrint('[FCM] Registration failed');
      }
    });
  }

  Future<void> _cancelListeners() async {
    final listeners = _subscriptions.toList();
    _subscriptions.clear();
    await Future.wait(listeners.map((s) => s.cancel()));
  }

  Future<void> syncAfterReconnect(String? uid) async {
    final device = _deviceId;
    final token = _token;
    if (_disposed ||
        uid == null ||
        _uid != uid ||
        device == null ||
        token == null ||
        token == _registered) {
      return;
    }
    await _register(_generation, uid, device, token);
  }

  Future<void> clearSubscriptions() {
    ++_generation;
    _uid = _deviceId = _token = _registered = null;
    _seen.clear();
    return _cancelListeners();
  }

  /// Called before clearing the JWT. Never hold logout indefinitely when offline.
  Future<void> unregister(String uid) async {
    if (uid != _uid) return;
    final tokens = {_token, _registered}.whereType<String>().toList();
    final device = _deviceId;
    _uid = _deviceId = _token = _registered = null;
    _seen.clear();
    final generation = ++_generation;
    try {
      await _cancelListeners();
      if (device != null && tokens.isNotEmpty) {
        await _pending.timeout(const Duration(seconds: 2), onTimeout: () {});
        if (_active(generation)) {
          await Future.wait(
            tokens.map(
              (token) => _api
                  .post('/api/users/me/fcm-token/revoke', {
                    'expectedUid': uid,
                    'deviceId': device,
                    'fcmToken': token,
                  })
                  .timeout(const Duration(seconds: 3)),
            ),
          );
        }
      }
    } catch (_) {
      debugPrint('[FCM] Backend revocation unconfirmed');
    } finally {
      if (_active(generation)) {
        try {
          await _gateway.invalidate().timeout(const Duration(seconds: 3));
        } catch (_) {
          debugPrint('[FCM] Device token deletion unconfirmed');
        }
      }
    }
  }

  void dispose() {
    _disposed = true;
    unawaited(clearSubscriptions());
  }
}
