import 'dart:ui';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';

class AuditLogScreen extends StatelessWidget {
  const AuditLogScreen({super.key});

  static String auditSubtitle(String log) {
    if (log.contains('MÔ PHỎNG') || log.contains('Mô phỏng')) {
      return 'Mô phỏng (Simulation) • Dữ liệu kiểm thử';
    }
    if (log.contains('SOS')) {
      return 'Sự kiện khẩn cấp SOS • Chống giả mạo & Replay Guard';
    }
    if (log.contains('TỪ CHỐI')) {
      return 'Từ chối ủy quyền • Bảo vệ quyền riêng tư PII';
    }
    if (log.contains('ỦY QUYỀN') || log.contains('CHẤP THUẬN') || log.contains('Đồng ý')) {
      return 'Ủy quyền truy cập • Xác thực Handshake 2 chiều';
    }
    if (log.contains('LỜI MỜI') || log.contains('YÊU CẦU') || log.contains('MÃ MỜI')) {
      return 'Kết nối thành viên • Ghép đôi vòng tròn an toàn';
    }
    if (log.contains('XÁC THỰC') || log.contains('Keystore') || log.contains('X25519')) {
      return 'Quản lý định danh • Android Keystore X25519';
    }
    if (log.contains('MÃ HÓA') || log.contains('E2EE')) {
      return 'Mã hóa đầu cuối • ECDH X25519 & AES-256-GCM';
    }
    return 'Nhật ký bảo mật hệ thống';
  }

  @override
  Widget build(BuildContext context) {
    final appState = AppScope.read(context);

    return AnimatedBuilder(
      animation: appState,
      builder: (context, _) {
        final auditLogs = appState.auditLogs;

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
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          if (Navigator.of(context).canPop()) ...[
                            IconButton(
                              onPressed: () => Navigator.of(context).maybePop(),
                              icon: const Icon(
                                CupertinoIcons.back,
                                color: Color(0xFF007AFF),
                                size: 22,
                              ),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 32,
                                minHeight: 32,
                              ),
                              tooltip: 'Quay lại',
                            ),
                            const SizedBox(width: 4),
                          ],
                          const Expanded(
                            child: Text(
                              'Thông báo',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF1D1D1F),
                                letterSpacing: -0.4,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: const Color(0xFFE5E5EA).withValues(alpha: 0.8),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              '${auditLogs.length} bản ghi',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF64748B),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          body: auditLogs.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 80,
                          height: 80,
                          decoration: BoxDecoration(
                            color: const Color(0xFF64748B).withValues(alpha: 0.08),
                            shape: BoxShape.circle,
                          ),
                          alignment: Alignment.center,
                          child: const Icon(
                            CupertinoIcons.clock,
                            size: 40,
                            color: Color(0xFF94A3B8),
                          ),
                        ),
                        const SizedBox(height: 20),
                        const Text(
                          'Chưa có bản ghi nhật ký kiểm toán nào',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF1D1D1F),
                            letterSpacing: -0.3,
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Các sự kiện bảo mật, mã hóa E2EE và cảnh báo SOS sẽ được ghi lại tự động tại đây.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            color: Color(0xFF64748B),
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
                  itemCount: auditLogs.length,
                  itemBuilder: (context, index) {
                    final log = auditLogs[index];
                    final isSos = log.contains('SOS');
                    final isE2ee = log.contains('E2EE') || log.contains('MÃ HÓA');
                    final isAuth = log.contains('ỦY QUYỀN') || log.contains('CHẤP THUẬN');

                    Color badgeBg = const Color(0xFFF1F5F9);
                    Color badgeColor = const Color(0xFF64748B);
                    IconData icon = CupertinoIcons.shield_fill;

                    if (isSos) {
                      badgeBg = const Color(0xFFFFEBEE);
                      badgeColor = const Color(0xFFE53935);
                      icon = CupertinoIcons.exclamationmark_triangle_fill;
                    } else if (isE2ee) {
                      badgeBg = const Color(0xFFE8F5E9);
                      badgeColor = const Color(0xFF2E7D32);
                      icon = CupertinoIcons.lock_fill;
                    } else if (isAuth) {
                      badgeBg = const Color(0xFFE3F2FD);
                      badgeColor = const Color(0xFF1E88E5);
                      icon = CupertinoIcons.checkmark_shield_fill;
                    }

                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFFE2E8F0), width: 0.8),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x06000000),
                            blurRadius: 8,
                            offset: Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: badgeBg,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              alignment: Alignment.center,
                              child: Icon(icon, size: 20, color: badgeColor),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    log,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: isSos ? FontWeight.w700 : FontWeight.w600,
                                      color: isSos ? const Color(0xFFB71C1C) : const Color(0xFF1D1D1F),
                                      height: 1.3,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    auditSubtitle(log),
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: Color(0xFF64748B),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        );
      },
    );
  }
}
