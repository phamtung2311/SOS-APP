enum CircleRole { owner, member }

DateTime? _parseCircleDate(dynamic value) {
  if (value == null) return null;
  if (value is DateTime) return value;
  if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
  if (value is String) return DateTime.tryParse(value);
  return null;
}

/// Một thành viên trong vòng tròn gia đình.
class CircleMember {
  const CircleMember({
    required this.userId,
    required this.displayName,
    this.role = CircleRole.member,
    this.canSeeLocation = true,
    this.relation = 'Người thân',
    this.isGuardian = false,
    this.alertEnabled = true,
    this.joinedAt,
  });

  final String userId;
  final String displayName;
  final CircleRole role;
  final bool canSeeLocation;
  final String relation;
  final bool isGuardian;
  final bool alertEnabled;
  final DateTime? joinedAt;

  factory CircleMember.fromJson(Map<String, dynamic> json) => CircleMember(
    userId: json['userId'] as String,
    displayName: json['displayName'] as String? ?? 'Người dùng',
    role: _roleFromName(json['role'] as String?),
    canSeeLocation: json['canSeeLocation'] as bool? ?? true,
    relation: json['relation'] as String? ?? 'Người thân',
    isGuardian: json['isGuardian'] as bool? ?? false,
    alertEnabled: json['alertEnabled'] as bool? ?? true,
    joinedAt: _parseCircleDate(json['joinedAt']),
  );

  /// Parse role an toàn — trả về [CircleRole.member] nếu dữ liệu lạ.
  static CircleRole _roleFromName(String? name) => switch (name) {
    'owner' => CircleRole.owner,
    'member' => CircleRole.member,
    _ => CircleRole.member,
  };

  Map<String, dynamic> toJson() => <String, dynamic>{
    'userId': userId,
    'displayName': displayName,
    'role': role.name,
    'canSeeLocation': canSeeLocation,
    'relation': relation,
    'isGuardian': isGuardian,
    'alertEnabled': alertEnabled,
    'joinedAt': joinedAt?.toIso8601String(),
  };
}

/// Vòng tròn gia đình — nhóm các thành viên cùng chia sẻ vị trí/SOS.
class FamilyCircle {
  const FamilyCircle({
    required this.circleId,
    required this.name,
    required this.members,
    this.ownedBy,
    this.createdAt,
  });

  final String circleId;
  final String name;
  final List<CircleMember> members;
  final String? ownedBy;
  final DateTime? createdAt;

  String get publicId => 'circles/$circleId';

  factory FamilyCircle.fromJson(Map<String, dynamic> d, {String? circleId}) {
    final rawMembers = d['members'] as List<dynamic>? ?? const <dynamic>[];
    final members = rawMembers
        .whereType<Map<String, dynamic>>()
        .map(CircleMember.fromJson)
        .toList();
    return FamilyCircle(
      circleId: circleId ?? (d['circleId'] as String? ?? ''),
      name: d['name'] as String? ?? 'Vòng tròn gia đình',
      members: members,
      ownedBy: d['ownedBy'] as String?,
      createdAt: _parseCircleDate(d['createdAt']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'circleId': circleId,
    'name': name,
    'members': members.map((m) => m.toJson()).toList(),
    'ownedBy': ownedBy,
    if (createdAt != null) 'createdAt': createdAt!.toIso8601String(),
  };

  bool containsUser(String userId) => members.any((m) => m.userId == userId);

  CircleMember? memberById(String userId) {
    for (final m in members) {
      if (m.userId == userId) return m;
    }
    return null;
  }
}
