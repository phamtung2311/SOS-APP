import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/core/theme/app_ui_kit.dart';
import 'package:sos_safe_family/data/services/external_sos_trigger_service.dart';

/// Màn hình cấu hình **SOS không cần mở app (R3.1)**:
/// - Widget màn hình chính / màn hình khóa
/// - Ô Cài đặt nhanh (Quick Settings Tile)
/// - Đồng hồ thông minh / Wear OS
/// - Nút Bluetooth gắn móc khóa / bấm nhanh 3 lần HID
/// - Kiểm thử mô phỏng an toàn (không phát SOS / SMS thật)
class QuickTriggerSettingsScreen extends StatefulWidget {
  const QuickTriggerSettingsScreen({
    super.key,
    this.service,
  });

  final ExternalSosTriggerService? service;

  @override
  State<QuickTriggerSettingsScreen> createState() =>
      _QuickTriggerSettingsScreenState();
}

class _QuickTriggerSettingsScreenState
    extends State<QuickTriggerSettingsScreen> {
  final TextEditingController _bleAddressCtrl = TextEditingController();
  final TextEditingController _bleUuidCtrl = TextEditingController();

  bool _hydratedFields = false;
  bool _busy = false;
  String _dryRunSource = ExternalSosTriggerSource.widget;

  ExternalSosTriggerService? get _resolvedService =>
      widget.service ?? AppScope.maybeOf(context)?.externalSosTriggerService;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final svc = _resolvedService;
    if (svc != null && !_hydratedFields) {
      _hydratedFields = true;
      _bleAddressCtrl.text = svc.bleDeviceAddress;
      _bleUuidCtrl.text = svc.bleCharacteristicUuid;
      svc.refreshCapabilities();
    }
  }

  @override
  void dispose() {
    _bleAddressCtrl.dispose();
    _bleUuidCtrl.dispose();
    super.dispose();
  }

  void _showFeedback(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? AppColors.danger : AppColors.safeGreen,
      ),
    );
  }

  Future<void> _pinWidget(ExternalSosTriggerService svc) async {
    setState(() => _busy = true);
    try {
      final ok = await svc.requestPinWidget();
      _showFeedback(
        ok
            ? 'Đã gửi yêu cầu ghim Widget SOS lên màn hình chính.'
            : 'Không thể tự động ghim Widget trên launcher hiện tại. Vui lòng giữ màn hình chính để thêm Widget thủ công.',
        isError: !ok,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveBluetoothConfig(
    ExternalSosTriggerService svc, {
    bool? hidTriplePressOverride,
  }) async {
    setState(() => _busy = true);
    try {
      final ok = await svc.updateBluetoothConfig(
        hidTriplePressEnabled:
            hidTriplePressOverride ?? svc.hidTriplePressEnabled,
        bleDeviceAddress: _bleAddressCtrl.text,
        bleCharacteristicUuid: _bleUuidCtrl.text,
      );
      _showFeedback(
        ok
            ? 'Đã lưu cấu hình kích hoạt từ nút Bluetooth.'
            : 'Đã lưu cấu hình cục bộ (kênh Bluetooth nền tảng chưa sẵn sàng).',
        isError: false,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleWearableMirror(
    ExternalSosTriggerService svc,
    bool enabled,
  ) async {
    setState(() => _busy = true);
    try {
      await svc.updateWearableMirrorEnabled(enabled);
      _showFeedback(
        enabled
            ? 'Đã bật thông báo kích hoạt SOS trên đồng hồ thông minh.'
            : 'Đã tắt đồng bộ nút SOS lên đồng hồ thông minh.',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _requestBluetoothPermissions(
    ExternalSosTriggerService svc,
  ) async {
    setState(() => _busy = true);
    try {
      final granted = await svc.requestBluetoothPermissions();
      _showFeedback(
        granted
            ? 'Đã cấp quyền Bluetooth cho kích hoạt nút BLE.'
            : 'Chưa được cấp quyền Bluetooth. Vui lòng cho phép trong Cài đặt ứng dụng.',
        isError: !granted,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runSafeDryRun(ExternalSosTriggerService svc) async {
    setState(() => _busy = true);
    try {
      final msg = await svc.runSafeDryRun(_dryRunSource);
      _showFeedback(msg);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final svc = _resolvedService;
    if (svc == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('SOS Không Cần Mở App')),
        body: const Center(
          child: Text('Dịch vụ kích hoạt nhanh chưa sẵn sàng.'),
        ),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.backgroundLight,
      appBar: AppBar(
        title: const Text(
          'SOS Không Cần Mở App',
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
              // 1. Widget màn hình chính / màn hình khóa
              const SectionHeader('WIDGET MÀN HÌNH CHÍNH & KHÓA'),
              GroupedSurfaceCard(
                children: [
                  ListTile(
                    leading: const AppIconBox(
                      icon: Icons.widgets_rounded,
                      iconColor: AppColors.danger,
                      backgroundColor: AppColors.dangerBg,
                    ),
                    title: const Text(
                      'Widget SOS Khẩn cấp',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: const Text(
                      'Chạm 1 lần để mở xác nhận phát SOS ngay từ màn hình.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    trailing: StatusPill(
                      label: caps.supportsWidget ? 'Sẵn sàng' : 'Thủ công',
                      foregroundColor: caps.supportsWidget
                          ? AppColors.safeGreen
                          : AppColors.textSecondary,
                      backgroundColor: caps.supportsWidget
                          ? AppColors.safeBg
                          : AppColors.surfaceSubtle,
                      fontSize: 11,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppColors.accentBlueBg,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Text(
                            'Lưu ý Android màn hình khóa: Android gốc từ bản 5.0+ ẩn Widget ngoài màn hình khóa (chỉ một số hãng hỗ trợ). Để phát SOS chắc chắn khi chưa mở khóa máy, hãy thêm Ô Cài đặt nhanh bên dưới.',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        FilledButton.icon(
                          key: const Key('pin_widget_btn'),
                          onPressed: _busy ? null : () => _pinWidget(svc),
                          icon: const Icon(Icons.add_to_home_screen_rounded),
                          label: const Text('Ghim Widget lên màn hình chính'),
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.danger,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),

              // 2. Ô Cài đặt nhanh (Quick Settings Tile)
              const SectionHeader('Ô CÀI ĐẶT NHANH (QUICK SETTINGS)'),
              GroupedSurfaceCard(
                children: [
                  ListTile(
                    leading: const AppIconBox(
                      icon: Icons.tune_rounded,
                      iconColor: AppColors.accentBlue,
                      backgroundColor: AppColors.accentBlueBg,
                    ),
                    title: const Text(
                      'Ô "SOS Khẩn cấp"',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: const Text(
                      'Vuốt thanh trạng thái từ trên xuống (kể cả khi khóa máy) → Chỉnh sửa → Kéo ô "SOS Khẩn cấp" lên đầu.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    trailing: StatusPill(
                      label: caps.isTileSupported || caps.supportsQuickTile
                          ? 'Hỗ trợ'
                          : 'Android 7+',
                      foregroundColor: AppColors.accentBlue,
                      backgroundColor: AppColors.accentBlueBg,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),

              // 3. Đồng hồ thông minh / Wear OS
              const SectionHeader('ĐỒNG HỒ THÔNG MINH & WEAR OS'),
              GroupedSurfaceCard(
                children: [
                  SwitchListTile.adaptive(
                    key: const Key('wearable_mirror_switch'),
                    secondary: const AppIconBox(
                      icon: Icons.watch_rounded,
                      iconColor: Color(0xFF0F766E),
                      backgroundColor: Color(0xFFCCFBF1),
                    ),
                    title: const Text(
                      'Phản chiếu nút SOS lên đồng hồ',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: const Text(
                      'Hiển thị hành động "PHÁT SOS KHẨN CẤP" trên Wear OS / smartwatch ghép đôi và nhận lệnh /sos/trigger.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    value: svc.wearableMirrorEnabled,
                    onChanged: _busy
                        ? null
                        : (val) => _toggleWearableMirror(svc, val),
                  ),
                ],
              ),
              const SizedBox(height: 18),

              // 4. Nút Bluetooth gắn móc khóa
              const SectionHeader('NÚT BLUETOOTH GẮN MÓC KHÓA'),
              GroupedSurfaceCard(
                children: [
                  SwitchListTile.adaptive(
                    key: const Key('hid_triple_press_switch'),
                    secondary: const AppIconBox(
                      icon: Icons.bluetooth_connected_rounded,
                      iconColor: Color(0xFF4F46E5),
                      backgroundColor: Color(0xFFE0E7FF),
                    ),
                    title: const Text(
                      'Bấm 3 lần nút Bluetooth / Chụp ảnh HID',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: const Text(
                      'Kích hoạt SOS khi bấm nhanh 3 lần trong 1,5 giây từ nút chụp ảnh Bluetooth hoặc móc khóa media.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    value: svc.hidTriplePressEnabled,
                    onChanged: _busy
                        ? null
                        : (val) => _saveBluetoothConfig(
                              svc,
                              hidTriplePressOverride: val,
                            ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextField(
                          key: const Key('ble_address_field'),
                          controller: _bleAddressCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Địa chỉ MAC móc khóa BLE (tùy chọn)',
                            hintText: 'VD: AA:BB:CC:DD:EE:FF',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          key: const Key('ble_uuid_field'),
                          controller: _bleUuidCtrl,
                          decoration: const InputDecoration(
                            labelText: 'BLE GATT Characteristic UUID (tùy chọn)',
                            hintText: 'VD: 0000ffe1-0000-1000-8000-00805f9b34fb',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                caps.bluetoothPermissionsGranted
                                    ? 'Quyền Bluetooth: Đã cấp'
                                    : 'Quyền Bluetooth: Chưa cấp / Kiểm tra trên Android 12+',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: caps.bluetoothPermissionsGranted
                                      ? AppColors.safeGreen
                                      : AppColors.textSecondary,
                                ),
                              ),
                            ),
                            OutlinedButton(
                              key: const Key('save_bluetooth_config_btn'),
                              onPressed: _busy
                                  ? null
                                  : () => _saveBluetoothConfig(svc),
                              child: const Text('Lưu cấu hình BLE'),
                            ),
                          ],
                        ),
                        if (!caps.bluetoothPermissionsGranted) ...[
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            key: const Key('request_bluetooth_permissions_btn'),
                            onPressed: _busy
                                ? null
                                : () => _requestBluetoothPermissions(svc),
                            icon: const Icon(Icons.bluetooth_searching_rounded),
                            label: const Text('Cấp quyền Bluetooth'),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),

              // 5. Kiểm thử mô phỏng an toàn
              const SectionHeader('KIỂM THỬ MÔ PHỎNG AN TOÀN'),
              GroupedSurfaceCard(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'Chạy thử luồng kích hoạt tại máy để kiểm tra cấu hình mà KHÔNG gửi SOS, SMS hay thông báo tới người thân.',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 10),
                        DropdownButtonFormField<String>(
                          key: const Key('dry_run_source_dropdown'),
                          initialValue: _dryRunSource,
                          decoration: const InputDecoration(
                            labelText: 'Nguồn mô phỏng',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          items: ExternalSosTriggerSource.validSources
                              .map(
                                (src) => DropdownMenuItem<String>(
                                  value: src,
                                  child: Text(
                                    ExternalSosTriggerSource.label(src),
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: _busy
                              ? null
                              : (val) {
                                  if (val != null) {
                                    setState(() => _dryRunSource = val);
                                  }
                                },
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          key: const Key('dry_run_trigger_btn'),
                          onPressed:
                              _busy ? null : () => _runSafeDryRun(svc),
                          icon: const Icon(Icons.science_rounded),
                          label: const Text(
                            'Kiểm thử mô phỏng (Không phát SOS thật)',
                          ),
                        ),
                        if (svc.lastDryRunMessage != null) ...[
                          const SizedBox(height: 10),
                          Container(
                            key: const Key('dry_run_result_banner'),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppColors.safeBg,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              svc.lastDryRunMessage!,
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.safeGreen,
                                fontWeight: FontWeight.w600,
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
