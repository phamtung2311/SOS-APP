import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart' as fb_auth;
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/key_backup_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';

/// Hồ sơ người dùng kèm thông tin an toàn & khóa mật mã X25519.
class UserSecurityProfile {
  const UserSecurityProfile({
    required this.uid,
    required this.displayName,
    required this.email,
    this.photoUrl,
    required this.publicKeyB64,
    required this.publicKeyFingerprint,
    this.isKeystoreProtected = true,
    this.needsKeyRecovery = false,
    this.hasRemoteBackup = false,
    this.hasUnrecoverableHistory = false,
  });

  final String uid;
  final String displayName;
  final String email;
  final String? photoUrl;
  final String publicKeyB64;
  final String publicKeyFingerprint;
  final bool isKeystoreProtected;
  final bool needsKeyRecovery;
  final bool hasRemoteBackup;
  final bool hasUnrecoverableHistory;

  UserSecurityProfile copyWith({
    String? uid,
    String? displayName,
    String? email,
    String? photoUrl,
    bool clearPhotoUrl = false,
    String? publicKeyB64,
    String? publicKeyFingerprint,
    bool? isKeystoreProtected,
    bool? needsKeyRecovery,
    bool? hasRemoteBackup,
    bool? hasUnrecoverableHistory,
  }) {
    return UserSecurityProfile(
      uid: uid ?? this.uid,
      displayName: displayName ?? this.displayName,
      email: email ?? this.email,
      photoUrl: clearPhotoUrl ? null : (photoUrl ?? this.photoUrl),
      publicKeyB64: publicKeyB64 ?? this.publicKeyB64,
      publicKeyFingerprint: publicKeyFingerprint ?? this.publicKeyFingerprint,
      isKeystoreProtected: isKeystoreProtected ?? this.isKeystoreProtected,
      needsKeyRecovery: needsKeyRecovery ?? this.needsKeyRecovery,
      hasRemoteBackup: hasRemoteBackup ?? this.hasRemoteBackup,
      hasUnrecoverableHistory:
          hasUnrecoverableHistory ?? this.hasUnrecoverableHistory,
    );
  }
}

/// Dịch vụ Xác thực người dùng (Google Sign-In + Firebase Auth — chỉ xác thực)
/// kết hợp Key Provisioning (Android Keystore + Backend PostgreSQL API).
class AuthService {
  AuthService({
    this.auth,
    GoogleSignIn? googleSignIn,
    this.apiClient,
    CryptoService? cryptoService,
    SecureStorageService? secureStorage,
    KeyBackupService? keyBackupService,
  })  : _googleSignIn = googleSignIn ??
            GoogleSignIn(
              // Explicitly use the Firebase Web OAuth client as the audience
              // for the ID token exchanged with Firebase Auth. This avoids
              // relying on stale/generated client metadata on emulators.
              serverClientId:
                  '627366362598-q9po89a8uo7sqmju0ilvmngh7qsk1km3.apps.googleusercontent.com',
            ),
        _crypto = cryptoService ?? CryptoService(),
        _storage = secureStorage ?? SecureStorageService(),
        _customKeyBackup = keyBackupService;

  final fb_auth.FirebaseAuth? auth;
  final GoogleSignIn _googleSignIn;
  final BackendApiClient? apiClient;
  final CryptoService _crypto;
  final SecureStorageService _storage;
  final KeyBackupService? _customKeyBackup;

  SecureStorageService get secureStorage => _storage;
  CryptoService get crypto => _crypto;

  fb_auth.FirebaseAuth get _safeAuth => auth ?? fb_auth.FirebaseAuth.instance;
  BackendApiClient get _safeApi => apiClient ?? HttpBackendApiClient.shared;

  KeyBackupService get _keyBackup =>
      _customKeyBackup ??
      KeyBackupService(
        apiClient: _safeApi,
        secureStorage: _storage,
        cryptoService: _crypto,
      );

  UserSecurityProfile? _currentProfile;
  UserSecurityProfile? get currentProfile => _currentProfile;

  Stream<UserSecurityProfile?> authStateChanges() {
    try {
      return _safeAuth.authStateChanges().asyncMap((fbUser) async {
        if (fbUser == null) {
          _currentProfile = null;
          return null;
        }
        return provisionOrLoadUserKeys(
          uid: fbUser.uid,
          displayName: fbUser.displayName ?? 'Người dùng',
          email: fbUser.email ?? '',
          photoUrl: fbUser.photoURL,
        );
      });
    } catch (e) {
      debugPrint('[AuthService] authStateChanges offline fallback: $e');
      return Stream<UserSecurityProfile?>.value(_currentProfile);
    }
  }

  /// Phát sự kiện UID mỗi khi Firebase Auth cấp mới / làm mới ID Token
  /// (ví dụ sau cold boot khi Google Play Services vừa kết nối mạng xong).
  Stream<String?> idTokenChanges() {
    try {
      return _safeAuth.idTokenChanges().map((fbUser) => fbUser?.uid);
    } catch (e) {
      debugPrint('[AuthService] idTokenChanges offline fallback: $e');
      return const Stream<String?>.empty();
    }
  }

  /// Đồng bộ lại hồ sơ & khóa công khai hiện tại lên Backend khi token hồi phục.
  Future<void> syncCurrentProfileToBackend() async {
    final profile = _currentProfile;
    if (profile == null || profile.needsKeyRecovery) return;
    try {
      final docData = <String, dynamic>{
        'uid': profile.uid,
        'displayName': profile.displayName,
        'email': profile.email,
        'publicKey': profile.publicKeyB64,
        'fingerprint': profile.publicKeyFingerprint,
        'keystoreProtected': true,
        'photoUrl': ?profile.photoUrl,
      };
      await _safeApi.put('/api/users/me', docData);
    } catch (e) {
      debugPrint('[AuthService] syncCurrentProfileToBackend skipped: $e');
    }
  }

  Future<UserSecurityProfile?> signInWithGoogle() async {
    try {
      final GoogleSignInAccount? googleUser = await _googleSignIn.signIn();
      if (googleUser == null) {
        return null;
      }

      final GoogleSignInAuthentication googleAuth =
          await googleUser.authentication;

      final fb_auth.AuthCredential credential =
          fb_auth.GoogleAuthProvider.credential(
        accessToken: googleAuth.accessToken,
        idToken: googleAuth.idToken,
      );

      final fb_auth.UserCredential userCredential =
          await _safeAuth.signInWithCredential(credential);
      final fbUser = userCredential.user;
      if (fbUser == null) return null;

      final profile = await provisionOrLoadUserKeys(
        uid: fbUser.uid,
        displayName:
            fbUser.displayName ?? googleUser.displayName ?? 'Người dùng',
        email: fbUser.email ?? googleUser.email,
        photoUrl: fbUser.photoURL ?? googleUser.photoUrl,
      );

      _currentProfile = profile;
      return profile;
    } catch (e) {
      debugPrint('[AuthService] Lỗi signInWithGoogle: $e');
      rethrow;
    }
  }

  Future<UserSecurityProfile> provisionOrLoadUserKeys({
    required String uid,
    required String displayName,
    required String email,
    String? photoUrl,
    bool forceNewKey = false,
  }) async {
    String? privateKeyB64 = await _storage.getUserPrivateKey(uid);
    String? publicKeyB64 = await _storage.getUserPublicKey(uid);

    String? remotePubKeyB64;
    try {
      final resp = await _safeApi
          .get('/api/users/$uid')
          .timeout(const Duration(seconds: 6));
      final userMap = resp['user'] as Map<String, dynamic>?;
      remotePubKeyB64 = userMap?['publicKey'] as String?;
    } catch (e) {
      debugPrint('[AuthService] Không đọc được remote profile (offline/new): $e');
    }

    bool hasBackup = false;
    String? backupPubKeyB64;
    try {
      final meta = await _keyBackup.getBackupMetadata(uid);
      if (meta != null) {
        hasBackup = true;
        final pk = (meta['publicKey'] as String?) ?? '';
        if (pk.isNotEmpty) backupPubKeyB64 = pk;
      }
    } catch (_) {}

    bool needsRecovery = false;
    bool hasUnrecoverable = false;

    if (privateKeyB64 == null || publicKeyB64 == null) {
      final knownRemotePub = (remotePubKeyB64 != null && remotePubKeyB64.isNotEmpty)
          ? remotePubKeyB64
          : backupPubKeyB64;
      if (!forceNewKey && hasBackup && knownRemotePub != null && knownRemotePub.isNotEmpty) {
        needsRecovery = true;
        publicKeyB64 = knownRemotePub;
        debugPrint(
          '[AuthService] ⚠️ Thiết bị mới có bản sao lưu cho UID $uid -> Kích hoạt luồng khôi phục.',
        );
      } else if (remotePubKeyB64 != null && remotePubKeyB64.isNotEmpty && !forceNewKey) {
        hasUnrecoverable = true;
        final keyPair = await _crypto.generateKeyPairX25519();
        publicKeyB64 = await _crypto.exportPublicKey(keyPair);
        privateKeyB64 = await _crypto.exportPrivateKey(keyPair);
        await _storage.saveUserPrivateKey(uid, privateKeyB64);
        await _storage.saveUserPublicKey(uid, publicKeyB64);
      } else {
        if (remotePubKeyB64 != null && remotePubKeyB64.isNotEmpty && forceNewKey) {
          hasUnrecoverable = true;
        }
        final keyPair = await _crypto.generateKeyPairX25519();
        publicKeyB64 = await _crypto.exportPublicKey(keyPair);
        privateKeyB64 = await _crypto.exportPrivateKey(keyPair);
        await _storage.saveUserPrivateKey(uid, privateKeyB64);
        await _storage.saveUserPublicKey(uid, publicKeyB64);
      }
    } else {
      final isMatch = await _crypto.verifyKeyPairMatch(
        privateKeyB64: privateKeyB64,
        publicKeyB64: publicKeyB64,
      );
      if (!isMatch) {
        publicKeyB64 = await _crypto.derivePublicKeyFromPrivateKey(privateKeyB64);
        await _storage.saveUserPublicKey(uid, publicKeyB64);
      }
    }

    final fingerprint = await _crypto.getPublicKeyFingerprint(publicKeyB64);

    if (!needsRecovery) {
      try {
        final docData = <String, dynamic>{
          'uid': uid,
          'displayName': displayName,
          'email': email,
          'publicKey': publicKeyB64,
          'fingerprint': fingerprint,
          'keystoreProtected': true,
          'photoUrl': ?photoUrl,
        };
        await _safeApi.put('/api/users/me', docData);
        debugPrint('[AuthService] Đã đồng bộ Public Key lên MySQL Backend `users/$uid`');
      } catch (e) {
        debugPrint('[AuthService] Cảnh báo đồng bộ Backend (có thể đang offline): $e');
      }
    }

    final profile = UserSecurityProfile(
      uid: uid,
      displayName: displayName,
      email: email,
      photoUrl: photoUrl,
      publicKeyB64: publicKeyB64,
      publicKeyFingerprint: fingerprint,
      isKeystoreProtected: _storage.isKeystoreBacked,
      needsKeyRecovery: needsRecovery,
      hasRemoteBackup: hasBackup,
      hasUnrecoverableHistory: hasUnrecoverable,
    );

    _currentProfile = profile;
    return profile;
  }

  Future<UserSecurityProfile> restoreUserKeyWithPassphrase({
    required String passphrase,
    bool overwriteExisting = false,
  }) async {
    final profile = _currentProfile;
    if (profile == null) {
      throw StateError('Chưa có thông tin phiên người dùng để khôi phục.');
    }

    final restoredPrivB64 = await _keyBackup.restoreBackup(
      uid: profile.uid,
      passphrase: passphrase,
      overwriteExisting: overwriteExisting,
      expectedPublicKey: overwriteExisting
          ? null
          : (profile.publicKeyB64.isNotEmpty ? profile.publicKeyB64 : null),
    );

    final restoredPubB64 =
        await _crypto.derivePublicKeyFromPrivateKey(restoredPrivB64);
    final fingerprint = await _crypto.getPublicKeyFingerprint(restoredPubB64);

    final updatedProfile = profile.copyWith(
      publicKeyB64: restoredPubB64,
      publicKeyFingerprint: fingerprint,
      needsKeyRecovery: false,
      hasRemoteBackup: true,
      hasUnrecoverableHistory: false,
      isKeystoreProtected: _storage.isKeystoreBacked,
    );
    _currentProfile = updatedProfile;

    try {
      await _safeApi.put('/api/users/me', <String, dynamic>{
        'uid': profile.uid,
        'displayName': profile.displayName,
        'email': profile.email,
        'publicKey': restoredPubB64,
        'fingerprint': fingerprint,
        'keystoreProtected': true,
      });
    } catch (_) {}

    return updatedProfile;
  }

  Future<void> signOut() async {
    try {
      await _googleSignIn.signOut();
    } catch (_) {}
    try {
      await _safeAuth.signOut();
    } catch (_) {}
    _currentProfile = null;
  }
}
