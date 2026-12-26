# Kiểm thử Family Pulse và cảnh báo SOS

27 tệp kiểm thử Flutter, 217 ca. 194 đạt, 15 lỗi, 8 bỏ qua. Chạy với SOS_FIREBASE_LIVE=false, dữ liệu mô phỏng và môi trường widget. Kết quả không xác nhận giao nhận trên thiết bị thật, SMS, âm thanh nền hoặc kết nối máy chủ. Không gửi SOS thật.

## Cần xác minh trước khi phát hành

1. **Giao nhận giữa hai thiết bị.** ADB chỉ thấy emulator-5554. Tám ca tích hợp cần Firebase trực tiếp bị bỏ qua. Backend chính của dự án dùng Node.js. Cần kiểm tra riêng luồng Socket.IO với hai tài khoản thử nghiệm, khi đang mở app, khi chạy nền và khi kết nối lại. Kiểm tra tên người gửi, tọa độ, phản hồi đang tới và kết thúc đúng sự kiện. Chỉ dùng môi trường cô lập, tắt gửi SMS thật.
2. **Đăng xuất.** Ca signOut clears family member state to isolate next account hết thời gian sau 30 giây. Chưa xác định do plugin giả lập hay ứng dụng. Cần kiểm tra danh sách thành viên và thông báo cũ sau khi chuyển tài khoản.
3. **Bảng kéo bản đồ.** 14 ca lỗi có từ phiên bản trước. Một số kỳ vọng đã cũ, chẳng hạn tiêu đề Gia đình của bạn nay là Nhà của bạn và chiều cao thu gọn thay đổi theo màn hình. Kiểm tra lại thao tác mở bảng, chọn tab thành viên, hiển thị pin, GPS, hành trình và các nút định vị, chat, gọi. Không kết luận 14 chức năng đều hỏng.
4. **Đồng bộ thành viên.** Hai ảnh người dùng gửi cho thấy cùng tên nhà ABC nhưng số thành viên là 1 và 2. Cần đối chiếu cùng ID gia đình và thời điểm đồng bộ trước khi kết luận.

## Kiểm tra đã bổ sung

- Cảnh báo nổi trên màn hình con, thu gọn, tự mở khi có sự kiện mới, xử lý nhiều thông báo, phân biệt diễn tập, đóng đúng sự kiện đã giải quyết.
- Điều hướng khi có vị trí, ẩn nút vị trí khi tọa độ thiếu hoặc sai phạm vi. Kiểm tra màu nút HỦY ở chế độ sáng và tối cùng việc dừng đếm ngược.
- Cập nhật thao tác kiểm thử nhập mã mời, cuộn đến nút xác nhận việc nhà và các nút cấu hình SOS ngoài ứng dụng. Giữ kiểm tra kết quả sau khi bấm.

## Kết quả từng tệp

| Tệp | Đạt | Lỗi | Bỏ qua |
|---|---:|---:|---:|
| call_service_test.dart | 21 | 0 | 0 |
| chat_features_test.dart | 12 | 0 | 0 |
| chat_notification_test.dart | 3 | 0 | 0 |
| design_system_nav_test.dart | 13 | 0 | 0 |
| disaster_mode_test.dart | 3 | 0 | 0 |
| emergency_panel_test.dart | 9 | 0 | 0 |
| external_sos_trigger_test.dart | 5 | 0 | 0 |
| fall_crash_detection_test.dart | 3 | 0 | 0 |
| family_circle_member_test.dart | 7 | 0 | 0 |
| family_test.dart | 11 | 0 | 0 |
| family_v2_contract_test.dart | 5 | 0 | 0 |
| find_my_draggable_sheet_test.dart | 4 | 14 | 0 |
| geofence_alert_test.dart | 3 | 0 | 0 |
| geofence_test.dart | 30 | 0 | 0 |
| grandparent_role_test.dart | 3 | 0 | 0 |
| location_share_test.dart | 7 | 0 | 0 |
| medical_card_test.dart | 3 | 0 | 0 |
| offline_sms_service_test.dart | 5 | 0 | 0 |
| pickup_ping_test.dart | 2 | 0 | 0 |
| protection_health_test.dart | 3 | 0 | 0 |
| sos_cross_device_test.dart | 0 | 0 | 4 |
| sos_drill_test.dart | 2 | 0 | 0 |
| sos_relay_test.dart | 0 | 0 | 4 |
| sos_test.dart | 23 | 0 | 0 |
| trip_share_test.dart | 7 | 0 | 0 |
| trust_circle_test.dart | 3 | 0 | 0 |
| widget_test.dart | 7 | 1 | 0 |

## Chạy lại từ thư mục SOS-APP

```bash
SOS_FIREBASE_LIVE=false flutter test --no-pub -j 4 test/call_service_test.dart test/chat_features_test.dart test/chat_notification_test.dart test/design_system_nav_test.dart test/disaster_mode_test.dart test/emergency_panel_test.dart test/external_sos_trigger_test.dart test/fall_crash_detection_test.dart test/family_circle_member_test.dart test/family_test.dart test/family_v2_contract_test.dart test/find_my_draggable_sheet_test.dart test/geofence_alert_test.dart test/geofence_test.dart test/grandparent_role_test.dart test/location_share_test.dart test/medical_card_test.dart test/offline_sms_service_test.dart test/pickup_ping_test.dart test/protection_health_test.dart test/sos_cross_device_test.dart test/sos_drill_test.dart test/sos_relay_test.dart test/sos_test.dart test/trip_share_test.dart test/trust_circle_test.dart test/widget_test.dart
```
