import 'package:flutter/foundation.dart';

/// Liên hệ khẩn cấp ghi trên Thẻ Y Tế cá nhân (chỉ lưu cục bộ trên thiết bị).
@immutable
class MedicalEmergencyContact {
  const MedicalEmergencyContact({
    required this.name,
    required this.phone,
    this.relation = '',
  });

  final String name;
  final String phone;
  final String relation;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'phone': phone,
        'relation': relation,
      };

  factory MedicalEmergencyContact.fromJson(Map<String, dynamic> json) {
    return MedicalEmergencyContact(
      name: (json['name'] ?? '').toString().trim(),
      phone: (json['phone'] ?? '').toString().trim(),
      relation: (json['relation'] ?? '').toString().trim(),
    );
  }
}

/// Mô hình **Thẻ Y Tế Khẩn Cấp (R4.2)** — tuân thủ tuyệt đối **Zero-Server-PHI**.
///
/// Toàn bộ dữ liệu được mã hóa cục bộ trên thiết bị; `showOnLockScreen`
/// mặc định là `false` và chỉ hiển thị ngoài màn hình khóa khi người dùng bật.
@immutable
class MedicalCard {
  const MedicalCard({
    this.fullName = '',
    this.dateOfBirth = '',
    this.bloodType = '',
    this.allergies = const <String>[],
    this.chronicConditions = const <String>[],
    this.medications = const <String>[],
    this.emergencyContacts = const <MedicalEmergencyContact>[],
    this.notes = '',
    this.showOnLockScreen = false,
    this.updatedAt,
  });

  final String fullName;
  final String dateOfBirth;
  final String bloodType;
  final List<String> allergies;
  final List<String> chronicConditions;
  final List<String> medications;
  final List<MedicalEmergencyContact> emergencyContacts;
  final String notes;

  /// Mặc định TẮT (`false`) để bảo vệ riêng tư dữ liệu sức khỏe (PHI) trên màn hình khóa.
  final bool showOnLockScreen;
  final DateTime? updatedAt;

  MedicalCard copyWith({
    String? fullName,
    String? dateOfBirth,
    String? bloodType,
    List<String>? allergies,
    List<String>? chronicConditions,
    List<String>? medications,
    List<MedicalEmergencyContact>? emergencyContacts,
    String? notes,
    bool? showOnLockScreen,
    DateTime? updatedAt,
  }) {
    return MedicalCard(
      fullName: fullName ?? this.fullName,
      dateOfBirth: dateOfBirth ?? this.dateOfBirth,
      bloodType: bloodType ?? this.bloodType,
      allergies: allergies ?? this.allergies,
      chronicConditions: chronicConditions ?? this.chronicConditions,
      medications: medications ?? this.medications,
      emergencyContacts: emergencyContacts ?? this.emergencyContacts,
      notes: notes ?? this.notes,
      showOnLockScreen: showOnLockScreen ?? this.showOnLockScreen,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'fullName': fullName,
        'dateOfBirth': dateOfBirth,
        'bloodType': bloodType,
        'allergies': allergies,
        'chronicConditions': chronicConditions,
        'medications': medications,
        'emergencyContacts':
            emergencyContacts.map((c) => c.toJson()).toList(growable: false),
        'notes': notes,
        'showOnLockScreen': showOnLockScreen,
        if (updatedAt != null) 'updatedAt': updatedAt!.toUtc().toIso8601String(),
      };

  /// Bản tóm tắt gửi xuống Android KeyStore lock-screen cache (chỉ khi `showOnLockScreen == true`).
  Map<String, dynamic> toLockScreenSummaryMap() => <String, dynamic>{
        'fullName': fullName,
        'dateOfBirth': dateOfBirth,
        'bloodType': bloodType,
        'allergies': allergies,
        'chronicConditions': chronicConditions,
        'medications': medications,
        'emergencyContacts':
            emergencyContacts.map((c) => c.toJson()).toList(growable: false),
        'notes': notes,
        'showOnLockScreen': showOnLockScreen,
        if (updatedAt != null) 'updatedAt': updatedAt!.toUtc().toIso8601String(),
      };

  factory MedicalCard.fromJson(Map<String, dynamic> json) {
    List<String> parseStringList(dynamic raw) {
      if (raw is! List) return const <String>[];
      return raw
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList(growable: false);
    }

    final rawContacts = json['emergencyContacts'];
    final contacts = rawContacts is List
        ? rawContacts
              .whereType<Map<dynamic, dynamic>>()
              .map(
                (m) => MedicalEmergencyContact.fromJson(
                  Map<String, dynamic>.from(m),
                ),
              )
              .where((c) => c.phone.isNotEmpty)
              .toList(growable: false)
        : const <MedicalEmergencyContact>[];

    final rawUpdated = json['updatedAt']?.toString();
    return MedicalCard(
      fullName: (json['fullName'] ?? '').toString().trim(),
      dateOfBirth: (json['dateOfBirth'] ?? '').toString().trim(),
      bloodType: (json['bloodType'] ?? '').toString().trim(),
      allergies: parseStringList(json['allergies']),
      chronicConditions: parseStringList(json['chronicConditions']),
      medications: parseStringList(json['medications']),
      emergencyContacts: contacts,
      notes: (json['notes'] ?? '').toString().trim(),
      // Fail-closed: chỉ true khi được lưu tường minh là true
      showOnLockScreen: json['showOnLockScreen'] == true,
      updatedAt: rawUpdated != null ? DateTime.tryParse(rawUpdated) : null,
    );
  }
}
