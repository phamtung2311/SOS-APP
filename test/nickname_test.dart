import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/core/app_state.dart';

/// Một thành viên cố định dùng chung cho các test (id đủ dạng UID để
/// `addFamilyMember(uid:)` chấp nhận mà không tra cứu Firestore).
const String kUid = 'IsJZEdvlR4Wp4dTXxEbd6Oeqcuy2';

FamilyMemberItem _member({String? nickname}) => FamilyMemberItem(
      id: kUid,
      name: 'Phạm Nguyên Vũ',
      relation: 'Người thân',
      avatarColor: const Color(0xFF1E88E5),
      location: const LatLng(21.0, 105.0),
      nickname: nickname,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('FamilyMemberItem.displayName (getter)', () {
    test('trả về nickname khi nickname hợp lệ (có trim)', () {
      final m = _member(nickname: '  Anh Vũ  ');
      expect(m.displayName, 'Anh Vũ');
      expect(m.displayName, isNot('Phạm Nguyên Vũ'));
    });

    test('trả về name khi nickname = null', () {
      final m = _member();
      expect(m.displayName, 'Phạm Nguyên Vũ');
      expect(m.nickname, isNull);
    });

    test('trả về name khi nickname là chuỗi rỗng hoặc chỉ có ký tự trắng', () {
      expect(_member(nickname: '').displayName, 'Phạm Nguyên Vũ');
      expect(_member(nickname: '   ').displayName, 'Phạm Nguyên Vũ');
    });

    test('trả về name khi nickname trùng đúng tên gốc', () {
      // Không cấm đặt trùng, nhưng displayName vẫn ổn định.
      expect(_member(nickname: 'Phạm Nguyên Vũ').displayName, 'Phạm Nguyên Vũ');
      expect(_member(nickname: 'Phạm Nguyên Vũ').hasNickname, isFalse);
      expect(_member(nickname: 'Bạn thân').hasNickname, isTrue);
    });
  });

  group('FamilyMemberItem.copyWith(nickname:)', () {
    test('set / giữ / clear nickname', () {
      final base = _member();
      expect(base.nickname, isNull);

      final withNick = base.copyWith(nickname: 'Tu Út');
      expect(withNick.nickname, 'Tu Út');
      expect(withNick.displayName, 'Tu Út');
      // Không chạm nickname -> giữ giá trị cũ
      expect(withNick.copyWith(battery: 90).nickname, 'Tu Út');
      // clearNickname -> reset về null
      expect(withNick.copyWith(clearNickname: true).nickname, isNull);
      expect(withNick.copyWith(clearNickname: true).displayName, 'Phạm Nguyên Vũ');
    });
  });

  group('AppState: lưu & xóa biệt danh (SharedPreferences)', () {
    setUp(() {
      // Ở shared_preferences >= 2.3, setMockInitialValues đã tự reset store mock.
      SharedPreferences.setMockInitialValues(const {});
    });

    /// Khởi tạo AppState + "thổi" sạch các microtask khởi động (auth fallback,
    /// load nickname fire-and-forget...) để event
    /// `_clearCurrentUserInvitationState()` (xóa `_familyMembers`) bắn ngay
    /// khi danh sách còn rỗng. Nếu không, event này sẽ bắn vào lần `await`
    /// đầu tiên sau khi đã add thành viên, làm test sai kết quả.
    Future<AppState> newStateWithMember({
      String name = 'Phạm Nguyên Vũ',
      String relation = 'Người thân',
    }) async {
      final state = AppState();
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      state.addFamilyMember(
        name: name,
        relation: relation,
        uid: kUid,
        status: MemberConnectionStatus.accepted,
      );
      return state;
    }

    test('setMemberNickname lưu persist + cập nhật member trong danh sách',
        () async {
      final state = await newStateWithMember();
      expect(state.familyMembers, hasLength(1));

      await state.setMemberNickname(kUid, 'Bạn thân');

      final member = state.familyMembers.single;
      expect(member.nickname, 'Bạn thân');
      expect(member.displayName, 'Bạn thân');
      // Tên gốc vẫn được giữ nguyên (không ghi đè lên Firestore)
      expect(member.name, 'Phạm Nguyên Vũ');

      // Kiểm tra giá trị persist trong SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString(AppState.memberNicknameKey(kUid)),
        'Bạn thân',
      );
    });

    test('setMemberNickname trim giá trị và cập nhật lại (đổi biệt danh)',
        () async {
      final state = await newStateWithMember(name: 'Vũ', relation: 'Bạn');

      await state.setMemberNickname(kUid, '  Tu  ');
      expect(state.familyMembers.single.nickname, 'Tu');

      await state.setMemberNickname(kUid, 'Tu Út');
      expect(state.familyMembers.single.nickname, 'Tu Út');
      expect(state.familyMembers.single.displayName, 'Tu Út');
    });

    test('truyền chuỗi trắng cho setMemberNickname tương đương xóa biệt danh',
        () async {
      final state = await newStateWithMember(name: 'Vũ', relation: 'Bạn');

      await state.setMemberNickname(kUid, 'Tu');
      await state.setMemberNickname(kUid, '   ');

      expect(state.familyMembers.single.nickname, isNull);
      expect(state.familyMembers.single.displayName, 'Vũ');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AppState.memberNicknameKey(kUid)), isNull);
    });

    test('clearMemberNickname xóa khỏi prefs và reset displayName về name',
        () async {
      final state = await newStateWithMember(name: 'Vũ', relation: 'Bạn');

      await state.setMemberNickname(kUid, 'Tu');
      await state.clearMemberNickname(kUid);

      final member = state.familyMembers.single;
      expect(member.nickname, isNull);
      expect(member.displayName, 'Vũ');
      expect(await state.getMemberNickname(kUid), isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AppState.memberNicknameKey(kUid)), isNull);
    });

    test('loadMemberNicknames nạp lại biệt danh đã lưu cho thành viên mới sync',
        () async {
      // Mô phỏng phiên app cũ đã lưu biệt danh 'Tu Út' cho thành viên này.
      SharedPreferences.setMockInitialValues({
        AppState.memberNicknameKey(kUid): 'Tu Út',
      });

      // Phiên mới: khởi tạo state + đồng bộ lại thành viên (nickname chưa nạp).
      final state = await newStateWithMember();

      // Nạp lại từ local storage -> biệt danh 'Tu Út' được đặt lên member.
      await state.loadMemberNicknames();

      expect(state.familyMembers.single.nickname, 'Tu Út');
      expect(state.familyMembers.single.displayName, 'Tu Út');
      expect(await state.getMemberNickname(kUid), 'Tu Út');
    });

    test('getMemberNickname trả null khi chưa từng đặt', () async {
      final state = await newStateWithMember();
      expect(await state.getMemberNickname(kUid), isNull);
      expect(await state.getMemberNickname(''), isNull);
    });
  });
}
