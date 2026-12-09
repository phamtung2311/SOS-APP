# Báo Cáo Công Việc: Đồng Bộ Ảnh Đại Diện Gmail Cho Người Nhắn Tin & Thành Viên Gia Đình

- **Thời gian thực hiện:** 11/11/2026
- **Người thực hiện:** Antigravity AI
- **Mục tiêu:** Hiển thị ảnh đại diện Google/Gmail (`photoUrl`) thay cho avatar mặc định (chữ cái đầu) trong danh sách thành viên Vòng tròn gia đình và trong khung chat tin nhắn bảo mật E2EE.

---

### 1. Tóm tắt kết quả
- **`ChatMessage` (`lib/data/models/chat_message.dart`):**
  - Bổ sung trường `senderPhotoUrl` để lưu trữ URL ảnh đại diện Google/Gmail của người gửi.
  - Cập nhật `toFirestoreMap()`, `serializeForFirestore()`, và `copyWith()`.
- **`FamilyMemberItem` & `AppState` (`lib/core/app_state.dart`):**
  - Thêm trường `photoUrl` vào `FamilyMemberItem`.
  - Bổ sung `_lookupUserByUid()` và `_lookupPhotoUrl()` có bộ nhớ đệm `_userPhotoCache` để tự động tra cứu ảnh đại diện từ Firestore `users/{uid}`.
  - Tự động đồng bộ `photoUrl` khi nhận/xử lý lời mời gia đình (`_upsertInvitationMember`), chuẩn hóa UID (`_normalizeExistingMemberIds`), và quét cập nhật định kỳ (`resolveMembersPhotoUrls`).
- **`FamilyChatScreen` (`lib/presentation/screens/family_chat_screen.dart`):**
  - Nhận `peerPhotoUrl` và tự động cập nhật từ Firestore `users/{peerUid}`.
  - AppBar hiển thị `CircleAvatar` với `NetworkImage(_peerPhotoUrl)` (kèm fallback chữ cái đầu và xử lý lỗi mạng).
  - Tin nhắn nhận (`!isMine`) trong `_MessageBubble` hiển thị avatar tròn chứa ảnh đại diện Gmail của người gửi bên cạnh khung tin nhắn.
- **`MainScreen` (`lib/main.dart`):**
  - Cập nhật danh sách thẻ thành viên Đã kết nối, Lời mời đến/đi, chi tiết thành viên và ghim bản đồ hiển thị ảnh đại diện Google (`photoUrl`).
  - Truyền `peerPhotoUrl: member.photoUrl` khi mở `FamilyChatScreen`.

---

### 2. Lệnh thực thi chính & Mã thoát
- `flutter analyze`: Exit code 0 (No issues found).
- `flutter test`: Exit code 0 (155/155 tests passed 100%).
- `flutter build apk --debug`: Exit code 0 (Built debug APK).
- `adb install -r`: Cài đặt thành công lên cả 2 máy ảo `emulator-5554` và `emulator-5556`.

---

### 3. Trạng thái & Nghiệm thu
- **Trạng thái:** Hoàn thành 100%. Ảnh đại diện Google/Gmail của người nhắn tin đã hiển thị đồng bộ trên cả 2 máy ảo.
