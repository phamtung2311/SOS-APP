import 'dart:async';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';

/// Dịch vụ nhận thông báo đẩy FCM; token được lưu vào bảng `user_fcm_tokens` trên MySQL Backend.
class PushService {
  final FirebaseMessaging? _customFcm;
  final BackendApiClient _apiClient;

  StreamSubscription<RemoteMessage>? _messageSub;
  StreamSubscription<RemoteMessage>? _messageOpenedSub;
  StreamSubscription<String>? _tokenRefreshSub;
  String? _fcmToken;
  bool _isDisposed = false;

  String? get fcmToken => _fcmToken;

  PushService({
    FirebaseMessaging? firebaseMessaging,
    BackendApiClient? apiClient,
  })  : _customFcm = firebaseMessaging,
        _apiClient = apiClient ?? HttpBackendApiClient.shared;

  FirebaseMessaging get _fcm => _customFcm ?? FirebaseMessaging.instance;

  Future<void> initialize({
    required String? currentUserUid,
    void Function(RemoteMessage message)? onForegroundMessage,
    void Function(RemoteMessage message)? onMessageOpenedApp,
  }) async {
    if (_isDisposed) return;
    try {
      final settings = await _fcm.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      if (_isDisposed) return;
      debugPrint(
        '[PushService] User permission status: ${settings.authorizationStatus}',
      );

      // ignore: deprecated_member_use
      _fcmToken = await _fcm.getToken();
      if (_isDisposed) return;
      if (_fcmToken != null && currentUserUid != null) {
        await saveTokenToBackend(currentUserUid, _fcmToken!);
        if (_isDisposed) return;
      }

      await _tokenRefreshSub?.cancel();
      if (_isDisposed) return;
      // ignore: deprecated_member_use
      _tokenRefreshSub = _fcm.onTokenRefresh.listen((newToken) async {
        if (_isDisposed) return;
        _fcmToken = newToken;
        if (currentUserUid != null) {
          await saveTokenToBackend(currentUserUid, newToken);
        }
      });

      await _messageSub?.cancel();
      if (_isDisposed) return;
      _messageSub = FirebaseMessaging.onMessage.listen((message) {
        if (_isDisposed) return;
        debugPrint(
          '[PushService] Received foreground message: ${message.messageId}',
        );
        onForegroundMessage?.call(message);
      });

      await _messageOpenedSub?.cancel();
      if (_isDisposed) return;
      _messageOpenedSub = FirebaseMessaging.onMessageOpenedApp.listen((message) {
        if (_isDisposed) return;
        debugPrint(
          '[PushService] Opened app from notification: ${message.messageId}',
        );
        onMessageOpenedApp?.call(message);
      });

      final initialMessage = await _fcm.getInitialMessage();
      if (_isDisposed) return;
      if (initialMessage != null) {
        debugPrint(
          '[PushService] Initial message on launch: ${initialMessage.messageId}',
        );
        onMessageOpenedApp?.call(initialMessage);
      }
    } catch (e) {
      debugPrint('[PushService] FCM init skipped/failed (offline/test mode): $e');
    }
  }

  /// Lưu FCM token của thiết bị vào bảng `user_fcm_tokens` (owner-only trên Backend).
  Future<void> saveTokenToBackend(String uid, String token) async {
    if (_isDisposed) return;
    try {
      await _apiClient.put('/api/users/me/fcm-token', <String, dynamic>{
        'fcmToken': token,
      });
    } catch (e) {
      debugPrint('[PushService] Save token failed: $e');
    }
  }

  Future<void> clearSubscriptions() async {
    await _messageSub?.cancel();
    _messageSub = null;
    await _messageOpenedSub?.cancel();
    _messageOpenedSub = null;
    await _tokenRefreshSub?.cancel();
    _tokenRefreshSub = null;
  }

  void dispose() {
    _isDisposed = true;
    unawaited(clearSubscriptions());
  }
}
