import 'dart:async';
import 'dart:convert';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/notification_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/main.dart' show handleBackgroundPush;

import 'helper/fake_backend_client.dart';

const _notificationsChannel = MethodChannel(
  'dexterous.com/flutter/local_notifications',
);

class _ActiveNotificationRecord {
  _ActiveNotificationRecord({
    required this.id,
    required this.tag,
    required this.channelId,
    this.title,
    this.body,
    this.payload,
    this.onlyAlertOnce,
  });

  final int id;
  final String? tag;
  final String? channelId;
  final String? title;
  final String? body;
  final String? payload;
  final bool? onlyAlertOnce;

  Map<String, Object?> toPlatformMap() => <String, Object?>{
    'id': id,
    'tag': tag,
    'channelId': channelId,
    'title': title,
    'body': body,
    'payload': payload,
  };
}

class _RecordedShowCall {
  _RecordedShowCall({
    required this.id,
    required this.tag,
    required this.channelId,
    required this.title,
    required this.body,
    required this.payload,
    required this.onlyAlertOnce,
  });

  final int id;
  final String? tag;
  final String? channelId;
  final String? title;
  final String? body;
  final String? payload;
  final bool? onlyAlertOnce;
}

class _RecordedCancelCall {
  _RecordedCancelCall({required this.id, required this.tag});

  final int id;
  final String? tag;
}

/// Fake Android NotificationManager behind the real flutter_local_notifications
/// MethodChannel. Stores active notifications keyed by Android's (tag, id) pair.
class _FakeAndroidNotificationTray {
  final Map<String, _ActiveNotificationRecord> _active = {};
  final List<_RecordedShowCall> showCalls = [];
  final List<_RecordedCancelCall> cancelCalls = [];
  int getActiveCalls = 0;

  Future<List<Map<String, Object?>>> Function(
    int callIndex,
    List<Map<String, Object?>> Function() snapshot,
  )?
  onGetActiveNotifications;

  void Function(_RecordedShowCall call)? onShow;

  static String _key(String? tag, int id) => '${tag ?? '<null>'}::$id';

  List<Map<String, Object?>> _snapshot() =>
      _active.values.map((n) => n.toPlatformMap()).toList(growable: false);

  List<_ActiveNotificationRecord> get activeAll =>
      _active.values.toList(growable: false);

  List<_ActiveNotificationRecord> activeByTag(String tag) =>
      _active.values.where((n) => n.tag == tag).toList(growable: false);

  /// Simulates Android OS displaying a notification+data FCM message in background
  /// with system notification id = 0 and backend's android.notification.tag.
  void postSystemFcmNotification({
    required String tag,
    required String channelId,
    String title = 'Tin nhắn mới',
    String body = 'Mở ứng dụng để đọc tin nhắn được mã hóa.',
  }) {
    _active[_key(tag, 0)] = _ActiveNotificationRecord(
      id: 0,
      tag: tag,
      channelId: channelId,
      title: title,
      body: body,
      payload: null,
    );
  }

  Future<dynamic> handleMethodCall(MethodCall call) async {
    switch (call.method) {
      case 'initialize':
        return true;
      case 'createNotificationChannel':
      case 'requestNotificationsPermission':
        return true;
      case 'getActiveNotifications':
        getActiveCalls += 1;
        final hook = onGetActiveNotifications;
        if (hook != null) {
          return await hook(getActiveCalls, _snapshot);
        }
        return _snapshot();
      case 'show':
        final args = Map<String, dynamic>.from(call.arguments as Map);
        final specifics = args['platformSpecifics'] is Map
            ? Map<String, dynamic>.from(args['platformSpecifics'] as Map)
            : const <String, dynamic>{};
        final id = args['id'] as int;
        final tag = specifics['tag'] as String?;
        final channelId = specifics['channelId'] as String?;
        final onlyAlertOnce = specifics['onlyAlertOnce'] as bool?;
        final record = _ActiveNotificationRecord(
          id: id,
          tag: tag,
          channelId: channelId,
          title: args['title'] as String?,
          body: args['body'] as String?,
          payload: args['payload'] as String?,
          onlyAlertOnce: onlyAlertOnce,
        );
        final recorded = _RecordedShowCall(
          id: id,
          tag: tag,
          channelId: channelId,
          title: record.title,
          body: record.body,
          payload: record.payload,
          onlyAlertOnce: onlyAlertOnce,
        );
        showCalls.add(recorded);
        _active[_key(tag, id)] = record;
        onShow?.call(recorded);
        return null;
      case 'cancel':
        int id;
        String? tag;
        if (call.arguments is Map) {
          final args = Map<String, dynamic>.from(call.arguments as Map);
          id = args['id'] as int;
          tag = args['tag'] as String?;
        } else {
          id = call.arguments as int;
          tag = null;
        }
        cancelCalls.add(_RecordedCancelCall(id: id, tag: tag));
        _active.remove(_key(tag, id));
        return null;
      case 'cancelAll':
        _active.clear();
        return null;
      default:
        return null;
    }
  }
}

class _MemorySecureStorage extends SecureStorageService {
  final Map<String, String> _mem = {};

  @override
  bool get isKeystoreBacked => false;

  @override
  Future<void> saveUserPrivateKey(String uid, String val) async =>
      _mem['p_$uid'] = val;

  @override
  Future<String?> getUserPrivateKey(String uid) async => _mem['p_$uid'];

  @override
  Future<void> saveUserPublicKey(String uid, String val) async =>
      _mem['pub_$uid'] = val;

  @override
  Future<String?> getUserPublicKey(String uid) async => _mem['pub_$uid'];

  @override
  Future<void> deleteUserKeys(String uid) async {
    _mem.remove('p_$uid');
    _mem.remove('pub_$uid');
  }
}

RemoteMessage _bgMessageWithTag(String tag, {Map<String, dynamic>? data}) {
  return RemoteMessage(
    messageId: 'fcm_$tag',
    data: data ?? const <String, dynamic>{},
    notification: RemoteNotification(
      title: 'Thông báo mới',
      body: 'Mở ứng dụng để xem chi tiết.',
      android: AndroidNotification(tag: tag),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeAndroidNotificationTray tray;
  TargetPlatform? previousPlatformOverride;
  FlutterLocalNotificationsPlatform? previousPlatformInstance;

  setUp(() {
    tray = _FakeAndroidNotificationTray();
    previousPlatformOverride = debugDefaultTargetPlatformOverride;
    try {
      previousPlatformInstance = FlutterLocalNotificationsPlatform.instance;
    } catch (_) {
      previousPlatformInstance = null;
    }

    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_notificationsChannel, tray.handleMethodCall);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_notificationsChannel, null);
    if (previousPlatformInstance != null) {
      FlutterLocalNotificationsPlatform.instance = previousPlatformInstance!;
    }
    debugDefaultTargetPlatformOverride = previousPlatformOverride;
  });

  group('NotificationService & handleBackgroundPush (MethodChannel Android)', () {
    test('control: local-only goes through real plugin MethodChannel for chat and family alert', () async {
      await NotificationService.instance.showChatNotification(
        id: 1001,
        messageId: 'msg-local-1',
        title: 'Alice',
        body: 'Xin chào',
        payload: 'alice_uid',
      );
      await NotificationService.instance.showFamilyAlertNotification(
        id: 1002,
        title: 'Cảnh báo gia đình',
        body: 'Bé vừa về tới nhà',
        payload: 'family_alert:alert-local-1',
      );

      // Each tagged local show performs pre-show _systemHas and post-show reconcile.
      expect(tray.getActiveCalls, 4);
      expect(tray.showCalls.length, 2);
      expect(tray.cancelCalls, isEmpty);

      expect(tray.showCalls[0].id, 1001);
      expect(tray.showCalls[0].tag, 'chat:msg-local-1');
      expect(tray.showCalls[0].channelId, 'chat_notifications');
      expect(tray.showCalls[0].onlyAlertOnce, isTrue);

      expect(tray.showCalls[1].id, 1002);
      expect(tray.showCalls[1].tag, 'family:alert-local-1');
      expect(tray.showCalls[1].channelId, 'family_alerts');
      expect(tray.showCalls[1].onlyAlertOnce, isTrue);

      expect(tray.activeByTag('chat:msg-local-1').single.id, 1001);
      expect(tray.activeByTag('family:alert-local-1').single.id, 1002);
      expect(tray.activeAll.length, 2);
    });

    test('system-only: background push without local notification leaves exactly system (id 0)', () async {
      tray.postSystemFcmNotification(
        tag: 'chat:msg-sys-1',
        channelId: 'chat_notifications',
      );
      tray.postSystemFcmNotification(
        tag: 'family:alert-sys-1',
        channelId: 'family_alerts',
      );

      await handleBackgroundPush(_bgMessageWithTag('chat:msg-sys-1'));
      await handleBackgroundPush(_bgMessageWithTag('family:alert-sys-1'));

      expect(tray.showCalls, isEmpty);
      expect(tray.cancelCalls, isEmpty);
      expect(tray.activeByTag('chat:msg-sys-1').single.id, 0);
      expect(tray.activeByTag('family:alert-sys-1').single.id, 0);
      expect(tray.activeAll.length, 2);
    });

    test('order 1: FCM system (id 0) first -> local socket second suppresses local show for chat:<id> and family:<id>', () async {
      tray.postSystemFcmNotification(
        tag: 'chat:m-ord1',
        channelId: 'chat_notifications',
      );
      tray.postSystemFcmNotification(
        tag: 'family:a-ord1',
        channelId: 'family_alerts',
      );

      await NotificationService.instance.showChatNotification(
        id: 2001,
        messageId: 'm-ord1',
        title: 'Alice',
        body: 'Nội dung đã giải mã',
        payload: 'alice_uid',
      );
      await NotificationService.instance.showFamilyAlertNotification(
        id: 2002,
        title: 'Thông báo gia đình',
        body: 'Chi tiết cảnh báo',
        payload: 'family_alert:a-ord1',
      );

      expect(tray.showCalls, isEmpty);
      expect(tray.cancelCalls, isEmpty);
      expect(tray.activeByTag('chat:m-ord1').map((n) => n.id), [0]);
      expect(tray.activeByTag('family:a-ord1').map((n) => n.id), [0]);
      expect(tray.activeAll.length, 2);
    });

    test('order 2: local socket first -> FCM system (id 0) arrives -> reconcile cancels local for chat:<id> and family:<id>', () async {
      await NotificationService.instance.showChatNotification(
        id: 3001,
        messageId: 'm-ord2',
        title: 'Alice',
        body: 'Tin nhắn tới qua socket trước',
        payload: 'alice_uid',
      );
      await NotificationService.instance.showFamilyAlertNotification(
        id: 3002,
        title: 'Thông báo gia đình',
        body: 'Cảnh báo tới qua socket trước',
        payload: 'family_alert:a-ord2',
      );
      expect(tray.showCalls.length, 2);
      expect(tray.activeByTag('chat:m-ord2').map((n) => n.id), [3001]);
      expect(tray.activeByTag('family:a-ord2').map((n) => n.id), [3002]);

      // Android OS posts system FCM notifications with id 0 for both tags.
      tray.postSystemFcmNotification(
        tag: 'chat:m-ord2',
        channelId: 'chat_notifications',
      );
      tray.postSystemFcmNotification(
        tag: 'family:a-ord2',
        channelId: 'family_alerts',
      );
      expect(tray.activeByTag('chat:m-ord2').length, 2);
      expect(tray.activeByTag('family:a-ord2').length, 2);

      await handleBackgroundPush(_bgMessageWithTag('chat:m-ord2'));
      await handleBackgroundPush(_bgMessageWithTag('family:a-ord2'));

      expect(tray.showCalls.length, 2);
      expect(tray.cancelCalls.length, 2);
      expect(tray.cancelCalls[0].id, 3001);
      expect(tray.cancelCalls[0].tag, 'chat:m-ord2');
      expect(tray.cancelCalls[1].id, 3002);
      expect(tray.cancelCalls[1].tag, 'family:a-ord2');

      expect(tray.activeByTag('chat:m-ord2').map((n) => n.id), [0]);
      expect(tray.activeByTag('family:a-ord2').map((n) => n.id), [0]);
      expect(tray.activeAll.length, 2);
    });

    test('replay: repeated local show, repeated reconcile, and late local replay leave 1 notification', () async {
      // Two local shows for the same (tag, id) before system arrives:
      await NotificationService.instance.showChatNotification(
        id: 4001,
        messageId: 'm-replay',
        title: 'Alice',
        body: 'Lần 1',
      );
      await NotificationService.instance.showChatNotification(
        id: 4001,
        messageId: 'm-replay',
        title: 'Alice',
        body: 'Lần 2',
      );
      expect(tray.showCalls.length, 2);
      expect(tray.activeByTag('chat:m-replay').map((n) => n.id), [4001]);

      // System notification arrives and reconcile runs twice.
      tray.postSystemFcmNotification(
        tag: 'chat:m-replay',
        channelId: 'chat_notifications',
      );
      await handleBackgroundPush(_bgMessageWithTag('chat:m-replay'));
      await handleBackgroundPush(_bgMessageWithTag('chat:m-replay'));
      expect(tray.cancelCalls.length, 1);
      expect(tray.activeByTag('chat:m-replay').map((n) => n.id), [0]);

      // Late local replay after system is present must be suppressed.
      await NotificationService.instance.showChatNotification(
        id: 4001,
        messageId: 'm-replay',
        title: 'Alice',
        body: 'Lần 3 trễ',
      );
      expect(tray.showCalls.length, 2);
      expect(tray.activeByTag('chat:m-replay').map((n) => n.id), [0]);
    });

    test('different IDs and different event types sharing the same raw ID are preserved', () async {
      await NotificationService.instance.showChatNotification(
        id: 5001,
        messageId: 'shared-42',
        title: 'Alice',
        body: 'Chat shared-42',
      );
      await NotificationService.instance.showChatNotification(
        id: 5002,
        messageId: 'other-99',
        title: 'Alice',
        body: 'Chat other-99',
      );
      await NotificationService.instance.showFamilyAlertNotification(
        id: 5003,
        title: 'Cảnh báo gia đình',
        body: 'Alert shared-42',
        payload: 'family_alert:shared-42',
      );
      expect(tray.showCalls.length, 3);
      expect(tray.activeAll.length, 3);

      // System FCM arrives ONLY for chat:shared-42.
      tray.postSystemFcmNotification(
        tag: 'chat:shared-42',
        channelId: 'chat_notifications',
      );
      await handleBackgroundPush(_bgMessageWithTag('chat:shared-42'));

      expect(tray.cancelCalls.length, 1);
      expect(tray.cancelCalls.single.id, 5001);
      expect(tray.cancelCalls.single.tag, 'chat:shared-42');

      expect(tray.activeByTag('chat:shared-42').map((n) => n.id), [0]);
      expect(tray.activeByTag('chat:other-99').map((n) => n.id), [5002]);
      expect(tray.activeByTag('family:shared-42').map((n) => n.id), [5003]);
      expect(tray.activeAll.length, 3);

      // Even while chat:shared-42 has system id 0, a new family:shared-42 local alert
      // must NOT be suppressed because the tags differ (chat: vs family:).
      await NotificationService.instance.showFamilyAlertNotification(
        id: 5004,
        title: 'Cảnh báo gia đình mới',
        body: 'Alert shared-42 lần 2',
        payload: 'family_alert:shared-42',
      );
      expect(tray.showCalls.length, 4);
      expect(
        tray.activeByTag('family:shared-42').map((n) => n.id).toSet(),
        {5003, 5004},
      );
    });

    test('controlled race (Completer): FCM system + reconcile during in-flight _systemHas before show must not leave 2 notifications', () async {
      const barrierTimeout = Duration(seconds: 5);
      final firstReadStarted = Completer<void>();
      final releaseFirstRead = Completer<void>();

      tray.onGetActiveNotifications = (callIndex, snapshot) async {
        if (callIndex == 1) {
          // Snapshot taken by showChatNotification._systemHas when tray is still empty.
          final capturedBeforeArrival = snapshot();
          firstReadStarted.complete();
          await releaseFirstRead.future.timeout(barrierTimeout);
          return capturedBeforeArrival;
        }
        return snapshot();
      };

      try {
        final pendingLocalShow = NotificationService.instance
            .showChatNotification(
              id: 6001,
              messageId: 'm-race-1',
              title: 'Alice',
              body: 'Tin nhắn race',
            );

        await firstReadStarted.future.timeout(barrierTimeout);

        // While showChatNotification is suspended in _systemHas, Android OS posts the
        // system FCM notification (id 0) and runs handleBackgroundPush -> reconcile.
        tray.postSystemFcmNotification(
          tag: 'chat:m-race-1',
          channelId: 'chat_notifications',
        );
        await handleBackgroundPush(_bgMessageWithTag('chat:m-race-1'));

        // Now release _systemHas with its pre-arrival empty snapshot.
        releaseFirstRead.complete();
        await pendingLocalShow.timeout(barrierTimeout);

        // Invariant: only 1 active notification (system id 0) remains for tag chat:m-race-1.
        expect(tray.showCalls.length, 1);
        expect(tray.cancelCalls.length, 1);
        expect(tray.cancelCalls.single.id, 6001);
        expect(tray.cancelCalls.single.tag, 'chat:m-race-1');
        expect(
          tray.activeByTag('chat:m-race-1').map((n) => n.id).toList(),
          hasLength(1),
          reason:
              'Race between _systemHas and show left duplicate active notifications: '
              '${tray.activeByTag('chat:m-race-1').map((n) => '(tag=${n.tag}, id=${n.id})').toList()}',
        );
        expect(tray.activeByTag('chat:m-race-1').single.id, 0);
      } finally {
        if (!releaseFirstRead.isCompleted) {
          releaseFirstRead.complete();
        }
      }
    });

    test('controlled race (Completer): family alert FCM + reconcile during in-flight _systemHas reconciles post-show without touching id 0', () async {
      const barrierTimeout = Duration(seconds: 5);
      final firstReadStarted = Completer<void>();
      final releaseFirstRead = Completer<void>();

      tray.onGetActiveNotifications = (callIndex, snapshot) async {
        if (callIndex == 1) {
          final capturedBeforeArrival = snapshot();
          firstReadStarted.complete();
          await releaseFirstRead.future.timeout(barrierTimeout);
          return capturedBeforeArrival;
        }
        return snapshot();
      };

      try {
        final pendingLocalShow = NotificationService.instance
            .showFamilyAlertNotification(
              id: 6002,
              title: 'Cảnh báo gia đình',
              body: 'Cảnh báo race',
              payload: 'family_alert:a-race-1',
            );

        await firstReadStarted.future.timeout(barrierTimeout);

        tray.postSystemFcmNotification(
          tag: 'family:a-race-1',
          channelId: 'family_alerts',
        );
        await handleBackgroundPush(_bgMessageWithTag('family:a-race-1'));

        releaseFirstRead.complete();
        await pendingLocalShow.timeout(barrierTimeout);

        expect(tray.showCalls.length, 1);
        expect(tray.showCalls.single.tag, 'family:a-race-1');
        expect(tray.showCalls.single.channelId, 'family_alerts');
        expect(tray.cancelCalls.length, 1);
        expect(tray.cancelCalls.single.id, 6002);
        expect(tray.cancelCalls.single.tag, 'family:a-race-1');
        expect(tray.activeByTag('family:a-race-1').map((n) => n.id), [0]);
      } finally {
        if (!releaseFirstRead.isCompleted) {
          releaseFirstRead.complete();
        }
      }
    });

    test('controlled race (Completer): geofence exit FCM + reconcile during in-flight _systemHas reconciles post-show without touching id 0', () async {
      const barrierTimeout = Duration(seconds: 5);
      final firstReadStarted = Completer<void>();
      final releaseFirstRead = Completer<void>();

      tray.onGetActiveNotifications = (callIndex, snapshot) async {
        if (callIndex == 1) {
          final capturedBeforeArrival = snapshot();
          firstReadStarted.complete();
          await releaseFirstRead.future.timeout(barrierTimeout);
          return capturedBeforeArrival;
        }
        return snapshot();
      };

      try {
        final pendingLocalShow = NotificationService.instance
            .showGeofenceExitNotification(
              id: 6003,
              eventId: 'g-race-1',
              childName: 'Bé An',
              zoneName: 'Trường học',
              distanceKm: 1.2,
              payload: 'geofence:child_1',
            );

        await firstReadStarted.future.timeout(barrierTimeout);

        tray.postSystemFcmNotification(
          tag: 'geo:g-race-1',
          channelId: 'geofence_alerts',
        );
        await handleBackgroundPush(_bgMessageWithTag('geo:g-race-1'));

        releaseFirstRead.complete();
        await pendingLocalShow.timeout(barrierTimeout);

        expect(tray.showCalls.length, 1);
        expect(tray.showCalls.single.tag, 'geo:g-race-1');
        expect(tray.showCalls.single.channelId, 'geofence_alerts');
        expect(tray.showCalls.single.payload, 'geofence:child_1');
        expect(tray.cancelCalls.length, 1);
        expect(tray.cancelCalls.single.id, 6003);
        expect(tray.cancelCalls.single.tag, 'geo:g-race-1');
        expect(tray.activeByTag('geo:g-race-1').map((n) => n.id), [0]);
      } finally {
        if (!releaseFirstRead.isCompleted) {
          releaseFirstRead.complete();
        }
      }
    });

    test('controlled race (Completer): SOS alert FCM + reconcile during in-flight _systemHas reconciles post-show without touching id 0', () async {
      const barrierTimeout = Duration(seconds: 5);
      final firstReadStarted = Completer<void>();
      final releaseFirstRead = Completer<void>();

      tray.onGetActiveNotifications = (callIndex, snapshot) async {
        if (callIndex == 1) {
          final capturedBeforeArrival = snapshot();
          firstReadStarted.complete();
          await releaseFirstRead.future.timeout(barrierTimeout);
          return capturedBeforeArrival;
        }
        return snapshot();
      };

      try {
        final pendingLocalShow = NotificationService.instance
            .showSosAlertNotification(
              id: 6004,
              senderName: 'Bà Nội',
              lat: 21.0285,
              lng: 105.8542,
              batteryLevel: 42,
              hasAudio: true,
              payload: 'sos:s-race-1',
            );

        await firstReadStarted.future.timeout(barrierTimeout);

        tray.postSystemFcmNotification(
          tag: 'sos:s-race-1',
          channelId: 'sos_emergency_alerts',
        );
        await handleBackgroundPush(_bgMessageWithTag('sos:s-race-1'));

        releaseFirstRead.complete();
        await pendingLocalShow.timeout(barrierTimeout);

        expect(tray.showCalls.length, 1);
        expect(tray.showCalls.single.tag, 'sos:s-race-1');
        expect(tray.showCalls.single.channelId, 'sos_emergency_alerts');
        expect(tray.showCalls.single.payload, 'sos:s-race-1');
        expect(tray.cancelCalls.length, 1);
        expect(tray.cancelCalls.single.id, 6004);
        expect(tray.cancelCalls.single.tag, 'sos:s-race-1');
        expect(tray.activeByTag('sos:s-race-1').map((n) => n.id), [0]);
      } finally {
        if (!releaseFirstRead.isCompleted) {
          releaseFirstRead.complete();
        }
      }
    });

    test('control: plugin read error during post-show reconcile never cancels sole local notification', () async {
      // Every even call corresponds to post-show reconcile after an empty pre-show _systemHas.
      tray.onGetActiveNotifications = (callIndex, snapshot) async {
        if (callIndex.isEven) {
          throw PlatformException(
            code: 'GET_ACTIVE_FAILED',
            message: 'Android active notifications unavailable',
          );
        }
        return snapshot();
      };

      await NotificationService.instance.showChatNotification(
        id: 7001,
        messageId: 'm-err-1',
        title: 'Alice',
        body: 'Tin nhắn khi plugin đọc lỗi sau show',
      );
      await NotificationService.instance.showFamilyAlertNotification(
        id: 7002,
        title: 'Cảnh báo gia đình',
        body: 'Cảnh báo khi plugin đọc lỗi sau show',
        payload: 'family_alert:a-err-1',
      );
      await NotificationService.instance.showGeofenceExitNotification(
        id: 7003,
        eventId: 'g-err-1',
        childName: 'Bé An',
        zoneName: 'Nhà',
        distanceKm: 0.8,
        payload: 'geofence:child_err',
      );
      await NotificationService.instance.showSosAlertNotification(
        id: 7004,
        senderName: 'Bà Nội',
        lat: 21.0285,
        lng: 105.8542,
        payload: 'sos:s-err-1',
      );

      expect(tray.getActiveCalls, 8);
      expect(tray.showCalls.length, 4);
      expect(tray.cancelCalls, isEmpty);
      expect(tray.activeByTag('chat:m-err-1').map((n) => n.id), [7001]);
      expect(tray.activeByTag('family:a-err-1').map((n) => n.id), [7002]);
      expect(tray.activeByTag('geo:g-err-1').map((n) => n.id), [7003]);
      expect(tray.activeByTag('sos:s-err-1').map((n) => n.id), [7004]);
      expect(tray.activeAll.length, 4);
    });
  });

  group('AppState real socket-to-NotificationService dedup', () {
    test('AppState receiving same chat:message twice (room + user) and same family:alert twice calls show only once each, then reconciles with FCM', () async {
      const aliceUid = 'aliceUid123456789012345678';
      const bobUid = 'bobUid12345678901234567890';
      const familyId = 'fam_dedup_1';
      const chatId = 'chat_$familyId';

      final store = FakeBackendStore();
      store.users[aliceUid] = {
        'uid': aliceUid,
        'displayName': 'Alice',
        'email': 'alice@example.test',
      };
      store.users[bobUid] = {
        'uid': bobUid,
        'displayName': 'Bob',
        'email': 'bob@example.test',
      };
      store.families[familyId] = {
        'id': familyId,
        'name': 'Nhà Test',
        'createdBy': aliceUid,
        'members': [
          {
            'uid': aliceUid,
            'displayName': 'Alice',
            'email': 'alice@example.test',
            'role': 'parent',
            'relation': 'Mẹ',
          },
          {
            'uid': bobUid,
            'displayName': 'Bob',
            'email': 'bob@example.test',
            'role': 'child',
            'relation': 'Con',
          },
        ],
      };
      store.syncCircleFromFamily(store.families[familyId]!);

      final bobApi = store.clientFor(uid: bobUid, email: 'bob@example.test');
      final crypto = CryptoService();
      final storage = _MemorySecureStorage();
      final state = AppState(
        apiClient: bobApi,
        realtimeService: store.realtime,
        cryptoService: crypto,
        secureStorage: storage,
        authService: AuthService(
          apiClient: bobApi,
          cryptoService: crypto,
          secureStorage: storage,
        ),
        batteryLevelReader: () async => 85,
      );
      addTearDown(() async {
        state.dispose();
        await store.realtime.dispose();
      });

      await state.signInWithTestAccount(
        uid: bobUid,
        email: 'bob@example.test',
        displayName: 'Bob',
      );
      await state.refreshFamilyData();
      // Let async bootstrap (ensureFamilyChat, protection health, etc.) settle.
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Simulate backend emitting the SAME chat:message twice (emitToRoom + emitToUsers).
      final chatShown = Completer<void>();
      tray.onShow = (call) {
        if (call.tag == 'chat:msg-room-user-1' && !chatShown.isCompleted) {
          chatShown.complete();
        }
      };

      final incomingMsg = <String, dynamic>{
        'id': 'msg-room-user-1',
        'chatId': chatId,
        'senderUid': aliceUid,
        'senderName': 'Alice',
        'senderEmail': 'alice@example.test',
        'type': 'text',
        'ciphertextBase64': base64Encode(utf8.encode('cipher')),
        'nonceBase64': base64Encode(List<int>.filled(12, 1)),
        'macBase64': base64Encode(List<int>.filled(16, 2)),
        'createdAt': DateTime.now().toUtc().toIso8601String(),
      };
      store.realtime.emit('chat:message', incomingMsg);
      store.realtime.emit('chat:message', incomingMsg);

      await chatShown.future.timeout(const Duration(seconds: 3));
      // Allow any spurious duplicate handler a chance to fire.
      await Future<void>.delayed(const Duration(milliseconds: 30));

      final chatShows = tray.showCalls
          .where((c) => c.tag == 'chat:msg-room-user-1')
          .toList();
      expect(chatShows.length, 1);
      expect(chatShows.single.channelId, 'chat_notifications');
      expect(state.activeChatNotification?.messageId, 'msg-room-user-1');
      expect(tray.activeByTag('chat:msg-room-user-1').length, 1);

      // FCM system notification arrives later -> reconcile removes local notification.
      tray.postSystemFcmNotification(
        tag: 'chat:msg-room-user-1',
        channelId: 'chat_notifications',
      );
      await handleBackgroundPush(_bgMessageWithTag('chat:msg-room-user-1'));
      expect(tray.activeByTag('chat:msg-room-user-1').map((n) => n.id), [0]);

      // Now simulate duplicate family:alert delivered twice through AppState.
      final alertShown = Completer<void>();
      tray.onShow = (call) {
        if (call.tag == 'family:falert-dup-1' && !alertShown.isCompleted) {
          alertShown.complete();
        }
      };

      final alertPayload = <String, dynamic>{
        'alert': {
          'id': 'falert-dup-1',
          'familyId': familyId,
          'childUid': aliceUid,
          'type': 'elder_morning_checkin',
          'title': 'Chào buổi sáng',
          'body': 'Bình an hôm nay',
          'metadata': <String, dynamic>{},
          'createdAt': DateTime.now().toUtc().toIso8601String(),
          'readBy': <String>[],
        },
      };
      state.simulateFamilyAlert(alertPayload);
      state.simulateFamilyAlert(alertPayload);

      await alertShown.future.timeout(const Duration(seconds: 3));
      await Future<void>.delayed(const Duration(milliseconds: 30));

      final alertShows = tray.showCalls
          .where((c) => c.tag == 'family:falert-dup-1')
          .toList();
      expect(alertShows.length, 1);
      expect(alertShows.single.channelId, 'family_alerts');
      expect(tray.activeByTag('family:falert-dup-1').length, 1);

      tray.postSystemFcmNotification(
        tag: 'family:falert-dup-1',
        channelId: 'family_alerts',
      );
      await handleBackgroundPush(_bgMessageWithTag('family:falert-dup-1'));
      expect(tray.activeByTag('family:falert-dup-1').map((n) => n.id), [0]);
    });
  });
}
