import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/data/models/family.dart';

/// Màn hình Trang chủ dành riêng cho Ông/Bà (R4.4):
/// - Chữ cực lớn (>= 20sp nội dung, 24–30sp tiêu đề & nút)
/// - Tương phản cao, nút bấm cao >= 68dp dễ thao tác
/// - 4 tác vụ cốt lõi: Chào buổi sáng, Uống thuốc, Gọi Con/Cháu, Khẩn cấp SOS
class GrandparentHomeScreen extends StatefulWidget {
  const GrandparentHomeScreen({
    super.key,
    this.showStandardViewAction = false,
    this.onOpenStandardView,
    this.dryRunDial = false,
  });

  final bool showStandardViewAction;
  final VoidCallback? onOpenStandardView;
  final bool dryRunDial;

  @override
  State<GrandparentHomeScreen> createState() => _GrandparentHomeScreenState();
}

class _GrandparentHomeScreenState extends State<GrandparentHomeScreen> {
  bool _isCheckingIn = false;
  bool _isSendingSos = false;
  final Set<String> _completingTaskIds = <String>{};

  Future<void> _handleMorningCheckin(AppState state) async {
    if (_isCheckingIn || state.hasElderCheckedInToday) return;
    setState(() => _isCheckingIn = true);
    try {
      final res = await state.submitElderMorningCheckin();
      if (!mounted) return;
      if (res.ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Đã gửi lời chào buổi sáng tới con cháu!',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            backgroundColor: AppColors.safeGreen,
          ),
        );
      } else if (res.error != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              res.error!,
              style: const TextStyle(fontSize: 18),
            ),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isCheckingIn = false);
    }
  }

  Future<void> _handleMedicineDone(AppState state, FamilyTask task) async {
    if (_completingTaskIds.contains(task.id)) return;
    setState(() => _completingTaskIds.add(task.id));
    try {
      final err = await state.markFamilyTaskDone(task);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            err ?? 'Đã ghi nhận Ông/Bà đã uống: ${task.title}',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
          backgroundColor: err == null ? AppColors.safeGreen : AppColors.danger,
        ),
      );
    } finally {
      if (mounted) setState(() => _completingTaskIds.remove(task.id));
    }
  }

  Future<void> _handleCallFamily(AppState state) async {
    final contacts = state.medicalCard.emergencyContacts;
    final familyParents = state.myFamily?.parents ?? const <FamilyMember>[];

    final palette = AppPalette.of(context);
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: palette.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        final sheetPalette = AppPalette.of(ctx);
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'GỌI CON / CHÁU',
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    color: sheetPalette.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Chạm nút bên dưới để mở bàn phím gọi ngay:',
                  style: TextStyle(
                    fontSize: 20,
                    color: sheetPalette.textSecondary,
                  ),
                ),
                const SizedBox(height: 16),
                for (final c in contacts) ...[
                  _ElderActionButton(
                    key: Key('elder_dial_contact_${c.phone}'),
                    label: 'Gọi ${c.name} (${c.phone})',
                    icon: Icons.phone_in_talk_rounded,
                    backgroundColor: AppColors.nightBlue,
                    foregroundColor: Colors.white,
                    onPressed: () async {
                      Navigator.of(ctx).pop();
                      await state.emergencyMedicalCardService
                          .dialEmergencyNumber(
                            c.phone,
                            dryRun: widget.dryRunDial,
                          );
                    },
                  ),
                  const SizedBox(height: 12),
                ],
                if (contacts.isEmpty) ...[
                  for (final p in familyParents.take(3)) ...[
                    Container(
                      padding: const EdgeInsets.all(16),
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: sheetPalette.goldBg,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: AppColors.lanternGold.withValues(alpha: 0.6),
                          width: 1.5,
                        ),
                      ),
                      child: Text(
                        '${p.displayName} (${p.relation ?? p.roleLabel}) — chưa lưu số điện thoại trong Thẻ y tế',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                          color: sheetPalette.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ],
                _ElderActionButton(
                  key: const Key('elder_dial_115_btn'),
                  label: 'Gọi Cấp cứu 115',
                  icon: Icons.local_hospital_rounded,
                  backgroundColor: AppColors.danger,
                  foregroundColor: Colors.white,
                  onPressed: () async {
                    Navigator.of(ctx).pop();
                    await state.emergencyMedicalCardService
                        .dialEmergencyNumber('115', dryRun: widget.dryRunDial);
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _handleSos(AppState state) async {
    if (_isSendingSos || state.isSosActive) return;
    setState(() => _isSendingSos = true);
    try {
      await state.triggerSos(triggerSource: 'manual');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'ĐÃ GỬI TÍN HIỆU KHẨN CẤP SOS TỚI GIA ĐÌNH!',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
          ),
          backgroundColor: Color(0xFFB91C1C),
        ),
      );
    } finally {
      if (mounted) setState(() => _isSendingSos = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final palette = AppPalette.of(context);
    final family = state.myFamily;
    final medTasks = state.todayMedicationTasks;
    final checkedIn = state.hasElderCheckedInToday;
    final myCheckin = state.elderCheckinsToday.isEmpty
        ? null
        : state.elderCheckinsToday.first;

    return Scaffold(
      backgroundColor: palette.background,
      appBar: AppBar(
        backgroundColor: palette.surface,
        foregroundColor: palette.textPrimary,
        elevation: 0,
        toolbarHeight: 68,
        title: Text(
          'Trang chủ Ông/Bà',
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w800,
            color: palette.textPrimary,
          ),
        ),
        actions: [
          if (widget.showStandardViewAction && widget.onOpenStandardView != null)
            TextButton.icon(
              key: const Key('elder_switch_standard_btn'),
              onPressed: widget.onOpenStandardView,
              icon: const Icon(Icons.map_rounded, size: 22),
              label: const Text(
                'Bản đồ',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 120),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
            // Lời chào dễ đọc
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: palette.border, width: 1.5),
                boxShadow: palette.cardShadow,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Kính chào ${state.userProfile?.displayName ?? 'Ông/Bà'}',
                    style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                      color: palette.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    family != null
                        ? 'Gia đình: ${family.name}'
                        : 'Chế độ chữ lớn, nút bấm rõ ràng',
                    style: TextStyle(
                      fontSize: 20,
                      color: palette.textSecondary,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // 1. Nút Chào buổi sáng — Tôi ổn (xanh lá an toàn #2E9E6B)
            _ElderActionButton(
              key: const Key('elder_morning_checkin_btn'),
              label: checkedIn
                  ? 'Đã check-in hôm nay${myCheckin?.checkedInAt != null ? ' (${familyTimeLabel(myCheckin!.checkedInAt)})' : ''}'
                  : (_isCheckingIn
                        ? 'Đang gửi check-in...'
                        : 'CHÀO BUỔI SÁNG — TÔI ỔN'),
              icon: checkedIn
                  ? Icons.check_circle_rounded
                  : Icons.wb_sunny_rounded,
              backgroundColor: AppColors.safeGreen,
              foregroundColor: Colors.white,
              minHeight: 78,
              onPressed: checkedIn || _isCheckingIn
                  ? null
                  : () => _handleMorningCheckin(state),
            ),
            const SizedBox(height: 20),

            // 2. Thẻ UỐNG THUỐC hôm nay
            Container(
              key: const Key('elder_medication_section'),
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: palette.border, width: 1.5),
                boxShadow: palette.cardShadow,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.medication_rounded,
                        size: 30,
                        color: palette.goldText,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'UỐNG THUỐC HÔM NAY',
                          style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                            color: palette.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (medTasks.isEmpty)
                    Text(
                      'Hôm nay không có lịch uống thuốc nào.',
                      style: TextStyle(
                        fontSize: 20,
                        color: palette.textSecondary,
                      ),
                    )
                  else
                    for (final task in medTasks) ...[
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: task.isOpen ? palette.goldBg : palette.safeBg,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: task.isOpen
                                ? AppColors.lanternGold
                                : palette.safe,
                            width: 1.5,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              task.title,
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                color: palette.textPrimary,
                              ),
                            ),
                            if ((task.description ?? '').trim().isNotEmpty ||
                                task.sortTime != null) ...[
                              const SizedBox(height: 6),
                              Text(
                                [
                                  if ((task.description ?? '').trim().isNotEmpty)
                                    task.description!.trim(),
                                  if (task.sortTime != null)
                                    'Giờ uống: ${familyTimeLabel(task.sortTime)}',
                                ].join(' • '),
                                style: TextStyle(
                                  fontSize: 20,
                                  color: palette.textSecondary,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            if (task.isOpen)
                              _ElderActionButton(
                                key: Key('elder_med_done_${task.id}'),
                                label: _completingTaskIds.contains(task.id)
                                    ? 'Đang ghi nhận...'
                                    : 'Đã uống',
                                icon: Icons.check_rounded,
                                backgroundColor: AppColors.lanternGold,
                                foregroundColor: AppColors.nightBlue,
                                minHeight: 68,
                                onPressed: _completingTaskIds.contains(task.id)
                                    ? null
                                    : () => _handleMedicineDone(state, task),
                              )
                            else
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 14,
                                  horizontal: 16,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.safeGreen,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: const Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.verified_rounded,
                                      color: Colors.white,
                                      size: 26,
                                    ),
                                    SizedBox(width: 8),
                                    Text(
                                      'Đã uống xong',
                                      style: TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                ],
              ),
            ),
            const SizedBox(height: 16),

            // 3. Nút GỌI CON / CHÁU (Xanh đêm #17324D / Vàng đèn trong chế độ tối)
            _ElderActionButton(
              key: const Key('elder_call_family_btn'),
              label: 'GỌI CON / CHÁU',
              icon: Icons.call_rounded,
              backgroundColor: palette.isDark
                  ? AppColors.lanternGold
                  : AppColors.nightBlue,
              foregroundColor: palette.isDark
                  ? AppColors.nightBlue
                  : Colors.white,
              minHeight: 74,
              onPressed: () => _handleCallFamily(state),
            ),
            const SizedBox(height: 16),

            // 4. Nút KHẨN CẤP SOS (Đỏ #E5383B chỉ cho SOS)
            _ElderActionButton(
              key: const Key('elder_sos_btn'),
              label: state.isSosActive
                  ? 'ĐANG BÁO ĐỘNG SOS!'
                  : (_isSendingSos ? 'ĐANG GỬI SOS...' : 'KHẨN CẤP SOS'),
              icon: Icons.sos_rounded,
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.white,
              minHeight: 80,
              onPressed: state.isSosActive || _isSendingSos
                  ? null
                  : () => _handleSos(state),
            ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ElderActionButton extends StatelessWidget {
  const _ElderActionButton({
    super.key,
    required this.label,
    required this.icon,
    required this.backgroundColor,
    required this.foregroundColor,
    required this.onPressed,
    this.minHeight = 72,
  });

  final String label;
  final IconData icon;
  final Color backgroundColor;
  final Color foregroundColor;
  final VoidCallback? onPressed;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight),
      child: ElevatedButton.icon(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: backgroundColor,
          disabledBackgroundColor: backgroundColor.withValues(alpha: 0.85),
          foregroundColor: foregroundColor,
          disabledForegroundColor: foregroundColor,
          minimumSize: Size(double.infinity, minHeight),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          elevation: 0,
        ),
        icon: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: foregroundColor.withValues(alpha: 0.15),
          ),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Icon(icon, size: 30),
          ),
        ),
        label: Text(
          label,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w800,
            height: 1.2,
          ),
        ),
      ),
    );
  }
}
