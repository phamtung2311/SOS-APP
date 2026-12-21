import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/core/theme/app_ui_kit.dart';
import 'package:sos_safe_family/data/services/emergency_medical_service.dart';

/// Màn hình **Thẻ Y tế Khẩn cấp & Mã QR (Zero-Server-PHI & Least Privilege — Task 4.1)**.
///
/// Hỗ trợ 2 chế độ:
/// - **Thẻ Khẩn Cấp & Mã QR:** Tương phản cao đỏ/trắng/đen dành cho nhân viên cứu hộ,
///   hiển thị mã QR tự chứa ký số ECDSA P-256 trong URL Fragment (`/medical#v=1&d=...&sig=...&pk=...`).
/// - **Chỉnh sửa & Cấp quyền Least Privilege:** Lưu 100% cục bộ trong Android Keystore.
/// Khi [readOnlyEmergencyMode] là `true` (mở từ màn hình khóa Emergency Bypass),
/// chỉ hiển thị Thẻ Khẩn Cấp ở chế độ chỉ đọc và không cho phép chỉnh sửa hay vào ứng dụng.
class EmergencyMedicalCardScreen extends StatefulWidget {
  const EmergencyMedicalCardScreen({
    super.key,
    required this.appState,
    this.readOnlyEmergencyMode = false,
  });

  final AppState appState;
  final bool readOnlyEmergencyMode;

  @override
  State<EmergencyMedicalCardScreen> createState() =>
      _EmergencyMedicalCardScreenState();
}

class _EmergencyMedicalCardScreenState
    extends State<EmergencyMedicalCardScreen> {
  int _selectedMode = 0; // 0: Thẻ & QR, 1: Chỉnh sửa & Least Privilege
  SignedMedicalQrBundle? _qrBundle;
  bool _loading = true;
  bool _saving = false;

  late final TextEditingController _nameCtrl;
  late final TextEditingController _allergiesCtrl;
  late final TextEditingController _conditionsCtrl;
  late final TextEditingController _medsCtrl;
  late final TextEditingController _contactNameCtrl;
  late final TextEditingController _contactPhoneCtrl;
  late final TextEditingController _notesCtrl;

  String _bloodType = 'Không rõ';
  EmergencyQrVisibilityConfig _visibility = const EmergencyQrVisibilityConfig();

  EmergencyMedicalService get _service =>
      widget.appState.emergencyMedicalService;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController();
    _allergiesCtrl = TextEditingController();
    _conditionsCtrl = TextEditingController();
    _medsCtrl = TextEditingController();
    _contactNameCtrl = TextEditingController();
    _contactPhoneCtrl = TextEditingController();
    _notesCtrl = TextEditingController();
    _initData();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _allergiesCtrl.dispose();
    _conditionsCtrl.dispose();
    _medsCtrl.dispose();
    _contactNameCtrl.dispose();
    _contactPhoneCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _initData() async {
    setState(() => _loading = true);
    final loaded = await _service.loadProfile();
    _syncControllersFromProfile(loaded);
    await _regenerateQr(loaded);
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (!widget.readOnlyEmergencyMode && !loaded.isConfigured) {
        _selectedMode = 1;
      }
    });
  }

  void _syncControllersFromProfile(EmergencyMedicalProfile p) {
    _nameCtrl.text = p.displayName.isNotEmpty
        ? p.displayName
        : (widget.appState.userProfile?.displayName ?? '');
    _bloodType = EmergencyMedicalProfile.bloodTypeOptions.contains(p.bloodType)
        ? p.bloodType
        : 'Không rõ';
    _allergiesCtrl.text = p.allergies;
    _conditionsCtrl.text = p.medicalConditions;
    _medsCtrl.text = p.medications;
    _contactNameCtrl.text = p.emergencyContactName;
    _contactPhoneCtrl.text = p.emergencyContactPhone;
    _notesCtrl.text = p.criticalNotes;
    _visibility = p.visibility;
  }

  Future<void> _regenerateQr(EmergencyMedicalProfile profile) async {
    try {
      final bundle = await _service.generateSignedMedicalQr(
        profileOverride: profile,
      );
      if (mounted) {
        setState(() => _qrBundle = bundle);
      }
    } catch (e) {
      debugPrint('[EmergencyMedicalCardScreen] QR signing error: $e');
    }
  }

  Future<void> _saveProfile() async {
    setState(() => _saving = true);
    try {
      final next = EmergencyMedicalProfile(
        displayName: _nameCtrl.text.trim(),
        bloodType: _bloodType,
        allergies: _allergiesCtrl.text.trim(),
        medicalConditions: _conditionsCtrl.text.trim(),
        medications: _medsCtrl.text.trim(),
        emergencyContactName: _contactNameCtrl.text.trim(),
        emergencyContactPhone: _contactPhoneCtrl.text.trim(),
        criticalNotes: _notesCtrl.text.trim(),
        visibility: _visibility,
      );
      await _service.saveProfile(next);
      await _regenerateQr(next);
      if (!mounted) return;
      setState(() => _selectedMode = 0);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppColors.safeGreen,
          content: Row(
            children: [
              Icon(Icons.check_circle_rounded, color: Colors.white, size: 18),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Đã lưu Hồ sơ Y tế cục bộ và cập nhật mã QR',
                ),
              ),
            ],
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = _service.profile;
    final isViewMode = _selectedMode == 0 || widget.readOnlyEmergencyMode;
    return Scaffold(
      backgroundColor:
          isViewMode ? AppColors.divider : AppColors.backgroundLight,
      appBar: AppBar(
        backgroundColor: isViewMode ? AppColors.sosDark : AppColors.surface,
        foregroundColor: isViewMode ? Colors.white : AppColors.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        bottom: isViewMode
            ? null
            : const PreferredSize(
                preferredSize: Size.fromHeight(1),
                child: Divider(
                  height: 1,
                  thickness: 1,
                  color: AppColors.borderLight,
                ),
              ),
        title: Text(
          widget.readOnlyEmergencyMode
              ? 'THẺ Y TẾ KHẨN CẤP (CHỈ ĐỌC)'
              : 'Thẻ Y tế Khẩn cấp & Mã QR',
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
        ),
        actions: [
          if (!widget.readOnlyEmergencyMode)
            TextButton.icon(
              onPressed: () {
                setState(() => _selectedMode = _selectedMode == 0 ? 1 : 0);
              },
              icon: Icon(
                _selectedMode == 0 ? Icons.edit_outlined : Icons.qr_code_2_rounded,
                color: _selectedMode == 0 ? Colors.white : AppColors.sosDark,
              ),
              label: Text(
                _selectedMode == 0 ? 'Chỉnh sửa' : 'Xem Thẻ QR',
                style: TextStyle(
                  color: _selectedMode == 0 ? Colors.white : AppColors.sosDark,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : isViewMode
              ? _buildEmergencyCardView(profile)
              : _buildEditLeastPrivilegeView(),
    );
  }

  Widget _buildEmergencyCardView(EmergencyMedicalProfile profile) {
    final v = profile.visibility;
    final bundle = _qrBundle;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Apple Wallet Medical ID Pass
          Container(
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(26),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x1E0F172A),
                  blurRadius: 28,
                  offset: Offset(0, 12),
                ),
                BoxShadow(
                  color: Color(0x0A0F172A),
                  blurRadius: 6,
                  offset: Offset(0, 2),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Coral Red Header Band
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Color(0xFFDC2626), Color(0xFF991B1B)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Icon(
                          Icons.medical_services_rounded,
                          color: Colors.white,
                          size: 26,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'THẺ Y TẾ KHẨN CẤP',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.0,
                                color: Colors.white.withValues(alpha: 0.85),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              profile.displayName.trim().isNotEmpty
                                  ? profile.displayName.trim()
                                  : 'Chưa thiết lập họ tên',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                                letterSpacing: -0.4,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (v.showBloodType && profile.bloodType != 'Không rõ')
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(16),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x22000000),
                                blurRadius: 8,
                                offset: Offset(0, 3),
                              ),
                            ],
                          ),
                          child: Column(
                            children: [
                              const Text(
                                'NHÓM MÁU',
                                style: TextStyle(
                                  fontSize: 8.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.4,
                                  color: AppColors.sosDark,
                                ),
                              ),
                              Text(
                                profile.bloodType,
                                style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w900,
                                  color: AppColors.sosDark,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),

                // White Pass Body
                Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.safeBg,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Row(
                          children: [
                            Icon(
                              Icons.verified_user_rounded,
                              size: 15,
                              color: AppColors.safeGreen,
                            ),
                            SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'Đã ký số phần cứng ECDSA P-256 — Chỉ lưu trên thiết bị',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.safeGreen,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      if (v.showAllergies && profile.allergies.trim().isNotEmpty)
                        _buildEmergencyField(
                          label: 'DỊ ỨNG (CẢNH BÁO)',
                          value: profile.allergies,
                          highlightDanger: true,
                        ),
                      if (v.showConditions &&
                          profile.medicalConditions.trim().isNotEmpty)
                        _buildEmergencyField(
                          label: 'BỆNH NỀN / TIỀN SỬ',
                          value: profile.medicalConditions,
                        ),
                      if (v.showMedications &&
                          profile.medications.trim().isNotEmpty)
                        _buildEmergencyField(
                          label: 'THUỐC ĐANG SỬ DỤNG',
                          value: profile.medications,
                        ),
                      if (v.showNotes &&
                          profile.criticalNotes.trim().isNotEmpty)
                        _buildEmergencyField(
                          label: 'GHI CHÚ CẤP CỨU',
                          value: profile.criticalNotes,
                        ),
                      if (v.showEmergencyContact &&
                          (profile.emergencyContactName.trim().isNotEmpty ||
                              profile.emergencyContactPhone.trim().isNotEmpty))
                        _buildEmergencyField(
                          label: 'NGƯỜI LIÊN HỆ KHẨN CẤP',
                          value:
                              '${profile.emergencyContactName.trim()} ${profile.emergencyContactPhone.trim()}'
                                  .trim(),
                        ),
                      if (!profile.isConfigured)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 10),
                          child: Text(
                            'Chưa có dữ liệu y tế. Nhấn "Chỉnh sửa" để thiết lập và bật các trường bạn cho phép hiển thị.',
                            style: TextStyle(
                              fontSize: 13,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),

                // Framed QR Footer
                if (bundle != null) ...[
                  const Divider(height: 1, color: AppColors.divider),
                  Container(
                    color: const Color(0xFFFAFBFD),
                    padding: const EdgeInsets.fromLTRB(18, 18, 18, 20),
                    child: Column(
                      children: [
                        const Text(
                          'MÃ QR Y TẾ KHẨN CẤP (QUÉT NGOẠI TUYẾN)',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.3,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Toàn bộ dữ liệu nằm trực tiếp trong mã QR — không gửi qua máy chủ.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(20),
                            boxShadow: AppColors.ambientShadow,
                          ),
                          child: QrImageView(
                            data: bundle.qrUrl,
                            version: QrVersions.auto,
                            size: 204,
                            backgroundColor: Colors.white,
                            errorCorrectionLevel: QrErrorCorrectLevel.M,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Key FP: ${bundle.keyFingerprint.substring(0, 16)}...${bundle.keyFingerprint.substring(bundle.keyFingerprint.length - 8)}',
                          style: const TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 14),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: () async {
                              await Clipboard.setData(
                                ClipboardData(text: bundle.qrUrl),
                              );
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Đã sao chép liên kết thẻ y tế',
                                  ),
                                ),
                              );
                            },
                            icon: const Icon(Icons.copy_rounded, size: 17),
                            label: const Text('Sao chép liên kết thẻ y tế'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmergencyField({
    required String label,
    required String value,
    bool highlightDanger = false,
  }) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: highlightDanger
            ? const Color(0xFFFEF2F2)
            : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: highlightDanger
              ? const Color(0xFFF87171)
              : const Color(0xFFE2E8F0),
          width: highlightDanger ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: highlightDanger
                  ? const Color(0xFFB91C1C)
                  : const Color(0xFF64748B),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: highlightDanger
                  ? const Color(0xFF7F1D1D)
                  : const Color(0xFF0F172A),
            ),
          ),
        ],
      ),
    );
  }

  Widget? _focusedCounter(
    BuildContext context, {
    required int currentLength,
    required int? maxLength,
    required bool isFocused,
  }) {
    if (!isFocused || maxLength == null) return null;
    return Text(
      '$currentLength/$maxLength',
      style: const TextStyle(
        fontSize: 11,
        color: AppColors.textSecondary,
      ),
    );
  }

  Widget _buildVisibilitySwitch({
    required String title,
    String? subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return SwitchListTile.adaptive(
      title: Text(
        title,
        style: const TextStyle(
          fontSize: 14.5,
          fontWeight: FontWeight.w500,
          color: AppColors.textPrimary,
        ),
      ),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle,
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.textSecondary,
              ),
            ),
      value: value,
      activeThumbColor: Colors.white,
      activeTrackColor: AppUiKit.switchActiveColor,
      inactiveThumbColor: Colors.white,
      inactiveTrackColor: AppColors.borderLight,
      trackOutlineColor: const WidgetStatePropertyAll<Color>(Colors.transparent),
      onChanged: onChanged,
    );
  }

  Widget _buildEditLeastPrivilegeView() {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 36),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.only(top: 1),
                child: Icon(
                  Icons.lock_rounded,
                  size: 16,
                  color: AppColors.textSecondary,
                ),
              ),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Dữ liệu chỉ lưu cục bộ trên máy này và tự xóa khi kích hoạt xóa từ xa.',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          const SectionHeader('THÔNG TIN Y TẾ'),
          GroupedSurfaceCard(
            padding: const EdgeInsets.all(16),
            showDividers: false,
            children: [
              TextField(
                controller: _nameCtrl,
                maxLength: 80,
                buildCounter: _focusedCounter,
                decoration: InputDecoration(
                  labelText: 'Họ tên hiển thị trên Thẻ Y tế',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _bloodType,
                decoration: InputDecoration(
                  labelText: 'Nhóm máu',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                items: EmergencyMedicalProfile.bloodTypeOptions
                    .map(
                      (b) => DropdownMenuItem<String>(value: b, child: Text(b)),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _bloodType = v);
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _allergiesCtrl,
                maxLength: 120,
                buildCounter: _focusedCounter,
                decoration: InputDecoration(
                  labelText: 'Dị ứng thuốc / thực phẩm',
                  hintText: 'VD: Dị ứng Penicillin, hải sản',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _conditionsCtrl,
                maxLength: 120,
                buildCounter: _focusedCounter,
                decoration: InputDecoration(
                  labelText: 'Bệnh nền / Tiền sử y tế',
                  hintText: 'VD: Hen suyễn, tiểu đường type 1',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _medsCtrl,
                maxLength: 120,
                buildCounter: _focusedCounter,
                decoration: InputDecoration(
                  labelText: 'Thuốc đang sử dụng',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _notesCtrl,
                maxLength: 120,
                maxLines: 2,
                buildCounter: _focusedCounter,
                decoration: InputDecoration(
                  labelText: 'Ghi chú khẩn cấp cho bác sĩ',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          const SectionHeader('NGƯỜI LIÊN HỆ KHẨN CẤP'),
          GroupedSurfaceCard(
            padding: const EdgeInsets.all(16),
            showDividers: false,
            children: [
              TextField(
                controller: _contactNameCtrl,
                maxLength: 80,
                buildCounter: _focusedCounter,
                decoration: InputDecoration(
                  labelText: 'Tên người liên hệ khẩn cấp',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _contactPhoneCtrl,
                maxLength: 32,
                buildCounter: _focusedCounter,
                keyboardType: TextInputType.phone,
                decoration: InputDecoration(
                  labelText: 'Số điện thoại liên hệ khẩn cấp',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          const SectionHeader('Thông tin hiển thị trên Mã QR'),
          GroupedSurfaceCard(
            dividerIndent: 16,
            children: [
              _buildVisibilitySwitch(
                title: 'Hiển thị Nhóm máu',
                value: _visibility.showBloodType,
                onChanged: (v) => setState(
                  () => _visibility = _visibility.copyWith(showBloodType: v),
                ),
              ),
              _buildVisibilitySwitch(
                title: 'Hiển thị Dị ứng',
                value: _visibility.showAllergies,
                onChanged: (v) => setState(
                  () => _visibility = _visibility.copyWith(showAllergies: v),
                ),
              ),
              _buildVisibilitySwitch(
                title: 'Hiển thị Bệnh nền',
                value: _visibility.showConditions,
                onChanged: (v) => setState(
                  () => _visibility = _visibility.copyWith(showConditions: v),
                ),
              ),
              _buildVisibilitySwitch(
                title: 'Hiển thị Thuốc đang dùng',
                value: _visibility.showMedications,
                onChanged: (v) => setState(
                  () => _visibility = _visibility.copyWith(showMedications: v),
                ),
              ),
              _buildVisibilitySwitch(
                title: 'Hiển thị Người liên hệ khẩn cấp',
                value: _visibility.showEmergencyContact,
                onChanged: (v) => setState(
                  () => _visibility =
                      _visibility.copyWith(showEmergencyContact: v),
                ),
              ),
              _buildVisibilitySwitch(
                title: 'Hiển thị Ghi chú khẩn cấp',
                value: _visibility.showNotes,
                onChanged: (v) => setState(
                  () => _visibility = _visibility.copyWith(showNotes: v),
                ),
              ),
              _buildVisibilitySwitch(
                title: 'Cho phép mở Thẻ Y tế từ Màn hình khóa',
                subtitle:
                    'Chế độ chỉ đọc — không mở khóa ứng dụng',
                value: _visibility.allowLockScreenBypass,
                onChanged: (v) => setState(
                  () => _visibility =
                      _visibility.copyWith(allowLockScreenBypass: v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            height: 52,
            child: FilledButton.icon(
              onPressed: _saving ? null : _saveProfile,
              icon: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.save_rounded),
              label: const Text(
                'Lưu hồ sơ & Cập nhật mã QR',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.sosDark,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
