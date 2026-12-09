
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/services/tamper_detector.dart';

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
    final nameCtrl = TextEditingController(text: state.userProfile?.displayName ?? '');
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
                'Chọn nhanh tài khoản kiểm thử (M1 - M50):',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Colors.black87),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 124,
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: List.generate(50, (index) {
                      final num = index + 1;
                      final demoEmail = 'm$num@gmail.com';
                      final demoName = 'Thành viên M$num';
                      return ActionChip(
                        label: Text('M$num', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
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
                                content: Text('✅ Đã đăng nhập: $demoEmail (Keystore Active)'),
                                backgroundColor: const Color(0xFF2E7D32),
                              ),
                            );
                          }
                        },
                      );
                    }),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: nameCtrl,
                decoration: InputDecoration(
                  labelText: 'Tên hiển thị',
                  prefixIcon: const Icon(Icons.badge_outlined),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: emailCtrl,
                decoration: InputDecoration(
                  labelText: 'Email tài khoản',
                  prefixIcon: const Icon(Icons.email_outlined),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: () async {
                    if (nameCtrl.text.trim().isEmpty || emailCtrl.text.trim().isEmpty) return;
                    Navigator.pop(ctx);
                    await state.signInWithTestAccount(
                      email: emailCtrl.text.trim(),
                      displayName: nameCtrl.text.trim(),
                    );
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('✅ Đã đăng nhập: ${nameCtrl.text.trim()} (Keystore Active)'),
                          backgroundColor: const Color(0xFF2E7D32),
                        ),
                      );
                    }
                  },
                  icon: const Icon(Icons.key_rounded),
                  label: const Text('Đăng nhập & Kích hoạt Keystore', style: TextStyle(fontWeight: FontWeight.bold)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2E7D32),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(60),
        child: ClipRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: Container(
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.88),
                border: const Border(
                  bottom: BorderSide(
                    color: Color(0x1F000000), // iOS 0.5dp hairline border
                    width: 0.5,
                  ),
                ),
              ),
              child: const SafeArea(
                bottom: false,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Cá nhân',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF1D1D1F),
                        letterSpacing: -0.5,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Thẻ thông tin cá nhân / Đăng nhập
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x0A000000),
                  blurRadius: 10,
                  offset: Offset(0, 4),
                ),
              ],
            ),
            child: user != null
                ? Row(
                    children: [
                      CircleAvatar(
                        radius: 30,
                        backgroundColor: const Color(0xFF1E88E5),
                        backgroundImage: user.photoUrl != null
                            ? NetworkImage(user.photoUrl!)
                            : null,
                        child: user.photoUrl == null
                            ? Text(
                                user.displayName.isNotEmpty
                                    ? user.displayName[0].toUpperCase()
                                    : 'U',
                                style: const TextStyle(
                                  fontSize: 26,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                              )
                            : null,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              user.displayName,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF18191F),
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              user.email,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: Colors.grey.shade600,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFE8F5E9),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Text(
                                '🛡 E2EE Keystore Active',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF2E7D32),
                                ),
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
                          const CircleAvatar(
                            radius: 28,
                            backgroundColor: Color(0xFFECEFF1),
                            child: Icon(
                              Icons.account_circle_outlined,
                              size: 34,
                              color: Color(0xFF78909C),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Chưa đăng nhập',
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFF263238),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Đăng nhập Google để kích hoạt E2EE Keystore',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Colors.grey.shade600,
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
                        height: 46,
                        child: ElevatedButton.icon(
                          onPressed: state.isAuthLoading
                              ? null
                              : () async {
                                  try {
                                    await state.signInWithGoogle();
                                  } catch (e) {
                                    if (context.mounted) {
                                      final message = _authErrorMessage(e);
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text(message),
                                          backgroundColor: Colors.red.shade700,
                                        ),
                                      );
                                    }
                                  }
                                },
                          icon: state.isAuthLoading
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.login_rounded, size: 20),
                          label: Text(
                            state.isAuthLoading
                                ? 'Đang xác thực...'
                                : 'Đăng nhập với Google',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF1E88E5),
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        height: 44,
                        child: OutlinedButton.icon(
                          onPressed: state.isAuthLoading
                              ? null
                              : () => _showTestAccountDialog(context, state),
                          icon: const Icon(Icons.science_outlined, size: 19),
                          label: const Text(
                            'Đăng nhập tài khoản kiểm thử',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF2E7D32),
                            side: const BorderSide(color: Color(0xFF2E7D32)),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: 20),

          // Nhóm Cài đặt & Bảo mật
          const Padding(
            padding: EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              'CÀI ĐẶT & BẢO MẬT',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Color(0xFF78909C),
                letterSpacing: 0.5,
              ),
            ),
          ),
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: Color(0xFFE0E0E0)),
            ),
            color: Colors.white,
            child: Column(
              children: [
                ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE8F5E9),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.badge_outlined,
                      color: Color(0xFF2E7D32),
                    ),
                  ),
                  title: const Text(
                    'Tài khoản đang đăng nhập',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    user != null
                        ? '${user.email}\nUID: ${user.uid}'
                        : 'Chưa đăng nhập',
                    style: const TextStyle(fontSize: 12),
                  ),
                  trailing: user != null
                      ? const Icon(
                          Icons.copy_rounded,
                          size: 18,
                          color: Color(0xFF1E88E5),
                        )
                      : null,
                  onTap: user == null
                      ? null
                      : () async {
                          await Clipboard.setData(
                            ClipboardData(
                              text: 'Email: ${user.email} | UID: ${user.uid}',
                            ),
                          );
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Đã sao chép email và UID tài khoản đang đăng nhập',
                              ),
                              duration: Duration(seconds: 2),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        },
                ),
                const Divider(height: 1),
                ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFEBEE),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.shield_outlined,
                      color: Color(0xFFE53935),
                    ),
                  ),
                  title: const Text(
                    'Bảo mật',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: const Text(
                    'Khóa vân tay, chống chụp màn hình, audit log',
                    style: TextStyle(fontSize: 12),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const SecurityScreen(),
                      ),
                    );
                  },
                ),
                const Divider(height: 1),
                ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE3F2FD),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.phone_android_rounded,
                      color: Color(0xFF1E88E5),
                    ),
                  ),
                  title: const Text(
                    'Thiết bị liên kết',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: const Text(
                    'Thông tin thiết bị không khả dụng',
                    style: TextStyle(fontSize: 12),
                  ),
                  trailing: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE8F5E9),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Text(
                      'Đang dùng',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF2E7D32),
                      ),
                    ),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEDE7F6),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.key_rounded,
                      color: Color(0xFF7E57C2),
                    ),
                  ),
                  title: const Text(
                    'Khóa mật mã X25519',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    user != null
                        ? 'Vân tay: ${user.publicKeyFingerprint}'
                        : 'Khóa riêng tư lưu trữ trong Android Keystore',
                    style: const TextStyle(fontSize: 12),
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
                                        Icon(Icons.security, color: Color(0xFF7E57C2)),
                                        SizedBox(width: 8),
                                        Text(
                                          'Chứng Chỉ Mật Mã X25519',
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
                                        color: Colors.grey,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    SelectableText(
                                      user.publicKeyFingerprint,
                                      style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold,
                                        color: Color(0xFF1E88E5),
                                        letterSpacing: 1.2,
                                      ),
                                    ),
                                    const SizedBox(height: 14),
                                    const Text(
                                      'Khóa công khai (Public Key Base64):',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.grey,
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
                                    Row(
                                      children: [
                                        const Icon(
                                          Icons.verified,
                                          color: Color(0xFF2E7D32),
                                          size: 18,
                                        ),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            'Khóa private được bảo vệ bởi Android Keystore (TEE Hardware-backed)',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              color: Colors.grey.shade700,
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
                          color: Color(0xFF43A047),
                          size: 20,
                        ),
                ),
                if (user != null) ...[
                  const Divider(height: 1),
                  ListTile(
                    leading: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFEBEE),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.logout_rounded,
                        color: Color(0xFFD32F2F),
                      ),
                    ),
                    title: const Text(
                      'Đăng xuất',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: Color(0xFFD32F2F),
                      ),
                    ),
                    subtitle: const Text(
                      'Đăng xuất tài khoản khỏi thiết bị này',
                      style: TextStyle(fontSize: 12),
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
                                backgroundColor: const Color(0xFFD32F2F),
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
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Thông tin ứng dụng
          const Padding(
            padding: EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              'THÔNG TIN',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Color(0xFF78909C),
                letterSpacing: 0.5,
              ),
            ),
          ),
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: Color(0xFFE0E0E0)),
            ),
            color: Colors.white,
            child: ListTile(
              leading: Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFFECEFF1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.info_outline_rounded,
                  color: Color(0xFF546E7A),
                ),
              ),
              title: const Text(
                'SOS An Toàn Gia Đình',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: const Text(
                'Phiên bản 1.0.0 • Đồ án An Toàn Bảo Mật',
                style: TextStyle(fontSize: 12),
              ),
            ),
          ),
        ],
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
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AppScope.read(context).refreshTamperReport();
    });
  }

  @override
  Widget build(BuildContext context) {
    final AppState appState = AppScope.read(context);

    return AnimatedBuilder(
      animation: appState,
      builder: (context, _) {
        final auditLogs = appState.auditLogs;
        final TamperReport? tamper = appState.tamperReport;

        return Scaffold(
          appBar: AppBar(
            title: const Text('Bảo mật & cài đặt'),
            backgroundColor: Colors.white,
            elevation: 0,
          ),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Khóa sinh trắc học vùng nhạy cảm',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: const Text(
                  'Bảo vệ Vòng tròn, Nhật ký & Tin nhắn (Bản đồ & SOS luôn mở khẩn cấp)',
                ),
                value: appState.sensitiveDataLockEnabled,
                activeThumbColor: Colors.white,
                activeTrackColor: const Color(0xFF1E88E5),
                inactiveThumbColor: Colors.white,
                inactiveTrackColor: const Color(0xFFCBD5E1),
                onChanged: (value) => appState.setSensitiveDataLock(value),
              ),
              const Divider(),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Chống chụp màn hình',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: const Text(
                  'Bật FLAG_SECURE native để chặn chụp & quay màn hình',
                ),
                value: appState.flagSecureEnabled,
                activeThumbColor: Colors.white,
                activeTrackColor: const Color(0xFF1E88E5),
                inactiveThumbColor: Colors.white,
                inactiveTrackColor: const Color(0xFFCBD5E1),
                onChanged: (value) => appState.setFlagSecure(value),
              ),
              const Divider(),
              const SizedBox(height: 8),
              // Thẻ kiểm tra toàn vẹn thiết bị (Root & GPS giả lập)
              Card(
                elevation: 0,
                color: tamper != null && !tamper.isTrusted
                    ? const Color(0xFFFFF3E0)
                    : const Color(0xFFE8F5E9),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(
                    color: tamper != null && !tamper.isTrusted
                        ? const Color(0xFFFFB74D)
                        : const Color(0xFFA5D6A7),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            tamper != null && !tamper.isTrusted
                                ? Icons.warning_rounded
                                : Icons.verified_user_rounded,
                            color: tamper != null && !tamper.isTrusted
                                ? const Color(0xFFE65100)
                                : const Color(0xFF2E7D32),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            tamper != null && !tamper.isTrusted
                                ? 'Cảnh báo toàn vẹn thiết bị'
                                : 'Toàn vẹn thiết bị an toàn',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                              color: tamper != null && !tamper.isTrusted
                                  ? const Color(0xFFE65100)
                                  : const Color(0xFF2E7D32),
                            ),
                          ),
                          const Spacer(),
                          IconButton(
                            icon: const Icon(Icons.refresh, size: 20),
                            tooltip: 'Kiểm tra lại',
                            onPressed: () => appState.refreshTamperReport(),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      _buildIntegrityRow(
                        label: 'Trạng thái Root:',
                        value: tamper?.rootLabel ?? 'Đang kiểm tra...',
                        isSafe: !(tamper?.isRooted ?? false),
                      ),
                      const SizedBox(height: 4),
                      _buildIntegrityRow(
                        label: 'Xác thực GPS:',
                        value: tamper?.gpsLabel ?? 'Đang kiểm tra...',
                        isSafe: !(tamper?.isMockLocation ?? false),
                      ),
                      const SizedBox(height: 4),
                      _buildIntegrityRow(
                        label: 'Bảo vệ màn hình:',
                        value: tamper?.screenCaptureLabel ?? 'FLAG_SECURE',
                        isSafe: tamper?.isScreenCaptureProtected ?? false,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              const Divider(),
              ExpansionTile(
                leading: const Icon(Icons.history_rounded, color: Color(0xFFE53935)),
                title: const Text(
                  'Nhật ký kiểm toán & xem vị trí',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                children: auditLogs.isEmpty
                    ? const [
                        Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            'Chưa có sự kiện nào trong nhật ký kiểm toán.',
                            style: TextStyle(fontSize: 12, color: Colors.black54),
                          ),
                        ),
                      ]
                    : auditLogs
                        .map(
                          (log) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Icon(Icons.access_time_filled, size: 16, color: Color(0xFF607D8B)),
                                const SizedBox(width: 8),
                                Expanded(child: Text(log)),
                              ],
                            ),
                          ),
                        )
                        .toList(),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildIntegrityRow({
    required String label,
    required String value,
    required bool isSafe,
  }) {
    return Row(
      children: [
        Icon(
          isSafe ? Icons.check_circle_outline : Icons.cancel_outlined,
          size: 16,
          color: isSafe ? const Color(0xFF2E7D32) : const Color(0xFFD32F2F),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              fontSize: 12,
              color: isSafe ? const Color(0xFF2E7D32) : const Color(0xFFD32F2F),
            ),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}

/// Hộp thoại chia sẻ hành trình ngẫu nhiên 6 chữ số với thời hạn 60 phút.
