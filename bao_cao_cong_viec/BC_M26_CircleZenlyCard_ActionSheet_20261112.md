# BC_M26 — Lột xác Tab Vòng Tròn (Zenly Card + Member Action Sheet)

**Ngày:** 2026-11-12 · **Dự án:** `sos_safe_family` (Flutter) · **Mã:** M26

## 1. Tóm tắt kết quả

### File đã tạo mới
- `lib/presentation/widgets/member_action_sheet.dart` — `showMemberActionSheet()`: ModalBottomSheet bo 24dp. Header: avatar 56dp + chấm online, tên biệt danh, `(Tên thật: ...)`, thời gian cập nhật. 4 mục: switch chia sẻ vị trí 2 chiều (xanh lá khi bật), Đặt/Đổi/Xóa biệt danh (badge → `showNicknameDialog`), Xem GPS chi tiết & pin (đoạn thoại chi tiết), Ngắt kết nối bảo mật (`#E53935`, có xác nhận). Dùng `rootContext` (context gốc) để mở dialog kế tiếp sau khi sheet đóng — tránh lỗi context đã dispose.
- `lib/presentation/widgets/member_zenly_card.dart` — `MemberZenlyCard`: bo góc 20dp, viền `borderLight`, `softShadow`. Avatar 54dp viền màu cá nhân + chấm trạng thái; chip pin thông minh `batteryColor()` (>50% `#10B981`, >20% `#F59E0B`, ≤20% `#EF4444`); tên biệt danh to + `(Tên thật: ...)` mờ; chip vị trí `Trực tiếp`/`Chưa có vị trí` + chip `E2EE X25519`; nút pill "Nhắn tin E2EE" (`#2563EB`, 44dp) + nút `...` (key `memberMenuButtonKey`).
- `lib/presentation/widgets/location_sharing_banner.dart` — `LocationSharingBanner`: card gradient `#059669→#10B981`, chữ trắng, icon radar phát sóng (vòng lan tỏa bằng `Transform.scale` + `AnimationController`, stateless nên test an toàn) + switch cao cấp; tắt → nền trắng mờ. `InviteButtonPair`: cặp nút bo 18dp (gradient xanh `#3B82F6→#2563EB` / trắng viền tinh xảo), 52dp.
- `test/circle_zenly_card_test.dart` — 8 test case.

### File đã chỉnh sửa
- `lib/main.dart` — `CircleScreen`: thay thẻ `ListTile` (4 icon chen chúc) bằng `MemberZenlyCard`; banner chia sẻ vị trí → `LocationSharingBanner`; cặp nút lời mời → `InviteButtonPair`; xóa `_confirmDeleteMember` (đã đưa vào sheet); +3 import.
- `test/widget_test.dart` — không đổi (181+ test cũ vẫn xanh).

## 2. Lệnh terminal & exit code

| Lệnh | Exit | Kết quả |
|---|---|---|
| `flutter analyze` | 0 | No issues found! (0 lỗi) |
| `flutter test` | 0 | **203/203 All tests passed!** (195 cũ + 8 M26) |

## 3. Nghiệm thu

- [x] Action Sheet bo 24dp hiện đại, header + 4 mục đúng đặc tả; biệt danh nối vào `showNicknameDialog` có sẵn
- [x] Card Zenly bo 20dp: avatar 54dp, chip pin 3 ngưỡng màu đúng hex, chip vị trí + E2EE, nút pill "Nhắn tin E2EE" + `...`
- [x] Banner gradient ngọc lục bảo + radar phát sóng; switch cao cấp; tắt/bật không nhảy layout
- [x] Cặp nút mời bo 18dp iOS-style, nổi bật phía trên dock
- [x] Không overflow layout (đã kiểm `takeException` khi render CircleScreen)
- [x] analyze 0 issue · test 203/203 pass

**Kết luận: Đạt — nghiệm thu hoàn tất.**
