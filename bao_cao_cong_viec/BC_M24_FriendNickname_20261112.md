# BC_M24 — Tính năng Đặt Biệt Danh / Tên gợi nhớ cho bạn bè (Friend Nickname)

**Ngày:** 2026-11-12 · **Dự án:** `sos_safe_family` (Flutter) · **Mã:** M24

## 1. Tóm tắt kết quả

### File đã sửa
- `lib/core/app_state.dart` — `FamilyMemberItem` thêm `nickname` + getter `displayName`/`hasNickname`, `copyWith(nickname/clearNickname)`; API lưu bền vững qua SharedPreferences (`loadMemberNicknames`, `setMemberNickname`, `clearMemberNickname`, `getMemberNickname`, `findMemberById`) với key `member_nickname_<memberId>`; bộ nhớ đệm `_nicknameCache` giữ biệt danh khi thành viên được sync lại; thông báo tin nhắn ưu tiên biệt danh.
- `lib/main.dart` — bottom sheet thành viên: `displayName` + `(Tên thật: ...)` + nút `Icons.edit_outlined`; card "Vòng tròn": `displayName` + nút badge đặt biệt danh; marker "Bản đồ": ghim nhãn `displayName`; truyền `displayName` sang `FamilyChatScreen`; `_InfoRow` hỗ trợ `suffix`.
- `lib/presentation/screens/family_chat_screen.dart` — AppBar hiển thị `displayName` (biệt danh) + `(Tên thật: ...)`, chạm tên để mở nhanh dialog đổi biệt danh ngay trong phòng chat; avatar & typing indicator dùng tên ưu tiên.

### File đã tạo mới
- `lib/presentation/widgets/nickname_dialog.dart` — dialog dùng chung: Đặt/Đổi/Xóa biệt danh (nút Hủy · Xóa biệt danh · Lưu), pre-fill giá trị hiện tại.
- `test/nickname_test.dart` — 11 test case: `displayName`, `copyWith`, lưu/xóa/nạp biệt danh qua SharedPreferences mock.

### File cấu hình
- `pubspec.yaml` / `pubspec.lock` — `shared_preferences: ^2.5.6` chuyển từ transitive thành dependency trực tiếp.

## 2. Lệnh terminal chính đã chạy

| Lệnh | Exit code | Kết quả |
|---|---|---|
| `flutter pub get` | 0 | shared_preferences: transitive → direct dependency |
| `flutter analyze` | 0 | **No issues found!** (0 lỗi, 0 cảnh báo) |
| `flutter test` | 0 | **All tests passed — 181/181** (gồm 11 test mới) |

## 3. Trạng thái nghiệm thu

- [x] Model có `nickname` + `displayName` (fallback về `name` khi nickname null/rỗng)
- [x] Lưu bền vững `SharedPreferences` key `member_nickname_<memberId>`, tự nạp khi khởi động app
- [x] UI đặt/đổi/xóa biệt danh tại bottom sheet, card "Vòng tròn" và AppBar phòng Chat
- [x] `displayName` áp dụng cho: Vòng tròn, ghim trên Bản đồ, AppBar + tin nhắn Chat, thông báo tin nhắn
- [x] Biệt danh chỉ cục bộ: không ghi đè tên gốc, không đồng bộ Firestore (đối phương không thấy)
- [x] `flutter analyze` 0 issue · `flutter test` 181/181 pass

**Kết luận: Đạt — nghiệm thu hoàn tất, sẵn sàng build & phát hành.**
