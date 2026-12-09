import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/call_session.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/call_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';

import 'helper/fake_backend_client.dart';

class FakeSecureStorageService extends SecureStorageService {
  final Map<String, String> _memory = {};

  @override
  Future<void> saveUserPrivateKey(String uid, String privateKeyBase64) async {
    _memory['x25519_priv_$uid'] = privateKeyBase64;
  }

  @override
  Future<String?> getUserPrivateKey(String uid) async {
    return _memory['x25519_priv_$uid'];
  }

  @override
  Future<void> saveUserPublicKey(String uid, String publicKeyBase64) async {
    _memory['x25519_pub_$uid'] = publicKeyBase64;
  }

  @override
  Future<String?> getUserPublicKey(String uid) async {
    return _memory['x25519_pub_$uid'];
  }

  @override
  Future<void> deleteUserKeys(String uid) async {
    _memory.remove('x25519_priv_$uid');
    _memory.remove('x25519_pub_$uid');
  }
}

Future<AppState> _signedInState(
  FakeBackendStore store, {
  required String uid,
  required String email,
  required String displayName,
}) async {
  final crypto = CryptoService();
  final api = store.clientFor(uid: uid, email: email);
  final auth = AuthService(
    apiClient: api,
    cryptoService: crypto,
    secureStorage: FakeSecureStorageService(),
  );
  final state = AppState(
    cryptoService: crypto,
    authService: auth,
    apiClient: api,
    realtimeService: store.realtime,
  );
  await state.signInWithTestAccount(
    uid: uid,
    email: email,
    displayName: displayName,
  );
  return state;
}

CallSession _session({
  String callId = 'call-1',
  String callerUid = 'caller-uid-1',
  String receiverUid = 'receiver-uid-2',
  CallStatus status = CallStatus.ringing,
  DateTime? connectedAt,
  DateTime? endedAt,
}) {
  return CallSession(
    callId: callId,
    callerUid: callerUid,
    callerName: 'Phạm Nguyên Vũ',
    receiverUid: receiverUid,
    receiverName: 'Nguyễn Thị Mai',
    status: status,
    createdAt: DateTime(2026, 11, 12, 10, 0, 0),
    connectedAt: connectedAt,
    endedAt: endedAt,
  );
}

void main() {
  group('CallSession — Model', () {
    test('toMap() đóng gói đầy đủ trường, enum lưu dạng string', () {
      final map = _session().toMap();

      expect(map['callId'], 'call-1');
      expect(map['callerUid'], 'caller-uid-1');
      expect(map['callerName'], 'Phạm Nguyên Vũ');
      expect(map['receiverUid'], 'receiver-uid-2');
      expect(map['receiverName'], 'Nguyễn Thị Mai');
      expect(map['status'], 'ringing');
      expect(map['type'], 'voice');
      expect(map['isEncrypted'], isTrue);
      expect(map['createdAt'], isA<String>());
      expect(map['connectedAt'], isNull);
      expect(map['endedAt'], isNull);
    });

    test('isEncrypted mặc định là true (luồng E2EE)', () {
      expect(_session().isEncrypted, isTrue);
    });

    test('fromJson() đọc lại đúng dữ liệu đã serialize', () {
      final original = _session(
        status: CallStatus.connected,
        connectedAt: DateTime(2026, 11, 12, 10, 1, 30),
      );

      final parsed = CallSession.fromJson(original.toMap());

      expect(parsed.callId, original.callId);
      expect(parsed.callerUid, original.callerUid);
      expect(parsed.receiverUid, original.receiverUid);
      expect(parsed.status, CallStatus.connected);
      expect(parsed.type, CallType.voice);
      expect(parsed.isEncrypted, isTrue);
      expect(parsed.connectedAt, isNotNull);
      expect(
        parsed.createdAt.difference(original.createdAt).inSeconds.abs(),
        lessThanOrEqualTo(1),
      );
    });

    test('fromJson() chịu được enum lạ / trường thiếu (fallback an toàn)', () {
      final parsed = CallSession.fromJson(<String, dynamic>{
        'callId': 'call-bad',
        'callerUid': 'a',
        'receiverUid': 'b',
        'status': 'khong_hop_le',
        'type': 'khong_hop_le',
      });

      expect(parsed.status, CallStatus.ringing);
      expect(parsed.type, CallType.voice);
      expect(parsed.isEncrypted, isTrue);
    });

    test('connectedSeconds / connectedFormatted định dạng mm:ss', () {
      final s = _session(
        status: CallStatus.connected,
        connectedAt: DateTime(2026, 11, 12, 10, 0, 0),
        endedAt: DateTime(2026, 11, 12, 10, 2, 5),
      );
      expect(s.connectedSeconds, 125);
      expect(s.connectedFormatted, '02:05');
    });

    test('isTerminal đúng cho ended / rejected / busy', () {
      expect(_session(status: CallStatus.ended).isTerminal, isTrue);
      expect(_session(status: CallStatus.rejected).isTerminal, isTrue);
      expect(_session(status: CallStatus.busy).isTerminal, isTrue);
      expect(_session(status: CallStatus.ringing).isTerminal, isFalse);
      expect(_session(status: CallStatus.connected).isTerminal, isFalse);
    });
  });

  group('CallService — vòng đời cuộc gọi', () {
    late FakeBackendStore store;
    late CallService service;

    setUp(() {
      store = FakeBackendStore();
      service = CallService(
        apiClient: store.clientFor(uid: 'caller-uid-1'),
        realtimeService: store.realtime,
      );
    });

    test('startCall() tạo bản ghi cuộc gọi với trạng thái ringing', () async {
      final session = await service.startCall(
        callId: 'call-abc',
        callerUid: 'caller-uid-1',
        callerName: 'Phạm Nguyên Vũ',
        receiverUid: 'receiver-uid-2',
        receiverName: 'Nguyễn Thị Mai',
      );

      expect(session.status, CallStatus.ringing);
      expect(session.isEncrypted, isTrue);

      final row = store.calls['call-abc'];
      expect(row, isNotNull);
      expect(row!['status'], 'ringing');
      expect(row['callerUid'], 'caller-uid-1');
      expect(row['receiverUid'], 'receiver-uid-2');
    });

    test('acceptCall() chuyển sang connected + ghi connectedAt', () async {
      await service.startCall(
        callId: 'call-abc',
        callerUid: 'caller-uid-1',
        callerName: 'A',
        receiverUid: 'receiver-uid-2',
        receiverName: 'B',
      );

      await service.acceptCall('call-abc');

      final row = store.calls['call-abc']!;
      expect(row['status'], 'connected');
      expect(row['connectedAt'], isA<String>());
      expect(row['endedAt'], isNull);
    });

    test('rejectCall() chuyển sang rejected + ghi endedAt', () async {
      await service.startCall(
        callId: 'call-abc',
        callerUid: 'caller-uid-1',
        callerName: 'A',
        receiverUid: 'receiver-uid-2',
        receiverName: 'B',
      );

      await service.rejectCall('call-abc');

      final row = store.calls['call-abc']!;
      expect(row['status'], 'rejected');
      expect(row['endedAt'], isA<String>());
    });

    test('endCall() chuyển sang ended + ghi endedAt', () async {
      await service.startCall(
        callId: 'call-abc',
        callerUid: 'caller-uid-1',
        callerName: 'A',
        receiverUid: 'receiver-uid-2',
        receiverName: 'B',
      );
      await service.acceptCall('call-abc');
      await service.endCall('call-abc');

      final row = store.calls['call-abc']!;
      expect(row['status'], 'ended');
      expect(row['endedAt'], isA<String>());
      expect(row['connectedAt'], isA<String>());
    });

    test('markBusy() chuyển sang busy', () async {
      await service.startCall(
        callId: 'call-abc',
        callerUid: 'caller-uid-1',
        callerName: 'A',
        receiverUid: 'receiver-uid-2',
        receiverName: 'B',
      );
      await service.markBusy('call-abc');

      expect(store.calls['call-abc']!['status'], 'busy');
    });

    test('getCall() trả về null khi cuộc gọi không tồn tại', () async {
      expect(await service.getCall('khong-ton-tai'), isNull);
    });
  });

  group('CallService — realtime signaling', () {
    late FakeBackendStore store;
    late CallService service;

    setUp(() {
      store = FakeBackendStore();
      service = CallService(
        apiClient: store.clientFor(uid: 'caller-uid-1'),
        realtimeService: store.realtime,
      );
    });

    test('listenCallSession() phát trạng thái realtime khi bên kia đổi',
        () async {
      await service.startCall(
        callId: 'call-abc',
        callerUid: 'caller-uid-1',
        callerName: 'A',
        receiverUid: 'receiver-uid-2',
        receiverName: 'B',
      );

      final seen = <CallStatus>[];
      final sub = service.listenCallSession('call-abc').listen((s) {
        seen.add(s.status);
      });

      await Future<void>.delayed(const Duration(milliseconds: 50));
      await service.acceptCall('call-abc');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await service.endCall('call-abc');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await sub.cancel();

      expect(seen, contains(CallStatus.ringing));
      expect(seen, contains(CallStatus.connected));
      expect(seen, contains(CallStatus.ended));
    });

    test('listenIncomingCalls() chỉ trả cuộc gọi ringing của đúng người nhận',
        () async {
      await service.startCall(
        callId: 'call-to-me',
        callerUid: 'caller-uid-1',
        callerName: 'A',
        receiverUid: 'my-uid',
        receiverName: 'B',
      );
      await service.startCall(
        callId: 'call-to-other',
        callerUid: 'caller-uid-9',
        callerName: 'X',
        receiverUid: 'other-uid',
        receiverName: 'Y',
      );

      final calls = await service
          .listenIncomingCalls('my-uid')
          .firstWhere((list) => list.isNotEmpty);

      expect(calls.length, 1);
      expect(calls.first.callId, 'call-to-me');
      expect(calls.first.status, CallStatus.ringing);
    });

    test('listenIncomingCalls() bỏ qua cuộc gọi đã kết thúc', () async {
      await service.startCall(
        callId: 'call-done',
        callerUid: 'caller-uid-1',
        callerName: 'A',
        receiverUid: 'my-uid',
        receiverName: 'B',
      );
      await service.endCall('call-done');

      final calls = await service
          .listenIncomingCalls('my-uid')
          .firstWhere((list) => list.isEmpty);

      expect(calls, isEmpty);
    });

    test('listenOutgoingCalls() trả cuộc gọi đi của người gọi', () async {
      await service.startCall(
        callId: 'call-mine',
        callerUid: 'my-uid',
        callerName: 'B',
        receiverUid: 'peer-uid',
        receiverName: 'C',
      );

      final calls = await service
          .listenOutgoingCalls('my-uid')
          .firstWhere((list) => list.isNotEmpty);

      expect(calls.first.callId, 'call-mine');
    });

    test('deleteCall() dọn dẹp bản ghi', () async {
      await service.startCall(
        callId: 'call-abc',
        callerUid: 'caller-uid-1',
        callerName: 'A',
        receiverUid: 'receiver-uid-2',
        receiverName: 'B',
      );

      await service.deleteCall('call-abc');
      expect(store.calls.containsKey('call-abc'), isFalse);
    });
  });

  group('AppState — quản lý cuộc gọi', () {
    test('startVoiceCall() bị từ chối khi thiếu UID người dùng đăng nhập',
        () async {
      final store = FakeBackendStore();
      final appState = AppState(
        apiClient: store.clientFor(uid: ''),
        realtimeService: store.realtime,
      );

      final session = await appState.startVoiceCall(
        receiverUid: 'receiver-uid-2',
        receiverName: 'Nguyễn Thị Mai',
        callerName: 'Phạm Nguyên Vũ',
      );

      expect(session, isNull);
      expect(appState.activeCallSession, isNull);
      appState.dispose();
    });

    test('vòng đời đầy đủ: ringing -> connected -> ended trên AppState',
        () async {
      final store = FakeBackendStore();
      final appState = await _signedInState(
        store,
        uid: 'uidCaller10000000000001',
        email: 'caller@example.com',
        displayName: 'Phạm Nguyên Vũ',
      );

      final session = await appState.startVoiceCall(
        receiverUid: 'uidReceiver2000000000002',
        receiverName: 'Nguyễn Thị Mai',
        callerName: 'Phạm Nguyên Vũ',
      );
      expect(session, isNotNull);
      expect(session!.status, CallStatus.ringing);
      expect(appState.activeCallSession?.status, CallStatus.ringing);

      expect(store.calls[session.callId]!['status'], 'ringing');
      expect(
        store.calls[session.callId]!['receiverUid'],
        'uidReceiver2000000000002',
      );

      await appState.acceptActiveCall();
      expect(appState.activeCallSession?.status, CallStatus.connected);
      expect(store.calls[session.callId]!['status'], 'connected');
      expect(store.calls[session.callId]!['connectedAt'], isA<String>());

      await appState.endActiveCall();
      expect(appState.activeCallSession, isNull);
      expect(store.calls[session.callId]!['status'], 'ended');
      expect(store.calls[session.callId]!['endedAt'], isA<String>());

      appState.dispose();
    });

    test('rejectActiveCall() ghi trạng thái rejected', () async {
      final store = FakeBackendStore();
      final appState = await _signedInState(
        store,
        uid: 'uidCaller10000000000001',
        email: 'caller@example.com',
        displayName: 'Phạm Nguyên Vũ',
      );

      final session = await appState.startVoiceCall(
        receiverUid: 'uidReceiver2000000000002',
        receiverName: 'Nguyễn Thị Mai',
      );
      expect(session, isNotNull);

      await appState.rejectActiveCall();

      expect(appState.activeCallSession, isNull);
      expect(store.calls[session!.callId]!['status'], 'rejected');

      appState.dispose();
    });

    test('activeCallSession tự dọn khi bên kia bấm kết thúc (realtime)',
        () async {
      final store = FakeBackendStore();
      final appState = await _signedInState(
        store,
        uid: 'uidCaller10000000000001',
        email: 'caller@example.com',
        displayName: 'Phạm Nguyên Vũ',
      );

      final session = await appState.startVoiceCall(
        receiverUid: 'uidReceiver2000000000002',
        receiverName: 'Nguyễn Thị Mai',
      );
      expect(session, isNotNull);
      await appState.acceptActiveCall();
      expect(appState.activeCallSession?.status, CallStatus.connected);

      final otherSide = CallService(
        apiClient: store.clientFor(uid: 'uidReceiver2000000000002'),
        realtimeService: store.realtime,
      );
      await otherSide.endCall(session!.callId);

      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(appState.activeCallSession, isNull);

      appState.dispose();
    });
  });
}
