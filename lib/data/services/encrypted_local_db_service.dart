import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart' show kDebugMode, kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';
import 'package:sos_safe_family/data/models/sos_event.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';

/// Giao diện lưu trữ bản ghi đã mã hóa ở tầng lưu trữ cục bộ (SQLite native hoặc memory fallback).
abstract interface class EncryptedLocalDbBackend {
  Future<void> upsert({
    required String table,
    required String recordId,
    required String ownerUid,
    required String encryptedBlob,
    required int updatedAtMs,
  });

  Future<List<Map<String, dynamic>>> query({
    required String table,
    required String ownerUid,
    int limit = 100,
  });

  Future<String?> getRawBlob({
    required String table,
    required String recordId,
  });

  Future<void> deleteOwnerData(String ownerUid);

  Future<void> wipeAll();
}

/// Backend bộ nhớ cục bộ (vẫn chỉ lưu ciphertext Base64) dùng cho unit test & nền tảng Web.
class InMemoryEncryptedDbBackend implements EncryptedLocalDbBackend {
  final Map<String, Map<String, Map<String, dynamic>>> _tables =
      <String, Map<String, Map<String, dynamic>>>{};

  @override
  Future<void> upsert({
    required String table,
    required String recordId,
    required String ownerUid,
    required String encryptedBlob,
    required int updatedAtMs,
  }) async {
    final bucket = _tables.putIfAbsent(
      table,
      () => <String, Map<String, dynamic>>{},
    );
    bucket[recordId] = <String, dynamic>{
      'recordId': recordId,
      'ownerUid': ownerUid,
      'encryptedBlob': encryptedBlob,
      'updatedAt': updatedAtMs,
    };
  }

  @override
  Future<List<Map<String, dynamic>>> query({
    required String table,
    required String ownerUid,
    int limit = 100,
  }) async {
    final bucket = _tables[table];
    if (bucket == null) return const <Map<String, dynamic>>[];
    final items = bucket.values
        .where((row) => row['ownerUid'] == ownerUid)
        .map((row) => Map<String, dynamic>.from(row))
        .toList()
      ..sort(
        (a, b) => ((b['updatedAt'] as num?)?.toInt() ?? 0)
            .compareTo((a['updatedAt'] as num?)?.toInt() ?? 0),
      );
    return items.take(limit).toList();
  }

  @override
  Future<String?> getRawBlob({
    required String table,
    required String recordId,
  }) async {
    return _tables[table]?[recordId]?['encryptedBlob'] as String?;
  }

  @override
  Future<void> deleteOwnerData(String ownerUid) async {
    for (final bucket in _tables.values) {
      bucket.removeWhere((_, row) => row['ownerUid'] == ownerUid);
    }
  }

  @override
  Future<void> wipeAll() async {
    _tables.clear();
  }
}

/// Cầu nối MethodChannel xuống SQLite cục bộ Android (`EncryptedLocalDatabaseHelper.kt`).
/// Tự động fallback sang [InMemoryEncryptedDbBackend] khi chạy trên nền tảng không có plugin (test/web).
class NativeSqliteEncryptedDbBackend implements EncryptedLocalDbBackend {
  NativeSqliteEncryptedDbBackend({
    MethodChannel? channel,
    EncryptedLocalDbBackend? fallback,
  }) : _channel = channel ?? const MethodChannel('vn.atbm.sos/local_db'),
       _memory = fallback ?? InMemoryEncryptedDbBackend();

  final MethodChannel _channel;
  final EncryptedLocalDbBackend _memory;
  EncryptedLocalDbBackend get _fallback {
    if (!kDebugMode && !kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      throw StateError('Android encrypted database channel unavailable');
    }
    return _memory;
  }

  @override
  Future<void> upsert({
    required String table,
    required String recordId,
    required String ownerUid,
    required String encryptedBlob,
    required int updatedAtMs,
  }) async {
    try {
      await _channel.invokeMethod<void>('upsertRecord', <String, dynamic>{
        'table': table,
        'recordId': recordId,
        'ownerUid': ownerUid,
        'encryptedBlob': encryptedBlob,
        'updatedAt': updatedAtMs,
      });
    } on MissingPluginException {
      await _fallback.upsert(
        table: table,
        recordId: recordId,
        ownerUid: ownerUid,
        encryptedBlob: encryptedBlob,
        updatedAtMs: updatedAtMs,
      );
    }
  }

  @override
  Future<List<Map<String, dynamic>>> query({
    required String table,
    required String ownerUid,
    int limit = 100,
  }) async {
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'queryRecords',
        <String, dynamic>{
          'table': table,
          'ownerUid': ownerUid,
          'limit': limit,
        },
      );
      if (raw == null) return const <Map<String, dynamic>>[];
      return raw
          .whereType<Map<dynamic, dynamic>>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } on MissingPluginException {
      return _fallback.query(table: table, ownerUid: ownerUid, limit: limit);
    }
  }

  @override
  Future<String?> getRawBlob({
    required String table,
    required String recordId,
  }) async {
    try {
      return await _channel.invokeMethod<String>(
        'getRawBlob',
        <String, dynamic>{'table': table, 'recordId': recordId},
      );
    } on MissingPluginException {
      return _fallback.getRawBlob(table: table, recordId: recordId);
    }
  }

  @override
  Future<void> deleteOwnerData(String ownerUid) async {
    try {
      await _channel.invokeMethod<void>(
        'deleteOwnerData',
        <String, dynamic>{'ownerUid': ownerUid},
      );
    } on MissingPluginException {
      await _fallback.deleteOwnerData(ownerUid);
    }
  }

  @override
  Future<void> wipeAll() async {
    try {
      await _channel.invokeMethod<void>('wipeAll');
    } on MissingPluginException {
      await _fallback.wipeAll();
    }
  }
}

/// Android dùng SQLCipher cho tệp SQLite và AES-256-GCM riêng cho mỗi bản ghi.
///
/// Quy trình bảo vệ dữ liệu tĩnh (Data-at-Rest):
/// 1. Khóa mã hóa CSDL (`DEK` 256-bit) được sinh bằng `Random.secure()` và lưu trong
///    [SecureStorageService] (mã hóa bằng Android Keystore MasterKey).
/// 2. Trước khi lưu bất kỳ bản ghi SOS, vị trí hay nhật ký nào vào SQLite cục bộ,
///    toàn bộ dữ liệu được đóng gói JSON kèm metadata chống tráo bản ghi (`_table`,
///    `_ownerUid`, `_recordId`) và mã hóa AES-256-GCM (nonce ngẫu nhiên 96-bit + MAC 128-bit).
/// 3. Khi đọc, hệ thống xác thực thẻ MAC và kiểm tra khớp `ownerUid`/`table`/`recordId`
///    để ngăn chặn chỉnh sửa hoặc tráo đổi dòng dữ liệu trên tệp `.db` cục bộ.
class EncryptedLocalDbService {
  EncryptedLocalDbService({
    CryptoService? crypto,
    SecureStorageService? secureStorage,
    EncryptedLocalDbBackend? backend,
    Uint8List? fixedKeyForTesting,
  }) : _crypto = crypto ?? CryptoService(),
       _secureStorage = secureStorage ?? SecureStorageService(),
       _backend = backend ?? NativeSqliteEncryptedDbBackend(),
       _cachedKey = fixedKeyForTesting;

  static const String tableSosHistory = 'encrypted_sos_history';
  static const String tableLocationCache = 'encrypted_location_cache';
  static const String tableSecurityLogs = 'encrypted_security_logs';

  final CryptoService _crypto;
  final SecureStorageService _secureStorage;
  final EncryptedLocalDbBackend _backend;
  Uint8List? _cachedKey;
  Future<Uint8List>? _pendingDekFuture;

  /// Lấy hoặc khởi tạo khóa DEK 256-bit được bảo vệ bởi Android Keystore.
  Future<Uint8List> _getOrCreateDek({bool allowCreate = true}) {
    if (_cachedKey != null && _cachedKey!.length == 32) {
      return Future<Uint8List>.value(_cachedKey!);
    }
    final existing = _pendingDekFuture;
    if (existing != null) return existing;
    late final Future<Uint8List> future;
    future = _resolveOrCreateDekInternal(allowCreate).whenComplete(() {
      if (identical(_pendingDekFuture, future)) {
        _pendingDekFuture = null;
      }
    });
    return _pendingDekFuture = future;
  }

  Future<Uint8List> _resolveOrCreateDekInternal(bool allowCreate) async {
    if (_cachedKey != null && _cachedKey!.length == 32) {
      return _cachedKey!;
    }
    final stored = await _secureStorage.getLocalDbKey();
    if (stored != null) {
      final bytes = base64Decode(stored);
      if (bytes.length != 32) throw StateError('Invalid local record key');
      _cachedKey = bytes;
      return bytes;
    }

    if (!allowCreate) throw StateError('Missing local record key');
    final rng = Random.secure();
    final freshKey = Uint8List.fromList(
      List<int>.generate(32, (_) => rng.nextInt(256)),
    );
    await _secureStorage.saveLocalDbKey(base64Encode(freshKey));
    _cachedKey = freshKey;
    return freshKey;
  }

  Future<String> _encryptRecord({
    required String table,
    required String ownerUid,
    required String recordId,
    required Map<String, dynamic> data,
  }) async {
    final key = await _getOrCreateDek();
    final envelope = <String, dynamic>{
      '_table': table,
      '_ownerUid': ownerUid,
      '_recordId': recordId,
      'data': data,
    };
    final encrypted = await _crypto.encryptTextMessage(
      jsonEncode(envelope),
      key,
    );
    return base64Encode(encrypted.toTransportBytes());
  }

  Future<Map<String, dynamic>?> _decryptRecord({
    required String expectedTable,
    required String expectedOwnerUid,
    required String expectedRecordId,
    required String encryptedBlob,
  }) async {
    final key = await _getOrCreateDek(allowCreate: false);
    try {
      final wire = EncryptedPayload.fromTransportBytes(
        base64Decode(encryptedBlob),
      );
      final plaintext = await _crypto.decryptTextMessage(wire, key);
      final decoded = jsonDecode(plaintext);
      if (decoded is! Map<String, dynamic>) return null;
      // Chống tráo đổi bản ghi giữa các bảng / tài khoản / dòng khác nhau
      if (decoded['_table'] != expectedTable ||
          decoded['_ownerUid'] != expectedOwnerUid ||
          decoded['_recordId'] != expectedRecordId) {
        return null;
      }
      final data = decoded['data'];
      return data is Map ? Map<String, dynamic>.from(data) : null;
    } catch (_) {
      // Bản ghi bị can thiệp (MAC mismatch) hoặc sai khóa -> từ chối giải mã.
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // 1. Lịch sử cảnh báo SOS (mã hóa AES-256-GCM trong SQLite cục bộ)
  // ---------------------------------------------------------------------------

  Future<void> saveSosEvent({
    required String ownerUid,
    required SosEvent event,
  }) async {
    if (ownerUid.trim().isEmpty || event.sosId.trim().isEmpty) return;
    final blob = await _encryptRecord(
      table: tableSosHistory,
      ownerUid: ownerUid,
      recordId: event.sosId,
      data: event.toJson(),
    );
    await _backend.upsert(
      table: tableSosHistory,
      recordId: event.sosId,
      ownerUid: ownerUid,
      encryptedBlob: blob,
      updatedAtMs: event.timestamp.millisecondsSinceEpoch,
    );
  }

  Future<List<SosEvent>> loadSosHistory(
    String ownerUid, {
    int limit = 50,
  }) async {
    final rows = await _backend.query(
      table: tableSosHistory,
      ownerUid: ownerUid,
      limit: limit,
    );
    final events = <SosEvent>[];
    for (final row in rows) {
      final recordId = row['recordId']?.toString() ?? '';
      final blob = row['encryptedBlob']?.toString() ?? '';
      if (recordId.isEmpty || blob.isEmpty) continue;
      final data = await _decryptRecord(
        expectedTable: tableSosHistory,
        expectedOwnerUid: ownerUid,
        expectedRecordId: recordId,
        encryptedBlob: blob,
      );
      if (data != null) {
        events.add(SosEvent.fromJson(data));
      }
    }
    return events;
  }

  // ---------------------------------------------------------------------------
  // 2. Bộ nhớ đệm vị trí thành viên (mã hóa AES-256-GCM trong SQLite cục bộ)
  // ---------------------------------------------------------------------------

  Future<void> saveLocationSnapshot({
    required String ownerUid,
    required String memberUid,
    required double lat,
    required double lng,
    int? battery,
    DateTime? timestamp,
  }) async {
    if (ownerUid.trim().isEmpty || memberUid.trim().isEmpty) return;
    final ts = (timestamp ?? DateTime.now()).millisecondsSinceEpoch;
    final recordId = '${ownerUid}_$memberUid';
    final blob = await _encryptRecord(
      table: tableLocationCache,
      ownerUid: ownerUid,
      recordId: recordId,
      data: <String, dynamic>{
        'memberUid': memberUid,
        'lat': lat,
        'lng': lng,
        'battery': ?battery,
        'timestamp': ts,
      },
    );
    await _backend.upsert(
      table: tableLocationCache,
      recordId: recordId,
      ownerUid: ownerUid,
      encryptedBlob: blob,
      updatedAtMs: ts,
    );
  }

  Future<List<Map<String, dynamic>>> loadLocationSnapshots(
    String ownerUid, {
    int limit = 50,
  }) async {
    final rows = await _backend.query(
      table: tableLocationCache,
      ownerUid: ownerUid,
      limit: limit,
    );
    final result = <Map<String, dynamic>>[];
    for (final row in rows) {
      final recordId = row['recordId']?.toString() ?? '';
      final blob = row['encryptedBlob']?.toString() ?? '';
      if (recordId.isEmpty || blob.isEmpty) continue;
      final data = await _decryptRecord(
        expectedTable: tableLocationCache,
        expectedOwnerUid: ownerUid,
        expectedRecordId: recordId,
        encryptedBlob: blob,
      );
      if (data != null) result.add(data);
    }
    return result;
  }

  // ---------------------------------------------------------------------------
  // 3. Nhật ký bảo mật cục bộ (mã hóa AES-256-GCM trong SQLite cục bộ)
  // ---------------------------------------------------------------------------

  Future<void> appendSecurityLog({
    required String ownerUid,
    required String logId,
    required String message,
    DateTime? timestamp,
  }) async {
    if (ownerUid.trim().isEmpty || message.trim().isEmpty) return;
    final ts = (timestamp ?? DateTime.now()).millisecondsSinceEpoch;
    final blob = await _encryptRecord(
      table: tableSecurityLogs,
      ownerUid: ownerUid,
      recordId: logId,
      data: <String, dynamic>{
        'logId': logId,
        'message': message,
        'timestamp': ts,
      },
    );
    await _backend.upsert(
      table: tableSecurityLogs,
      recordId: logId,
      ownerUid: ownerUid,
      encryptedBlob: blob,
      updatedAtMs: ts,
    );
  }

  Future<List<String>> loadSecurityLogs(
    String ownerUid, {
    int limit = 100,
  }) async {
    final rows = await _backend.query(
      table: tableSecurityLogs,
      ownerUid: ownerUid,
      limit: limit,
    );
    final logs = <String>[];
    for (final row in rows) {
      final recordId = row['recordId']?.toString() ?? '';
      final blob = row['encryptedBlob']?.toString() ?? '';
      if (recordId.isEmpty || blob.isEmpty) continue;
      final data = await _decryptRecord(
        expectedTable: tableSecurityLogs,
        expectedOwnerUid: ownerUid,
        expectedRecordId: recordId,
        encryptedBlob: blob,
      );
      final msg = data?['message']?.toString();
      if (msg != null && msg.isNotEmpty) {
        logs.add(msg);
      }
    }
    return logs;
  }

  /// Trả về chuỗi ciphertext thô trong SQLite để kiểm toán / chứng minh không có plaintext.
  Future<String?> inspectRawEncryptedBlob({
    required String table,
    required String recordId,
  }) {
    return _backend.getRawBlob(table: table, recordId: recordId);
  }

  /// Xóa sạch dữ liệu cục bộ của tài khoản khi đăng xuất.
  Future<void> clearOwnerData(String ownerUid) async {
    if (ownerUid.trim().isEmpty) return;
    await _backend.deleteOwnerData(ownerUid);
  }

  /// Xóa sạch toàn bộ CSDL cục bộ.
  Future<void> wipeAll() => _backend.wipeAll();
}
