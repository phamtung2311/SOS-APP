# Báo Cáo Công Việc: M8 - Google Sign-In & Tự Động Sinh Khóa X25519 Keystore

- **Thời gian hoàn thành:** 07/11/2026
- **Nhiệm vụ:** Tích hợp Google Sign-In (Firebase Auth), tự động sinh/quản lý cặp khóa mật mã X25519 gắn với tài khoản người dùng, bảo vệ Private Key trong Android Keystore và đồng bộ Public Key lên Cloud Firestore.

## 1. Tóm tắt kết quả
- **Cấu hình Firebase & Gradle:**
  - Đăng ký app `vn.atbm.sos.sos_safe_family` với SHA-1/SHA-256 trên Firebase Console.
  - Tích hợp `google-services.json` (OAuth Client ID Android + Web).
  - Cấu hình Gradle `com.google.gms.google-services:4.4.2` & `org.gradle.java.home` (JDK 21).
  - Thêm dependency `google_sign_in: ^6.3.0`.
- **Dịch vụ mật mã & lưu trữ an toàn:**
  - `lib/data/services/secure_storage_service.dart`: Bổ sung API lưu/đọc/xóa Private Key & Public Key X25519 theo từng `uid` người dùng, bảo vệ bởi Android Keystore qua `AndroidOptions(resetOnError: true)`.
  - `lib/data/services/crypto_service.dart`: Thêm `exportPrivateKey()`, `importKeyPair()`, và tính mã vân tay an toàn SHA-256 `getPublicKeyFingerprint()` (định dạng 8 cụm hex).
  - `lib/data/services/auth_service.dart` (**Tạo mới**): Triển khai Google Sign-In + Firebase Auth, pipeline Key Provisioning tự động sinh khóa X25519 khi đăng nhập lần đầu và đồng bộ Public Key lên Cloud Firestore `users/{uid}`.
- **Trạng thái & Giao diện người dùng:**
  - `lib/core/app_state.dart`: Quản lý `UserSecurityProfile`, `signInWithGoogle()`, `signOut()`, tự động ghi nhật ký kiểm toán `auditLogs`.
  - `lib/main.dart`: Khởi tạo Firebase an toàn trong `main()`; cập nhật `ProfileScreen` hỗ trợ nút đăng nhập Google, hiển thị vân tay X25519 và modal chứng chỉ bảo mật Keystore.
- **Kiểm thử tự động:**
  - `test/auth_key_provisioning_test.dart` (**Tạo mới**): 4 test ca tích hợp (sinh khóa, idempotency, ECDH key agreement giữa 2 người dùng, thu hồi khóa).

## 2. Lệnh đã thực thi & Mã thoát (Exit Code)
- `flutter test` — **Exit 0** (**100/100 tests PASS**).
- `flutter build apk --debug` — **Exit 0** (**BUILD SUCCESSFUL**, tạo file APK `187MB`).

## 3. Trạng thái & Nghiệm thu
- **Trạng thái:** Hoàn thành 100% nhiệm vụ.
- **Nghiệm thu:** Toàn bộ 100/100 tests xanh lá, build APK thành công, sẵn sàng cài đặt và chạy thử nghiệm trực tiếp trên Xiaomi Redmi Note 11 (`192.168.1.5:5555`).
