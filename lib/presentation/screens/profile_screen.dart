import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/backend_config.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/core/theme/app_ui_kit.dart';
import 'package:sos_safe_family/data/services/protection_health_service.dart';
import 'package:sos_safe_family/data/services/tamper_detector.dart';
import 'package:sos_safe_family/presentation/screens/fall_crash_countdown_screen.dart';
import 'package:sos_safe_family/presentation/screens/grandparent_home_screen.dart';
import 'package:sos_safe_family/presentation/screens/location_access_log_screen.dart';
import 'package:sos_safe_family/presentation/screens/medical_card_screen.dart';
import 'package:sos_safe_family/presentation/screens/offline_sms_settings_screen.dart';
import 'package:sos_safe_family/presentation/screens/protection_health_screen.dart';
import 'package:sos_safe_family/presentation/screens/quick_trigger_settings_screen.dart';
import 'package:sos_safe_family/presentation/screens/safety_timeline_screen.dart';
import 'package:sos_safe_family/presentation/widgets/duress_pin_dialog.dart';
import 'package:sos_safe_family/presentation/widgets/key_recovery_dialog.dart';

/// Chọn/chụp ảnh đại diện, trả bytes đã nén. Tách typedef để test tiêm mock.
typedef AvatarImagePicker = Future<Uint8List?> Function();

Future<Uint8List?> pickAvatarImageFromGallery() async {
  final picked = await ImagePicker().pickImage(
    source: ImageSource.gallery,
    maxWidth: 512,
    maxHeight: 512,
    imageQuality: 85,
  );
  return picked?.readAsBytes();
}

Future<Uint8List?> pickAvatarImageFromCamera() async {
  final picked = await ImagePicker().pickImage(
    source: ImageSource.camera,
    maxWidth: 512,
    maxHeight: 512,
    imageQuality: 85,
    preferredCameraDevice: CameraDevice.front,
  );
  return picked?.readAsBytes();
}

/// Avatar hồ sơ chạm để đổi ảnh: chụp ảnh mới hoặc chọn từ thư viện → xem trước → tải lên;
/// hoặc xóa ảnh tự tải lên. [onUpload]/[onDelete] trả null khi thành công,
/// chuỗi lỗi khi thất bại (khớp AppState.updateAvatar/deleteAvatar).
class ProfileAvatarEditor extends StatefulWidget {
  const ProfileAvatarEditor({
    super.key,
    required this.displayName,
    required this.photoUrl,
    required this.onUpload,
    required this.onDelete,
    this.picker = pickAvatarImageFromGallery,
    this.cameraPicker = pickAvatarImageFromCamera,
    this.radius = 30,
  });

  final String displayName;
  final String? photoUrl;
  final Future<String?> Function(Uint8List bytes) onUpload;
  final Future<String?> Function() onDelete;
  final AvatarImagePicker picker;
  final AvatarImagePicker cameraPicker;
  final double radius;

  @override
  State<ProfileAvatarEditor> createState() => _ProfileAvatarEditorState();
}

class _ProfileAvatarEditorState extends State<ProfileAvatarEditor> {
  bool _busy = false;

  void _snack(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error ? Colors.red.shade700 : AppColors.safeGreen,
      ),
    );
  }

  Future<void> _pickAndPreview({bool fromCamera = false}) async {
    Uint8List? bytes;
    try {
      bytes = fromCamera ? await widget.cameraPicker() : await widget.picker();
    } catch (_) {
      _snack(
        fromCamera ? 'Không mở được máy ảnh' : 'Không mở được thư viện ảnh',
        error: true,
      );
      return;
    }
    if (bytes == null || !mounted) return;
    final pickedBytes = bytes;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Đổi ảnh đại diện'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircleAvatar(radius: 56, backgroundImage: MemoryImage(pickedBytes)),
            const SizedBox(height: 12),
            const Text(
              'Ảnh này sẽ hiển thị với thành viên trong vòng tròn của bạn.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: Colors.black54),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Dùng ảnh này'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    final error = await widget.onUpload(pickedBytes);
    if (!mounted) return;
    setState(() => _busy = false);
    _snack(error ?? 'Đã đổi ảnh đại diện', error: error != null);
  }

  Future<void> _delete() async {
    setState(() => _busy = true);
    final error = await widget.onDelete();
    if (!mounted) return;
    setState(() => _busy = false);
    _snack(error ?? 'Đã xóa ảnh đại diện', error: error != null);
  }

  void _showOptions() {
    if (_busy) return;
    showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),
            ListTile(
              key: const Key('avatar_take_photo_tile'),
              leading: const Icon(Icons.camera_alt_rounded),
              title: const Text('Chụp ảnh mới'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndPreview(fromCamera: true);
              },
            ),
            ListTile(
              key: const Key('avatar_pick_gallery_tile'),
              leading: const Icon(Icons.photo_library_rounded),
              title: const Text('Chọn ảnh từ thư viện'),
              onTap: () {
                Navigator.pop(ctx);
                _pickAndPreview(fromCamera: false);
              },
            ),
            if (widget.photoUrl != null && widget.photoUrl!.isNotEmpty)
              ListTile(
                leading: const Icon(
                  Icons.delete_outline_rounded,
                  color: Colors.red,
                ),
                title: const Text('Xóa ảnh đại diện'),
                onTap: () {
                  Navigator.pop(ctx);
                  _delete();
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _initial() => Container(
    color: AppColors.accentBlue,
    alignment: Alignment.center,
    child: Text(
      widget.displayName.isNotEmpty ? widget.displayName[0].toUpperCase() : 'U',
      style: TextStyle(
        fontSize: widget.radius * 0.85,
        fontWeight: FontWeight.bold,
        color: Colors.white,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final hasPhoto = widget.photoUrl != null && widget.photoUrl!.isNotEmpty;
    return Semantics(
      button: true,
      label: 'Đổi ảnh đại diện',
      child: GestureDetector(
        onTap: _showOptions,
        child: Stack(
          children: [
            Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.45),
                  width: 2,
                ),
              ),
              child: ClipOval(
                child: SizedBox(
                  width: widget.radius * 2,
                  height: widget.radius * 2,
                  child: hasPhoto
                      ? Image.network(
                          BackendConfig.resolvePhotoUrl(widget.photoUrl!),
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => _initial(),
                        )
                      : _initial(),
                ),
              ),
            ),
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: AppColors.accentBlue,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                ),
                child: _busy
                    ? const Padding(
                        padding: EdgeInsets.all(4),
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(
                        Icons.camera_alt_rounded,
                        size: 11,
                        color: Colors.white,
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  String _authErrorMessage(Object error) {
    final text = error.toString();
    if (text.contains('ApiException: 10') || text.contains('DEVELOPER_ERROR')) {
      return 'Google Sign-In chưa được cấu hình OAuth cho bản Android này. Hãy thêm SHA-1/SHA-256 vào Firebase.';
    }
    if (text.contains('network') || text.contains('SocketException')) {
      return 'Không kết nối được máy chủ. Kiểm tra backend PostgreSQL và địa chỉ API.';
    }
    return 'Đăng nhập thất bại. Vui lòng thử lại hoặc xem nhật ký ứng dụng.';
  }

  void _showTestAccountDialog(BuildContext context, AppState state) {
    final nameCtrl = TextEditingController(
      text: state.userProfile?.displayName ?? '',
    );
    final emailCtrl = TextEditingController(text: state.currentUserEmail ?? '');

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          top: 20,
          bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 44,
                  height: 5,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Đăng nhập tài khoản kiểm thử',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              const Text(
                'Tự động sinh và nạp cặp khóa X25519 Keystore riêng biệt cho tài khoản này để kiểm thử đa tài khoản.',
                style: TextStyle(fontSize: 12.5, color: Colors.black54),
              ),
              const SizedBox(height: 16),
              const Text(
                'Chọn nhanh tài khoản kiểm thử (M1 - M10):',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: Colors.black87,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: List.generate(10, (index) {
                  const demoNames = <String>[
                    'Nguyễn Văn Hùng (M1)',
                    'Trần Thị Lan (M2)',
                    'Nguyễn Gia Minh (M3)',
                    'Nguyễn Bảo An (M4)',
                    'Bà Nguyễn Thị Hoa (M5)',
                    'Phạm Thu Hương (M6)',
                    'Lê Minh Tuấn (M7)',
                    'Lê Đăng Khoa (M8)',
                    'Hoàng Văn Dũng (M9)',
                    'Đỗ Thị Mai (M10)',
                  ];
                  final num = index + 1;
                  final demoEmail = 'm$num@gmail.com';
                  final demoName = demoNames[index];
                  return ActionChip(
                    label: Text(
                      'M$num',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    backgroundColor: const Color(0xFFE8F5E9),
                    side: const BorderSide(color: Color(0xFFA5D6A7)),
                    visualDensity: VisualDensity.compact,
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await state.signInWithTestAccount(
                        email: demoEmail,
                        displayName: demoName,
                      );
                      if (context.mounted) {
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
                                  child: Text('Đã đăng nhập: $demoName ($demoEmail)'),
                                ),
                              ],
                            ),
                            backgroundColor: AppColors.safeGreen,
                          ),
                        );
                      }
                    },
                  );
                }),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: nameCtrl,
                decoration: InputDecoration(
                  labelText: 'Tên hiển thị',
                  prefixIcon: const Icon(Icons.badge_outlined),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: emailCtrl,
                decoration: InputDecoration(
                  labelText: 'Email tài khoản',
                  prefixIcon: const Icon(Icons.email_outlined),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: () async {
                    if (nameCtrl.text.trim().isEmpty ||
                        emailCtrl.text.trim().isEmpty)
                      return;
                    Navigator.pop(ctx);
                    await state.signInWithTestAccount(
                      email: emailCtrl.text.trim(),
                      displayName: nameCtrl.text.trim(),
                    );
                    if (context.mounted) {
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
                                  'Đã đăng nhập: ${nameCtrl.text.trim()}',
                                ),
                              ),
                            ],
                          ),
                          backgroundColor: AppColors.safeGreen,
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.key_rounded),
                  label: const Text(
                    'Đăng nhập & Kích hoạt Keystore',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2E7D32),
                    foregroundColor: Colors.white,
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final user = state.userProfile;

    return Scaffold(
      backgroundColor: AppColors.backgroundLight,
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 128),
          children: [
            // Header editorial V2 + nút Thông báo
            Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Cá nhân',
                        style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                          letterSpacing: -0.6,
                          height: 1.15,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Hồ sơ & trung tâm bảo mật',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                AppUiKit.floatingCircleButton(
                  icon: Icons.notifications_none_rounded,
                  tooltip: 'Thông báo & Nhật ký',
                  size: 40,
                  showDot: state.auditLogs.isNotEmpty,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const AuditLogScreen()),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Hero Profile & Security Card (Midnight Slate #0F172A -> #1E3A5F)
            Container(
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF0F172A), Color(0xFF1E3A5F)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(AppColors.heroRadius),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x2A0B132B),
                    blurRadius: 24,
                    offset: Offset(0, 10),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                children: [
                  Positioned(
                    top: -36,
                    right: -28,
                    child: Container(
                      width: 140,
                      height: 140,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: AppColors.accentBlue.withValues(alpha: 0.22),
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: -44,
                    left: -24,
                    child: Container(
                      width: 110,
                      height: 110,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: AppColors.safeGreen.withValues(alpha: 0.14),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: user != null
                        ? Row(
                            children: [
                              ProfileAvatarEditor(
                                displayName: user.displayName,
                                photoUrl: user.photoUrl,
                                onUpload: state.updateAvatar,
                                onDelete: state.deleteAvatar,
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      user.displayName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 20,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                        letterSpacing: -0.4,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      user.email,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: Colors.white.withValues(
                                          alpha: 0.75,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 10),
                                    StatusPill(
                                      icon: Icons.verified_user_rounded,
                                      label: 'Mã hóa đầu cuối đang hoạt động',
                                      foregroundColor: const Color(0xFF6EE7B7),
                                      backgroundColor: AppColors.safeGreen
                                          .withValues(alpha: 0.2),
                                      fontSize: 11,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          )
                        : Column(
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 60,
                                    height: 60,
                                    decoration: BoxDecoration(
                                      color: Colors.white.withValues(
                                        alpha: 0.14,
                                      ),
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(
                                      Icons.account_circle_outlined,
                                      size: 34,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          'Chưa đăng nhập',
                                          style: TextStyle(
                                            fontSize: 19,
                                            fontWeight: FontWeight.w700,
                                            color: Colors.white,
                                          ),
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          'Đăng nhập Google để bật mã hóa đầu cuối cho gia đình',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            color: Colors.white.withValues(
                                              alpha: 0.78,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              SizedBox(
                                width: double.infinity,
                                height: 48,
                                child: ElevatedButton.icon(
                                  onPressed: state.isAuthLoading
                                      ? null
                                      : () async {
                                          try {
                                            await state.signInWithGoogle();
                                          } catch (e) {
                                            if (context.mounted) {
                                              final message = _authErrorMessage(
                                                e,
                                              );
                                              ScaffoldMessenger.of(context)
                                                  .showSnackBar(
                                                    SnackBar(
                                                      content: Text(message),
                                                      backgroundColor:
                                                          AppColors.danger,
                                                    ),
                                                  );
                                            }
                                          }
                                        },
                                  icon: state.isAuthLoading
                                      ? const SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Colors.white,
                                          ),
                                        )
                                      : const Icon(
                                          Icons.login_rounded,
                                          size: 20,
                                        ),
                                  label: Text(
                                    state.isAuthLoading
                                        ? 'Đang xác thực...'
                                        : 'Đăng nhập với Google',
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: AppColors.accentBlue,
                                    foregroundColor: Colors.white,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                  ),
                                ),
                              ),
                              if (BackendConfig.allowDemoAuth) ...[
                                const SizedBox(height: 10),
                                SizedBox(
                                  width: double.infinity,
                                  height: 44,
                                  child: OutlinedButton.icon(
                                    onPressed: state.isAuthLoading
                                        ? null
                                        : () => _showTestAccountDialog(
                                            context,
                                            state,
                                          ),
                                    icon: const Icon(
                                      Icons.science_outlined,
                                      size: 19,
                                    ),
                                    label: const Text(
                                      'Đăng nhập tài khoản kiểm thử',
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: const Color(0xFF6EE7B7),
                                      backgroundColor: Colors.white.withValues(
                                        alpha: 0.08,
                                      ),
                                      side: BorderSide(
                                        color: const Color(0xFF6EE7B7)
                                            .withValues(alpha: 0.6),
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),

            // Nhóm Cài đặt & Bảo mật
            const SectionHeader('CÀI ĐẶT & BẢO MẬT'),
            GroupedSurfaceCard(
              children: [
                ListTile(
                  leading: const AppIconBox(
                    icon: Icons.badge_outlined,
                    iconColor: AppColors.safeGreen,
                    backgroundColor: AppColors.safeBg,
                  ),
                  title: const Text(
                    'Tài khoản đang đăng nhập',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    user != null ? user.email : 'Chưa đăng nhập',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  trailing: user != null
                      ? IconButton(
                          tooltip: 'Sao chép UID',
                          icon: const Icon(
                            Icons.copy_rounded,
                            size: 18,
                            color: AppColors.accentBlue,
                          ),
                          onPressed: () async {
                            await Clipboard.setData(
                              ClipboardData(text: user.uid),
                            );
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Đã sao chép UID tài khoản'),
                                duration: Duration(seconds: 2),
                              ),
                            );
                          },
                        )
                      : null,
                  onTap: user == null
                      ? null
                      : () {
                          showDialog<void>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('Thông tin tài khoản'),
                              content: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Email',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  SelectableText(
                                    user.email,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                  const Text(
                                    'Mã định danh (UID)',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  SelectableText(
                                    user.uid,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontFamily: 'monospace',
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.of(ctx).pop(),
                                  child: const Text('Đóng'),
                                ),
                                FilledButton.icon(
                                  onPressed: () async {
                                    await Clipboard.setData(
                                      ClipboardData(text: user.uid),
                                    );
                                    if (!ctx.mounted) return;
                                    Navigator.of(ctx).pop();
                                    if (!context.mounted) return;
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'Đã sao chép UID tài khoản',
                                        ),
                                        duration: Duration(seconds: 2),
                                      ),
                                    );
                                  },
                                  icon: const Icon(
                                    Icons.copy_rounded,
                                    size: 16,
                                  ),
                                  label: const Text('Sao chép UID'),
                                ),
                              ],
                            ),
                          );
                        },
                ),
                ListTile(
                  leading: const AppIconBox(
                    icon: Icons.shield_outlined,
                    iconColor: AppColors.danger,
                    backgroundColor: AppColors.dangerBg,
                  ),
                  title: const Text(
                    'Bảo mật',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  subtitle: const Text(
                    'Sinh trắc học, chống chụp màn hình & nhật ký',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  trailing: const Icon(
                    Icons.chevron_right_rounded,
                    color: AppColors.iconInactive,
                  ),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const SecurityScreen()),
                    );
                  },
                ),
                ListTile(
                  key: const Key('profile_quick_trigger_tile'),
                  leading: const AppIconBox(
                    icon: Icons.bolt_rounded,
                    iconColor: AppColors.danger,
                    backgroundColor: AppColors.dangerBg,
                  ),
                  title: const Text(
                    'SOS không cần mở app',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  subtitle: const Text(
                    'Widget, Ô Cài đặt nhanh, Đồng hồ & Nút Bluetooth',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  trailing: const Icon(
                    Icons.chevron_right_rounded,
                    color: AppColors.iconInactive,
                  ),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const QuickTriggerSettingsScreen(),
                      ),
                    );
                  },
                ),
                ListTile(
                  key: const Key('profile_offline_sms_tile'),
                  leading: const AppIconBox(
                    icon: Icons.sms_failed_rounded,
                    iconColor: AppColors.warningAmber,
                    backgroundColor: AppColors.warningBg,
                  ),
                  title: const Text(
                    'SMS dự phòng khi mất mạng',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    state.offlineSmsService.isEnabled
                        ? 'Đang bật • Gửi tọa độ & % pin qua SMS'
                        : 'Đang tắt mặc định • Chọn người nhận dự phòng',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  trailing: const Icon(
                    Icons.chevron_right_rounded,
                    color: AppColors.iconInactive,
                  ),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const OfflineSmsSettingsScreen(),
                      ),
                    );
                  },
                ),
                Builder(
                  builder: (context) {
                    final healthStatus =
                        state.protectionHealthSnapshot?.status ??
                        ProtectionHealthStatus.healthy;
                    final pillFg = healthStatus == ProtectionHealthStatus.critical
                        ? AppColors.danger
                        : (healthStatus == ProtectionHealthStatus.degraded
                              ? AppColors.warningAmber
                              : AppColors.safeGreen);
                    final pillBg = healthStatus == ProtectionHealthStatus.critical
                        ? AppColors.dangerBg
                        : (healthStatus == ProtectionHealthStatus.degraded
                              ? AppColors.warningBg
                              : AppColors.safeBg);
                    return ListTile(
                      key: const Key('profile_protection_health_tile'),
                      leading: AppIconBox(
                        icon: Icons.health_and_safety_rounded,
                        iconColor: pillFg,
                        backgroundColor: pillBg,
                      ),
                      title: const Text(
                        'Sức khỏe bảo vệ',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      subtitle: const Text(
                        'Kiểm tra GPS, quyền chạy nền & tối ưu pin OEM',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      trailing: StatusPill(
                        label: ProtectionHealthStatus.label(healthStatus),
                        foregroundColor: pillFg,
                        backgroundColor: pillBg,
                        fontSize: 11,
                      ),
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const ProtectionHealthScreen(),
                          ),
                        );
                      },
                    );
                  },
                ),
                ListTile(
                  key: const Key('profile_fall_crash_tile'),
                  leading: const AppIconBox(
                    icon: Icons.sensors_rounded,
                    iconColor: AppColors.danger,
                    backgroundColor: AppColors.dangerBg,
                  ),
                  title: const Text(
                    'Phát hiện ngã & va chạm xe máy',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    state.fallCrashService.isEnabled
                        ? 'Đang bật • Đếm ngược ${state.fallCrashService.countdownSeconds}s'
                        : 'Đang tắt • Tự rung & đếm ngược phát SOS',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  trailing: StatusPill(
                    label: state.fallCrashService.isEnabled ? 'Đang bật' : 'Tắt',
                    foregroundColor: state.fallCrashService.isEnabled
                        ? AppColors.safeGreen
                        : AppColors.textSecondary,
                    backgroundColor: state.fallCrashService.isEnabled
                        ? AppColors.safeBg
                        : AppColors.surfaceSubtle,
                    fontSize: 11,
                  ),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const FallCrashSettingsScreen(),
                      ),
                    );
                  },
                ),
                ListTile(
                  key: const Key('profile_medical_card_tile'),
                  leading: const AppIconBox(
                    icon: Icons.medical_information_rounded,
                    iconColor: AppColors.danger,
                    backgroundColor: AppColors.dangerBg,
                  ),
                  title: const Text(
                    'Thẻ y tế khẩn cấp',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    'Nhóm máu, dị ứng, bệnh nền • Gọi nhanh 112–115${state.medicalCard.showOnLockScreen ? ' • Hiện trên màn hình khóa' : ' • Tắt trên màn hình khóa'}',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  trailing: StatusPill(
                    label: state.medicalCard.bloodType.isNotEmpty
                        ? state.medicalCard.bloodType
                        : 'Cục bộ',
                    foregroundColor: AppColors.danger,
                    backgroundColor: AppColors.dangerBg,
                    fontSize: 11,
                  ),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const MedicalCardScreen(),
                      ),
                    );
                  },
                ),
                SwitchListTile(
                  key: const Key('profile_grandparent_mode_switch'),
                  secondary: const AppIconBox(
                    icon: Icons.elderly_rounded,
                    iconColor: AppColors.safeGreen,
                    backgroundColor: AppColors.safeBg,
                  ),
                  title: const Text(
                    'Giao diện Ông/Bà (Chữ to)',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    state.isFamilyElderAccount
                        ? 'Tài khoản Ông/Bà tự động bật giao diện chữ lớn'
                        : 'Phóng to chữ & nút bấm cho người cao tuổi',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  value: state.isGrandparentMode,
                  onChanged: state.isFamilyElderAccount
                      ? null
                      : (v) => state.toggleGrandparentMode(v),
                ),
                ListTile(
                  key: const Key('profile_grandparent_tile'),
                  leading: const AppIconBox(
                    icon: Icons.accessibility_new_rounded,
                    iconColor: AppColors.accentBlue,
                    backgroundColor: AppColors.accentBlueBg,
                  ),
                  title: const Text(
                    'Mở bảng điều khiển Ông/Bà',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  subtitle: const Text(
                    'Check-in buổi sáng, uống thuốc & gọi khẩn cấp cỡ lớn',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const GrandparentHomeScreen(),
                      ),
                    );
                  },
                ),
                ListTile(
                  key: const Key('profile_location_access_log_tile'),
                  leading: const AppIconBox(
                    icon: Icons.visibility_rounded,
                    iconColor: AppColors.accentBlue,
                    backgroundColor: AppColors.accentBlueBg,
                  ),
                  title: const Text(
                    'Ai đã xem vị trí của tôi',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  subtitle: const Text(
                    'Nhật ký minh bạch các lượt xem vị trí & SOS',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const LocationAccessLogScreen(),
                      ),
                    );
                  },
                ),
                ListTile(
                  leading: const AppIconBox(
                    icon: Icons.phone_android_rounded,
                    iconColor: AppColors.accentBlue,
                    backgroundColor: AppColors.accentBlueBg,
                  ),
                  title: const Text(
                    'Thiết bị liên kết',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    '${kIsWeb ? 'Web' : (Platform.isIOS ? 'iOS' : 'Android')} • Đã xác thực bảo mật',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  trailing: const StatusPill(
                    label: 'Đang dùng',
                    padding: EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    fontSize: 11,
                  ),
                  onTap: () {
                    final osName = kIsWeb
                        ? 'Web'
                        : '${Platform.operatingSystem} (${Platform.operatingSystemVersion})';
                    showDialog<void>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('Thông tin thiết bị hiện tại'),
                        content: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Hệ điều hành: $osName'),
                            const SizedBox(height: 6),
                            Text(
                              'Vân tay khóa bảo mật: ${user?.publicKeyFingerprint ?? 'Chưa đăng nhập'}',
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Sao lưu khóa E2EE v2: ${state.hasRemoteE2eeBackup ? 'Đã sao lưu trên máy chủ' : 'Chưa sao lưu'}',
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Khóa nhạy cảm (7 ngày): ${state.sensitiveDataLockEnabled ? 'Đang bật' : 'Đã tắt (mặc định)'}',
                            ),
                          ],
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.of(ctx).pop(),
                            child: const Text('Đóng'),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                ListTile(
                  leading: const AppIconBox(
                    icon: Icons.key_rounded,
                    iconColor: Color(0xFF7E57C2),
                    backgroundColor: Color(0xFFF3E8FF),
                  ),
                  title: const Text(
                    'Khóa bảo mật cá nhân',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    user != null
                        ? 'Vân tay: ${user.publicKeyFingerprint}'
                        : 'Khóa riêng tư lưu trữ trong Android Keystore',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  trailing: user != null
                      ? IconButton(
                          icon: const Icon(
                            Icons.info_outline_rounded,
                            color: Color(0xFF7E57C2),
                          ),
                          onPressed: () {
                            showModalBottomSheet(
                              context: context,
                              shape: const RoundedRectangleBorder(
                                borderRadius: BorderRadius.vertical(
                                  top: Radius.circular(20),
                                ),
                              ),
                              builder: (ctx) => Padding(
                                padding: const EdgeInsets.all(20),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Row(
                                      children: [
                                        Icon(
                                          Icons.security,
                                          color: Color(0xFF7E57C2),
                                        ),
                                        SizedBox(width: 8),
                                        Text(
                                          'Chứng Chỉ Khóa Bảo Mật',
                                          style: TextStyle(
                                            fontSize: 17,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 16),
                                    const Text(
                                      'Mã vân tay an toàn (Out-of-band Fingerprint):',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    SelectableText(
                                      user.publicKeyFingerprint,
                                      style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold,
                                        color: AppColors.accentBlue,
                                        letterSpacing: 1.2,
                                      ),
                                    ),
                                    const SizedBox(height: 14),
                                    const Text(
                                      'Khóa công khai (Public Key Base64):',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    SelectableText(
                                      user.publicKeyB64,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontFamily: 'monospace',
                                      ),
                                    ),
                                    const SizedBox(height: 16),
                                    const Row(
                                      children: [
                                        Icon(
                                          Icons.verified_user_rounded,
                                          color: AppColors.safeGreen,
                                          size: 18,
                                        ),
                                        SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            'Khóa riêng tư được bảo vệ trong phần cứng bảo mật của thiết bị',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: AppColors.textSecondary,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        )
                      : const Icon(
                          Icons.verified_user_rounded,
                          color: AppColors.safeGreen,
                          size: 20,
                        ),
                ),
                if (user != null)
                  ListTile(
                    leading: const AppIconBox(
                      icon: Icons.logout_rounded,
                      iconColor: AppColors.danger,
                      backgroundColor: AppColors.dangerBg,
                    ),
                    title: const Text(
                      'Đăng xuất',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: AppColors.danger,
                      ),
                    ),
                    subtitle: const Text(
                      'Đăng xuất tài khoản khỏi thiết bị này',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    onTap: () async {
                      final confirmed = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('Xác nhận đăng xuất'),
                          content: const Text(
                            'Bạn có chắc chắn muốn đăng xuất? Khóa riêng tư trong Keystore vẫn được bảo vệ an toàn cho lần đăng nhập tới.',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx, false),
                              child: const Text('Hủy'),
                            ),
                            ElevatedButton(
                              onPressed: () => Navigator.pop(ctx, true),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.danger,
                                foregroundColor: Colors.white,
                              ),
                              child: const Text('Đăng xuất'),
                            ),
                          ],
                        ),
                      );
                      if (confirmed == true) {
                        await state.signOut();
                      }
                    },
                  ),
              ],
            ),
            const SizedBox(height: 20),

            // Thông tin ứng dụng
            const SectionHeader('THÔNG TIN'),
            const GroupedSurfaceCard(
              children: [
                ListTile(
                  leading: AppIconBox(
                    icon: Icons.info_outline_rounded,
                    iconColor: AppColors.textSecondary,
                    backgroundColor: AppColors.surfaceSubtle,
                  ),
                  title: Text(
                    'SOS An Toàn Gia Đình',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    'Phiên bản 1.0.0 • Bảo vệ an toàn gia đình',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickBentoTile extends StatelessWidget {
  const _QuickBentoTile({
    required this.icon,
    required this.label,
    required this.iconColor,
    required this.bgStart,
    required this.bgEnd,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color iconColor;
  final Color bgStart;
  final Color bgEnd;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        boxShadow: AppColors.ambientShadow,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIconSquircle(
                  icon: icon,
                  iconColor: iconColor,
                  gradientStart: bgStart,
                  gradientEnd: bgEnd,
                  size: 40,
                  iconSize: 20,
                  borderRadius: 13,
                ),
                const SizedBox(height: 8),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                    height: 1.25,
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

class SecurityScreen extends StatefulWidget {
  const SecurityScreen({super.key});

  @override
  State<SecurityScreen> createState() => _SecurityScreenState();
}

class _SecurityScreenState extends State<SecurityScreen> {
  bool _hasRegisteredPin = false;
  bool _hasDuressPin = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final appState = AppScope.read(context);
      appState.refreshTamperReport();
      _refreshPinStatus(appState);
    });
  }

  Future<void> _refreshPinStatus(AppState appState) async {
    final hasPin = await appState.biometricService.hasRegisteredPin();
    final hasDuress = await appState.biometricService.hasDuressPin();
    if (!mounted) return;
    setState(() {
      _hasRegisteredPin = hasPin;
      _hasDuressPin = hasDuress;
    });
  }

  Future<void> _showDuressPinConfig(AppState appState) async {
    if (!_hasRegisteredPin) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text(
            'Vui lòng thiết lập mã PIN chính 6 số trước khi tạo Duress PIN.',
          ),
        ),
      );
      return;
    }
    final input = await showDuressPinSetupDialog(
      context,
      hasExistingDuressPin: _hasDuressPin,
    );
    if (input == null || !mounted) return;
    try {
      await appState.duressPinService.configureDuressPin(
        currentPrimaryPin: input.primaryPin,
        newDuressPin: input.duressPin,
      );
      if (!mounted) return;
      setState(() => _hasDuressPin = true);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Row(
            children: [
              Icon(Icons.check_circle_rounded, color: Colors.white, size: 18),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Đã lưu mã PIN Khẩn Cấp (Duress PIN) an toàn trong Keystore',
                ),
              ),
            ],
          ),
          backgroundColor: AppColors.safeGreen,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(
                Icons.error_outline_rounded,
                color: Colors.white,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(child: Text('$e')),
            ],
          ),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  Future<void> _removeDuressPin(AppState appState) async {
    final primaryPin = await showSixDigitPinDialog(
      context,
      title: 'Xóa mã PIN Khẩn Cấp',
      subtitle: 'Nhập mã PIN chính để xác nhận gỡ bỏ Duress PIN.',
      confirmLabel: 'Xóa Duress PIN',
    );
    if (primaryPin == null || !mounted) return;
    try {
      await appState.duressPinService.removeDuressPin(
        currentPrimaryPin: primaryPin,
      );
      if (!mounted) return;
      setState(() => _hasDuressPin = false);
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Đã xóa mã PIN Khẩn Cấp (Duress PIN).')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(
                Icons.error_outline_rounded,
                color: Colors.white,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(child: Text('$e')),
            ],
          ),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  Future<void> _resolveCovertDuress(AppState appState) async {
    final primaryPin = await showSixDigitPinDialog(
      context,
      title: 'Kết thúc chế độ bảo vệ ngầm',
      subtitle: 'Nhập mã PIN chính (không phải Duress PIN) khi bạn đã hoàn toàn an toàn.',
      confirmLabel: 'Xác nhận an toàn',
    );
    if (primaryPin == null || !mounted) return;
    final ok = await appState.duressPinService.resolveCovertDuressSafely(
      primaryPin: primaryPin,
    );
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        backgroundColor: ok ? AppColors.safeGreen : AppColors.danger,
        content: Row(
          children: [
            Icon(
              ok ? Icons.check_circle_rounded : Icons.error_outline_rounded,
              color: Colors.white,
              size: 18,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                ok
                    ? 'Đã kết thúc phiên SOS ngầm an toàn.'
                    : 'Mã PIN chính không đúng.',
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<bool> _showPinSetupDialog(AppState appState) async {
    final pin = await showDialog<String>(
      context: context,
      builder: (_) => _PinSetupDialog(hasRegisteredPin: _hasRegisteredPin),
    );
    if (pin == null) return false;

    await appState.biometricService.registerPin(pin);
    if (!mounted) return false;
    setState(() => _hasRegisteredPin = true);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Row(
          children: [
            Icon(Icons.check_circle_rounded, color: Colors.white, size: 18),
            SizedBox(width: 8),
            Expanded(child: Text('Đã lưu mã PIN 6 số (phiên mở khóa 7 ngày)')),
          ],
        ),
        backgroundColor: AppColors.safeGreen,
      ),
    );
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final AppState appState = AppScope.read(context);

    return AnimatedBuilder(
      animation: appState,
      builder: (context, _) {
        final auditLogs = appState.auditLogs;
        final TamperReport? tamper = appState.tamperReport;
        final bool integrityTrusted = tamper == null || tamper.isTrusted;

        final String rootStatus = tamper == null
            ? 'Đang kiểm tra'
            : (tamper.isRooted ? 'Phát hiện Root' : 'An toàn');
        final String gpsStatus = tamper == null
            ? 'Đang kiểm tra'
            : (tamper.isMockLocation ? 'GPS giả lập' : 'GPS thực tế');
        final String screenStatus = tamper == null
            ? 'Đang kiểm tra'
            : (tamper.isScreenCaptureProtected ? 'Đang bật' : 'Đã tắt');

        return Scaffold(
          backgroundColor: AppColors.backgroundLight,
          appBar: AppBar(
            title: const Text(
              'Bảo mật & cài đặt',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
            backgroundColor: AppColors.surface,
            foregroundColor: AppColors.textPrimary,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            scrolledUnderElevation: 0,
            bottom: const PreferredSize(
              preferredSize: Size.fromHeight(1),
              child: Divider(
                height: 1,
                thickness: 1,
                color: AppColors.borderLight,
              ),
            ),
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            children: [
              // 1. Quyền riêng tư
              const SectionHeader('QUYỀN RIÊNG TƯ'),
              GroupedSurfaceCard(
                children: [
                  SwitchListTile.adaptive(
                    secondary: const AppIconBox(
                      icon: Icons.screenshot_monitor_rounded,
                      iconColor: AppColors.safeGreen,
                      backgroundColor: AppColors.safeBg,
                    ),
                    title: const Text(
                      'Chống chụp màn hình',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    subtitle: const Text(
                      'Ngăn ứng dụng khác chụp hoặc quay màn hình',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    value: appState.flagSecureEnabled,
                    activeThumbColor: Colors.white,
                    activeTrackColor: AppUiKit.switchActiveColor,
                    inactiveThumbColor: Colors.white,
                    inactiveTrackColor: AppColors.borderLight,
                    trackOutlineColor: const WidgetStatePropertyAll<Color>(
                      Colors.transparent,
                    ),
                    onChanged: (value) => appState.setFlagSecure(value),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              // 2. Khóa ứng dụng
              const SectionHeader('KHÓA ỨNG DỤNG'),
              GroupedSurfaceCard(
                children: [
                  SwitchListTile.adaptive(
                    secondary: const AppIconBox(
                      icon: Icons.fingerprint_rounded,
                      iconColor: AppColors.primary,
                      backgroundColor: AppColors.surfaceSubtle,
                    ),
                    title: const Text(
                      'Khóa sinh trắc học & PIN 6 số',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    subtitle: const Text(
                      'Bảo vệ Danh bạ, Tin nhắn & Nhật ký (phiên 7 ngày). Bản đồ & SOS luôn miễn nhiễm.',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    value: appState.sensitiveDataLockEnabled,
                    activeThumbColor: Colors.white,
                    activeTrackColor: AppUiKit.switchActiveColor,
                    inactiveThumbColor: Colors.white,
                    inactiveTrackColor: AppColors.borderLight,
                    trackOutlineColor: const WidgetStatePropertyAll<Color>(
                      Colors.transparent,
                    ),
                    onChanged: (enabled) async {
                      if (enabled && !_hasRegisteredPin) {
                        final created = await _showPinSetupDialog(appState);
                        if (!created) return;
                      }
                      appState.setSensitiveDataLock(enabled);
                    },
                  ),
                  ListTile(
                    leading: const AppIconBox(
                      icon: Icons.pin_outlined,
                      iconColor: AppColors.accentBlue,
                      backgroundColor: AppColors.accentBlueBg,
                    ),
                    title: Text(
                      _hasRegisteredPin
                          ? 'Đổi mã PIN 6 số'
                          : 'Thiết lập mã PIN 6 số',
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    subtitle: Text(
                      appState.sensitiveDataLockEnabled
                          ? (appState.biometricService.isUnlockedThisSession
                                ? 'Phiên hiện tại: Đang mở khóa (hiệu lực 7 ngày)'
                                : 'Phiên hiện tại: Đang khóa')
                          : 'Đang tắt • Khuyến nghị bật khi cho mượn máy',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    trailing: const Icon(
                      Icons.chevron_right_rounded,
                      color: AppColors.iconInactive,
                    ),
                    onTap: () => _showPinSetupDialog(appState),
                  ),
                  if (appState.sensitiveDataLockEnabled &&
                      appState.biometricService.isUnlockedThisSession)
                    ListTile(
                      leading: const AppIconBox(
                        icon: Icons.lock_clock_rounded,
                        iconColor: Color(0xFFD97706),
                        backgroundColor: Color(0xFFFEF3C7),
                      ),
                      title: const Text(
                        'Khóa vùng nhạy cảm ngay',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      onTap: () => appState.biometricService.lock(),
                    ),
                  ListTile(
                    leading: AppIconBox(
                      icon: Icons.emergency_share_outlined,
                      iconColor: _hasDuressPin
                          ? AppColors.danger
                          : AppColors.textSecondary,
                      backgroundColor: _hasDuressPin
                          ? AppColors.dangerBg
                          : AppColors.surfaceSubtle,
                    ),
                    title: const Text(
                      'Mã PIN Khẩn Cấp (Duress PIN)',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    subtitle: Text(
                      _hasDuressPin
                          ? 'Đã bật • Nhập Duress PIN khi bị ép sẽ ngụy trang tắt SOS và gửi SOS ngầm + ghi âm 15s'
                          : 'Chưa thiết lập • Chống cưỡng bức khi bị ép mở khóa hoặc tắt SOS',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    trailing: _hasDuressPin
                        ? IconButton(
                            tooltip: 'Xóa Duress PIN',
                            icon: const Icon(
                              Icons.delete_outline,
                              color: AppColors.iconInactive,
                            ),
                            onPressed: () => _removeDuressPin(appState),
                          )
                        : const Icon(
                            Icons.chevron_right_rounded,
                            color: AppColors.iconInactive,
                          ),
                    onTap: () => _showDuressPinConfig(appState),
                  ),
                  if (appState.duressPinService.isCovertDuressActive)
                    ListTile(
                      leading: const AppIconBox(
                        icon: Icons.verified_user_outlined,
                        iconColor: AppColors.safeGreen,
                        backgroundColor: AppColors.safeBg,
                      ),
                      title: const Text(
                        'Xác nhận an toàn (kết thúc bảo vệ ngầm)',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13.5,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      subtitle: const Text(
                        'Yêu cầu nhập đúng PIN chính để tắt phiên khẩn cấp ngầm',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      onTap: () => _resolveCovertDuress(appState),
                    ),
                ],
              ),
              const SizedBox(height: 20),

              // 3. Sao lưu & Toàn vẹn thiết bị
              const SectionHeader('SAO LƯU & TOÀN VẸN THIẾT BỊ'),
              GroupedSurfaceCard(
                children: [
                  ListTile(
                    leading: const AppIconBox(
                      icon: Icons.cloud_upload_outlined,
                      iconColor: AppColors.safeGreen,
                      backgroundColor: AppColors.safeBg,
                    ),
                    title: const Text(
                      'Sao lưu khóa E2EE v2',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14.5,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    subtitle: const Text(
                      'Bản sao lưu được khóa bằng mật khẩu khôi phục riêng',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (appState.hasRemoteE2eeBackup)
                          const Padding(
                            padding: EdgeInsets.only(right: 6),
                            child: StatusPill(
                              label: 'Đã lưu',
                              padding: EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              fontSize: 11,
                            ),
                          ),
                        const Icon(
                          Icons.chevron_right_rounded,
                          color: AppColors.iconInactive,
                        ),
                      ],
                    ),
                    onTap: appState.isSignedIn
                        ? () => KeyRecoveryDialog.showBackupSetup(context)
                        : () {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Vui lòng đăng nhập tài khoản để sao lưu khóa E2EE.',
                                ),
                              ),
                            );
                          },
                  ),
                  ListTile(
                    leading: const AppIconBox(
                      icon: Icons.lock_reset_rounded,
                      iconColor: Color(0xFF7E57C2),
                      backgroundColor: Color(0xFFF3E8FF),
                    ),
                    title: const Text(
                      'Khôi phục khóa E2EE từ mật mã',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14.5,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    subtitle: const Text(
                      'Giải mã bản sao lưu bằng mật khẩu khôi phục riêng để đọc tin nhắn cũ',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    trailing: const Icon(
                      Icons.chevron_right_rounded,
                      color: AppColors.iconInactive,
                    ),
                    onTap: appState.isSignedIn
                        ? () => KeyRecoveryDialog.showRecovery(context)
                        : () {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Vui lòng đăng nhập tài khoản để khôi phục khóa E2EE.',
                                ),
                              ),
                            );
                          },
                  ),
                  // Tình trạng toàn vẹn thiết bị (3 hàng gọn gàng)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            AppIconBox(
                              icon: integrityTrusted
                                  ? Icons.verified_user_rounded
                                  : Icons.warning_rounded,
                              iconColor: integrityTrusted
                                  ? AppColors.safeGreen
                                  : const Color(0xFFD97706),
                              backgroundColor: integrityTrusted
                                  ? AppColors.safeBg
                                  : const Color(0xFFFEF3C7),
                              size: 32,
                              iconSize: 18,
                              borderRadius: 16,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                integrityTrusted
                                    ? 'Toàn vẹn thiết bị an toàn'
                                    : 'Cảnh báo toàn vẹn thiết bị',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                  color: integrityTrusted
                                      ? AppColors.textPrimary
                                      : const Color(0xFFB45309),
                                ),
                              ),
                            ),
                            IconButton(
                              icon: const Icon(
                                Icons.refresh_rounded,
                                size: 20,
                                color: AppColors.textSecondary,
                              ),
                              tooltip: 'Kiểm tra lại',
                              onPressed: () => appState.refreshTamperReport(),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        _buildIntegrityRow(
                          icon: Icons.security_rounded,
                          label: 'Trạng thái Root',
                          value: rootStatus,
                          isSafe: !(tamper?.isRooted ?? false),
                        ),
                        const SizedBox(height: 8),
                        _buildIntegrityRow(
                          icon: Icons.gps_fixed_rounded,
                          label: 'Xác thực GPS',
                          value: gpsStatus,
                          isSafe: !(tamper?.isMockLocation ?? false),
                        ),
                        const SizedBox(height: 8),
                        _buildIntegrityRow(
                          icon: Icons.screenshot_monitor_rounded,
                          label: 'Bảo vệ màn hình',
                          value: screenStatus,
                          isSafe: tamper?.isScreenCaptureProtected ?? false,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Card(
                elevation: 0,
                margin: EdgeInsets.zero,
                color: AppColors.surface,
                surfaceTintColor: Colors.transparent,
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppColors.cardRadius),
                  side: const BorderSide(color: AppColors.borderLight),
                ),
                child: Theme(
                  data: Theme.of(context)
                      .copyWith(dividerColor: Colors.transparent),
                  child: ExpansionTile(
                    leading: const AppIconBox(
                      icon: Icons.history_rounded,
                      iconColor: AppColors.danger,
                      backgroundColor: AppColors.dangerBg,
                    ),
                    title: const Text(
                      'Nhật ký kiểm toán & xem vị trí',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    children: auditLogs.isEmpty
                        ? const [
                            Padding(
                              padding: EdgeInsets.symmetric(vertical: 8),
                              child: Text(
                                'Chưa có sự kiện nào trong nhật ký kiểm toán.',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ),
                          ]
                        : auditLogs
                              .map(
                                (log) => Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 6,
                                  ),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Icon(
                                        Icons.access_time_filled,
                                        size: 16,
                                        color: AppColors.textSecondary,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          log,
                                          style: const TextStyle(
                                            fontSize: 13,
                                            color: AppColors.textPrimary,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                              .toList(),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildIntegrityRow({
    required IconData icon,
    required String label,
    required String value,
    required bool isSafe,
  }) {
    final Color statusColor = isSafe ? AppColors.safeGreen : AppColors.danger;
    final Color badgeBg = isSafe ? AppColors.safeBg : AppColors.dangerBg;

    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Row(
        children: [
          AppIconBox(
            icon: icon,
            iconColor: statusColor,
            backgroundColor: badgeBg,
            size: 32,
            iconSize: 16,
            borderRadius: 16,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: AppColors.textPrimary,
              ),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: statusColor,
            ),
          ),
        ],
      ),
    );
  }
}

class _PinSetupDialog extends StatefulWidget {
  const _PinSetupDialog({required this.hasRegisteredPin});

  final bool hasRegisteredPin;

  @override
  State<_PinSetupDialog> createState() => _PinSetupDialogState();
}

class _PinSetupDialogState extends State<_PinSetupDialog> {
  late final TextEditingController _pinCtrl;
  late final TextEditingController _confirmCtrl;
  String? _error;

  @override
  void initState() {
    super.initState();
    _pinCtrl = TextEditingController();
    _confirmCtrl = TextEditingController();
  }

  @override
  void dispose() {
    _pinCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  void _close([String? pin]) {
    FocusManager.instance.primaryFocus?.unfocus();
    Navigator.of(context).pop(pin);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.hasRegisteredPin ? 'Đổi mã PIN 6 số' : 'Thiết lập mã PIN 6 số',
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Mã PIN được băm SHA-256(salt + PIN) cục bộ để bảo vệ Danh bạ, Tin nhắn và Nhật ký.',
              style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _pinCtrl,
              keyboardType: TextInputType.number,
              obscureText: true,
              maxLength: 6,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: 'Mã PIN mới (6 chữ số)',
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
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: 'Nhập lại mã PIN',
                counterText: '',
                border: OutlineInputBorder(),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: const TextStyle(color: Colors.red, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => _close(), child: const Text('Hủy')),
        FilledButton(
          onPressed: () {
            final p = _pinCtrl.text.trim();
            final c = _confirmCtrl.text.trim();
            if (!RegExp(r'^\d{6}$').hasMatch(p)) {
              setState(() => _error = 'Mã PIN phải gồm đúng 6 chữ số.');
              return;
            }
            if (p != c) {
              setState(() => _error = 'Mã PIN xác nhận không khớp.');
              return;
            }
            _close(p);
          },
          child: const Text('Lưu mã PIN'),
        ),
      ],
    );
  }
}

/// Hộp thoại chia sẻ hành trình ngẫu nhiên 6 chữ số với thời hạn 60 phút.
