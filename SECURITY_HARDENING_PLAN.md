## Context
Người dùng yêu cầu triển khai prompt gia cố bảo mật cho ứng dụng Flutter SOS Safe Family. Phạm vi gồm PIN lockout, xác nhận ghi đè key backup, kiểm tra toàn vẹn phong bì SOS, quyền riêng tư thông báo, xóa ảnh cache, linter và hai bộ test bảo mật. Tính tương thích với API, schema backup/payload, và test hiện hành phải được giữ.

Lưu ý quy tắc dự án [CLAUDE.md](05%20-%20M%C3%A3%20ngu%E1%BB%93n%20%E1%BB%A9ng%20d%E1%BB%A5ng%20SOS/CLAUDE.md): Claude thực hiện kiến trúc/review, Antigravity thực thi code. Do đó kế hoạch triển khai sẽ được chuyển thành prompt thực thi có phạm vi rõ, không tự sửa mã trong vai trò này.

## Recommended approach
1. Giữ nguyên các key lưu trữ/schema cũ; bổ sung iOS Keychain options và API đếm PIN/lockout, deprecate API lưu PIN thô. Trong `BiometricService`, thêm lockout 5 lần/15 phút, so sánh constant-time, và duy trì semantics hiện có của `verifyPin`/session TTL nơi tương thích.
2. Trong backup service/app state, thêm `overwriteExisting: false` cùng exception xung đột riêng; đảm bảo thao tác kiểm tra/ghi an toàn nhất có thể với Firestore hiện tại, không làm đổi định dạng v1/v2. Xem xét lưu rate-limit history bền vững chỉ nếu phù hợp với storage pattern và test hiện có.
3. Tăng cường payload envelope mà vẫn đọc được payload cũ: serialize digest mới, parse các tên trường cũ/mới, và xác minh digest tại điểm nhận phù hợp. Digest không phải MAC bí mật; chỉ coi nó là phát hiện sửa đổi không chủ đích/trường hợp payload không được bảo vệ, không tuyên bố chống được attacker có thể tính lại digest. Kiểm tra riêng luồng location metadata để xác định biện pháp khả thi.
4. Đặt notification visibility private, hỗ trợ mask preview không phá call sites; dọn ảnh tạm trong `finally` sau khi đọc/mã hóa/gửi, tránh xóa trước khi bytes được dùng và xử lý lỗi xóa an toàn.
5. Bật các lint được yêu cầu, chạy analyzer và chỉ sửa các cảnh báo phát sinh trong phạm vi; thêm test lockout và fuzzing có seed/dữ liệu giả ổn định, khẳng định lỗi được xử lý an toàn và không dựa vào nền tảng native không có trong test.
6. Thực hiện theo các bước: baseline có mục tiêu, triển khai từng nhóm, chạy test liên quan sau mỗi nhóm, sau cùng full test và analyze; dừng sau tối đa hai vòng xử lý lỗi theo hướng dẫn dự án.

## Files
- Sửa các mục trong prompt: `lib/data/services/secure_storage_service.dart`, `biometric_service.dart`, `key_backup_service.dart`, `notification_service.dart`, `lib/core/app_state.dart`, `lib/data/models/encrypted_sos_payload.dart`, `lib/data/services/location_share_service.dart`, `lib/presentation/screens/family_chat_screen.dart`, `analysis_options.yaml`.
- Tạo `test/biometric_rate_limit_test.dart` và `test/security_fuzzing_test.dart`.
- Tham chiếu các test hiện tại: `test/biometric_service_test.dart`, `test/biometric_pin_fallback_test.dart`, `test/key_backup_service_test.dart`, `test/security_attack_suite_test.dart`, cùng các test SOS/chat liên quan.

## Verification
- Baseline: chạy các test/analyzer được nêu trong prompt để phân biệt lỗi tồn tại sẵn.
- Sau mỗi phần: chạy test tương ứng đã liệt kê trong prompt.
- Kết thúc: `flutter test` toàn bộ và `dart analyze`; báo cáo kết quả thực tế, bao gồm mọi baseline failure hoặc thiếu môi trường, không khẳng định đạt tiêu chí nếu chưa kiểm chứng.