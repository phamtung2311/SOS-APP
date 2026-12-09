import 'dart:ui';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/presentation/screens/call_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_chat_screen.dart';
import 'package:sos_safe_family/presentation/widgets/location_sharing_banner.dart';
import 'package:sos_safe_family/presentation/widgets/member_zenly_card.dart';
import 'package:sos_safe_family/presentation/screens/member_detail_screen.dart';

class CircleScreen extends StatefulWidget {
  const CircleScreen({super.key});

  @override
  State<CircleScreen> createState() => _CircleScreenState();
}

class _CircleScreenState extends State<CircleScreen> {
  Future<void> _startQuickCall(
    BuildContext context,
    AppState appState,
    FamilyMemberItem member,
  ) async {
    if (!AppState.isUidLike(member.id)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Chưa có UID bảo mật để thực hiện cuộc gọi')),
      );
      return;
    }
    final session = await appState.startVoiceCall(
      receiverUid: member.id,
      receiverName: member.displayName,
      receiverPhotoUrl: member.photoUrl,
    );
    if (!context.mounted || session == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CallScreen(session: session, isIncoming: false),
      ),
    );
  }

  void _showAddMemberDialog(BuildContext context, AppState appState) {
    final formKey = GlobalKey<FormState>();
    final nameController = TextEditingController();
    final emailController = TextEditingController();
    String selectedRelation = 'Bạn bè';
    Color selectedColor = AppState.memberPalette[0];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (bottomSheetContext) => StatefulBuilder(
        builder: (context, setModalState) => Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 14,
            bottom: MediaQuery.of(context).viewInsets.bottom + 24,
          ),
          child: SingleChildScrollView(
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 5,
                      decoration: BoxDecoration(
                        color: const Color(0xFFD1D1D6),
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'Gửi lời mời kết nối gia đình',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      letterSpacing: -0.4,
                      color: Color(0xFF1C1C1E),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFF9E6),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFFFD60A).withValues(alpha: 0.5)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: const [
                        Icon(CupertinoIcons.shield_lefthalf_fill, size: 18, color: Color(0xFFFF9500)),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Bảo mật vị trí: Vị trí của người này sẽ chỉ được hiển thị sau khi họ mở app và xác nhận chấp thuận chia sẻ vị trí.',
                            style: TextStyle(fontSize: 12.5, color: Color(0xFF8A6D00), height: 1.35),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: nameController,
                    decoration: InputDecoration(
                      labelText: 'Tên người nhận lời mời *',
                      hintText: 'Ví dụ: Nguyên Vũ, Văn Tuấn, Vợ...',
                      prefixIcon: const Icon(CupertinoIcons.person),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFFE5E5EA)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFFE5E5EA)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFF007AFF), width: 1.5),
                      ),
                      filled: true,
                      fillColor: const Color(0xFFF2F2F7),
                    ),
                    validator: (v) {
                      if (v == null || v.trim().isEmpty) {
                        return 'Vui lòng nhập tên người nhận';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 14),
                  DropdownButtonFormField<String>(
                    initialValue: selectedRelation,
                    decoration: InputDecoration(
                      labelText: 'Mối quan hệ *',
                      prefixIcon: const Icon(CupertinoIcons.person_2),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFFE5E5EA)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFFE5E5EA)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFF007AFF), width: 1.5),
                      ),
                      filled: true,
                      fillColor: const Color(0xFFF2F2F7),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'Bố', child: Text('Bố / Cha')),
                      DropdownMenuItem(value: 'Mẹ', child: Text('Mẹ')),
                      DropdownMenuItem(value: 'Con', child: Text('Con')),
                      DropdownMenuItem(value: 'Con trai', child: Text('Con trai')),
                      DropdownMenuItem(value: 'Con gái', child: Text('Con gái')),
                      DropdownMenuItem(value: 'Ông', child: Text('Ông')),
                      DropdownMenuItem(value: 'Bà', child: Text('Bà')),
                      DropdownMenuItem(value: 'Cháu', child: Text('Cháu')),
                      DropdownMenuItem(value: 'Vợ', child: Text('Vợ')),
                      DropdownMenuItem(value: 'Chồng', child: Text('Chồng')),
                      DropdownMenuItem(value: 'Anh/Chị', child: Text('Anh / Chị')),
                      DropdownMenuItem(value: 'Em', child: Text('Em ruột')),
                      DropdownMenuItem(value: 'Bạn bè', child: Text('Bạn bè')),
                      DropdownMenuItem(value: 'Người thân', child: Text('Người thân')),
                      DropdownMenuItem(value: 'Khác', child: Text('Khác')),
                    ],
                    onChanged: (val) {
                      if (val != null) {
                        setModalState(() => selectedRelation = val);
                      }
                    },
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: emailController,
                    keyboardType: TextInputType.emailAddress,
                    decoration: InputDecoration(
                      labelText: 'Email tài khoản Google (Tùy chọn)',
                      hintText: 'nguyen.vu@gmail.com',
                      prefixIcon: const Icon(CupertinoIcons.mail),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFFE5E5EA)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFFE5E5EA)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFF007AFF), width: 1.5),
                      ),
                      filled: true,
                      fillColor: const Color(0xFFF2F2F7),
                    ),
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'Chọn màu đại diện avatar:',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF3C3C43)),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 12,
                    children: AppState.memberPalette.map((color) {
                      final isSelected = selectedColor == color;
                      return GestureDetector(
                        onTap: () {
                          setModalState(() => selectedColor = color);
                        },
                        child: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: isSelected ? const Color(0xFF007AFF) : Colors.white,
                              width: isSelected ? 3 : 2,
                            ),
                            boxShadow: [
                              if (isSelected)
                                BoxShadow(
                                  color: color.withValues(alpha: 0.4),
                                  blurRadius: 8,
                                  offset: const Offset(0, 2),
                                ),
                            ],
                          ),
                          child: isSelected
                              ? const Icon(Icons.check, size: 20, color: Colors.white)
                              : null,
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton.icon(
                      onPressed: () async {
                        if (formKey.currentState?.validate() ?? false) {
                          final email = emailController.text.trim();
                          final error = await appState.sendInvitation(
                            name: nameController.text.trim(),
                            relation: selectedRelation,
                            email: email.isEmpty ? null : email,
                            color: selectedColor,
                          );
                          if (error != null) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('⚠️ $error'),
                                  backgroundColor: const Color(0xFFFF3B30),
                                  behavior: SnackBarBehavior.floating,
                                ),
                              );
                            }
                          } else {
                            if (context.mounted) {
                              Navigator.pop(bottomSheetContext);
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    '📨 Đã gửi lời mời tới "${nameController.text.trim()}". Đang chờ đối phương chấp thuận ủy quyền vị trí!',
                                  ),
                                  backgroundColor: const Color(0xFFFF9500),
                                  behavior: SnackBarBehavior.floating,
                                ),
                              );
                            }
                          }
                        }
                      },
                      icon: const Icon(CupertinoIcons.paperplane_fill, size: 18),
                      label: const Text(
                        'Gửi lời mời kết nối & chia sẻ',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF007AFF),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showInviteAndJoinDialog(BuildContext context, AppState appState) {
    final codeController = TextEditingController();
    final inviteeNameController = TextEditingController();
    bool isGenerating = false;
    bool isConnecting = false;

    showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Row(
            children: const [
              Icon(CupertinoIcons.qrcode, color: Color(0xFF007AFF)),
              SizedBox(width: 10),
              Text('Mã mời & Kết nối', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF2F2F7),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE5E5EA)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'MÃ MỜI GIA ĐÌNH CỦA BẠN:',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF8E8E93),
                          letterSpacing: 1.0,
                        ),
                      ),
                      const SizedBox(height: 6),
                      if (appState.myPairingCode != null) ...[
                        Center(
                          child: Text(
                            appState.myPairingCode!,
                            style: const TextStyle(
                              fontSize: 32,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 8,
                              color: Color(0xFF007AFF),
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Center(
                          child: Text(
                            'Gửi mã 6 số này cho người thân để kết nối',
                            style: TextStyle(fontSize: 11, color: Color(0xFF636366)),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Center(
                          child: TextButton.icon(
                            onPressed: isGenerating
                                ? null
                                : () async {
                                    setDialogState(() => isGenerating = true);
                                    await appState.generatePairingCode();
                                    if (ctx.mounted) {
                                      setDialogState(() => isGenerating = false);
                                    }
                                  },
                            icon: const Icon(CupertinoIcons.arrow_clockwise, size: 14),
                            label: const Text('Tạo mã khác', style: TextStyle(fontSize: 12, color: Color(0xFF007AFF))),
                          ),
                        ),
                      ] else ...[
                        const SizedBox(height: 8),
                        Center(
                          child: FilledButton.icon(
                            onPressed: isGenerating
                                ? null
                                : () async {
                                    setDialogState(() => isGenerating = true);
                                    await appState.generatePairingCode();
                                    if (ctx.mounted) {
                                      setDialogState(() => isGenerating = false);
                                    }
                                  },
                            icon: isGenerating
                                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                : const Icon(CupertinoIcons.add, size: 16),
                            label: const Text('Tạo mã mời của bạn'),
                            style: FilledButton.styleFrom(
                              backgroundColor: const Color(0xFF007AFF),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Center(
                          child: Text(
                            'Bấm nút để sinh mã mời ngẫu nhiên và lưu lên hệ thống',
                            style: TextStyle(fontSize: 11, color: Color(0xFF8E8E93)),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                const Divider(height: 1, color: Color(0xFFE5E5EA)),
                const SizedBox(height: 12),
                const Text(
                  'HOẶC NHẬP MÃ CỦA NGƯỜI KHÁC (1 CHIỀU):',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF007AFF),
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Kết nối ngay, không cần chấp thuận của đối phương.',
                  style: TextStyle(fontSize: 11, color: Color(0xFF8E8E93), height: 1.3),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: codeController,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  decoration: InputDecoration(
                    labelText: 'Mã mời 6 số',
                    hintText: 'Ví dụ: 789123',
                    prefixIcon: const Icon(CupertinoIcons.number),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    counterText: '',
                    filled: true,
                    fillColor: const Color(0xFFF2F2F7),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: inviteeNameController,
                  decoration: InputDecoration(
                    labelText: 'Tên người mời / người thân',
                    hintText: 'Ví dụ: Phạm Nguyên Vũ',
                    prefixIcon: const Icon(CupertinoIcons.person),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    filled: true,
                    fillColor: const Color(0xFFF2F2F7),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Đóng', style: TextStyle(color: Color(0xFF8E8E93))),
            ),
            ElevatedButton(
              onPressed: isConnecting
                  ? null
                  : () async {
                      final code = codeController.text.trim();
                      final name = inviteeNameController.text.trim();
                      if (code.length != 6) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Vui lòng nhập đúng 6 chữ số mã mời')),
                        );
                        return;
                      }

                      setDialogState(() => isConnecting = true);
                      final success = await appState.connectWithPairingCode(
                        code: code,
                        memberName: name.isNotEmpty ? name : null,
                      );

                      if (ctx.mounted) {
                        setDialogState(() => isConnecting = false);
                      }

                      if (!success) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('❌ Mã không hợp lệ hoặc đã hết hạn'),
                              backgroundColor: Color(0xFFFF3B30),
                            ),
                          );
                        }
                        return;
                      }

                      if (context.mounted) {
                        Navigator.of(dialogContext).pop();
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('✅ Đã kết nối thành công với "${name.isNotEmpty ? name : 'Mã $code'}"!'),
                            backgroundColor: const Color(0xFF34C759),
                          ),
                        );
                      }
                    },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF007AFF),
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: isConnecting
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Text('Kết nối ngay'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final appState = AppScope.read(context);

    return AnimatedBuilder(
      animation: appState,
      builder: (context, _) {
        final members = appState.familyMembers;
        final incoming = members.where((m) => m.isPendingIncoming).toList();
        final outgoing = members.where((m) => m.isPendingOutgoing).toList();
        final accepted = members.where((m) => m.isAccepted).toList();

        final myEmail = appState.userProfile?.email ?? appState.currentUserEmail ?? '';

        return Scaffold(
          backgroundColor: const Color(0xFFF8FAFC),
          body: Column(
            children: [
              // ---------- APPLE IOS FROSTED GLASS HEADER ----------
              _AppleContactsHeader(
                myEmail: myEmail,
                onAddMember: () => _showAddMemberDialog(context, appState),
                onPairingCode: () => _showInviteAndJoinDialog(context, appState),
              ),

              // ---------- CONTENT BODY ----------
              Expanded(
                child: RefreshIndicator(
                  onRefresh: () => appState.refreshSocialAndCircle(),
                  child: members.isEmpty
                      ? _buildEmptyState(context, appState)
                      : ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
                        children: [
                          // 0. Location Status Guard (Slim 36dp)
                          SlimLocationStatusBar(
                            enabled: appState.isMyLocationSharingEnabled,
                            onChanged: (val) => appState.setMyLocationSharing(val),
                          ),
                          if (!appState.isMyLocationSharingEnabled && appState.hasGuardianLock) ...[
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              decoration: BoxDecoration(
                                color: const Color(0xFFEFF6FF),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: const Color(0xFFBFDBFE)),
                              ),
                              child: const Row(
                                children: [
                                  Icon(Icons.lock_rounded, size: 16, color: Color(0xFF2563EB)),
                                  SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Bạn đang ẩn vị trí với Bạn bè, nhưng Phụ huynh giám hộ vẫn xem được vị trí của bạn.',
                                      style: TextStyle(fontSize: 12, color: Color(0xFF1E40AF)),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          const SizedBox(height: 14),

                          // 0.5. Pending Guardian Requests (Phụ huynh gửi yêu cầu khóa giám hộ)
                          if (appState.pendingGuardianRequests.isNotEmpty) ...[
                            _buildSectionHeader(
                              icon: CupertinoIcons.lock_shield_fill,
                              iconColor: const Color(0xFF007AFF),
                              title: 'YÊU CẦU GIÁM HỘ PHỤ HUYNH (${appState.pendingGuardianRequests.length})',
                            ),
                            const SizedBox(height: 6),
                            ...appState.pendingGuardianRequests.map(
                              (parent) => Container(
                                margin: const EdgeInsets.symmetric(vertical: 4),
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(color: const Color(0xFF93C5FD)),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${parent.displayName} muốn bật quyền Phụ huynh giám hộ',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 14.5,
                                        color: Color(0xFF1C1C1E),
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    const Text(
                                      'Khi đồng ý, Phụ huynh sẽ luôn xem được vị trí và thiết lập vùng an toàn (Nhà, Trường học) cho bạn; bạn sẽ không thể tự tắt chia sẻ vị trí với Phụ huynh.',
                                      style: TextStyle(fontSize: 12, color: Color(0xFF475569)),
                                    ),
                                    const SizedBox(height: 10),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: OutlinedButton(
                                            onPressed: () =>
                                                appState.respondGuardianRequest(parent.id, false),
                                            child: const Text('Từ chối'),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: FilledButton.icon(
                                            icon: const Icon(Icons.verified_user_rounded, size: 16),
                                            label: const Text('Chấp nhận giám hộ'),
                                            style: FilledButton.styleFrom(
                                              backgroundColor: const Color(0xFF007AFF),
                                            ),
                                            onPressed: () =>
                                                appState.respondGuardianRequest(parent.id, true),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),
                          ],

                          // 1. Incoming Invitations
                          if (incoming.isNotEmpty) ...[
                            _buildSectionHeader(
                              icon: CupertinoIcons.mail_solid,
                              iconColor: const Color(0xFFFF9500),
                              title: 'LỜI MỜI CHỜ BẠN ĐỒNG Ý (${incoming.length})',
                            ),
                            const SizedBox(height: 6),
                            ...incoming.map((req) => _buildIncomingCard(req, appState)),
                            const SizedBox(height: 16),
                          ],

                          // 2. Outgoing Invitations
                          if (outgoing.isNotEmpty) ...[
                            _buildSectionHeader(
                              icon: CupertinoIcons.hourglass,
                              iconColor: const Color(0xFFFF9500),
                              title: 'LỜI MỜI ĐÃ GỬI (${outgoing.length})',
                            ),
                            const SizedBox(height: 6),
                            ...outgoing.map((out) => _buildOutgoingCard(out, appState)),
                            const SizedBox(height: 16),
                          ],

                          // 3. Connected Members (MemberZenlyCard)
                          if (accepted.isNotEmpty) ...[
                            _buildSectionHeader(
                              icon: CupertinoIcons.checkmark_shield_fill,
                              iconColor: const Color(0xFF34C759),
                              title: 'ĐÃ KẾT NỐI (${accepted.length})',
                            ),
                            const SizedBox(height: 6),
                            ...accepted.map(
                              (member) => MemberZenlyCard(
                                member: member,
                                geofences: appState.geofences,
                                onCall: () => _startQuickCall(context, appState, member),
                                onChat: () {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => FamilyChatScreen(
                                        memberName: member.displayName,
                                        peerEmail: member.email,
                                        memberId: member.id,
                                        peerPhotoUrl: member.photoUrl,
                                      ),
                                    ),
                                  );
                                },
                                onLocate: () {
                                  if (member.location != null && member.isSharing) {
                                    appState.focusLocation(member.location!, memberId: member.id, isolateMember: true);
                                  } else {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          !member.isSharing
                                              ? '${member.displayName} đang tạm dừng chia sẻ vị trí'
                                              : '${member.displayName} chưa có dữ liệu vị trí',
                                        ),
                                      ),
                                    );
                                  }
                                },
                                onMenu: () {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => MemberDetailScreen(member: member),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ],
                        ],
                      ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSectionHeader({
    required IconData icon,
    required Color iconColor,
    required String title,
  }) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 4),
      child: Row(
        children: [
          Icon(icon, size: 14, color: iconColor),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.5,
                color: iconColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildIncomingCard(FamilyMemberItem req, AppState appState) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE5E5EA)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x08000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 22,
                backgroundColor: req.avatarColor,
                foregroundColor: Colors.white,
                backgroundImage: (req.photoUrl != null && req.photoUrl!.isNotEmpty)
                    ? NetworkImage(req.photoUrl!)
                    : null,
                child: (req.photoUrl != null && req.photoUrl!.isNotEmpty)
                    ? null
                    : Text(req.initial, style: const TextStyle(fontWeight: FontWeight.bold)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      req.name,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                        color: Color(0xFF1C1C1E),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${req.relation} • Yêu cầu chia sẻ vị trí 2 chiều',
                      style: const TextStyle(color: Color(0xFF8E8E93), fontSize: 12.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => appState.rejectInvitation(req.id),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFFF3B30),
                    side: const BorderSide(color: Color(0xFFFF3B30), width: 1),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                  child: const Text('Từ chối', style: TextStyle(fontWeight: FontWeight.w600)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => appState.acceptInvitation(req.id),
                  icon: const Icon(CupertinoIcons.checkmark_alt, size: 16),
                  label: const Text(
                    'Đồng ý chia sẻ',
                    style: TextStyle(fontWeight: FontWeight.w600),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF34C759),
                    elevation: 0,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildOutgoingCard(FamilyMemberItem out, AppState appState) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE5E5EA)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x08000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 22,
                backgroundColor: out.avatarColor.withValues(alpha: 0.6),
                foregroundColor: Colors.white,
                backgroundImage: (out.photoUrl != null && out.photoUrl!.isNotEmpty)
                    ? NetworkImage(out.photoUrl!)
                    : null,
                child: (out.photoUrl != null && out.photoUrl!.isNotEmpty)
                    ? null
                    : Text(out.initial, style: const TextStyle(fontWeight: FontWeight.bold)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      out.name,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                        color: Color(0xFF1C1C1E),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${out.relation} • ⏳ Vị trí đang bị ẩn (chờ chấp nhận)',
                      style: const TextStyle(
                        color: Color(0xFFFF9500),
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(CupertinoIcons.xmark_circle_fill, color: Color(0xFFC7C7CC), size: 22),
                tooltip: 'Thu hồi lời mời',
                onPressed: () => appState.removeFamilyMember(out.id),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFF2F2F7),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                const Icon(CupertinoIcons.info_circle, size: 15, color: Color(0xFF8E8E93)),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Vị trí sẽ hiển thị sau khi đối phương bấm đồng ý • bảo vệ quyền riêng tư 2 chiều.',
                    style: TextStyle(fontSize: 11.5, color: Color(0xFF636366)),
                  ),
                ),
                if (kDebugMode)
                  TextButton.icon(
                    onPressed: () => appState.simulatePeerApproval(out.id),
                    icon: const Icon(CupertinoIcons.checkmark_circle, size: 14, color: Color(0xFF34C759)),
                    label: const Text(
                      'Mô phỏng',
                      style: TextStyle(fontSize: 11.5, color: Color(0xFF34C759), fontWeight: FontWeight.bold),
                    ),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context, AppState appState) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: (constraints.maxHeight - 48).clamp(0.0, double.infinity),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
            Container(
              padding: const EdgeInsets.all(24),
              decoration: const BoxDecoration(
                color: Color(0xFFE5E5EA),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                CupertinoIcons.person_3_fill,
                size: 64,
                color: Color(0xFF8E8E93),
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'Chưa có thành viên gia đình',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                letterSpacing: -0.4,
                color: Color(0xFF1C1C1E),
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            const Text(
              'Gửi lời mời kết nối tới người thân. Vị trí của hai bên chỉ được hiển thị sau khi đối phương bấm Chấp nhận trên điện thoại của họ (bảo vệ quyền riêng tư PII).',
              style: TextStyle(
                fontSize: 13.5,
                color: Color(0xFF8E8E93),
                height: 1.4,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton.icon(
                onPressed: () => _showAddMemberDialog(context, appState),
                icon: const Icon(CupertinoIcons.person_badge_plus, size: 18),
                label: const Text(
                  'Gửi lời mời kết nối',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF007AFF),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: OutlinedButton.icon(
                onPressed: () => _showInviteAndJoinDialog(context, appState),
                icon: const Icon(CupertinoIcons.qrcode, size: 18),
                label: const Text(
                  'Nhập mã mời kết nối',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF007AFF),
                  side: const BorderSide(color: Color(0xFF007AFF)),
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
}

/// Header phong cách Apple iOS Native kính mờ (Frosted Glass) với Large Title & Apple ID badge.
class _AppleContactsHeader extends StatelessWidget {
  const _AppleContactsHeader({
    required this.myEmail,
    required this.onAddMember,
    required this.onPairingCode,
  });

  final String myEmail;
  final VoidCallback onAddMember;
  final VoidCallback onPairingCode;

  @override
  Widget build(BuildContext context) {
    return ClipRect(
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
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Row 1: Apple ID Subtitle Badge & Navigation Action Buttons
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      // Apple ID badge / Subtitle
                      if (myEmail.isNotEmpty)
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: const Color(0xFFE5E5EA).withValues(alpha: 0.8),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  CupertinoIcons.person_crop_circle_fill,
                                  size: 14,
                                  color: Color(0xFF8E8E93),
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    myEmail,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                      color: Color(0xFF3A3A3C),
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: const BoxDecoration(
                                    color: Color(0xFF34C759),
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      else
                        const SizedBox.shrink(),

                      const SizedBox(width: 8),

                      // Top Navigation Action Buttons (+ and QR) — chừa khoảng 44dp bên phải cho nút Thông báo
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _AppleNavActionButton(
                            icon: CupertinoIcons.person_badge_plus,
                            tooltip: 'Gửi lời mời kết nối',
                            onPressed: onAddMember,
                          ),
                          const SizedBox(width: 8),
                          _AppleNavActionButton(
                            icon: CupertinoIcons.qrcode,
                            tooltip: 'Mã mời kết nối',
                            onPressed: onPairingCode,
                          ),
                          const SizedBox(width: 44),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  // Row 2: Apple iOS Large Title ("Danh bạ" 32pt bold)
                  const Text(
                    'Danh bạ',
                    style: TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.6,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Nút điều hướng bo tròn chuẩn iOS Action Button với nền kính mờ nhẹ
class _AppleNavActionButton extends StatelessWidget {
  const _AppleNavActionButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: const Color(0x14007AFF),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          customBorder: const CircleBorder(),
          child: Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            child: Icon(
              icon,
              size: 20,
              color: const Color(0xFF007AFF),
            ),
          ),
        ),
      ),
    );
  }
}
