# BC_M29 — Hệ thống Gọi thoại E2EE & Call Screen Realtime

**Ngày:** 2026-11-12 · **Dự án:** `sos_safe_family` (Flutter) · **Mã:** M29

## 1. Tóm tắt kết quả

### File đã tạo mới
- `lib/data/models/call_session.dart` — Model cuộc gọi: enum `CallStatus {ringing, connected, ended, rejected, busy}`, enum `CallType {voice, video}`, đủ 12 thuộc tính yêu cầu (`isEncrypted` mặc định `true`), `toMap()` / `fromFirestore(DocumentSnapshot)` (enum lưu dạng string, fallback an toàn khi dữ liệu lỗi), `copyWith()`, `connectedSeconds` / `connectedFormatted` (mm:ss).
- `lib/data/services/call_service.dart` — `CallService` signaling siêu nhẹ trên Firestore `calls/{callId}`: `startCall()` (→`ringing`), `acceptCall()` (→`connected` + ghi `connectedAt`), `rejectCall()` (→`rejected`), `endCall()` (→`ended`), `markBusy()` (→`busy`), `listenCallSession(callId)`, `listenIncomingCalls(myUid)`, `listenOutgoingCalls(myUid)`, `getCall()`, `deleteCall()`.
- `lib/presentation/screens/call_screen.dart` — `CallScreen` nền tối phẳng `#0F172A` (không shader/blur): Outgoing (avatar 110dp + sóng âm `AnimatedContainer`, nhãn "Đang đổ chuông...", huy hiệu "🔒 Cuộc gọi mã hóa E2EE", nút đỏ Hủy) · Incoming (2 nút tròn lớn Nhận xanh lá `#10B981` / Từ chối đỏ `#E53935`) · Connected (bộ đếm realtime `mm:ss`, 3 nút Mute / Loa ngoài / Kết thúc). Tự đóng khi bên kia dập máy.
- `lib/presentation/widgets/incoming_call_banner.dart` — Banner cuộc gọi đến nổi trên MainScreen.
- `test/call_service_test.dart` — 21 test case (Model, vòng đời, realtime signaling, AppState).

### File đã chỉnh sửa
- `lib/core/app_state.dart` — Tích hợp `CallService`; biến `activeCallSession` + `incomingCalls`; `startVoiceCall()`, `acceptActiveCall()`, `rejectActiveCall()`, `endActiveCall()`, `adoptIncomingCall()`, `startIncomingCallListener()` / `stopIncomingCallListener()`; huỷ listener trong `dispose()`.
- `lib/presentation/screens/family_chat_screen.dart` — Nút gọi `Icons.phone_rounded` màu `#2563EB` trên AppBar (key `callButtonKey`), mở `CallScreen`.
- `lib/presentation/widgets/member_action_sheet.dart` — Thêm mục "Gọi điện thoại bảo mật" (icon phone, xanh lá).
- `lib/main.dart` — `MainScreen` hiển thị `IncomingCallBanner` + điều hướng mở `CallScreen`.
- `pubspec.yaml` — `fake_cloud_firestore ^4.5.0` **chỉ trong `dev_dependencies`** (không đóng gói APK).

## 2. Lệnh terminal & exit code

`flutter analyze` (exit 0, No issues) · `flutter test test/call_service_test.dart` (exit 0, 21/21) · `flutter test` (exit 0, **224/224 All tests passed!** = 203 cũ + 21 M29) · `flutter pub get` (exit 0, thêm `fake_cloud_firestore` dev-only)

## 3. Trạng thái & Nghiệm thu

- [x] Model đủ enum/thuộc tính/toMap/fromFirestore — không SDK media nào được thêm
- [x] CallService đủ 5 hàm vòng đời + 2 hàm listen realtime trên `calls/{callId}`
- [x] AppState quản lý `activeCallSession`, tự dọn khi bên kia dập máy
- [x] Call Screen đủ 3 trạng thái (Outgoing / Incoming / Connected) đúng đặc tả màu & nhãn
- [x] Nút gọi trên AppBar chat (`#2563EB`) + mục "Gọi điện thoại bảo mật" trong Action Sheet
- [x] Tiết kiệm pin/RAM: nền phẳng, `Transform.scale` thay shader, `Timer.periodic` 1s, 1 listener Firestore, `fake_cloud_firestore` chỉ ở dev_dependencies
- [x] analyze 0 issue · test 224/224 pass (không regression 203 test cũ)

**Kết luận: Đạt — nghiệm thu hoàn tất.**
