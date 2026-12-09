# THƯ MỤC BÁO CÁO CÔNG VIỆC

Thư mục này dùng để lưu trữ các file báo cáo tiến độ và kết quả công việc sau mỗi Task do Claude Code hoặc trợ lý thực hiện.

Format đặt tên file: `BC_<Milestone>_<TenTask>_<Ngay>.md`
Ví dụ:
- `BC_M0_SuaLoiBuild_20261106.md`
- `BC_M1_AuthVaVongTron_20261107.md`

# LỆNH THỰC THI (AUTONOMOUS TASK): HOÀN THIỆN GEOFENCE HAVERSINE & LUỒNG SOS KHẨN CẤP

Bạn là trợ lý kỹ sư bảo mật và lập trình viên Flutter cao cấp. Người dùng (Tùng) hiện đang đi ngủ và giao toàn quyền cho bạn tự động thực hiện trọn vẹn nhiệm vụ dưới đây.

---

### 1. BỐI CẢNH & ĐƯỜNG DẪN LÀM VIỆC (QUAN TRỌNG)
- **Thư mục dự án duy nhất:** `/home/tung/dev/sos_safe_family` (TUYỆT ĐỐI KHÔNG làm việc trong thư mục `Màn hình nền/ATBM` vì đường dẫn tiếng Việt gây lỗi build của Flutter SDK).
- **Hiện trạng Git:** Nhánh `main` đã commit và push thành công lên GitHub `https://github.com/phamtung2311/SOS-APP.git` với 15/15 unit & widget test PASS.
- **Quyền hạn:** Được phép tự động chạy terminal, chỉnh sửa file, chạy build và kiểm thử cho đến khi nghiệm thu thành công.

---

### 2. NHIỆM VỤ CHI TIẾT

#### NHIỆM VỤ 1 (Sprint 2B): Geofence (Vùng an toàn) với Thuật toán Haversine
1. **Tạo model `lib/data/models/geofence.dart`:**
   - Các trường: `id`, `name`, `centerLatitude`, `centerLongitude`, `radiusMeters` (double), `isEnabled` (bool), `isInside` (bool - trạng thái hiện tại).
   - Hàm `copyWith`, `toJson`, `fromJson`.
2. **Tạo service `lib/data/services/geofence_service.dart`:**
   - Cài đặt hàm tính khoảng cách chính xác theo **công thức Haversine** giữa 2 tọa độ (bán kính Trái Đất $R = 6,371,000$ mét; chuyển đổi sang radian; tính $\Delta\phi, \Delta\lambda$; $a = \sin^2(\Delta\phi/2) + \cos\phi_1\cos\phi_2\sin^2(\Delta\lambda/2)$; $c = 2\text{atan2}(\sqrt{a}, \sqrt{1-a})$; $d = R \times c$). **Tuyệt đối không dùng công thức khoảng cách Euclid (Pythagoras phẳng)**.
   - Hàm `checkGeofenceStatus(Position currentPos, Geofence fence)`: kiểm tra xem vị trí hiện tại đang ở trong (`distance <= radiusMeters`) hay ở ngoài.
   - Hàm `evaluateTransitions({required LatLng currentPos, required List<Geofence> fences})`: so sánh trạng thái trước và sau để phát hiện sự kiện `ENTER` (vào vùng) hoặc `EXIT` (rời vùng), tránh spam cảnh báo khi đứng yên một chỗ.
3. **Hiển thị Geofence trên Bản đồ (`MapScreen` trong `lib/main.dart`):**
   - Dùng `CircleLayer` của `flutter_map` để vẽ các vòng tròn vùng an toàn lên bản đồ (viền màu cam/xanh, nền mờ bán trong suốt `withValues(alpha: 0.2)`).
   - Thêm nút/icon danh sách vùng an toàn trên góc bản đồ để mở BottomSheet xem danh sách vùng (ví dụ seed 2 vùng: "Nhà riêng" bán kính 100m, "Cơ quan/Trường học" bán kính 200m).
4. **Viết Unit Test `test/geofence_test.dart`:**
   - Test độ chính xác của thuật toán Haversine với test-vector tọa độ địa lý thực tế (ví dụ: khoảng cách giữa Hồ Hoàn Kiếm và Bệnh viện 103).
   - Test kiểm tra điểm nằm trong / ngoài bán kính.
   - Test cơ chế chuyển trạng thái `ENTER` / `EXIT`.

#### NHIỆM VỤ 2 (Sprint 3A): Hoàn thiện Luồng Kích hoạt SOS Khẩn Cấp
1. **Nâng cấp nút FAB SOS ở giữa màn hình:**
   - Khi người dùng ấn giữ 2 giây: Không chỉ hiện Dialog tĩnh nữa, mà mở màn hình/Modal **SOS Countdown (Đếm ngược 3 giây)** kèm hiệu ứng cảnh báo trực quan ("Chế độ khẩn cấp sẽ kích hoạt sau 3... 2... 1... Nhấn HỦY nếu ấn nhầm").
2. **Kích hoạt trạng thái Khẩn cấp (`SOSEvent`):**
   - Nếu không bị hủy sau 3 giây: Đóng gói payload SOS gồm: `{sosId, senderName, lat, lng, isMocked, batteryLevel, timestamp, status: 'ACTIVE'}`.
   - Gọi `CryptoService.encryptLocationPayload` để mã hóa dữ liệu tọa độ khẩn cấp này.
   - Ứng dụng chuyển sang giao diện **"TRẠNG THÁI KHẨN CẤP ĐANG BẬT"** (Banner đỏ cảnh báo nổi bật trên đỉnh ứng dụng, có nút lớn: **"TÔI ĐÃ AN TOÀN"** để chuyển trạng thái từ `ACTIVE` -> `RESOLVED`).
   - Tự động ghi nhận một bản ghi Audit Log vào `SecurityScreen` (ví dụ: `[HH:mm] Bạn đã kích hoạt cảnh báo SOS (Đã mã hóa E2EE)`).
3. **Viết Test `test/sos_test.dart`:**
   - Kiểm tra đóng gói payload `SOSEvent`.
   - Kiểm tra vòng đời trạng thái: `ACTIVE` -> `RESOLVED`.
   - Kiểm tra mã hóa payload SOS bằng AES-256-GCM không bị rò rỉ tọa độ gốc dạng plaintext.

---

### 3. TIÊU CHÍ NGHIỆM THU BẮT BUỘC
1. Chạy `flutter analyze`: **0 Error**.
2. Chạy `flutter test`: **PASS 100%** (Toàn bộ 15 test cũ + các test mới của Geofence và SOS).
3. Chạy `flutter build apk --debug`: Exit code **0**.
4. Thực hiện Git Commit và Push:
   - `git add .`
   - `git commit -m "feat(geofence-sos): hoàn thiện vùng an toàn Haversine và luồng kích hoạt SOS khẩn cấp"`
   - `git push origin main`

---

### 4. QUY TẮC BÁO CÁO BẮT BUỘC (THEO GEMINI.md)
Sau khi hoàn thành toàn bộ công việc, bạn **BẮT BUỘC** phải tạo file báo cáo tại:
`bao_cao_cong_viec/BC_M2_M3_Geofence_SOS_20261106.md`

Nội dung báo cáo phải tuân thủ nghiêm ngặt:
- **Tóm tắt kết quả:** Các file đã tạo / chỉnh sửa.
- **Lệnh đã thực thi:** Các lệnh terminal chính và exit code.
- **Trạng thái & Nghiệm thu:** Test pass bao nhiêu bài, build APK thành công không.
- **Độ dài báo cáo:** **Dưới 40 dòng** (ngắn gọn, súc tích để tiết kiệm token).
- Đồng thời copy file báo cáo này vào thư mục `/home/tung/Màn hình nền/ATBM/bao_cao_cong_viec/`.

BẮT ĐẦU THỰC HIỆN NGAY BÂY GIỜ.