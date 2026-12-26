import 'package:flutter/material.dart';

/// Hộp thoại nhập mã PIN 6 số dùng chung cho:
/// - Hủy cảnh báo SOS khi đã cấu hình Duress PIN
/// - Hủy hẹn giờ Dead Man's Switch
/// - Kết thúc phiên Duress ngầm bằng PIN chính
Future<String?> showSixDigitPinDialog(
  BuildContext context, {
  required String title,
  String subtitle = 'Nhập mã PIN 6 số để xác nhận thao tác.',
  String confirmLabel = 'Xác nhận',
}) {
  return showDialog<String>(
    context: context,
    barrierDismissible: true,
    builder: (_) => _SixDigitPinDialog(
      title: title,
      subtitle: subtitle,
      confirmLabel: confirmLabel,
    ),
  );
}

class _SixDigitPinDialog extends StatefulWidget {
  const _SixDigitPinDialog({
    required this.title,
    required this.subtitle,
    required this.confirmLabel,
  });

  final String title;
  final String subtitle;
  final String confirmLabel;

  @override
  State<_SixDigitPinDialog> createState() => _SixDigitPinDialogState();
}

class _SixDigitPinDialogState extends State<_SixDigitPinDialog> {
  final TextEditingController _ctrl = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final pin = _ctrl.text.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(pin)) {
      setState(() => _error = 'Mã PIN phải gồm đúng 6 chữ số.');
      return;
    }
    Navigator.of(context).pop(pin);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: Text(
        widget.title,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.subtitle,
            style: const TextStyle(fontSize: 13, color: Color(0xFF535471)),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _ctrl,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 6,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Mã PIN 6 số',
              counterText: '',
              errorText: _error,
              border: const OutlineInputBorder(),
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Hủy'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

/// Kết quả cấu hình Duress PIN (yêu cầu PIN chính + Duress PIN mới).
class DuressPinSetupInput {
  const DuressPinSetupInput({
    required this.primaryPin,
    required this.duressPin,
  });

  final String primaryPin;
  final String duressPin;
}

Future<DuressPinSetupInput?> showDuressPinSetupDialog(
  BuildContext context, {
  required bool hasExistingDuressPin,
}) {
  return showDialog<DuressPinSetupInput>(
    context: context,
    builder: (_) => _DuressPinSetupDialog(
      hasExistingDuressPin: hasExistingDuressPin,
    ),
  );
}

class _DuressPinSetupDialog extends StatefulWidget {
  const _DuressPinSetupDialog({required this.hasExistingDuressPin});

  final bool hasExistingDuressPin;

  @override
  State<_DuressPinSetupDialog> createState() => _DuressPinSetupDialogState();
}

class _DuressPinSetupDialogState extends State<_DuressPinSetupDialog> {
  final TextEditingController _primaryCtrl = TextEditingController();
  final TextEditingController _duressCtrl = TextEditingController();
  final TextEditingController _confirmCtrl = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _primaryCtrl.dispose();
    _duressCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final primary = _primaryCtrl.text.trim();
    final duress = _duressCtrl.text.trim();
    final confirm = _confirmCtrl.text.trim();

    if (!RegExp(r'^\d{6}$').hasMatch(primary)) {
      setState(() => _error = 'Mã PIN chính phải gồm đúng 6 chữ số.');
      return;
    }
    if (!RegExp(r'^\d{6}$').hasMatch(duress)) {
      setState(() => _error = 'Mã Duress PIN phải gồm đúng 6 chữ số.');
      return;
    }
    if (duress == primary) {
      setState(
        () => _error = 'Duress PIN tuyệt đối không được trùng với mã PIN chính.',
      );
      return;
    }
    if (duress != confirm) {
      setState(() => _error = 'Xác nhận Duress PIN không khớp.');
      return;
    }

    Navigator.of(context).pop(
      DuressPinSetupInput(primaryPin: primary, duressPin: duress),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: Text(
        widget.hasExistingDuressPin
            ? 'Đổi mã PIN Khẩn Cấp (Duress PIN)'
            : 'Thiết lập mã PIN Khẩn Cấp (Duress PIN)',
        style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Khi bị ép mở khóa hoặc tắt SOS, nhập Duress PIN sẽ hiển thị giao diện an toàn giả '
              'nhưng âm thầm gửi SOS khẩn cấp kèm ghi âm 15s (E2EE) tới người thân & Mini-SOC.',
              style: TextStyle(fontSize: 12.5, color: Color(0xFF535471)),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _primaryCtrl,
              keyboardType: TextInputType.number,
              obscureText: true,
              maxLength: 6,
              decoration: const InputDecoration(
                labelText: 'Mã PIN chính hiện tại (6 số)',
                counterText: '',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _duressCtrl,
              keyboardType: TextInputType.number,
              obscureText: true,
              maxLength: 6,
              decoration: const InputDecoration(
                labelText: 'Mã Duress PIN mới (6 số, khác PIN chính)',
                counterText: '',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _confirmCtrl,
              keyboardType: TextInputType.number,
              obscureText: true,
              maxLength: 6,
              decoration: const InputDecoration(
                labelText: 'Nhập lại Duress PIN',
                counterText: '',
                border: OutlineInputBorder(),
              ),
              onSubmitted: (_) => _submit(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: const TextStyle(fontSize: 12, color: Color(0xFFD32F2F)),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Hủy'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('Lưu Duress PIN'),
        ),
      ],
    );
  }
}
