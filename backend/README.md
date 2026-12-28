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

App Flutter ở chế độ Debug mặc định gọi `http://127.0.0.1:3001` (ưu tiên `adb reverse`, fallback `http://10.0.2.2:3001` cho Android Emulator — không tự dò IP LAN hard-code):

```bash
# Chuyển tiếp cổng 3001 qua USB/ADB cho cả máy thật và máy ảo:
adb -s <SERIAL_MAY_THAT> reverse tcp:3001 tcp:3001
adb -s emulator-5554 reverse tcp:3001 tcp:3001
```

> **Lưu ý Production / Release:** Bản Release bắt buộc cấu hình `API_BASE_URL=https://<domain>`, `WEB_PORTAL_URL=https://<portal-domain>` và tối thiểu **2 Leaf SPKI SHA-256 Pin phân biệt** (`TLS_CERT_PINS="<domain>=<primary_leaf_spki>|<backup_leaf_spki>"` — không dùng pin của Intermediate/Root CA). Backend khi không đặt `NODE_ENV` (ngoài test runner) mặc định chạy Fail-Closed ở chế độ `production`.

## 4. Chạy Demo Bảo mật HTTPS & Certificate Pinning cục bộ trên Windows (Không cần Domain thật / Tài khoản Google)

Môi trường demo HTTPS cục bộ hoạt động trên cổng riêng `3443` (hoàn toàn không ảnh hưởng đường chạy demo HTTP `:3001` hiện tại). Mọi khóa riêng và chứng chỉ thử nghiệm được sinh tự động vào `backend/.tls-demo/` (đã chặn bởi `.gitignore`, tách biệt tuyệt đối khỏi production):

```powershell
# Bước 1: Sinh Demo Root CA + Primary/Backup Server Cert (SAN: localhost, 127.0.0.1, 10.0.2.2)
Set-Location C:\ATBM\SOS-APP\backend
npm run tls:demo:gen

# Bước 2: Khởi chạy Backend ở chế độ Direct TLSv1.2+ trên cổng 3443
$env:NODE_ENV='development'
$env:PORT='3443'
$env:ALLOW_DEMO_AUTH='true'
$env:HTTPS_KEY_PATH='C:\ATBM\SOS-APP\backend\.tls-demo\server-primary.key.pem'
$env:HTTPS_CERT_PATH='C:\ATBM\SOS-APP\backend\.tls-demo\server-primary.cert.pem'
node src/server.js

# Bước 3: (Nếu chạy trên máy ảo/máy thật qua USB) Ánh xạ cổng HTTPS 3443:
# adb -s emulator-5554 reverse tcp:3443 tcp:3443
# Sau đó chạy Flutter với đúng lệnh --dart-define (API_BASE_URL, REQUIRE_CERT_PINNING=true,
# TLS_CERT_PINS=primary|backup, DEMO_TLS_CA_PEM_B64) do `npm run tls:demo:gen` in ra.
# Có thể đổi HTTPS_KEY_PATH/HTTPS_CERT_PATH sang `server-backup.*` để demo xoay vòng khóa (Backup Pin)!
```
