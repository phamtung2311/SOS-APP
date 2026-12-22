import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/direction_route.dart';
import 'package:sos_safe_family/data/services/directions_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('DirectionsService & DirectionRoute Tests', () {
    const startLoc = LatLng(21.0285, 105.8542); // Hoàn Kiếm, Hà Nội
    const destLoc = LatLng(21.0370, 105.8340); // Ba Đình, Hà Nội

    test('1. DirectionRoute model formatting helpers', () {
      final shortRoute = DirectionRoute(
        targetMemberId: 'mem_1',
        targetMemberName: 'Trang',
        startLocation: startLoc,
        destinationLocation: destLoc,
        points: const [startLoc, destLoc],
        distanceMeters: 650.0,
        durationSeconds: 150.0,
      );

      expect(shortRoute.formattedDistance, equals('650 m'));
      expect(shortRoute.formattedDuration, equals('~3 phút'));
      expect(shortRoute.isOfflineFallback, isFalse);

      final longRoute = DirectionRoute(
        targetMemberId: 'mem_1',
        targetMemberName: 'Trang',
        startLocation: startLoc,
        destinationLocation: destLoc,
        points: const [startLoc, destLoc],
        distanceMeters: 4500.0,
        durationSeconds: 4200.0, // 70 phút = 1h10m
        isOfflineFallback: true,
      );

      expect(longRoute.formattedDistance, equals('4.5 km'));
      expect(longRoute.formattedDuration, equals('~1 giờ 10 phút'));
      expect(longRoute.isOfflineFallback, isTrue);
    });

    test('2. OSRM API success parses GeoJSON coordinates, distance and duration', () async {
      final mockClient = MockClient((request) async {
        expect(request.url.host, equals('router.project-osrm.org'));
        expect(request.url.path, contains('/route/v1/driving/'));

        final responseBody = {
          'code': 'Ok',
          'routes': [
            {
              'distance': 2345.6,
              'duration': 420.0,
              'geometry': {
                'coordinates': [
                  [105.8542, 21.0285],
                  [105.8450, 21.0320],
                  [105.8340, 21.0370],
                ],
                'type': 'LineString',
              },
            }
          ],
        };
        return http.Response(json.encode(responseBody), 200);
      });

      final service = DirectionsService(client: mockClient);
      final route = await service.getRoute(
        start: startLoc,
        destination: destLoc,
        targetMemberId: 'friend_1',
        targetMemberName: 'Thu Trang',
      );

      expect(route.isOfflineFallback, isFalse);
      expect(route.targetMemberId, equals('friend_1'));
      expect(route.targetMemberName, equals('Thu Trang'));
      expect(route.points.length, equals(3));
      expect(route.points.first.latitude, closeTo(21.0285, 0.0001));
      expect(route.points.last.latitude, closeTo(21.0370, 0.0001));
      expect(route.distanceMeters, equals(2345.6));
      expect(route.durationSeconds, equals(420.0));
    });

    test('3. OSRM API failure/network error triggers Haversine offline fallback', () async {
      final mockClient = MockClient((request) async {
        return http.Response('Internal Server Error', 500);
      });

      final service = DirectionsService(client: mockClient);
      final route = await service.getRoute(
        start: startLoc,
        destination: destLoc,
        targetMemberId: 'friend_2',
        targetMemberName: 'Bảo Ngọc',
      );

      expect(route.isOfflineFallback, isTrue);
      expect(route.points.length, equals(2));
      expect(route.points.first, equals(startLoc));
      expect(route.points.last, equals(destLoc));
      expect(route.distanceMeters, greaterThan(1000));
      expect(route.durationSeconds, greaterThan(0));
    });

    test('4. openGoogleMaps launches Universal Directions URL', () async {
      Uri? launchedUri;
      LaunchMode? launchedMode;

      final service = DirectionsService(
        launchUrlFn: (uri, {LaunchMode mode = LaunchMode.platformDefault}) async {
          launchedUri = uri;
          launchedMode = mode;
          return true;
        },
      );

      final success = await service.openGoogleMaps(
        destination: destLoc,
        origin: startLoc,
        label: 'Thu Trang',
      );

      expect(success, isTrue);
      expect(launchedUri, isNotNull);
      expect(launchedUri.toString(), contains('https://www.google.com/maps/dir/'));
      expect(launchedUri.toString(), contains('destination=21.037,105.834'));
      expect(launchedUri.toString(), contains('origin=21.0285,105.8542'));
      expect(launchedUri.toString(), contains('travelmode=driving'));
      expect(launchedMode, equals(LaunchMode.externalApplication));
    });

    test('5. openGoogleMaps falls back to geo: URI when universal URL fails', () async {
      final List<Uri> attemptedUris = [];

      final service = DirectionsService(
        launchUrlFn: (uri, {LaunchMode mode = LaunchMode.platformDefault}) async {
          attemptedUris.add(uri);
          if (uri.scheme == 'https') {
            return false; // Universal URL thất bại
          }
          return true; // Geo URI thành công
        },
      );

      final success = await service.openGoogleMaps(
        destination: destLoc,
        label: 'Người thân',
      );

      expect(success, isTrue);
      expect(attemptedUris.length, equals(2));
      expect(attemptedUris[0].scheme, equals('https'));
      expect(attemptedUris[1].scheme, equals('geo'));
      expect(attemptedUris[1].toString(), contains('21.037,105.834'));
    });

    test('6. AppState direction route management and tab navigation sync', () {
      final appState = AppState();

      expect(appState.activeDirectionRoute, isNull);
      // Giao diện kiểu Bump: tab mặc định là Bản đồ (2).
      expect(appState.selectedNavIndex, equals(2));

      final testRoute = DirectionRoute(
        targetMemberId: 'mem_x',
        targetMemberName: 'Thành viên X',
        startLocation: startLoc,
        destinationLocation: destLoc,
        points: const [startLoc, destLoc],
        distanceMeters: 1200,
        durationSeconds: 300,
      );

      // setDirectionRoute tự động kích hoạt tab 2 (Bản đồ)
      appState.setDirectionRoute(testRoute);
      expect(appState.activeDirectionRoute, equals(testRoute));
      expect(appState.selectedNavIndex, equals(2));

      // clearDirectionRoute xóa route
      appState.clearDirectionRoute();
      expect(appState.activeDirectionRoute, isNull);
    });
  });
}
