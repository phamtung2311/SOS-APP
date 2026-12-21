import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/sos_event.dart';
import 'package:sos_safe_family/data/services/sos_evidence_service.dart';

/// Hiển thị bảng kiểm chứng toàn vẹn 2 tầng cho bằng chứng SOS:
/// - Tầng 1: Chuỗi băm SHA-256 (`prevHash` -> `entryHash`) & chữ ký số ECDSA P-256 (Android Keystore).
/// - Tầng 2: Đối chiếu gắn kết ciphertext E2EE (`SHA-256(ciphertext) === payloadHash`).
Future<void> showEvidenceVerificationSheet({
  required BuildContext context,
  required AppState appState,
  required SosEvent event,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => EvidenceVerificationSheet(
      appState: appState,
      event: event,
    ),
  );
}

class EvidenceVerificationSheet extends StatefulWidget {
  const EvidenceVerificationSheet({
    super.key,
    required this.appState,
    required this.event,
    this.initialReport,
  });

  final AppState appState;
  final SosEvent event;
  final EvidenceVerificationReport? initialReport;

  @override
  State<EvidenceVerificationSheet> createState() =>
      _EvidenceVerificationSheetState();
}

class _EvidenceVerificationSheetState extends State<EvidenceVerificationSheet> {
  EvidenceVerificationReport? _report;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    if (widget.initialReport != null) {
      _report = widget.initialReport;
      _loading = false;
    } else {
      _runVerification();
    }
  }

  Future<void> _runVerification() async {
    setState(() => _loading = true);
    final report =
        await widget.appState.fetchAndVerifySosEvidence(widget.event.sosId);
    if (!mounted) return;
    setState(() {
      _report = report;
      _loading = false;
    });
  }

  String _shortHex(String value, {int head = 10, int tail = 6}) {
    if (value.length <= head + tail + 3) return value;
    return '${value.substring(0, head)}...${value.substring(value.length - tail)}';
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    return DraggableScrollableSheet(
      initialChildSize: 0.78,
      minChildSize: 0.45,
      maxChildSize: 0.94,
      builder: (context, scrollController) {
        return Container(
          decoration: const BoxDecoration(
            color: Color(0xFFF8FAFC),
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFFCBD5E1),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
                child: Row(
                  children: [
                    const Icon(
                      Icons.verified_user_rounded,
                      color: Color(0xFF0F766E),
                      size: 24,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Kiểm chứng toàn vẹn bằng chứng SOS',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          Text(
                            'SOS ID: ${_shortHex(widget.event.sosId, head: 14, tail: 6)}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: Color(0xFF64748B),
                              fontFamily: 'monospace',
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: _loading ? null : _runVerification,
                      tooltip: 'Kiểm chứng lại',
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: _loading
                    ? const Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircularProgressIndicator(),
                            SizedBox(height: 14),
                            Text(
                              'Đang xác minh chuỗi băm SHA-256 & chữ ký ECDSA P-256...',
                              style: TextStyle(
                                fontSize: 13,
                                color: Color(0xFF475569),
                              ),
                            ),
                          ],
                        ),
                      )
                    : ListView(
                        controller: scrollController,
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                        children: [
                          if (report != null) _buildSummaryBanner(report),
                          const SizedBox(height: 14),
                          if (report != null && report.entries.isNotEmpty)
                            ...report.entries.map(_buildEntryCard)
                          else
                            _buildEmptyState(report),
                        ],
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSummaryBanner(EvidenceVerificationReport report) {
    final bool hasEvidence = report.hasEvidence;
    final bool isValid = hasEvidence && report.valid;
    final Color bgColor;
    final Color borderColor;
    final Color fgColor;
    final IconData icon;
    final String title;
    final String subtitle;

    if (!hasEvidence) {
      bgColor = const Color(0xFFFFFBEB);
      borderColor = const Color(0xFFFCD34D);
      fgColor = const Color(0xFF92400E);
      icon = Icons.info_outline_rounded;
      title = 'CHƯA CÓ CHUỖI BẰNG CHỨNG SỐ';
      subtitle = report.errorMessage ??
          'Sự kiện SOS này chưa ghi nhận mắt xích ký số trong sổ cái bằng chứng.';
    } else if (isValid) {
      bgColor = const Color(0xFFECFDF5);
      borderColor = const Color(0xFF34D399);
      fgColor = const Color(0xFF065F46);
      icon = Icons.verified_rounded;
      title = 'TOÀN VẸN HỢP LỆ (Xác thực Android Keystore ECDSA P-256)';
      subtitle =
          'Đã xác minh ${report.totalEntries} mắt xích liên tục (SHA-256 Hash Chain + ECDSA P-256 IEEE P1363${report.ciphertextBindingChecked ? " + Khớp Ciphertext E2EE" : ""}).';
    } else {
      bgColor = const Color(0xFFFEF2F2);
      borderColor = const Color(0xFFF87171);
      fgColor = const Color(0xFF991B1B);
      icon = Icons.gpp_bad_rounded;
      title = 'PHÁT HIỆN GIẢ MẠO / ĐỨT CHUỖI';
      subtitle =
          'Lỗi tại mắt xích #${report.brokenAtSeq ?? "?"}: ${report.reason ?? "Dữ liệu hoặc chữ ký không khớp"}.';
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor, width: 1.2),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: fgColor, size: 26),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: fgColor,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: fgColor.withValues(alpha: 0.9),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(EvidenceVerificationReport? report) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Text(
        report?.errorMessage ??
            'Không có mắt xích nào được lưu cho phiên SOS này.',
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 13, color: Color(0xFF64748B)),
      ),
    );
  }

  Widget _buildEntryCard(EvidenceEntryCheckResult item) {
    final e = item.entry;
    final bool isWatchdog = e.signerType == 'server_watchdog';
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: item.valid
              ? const Color(0xFFCBD5E1)
              : const Color(0xFFFCA5A5),
          width: item.valid ? 1 : 1.3,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: item.valid
                      ? const Color(0xFF0F766E)
                      : const Color(0xFFDC2626),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '#${e.seq} ${e.eventType}',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isWatchdog
                      ? 'Server Watchdog (Offline)'
                      : 'Android Keystore',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: isWatchdog
                        ? const Color(0xFFC2410C)
                        : const Color(0xFF0369A1),
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Icon(
                item.valid ? Icons.check_circle_rounded : Icons.error_rounded,
                size: 18,
                color: item.valid
                    ? const Color(0xFF059669)
                    : const Color(0xFFDC2626),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Thời điểm: ${e.capturedAt}',
            style: const TextStyle(
              fontSize: 11,
              color: Color(0xFF475569),
              fontFamily: 'monospace',
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'prevHash: ${_shortHex(e.prevHash)}\nentryHash: ${_shortHex(e.entryHash)}\npayloadHash: ${_shortHex(e.payloadHash)}\nKey FP: ${_shortHex(e.signingKeyFingerprint, head: 12, tail: 8)}',
            style: const TextStyle(
              fontSize: 10.5,
              height: 1.45,
              color: Color(0xFF64748B),
              fontFamily: 'monospace',
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _checkChip('Chuỗi prevHash', item.prevHashValid),
              _checkChip('Hash mắt xích', item.hashValid),
              _checkChip('Chữ ký ECDSA P-256', item.signatureValid),
              if (item.ciphertextBindingChecked)
                _checkChip(
                  'Khớp Ciphertext E2EE',
                  item.ciphertextBindingValid,
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _checkChip(String label, bool ok) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: ok ? const Color(0xFFECFDF5) : const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: ok ? const Color(0xFF6EE7B7) : const Color(0xFFFCA5A5),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            ok ? Icons.check_rounded : Icons.close_rounded,
            size: 13,
            color: ok ? const Color(0xFF059669) : const Color(0xFFDC2626),
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: ok ? const Color(0xFF065F46) : const Color(0xFF991B1B),
            ),
          ),
        ],
      ),
    );
  }
}
