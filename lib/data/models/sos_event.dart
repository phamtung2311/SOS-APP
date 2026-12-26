/// Trạng thái của một sự kiện SOS.
enum SosStatus {
  /// Cảnh báo đang hoạt động — người dùng chưa xác nhận an toàn.
  active,

  /// Người dùng đã bấm "TÔI ĐÃ AN TOÀN" — sự kiện kết thúc.
  resolved,
}

/// Tên chuỗi tương ứng với [SosStatus], dùng khi đóng gói payload.
extension SosStatusX on SosStatus {
  String get wireName => switch (this) {
    SosStatus.active => 'ACTIVE',
    SosStatus.resolved => 'RESOLVED',
  };

  static SosStatus fromWireName(String value) {
    return switch (value.toUpperCase()) {
      'ACTIVE' => SosStatus.active,
      'RESOLVED' => SosStatus.resolved,
      _ => SosStatus.active,
    };
  }
}

/// Mô tả một sự kiện SOS khẩn cấp do người dùng kích hoạt.
///
/// Payload được đóng gói dạng JSON rồi mã hóa AES-256-GCM trước khi gửi —
/// tọa độ gốc **không bao giờ** xuất hiện dạng plaintext trên đường truyền.
class SosEvent {
  const SosEvent({
    required this.sosId,
    required this.senderName,
    this.senderUid,
    this.triggerSource,
    required this.lat,
    required this.lng,
    required this.isMocked,
    this.batteryLevel,
    required this.timestamp,
    this.status = SosStatus.active,
    this.resolvedAt,
    this.hasAudio = false,
    this.audioDurationSec,
    this.audioMimeType,
  });

  /// Mã định danh sự kiện SOS.
  final String sosId;

  /// Tên người gửi (chủ thiết bị).
  final String senderName;

  /// UID đã được xác thực của người gửi (không suy đoán theo tên hiển thị).
  final String? senderUid;

  /// Nguồn kích hoạt SOS (vd: `manual`, `dead_man_switch`, `duress_pin`...).
  /// Có thể null với dữ liệu cũ để tương thích ngược.
  final String? triggerSource;

  /// Vĩ độ lúc kích hoạt.
  final double lat;

  /// Kinh độ lúc kích hoạt.
  final double lng;

  /// Vị trí có bị phát hiện là GPS giả mạo hay không.
  final bool isMocked;

  /// Mức pin (0–100) tại thời điểm kích hoạt (null nếu không khả dụng).
  final int? batteryLevel;

  /// Thời điểm kích hoạt sự kiện.
  final DateTime timestamp;

  /// Trạng thái hiện tại của sự kiện.
  final SosStatus status;

  /// Thời điểm người dùng xác nhận an toàn (chỉ có khi [status] là resolved).
  final DateTime? resolvedAt;

  /// Sự kiện SOS có đính kèm đoạn ghi âm khẩn cấp đã mã hóa E2EE hay không.
  final bool hasAudio;

  /// Thời lượng đoạn ghi âm (giây), mặc định tối đa 15 giây.
  final int? audioDurationSec;

  /// Định dạng âm thanh (ví dụ `audio/mp4`).
  final String? audioMimeType;

  bool get isActive => status == SosStatus.active;
  bool get isResolved => status == SosStatus.resolved;

  String get normalizedTriggerSource =>
      (triggerSource ?? '').trim().toLowerCase();

  /// SOS tự động do quá hạn Hẹn giờ Check-in (Dead Man's Switch).
  bool get isAutomaticCheckInSos =>
      normalizedTriggerSource == 'dead_man_switch';

  /// SOS ngầm kích hoạt bằng Duress PIN (tuyệt đối không gộp với Check-in quá hạn).
  bool get isDuressPinSos => normalizedTriggerSource == 'duress_pin';

  /// Tọa độ GPS hợp lệ (không phải 0,0 và nằm trong phạm vi vĩ độ/kinh độ).
  bool get hasValidLocation =>
      lat.isFinite &&
      lng.isFinite &&
      (lat != 0 || lng != 0) &&
      lat.abs() <= 90 &&
      lng.abs() <= 180;

  /// Đóng gói sự kiện thành payload JSON để mã hóa.
  ///
  /// Khóa: `sosId`, `senderName`, `lat`, `lng`, `isMocked`, `batteryLevel` (tùy chọn),
  /// `timestamp`, `status`, `hasAudio`, `audioDurationSec`, `audioMimeType`.
  Map<String, dynamic> toJson() => {
    'sosId': sosId,
    'senderName': senderName,
    if (senderUid != null && senderUid!.trim().isNotEmpty)
      'senderUid': senderUid,
    if (triggerSource != null && triggerSource!.trim().isNotEmpty)
      'triggerSource': triggerSource!.trim(),
    'lat': lat,
    'lng': lng,
    'isMocked': isMocked,
    if (batteryLevel != null) 'batteryLevel': batteryLevel,
    'timestamp': timestamp.millisecondsSinceEpoch,
    'status': status.wireName,
    if (resolvedAt != null) 'resolvedAt': resolvedAt!.millisecondsSinceEpoch,
    if (hasAudio) 'hasAudio': true,
    if (audioDurationSec != null) 'audioDurationSec': audioDurationSec,
    if (audioMimeType != null) 'audioMimeType': audioMimeType,
  };

  static DateTime _parseTimestamp(dynamic raw, {DateTime? fallback}) {
    if (raw is num) {
      return DateTime.fromMillisecondsSinceEpoch(raw.toInt());
    }
    if (raw is String && raw.trim().isNotEmpty) {
      final asInt = int.tryParse(raw.trim());
      if (asInt != null) {
        return DateTime.fromMillisecondsSinceEpoch(asInt);
      }
      final parsed = DateTime.tryParse(raw.trim());
      if (parsed != null) return parsed;
    }
    return fallback ?? DateTime.fromMillisecondsSinceEpoch(0);
  }

  factory SosEvent.fromJson(Map<String, dynamic> json) {
    final rawUid = (json['senderUid'] as String?)?.trim();
    final rawSource = (json['triggerSource'] ?? json['trigger_source'])
        ?.toString()
        .trim();
    return SosEvent(
      sosId: json['sosId'] as String? ?? '',
      senderName: json['senderName'] as String? ?? '',
      senderUid: (rawUid != null && rawUid.isNotEmpty) ? rawUid : null,
      triggerSource: (rawSource != null && rawSource.isNotEmpty)
          ? rawSource
          : null,
      lat: (json['lat'] as num?)?.toDouble() ?? 0.0,
      lng: (json['lng'] as num?)?.toDouble() ?? 0.0,
      isMocked: json['isMocked'] as bool? ?? false,
      batteryLevel: (json['batteryLevel'] as num?)?.toInt(),
      timestamp: _parseTimestamp(json['timestamp']),
      status: SosStatusX.fromWireName(json['status'] as String? ?? 'ACTIVE'),
      resolvedAt: json['resolvedAt'] == null
          ? null
          : _parseTimestamp(json['resolvedAt']),
      hasAudio: json['hasAudio'] as bool? ?? false,
      audioDurationSec: (json['audioDurationSec'] as num?)?.toInt(),
      audioMimeType: json['audioMimeType'] as String?,
    );
  }

  /// Chuyển sự kiện sang trạng thái `RESOLVED` (người dùng đã an toàn).
  ///
  /// Trả về bản sao mới; trạng thái cũ không bị thay đổi.
  SosEvent resolve({DateTime? at}) {
    final resolvedTime = at ?? DateTime.now();
    return copyWith(status: SosStatus.resolved, resolvedAt: resolvedTime);
  }

  SosEvent copyWith({
    String? sosId,
    String? senderName,
    String? senderUid,
    String? triggerSource,
    double? lat,
    double? lng,
    bool? isMocked,
    int? batteryLevel,
    DateTime? timestamp,
    SosStatus? status,
    DateTime? resolvedAt,
    bool? hasAudio,
    int? audioDurationSec,
    String? audioMimeType,
  }) {
    return SosEvent(
      sosId: sosId ?? this.sosId,
      senderName: senderName ?? this.senderName,
      senderUid: senderUid ?? this.senderUid,
      triggerSource: triggerSource ?? this.triggerSource,
      lat: lat ?? this.lat,
      lng: lng ?? this.lng,
      isMocked: isMocked ?? this.isMocked,
      batteryLevel: batteryLevel ?? this.batteryLevel,
      timestamp: timestamp ?? this.timestamp,
      status: status ?? this.status,
      resolvedAt: resolvedAt ?? this.resolvedAt,
      hasAudio: hasAudio ?? this.hasAudio,
      audioDurationSec: audioDurationSec ?? this.audioDurationSec,
      audioMimeType: audioMimeType ?? this.audioMimeType,
    );
  }

  @override
  String toString() => 'SosEvent($sosId, $senderName, ${status.wireName})';
}
