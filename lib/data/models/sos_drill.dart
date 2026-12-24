DateTime? _parseDrillDate(dynamic raw) {
  if (raw == null) return null;
  if (raw is DateTime) return raw;
  return DateTime.tryParse(raw.toString());
}

int _intVal(dynamic raw, int fallback) {
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  return int.tryParse('${raw ?? ''}') ?? fallback;
}

String _strVal(dynamic raw) => (raw ?? '').toString().trim();

String? _strOrNull(dynamic raw) {
  final s = _strVal(raw);
  return s.isEmpty ? null : s;
}

class SosDrill {
  const SosDrill({
    required this.drillId,
    required this.familyId,
    required this.initiatedByUid,
    this.initiatedByName,
    this.isDrill = true,
    this.title = '[DIỄN TẬP AN TOÀN] Kiểm tra phản ứng SOS hằng tháng',
    this.createdAt,
  });

  final String drillId;
  final String familyId;
  final String initiatedByUid;
  final String? initiatedByName;
  final bool isDrill;
  final String title;
  final DateTime? createdAt;

  factory SosDrill.fromJson(Map<String, dynamic> json) {
    return SosDrill(
      drillId: _strVal(json['drillId'] ?? json['id']),
      familyId: _strVal(json['familyId']),
      initiatedByUid: _strVal(json['initiatedByUid'] ?? json['initiatedBy']),
      initiatedByName: _strOrNull(json['initiatedByName']),
      isDrill: json['isDrill'] != false,
      title:
          _strOrNull(json['title']) ??
          '[DIỄN TẬP AN TOÀN] Kiểm tra phản ứng SOS hằng tháng',
      createdAt: _parseDrillDate(json['createdAt']),
    );
  }
}

class SosDrillMemberReceipt {
  const SosDrillMemberReceipt({
    required this.uid,
    required this.displayName,
    this.familyRole,
    this.delivered = false,
    this.deliveredAt,
    this.participated = false,
    this.participatedAt,
    this.healthSnapshot,
    this.deviceLabel,
  });

  final String uid;
  final String displayName;
  final String? familyRole;
  final bool delivered;
  final DateTime? deliveredAt;
  final bool participated;
  final DateTime? participatedAt;
  final Map<String, dynamic>? healthSnapshot;
  final String? deviceLabel;

  factory SosDrillMemberReceipt.fromJson(Map<String, dynamic> json) {
    final rawHealth = json['healthSnapshot'];
    return SosDrillMemberReceipt(
      uid: _strVal(json['uid'] ?? json['memberUid']),
      displayName: _strOrNull(json['displayName']) ?? 'Thành viên',
      familyRole: _strOrNull(json['familyRole'] ?? json['role']),
      delivered: json['delivered'] == true,
      deliveredAt: _parseDrillDate(json['deliveredAt']),
      participated: json['participated'] == true,
      participatedAt: _parseDrillDate(json['participatedAt']),
      healthSnapshot: rawHealth is Map
          ? Map<String, dynamic>.from(rawHealth)
          : null,
      deviceLabel: _strOrNull(json['deviceLabel']),
    );
  }
}

class SosDrillCadence {
  const SosDrillCadence({
    this.lastDrillAt,
    this.nextRecommendedAt,
    this.isDue = true,
  });

  final DateTime? lastDrillAt;
  final DateTime? nextRecommendedAt;
  final bool isDue;

  factory SosDrillCadence.fromJson(Map<String, dynamic> json) {
    return SosDrillCadence(
      lastDrillAt: _parseDrillDate(json['lastDrillAt']),
      nextRecommendedAt: _parseDrillDate(json['nextRecommendedAt']),
      isDue: json['isDue'] != false,
    );
  }
}

class SosDrillReport {
  const SosDrillReport({
    required this.drill,
    required this.totalMembers,
    required this.deliveredCount,
    required this.participatedCount,
    required this.notReceivedCount,
    this.notReceivedMembers = const [],
    this.members = const [],
    this.cadence = const SosDrillCadence(),
  });

  final SosDrill drill;
  final int totalMembers;
  final int deliveredCount;
  final int participatedCount;
  final int notReceivedCount;
  final List<SosDrillMemberReceipt> notReceivedMembers;
  final List<SosDrillMemberReceipt> members;
  final SosDrillCadence cadence;

  factory SosDrillReport.fromJson(Map<String, dynamic> json) {
    final rawDrill = json['drill'] is Map
        ? Map<String, dynamic>.from(json['drill'] as Map)
        : const <String, dynamic>{};
    final rawMembers = json['members'];
    final members = rawMembers is List
        ? rawMembers
              .whereType<Map>()
              .map(
                (e) => SosDrillMemberReceipt.fromJson(
                  Map<String, dynamic>.from(e),
                ),
              )
              .toList(growable: false)
        : const <SosDrillMemberReceipt>[];

    final rawNotReceived = json['notReceivedMembers'];
    final notReceived = rawNotReceived is List
        ? rawNotReceived
              .whereType<Map>()
              .map(
                (e) => SosDrillMemberReceipt.fromJson(
                  Map<String, dynamic>.from(e),
                ),
              )
              .toList(growable: false)
        : members.where((m) => !m.delivered).toList(growable: false);

    final rawCadence = json['cadence'] is Map
        ? Map<String, dynamic>.from(json['cadence'] as Map)
        : const <String, dynamic>{};

    return SosDrillReport(
      drill: SosDrill.fromJson(rawDrill),
      totalMembers: _intVal(json['totalMembers'], members.length),
      deliveredCount: _intVal(
        json['deliveredCount'],
        members.where((m) => m.delivered).length,
      ),
      participatedCount: _intVal(
        json['participatedCount'],
        members.where((m) => m.participated).length,
      ),
      notReceivedCount: _intVal(json['notReceivedCount'], notReceived.length),
      notReceivedMembers: notReceived,
      members: members,
      cadence: SosDrillCadence.fromJson(rawCadence),
    );
  }
}
