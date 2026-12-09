## Context
Ứng dụng SOS Safe Family (Flutter/Dart). Bổ sung lockout PIN chống vét cạn, ngăn ghi đè backup khóa ngoài ý muốn, integrity metadata, riêng tư thông báo, dọn ảnh cache và lint/test bảo mật; giữ tương thích với schema và test hiện có.

## Task
Implement only secure storage and PIN lockout hardening, then run focused tests. Add `IOSOptions` using first-unlock accessibility; deprecate plaintext `savePin`/`getPin`; add resilient failed-attempt and lockout timestamp APIs. In `BiometricService`, enforce 5 failures then 15-minute lockout, expose remaining seconds/status and throw `PinLockoutException` when verifying during active lockout; use constant-time hash comparison and clear counters after a correct PIN. Preserve existing hash format and session TTL. Add deterministic tests using in-memory storage overrides (avoid platform-native calls).

## Files cần chạm
- Sửa: `lib/data/services/secure_storage_service.dart`
- Sửa: `lib/data/services/biometric_service.dart`
- Tạo: `test/biometric_rate_limit_test.dart`

## Tiêu chí pass (bắt buộc)
1. `flutter test test/biometric_rate_limit_test.dart test/biometric_service_test.dart test/biometric_pin_fallback_test.dart`
2. Test couvre 5 lần sai, khóa từ chối PIN đúng, remaining seconds > 0, PIN đúng xóa attempts/lockout; không phụ thuộc thời gian chờ thật (dùng setter/clock injection phù hợp).
3. Không đổi schema key hiện tại, không thêm dependency, không đổi file ngoài danh sách.

## Giới hạn
- Không refactor ngoài luồng PIN.
- Không lưu plaintext PIN mới; API cũ chỉ deprecate, không xóa để giữ API compatibility.
- Báo cáo file thay đổi và test/analyze result; nếu test thất bại, nêu lỗi nguyên văn và dừng sau tối đa hai vòng sửa.