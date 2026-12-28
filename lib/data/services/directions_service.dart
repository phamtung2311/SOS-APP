import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:sos_safe_family/data/models/direction_route.dart';
import 'package:sos_safe_family/data/services/geofence_service.dart';
import 'package:sos_safe_family/data/services/pinned_http_client.dart';

typedef LaunchUrlFunction = Future<bool> Function(Uri uri, {LaunchMode mode});

class DirectionsService {
  final http.Client? client;
  final LaunchUrlFunction _launchUrlFn;

  DirectionsService({
    this.client,
    LaunchUrlFunction? launchUrlFn,
  }) : _launchUrlFn = launchUrlFn ?? launchUrl;

  /// Tính toán tuyến đường giữa [start] và [destination].
  /// Ưu tiên gọi OSRM Driving API; nếu mất mạng hoặc lỗi sẽ fallback tính khoảng cách
  /// Haversine và trả về đường thẳng dự phòng (isOfflineFallback: true).
  Future<DirectionRoute> getRoute({
    required LatLng start,
    required LatLng destination,
    required String targetMemberId,
    required String targetMemberName,
  }) async {
    // 1. Thử gọi OSRM Driving API (qua PinnedHttpClient để cưỡng chế HTTPS)
    try {
      final httpClient = client ?? createPinnedHttpClient();
      final url = Uri.parse(
        'https://router.project-osrm.org/route/v1/driving/'
        '${start.longitude},${start.latitude};'
        '${destination.longitude},${destination.latitude}'
        '?overview=full&geometries=geojson',
      );

      final response = await httpClient.get(url).timeout(const Duration(seconds: 4));
      if (client == null) {
        httpClient.close();
      }
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        if (data['code'] == 'Ok' &&
            data['routes'] is List &&
            (data['routes'] as List).isNotEmpty) {
          final route = data['routes'][0];
          final double distance = (route['distance'] as num).toDouble();
          final double duration = (route['duration'] as num).toDouble();
          final List coordinates = route['geometry']['coordinates'] as List;

          final points = coordinates.map<LatLng>((coord) {
            final double lon = (coord[0] as num).toDouble();
            final double lat = (coord[1] as num).toDouble();
            return LatLng(lat, lon);
          }).toList();

          if (points.isNotEmpty) {
            return DirectionRoute(
              targetMemberId: targetMemberId,
              targetMemberName: targetMemberName,
              startLocation: start,
              destinationLocation: destination,
              points: points,
              distanceMeters: distance,
              durationSeconds: duration,
              isOfflineFallback: false,
            );
          }
        }
      }
    } catch (_) {
      // Mất mạng, timeout hoặc lỗi OSRM -> Fallback Haversine an toàn bên dưới
    }

    // 2. Fallback nội bộ: tính khoảng cách Haversine & vẽ đường thẳng
    final double dist = GeofenceService.distanceBetween(start, destination);
    // Vận tốc ước tính nội đô ~30 km/h = 8.33 m/s
    final double estimatedDuration = dist / (30000.0 / 3600.0);

    return DirectionRoute(
      targetMemberId: targetMemberId,
      targetMemberName: targetMemberName,
      startLocation: start,
      destinationLocation: destination,
      points: [start, destination],
      distanceMeters: dist,
      durationSeconds: estimatedDuration,
      isOfflineFallback: true,
    );
  }

  /// Mở ứng dụng Google Maps điều hướng tới [destination].
  Future<bool> openGoogleMaps({
    required LatLng destination,
    LatLng? origin,
    String? label,
  }) async {
    // 1. Google Maps Universal Navigation URL
    final universalUrl = Uri.parse(
      'https://www.google.com/maps/dir/?api=1'
      '&destination=${destination.latitude},${destination.longitude}'
      '${origin != null ? "&origin=${origin.latitude},${origin.longitude}" : ""}'
      '&travelmode=driving',
    );

    try {
      final success = await _launchUrlFn(
        universalUrl,
        mode: LaunchMode.externalApplication,
      );
      if (success) return true;
    } catch (_) {}

    // 2. Dự phòng: Android Geo URI
    final geoUri = Uri.parse(
      'geo:${destination.latitude},${destination.longitude}?q=${destination.latitude},${destination.longitude}'
      '${label != null ? "($label)" : ""}',
    );

    try {
      return await _launchUrlFn(geoUri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }
}
