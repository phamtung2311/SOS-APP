/// Trạng thái vòng đời của một cuộc gọi.
enum CallStatus {
  /// Bên gọi đang đổ chuông — chờ người nhận bắt máy.
  ringing,

  /// Hai bên đã nối máy, đang đàm thoại.
  connected,

  /// Cuộc gọi kết thúc bình thường (ai đó bấm nút kết thúc).
  ended,

  /// Người nhận từ chối / không nghe máy.
  rejected,

  /// Bên kia bận (đang có cuộc gọi khác).
  busy,
}

/// Kiểu cuộc gọi.
enum CallType {
  voice,
  video,
}

DateTime? _parseCallDate(dynamic value) {
  if (value == null) return null;
  if (value is DateTime) return value;
  if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
  if (value is String) return DateTime.tryParse(value);
  return null;
}

/// Một phiên gọi thoại E2EE, đồng bộ realtime qua Backend MySQL + Socket.IO.
class CallSession {
  const CallSession({
    required this.callId,
    required this.callerUid,
    required this.callerName,
    this.callerPhotoUrl,
    required this.receiverUid,
    required this.receiverName,
    this.receiverPhotoUrl,
    this.status = CallStatus.ringing,
    this.type = CallType.voice,
    required this.createdAt,
    this.connectedAt,
    this.endedAt,
    this.isEncrypted = true,
  });

  final String callId;
  final String callerUid;
  final String callerName;
  final String? callerPhotoUrl;
  final String receiverUid;
  final String receiverName;
  final String? receiverPhotoUrl;
  final CallStatus status;
  final CallType type;
  final DateTime createdAt;
  final DateTime? connectedAt;
  final DateTime? endedAt;
  final bool isEncrypted;

  int get connectedSeconds {
    final start = connectedAt;
    if (start == null) return 0;
    final end = endedAt ?? DateTime.now();
    return end.difference(start).inSeconds.clamp(0, 1 << 31);
  }

  String get connectedFormatted {
    final total = connectedSeconds;
    if (total <= 0) return '00:00';
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    if (h > 0) return '$h:${two(m)}:${two(s)}';
    return '${two(m)}:${two(s)}';
  }

  bool get isLive => status == CallStatus.connected;

  bool get isTerminal =>
      status == CallStatus.ended ||
      status == CallStatus.rejected ||
      status == CallStatus.busy;

  Map<String, dynamic> toMap() {
    return <String, dynamic>{
      'callId': callId,
      'callerUid': callerUid,
      'callerName': callerName,
      'callerPhotoUrl': callerPhotoUrl,
      'receiverUid': receiverUid,
      'receiverName': receiverName,
      'receiverPhotoUrl': receiverPhotoUrl,
      'status': status.name,
      'type': type.name,
      'createdAt': createdAt.toIso8601String(),
      'connectedAt': connectedAt?.toIso8601String(),
      'endedAt': endedAt?.toIso8601String(),
      'isEncrypted': isEncrypted,
    };
  }

  factory CallSession.fromJson(Map<String, dynamic> d, {String? callId}) {
    final statusRaw = (d['status'] as String?) ?? CallStatus.ringing.name;
    final typeRaw = (d['type'] as String?) ?? CallType.voice.name;
    return CallSession(
      callId: callId ?? (d['callId'] as String?) ?? '',
      callerUid: (d['callerUid'] as String?) ?? '',
      callerName: (d['callerName'] as String?) ?? '',
      callerPhotoUrl: d['callerPhotoUrl'] as String?,
      receiverUid: (d['receiverUid'] as String?) ?? '',
      receiverName: (d['receiverName'] as String?) ?? '',
      receiverPhotoUrl: d['receiverPhotoUrl'] as String?,
      status: CallStatus.values.firstWhere(
        (s) => s.name == statusRaw,
        orElse: () => CallStatus.ringing,
      ),
      type: CallType.values.firstWhere(
        (t) => t.name == typeRaw,
        orElse: () => CallType.voice,
      ),
      createdAt: _parseCallDate(d['createdAt']) ?? DateTime.now(),
      connectedAt: _parseCallDate(d['connectedAt']),
      endedAt: _parseCallDate(d['endedAt']),
      isEncrypted: (d['isEncrypted'] as bool?) ?? true,
    );
  }

  CallSession copyWith({
    CallStatus? status,
    DateTime? connectedAt,
    DateTime? endedAt,
    bool? isEncrypted,
  }) {
    return CallSession(
      callId: callId,
      callerUid: callerUid,
      callerName: callerName,
      callerPhotoUrl: callerPhotoUrl,
      receiverUid: receiverUid,
      receiverName: receiverName,
      receiverPhotoUrl: receiverPhotoUrl,
      status: status ?? this.status,
      type: type,
      createdAt: createdAt,
      connectedAt: connectedAt ?? this.connectedAt,
      endedAt: endedAt ?? this.endedAt,
      isEncrypted: isEncrypted ?? this.isEncrypted,
    );
  }
}
