import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/data/services/pinned_http_client.dart';

/// Kết quả tải vùng bản đồ ngoại tuyến (giới hạn tối đa 350 tile).
@immutable
class OfflineRegionDownloadResult {
  const OfflineRegionDownloadResult({
    required this.requestedTiles,
    required this.downloadedTiles,
    required this.skippedCachedTiles,
    required this.failedTiles,
    required this.totalCachedTiles,
    required this.totalBytes,
  });

  final int requestedTiles;
  final int downloadedTiles;
  final int skippedCachedTiles;
  final int failedTiles;
  final int totalCachedTiles;
  final int totalBytes;
}

/// Giao diện lưu trữ tile (đĩa thật trên Android / bộ nhớ RAM trong widget test).
abstract interface class OfflineTileStorage {
  Future<Uint8List?> readTile(int z, int x, int y);
  Future<void> writeTile(int z, int x, int y, Uint8List bytes, int maxTiles);
  Future<({int count, int totalBytes})> getStats();
}

/// Lưu trữ tile trên RAM thuần Dart (an toàn trong `FakeAsync` / `testWidgets`).
class InMemoryOfflineTileStorage implements OfflineTileStorage {
  final Map<String, Uint8List> _tiles = <String, Uint8List>{};
  final List<String> _order = <String>[];

  @override
  Future<Uint8List?> readTile(int z, int x, int y) async =>
      _tiles['${z}_${x}_$y'];

  @override
  Future<void> writeTile(
    int z,
    int x,
    int y,
    Uint8List bytes,
    int maxTiles,
  ) async {
    final key = '${z}_${x}_$y';
    _tiles[key] = bytes;
    _order.remove(key);
    _order.add(key);
    while (_order.length > maxTiles) {
      final evicted = _order.removeAt(0);
      _tiles.remove(evicted);
    }
  }

  @override
  Future<({int count, int totalBytes})> getStats() async {
    var total = 0;
    for (final b in _tiles.values) {
      total += b.length;
    }
    return (count: _tiles.length, totalBytes: total);
  }
}

/// Dịch vụ lưu trữ bền vững tile bản đồ ngoại tuyến (`z_x_y.png`) qua `MethodChannel("vn.atbm.sos/storage")`.
class OfflineMapCacheService extends ChangeNotifier {
  OfflineMapCacheService({
    this.directoryProvider,
    MethodChannel? storageChannel,
    http.Client? httpClient,
    OfflineTileStorage? storage,
    this.maxCachedTiles = maxTileCap,
  })  : _storageChannel =
            storageChannel ?? const MethodChannel('vn.atbm.sos/storage'),
        _httpClient = httpClient ?? createPinnedHttpClient(),
        _ownsHttpClient = httpClient == null,
        _customStorage = storage;

  static const int maxTileCap = 350;

  /// Ảnh PNG dự phòng hợp lệ (từ `TileProvider.transparentImage`) khi mất mạng và tile chưa cache.
  static Uint8List get fallbackTilePngBytes => TileProvider.transparentImage;

  final Future<Directory> Function()? directoryProvider;
  final MethodChannel _storageChannel;
  final http.Client _httpClient;
  final bool _ownsHttpClient;
  final OfflineTileStorage? _customStorage;
  final int maxCachedTiles;

  Directory? _resolvedDir;
  int _cachedTileCount = 0;
  int _cachedTotalBytes = 0;
  bool _isDisposed = false;

  int get cachedTileCount => _cachedTileCount;
  int get cachedTotalBytes => _cachedTotalBytes;

  Future<Directory> resolveCacheDirectory() async {
    if (_customStorage != null) {
      await _refreshStats();
      return Directory.systemTemp;
    }
    if (_resolvedDir != null) return _resolvedDir!;
    if (directoryProvider != null) {
      final d = await directoryProvider!();
      if (!await d.exists()) await d.create(recursive: true);
      _resolvedDir = d;
      await _refreshStats();
      return d;
    }

    try {
      final path = await _storageChannel.invokeMethod<String>(
        'getOfflineTileDirectory',
      );
      if (path != null && path.trim().isNotEmpty) {
        final d = Directory(path.trim());
        if (!await d.exists()) await d.create(recursive: true);
        _resolvedDir = d;
        await _refreshStats();
        return d;
      }
    } catch (e) {
      debugPrint('[OfflineMapCacheService] native dir fallback: $e');
    }

    final fallback = Directory(
      '${Directory.systemTemp.path}/sos_offline_tiles',
    );
    if (!await fallback.exists()) await fallback.create(recursive: true);
    _resolvedDir = fallback;
    await _refreshStats();
    return fallback;
  }

  Future<File> _tileFile(int z, int x, int y) async {
    final dir = await resolveCacheDirectory();
    return File('${dir.path}/${z}_${x}_$y.png');
  }

  Future<Uint8List?> readCachedTile(int z, int x, int y) async {
    if (_customStorage != null) {
      return _customStorage.readTile(z, x, y);
    }
    try {
      final file = await _tileFile(z, x, y);
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        if (bytes.isNotEmpty) return bytes;
      }
    } catch (_) {}
    return null;
  }

  Future<void> writeCachedTile(int z, int x, int y, Uint8List bytes) async {
    if (bytes.isEmpty) return;
    if (_customStorage != null) {
      await _customStorage.writeTile(z, x, y, bytes, maxCachedTiles);
      await _refreshStats();
      if (!_isDisposed) notifyListeners();
      return;
    }
    final dir = await resolveCacheDirectory();
    final file = File('${dir.path}/${z}_${x}_$y.png');
    await file.writeAsBytes(bytes, flush: true);
    await _enforceCap(dir);
    await _refreshStats();
    if (!_isDisposed) notifyListeners();
  }

  Future<void> _enforceCap(Directory dir) async {
    try {
      final files = await dir
          .list()
          .where((e) => e is File && e.path.endsWith('.png'))
          .cast<File>()
          .toList();
      if (files.length <= maxCachedTiles) return;
      final stats = <({File file, DateTime modified})>[];
      for (final f in files) {
        final st = await f.stat();
        stats.add((file: f, modified: st.modified));
      }
      stats.sort((a, b) => a.modified.compareTo(b.modified));
      final excess = stats.length - maxCachedTiles;
      for (var i = 0; i < excess; i++) {
        await stats[i].file.delete().catchError((_) => stats[i].file);
      }
    } catch (_) {}
  }

  Future<void> _refreshStats() async {
    if (_customStorage != null) {
      final st = await _customStorage.getStats();
      _cachedTileCount = st.count;
      _cachedTotalBytes = st.totalBytes;
      return;
    }
    try {
      final dir = _resolvedDir;
      if (dir == null || !await dir.exists()) {
        _cachedTileCount = 0;
        _cachedTotalBytes = 0;
        return;
      }
      var count = 0;
      var total = 0;
      await for (final entity in dir.list()) {
        if (entity is File && entity.path.endsWith('.png')) {
          count++;
          total += await entity.length();
        }
      }
      _cachedTileCount = count;
      _cachedTotalBytes = total;
    } catch (_) {}
  }

  /// Đọc từ đĩa nếu có; nếu chưa có thì tải qua [http.Client] và lưu cache;
  /// nếu mất mạng thì trả về PNG dự phòng hợp lệ để không làm sập `FlutterMap`.
  Future<Uint8List> getOrFetchTileBytes({
    required int z,
    required int x,
    required int y,
    required String url,
    Map<String, String> headers = const <String, String>{},
    http.Client? client,
  }) async {
    final cached = await readCachedTile(z, x, y);
    if (cached != null) return cached;

    final activeClient = client ?? _httpClient;
    try {
      final resp = await activeClient
          .get(Uri.parse(url), headers: headers)
          .timeout(const Duration(seconds: 6));
      if (resp.statusCode == 200 && resp.bodyBytes.isNotEmpty) {
        await writeCachedTile(z, x, y, resp.bodyBytes);
        return resp.bodyBytes;
      }
    } catch (_) {
      // Mất mạng / timeout -> trả fallback PNG hợp lệ
    }
    return fallbackTilePngBytes;
  }

  static (int, int) _latLngToTile(double lat, double lng, int zoom) {
    final n = pow(2.0, zoom).toDouble();
    final x = ((lng + 180.0) / 360.0 * n).floor().clamp(0, (1 << zoom) - 1);
    final latRad = lat * pi / 180.0;
    final y =
        ((1.0 - log(tan(latRad) + 1.0 / cos(latRad)) / pi) / 2.0 * n)
            .floor()
            .clamp(0, (1 << zoom) - 1);
    return (x, y);
  }

  static List<({int z, int x, int y})> enumerateTilesForRegion(
    LatLng center, {
    double radiusKm = 3.0,
    int minZoom = 13,
    int maxZoom = 15,
    int cap = maxTileCap,
  }) {
    final latDelta = radiusKm / 111.0;
    final cosLat = max(0.2, cos(center.latitude * pi / 180.0).abs());
    final lngDelta = radiusKm / (111.0 * cosLat);

    final minLat = (center.latitude - latDelta).clamp(-85.0, 85.0);
    final maxLat = (center.latitude + latDelta).clamp(-85.0, 85.0);
    final minLng = (center.longitude - lngDelta).clamp(-180.0, 180.0);
    final maxLng = (center.longitude + lngDelta).clamp(-180.0, 180.0);

    final tiles = <({int z, int x, int y})>[];
    for (var z = minZoom; z <= maxZoom; z++) {
      final (x1, y1) = _latLngToTile(maxLat, minLng, z);
      final (x2, y2) = _latLngToTile(minLat, maxLng, z);
      final xMin = min(x1, x2);
      final xMax = max(x1, x2);
      final yMin = min(y1, y2);
      final yMax = max(y1, y2);
      for (var x = xMin; x <= xMax; x++) {
        for (var y = yMin; y <= yMax; y++) {
          tiles.add((z: z, x: x, y: y));
          if (tiles.length >= cap) return tiles;
        }
      }
    }
    return tiles;
  }

  /// Tải trước tối đa `350` tile quanh [center] để sử dụng khi mất mạng.
  Future<OfflineRegionDownloadResult> downloadRegion(
    LatLng center, {
    double radiusKm = 3.0,
    int minZoom = 13,
    int maxZoom = 15,
    http.Client? client,
    String urlTemplate = 'https://mt0.google.com/vt/lyrs=m&hl=vi&x={x}&y={y}&z={z}',
  }) async {
    await resolveCacheDirectory();
    final cap = min(maxCachedTiles, maxTileCap);
    final tiles = enumerateTilesForRegion(
      center,
      radiusKm: radiusKm,
      minZoom: minZoom,
      maxZoom: maxZoom,
      cap: cap,
    );
    final activeClient = client ?? _httpClient;
    var downloaded = 0;
    var skipped = 0;
    var failed = 0;

    for (final t in tiles) {
      final existing = await readCachedTile(t.z, t.x, t.y);
      if (existing != null) {
        skipped++;
        continue;
      }
      final url = urlTemplate
          .replaceAll('{z}', '${t.z}')
          .replaceAll('{x}', '${t.x}')
          .replaceAll('{y}', '${t.y}');
      try {
        final resp = await activeClient
            .get(Uri.parse(url))
            .timeout(const Duration(seconds: 6));
        if (resp.statusCode == 200 && resp.bodyBytes.isNotEmpty) {
          await writeCachedTile(t.z, t.x, t.y, resp.bodyBytes);
          downloaded++;
        } else {
          failed++;
        }
      } catch (_) {
        failed++;
      }
    }

    await _refreshStats();
    if (!_isDisposed) notifyListeners();
    return OfflineRegionDownloadResult(
      requestedTiles: tiles.length,
      downloadedTiles: downloaded,
      skippedCachedTiles: skipped,
      failedTiles: failed,
      totalCachedTiles: _cachedTileCount,
      totalBytes: _cachedTotalBytes,
    );
  }

  OfflineCachingTileProvider tileProvider() =>
      OfflineCachingTileProvider(cacheService: this);

  @override
  void dispose() {
    _isDisposed = true;
    if (_ownsHttpClient) {
      _httpClient.close();
    }
    super.dispose();
  }
}

/// `TileProvider` cho `flutter_map` đọc từ bộ nhớ đệm đĩa và tự fallback khi mất mạng.
class OfflineCachingTileProvider extends TileProvider {
  OfflineCachingTileProvider({
    required this.cacheService,
    super.headers,
  });

  final OfflineMapCacheService cacheService;

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    final url = getTileUrl(coordinates, options);
    return _OfflineTileImageProvider(
      z: coordinates.z,
      x: coordinates.x,
      y: coordinates.y,
      url: url,
      headers: headers,
      cacheService: cacheService,
    );
  }
}

@immutable
class _OfflineTileImageProvider extends ImageProvider<_OfflineTileImageProvider> {
  const _OfflineTileImageProvider({
    required this.z,
    required this.x,
    required this.y,
    required this.url,
    required this.headers,
    required this.cacheService,
  });

  final int z;
  final int x;
  final int y;
  final String url;
  final Map<String, String> headers;
  final OfflineMapCacheService cacheService;

  @override
  Future<_OfflineTileImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) => SynchronousFuture<_OfflineTileImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    _OfflineTileImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(decode),
      scale: 1.0,
    );
  }

  Future<ui.Codec> _loadAsync(ImageDecoderCallback decode) async {
    final bytes = await cacheService.getOrFetchTileBytes(
      z: z,
      x: x,
      y: y,
      url: url,
      headers: headers,
    );
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      return await decode(buffer);
    } catch (_) {
      final fallbackBuffer = await ui.ImmutableBuffer.fromUint8List(
        OfflineMapCacheService.fallbackTilePngBytes,
      );
      return decode(fallbackBuffer);
    }
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _OfflineTileImageProvider &&
          z == other.z &&
          x == other.x &&
          y == other.y;

  @override
  int get hashCode => Object.hash(z, x, y);
}
