import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/data/services/encrypted_local_db_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';

class _Storage extends SecureStorageService {
  bool failRead = false;
  bool failWrite = false;
  String? stored;
  int writes = 0;

  @override
  Future<String?> getLocalDbKey() async {
    if (failRead) throw StateError('read');
    return stored;
  }

  @override
  Future<void> saveLocalDbKey(String base64Key) async {
    writes++;
    if (failWrite) throw StateError('write');
    stored = base64Key;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('native DB error never silently succeeds in memory', () async {
    const channel = MethodChannel('test/storage-error');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(code: 'LOCAL_DB_ERROR');
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final db = NativeSqliteEncryptedDbBackend(channel: channel);
    for (final call in <Future<dynamic> Function()>[
      () => db.upsert(
        table: 't',
        recordId: 'r',
        ownerUid: 'u',
        encryptedBlob: 'b',
        updatedAtMs: 1,
      ),
      () => db.query(table: 't', ownerUid: 'u'),
      () => db.getRawBlob(table: 't', recordId: 'r'),
      () => db.deleteOwnerData('u'),
      db.wipeAll,
    ]) {
      await expectLater(call(), throwsA(isA<PlatformException>()));
    }
  });

  test('failed reads, malformed keys and failed writes never replace or cache a DEK', () async {
    final storage = _Storage()..failRead = true;
    final backend = InMemoryEncryptedDbBackend();
    final db = EncryptedLocalDbService(
      secureStorage: storage,
      backend: backend,
    );
    Future<void> save() =>
        db.appendSecurityLog(ownerUid: 'u', logId: 'r', message: 'probe');
    await expectLater(save(), throwsStateError);
    storage.failRead = false;
    storage.stored = 'AAAA';
    await expectLater(save(), throwsStateError);
    expect(storage.writes, 0);
    storage.stored = null;
    storage.failWrite = true;
    await expectLater(save(), throwsStateError);
    storage.failWrite = false;
    await save();
    expect(storage.writes, 2);
    final reopened = EncryptedLocalDbService(
      secureStorage: storage,
      backend: backend,
    );
    expect(await reopened.loadSecurityLogs('u'), ['probe']);
    storage.stored = null;
    final missing = EncryptedLocalDbService(
      secureStorage: storage,
      backend: backend,
    );
    await expectLater(missing.loadSecurityLogs('u'), throwsStateError);
    expect(storage.writes, 2);
  });
}
