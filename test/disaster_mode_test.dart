import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/disaster_mode_service.dart';
import 'package:sos_safe_family/data/services/offline_map_cache_service.dart';
import 'package:sos_safe_family/presentation/screens/disaster_mode_screen.dart';

import 'helper/fake_backend_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('R4.3: OfflineMapCacheService', () {
    test('downloads region tiles <= 350 cap, serves cached tiles offline, and returns fallback PNG for uncached offline tiles', () async {
      final tempDir = await Directory.systemTemp.createTemp('sos_tile_test_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final fakeTileBytes = Uint8List.fromList(
        OfflineMapCacheService.fallbackTilePngBytes,
      );
      var onlineCalls = 0;
      final onlineClient = MockClient((req) async {
        onlineCalls++;
        return http.Response.bytes(fakeTileBytes, 200);
      });

      final cache = OfflineMapCacheService(
        directoryProvider: () async => tempDir,
        httpClient: onlineClient,
      );

      // Wide radius + zoom range -> MUST be capped at <= 350 tiles
      final wideTiles = OfflineMapCacheService.enumerateTilesForRegion(
        const LatLng(21.0285, 105.8542),
        radiusKm: 30.0,
        minZoom: 13,
        maxZoom: 16,
      );
      expect(wideTiles.length, lessThanOrEqualTo(350));
      expect(wideTiles.length, 350);

      // Download smaller region around Hanoi
      final result = await cache.downloadRegion(
        const LatLng(21.0285, 105.8542),
        radiusKm: 1.0,
        minZoom: 13,
        maxZoom: 14,
      );
      expect(result.requestedTiles, greaterThan(0));
      expect(result.downloadedTiles, result.requestedTiles);
      expect(result.totalCachedTiles, result.requestedTiles);
      expect(onlineCalls, result.requestedTiles);

      // Now switch to offline client (throws on any network request)
      final offlineClient = MockClient(
        (_) async => throw http.ClientException('Network unreachable'),
      );
      final firstTile = OfflineMapCacheService.enumerateTilesForRegion(
        const LatLng(21.0285, 105.8542),
        radiusKm: 1.0,
        minZoom: 13,
        maxZoom: 14,
      ).first;

      // Cached tile served cleanly from disk while offline
      final cachedBytes = await cache.getOrFetchTileBytes(
        z: firstTile.z,
        x: firstTile.x,
        y: firstTile.y,
        url: 'https://example.com/${firstTile.z}/${firstTile.x}/${firstTile.y}.png',
        client: offlineClient,
      );
      expect(cachedBytes, equals(fakeTileBytes));

      // Uncached tile when offline returns valid fallback PNG without throwing
      final fallbackBytes = await cache.getOrFetchTileBytes(
        z: 15,
        x: 99999,
        y: 99999,
        url: 'https://example.com/15/99999/99999.png',
        client: offlineClient,
      );
      expect(
        fallbackBytes,
        equals(OfflineMapCacheService.fallbackTilePngBytes),
      );

      cache.dispose();
    });
  });

  group('R4.3: DisasterModeService E2EE & Offline Cache', () {
    test('parent activates E2EE disaster mode, members check in safe/need_help, and offline reload restores cached session', () async {
      final store = FakeBackendStore();
      final parentApi = store.clientFor(uid: 'parent_1', email: 'p@gmail.com');
      final childApi = store.clientFor(uid: 'child_1', email: 'c@gmail.com');
      store.users['parent_1'] = {'uid': 'parent_1', 'displayName': 'Bố'};
      store.users['child_1'] = {'uid': 'child_1', 'displayName': 'Minh'};

      final fam = await parentApi.createFamily('Gia đình Minh', relation: 'Bố');
      final famId = (fam['family'] as Map)['id'].toString();
      await parentApi.addFamilyMember(famId, uid: 'child_1', role: 'child');

      final parentSvc = DisasterModeService(apiProvider: () => parentApi);
      final childSvc = DisasterModeService(apiProvider: () => childApi);

      // Child cannot activate (403 PARENT_ONLY)
      await expectLater(
        () => childSvc.activateDisaster(
          familyId: famId,
          title: 'Bão số 3',
          disasterType: 'storm',
          meetingPointName: 'Nhà văn hóa',
          meetingLat: 21.03,
          meetingLng: 105.85,
        ),
        throwsA(isA<BackendApiException>()),
      );

      // Parent activates with E2EE meeting point
      final session = await parentSvc.activateDisaster(
        familyId: famId,
        title: 'Bão số 3',
        disasterType: 'storm',
        meetingPointName: 'Trường Tiểu học A',
        meetingLat: 21.03123,
        meetingLng: 105.85123,
      );
      expect(session.isActive, isTrue);

      final activateCall = parentApi.recordedCalls.firstWhere(
        (c) => c.method == 'POST' && c.path.endsWith('/disaster/activate'),
      );
      final actJson = jsonEncode(activateCall.body);
      expect(actJson.contains('21.03123'), isFalse);
      expect(actJson.contains('105.85123'), isFalse);
      expect(activateCall.body?['encryptedMeetingPoint'], isA<String>());

      // Child checks in "safe", then "need_help"
      await childSvc.checkIn(
        familyId: famId,
        status: 'safe',
        lat: 21.02991,
        lng: 105.85222,
        note: 'Con đang ở nhà bác',
      );
      final checkinCall = childApi.recordedCalls.firstWhere(
        (c) => c.method == 'POST' && c.path.endsWith('/disaster/checkin'),
      );
      expect(jsonEncode(checkinCall.body).contains('21.02991'), isFalse);

      await parentSvc.checkIn(
        familyId: famId,
        status: 'need_help',
        lat: 21.02777,
        lng: 105.85333,
        note: 'Nước dâng cao',
      );

      final alerts = (await parentApi.getFamilyAlerts(famId))['alerts'] as List;
      expect(
        alerts.any((a) => (a as Map)['type'] == 'disaster_activated'),
        isTrue,
      );
      expect(
        alerts.any((a) => (a as Map)['type'] == 'disaster_need_help'),
        isTrue,
      );
      expect(
        FamilyAlert.fromJson(
          Map<String, dynamic>.from(alerts.first as Map),
        ).typeLabel,
        'Thành viên cần giúp đỡ',
      );

      // Sync latest family check-ins while online so offline cache contains both members
      await parentSvc.fetchStatus(famId);

      // Simulate restart + offline -> fetchStatus restores cached session & checkins
      parentApi.simulateOffline = true;
      final offlineSvc = DisasterModeService(apiProvider: () => parentApi);
      await offlineSvc.fetchStatus(famId);
      expect(offlineSvc.isOfflineCached, isTrue);
      expect(offlineSvc.activeSession?.meetingPointName, 'Trường Tiểu học A');
      expect(offlineSvc.activeSession?.meetingLat, closeTo(21.03123, 0.0001));
      expect(offlineSvc.checkins.length, 2);

      // Restore online and resolve
      parentApi.simulateOffline = false;
      await parentSvc.resolveDisaster(famId);
      expect(parentSvc.isDisasterActive, isFalse);

      parentSvc.dispose();
      childSvc.dispose();
      offlineSvc.dispose();
    });
  });

  group('R4.3: DisasterModeScreen UI', () {
    testWidgets('renders active disaster controls, TÔI ỔN / CẦN GIÚP buttons, offline map & check-in list', (
      WidgetTester tester,
    ) async {
      final store = FakeBackendStore();
      final api = store.clientFor(uid: 'parent_1', email: 'p@gmail.com');
      store.users['parent_1'] = {'uid': 'parent_1', 'displayName': 'Bố'};
      final fam = await api.createFamily('Gia đình Bố', relation: 'Bố');
      final famId = (fam['family'] as Map)['id'].toString();

      final crypto = CryptoService();
      final tileCache = OfflineMapCacheService(
        storage: InMemoryOfflineTileStorage(),
        httpClient: MockClient(
          (_) async => http.Response.bytes(
            OfflineMapCacheService.fallbackTilePngBytes,
            200,
          ),
        ),
      );
      final disasterSvc = DisasterModeService(
        apiProvider: () => api,
        cryptoService: crypto,
      );

      await disasterSvc.activateDisaster(
        familyId: famId,
        title: 'Lũ lụt khu vực A',
        disasterType: 'flood',
        meetingPointName: 'UBND Phường',
        meetingLat: 21.0285,
        meetingLng: 105.8542,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: DisasterModeScreen(
            disasterService: disasterSvc,
            tileCacheService: tileCache,
            familyId: famId,
            isParent: true,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byKey(const Key('disaster_active_banner')), findsOneWidget);
      expect(find.byKey(const Key('disaster_safe_btn')), findsOneWidget);
      expect(find.byKey(const Key('disaster_help_btn')), findsOneWidget);
      expect(find.byKey(const Key('disaster_offline_map')), findsOneWidget);

      await tester.tap(find.byKey(const Key('disaster_safe_btn')));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        find.byKey(const Key('disaster_checkin_row_parent_1')),
        findsOneWidget,
      );

      disasterSvc.dispose();
      tileCache.dispose();
    });
  });
}
