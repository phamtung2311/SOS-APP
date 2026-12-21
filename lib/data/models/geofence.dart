import 'package:latlong2/latlong.dart';

/// Mô tả một "vùng an toàn" (geofence) — hình tròn địa lý quanh một điểm
/// tọa độ với bán kính tính bằng mét.
///
/// Ví dụ: "Nhà riêng" bán kính 100m, "Cơ quan / Trường học" bán kính 200m.
class Geofence {
  const Geofence({
    required this.id,
    required this.name,
    required this.centerLatitude,
    required this.centerLongitude,
    required this.radiusMeters,
    this.isEnabled = true,
    this.isInside = false,
    this.radiusKm,
    this.guardianUid,
    this.targetUid,
    this.zoneType = 'custom',
    this.cooldownMinutes = 5,
    this.maxOutsideMinutes = 0,
  });

  /// Loại địa điểm (`home`, `school`, `custom`).
  final String zoneType;

  /// Thời gian chờ tối thiểu giữa 2 lần cảnh báo liên tiếp cùng vùng (phút).
  final int cooldownMinutes;

  /// Thời gian tối đa cho phép ở ngoài vùng an toàn trước khi phát cảnh báo (phút).
  /// `0` = cảnh báo ngay lập tức khi rời vùng.
  final int maxOutsideMinutes;

  /// Bán kính cảnh báo tính bằng km (nếu được cấu hình theo km).
  final double? radiusKm;

  /// Bán kính quy đổi ra mét (ưu tiên `radiusKm` nếu có).
  double get effectiveRadiusMeters =>
      radiusKm != null ? radiusKm! * 1000.0 : radiusMeters;

  /// Bán kính quy đổi ra km.
  double get effectiveRadiusKm => radiusKm ?? (radiusMeters / 1000.0);

  /// Người giám hộ (Bố/Mẹ) cấu hình vùng.
  final String? guardianUid;

  /// Người được giám sát (Con) gắn với vùng.
  final String? targetUid;

  /// Mã định danh duy nhất của vùng.
  final String id;

  /// Tên hiển thị cho người dùng.
  final String name;

  /// Vĩ độ tâm vùng (độ).
  final double centerLatitude;

  /// Kinh độ tâm vùng (độ).
  final double centerLongitude;

  /// Bán kính vùng an toàn (mét).
  final double radiusMeters;

  /// Vùng có đang được bật hay không.
  final bool isEnabled;

  /// Trạng thái hiện tại của người dùng: đang ở trong (`true`) hay ở ngoài.
  ///
  /// Dùng để phát hiện chuyển trạng thái ENTER / EXIT mà không spam cảnh báo.
  final bool isInside;

  /// Tâm vùng dưới dạng [LatLng] để tiện dùng với `flutter_map`.
  LatLng get center => LatLng(centerLatitude, centerLongitude);

  Geofence copyWith({
    String? id,
    String? name,
    double? centerLatitude,
    double? centerLongitude,
    double? radiusMeters,
    bool? isEnabled,
    bool? isInside,
    double? radiusKm,
    String? guardianUid,
    String? targetUid,
    String? zoneType,
    int? cooldownMinutes,
    int? maxOutsideMinutes,
  }) {
    return Geofence(
      id: id ?? this.id,
      name: name ?? this.name,
      centerLatitude: centerLatitude ?? this.centerLatitude,
      centerLongitude: centerLongitude ?? this.centerLongitude,
      radiusMeters: radiusMeters ?? this.radiusMeters,
      isEnabled: isEnabled ?? this.isEnabled,
      isInside: isInside ?? this.isInside,
      radiusKm: radiusKm ?? this.radiusKm,
      guardianUid: guardianUid ?? this.guardianUid,
      targetUid: targetUid ?? this.targetUid,
      zoneType: zoneType ?? this.zoneType,
      cooldownMinutes: cooldownMinutes ?? this.cooldownMinutes,
      maxOutsideMinutes: maxOutsideMinutes ?? this.maxOutsideMinutes,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'centerLatitude': centerLatitude,
    'centerLongitude': centerLongitude,
    'radiusMeters': radiusMeters,
    'isEnabled': isEnabled,
    'isInside': isInside,
    'zoneType': zoneType,
    'cooldownMinutes': cooldownMinutes,
    'maxOutsideMinutes': maxOutsideMinutes,
    if (radiusKm != null) 'radiusKm': radiusKm,
    if (guardianUid != null) 'guardianUid': guardianUid,
    if (targetUid != null) 'targetUid': targetUid,
  };

  factory Geofence.fromJson(Map<String, dynamic> json) {
    return Geofence(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      centerLatitude: (json['centerLatitude'] as num?)?.toDouble() ?? 0.0,
      centerLongitude: (json['centerLongitude'] as num?)?.toDouble() ?? 0.0,
      radiusMeters: (json['radiusMeters'] as num?)?.toDouble() ?? 0.0,
      isEnabled: json['isEnabled'] as bool? ?? true,
      isInside: json['isInside'] as bool? ?? false,
      radiusKm: (json['radiusKm'] as num?)?.toDouble(),
      guardianUid: json['guardianUid'] as String?,
      targetUid: json['targetUid'] as String?,
      zoneType: json['zoneType'] as String? ?? 'custom',
      cooldownMinutes: (json['cooldownMinutes'] as num?)?.toInt() ?? 5,
      maxOutsideMinutes: (json['maxOutsideMinutes'] as num?)?.toInt() ?? 0,
    );
  }

  @override
  String toString() =>
      'Geofence($id, $name, r=${radiusMeters}m, inside=$isInside)';
}
