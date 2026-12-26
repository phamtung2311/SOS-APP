/// Mô hình Gia đình (SOS quản lý gia đình): gia đình, thành viên theo vai
/// trò Phụ huynh/Con, cảnh báo gửi phụ huynh/nhóm và việc nhà.
///
/// Khớp hợp đồng API backend `/api/families...` (tên trường giữ nguyên):
/// family {id,name,myRole,members:[{uid,displayName,email,photoUrl,
/// role:'parent'|'child',relation}]}, alert {id,familyId,childUid,type,
/// title,body,metadata,createdAt,readBy}, task {id,familyId,createdBy,
/// assigneeUid,title,description,remindAt,dueAt,repeat,status,doneAt,
/// confirmedAt}.
library;

DateTime? _parseDate(dynamic raw) {
  if (raw == null) return null;
  if (raw is DateTime) return raw;
  if (raw is int) return DateTime.fromMillisecondsSinceEpoch(raw);
  return DateTime.tryParse(raw.toString());
}

String _str(dynamic raw) => (raw ?? '').toString().trim();

String? _strOrNull(dynamic raw) {
  final v = _str(raw);
  return v.isEmpty ? null : v;
}

/// Vai trò trong gia đình: 'parent' (Phụ huynh) hoặc 'child' (Con).
abstract final class FamilyRole {
  static const String parent = 'parent';
  static const String child = 'child';
  static const String elder = 'elder';

  static String? normalize(dynamic raw) {
    final v = _str(raw).toLowerCase();
    // Backend V2: DB role head/parent/guardian đều là phụ huynh ở API.
    if (v == parent || v == 'phụ huynh' || v == 'guardian' || v == 'head') {
      return parent;
    }
    if (v == elder ||
        v == 'ông/bà' ||
        v == 'ông bà' ||
        v == 'ong/ba' ||
        v == 'ong ba') {
      return elder;
    }
    if (v == child || v == 'con') return child;
    if (v == 'member') return child;
    return null;
  }

  static String label(String? role) => switch (normalize(role)) {
    parent => 'Phụ huynh',
    elder => 'Ông/Bà',
    child => 'Con',
    _ => 'Thành viên',
  };
}

/// Nhóm tuổi do server xác định từ ngày sinh lưu trong hồ sơ tài khoản (Giai đoạn 1/3).
/// Flutter chỉ đọc kết quả từ server, không tự tính quyền dựa vào đồng hồ thiết bị.
enum AgeGroup {
  /// Dưới 16 tuổi.
  supervised,

  /// Từ đủ 16 đến dưới 18 tuổi.
  flexible,

  /// Từ đủ 18 tuổi trở lên.
  independent,

  /// Chưa có ngày sinh hợp lệ.
  unknown;

  static AgeGroup fromJson(dynamic raw) => switch (_str(raw).toLowerCase()) {
    'supervised' => AgeGroup.supervised,
    'flexible' => AgeGroup.flexible,
    'independent' => AgeGroup.independent,
    _ => AgeGroup.unknown,
  };

  String toJson() => name;

  String get label => switch (this) {
    AgeGroup.supervised => 'Dưới 16 tuổi',
    AgeGroup.flexible => '16–17 tuổi',
    AgeGroup.independent => 'Từ đủ 18 tuổi',
    AgeGroup.unknown => 'Chưa xác định độ tuổi',
  };
}

/// Chế độ giám hộ hiệu lực do Policy Service phía server quyết định.
enum SupervisionMode {
  supervised,
  flexible,
  independent,
  unknown,
  elderSupport;

  static SupervisionMode fromJson(dynamic raw) =>
      switch (_str(raw).toLowerCase()) {
        'supervised' => SupervisionMode.supervised,
        'flexible' => SupervisionMode.flexible,
        'independent' => SupervisionMode.independent,
        'elder_support' || 'eldersupport' => SupervisionMode.elderSupport,
        _ => SupervisionMode.unknown,
      };

  String toJson() => switch (this) {
    SupervisionMode.elderSupport => 'elder_support',
    _ => name,
  };
}

/// Trạng thái xác nhận ngày sinh trên hồ sơ tài khoản (phân biệt tự khai và đã xác nhận).
enum BirthDateVerificationStatus {
  unset,
  selfDeclared,
  guardianConfirmed;

  static BirthDateVerificationStatus fromJson(dynamic raw) =>
      switch (_str(raw).toLowerCase()) {
        'self_declared' || 'selfdeclared' =>
          BirthDateVerificationStatus.selfDeclared,
        'guardian_confirmed' || 'guardianconfirmed' =>
          BirthDateVerificationStatus.guardianConfirmed,
        _ => BirthDateVerificationStatus.unset,
      };

  String toJson() => switch (this) {
    BirthDateVerificationStatus.selfDeclared => 'self_declared',
    BirthDateVerificationStatus.guardianConfirmed => 'guardian_confirmed',
    BirthDateVerificationStatus.unset => 'unset',
  };
}

/// Chính sách quyền riêng tư vị trí & giám hộ của thành viên do server tính toán.
/// Tương thích ngược an toàn khi parse phản hồi cũ chưa có trường `guardianPolicy`.
class MemberGuardianPolicy {
  const MemberGuardianPolicy({
    this.ageGroup = AgeGroup.unknown,
    this.supervisionMode = SupervisionMode.unknown,
    this.birthDateStatus = BirthDateVerificationStatus.unset,
    this.isBirthDateConfirmed = false,
    this.hasConfirmedGuardian = false,
    this.guardianUid,
    this.effectiveGuardianLocked = false,
    this.canManageOwnLocationSharing = true,
    this.requiresGuardianApprovalForRoutinePause = false,
    this.notifyGuardianOnRoutinePause = false,
    this.treatApprovedPauseAsSignalLoss = false,
    this.canPauseForPersonalSafety = true,
    this.canUseEmergencyOnlySharing = false,
    this.emergencyOnlySharing = false,
    this.canSendSos = true,
  });

  final AgeGroup ageGroup;
  final SupervisionMode supervisionMode;
  final BirthDateVerificationStatus birthDateStatus;
  final bool isBirthDateConfirmed;
  final bool hasConfirmedGuardian;
  final String? guardianUid;
  final bool effectiveGuardianLocked;
  final bool canManageOwnLocationSharing;
  final bool requiresGuardianApprovalForRoutinePause;
  final bool notifyGuardianOnRoutinePause;
  final bool treatApprovedPauseAsSignalLoss;
  final bool canPauseForPersonalSafety;
  final bool canUseEmergencyOnlySharing;
  final bool emergencyOnlySharing;

  /// Mọi nhóm tuổi luôn có quyền phát tín hiệu khẩn cấp SOS.
  final bool canSendSos;

  factory MemberGuardianPolicy.legacyFallback({
    String? role,
    String? guardianUid,
    String? guardianStatus,
    bool guardianLocked = false,
    bool emergencyOnlySharing = false,
    AgeGroup ageGroup = AgeGroup.unknown,
  }) {
    final normRole = FamilyRole.normalize(role);
    final accepted =
        guardianUid != null &&
        guardianUid.isNotEmpty &&
        (guardianStatus == 'accepted' ||
            guardianStatus == 'active' ||
            guardianLocked);
    if (normRole == FamilyRole.parent) {
      return MemberGuardianPolicy(
        ageGroup: ageGroup,
        supervisionMode: SupervisionMode.independent,
        canManageOwnLocationSharing: true,
        requiresGuardianApprovalForRoutinePause: false,
        canUseEmergencyOnlySharing: true,
        emergencyOnlySharing: emergencyOnlySharing,
        canSendSos: true,
      );
    }
    if (normRole == FamilyRole.elder) {
      final locked = accepted && guardianLocked;
      return MemberGuardianPolicy(
        ageGroup: ageGroup,
        supervisionMode: SupervisionMode.elderSupport,
        hasConfirmedGuardian: accepted,
        guardianUid: accepted ? guardianUid : null,
        effectiveGuardianLocked: locked,
        canManageOwnLocationSharing: !locked,
        requiresGuardianApprovalForRoutinePause: locked,
        notifyGuardianOnRoutinePause: accepted,
        canUseEmergencyOnlySharing: !locked,
        emergencyOnlySharing: !locked && emergencyOnlySharing,
        canSendSos: true,
      );
    }
    final locked = accepted && guardianLocked;
    return MemberGuardianPolicy(
      ageGroup: ageGroup,
      supervisionMode: SupervisionMode.unknown,
      hasConfirmedGuardian: accepted,
      guardianUid: accepted ? guardianUid : null,
      effectiveGuardianLocked: locked,
      canManageOwnLocationSharing: !locked,
      requiresGuardianApprovalForRoutinePause: locked,
      notifyGuardianOnRoutinePause: accepted,
      canUseEmergencyOnlySharing: false,
      emergencyOnlySharing: false,
      canSendSos: true,
    );
  }

  factory MemberGuardianPolicy.fromJson(
    Map<String, dynamic> json, {
    AgeGroup? fallbackAgeGroup,
  }) {
    final ageGroup = json['ageGroup'] != null
        ? AgeGroup.fromJson(json['ageGroup'])
        : (fallbackAgeGroup ?? AgeGroup.unknown);
    final locked = json['effectiveGuardianLocked'] == true;
    return MemberGuardianPolicy(
      ageGroup: ageGroup,
      supervisionMode: SupervisionMode.fromJson(json['supervisionMode']),
      birthDateStatus: BirthDateVerificationStatus.fromJson(
        json['birthDateStatus'],
      ),
      isBirthDateConfirmed: json['isBirthDateConfirmed'] == true,
      hasConfirmedGuardian: json['hasConfirmedGuardian'] == true,
      guardianUid: _strOrNull(json['guardianUid']),
      effectiveGuardianLocked: locked,
      canManageOwnLocationSharing: json['canManageOwnLocationSharing'] is bool
          ? json['canManageOwnLocationSharing'] as bool
          : !locked,
      requiresGuardianApprovalForRoutinePause:
          json['requiresGuardianApprovalForRoutinePause'] == true,
      notifyGuardianOnRoutinePause:
          json['notifyGuardianOnRoutinePause'] == true,
      treatApprovedPauseAsSignalLoss:
          json['treatApprovedPauseAsSignalLoss'] == true,
      canPauseForPersonalSafety: json['canPauseForPersonalSafety'] != false,
      canUseEmergencyOnlySharing: json['canUseEmergencyOnlySharing'] == true,
      emergencyOnlySharing: json['emergencyOnlySharing'] == true,
      // Nguyên tắc bất biến: SOS luôn khả dụng ở mọi nhóm tuổi.
      canSendSos: json['canSendSos'] != false,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'ageGroup': ageGroup.toJson(),
    'supervisionMode': supervisionMode.toJson(),
    'birthDateStatus': birthDateStatus.toJson(),
    'isBirthDateConfirmed': isBirthDateConfirmed,
    'hasConfirmedGuardian': hasConfirmedGuardian,
    'guardianUid': guardianUid,
    'effectiveGuardianLocked': effectiveGuardianLocked,
    'canManageOwnLocationSharing': canManageOwnLocationSharing,
    'requiresGuardianApprovalForRoutinePause':
        requiresGuardianApprovalForRoutinePause,
    'notifyGuardianOnRoutinePause': notifyGuardianOnRoutinePause,
    'treatApprovedPauseAsSignalLoss': treatApprovedPauseAsSignalLoss,
    'canPauseForPersonalSafety': canPauseForPersonalSafety,
    'canUseEmergencyOnlySharing': canUseEmergencyOnlySharing,
    'emergencyOnlySharing': emergencyOnlySharing,
    'canSendSos': canSendSos,
  };
}

class FamilyMember {
  const FamilyMember({
    required this.uid,
    required this.displayName,
    this.email,
    this.photoUrl,
    this.role,
    this.relation,
    this.signalThresholdMinutes,
    this.dbRole,
    this.guardianUid,
    this.guardianStatus = 'none',
    this.guardianLocked = false,
    this.canViewLocation = true,
    this.emergencyOnlySharing = false,
    this.isGhost = false,
    this.ghostUntil,
    this.signalLostSince,
    this.ageGroup = AgeGroup.unknown,
    this.guardianPolicy,
    this.locationPaused = false,
    this.pauseUntil,
    this.hideEmergencyPosition = false,
  });

  final bool locationPaused;
  final DateTime? pauseUntil;
  final bool hideEmergencyPosition;
  final String uid;
  final String displayName;
  final String? email;
  final String? photoUrl;

  /// 'parent' | 'child' | 'elder' (null nếu backend chưa trả).
  final String? role;

  /// Quan hệ hiển thị, vd Bố/Mẹ/Con trai (chỉ phục vụ xưng hô, không quyết định quyền).
  final String? relation;

  /// Ngưỡng mất tín hiệu định vị (phút); 0 = tắt cảnh báo, mặc định 30.
  final int? signalThresholdMinutes;

  /// Vai trò chi tiết trong DB: head/parent/guardian/child/elder/member.
  final String? dbRole;
  final String? guardianUid;
  final String guardianStatus;

  /// Con bị khóa giám hộ hiệu lực theo chính sách server.
  final bool guardianLocked;
  final bool canViewLocation;
  final bool emergencyOnlySharing;
  final bool isGhost;
  final DateTime? ghostUntil;
  final DateTime? signalLostSince;

  /// Nhóm tuổi và chính sách giám hộ được tính toán phía server.
  final AgeGroup ageGroup;
  final MemberGuardianPolicy? guardianPolicy;

  MemberGuardianPolicy get effectiveGuardianPolicy =>
      guardianPolicy ??
      MemberGuardianPolicy.legacyFallback(
        role: role,
        guardianUid: guardianUid,
        guardianStatus: guardianStatus,
        guardianLocked: guardianLocked,
        emergencyOnlySharing: emergencyOnlySharing,
        ageGroup: ageGroup,
      );

  bool get isHead => dbRole == 'head';

  bool get isParent => FamilyRole.normalize(role) == FamilyRole.parent;
  bool get isChild => FamilyRole.normalize(role) == FamilyRole.child;
  bool get isElder => FamilyRole.normalize(role) == FamilyRole.elder;
  bool get isMonitoredRole => isChild || isElder;
  String get roleLabel => FamilyRole.label(role);

  /// Nhãn phụ: ưu tiên quan hệ cụ thể, kèm vai trò nếu khác nhau.
  String get subtitle {
    final rel = _strOrNull(relation);
    if (rel == null) return roleLabel;
    if (rel == roleLabel) return rel;
    return '$rel · $roleLabel';
  }

  String get initial => displayName.trim().isNotEmpty
      ? displayName.trim().substring(0, 1).toUpperCase()
      : '?';

  factory FamilyMember.fromJson(Map<String, dynamic> json) {
    final threshold =
        json['signalThresholdMinutes'] ?? json['thresholdMinutes'];
    final rawPolicy = json['guardianPolicy'];
    final parsedAgeGroup = AgeGroup.fromJson(
      json['ageGroup'] ?? (rawPolicy is Map ? rawPolicy['ageGroup'] : null),
    );
    final parsedPolicy = rawPolicy is Map
        ? MemberGuardianPolicy.fromJson(
            Map<String, dynamic>.from(rawPolicy),
            fallbackAgeGroup: parsedAgeGroup,
          )
        : null;
    final effectiveLocked = parsedPolicy != null
        ? parsedPolicy.effectiveGuardianLocked
        : json['guardianLocked'] == true;
    return FamilyMember(
      uid: _str(json['uid'] ?? json['id']),
      displayName:
          _strOrNull(json['displayName'] ?? json['name']) ?? 'Người thân',
      email: _strOrNull(json['email']),
      photoUrl: _strOrNull(json['photoUrl']),
      role: FamilyRole.normalize(json['role']),
      relation: _strOrNull(json['relation']),
      signalThresholdMinutes: threshold is num
          ? threshold.toInt()
          : int.tryParse('$threshold'),
      dbRole: _strOrNull(json['dbRole']),
      guardianUid: _strOrNull(json['guardianUid']),
      guardianStatus: _strOrNull(json['guardianStatus']) ?? 'none',
      guardianLocked: effectiveLocked,
      canViewLocation: json['canViewLocation'] != false,
      emergencyOnlySharing:
          parsedPolicy?.emergencyOnlySharing ??
          (json['emergencyOnlySharing'] == true),
      isGhost: json['isGhost'] == true,
      ghostUntil: _parseDate(json['ghostUntil']),
      signalLostSince: _parseDate(json['signalLostSince']),
      ageGroup: parsedPolicy?.ageGroup ?? parsedAgeGroup,
      guardianPolicy: parsedPolicy,
      locationPaused: json['locationPaused'] == true,
      pauseUntil: DateTime.tryParse('${json['pauseUntil']}')?.toLocal(),
      hideEmergencyPosition: json['hideEmergencyPosition'] == true,
    );
  }

  FamilyMember copyWith({
    String? displayName,
    String? role,
    String? relation,
    int? signalThresholdMinutes,
    AgeGroup? ageGroup,
    MemberGuardianPolicy? guardianPolicy,
  }) => FamilyMember(
    uid: uid,
    displayName: displayName ?? this.displayName,
    email: email,
    photoUrl: photoUrl,
    role: role ?? this.role,
    relation: relation ?? this.relation,
    signalThresholdMinutes:
        signalThresholdMinutes ?? this.signalThresholdMinutes,
    dbRole: dbRole,
    guardianUid: guardianUid,
    guardianStatus: guardianStatus,
    guardianLocked: guardianPolicy != null
        ? guardianPolicy.effectiveGuardianLocked
        : guardianLocked,
    canViewLocation: canViewLocation,
    emergencyOnlySharing:
        guardianPolicy?.emergencyOnlySharing ?? emergencyOnlySharing,
    isGhost: isGhost,
    ghostUntil: ghostUntil,
    signalLostSince: signalLostSince,
    ageGroup: ageGroup ?? guardianPolicy?.ageGroup ?? this.ageGroup,
    guardianPolicy: guardianPolicy ?? this.guardianPolicy,
    locationPaused: locationPaused,
    pauseUntil: pauseUntil,
    hideEmergencyPosition: hideEmergencyPosition,
  );
}

class Family {
  const Family({
    required this.id,
    required this.name,
    this.myRole,
    this.members = const [],
    this.chatId,
    this.createdBy,
    this.description,
  });

  final String id;
  final String name;

  /// Vai trò của chính người dùng trong gia đình này.
  final String? myRole;
  final List<FamilyMember> members;

  /// Nhóm chat duy nhất của gia đình (`chat_<familyId>` ở backend V2).
  final String? chatId;
  final String? createdBy;
  final String? description;

  bool get iAmParent => FamilyRole.normalize(myRole) == FamilyRole.parent;
  bool get iAmChild => FamilyRole.normalize(myRole) == FamilyRole.child;
  bool get iAmElder => FamilyRole.normalize(myRole) == FamilyRole.elder;
  bool get iAmMonitoredRole => iAmChild || iAmElder;
  String get myRoleLabel => FamilyRole.label(myRole);

  List<FamilyMember> get parents =>
      members.where((m) => m.isParent).toList(growable: false);
  List<FamilyMember> get children =>
      members.where((m) => m.isChild).toList(growable: false);
  List<FamilyMember> get elders =>
      members.where((m) => m.isElder).toList(growable: false);

  FamilyMember? memberByUid(String uid) {
    for (final m in members) {
      if (m.uid == uid) return m;
    }
    return null;
  }

  bool hasMember(String uid) => memberByUid(uid) != null;

  factory Family.fromJson(Map<String, dynamic> json) {
    final rawMembers = json['members'];
    return Family(
      id: _str(json['id'] ?? json['familyId']),
      name: _strOrNull(json['name']) ?? 'Gia đình của bạn',
      myRole: FamilyRole.normalize(json['myRole'] ?? json['role']),
      members: rawMembers is List
          ? rawMembers
                .whereType<Map>()
                .map((e) => FamilyMember.fromJson(Map<String, dynamic>.from(e)))
                .where((m) => m.uid.isNotEmpty)
                .toList(growable: false)
          : const [],
      chatId: _strOrNull(json['chatId']),
      createdBy: _strOrNull(json['createdBy']),
      description: _strOrNull(json['description']),
    );
  }

  Family copyWith({
    String? name,
    String? myRole,
    List<FamilyMember>? members,
  }) => Family(
    id: id,
    name: name ?? this.name,
    myRole: myRole ?? this.myRole,
    members: members ?? this.members,
    chatId: chatId,
    createdBy: createdBy,
    description: description,
  );
}

/// Lời mời trực tiếp theo Email tham gia Gia đình (Chấp nhận / Từ chối).
class FamilyInvitation {
  const FamilyInvitation({
    required this.id,
    required this.familyId,
    required this.familyName,
    required this.invitedByUid,
    required this.inviterName,
    required this.recipientEmail,
    required this.role,
    this.recipientUid,
    this.recipientName,
    this.relation,
    this.status = 'pending',
    this.createdAt,
    this.expiresAt,
  });

  final String id;
  final String familyId;
  final String familyName;
  final String invitedByUid;
  final String inviterName;
  final String? recipientUid;
  final String recipientEmail;
  final String? recipientName;
  final String role;
  final String? relation;
  final String status;
  final DateTime? createdAt;
  final DateTime? expiresAt;

  String get roleLabel => FamilyRole.label(role);

  factory FamilyInvitation.fromJson(Map<String, dynamic> json) =>
      FamilyInvitation(
        id: _str(json['id'] ?? json['invitationId']),
        familyId: _str(json['familyId']),
        familyName: _strOrNull(json['familyName']) ?? 'Gia đình',
        invitedByUid: _str(json['invitedByUid']),
        inviterName: _strOrNull(json['inviterName']) ?? 'Phụ huynh',
        recipientUid: _strOrNull(json['recipientUid']),
        recipientEmail: _str(json['recipientEmail']),
        recipientName: _strOrNull(json['recipientName']),
        role: FamilyRole.normalize(json['role']) ?? FamilyRole.child,
        relation: _strOrNull(json['relation']),
        status: _strOrNull(json['status']) ?? 'pending',
        createdAt: _parseDate(json['createdAt']),
        expiresAt: _parseDate(json['expiresAt']),
      );
}

/// Cảnh báo gia đình: con ra khỏi vùng an toàn, mất tín hiệu định vị...
class FamilyAlert {
  const FamilyAlert({
    required this.id,
    required this.familyId,
    required this.childUid,
    required this.type,
    required this.title,
    required this.body,
    this.metadata = const {},
    this.createdAt,
    this.readBy = const [],
  });

  final String id;
  final String familyId;
  final String childUid;
  final String type;
  final String title;
  final String body;
  final Map<String, dynamic> metadata;
  final DateTime? createdAt;
  final List<String> readBy;

  bool get isSafeZoneExit => type == 'safe_zone_exit';
  bool get isSafeZoneEnter => type == 'safe_zone_enter';
  bool get isSignalLost => type == 'signal_lost';
  bool get isSignalRecovered => type == 'signal_recovered';
  bool get isTaskReminder => type == 'task_reminder';
  bool get isTaskOverdue => type == 'task_overdue';
  bool get isTaskDone => type == 'task_done';
  bool get isTaskAssigned => type == 'task_assigned';
  bool get isTaskConfirmed => type == 'task_confirmed';
  bool get isSos => type == 'sos_emergency' || type == 'dead_man_triggered';
  bool get isSosResolved => type == 'sos_resolved';
  bool get isMemberJoined => type == 'member_joined';
  bool get isMemberRemoved => type == 'member_removed';
  bool get isMemberRoleChanged => type == 'member_role_changed';
  bool get isProtectionHealthDegraded => type == 'protection_health_degraded';
  bool get isProtectionHealthRecovered => type == 'protection_health_recovered';
  bool get isPickupRequest => type == 'pickup_request';
  bool get isDisasterActivated => type == 'disaster_activated';
  bool get isDisasterSafe => type == 'disaster_safe';
  bool get isDisasterNeedHelp => type == 'disaster_need_help';
  bool get isDisasterResolved => type == 'disaster_resolved';
  bool get isElderMorningCheckin => type == 'elder_morning_checkin';
  bool get isSosDrill => type == 'sos_drill';
  bool get isMemberEvent =>
      isMemberJoined || isMemberRemoved || isMemberRoleChanged;

  /// Cảnh báo cần phụ huynh chú ý ngay (đỏ), còn lại là thông tin.
  bool get isUrgent =>
      isSafeZoneExit ||
      isSignalLost ||
      isTaskOverdue ||
      isSos ||
      isProtectionHealthDegraded ||
      isDisasterNeedHelp;

  String get typeLabel => switch (type) {
    'safe_zone_exit' => 'Ra khỏi vùng an toàn',
    'safe_zone_enter' => 'Đã về vùng an toàn',
    'signal_lost' => 'Mất tín hiệu định vị',
    'signal_recovered' => 'Đã khôi phục tín hiệu',
    'task_reminder' => 'Nhắc việc nhà',
    'task_overdue' => 'Việc nhà quá hạn',
    'task_done' => 'Con đã làm xong việc',
    'task_assigned' => 'Giao việc nhà mới',
    'task_confirmed' => 'Đã xác nhận việc nhà',
    'sos_emergency' => 'SOS khẩn cấp',
    'sos_resolved' => 'Đã báo an toàn',
    'dead_man_triggered' => 'Cảnh báo không phản hồi',
    'member_joined' => 'Thành viên mới gia nhập',
    'member_removed' => 'Thành viên rời gia đình',
    'member_role_changed' => 'Cập nhật vai trò',
    'protection_health_degraded' => 'Sức khỏe bảo vệ suy giảm',
    'protection_health_recovered' => 'Sức khỏe bảo vệ đã khôi phục',
    'pickup_request' => 'Yêu cầu đón con',
    'disaster_activated' => 'Kích hoạt chế độ thiên tai',
    'disaster_safe' => 'Thành viên báo tôi ổn',
    'disaster_need_help' => 'Thành viên cần giúp đỡ',
    'disaster_resolved' => 'Đã kết thúc chế độ thiên tai',
    'elder_morning_checkin' => 'Ông/Bà đã check-in buổi sáng',
    'sos_drill' => 'Diễn tập SOS hằng tháng',
    _ => 'Thông báo gia đình',
  };

  bool isReadBy(String? uid) => uid != null && readBy.contains(uid);

  static String _localizeProtectionIssueToken(String token) =>
      switch (token.trim()) {
        'gps_disabled' => 'Thiết bị đang tắt dịch vụ định vị vị trí.',
        'location_permission_denied' =>
          'Ứng dụng chưa được cấp quyền truy cập vị trí.',
        'background_location_missing' =>
          'Chưa cho phép ứng dụng truy cập vị trí khi chạy nền.',
        'notifications_disabled' =>
          'Thông báo khẩn cấp đang bị tắt trên thiết bị.',
        'battery_optimization_active' =>
          'Chế độ tiết kiệm pin có thể làm gián đoạn cập nhật vị trí.',
        'background_service_stopped' =>
          'Chức năng cập nhật vị trí chạy nền đang tạm dừng.',
        _ => '',
      };

  static String _normalizeAlertBody(String type, String rawBody) {
    if (type != 'protection_health_degraded' || rawBody.isEmpty) return rawBody;
    final parts = rawBody
        .split(RegExp(r'[,;\n]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList(growable: false);
    if (parts.isEmpty) return rawBody;
    final localized = <String>[];
    for (final part in parts) {
      final mapped = _localizeProtectionIssueToken(part);
      if (mapped.isNotEmpty) {
        if (!localized.contains(mapped)) localized.add(mapped);
      } else if (RegExp(r'^[a-zA-Z0-9_.:-]+$').hasMatch(part)) {
        const fallback = 'Cần kiểm tra cài đặt quyền và pin trên thiết bị.';
        if (!localized.contains(fallback)) localized.add(fallback);
      } else {
        localized.add(part);
      }
    }
    return localized.join('\n');
  }

  factory FamilyAlert.fromJson(Map<String, dynamic> json) {
    final rawMeta = json['metadata'];
    final rawReadBy = json['readBy'];
    final alertType = _str(json['type']);
    return FamilyAlert(
      id: _str(json['id'] ?? json['alertId']),
      familyId: _str(json['familyId']),
      childUid: _str(json['childUid'] ?? json['subjectUid'] ?? json['uid']),
      type: alertType,
      title: _strOrNull(json['title']) ?? 'Cảnh báo gia đình',
      body: _normalizeAlertBody(
        alertType,
        _str(json['body'] ?? json['message']),
      ),
      metadata: rawMeta is Map ? Map<String, dynamic>.from(rawMeta) : const {},
      createdAt: _parseDate(json['createdAt']),
      readBy: rawReadBy is List
          ? rawReadBy.map((e) => e.toString()).toList(growable: false)
          : const [],
    );
  }

  FamilyAlert copyWith({List<String>? readBy}) => FamilyAlert(
    id: id,
    familyId: familyId,
    childUid: childUid,
    type: type,
    title: title,
    body: body,
    metadata: metadata,
    createdAt: createdAt,
    readBy: readBy ?? this.readBy,
  );
}

/// Việc nhà phụ huynh giao cho con, kèm giờ nhắc (vd Ăn trưa 12:00).
class FamilyTask {
  const FamilyTask({
    required this.id,
    required this.familyId,
    required this.createdBy,
    required this.assigneeUid,
    required this.title,
    this.description,
    this.remindAt,
    this.dueAt,
    this.repeat = 'none',
    this.status = 'pending',
    this.doneAt,
    this.confirmedAt,
    this.occurrenceId,
    this.taskId,
    this.category = 'chore',
    this.confirmedBy,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String familyId;
  final String createdBy;
  final String assigneeUid;
  final String title;
  final String? description;
  final DateTime? remindAt;
  final DateTime? dueAt;

  /// 'none' | 'daily' | 'weekly'
  final String repeat;

  /// 'pending' | 'done' | 'confirmed' | 'overdue'
  final String status;
  final DateTime? doneAt;
  final DateTime? confirmedAt;

  /// Backend V2: id là occurrence; taskId là việc gốc (lặp).
  final String? occurrenceId;
  final String? taskId;

  /// meal|chore|study|medicine|sleep|errand|other
  final String category;
  final String? confirmedBy;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  String get categoryLabel => switch (category) {
    'meal' => 'Ăn uống',
    'study' => 'Học bài',
    'medicine' => 'Uống thuốc',
    'sleep' => 'Đi ngủ',
    'errand' => 'Việc vặt',
    'other' => 'Khác',
    _ => 'Việc nhà',
  };

  bool get isPending => status == 'pending';
  bool get isDone => status == 'done';
  bool get isConfirmed => status == 'confirmed';
  bool get isCompleted => isDone || isConfirmed;
  bool get isMedication => category == 'medicine';
  bool get isOverdue =>
      status == 'overdue' ||
      (isPending && dueAt != null && dueAt!.isBefore(DateTime.now()));
  bool get isOpen => isPending || status == 'overdue';
  DateTime? get completedAt => doneAt ?? confirmedAt ?? updatedAt;

  String get statusLabel => switch (status) {
    'done' => 'Con đã làm xong',
    'confirmed' => 'Đã xác nhận',
    'overdue' => 'Qua giờ một chút',
    _ => isOverdue ? 'Qua giờ một chút' : 'Đang chờ con',
  };

  String get repeatLabel => switch (repeat) {
    'daily' => 'Lặp hằng ngày',
    'weekly' => 'Lặp hằng tuần',
    _ => 'Một lần',
  };

  /// Giờ nhắc/hạn thuộc hôm nay (theo giờ máy); nếu không có giờ cụ thể thì
  /// việc lặp hằng ngày vẫn hiện ở hôm nay.
  bool get isForToday {
    final now = DateTime.now();
    bool sameDay(DateTime? d) {
      if (d == null) return false;
      final local = d.toLocal();
      return local.year == now.year &&
          local.month == now.month &&
          local.day == now.day;
    }

    if (remindAt == null && dueAt == null) return repeat == 'daily';
    return sameDay(remindAt) || sameDay(dueAt);
  }

  DateTime? get sortTime => remindAt ?? dueAt;

  factory FamilyTask.fromJson(Map<String, dynamic> json) => FamilyTask(
    id: _str(json['id'] ?? json['taskId']),
    familyId: _str(json['familyId']),
    createdBy: _str(json['createdBy']),
    assigneeUid: _str(json['assigneeUid'] ?? json['assignee']),
    title: _strOrNull(json['title']) ?? 'Việc nhà',
    description: _strOrNull(json['description']),
    remindAt: _parseDate(json['remindAt']),
    dueAt: _parseDate(json['dueAt']),
    repeat: _strOrNull(json['repeat']) ?? 'none',
    status: _strOrNull(json['status']) ?? 'pending',
    doneAt: _parseDate(json['doneAt']),
    confirmedAt: _parseDate(json['confirmedAt']),
    occurrenceId: _strOrNull(json['occurrenceId']),
    taskId: _strOrNull(json['taskId']),
    category: _strOrNull(json['category']) ?? 'chore',
    confirmedBy: _strOrNull(json['confirmedBy']),
    createdAt: _parseDate(json['createdAt']),
    updatedAt: _parseDate(json['updatedAt']),
  );

  FamilyTask copyWith({
    String? title,
    String? status,
    DateTime? doneAt,
    DateTime? confirmedAt,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) => FamilyTask(
    id: id,
    familyId: familyId,
    createdBy: createdBy,
    assigneeUid: assigneeUid,
    title: title ?? this.title,
    description: description,
    remindAt: remindAt,
    dueAt: dueAt,
    repeat: repeat,
    status: status ?? this.status,
    doneAt: doneAt ?? this.doneAt,
    confirmedAt: confirmedAt ?? this.confirmedAt,
    occurrenceId: occurrenceId,
    taskId: taskId,
    category: category,
    confirmedBy: confirmedBy,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
}

/// Định dạng giờ HH:mm cho nhắc việc/cảnh báo.
String familyTimeLabel(DateTime? time) {
  if (time == null) return '';
  final local = time.toLocal();
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return '$hh:$mm';
}

String familyDateTimeLabel(DateTime? time) {
  if (time == null) return '';
  final local = time.toLocal();
  final now = DateTime.now();
  final sameDay =
      local.year == now.year &&
      local.month == now.month &&
      local.day == now.day;
  if (sameDay) return 'Hôm nay ${familyTimeLabel(local)}';
  return '${local.day.toString().padLeft(2, '0')}/${local.month.toString().padLeft(2, '0')} ${familyTimeLabel(local)}';
}

/// Trạng thái sức khỏe bảo vệ của từng thành viên gia đình (R3.3).
class FamilyMemberProtectionHealth {
  const FamilyMemberProtectionHealth({
    required this.uid,
    required this.displayName,
    this.familyRole,
    this.status = 'healthy',
    this.issues = const <String>[],
    this.oemManufacturer,
    this.batteryOptExempt = true,
    this.gpsEnabled = true,
    this.backgroundLocationGranted = true,
    this.notificationsEnabled = true,
    this.backgroundServiceRunning = true,
    this.checkedAt,
  });

  final String uid;
  final String displayName;
  final String? familyRole;
  final String status; // healthy | degraded | critical
  final List<String> issues;
  final String? oemManufacturer;
  final bool batteryOptExempt;
  final bool gpsEnabled;
  final bool backgroundLocationGranted;
  final bool notificationsEnabled;
  final bool backgroundServiceRunning;
  final DateTime? checkedAt;

  bool get isHealthy => status == 'healthy';
  bool get isDegraded => status == 'degraded';
  bool get isCritical => status == 'critical';

  String get statusLabel => switch (status) {
    'critical' => 'Nghiêm trọng',
    'degraded' => 'Cảnh báo',
    _ => 'An toàn',
  };

  factory FamilyMemberProtectionHealth.fromJson(Map<String, dynamic> json) {
    final rawIssues = json['issues'];
    return FamilyMemberProtectionHealth(
      uid: _str(json['uid'] ?? json['userUid']),
      displayName: _strOrNull(json['displayName']) ?? 'Thành viên',
      familyRole: _strOrNull(json['familyRole'] ?? json['role']),
      status: _strOrNull(json['status']) ?? 'healthy',
      issues: rawIssues is List
          ? rawIssues.map((e) => e.toString()).toList(growable: false)
          : const <String>[],
      oemManufacturer: _strOrNull(json['oemManufacturer']),
      batteryOptExempt: json['batteryOptExempt'] != false,
      gpsEnabled: json['gpsEnabled'] != false,
      backgroundLocationGranted: json['backgroundLocationGranted'] != false,
      notificationsEnabled: json['notificationsEnabled'] != false,
      backgroundServiceRunning: json['backgroundServiceRunning'] != false,
      checkedAt: _parseDate(json['checkedAt']),
    );
  }
}

/// Bản ghi check-in buổi sáng của Ông/Bà (R4.4).
class ElderCheckin {
  const ElderCheckin({
    required this.checkinId,
    required this.familyId,
    required this.elderUid,
    required this.checkinDate,
    this.checkedInAt,
    this.note,
  });

  final String checkinId;
  final String familyId;
  final String elderUid;
  final String checkinDate;
  final DateTime? checkedInAt;
  final String? note;

  factory ElderCheckin.fromJson(Map<String, dynamic> json) {
    return ElderCheckin(
      checkinId: _str(json['checkinId'] ?? json['id']),
      familyId: _str(json['familyId']),
      elderUid: _str(json['elderUid'] ?? json['uid'] ?? json['userId']),
      checkinDate: _str(json['checkinDate'] ?? json['date']),
      checkedInAt: _parseDate(json['checkedInAt'] ?? json['createdAt']),
      note: _strOrNull(json['note']),
    );
  }
}
