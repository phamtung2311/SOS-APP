import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/data/models/chat_message.dart';

void main() {
  group('1. Message States (sending -> sent -> delivered -> read -> failed)', () {
    test('Enum MessageStatus contains all 5 required lifecycle states', () {
      expect(MessageStatus.values, contains(MessageStatus.sending));
      expect(MessageStatus.values, contains(MessageStatus.sent));
      expect(MessageStatus.values, contains(MessageStatus.delivered));
      expect(MessageStatus.values, contains(MessageStatus.read));
      expect(MessageStatus.values, contains(MessageStatus.failed));
    });

    test('ChatMessage model initializes with default sent status and supports delivered/read fields', () {
      final now = DateTime.now();
      final deliveredTime = now.add(const Duration(seconds: 1));
      final readTime = now.add(const Duration(seconds: 3));

      final msg = ChatMessage(
        id: 'msg-001',
        senderId: 'me',
        senderName: 'Tùng',
        timestamp: now,
        type: MessageType.text,
        plaintext: 'Xin chào gia đình',
        status: MessageStatus.delivered,
        deliveredAt: deliveredTime,
        readAt: readTime,
        readBy: ['peer-uid-456'],
      );

      expect(msg.isMine, isTrue);
      expect(msg.status, MessageStatus.delivered);
      expect(msg.deliveredAt, deliveredTime);
      expect(msg.readAt, readTime);
      expect(msg.readBy, contains('peer-uid-456'));
    });

    test('copyWith updates status, deliveredAt, readAt, readBy correctly', () {
      final msg = ChatMessage(
        id: 'msg-002',
        senderId: 'me',
        senderName: 'Tùng',
        timestamp: DateTime.now(),
        type: MessageType.text,
        plaintext: 'Test copyWith',
        status: MessageStatus.sending,
      );

      final delivered = msg.copyWith(
        status: MessageStatus.delivered,
        deliveredAt: DateTime.now(),
      );
      expect(delivered.status, MessageStatus.delivered);
      expect(delivered.deliveredAt, isNotNull);
      expect(delivered.readAt, isNull);

      final read = delivered.copyWith(
        status: MessageStatus.read,
        readAt: DateTime.now(),
        readBy: ['peer_uid_1', 'peer_uid_2'],
      );
      expect(read.status, MessageStatus.read);
      expect(read.readAt, isNotNull);
      expect(read.readBy?.length, 2);
    });

    test('toFirestoreMap serializes message status and delivery/read timestamps', () {
      final deliveredTime = DateTime(2026, 11, 11, 10, 0, 5);
      final readTime = DateTime(2026, 11, 11, 10, 0, 15);

      final msg = ChatMessage(
        id: 'msg-003',
        senderId: 'user_a',
        senderName: 'Bố',
        timestamp: DateTime(2026, 11, 11, 10, 0, 0),
        type: MessageType.text,
        plaintext: 'Đã về nhà an toàn',
        ciphertextBase64: 'Y2lwaGVydGV4dA==',
        nonceBase64: 'bm9uY2U=',
        macBase64: 'bWFj',
        status: MessageStatus.read,
        deliveredAt: deliveredTime,
        readAt: readTime,
        readBy: ['user_b'],
      );

      final map = msg.toFirestoreMap(senderUid: 'user_a');
      expect(map['status'], 'read');
      expect(map['senderId'], 'user_a');
      expect(map['deliveredAt'], deliveredTime);
      expect(map['readAt'], readTime);
      expect(map['readBy'], ['user_b']);
      // Không bao giờ chứa plaintext
      expect(map.containsKey('plaintext'), isFalse);
    });

    test('fromFirestoreMap parses status, deliveredAt, readAt, readBy and resolves isMine', () {
      final rawData = <String, dynamic>{
        'senderId': 'peer_uid_xyz',
        'senderUid': 'peer_uid_xyz',
        'senderName': 'Em Gái',
        'type': 'text',
        'ciphertextBase64': 'ZW5jcnlwdGVk',
        'nonceBase64': 'bm9uY2U=',
        'macBase64': 'bWFj',
        'createdAt': DateTime(2026, 11, 11, 12, 0, 0),
        'status': 'delivered',
        'deliveredAt': DateTime(2026, 11, 11, 12, 0, 2),
        'readBy': ['my_uid_123'],
      };

      final msg = ChatMessage.fromFirestoreMap(
        rawData,
        id: 'doc-123',
        currentUid: 'my_uid_123',
        plaintext: 'Nội dung đã giải mã',
      );

      expect(msg.isMine, isFalse);
      expect(msg.senderName, 'Em Gái');
      expect(msg.status, MessageStatus.delivered);
      expect(msg.deliveredAt, DateTime(2026, 11, 11, 12, 0, 2));
      expect(msg.readBy, contains('my_uid_123'));
      expect(msg.plaintext, 'Nội dung đã giải mã');
    });
  });

  group('2. Ephemeral Messages (Tin nhắn tự hủy)', () {
    test('ChatMessage supports ephemeral metadata and flags', () {
      final expireTime = DateTime.now().add(const Duration(seconds: 30));
      final msg = ChatMessage(
        id: 'ephemeral-001',
        senderId: 'me',
        senderName: 'Tùng',
        timestamp: DateTime.now(),
        type: MessageType.text,
        plaintext: 'Mật khẩu wifi bí mật',
        isEphemeral: true,
        ephemeralDuration: 30,
        ephemeralUntil: expireTime,
      );

      expect(msg.isEphemeral, isTrue);
      expect(msg.ephemeralDuration, 30);
      expect(msg.ephemeralUntil, expireTime);
      expect(msg.isExpired, isFalse);
    });

    test('isExpired returns true once current time exceeds ephemeralUntil', () {
      final pastTime = DateTime.now().subtract(const Duration(seconds: 5));
      final msg = ChatMessage(
        id: 'ephemeral-002',
        senderId: 'me',
        senderName: 'Tùng',
        timestamp: DateTime.now().subtract(const Duration(minutes: 1)),
        type: MessageType.text,
        plaintext: 'Tin nhắn cũ',
        isEphemeral: true,
        ephemeralDuration: 30,
        ephemeralUntil: pastTime,
      );

      expect(msg.isExpired, isTrue);
    });

    test('Expired ephemeral message memory purge frees plaintext and image bytes', () {
      final expiredMsg = ChatMessage(
        id: 'ephemeral-003',
        senderId: 'other',
        senderName: 'Mẹ',
        timestamp: DateTime.now().subtract(const Duration(seconds: 60)),
        type: MessageType.image,
        plaintext: '[Hình ảnh]',
        decryptedImageBytes: Uint8List.fromList([1, 2, 3, 4, 5]),
        isEphemeral: true,
        ephemeralDuration: 30,
        ephemeralUntil: DateTime.now().subtract(const Duration(seconds: 10)),
      );

      expect(expiredMsg.isExpired, isTrue);
      expect(expiredMsg.plaintext, isNotNull);
      expect(expiredMsg.decryptedImageBytes, isNotNull);

      // Giải phóng bộ nhớ RAM khi hết hạn
      final purged = expiredMsg.purgedFromMemory();

      expect(purged.plaintext, isNull);
      expect(purged.decryptedImageBytes, isNull);
    });

    test('toFirestoreMap and fromFirestoreMap serialize and deserialize ephemeral fields', () {
      final expireAt = DateTime.now().add(const Duration(minutes: 1));
      final msg = ChatMessage(
        id: 'ephemeral-004',
        senderId: 'me',
        senderName: 'Tùng',
        timestamp: DateTime.now(),
        type: MessageType.text,
        plaintext: 'Tin nhắn 1 phút',
        isEphemeral: true,
        ephemeralDuration: 60,
        ephemeralUntil: expireAt,
      );

      final map = msg.toFirestoreMap(senderUid: 'my_uid');
      expect(map['ephemeral'], isTrue);
      expect(map['ephemeralDuration'], 60);
      expect(map['ephemeralUntil'], expireAt);

      final restored = ChatMessage.fromFirestoreMap(
        map,
        id: 'ephemeral-004',
        currentUid: 'my_uid',
      );
      expect(restored.isEphemeral, isTrue);
      expect(restored.ephemeralDuration, 60);
      expect(restored.ephemeralUntil, expireAt);
    });
  });

  group('3. Typing Indicator Realtime Logic', () {
    test('Peer typing indicator is active within 4 seconds window', () {
      final myUid = 'user_me';
      final peerUid = 'user_peer';

      final typingData = <String, dynamic>{
        'uid': peerUid,
        'at': DateTime.now().subtract(const Duration(seconds: 2)),
      };

      final typingUid = typingData['uid'] as String;
      final atTime = typingData['at'] as DateTime;
      final diff = DateTime.now().difference(atTime).inSeconds.abs();

      final isPeerTyping = typingUid == peerUid && typingUid != myUid && diff <= 4;
      expect(isPeerTyping, isTrue);
    });

    test('Peer typing indicator expires when timestamp exceeds 4 seconds', () {
      final myUid = 'user_me';
      final peerUid = 'user_peer';

      final typingData = <String, dynamic>{
        'uid': peerUid,
        'at': DateTime.now().subtract(const Duration(seconds: 5)),
      };

      final typingUid = typingData['uid'] as String;
      final atTime = typingData['at'] as DateTime;
      final diff = DateTime.now().difference(atTime).inSeconds.abs();

      final isPeerTyping = typingUid == peerUid && typingUid != myUid && diff <= 4;
      expect(isPeerTyping, isFalse);
    });

    test('Typing indicator ignores self typing events', () {
      final myUid = 'user_me';

      final typingData = <String, dynamic>{
        'uid': myUid,
        'at': DateTime.now(),
      };

      final typingUid = typingData['uid'] as String;
      final atTime = typingData['at'] as DateTime;
      final diff = DateTime.now().difference(atTime).inSeconds.abs();

      final isPeerTyping = typingUid != myUid && diff <= 4;
      expect(isPeerTyping, isFalse);
    });
  });
}
