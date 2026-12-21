import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';

/// Ô lưới tọa độ thô (bội số 0.05° ≈ 5.5 km) nhằm bảo vệ quyền riêng tư vị trí
/// khi tải điểm rủi ro công cộng từ Backend.
class CoarseBoundingBox {
  const CoarseBoundingBox({
    required this.minLat,
    required this.maxLat,
    required this.minLng,
    required this.maxLng,
  });

  final double minLat;
  final double maxLat;
  final double minLng;
  final double maxLng;
}

/// Một điểm rủi ro công cộng trên Bản đồ Rủi ro Cộng đồng (ẩn danh hoàn toàn người báo cáo).
class CommunityRiskPoint {
  const CommunityRiskPoint({
    required this.id,
    required this.category,
    required this.severity,
    required this.title,
    this.description = '',
    required this.lat,
    required this.lng,
    this.radiusMeters = 250,
    required this.expiresAt,
    required this.createdAt,
    this.status,
  });

  final String id;
  final String category;
  final String severity;
  final String title;
  final String description;
  final double lat;
  final double lng;
  final int radiusMeters;
  final String expiresAt;
  final String createdAt;
  final String? status;

  LatLng get location => LatLng(lat, lng);

  String get categoryLabel => switch (category) {
        'flood' => 'Ngập lụt',
        'poor_lighting' => 'Đường tối / vắng',
        'accident' => 'Tai nạn giao thông',
        'theft_robbery' => 'Cướp giật / mất an ninh',
        'roadblock' => 'Công trình / chắn đường',
        _ => 'Rủi ro khác',
      };

  factory CommunityRiskPoint.fromJson(Map<String, dynamic> json) {
    return CommunityRiskPoint(
      id: (json['id'] ?? '').toString(),
      category: (json['category'] ?? 'other').toString(),
      severity: (json['severity'] ?? 'MEDIUM').toString().toUpperCase(),
      title: (json['title'] ?? '').toString(),
      description: (json['description'] ?? '').toString(),
      lat: (json['lat'] as num?)?.toDouble() ?? 0.0,
      lng: (json['lng'] as num?)?.toDouble() ?? 0.0,
      radiusMeters: (json['radiusMeters'] ?? json['radius_meters'] as num?)
              ?.toInt() ??
          250,
      expiresAt: (json['expiresAt'] ?? json['expires_at'] ?? '').toString(),
      createdAt: (json['createdAt'] ?? json['created_at'] ?? '').toString(),
      status: json['status']?.toString(),
    );
  }
}

/// Cảnh báo rủi ro dọc tuyến đường được tính toán 100% cục bộ trên thiết bị.
class RouteHazardWarning {
  const RouteHazardWarning({
    required this.risk,
    required this.distanceMeters,
    required this.closestSegmentIndex,
  });

  final CommunityRiskPoint risk;
  final double distanceMeters;
  final int closestSegmentIndex;
}

/// Dịch vụ **Bản đồ Rủi ro Cộng đồng Bảo vệ Riêng tư (Task 4.1)**.
///
/// Cách ly hoàn toàn khỏi `AppState`:
/// 1. Tải điểm rủi ro đã được Mini-SOC kiểm duyệt qua **ô lưới thô 0.05° (~5km)**
///    để máy chủ không bao giờ suy ra vị trí chính xác hay lộ trình của người dùng.
/// 2. Tính khoảng cách hình học point-to-segment (Haversine) **100% cục bộ trên thiết bị**
///    để cảnh báo khi tuyến đường đi qua bán kính vùng rủi ro.
class CommunityRiskService extends ChangeNotifier {
  CommunityRiskService({
    required BackendApiClient? Function() apiClientProvider,
  }) : _resolveApi = apiClientProvider;

  static const double defaultCoarseGridDegrees = 0.05;
  static const double _earthRadiusMeters = 6371000.0;

  final BackendApiClient? Function() _resolveApi;

  bool _isLayerVisible = true;
  bool _isLoading = false;
  List<CommunityRiskPoint> _approvedRisks = const <CommunityRiskPoint>[];

  bool get isLayerVisible => _isLayerVisible;
  bool get isLoading => _isLoading;
  List<CommunityRiskPoint> get approvedRisks =>
      List<CommunityRiskPoint>.unmodifiable(_approvedRisks);

  void toggleLayerVisibility([bool? visible]) {
    _isLayerVisible = visible ?? !_isLayerVisible;
    notifyListeners();
  }

  /// Làm tròn thô tọa độ bounding box theo bội số `0.05°` (~5.5km) và bảo đảm
  /// kích thước tối thiểu 1 ô lưới để chống suy luận vị trí chính xác phía máy chủ.
  static CoarseBoundingBox quantizeCoarseBoundingBox({
    required double minLat,
    required double maxLat,
    required double minLng,
    required double maxLng,
    double gridStep = defaultCoarseGridDegrees,
  }) {
    final loLat = math.min(minLat, maxLat);
    final hiLat = math.max(minLat, maxLat);
    final loLng = math.min(minLng, maxLng);
    final hiLng = math.max(minLng, maxLng);

    double qMinLat = ((loLat / gridStep).floor() * gridStep).clamp(-90.0, 90.0);
    double qMaxLat = ((hiLat / gridStep).ceil() * gridStep).clamp(-90.0, 90.0);
    double qMinLng = ((loLng / gridStep).floor() * gridStep).clamp(-180.0, 180.0);
    double qMaxLng = ((hiLng / gridStep).ceil() * gridStep).clamp(-180.0, 180.0);

    if ((qMaxLat - qMinLat) < gridStep - 1e-9) {
      qMinLat = (qMinLat - gridStep / 2).clamp(-90.0, 90.0);
      qMaxLat = (qMaxLat + gridStep / 2).clamp(-90.0, 90.0);
    }
    if ((qMaxLng - qMinLng) < gridStep - 1e-9) {
      qMinLng = (qMinLng - gridStep / 2).clamp(-180.0, 180.0);
      qMaxLng = (qMaxLng + gridStep / 2).clamp(-180.0, 180.0);
    }

    double round4(double v) => double.parse(v.toStringAsFixed(4));
    return CoarseBoundingBox(
      minLat: round4(qMinLat),
      maxLat: round4(qMaxLat),
      minLng: round4(qMinLng),
      maxLng: round4(qMaxLng),
    );
  }

  /// Tải danh sách điểm rủi ro công cộng đã duyệt theo ô lưới thô (`GET /api/community-risks`).
  Future<List<CommunityRiskPoint>> fetchApprovedRisksForViewport({
    required double minLat,
    required double maxLat,
    required double minLng,
    required double maxLng,
  }) async {
    final api = _resolveApi();
    if (api == null) return _approvedRisks;

    final coarse = quantizeCoarseBoundingBox(
      minLat: minLat,
      maxLat: maxLat,
      minLng: minLng,
      maxLng: maxLng,
    );

    _isLoading = true;
    notifyListeners();
    try {
      final path =
          '/api/community-risks?minLat=${coarse.minLat}&maxLat=${coarse.maxLat}&minLng=${coarse.minLng}&maxLng=${coarse.maxLng}';
      final resp = await api.get(path);
      final raw = resp['risks'];
      if (raw is List) {
        _approvedRisks = raw
            .whereType<Map>()
            .map(
              (m) => CommunityRiskPoint.fromJson(Map<String, dynamic>.from(m)),
            )
            .toList();
      }
      return approvedRisks;
    } catch (e) {
      debugPrint('[CommunityRiskService] fetchApprovedRisksForViewport error: $e');
      return approvedRisks;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Gửi báo cáo điểm rủi ro cộng đồng mới (`POST /api/community-risks`, trạng thái chờ duyệt `pending`).
  Future<CommunityRiskPoint?> submitRiskReport({
    required String category,
    required String severity,
    required String title,
    String description = '',
    required double lat,
    required double lng,
    int radiusMeters = 250,
    int ttlDays = 7,
  }) async {
    final api = _resolveApi();
    if (api == null) {
      throw StateError('Chưa kết nối tới máy chủ Backend.');
    }
    final resp = await api.post('/api/community-risks', <String, dynamic>{
      'category': category,
      'severity': severity,
      'title': title.trim(),
      'description': description.trim(),
      'lat': lat,
      'lng': lng,
      'radiusMeters': radiusMeters.clamp(50, 2000),
      'ttlDays': ttlDays.clamp(1, 30),
    });
    final raw = resp['report'];
    if (raw is Map) {
      return CommunityRiskPoint.fromJson(Map<String, dynamic>.from(raw));
    }
    return null;
  }

  /// Áp dụng cập nhật realtime từ Socket.IO `community:risk_updated` khi SOC duyệt/gỡ bỏ điểm rủi ro.
  void applyRealtimeRiskUpdate(Map<String, dynamic> payload) {
    final action = (payload['action'] ?? '').toString().toLowerCase();
    final rawRisk = payload['risk'];
    if (rawRisk is! Map) return;
    final risk = CommunityRiskPoint.fromJson(Map<String, dynamic>.from(rawRisk));
    if (risk.id.isEmpty) return;

    final next = List<CommunityRiskPoint>.from(_approvedRisks)
      ..removeWhere((r) => r.id == risk.id);
    if (action == 'approved') {
      next.insert(0, risk);
    }
    _approvedRisks = next;
    notifyListeners();
  }

  @visibleForTesting
  void setApprovedRisksForTesting(List<CommunityRiskPoint> risks) {
    _approvedRisks = List<CommunityRiskPoint>.from(risks);
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Thuật toán hình học 100% cục bộ (Client-Side Point-to-Segment Haversine)
  // ---------------------------------------------------------------------------

  static int _severityRank(String severity) => switch (severity.toUpperCase()) {
        'CRITICAL' => 4,
        'HIGH' => 3,
        'MEDIUM' => 2,
        'LOW' => 1,
        _ => 0,
      };

  static double _toRad(double deg) => deg * math.pi / 180.0;

  /// Khoảng cách Haversine (mét) giữa 2 tọa độ WGS-84.
  static double haversineMeters(LatLng a, LatLng b) {
    final dLat = _toRad(b.latitude - a.latitude);
    final dLng = _toRad(b.longitude - a.longitude);
    final lat1 = _toRad(a.latitude);
    final lat2 = _toRad(b.latitude);
    final sinLat = math.sin(dLat / 2);
    final sinLng = math.sin(dLng / 2);
    final h = sinLat * sinLat +
        math.cos(lat1) * math.cos(lat2) * sinLng * sinLng;
    final c = 2 * math.atan2(math.sqrt(h), math.sqrt(math.max(0.0, 1.0 - h)));
    return _earthRadiusMeters * c;
  }

  /// Khoảng cách ngắn nhất (mét) từ điểm [point] tới đoạn thẳng [segStart] -> [segEnd].
  static double pointToSegmentDistanceMeters(
    LatLng point,
    LatLng segStart,
    LatLng segEnd,
  ) {
    final refLatRad = _toRad((segStart.latitude + segEnd.latitude) / 2.0);
    final cosRef = math.cos(refLatRad);

    final ax = segStart.longitude * cosRef;
    final ay = segStart.latitude;
    final bx = segEnd.longitude * cosRef;
    final by = segEnd.latitude;
    final px = point.longitude * cosRef;
    final py = point.latitude;

    final dx = bx - ax;
    final dy = by - ay;
    final lenSq = dx * dx + dy * dy;
    if (lenSq <= 1e-18) {
      return haversineMeters(point, segStart);
    }

    final t = (((px - ax) * dx + (py - ay) * dy) / lenSq).clamp(0.0, 1.0);
    final projLat = segStart.latitude + t * (segEnd.latitude - segStart.latitude);
    final projLng =
        segStart.longitude + t * (segEnd.longitude - segStart.longitude);
    return haversineMeters(point, LatLng(projLat, projLng));
  }

  /// Đánh giá các vùng rủi ro cắt qua tuyến đường Polyline **hoàn toàn cục bộ trên thiết bị**.
  /// Tuyệt đối không gửi lộ trình cá nhân lên máy chủ.
  static List<RouteHazardWarning> evaluateRouteHazards(
    List<LatLng> routePoints,
    List<CommunityRiskPoint> approvedRisks,
  ) {
    if (routePoints.isEmpty || approvedRisks.isEmpty) {
      return const <RouteHazardWarning>[];
    }

    final warnings = <RouteHazardWarning>[];
    for (final risk in approvedRisks) {
      final riskPt = risk.location;
      double minDist = double.infinity;
      int closestIdx = 0;

      if (routePoints.length == 1) {
        minDist = haversineMeters(riskPt, routePoints.first);
      } else {
        for (int i = 0; i < routePoints.length - 1; i++) {
          final dist = pointToSegmentDistanceMeters(
            riskPt,
            routePoints[i],
            routePoints[i + 1],
          );
          if (dist < minDist) {
            minDist = dist;
            closestIdx = i;
          }
        }
      }

      if (minDist <= risk.radiusMeters.toDouble()) {
        warnings.add(
          RouteHazardWarning(
            risk: risk,
            distanceMeters: minDist,
            closestSegmentIndex: closestIdx,
          ),
        );
      }
    }

    warnings.sort((a, b) {
      final sevDiff =
          _severityRank(b.risk.severity).compareTo(_severityRank(a.risk.severity));
      if (sevDiff != 0) return sevDiff;
      return a.distanceMeters.compareTo(b.distanceMeters);
    });
    return warnings;
  }
}
