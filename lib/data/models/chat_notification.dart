/// Dữ liệu thông báo tin nhắn mới kiểu Messenger
class IncomingChatNotification {
  final String messageId;
  final String senderUid;
  final String senderName;
  final String? senderPhotoUrl;
  final String? peerEmail;
  final String text;
  final DateTime timestamp;

  const IncomingChatNotification({
    required this.messageId,
    required this.senderUid,
    required this.senderName,
    this.senderPhotoUrl,
    this.peerEmail,
    required this.text,
    required this.timestamp,
  });
}
