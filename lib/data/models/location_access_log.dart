DateTime? _parseAccessDate(dynamic raw) {
  if (raw == null) return null;
  if (raw is DateTime) return raw;
  return DateTime.tryParse(raw.toString());
}

String _str(dynamic raw) => (raw ?? '').toString().trim();

String? _strOrNull(dynamic raw) {
  final s = _str(raw);
  return s.isEmpty ? null : s;
}

/// Bản ghi minh bạch ai đã xem vị trí của người dùng (R4.7).
class LocationAccessLog {
  const LocationAccessLog({
    required this.logId,
    this.familyId,
    required this.viewerUid,
    required this.viewerName,
    this.viewerRelation,
    this.viewerRole,
    this.viewerPhotoUrl,
    required this.accessType,
    this.createdAt,
  });

  final String logId;
  final String? familyId;
  final String viewerUid;
  final String viewerName;
  final String? viewerRelation;
  final String? viewerRole;
  final String? viewerPhotoUrl;
  final String accessType; // map_view | sos_view | journey_view | safe_zone_check
  final DateTime? createdAt;

  String get accessTypeLabel => switch (accessType) {
    'map_view' => 'Xem vị trí trên bản đồ',
    'sos_view' => 'Xem vị trí SOS',
    'journey_view' => 'Xem hành trình',
    'safe_zone_check' => 'Kiểm tra vùng an toàn',
    _ => 'Xem vị trí',
  };

  factory LocationAccessLog.fromJson(Map<String, dynamic> json) {
    return LocationAccessLog(
      logId: _str(json['logId'] ?? json['id']),
      familyId: _strOrNull(json['familyId'] ?? json['family_id']),
      viewerUid: _str(json['viewerUid'] ?? json['viewer_uid']),
      viewerName:
          _strOrNull(json['viewerName'] ?? json['viewer_name']) ?? 'Thành viên',
      viewerRelation: _strOrNull(
        json['viewerRelation'] ?? json['viewer_relation'],
      ),
      viewerRole: _strOrNull(json['viewerRole'] ?? json['viewer_role']),
      viewerPhotoUrl: _strOrNull(
        json['viewerPhotoUrl'] ?? json['viewer_photo_url'],
      ),
      accessType: _strOrNull(json['accessType'] ?? json['access_type']) ??
          'map_view',
      createdAt: _parseAccessDate(json['createdAt'] ?? json['created_at']),
    );
  }
}
