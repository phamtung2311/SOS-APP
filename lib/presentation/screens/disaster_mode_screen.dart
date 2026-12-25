import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/core/theme/app_ui_kit.dart';
import 'package:sos_safe_family/data/services/disaster_mode_service.dart';
import 'package:sos_safe_family/data/services/offline_map_cache_service.dart';

/// Màn hình **Chế độ Thiên tai & Bản đồ ngoại tuyến (R4.3)**:
/// - Phụ huynh kích hoạt / kết thúc phiên thiên tai kèm Điểm hẹn an toàn E2EE
/// - Cả nhà bấm `"TÔI ỔN"` hoặc `"CẦN GIÚP"`
/// - Bản đồ nhúng dùng [OfflineCachingTileProvider] hiển thị Điểm hẹn + vị trí đã lưu khi mất mạng
class DisasterModeScreen extends StatefulWidget {
  const DisasterModeScreen({
    super.key,
    this.disasterService,
    this.tileCacheService,
    this.familyId,
    this.isParent = true,
    this.currentLat = 21.0285,
    this.currentLng = 105.8542,
  });

  final DisasterModeService? disasterService;
  final OfflineMapCacheService? tileCacheService;
  final String? familyId;
  final bool isParent;
  final double currentLat;
  final double currentLng;

  @override
  State<DisasterModeScreen> createState() => _DisasterModeScreenState();
}

class _DisasterModeScreenState extends State<DisasterModeScreen> {
  final TextEditingController _titleCtrl = TextEditingController(
    text: 'Ứng phó bão lớn',
  );
  final TextEditingController _meetingNameCtrl = TextEditingController(
    text: 'Trường Tiểu học / Nhà văn hóa',
  );
  final TextEditingController _latCtrl = TextEditingController();
  final TextEditingController _lngCtrl = TextEditingController();
  final TextEditingController _noteCtrl = TextEditingController();

  String _disasterType = 'storm';
  bool _initialized = false;
  bool _busy = false;

  DisasterModeService? get _resolvedDisasterService =>
      widget.disasterService ?? AppScope.maybeOf(context)?.disasterModeService;

  OfflineMapCacheService? get _resolvedTileCacheService =>
      widget.tileCacheService ??
      AppScope.maybeOf(context)?.offlineMapCacheService;

  String? get _resolvedFamilyId =>
      widget.familyId ?? AppScope.maybeOf(context)?.myFamily?.id;

  bool get _resolvedIsParent =>
      AppScope.maybeOf(context)?.myFamily?.iAmParent ?? widget.isParent;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      final appState = AppScope.maybeOf(context);
      final lat = appState?.currentLocation?.latitude ?? widget.currentLat;
      final lng = appState?.currentLocation?.longitude ?? widget.currentLng;
      _latCtrl.text = lat.toStringAsFixed(5);
      _lngCtrl.text = lng.toStringAsFixed(5);
      final famId = _resolvedFamilyId;
      if (famId != null && famId.isNotEmpty) {
        _resolvedDisasterService?.fetchStatus(famId);
      }
      _resolvedTileCacheService?.resolveCacheDirectory();
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _meetingNameCtrl.dispose();
    _latCtrl.dispose();
    _lngCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? AppColors.danger : AppColors.safeGreen,
      ),
    );
  }

  Future<void> _activate(DisasterModeService svc, String famId) async {
    setState(() => _busy = true);
    try {
      final lat = double.tryParse(_latCtrl.text.trim()) ?? widget.currentLat;
      final lng = double.tryParse(_lngCtrl.text.trim()) ?? widget.currentLng;
      await svc.activateDisaster(
        familyId: famId,
        title: _titleCtrl.text.trim().isEmpty
            ? 'Cảnh báo thiên tai'
            : _titleCtrl.text.trim(),
        disasterType: _disasterType,
        meetingPointName: _meetingNameCtrl.text.trim().isEmpty
            ? 'Điểm hẹn an toàn'
            : _meetingNameCtrl.text.trim(),
        meetingLat: lat,
        meetingLng: lng,
      );
      _showSnack('Đã kích hoạt Chế độ Thiên tai cho cả gia đình.');
    } catch (e) {
      _showSnack('Không thể kích hoạt: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _checkIn(
    DisasterModeService svc,
    String famId,
    String status,
  ) async {
    setState(() => _busy = true);
    try {
      final appState = AppScope.maybeOf(context);
      final lat = appState?.currentLocation?.latitude ?? widget.currentLat;
      final lng = appState?.currentLocation?.longitude ?? widget.currentLng;
      await svc.checkIn(
        familyId: famId,
        status: status,
        lat: lat,
        lng: lng,
        note: _noteCtrl.text.trim(),
      );
      _showSnack(
        status == 'safe'
            ? 'Đã gửi trạng thái "Tôi ổn" tới cả gia đình.'
            : 'Đã gửi yêu cầu "CẦN GIÚP ĐỠ" kèm vị trí!',
        isError: status == 'need_help',
      );
    } catch (e) {
      _showSnack('Lỗi gửi check-in: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _downloadOfflineTiles(
    OfflineMapCacheService cache,
    LatLng center,
  ) async {
    setState(() => _busy = true);
    try {
      final res = await cache.downloadRegion(center);
      _showSnack(
        'Đã lưu ${res.totalCachedTiles} tile bản đồ ngoại tuyến (${(res.totalBytes / 1024).toStringAsFixed(0)} KB).',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final svc = _resolvedDisasterService;
    final cache = _resolvedTileCacheService;
    final famId = _resolvedFamilyId;

    if (svc == null || cache == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Chế Độ Thiên Tai')),
        body: const Center(child: Text('Dịch vụ thiên tai chưa sẵn sàng.')),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.backgroundLight,
      appBar: AppBar(
        title: const Text(
          'Chế Độ Thiên Tai',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        backgroundColor: AppColors.backgroundLight,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
        actions: [
          if (famId != null && famId.isNotEmpty)
            IconButton(
              tooltip: 'Làm mới',
              onPressed: _busy ? null : () => svc.fetchStatus(famId),
              icon: const Icon(Icons.refresh_rounded),
            ),
        ],
      ),
      body: ListenableBuilder(
        listenable: Listenable.merge(<Listenable>[svc, cache]),
        builder: (context, _) {
          final session = svc.activeSession;
          final checkins = svc.checkins;
          final mapCenter = LatLng(
            session?.meetingLat ??
                double.tryParse(_latCtrl.text.trim()) ??
                widget.currentLat,
            session?.meetingLng ??
                double.tryParse(_lngCtrl.text.trim()) ??
                widget.currentLng,
          );

          final markers = <Marker>[
            if (session?.meetingLat != null && session?.meetingLng != null)
              Marker(
                point: LatLng(session!.meetingLat!, session.meetingLng!),
                width: 44,
                height: 44,
                child: const Icon(
                  Icons.flag_circle_rounded,
                  color: AppColors.accentBlue,
                  size: 36,
                ),
              ),
            for (final c in checkins)
              if (c.lat != null && c.lng != null)
                Marker(
                  point: LatLng(c.lat!, c.lng!),
                  width: 36,
                  height: 36,
                  child: Icon(
                    c.needsHelp
                        ? Icons.warning_rounded
                        : Icons.check_circle_rounded,
                    color: c.needsHelp ? AppColors.danger : AppColors.safeGreen,
                    size: 28,
                  ),
                ),
          ];

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
            children: [
              if (svc.isOfflineCached)
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.warningBg,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text(
                    'Đang hiển thị dữ liệu thiên tai & bản đồ đã lưu ngoại tuyến.',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),

              if (session != null && session.isActive) ...[
                Container(
                  key: const Key('disaster_active_banner'),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.dangerBg,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: AppColors.danger.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.thunderstorm_rounded,
                            color: AppColors.danger,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${session.disasterTypeLabel.toUpperCase()} • ${session.title}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 15,
                                color: AppColors.danger,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Điểm hẹn an toàn: ${session.meetingPointName}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13.5,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                if (famId != null && famId.isNotEmpty) ...[
                  TextField(
                    key: const Key('disaster_checkin_note_field'),
                    controller: _noteCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Ghi chú tình trạng (tùy chọn)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 58,
                          child: FilledButton.icon(
                            key: const Key('disaster_safe_btn'),
                            onPressed: _busy
                                ? null
                                : () => _checkIn(svc, famId, 'safe'),
                            icon: const Icon(Icons.check_circle_rounded),
                            label: const Text(
                              'TÔI ỔN',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            style: FilledButton.styleFrom(
                              backgroundColor: AppColors.safeGreen,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: SizedBox(
                          height: 58,
                          child: FilledButton.icon(
                            key: const Key('disaster_help_btn'),
                            onPressed: _busy
                                ? null
                                : () => _checkIn(svc, famId, 'need_help'),
                            icon: const Icon(Icons.sos_rounded),
                            label: const Text(
                              'CẦN GIÚP',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            style: FilledButton.styleFrom(
                              backgroundColor: AppColors.danger,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                if (_resolvedIsParent && famId != null && famId.isNotEmpty)
                  OutlinedButton.icon(
                    key: const Key('resolve_disaster_btn'),
                    onPressed: _busy
                        ? null
                        : () => svc.resolveDisaster(famId),
                    icon: const Icon(Icons.check_rounded),
                    label: const Text('Kết thúc chế độ thiên tai'),
                  ),
              ] else if (_resolvedIsParent && famId != null && famId.isNotEmpty) ...[
                const SectionHeader('KÍCH HOẠT CHẾ ĐỘ THIÊN TAI'),
                GroupedSurfaceCard(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(
                            spacing: 8,
                            children: const [
                              ('storm', 'Bão'),
                              ('flood', 'Lũ lụt'),
                              ('earthquake', 'Động đất'),
                            ].map((pair) {
                              return ChoiceChip(
                                label: Text(pair.$2),
                                selected: _disasterType == pair.$1,
                                onSelected: (_) => setState(
                                  () => _disasterType = pair.$1,
                                ),
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            key: const Key('disaster_title_field'),
                            controller: _titleCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Tiêu đề cảnh báo',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                          const SizedBox(height: 10),
                          TextField(
                            key: const Key('disaster_meeting_name_field'),
                            controller: _meetingNameCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Tên điểm hẹn an toàn',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _latCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Vĩ độ điểm hẹn',
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: TextField(
                                  controller: _lngCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'Kinh độ điểm hẹn',
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            key: const Key('activate_disaster_btn'),
                            onPressed: _busy ? null : () => _activate(svc, famId),
                            icon: const Icon(Icons.campaign_rounded),
                            label: const Text('Kích hoạt Chế độ Thiên tai'),
                            style: FilledButton.styleFrom(
                              backgroundColor: AppColors.danger,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],

              const SizedBox(height: 18),
              const SectionHeader('BẢN ĐỒ ĐIỂM HẸN & NGOẠI TUYẾN'),
              GroupedSurfaceCard(
                children: [
                  SizedBox(
                    height: 220,
                    child: ClipRRect(
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(18),
                      ),
                      child: FlutterMap(
                        key: const Key('disaster_offline_map'),
                        options: MapOptions(
                          initialCenter: mapCenter,
                          initialZoom: 14,
                        ),
                        children: [
                          TileLayer(
                            urlTemplate:
                                'https://mt{s}.google.com/vt/lyrs=m&hl=vi&x={x}&y={y}&z={z}',
                            subdomains: const ['0', '1', '2', '3'],
                            tileProvider: cache.tileProvider(),
                            userAgentPackageName: 'vn.atbm.sos.sos_safe_family',
                          ),
                          MarkerLayer(markers: markers),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Đã lưu ${cache.cachedTileCount}/${OfflineMapCacheService.maxTileCap} tile ngoại tuyến',
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                        FilledButton.tonalIcon(
                          key: const Key('download_offline_map_btn'),
                          onPressed: _busy
                              ? null
                              : () => _downloadOfflineTiles(cache, mapCenter),
                          icon: const Icon(Icons.download_for_offline_rounded),
                          label: const Text('Tải bản đồ ngoại tuyến'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),

              if (checkins.isNotEmpty) ...[
                const SizedBox(height: 18),
                const SectionHeader('TRẠNG THÁI THÀNH VIÊN'),
                GroupedSurfaceCard(
                  children: checkins
                      .map(
                        (c) => ListTile(
                          key: Key('disaster_checkin_row_${c.userUid}'),
                          leading: AppIconBox(
                            icon: c.needsHelp
                                ? Icons.warning_rounded
                                : Icons.check_circle_rounded,
                            iconColor: c.needsHelp
                                ? AppColors.danger
                                : AppColors.safeGreen,
                            backgroundColor: c.needsHelp
                                ? AppColors.dangerBg
                                : AppColors.safeBg,
                          ),
                          title: Text(
                            c.displayName,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: c.note != null && c.note!.isNotEmpty
                              ? Text(c.note!)
                              : null,
                          trailing: StatusPill(
                            label: c.needsHelp ? 'Cần giúp' : 'Tôi ổn',
                            foregroundColor: c.needsHelp
                                ? AppColors.danger
                                : AppColors.safeGreen,
                            backgroundColor: c.needsHelp
                                ? AppColors.dangerBg
                                : AppColors.safeBg,
                            fontSize: 11,
                          ),
                        ),
                      )
                      .toList(growable: false),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
