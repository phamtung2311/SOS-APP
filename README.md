# sos_safe_family

A new Flutter project for SOS Safe Family — An toàn gia đình.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

## Kiến trúc Backend (Node.js + Socket.IO + PostgreSQL)

Ứng dụng sử dụng:
- **Firebase Auth (+ Google Sign-In)** **chỉ để xác thực người dùng** (cấp Firebase ID Token).
- **Backend API (Node.js / Express + Socket.IO)** kết hợp **PostgreSQL** (`backend/sql/schema.sql`, 13 bảng chuẩn hóa, xem trực tiếp bằng **pgAdmin 4**) để lưu trữ toàn bộ dữ liệu ứng dụng (người dùng, vòng tròn gia đình, khóa sao lưu E2EE mã hóa, vị trí, geofence, SOS, hành trình, chat E2EE, báo hiệu WebRTC VoIP). Không sử dụng Cloud Firestore hay Firebase Storage.

### Khởi chạy Backend & PostgreSQL

```bash
# 1. Cấu hình biến môi trường PostgreSQL (.env) và khởi tạo 13 bảng
cd backend
cp .env.example .env   # Điền PGUSER / PGPASSWORD
npm install
npm run db:init        # Hoặc mở backend/sql/schema.sql chạy trực tiếp trong pgAdmin 4

# 2. Chạy kiểm thử & khởi động server API
npm test     # Chạy kiểm thử bảo mật & API backend
npm start    # Mặc định lắng nghe cổng 3000
```

### Kết nối từ thiết bị Android / Emulator

```bash
# Nếu dùng máy thật qua USB (port forwarding cổng 3000 về máy tính):
adb reverse tcp:3000 tcp:3000

# Hoặc truyền URL backend trực tiếp khi build/chạy Flutter:
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:3000
```

## Kiểm thử & Build

```bash
flutter pub get
flutter analyze          # Không có issue
flutter test             # Toàn bộ suite unit & E2E offline
flutter build apk --debug
```

> **Lưu ý:** chạy `flutter analyze` từ đường dẫn có ký tự tiếng Việt (có dấu) sẽ crash
> analysis server (lỗi LSP/JSON của Flutter CLI) — hãy chạy ở đường dẫn ASCII.
