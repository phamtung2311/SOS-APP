import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';

import 'helper/fake_backend_client.dart';

class _InMemorySecureStorage extends SecureStorageService {
  final Map<String, String> _data = <String, String>{};

  @override
  bool get isKeystoreBacked => true;

  @override
  Future<void> saveUserPrivateKey(String uid, String privateKeyB64) async {
    _data['priv_$uid'] = privateKeyB64;
  }

  @override
  Future<String?> getUserPrivateKey(String uid) async => _data['priv_$uid'];

  @override
  Future<void> saveUserPublicKey(String uid, String publicKeyB64) async {
    _data['pub_$uid'] = publicKeyB64;
  }

  @override
  Future<String?> getUserPublicKey(String uid) async => _data['pub_$uid'];

  @override
  Future<void> deleteUserKeys(String uid) async {
    _data.remove('priv_$uid');
    _data.remove('pub_$uid');
  }
}

class _FlakyAuthApiClient implements BackendApiClient {
  _FlakyAuthApiClient(this.inner);

  final FakeBackendApiClient inner;
  bool failWith401 = true;

  void _guard() {
    if (failWith401) {
      throw const BackendApiException(
        401,
        'Bearer token required',
        code: 'UNAUTHORIZED',
      );
    }
  }

  @override
  Future<Map<String, dynamic>> get(String path) async {
    _guard();
    return inner.get(path);
  }

  @override
  Future<Map<String, dynamic>> post(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    _guard();
    return inner.post(path, body);
  }

  @override
  Future<Map<String, dynamic>> put(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    _guard();
    return inner.put(path, body);
  }

  @override
  Future<Map<String, dynamic>> patch(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    _guard();
    return inner.patch(path, body);
  }

  @override
  Future<void> delete(String path) async {
    _guard();
    return inner.delete(path);
  }
}

class _ControllableAuthService extends AuthService {
  _ControllableAuthService({
    required super.apiClient,
    required super.cryptoService,
    required super.secureStorage,
  });

  final StreamController<UserSecurityProfile?> _authCtrl =
      StreamController<UserSecurityProfile?>.broadcast();
  final StreamController<String?> _idTokenCtrl =
      StreamController<String?>.broadcast();

  @override
  Stream<UserSecurityProfile?> authStateChanges() => _authCtrl.stream;

  @override
  Stream<String?> idTokenChanges() => _idTokenCtrl.stream;

  void emitAuth(UserSecurityProfile? profile) => _authCtrl.add(profile);
  void emitIdToken(String? uid) => _idTokenCtrl.add(uid);

  Future<void> close() async {
    await _authCtrl.close();
    await _idTokenCtrl.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'AppState tự động tải lại danh sách thành viên gia đình khi idTokenChanges phát token sau lỗi 401 cold-boot',
    () async {
      final store = FakeBackendStore();
      const myUid = '9KidBKsLnbZ1N8HOmYeG8ZwJPNl1';
      const peerUid = 'IsJZEdvlR4Wp4dTXxEbd6Oeqcuy2';

      store.users[peerUid] = <String, dynamic>{
        'uid': peerUid,
        'email': 'phamtunghn11@gmail.com',
        'displayName': 'Tùng Phạm',
        'publicKey': 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
      };
      store.circleMembers[myUid] = <String>{peerUid};

      final baseApi = store.clientFor(
        uid: myUid,
        email: 'phamvantunghn2b@gmail.com',
      );
      final flakyApi = _FlakyAuthApiClient(baseApi);
      final authService = _ControllableAuthService(
        apiClient: flakyApi,
        cryptoService: CryptoService(),
        secureStorage: _InMemorySecureStorage(),
      );

      final appState = AppState(
        authService: authService,
        apiClient: flakyApi,
        realtimeService: store.realtime,
      );

      // 1. Cold boot: Firebase Auth có user nhưng chưa có ID Token -> backend trả 401.
      final profile = await authService.provisionOrLoadUserKeys(
        uid: myUid,
        displayName: 'Tùng Phạm Văn',
        email: 'phamvantunghn2b@gmail.com',
      );
      authService.emitAuth(profile);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(appState.familyMembers, isEmpty);

      // 2. Play Services lấy được Firebase ID Token -> API hết 401 và idTokenChanges phát UID.
      flakyApi.failWith401 = false;
      authService.emitIdToken(myUid);
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(appState.familyMembers.length, 1);
      expect(appState.familyMembers.first.id, peerUid);
      expect(appState.familyMembers.first.name, 'Tùng Phạm');

      appState.dispose();
      await authService.close();
      await store.realtime.dispose();
    },
  );

  test(
    'AppState tự động retry tải lại danh bạ sau lỗi 401 mà không cần khởi động lại app',
    () async {
      final store = FakeBackendStore();
      const myUid = '9KidBKsLnbZ1N8HOmYeG8ZwJPNl1';
      const peerUid = 'IsJZEdvlR4Wp4dTXxEbd6Oeqcuy2';

      store.users[peerUid] = <String, dynamic>{
        'uid': peerUid,
        'email': 'phamtunghn11@gmail.com',
        'displayName': 'Tùng Phạm',
        'publicKey': 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
      };
      store.circleMembers[myUid] = <String>{peerUid};

      final baseApi = store.clientFor(
        uid: myUid,
        email: 'phamvantunghn2b@gmail.com',
      );
      final flakyApi = _FlakyAuthApiClient(baseApi);
      final authService = _ControllableAuthService(
        apiClient: flakyApi,
        cryptoService: CryptoService(),
        secureStorage: _InMemorySecureStorage(),
      );

      final appState = AppState(
        authService: authService,
        apiClient: flakyApi,
        realtimeService: store.realtime,
      );

      final profile = await authService.provisionOrLoadUserKeys(
        uid: myUid,
        displayName: 'Tùng Phạm Văn',
        email: 'phamvantunghn2b@gmail.com',
      );
      authService.emitAuth(profile);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(appState.familyMembers, isEmpty);

      // Không phát idTokenChanges, chỉ cho API sẵn sàng trở lại và chờ backoff 2s tự retry.
      flakyApi.failWith401 = false;
      await Future<void>.delayed(const Duration(milliseconds: 2300));

      expect(appState.familyMembers.length, 1);
      expect(appState.familyMembers.first.id, peerUid);

      appState.dispose();
      await authService.close();
      await store.realtime.dispose();
    },
  );
}
