import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/core/theme/app_ui_kit.dart';
import 'package:sos_safe_family/data/services/offline_sms_service.dart';

/// Màn hình cấu hình **SOS khi mất mạng chuyển sang SMS (R3.2)**.
///
/// - Mặc định TẮT cho tới khi người dùng đọc & đồng ý Công bố nổi bật (Prominent Disclosure).
/// - Hỗ trợ chế độ an toàn Google Play (`intent_composer`) và gửi thẳng (`direct_sms`).
class OfflineSmsSettingsScreen extends StatefulWidget {
  const OfflineSmsSettingsScreen({super.key, this.service});

  final OfflineSmsService? service;

  @override
  State<OfflineSmsSettingsScreen> createState() =>
      _OfflineSmsSettingsScreenState();
}

class _OfflineSmsSettingsScreenState extends State<OfflineSmsSettingsScreen> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _phoneCtrl = TextEditingController();

  bool _initialized = false;
  bool _busy = false;
  String? _dryRunPreview;

  OfflineSmsService? get _resolvedService =>
      widget.service ?? AppScope.maybeOf(context)?.offlineSmsService;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final svc = _resolvedService;
    if (svc != null && !_initialized) {
      _initialized = true;
      svc.initialize();
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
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

  Future<bool> _showProminentDisclosureDialog({
    required bool forDirectSms,
  }) async {
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Công bố sử dụng dữ liệu vị trí & SMS'),
        content: Text(
          forDirectSms
              ? 'Khi bật gửi SMS ngầm trực tiếp lúc mất mạng, ứng dụng sẽ sử dụng quyền SEND_SMS để tự động nhắn tọa độ GPS, thời gian và % pin của bạn tới các liên hệ khẩn cấp đã chọn khi SOS không thể gửi qua Internet.\n\nDữ liệu vị trí chỉ gửi tới người bạn tự thêm khi thực sự phát SOS ngoại tuyến.'
              : 'Khi bật SMS dự phòng lúc mất mạng, ứng dụng sẽ chuẩn bị tin nhắn chứa tọa độ GPS, thời gian và % pin để bạn gửi tới các liên hệ khẩn cấp đã chọn nếu SOS không thể tải lên máy chủ.\n\nTính năng mặc định TẮT và không tự gửi tin khi bạn chưa xác nhận.',
        ),
        actions: [
          TextButton(
            key: const Key('disclosure_decline_btn'),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Không đồng ý'),
          ),
          FilledButton(
            key: const Key('disclosure_accept_btn'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Đồng ý & Bật'),
          ),
        ],
      ),
    );
    return accepted == true;
  }

  Future<void> _handleToggleEnabled(
    OfflineSmsService svc,
    bool targetEnabled,
  ) async {
    if (!targetEnabled) {
      setState(() => _busy = true);
      try {
        await svc.setEnabled(
          enabled: false,
          prominentDisclosureAccepted: false,
        );
        _showSnack('Đã tắt SMS dự phòng khi mất mạng.');
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      return;
    }

    final accepted = await _showProminentDisclosureDialog(
      forDirectSms: svc.sendMode == OfflineSmsSendMode.directSms,
    );
    if (!accepted || !mounted) return;

    setState(() => _busy = true);
    try {
      await svc.setEnabled(
        enabled: true,
        prominentDisclosureAccepted: true,
      );
      if (svc.sendMode == OfflineSmsSendMode.directSms &&
          !svc.capabilities.canSendSilently &&
          svc.capabilities.platform == 'android') {
        await svc.requestSmsPermission();
      }
      _showSnack('Đã bật SMS vị trí dự phòng khi mất mạng.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleSelectMode(
    OfflineSmsService svc,
    String mode,
  ) async {
    if (mode == OfflineSmsSendMode.directSms) {
      final accepted = await _showProminentDisclosureDialog(forDirectSms: true);
      if (!accepted || !mounted) return;
      setState(() => _busy = true);
      try {
        await svc.setSendMode(mode);
        final granted = await svc.requestSmsPermission();
        if (!granted) {
          _showSnack(
            'Quyền SEND_SMS chưa được cấp — sẽ tự chuyển sang mở trình soạn SMS khi cần.',
            isError: false,
          );
        }
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      return;
    }

    setState(() => _busy = true);
    try {
      await svc.setSendMode(mode);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addContact(OfflineSmsService svc) async {
    final phone = _phoneCtrl.text.trim();
    if (phone.isEmpty) {
      _showSnack('Vui lòng nhập số điện thoại liên hệ khẩn cấp.', isError: true);
      return;
    }
    setState(() => _busy = true);
    try {
      await svc.addEmergencyContact(
        OfflineSmsContact(name: _nameCtrl.text.trim(), phone: phone),
      );
      _nameCtrl.clear();
      _phoneCtrl.clear();
      _showSnack('Đã lưu mã hóa liên hệ SMS dự phòng.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runDryRunPreview(OfflineSmsService svc) async {
    final msg = OfflineSmsService.buildSosSmsMessage(
      senderName: 'Thanh vien',
      lat: 21.02851,
      lng: 105.85420,
      timestamp: DateTime.now(),
      batteryPercent: 78,
    );
    if (svc.isEnabled && svc.emergencyContacts.isNotEmpty) {
      await svc.sendOfflineSos(
        sosId: 'dry_run_preview',
        senderName: 'Thanh vien',
        lat: 21.02851,
        lng: 105.85420,
        timestamp: DateTime.now(),
        batteryPercent: 78,
        dryRun: true,
      );
    }
    setState(() {
      _dryRunPreview = '$msg (${msg.length}/160 ký tự GSM-7)';
    });
  }

  @override
  Widget build(BuildContext context) {
    final svc = _resolvedService;
    if (svc == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('SMS Dự Phòng Mất Mạng')),
        body: const Center(child: Text('Dịch vụ SMS dự phòng chưa sẵn sàng.')),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.backgroundLight,
      appBar: AppBar(
        title: const Text(
          'SMS Dự Phòng Mất Mạng',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        backgroundColor: AppColors.backgroundLight,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
      ),
      body: ListenableBuilder(
        listenable: svc,
        builder: (context, _) {
          final caps = svc.capabilities;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              const SectionHeader('TRẠNG THÁI (MẶC ĐỊNH TẮT)'),
              GroupedSurfaceCard(
                children: [
                  SwitchListTile.adaptive(
                    key: const Key('offline_sms_enable_switch'),
                    secondary: AppIconBox(
                      icon: Icons.sms_failed_rounded,
                      iconColor: svc.isEnabled
                          ? AppColors.safeGreen
                          : AppColors.danger,
                      backgroundColor: svc.isEnabled
                          ? AppColors.safeBg
                          : AppColors.dangerBg,
                    ),
                    title: const Text(
                      'Gửi SMS vị trí khi SOS mất mạng',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      svc.isEnabled
                          ? 'Đang bật • Kèm tọa độ, giờ và % pin (≤ 160 ký tự).'
                          : 'Đang tắt mặc định • Cần xác nhận đồng ý trước khi bật.',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    value: svc.isEnabled,
                    onChanged: _busy
                        ? null
                        : (val) => _handleToggleEnabled(svc, val),
                  ),
                ],
              ),
              const SizedBox(height: 18),

              const SectionHeader('CHẾ ĐỘ GỬI & GIỚI HẠN HỆ ĐIỀU HÀNH'),
              GroupedSurfaceCard(
                children: [
                  RadioGroup<String>(
                    groupValue: svc.sendMode,
                    onChanged: (val) {
                      if (_busy || val == null) return;
                      _handleSelectMode(svc, val);
                    },
                    child: Column(
                      children: [
                        RadioListTile<String>(
                          key: const Key('sms_mode_composer_radio'),
                          value: OfflineSmsSendMode.intentComposer,
                          title: const Text(
                            'Mở trình soạn SMS sẵn nội dung (Khuyên dùng)',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                          ),
                          subtitle: const Text(
                            'Tuân thủ Google Play & iOS: không cần quyền SEND_SMS nền.',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                        RadioListTile<String>(
                          key: const Key('sms_mode_direct_radio'),
                          value: OfflineSmsSendMode.directSms,
                          title: const Text(
                            'Gửi SMS ngầm trực tiếp (Chỉ Android)',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                          ),
                          subtitle: Text(
                            caps.canSendSilently
                                ? 'Đã sẵn sàng gửi thẳng qua SmsManager.'
                                : 'Yêu cầu quyền SEND_SMS (tự hạ về mở trình soạn nếu từ chối hoặc trên iOS).',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.accentBlueBg,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Nền tảng hiện tại: ${caps.platform.toUpperCase()} • Quyền gửi ngầm: ${caps.canSendSilently ? "Có" : "Không (dùng trình soạn)"}',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${PlatformSmsCapability.androidPlayStoreNote}\n${PlatformSmsCapability.iosRestrictionMessage}',
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),

              const SectionHeader('LIÊN HỆ NHẬN SMS KHẨN CẤP (MÃ HÓA CỤC BỘ)'),
              GroupedSurfaceCard(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          key: const Key('sms_contact_name_field'),
                          controller: _nameCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Tên người thân',
                            hintText: 'VD: Bố / Mẹ',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          key: const Key('sms_contact_phone_field'),
                          controller: _phoneCtrl,
                          keyboardType: TextInputType.phone,
                          decoration: const InputDecoration(
                            labelText: 'Số điện thoại nhận SOS',
                            hintText: 'VD: 09xxxxxxxx',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                        FilledButton.icon(
                          key: const Key('add_sms_contact_btn'),
                          onPressed: _busy ? null : () => _addContact(svc),
                          icon: const Icon(Icons.person_add_alt_1_rounded),
                          label: const Text('Thêm liên hệ SMS dự phòng'),
                        ),
                        if (svc.emergencyContacts.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          ...List<Widget>.generate(
                            svc.emergencyContacts.length,
                            (idx) {
                              final c = svc.emergencyContacts[idx];
                              return ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(
                                  Icons.contact_phone_rounded,
                                  color: AppColors.accentBlue,
                                ),
                                title: Text(c.name),
                                subtitle: Text(c.phone),
                                trailing: IconButton(
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                    color: AppColors.danger,
                                  ),
                                  onPressed: _busy
                                      ? null
                                      : () => svc.removeEmergencyContactAt(idx),
                                ),
                              );
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),

              const SectionHeader('XEM TRƯỚC TIN NHẮN MÔ PHỎNG'),
              GroupedSurfaceCard(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        OutlinedButton.icon(
                          key: const Key('sms_dry_run_btn'),
                          onPressed:
                              _busy ? null : () => _runDryRunPreview(svc),
                          icon: const Icon(Icons.preview_rounded),
                          label: const Text(
                            'Xem trước bản tin SMS (Không gửi thật)',
                          ),
                        ),
                        if (_dryRunPreview != null) ...[
                          const SizedBox(height: 10),
                          Container(
                            key: const Key('sms_dry_run_preview_box'),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppColors.safeBg,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              _dryRunPreview!,
                              style: const TextStyle(
                                fontSize: 12,
                                fontFamily: 'monospace',
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}
