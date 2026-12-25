import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/data/models/sos_drill.dart';

/// Màn hình Diễn tập SOS hằng tháng (R4.6):
/// - Gắn nhãn rõ ràng "DIỄN TẬP SOS — KHÔNG PHẢI TÌNH HUỐNG THẬT"
/// - Hoàn toàn không phát SOS thật và không gửi SMS dự phòng
/// - Theo dõi tỷ lệ thiết bị nhận thông báo, người chưa nhận được & sẵn sàng
class SosDrillScreen extends StatefulWidget {
  const SosDrillScreen({super.key});

  @override
  State<SosDrillScreen> createState() => _SosDrillScreenState();
}

class _SosDrillScreenState extends State<SosDrillScreen> {
  bool _starting = false;
  bool _participating = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) AppScope.read(context).refreshSosDrills();
    });
  }

  void _snack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? AppColors.danger : AppColors.safeGreen,
      ),
    );
  }

  Future<void> _handleStartDrill(AppState state) async {
    if (_starting) return;
    setState(() => _starting = true);
    try {
      final res = await state.startMonthlySosDrill();
      if (!mounted) return;
      if (res.error != null) {
        _snack(res.error!, isError: true);
      } else {
        _snack('Đã phát diễn tập an toàn tới cả gia đình');
      }
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _handleParticipate(AppState state) async {
    if (_participating) return;
    setState(() => _participating = true);
    try {
      final err = await state.participateInSosDrill();
      if (!mounted) return;
      if (err != null) {
        _snack(err, isError: true);
      } else {
        _snack('Đã xác nhận sẵn sàng trong đợt diễn tập!');
      }
    } finally {
      if (mounted) setState(() => _participating = false);
    }
  }

  String _formatDate(DateTime? d) {
    if (d == null) return 'Chưa có';
    final l = d.toLocal();
    return '${l.day.toString().padLeft(2, '0')}/${l.month.toString().padLeft(2, '0')}/${l.year} ${familyTimeLabel(l)}';
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final family = state.myFamily;
    final isParent = family?.iAmParent ?? false;
    final report = state.latestSosDrillReport;
    final cadence = state.sosDrillCadence;
    final activeDrill = state.activeSosDrillNotice ?? report?.drill;

    return Scaffold(
      backgroundColor: AppColors.backgroundLight,
      appBar: AppBar(
        title: const Text('Diễn tập SOS hằng tháng'),
        backgroundColor: Colors.white,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: 'Làm mới báo cáo',
            onPressed: state.sosDrillService.isLoading
                ? null
                : () => state.refreshSosDrills(),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => state.refreshSosDrills(),
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Banner gán nhãn diễn tập rõ ràng
              Container(
                key: const Key('sos_drill_banner'),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF3C7),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: const Color(0xFFF59E0B),
                    width: 1.5,
                  ),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.campaign_rounded,
                      color: Color(0xFFB45309),
                      size: 24,
                    ),
                    SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'DIỄN TẬP SOS — KHÔNG PHẢI TÌNH HUỐNG THẬT',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF92400E),
                            ),
                          ),
                          SizedBox(height: 4),
                          Text(
                            'Đợt kiểm tra hằng tháng giúp chắc chắn máy của các thành viên vẫn nhận được thông báo. Không tạo sự kiện SOS thật và không gửi SMS dự phòng.',
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.35,
                              color: Color(0xFF78350F),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // Chu kỳ diễn tập hằng tháng
              Card(
                key: const Key('sos_drill_cadence_card'),
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: const BorderSide(color: AppColors.borderLight),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.calendar_month_rounded,
                            color: AppColors.accentBlue,
                          ),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              'Lịch diễn tập định kỳ (30 ngày)',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: cadence.isDue
                                  ? const Color(0xFFFEF3C7)
                                  : AppColors.safeBg,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              cadence.isDue ? 'Đến kỳ tháng này' : 'Đã đạt chuẩn',
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: cadence.isDue
                                    ? const Color(0xFFB45309)
                                    : AppColors.safeGreen,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Lần gần nhất: ${_formatDate(cadence.lastDrillAt)}',
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      Text(
                        'Kỳ đề xuất tiếp theo: ${_formatDate(cadence.nextRecommendedAt)}',
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // Nút hành động
              if (isParent) ...[
                FilledButton.icon(
                  key: const Key('start_sos_drill_btn'),
                  onPressed: _starting ? null : () => _handleStartDrill(state),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.accentBlue,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  icon: const Icon(Icons.play_circle_fill_rounded),
                  label: Text(
                    _starting ? 'Đang phát diễn tập...' : 'Phát diễn tập tháng này',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              if (activeDrill != null) ...[
                FilledButton.icon(
                  key: const Key('participate_sos_drill_btn'),
                  onPressed: _participating
                      ? null
                      : () => _handleParticipate(state),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.safeGreen,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  icon: const Icon(Icons.check_circle_rounded),
                  label: Text(
                    _participating
                        ? 'Đang gửi xác nhận...'
                        : 'Tôi đã nhận & sẵn sàng',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(height: 16),
              ],

              // Báo cáo kết quả diễn tập gần nhất
              if (report == null)
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppColors.borderLight),
                  ),
                  child: const Text(
                    'Gia đình chưa thực hiện đợt diễn tập SOS nào. Phụ huynh hãy bấm "Phát diễn tập tháng này" để kiểm tra khả năng nhận cảnh báo của mọi thiết bị.',
                    style: TextStyle(
                      fontSize: 13.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                )
              else ...[
                _ReportCard(report: report),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ReportCard extends StatelessWidget {
  const _ReportCard({required this.report});

  final SosDrillReport report;

  @override
  Widget build(BuildContext context) {
    return Card(
      key: const Key('sos_drill_report_card'),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: AppColors.borderLight),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              report.drill.title,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                _StatPill(
                  label: 'Đã nhận máy',
                  value: '${report.deliveredCount}/${report.totalMembers}',
                  color: AppColors.accentBlue,
                ),
                const SizedBox(width: 8),
                _StatPill(
                  label: 'Đã sẵn sàng',
                  value: '${report.participatedCount}/${report.totalMembers}',
                  color: AppColors.safeGreen,
                ),
                const SizedBox(width: 8),
                _StatPill(
                  label: 'Chưa nhận',
                  value: '${report.notReceivedCount}',
                  color: report.notReceivedCount > 0
                      ? AppColors.danger
                      : AppColors.textSecondary,
                ),
              ],
            ),
            if (report.notReceivedMembers.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                key: const Key('sos_drill_not_received_section'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.dangerBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppColors.danger.withValues(alpha: 0.4),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Thiết bị chưa nhận được thông báo:',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: AppColors.danger,
                      ),
                    ),
                    const SizedBox(height: 4),
                    for (final m in report.notReceivedMembers)
                      Text(
                        '• ${m.displayName} (${FamilyRole.label(m.familyRole)}) — cần kiểm tra pin/thông báo',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textPrimary,
                        ),
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            const Text(
              'Chi tiết từng thành viên:',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            for (final m in report.members) ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  m.participated
                      ? Icons.verified_rounded
                      : (m.delivered
                            ? Icons.mark_chat_read_rounded
                            : Icons.notifications_off_rounded),
                  color: m.participated
                      ? AppColors.safeGreen
                      : (m.delivered ? AppColors.accentBlue : AppColors.danger),
                ),
                title: Text(
                  m.displayName,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
                subtitle: Text(
                  [
                    if (m.participated)
                      'Đã xác nhận sẵn sàng'
                    else if (m.delivered)
                      'Đã nhận thông báo trên máy'
                    else
                      'Chưa nhận được thông báo',
                    if (m.healthSnapshot?['status'] != null)
                      'Sức khỏe: ${m.healthSnapshot!['status']}',
                  ].join(' • '),
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _StatPill extends StatelessWidget {
  const _StatPill({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          children: [
            Text(
              value,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
            Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
