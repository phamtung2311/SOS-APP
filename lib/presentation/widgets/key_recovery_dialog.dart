import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/services/key_backup_service.dart';

/// Hộp thoại cho phép người dùng nhập mật mã để khôi phục khóa E2EE trên thiết bị mới,
/// hoặc cài đặt/thay đổi mật mã sao lưu E2EE trên thiết bị hiện tại.
class KeyRecoveryDialog extends StatefulWidget {
  const KeyRecoveryDialog({
    super.key,
    required this.isSettingNewBackup,
    this.onRecoverySuccess,
  });

  /// `true`: Tạo hoặc đổi mật mã sao lưu mới; `false`: Nhập mật mã để khôi phục.
  final bool isSettingNewBackup;
  final VoidCallback? onRecoverySuccess;

  /// Hiển thị hộp thoại khôi phục khóa
  static Future<bool?> showRecovery(BuildContext context, {VoidCallback? onSuccess}) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => KeyRecoveryDialog(
        isSettingNewBackup: false,
        onRecoverySuccess: onSuccess,
      ),
    );
  }

  /// Hiển thị hộp thoại đặt mật mã sao lưu
  static Future<bool?> showBackupSetup(BuildContext context) {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => const KeyRecoveryDialog(
        isSettingNewBackup: true,
      ),
    );
  }

  @override
  State<KeyRecoveryDialog> createState() => _KeyRecoveryDialogState();
}

class _KeyRecoveryDialogState extends State<KeyRecoveryDialog> {
  final TextEditingController _passphraseController = TextEditingController();
  final TextEditingController _confirmController = TextEditingController();
  bool _obscurePassphrase = true;
  bool _isLoading = false;
  String? _errorMessage;

  @override
  void dispose() {
    _passphraseController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<bool> _confirmOverwriteDialog({
    required String title,
    required String message,
    required String confirmLabel,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Hủy'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.orange.shade700,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return result == true;
  }

  Future<void> _submit({bool overwriteExisting = false}) async {
    final passphrase = _passphraseController.text;
    if (passphrase.length < 6) {
      setState(() {
        _errorMessage = 'Mật mã phải có ít nhất 6 ký tự.';
      });
      return;
    }

    if (widget.isSettingNewBackup) {
      if (passphrase != _confirmController.text) {
        setState(() {
          _errorMessage = 'Mật mã xác nhận không trùng khớp.';
        });
        return;
      }
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final appState = AppScope.read(context);

    try {
      if (widget.isSettingNewBackup) {
        await appState.createOrUpdateE2eeBackup(
          passphrase,
          overwriteExisting: overwriteExisting,
        );
        if (!mounted) return;
        Navigator.of(context).pop(true);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(
                  Icons.check_circle_rounded,
                  color: Colors.white,
                  size: 18,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    overwriteExisting
                        ? 'Đã cập nhật bản sao lưu khóa E2EE lên máy chủ.'
                        : 'Đã tạo bản sao lưu khóa E2EE an toàn lên đám mây.',
                  ),
                ),
              ],
            ),
            backgroundColor: const Color(0xFF087B61),
          ),
        );
      } else {
        await appState.restoreE2eeKey(
          passphrase,
          overwriteExisting: overwriteExisting,
        );
        if (!mounted) return;
        widget.onRecoverySuccess?.call();
        Navigator.of(context).pop(true);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Row(
              children: [
                Icon(
                  Icons.check_circle_rounded,
                  color: Colors.white,
                  size: 18,
                ),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Khôi phục khóa E2EE thành công! Lịch sử tin nhắn đã được giải mã.',
                  ),
                ),
              ],
            ),
            backgroundColor: Color(0xFF087B61),
          ),
        );
      }
    } on ExistingBackupConflictException {
      if (!mounted) return;
      setState(() => _isLoading = false);
      final confirmed = await _confirmOverwriteDialog(
        title: 'Ghi đè bản sao lưu cũ?',
        message:
            'Tài khoản này đã có bản sao lưu khóa E2EE trên máy chủ. '
            'Nếu ghi đè, bản sao lưu cũ sẽ bị thay thế bởi khóa hiện tại trên thiết bị này.',
        confirmLabel: 'Ghi đè bản sao lưu',
      );
      if (confirmed && mounted) {
        await _submit(overwriteExisting: true);
      }
      return;
    } on ExistingKeyConflictException {
      if (!mounted) return;
      setState(() => _isLoading = false);
      final confirmed = await _confirmOverwriteDialog(
        title: 'Ghi đè khóa cục bộ?',
        message:
            'Thiết bị này đang lưu cặp khóa E2EE khác với bản sao lưu trên máy chủ. '
            'Ghi đè sẽ khôi phục cặp khóa đã sao lưu để giải mã lại lịch sử tin nhắn cũ.',
        confirmLabel: 'Khôi phục & Ghi đè',
      );
      if (confirmed && mounted) {
        await _submit(overwriteExisting: true);
      }
      return;
    } on InvalidPassphraseException catch (e) {
      setState(() {
        _errorMessage = e.message;
      });
    } on BackupRateLimitException catch (e) {
      setState(() {
        _errorMessage = e.message;
      });
    } on KeyMismatchException catch (e) {
      setState(() {
        _errorMessage = e.message;
      });
    } on BackupTamperedException catch (e) {
      setState(() {
        _errorMessage = e.message;
      });
    } catch (e) {
      setState(() {
        _errorMessage = widget.isSettingNewBackup
            ? 'Lỗi sao lưu: $e'
            : 'Lỗi khôi phục: $e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  void _confirmSkipAndGenerateNew() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(
              Icons.warning_amber_rounded,
              color: Color(0xFFD97706),
              size: 22,
            ),
            SizedBox(width: 8),
            Expanded(child: Text('Cảnh báo mất lịch sử cũ')),
          ],
        ),
        content: const Text(
          'Nếu tạo cặp khóa mới, các tin nhắn cũ từ thiết bị trước sẽ KHÔNG THỂ giải mã được nữa. '
          'Bạn chỉ nên chọn cách này nếu đã quên hoàn toàn mật mã khôi phục hoặc không còn cần đọc tin cũ.\n\n'
          'Bạn có chắc chắn muốn tạo khóa mới?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Quay lại'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
            onPressed: () async {
              Navigator.of(ctx).pop();
              final appState = AppScope.read(context);
              await appState.skipKeyRecoveryAndGenerateNew();
              if (mounted) {
                Navigator.of(context).pop(false);
              }
            },
            child: const Text('Tạo khóa mới'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.isSettingNewBackup
        ? 'Thiết lập mật mã sao lưu E2EE'
        : 'Khôi phục tin nhắn E2EE';

    return AlertDialog(
      title: Row(
        children: [
          Icon(
            widget.isSettingNewBackup ? Icons.security : Icons.lock_reset,
            color: Colors.blueAccent,
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold))),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.isSettingNewBackup
                  ? 'Mật mã này được dùng để mã hóa khóa riêng E2EE trước khi đưa lên cloud. '
                    'Mật mã chỉ có bạn biết, tuyệt đối không gửi lên máy chủ. Hãy ghi nhớ thật kỹ.'
                  : 'Đây là thiết bị mới. Vui lòng nhập mật mã khôi phục bạn đã đặt trước đó '
                    'để giải mã và phục hồi lịch sử tin nhắn trò chuyện an toàn.',
              style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _passphraseController,
              obscureText: _obscurePassphrase,
              decoration: InputDecoration(
                labelText: 'Mật mã khôi phục (tối thiểu 6 ký tự)',
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.key),
                suffixIcon: IconButton(
                  icon: Icon(_obscurePassphrase ? Icons.visibility : Icons.visibility_off),
                  onPressed: () => setState(() => _obscurePassphrase = !_obscurePassphrase),
                ),
              ),
            ),
            if (widget.isSettingNewBackup) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _confirmController,
                obscureText: _obscurePassphrase,
                decoration: const InputDecoration(
                  labelText: 'Nhập lại mật mã để xác nhận',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.check_circle_outline),
                ),
              ),
            ],
            if (_errorMessage != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.red.shade50,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: Colors.red.shade200),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline, color: Colors.red, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _errorMessage!,
                        style: const TextStyle(color: Colors.red, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (!widget.isSettingNewBackup)
          TextButton(
            onPressed: _isLoading ? null : _confirmSkipAndGenerateNew,
            child: const Text('Bỏ qua / Tạo mới', style: TextStyle(color: Colors.grey)),
          ),
        TextButton(
          onPressed: _isLoading ? null : () => Navigator.of(context).pop(false),
          child: const Text('Hủy'),
        ),
        ElevatedButton(
          onPressed: _isLoading ? null : _submit,
          child: _isLoading
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(widget.isSettingNewBackup ? 'Lưu mật mã' : 'Giải mã & Khôi phục'),
        ),
      ],
    );
  }
}
