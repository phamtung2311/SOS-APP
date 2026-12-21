import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'helper/fake_backend_client.dart';
import 'helper/mock_services.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('same peer pair derives the same ECDH X25519 SOS key symmetrically and fails closed when missing peer key', () async {
    final crypto = CryptoService();
    final store = FakeBackendStore();

    const uidA = 'AliceUidSym00000000001';
    const uidB = 'BobUidSym000000000002';

    final apiA = store.clientFor(uid: uidA, email: 'a@test.vn');
    final apiB = store.clientFor(uid: uidB, email: 'b@test.vn');

    final storageA = FakeSecureStorageService();
    final storageB = FakeSecureStorageService();

    final alice = AppState(
      authService: AuthService(
        apiClient: apiA,
        cryptoService: crypto,
        secureStorage: storageA,
      ),
      cryptoService: crypto,
      secureStorage: storageA,
      apiClient: apiA,
      realtimeService: store.realtime,
    );
    final bob = AppState(
      authService: AuthService(
        apiClient: apiB,
        cryptoService: crypto,
        secureStorage: storageB,
      ),
      cryptoService: crypto,
      secureStorage: storageB,
      apiClient: apiB,
      realtimeService: store.realtime,
    );
    addTearDown(() {
      alice.dispose();
      bob.dispose();
    });

    await alice.signInWithTestAccount(
      uid: uidA,
      email: 'a@test.vn',
      displayName: 'Alice',
    );
    await bob.signInWithTestAccount(
      uid: uidB,
      email: 'b@test.vn',
      displayName: 'Bob',
    );

    final keyFromAlice = await alice.resolveSosSessionKey(targetUid: uidB);
    final keyFromBob = await bob.resolveSosSessionKey(targetUid: uidA);

    expect(
      keyFromAlice,
      equals(keyFromBob),
      reason: 'ECDH X25519 hai chiều giữa cùng một cặp peer phải ra đúng cùng 1 khóa phiên',
    );

    await expectLater(
      () => alice.resolveSosSessionKey(targetUid: 'UnknownPeerNoKey00001'),
      throwsA(isA<MissingPeerPublicKeyException>()),
    );
  });
}
