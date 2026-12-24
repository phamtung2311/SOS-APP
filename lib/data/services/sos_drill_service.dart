import 'package:flutter/foundation.dart';
import 'package:sos_safe_family/data/models/sos_drill.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';

/// Dịch vụ Diễn tập SOS hằng tháng (R4.6):
/// - Hoàn toàn tách biệt khỏi `SosService` (KHÔNG gọi `POST /api/sos-events`)
///   và `OfflineSmsService` (KHÔNG gửi SMS thật).
/// - Tự động gửi biên nhận `ackType: 'delivered'` khi thiết bị nhận tín hiệu `family:drill`.
/// - Ghi nhận `ackType: 'participated'` kèm snapshot sức khỏe bảo vệ khi thành viên xác nhận.
class SosDrillService extends ChangeNotifier {
  SosDrillService({required this.apiProvider});

  final BackendApiClient? Function() apiProvider;

  List<SosDrill> _drills = const [];
  SosDrillReport? _latestReport;
  SosDrillCadence _cadence = const SosDrillCadence();
  SosDrill? _activeDrillNotice;
  final Set<String> _deliveredDrillIds = <String>{};
  bool _isLoading = false;
  String? _lastError;
  bool _isDisposed = false;

  List<SosDrill> get drills => List.unmodifiable(_drills);
  SosDrillReport? get latestReport => _latestReport;
  SosDrillCadence get cadence => _cadence;
  SosDrill? get activeDrillNotice => _activeDrillNotice;
  bool get isLoading => _isLoading;
  String? get lastError => _lastError;

  Future<void> fetchDrills(String familyId) async {
    final cleanFamId = familyId.trim();
    final api = apiProvider();
    if (cleanFamId.isEmpty || api == null) return;
    _isLoading = true;
    _notifySafe();
    try {
      final resp = await api.get('/api/families/$cleanFamId/drills');
      final rawDrills = resp['drills'];
      _drills = rawDrills is List
          ? rawDrills
                .whereType<Map>()
                .map((e) => SosDrill.fromJson(Map<String, dynamic>.from(e)))
                .where((d) => d.drillId.isNotEmpty)
                .toList(growable: false)
          : const [];
      if (resp['latestReport'] is Map) {
        _latestReport = SosDrillReport.fromJson(
          Map<String, dynamic>.from(resp['latestReport'] as Map),
        );
      } else {
        _latestReport = null;
      }
      if (resp['cadence'] is Map) {
        _cadence = SosDrillCadence.fromJson(
          Map<String, dynamic>.from(resp['cadence'] as Map),
        );
      } else if (_latestReport != null) {
        _cadence = _latestReport!.cadence;
      }
      _lastError = null;
    } catch (e) {
      _lastError = e.toString();
      debugPrint('[SosDrillService] fetchDrills skipped: $e');
    } finally {
      _isLoading = false;
      _notifySafe();
    }
  }

  Future<({SosDrillReport? report, String? error})> startDrill(
    String familyId, {
    String? title,
  }) async {
    final cleanFamId = familyId.trim();
    final api = apiProvider();
    if (cleanFamId.isEmpty || api == null) {
      return (report: null, error: 'Chưa kết nối máy chủ');
    }
    try {
      final resp = await api.post(
        '/api/families/$cleanFamId/drills',
        <String, dynamic>{
          'isDrill': true,
          if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
        },
      );
      SosDrillReport? report;
      if (resp['report'] is Map) {
        report = SosDrillReport.fromJson(
          Map<String, dynamic>.from(resp['report'] as Map),
        );
        _latestReport = report;
        _cadence = report.cadence;
      }
      if (resp['drill'] is Map) {
        final drill = SosDrill.fromJson(
          Map<String, dynamic>.from(resp['drill'] as Map),
        );
        _drills = [drill, ..._drills.where((d) => d.drillId != drill.drillId)];
      }
      _lastError = null;
      _notifySafe();
      return (report: report, error: null);
    } on BackendApiException catch (e) {
      return (
        report: null,
        error: e.message.isNotEmpty ? e.message : 'Không thể phát diễn tập',
      );
    } catch (e) {
      return (report: null, error: 'Không thể phát diễn tập: $e');
    }
  }

  Future<SosDrillReport?> ackDelivered({
    required String familyId,
    required String drillId,
    String? deviceLabel,
  }) async {
    final cleanFamId = familyId.trim();
    final cleanDrillId = drillId.trim();
    final api = apiProvider();
    if (cleanFamId.isEmpty || cleanDrillId.isEmpty || api == null) {
      return null;
    }
    if (_deliveredDrillIds.contains(cleanDrillId)) {
      return _latestReport;
    }
    _deliveredDrillIds.add(cleanDrillId);
    try {
      final resp = await api.post(
        '/api/families/$cleanFamId/drills/$cleanDrillId/ack',
        <String, dynamic>{
          'ackType': 'delivered',
          if (deviceLabel != null && deviceLabel.trim().isNotEmpty)
            'deviceLabel': deviceLabel.trim(),
        },
      );
      if (resp['report'] is Map) {
        _latestReport = SosDrillReport.fromJson(
          Map<String, dynamic>.from(resp['report'] as Map),
        );
        _cadence = _latestReport!.cadence;
        _notifySafe();
      }
      return _latestReport;
    } catch (e) {
      _deliveredDrillIds.remove(cleanDrillId);
      debugPrint('[SosDrillService] ackDelivered skipped: $e');
      return null;
    }
  }

  Future<String?> ackParticipated({
    required String familyId,
    required String drillId,
    Map<String, dynamic>? healthSnapshot,
    String? deviceLabel,
  }) async {
    final cleanFamId = familyId.trim();
    final cleanDrillId = drillId.trim();
    final api = apiProvider();
    if (cleanFamId.isEmpty || cleanDrillId.isEmpty || api == null) {
      return 'Chưa kết nối máy chủ';
    }
    try {
      final resp = await api.post(
        '/api/families/$cleanFamId/drills/$cleanDrillId/ack',
        <String, dynamic>{
          'ackType': 'participated',
          'healthSnapshot': ?healthSnapshot,
          if (deviceLabel != null && deviceLabel.trim().isNotEmpty)
            'deviceLabel': deviceLabel.trim(),
        },
      );
      if (resp['report'] is Map) {
        _latestReport = SosDrillReport.fromJson(
          Map<String, dynamic>.from(resp['report'] as Map),
        );
        _cadence = _latestReport!.cadence;
      }
      if (_activeDrillNotice?.drillId == cleanDrillId) {
        _activeDrillNotice = null;
      }
      _notifySafe();
      return null;
    } on BackendApiException catch (e) {
      return e.message.isNotEmpty
          ? e.message
          : 'Không thể gửi xác nhận diễn tập';
    } catch (e) {
      return 'Không thể gửi xác nhận diễn tập: $e';
    }
  }

  Future<SosDrillReport?> fetchReport(String familyId, String drillId) async {
    final api = apiProvider();
    if (api == null) return null;
    final resp = await api.get(
      '/api/families/${familyId.trim()}/drills/${drillId.trim()}/report',
    );
    final report = SosDrillReport.fromJson(resp);
    _latestReport = report;
    _cadence = report.cadence;
    _notifySafe();
    return report;
  }

  /// Xử lý tín hiệu `family:drill` (Socket.IO hoặc FCM): hiện banner DIỄN TẬP
  /// và tự động gửi `ackType: 'delivered'` (không kích hoạt SOS thật).
  Future<void> handleIncomingDrillSignal(
    Map<String, dynamic> payload, {
    String? fallbackFamilyId,
    String? deviceLabel,
  }) async {
    final rawDrill = payload['drill'] is Map
        ? Map<String, dynamic>.from(payload['drill'] as Map)
        : Map<String, dynamic>.from(payload);
    final drill = SosDrill.fromJson(rawDrill);
    final effectiveFamilyId = drill.familyId.isNotEmpty
        ? drill.familyId
        : (fallbackFamilyId ?? '');
    if (drill.drillId.isEmpty || effectiveFamilyId.isEmpty) return;

    _activeDrillNotice = drill;
    _drills = [drill, ..._drills.where((d) => d.drillId != drill.drillId)];
    _notifySafe();

    await ackDelivered(
      familyId: effectiveFamilyId,
      drillId: drill.drillId,
      deviceLabel: deviceLabel,
    );
  }

  void clearActiveDrillNotice() {
    if (_activeDrillNotice == null) return;
    _activeDrillNotice = null;
    _notifySafe();
  }

  void clearSession() {
    _drills = const [];
    _latestReport = null;
    _cadence = const SosDrillCadence();
    _activeDrillNotice = null;
    _deliveredDrillIds.clear();
    _lastError = null;
    _notifySafe();
  }

  void _notifySafe() {
    if (!_isDisposed) notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }
}
