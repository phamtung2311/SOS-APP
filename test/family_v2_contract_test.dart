import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';

import 'helper/fake_backend_client.dart';

class _MemoryStorage extends SecureStorageService {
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const parentUid = 'ParentV2Uid1234567890123456';
  const childUid = 'ChildV2Uid12345678901234567';

  group('Model gia đình V2', () {
    test('parse chatId, dbRole head, guardianLocked, ghost, alert/task V2', () {
      final family = Family.fromJson({
        'id': 'fam1',
        'name': 'Nhà mình',
        'chatId': 'chat_fam1',
        'createdBy': parentUid,
        'myRole': 'head',
        'members': [
          {
            'uid': parentUid,
            'displayName': 'Bố',
            'role': 'parent',
            'dbRole': 'head',
            'relation': 'Bố',
          },
          {
            'uid': childUid,
            'displayName': 'Vũ',
            'role': 'child',
            'dbRole': 'child',
            'relation': 'Con trai',
            'guardianLocked': true,
            'signalThresholdMinutes': 0,
          },
        ],
      });
      expect(family.chatId, 'chat_fam1');
      expect(family.iAmParent, isTrue);
      expect(family.parents.single.isHead, isTrue);
      expect(family.children.single.guardianLocked, isTrue);
      expect(family.children.single.signalThresholdMinutes, 0);

      for (final (type, label) in const [
        ('safe_zone_enter', 'Đã về vùng an toàn'),
        ('signal_recovered', 'Đã khôi phục tín hiệu'),
        ('task_reminder', 'Nhắc việc nhà'),
        ('task_overdue', 'Việc nhà quá hạn'),
        ('task_done', 'Con đã làm xong việc'),
        ('sos_emergency', 'SOS khẩn cấp'),
      ]) {
        final alert = FamilyAlert.fromJson({
          'id': 'a1',
          'familyId': 'fam1',
          'subjectUid': childUid,
          'type': type,
          'title': 't',
          'body': 'b',
        });
        expect(alert.typeLabel, label, reason: type);
        expect(alert.childUid, childUid);
      }

      final task = FamilyTask.fromJson({
        'id': 'occ1',
        'occurrenceId': 'occ1',
        'taskId': 'task1',
        'familyId': 'fam1',
        'createdBy': parentUid,
        'assigneeUid': childUid,
        'title': 'Ăn trưa',
        'category': 'meal',
        'repeat': 'daily',
        'status': 'overdue',
      });
      expect(task.occurrenceId, 'occ1');
      expect(task.taskId, 'task1');
      expect(task.categoryLabel, 'Ăn uống');
      expect(task.isOverdue, isTrue);
    });
  });

  group('Fake backend V2', () {
    late FakeBackendStore store;
    late FakeBackendApiClient parentApi;
    late FakeBackendApiClient childApi;

    setUp(() {
      store = FakeBackendStore();
      store.users[parentUid] = {
        'uid': parentUid,
        'displayName': 'Bố',
        'email': 'bo@example.com',
      };
      store.users[childUid] = {
        'uid': childUid,
        'displayName': 'Vũ',
        'email': 'vu@example.com',
      };
      parentApi = store.clientFor(uid: parentUid, email: 'bo@example.com');
      childApi = store.clientFor(uid: childUid, email: 'vu@example.com');
    });

    test('API bạn bè cũ trả 410 REMOVED_FAMILY_MODEL', () async {
      for (final path in const [
        '/api/buzzes',
        '/api/pairing-codes',
        '/api/invitations',
        '/api/community-risks',
        '/api/users/me/members',
      ]) {
        await expectLater(
          parentApi.post(path, const {}),
          throwsA(
            isA<BackendApiException>()
                .having((e) => e.statusCode, 'status', 410)
                .having((e) => e.code, 'code', 'REMOVED_FAMILY_MODEL'),
          ),
          reason: path,
        );
      }
      expect(store.removedApiCalls, hasLength(5));
    });

    test(
      'tạo nhà, mã mời một lần, việc nhà, ghost con bị cấm, chat nhóm',
      () async {
        final created = await parentApi.post('/api/families', {
          'name': 'Nhà mình',
        });
        final family = created['family'] as Map<String, dynamic>;
        final familyId = family['id'].toString();
        expect(family['myRole'], 'parent');
        expect(family['chatId'], 'chat_$familyId');

        final invite = await parentApi.post(
          '/api/families/$familyId/invite-codes',
          {'role': 'child', 'relation': 'Con trai'},
        );
        final code = invite['code'].toString();
        expect(code, matches(RegExp(r'^\d{6}$')));

        final joined = await childApi.post('/api/families/join', {
          'code': code,
        });
        expect((joined['family'] as Map)['myRole'], 'child');
        await expectLater(
          childApi.post('/api/families/join', {'code': code}),
          throwsA(isA<BackendApiException>()),
        );

        // Ngưỡng mất tín hiệu 0 = tắt.
        await parentApi.put(
          '/api/families/$familyId/members/$childUid/signal-settings',
          {'thresholdMinutes': 0},
        );

        // Việc nhà: phụ huynh giao, con done, phụ huynh confirm.
        final taskResp = await parentApi.post('/api/families/$familyId/tasks', {
          'assigneeUid': childUid,
          'title': 'Ăn trưa',
          'category': 'meal',
          'repeat': 'daily',
        });
        final task = taskResp['task'] as Map<String, dynamic>;
        expect(task['category'], 'meal');
        await childApi.post(
          '/api/families/$familyId/tasks/${task['id']}/done',
          const {},
        );
        final alerts = await parentApi.get('/api/families/$familyId/alerts');
        expect(
          (alerts['alerts'] as List).any((a) => a['type'] == 'task_done'),
          isTrue,
        );
        final confirmed = await parentApi.post(
          '/api/families/$familyId/tasks/${task['id']}/confirm',
          const {},
        );
        expect((confirmed['task'] as Map)['status'], 'confirmed');

        // Ghost chỉ phụ huynh.
        await expectLater(
          childApi.put('/api/users/me/ghost', {'durationMinutes': 60}),
          throwsA(
            isA<BackendApiException>().having(
              (e) => e.code,
              'code',
              'CHILD_GHOST_FORBIDDEN',
            ),
          ),
        );
        final ghost = await parentApi.put('/api/users/me/ghost', {
          'durationMinutes': 60,
        });
        expect((ghost['ghost'] as Map)['isGhost'], isTrue);

        // Chat nhóm idempotent + cấm plaintext.
        final chat1 = await parentApi.post('/api/chats', {
          'familyId': familyId,
        });
        final chat2 = await childApi.post('/api/chats', {'peerUid': parentUid});
        expect(
          (chat1['chat'] as Map)['chatId'],
          (chat2['chat'] as Map)['chatId'],
        );
        await expectLater(
          parentApi.post('/api/chats/chat_$familyId/messages', {
            'plaintext': 'xin chào',
            'ciphertextBase64': 'x',
          }),
          throwsA(
            isA<BackendApiException>().having(
              (e) => e.code,
              'code',
              'ZERO_KNOWLEDGE_VIOLATION',
            ),
          ),
        );
      },
    );

    test(
      'SOS chưa có gia đình bị 409 FAMILY_REQUIRED khi bật enforce',
      () async {
        store.enforceFamilyForSos = true;
        await expectLater(
          parentApi.post('/api/sos-events', {
            'sosId': 'sos1',
            'encryptedEvent': 'x',
            'encryptedLocation': 'y',
          }),
          throwsA(
            isA<BackendApiException>()
                .having((e) => e.statusCode, 'status', 409)
                .having((e) => e.code, 'code', 'FAMILY_REQUIRED'),
          ),
        );
      },
    );
  });

  group('E2EE nhóm gia đình', () {
    test('bọc khóa nội dung cho từng thành viên, mở lại đúng khóa', () async {
      final store = FakeBackendStore();
      final crypto = CryptoService();
      final storageA = _MemoryStorage();
      final storageB = _MemoryStorage();
      final apiA = store.clientFor(uid: parentUid, email: 'bo@example.com');
      final apiB = store.clientFor(uid: childUid, email: 'vu@example.com');
      final stateA = AppState(
        authService: AuthService(
          apiClient: apiA,
          cryptoService: crypto,
          secureStorage: storageA,
        ),
        cryptoService: crypto,
        apiClient: apiA,
        realtimeService: store.realtime,
        secureStorage: storageA,
      );
      final stateB = AppState(
        authService: AuthService(
          apiClient: apiB,
          cryptoService: crypto,
          secureStorage: storageB,
        ),
        cryptoService: crypto,
        apiClient: apiB,
        realtimeService: store.realtime,
        secureStorage: storageB,
      );
      final profileA = await stateA.signInWithTestAccount(
        uid: parentUid,
        email: 'bo@example.com',
        displayName: 'Bố',
      );
      final profileB = await stateB.signInWithTestAccount(
        uid: childUid,
        email: 'vu@example.com',
        displayName: 'Vũ',
      );
      store.users[parentUid] = {
        'uid': parentUid,
        'displayName': 'Bố',
        'email': 'bo@example.com',
        'publicKey': profileA.publicKeyB64,
      };
      store.users[childUid] = {
        'uid': childUid,
        'displayName': 'Vũ',
        'email': 'vu@example.com',
        'publicKey': profileB.publicKeyB64,
      };

      await stateA.createFamily('Nhà mình');
      final code = await stateA.generatePairingCode();
      expect(await stateB.connectWithPairingCode(code: code), isTrue);
      expect(stateB.isFamilyChildAccount, isTrue);

      final chatId = await stateA.ensureFamilyChatId();
      expect(chatId, isNotNull);
      final contentKey = Uint8List.fromList(List<int>.generate(32, (i) => i));
      final wrapped = await stateA.wrapFamilyChatContentKey(
        chatId: chatId!,
        contentKey: contentKey,
        memberUids: [parentUid, childUid],
      );
      expect(wrapped.missingUids, isEmpty);
      expect(wrapped.recipientKeys.keys, containsAll([parentUid, childUid]));

      final openedByChild = await stateB.unwrapFamilyChatContentKey(
        chatId: chatId,
        senderUid: parentUid,
        recipientKeys: wrapped.recipientKeys,
      );
      expect(openedByChild, contentKey);
      final openedBySender = await stateA.unwrapFamilyChatContentKey(
        chatId: chatId,
        senderUid: parentUid,
        recipientKeys: wrapped.recipientKeys,
      );
      expect(openedBySender, contentKey);

      stateA.dispose();
      stateB.dispose();
    });
  });
}
