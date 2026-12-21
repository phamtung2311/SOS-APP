import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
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

/// Modal chọn tọa độ tâm vùng an toàn trực tiếp trên bản đồ + bán kính (km).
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
          targetMemberLocation ??
          myLocation ??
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
  late String _zoneType;
  late LatLng _center;
  late double _radiusKm;
  late int _maxOutsideMinutes;
  String? _selectedTargetUid;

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

  static String _formatRadiusLabel(double km) {
    final meters = (km * 1000).round();
    if (meters < 1000) return '${meters}m';
    final isIntKm = (meters % 1000) == 0;
    return isIntKm ? '${meters ~/ 1000} km' : '${km.toStringAsFixed(1)} km';
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  void _selectType(String type) {
    final prevDefault = _zoneType == 'home'
        ? 'Nhà riêng'
        : (_zoneType == 'school' ? 'Trường học' : 'Vị trí an toàn');
    final nextDefault = type == 'home'
        ? 'Nhà riêng'
        : (type == 'school' ? 'Trường học' : 'Vị trí an toàn');
    setState(() {
      _zoneType = type;
      if (_nameController.text.trim().isEmpty ||
          _nameController.text.trim() == prevDefault) {
        _nameController.text = nextDefault;
      }
    });
  }

  void _moveCenter(LatLng point) {
    setState(() => _center = point);
    _mapController.move(point, _mapController.camera.zoom);
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.of(context).size.height * 0.88;
    return Container(
      height: height,
      decoration: const BoxDecoration(
        color: Color(0xFFF2F2F7),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 38,
              height: 5,
              decoration: BoxDecoration(
                color: const Color(0xFFD1D1D6),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Thiết lập vùng an toàn (E2EE)',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          'Cho $_effectiveTargetName • Chạm lên bản đồ để đặt tâm vùng',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF8E8E93),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      CupertinoIcons.xmark_circle_fill,
                      color: Color(0xFFC7C7CC),
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                children: [
                  if (widget.targetOptions != null &&
                      widget.targetOptions!.length > 1) ...[
                    const Text(
                      'Áp dụng giám sát cho:',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF475569),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: widget.targetOptions!.map((opt) {
                        final isSelected = opt.uid == _selectedTargetUid;
                        return ChoiceChip(
                          avatar: const Icon(Icons.person_rounded, size: 16),
                          label: Text(opt.name),
                          selected: isSelected,
                          onSelected: (_) {
                            setState(() {
                              _selectedTargetUid = opt.uid;
                              if (opt.location != null) {
                                _center = opt.location!;
                              }
                            });
                            if (opt.location != null) {
                              _mapController.move(
                                opt.location!,
                                _mapController.camera.zoom,
                              );
                            }
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 10),
                  ],
                  Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        avatar: const Icon(Icons.home_rounded, size: 16),
                        label: const Text('Nhà'),
                        selected: _zoneType == 'home',
                        onSelected: (_) => _selectType('home'),
                      ),
                      ChoiceChip(
                        avatar: const Icon(Icons.school_rounded, size: 16),
                        label: const Text('Trường học'),
                        selected: _zoneType == 'school',
                        onSelected: (_) => _selectType('school'),
                      ),
                      ChoiceChip(
                        avatar: const Icon(Icons.location_on_rounded, size: 16),
                        label: const Text('Vị trí khác'),
                        selected: _zoneType == 'custom',
                        onSelected: (_) => _selectType('custom'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _nameController,
                    decoration: InputDecoration(
                      labelText: 'Tên vùng an toàn',
                      hintText: 'Ví dụ: Nhà riêng, Trường THPT...',
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFFE5E5EA)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: SizedBox(
                      height: 240,
                      child: Stack(
                        children: [
                          FlutterMap(
                            mapController: _mapController,
                            options: MapOptions(
                              initialCenter: _center,
                              initialZoom: 14.5,
                              onTap: (_, point) =>
                                  setState(() => _center = point),
                            ),
                            children: [
                              TileLayer(
                                urlTemplate: 'https://mt1.google.com/vt/lyrs=m&hl=vi&x={x}&y={y}&z={z}',
                                userAgentPackageName:
                                    'vn.atbm.sos.sos_safe_family',
                              ),
                              CircleLayer(
                                circles: [
                                  CircleMarker(
                                    point: _center,
                                    radius: _radiusKm * 1000.0,
                                    useRadiusInMeter: true,
                                    color: const Color(0xFF007AFF)
                                        .withValues(alpha: 0.16),
                                    borderColor: const Color(0xFF007AFF),
                                    borderStrokeWidth: 2.2,
                                  ),
                                ],
                              ),
                              MarkerLayer(
                                markers: [
                                  Marker(
                                    point: _center,
                                    width: 40,
                                    height: 40,
                                    child: Icon(
                                      _zoneType == 'home'
                                          ? Icons.home_rounded
                                          : (_zoneType == 'school'
                                                ? Icons.school_rounded
                                                : Icons.location_pin),
                                      color: const Color(0xFF007AFF),
                                      size: 34,
                                    ),
                                  ),
                                  if (_effectiveTargetLocation != null)
                                    Marker(
                                      point: _effectiveTargetLocation!,
                                      width: 22,
                                      height: 22,
                                      child: Container(
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF34C759),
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
                          Positioned(
                            right: 8,
                            bottom: 8,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.65),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '${_center.latitude.toStringAsFixed(4)}, ${_center.longitude.toStringAsFixed(4)}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      if (_effectiveTargetLocation != null)
                        ActionChip(
                          avatar: const Icon(
                            Icons.child_care_rounded,
                            size: 16,
                            color: Color(0xFF34C759),
                          ),
                          label: Text('Vị trí của $_effectiveTargetName'),
                          onPressed: () =>
                              _moveCenter(_effectiveTargetLocation!),
                        ),
                      if (widget.myLocation != null)
                        ActionChip(
                          avatar: const Icon(
                            Icons.my_location_rounded,
                            size: 16,
                            color: Color(0xFF007AFF),
                          ),
                          label: const Text('Vị trí của tôi'),
                          onPressed: () => _moveCenter(widget.myLocation!),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFE5E5EA)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Bán kính cảnh báo khi rời vùng:',
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 13.5,
                              ),
                            ),
                            Text(
                              _formatRadiusLabel(_radiusKm),
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 15,
                                color: Color(0xFF007AFF),
                              ),
                            ),
                          ],
                        ),
                        Slider(
                          value: _radiusKm,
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
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFE5E5EA)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Thời gian ngoài vùng trước khi báo:',
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 13.5,
                              ),
                            ),
                            Text(
                              _maxOutsideMinutes == 0
                                  ? 'Ngay lập tức'
                                  : '$_maxOutsideMinutes phút',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 14.5,
                                color: Color(0xFFFF9500),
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
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton.icon(
                  icon: const Icon(Icons.shield_rounded),
                  label: const Text(
                    'Lưu vùng an toàn',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF007AFF),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: () {
                    final name = _nameController.text.trim();
                    if (name.isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Vui lòng nhập tên vùng an toàn'),
                        ),
                      );
                      return;
                    }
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
