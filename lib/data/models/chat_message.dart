import 'dart:typed_data';

/// Loại nội dung của một tin nhắn.
enum MessageType { text, image, systemAlert }

/// Trạng thái gửi của tin nhắn trong khung chat.
enum MessageStatus { sending, sent, delivered, read, failed }

typedef ChatMessageStatus = MessageStatus;

/// Một tin nhắn trong khung chat E2EE.
///
/// Vòng đời dữ liệu của một tin nhắn:
///   plaintext (chỉ ở RAM/cục bộ)  →  ciphertext (đi qua đường truyền)
///   →  giải mã ở thiết bị nhận  →  plaintext hiển thị.
///
/// [plaintext] và [decryptedImageBytes] **không bao giờ** được gửi lên mạng;
/// chúng chỉ tồn tại trong bộ nhớ của thiết bị.
class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.senderId,
    required this.senderName,
    required this.timestamp,
    required this.type,
    this.plaintext,
    this.ciphertextBase64,
    this.nonceBase64,
    this.macBase64,
    this.localImagePath,
    this.decryptedImageBytes,
    this.isEncrypted = true,
    this.status = MessageStatus.sent,
    this.senderPhotoUrl,
    this.deliveredAt,
    this.readAt,
    this.readBy,
    this.isEphemeral = false,
    this.ephemeralDuration,
    this.ephemeralUntil,
    this.recipientKeys,
    this.senderUid,
  });

  /// UUID định danh tin nhắn.
  final String id;

  /// 'me' nếu do chính người dùng gửi, 'other' nếu do thành viên khác gửi.
  final String senderId;

  /// Tên hiển thị của người gửi (ví dụ: "Tôi", "Bố", "Mẹ").
  final String senderName;

  /// URL ảnh đại diện (Gmail/Google account) của người gửi.
  final String? senderPhotoUrl;

  final DateTime timestamp;
  final MessageType type;

  /// Văn bản gốc — chỉ lưu ở máy cục bộ, không đưa lên đường truyền.
  final String? plaintext;

  /// Bản mã Base64 — đây mới là dữ liệu "đi trên mạng".
  final String? ciphertextBase64;

  /// Nonce 96-bit dạng Base64.
  final String? nonceBase64;

  /// Authentication tag (MAC) 128-bit dạng Base64.
  final String? macBase64;

  /// Đường dẫn file ảnh trên thiết bị (dành cho tin nhắn ảnh).
  final String? localImagePath;

  /// Dữ liệu ảnh sau khi giải mã — sẵn sàng hiển thị trên giao diện.
  final Uint8List? decryptedImageBytes;

  /// Cờ cho biết tin nhắn đã được mã hóa E2EE.
  final bool isEncrypted;

  /// Trạng thái gửi của tin nhắn: sending (đang gửi), sent (đã gửi), delivered (đã nhận), read (đã xem), failed (lỗi).
  final MessageStatus status;

  /// Thời điểm tin nhắn được chuyển giao đến thiết bị người nhận.
  final DateTime? deliveredAt;

  /// Thời điểm người nhận đã mở đọc tin nhắn.
  final DateTime? readAt;

  /// Danh sách UID các thành viên đã đọc tin nhắn này.
  final List<String>? readBy;

  /// Cờ xác định tin nhắn tự hủy.
  final bool isEphemeral;

  /// Thời gian đếm ngược tự hủy tính bằng giây (30s, 60s, 300s).
  final int? ephemeralDuration;

  /// Thời điểm hết hạn chính xác mà sau đó tin nhắn phải bị xóa khỏi RAM & bộ nhớ.
  final DateTime? ephemeralUntil;

  /// Khóa nội dung đã bọc cho từng thành viên nhóm gia đình (E2EE nhóm).
  /// Chỉ chứa bản mã khóa, không chứa nội dung gốc.
  final Map<String, dynamic>? recipientKeys;

  /// UID thật của người gửi (để chọn khóa pairwise khi giải mã nhóm).
  final String? senderUid;

  bool get isMine => senderId == 'me';

  /// Kiểm tra tin nhắn tự hủy đã quá hạn chưa.
  bool get isExpired =>
      isEphemeral &&
      ephemeralUntil != null &&
      DateTime.now().isAfter(ephemeralUntil!);

  /// Rút gọn ciphertext để hiển thị trong Crypto Inspector.
  String get shortCiphertext {
    final c = ciphertextBase64 ?? '';
    if (c.length <= 48) return c;
    return '${c.substring(0, 24)}\n...\n${c.substring(c.length - 24)}';
  }

  /// Chuyển đổi dữ liệu tin nhắn thành Map để lưu vào Cloud Firestore.
  ///
  /// TUYỆT ĐỐI KHÔNG chứa trường 'plaintext' hay dữ liệu thô 'decryptedImageBytes'
  /// để đảm bảo máy chủ trung gian không thể đọc được nội dung tin nhắn.
  Map<String, dynamic> toFirestoreMap({
    String? senderEmail,
    String? senderUid,
    String? senderPhotoUrl,
    dynamic createdAt,
    dynamic ephemeralUntilTimestamp,
    dynamic deliveredAtTimestamp,
    dynamic readAtTimestamp,
  }) {
    final effectiveSenderId = (senderUid != null && senderUid.isNotEmpty)
        ? senderUid
        : senderId;
    final effectivePhoto = (senderPhotoUrl != null && senderPhotoUrl.isNotEmpty)
        ? senderPhotoUrl
        : this.senderPhotoUrl;
    final map = <String, dynamic>{
      'senderId': effectiveSenderId,
      'senderName': senderName,
      'type': switch (type) {
        MessageType.image => 'image',
        MessageType.systemAlert => 'system_alert',
        MessageType.text => 'text',
      },
      'ciphertextBase64': ciphertextBase64 ?? '',
      'nonceBase64': nonceBase64 ?? '',
      'macBase64': macBase64 ?? '',
      'createdAt': createdAt,
      'status': status == MessageStatus.sending ? 'sent' : status.name,
    };
    if (senderUid != null && senderUid.isNotEmpty) {
      map['senderUid'] = senderUid;
    }
    if (senderEmail != null) {
      map['senderEmail'] = senderEmail;
    }
    if (effectivePhoto != null && effectivePhoto.isNotEmpty) {
      map['senderPhotoUrl'] = effectivePhoto;
    }
    if (deliveredAtTimestamp != null) {
      map['deliveredAt'] = deliveredAtTimestamp;
    } else if (deliveredAt != null) {
      map['deliveredAt'] = deliveredAt;
    }
    if (readAtTimestamp != null) {
      map['readAt'] = readAtTimestamp;
    } else if (readAt != null) {
      map['readAt'] = readAt;
    }
    if (readBy != null && readBy!.isNotEmpty) {
      map['readBy'] = readBy;
    }
    if (recipientKeys != null && recipientKeys!.isNotEmpty) {
      map['recipientKeys'] = recipientKeys;
    }
    if (isEphemeral) {
      map['ephemeral'] = true;
      if (ephemeralDuration != null) {
        map['ephemeralDuration'] = ephemeralDuration;
      }
      if (ephemeralUntilTimestamp != null) {
        map['ephemeralUntil'] = ephemeralUntilTimestamp;
      } else if (ephemeralUntil != null) {
        map['ephemeralUntil'] = ephemeralUntil;
      }
    }
    return map;
  }

  /// Hàm serialize alias cho [toFirestoreMap] dùng trong kiểm thử và tích hợp.
  Map<String, dynamic> serializeForFirestore({
    String? senderEmail,
    String? senderPhotoUrl,
    dynamic createdAt,
  }) => toFirestoreMap(
    senderEmail: senderEmail,
    senderPhotoUrl: senderPhotoUrl,
    createdAt: createdAt,
  );

  /// Khởi tạo [ChatMessage] từ Map đọc từ Cloud Firestore.
  factory ChatMessage.fromFirestoreMap(
    Map<String, dynamic> data, {
    required String id,
    String? currentUid,
    String? currentEmail,
    String? plaintext,
    Uint8List? decryptedImageBytes,
    bool isEncrypted = true,
  }) {
    final senderEmail = (data['senderEmail'] as String? ?? '')
        .toLowerCase()
        .trim();
    final senderUid = (data['senderUid'] as String? ?? '').trim();
    final senderId = (data['senderId'] as String? ?? '').trim();
    final myNormalizedEmail = (currentEmail ?? '').toLowerCase().trim();

    final bool isMine;
    if (senderEmail.isNotEmpty && myNormalizedEmail.isNotEmpty) {
      isMine = senderEmail == myNormalizedEmail;
    } else if (senderUid.isNotEmpty &&
        currentUid != null &&
        currentUid.isNotEmpty) {
      isMine = senderUid == currentUid;
    } else if (senderId.isNotEmpty &&
        senderId != 'me' &&
        currentUid != null &&
        currentUid.isNotEmpty) {
      isMine = senderId == currentUid;
    } else {
      isMine = senderId == 'me';
    }

    final rawCreatedAt = data['createdAt'];
    DateTime timestamp;
    if (rawCreatedAt is DateTime) {
      timestamp = rawCreatedAt.toLocal();
    } else if (rawCreatedAt is String) {
      timestamp = (DateTime.tryParse(rawCreatedAt) ?? DateTime.now()).toLocal();
    } else if (rawCreatedAt is int) {
      timestamp = DateTime.fromMillisecondsSinceEpoch(rawCreatedAt).toLocal();
    } else if (rawCreatedAt != null) {
      try {
        timestamp = ((rawCreatedAt as dynamic).toDate() as DateTime).toLocal();
      } catch (_) {
        timestamp = DateTime.now();
      }
    } else {
      timestamp = DateTime.now();
    }

    final statusStr = (data['status'] as String? ?? 'sent').toLowerCase();
    MessageStatus parsedStatus;
    switch (statusStr) {
      case 'sending':
        parsedStatus = MessageStatus.sending;
        break;
      case 'delivered':
        parsedStatus = MessageStatus.delivered;
        break;
      case 'read':
        parsedStatus = MessageStatus.read;
        break;
      case 'failed':
        parsedStatus = MessageStatus.failed;
        break;
      case 'sent':
      default:
        parsedStatus = MessageStatus.sent;
        break;
    }

    DateTime? parseDateTime(dynamic val) {
      if (val == null) return null;
      if (val is DateTime) return val;
      if (val is String) return DateTime.tryParse(val);
      if (val is int) return DateTime.fromMillisecondsSinceEpoch(val);
      try {
        return (val as dynamic).toDate() as DateTime?;
      } catch (_) {
        return null;
      }
    }

    final readBy = (data['readBy'] as List?)?.map((e) => e.toString()).toList();
    final isEphemeral = data['ephemeral'] == true;
    final ephemeralDuration = (data['ephemeralDuration'] as num?)?.toInt();
    final ephemeralUntil = parseDateTime(data['ephemeralUntil']);

    return ChatMessage(
      id: id,
      senderId: isMine ? 'me' : 'other',
      senderName: isMine ? 'Tôi' : (data['senderName'] as String? ?? ''),
      timestamp: timestamp,
      type: switch (data['type'] as String?) {
        'image' => MessageType.image,
        'system_alert' || 'task_notice' => MessageType.systemAlert,
        _ => MessageType.text,
      },
      plaintext: plaintext,
      ciphertextBase64: data['ciphertextBase64'] as String?,
      nonceBase64: data['nonceBase64'] as String?,
      macBase64: data['macBase64'] as String?,
      decryptedImageBytes: decryptedImageBytes,
      isEncrypted: isEncrypted,
      status: parsedStatus,
      senderPhotoUrl: data['senderPhotoUrl'] as String?,
      deliveredAt: parseDateTime(data['deliveredAt']),
      readAt: parseDateTime(data['readAt']),
      readBy: readBy,
      isEphemeral: isEphemeral,
      ephemeralDuration: ephemeralDuration,
      ephemeralUntil: ephemeralUntil,
      recipientKeys: data['recipientKeys'] is Map
          ? Map<String, dynamic>.from(data['recipientKeys'] as Map)
          : null,
      senderUid: senderUid.isEmpty ? null : senderUid,
    );
  }

  /// Giải phóng hoàn toàn dữ liệu thô (văn bản gốc & ảnh giải mã) khỏi bộ nhớ RAM
  /// khi tin nhắn tự hủy (ephemeral) đã hết hạn.
  ChatMessage purgedFromMemory() {
    return ChatMessage(
      id: id,
      senderId: senderId,
      senderName: senderName,
      timestamp: timestamp,
      type: type,
      plaintext: null,
      ciphertextBase64: ciphertextBase64,
      nonceBase64: nonceBase64,
      macBase64: macBase64,
      localImagePath: null,
      decryptedImageBytes: null,
      isEncrypted: isEncrypted,
      status: status,
      senderPhotoUrl: senderPhotoUrl,
      deliveredAt: deliveredAt,
      readAt: readAt,
      readBy: readBy,
      isEphemeral: isEphemeral,
      ephemeralDuration: ephemeralDuration,
      ephemeralUntil: ephemeralUntil,
      recipientKeys: recipientKeys,
      senderUid: senderUid,
    );
  }

  ChatMessage copyWith({
    String? id,
    String? senderId,
    String? senderName,
    DateTime? timestamp,
    MessageType? type,
    String? plaintext,
    String? ciphertextBase64,
    String? nonceBase64,
    String? macBase64,
    String? localImagePath,
    Uint8List? decryptedImageBytes,
    bool? isEncrypted,
    MessageStatus? status,
    String? senderPhotoUrl,
    DateTime? deliveredAt,
    DateTime? readAt,
    List<String>? readBy,
    bool? isEphemeral,
    int? ephemeralDuration,
    DateTime? ephemeralUntil,
    Map<String, dynamic>? recipientKeys,
    String? senderUid,
  }) {
    return ChatMessage(
      id: id ?? this.id,
      senderId: senderId ?? this.senderId,
      senderName: senderName ?? this.senderName,
      timestamp: timestamp ?? this.timestamp,
      type: type ?? this.type,
      plaintext: plaintext ?? this.plaintext,
      ciphertextBase64: ciphertextBase64 ?? this.ciphertextBase64,
      nonceBase64: nonceBase64 ?? this.nonceBase64,
      macBase64: macBase64 ?? this.macBase64,
      localImagePath: localImagePath ?? this.localImagePath,
      decryptedImageBytes: decryptedImageBytes ?? this.decryptedImageBytes,
      isEncrypted: isEncrypted ?? this.isEncrypted,
      status: status ?? this.status,
      senderPhotoUrl: senderPhotoUrl ?? this.senderPhotoUrl,
      deliveredAt: deliveredAt ?? this.deliveredAt,
      readAt: readAt ?? this.readAt,
      readBy: readBy ?? this.readBy,
      isEphemeral: isEphemeral ?? this.isEphemeral,
      ephemeralDuration: ephemeralDuration ?? this.ephemeralDuration,
      ephemeralUntil: ephemeralUntil ?? this.ephemeralUntil,
      recipientKeys: recipientKeys ?? this.recipientKeys,
      senderUid: senderUid ?? this.senderUid,
    );
  }
}
