import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

/// Top-level entry point bắt buộc cho isolate nền của `flutter_foreground_task`.
@pragma('vm:entry-point')
void startLocationForegroundCallback() {
  FlutterForegroundTask.setTaskHandler(LocationForegroundTaskHandler());
}

/// TaskHandler chạy nền duy trì tiến trình chia sẻ vị trí & giám sát SOS trên Android.
class LocationForegroundTaskHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    debugPrint(
      '[LocationForegroundTask] Started at ${timestamp.toIso8601String()} (starter=$starter)',
    );
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    // Gửi heartbeat về main isolate để đảm bảo phiên GPS & giám sát vẫn sống.
    FlutterForegroundTask.sendDataToMain(<String, dynamic>{
      'type': 'location_heartbeat',
      'timestamp': timestamp.millisecondsSinceEpoch,
    });
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    debugPrint(
      '[LocationForegroundTask] Destroyed at ${timestamp.toIso8601String()} (timeout=$isTimeout)',
    );
  }
}

/// Dịch vụ quản lý vòng đời `FlutterForegroundTask` (chạy nền thật trên Android).
///
/// Tự động bật Foreground Service khi bật chia sẻ vị trí liên tục hoặc khi có SOS active,
/// và dừng sạch sẽ khi cả hai đều tắt. Mọi thao tác đều được bọc try-catch an toàn
/// trong môi trường unit/widget test và Web.
class LocationForegroundTaskService {
  LocationForegroundTaskService();

  bool _initialized = false;
  bool _isRunning = false;

  bool get isInitialized => _initialized;
  bool get isRunning => _isRunning;

  Future<void> init() async {
    if (_initialized) return;
    try {
      FlutterForegroundTask.init(
        androidNotificationOptions: AndroidNotificationOptions(
          channelId: 'sos_location_channel',
          channelName: 'SafeFamily Location Service',
          channelDescription:
              'Duy trì chia sẻ vị trí và giám sát an toàn gia đình',
          channelImportance: NotificationChannelImportance.LOW,
          priority: NotificationPriority.LOW,
        ),
        iosNotificationOptions: const IOSNotificationOptions(
          showNotification: true,
          playSound: false,
        ),
        foregroundTaskOptions: ForegroundTaskOptions(
          eventAction: ForegroundTaskEventAction.repeat(30000),
          autoRunOnBoot: false,
          autoRunOnMyPackageReplaced: false,
          allowWakeLock: true,
          allowWifiLock: true,
        ),
      );
      _initialized = true;
    } catch (e) {
      debugPrint('[LocationForegroundTaskService] init skipped: $e');
    }
  }

  /// Đồng bộ trạng thái Foreground Service theo `isSharingLocation` và `isSosActive`.
  Future<void> syncServiceState({
    required bool isSharingLocation,
    required bool isSosActive,
  }) async {
    final shouldRun = isSharingLocation || isSosActive;
    if (shouldRun) {
      await start(isSosActive: isSosActive);
    } else {
      await stop();
    }
  }

  Future<void> start({bool isSosActive = false}) async {
    if (kIsWeb) return;
    try {
      if (!_initialized) {
        await init();
      }
      final title = isSosActive
          ? 'SOS Khẩn Cấp đang hoạt động'
          : 'An Toàn Gia Đình đang bảo vệ';
      final text = isSosActive
          ? 'Đang duy trì gửi tín hiệu SOS mã hóa E2EE tới gia đình'
          : 'Đang chia sẻ vị trí mã hóa E2EE theo thời gian thực';

      final running = await FlutterForegroundTask.isRunningService;
      if (running) {
        _isRunning = true;
        await FlutterForegroundTask.updateService(
          notificationTitle: title,
          notificationText: text,
        );
        return;
      }

      final result = await FlutterForegroundTask.startService(
        serviceId: 1701,
        serviceTypes: const <ForegroundServiceTypes>[
          ForegroundServiceTypes.location,
        ],
        notificationTitle: title,
        notificationText: text,
        callback: startLocationForegroundCallback,
      );
      _isRunning = result is ServiceRequestSuccess;
    } catch (e) {
      debugPrint('[LocationForegroundTaskService] start skipped: $e');
    }
  }

  Future<void> stop() async {
    if (kIsWeb) return;
    try {
      final running = await FlutterForegroundTask.isRunningService;
      if (!running) {
        _isRunning = false;
        return;
      }
      await FlutterForegroundTask.stopService();
      _isRunning = false;
    } catch (e) {
      _isRunning = false;
      debugPrint('[LocationForegroundTaskService] stop skipped: $e');
    }
  }
}
