import 'package:flutter/foundation.dart';

DateTime? _parseDisasterDate(dynamic raw) {
  if (raw == null) return null;
  if (raw is DateTime) return raw;
  return DateTime.tryParse(raw.toString());
}

/// Phiên **Chế độ Thiên tai (R4.3)** của gia đình.
@immutable
class DisasterSession {
  const DisasterSession({
    required this.id,
    required this.familyId,
    required this.createdByUid,
    required this.title,
    required this.disasterType,
    required this.meetingPointName,
    this.encryptedMeetingPoint,
    this.recipientKeys = const <String, dynamic>{},
    this.status = 'active',
    this.createdAt,
    this.resolvedAt,
    this.meetingLat,
    this.meetingLng,
  });

  final String id;
  final String familyId;
  final String createdByUid;
  final String title;
  final String disasterType; // storm | flood | earthquake | other
  final String meetingPointName;
  final String? encryptedMeetingPoint;
  final Map<String, dynamic> recipientKeys;
  final String status; // active | resolved
  final DateTime? createdAt;
  final DateTime? resolvedAt;

  /// Tọa độ điểm hẹn sau khi giải mã cục bộ trên thiết bị.
  final double? meetingLat;
  final double? meetingLng;

  bool get isActive => status == 'active';

  String get disasterTypeLabel => switch (disasterType) {
        'storm' => 'Bão',
        'flood' => 'Lũ lụt',
        'earthquake' => 'Động đất',
        _ => 'Thiên tai',
      };

  DisasterSession copyWith({
    String? status,
    DateTime? resolvedAt,
    double? meetingLat,
    double? meetingLng,
  }) {
    return DisasterSession(
      id: id,
      familyId: familyId,
      createdByUid: createdByUid,
      title: title,
      disasterType: disasterType,
      meetingPointName: meetingPointName,
      encryptedMeetingPoint: encryptedMeetingPoint,
      recipientKeys: recipientKeys,
      status: status ?? this.status,
      createdAt: createdAt,
      resolvedAt: resolvedAt ?? this.resolvedAt,
      meetingLat: meetingLat ?? this.meetingLat,
      meetingLng: meetingLng ?? this.meetingLng,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'familyId': familyId,
        'createdByUid': createdByUid,
        'title': title,
        'disasterType': disasterType,
        'meetingPointName': meetingPointName,
        if (encryptedMeetingPoint != null)
          'encryptedMeetingPoint': encryptedMeetingPoint,
        'recipientKeys': recipientKeys,
        'status': status,
        if (createdAt != null) 'createdAt': createdAt!.toUtc().toIso8601String(),
        if (resolvedAt != null)
          'resolvedAt': resolvedAt!.toUtc().toIso8601String(),
        if (meetingLat != null) 'meetingLat': meetingLat,
        if (meetingLng != null) 'meetingLng': meetingLng,
      };

  factory DisasterSession.fromJson(Map<String, dynamic> json) {
    final rawKeys = json['recipientKeys'];
    return DisasterSession(
      id: (json['id'] ?? json['sessionId'] ?? '').toString(),
      familyId: (json['familyId'] ?? '').toString(),
      createdByUid: (json['createdByUid'] ?? json['createdBy'] ?? '').toString(),
      title: (json['title'] ?? 'Cảnh báo thiên tai').toString(),
      disasterType: (json['disasterType'] ?? 'storm').toString(),
      meetingPointName: (json['meetingPointName'] ?? 'Điểm hẹn an toàn').toString(),
      encryptedMeetingPoint: json['encryptedMeetingPoint']?.toString(),
      recipientKeys: rawKeys is Map
          ? Map<String, dynamic>.from(rawKeys)
          : const <String, dynamic>{},
      status: (json['status'] ?? 'active').toString(),
      createdAt: _parseDisasterDate(json['createdAt']),
      resolvedAt: _parseDisasterDate(json['resolvedAt']),
      meetingLat: (json['meetingLat'] as num?)?.toDouble(),
      meetingLng: (json['meetingLng'] as num?)?.toDouble(),
    );
  }
}

/// Trạng thái check-in `"Tôi ổn / Cần giúp"` của từng thành viên trong chế độ thiên tai.
@immutable
class DisasterCheckin {
  const DisasterCheckin({
    required this.id,
    required this.sessionId,
    required this.userUid,
    required this.displayName,
    required this.status,
    this.encryptedLocation,
    this.recipientKeys = const <String, dynamic>{},
    this.note,
    this.updatedAt,
    this.lat,
    this.lng,
  });

  final String id;
  final String sessionId;
  final String userUid;
  final String displayName;
  final String status; // safe | need_help
  final String? encryptedLocation;
  final Map<String, dynamic> recipientKeys;
  final String? note;
  final DateTime? updatedAt;
  final double? lat;
  final double? lng;

  bool get isSafe => status == 'safe';
  bool get needsHelp => status == 'need_help';

  DisasterCheckin copyWith({double? lat, double? lng}) {
    return DisasterCheckin(
      id: id,
      sessionId: sessionId,
      userUid: userUid,
      displayName: displayName,
      status: status,
      encryptedLocation: encryptedLocation,
      recipientKeys: recipientKeys,
      note: note,
      updatedAt: updatedAt,
      lat: lat ?? this.lat,
      lng: lng ?? this.lng,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'sessionId': sessionId,
        'userUid': userUid,
        'displayName': displayName,
        'status': status,
        if (encryptedLocation != null) 'encryptedLocation': encryptedLocation,
        'recipientKeys': recipientKeys,
        if (note != null) 'note': note,
        if (updatedAt != null) 'updatedAt': updatedAt!.toUtc().toIso8601String(),
        if (lat != null) 'lat': lat,
        if (lng != null) 'lng': lng,
      };

  factory DisasterCheckin.fromJson(Map<String, dynamic> json) {
    final rawKeys = json['recipientKeys'];
    return DisasterCheckin(
      id: (json['id'] ?? json['checkinId'] ?? '').toString(),
      sessionId: (json['sessionId'] ?? '').toString(),
      userUid: (json['userUid'] ?? json['uid'] ?? '').toString(),
      displayName: (json['displayName'] ?? 'Thành viên').toString(),
      status: (json['status'] ?? 'safe').toString(),
      encryptedLocation: json['encryptedLocation']?.toString(),
      recipientKeys: rawKeys is Map
          ? Map<String, dynamic>.from(rawKeys)
          : const <String, dynamic>{},
      note: json['note']?.toString(),
      updatedAt: _parseDisasterDate(json['updatedAt'] ?? json['createdAt']),
      lat: (json['lat'] as num?)?.toDouble(),
      lng: (json['lng'] as num?)?.toDouble(),
    );
  }
}
