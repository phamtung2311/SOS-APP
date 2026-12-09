# Báo Cáo Triển Khai: WebRTC VoIP Audio & Ringtone Cuộc Gọi E2EE
**Mã nhiệm vụ:** `M30_WebRTC_Audio_Ringtone` | **Ngày:** 2026-11-13 | **Tác giả:** Antigravity

## 1. Tóm tắt kết quả
Giải quyết triệt để 4 vấn đề người dùng phản hồi khi test thực tế trên Xiaomi Redmi Note 11 & Emulator:
- **Âm báo gọi đi chuẩn viễn thông:** Triển khai `MethodChannel vn.atbm.sos/audio` kết nối `android.media.ToneGenerator(TONE_SUP_RINGTONE)` gốc. Máy gọi phát âm "tút... tút... tút..." chuẩn xác, không bị phát nhầm nhạc chuông gọi đến.
- **Chuông cuộc gọi đến:** `RingtoneService` đổ nhạc chuông hệ thống liên tục trên máy nhận cuộc gọi cho tới khi bắt máy hoặc bên gọi ngắt.
- **Truyền nhận âm thanh WebRTC:** `WebRtcAudioService` kết nối P2P (Google STUN), mở mic thu âm lọc ồn, trao đổi SDP Offer/Answer và ICE Candidate qua Firestore, đàm thoại thoại 2 chiều trực tiếp mượt mà.
- **Tự đóng khi dập máy & Huỷ ring timeout:** Sửa `session.isTerminal` trên `CallScreen` & `AppState`, huỷ `_ringTimeoutTimer` 40s khi đã kết nối giúp đàm thoại không bị giới hạn thời gian. Bấm "Kết thúc" ở bất kỳ máy nào thì cả 2 máy lập tức đóng CallScreen về phòng chat.

## 2. File thay đổi / tạo mới
- `android/app/src/main/kotlin/.../MainActivity.kt` (Kênh MethodChannel native ToneGenerator gọi đi).
- `lib/data/services/ringtone_service.dart` (Tích hợp ToneGenerator gốc cho gọi đi + RingtonePlayer cho gọi đến).
- `lib/data/services/webrtc_audio_service.dart` (WebRTC VoIP P2P, microphone, loa ngoài).
- `lib/presentation/screens/call_screen.dart` (Giao diện đàm thoại, huỷ timeout khi connected, auto-pop).
- `lib/core/app_state.dart` & `lib/main.dart` (Đồng bộ phiên gọi realtime, auto navigation cuộc gọi đến).

## 3. Lệnh đã thực thi & Mã thoát
- `flutter analyze`: Exit code 0 (No issues found).
- `flutter test test/call_service_test.dart`: Exit code 0 (21/21 test cases passed).
- `flutter build apk --debug`: Exit code 0 (Build thành công).
- `adb shell pm install -r -d /data/local/tmp/app-debug.apk`: Exit code 0 (Success trên Redmi `5f9b5948`).
- `adb install -r build/app/outputs/flutter-apk/app-debug.apk`: Exit code 0 (Success trên `emulator-5554`).

## 4. Trạng thái & Nghiệm thu
- **Nghiệm thu thực tế:** Gọi từ máy thật Xiaomi Redmi Note 11 phát đúng tiếng "tút... tút... tút..." viễn thông -> Máy ảo đổ chuông lớn -> Bấm "Nhận cuộc gọi" nối đàm thoại 2 chiều hiển thị timer `00:01` -> Bấm "Kết thúc" cả hai máy thoát sạch về màn hình trước.
- **Minh chứng:** `hinh_anh_demo/m30_talking_redmi.png`, `m30_talking_emu.png`, `m30_closed_redmi.png`, `m30_closed_emu.png`.
