import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/presentation/screens/chat_list_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_alerts_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_management_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_tasks_screen.dart';

const _parentUid = 'parentUid123456789012345678';
const _childUid = 'childUid1234567890123456789';
const _child2Uid = 'child2Uid123456789012345678';
const _outsiderUid = 'outsiderUid1234567890123456';

DateTime _todayAt(int hour, [int minute = 0]) {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day, hour, minute);
}

Map<String, dynamic> _familyJson({String myRole = 'parent'}) => {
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
      'relation': 'Bố',
    },
    {
      'uid': _childUid,
      'displayName': 'Vũ',
      'email': 'vu@example.com',
      'photoUrl': null,
      'role': 'child',
      'relation': 'Con trai',
      'signalThresholdMinutes': 15,
    },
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
  _FakeFamilyApi({this.myRole = 'parent', this.hasFamily = true});

  final String myRole;
  final bool hasFamily;
  final List<String> calls = [];
  Map<String, dynamic>? lastPostBody;
  String taskStatus = 'pending';
  final List<Map<String, dynamic>> createdTasks = [];

  @override
  Future<Map<String, dynamic>> get(String path) async {
    calls.add('GET $path');
    return switch (path) {
      '/api/families/me' => {
        'families': hasFamily ? [_familyJson(myRole: myRole)] : [],
      },
      '/api/families/fam1/alerts' => {
        'alerts': [_alertJson()],
      },
      '/api/families/fam1/tasks' => {
        'tasks': [_taskJson(status: taskStatus), ...createdTasks],
      },
      _ => throw NotFoundException(404, 'Unknown GET $path'),
    };
  }

  @override
  Future<Map<String, dynamic>> post(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    calls.add('POST $path');
    lastPostBody = body;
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
        'id': 'task${createdTasks.length + 2}',
        'familyId': 'fam1',
        'createdBy': _parentUid,
        'assigneeUid': body?['assigneeUid'],
        'title': body?['title'],
        'description': body?['description'],
        'remindAt': body?['remindAt'],
        'dueAt': body?['dueAt'],
        'repeat': body?['repeat'],
        'status': 'pending',
        'doneAt': null,
        'confirmedAt': null,
      };
      createdTasks.add(task);
      return {'task': task};
    }
    if (path.endsWith('/done')) {
      taskStatus = 'done';
      return {'task': _taskJson(status: 'done')};
    }
    if (path.endsWith('/confirm')) {
      taskStatus = 'confirmed';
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
    return {'ok': true};
  }

  @override
  Future<void> delete(String path) async {
    calls.add('DELETE $path');
  }
}

Future<AppState> _pumpScreen(
  WidgetTester tester,
  Widget screen, {
  _FakeFamilyApi? api,
}) async {
  final state = AppState(apiClient: api ?? _FakeFamilyApi());
  await state.refreshFamilyData();
  await tester.pumpWidget(
    AppScope(
      state: state,
      child: MaterialApp(home: screen),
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
    testWidgets('phụ huynh thấy thành viên kèm vai trò và tạo mã mời 6 số', (
      tester,
    ) async {
      final state = await _pumpScreen(tester, const FamilyManagementScreen());
      expect(find.text('Gia đình Tùng'), findsWidgets);
      expect(find.text('Bố Tùng'), findsOneWidget);
      expect(find.text('Phụ huynh'), findsWidgets);
      expect(find.text('Vũ'), findsOneWidget);
      expect(find.byKey(const Key('add_family_member_btn')), findsOneWidget);
      expect(find.byKey(const Key('leave_family_btn')), findsNothing);

      // Danh sách tách PHỤ HUYNH / CON: thành viên cuối nằm dưới màn hình,
      // cuộn xuống mới thấy.
      await tester.scrollUntilVisible(find.text('Tuấn'), 200);
      await tester.pumpAndSettle();
      expect(find.text('Tuấn'), findsOneWidget);
      expect(find.text('Con'), findsWidgets);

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

    testWidgets('con thấy gia đình, không có nút rời và không có nút thêm thành viên', (
      tester,
    ) async {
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
      expect(find.byKey(const Key('child_cannot_leave_notice')), findsOneWidget);
      state.dispose();
    });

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

  group('Việc nhà', () {
    testWidgets('phụ huynh thấy việc ăn trưa 12:00 + cảnh báo, giao việc mới', (
      tester,
    ) async {
      final api = _FakeFamilyApi();
      final state = await _pumpScreen(
        tester,
        const FamilyTasksScreen(),
        api: api,
      );
      expect(find.text('Việc nhà'), findsWidgets);
      expect(find.byKey(const Key('tasks_latest_alert')), findsOneWidget);
      expect(find.text('Ăn trưa'), findsOneWidget);
      expect(find.textContaining('Nhắc 12:00'), findsOneWidget);
      expect(find.byKey(const Key('task_remind_task1')), findsNothing);
      expect(find.byKey(const Key('task_edit_task1')), findsOneWidget);
      expect(find.byKey(const Key('task_delete_task1')), findsOneWidget);

      await tester.tap(find.byKey(const Key('create_task_fab')));
      await tester.pumpAndSettle();
      expect(find.text('Giao việc cho con'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('task_title_field')),
        'Học bài',
      );
      await tester.ensureVisible(find.byKey(const Key('save_task_btn')));
      await tester.tap(find.byKey(const Key('save_task_btn')));
      await tester.pumpAndSettle();
      expect(api.calls, contains('POST /api/families/fam1/tasks'));
      expect(api.createdTasks.single['title'], 'Học bài');
      expect(api.createdTasks.single['assigneeUid'], _childUid);
      expect(api.createdTasks.single['repeat'], 'daily');
      expect(
        DateTime.parse(api.createdTasks.single['remindAt'] as String)
            .toLocal()
            .hour,
        12,
      );
      state.dispose();
    });

    testWidgets('con bấm Đã xong, phụ huynh xác nhận', (tester) async {
      // Con: nút Đã xong.
      final childState = await _pumpScreen(
        tester,
        const FamilyTasksScreen(),
        api: _FakeFamilyApi(myRole: 'child'),
      );
      expect(find.byKey(const Key('task_done_task1')), findsOneWidget);
      await tester.tap(find.byKey(const Key('task_done_task1')));
      await tester.pumpAndSettle();
      expect(find.text('Con đã làm xong'), findsOneWidget);
      childState.dispose();

      // Phụ huynh: việc đã xong -> nút Xác nhận.
      final parentApi = _FakeFamilyApi()..taskStatus = 'done';
      final parentState = await _pumpScreen(
        tester,
        const FamilyTasksScreen(),
        api: parentApi,
      );
      expect(find.byKey(const Key('task_confirm_task1')), findsOneWidget);
      await Scrollable.ensureVisible(
        tester.element(find.byKey(const Key('task_confirm_task1'))),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('task_confirm_task1')));
      await tester.pumpAndSettle();
      expect(find.text('Đã xác nhận'), findsOneWidget);
      parentState.dispose();
    });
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
