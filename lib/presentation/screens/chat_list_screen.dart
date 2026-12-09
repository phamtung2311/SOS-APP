import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/presentation/screens/family_chat_screen.dart';
import 'package:sos_safe_family/presentation/screens/member_detail_screen.dart';
import 'package:sos_safe_family/presentation/widgets/member_zenly_card.dart';

/// Danh sách hội thoại gia đình theo phong cách Apple iOS Native / Tối giản tinh tế.
/// Dữ liệu thành viên lấy trực tiếp từ AppState; không tạo dữ liệu giả.
class ChatListScreen extends StatelessWidget {
  const ChatListScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final members = state.familyMembers.where((m) => m.isAccepted).toList();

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
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Tin nhắn gia đình',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF1D1D1F),
                          letterSpacing: -0.5,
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
      body: members.isEmpty
          ? const _EmptyChats()
          : ListView.builder(
              padding: const EdgeInsets.only(bottom: 96),
              itemCount: members.length,
              itemBuilder: (context, index) {
                final member = members[index];
                return MemberZenlyCard(
                  member: member,
                  onChat: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => FamilyChatScreen(
                        memberName: member.displayName,
                        memberId: member.id,
                        peerEmail: member.email,
                        peerPhotoUrl: member.photoUrl,
                      ),
                    ),
                  ),
                  onMenu: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => MemberDetailScreen(member: member),
                    ),
                  ),
                  onCall: () {
                    // Call logic if needed
                  },
                  onLocate: () {
                    if (member.location != null && member.isSharing) {
                      state.focusLocation(member.location!, memberId: member.id, isolateMember: true);
                    }
                  },
                  geofences: state.geofences,
                );
              },
            ),
    );
  }
}

class _EmptyChats extends StatelessWidget {
  const _EmptyChats();

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 80,
            height: 80,
            decoration: BoxDecoration(
              color: const Color(0xFF007AFF).withValues(alpha: 0.08),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: const Icon(
              CupertinoIcons.chat_bubble_2_fill,
              size: 40,
              color: Color(0xFF007AFF),
            ),
          ),
          const SizedBox(height: 20),
          const Text(
            'Chưa có cuộc trò chuyện',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: Color(0xFF1D1D1F),
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Thêm thành viên vào vòng tròn gia đình để bắt đầu chat E2EE bảo mật.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              color: Color(0xFF64748B),
              height: 1.4,
            ),
          ),
        ],
      ),
    ),
  );
}
