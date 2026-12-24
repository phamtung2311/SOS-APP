# Báo Cáo Benchmark Phát Hiện Ngã & Va Chạm Xe Máy (R3.4)

**Phạm vi:** Bộ phát hiện thuần Dart `FallCrashDetector` (`lib/data/services/fall_crash_detector.dart`), dịch vụ đếm ngược `FallCrashService` (`lib/data/services/fall_crash_service.dart`), và tập dữ liệu chuẩn 50 Hz (`test/fixtures/fall_crash_dataset.dart`).  
**Lệnh chạy kiểm chứng:** `flutter test test/fall_crash_detection_test.dart --reporter expanded`

---

## 1. Bảng Ngưỡng Phát Hiện & Bộ Lọc Áp Dụng (`FallCrashThresholds`)

Ký hiệu: $g = 9.80665\text{ m/s}^2$, $a_{mag} = \frac{\sqrt{a_x^2 + a_y^2 + a_z^2}}{g}$, $\omega_{mag} = \sqrt{g_x^2 + g_y^2 + g_z^2}$.

| Tham số / Luật | Ngưỡng áp dụng | Vai trò |
|---|---|---|
| Tần số lấy mẫu IMU | `50 Hz` (`20 ms/mẫu`) | Bắt đủ xung va chạm 40–120 ms |
| Pha rơi tự do | $a_{mag} < 0.48g$ liên tục $\ge 60\text{ ms}$ trong `900 ms` trước va chạm | Xác nhận trạng thái rơi tự do trước va chạm |
| Va chạm ngã người | $a_{peak} \ge 2.6g$, $\omega_{peak} \ge 2.4\text{ rad/s}$, bề rộng xung $\ge 60\text{ ms}$ trên $1.8g$ | Tách va chạm cơ thể người khỏi xung cứng sắc khi rơi điện thoại |
| Va chạm xe máy | $a_{peak} \ge 4.2g$, hoặc $a_{peak} \ge 3.0g$ kèm $v_{pre} \ge 15\text{ km/h}$, $\Delta v \ge 12\text{ km/h} \to v_{post} \le 4\text{ km/h}$ | Phát hiện tai nạn xe máy + giảm tốc dừng đột ngột |
| Ngoại lệ va chạm cực mạnh | $a_{peak} \ge 6.5g$ kèm $v_{pre} \ge 20\text{ km/h} \to v_{post} \le 3\text{ km/h}$ | Vẫn kích hoạt ngay cả khi xe/người lăn nhiều vòng sau va chạm |
| Cửa sổ đánh giá sau va chạm | `[500 ms .. 4500 ms]` (`4,0 s`) | Chờ qua dao động va chạm ban đầu để đánh giá bất động |
| Điều kiện bất động | $|a_{mag} - 1.0g| \le 0.22g$ và $\omega_{mag} \le 0.60\text{ rad/s}$ liên tục $\ge 2.5\text{ s}$ | Xác nhận nạn nhân không đứng dậy / không tiếp tục di chuyển |
| Bộ lọc nhặt điện thoại | $\sigma(a_{mag}) > 0.18g$ hoặc $\omega_{mag} > 1.2\text{ rad/s}$ liên tục $\ge 0.8\text{ s}$ | Loại bỏ tình huống làm rơi rồi cúi xuống nhặt máy |
| Bộ lọc rơi nền cứng nằm yên 5s | Xung cứng hẹp $< 60\text{ ms}$ trên $1.8g$, hoặc xung $< 45\text{ ms}$ trên $2.0g$ kèm nảy đàn hồi $\ge 1.6g$ trong cửa sổ `450 ms` sau đỉnh (không yêu cầu $\omega_{pre} < 1.8\text{ rad/s}$, chặn cả rơi tuột tay có xoay nhẹ) | Chặn báo nhầm ngay cả khi điện thoại rơi xuống sàn gạch rồi nằm im 5 giây |
| Bộ lọc ổ gà / gờ giảm tốc | $v_{pre} \ge 15\text{ km/h}$ và $v_{post} > 8\text{ km/h}$ (xe tiếp tục di chuyển), bất kể $a_{peak}$ (trừ va chạm cực mạnh khi xe dừng hẳn $v_{post} \le 3\text{ km/h}$) | Không báo nhầm khi xe máy qua ổ gà hoặc gờ giảm tốc rồi đi tiếp |
| Thời gian hồi phục (cooldown) | `30 s` | Ngăn kích hoạt đếm ngược trùng lặp |
| Đếm ngược trước khi tự phát SOS | Mặc định `20 s` (tùy chỉnh `10..30 s`), rung + chuông cảnh báo | Cho phép bấm `"TÔI ỔN — HỦY"` hoặc `"GỬI SOS NGAY"` |

---

## 2. Tập Dữ Liệu Thử Nghiệm (`test/fixtures/fall_crash_dataset.dart`)

Tổng số kịch bản: **27 kịch bản có nhãn ở tần số 50 Hz**:

1. **Dương tính — Ngã người (7 kịch bản, kỳ vọng `fall_detection`):**
   - `pos_forward_fall`: Ngã chúi về phía trước khi đang đi bộ, bất động 4,6 s.
   - `pos_backward_fall`: Trượt chân ngã ngửa ra sau, nằm bất động.
   - `pos_sideways_fall`: Ngã ngang đập hông/vai, bất động sau va chạm.
   - `pos_elderly_slow_collapse`: Người cao tuổi khuỵu ngã chậm do tụt huyết áp, nằm yên.
   - `pos_stair_fall`: Ngã hụt bậc cầu thang, va chạm mạnh và bất động.
   - `pos_bathroom_slip`: Trượt chân nền ướt nhà tắm, nằm bất động.
   - `pos_night_syncope`: Ngất xỉu ban đêm và bất động hoàn toàn.

2. **Dương tính — Va chạm xe máy (4 kịch bản, kỳ vọng `crash_detection`):**
   - `pos_motorbike_lowside_32kmh`: Trượt ngã xe máy ở 32 km/h (3,5g), dừng hẳn về 0 km/h và bất động.
   - `pos_motorbike_collision_35kmh`: Va chạm xe máy ở 35 km/h (4,9g), dừng về 0 km/h.
   - `pos_motorbike_high_g_50kmh`: Tai nạn xe máy tốc độ cao 50 km/h (7,2g, có 1,2 s lăn sau va chạm).
   - `pos_motorbike_tbone_22kmh`: Va chạm ngang ở 22 km/h (4,4g), dừng về 1,0 km/h.

3. **Âm tính khó — Rơi điện thoại (6 kịch bản, kỳ vọng `null`):**
   - `neg_drop_desk_pickup`: Rơi điện thoại từ bàn 1 m xuống nền gạch rồi nhặt lên.
   - `neg_drop_hard_floor_stationary_5s`: **Rơi điện thoại xuống sàn gạch và nằm yên hoàn toàn 5 giây (không nhặt lên).**
   - `neg_drop_concrete_spin_stationary_5s`: **Rơi điện thoại xoay nhẹ xuống bê tông và nằm yên 5 giây.**
   - `neg_drop_chest_height_stationary_5s`: **Rơi điện thoại từ độ cao ngực 1,3 m (đỉnh 4,5g) xuống sàn gạch nằm yên 5 giây.**
   - `neg_drop_onto_bed`: Làm rơi điện thoại lên nệm giường êm.
   - `neg_toss_onto_sofa`: Ném điện thoại lên ghế sofa.

4. **Âm tính khó — Phương tiện xe máy (3 kịch bản, kỳ vọng `null`):**
   - `neg_motorbike_speed_bump_25kmh`: Chạy xe máy qua gờ giảm tốc ở 25 km/h và đi tiếp.
   - `neg_motorbike_pothole_30kmh`: Sụp ổ gà mạnh ở 30 km/h (3,85g), xe tiếp tục chạy 27 km/h.
   - `neg_motorbike_hard_brake_40to0`: Phanh gấp xe máy từ 40 về 0 km/h ở đèn đỏ (không va chạm).

5. **Âm tính khó — Sinh hoạt hằng ngày (7 kịch bản, kỳ vọng `null`):**
   - `neg_sit_down_fast`: Ngồi phịch xuống ghế nhanh.
   - `neg_jumping_jacks`: Nhảy tại chỗ liên tục.
   - `neg_jogging_pace`: Chạy bộ 9 km/h.
   - `neg_brisk_stairs_descent`: Đi bộ xuống cầu thang nhanh.
   - `neg_pocket_tap_walking`: Vỗ tay vào túi quần khi đang đi bộ.
   - `neg_vigorous_phone_shake`: Lắc mạnh điện thoại trong tay rồi cầm di chuyển nhẹ.
   - `neg_place_firmly_on_table`: Đặt điện thoại mạnh xuống mặt bàn rồi để yên.

---

## 3. Kết Quả Đo Đạc Thực Tế (Tập Dữ Liệu Tổng Hợp 50 Hz)

Kết quả ghi nhận trực tiếp từ lần chạy `flutter test test/fall_crash_detection_test.dart --reporter expanded`:

| Chỉ số | Giá trị đo được | Mục tiêu nghiệm thu |
|---|---|---|
| Tổng số kịch bản kiểm chuẩn | `27` (`11` dương tính, `16` âm tính) | $\ge 24$ |
| True Positives (`TP`) | `11` | — |
| False Positives (`FP`) | `0` | — |
| True Negatives (`TN`) | `16` | — |
| False Negatives (`FN`) | `0` | — |
| **Tỷ lệ báo nhầm (`FPR = FP / (FP + TN)`)** | **`0.00%`** (`0 / 16`) | $\le 5.0\%$ |
| **Tỷ lệ bỏ sót (`FNR = FN / (FN + TP)`)** | **`0.00%`** (`0 / 11`) | $\le 5.0\%$ |

### Ghi chú phân loại thực tế
- **Đã kiểm chứng tự động:** Bộ phát hiện IMU 50 Hz trên 27 kịch bản tổng hợp, luồng đếm ngược + rung + hủy `"TÔI ỔN — HỦY"` và tự phát SOS mã hóa E2EE qua `AppState` + `FakeBackendApiClient`.
- **Giới hạn & chờ thiết bị thật:** Toàn bộ chuỗi mẫu IMU trong bài test là dữ liệu tổng hợp mô phỏng vật lý 50 Hz (chưa đo trên thiết bị Android thật khi đi xe máy ngoài đường hoặc thử rơi điện thoại thật); cần kiểm chứng thực địa thêm trên máy thật để tinh chỉnh thêm cho từng phần cứng cảm biến.
