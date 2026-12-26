import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/data/services/offline_map_cache_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('OfflineMapCacheService', () {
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

      final wideTiles = OfflineMapCacheService.enumerateTilesForRegion(
        const LatLng(21.0285, 105.8542),
        radiusKm: 30.0,
        minZoom: 13,
        maxZoom: 16,
      );
      expect(wideTiles.length, lessThanOrEqualTo(350));
      expect(wideTiles.length, 350);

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

      final offlineClient = MockClient(
        (_) async => throw http.ClientException('Network unreachable'),
      );
      final firstTile = OfflineMapCacheService.enumerateTilesForRegion(
        const LatLng(21.0285, 105.8542),
        radiusKm: 1.0,
        minZoom: 13,
        maxZoom: 14,
      ).first;

      final cachedBytes = await cache.getOrFetchTileBytes(
        z: firstTile.z,
        x: firstTile.x,
        y: firstTile.y,
        url:
            'https://example.com/${firstTile.z}/${firstTile.x}/${firstTile.y}.png',
        client: offlineClient,
      );
      expect(cachedBytes, equals(fakeTileBytes));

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
}
