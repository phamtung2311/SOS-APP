# SOS Safe Family — Backend Node.js + PostgreSQL + Socket.IO

Kiến trúc Zero-Knowledge E2EE thay thế hoàn toàn Cloud Firestore:
- **Firebase Auth**: CHỈ dùng xác thực người dùng (Google Sign-In → cấp Firebase ID Token).
- **Backend Node.js (Express + Socket.IO)**: Xác thực Firebase ID Token ở mọi HTTP request và kết nối WebSocket, thực thi phân quyền vòng tròn gia đình (RBAC/Owner-only), dùng 100% Parameterized Queries (`pg` `$1, $2...`) chống SQL Injection.
- **PostgreSQL**: Lưu trữ toàn bộ 13 bảng quan hệ (`sql/schema.sql`), chỉ lưu ciphertext E2EE và khóa công khai X25519; xem và quản trị trực tiếp bằng **pgAdmin 4**.

## 1. Khởi tạo CSDL PostgreSQL & xem bằng pgAdmin 4

### Cách A — Dùng PostgreSQL cài sẵn trên máy + pgAdmin 4 (Khuyên dùng)
1. Mở **pgAdmin 4** (biểu tượng con voi xanh), kết nối tới server PostgreSQL cục bộ (`127.0.0.1:5432`).
2. Chuột phải **Databases → Create → Database...** → đặt tên `sos_safe_family` → **Save**.
3. Chuột phải vào database `sos_safe_family` → **Query Tool** → bấm nút mở file (`Open File`) chọn `backend/sql/schema.sql` → bấm **Execute / F5**.
4. Nhấn chuột phải vào **Schemas → public → Tables → Refresh** để xem đủ **13 bảng**.

*(Hoặc chạy nhanh bằng lệnh sau khi điền thông tin kết nối vào `.env`:)*
```bash
cd backend
cp .env.example .env   # Điền PGUSER / PGPASSWORD
npm install
npm run db:init        # Tự động tạo database sos_safe_family và nạp 13 bảng
```

### Cách B — Chạy PostgreSQL bằng Docker / Podman
```bash
cd backend
docker compose up -d   # Hoặc: podman compose up -d
```

## 2. Chạy kiểm thử & khởi động Backend

```bash
cd backend
npm install
npm test     # Chạy bộ kiểm thử bảo mật & API (401/403/409/SQLi/Zero-Knowledge/Socket.IO)
npm start    # Khởi chạy tại http://0.0.0.0:3000
```

> **Xác thực Firebase ID Token:** Bạn có thể đặt file Service Account JSON vào `FIREBASE_SERVICE_ACCOUNT_PATH` trong `.env`. Nếu chưa đặt, backend vẫn tự động xác thực chữ ký RS256 thật bằng Google SecureToken X.509 certificates cho project `sos-safe-family`.

## 3. Kết nối từ 2 thiết bị Android (máy thật + máy ảo)

App Flutter mặc định gọi `http://127.0.0.1:3000` (có thể đổi bằng `--dart-define=API_BASE_URL=http://<IP_LAN>:3000`):

```bash
# Chuyển tiếp cổng 3000 qua USB/ADB cho cả máy thật và máy ảo:
adb -s <SERIAL_MAY_THAT> reverse tcp:3000 tcp:3000
adb -s emulator-5554 reverse tcp:3000 tcp:3000
```
