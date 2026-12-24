import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:sos_safe_family/data/models/trust_circle.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';

/// Kết quả giải mã tọa độ SOS của người trong Vòng tin cậy.
typedef DecryptedTrustedSosLocation = ({
  double lat,
  double lng,
  DateTime? timestamp,
});

/// Quản lý Vòng tin cậy (R4.5):
/// - Mời/chấp nhận/thu hồi liên hệ ngoài gia đình (Hàng xóm, Họ hàng)
/// - Bọc khóa phiên SOS/DMS bằng X25519 ECDH cho các liên hệ `active`
/// - Giải mã vị trí SOS chỉ khi grant đang hoạt động & chưa hết hạn
class TrustCircleService extends ChangeNotifier {
  TrustCircleService({
    required this.apiProvider,
    required SecureStorageService secureStorage,
    required CryptoService cryptoService,
    required this.currentUidProvider,
    this.currentPublicKeyProvider,
    DateTime Function()? clock,
  }) : _storage = secureStorage,
       _crypto = cryptoService,
       _clock = clock ?? DateTime.now;

  final BackendApiClient? Function() apiProvider;
  final SecureStorageService _storage;
  final CryptoService _crypto;
  final String? Function() currentUidProvider;
  final String? Function()? currentPublicKeyProvider;
  final DateTime Function() _clock;

  List<TrustCircleContact> _ownedContacts = const [];
  List<TrustCircleContact> _incomingContacts = const [];
  List<TrustCircleSosGrant> _activeGrants = const [];
  bool _isLoading = false;
  String? _lastError;
  bool _isDisposed = false;

  List<TrustCircleContact> get ownedContacts =>
      List.unmodifiable(_ownedContacts);
  List<TrustCircleContact> get incomingContacts =>
      List.unmodifiable(_incomingContacts);
  List<TrustCircleSosGrant> get activeGrants =>
      List.unmodifiable(_activeGrants.where((g) => g.isActiveAt(_clock())));
  bool get isLoading => _isLoading;
  String? get lastError => _lastError;

  Future<void> refreshAll() async {
    final api = apiProvider();
    if (api == null) return;
    _isLoading = true;
    _notifySafe();
    try {
      await Future.wait<void>([
        refreshContacts(),
        refreshSosFeed(),
      ]);
      _lastError = null;
    } catch (e) {
      _lastError = e.toString();
    } finally {
      _isLoading = false;
      _notifySafe();
    }
  }

  Future<void> refreshContacts() async {
    final api = apiProvider();
    if (api == null) return;
    try {
      final resp = await api.get('/api/trust-circle/contacts');
      final rawOwned = resp['owned'];
      final rawIncoming = resp['incoming'];
      _ownedContacts = rawOwned is List
          ? rawOwned
                .whereType<Map>()
                .map(
                  (e) =>
                      TrustCircleContact.fromJson(Map<String, dynamic>.from(e)),
                )
                .where((c) => c.contactId.isNotEmpty)
                .toList(growable: false)
          : const [];
      _incomingContacts = rawIncoming is List
          ? rawIncoming
                .whereType<Map>()
                .map(
                  (e) =>
                      TrustCircleContact.fromJson(Map<String, dynamic>.from(e)),
                )
                .where((c) => c.contactId.isNotEmpty)
                .toList(growable: false)
          : const [];
      _notifySafe();
    } catch (e) {
      debugPrint('[TrustCircleService] refreshContacts skipped: $e');
    }
  }

  Future<void> refreshSosFeed() async {
    final api = apiProvider();
    if (api == null) return;
    try {
      final resp = await api.get('/api/trust-circle/sos-feed');
      final rawGrants = resp['grants'];
      final now = _clock();
      _activeGrants = rawGrants is List
          ? rawGrants
                .whereType<Map>()
                .map(
                  (e) => TrustCircleSosGrant.fromJson(
                    Map<String, dynamic>.from(e),
                  ),
                )
                .where((g) => g.grantId.isNotEmpty && g.isActiveAt(now))
                .toList(growable: false)
          : const [];
      _notifySafe();
    } catch (e) {
      debugPrint('[TrustCircleService] refreshSosFeed skipped: $e');
    }
  }

  Future<TrustCircleSosGrant?> fetchGrantDetail(String sosId) async {
    final api = apiProvider();
    if (api == null) return null;
    final resp = await api.get('/api/trust-circle/sos-feed/${sosId.trim()}');
    final rawGrant = resp['grant'];
    if (rawGrant is! Map) return null;
    final merged = Map<String, dynamic>.from(rawGrant);
    if (resp['sosEvent'] is Map) {
      merged['sosEvent'] = resp['sosEvent'];
    }
    final grant = TrustCircleSosGrant.fromJson(merged);
    final idx = _activeGrants.indexWhere((g) => g.sosId == grant.sosId);
    if (idx == -1) {
      _activeGrants = [grant, ..._activeGrants];
    } else {
      _activeGrants = [
        for (var i = 0; i < _activeGrants.length; i++)
          i == idx ? grant : _activeGrants[i],
      ];
    }
    _notifySafe();
    return grant;
  }

  Future<String?> inviteContact({
    String? trustedEmail,
    String? trustedUid,
    required String contactName,
    String relationshipLabel = 'Hàng xóm',
    int defaultTtlMinutes = 120,
  }) async {
    final api = apiProvider();
    if (api == null) return 'Chưa kết nối máy chủ';
    final cleanEmail = trustedEmail?.trim() ?? '';
    final cleanUid = trustedUid?.trim() ?? '';
    if (cleanEmail.isEmpty && cleanUid.isEmpty) {
      return 'Vui lòng nhập email hoặc UID của người tin cậy';
    }
    if (contactName.trim().isEmpty) {
      return 'Vui lòng nhập tên liên hệ';
    }
    try {
      final resp = await api.post('/api/trust-circle/contacts', <String, dynamic>{
        if (cleanEmail.isNotEmpty) 'trustedEmail': cleanEmail,
        if (cleanUid.isNotEmpty) 'trustedUid': cleanUid,
        'contactName': contactName.trim(),
        'relationshipLabel': relationshipLabel.trim().isEmpty
            ? 'Hàng xóm'
            : relationshipLabel.trim(),
        'defaultTtlMinutes': defaultTtlMinutes.clamp(5, 1440),
      });
      final rawContact = resp['contact'];
      if (rawContact is Map) {
        final created = TrustCircleContact.fromJson(
          Map<String, dynamic>.from(rawContact),
        );
        _ownedContacts = [
          created,
          ..._ownedContacts.where((c) => c.contactId != created.contactId),
        ];
        _notifySafe();
      } else {
        await refreshContacts();
      }
      return null;
    } on BackendApiException catch (e) {
      return e.message.isNotEmpty ? e.message : 'Không thể gửi lời mời';
    } catch (e) {
      return 'Không thể gửi lời mời: $e';
    }
  }

  Future<String?> respondContact(String contactId, String action) async {
    final api = apiProvider();
    if (api == null) return 'Chưa kết nối máy chủ';
    try {
      await api.post('/api/trust-circle/contacts/$contactId/respond', {
        'action': action,
      });
      await refreshContacts();
      return null;
    } on BackendApiException catch (e) {
      return e.message.isNotEmpty ? e.message : 'Không thể phản hồi lời mời';
    } catch (e) {
      return 'Không thể phản hồi lời mời: $e';
    }
  }

  Future<String?> revokeContact(String contactId) async {
    final api = apiProvider();
    if (api == null) return 'Chưa kết nối máy chủ';
    try {
      await api.delete('/api/trust-circle/contacts/$contactId');
      _ownedContacts = _ownedContacts
          .where((c) => c.contactId != contactId)
          .toList(growable: false);
      _incomingContacts = _incomingContacts
          .where((c) => c.contactId != contactId)
          .toList(growable: false);
      _notifySafe();
      return null;
    } on BackendApiException catch (e) {
      return e.message.isNotEmpty ? e.message : 'Không thể thu hồi quyền';
    } catch (e) {
      return 'Không thể thu hồi quyền: $e';
    }
  }

  Future<(String privB64, String pubB64)?> _loadMyKeyPairB64() async {
    final myUid = currentUidProvider();
    if (myUid == null || myUid.isEmpty) return null;
    final priv = await _storage.getUserPrivateKey(myUid);
    if (priv == null || priv.isEmpty) return null;
    final storedPub =
        currentPublicKeyProvider?.call() ??
        await _storage.getUserPublicKey(myUid);
    final pub = (storedPub != null && storedPub.isNotEmpty)
        ? storedPub
        : await _crypto.derivePublicKeyFromPrivateKey(priv);
    return (priv, pub);
  }

  /// Bọc khóa phiên AES-256 của SOS/DMS cho toàn bộ liên hệ Vòng tin cậy đang `active`.
  Future<Map<String, String>> wrapSosKeyForTrustCircle(
    List<int> sosKeyBytes,
  ) async {
    final activeContacts = _ownedContacts
        .where(
          (c) =>
              c.isActive &&
              c.trustedUid.isNotEmpty &&
              (c.trustedPublicKey?.isNotEmpty ?? false),
        )
        .toList(growable: false);
    if (activeContacts.isEmpty) return const <String, String>{};

    final keyPairB64 = await _loadMyKeyPairB64();
    if (keyPairB64 == null) return const <String, String>{};
    final (myPrivB64, myPubB64) = keyPairB64;

    final rawBytes = Uint8List.fromList(sosKeyBytes);
    final wrapped = <String, String>{};
    for (final contact in activeContacts) {
      try {
        final pairwiseKey = await _crypto.deriveChatKeyFromB64(
          myPrivateKeyB64: myPrivB64,
          myPublicKeyB64: myPubB64,
          theirPublicKeyB64: contact.trustedPublicKey!,
        );
        final payload = await _crypto.encryptMediaBytes(rawBytes, pairwiseKey);
        wrapped[contact.trustedUid] = base64Encode(payload.toTransportBytes());
      } catch (e) {
        debugPrint(
          '[TrustCircleService] wrap failed for ${contact.trustedUid}: $e',
        );
      }
    }
    return wrapped;
  }

  /// Giải mã tọa độ SOS của người đã tin cậy bạn (chỉ thành công khi grant còn hiệu lực).
  Future<DecryptedTrustedSosLocation?> decryptTrustedSosLocation(
    TrustCircleSosGrant grant,
  ) async {
    if (!grant.isActiveAt(_clock())) {
      throw StateError('Quyền xem SOS của Vòng tin cậy đã hết hạn.');
    }
    final encKeyB64 = grant.encryptedSosKey;
    final encLocB64 = grant.encryptedLocation;
    if (encKeyB64 == null ||
        encKeyB64.isEmpty ||
        encLocB64 == null ||
        encLocB64.isEmpty) {
      return null;
    }

    final myPair = await _loadMyKeyPairB64();
    if (myPair == null) {
      throw const MissingPeerPublicKeyException(
        message: 'Chưa có khóa riêng X25519 trên thiết bị để mở vị trí SOS.',
      );
    }
    final (myPrivB64, myPubB64) = myPair;

    String? ownerPub = grant.ownerPublicKey;
    if (ownerPub == null || ownerPub.isEmpty) {
      for (final c in _incomingContacts) {
        if ((c.contactId == grant.contactId || c.ownerUid == grant.ownerUid) &&
            (c.ownerPublicKey?.isNotEmpty ?? false)) {
          ownerPub = c.ownerPublicKey;
          break;
        }
      }
    }
    if (ownerPub == null || ownerPub.isEmpty) {
      final api = apiProvider();
      if (api != null && grant.ownerUid.isNotEmpty) {
        final resp = await api.get('/api/users/${grant.ownerUid}');
        final user = resp['user'];
        if (user is Map) {
          ownerPub = user['publicKey']?.toString().trim();
        }
      }
    }
    if (ownerPub == null || ownerPub.isEmpty) {
      throw MissingPeerPublicKeyException(peerUid: grant.ownerUid);
    }

    final pairwiseKey = await _crypto.deriveChatKeyFromB64(
      myPrivateKeyB64: myPrivB64,
      myPublicKeyB64: myPubB64,
      theirPublicKeyB64: ownerPub,
    );
    final sosKeyBytes = await _crypto.decryptMediaBytes(
      EncryptedPayload.fromTransportBytes(
        Uint8List.fromList(base64Decode(encKeyB64)),
      ),
      pairwiseKey,
    );
    final loc = await _crypto.decryptLocationPayload(
      encryptedBase64: encLocB64,
      key: SecretKey(sosKeyBytes),
    );
    final lat = (loc['lat'] as num?)?.toDouble();
    final lng = (loc['lng'] as num?)?.toDouble();
    if (lat == null || lng == null) return null;
    final tsMs = (loc['timestamp'] as num?)?.toInt();
    return (
      lat: lat,
      lng: lng,
      timestamp: tsMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(tsMs),
    );
  }

  void clearSession() {
    _ownedContacts = const [];
    _incomingContacts = const [];
    _activeGrants = const [];
    _lastError = null;
    _notifySafe();
  }

  void _notifySafe() {
    if (!_isDisposed) notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }
}
