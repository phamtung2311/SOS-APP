import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/data/services/community_risk_service.dart';

/// Hiển thị hộp thoại báo cáo điểm rủi ro cộng đồng tại [initialLocation].
Future<CommunityRiskPoint?> showReportRiskSheet({
  required BuildContext context,
  required CommunityRiskService communityRiskService,
  required LatLng initialLocation,
}) {
  return showModalBottomSheet<CommunityRiskPoint>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => ReportRiskSheet(
      communityRiskService: communityRiskService,
      initialLocation: initialLocation,
    ),
  );
}

class ReportRiskSheet extends StatefulWidget {
  const ReportRiskSheet({
    super.key,
    required this.communityRiskService,
    required this.initialLocation,
  });

  final CommunityRiskService communityRiskService;
  final LatLng initialLocation;

  @override
  State<ReportRiskSheet> createState() => _ReportRiskSheetState();
}

class _ReportRiskSheetState extends State<ReportRiskSheet> {
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _descController = TextEditingController();

  String _category = 'flood';
  String _severity = 'HIGH';
  double _radiusMeters = 250;
  bool _submitting = false;
  String? _error;

  static const List<(String, String, IconData)> _categories =
      <(String, String, IconData)>[
    ('flood', 'Ngập lụt', Icons.water_drop_rounded),
    ('poor_lighting', 'Đường tối', Icons.nights_stay_rounded),
    ('accident', 'Tai nạn', Icons.car_crash_rounded),
    ('theft_robbery', 'Mất an ninh', Icons.warning_amber_rounded),
    ('roadblock', 'Chắn đường', Icons.construction_rounded),
    ('other', 'Khác', Icons.report_problem_outlined),
  ];

  static const List<(String, String, Color)> _severities =
      <(String, String, Color)>[
    ('LOW', 'Thấp', Color(0xFF0284C7)),
    ('MEDIUM', 'Trung bình', Color(0xFFD97706)),
    ('HIGH', 'Cao', Color(0xFFEA580C)),
    ('CRITICAL', 'Nghiêm trọng', Color(0xFFDC2626)),
  ];

  @override
  void dispose() {
    _titleController.dispose();
    _descController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final title = _titleController.text.trim();
    if (title.length < 3) {
      setState(() => _error = 'Vui lòng nhập tiêu đề tối thiểu 3 ký tự.');
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final created = await widget.communityRiskService.submitRiskReport(
        category: _category,
        severity: _severity,
        title: title,
        description: _descController.text.trim(),
        lat: widget.initialLocation.latitude,
        lng: widget.initialLocation.longitude,
        radiusMeters: _radiusMeters.round(),
      );
      if (!mounted) return;
      Navigator.of(context).pop(created);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Không thể gửi báo cáo: $e';
        _submitting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: const Color(0xFFCBD5E1),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    const Icon(
                      Icons.add_location_alt_rounded,
                      color: Color(0xFFEA580C),
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Báo cáo điểm rủi ro cộng đồng',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF0FDF4),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFBBF7D0)),
                  ),
                  child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.privacy_tip_outlined,
                        size: 16,
                        color: Color(0xFF15803D),
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Điểm rủi ro sẽ được hệ thống kiểm duyệt an toàn cộng đồng xác minh trước khi hiển thị; danh tính của bạn được ẩn hoàn toàn với người dùng khác.',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: Color(0xFF166534),
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Tọa độ điểm công cộng: ${widget.initialLocation.latitude.toStringAsFixed(5)}, ${widget.initialLocation.longitude.toStringAsFixed(5)}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontFamily: 'monospace',
                    color: Color(0xFF64748B),
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Loại rủi ro',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _categories.map((item) {
                    final selected = _category == item.$1;
                    return ChoiceChip(
                      selected: selected,
                      avatar: Icon(item.$3, size: 16),
                      label: Text(item.$2, style: const TextStyle(fontSize: 12)),
                      onSelected: (_) => setState(() => _category = item.$1),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Mức độ nghiêm trọng',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: _severities.map((item) {
                    final selected = _severity == item.$1;
                    return ChoiceChip(
                      selected: selected,
                      selectedColor: item.$3.withValues(alpha: 0.18),
                      label: Text(
                        item.$2,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: selected ? item.$3 : const Color(0xFF334155),
                        ),
                      ),
                      onSelected: (_) => setState(() => _severity = item.$1),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Bán kính ảnh hưởng',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '${_radiusMeters.round()} m',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFEA580C),
                      ),
                    ),
                  ],
                ),
                Slider(
                  value: _radiusMeters,
                  min: 50,
                  max: 2000,
                  divisions: 39,
                  label: '${_radiusMeters.round()} m',
                  onChanged: (v) => setState(() => _radiusMeters = v),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _titleController,
                  maxLength: 120,
                  decoration: InputDecoration(
                    labelText: 'Tiêu đề ngắn gọn *',
                    hintText: 'VD: Ngập sâu 50cm ngã tư Nguyễn Trãi',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _descController,
                  maxLength: 400,
                  maxLines: 3,
                  decoration: InputDecoration(
                    labelText: 'Mô tả chi tiết (tùy chọn)',
                    hintText: 'Ghi chú tình trạng khu vực để người đi đường tránh...',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    _error!,
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFFDC2626),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _submitting ? null : _submit,
                    icon: _submitting
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.send_rounded),
                    label: const Text('Gửi báo cáo chờ kiểm duyệt an toàn'),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFEA580C),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
