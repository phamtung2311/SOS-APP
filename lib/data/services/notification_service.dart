import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Dịch vụ quản lý thông báo hệ thống trên thiết bị Android
class NotificationService {
  static final NotificationService instance = NotificationService._();
  NotificationService._();

  final FlutterLocalNotificationsPlugin _notifications =
      FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  /// Khởi tạo kênh thông báo và lắng nghe khi người dùng bấm vào thông báo
  Future<void> initialize({
    void Function(String? payload)? onSelectNotification,
  }) async {
    if (_initialized) return;

    try {
      const androidSettings = AndroidInitializationSettings(
        '@mipmap/ic_launcher',
      );
      const initSettings = InitializationSettings(android: androidSettings);

      await _notifications.initialize(
        initSettings,
        onDidReceiveNotificationResponse: (NotificationResponse response) {
          debugPrint(
            '[NotificationService] Notification tapped: ${response.payload}',
          );
          onSelectNotification?.call(response.payload);
        },
      );

      final androidPlugin = _notifications
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      await androidPlugin?.requestNotificationsPermission();

      _initialized = true;
      debugPrint('[NotificationService] Initialized successfully');
    } catch (e) {
      debugPrint('[NotificationService] Initialization error: $e');
    }
  }

  /// Cảnh báo rời vùng an toàn; nội dung chỉ hiển thị sau khi client đã giải mã E2EE.
  Future<void> showGeofenceExitNotification({
    required int id,
    required String childName,
    required String zoneName,
    required double distanceKm,
    String? payload,
  }) async {
    try {
      const details = AndroidNotificationDetails(
        'geofence_alerts',
        'Cảnh báo vùng an toàn',
        channelDescription: 'Cảnh báo E2EE khi thành viên rời vùng an toàn',
        importance: Importance.max,
        priority: Priority.high,
        enableVibration: true,
        playSound: true,
        icon: '@mipmap/ic_launcher',
        visibility: NotificationVisibility.private,
      );
      await _notifications.show(
        id,
        'Cảnh báo rời vùng an toàn',
        '$childName đã rời khỏi $zoneName (cách ${distanceKm.toStringAsFixed(1)} km)',
        const NotificationDetails(android: details),
        payload: payload,
      );
    } catch (e) {
      debugPrint(
        '[NotificationService] showGeofenceExitNotification error: $e',
      );
    }
  }

  /// Hiển thị thông báo tin nhắn trò chuyện mới (high priority heads-up notification)
  Future<void> showChatNotification({
    required int id,
    required String title,
    required String body,
    String? payload,
    bool maskPreview = false,
  }) async {
    try {
      const androidDetails = AndroidNotificationDetails(
        'chat_notifications',
        'Tin nhắn gia đình',
        channelDescription:
            'Thông báo tin nhắn trò chuyện an toàn được mã hóa đầu cuối',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
        showWhen: true,
        enableVibration: true,
        playSound: true,
        icon: '@mipmap/ic_launcher',
        visibility: NotificationVisibility.private,
      );
      const notificationDetails = NotificationDetails(android: androidDetails);

      await _notifications.show(
        id,
        title,
        maskPreview ? '[Tin nhắn gia đình được mã hóa]' : body,
        notificationDetails,
        payload: payload,
      );
    } catch (e) {
      debugPrint('[NotificationService] showChatNotification error: $e');
    }
  }
}
