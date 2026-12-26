import 'dart:async';
import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

class SafeZoneTargetOption {
  const SafeZoneTargetOption({
    required this.uid,
    required this.name,
    this.location,
  });

  final String uid;
  final String name;
  final LatLng? location;
}

class SafeZonePickerResult {
  const SafeZonePickerResult({
    required this.name,
    required this.zoneType,
    required this.center,
    required this.radiusKm,
    this.maxOutsideMinutes = 0,
    this.targetUid,
  });

  final String name;
  final String zoneType; // 'home' | 'school' | 'custom'
  final LatLng center;
  final double radiusKm;
  final int maxOutsideMinutes;
  final String? targetUid;
}

class _PlaceSuggestion {
  const _PlaceSuggestion({
    required this.title,
    required this.subtitle,
    required this.fullText,
    this.point,
    this.magicKey,
  });

  final String title;
  final String subtitle;
  final String fullText;
  final LatLng? point;
  final String? magicKey;
}

/// Modal chọn tọa độ tâm vùng an toàn trực tiếp trên bản đồ + tìm kiếm địa chỉ
/// + định vị GPS hiện tại + bán kính (km).
Future<SafeZonePickerResult?> showSafeZonePickerSheet({
  required BuildContext context,
  required String targetName,
  String? initialTargetUid,
  List<SafeZoneTargetOption>? targetOptions,
  LatLng? initialCenter,
  LatLng? targetMemberLocation,
  LatLng? myLocation,
  String initialName = '',
  String initialZoneType = 'home',
  double initialRadiusKm = 0.3,
  int initialMaxOutsideMinutes = 5,
}) {
  return showModalBottomSheet<SafeZonePickerResult>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _SafeZonePickerSheet(
      targetName: targetName,
      initialTargetUid: initialTargetUid,
      targetOptions: targetOptions,
      initialCenter:
          initialCenter ??
          myLocation ??
          targetMemberLocation ??
          const LatLng(21.0285, 105.8542),
      targetMemberLocation: targetMemberLocation,
      myLocation: myLocation,
      initialName: initialName,
      initialZoneType: initialZoneType,
      initialRadiusKm: initialRadiusKm,
      initialMaxOutsideMinutes: initialMaxOutsideMinutes,
    ),
  );
}

class _SafeZonePickerSheet extends StatefulWidget {
  const _SafeZonePickerSheet({
    required this.targetName,
    this.initialTargetUid,
    this.targetOptions,
    required this.initialCenter,
    this.targetMemberLocation,
    this.myLocation,
    required this.initialName,
    required this.initialZoneType,
    required this.initialRadiusKm,
    required this.initialMaxOutsideMinutes,
  });

  final String targetName;
  final String? initialTargetUid;
  final List<SafeZoneTargetOption>? targetOptions;
  final LatLng initialCenter;
  final LatLng? targetMemberLocation;
  final LatLng? myLocation;
  final String initialName;
  final String initialZoneType;
  final double initialRadiusKm;
  final int initialMaxOutsideMinutes;

  @override
  State<_SafeZonePickerSheet> createState() => _SafeZonePickerSheetState();
}

class _SafeZonePickerSheetState extends State<_SafeZonePickerSheet> {
  final MapController _mapController = MapController();
  late final TextEditingController _nameController;
  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounce;

  late String _zoneType;
  late LatLng _center;
  late double _radiusKm;
  late int _maxOutsideMinutes;
  String? _selectedTargetUid;

  bool _searching = false;
  bool _locatingGps = false;
  String? _searchError;
  String? _resolvedAddress;
  List<_PlaceSuggestion> _suggestions = const [];
  int _searchSeq = 0;

  @override
  void initState() {
    super.initState();
    _zoneType = widget.initialZoneType;
    _center = widget.initialCenter;
    _radiusKm = widget.initialRadiusKm.clamp(0.1, 30.0);
    _maxOutsideMinutes = widget.initialMaxOutsideMinutes.clamp(0, 1440);
    _selectedTargetUid =
        widget.initialTargetUid ??
        (widget.targetOptions != null && widget.targetOptions!.isNotEmpty
            ? widget.targetOptions!.first.uid
            : null);
    final defaultTitle = widget.initialName.trim().isNotEmpty
        ? widget.initialName.trim()
        : (_zoneType == 'home'
              ? 'Nhà riêng'
              : (_zoneType == 'school' ? 'Trường học' : 'Vị trí an toàn'));
    _nameController = TextEditingController(text: defaultTitle);
    unawaited(_reverseGeocode(_center));
  }

  SafeZoneTargetOption? get _currentTargetOption {
    final opts = widget.targetOptions;
    if (opts == null || opts.isEmpty) return null;
    for (final o in opts) {
      if (o.uid == _selectedTargetUid) return o;
    }
    return opts.first;
  }

  String get _effectiveTargetName =>
      _currentTargetOption?.name ?? widget.targetName;

  LatLng? get _effectiveTargetLocation =>
      _currentTargetOption?.location ?? widget.targetMemberLocation;

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _nameController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  String _formatRadiusLabel(double km) {
    if (km < 1.0) return '${(km * 1000).round()} m';
    return '${km.toStringAsFixed(1)} km';
  }

  void _selectPreset(String label, String type) {
    setState(() {
      _zoneType = type;
      _nameController.text = label;
    });
  }

  void _moveCenter(LatLng point, {double? zoom, String? knownAddress}) {
    setState(() {
      _center = point;
      if (knownAddress != null) {
        _resolvedAddress = knownAddress;
      }
    });
    _mapController.move(point, zoom ?? _mapController.camera.zoom);
    if (knownAddress == null) {
      unawaited(_reverseGeocode(point));
    }
  }

  void _zoomBy(double delta) {
    final nextZoom = (_mapController.camera.zoom + delta).clamp(4.0, 19.0);
    _mapController.move(_mapController.camera.center, nextZoom);
  }

  void _onSearchChanged(String query) {
    _searchDebounce?.cancel();
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      _searchSeq++;
      setState(() {
        _suggestions = const [];
        _searchError = null;
        _searching = false;
      });
      return;
    }
    if (trimmed.length < 2) return;
    _searchDebounce = Timer(const Duration(milliseconds: 250), () {
      unawaited(_performSearch(trimmed));
    });
  }

  String _cleanVietnamAddress(String raw) {
    return raw
        .replaceAll(RegExp(r',?\s*VNM$', caseSensitive: false), '')
        .replaceAll(RegExp(r',?\s*Việt Nam$', caseSensitive: false), '')
        .replaceAll(RegExp(r',\s*\d{5,6}(?=,|$)'), '')
        .trim();
  }

  Future<List<_PlaceSuggestion>> _searchArcGis(String query) async {
    final uri = Uri.https(
      'geocode.arcgis.com',
      '/arcgis/rest/services/World/GeocodeServer/suggest',
      {
        'text': query,
        'location':
            '${_center.longitude.toStringAsFixed(5)},${_center.latitude.toStringAsFixed(5)}',
        'countryCode': 'VNM',
        'maxSuggestions': '6',
        'f': 'json',
      },
    );
    final resp = await http
        .get(uri, headers: const {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 5));
    if (resp.statusCode != 200) return const [];
    final data = jsonDecode(resp.body);
    final raw = data is Map ? data['suggestions'] : null;
    if (raw is! List) return const [];
    final out = <_PlaceSuggestion>[];
    for (final item in raw.whereType<Map>()) {
      final text = (item['text'] ?? '').toString().trim();
      final magicKey = (item['magicKey'] ?? '').toString().trim();
      if (text.isEmpty || magicKey.isEmpty) continue;
      final cleaned = _cleanVietnamAddress(text);
      final parts = cleaned
          .split(',')
          .map((p) => p.trim())
          .where((p) => p.isNotEmpty)
          .toList();
      final title = parts.isNotEmpty ? parts.first : cleaned;
      final subtitle = parts.length > 1 ? parts.skip(1).join(', ') : cleaned;
      out.add(
        _PlaceSuggestion(
          title: title,
          subtitle: subtitle,
          fullText: text,
          magicKey: magicKey,
        ),
      );
    }
    return out;
  }

  Future<List<_PlaceSuggestion>> _searchPhoton(String query) async {
    final uri = Uri.https('photon.komoot.io', '/api/', {
      'q': query,
      'lat': _center.latitude.toStringAsFixed(5),
      'lon': _center.longitude.toStringAsFixed(5),
      'limit': '6',
    });
    final resp = await http
        .get(uri, headers: const {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 5));
    if (resp.statusCode != 200) return const [];
    final data = jsonDecode(resp.body);
    final features = data is Map ? data['features'] : null;
    if (features is! List) return const [];
    final out = <_PlaceSuggestion>[];
    for (final f in features.whereType<Map>()) {
      final geom = f['geometry'];
      final coords = geom is Map ? geom['coordinates'] : null;
      if (coords is! List || coords.length < 2) continue;
      final lon = (coords[0] as num?)?.toDouble();
      final lat = (coords[1] as num?)?.toDouble();
      if (lat == null || lon == null) continue;
      final props = f['properties'] is Map ? f['properties'] as Map : const {};
      final name = (props['name'] ?? props['street'] ?? '').toString().trim();
      final subParts = <String>[
        if ((props['housenumber'] ?? '').toString().isNotEmpty &&
            (props['street'] ?? '').toString().isNotEmpty)
          '${props['housenumber']} ${props['street']}'
        else if ((props['street'] ?? '').toString().isNotEmpty &&
            props['street'] != name)
          '${props['street']}',
        if ((props['district'] ?? '').toString().isNotEmpty)
          '${props['district']}',
        if ((props['city'] ?? '').toString().isNotEmpty) '${props['city']}',
        if ((props['state'] ?? '').toString().isNotEmpty &&
            props['state'] != props['city'])
          '${props['state']}',
      ];
      final title = name.isNotEmpty
          ? name
          : (subParts.isNotEmpty ? subParts.first : query);
      final subtitle = subParts.join(', ');
      out.add(
        _PlaceSuggestion(
          title: title,
          subtitle: subtitle.isNotEmpty ? subtitle : title,
          fullText: subtitle.isNotEmpty ? '$title, $subtitle' : title,
          point: LatLng(lat, lon),
        ),
      );
    }
    return out;
  }

  Future<void> _performSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty || !mounted) return;
    final seq = ++_searchSeq;
    setState(() {
      _searching = true;
      _searchError = null;
    });
    List<_PlaceSuggestion> results = const [];
    bool anyNetworkSuccess = false;

    try {
      results = await _searchArcGis(trimmed);
      anyNetworkSuccess = true;
    } catch (_) {}

    if (results.isEmpty && mounted && seq == _searchSeq) {
      try {
        results = await _searchPhoton(trimmed);
        anyNetworkSuccess = true;
      } catch (_) {}
    }

    if (!mounted || seq != _searchSeq) return;
    setState(() {
      _searching = false;
      _suggestions = results;
      _searchError = results.isEmpty
          ? (anyNetworkSuccess
                ? 'Không thấy địa điểm phù hợp. Thử nhập thêm tên quận/thành phố.'
                : 'Không kết nối được dịch vụ tìm kiếm bản đồ. Kiểm tra mạng trên điện thoại.')
          : null;
    });
  }

  Future<void> _selectSuggestion(_PlaceSuggestion s) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _suggestions = const [];
      _searchError = null;
      _searchController.text = s.title;
      _searching = s.point == null;
    });
    if (s.point != null) {
      _moveCenter(
        s.point!,
        zoom: 16.5,
        knownAddress: _cleanVietnamAddress(s.fullText),
      );
      return;
    }
    if (s.magicKey != null) {
      try {
        final uri = Uri.https(
          'geocode.arcgis.com',
          '/arcgis/rest/services/World/GeocodeServer/findAddressCandidates',
          {
            'SingleLine': s.fullText,
            'magicKey': s.magicKey!,
            'countryCode': 'VNM',
            'maxLocations': '1',
            'f': 'json',
          },
        );
        final resp = await http
            .get(uri, headers: const {'Accept': 'application/json'})
            .timeout(const Duration(seconds: 5));
        if (!mounted) return;
        if (resp.statusCode == 200) {
          final data = jsonDecode(resp.body);
          final candidates = data is Map ? data['candidates'] : null;
          if (candidates is List && candidates.isNotEmpty) {
            final first = candidates.first;
            final loc = first is Map ? first['location'] : null;
            final x = (loc is Map ? loc['x'] as num? : null)?.toDouble();
            final y = (loc is Map ? loc['y'] as num? : null)?.toDouble();
            if (x != null && y != null) {
              setState(() => _searching = false);
              _moveCenter(
                LatLng(y, x),
                zoom: 16.5,
                knownAddress: _cleanVietnamAddress(s.fullText),
              );
              return;
            }
          }
        }
      } catch (_) {}
      if (mounted) {
        setState(() {
          _searching = false;
          _searchError = 'Không lấy được tọa độ của địa điểm vừa chọn.';
        });
      }
    }
  }

  Future<void> _reverseGeocode(LatLng point) async {
    try {
      final uri = Uri.https(
        'geocode.arcgis.com',
        '/arcgis/rest/services/World/GeocodeServer/reverseGeocode',
        {
          'location':
              '${point.longitude.toStringAsFixed(6)},${point.latitude.toStringAsFixed(6)}',
          'langCode': 'vi',
          'f': 'json',
        },
      );
      final resp = await http
          .get(uri, headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 5));
      if (!mounted) return;
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        final addr = data is Map ? data['address'] : null;
        final label = addr is Map
            ? (addr['LongLabel'] ?? addr['Match_addr'] ?? '').toString().trim()
            : '';
        final cleaned = _cleanVietnamAddress(label);
        if (mounted && cleaned.isNotEmpty) {
          setState(() => _resolvedAddress = cleaned);
          return;
        }
      }
    } catch (_) {
      // Bỏ qua lỗi reverse geocode, vẫn giữ tọa độ chuẩn.
    }
  }

  Future<void> _locateCurrentGps() async {
    if (_locatingGps) return;
    setState(() => _locatingGps = true);
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (widget.myLocation != null) {
          _moveCenter(widget.myLocation!, zoom: 16);
          return;
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Vui lòng bật GPS (Vị trí) trên điện thoại.'),
            ),
          );
        }
        return;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (widget.myLocation != null) {
          _moveCenter(widget.myLocation!, zoom: 16);
          return;
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Chưa có quyền truy cập vị trí GPS.'),
            ),
          );
        }
        return;
      }

      Position? pos;
      try {
        pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
          ),
        ).timeout(const Duration(seconds: 6));
      } catch (_) {
        pos = await Geolocator.getLastKnownPosition();
      }

      if (!mounted) return;
      if (pos != null) {
        _moveCenter(LatLng(pos.latitude, pos.longitude), zoom: 16.5);
      } else if (widget.myLocation != null) {
        _moveCenter(widget.myLocation!, zoom: 16.5);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Chưa lấy được tọa độ GPS. Hãy thử lại sau vài giây.'),
          ),
        );
      }
    } catch (_) {
      if (mounted && widget.myLocation != null) {
        _moveCenter(widget.myLocation!, zoom: 16.5);
      }
    } finally {
      if (mounted) setState(() => _locatingGps = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final height = MediaQuery.of(context).size.height * 0.92;
    return Container(
      height: height,
      decoration: const BoxDecoration(
        color: Color(0xFFF5F6FA),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 40,
              height: 4.5,
              decoration: BoxDecoration(
                color: const Color(0xFFD1D5DB),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 6),
              child: Row(
                children: [
                  const Icon(
                    Icons.shield_rounded,
                    color: Color(0xFF5145CB),
                    size: 22,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Thiết lập vùng an toàn',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          'Giám sát: $_effectiveTargetName',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: Color(0xFF656681),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      CupertinoIcons.xmark_circle_fill,
                      color: Color(0xFFCBD5E1),
                      size: 26,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(16, 4, 16, 16 + bottomInset),
                children: [
                  // 1. Ô tìm kiếm địa chỉ / địa điểm
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFDFDFF0)),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.04),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: TextField(
                      key: const Key('safe_zone_search_field'),
                      controller: _searchController,
                      textInputAction: TextInputAction.search,
                      onChanged: _onSearchChanged,
                      onSubmitted: (v) => unawaited(_performSearch(v)),
                      decoration: InputDecoration(
                        hintText: 'Tìm địa chỉ, trường học, nhà ông bà...',
                        hintStyle: const TextStyle(
                          fontSize: 14,
                          color: Color(0xFFA5A5C3),
                        ),
                        prefixIcon: const Icon(
                          Icons.search_rounded,
                          color: Color(0xFF5145CB),
                        ),
                        suffixIcon: _searching
                            ? const Padding(
                                padding: EdgeInsets.all(12),
                                child: SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                              )
                            : (_searchController.text.isNotEmpty
                                  ? IconButton(
                                      icon: const Icon(
                                        Icons.close_rounded,
                                        size: 20,
                                      ),
                                      onPressed: () {
                                        _searchController.clear();
                                        _onSearchChanged('');
                                      },
                                    )
                                  : IconButton(
                                      tooltip: 'Tìm kiếm',
                                      icon: const Icon(
                                        Icons.arrow_forward_rounded,
                                        size: 20,
                                        color: Color(0xFF656681),
                                      ),
                                      onPressed: () => unawaited(
                                        _performSearch(_searchController.text),
                                      ),
                                    )),
                        border: InputBorder.none,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 14,
                        ),
                      ),
                    ),
                  ),
                  if (_searchError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6, left: 4),
                      child: Text(
                        _searchError!,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFFDC2626),
                        ),
                      ),
                    ),
                  if (_suggestions.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Container(
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFFDFDFF0)),
                      ),
                      child: Column(
                        children: [
                          for (int i = 0; i < _suggestions.length; i++) ...[
                            if (i > 0)
                              const Divider(height: 1, indent: 44),
                            ListTile(
                              dense: true,
                              leading: const Icon(
                                Icons.location_on_rounded,
                                color: Color(0xFF5145CB),
                                size: 20,
                              ),
                              title: Text(
                                _suggestions[i].title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13.5,
                                ),
                              ),
                              subtitle: Text(
                                _suggestions[i].subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12),
                              ),
                              onTap: () => unawaited(
                                _selectSuggestion(_suggestions[i]),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),

                  // 2. Bản đồ lớn + nút Định vị GPS hiện tại + Zoom +/-
                  ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: SizedBox(
                      height: 290,
                      child: Stack(
                        children: [
                          FlutterMap(
                            mapController: _mapController,
                            options: MapOptions(
                              initialCenter: _center,
                              initialZoom: 15.0,
                              onTap: (_, point) => _moveCenter(point),
                            ),
                            children: [
                              TileLayer(
                                urlTemplate:
                                    'https://mt1.google.com/vt/lyrs=m&hl=vi&x={x}&y={y}&z={z}',
                                userAgentPackageName:
                                    'vn.atbm.sos.sos_safe_family',
                              ),
                              CircleLayer(
                                circles: [
                                  CircleMarker(
                                    point: _center,
                                    radius: _radiusKm * 1000.0,
                                    useRadiusInMeter: true,
                                    color: const Color(0xFF5145CB)
                                        .withValues(alpha: 0.18),
                                    borderColor: const Color(0xFF5145CB),
                                    borderStrokeWidth: 2.2,
                                  ),
                                ],
                              ),
                              MarkerLayer(
                                markers: [
                                  Marker(
                                    point: _center,
                                    width: 44,
                                    height: 44,
                                    child: Container(
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF5145CB),
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: Colors.white,
                                          width: 2.5,
                                        ),
                                        boxShadow: [
                                          BoxShadow(
                                            color: Colors.black.withValues(
                                              alpha: 0.25,
                                            ),
                                            blurRadius: 6,
                                          ),
                                        ],
                                      ),
                                      child: Icon(
                                        _zoneType == 'home'
                                            ? Icons.home_rounded
                                            : (_zoneType == 'school'
                                                  ? Icons.school_rounded
                                                  : Icons.location_pin),
                                        color: Colors.white,
                                        size: 22,
                                      ),
                                    ),
                                  ),
                                  if (_effectiveTargetLocation != null)
                                    Marker(
                                      point: _effectiveTargetLocation!,
                                      width: 24,
                                      height: 24,
                                      child: Container(
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF22C55E),
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: Colors.white,
                                            width: 2.5,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                          // Nhắc chạm bản đồ
                          Positioned(
                            top: 10,
                            left: 10,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.65),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.touch_app_rounded,
                                    color: Colors.white,
                                    size: 13,
                                  ),
                                  SizedBox(width: 4),
                                  Text(
                                    'Chạm bản đồ để đặt tâm',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          // Cụm nút Zoom +/- & GPS nổi bên phải bản đồ
                          Positioned(
                            right: 10,
                            bottom: 10,
                            child: Column(
                              children: [
                                _MapIconBtn(
                                  tooltip: 'Phóng to',
                                  icon: Icons.add_rounded,
                                  onTap: () => _zoomBy(1),
                                ),
                                const SizedBox(height: 6),
                                _MapIconBtn(
                                  tooltip: 'Thu nhỏ',
                                  icon: Icons.remove_rounded,
                                  onTap: () => _zoomBy(-1),
                                ),
                                const SizedBox(height: 8),
                                _MapIconBtn(
                                  key: const Key('safe_zone_my_gps_btn'),
                                  tooltip: 'Vị trí hiện tại của tôi',
                                  icon: Icons.my_location_rounded,
                                  color: const Color(0xFF5145CB),
                                  loading: _locatingGps,
                                  onTap: _locateCurrentGps,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),

                  // Địa chỉ đang chọn + nút nhảy nhanh về vị trí hiện tại / vị trí con
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFDFDFF0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(
                              Icons.place_rounded,
                              size: 18,
                              color: Color(0xFF5145CB),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                _resolvedAddress ??
                                    'Tọa độ: ${_center.latitude.toStringAsFixed(5)}, ${_center.longitude.toStringAsFixed(5)}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF272745),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            ActionChip(
                              avatar: _locatingGps
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.my_location_rounded,
                                      size: 16,
                                      color: Color(0xFF5145CB),
                                    ),
                              label: const Text(
                                'Vị trí hiện tại',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              backgroundColor: const Color(0xFFECEAFF),
                              side: BorderSide.none,
                              visualDensity: VisualDensity.compact,
                              onPressed: _locateCurrentGps,
                            ),
                            if (_effectiveTargetLocation != null)
                              ActionChip(
                                avatar: const Icon(
                                  Icons.child_care_rounded,
                                  size: 16,
                                  color: Color(0xFF16A34A),
                                ),
                                label: Text(
                                  'Vị trí của $_effectiveTargetName',
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                backgroundColor: const Color(0xFFF0FDF4),
                                side: BorderSide.none,
                                visualDensity: VisualDensity.compact,
                                onPressed: () => _moveCenter(
                                  _effectiveTargetLocation!,
                                  zoom: 16.5,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),

                  // 3. Chọn con áp dụng (nếu nhà có nhiều con)
                  if (widget.targetOptions != null &&
                      widget.targetOptions!.length > 1) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFFDFDFF0)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Áp dụng giám sát cho:',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF393957),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: widget.targetOptions!.map((opt) {
                              final isSelected = opt.uid == _selectedTargetUid;
                              return ChoiceChip(
                                avatar: const Icon(
                                  Icons.person_rounded,
                                  size: 16,
                                ),
                                label: Text(opt.name),
                                selected: isSelected,
                                visualDensity: VisualDensity.compact,
                                onSelected: (_) {
                                  setState(() {
                                    _selectedTargetUid = opt.uid;
                                  });
                                },
                              );
                            }).toList(),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],

                  // 4. Tên vùng an toàn + gợi ý nhanh
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFDFDFF0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        TextField(
                          controller: _nameController,
                          decoration: InputDecoration(
                            labelText: 'Tên vùng an toàn',
                            hintText: 'Ví dụ: Nhà riêng, Nhà ông bà, Trường học...',
                            filled: true,
                            fillColor: const Color(0xFFF8FAFC),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 12,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(
                                color: Color(0xFFDFDFF0),
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: const BorderSide(
                                color: Color(0xFFDFDFF0),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final preset in const <(String, String)>[
                              ('Nhà riêng', 'home'),
                              ('Nhà ông bà nội', 'home'),
                              ('Nhà ông bà ngoại', 'home'),
                              ('Nhà họ hàng', 'custom'),
                              ('Trường học', 'school'),
                              ('Lớp học thêm', 'school'),
                            ])
                              ChoiceChip(
                                visualDensity: VisualDensity.compact,
                                label: Text(
                                  preset.$1,
                                  style: const TextStyle(fontSize: 12),
                                ),
                                selected:
                                    _nameController.text.trim() == preset.$1,
                                onSelected: (_) =>
                                    _selectPreset(preset.$1, preset.$2),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),

                  // 5. Bán kính & Thời gian báo
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFDFDFF0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Bán kính an toàn',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13.5,
                              ),
                            ),
                            Text(
                              _formatRadiusLabel(_radiusKm),
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 15,
                                color: Color(0xFF5145CB),
                              ),
                            ),
                          ],
                        ),
                        Slider(
                          value: _radiusKm.clamp(0.1, 10.0),
                          min: 0.1,
                          max: 10.0,
                          divisions: 99,
                          label: _formatRadiusLabel(_radiusKm),
                          onChanged: (v) => setState(
                            () => _radiusKm = (v * 10).round() / 10.0,
                          ),
                        ),
                        Wrap(
                          spacing: 6,
                          children: [0.1, 0.2, 0.3, 0.5, 1.0, 2.0].map((km) {
                            final selected = (_radiusKm - km).abs() < 0.05;
                            return ChoiceChip(
                              label: Text(_formatRadiusLabel(km)),
                              selected: selected,
                              visualDensity: VisualDensity.compact,
                              onSelected: (_) => setState(() => _radiusKm = km),
                            );
                          }).toList(),
                        ),
                        const Divider(height: 20),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Báo khi con ra ngoài quá:',
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13.5,
                              ),
                            ),
                            Text(
                              _maxOutsideMinutes == 0
                                  ? 'Ngay lập tức'
                                  : '$_maxOutsideMinutes phút',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 14,
                                color: Color(0xFFD97706),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [0, 1, 3, 5, 10, 15, 30].map((mins) {
                            final selected = _maxOutsideMinutes == mins;
                            return ChoiceChip(
                              label: Text(mins == 0 ? 'Ngay' : '${mins}p'),
                              selected: selected,
                              visualDensity: VisualDensity.compact,
                              onSelected: (_) =>
                                  setState(() => _maxOutsideMinutes = mins),
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
              child: SizedBox(
                width: double.infinity,
                height: 50,
                child: FilledButton.icon(
                  icon: const Icon(Icons.shield_rounded),
                  label: const Text(
                    'Lưu vùng an toàn',
                    style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF5145CB),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: () {
                    final name = _nameController.text.trim().isEmpty
                        ? (_zoneType == 'home'
                              ? 'Nhà riêng'
                              : (_zoneType == 'school'
                                    ? 'Trường học'
                                    : 'Vị trí an toàn'))
                        : _nameController.text.trim();
                    Navigator.of(context).pop(
                      SafeZonePickerResult(
                        name: name,
                        zoneType: _zoneType,
                        center: _center,
                        radiusKm: _radiusKm,
                        maxOutsideMinutes: _maxOutsideMinutes,
                        targetUid: _selectedTargetUid,
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MapIconBtn extends StatelessWidget {
  const _MapIconBtn({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.color = const Color(0xFF272745),
    this.loading = false,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;
  final Color color;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      elevation: 3,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: loading ? null : onTap,
        child: Tooltip(
          message: tooltip,
          child: SizedBox(
            width: 38,
            height: 38,
            child: Center(
              child: loading
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: color,
                      ),
                    )
                  : Icon(icon, size: 20, color: color),
            ),
          ),
        ),
      ),
    );
  }
}
