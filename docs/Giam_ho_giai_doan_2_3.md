# Giám hộ theo tuổi — Giai đoạn 2 và 3

## Cách dùng trên hai tài khoản thử nghiệm

Dùng tài khoản thử thuộc cùng một gia đình. Không thay ngày sinh thật để thử các nhóm tuổi vì máy chủ có giới hạn sửa.

1. Con mở Cá nhân → Quyền riêng tư & Giám hộ → Bổ sung ngày sinh.
2. Phụ huynh mở cùng màn hình, chọn tên con và nhập ngày sinh để đối chiếu. Gửi lời mời giám hộ. Con mở mục Lời mời giám hộ để trả lời.
3. Với con dưới 16 tuổi đã xác nhận và có giám hộ, chọn 30 phút. Khi đang chờ, vị trí vẫn chia sẻ. Đúng người giám hộ mở mục Chờ bạn duyệt. Thử từ chối, gửi lại rồi duyệt. Thời gian tính từ lúc duyệt. Yêu cầu chưa xử lý hết hạn sau 24 giờ.
4. Với con 16–17 tuổi, chọn 1 giờ. Vị trí tạm dừng ngay. Người giám hộ đã liên kết được thông báo, không cần duyệt.
5. Với người từ 18 tuổi giữ vai trò con, chọn Chỉ chia sẻ khi phát SOS. Kiểm tra trạng thái từ tài khoản phụ huynh. Kết thúc tạm dừng để bật lại.
6. Thử Dừng chia sẻ vì an toàn cá nhân. Người khác có thể nhận ra việc ngừng cập nhật nhưng không nhận lý do. SOS mới vẫn có thể phát mà không gửi vị trí thực từ máy này. Thao tác cần mạng và không thu hồi dữ liệu đã gửi hoặc vị trí của Check-in đã đăng ký trước đó.

## Triển khai và kiểm tra

Cơ sở dữ liệu mới dùng backend/sql/schema.sql. Với cơ sở dữ liệu đã chạy giai đoạn 1, áp dụng backend/sql/migrations/004_location_break.sql trước khi nạp backend mới. Đã áp dụng trên PostgreSQL cục bộ.

Backend đạt 137/137 bài, gồm kiểm tra Memory và PostgreSQL. Flutter đạt 72/72 bài trong bốn bộ age_guardian_policy_model_test, family_test, sos_identity_and_checkin_test và duress_and_dead_man_test. Bản APK debug bật ALLOW_DEMO_AUTH dành cho thử nghiệm. Chưa xác nhận thông báo đẩy thật, thao tác trên hai máy hoặc theo dõi GPS nền. Ngày sinh là dữ liệu tự khai hoặc được gia đình xác nhận.
