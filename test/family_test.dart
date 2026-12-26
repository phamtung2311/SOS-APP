import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/core/theme/app_theme.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/presentation/screens/chat_list_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_management_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_tasks_screen.dart';

import 'helper/fake_backend_client.dart';

class _FakeMemoryStorage extends SecureStorageService {
  final Map<String, String> _mem = {};

  @override
  bool get isKeystoreBacked => false;

  @override
  Future<void> saveUserPrivateKey(String uid, String val) async =>
      _mem['p_$uid'] = val;

  @override
  Future<String?> getUserPrivateKey(String uid) async => _mem['p_$uid'];

  @override
  Future<void> saveUserPublicKey(String uid, String val) async =>
      _mem['pub_$uid'] = val;

  @override
  Future<String?> getUserPublicKey(String uid) async => _mem['pub_$uid'];

  @override
  Future<void> deleteUserKeys(String uid) async {
    _mem.remove('p_$uid');
    _mem.remove('pub_$uid');
  }
}

const _parentUid = 'parentUid123456789012345678';
const _childUid = 'childUid1234567890123456789';
const _child2Uid = 'child2Uid123456789012345678';
const _outsiderUid = 'outsiderUid1234567890123456';

DateTime _todayAt(int hour, [int minute = 0]) {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day, hour, minute);
}

Map<String, dynamic> _familyJson({
  String myRole = 'parent',
  bool singleChild = false,
  bool noChildren = false,
  String? parentRelation = 'Bố',
}) => {
  'id': 'fam1',
  'name': 'Gia đình Tùng',
  'myRole': myRole,
  'members': [
    {
      'uid': _parentUid,
      'displayName': 'Bố Tùng',
      'email': 'bo@example.com',
      'photoUrl': null,
      'role': 'parent',
      'relation': parentRelation,
    },
    if (!noChildren)
      {
        'uid': _childUid,
        'displayName': 'Vũ',
        'email': 'vu@example.com',
        'photoUrl': null,
        'role': 'child',
        'relation': 'Con trai',
        'signalThresholdMinutes': 15,
      },
    if (!noChildren && !singleChild)
      {
        'uid': _child2Uid,
        'displayName': 'Tuấn',
        'email': 'tuan@example.com',
        'photoUrl': null,
        'role': 'child',
        'relation': 'Con trai',
      },
  ],
};

Map<String, dynamic> _alertJson() => {
  'id': 'alert1',
  'familyId': 'fam1',
  'childUid': _childUid,
  'type': 'safe_zone_exit',
  'title': 'Vũ đã ra khỏi vùng an toàn',
  'body': 'Vũ vừa rời khỏi "Trường học" lúc 11:42.',
  'metadata': {'zoneName': 'Trường học'},
  'createdAt': _todayAt(11, 42).toUtc().toIso8601String(),
  'readBy': <String>[],
};

Map<String, dynamic> _taskJson({String status = 'pending'}) => {
  'id': 'task1',
  'familyId': 'fam1',
  'createdBy': _parentUid,
  'assigneeUid': _childUid,
  'title': 'Ăn trưa',
  'description': 'Ăn xong nhớ rửa bát',
  'remindAt': _todayAt(12).toUtc().toIso8601String(),
  'dueAt': _todayAt(12, 30).toUtc().toIso8601String(),
  'repeat': 'daily',
  'status': status,
  'doneAt': null,
  'confirmedAt': null,
};

/// Mock API đúng hợp đồng /api/families... của backend.
class _FakeFamilyApi implements BackendApiClient {
  _FakeFamilyApi({
    this.myRole = 'parent',
    this.hasFamily = true,
    this.singleChild = false,
    this.noChildren = false,
    this.parentRelation = 'Bố',
    this.customMembers,
    this.protectionHealthMembers = const [],
    List<Map<String, dynamic>>? initialTasks,
  }) : tasks = initialTasks != null
           ? initialTasks.map((t) => Map<String, dynamic>.from(t)).toList()
           : [_taskJson(status: 'pending')];

  final String myRole;
  final bool hasFamily;
  final bool singleChild;
  final bool noChildren;
  final String? parentRelation;
  final List<Map<String, dynamic>>? customMembers;
  final List<Map<String, dynamic>> protectionHealthMembers;
  final List<String> calls = [];
  Map<String, dynamic>? lastPostBody;
  final List<Map<String, dynamic>> tasks;
  final List<Map<String, dynamic>> createdTasks = [];
  bool failNextMutationWithNetworkError = false;
  int _seq = 2;

  @override
  Future<Map<String, dynamic>> get(String path) async {
    calls.add('GET $path');
    return switch (path) {
      '/api/families/me' => {
        'families': hasFamily
            ? [
                {
                  ..._familyJson(
                    myRole: myRole,
                    singleChild: singleChild,
                    noChildren: noChildren,
                    parentRelation: parentRelation,
                  ),
                  if (customMembers != null) 'members': customMembers,
                },
              ]
            : [],
      },
      '/api/families/fam1/protection-health' => {
        'members': protectionHealthMembers,
      },
      '/api/families/fam1/alerts' => {
        'alerts': [_alertJson()],
      },
      '/api/families/fam1/tasks' => {
        'tasks': tasks.map((t) => Map<String, dynamic>.from(t)).toList(),
      },
      _ => {'ok': true},
    };
  }

  @override
  Future<Map<String, dynamic>> post(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    calls.add('POST $path');
    lastPostBody = body;
    if (failNextMutationWithNetworkError && path.contains('/tasks')) {
      failNextMutationWithNetworkError = false;
      throw Exception('SocketException: Network is unreachable');
    }
    if (path == '/api/families') {
      return {'family': _familyJson()};
    }
    if (path == '/api/families/join') {
      return {'family': _familyJson(myRole: 'child')};
    }
    if (path == '/api/families/fam1/invite-codes') {
      return {
        'code': '123456',
        'expiresAt': DateTime.now()
            .add(const Duration(hours: 24))
            .toUtc()
            .toIso8601String(),
        'role': body?['role'],
      };
    }
    if (path == '/api/families/fam1/tasks') {
      final task = {
        'id': 'task${_seq++}',
        'familyId': 'fam1',
        'createdBy': _parentUid,
        'assigneeUid': body?['assigneeUid'],
        'title': body?['title'],
        'description': body?['description'] ?? '',
        'category': body?['category'] ?? 'chore',
        'remindAt': body?['remindAt'],
        'dueAt': body?['dueAt'],
        'repeat': body?['repeat'] ?? 'none',
        'status': 'pending',
        'doneAt': null,
        'confirmedAt': null,
        'createdAt': DateTime.now().toUtc().toIso8601String(),
      };
      createdTasks.add(task);
      tasks.insert(0, task);
      return {'task': Map<String, dynamic>.from(task)};
    }
    if (path.endsWith('/done')) {
      final taskId = path.split('/')[5];
      final idx = tasks.indexWhere((t) => t['id'] == taskId);
      if (idx != -1) {
        tasks[idx] = {
          ...tasks[idx],
          'status': 'done',
          'doneAt': DateTime.now().toUtc().toIso8601String(),
        };
        return {'task': Map<String, dynamic>.from(tasks[idx])};
      }
      return {'task': _taskJson(status: 'done')};
    }
    if (path.endsWith('/confirm')) {
      final taskId = path.split('/')[5];
      final idx = tasks.indexWhere((t) => t['id'] == taskId);
      if (idx != -1) {
        tasks[idx] = {
          ...tasks[idx],
          'status': 'confirmed',
          'confirmedAt': DateTime.now().toUtc().toIso8601String(),
        };
        return {'task': Map<String, dynamic>.from(tasks[idx])};
      }
      return {'task': _taskJson(status: 'confirmed')};
    }
    if (path.contains('/alerts/') && path.endsWith('/read')) {
      return {'ok': true};
    }
    return {'ok': true};
  }

  @override
  Future<Map<String, dynamic>> put(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    calls.add('PUT $path');
    lastPostBody = body;
    return {'ok': true};
  }

  @override
  Future<Map<String, dynamic>> patch(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    calls.add('PATCH $path');
    lastPostBody = body;
    if (failNextMutationWithNetworkError && path.contains('/tasks/')) {
      failNextMutationWithNetworkError = false;
      throw Exception('SocketException: Network is unreachable');
    }
    if (path.contains('/tasks/')) {
      final taskId = path.split('/')[5];
      final idx = tasks.indexWhere((t) => t['id'] == taskId);
      if (idx != -1) {
        tasks[idx] = {...tasks[idx], ...?body};
        return {'task': Map<String, dynamic>.from(tasks[idx])};
      }
    }
    return {'ok': true};
  }

  @override
  Future<void> delete(String path) async {
    calls.add('DELETE $path');
    if (path.contains('/tasks/')) {
      final taskId = path.split('/')[5];
      tasks.removeWhere((t) => t['id'] == taskId);
    }
  }
}

Future<AppState> _pumpScreen(
  WidgetTester tester,
  Widget screen, {
  _FakeFamilyApi? api,
  ThemeMode themeMode = ThemeMode.light,
}) async {
  final state = AppState(apiClient: api ?? _FakeFamilyApi());
  await state.refreshFamilyData();
  await tester.pumpWidget(
    AppScope(
      state: state,
      child: MaterialApp(
        themeMode: themeMode,
        theme: ThemeData.light(useMaterial3: true),
        darkTheme: ThemeData.dark(useMaterial3: true),
        home: screen,
      ),
    ),
  );
  await tester.pumpAndSettle();
  return state;
}

void main() {
  group('Model gia đình', () {
    test('parse Family/FamilyMember/FamilyAlert/FamilyTask đúng hợp đồng', () {
      final family = Family.fromJson(_familyJson());
      expect(family.name, 'Gia đình Tùng');
      expect(family.iAmParent, isTrue);
      expect(family.parents.single.displayName, 'Bố Tùng');
      expect(family.children.map((m) => m.displayName), ['Vũ', 'Tuấn']);
      expect(family.children.first.roleLabel, 'Con');
      expect(family.children.first.signalThresholdMinutes, 15);

      final alert = FamilyAlert.fromJson(_alertJson());
      expect(alert.isSafeZoneExit, isTrue);
      expect(alert.typeLabel, 'Ra khỏi vùng an toàn');

      final signal = FamilyAlert.fromJson({
        ..._alertJson(),
        'type': 'signal_lost',
      });
      expect(signal.isSignalLost, isTrue);
      expect(signal.typeLabel, 'Mất tín hiệu định vị');

      final task = FamilyTask.fromJson(_taskJson());
      expect(task.title, 'Ăn trưa');
      expect(task.isForToday, isTrue);
      expect(task.repeatLabel, 'Lặp hằng ngày');
      expect(familyTimeLabel(task.remindAt), '12:00');
    });
  });

  group('AppState gia đình (mock API)', () {
    test('tải gia đình, vai trò, cảnh báo, việc hôm nay', () async {
      final api = _FakeFamilyApi();
      final state = AppState(apiClient: api);
      state.addFamilyMember(
        name: 'Vũ',
        // Dữ liệu cũ còn nhãn bạn bè phải bị thay bằng quan hệ gia đình.
        relation: 'Bạn thân',
        uid: _childUid,
        status: MemberConnectionStatus.accepted,
      );
      await state.refreshFamilyData();

      expect(state.hasFamily, isTrue);
      expect(state.isFamilyParentAccount, isTrue);
      expect(state.isFamilyChildAccount, isFalse);
      expect(state.latestFamilyAlert?.title, contains('ra khỏi vùng'));
      expect(state.todayFamilyTasks.single.title, 'Ăn trưa');
      expect(state.upcomingTodayFamilyTasks.single.title, 'Ăn trưa');
      // Vai trò gắn vào thành viên bản đồ/chat, nhãn bạn bè cũ bị thay.
      final member = state.findMemberById(_childUid)!;
      expect(member.familyRole, 'child');
      expect(member.relationLabel, 'Con trai');
      state.dispose();
    });

    test(
      'mã mời, ngưỡng mất tín hiệu, việc xong/xác nhận gọi đúng API',
      () async {
        final api = _FakeFamilyApi();
        final state = AppState(apiClient: api);
        await state.refreshFamilyData();

        final invite = await state.createFamilyInvite(role: 'child');
        expect(invite.code, '123456');
        expect(api.calls, contains('POST /api/families/fam1/invite-codes'));
        expect(api.lastPostBody?['role'], 'child');

        final signalError = await state.setChildSignalThreshold(_childUid, 30);
        expect(signalError, isNull);
        expect(
          api.calls,
          contains('PUT /api/families/fam1/members/$_childUid/signal-settings'),
        );
        expect(api.lastPostBody?['thresholdMinutes'], 30);
        expect(
          state.myFamily!.memberByUid(_childUid)!.signalThresholdMinutes,
          30,
        );

        final task = state.todayFamilyTasks.single;
        expect(await state.markFamilyTaskDone(task), isNull);
        expect(api.calls, contains('POST /api/families/fam1/tasks/task1/done'));
        expect(state.todayFamilyTasks.single.status, 'done');

        expect(
          await state.confirmFamilyTask(state.todayFamilyTasks.single),
          isNull,
        );
        expect(
          api.calls,
          contains('POST /api/families/fam1/tasks/task1/confirm'),
        );
        expect(state.todayFamilyTasks.single.status, 'confirmed');
        state.dispose();
      },
    );

    test('tài khoản con không tạm ẩn được vị trí', () async {
      final state = AppState(apiClient: _FakeFamilyApi(myRole: 'child'));
      await state.refreshFamilyData();
      expect(state.isFamilyChildAccount, isTrue);
      expect(await state.setGhostMode(const Duration(hours: 1)), isFalse);
      state.dispose();
    });
  });

  group('Màn hình gia đình', () {
    testWidgets('phụ huynh thấy thành viên gộp chung và tạo mã mời 6 số', (
      tester,
    ) async {
      final state = await _pumpScreen(tester, const FamilyManagementScreen());
      expect(find.text('Gia đình Tùng'), findsWidgets);
      expect(find.text('Thành viên gia đình (3)'), findsOneWidget);
      expect(find.byKey(const Key('family_members_container')), findsOneWidget);
      expect(find.text('Bố Tùng'), findsOneWidget);
      expect(find.text('Vũ'), findsOneWidget);
      // Không còn hiển thị email hoặc badge cấu hình mất tín hiệu trên danh sách chính.
      expect(find.text('bo@example.com'), findsNothing);
      expect(find.text('vu@example.com'), findsNothing);
      expect(find.textContaining('Mất tín hiệu >'), findsNothing);
      expect(find.textContaining('Bố · Phụ huynh'), findsNothing);
      expect(find.textContaining('Con trai · Con'), findsNothing);
      expect(find.byKey(const Key('add_family_member_btn')), findsOneWidget);
      expect(find.byKey(const Key('leave_family_btn')), findsNothing);

      // Danh sách gộp chung: thành viên thứ 3 nằm ngay trong cùng container.
      await tester.scrollUntilVisible(find.text('Tuấn'), 200);
      await tester.pumpAndSettle();
      expect(find.text('Tuấn'), findsOneWidget);

      // Chạm hàng Vũ mở Bottom Sheet chi tiết xem được Vai trò & Cấu hình mất tín hiệu.
      await tester.tap(find.byKey(const Key('family_member_row_$_childUid')));
      await tester.pumpAndSettle();
      expect(find.text('THÔNG TIN'), findsOneWidget);
      expect(find.text('vu@example.com'), findsOneWidget);
      expect(find.text('Con'), findsOneWidget);
      expect(find.text('BẢO VỆ'), findsOneWidget);
      expect(find.text('Báo khi mất tín hiệu: Sau 15 phút'), findsOneWidget);
      expect(find.text('QUẢN LÝ'), findsOneWidget);
      Navigator.of(tester.element(find.text('THÔNG TIN'))).pop();
      await tester.pumpAndSettle();

      // Phụ huynh thấy mục Vùng an toàn gia đình để setup Nhà riêng / Ông bà / Trường học.
      await tester.scrollUntilVisible(
        find.byKey(const Key('add_family_safe_zone_btn')),
        200,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('add_family_safe_zone_btn')), findsOneWidget);

      await tester.scrollUntilVisible(
        find.byKey(const Key('add_family_member_btn')),
        -200,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('add_family_member_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Thêm thành viên gia đình'), findsOneWidget);
      await tester.tap(find.byKey(const Key('create_invite_code_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('family_invite_code')), findsOneWidget);
      expect(find.text('123456'), findsOneWidget);
      state.dispose();
    });

    testWidgets(
      'danh sách thành viên mới: sắp xếp phụ huynh trước, pin/trạng thái thực tế, cảnh báo & phân quyền Bottom Sheet',
      (tester) async {
        final lostSince = DateTime.now().subtract(const Duration(minutes: 40));
        final api = _FakeFamilyApi(
          myRole: 'parent',
          customMembers: [
            // Cố tình đặt con trước phụ huynh trong payload API để kiểm tra tự sắp xếp Phụ huynh lên đầu.
            {
              'uid': _childUid,
              'displayName': 'Bé Vũ',
              'email': 'vu@example.com',
              'role': 'child',
              'relation': 'Con trai',
              'signalThresholdMinutes': 0,
            },
            {
              'uid': _parentUid,
              'displayName': 'Nguyễn Văn Hùng (M1)',
              'email': 'hung@example.com',
              'role': 'parent',
              'relation': 'Bố',
            },
            {
              'uid': _child2Uid,
              'displayName': 'Bé Tuấn',
              'email': 'tuan@example.com',
              'role': 'child',
              'relation': null, // Fallback về vai trò "Con"
              'signalThresholdMinutes': 30,
              'signalLostSince': lostSince.toUtc().toIso8601String(),
            },
          ],
          protectionHealthMembers: [
            {
              'uid': _childUid,
              'displayName': 'Bé Vũ',
              'familyRole': 'child',
              'status': 'degraded',
              'issues': [
                'battery_optimization_active',
                'background_location_missing',
                'raw_english_code_xyz',
              ],
            },
            {
              'uid': _parentUid,
              'displayName': 'Nguyễn Văn Hùng (M1)',
              'familyRole': 'parent',
              'status': 'healthy',
              'issues': <String>[],
            },
          ],
        );

        final crypto = CryptoService();
        final storage = _FakeMemoryStorage();
        final fakeRealtime = FakeRealtimeSocketService();
        final state = AppState(
          apiClient: api,
          cryptoService: crypto,
          secureStorage: storage,
          authService: AuthService(
            apiClient: api,
            cryptoService: crypto,
            secureStorage: storage,
          ),
          realtimeService: fakeRealtime,
          batteryLevelReader: () async => 18,
        );
        await state.signInWithTestAccount(
          email: 'hung@example.com',
          displayName: 'Nguyễn Văn Hùng (M1)',
          uid: _parentUid,
        );
        await state.refreshFamilyData();
        await state.protectionHealthService.fetchFamilyProtectionHealth('fam1');
        state.addFamilyMember(
          name: 'Bé Vũ',
          relation: 'Con trai',
          uid: _childUid,
          status: MemberConnectionStatus.accepted,
        );

        await tester.pumpWidget(
          AppScope(
            state: state,
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              darkTheme: AppTheme.darkTheme,
              home: const FamilyManagementScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Một section duy nhất "Thành viên gia đình (3)" & Phụ huynh xếp trước Con.
        expect(find.text('Thành viên gia đình (3)'), findsOneWidget);
        final parentY = tester
            .getTopLeft(find.byKey(const Key('family_member_row_$_parentUid')))
            .dy;
        final childY = tester
            .getTopLeft(find.byKey(const Key('family_member_row_$_childUid')))
            .dy;
        expect(parentY, lessThan(childY));

        // 2. Dòng chính chỉ hiện displayName (giữ nguyên hậu tố (M1)), "Bạn" chuyển xuống dòng phụ "Bố · Bạn".
        expect(find.text('Nguyễn Văn Hùng (M1)'), findsOneWidget);
        expect(find.text('Nguyễn Văn Hùng (M1) (Bạn)'), findsNothing);
        expect(find.text('Bố · Bạn'), findsOneWidget);
        expect(find.text('Con trai'), findsOneWidget);
        expect(find.text('18%'), findsOneWidget);
        expect(find.text('—'), findsWidgets);
        expect(find.text('Mất tín hiệu'), findsOneWidget);
        // Không có badge "Bảo vệ ổn" cho phụ huynh healthy, nhưng có icon khiên cảnh báo cho Bé Vũ degraded.
        expect(find.text('Bảo vệ ổn'), findsNothing);
        expect(
          find.byKey(const Key('member_health_warning_$_childUid')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('member_health_warning_$_parentUid')),
          findsNothing,
        );
        // Không còn menu 3 chấm cũ trên hàng.
        expect(
          find.byKey(const Key('family_member_menu_$_childUid')),
          findsNothing,
        );

        // 2b. Kiểm tra trạng thái kết nối thực tế (Connected -> xanh; Undetermined -> xám; Offline -> xám + Mất kết nối mạng, phân biệt với Mất tín hiệu định vị đỏ).
        Color dotColorOf(String uid) {
          final box =
              tester
                      .widget<Container>(
                        find.byKey(Key('member_status_dot_$uid')),
                      )
                      .decoration!
                  as BoxDecoration;
          return box.color!;
        }

        // Đang kết nối thực sự -> chấm xanh.
        expect(dotColorOf(_parentUid), AppColors.safeGreen);

        // Chưa xác định kết nối -> không mặc định chấm xanh.
        fakeRealtime.setConnectionStateForTest(null);
        state.notifyListeners();
        await tester.pumpAndSettle();
        expect(dotColorOf(_parentUid), AppColors.iconInactive);

        // Mất kết nối mạng thực sự -> chấm xám + "Bố · Bạn · Mất kết nối", trong khi con mất tín hiệu watchdog vẫn là chấm đỏ + "Mất tín hiệu".
        fakeRealtime.setConnectionStateForTest(false);
        await tester.pumpAndSettle();
        expect(dotColorOf(_parentUid), AppColors.iconInactive);
        expect(find.text('Bố · Bạn · Mất kết nối'), findsOneWidget);
        expect(dotColorOf(_child2Uid), AppColors.danger);
        expect(find.text('Mất tín hiệu'), findsOneWidget);

        // Khôi phục kết nối thực sự.
        fakeRealtime.setConnectionStateForTest(true);
        await tester.pumpAndSettle();
        expect(dotColorOf(_parentUid), AppColors.safeGreen);
        expect(find.text('Bố · Bạn'), findsOneWidget);

        // 3. Phụ huynh xem chính mình: chỉ có "Đổi xưng hô (Bố / Mẹ)", không có xóa chính mình.
        await tester.tap(
          find.byKey(const Key('family_member_row_$_parentUid')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Đổi xưng hô (Bố / Mẹ)'), findsOneWidget);
        expect(
          find.byKey(const Key('member_action_remove_$_parentUid')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('member_action_signal_$_parentUid')),
          findsNothing,
        );
        Navigator.of(tester.element(find.text('THÔNG TIN'))).pop();
        await tester.pumpAndSettle();

        // 4. Phụ huynh xem con: cảnh báo bảo vệ đã Việt hóa hoàn toàn (không còn "kill nền" hay mã nội bộ).
        await tester.tap(find.byKey(const Key('family_member_row_$_childUid')));
        await tester.pumpAndSettle();
        expect(find.text('Báo khi mất tín hiệu: Đã tắt'), findsOneWidget);
        expect(find.textContaining('kill nền'), findsNothing);
        expect(
          find.textContaining('background_location_missing'),
          findsNothing,
        );
        expect(
          find.textContaining('battery_optimization_active'),
          findsNothing,
        );
        expect(find.textContaining('raw_english_code_xyz'), findsNothing);
        expect(
          find.text(
            'Chế độ tiết kiệm pin có thể làm gián đoạn cập nhật vị trí.',
          ),
          findsOneWidget,
        );
        expect(
          find.text('Chưa cho phép ứng dụng truy cập vị trí khi chạy nền.'),
          findsOneWidget,
        );
        // Đổi ngưỡng mất tín hiệu từ Bottom Sheet (cuộn xuống nhóm QUẢN LÝ) -> hộp thoại -> lưu 30 phút.
        await tester.ensureVisible(
          find.byKey(const Key('member_action_signal_$_childUid')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('member_action_signal_$_childUid')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('30 phút'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('save_signal_threshold_btn')));
        await tester.pumpAndSettle();
        expect(
          api.calls,
          contains('PUT /api/families/fam1/members/$_childUid/signal-settings'),
        );

        // Mở lại chi tiết xác nhận đã đổi thành "Báo khi mất tín hiệu: Sau 30 phút" và kiểm tra xác nhận xóa.
        await tester.tap(find.byKey(const Key('family_member_row_$_childUid')));
        await tester.pumpAndSettle();
        expect(find.text('Báo khi mất tín hiệu: Sau 30 phút'), findsOneWidget);
        await tester.ensureVisible(
          find.byKey(const Key('member_action_remove_$_childUid')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('member_action_remove_$_childUid')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Xóa khỏi gia đình?'), findsOneWidget);
        await tester.tap(find.text('Hủy'));
        await tester.pumpAndSettle();
        expect(
          api.calls.where((c) => c.startsWith('DELETE /api/families/')),
          isEmpty,
        );
        await tester.pumpWidget(const SizedBox.shrink());
        state.dispose();
      },
    );

    testWidgets(
      'tài khoản con xem phụ huynh không lộ nhóm BẢO VỆ/QUẢN LÝ; Dark Mode + màn 360dp + textScale lớn không overflow',
      (tester) async {
        tester.view.physicalSize = const Size(360, 760);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final childApi = _FakeFamilyApi(
          myRole: 'child',
          customMembers: [
            {
              'uid': _parentUid,
              'displayName':
                  'Nguyễn Hoàng Phương Thảo Trang Anh Phụ Huynh Rất Dài',
              'email': 'phuongthao.parent.longemail@example.com',
              'role': 'parent',
              'relation': 'Mẹ',
            },
            {
              'uid': _childUid,
              'displayName': 'Trần Thị Lan Hương Con Gái Tên Dài',
              'email': 'lanhuong@example.com',
              'role': 'child',
              'relation': 'Con gái',
              'isGhost': true,
            },
          ],
          protectionHealthMembers: [
            {
              'uid': _parentUid,
              'displayName': 'Mẹ',
              'familyRole': 'parent',
              'status': 'critical',
              'issues': ['gps_disabled'],
            },
          ],
        );

        final crypto = CryptoService();
        final storage = _FakeMemoryStorage();
        final state = AppState(
          apiClient: childApi,
          cryptoService: crypto,
          secureStorage: storage,
          authService: AuthService(
            apiClient: childApi,
            cryptoService: crypto,
            secureStorage: storage,
          ),
          realtimeService: FakeRealtimeSocketService(),
        );
        await state.signInWithTestAccount(
          email: 'lanhuong@example.com',
          displayName: 'Trần Thị Lan Hương Con Gái Tên Dài',
          uid: _childUid,
        );
        await state.refreshFamilyData();
        await state.protectionHealthService.fetchFamilyProtectionHealth('fam1');

        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.35)),
            child: AppScope(
              state: state,
              child: MaterialApp(
                themeMode: ThemeMode.dark,
                theme: AppTheme.lightTheme,
                darkTheme: AppTheme.darkTheme,
                home: const FamilyManagementScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Tên dài trên màn 360dp + textScale 1.35 cho phép tối đa 2 dòng, không cắt sớm ở 1 dòng và giữ font 16sp.
        final parentNameText = tester.widget<Text>(
          find.text('Nguyễn Hoàng Phương Thảo Trang Anh Phụ Huynh Rất Dài'),
        );
        expect(parentNameText.maxLines, 2);
        expect(parentNameText.style?.fontSize, 16);

        // Con không được xem cảnh báo sức khỏe bảo vệ của phụ huynh trên danh sách.
        expect(
          find.byKey(const Key('member_health_warning_$_parentUid')),
          findsNothing,
        );

        // Con chạm xem chi tiết phụ huynh: chỉ có THÔNG TIN, không có BẢO VỆ và không có QUẢN LÝ.
        await tester.ensureVisible(
          find.byKey(const Key('family_member_row_$_parentUid')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const Key('family_member_row_$_parentUid')),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('THÔNG TIN'), findsOneWidget);
        expect(
          find.text('phuongthao.parent.longemail@example.com'),
          findsOneWidget,
        );
        expect(find.text('BẢO VỆ'), findsNothing);
        expect(find.text('QUẢN LÝ'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
        state.dispose();
      },
    );

    testWidgets('chưa có gia đình: tạo gia đình hoặc nhập mã mời', (
      tester,
    ) async {
      final state = await _pumpScreen(
        tester,
        const FamilyManagementScreen(),
        api: _FakeFamilyApi(hasFamily: false),
      );
      // Onboarding là một card có Segmented Toggle 2 tab: mặc định tab
      // tạo gia đình, bấm tab còn lại mới hiện form nhập mã mời.
      expect(find.byKey(const Key('family_onboarding_toggle')), findsOneWidget);
      expect(find.text('Tạo gia đình của bạn'), findsOneWidget);
      expect(find.byKey(const Key('family_name_field')), findsOneWidget);
      expect(find.byKey(const Key('create_family_btn')), findsOneWidget);
      expect(find.byKey(const Key('join_family_code_field')), findsNothing);

      await tester.tap(find.text('Nhập mã mời'));
      await tester.pumpAndSettle();
      expect(find.text('Tham gia bằng mã mời'), findsOneWidget);
      expect(find.byKey(const Key('join_family_code_field')), findsOneWidget);
      expect(find.byKey(const Key('join_family_btn')), findsOneWidget);
      state.dispose();
    });

    testWidgets(
      'con thấy gia đình, không có nút rời và không có nút thêm thành viên',
      (tester) async {
        final state = await _pumpScreen(
          tester,
          const FamilyManagementScreen(),
          api: _FakeFamilyApi(myRole: 'child'),
        );
        expect(find.byKey(const Key('add_family_member_btn')), findsNothing);
        expect(find.byKey(const Key('leave_family_btn')), findsNothing);
        await tester.scrollUntilVisible(
          find.byKey(const Key('child_cannot_leave_notice')),
          200,
        );
        expect(
          find.byKey(const Key('child_cannot_leave_notice')),
          findsOneWidget,
        );
        state.dispose();
      },
    );

    testWidgets('lịch sử cảnh báo hiện con ra khỏi vùng an toàn', (
      tester,
    ) async {
      final state = await _pumpScreen(tester, const FamilyAlertsScreen());
      expect(find.text('Cảnh báo gia đình'), findsOneWidget);
      expect(find.text('Vũ đã ra khỏi vùng an toàn'), findsOneWidget);
      expect(find.textContaining('Trường học'), findsWidgets);
      state.dispose();
    });
  });

  group('Việc nhà (Redesign)', () {
    testWidgets(
      'TEST 01 & 02: phụ huynh thấy empty state, chọn chip Phơi quần áo, tự chọn 1 con và giao việc chuẩn payload',
      (tester) async {
        final api = _FakeFamilyApi(singleChild: true, initialTasks: const []);
        final state = await _pumpScreen(
          tester,
          const FamilyTasksScreen(),
          api: api,
        );
        expect(find.text('Việc nhà'), findsOneWidget);
        expect(find.text('Chưa có việc nhà'), findsOneWidget);
        expect(
          find.text('Giao một việc nhỏ để con cùng phụ giúp gia đình.'),
          findsOneWidget,
        );
        expect(find.byKey(const Key('create_task_btn')), findsOneWidget);
        // Không còn hero card, bộ lọc hay cảnh báo lồng vào màn Việc nhà.
        expect(
          find.byKey(const Key('today_tasks_progress_card')),
          findsNothing,
        );
        expect(find.byKey(const Key('tasks_latest_alert')), findsNothing);

        await tester.tap(find.byKey(const Key('create_task_btn')));
        await tester.pumpAndSettle();
        expect(find.text('Giao việc nhà'), findsWidgets);

        // Mặc định ô nhập để trống (không điền sẵn "Ăn trưa").
        final field = tester.widget<TextField>(
          find.byKey(const Key('task_title_field')),
        );
        expect(field.controller?.text, isEmpty);

        // Chạm chip gợi ý "Phơi quần áo".
        await tester.tap(find.byKey(const Key('task_suggestion_Phơi quần áo')));
        await tester.pumpAndSettle();
        expect(field.controller?.text, 'Phơi quần áo');

        // Gia đình 1 con tự chọn sẵn -> nút Giao việc đã sẵn sàng.
        await tester.tap(find.byKey(const Key('save_task_btn')));
        await tester.pumpAndSettle();

        expect(api.calls, contains('POST /api/families/fam1/tasks'));
        final body = api.createdTasks.single;
        expect(body['title'], 'Phơi quần áo');
        expect(body['assigneeUid'], _childUid);
        expect(body['category'], 'chore');
        expect(body['description'], '');
        expect(body['repeat'], 'none');
        expect(body['remindAt'], isNull);
        expect(body['dueAt'], isNull);
        expect(find.text('Đã giao việc cho Vũ.'), findsOneWidget);
        expect(find.text('Cần làm · 1'), findsOneWidget);
        expect(find.text('Phơi quần áo'), findsOneWidget);
        state.dispose();
      },
    );

    testWidgets(
      'TEST 03 & 04: con thấy việc kèm quan hệ người giao, tích hoàn thành chuyển Đã xong, phụ huynh không còn nút Khen con',
      (tester) async {
        final chore = {
          'id': 'chore1',
          'familyId': 'fam1',
          'createdBy': _parentUid,
          'assigneeUid': _childUid,
          'title': 'Phơi quần áo',
          'description': '',
          'category': 'chore',
          'remindAt': null,
          'dueAt': null,
          'repeat': 'none',
          'status': 'pending',
          'doneAt': null,
          'confirmedAt': null,
          'createdAt': _todayAt(15, 15).toUtc().toIso8601String(),
        };
        final childApi = _FakeFamilyApi(myRole: 'child', initialTasks: [chore]);
        final childState = await _pumpScreen(
          tester,
          const FamilyTasksScreen(),
          api: childApi,
        );

        // Con không có nút Giao việc nhà hay menu sửa/xóa.
        expect(find.byKey(const Key('create_task_btn')), findsNothing);
        expect(find.byKey(const Key('task_menu_chore1')), findsNothing);
        expect(find.text('Cần làm · 1'), findsOneWidget);
        expect(find.text('Phơi quần áo'), findsOneWidget);
        expect(find.text('Bố giao · 15:15'), findsOneWidget);

        await tester.tap(find.byKey(const Key('task_done_chore1')));
        await tester.pumpAndSettle();

        expect(
          childApi.calls,
          contains('POST /api/families/fam1/tasks/chore1/done'),
        );
        expect(find.text('Đã làm xong!'), findsOneWidget);
        expect(find.text('Đã làm xong hết rồi!'), findsOneWidget);
        expect(find.text('Đã xong · 1'), findsOneWidget);
        childState.dispose();

        // Phụ huynh thấy việc đã hoàn thành, không còn nút Khen con.
        final parentApi = _FakeFamilyApi(
          myRole: 'parent',
          initialTasks: [
            {
              ...chore,
              'status': 'done',
              'doneAt': _todayAt(15, 25).toUtc().toIso8601String(),
            },
          ],
        );
        final parentState = await _pumpScreen(
          tester,
          const FamilyTasksScreen(),
          api: parentApi,
        );
        expect(find.text('Đã xong · 1'), findsOneWidget);
        expect(find.text('Phơi quần áo'), findsOneWidget);
        expect(find.text('Vũ · 15:25'), findsOneWidget);
        expect(find.text('Khen con'), findsNothing);
        expect(find.byKey(const Key('task_confirm_chore1')), findsNothing);
        parentState.dispose();
      },
    );

    testWidgets(
      'TEST 05, 06, 07 & 08: nhiều con không tự chọn, nhập tay Quét nhà, sửa việc và xóa việc có xác nhận',
      (tester) async {
        final api = _FakeFamilyApi(singleChild: false, initialTasks: const []);
        final state = await _pumpScreen(
          tester,
          const FamilyTasksScreen(),
          api: api,
        );

        await tester.tap(find.byKey(const Key('create_task_btn')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('task_title_field')),
          '  Quét nhà  ',
        );
        await tester.pumpAndSettle();

        // Có 2 con -> chưa chọn con thì nút Giao việc phải bị vô hiệu hóa.
        final saveDisabled = tester.widget<FilledButton>(
          find.byKey(const Key('save_task_btn')),
        );
        expect(saveDisabled.onPressed, isNull);

        // Chọn con Tuấn.
        await tester.tap(find.byKey(const Key('task_assignee_$_child2Uid')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('save_task_btn')));
        await tester.pumpAndSettle();

        expect(api.createdTasks.single['title'], 'Quét nhà');
        expect(api.createdTasks.single['assigneeUid'], _child2Uid);
        final taskId = api.createdTasks.single['id'] as String;

        // Sửa việc qua menu ba chấm.
        await tester.tap(find.byKey(Key('task_menu_$taskId')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('task_edit_$taskId')));
        await tester.pumpAndSettle();
        expect(find.text('Sửa việc nhà'), findsOneWidget);
        expect(find.text('Lưu thay đổi'), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('task_title_field')),
          'Quét nhà phòng khách',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('save_task_btn')));
        await tester.pumpAndSettle();

        expect(api.calls, contains('PATCH /api/families/fam1/tasks/$taskId'));
        expect(find.text('Quét nhà phòng khách'), findsOneWidget);

        // Xóa việc qua hộp thoại xác nhận.
        await tester.tap(find.byKey(Key('task_menu_$taskId')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('task_delete_$taskId')));
        await tester.pumpAndSettle();
        expect(find.text('Xóa việc này?'), findsOneWidget);
        expect(
          find.text('Bạn có muốn xóa việc ‘Quét nhà phòng khách’ không?'),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('confirm_delete_ok_btn')));
        await tester.pumpAndSettle();

        expect(api.calls, contains('DELETE /api/families/fam1/tasks/$taskId'));
        expect(find.text('Chưa có việc nhà'), findsOneWidget);
        state.dispose();
      },
    );

    testWidgets(
      'TEST 09 & Tab Gia đình: việc chưa xong từ hôm trước + overdue cũ vẫn tính vào Việc cần làm & badge, không đếm done/confirmed/thuốc',
      (tester) async {
        final yesterday = DateTime.now().subtract(const Duration(days: 1));
        final api = _FakeFamilyApi(
          initialTasks: [
            {
              'id': 'chore_yesterday',
              'familyId': 'fam1',
              'createdBy': _parentUid,
              'assigneeUid': _childUid,
              'title': 'Đổ rác',
              'category': 'chore',
              'status': 'pending',
              'createdAt': yesterday.toUtc().toIso8601String(),
            },
            {
              'id': 'legacy_overdue',
              'familyId': 'fam1',
              'createdBy': _parentUid,
              'assigneeUid': _child2Uid,
              'title': 'Rửa bát',
              'category': 'chore',
              'status': 'overdue',
              'dueAt': yesterday.toUtc().toIso8601String(),
              'createdAt': yesterday.toUtc().toIso8601String(),
            },
            {
              'id': 'chore_done',
              'familyId': 'fam1',
              'createdBy': _parentUid,
              'assigneeUid': _childUid,
              'title': 'Tưới cây',
              'category': 'chore',
              'status': 'done',
              'doneAt': DateTime.now().toUtc().toIso8601String(),
            },
            {
              'id': 'med_task',
              'familyId': 'fam1',
              'createdBy': _parentUid,
              'assigneeUid': _childUid,
              'title': 'Uống thuốc: Vitamin D3',
              'category': 'medicine',
              'status': 'pending',
              'remindAt': _todayAt(9).toUtc().toIso8601String(),
              'dueAt': _todayAt(9).toUtc().toIso8601String(),
              'repeat': 'daily',
            },
          ],
        );

        final state = await _pumpScreen(
          tester,
          const FamilyManagementScreen(),
          api: api,
        );

        // Chỉ tính 2 việc nhà chưa xong (chore_yesterday + legacy_overdue);
        // bỏ qua chore_done và med_task (thuốc).
        expect(state.pendingHouseholdTaskCount, 2);
        expect(state.todayMedicationTasks.length, 1);
        final statFinder = find.byKey(const Key('family_stat_tasks_today'));
        expect(
          find.descendant(of: statFinder, matching: find.text('Việc cần làm')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: statFinder, matching: find.text('2')),
          findsOneWidget,
        );
        final entryFinder = find.byKey(const Key('family_tasks_entry'));
        expect(
          find.descendant(of: entryFinder, matching: find.text('2')),
          findsOneWidget,
        );
        state.dispose();
      },
    );

    testWidgets(
      'TEST 11, 12 & 13: mất mạng giữ nguyên nội dung nhập & không báo thành công giả; realtime dedup; Dark Mode & màn hình nhỏ không overflow',
      (tester) async {
        final api = _FakeFamilyApi(singleChild: true, initialTasks: const []);
        api.failNextMutationWithNetworkError = true;

        tester.view.physicalSize = const Size(320, 568);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final state = await _pumpScreen(
          tester,
          const FamilyTasksScreen(),
          api: api,
          themeMode: ThemeMode.dark,
        );

        await tester.tap(find.byKey(const Key('create_task_btn')));
        await tester.pumpAndSettle();
        const longTitle =
            'Dọn dẹp lại giá sách, bàn học và phơi quần áo ngoài ban công buổi chiều';
        await tester.enterText(
          find.byKey(const Key('task_title_field')),
          longTitle,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('save_task_btn')));
        await tester.pumpAndSettle();

        // Lỗi mạng -> giữ nguyên sheet & nội dung đã nhập, hiện thông báo tiếng Việt thân thiện.
        expect(find.byKey(const Key('task_sheet_error')), findsOneWidget);
        expect(find.textContaining('SocketException'), findsNothing);
        final field = tester.widget<TextField>(
          find.byKey(const Key('task_title_field')),
        );
        expect(field.controller?.text, longTitle);
        expect(state.pendingHouseholdTaskCount, 0);

        // Thử lại khi có mạng -> thành công.
        await tester.ensureVisible(find.byKey(const Key('save_task_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('save_task_btn')));
        await tester.pumpAndSettle();
        expect(state.pendingHouseholdTaskCount, 1);

        // Dedup khi WebSocket trả về cùng taskId với REST.
        final createdId = state.pendingHouseholdTasks.single.id;
        state.simulateFamilyTask({
          'task': {
            'id': createdId,
            'familyId': 'fam1',
            'createdBy': _parentUid,
            'assigneeUid': _childUid,
            'title': longTitle,
            'category': 'chore',
            'status': 'pending',
          },
        });
        await tester.pumpAndSettle();
        expect(state.pendingHouseholdTaskCount, 1);

        // Xóa realtime qua deletedTaskId.
        state.simulateFamilyTask({'task': null, 'deletedTaskId': createdId});
        await tester.pumpAndSettle();
        expect(state.pendingHouseholdTaskCount, 0);
        state.dispose();
      },
    );

    testWidgets(
      'gia đình chưa có con hiện hướng dẫn và khóa nút Giao việc; fallback tên người giao khi thiếu quan hệ',
      (tester) async {
        final noChildApi = _FakeFamilyApi(
          noChildren: true,
          initialTasks: const [],
        );
        final parentState = await _pumpScreen(
          tester,
          const FamilyTasksScreen(),
          api: noChildApi,
        );
        await tester.tap(find.byKey(const Key('create_task_btn')));
        await tester.pumpAndSettle();
        expect(
          find.text('Hãy thêm con vào gia đình để bắt đầu giao việc.'),
          findsOneWidget,
        );
        await tester.enterText(
          find.byKey(const Key('task_title_field')),
          'Đổ rác',
        );
        await tester.pumpAndSettle();
        final btn = tester.widget<FilledButton>(
          find.byKey(const Key('save_task_btn')),
        );
        expect(btn.onPressed, isNull);
        parentState.dispose();

        // Con với phụ huynh không có trường relation -> fallback tên người giao, không hardcode Bố/Mẹ.
        final childApi = _FakeFamilyApi(
          myRole: 'child',
          parentRelation: null,
          initialTasks: [
            {
              'id': 'chore_fallback',
              'familyId': 'fam1',
              'createdBy': _parentUid,
              'assigneeUid': _childUid,
              'title': 'Tưới cây',
              'category': 'chore',
              'status': 'pending',
              'createdAt': _todayAt(16, 5).toUtc().toIso8601String(),
            },
          ],
        );
        final childState = await _pumpScreen(
          tester,
          const FamilyTasksScreen(),
          api: childApi,
        );
        expect(find.text('Bố Tùng giao · 16:05'), findsOneWidget);
        childState.dispose();
      },
    );
  });

  group('Chat chỉ trong gia đình', () {
    testWidgets('người ngoài gia đình không hiện, có thẻ Nhóm gia đình', (
      tester,
    ) async {
      final api = _FakeFamilyApi();
      final state = AppState(apiClient: api);
      await state.refreshFamilyData();
      state.addFamilyMember(
        name: 'Vũ',
        relation: 'Con trai',
        uid: _childUid,
        status: MemberConnectionStatus.accepted,
      );
      state.addFamilyMember(
        name: 'Người Ngoài',
        relation: 'Người thân',
        uid: _outsiderUid,
        status: MemberConnectionStatus.accepted,
      );
      await tester.pumpWidget(
        AppScope(
          state: state,
          child: const MaterialApp(home: ChatListScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('chat_family_group_card')), findsOneWidget);
      expect(find.text('Nhóm gia đình'), findsOneWidget);
      expect(find.text('Người Ngoài'), findsNothing);
      expect(find.text('Vũ'), findsWidgets);
      state.dispose();
    });
  });
}
