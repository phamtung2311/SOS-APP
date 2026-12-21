import 'dart:async';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/core/theme/app_ui_kit.dart';
import 'package:sos_safe_family/data/models/sos_event.dart';
import 'package:sos_safe_family/presentation/widgets/evidence_verification_sheet.dart';
import 'package:sos_safe_family/presentation/widgets/sensitive_access_gate.dart';
import 'package:sos_safe_family/presentation/widgets/sos_coordinate_share_sheet.dart';

class AuditLogScreen extends StatefulWidget {
  const AuditLogScreen({super.key});

  static String auditSubtitle(String log) {
    if (log.contains('MÔ PHỎNG') || log.contains('Mô phỏng')) {
      return 'Mô phỏng (Simulation) • Dữ liệu kiểm thử';
    }
    if (log.contains('SOS')) {
      return 'Sự kiện khẩn cấp SOS • Chống giả mạo & Replay Guard';
    }
    if (log.contains('TỪ CHỐI')) {
      return 'Từ chối ủy quyền • Bảo vệ quyền riêng tư PII';
    }
    if (log.contains('ỦY QUYỀN') || log.contains('CHẤP THUẬN') || log.contains('Đồng ý')) {
      return 'Ủy quyền truy cập • Xác thực Handshake 2 chiều';
    }
    if (log.contains('LỜI MỜI') || log.contains('YÊU CẦU') || log.contains('MÃ MỜI')) {
      return 'Kết nối thành viên • Ghép đôi vòng tròn an toàn';
    }
    if (log.contains('XÁC THỰC') || log.contains('Keystore') || log.contains('X25519')) {
      return 'Quản lý định danh • Android Keystore X25519';
    }
    if (log.contains('MÃ HÓA') || log.contains('E2EE')) {
      return 'Mã hóa đầu cuối • ECDH X25519 & AES-256-GCM';
    }
    return 'Nhật ký bảo mật hệ thống';
  }

  @override
  State<AuditLogScreen> createState() => _AuditLogScreenState();
}

class _AuditLogScreenState extends State<AuditLogScreen> {
  int _selectedTab = 0; // 0: Nhật ký bảo mật, 1: Lịch sử SOS (Mã hóa)
  AppState? _appState;
  List<SosEvent> _sosHistory = const <SosEvent>[];
  bool _isLoadingHistory = false;
  String? _lastSosSignature;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = AppScope.read(context);
    if (!identical(_appState, current)) {
      _appState?.removeListener(_handleAppStateChanged);
      _appState = current;
      _appState!.addListener(_handleAppStateChanged);
      _lastSosSignature = _sosSignatureFor(current.activeSos);
      unawaited(_loadEncryptedSosHistory());
    }
  }

  @override
  void dispose() {
    _appState?.removeListener(_handleAppStateChanged);
    super.dispose();
  }

  String _sosSignatureFor(SosEvent? event) {
    if (event == null) return 'none';
    return '${event.sosId}:${event.status.name}:${event.hasAudio}:${event.audioDurationSec}';
  }

  void _handleAppStateChanged() {
    final appState = _appState;
    if (!mounted || appState == null) return;
    final nextSig = _sosSignatureFor(appState.activeSos);
    if (nextSig != _lastSosSignature) {
      _lastSosSignature = nextSig;
      unawaited(_loadEncryptedSosHistory());
    }
  }

  Future<void> _loadEncryptedSosHistory() async {
    final appState = _appState;
    if (appState == null) return;
    if (mounted) {
      setState(() => _isLoadingHistory = true);
    }
    try {
      final items = await appState.loadLocalEncryptedSosHistory(limit: 50);
      if (!mounted) return;
      setState(() {
        _sosHistory = items;
        _isLoadingHistory = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _isLoadingHistory = false);
    }
  }

  String _formatDateTime(DateTime dt) {
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    final dd = dt.day.toString().padLeft(2, '0');
    final mo = dt.month.toString().padLeft(2, '0');
    return '$hh:$mm • $dd/$mo/${dt.year}';
  }

  @override
  Widget build(BuildContext context) {
    final appState = _appState ?? AppScope.read(context);

    return AnimatedBuilder(
      animation: appState,
      builder: (context, _) {
        final auditLogs = appState.auditLogs;
        final badgeText = _selectedTab == 0
            ? '${auditLogs.length} sự kiện'
            : '${_sosHistory.length} sự kiện';

        return SensitiveAccessGate(
          title: 'Nhật ký bảo mật',
          child: Scaffold(
            backgroundColor: AppColors.backgroundLight,
            appBar: PreferredSize(
              preferredSize: const Size.fromHeight(60),
              child: AppUiKit.cleanHeaderBar(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    if (Navigator.of(context).canPop()) ...[
                      IconButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(
                          Icons.arrow_back_ios_new_rounded,
                          color: AppColors.accentBlue,
                          size: 20,
                        ),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: 32,
                        ),
                        tooltip: 'Quay lại',
                      ),
                      const SizedBox(width: 4),
                    ],
                    const Expanded(
                      child: Text(
                        'Thông báo',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                          letterSpacing: -0.4,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    StatusPill(
                      label: badgeText,
                      foregroundColor: AppColors.textSecondary,
                      backgroundColor: AppColors.surfaceSubtle,
                      borderColor: AppColors.borderLight,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      fontSize: 11.5,
                    ),
                  ],
                ),
              ),
            ),
            body: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                  child: SlidingSegmentedControl(
                    labels: const [
                      'Nhật ký bảo mật',
                      'Lịch sử SOS (Mã hóa)',
                    ],
                    selectedIndex: _selectedTab,
                    onChanged: (index) {
                      if (_selectedTab == index) return;
                      setState(() => _selectedTab = index);
                      if (index == 1) {
                        unawaited(_loadEncryptedSosHistory());
                      }
                    },
                  ),
                ),
                Expanded(
                  child: _selectedTab == 0
                      ? _buildAuditLogsTab(appState, auditLogs)
                      : _buildSosHistoryTab(appState),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildAuditLogsTab(AppState appState, List<String> auditLogs) {
    if (auditLogs.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(32, 32, 32, 112),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 84,
                height: 84,
                decoration: BoxDecoration(
                  color: AppColors.textSecondary.withValues(alpha: 0.08),
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: const AppIconBox(
                  icon: Icons.history_rounded,
                  iconColor: AppColors.textSecondary,
                  backgroundColor: Colors.white,
                  size: 48,
                  iconSize: 24,
                  borderRadius: 14,
                ),
              ),
              const SizedBox(height: 20),
              const Text(
                'Chưa có bản ghi nhật ký kiểm toán nào',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Các sự kiện bảo mật, mã hóa E2EE và cảnh báo SOS sẽ được ghi lại tự động tại đây.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: AppColors.textSecondary,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 48),
      itemCount: auditLogs.length + 1,
      itemBuilder: (context, index) {
        if (index == auditLogs.length) {
          return Container(
            margin: const EdgeInsets.only(top: 12),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: AppColors.cardDecoration(radius: 18),
            child: const Row(
              children: [
                AppIconSquircle(
                  icon: Icons.verified_user_rounded,
                  iconColor: AppColors.safeGreen,
                  gradientStart: Color(0xFFECFDF5),
                  gradientEnd: Color(0xFFD1FAE5),
                  size: 38,
                  iconSize: 20,
                  borderRadius: 12,
                ),
                SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Hệ thống đang giám sát bảo vệ 24/7',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Mọi sự kiện bảo mật và SOS đều được ghi nhận toàn vẹn.',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        }

        final log = auditLogs[index];
        final isLast = index == auditLogs.length - 1;
        final locationRef = appState.auditLogLocationAt(index);
        final isSos = log.contains('SOS');
        final isE2ee = log.contains('E2EE') || log.contains('MÃ HÓA');
        final isAuth = log.contains('ỦY QUYỀN') || log.contains('CHẤP THUẬN');

        Color badgeBg = AppColors.surfaceSubtle;
        Color badgeColor = AppColors.textSecondary;
        IconData icon = Icons.shield_rounded;

        if (isSos) {
          badgeBg = AppColors.dangerBg;
          badgeColor = AppColors.danger;
          icon = Icons.warning_amber_rounded;
        } else if (isE2ee) {
          badgeBg = AppColors.safeBg;
          badgeColor = AppColors.safeGreen;
          icon = Icons.lock_rounded;
        } else if (isAuth) {
          badgeBg = const Color(0xFFEFF6FF);
          badgeColor = AppColors.accentBlue;
          icon = Icons.verified_user_rounded;
        }

        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Cột Vertical Timeline trái
              SizedBox(
                width: 24,
                child: Column(
                  children: [
                    const SizedBox(height: 18),
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: badgeColor,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2.5),
                        boxShadow: [
                          BoxShadow(
                            color: badgeColor.withValues(alpha: 0.35),
                            blurRadius: 6,
                          ),
                        ],
                      ),
                    ),
                    if (!isLast)
                      Expanded(
                        child: Container(
                          width: 2,
                          color: const Color(0xFFCBD5E1),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              // Thẻ sự kiện nổi phải
              Expanded(
                child: Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: AppColors.cardDecoration(
                    radius: 18,
                    borderColor: isSos ? const Color(0xFFFCA5A5) : null,
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: locationRef == null
                            ? null
                            : () {
                                appState.setSelectedNavIndex(2);
                                appState.focusLocation(
                                  locationRef.location,
                                  memberId: locationRef.memberId,
                                );
                                Navigator.of(context)
                                    .popUntil((r) => r.isFirst);
                              },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 13,
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              AppIconBox(
                                icon: icon,
                                iconColor: badgeColor,
                                backgroundColor: badgeBg,
                                size: 38,
                                iconSize: 19,
                                borderRadius: 12,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      log,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: isSos
                                            ? FontWeight.w700
                                            : FontWeight.w600,
                                        color: isSos
                                            ? const Color(0xFFB91C1C)
                                            : AppColors.textPrimary,
                                        height: 1.35,
                                      ),
                                    ),
                                    const SizedBox(height: 5),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            AuditLogScreen.auditSubtitle(log),
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              color: AppColors.textSecondary,
                                            ),
                                          ),
                                        ),
                                        if (locationRef != null)
                                          Container(
                                            margin: const EdgeInsets.only(
                                              left: 8,
                                            ),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 9,
                                              vertical: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              color: AppColors.accentBlueBg,
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                            ),
                                            child: const Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  Icons.location_on_rounded,
                                                  size: 12,
                                                  color: AppColors.accentBlue,
                                                ),
                                                SizedBox(width: 3),
                                                Text(
                                                  'Xem bản đồ',
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w700,
                                                    color: AppColors.accentBlue,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSosHistoryTab(AppState appState) {
    if (_isLoadingHistory && _sosHistory.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_sosHistory.isEmpty) {
      return RefreshIndicator(
        onRefresh: _loadEncryptedSosHistory,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(32, 32, 32, 112),
          children: [
            const SizedBox(height: 60),
            Center(
              child: Container(
                width: 84,
                height: 84,
                decoration: BoxDecoration(
                  color: AppColors.danger.withValues(alpha: 0.08),
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: const AppIconBox(
                  icon: Icons.verified_user_rounded,
                  iconColor: AppColors.danger,
                  backgroundColor: Colors.white,
                  size: 48,
                  iconSize: 24,
                  borderRadius: 14,
                ),
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'Chưa có lịch sử SOS đã lưu',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Các sự kiện SOS phát đi hoặc nhận được đều được mã hóa AES-256-GCM cục bộ trên thiết bị.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: AppColors.textSecondary,
                height: 1.4,
              ),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _loadEncryptedSosHistory,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 112),
        itemCount: _sosHistory.length,
        itemBuilder: (context, index) {
          final event = _sosHistory[index];
          final isResolved = event.isResolved;
          final coordsText =
              '${event.lat.toStringAsFixed(5)}, ${event.lng.toStringAsFixed(5)}';

          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isResolved
                    ? AppColors.borderLight
                    : const Color(0xFFFCA5A5),
                width: isResolved ? 1.0 : 1.1,
              ),
              boxShadow: AppColors.softShadow,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(15),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: () {
                    appState.setSelectedNavIndex(2);
                    appState.focusLocation(LatLng(event.lat, event.lng));
                    Navigator.of(context).popUntil((route) => route.isFirst);
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            AppIconBox(
                              icon: isResolved
                                  ? Icons.verified_user_rounded
                                  : Icons.warning_amber_rounded,
                              iconColor: isResolved
                                  ? AppColors.safeGreen
                                  : AppColors.danger,
                              backgroundColor: isResolved
                                  ? AppColors.safeBg
                                  : AppColors.dangerBg,
                              size: 36,
                              iconSize: 20,
                              borderRadius: 10,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    event.senderName,
                                    style: const TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.textPrimary,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    _formatDateTime(event.timestamp),
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            StatusPill(
                              label: isResolved ? 'Đã an toàn' : 'Đang khẩn cấp',
                              foregroundColor: isResolved
                                  ? AppColors.safeGreen
                                  : AppColors.danger,
                              backgroundColor: isResolved
                                  ? AppColors.safeBg
                                  : AppColors.dangerBg,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            _buildMetaChip(
                              icon: Icons.location_on_outlined,
                              label: coordsText,
                              bg: AppColors.surfaceSubtle,
                              fg: const Color(0xFF334155),
                            ),
                            if (event.batteryLevel != null)
                              _buildMetaChip(
                                icon: Icons.battery_std_rounded,
                                label: 'Pin ${event.batteryLevel}%',
                                bg: AppColors.surfaceSubtle,
                                fg: const Color(0xFF334155),
                              ),
                            if (event.hasAudio)
                              _buildMetaChip(
                                label:
                                    '🎙️ Ghi âm ${event.audioDurationSec ?? 15}s (E2EE)',
                                bg: const Color(0xFFEFF6FF),
                                fg: const Color(0xFF1D4ED8),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () {
                                showEvidenceVerificationSheet(
                                  context: context,
                                  appState: appState,
                                  event: event,
                                );
                              },
                              icon: const Icon(
                                Icons.verified_user_outlined,
                                size: 15,
                                color: Color(0xFF0F766E),
                              ),
                              label: const Text(
                                'Kiểm chứng toàn vẹn',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF0F766E),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              style: OutlinedButton.styleFrom(
                                side: const BorderSide(color: Color(0xFF99F6E4)),
                                backgroundColor: const Color(0xFFF0FDFA),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () {
                                showSosCoordinateShareSheet(
                                  context: context,
                                  event: event,
                                  myLocation: appState.currentLocation,
                                );
                              },
                              icon: const Icon(
                                Icons.share_location_rounded,
                                size: 16,
                              ),
                              label: const Text(
                                'Chia sẻ tọa độ',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                            FilledButton.tonalIcon(
                              onPressed: () {
                                appState.setSelectedNavIndex(2);
                                appState.focusLocation(
                                  LatLng(event.lat, event.lng),
                                );
                                Navigator.of(context).popUntil((r) => r.isFirst);
                              },
                              icon: const Icon(Icons.map_rounded, size: 16),
                              label: const Text(
                                'Xem bản đồ',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildMetaChip({
    IconData? icon,
    required String label,
    required Color bg,
    required Color fg,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: fg),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}
