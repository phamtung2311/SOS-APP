import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/core/theme/app_ui_kit.dart';
import 'package:sos_safe_family/data/models/medical_card.dart';
import 'package:sos_safe_family/data/services/emergency_medical_card_service.dart';

/// Màn hình **Thẻ Y Tế Khẩn Cấp (R4.2)** — Zero-Server-PHI.
///
/// - Dữ liệu sức khỏe lưu mã hóa 100% cục bộ, không gửi lên server.
/// - Hiển thị màn hình khóa mặc định TẮT, chỉ kích hoạt khi người dùng bật.
/// - Có 4 nút gọi nhanh khẩn cấp `112`, `113`, `114`, `115` (mở trình quay số `ACTION_DIAL`).
class MedicalCardScreen extends StatefulWidget {
  const MedicalCardScreen({super.key, this.service});

  final EmergencyMedicalCardService? service;

  @override
  State<MedicalCardScreen> createState() => _MedicalCardScreenState();
}

class _MedicalCardScreenState extends State<MedicalCardScreen> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _dobCtrl = TextEditingController();
  final TextEditingController _allergiesCtrl = TextEditingController();
  final TextEditingController _conditionsCtrl = TextEditingController();
  final TextEditingController _medicationsCtrl = TextEditingController();
  final TextEditingController _notesCtrl = TextEditingController();
  final TextEditingController _contactNameCtrl = TextEditingController();
  final TextEditingController _contactPhoneCtrl = TextEditingController();
  final TextEditingController _contactRelationCtrl = TextEditingController();

  String _bloodType = '';
  List<MedicalEmergencyContact> _contacts = <MedicalEmergencyContact>[];
  bool _hydrated = false;
  bool _busy = false;

  static const List<String> _bloodTypes = <String>[
    'O+',
    'O-',
    'A+',
    'A-',
    'B+',
    'B-',
    'AB+',
    'AB-',
  ];

  EmergencyMedicalCardService? get _resolvedService =>
      widget.service ?? AppScope.maybeOf(context)?.emergencyMedicalCardService;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final svc = _resolvedService;
    if (svc != null && !_hydrated) {
      _hydrated = true;
      svc.initialize().then((_) {
        if (!mounted) return;
        _populateFromCard(svc.card);
      });
      _populateFromCard(svc.card);
    }
  }

  void _populateFromCard(MedicalCard card) {
    setState(() {
      _nameCtrl.text = card.fullName;
      _dobCtrl.text = card.dateOfBirth;
      _bloodType = card.bloodType;
      _allergiesCtrl.text = card.allergies.join(', ');
      _conditionsCtrl.text = card.chronicConditions.join(', ');
      _medicationsCtrl.text = card.medications.join(', ');
      _notesCtrl.text = card.notes;
      _contacts = List<MedicalEmergencyContact>.from(card.emergencyContacts);
    });
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _dobCtrl.dispose();
    _allergiesCtrl.dispose();
    _conditionsCtrl.dispose();
    _medicationsCtrl.dispose();
    _notesCtrl.dispose();
    _contactNameCtrl.dispose();
    _contactPhoneCtrl.dispose();
    _contactRelationCtrl.dispose();
    super.dispose();
  }

  List<String> _splitTags(String raw) => raw
      .split(RegExp(r'[,;\n]'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList(growable: false);

  MedicalCard _buildCardFromInputs({required bool showOnLockScreen}) {
    return MedicalCard(
      fullName: _nameCtrl.text.trim(),
      dateOfBirth: _dobCtrl.text.trim(),
      bloodType: _bloodType,
      allergies: _splitTags(_allergiesCtrl.text),
      chronicConditions: _splitTags(_conditionsCtrl.text),
      medications: _splitTags(_medicationsCtrl.text),
      emergencyContacts: List<MedicalEmergencyContact>.unmodifiable(_contacts),
      notes: _notesCtrl.text.trim(),
      showOnLockScreen: showOnLockScreen,
    );
  }

  Future<void> _save(EmergencyMedicalCardService svc) async {
    setState(() => _busy = true);
    try {
      await svc.saveCard(
        _buildCardFromInputs(showOnLockScreen: svc.isLockScreenEnabled),
      );
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Đã lưu Thẻ Y Tế mã hóa cục bộ trên thiết bị.'),
          backgroundColor: AppColors.safeGreen,
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleLockScreen(
    EmergencyMedicalCardService svc,
    bool enabled,
  ) async {
    setState(() => _busy = true);
    try {
      await svc.saveCard(_buildCardFromInputs(showOnLockScreen: enabled));
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            enabled
                ? 'Đã bật hiển thị Thẻ Y Tế trên màn hình khóa.'
                : 'Đã tắt & xóa Thẻ Y Tế khỏi màn hình khóa.',
          ),
          backgroundColor: enabled ? AppColors.safeGreen : AppColors.textPrimary,
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _addContact() {
    final phone = _contactPhoneCtrl.text.trim();
    if (phone.isEmpty) return;
    setState(() {
      _contacts.add(
        MedicalEmergencyContact(
          name: _contactNameCtrl.text.trim().isEmpty
              ? 'Người thân'
              : _contactNameCtrl.text.trim(),
          phone: phone,
          relation: _contactRelationCtrl.text.trim(),
        ),
      );
      _contactNameCtrl.clear();
      _contactPhoneCtrl.clear();
      _contactRelationCtrl.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final svc = _resolvedService;
    if (svc == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Thẻ Y Tế Khẩn Cấp')),
        body: const Center(child: Text('Dịch vụ Thẻ Y Tế chưa sẵn sàng.')),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.backgroundLight,
      appBar: AppBar(
        title: const Text(
          'Thẻ Y Tế Khẩn Cấp',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        backgroundColor: AppColors.backgroundLight,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
      ),
      body: ListenableBuilder(
        listenable: svc,
        builder: (context, _) {
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
            children: [
              // 1. 4 nút gọi nhanh 112 / 113 / 114 / 115
              const SectionHeader('GỌI KHẨN CẤP VIỆT NAM'),
              GridView.count(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: 2,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 2.35,
                children: [
                  _QuickDialCard(
                    key: const Key('quick_dial_112'),
                    number: '112',
                    label: 'Cứu nạn khẩn cấp',
                    icon: Icons.sos_rounded,
                    color: AppColors.danger,
                    onTap: () => svc.dialEmergencyNumber('112'),
                  ),
                  _QuickDialCard(
                    key: const Key('quick_dial_113'),
                    number: '113',
                    label: 'Công an',
                    icon: Icons.local_police_rounded,
                    color: AppColors.accentBlue,
                    onTap: () => svc.dialEmergencyNumber('113'),
                  ),
                  _QuickDialCard(
                    key: const Key('quick_dial_114'),
                    number: '114',
                    label: 'Cứu hỏa',
                    icon: Icons.local_fire_department_rounded,
                    color: const Color(0xFFEA580C),
                    onTap: () => svc.dialEmergencyNumber('114'),
                  ),
                  _QuickDialCard(
                    key: const Key('quick_dial_115'),
                    number: '115',
                    label: 'Cấp cứu y tế',
                    icon: Icons.medical_services_rounded,
                    color: AppColors.safeGreen,
                    onTap: () => svc.dialEmergencyNumber('115'),
                  ),
                ],
              ),
              const SizedBox(height: 18),

              // 2. Opt-in màn hình khóa (mặc định TẮT)
              const SectionHeader('HIỂN THỊ MÀN HÌNH KHÓA (MẶC ĐỊNH TẮT)'),
              GroupedSurfaceCard(
                children: [
                  SwitchListTile.adaptive(
                    key: const Key('medical_card_lockscreen_switch'),
                    secondary: AppIconBox(
                      icon: Icons.screen_lock_portrait_rounded,
                      iconColor: svc.isLockScreenEnabled
                          ? AppColors.safeGreen
                          : AppColors.textSecondary,
                      backgroundColor: svc.isLockScreenEnabled
                          ? AppColors.safeBg
                          : AppColors.surfaceSubtle,
                    ),
                    title: const Text(
                      'Hiển thị Thẻ Y Tế trên màn hình khóa',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: const Text(
                      'Mặc định TẮT để bảo vệ riêng tư sức khỏe. Chỉ lưu mã hóa cục bộ (Zero-Server-PHI) bằng AndroidKeyStore để nhân viên cấp cứu xem khi cần.',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    value: svc.isLockScreenEnabled,
                    onChanged: _busy
                        ? null
                        : (val) => _toggleLockScreen(svc, val),
                  ),
                ],
              ),
              const SizedBox(height: 18),

              // 3. Thông tin y tế
              const SectionHeader('HỒ SƠ Y TẾ CÁ NHÂN (MÃ HÓA CỤC BỘ)'),
              GroupedSurfaceCard(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          key: const Key('medical_full_name_field'),
                          controller: _nameCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Họ và tên',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          key: const Key('medical_dob_field'),
                          controller: _dobCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Ngày sinh',
                            hintText: 'VD: 15/08/1998',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Nhóm máu',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: _bloodTypes
                              .map(
                                (bt) => ChoiceChip(
                                  label: Text(bt),
                                  selected: _bloodType == bt,
                                  onSelected: (_) => setState(
                                    () => _bloodType = _bloodType == bt ? '' : bt,
                                  ),
                                ),
                              )
                              .toList(),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          key: const Key('medical_allergies_field'),
                          controller: _allergiesCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Dị ứng (ngăn cách bởi dấu phẩy)',
                            hintText: 'VD: Penicillin, Hải sản',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          key: const Key('medical_conditions_field'),
                          controller: _conditionsCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Bệnh nền (ngăn cách bởi dấu phẩy)',
                            hintText: 'VD: Hen suyễn, Tăng huyết áp',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          key: const Key('medical_medications_field'),
                          controller: _medicationsCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Thuốc đang dùng',
                            hintText: 'VD: Ventolin, Amlodipine',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          key: const Key('medical_notes_field'),
                          controller: _notesCtrl,
                          maxLines: 2,
                          decoration: const InputDecoration(
                            labelText: 'Ghi chú cho bác sĩ / cấp cứu',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),

              // 4. Người liên hệ khẩn cấp
              const SectionHeader('NGƯỜI LIÊN HỆ KHẨN CẤP'),
              GroupedSurfaceCard(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                key: const Key('medical_contact_name_field'),
                                controller: _contactNameCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Tên',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                key: const Key('medical_contact_relation_field'),
                                controller: _contactRelationCtrl,
                                decoration: const InputDecoration(
                                  labelText: 'Quan hệ',
                                  hintText: 'Bố / Mẹ',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                key: const Key('medical_contact_phone_field'),
                                controller: _contactPhoneCtrl,
                                keyboardType: TextInputType.phone,
                                decoration: const InputDecoration(
                                  labelText: 'Số điện thoại',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton(
                              key: const Key('add_medical_contact_btn'),
                              onPressed: _addContact,
                              child: const Text('Thêm'),
                            ),
                          ],
                        ),
                        if (_contacts.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          ...List<Widget>.generate(_contacts.length, (idx) {
                            final c = _contacts[idx];
                            return ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                '${c.name}${c.relation.isNotEmpty ? ' (${c.relation})' : ''}',
                              ),
                              subtitle: Text(c.phone),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    icon: const Icon(
                                      Icons.call_rounded,
                                      color: AppColors.safeGreen,
                                    ),
                                    onPressed: () =>
                                        svc.dialEmergencyNumber(c.phone),
                                  ),
                                  IconButton(
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                      color: AppColors.danger,
                                    ),
                                    onPressed: () => setState(
                                      () => _contacts.removeAt(idx),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              SizedBox(
                height: 50,
                child: FilledButton.icon(
                  key: const Key('save_medical_card_btn'),
                  onPressed: _busy ? null : () => _save(svc),
                  icon: const Icon(Icons.save_rounded),
                  label: const Text(
                    'Lưu Thẻ Y Tế (Mã hóa trên máy)',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _QuickDialCard extends StatelessWidget {
  const _QuickDialCard({
    super.key,
    required this.number,
    required this.label,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final String number;
  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(14),
      elevation: 1,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: color.withValues(alpha: 0.14),
                child: Icon(icon, color: color, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      number,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: color,
                      ),
                    ),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
