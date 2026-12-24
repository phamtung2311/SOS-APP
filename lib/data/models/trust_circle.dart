DateTime? _parseTrustDate(dynamic raw) {
  if (raw == null) return null;
  if (raw is DateTime) return raw;
  return DateTime.tryParse(raw.toString());
}

int _parseInt(dynamic raw, int fallback) {
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  return int.tryParse('${raw ?? ''}') ?? fallback;
}

String _str(dynamic raw) => (raw ?? '').toString().trim();

String? _strOrNull(dynamic raw) {
  final s = _str(raw);
  return s.isEmpty ? null : s;
}

/// Liên hệ trong Vòng tin cậy ngoài gia đình (chỉ được xem vị trí khi có SOS khẩn cấp).
class TrustCircleContact {
  const TrustCircleContact({
    required this.contactId,
    required this.ownerUid,
    this.familyId,
    required this.trustedUid,
    required this.contactName,
    this.relationshipLabel = 'Hàng xóm',
    this.status = 'pending',
    this.defaultTtlMinutes = 120,
    this.trustedPublicKey,
    this.ownerPublicKey,
    this.ownerName,
    this.trustedEmail,
    this.createdAt,
  });

  final String contactId;
  final String ownerUid;
  final String? familyId;
  final String trustedUid;
  final String contactName;
  final String relationshipLabel;
  final String status; // pending | active | revoked
  final int defaultTtlMinutes;
  final String? trustedPublicKey;
  final String? ownerPublicKey;
  final String? ownerName;
  final String? trustedEmail;
  final DateTime? createdAt;

  bool get isPending => status == 'pending';
  bool get isActive => status == 'active';
  bool get isRevoked => status == 'revoked';

  String get statusLabel => switch (status) {
    'active' => 'Đang tin cậy',
    'revoked' => 'Đã thu hồi',
    _ => 'Chờ đồng ý',
  };

  factory TrustCircleContact.fromJson(Map<String, dynamic> json) {
    return TrustCircleContact(
      contactId: _str(json['contactId'] ?? json['id']),
      ownerUid: _str(json['ownerUid'] ?? json['owner_uid']),
      familyId: _strOrNull(json['familyId'] ?? json['family_id']),
      trustedUid: _str(json['trustedUid'] ?? json['trusted_uid']),
      contactName:
          _strOrNull(json['contactName'] ?? json['contact_name']) ??
          'Người tin cậy',
      relationshipLabel:
          _strOrNull(json['relationshipLabel'] ?? json['relationship_label']) ??
          'Hàng xóm',
      status: _strOrNull(json['status']) ?? 'pending',
      defaultTtlMinutes: _parseInt(
        json['defaultTtlMinutes'] ?? json['default_ttl_minutes'],
        120,
      ),
      trustedPublicKey: _strOrNull(
        json['trustedPublicKey'] ?? json['trusted_public_key'],
      ),
      ownerPublicKey: _strOrNull(
        json['ownerPublicKey'] ?? json['owner_public_key'],
      ),
      ownerName: _strOrNull(json['ownerName'] ?? json['owner_name']),
      trustedEmail: _strOrNull(json['trustedEmail'] ?? json['trusted_email']),
      createdAt: _parseTrustDate(json['createdAt'] ?? json['created_at']),
    );
  }

  TrustCircleContact copyWith({
    String? status,
    int? defaultTtlMinutes,
    String? trustedPublicKey,
    String? ownerPublicKey,
  }) => TrustCircleContact(
    contactId: contactId,
    ownerUid: ownerUid,
    familyId: familyId,
    trustedUid: trustedUid,
    contactName: contactName,
    relationshipLabel: relationshipLabel,
    status: status ?? this.status,
    defaultTtlMinutes: defaultTtlMinutes ?? this.defaultTtlMinutes,
    trustedPublicKey: trustedPublicKey ?? this.trustedPublicKey,
    ownerPublicKey: ownerPublicKey ?? this.ownerPublicKey,
    ownerName: ownerName,
    trustedEmail: trustedEmail,
    createdAt: createdAt,
  );
}

/// Quyền truy cập vị trí SOS tự hết hạn cho liên hệ Vòng tin cậy (R4.5).
class TrustCircleSosGrant {
  const TrustCircleSosGrant({
    required this.grantId,
    required this.contactId,
    required this.sosId,
    required this.ownerUid,
    required this.trustedUid,
    required this.ownerName,
    this.relationshipLabel,
    this.ownerPublicKey,
    this.encryptedSosKey,
    this.encryptedLocation,
    this.encryptedEvent,
    this.status = 'active',
    this.expiresAt,
    this.createdAt,
  });

  final String grantId;
  final String contactId;
  final String sosId;
  final String ownerUid;
  final String trustedUid;
  final String ownerName;
  final String? relationshipLabel;
  final String? ownerPublicKey;
  final String? encryptedSosKey;
  final String? encryptedLocation;
  final String? encryptedEvent;
  final String status; // active | expired | revoked
  final DateTime? expiresAt;
  final DateTime? createdAt;

  bool get isActive => isActiveAt(DateTime.now());

  bool isActiveAt(DateTime now) {
    if (status != 'active') return false;
    if (expiresAt == null) return true;
    return expiresAt!.isAfter(now);
  }

  Duration remainingAt(DateTime now) {
    if (!isActiveAt(now) || expiresAt == null) return Duration.zero;
    final diff = expiresAt!.difference(now);
    return diff.isNegative ? Duration.zero : diff;
  }

  factory TrustCircleSosGrant.fromJson(Map<String, dynamic> json) {
    final sosMap = json['sosEvent'] is Map
        ? Map<String, dynamic>.from(json['sosEvent'] as Map)
        : const <String, dynamic>{};
    return TrustCircleSosGrant(
      grantId: _str(json['grantId'] ?? json['id']),
      contactId: _str(json['contactId'] ?? json['contact_id']),
      sosId: _str(json['sosId'] ?? json['sos_id'] ?? sosMap['sosId']),
      ownerUid: _str(
        json['ownerUid'] ?? json['owner_uid'] ?? sosMap['senderUid'],
      ),
      trustedUid: _str(json['trustedUid'] ?? json['trusted_uid']),
      ownerName:
          _strOrNull(
            json['ownerName'] ?? json['owner_name'] ?? sosMap['senderName'],
          ) ??
          'Người dùng SOS',
      relationshipLabel: _strOrNull(
        json['relationshipLabel'] ?? json['relationship_label'],
      ),
      ownerPublicKey: _strOrNull(
        json['ownerPublicKey'] ?? json['owner_public_key'],
      ),
      encryptedSosKey: _strOrNull(
        json['encryptedSosKey'] ?? json['encrypted_sos_key'],
      ),
      encryptedLocation: _strOrNull(
        json['encryptedLocation'] ??
            json['encrypted_location'] ??
            sosMap['encryptedLocation'],
      ),
      encryptedEvent: _strOrNull(
        json['encryptedEvent'] ??
            json['encrypted_event'] ??
            sosMap['encryptedEvent'],
      ),
      status: _strOrNull(json['status']) ?? 'active',
      expiresAt: _parseTrustDate(json['expiresAt'] ?? json['expires_at']),
      createdAt: _parseTrustDate(json['createdAt'] ?? json['created_at']),
    );
  }
}
