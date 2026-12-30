import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/realtime_socket_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/data/services/trip_share_service.dart';

// Đợt tích hợp 2.1.5 + FLAG_SECURE v2: bằng chứng trực tiếp cho
// verifyTripSharePublished (lookup sau publish UNKNOWN). Fake API/storage,
// không backend/Firebase thật.
class _FakeApi implements BackendApiClient {
  Future<Map<String, dynamic>> Function(String path)? onGet;

  @override
  Future<Map<String, dynamic>> get(String path) async {
    if (path.startsWith('/api/journeys/by-code/')) {
      return onGet!(path);
    }
    return <String, dynamic>{};
  }

  @override
  Future<Map<String, dynamic>> post(String path,
          [Map<String, dynamic>? body]) async =>
      <String, dynamic>{};

  @override
  Future<Map<String, dynamic>> put(String path,
          [Map<String, dynamic>? body]) async =>
      <String, dynamic>{};

  @override
  Future<Map<String, dynamic>> patch(String path,
          [Map<String, dynamic>? body]) async =>
      <String, dynamic>{};

  @override
  Future<void> delete(String path) async {}
}

class _FakeRealtime implements RealtimeSocketService {
  @override
  bool? get isConnected => false;

  @override
  Stream<Map<String, dynamic>> events(String name) =>
      const Stream<Map<String, dynamic>>.empty();

  @override
  Future<void> connect() async {}

  @override
  Future<void> disconnect() async {}

  @override
  void joinRoom(String room) {}

  @override
  void leaveRoom(String room) {}
}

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

  @override
  Future<bool?> getFlagSecureEnabled() async => null;

  @override
  Future<void> saveFlagSecureEnabled(bool enabled) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const uid = 'verifyOwnerUid000000000001';
  final hash = 'a' * 64;
  late _FakeApi api;
  late AppState state;
  late TripShare share;

  Map<String, dynamic> journey({
    Object? journeyId = 'journey-verify-1',
    String? shareCodeHash,
    String userId = uid,
    String status = 'active',
    String? expiresAt,
    bool omitJourneyId = false,
    bool omitExpiresAt = false,
  }) {
    return <String, dynamic>{
      'journey': <String, dynamic>{
        if (!omitJourneyId) 'journeyId': journeyId,
        'shareCodeHash': shareCodeHash ?? hash,
        'userId': userId,
        'status': status,
        if (!omitExpiresAt)
          'expiresAt': expiresAt ??
              DateTime.now()
                  .add(const Duration(minutes: 30))
                  .toUtc()
                  .toIso8601String(),
      },
    };
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    api = _FakeApi();
    final storage = _MemoryStorage();
    final crypto = CryptoService();
    state = AppState(
      authService: AuthService(
        apiClient: api,
        cryptoService: crypto,
        secureStorage: storage,
      ),
      cryptoService: crypto,
      apiClient: api,
      realtimeService: _FakeRealtime(),
      secureStorage: storage,
    );
    await state.signInWithTestAccount(
      uid: uid,
      email: 'verify@example.com',
      displayName: 'Verify Owner',
    );
    share = TripShare(
      codeHash: hash,
      createdAt: DateTime.now(),
      expiresAt: DateTime.now().add(const Duration(minutes: 60)),
      tripId: 'journey-verify-1',
    );
  });

  tearDown(() => state.dispose());

  test('lookup 404 NOT_FOUND chung => UNKNOWN, không phải notFound', () async {
    api.onGet = (_) async =>
        throw const BackendApiException(404, 'not found', code: 'NOT_FOUND');
    final result = await state.verifyTripSharePublished(share);
    expect(result.status, TripShareVerifyStatus.unknown);
    expect(result.share, isNull);
  });

  test('lookup 410 REMOVED_FAMILY_MODEL => UNKNOWN', () async {
    api.onGet = (_) async => throw const BackendApiException(
          410,
          'removed',
          code: 'REMOVED_FAMILY_MODEL',
        );
    final result = await state.verifyTripSharePublished(share);
    expect(result.status, TripShareVerifyStatus.unknown);
  });

  test('lookup mã nghiệp vụ riêng mới là notFound', () async {
    for (final error in [
      const BackendApiException(404, 'x', code: 'SHARE_CODE_NOT_FOUND'),
      const BackendApiException(410, 'x', code: 'SHARE_CODE_EXPIRED'),
      const BackendApiException(410, 'x', code: 'SHARE_JOURNEY_ENDED'),
    ]) {
      api.onGet = (_) async => throw error;
      final result = await state.verifyTripSharePublished(share);
      expect(result.status, TripShareVerifyStatus.notFound,
          reason: '${error.statusCode} ${error.code}');
    }
  });

  test('response thiếu/rỗng journeyId => không verified (UNKNOWN)', () async {
    for (final response in [
      journey(omitJourneyId: true),
      journey(journeyId: ''),
      journey(journeyId: '   '),
      journey(journeyId: null),
    ]) {
      api.onGet = (_) async => response;
      final result = await state.verifyTripSharePublished(share);
      expect(result.status, TripShareVerifyStatus.unknown);
      expect(result.share, isNull);
    }
  });

  test('sai owner/hash/tripId => UNKNOWN', () async {
    for (final response in [
      journey(userId: 'otherOwnerUid0000000000002'),
      journey(shareCodeHash: 'b' * 64),
      journey(journeyId: 'journey-khac'),
    ]) {
      api.onGet = (_) async => response;
      final result = await state.verifyTripSharePublished(share);
      expect(result.status, TripShareVerifyStatus.unknown);
    }
  });

  test('status không active hoặc hạn thiếu/sai/đã qua => UNKNOWN', () async {
    for (final response in [
      journey(status: 'completed'),
      journey(status: 'cancelled'),
      journey(omitExpiresAt: true),
      journey(expiresAt: 'khong-phai-thoi-gian'),
      journey(
        expiresAt: DateTime.now()
            .subtract(const Duration(minutes: 1))
            .toUtc()
            .toIso8601String(),
      ),
    ]) {
      api.onGet = (_) async => response;
      final result = await state.verifyTripSharePublished(share);
      expect(result.status, TripShareVerifyStatus.unknown);
      expect(result.share, isNull);
    }
  });

  test('đúng owner/hash/journeyId, active, hạn server còn hiệu lực => verified',
      () async {
    final serverExpiry =
        DateTime.now().add(const Duration(minutes: 30)).toUtc();
    api.onGet = (_) async =>
        journey(expiresAt: serverExpiry.toIso8601String());
    final result = await state.verifyTripSharePublished(share);
    expect(result.status, TripShareVerifyStatus.verified);
    expect(result.share?.tripId, 'journey-verify-1');
    expect(result.share?.codeHash, hash);
    expect(
      result.share?.expiresAt.isAtSameMomentAs(serverExpiry),
      isTrue,
    );
  });
}
