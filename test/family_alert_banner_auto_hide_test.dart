import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/app_state.dart';

Map<String, dynamic> _notice(
  String id, {
  String type = 'member_joined',
  Map<String, dynamic> metadata = const {},
}) => {
  'id': id,
  'familyId': 'fam1',
  'childUid': 'demo_m3',
  'type': type,
  'title': 'Thành viên mới gia nhập',
  'body': 'Nguyễn Gia Minh (M3) đã gia nhập gia đình',
  'metadata': metadata,
  'createdAt': DateTime(2026, 12, 27, 11, 48).toIso8601String(),
};

void main() {
  group('Banner thông báo gia đình tự ẩn sau 5 giây', () {
    testWidgets('tự ẩn sau 5 giây, lịch sử và số chưa đọc giữ nguyên', (
      tester,
    ) async {
      final state = AppState();
      // Để luồng khởi tạo/dọn phiên bất đồng bộ của AppState ổn định
      // trước khi mô phỏng thông báo realtime.
      await tester.pump();
      state.simulateFamilyAlert(_notice('alert-a'));
      expect(state.lastFamilyAlertBanner?.id, 'alert-a');

      await tester.pump(const Duration(seconds: 4));
      expect(state.lastFamilyAlertBanner?.id, 'alert-a');

      await tester.pump(const Duration(seconds: 1));
      expect(state.lastFamilyAlertBanner, isNull);
      expect(state.familyAlerts.map((a) => a.id), contains('alert-a'));
      expect(state.unreadFamilyAlertCount, 1);
      state.dispose();
    });

    testWidgets('đóng thủ công trước hạn không ảnh hưởng banner tiếp theo', (
      tester,
    ) async {
      final state = AppState();
      // Để luồng khởi tạo/dọn phiên bất đồng bộ của AppState ổn định
      // trước khi mô phỏng thông báo realtime.
      await tester.pump();
      state.simulateFamilyAlert(_notice('alert-a'));
      await tester.pump(const Duration(seconds: 2));

      state.clearFamilyAlertBanner();
      expect(state.lastFamilyAlertBanner, isNull);

      // Qua mốc hết hạn cũ của A: không lỗi, không đóng nhầm B.
      await tester.pump(const Duration(seconds: 10));
      state.simulateFamilyAlert(_notice('alert-b'));
      expect(state.lastFamilyAlertBanner?.id, 'alert-b');
      await tester.pump(const Duration(seconds: 4));
      expect(state.lastFamilyAlertBanner?.id, 'alert-b');
      await tester.pump(const Duration(seconds: 1));
      expect(state.lastFamilyAlertBanner, isNull);
      state.dispose();
    });

    testWidgets('thông báo B thay A và có đủ 5 giây riêng', (tester) async {
      final state = AppState();
      // Để luồng khởi tạo/dọn phiên bất đồng bộ của AppState ổn định
      // trước khi mô phỏng thông báo realtime.
      await tester.pump();
      state.simulateFamilyAlert(_notice('alert-a'));
      await tester.pump(const Duration(seconds: 3));

      state.simulateFamilyAlert(_notice('alert-b'));
      expect(state.lastFamilyAlertBanner?.id, 'alert-b');

      // Mốc hết hạn của A (2 giây sau khi B đến): B vẫn còn.
      await tester.pump(const Duration(seconds: 2));
      expect(state.lastFamilyAlertBanner?.id, 'alert-b');

      await tester.pump(const Duration(seconds: 3));
      expect(state.lastFamilyAlertBanner, isNull);
      state.dispose();
    });

    testWidgets('sự kiện trùng lặp không kéo dài và không hiện lại banner', (
      tester,
    ) async {
      final state = AppState();
      // Để luồng khởi tạo/dọn phiên bất đồng bộ của AppState ổn định
      // trước khi mô phỏng thông báo realtime.
      await tester.pump();
      state.simulateFamilyAlert(_notice('alert-a'));
      await tester.pump(const Duration(seconds: 3));

      // Cùng thông báo nhận lại: không khởi động lại chu kỳ 5 giây.
      state.simulateFamilyAlert(_notice('alert-a'));
      await tester.pump(const Duration(seconds: 2));
      expect(state.lastFamilyAlertBanner, isNull);

      // Nhận lại sau khi đã hết hạn: banner không xuất hiện trở lại.
      state.simulateFamilyAlert(_notice('alert-a'));
      expect(state.lastFamilyAlertBanner, isNull);
      await tester.pump(const Duration(seconds: 10));
      expect(state.lastFamilyAlertBanner, isNull);
      state.dispose();
    });

    testWidgets('dispose khi timer còn chạy không gây lỗi', (tester) async {
      final state = AppState();
      // Để luồng khởi tạo/dọn phiên bất đồng bộ của AppState ổn định
      // trước khi mô phỏng thông báo realtime.
      await tester.pump();
      state.simulateFamilyAlert(_notice('alert-a'));
      expect(state.lastFamilyAlertBanner?.id, 'alert-a');

      state.dispose();
      await tester.pump(const Duration(seconds: 10));
      expect(tester.takeException(), isNull);
    });

    testWidgets('SOS khẩn cấp không bị tự đóng sau 5 giây', (tester) async {
      final state = AppState();
      // Để luồng khởi tạo/dọn phiên bất đồng bộ của AppState ổn định
      // trước khi mô phỏng thông báo realtime.
      await tester.pump();
      state.simulateFamilyAlert(
        _notice(
          'sos-alert-1',
          type: 'sos_emergency',
          metadata: const {'sosId': 'sos-1', 'senderUid': 'demo_m3'},
        ),
      );
      expect(state.lastFamilyAlertBanner, isNull);
      expect(state.pendingEmergency?.id, 'sos-alert-1');

      await tester.pump(const Duration(seconds: 10));
      expect(state.pendingEmergency?.id, 'sos-alert-1');
      state.dispose();
    });
  });
}
