import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sos_safe_family/data/models/sos_event.dart';
import 'package:sos_safe_family/data/services/encrypted_local_db_service.dart';

void main() {
  group('EncryptedLocalDbService — Mã hóa CSDL cục bộ AES-256-GCM', () {
    late InMemoryEncryptedDbBackend rawBackend;
    late EncryptedLocalDbService db;
    final fixedKey = Uint8List.fromList(List<int>.generate(32, (i) => i + 11));

    setUp(() {
      rawBackend = InMemoryEncryptedDbBackend();
      db = EncryptedLocalDbService(
        backend: rawBackend,
        fixedKeyForTesting: fixedKey,
      );
    });

    test('stores SOS events encrypted at rest (zero plaintext in raw SQLite blob)', () async {
      final event = SosEvent(
        sosId: 'sos-local-001',
        senderName: 'Phạm Văn Tùng',
        lat: 21.028511,
        lng: 105.804817,
        isMocked: false,
        batteryLevel: 64,
        timestamp: DateTime(2026, 12, 8, 11, 30),
        hasAudio: true,
        audioDurationSec: 15,
      );

      await db.saveSosEvent(ownerUid: 'uid_tung_17', event: event);

      // Kiểm tra trực tiếp dữ liệu thô trong DB: tuyệt đối không có tọa độ hay tên plaintext
      final rawBlob = await db.inspectRawEncryptedBlob(
        table: EncryptedLocalDbService.tableSosHistory,
        recordId: 'sos-local-001',
      );
      expect(rawBlob, isNotNull);
      expect(rawBlob, isNot(contains('Phạm Văn Tùng')));
      expect(rawBlob, isNot(contains('21.028511')));
      expect(rawBlob, isNot(contains('105.804817')));

      // Giải mã đọc lại đúng nguyên vẹn
      final history = await db.loadSosHistory('uid_tung_17');
      expect(history, hasLength(1));
      expect(history.first.sosId, 'sos-local-001');
      expect(history.first.senderName, 'Phạm Văn Tùng');
      expect(history.first.lat, closeTo(21.028511, 1e-6));
      expect(history.first.lng, closeTo(105.804817, 1e-6));
      expect(history.first.hasAudio, isTrue);
      expect(history.first.audioDurationSec, 15);
    });

    test('rejects tampered ciphertext and cross-account record swapping', () async {
      await db.saveLocationSnapshot(
        ownerUid: 'uid_alice',
        memberUid: 'uid_bob',
        lat: 21.0012,
        lng: 105.8456,
        battery: 88,
      );

      final originalBlob = await db.inspectRawEncryptedBlob(
        table: EncryptedLocalDbService.tableLocationCache,
        recordId: 'uid_alice_uid_bob',
      );
      expect(originalBlob, isNotNull);

      // 1. Giả mạo/chỉnh sửa 1 ký tự trong ciphertext -> MAC lỗi, bị loại bỏ
      final tampered =
          '${originalBlob!.substring(0, originalBlob.length - 2)}AA';
      await rawBackend.upsert(
        table: EncryptedLocalDbService.tableLocationCache,
        recordId: 'uid_alice_uid_bob',
        ownerUid: 'uid_alice',
        encryptedBlob: tampered,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      final afterTamper = await db.loadLocationSnapshots('uid_alice');
      expect(afterTamper, isEmpty);

      // 2. Kẻ tấn công sao chép blob hợp lệ của Alice sang dòng của Eve -> sai _ownerUid binding, bị từ chối
      await rawBackend.upsert(
        table: EncryptedLocalDbService.tableLocationCache,
        recordId: 'uid_alice_uid_bob',
        ownerUid: 'uid_eve',
        encryptedBlob: originalBlob,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      final eveRead = await db.loadLocationSnapshots('uid_eve');
      expect(eveRead, isEmpty);
    });

    test('clearOwnerData wipes only target user records upon sign out', () async {
      await db.appendSecurityLog(
        ownerUid: 'uid_a',
        logId: 'log_1',
        message: 'SOS encrypted log A',
      );
      await db.appendSecurityLog(
        ownerUid: 'uid_b',
        logId: 'log_2',
        message: 'SOS encrypted log B',
      );

      await db.clearOwnerData('uid_a');

      expect(await db.loadSecurityLogs('uid_a'), isEmpty);
      expect(await db.loadSecurityLogs('uid_b'), equals(<String>['SOS encrypted log B']));
    });
  });
}
