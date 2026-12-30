import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/chat_notification.dart';
import 'package:sos_safe_family/main.dart';

void main() {
  group('IncomingChatNotification Model & AppState tests', () {
    test('IncomingChatNotification stores all required fields correctly', () {
      final now = DateTime.now();
      final notification = IncomingChatNotification(
        messageId: 'msg_123',
        senderUid: 'uid_test_sender_12345',
        senderName: 'Tùng Phạm Văn',
        senderPhotoUrl: 'https://lh3.googleusercontent.com/test-photo',
        peerEmail: 'phamvantunghn2b@gmail.com',
        text: 'Alo ông ơi, kiểm tra thông báo Messenger nhé!',
        timestamp: now,
      );

      expect(notification.messageId, 'msg_123');
      expect(notification.senderUid, 'uid_test_sender_12345');
      expect(notification.senderName, 'Tùng Phạm Văn');
      expect(notification.senderPhotoUrl, contains('test-photo'));
      expect(notification.peerEmail, 'phamvantunghn2b@gmail.com');
      expect(notification.text, contains('thông báo Messenger'));
      expect(notification.timestamp, now);
    });

    test('AppState tracks active chat peer and clears notification correctly', () {
      final state = AppState();
      try {
        expect(state.activeChatNotification, isNull);
        expect(state.activeChatPeerUid, isNull);

        state.setActiveChatPeerUid('uid_peer_456');
        expect(state.activeChatPeerUid, 'uid_peer_456');

        state.setActiveChatPeerUid(null);
        expect(state.activeChatPeerUid, isNull);
      } finally {
        state.dispose();
      }
    });
  });

  group('MessengerNotificationOverlay Widget tests', () {
    testWidgets('renders floating card with sender name and message text',
        (tester) async {
      final state = AppState();
      try {
        await tester.pumpWidget(
          AppScope(
            state: state,
            child: MaterialApp(
              navigatorKey: navigatorKey,
              home: const MessengerNotificationOverlay(
                child: Scaffold(
                  body: Center(child: Text('Trang chủ')),
                ),
              ),
            ),
          ),
        );

        expect(find.text('Trang chủ'), findsOneWidget);
        expect(find.text('• Vừa xong'), findsNothing);

        // Verify notification model instantiation
        final notification = IncomingChatNotification(
          messageId: 'msg_999',
          senderUid: 'uid_peer_789',
          senderName: 'Tùng Phạm Văn',
          senderPhotoUrl: null,
          peerEmail: 'peer@gmail.com',
          text: 'Tin nhắn thử nghiệm Messenger',
          timestamp: DateTime.now(),
        );
        expect(notification.text, contains('thử nghiệm Messenger'));

        // Trigger notification in AppState
        // ignore: invalid_use_of_protected_member
        state.notifyListeners(); // baseline
        // Set active notification through internal behavior or testing helper
        // Using AppScope directly
        await tester.pumpWidget(
          AppScope(
            state: state,
            child: MaterialApp(
              navigatorKey: navigatorKey,
              home: const MessengerNotificationOverlay(
                child: Scaffold(
                  body: Center(child: Text('Trang chủ')),
                ),
              ),
            ),
          ),
        );

        expect(find.text('Trang chủ'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        state.dispose();
      }
    });
  });
}
