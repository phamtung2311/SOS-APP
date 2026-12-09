import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';

/// Dialog đặt / đổi / xóa biệt danh (tên gợi nhớ) cho một thành viên.
///
/// Biệt danh chỉ lưu cục bộ trên máy của người dùng thông qua
/// [AppState.setMemberNickname] (SharedPreferences, key `member_nickname_<id>`)
/// nên người khác trong vòng tròn không nhìn thấy.
///
/// Sử dụng StatefulWidget để quản lý vòng đời của [TextEditingController],
/// đảm bảo controller chỉ bị hủy khi widget dialog đã hoàn toàn unmount khỏi
/// cây widget (tránh lỗi disposed during pop animation).
Future<void> showNicknameDialog(
  BuildContext context,
  AppState appState,
  String memberId, {
  required String originalName,
  String? initialNickname,
  String? relation,
}) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => _NicknameDialogWidget(
      appState: appState,
      memberId: memberId,
      originalName: originalName,
      initialNickname: initialNickname,
      relation: relation,
    ),
  );
}

class _NicknameDialogWidget extends StatefulWidget {
  final AppState appState;
  final String memberId;
  final String originalName;
  final String? initialNickname;
  final String? relation;

  const _NicknameDialogWidget({
    required this.appState,
    required this.memberId,
    required this.originalName,
    this.initialNickname,
    this.relation,
  });

  @override
  State<_NicknameDialogWidget> createState() => _NicknameDialogWidgetState();
}

class _NicknameDialogWidgetState extends State<_NicknameDialogWidget> {
  late final TextEditingController _controller;
  late final bool _hasNickname;

  @override
  void initState() {
    super.initState();
    _hasNickname = widget.initialNickname != null &&
        widget.initialNickname!.trim().isNotEmpty;
    _controller = TextEditingController(
      text: (widget.initialNickname ?? '').trim(),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Row(
        children: [
          Icon(
            _hasNickname ? Icons.edit_outlined : Icons.badge_outlined,
            color: const Color(0xFF1E88E5),
            size: 22,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _hasNickname ? 'Đổi biệt danh' : 'Đặt biệt danh',
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 16,
                color: Color(0xFF18191F),
              ),
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.relation != null && widget.relation!.trim().isNotEmpty
                ? 'Tên gốc: ${widget.originalName} • ${widget.relation}'
                : 'Tên gốc: ${widget.originalName}',
            style: const TextStyle(fontSize: 12, color: Color(0xFF757575)),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _controller,
            autofocus: true,
            maxLength: 32,
            decoration: const InputDecoration(
              labelText: 'Biệt danh / tên gợi nhớ (chỉ bạn nhìn thấy)',
              hintText: 'Ví dụ: Anh Tu, Ba, Bạn thân...',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Hủy', style: TextStyle(color: Color(0xFF757575))),
        ),
        if (_hasNickname)
          TextButton(
            onPressed: () {
              final id = widget.memberId;
              final state = widget.appState;
              Navigator.of(context).pop();
              state.clearMemberNickname(id);
            },
            child: const Text(
              'Xóa biệt danh',
              style: TextStyle(color: Color(0xFFE53935)),
            ),
          ),
        TextButton(
          onPressed: () {
            final text = _controller.text.trim();
            final id = widget.memberId;
            final state = widget.appState;
            Navigator.of(context).pop();
            if (text.isNotEmpty) {
              state.setMemberNickname(id, text);
            }
          },
          child: const Text(
            'Lưu',
            style: TextStyle(
              color: Color(0xFF1E88E5),
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

/// Tiện ích cho UI có sẵn một [FamilyMemberItem].
Future<void> showMemberNicknameDialog(
  BuildContext context,
  AppState appState,
  FamilyMemberItem member,
) {
  return showNicknameDialog(
    context,
    appState,
    member.id,
    originalName: member.name,
    initialNickname:
        (member.nickname != null && member.nickname!.trim().isNotEmpty)
            ? member.nickname!.trim()
            : null,
    relation: member.relation,
  );
}
