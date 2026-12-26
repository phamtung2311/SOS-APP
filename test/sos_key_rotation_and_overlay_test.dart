import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/sos_event.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/data/services/sos_service.dart';
import 'package:sos_safe_family/main.dart';
import 'package:sos_safe_family/presentation/widgets/direction_choice_modal.dart';
import 'package:sos_safe_family/presentation/widgets/sos_coordinate_share_sheet.dart';

import 'helper/fake_backend_client.dart';

class _MemorySecureStorage extends SecureStorageService {
  final Map<String, String> _store = <String, String>{};

  @override
  Future<void> saveUserPrivateKey(String uid, String privateKeyBase64) async {
    _store['priv_$uid'] = privateKeyBase64;
  }

  @override
  Future<String?> getUserPrivateKey(String uid) async => _store['priv_$uid'];

  @override
  Future<void> saveUserPublicKey(String uid, String publicKeyBase64) async {
    _store['pub_$uid'] = publicKeyBase64;
  }

  @override
  Future<String?> getUserPublicKey(String uid) async => _store['pub_$uid'];

  @override
  Future<void> deleteUserKeys(String uid) async {
    _store.remove('priv_$uid');
    _store.remove('pub_$uid');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SOS Stale Public Key Cache Recovery & Global Overlay', () {
    test(
      'Bên nhận tự làm mới Public Key khi bên gửi đổi khóa X25519 và giải mã SOS thành công',
      () async {
        final store = FakeBackendStore();
        final crypto = CryptoService();
        final storageA = _MemorySecureStorage();
        final storageB = _MemorySecureStorage();

        const uidA = 'AliceSosRotateUid1234567890A';
        const emailA = 'alice_sos@example.com';
        const uidB = 'BobSosRotateUid098765432101B';
        const emailB = 'bob_sos@example.com';

        final apiA = store.clientFor(uid: uidA, email: emailA);
        final apiB = store.clientFor(uid: uidB, email: emailB);

        final alice = AppState(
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
        final bob = AppState(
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

        await alice.signInWithTestAccount(
          uid: uidA,
          email: emailA,
          displayName: 'Tùng Gửi',
        );
        await bob.signInWithTestAccount(
          uid: uidB,
          email: emailB,
          displayName: 'Bạn Nhận',
        );

        alice.addFamilyMember(
          name: 'Bạn Nhận',
          relation: 'Người thân',
          email: emailB,
          uid: uidB,
          status: MemberConnectionStatus.accepted,
        );
        bob.addFamilyMember(
          name: 'Tùng Gửi',
          relation: 'Người thân',
          email: emailA,
          uid: uidA,
          status: MemberConnectionStatus.accepted,
        );
        // Cùng một gia đình (backend V2 không còn vòng tròn bạn bè).
        await alice.createFamily('Gia đình');
        await alice.addMemberToFamily(uid: uidB, role: 'child');
        await bob.refreshFamilyData();

        // 1. Bob resolve khóa lần đầu -> cache Public Key CŨ của Alice.
        final oldSharedKey = await bob.resolveSosSessionKey(targetUid: uidA);
        expect(oldSharedKey.length, 32);

        // 2. Alice đăng nhập lại trên thiết bị mới -> tạo cặp khóa X25519 MỚI và đồng bộ lên server.
        final newKeyPairA = await crypto.generateKeyPairX25519();
        final newPrivA = await crypto.exportPrivateKey(newKeyPairA);
        final newPubA = await crypto.exportPublicKey(newKeyPairA);
        await storageA.saveUserPrivateKey(uidA, newPrivA);
        await storageA.saveUserPublicKey(uidA, newPubA);
        await apiA.put('/api/users/me', {
          'email': emailA,
          'displayName': 'Tùng Gửi',
          'publicKey': newPubA,
        });

        // Đảm bảo Bob đang lắng nghe realtime sos:updated.
        bob.initSosListener();

        // 3. Alice phát tín hiệu SOS bằng khóa MỚI.
        final sentEvent = await alice.activateSos(
          lat: 21.0285,
          lng: 105.8542,
          isMocked: false,
          senderName: 'Tùng Gửi',
        );

        // Chờ async stream realtime trên Bob xử lý (detect stale key -> refresh -> decrypt).
        for (var i = 0; i < 30 && !bob.isSosActive; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }

        expect(bob.isSosActive, isTrue);
        expect(bob.isMySos, isFalse);
        expect(bob.activeSos?.sosId, sentEvent.sosId);
        expect(bob.activeSos?.senderName, 'Tùng Gửi');
        expect(bob.activeSos?.lat, closeTo(21.0285, 0.0001));
        expect(bob.activeSos?.lng, closeTo(105.8542, 0.0001));

        alice.dispose();
        bob.dispose();
      },
    );

    test(
      'Gói SOS bị can thiệp MAC (khi Public Key không đổi) vẫn bị từ chối và ghi audit log',
      () async {
        final store = FakeBackendStore();
        final crypto = CryptoService();
        final storageA = _MemorySecureStorage();
        final storageB = _MemorySecureStorage();

        const uidA = 'AliceTamperUid1234567890123A';
        const emailA = 'alice_tamper@example.com';
        const uidB = 'BobTamperUid098765432109876B';
        const emailB = 'bob_tamper@example.com';

        final apiA = store.clientFor(uid: uidA, email: emailA);
        final apiB = store.clientFor(uid: uidB, email: emailB);

        final alice = AppState(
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
        final bob = AppState(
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

        await alice.signInWithTestAccount(
          uid: uidA,
          email: emailA,
          displayName: 'Alice',
        );
        await bob.signInWithTestAccount(
          uid: uidB,
          email: emailB,
          displayName: 'Bob',
        );
        await bob.resolveSosSessionKey(targetUid: uidA);
        bob.initSosListener();

        // Phát gói SOS giả mạo MAC (bytes hợp lệ nhưng MAC sai).
        store.realtime.emit('sos:updated', <String, dynamic>{
          'sosId': 'tampered-sos-1',
          'senderUid': uidA,
          'senderEmail': emailA,
          'senderName': 'Alice',
          'status': 'active',
          'encryptedEvent': 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
          'encryptedLocation': 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
        });

        await Future<void>.delayed(const Duration(milliseconds: 200));

        expect(bob.isSosActive, isFalse);
        expect(
          bob.auditLogs.any((log) => log.contains('MAC không khớp')),
          isTrue,
        );

        alice.dispose();
        bob.dispose();
      },
    );

    testWidgets(
      'Banner SOS toàn cục vẫn nổi lên trên khi người nhận đang ở màn hình con (phòng chat)',
      (WidgetTester tester) async {
        await tester.pumpWidget(const SOSFamilyApp());
        await tester.pump();

        // Push một màn hình con mô phỏng FamilyChatScreen đè lên MainScreen.
        navigatorKey.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(
              body: Center(child: Text('Phòng chat đang mở')),
            ),
          ),
        );
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.text('Phòng chat đang mở'), findsOneWidget);

        // Kích hoạt SOS đến từ người thân trên AppState của app.
        final appState = AppScope.read(
          tester.element(find.text('Phòng chat đang mở')),
        );
        final key = Uint8List.fromList(List<int>.generate(32, (i) => i + 1));
        final encrypted = await SosService().encryptEvent(
          event: SosEvent(
            sosId: 'incoming-sos-overlay-1',
            senderName: 'Tùng Gửi',
            lat: 21.0285,
            lng: 105.8542,
            isMocked: false,
            timestamp: DateTime.now(),
            status: SosStatus.active,
          ),
          key: key,
        );
        final received = await appState.receiveIncomingSos(
          encryptedEventBase64: encrypted.encryptedEvent,
          encryptedLocationBase64: encrypted.encryptedLocation,
          key: key,
        );
        expect(received, isNotNull);

        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }

        // Màn hình chat vẫn đang mở VÀ banner SOS đỏ vẫn hiển thị ngay trên đỉnh!
        expect(find.text('Phòng chat đang mở'), findsOneWidget);
        expect(find.byType(SosEmergencyBanner), findsOneWidget);

        // Mở menu hành động phụ -> bấm "Xem vị trí trên bản đồ" -> thoát phòng chat và chuyển tab Bản đồ (index 2).
        await tester.tap(find.byKey(const Key('sos_more_menu_button')));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.text('Xem vị trí trên bản đồ'), findsOneWidget);
        await tester.tap(find.text('Xem vị trí trên bản đồ'));
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.text('Phòng chat đang mở'), findsNothing);
        expect(appState.selectedNavIndex, 2);
      },
    );

    testWidgets(
      'Banner SOS người nhận có nút Chỉ đường & Chia sẻ tọa độ (copy tọa độ báo Công an)',
      (WidgetTester tester) async {
        String? lastClipboardText;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            final args = call.arguments as Map<dynamic, dynamic>?;
            lastClipboardText = args?['text'] as String?;
            return null;
          }
          if (call.method == 'Clipboard.getData') {
            return <String, dynamic>{'text': lastClipboardText ?? ''};
          }
          return null;
        });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        await tester.pumpWidget(const SOSFamilyApp());
        await tester.pump();

        final appState = AppScope.read(
          tester.element(find.byType(MainScreen)),
        );
        final key = Uint8List.fromList(List<int>.generate(32, (i) => i + 33));
        final encrypted = await SosService().encryptEvent(
          event: SosEvent(
            sosId: 'incoming-sos-actions-1',
            senderName: 'Tùng Phạm Văn',
            lat: 20.975215,
            lng: 105.786524,
            isMocked: false,
            batteryLevel: 76,
            timestamp: DateTime.now(),
            status: SosStatus.active,
          ),
          key: key,
        );
        final received = await appState.receiveIncomingSos(
          encryptedEventBase64: encrypted.encryptedEvent,
          encryptedLocationBase64: encrypted.encryptedLocation,
          key: key,
        );
        expect(received, isNotNull);

        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }

        // Kiểm tra giao diện chính V3 chỉ có Chỉ đường & Gọi (Chia sẻ tọa độ nằm trong menu phụ).
        expect(find.text('Chỉ đường'), findsOneWidget);
        expect(find.text('Gọi'), findsOneWidget);
        expect(find.text('Chia sẻ tọa độ'), findsNothing);

        // 1. Mở menu phụ -> Nhấn "Chia sẻ tọa độ" -> mở bảng chia sẻ tọa độ & copy tọa độ.
        await tester.tap(find.byKey(const Key('sos_more_menu_button')));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.text('Chia sẻ tọa độ'), findsOneWidget);
        await tester.tap(find.text('Chia sẻ tọa độ'));
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.byKey(sosShareSheetKey), findsOneWidget);
        expect(find.text('20.975215, 105.786524'), findsOneWidget);

        // Nhấn nút "Sao chép tọa độ" -> copy đúng chuỗi tọa độ vào Clipboard.
        await tester.tap(find.byKey(sosCopyCoordsButtonKey));
        await tester.pump();
        expect(lastClipboardText, '20.975215, 105.786524');
        expect(find.text('Đã sao chép tọa độ!'), findsOneWidget);

        // Nhấn nút sao chép tin báo đầy đủ (kèm link Google Maps cho Công an).
        await tester.tap(find.byKey(sosCopyPoliceMessageButtonKey));
        await tester.pump();
        expect(lastClipboardText, contains('Tùng Phạm Văn'));
        expect(lastClipboardText, contains('20.975215, 105.786524'));
        expect(lastClipboardText, contains('google.com/maps'));

        // Đóng bảng Chia sẻ tọa độ.
        await tester.tap(find.byIcon(Icons.close_rounded));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.byKey(sosShareSheetKey), findsNothing);

        // 2. Nhấn "Chỉ đường" -> mở modal chọn Chỉ đường trong app / Google Maps.
        await tester.tap(find.text('Chỉ đường'));
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.byKey(directionModalKey), findsOneWidget);
        expect(find.text('Chỉ đường trong ứng dụng'), findsOneWidget);
        expect(find.text('Mở bằng Google Maps'), findsOneWidget);
      },
    );
  });
}
