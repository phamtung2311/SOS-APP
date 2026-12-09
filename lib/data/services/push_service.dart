import 'dart:async';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';

/// Dịch vụ nhận thông báo đẩy FCM; token được lưu vào bảng `user_fcm_tokens` trên MySQL Backend.
class PushService {
  final FirebaseMessaging? _customFcm;
  final BackendApiClient _apiClient;

  StreamSubscription<RemoteMessage>? _messageSub;
  StreamSubscription<String>? _tokenRefreshSub;
  String? _fcmToken;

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
  }) async {
    try {
      final settings = await _fcm.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      debugPrint(
        '[PushService] User permission status: ${settings.authorizationStatus}',
      );

      // ignore: deprecated_member_use
      _fcmToken = await _fcm.getToken();
      if (_fcmToken != null && currentUserUid != null) {
        await saveTokenToBackend(currentUserUid, _fcmToken!);
      }

      await _tokenRefreshSub?.cancel();
      // ignore: deprecated_member_use
      _tokenRefreshSub = _fcm.onTokenRefresh.listen((newToken) async {
        _fcmToken = newToken;
        if (currentUserUid != null) {
          await saveTokenToBackend(currentUserUid, newToken);
        }
      });

      await _messageSub?.cancel();
      _messageSub = FirebaseMessaging.onMessage.listen((message) {
        debugPrint(
          '[PushService] Received foreground message: ${message.messageId}',
        );
        onForegroundMessage?.call(message);
      });
    } catch (e) {
      debugPrint('[PushService] FCM init skipped/failed (offline/test mode): $e');
    }
  }

  /// Lưu FCM token của thiết bị vào bảng `user_fcm_tokens` (owner-only trên Backend).
  Future<void> saveTokenToBackend(String uid, String token) async {
    try {
      await _apiClient.put('/api/users/me/fcm-token', <String, dynamic>{
        'fcmToken': token,
      });
    } catch (e) {
      debugPrint('[PushService] Save token failed: $e');
    }
  }

  void dispose() {
    _messageSub?.cancel();
    _tokenRefreshSub?.cancel();
  }
}
