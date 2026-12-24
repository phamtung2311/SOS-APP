/// Dữ liệu thông báo nổi kiểu Messenger (tin nhắn, lời mời hoặc thông báo gia đình)
class IncomingChatNotification {
  final String messageId;
  final String senderUid;
  final String senderName;
  final String? senderPhotoUrl;
  final String? peerEmail;
  final String text;
  final DateTime timestamp;
  final bool isFamilyInvitation;
  final bool isFamilyAlert;

  const IncomingChatNotification({
    required this.messageId,
    required this.senderUid,
    required this.senderName,
    this.senderPhotoUrl,
    this.peerEmail,
    required this.text,
    required this.timestamp,
    this.isFamilyInvitation = false,
    this.isFamilyAlert = false,
  });
}
