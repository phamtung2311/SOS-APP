import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sos_safe_family/data/models/ai_risk_assessment.dart';
import 'package:sos_safe_family/data/models/call_session.dart';
import 'package:sos_safe_family/data/models/chat_notification.dart';
import 'package:sos_safe_family/data/models/direction_route.dart';
import 'package:sos_safe_family/data/models/encrypted_sos_payload.dart';
import 'package:sos_safe_family/data/models/family.dart';
import 'package:sos_safe_family/data/models/geofence.dart';
import 'package:sos_safe_family/data/models/journey_session.dart';
import 'package:sos_safe_family/data/models/location_access_log.dart';
import 'package:sos_safe_family/data/models/medical_card.dart';
import 'package:sos_safe_family/data/models/sos_drill.dart';
import 'package:sos_safe_family/data/models/sos_event.dart';
import 'package:sos_safe_family/data/models/trust_circle.dart';
import 'package:sos_safe_family/data/services/ai_risk_analysis_service.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/biometric_service.dart';
import 'package:sos_safe_family/data/services/call_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/dead_man_switch_service.dart';
import 'package:sos_safe_family/data/services/device_mdm_service.dart';
import 'package:sos_safe_family/data/services/duress_pin_service.dart';
import 'package:sos_safe_family/data/services/emergency_medical_card_service.dart';
import 'package:sos_safe_family/data/services/encrypted_local_db_service.dart';
import 'package:sos_safe_family/data/services/external_sos_trigger_service.dart';
import 'package:sos_safe_family/data/services/fall_crash_detector.dart';
import 'package:sos_safe_family/data/services/fall_crash_service.dart';
import 'package:sos_safe_family/data/services/key_backup_service.dart';
import 'package:sos_safe_family/data/services/geofence_service.dart';
import 'package:sos_safe_family/data/services/journey_share_link_service.dart';
import 'package:sos_safe_family/data/services/journey_stream_service.dart';
import 'package:sos_safe_family/data/services/location_foreground_task_service.dart';
import 'package:sos_safe_family/data/services/location_share_service.dart';
import 'package:sos_safe_family/data/services/native_security_service.dart';
import 'package:sos_safe_family/core/backend_config.dart';
import 'package:sos_safe_family/core/flag_secure_controller.dart';
import 'package:sos_safe_family/data/services/notification_service.dart';
import 'package:sos_safe_family/data/services/offline_sms_service.dart';
import 'package:sos_safe_family/data/services/pickup_ping_service.dart';
import 'package:sos_safe_family/data/services/protection_health_service.dart';
import 'package:sos_safe_family/data/services/ringtone_service.dart';
import 'package:sos_safe_family/data/services/push_service.dart';
import 'package:sos_safe_family/data/services/realtime_socket_service.dart';
import 'package:sos_safe_family/data/services/replay_guard.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/data/services/sos_audio_service.dart';
import 'package:sos_safe_family/data/services/sos_drill_service.dart';
import 'package:sos_safe_family/data/services/sos_evidence_service.dart';
import 'package:sos_safe_family/data/services/sos_service.dart';
import 'package:sos_safe_family/data/services/tamper_detector.dart';
import 'package:sos_safe_family/data/services/trip_share_service.dart';
import 'package:sos_safe_family/data/services/trust_circle_service.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_identity_resolver.dart';
import 'package:uuid/uuid.dart';

/// Trạng thái ủy quyền chia sẻ vị trí & kết nối 2 chiều giữa hai người dùng.
enum MemberConnectionStatus {
  /// Đang gửi lời mời đi — chờ đối phương chấp thuận ủy quyền vị trí
  pendingOutgoing,

  /// Nhận được lời mời đến — đang chờ tôi phê duyệt hoặc từ chối
  pendingIncoming,

  /// Đã chấp thuận 2 chiều — vị trí được giải mã và chia sẻ E2EE
  accepted,
}

/// Đại diện cho một thành viên trong vòng tròn gia đình được quản lý động.
class FamilyMemberItem {
  final String id;
  final String name;
  final String relation;
  final Color avatarColor;
  final bool isSharing;
  final int? battery;
  final String? lastUpdated;
  final LatLng? location;
  final String? email;
  final MemberConnectionStatus status;
  final bool isMocked;
  final String? photoUrl;

  /// Đang tạm ẩn vị trí — vị trí thật không được trả về.
  final bool isGhost;
  final DateTime? ghostUntil;

  /// Tôi có đang thiết lập giám hộ thành viên này không.
  final bool isGuardian;

  /// Tôi có đang bật nhận cảnh báo rời vùng của thành viên này không.
  final bool alertEnabled;

  /// Tôi có đang cho phép thành viên này xem vị trí của mình không.
  final bool canViewMyLocation;

  /// Thành viên này có đang là Phụ huynh giám hộ khóa cứng của tôi không (tôi không thể chặn vị trí).
  final bool isGuardedByMember;

  /// Trạng thái yêu cầu giám hộ từ thành viên này gửi sang tôi: `'none'`, `'pending'`, `'active'`.
  final String guardianStatus;

  /// Trạng thái yêu cầu giám hộ tôi gửi sang thành viên này: `'none'`, `'pending'`, `'active'`.
  final String outgoingGuardianStatus;

  /// Thành viên này đã chấp nhận khóa cứng giám hộ cho tôi chưa.
  final bool outgoingGuardianLocked;

  /// Thành viên này có đang cho phép tôi xem vị trí không.
  final bool peerCanShareWithMe;

  /// Biệt danh / tên gợi nhớ do CHÍNH NGƯỜI DÙNG đặt cho thành viên này.
  ///
  /// Chỉ lưu cục bộ trên thiết bị của người đặt (SharedPreferences,
  /// key `member_nickname_<memberId>`) — không đồng bộ lên Firestore nên
  /// người khác trong vòng tròn không nhìn thấy.
  final String? nickname;

  /// Vai trò trong gia đình từ API `/api/families`: 'parent' | 'child'.
  final String? familyRole;

  const FamilyMemberItem({
    required this.id,
    required this.name,
    required this.relation,
    required this.avatarColor,
    this.isSharing = true,
    this.battery,
    this.lastUpdated,
    this.location,
    this.email,
    this.status = MemberConnectionStatus.accepted,
    this.isMocked = false,
    this.photoUrl,
    this.isGhost = false,
    this.ghostUntil,
    this.nickname,
    this.isGuardian = false,
    this.alertEnabled = true,
    this.canViewMyLocation = true,
    this.isGuardedByMember = false,
    this.guardianStatus = 'none',
    this.outgoingGuardianStatus = 'none',
    this.outgoingGuardianLocked = false,
    this.peerCanShareWithMe = true,
    this.familyRole,
  });

  bool get isAccepted => status == MemberConnectionStatus.accepted;
  bool get isPendingOutgoing =>
      status == MemberConnectionStatus.pendingOutgoing;
  bool get isPendingIncoming =>
      status == MemberConnectionStatus.pendingIncoming;
  bool get isPending => isPendingOutgoing || isPendingIncoming;

  /// Tên hiển thị ưu tiên: biệt danh (đã trim) nếu có, ngược lại tên gốc.
  String get displayName => (nickname != null && nickname!.trim().isNotEmpty)
      ? nickname!.trim()
      : name;

  String get relationLabel {
    final rel = relation.trim();
    // Dữ liệu cũ còn nhãn bạn bè -> hiển thị theo ngôn ngữ gia đình.
    if (rel.isEmpty || rel == 'Bạn bè' || rel == 'Bạn thân') {
      return familyRoleLabel ?? 'Người thân';
    }
    return rel;
  }

  /// 'Phụ huynh' / 'Con' nếu đã biết vai trò trong gia đình.
  String? get familyRoleLabel =>
      familyRole == null ? null : FamilyRole.label(familyRole);

  bool get isFamilyChild =>
      FamilyRole.normalize(familyRole) == FamilyRole.child;
  bool get isFamilyParent =>
      FamilyRole.normalize(familyRole) == FamilyRole.parent;

  String get displayNameWithRelation => '$displayName ($relationLabel)';

  /// `true` khi biệt danh hiện tại khác với tên gốc của tài khoản.
  bool get hasNickname =>
      nickname != null &&
      nickname!.trim().isNotEmpty &&
      nickname!.trim() != name.trim();

  String get initial =>
      name.trim().isNotEmpty ? name.trim().substring(0, 1).toUpperCase() : '?';

  FamilyMemberItem copyWith({
    String? id,
    String? name,
    String? relation,
    Color? avatarColor,
    bool? isSharing,
    int? battery,
    String? lastUpdated,
    LatLng? location,
    String? email,
    MemberConnectionStatus? status,
    bool? isMocked,
    String? photoUrl,
    bool? isGhost,
    DateTime? ghostUntil,
    bool clearGhost = false,
    String? nickname,
    bool? isGuardian,
    bool? alertEnabled,
    bool? canViewMyLocation,
    bool? isGuardedByMember,
    String? guardianStatus,
    String? outgoingGuardianStatus,
    bool? outgoingGuardianLocked,
    bool? peerCanShareWithMe,
    String? familyRole,
    bool clearLocation = false,
    bool clearBattery = false,
    bool clearLastUpdated = false,
    bool clearPhotoUrl = false,
    bool clearNickname = false,
  }) {
    return FamilyMemberItem(
      id: id ?? this.id,
      name: name ?? this.name,
      relation: relation ?? this.relation,
      avatarColor: avatarColor ?? this.avatarColor,
      isSharing: isSharing ?? this.isSharing,
      battery: clearBattery ? null : (battery ?? this.battery),
      lastUpdated: clearLastUpdated ? null : (lastUpdated ?? this.lastUpdated),
      location: clearLocation ? null : (location ?? this.location),
      email: email ?? this.email,
      status: status ?? this.status,
      isMocked: isMocked ?? this.isMocked,
      photoUrl: clearPhotoUrl ? null : (photoUrl ?? this.photoUrl),
      isGhost: clearGhost ? false : (isGhost ?? this.isGhost),
      ghostUntil: clearGhost ? null : (ghostUntil ?? this.ghostUntil),
      nickname: clearNickname ? null : (nickname ?? this.nickname),
      isGuardian: isGuardian ?? this.isGuardian,
      alertEnabled: alertEnabled ?? this.alertEnabled,
      canViewMyLocation: canViewMyLocation ?? this.canViewMyLocation,
      isGuardedByMember: isGuardedByMember ?? this.isGuardedByMember,
      guardianStatus: guardianStatus ?? this.guardianStatus,
      outgoingGuardianStatus:
          outgoingGuardianStatus ?? this.outgoingGuardianStatus,
      outgoingGuardianLocked:
          outgoingGuardianLocked ?? this.outgoingGuardianLocked,
      peerCanShareWithMe: peerCanShareWithMe ?? this.peerCanShareWithMe,
      familyRole: familyRole ?? this.familyRole,
    );
  }
}

/// Chế độ bảo mật của khóa phiên
enum SessionKeyMode {
  /// Mã hóa đầu cuối (E2EE) ECDH X25519
  e2eeX25519,

  /// Khóa đối xứng dự phòng dẫn xuất từ phòng/vòng tròn (Fallback)
  fallbackDerived,
}

/// Khóa phiên đã được phân giải kèm chế độ bảo mật
class ResolvedSessionKey {
  final Uint8List keyBytes;
  final SessionKeyMode mode;

  const ResolvedSessionKey({required this.keyBytes, required this.mode});
}

/// Giao diện cập nhật danh sách thành viên vòng tròn phục vụ kiểm thử.
abstract class CircleMembersWriter {
  Future<void> updateUserMembers({
    required String docUid,
    required String targetMemberUid,
    required bool add,
  });
}

class ChatPreviewInfo {
  final String lastMessageText;
  final DateTime timestamp;
  final int unreadCount;
  final bool isFromMe;

  ChatPreviewInfo({
    required this.lastMessageText,
    required this.timestamp,
    required this.unreadCount,
    required this.isFromMe,
  });

  ChatPreviewInfo copyWith({
    String? lastMessageText,
    DateTime? timestamp,
    int? unreadCount,
    bool? isFromMe,
  }) {
    return ChatPreviewInfo(
      lastMessageText: lastMessageText ?? this.lastMessageText,
      timestamp: timestamp ?? this.timestamp,
      unreadCount: unreadCount ?? this.unreadCount,
      isFromMe: isFromMe ?? this.isFromMe,
    );
  }
}

class AuditLogLocationRef {
  final LatLng location;
  final String? memberId;

  const AuditLogLocationRef({required this.location, this.memberId});
}

/// Trạng thái ứng dụng dùng chung cho các màn hình.
///
/// Giữ vị trí GPS hiện tại, danh sách vùng an toàn, sự kiện SOS đang hoạt
/// động và nhật ký kiểm toán — nhờ đó nút SOS ở `MainScreen` và màn hình
/// `SecurityScreen` không phải truyền dữ liệu qua constructor.
enum TripShareVerifyStatus { verified, notFound, unknown }

class TripShareVerifyResult {
  const TripShareVerifyResult.verified(this.share)
      : status = TripShareVerifyStatus.verified;
  const TripShareVerifyResult.notFound()
      : status = TripShareVerifyStatus.notFound,
        share = null;
  const TripShareVerifyResult.unknown()
      : status = TripShareVerifyStatus.unknown,
        share = null;

  final TripShareVerifyStatus status;
  final TripShare? share;
}

class AppState extends ChangeNotifier {
  AppState({
    CryptoService? cryptoService,
    BiometricService? biometricService,
    TamperDetector? tamperDetector,
    AuthService? authService,
    LocationShareService? locationShareService,
    PushService? pushService,
    CallService? callService,
    BackendApiClient? apiClient,
    RealtimeSocketService? realtimeService,
    SecureStorageService? secureStorage,
    this.circleMembersWriter,
    AiRiskAnalysisService? aiRiskAnalysisService,
    JourneyStreamService? journeyStreamService,
    EncryptedLocalDbService? encryptedLocalDb,
    SosAudioService? sosAudioService,
    NativeSecurityService? nativeSecurityService,
    DeviceMdmService? deviceMdmService,
    LocationForegroundTaskService? foregroundTaskService,
    ExternalSosTriggerService? externalSosTriggerService,
    OfflineSmsService? offlineSmsService,
    ProtectionHealthService? protectionHealthService,
    FallCrashService? fallCrashService,
    PickupPingService? pickupPingService,
    EmergencyMedicalCardService? emergencyMedicalCardService,
    TrustCircleService? trustCircleService,
    SosDrillService? sosDrillService,
    this.enableTrustCircle = false,
    this.enableSosDrill = false,
    Future<int?> Function()? batteryLevelReader,
    SharedPreferences? preferences,
  }) : _crypto = cryptoService ?? CryptoService(),
       _biometric = biometricService ?? BiometricService(),
       _tamper = tamperDetector ?? TamperDetector(),
       _injectedApiClient = apiClient,
       _injectedRealtime = realtimeService,
       _auth =
           authService ??
           AuthService(cryptoService: cryptoService, apiClient: apiClient),
       _storage =
           secureStorage ??
           (authService?.secureStorage ?? SecureStorageService()),
       _aiRiskService = aiRiskAnalysisService ?? const AiRiskAnalysisService(),
       _journeyStreamService =
           journeyStreamService ??
           JourneyStreamService(
             cryptoService: cryptoService ?? CryptoService(),
           ),
       _foregroundTaskService =
           foregroundTaskService ?? LocationForegroundTaskService(),
       _batteryLevelReader =
           batteryLevelReader ??
           (nativeSecurityService ?? const NativeSecurityService())
               .getBatteryLevel {
    if (preferences != null) {
      _prefs = preferences;
    }
    _encryptedLocalDb =
        encryptedLocalDb ??
        EncryptedLocalDbService(crypto: _crypto, secureStorage: _storage);
    _sosEvidenceService = SosEvidenceService(
      apiClientProvider: _tryGetApi,
      secureStorage: _storage,
      currentUidProvider: () => _currentUserUid,
      nativeSecurity: nativeSecurityService,
    );
    _deviceMdm =
        deviceMdmService ??
        DeviceMdmService(
          apiClientProvider: _tryGetApi,
          secureStorage: _storage,
          encryptedLocalDb: _encryptedLocalDb,
          nativeSecurity: nativeSecurityService,
          prefsProvider: _ensurePrefs,
          currentUidProvider: () => _currentUserUid,
          publicKeyFingerprintProvider: () =>
              _userProfile?.publicKeyFingerprint,
          signingKeyProvider: _sosEvidenceService.ensureSigningIdentity,
          onWipeSigningKey: _sosEvidenceService.deleteSigningIdentity,
          onForceWipeLogout: _handleForcedSecurityLogout,
          onAccountLockedLogout: _handleForcedSecurityLogout,
        );
    _tamper.onFakeGpsDetected = () {
      unawaited(
        _deviceMdm.reportSecurityEvent(
          eventType: 'FAKE_GPS',
          severity: 'HIGH',
          metadata: const <String, dynamic>{'source': 'tamper_detector'},
        ),
      );
    };
    _biometric.onBruteForceLockout = (int attempts) {
      unawaited(
        _deviceMdm.reportSecurityEvent(
          eventType: 'BRUTE_FORCE',
          severity: 'HIGH',
          metadata: <String, dynamic>{
            'attempts': attempts,
            'surface': 'pin_unlock',
          },
        ),
      );
    };
    HttpBackendApiClient.shared.onAccountLocked = (String message) {
      unawaited(_deviceMdm.handleAccountLocked(message));
    };
    _sosAudioService = sosAudioService ?? SosAudioService(crypto: _crypto);
    _duressPinService = DuressPinService(
      biometricService: _biometric,
      deviceMdmService: _deviceMdm,
      onDispatchCovertSos: _dispatchCovertDuressSos,
      onRecordCovertAudio: _recordCovertDuressAudio,
      onResolveCovertSos: _resolveCovertDuressSos,
    );
    _offlineSmsService =
        offlineSmsService ??
        OfflineSmsService(secureStorage: _storage, cryptoService: _crypto);
    _protectionHealthService =
        protectionHealthService ??
        ProtectionHealthService(
          apiProvider: _tryGetApi,
          isLocationSharingActive: () =>
              _isMyLocationSharingEnabled ||
              isLocationLockedByGuardian ||
              _deadManSwitchService.isArmed,
          onRestartBackgroundService: () =>
              _foregroundTaskService.syncServiceState(
                isSharingLocation:
                    _isMyLocationSharingEnabled ||
                    _deadManSwitchService.isArmed,
                isSosActive: isSosActive,
              ),
        );
    _protectionHealthService.addListener(_onProtectionHealthChanged);
    if (enableTrustCircle) {
      _trustCircleService =
          trustCircleService ??
          TrustCircleService(
            apiProvider: _tryGetApi,
            secureStorage: _storage,
            cryptoService: _crypto,
            currentUidProvider: () => _currentUserUid,
            currentPublicKeyProvider: () => _userProfile?.publicKeyB64,
          );
      _trustCircleService!.addListener(_onTrustCircleChanged);
    }
    if (enableSosDrill) {
      _sosDrillService =
          sosDrillService ?? SosDrillService(apiProvider: _tryGetApi);
      _sosDrillService!.addListener(_onSosDrillChanged);
    }
    _deadManSwitchService = DeadManSwitchService(
      apiProvider: _tryGetApi,
      biometricService: _biometric,
      duressPinService: _duressPinService,
      cryptoService: _crypto,
      currentUserUidProvider: () => _currentUserUid,
      wrapSessionKeyForPeers: _wrapRawKeyForAcceptedPeers,
      wrapTrustCircleKeysForPeers: enableTrustCircle
          ? (rawKey) => _trustCircleService!.wrapSosKeyForTrustCircle(rawKey)
          : null,
      locationProvider: () async {
        if (_hideSosPosition) return null;
        final loc = _currentLocation;
        return loc == null ? null : (loc.latitude, loc.longitude);
      },
      onForegroundSync: (bool armed) async {
        await _foregroundTaskService.syncServiceState(
          isSharingLocation: _isMyLocationSharingEnabled || armed,
          isSosActive: isSosActive,
        );
      },
      onLocalExpiryFallback: (timer) =>
          _deadManSwitchService.handleServerBackedExpiry(timer),
      onRefreshSosEvents: refreshSosEventsFromServer,
      isOfflineSmsEnabled: () => _offlineSmsService.isEnabled,
      onOfflineSmsFallback: (DeadManTimerState timer) async {
        if (!_offlineSmsService.isEnabled) return;
        final pos = _currentLocation;
        final result = await _offlineSmsService.sendOfflineSos(
          sosId: 'dms_offline_${timer.id}',
          senderName: _userProfile?.displayName ?? 'Thành viên',
          lat: pos?.latitude ?? _lastPosition?.latitude,
          lng: pos?.longitude ?? _lastPosition?.longitude,
          timestamp: DateTime.now(),
          batteryPercent: _batteryLevel,
        );
        if (result.ok) {
          final hhmm = DateTime.now().toIso8601String().substring(11, 16);
          addAuditLog(
            '$hhmm - [SMS DỰ PHÒNG] Dead Man Switch ngoại tuyến đã chuyển SMS (${result.mode})',
          );
        }
      },
    );
    _duressPinService.onDispatchDeadManFakeCancel =
        _deadManSwitchService.dispatchDuressFakeCancelToBackend;
    _externalSosTriggerService =
        externalSosTriggerService ?? ExternalSosTriggerService();
    _externalSosTriggerService.onTrigger = _handleExternalSosTrigger;
    _fallCrashService =
        fallCrashService ??
        FallCrashService(
          speedMpsProvider: () =>
              (_lastPosition != null && _lastPosition!.speed >= 0)
              ? _lastPosition!.speed
              : null,
        );
    _fallCrashService.onAutoSos = _handleFallCrashAutoSos;
    _fallCrashService.onCountdownStarted = _handleFallCrashCountdownStarted;
    _fallCrashService.addListener(_onFallCrashChanged);
    _pickupPingService =
        pickupPingService ??
        PickupPingService(
          apiProvider: _tryGetApi,
          cryptoService: _crypto,
          wrapKeyForParents: _wrapRawKeyForParents,
        );
    _emergencyMedicalCardService =
        emergencyMedicalCardService ??
        EmergencyMedicalCardService(
          secureStorage: _storage,
          cryptoService: _crypto,
        );
    _emergencyMedicalCardService.addListener(_onMedicalCardChanged);
    try {
      FlutterForegroundTask.addTaskDataCallback(_onForegroundTaskData);
    } catch (_) {}
    _sosAudioService.setOnPlaybackCompleted(() {
      if (_isDisposed) return;
      if (_isPlayingSosAudio) {
        _isPlayingSosAudio = false;
        notifyListeners();
      }
    });
    _biometric.addListener(_onBiometricStateChanged);
    _sosService = SosService(cryptoService: _crypto);
    _locationShareService =
        locationShareService ??
        LocationShareService(cryptoService: _crypto, apiClient: apiClient);
    _pushService = pushService ?? PushService(apiClient: apiClient, storage: _storage);
    _callService =
        callService ??
        CallService(apiClient: apiClient, realtimeService: realtimeService);
    _geofences = GeofenceService.seedGeofences();
    _initAuthListener();
    unawaited(_externalSosTriggerService.initialize());
    unawaited(_offlineSmsService.initialize());
    unawaited(_protectionHealthService.checkHealth());
    unawaited(_fallCrashService.initialize());
    unawaited(_emergencyMedicalCardService.initialize());
    try {
      _lifecycleListener = AppLifecycleListener(
        onResume: () {
          if (!_isDisposed) {
            unawaited(_flagSecure.reapply().then((_) {
              if (!_isDisposed) notifyListeners();
            }));
          }
          if (!_isDisposed && _currentUserUid != null) {
            unawaited(refreshProtectionHealth());
          }
        },
      );
    } catch (_) {}
    // Nạp biệt danh & cài đặt khóa nhạy cảm từ local storage (không chặn UI khởi động).
    unawaited(loadSensitiveDataLockSetting());
    unawaited(loadFlagSecureSetting());
    unawaited(loadGrandparentModeSetting());
    loadMemberNicknames();
  }

  final CryptoService _crypto;
  final BiometricService _biometric;
  final TamperDetector _tamper;
  final AuthService _auth;
  final SecureStorageService _storage;
  late final EncryptedLocalDbService _encryptedLocalDb;
  late final SosEvidenceService _sosEvidenceService;
  late final DeviceMdmService _deviceMdm;
  late final DuressPinService _duressPinService;
  late final DeadManSwitchService _deadManSwitchService;
  late final ExternalSosTriggerService _externalSosTriggerService;
  late final OfflineSmsService _offlineSmsService;
  late final ProtectionHealthService _protectionHealthService;
  late final FallCrashService _fallCrashService;
  late final PickupPingService _pickupPingService;
  late final EmergencyMedicalCardService _emergencyMedicalCardService;
  final bool enableTrustCircle;
  final bool enableSosDrill;
  TrustCircleService? _trustCircleService;
  SosDrillService? _sosDrillService;
  AppLifecycleListener? _lifecycleListener;
  final LocationForegroundTaskService _foregroundTaskService;
  late final SosAudioService _sosAudioService;
  late final LocationShareService _locationShareService;
  final Future<int?> Function() _batteryLevelReader;

  bool get isTrustCircleEnabled => enableTrustCircle;
  bool get isSosDrillEnabled => enableSosDrill;

  EncryptedLocalDbService get encryptedLocalDb => _encryptedLocalDb;
  bool _localStorageFailed = false;
  bool get localStorageFailed => _localStorageFailed;

  // Local history writes must not interrupt SOS delivery. Do not log the data
  // or try to persist an audit entry when the database itself is unavailable.
  void _persistLocal(Future<void> write) {
    unawaited(write.catchError((Object _) => _markLocalStorageFailure()));
  }

  void _markLocalStorageFailure() {
    if (_isDisposed || _localStorageFailed) return;
    _localStorageFailed = true;
    notifyListeners();
  }
  SosEvidenceService get sosEvidenceService => _sosEvidenceService;
  DeviceMdmService get deviceMdmService => _deviceMdm;
  DuressPinService get duressPinService => _duressPinService;
  DeadManSwitchService get deadManSwitchService => _deadManSwitchService;
  ExternalSosTriggerService get externalSosTriggerService =>
      _externalSosTriggerService;
  OfflineSmsService get offlineSmsService => _offlineSmsService;
  ProtectionHealthService get protectionHealthService =>
      _protectionHealthService;
  FallCrashService get fallCrashService => _fallCrashService;
  PickupPingService get pickupPingService => _pickupPingService;
  EmergencyMedicalCardService get emergencyMedicalCardService =>
      _emergencyMedicalCardService;
  TrustCircleService get trustCircleService =>
      _trustCircleService ??= TrustCircleService(
        apiProvider: () => null,
        secureStorage: _storage,
        cryptoService: _crypto,
        currentUidProvider: () => _currentUserUid,
        currentPublicKeyProvider: () => _userProfile?.publicKeyB64,
      );
  List<TrustCircleContact> get ownedTrustContacts => enableTrustCircle
      ? (_trustCircleService?.ownedContacts ?? const [])
      : const [];
  List<TrustCircleContact> get incomingTrustContacts => enableTrustCircle
      ? (_trustCircleService?.incomingContacts ?? const [])
      : const [];
  List<TrustCircleSosGrant> get activeTrustSosGrants => enableTrustCircle
      ? (_trustCircleService?.activeGrants ?? const [])
      : const [];

  Future<void> refreshTrustCircle() async {
    if (!enableTrustCircle || _trustCircleService == null) return;
    await _trustCircleService!.refreshAll();
  }

  Future<String?> inviteTrustContact({
    String? trustedEmail,
    String? trustedUid,
    required String contactName,
    String relationshipLabel = 'Hàng xóm',
    int defaultTtlMinutes = 120,
  }) async {
    if (!enableTrustCircle || _trustCircleService == null) {
      return 'Tính năng Vòng tin cậy hiện không bật trong phiên bản này';
    }
    return _trustCircleService!.inviteContact(
      trustedEmail: trustedEmail,
      trustedUid: trustedUid,
      contactName: contactName,
      relationshipLabel: relationshipLabel,
      defaultTtlMinutes: defaultTtlMinutes,
    );
  }

  Future<String?> respondTrustContact(String contactId, String action) async {
    if (!enableTrustCircle || _trustCircleService == null) {
      return 'Tính năng Vòng tin cậy hiện không bật trong phiên bản này';
    }
    return _trustCircleService!.respondContact(contactId, action);
  }

  Future<String?> revokeTrustContact(String contactId) async {
    if (!enableTrustCircle || _trustCircleService == null) {
      return 'Tính năng Vòng tin cậy hiện không bật trong phiên bản này';
    }
    return _trustCircleService!.revokeContact(contactId);
  }

  void _onTrustCircleChanged() {
    if (!_isDisposed) notifyListeners();
  }

  SosDrillService get sosDrillService =>
      _sosDrillService ??= SosDrillService(apiProvider: () => null);
  SosDrillReport? get latestSosDrillReport =>
      enableSosDrill ? _sosDrillService?.latestReport : null;
  SosDrillCadence get sosDrillCadence => enableSosDrill
      ? (_sosDrillService?.cadence ?? const SosDrillCadence())
      : const SosDrillCadence();
  SosDrill? get activeSosDrillNotice =>
      enableSosDrill ? _sosDrillService?.activeDrillNotice : null;

  void clearSosDrillNotice() {
    if (!enableSosDrill) return;
    _sosDrillService?.clearActiveDrillNotice();
  }

  Future<void> refreshSosDrills() async {
    if (!enableSosDrill || _sosDrillService == null) return;
    final family = myFamily;
    if (family == null) return;
    await _sosDrillService!.fetchDrills(family.id);
  }

  Future<({SosDrillReport? report, String? error})>
  startMonthlySosDrill() async {
    if (!enableSosDrill || _sosDrillService == null) {
      return (
        report: null,
        error: 'Tính năng Diễn tập SOS hằng tháng hiện không bật trong phiên bản này',
      );
    }
    final family = myFamily;
    if (family == null) {
      return (report: null, error: 'Chưa tham gia gia đình');
    }
    return _sosDrillService!.startDrill(family.id);
  }

  Future<String?> participateInSosDrill({String? drillId}) async {
    if (!enableSosDrill || _sosDrillService == null) {
      return 'Tính năng Diễn tập SOS hằng tháng hiện không bật trong phiên bản này';
    }
    final family = myFamily;
    if (family == null) return 'Chưa tham gia gia đình';
    final targetId =
        drillId ??
        _sosDrillService!.activeDrillNotice?.drillId ??
        _sosDrillService!.latestReport?.drill.drillId ??
        (_sosDrillService!.drills.isNotEmpty
            ? _sosDrillService!.drills.first.drillId
            : '');
    if (targetId.isEmpty) {
      return 'Hiện chưa có đợt diễn tập SOS nào';
    }
    return _sosDrillService!.ackParticipated(
      familyId: family.id,
      drillId: targetId,
      healthSnapshot: _protectionHealthService.snapshot?.toSyncPayload(),
    );
  }

  void _onSosDrillChanged() {
    if (!_isDisposed) notifyListeners();
  }

  MedicalCard get medicalCard => _emergencyMedicalCardService.card;
  bool get isFallCrashCountdownActive => _fallCrashService.isCountdownActive;
  void Function(FallCrashDetectionEvent event)? onFallCrashCountdownRequested;
  ProtectionHealthSnapshot? get protectionHealthSnapshot =>
      _protectionHealthService.snapshot;
  List<FamilyMemberProtectionHealth> get familyProtectionHealth =>
      _protectionHealthService.familyMembersHealth;
  SosAudioService get sosAudioService => _sosAudioService;

  void _onProtectionHealthChanged() {
    if (!_isDisposed) notifyListeners();
  }

  void _onFallCrashChanged() {
    if (!_isDisposed) notifyListeners();
  }

  void _onMedicalCardChanged() {
    if (!_isDisposed) notifyListeners();
  }

  Future<void> saveMedicalCard(MedicalCard card) =>
      _emergencyMedicalCardService.saveCard(card);

  Future<void> setMedicalCardLockScreenEnabled(bool enabled) =>
      _emergencyMedicalCardService.setShowOnLockScreen(enabled);

  void _handleFallCrashCountdownStarted(FallCrashDetectionEvent event) {
    if (_isDisposed) return;
    final hhmm = DateTime.now().toIso8601String().substring(11, 16);
    addAuditLog(
      '$hhmm - ${event.isCrash ? "Phát hiện va chạm xe máy" : "Phát hiện ngã"} (${event.peakG.toStringAsFixed(1)}g): bắt đầu đếm ngược ${_fallCrashService.countdownSeconds}s',
    );
    onFallCrashCountdownRequested?.call(event);
    notifyListeners();
  }

  Future<void> _handleFallCrashAutoSos(FallCrashDetectionEvent event) async {
    if (_isDisposed) return;
    try {
      await triggerSos(triggerSource: event.kind);
    } catch (e) {
      debugPrint('[AppState] Auto SOS from ${event.kind} failed: $e');
    }
  }

  Future<ProtectionHealthSnapshot> refreshProtectionHealth({
    bool forceSync = false,
  }) async {
    final snap = await _protectionHealthService.checkHealth(
      forceSync: forceSync,
    );
    final family = myFamily;
    if (family != null && _tryGetApi() != null) {
      unawaited(
        _protectionHealthService.fetchFamilyProtectionHealth(family.id),
      );
    }
    return snap;
  }

  Future<void> syncProtectionHealth() => _protectionHealthService.syncHealth();

  String? _forcedSecurityNotice;
  String? get forcedSecurityNotice => _forcedSecurityNotice;

  void clearForcedSecurityNotice() {
    if (_forcedSecurityNotice == null) return;
    _forcedSecurityNotice = null;
    notifyListeners();
  }

  Future<void> _handleForcedSecurityLogout(String reason) async {
    _forcedSecurityNotice = reason;
    await signOut();
    notifyListeners();
  }

  bool _isDisposed = false;
  bool _isRecordingSosAudio = false;
  bool _isPlayingSosAudio = false;
  Uint8List? _incomingSosAudioBytes;
  int? _incomingSosAudioDurationSec;

  bool get isRecordingSosAudio => _isRecordingSosAudio;
  bool get isPlayingSosAudio => _isPlayingSosAudio;
  bool get hasIncomingSosAudio =>
      _incomingSosAudioBytes != null && _incomingSosAudioBytes!.isNotEmpty;
  int? get incomingSosAudioDurationSec => _incomingSosAudioDurationSec;

  Future<List<SosEvent>> loadLocalEncryptedSosHistory({int limit = 50}) {
    final ownerUid = _currentUserUid ?? 'local_guest';
    return _encryptedLocalDb.loadSosHistory(ownerUid, limit: limit);
  }

  Future<List<SosEvent>> getEncryptedSosHistory({int limit = 50}) =>
      loadLocalEncryptedSosHistory(limit: limit);

  Future<bool> playIncomingSosAudio() async {
    final bytes = _incomingSosAudioBytes;
    if (bytes == null || bytes.isEmpty) return false;
    final ok = await _sosAudioService.playDecryptedBytes(bytes);
    _isPlayingSosAudio = ok;
    notifyListeners();
    return ok;
  }

  Future<void> stopIncomingSosAudio() async {
    await _sosAudioService.stopPlayback();
    _isPlayingSosAudio = false;
    notifyListeners();
  }

  late final PushService _pushService;
  final BackendApiClient? _injectedApiClient;
  final RealtimeSocketService? _injectedRealtime;
  final CircleMembersWriter? circleMembersWriter;
  final AiRiskAnalysisService _aiRiskService;
  final JourneyStreamService _journeyStreamService;
  JourneyStreamService get journeyStreamService => _journeyStreamService;
  JourneySession? _currentJourney;
  SecretKey? _currentJourneyKey;
  DateTime? _currentJourneyServerExpiresAt;
  JourneySession? get currentJourney => _currentJourney;
  SecretKey? get currentJourneyKey => _currentJourneyKey;
  bool get isJourneyActive =>
      _currentJourney != null &&
      (_currentJourney!.status == JourneyStatus.active ||
          _currentJourney!.status == JourneyStatus.deviated);
  final List<JourneySession> _circleJourneys = <JourneySession>[];
  List<JourneySession> get circleJourneys => List.unmodifiable(_circleJourneys);
  JourneySession? get activePartnerJourney {
    for (final j in _circleJourneys) {
      if (j.status == JourneyStatus.deviated) return j;
    }
    for (final j in _circleJourneys) {
      if (j.status == JourneyStatus.active) return j;
    }
    return null;
  }

  AiRiskAssessment? _currentAiRisk;

  BackendApiClient? get apiClient => _tryGetApi();
  RealtimeSocketService? get realtimeService => _tryGetRealtime();

  StreamSubscription<UserSecurityProfile?>? _authSub;
  StreamSubscription<String?>? _idTokenSub;
  Timer? _circleSyncRetryTimer;
  int _circleSyncRetryAttempt = 0;
  bool _hasSyncedCircleMembers = false;
  bool _isRecoveringAuthSession = false;
  StreamSubscription<Map<String, dynamic>>? _familyUpdatedSub;
  StreamSubscription<Map<String, dynamic>>? _familyInviteUsedSub;
  StreamSubscription<Map<String, dynamic>>? _familyInvitationSub;
  StreamSubscription<Map<String, dynamic>>? _socketConnectedSub;
  StreamSubscription<Map<String, dynamic>>? _deviceCommandSub;
  StreamSubscription<Map<String, dynamic>>? _locationsSub;
  StreamSubscription<Map<String, dynamic>>? _geofenceEventsSub;
  StreamSubscription<Map<String, dynamic>>? _safeZoneUpdatedSub;
  StreamSubscription<Map<String, dynamic>>? _safeZoneDeletedSub;
  StreamSubscription<Map<String, dynamic>>? _circleMemberUpdatedSub;
  StreamSubscription<Map<String, dynamic>>? _circleMemberRemovedSub;
  StreamSubscription<Map<String, dynamic>>? _circlePrivacyUpdatedSub;
  StreamSubscription<Map<String, dynamic>>? _guardianRequestSub;
  StreamSubscription<Map<String, dynamic>>? _journeyUpdatedSub;
  late final SosService _sosService;
  final Uuid _uuid = const Uuid();
  GeofenceAlertEvent? _lastGeofenceAlert;
  final Map<String, DateTime> _parentWatchLastAlertByZone =
      <String, DateTime>{};
  final Set<String> _parentWatchZoneOutside = <String>{};
  final Map<String, DateTime> _childOutsideSinceByZone = <String, DateTime>{};
  final Map<String, DateTime> _parentWatchOutsideSinceByZone =
      <String, DateTime>{};

  // ---- Tài khoản & Mật mã ----
  UserSecurityProfile? _userProfile;
  String? _currentUserUid;
  String? _currentUserEmail;
  bool _isAuthLoading = false;

  // ---- Trạng thái SOS Relay & Cloud Delivery ----
  bool _isMySos = false;

  // ---- Gọi thoại E2EE (signaling Firestore `calls/{callId}`) ----
  late final CallService _callService;
  CallSession? _activeCallSession;
  StreamSubscription<CallSession>? _activeCallSub;
  StreamSubscription<List<CallSession>>? _incomingCallsSub;
  final List<CallSession> _incomingCalls = <CallSession>[];

  /// Phiên gọi hiện tại (đang chuông / đang đàm thoại) — `null` khi không có.
  CallSession? get activeCallSession => _activeCallSession;

  /// Danh sách cuộc gọi đến đang chờ xử lý.
  List<CallSession> get incomingCalls => List.unmodifiable(_incomingCalls);
  bool _isSosDelivered = false;
  String? _sosError;
  bool _sosNeedsFamily = false;

  /// SOS bị máy chủ từ chối vì chưa có gia đình (409 FAMILY_REQUIRED):
  /// UI hướng người dùng tạo/tham gia gia đình ở tab Gia đình.
  bool get sosNeedsFamily => _sosNeedsFamily;
  LatLng? _focusedLocation;
  String? _focusedMemberId;
  String? get focusedMemberId => _focusedMemberId;

  // Giao diện kiểu Bump: mở app vào thẳng Bản đồ gia đình (tab 2).
  int _selectedNavIndex = 2;
  int get selectedNavIndex => _selectedNavIndex;

  void setSelectedNavIndex(int index) {
    if (_selectedNavIndex != index) {
      _selectedNavIndex = index;
      notifyListeners();
      if ((index == 0 || index == 1) && _userProfile != null) {
        unawaited(refreshFamilyData());
      }
    }
  }

  int? get requestedTabIndex => _selectedNavIndex;
  void requestTab(int index) => setSelectedNavIndex(index);
  void clearRequestedTabIndex() {}

  DirectionRoute? _activeDirectionRoute;
  DirectionRoute? get activeDirectionRoute => _activeDirectionRoute;

  String? _isolatedMapMemberId;
  String? get isolatedMapMemberId => _isolatedMapMemberId;

  void setDirectionRoute(DirectionRoute? route) {
    _activeDirectionRoute = route;
    if (route != null) {
      _isolatedMapMemberId = route.targetMemberId;
      _focusedMemberId = route.targetMemberId;
      _selectedNavIndex = 2; // Auto-target Map tab (index 2)
    }
    notifyListeners();
  }

  void clearDirectionRoute() {
    _activeDirectionRoute = null;
    notifyListeners();
  }

  void exitIsolatedMapMode() {
    _activeDirectionRoute = null;
    _isolatedMapMemberId = null;
    _focusedLocation = null;
    _focusedMemberId = null;
    notifyListeners();
  }

  StreamSubscription<Map<String, dynamic>>? _sosEventsSub;

  // ---- Thông báo tin nhắn Messenger In-App & Android Notification ----
  IncomingChatNotification? _activeChatNotification;
  IncomingChatNotification? get activeChatNotification =>
      _activeChatNotification;
  final Set<String> _notifiedFamilyInvitationIds = <String>{};

  void clearChatNotification() {
    _activeChatNotification = null;
    notifyListeners();
  }

  String? _activeChatPeerUid;
  String? get activeChatPeerUid => _activeChatPeerUid;

  void setActiveChatPeerUid(String? uid) {
    _activeChatPeerUid = uid;
  }

  final Map<String, StreamSubscription<Map<String, dynamic>>>
  _chatSubscriptions = {};
  final Set<String> _processedChatMsgIds = {};
  final Map<String, Uint8List> _chatKeyCache = {};
  final Map<String, SessionKeyMode> _chatKeyModeCache = {};
  bool _isDemoSessionActive = false;
  bool _hasAttemptedDemoRestore = false;

  static const String _prefDemoEmail = 'sos_demo_session_email';
  static const String _prefDemoName = 'sos_demo_session_name';
  static const String _prefDemoUid = 'sos_demo_session_uid';

  void _initAuthListener() {
    try {
      _authSub = _auth.authStateChanges().listen(
        (profile) {
          if (profile == null && _isDemoSessionActive) {
            return;
          }
          final wasAuthenticated = _currentUserUid != null;
          _userProfile = profile;
          if (profile == null) {
            _clearCurrentUserInvitationState(
              preserveLocalMembers: !wasAuthenticated,
            );
            if (BackendConfig.allowDemoAuth && !_hasAttemptedDemoRestore) {
              _hasAttemptedDemoRestore = true;
              unawaited(_restoreSavedDemoSession());
            }
          } else {
            _isDemoSessionActive = false;
            _syncCurrentUserInvitationState(profile);
          }
          notifyListeners();
        },
        onError: (e) {
          debugPrint('[AppState] authStateChanges error: $e');
        },
      );
      _idTokenSub = _auth.idTokenChanges().listen(
        (uid) {
          if (_isDisposed || uid == null || uid.isEmpty) return;
          if (_currentUserUid != uid) return;
          // Khi Firebase ID Token vừa sẵn sàng hoặc được làm mới sau cold boot,
          // nối lại Socket.IO và đồng bộ lại vòng tròn nếu lần đầu từng lỗi 401.
          unawaited(_recoverSessionAfterAuthTokenReady());
        },
        onError: (e) {
          debugPrint('[AppState] idTokenChanges error: $e');
        },
      );
      if (BackendConfig.allowDemoAuth && !_hasAttemptedDemoRestore) {
        _hasAttemptedDemoRestore = true;
        unawaited(_restoreSavedDemoSession());
      }
    } catch (e) {
      debugPrint('[AppState] auth init skipped: $e');
    }
  }

  /// Tự động khôi phục phiên đăng nhập kiểm thử đã lưu (chỉ khi ALLOW_DEMO_AUTH=true).
  Future<void> _restoreSavedDemoSession() async {
    if (_isDisposed || !BackendConfig.allowDemoAuth || _userProfile != null) {
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedEmail = (prefs.getString(_prefDemoEmail) ?? '').trim();
      final savedName = (prefs.getString(_prefDemoName) ?? '').trim();
      final savedUid = (prefs.getString(_prefDemoUid) ?? '').trim();
      if (savedEmail.isEmpty || _isDisposed || _userProfile != null) return;
      debugPrint('[AppState] ♻️ Khôi phục phiên đăng nhập đã lưu: $savedEmail');
      await signInWithTestAccount(
        email: savedEmail,
        displayName: savedName,
        uid: savedUid.isNotEmpty ? savedUid : null,
      );
    } catch (e) {
      debugPrint('[AppState] Bỏ qua khôi phục phiên demo: $e');
    }
  }

  void _onForegroundTaskData(Object data) {
    if (_isDisposed || _currentUserUid == null) return;
    if (data is Map && data['type'] == 'location_heartbeat') {
      unawaited(handleForegroundHeartbeatTick());
    }
  }

  /// Được gọi định kỳ từ foreground service / heartbeat timer để giữ nhịp GPS & DMS.
  @visibleForTesting
  Future<void> handleForegroundHeartbeatTick() =>
      _probeAndPublishLiveGpsHeartbeat();

  Future<void> _recoverSessionAfterAuthTokenReady() async {
    if (_isDisposed || _isRecoveringAuthSession || _currentUserUid == null) {
      return;
    }
    _isRecoveringAuthSession = true;
    try {
      final realtime = _tryGetRealtime();
      if (realtime != null) {
        unawaited(realtime.connect());
      }
      unawaited(_deadManSwitchService.syncActiveTimer());
      unawaited(refreshSosEventsFromServer());
      unawaited(_externalSosTriggerService.consumePendingTriggers());
      unawaited(_protectionHealthService.checkHealth());
      if (!_hasSyncedCircleMembers) {
        await _auth.syncCurrentProfileToBackend();
        await refreshSocialAndCircle();
        if (_hasSyncedCircleMembers && !_isDisposed) {
          initSosListener();
          initLocationListeners();
        }
      }
    } finally {
      _isRecoveringAuthSession = false;
    }
  }

  void _scheduleCircleSyncRetry() {
    if (_isDisposed || _hasSyncedCircleMembers || _currentUserUid == null) {
      return;
    }
    if (_circleSyncRetryTimer?.isActive == true) return;
    const backoffSeconds = <int>[2, 4, 8, 15, 30];
    if (_circleSyncRetryAttempt >= backoffSeconds.length) return;
    final delaySec = backoffSeconds[_circleSyncRetryAttempt];
    _circleSyncRetryAttempt++;
    debugPrint(
      '[AppState] Lên lịch đồng bộ lại danh bạ sau ${delaySec}s (lần $_circleSyncRetryAttempt/${backoffSeconds.length})',
    );
    _circleSyncRetryTimer = Timer(Duration(seconds: delaySec), () {
      _circleSyncRetryTimer = null;
      if (_isDisposed || _hasSyncedCircleMembers || _currentUserUid == null) {
        return;
      }
      unawaited(_recoverSessionAfterAuthTokenReady());
    });
  }

  void _clearCurrentUserInvitationState({bool preserveLocalMembers = false}) {
    _familyUpdatedSub?.cancel();
    _familyUpdatedSub = null;
    _privacyExpiry?.cancel();
    _privacyNoticeSub?.cancel();
    privacyNotice = null;
    _circleSyncRetryTimer?.cancel();
    _circleSyncRetryTimer = null;
    _circleSyncRetryAttempt = 0;
    _hasSyncedCircleMembers = false;
    _familyInviteUsedSub?.cancel();
    _familyInviteUsedSub = null;
    _familyInvitationSub?.cancel();
    _familyInvitationSub = null;
    _incomingFamilyInvitations = const [];
    _outgoingFamilyInvitations = const [];
    _socketConnectedSub?.cancel();
    _socketConnectedSub = null;
    _deviceCommandSub?.cancel();
    _deviceCommandSub = null;
    _sosEventsSub?.cancel();
    _sosEventsSub = null;
    _locationsSub?.cancel();
    _locationsSub = null;
    _geofenceEventsSub?.cancel();
    _geofenceEventsSub = null;
    _safeZoneUpdatedSub?.cancel();
    _safeZoneUpdatedSub = null;
    _safeZoneDeletedSub?.cancel();
    _safeZoneDeletedSub = null;
    _circleMemberUpdatedSub?.cancel();
    _circleMemberUpdatedSub = null;
    _circleMemberRemovedSub?.cancel();
    _circleMemberRemovedSub = null;
    _circlePrivacyUpdatedSub?.cancel();
    _circlePrivacyUpdatedSub = null;
    _guardianRequestSub?.cancel();
    _guardianRequestSub = null;
    _journeyUpdatedSub?.cancel();
    _journeyUpdatedSub = null;
    _familyAlertSub?.cancel();
    _familyAlertSub = null;
    _familyTaskSub?.cancel();
    _familyTaskSub = null;
    _familyDrillSub?.cancel();
    _familyDrillSub = null;
    _families = const [];
    _familyAlerts = const [];
    _pendingEmergencies.clear();
    _familyTasks = const [];
    _elderCheckinsToday = const [];
    _locationAccessLogs = const [];
    _cancelFamilyAlertBannerTimer();
    _lastFamilyAlertBanner = null;
    _lastFamilyTaskNotice = null;
    _clearMedicationReminders();
    _globalPositionSub?.cancel();
    _globalPositionSub = null;
    _locationHeartbeatTimer?.cancel();
    _locationHeartbeatTimer = null;
    for (final sub in _chatSubscriptions.values) {
      sub.cancel();
    }
    _chatSubscriptions.clear();
    _chatKeyCache.clear();
    _chatKeyModeCache.clear();
    _processedChatMsgIds.clear();
    _notifiedFamilyInvitationIds.clear();
    _activeChatNotification = null;
    _activeChatPeerUid = null;
    _currentUserUid = null;
    _currentUserEmail = null;
    if (!preserveLocalMembers) {
      _familyMembers.clear();
      _clearSessionSosState();
    }
    _guardianSafeZones = <Geofence>[];
    _circleJourneys.clear();
    _currentAiRisk = null;
    stopIncomingCallListener();
    _clearActiveCall();
    unawaited(_pushService.clearSubscriptions());
  }

  StreamSubscription<Position>? _globalPositionSub;
  Timer? _locationHeartbeatTimer;

  /// Heartbeat vị trí 60s/lần khi đang chia sẻ để watchdog mất tín hiệu
  /// của backend không báo oan khi người dùng đứng yên (không có GPS mới).
  void _startLocationHeartbeat() {
    _locationHeartbeatTimer?.cancel();
    _locationHeartbeatTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      unawaited(_probeAndPublishLiveGpsHeartbeat());
    });
  }

  /// Chỉ đẩy heartbeat khi thiết bị thực sự có tín hiệu GPS sống.
  /// Nếu GPS bị tắt hoặc mất sóng (timeout), tuyệt đối KHÔNG gửi lại tọa độ cũ
  /// để Watchdog ở Backend phát hiện đúng trạng thái mất tín hiệu định vị.
  Future<void> _probeAndPublishLiveGpsHeartbeat() async {
    if (_isDisposed || _currentUserUid == null) return;
    final shouldPublishLocation =
        !routinePaused && (_isMyLocationSharingEnabled || isLocationLockedByGuardian);
    final shouldSendDmsHeartbeat = _deadManSwitchService.isArmed && !_hideSosPosition;
    if (!shouldPublishLocation && !shouldSendDmsHeartbeat) return;
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) return;
      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return;
      }
      final freshPos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      ).timeout(const Duration(seconds: 5));
      if (_isDisposed || _currentUserUid == null) return;
      _lastPosition = freshPos;
      _currentLocation = LatLng(freshPos.latitude, freshPos.longitude);
      if (shouldPublishLocation) {
        await _publishMyCurrentLocation(freshPos, force: true);
      }
      if (shouldSendDmsHeartbeat && !_hideSosPosition) {
        await _deadManSwitchService.sendEncryptedHeartbeatIfNeeded(
          lat: freshPos.latitude,
          lng: freshPos.longitude,
        );
      }
    } catch (_) {
      // Mất tín hiệu GPS / timeout -> bỏ qua không gửi tọa độ cũ.
    }
  }

  Future<void> _initializeLocationSafely() async {
    try {
      if (_lastPosition != null) {
        await _publishMyCurrentLocation(_lastPosition!, force: true);
      }
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) return;
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 8),
        ),
      );
      updatePosition(pos);
      await _publishMyCurrentLocation(pos, force: true);

      await _globalPositionSub?.cancel();
      _globalPositionSub =
          Geolocator.getPositionStream(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              distanceFilter: 10,
            ),
          ).listen(
            (p) => updatePosition(p),
            onError: (Object err) {
              debugPrint('[AppState] Global position stream error: $err');
            },
          );
    } catch (e) {
      debugPrint('[AppState] initial location publish skipped: $e');
    }
  }

  String _normalizeEmail(String? value) => (value ?? '').trim().toLowerCase();

  void _syncCurrentUserInvitationState(UserSecurityProfile profile) {
    final normalizedEmail = _normalizeEmail(profile.email);
    if (normalizedEmail.isEmpty || profile.uid.isEmpty) {
      _deviceMdm.resetSessionState();
      unawaited(_foregroundTaskService.stop());
      _clearCurrentUserInvitationState();
      _elderCheckinsToday = const [];
      _locationAccessLogs = const [];
      _clearMedicationReminders();
      return;
    }

    if (_currentUserUid != null && _currentUserUid != profile.uid) {
      _clearSessionSosState();
    }
    _currentUserUid = profile.uid;
    _currentUserEmail = normalizedEmail;
    _circleSyncRetryTimer?.cancel();
    _circleSyncRetryTimer = null;
    _circleSyncRetryAttempt = 0;
    _hasSyncedCircleMembers = false;

    _familyUpdatedSub?.cancel();
    _familyInviteUsedSub?.cancel();
    _familyInvitationSub?.cancel();
    _socketConnectedSub?.cancel();
    _deviceCommandSub?.cancel();
    _normalizeExistingMemberIds();

    final realtime = _tryGetRealtime();
    realtime?.connect();

    initSosListener();
    initLocationListeners();
    unawaited(loadLocalEncryptedCaches());
    unawaited(loadSensitiveDataLockSetting());
    unawaited(refreshBatteryLevel());
    unawaited(_initializeLocationSafely());
    _startLocationHeartbeat();
    unawaited(_deviceMdm.registerCurrentDevice());
    unawaited(_deviceMdm.syncAndExecutePendingCommands());
    syncCircleMembersToFirestore();
    _syncGlobalChatListeners();
    _pushService.initialize(
      currentUserUid: profile.uid,
      onForegroundMessage: (message) => _handleFcmMessage(message),
      onMessageOpenedApp: (message) =>
          _handleFcmMessage(message, openedApp: true),
    );

    unawaited(_deadManSwitchService.syncActiveTimer());
    unawaited(_externalSosTriggerService.consumePendingTriggers());
    unawaited(_protectionHealthService.checkHealth());

    if (_tryGetApi() != null) {
      unawaited(refreshFamilyData());
      unawaited(refreshSocialAndCircle());
      unawaited(syncCircleJourneys());
      if (enableTrustCircle && _trustCircleService != null) {
        unawaited(_trustCircleService!.refreshAll());
      }
    }

    _initGuardianRealtimeListeners(realtime);

    if (realtime != null) {
      _familyUpdatedSub = realtime.events('family:privacy').listen((data) {
        if (data['familyId'] == null || data['familyId'] == myFamily?.id) {
          unawaited(refreshFamilyData());
        }
      });
      _privacyNoticeSub?.cancel();
      _privacyNoticeSub = realtime.events('family:privacy-notice').listen((data) {
        if (data['familyId'] != myFamily?.id) return;
        privacyNotice = data['message'] as String?;
        notifyListeners();
      });
      _familyInvitationSub = realtime.events('family:invitation').listen((
        data,
      ) {
        final rawInv = data['invitation'];
        if (rawInv is Map) {
          final inv = FamilyInvitation.fromJson(
            Map<String, dynamic>.from(rawInv),
          );
          _notifyIncomingFamilyInvitation(inv);
        }
        unawaited(refreshFamilyData());
      });
      _socketConnectedSub = realtime.events('socket:connected').listen((data) {
        if (!_isDisposed) notifyListeners();
        if (data['connected'] == false) return;
        unawaited(_pushService.syncAfterReconnect(_currentUserUid));
        unawaited(refreshSocialAndCircle());
        unawaited(refreshFamilyData());
        unawaited(syncCircleJourneys());
        unawaited(_deviceMdm.syncAndExecutePendingCommands());
        unawaited(_deadManSwitchService.syncActiveTimer());
        unawaited(_externalSosTriggerService.consumePendingTriggers());
        unawaited(_protectionHealthService.checkHealth());
        unawaited(refreshSosEventsFromServer());
      });
      _deviceCommandSub = realtime.events('device:command').listen((data) {
        unawaited(_deviceMdm.executeCommand(data));
      });
    }
  }

  VoidCallback? onPushTabRequested;

  void _handleFcmMessage(RemoteMessage message, {bool openedApp = false}) {
    if (_isDisposed) return;
    final title = message.notification?.title ?? 'Cảnh báo an toàn';
    final body = message.notification?.body ?? 'Có thông báo mới từ gia đình';
    final hhmm = DateTime.now().toIso8601String().substring(11, 16);
    addAuditLog('$hhmm - [THÔNG BÁO ĐẨY] $title: $body');

    final type = (message.data['type'] ?? '').toString().trim();
    final sessionUid = _currentUserUid;
    if (sessionUid == null) return;
    if (openedApp) {
      final tab = pushDestination(message.data);
      if (tab != null) {
        setSelectedNavIndex(tab);
        onPushTabRequested?.call();
      }
    }
    if (type == 'call') {
      // Re-fetch authorized ringing calls, ignoring stale or ended sessions.
      stopIncomingCallListener();
      startIncomingCallListener();
      return;
    }
    if (type == 'chat') {
      unawaited(refreshSocialAndCircle());
      return;
    }
    if (type == 'geofence_exit' || type == 'sos_ack') {
      if (type == 'sos_ack') unawaited(refreshSosEventsFromServer());
      if (type == 'geofence_exit') unawaited(refreshFamilyData());
      return;
    }
    if (type.startsWith('family')) {
      unawaited(refreshFamilyData());
    }
    if (type == 'sos_drill') {
      if (enableSosDrill && _sosDrillService != null) {
        unawaited(
          _sosDrillService!.handleIncomingDrillSignal(
            message.data,
            fallbackFamilyId: myFamily?.id,
          ),
        );
      }
      return;
    }
    if (type.startsWith('trust_circle')) {
      return;
    }
    if (type == 'sos') {
      final sosId = (message.data['sosId'] ?? '').toString().trim();
      if (sosId.isNotEmpty && _activeSos?.sosId != sosId) {
        final api = _tryGetApi();
        if (api != null) {
          unawaited(
            api
                .get('/api/sos-events/${Uri.encodeComponent(sosId)}')
                .then((resp) async {
                  if (_isDisposed || _currentUserUid != sessionUid) return;
                  final rawEvent = resp['event'];
                  if (rawEvent is Map) {
                    await _handleSosEventPayload(
                      Map<String, dynamic>.from(rawEvent),
                    );
                  }
                  if (_isDisposed || _currentUserUid != sessionUid) return;
                  if (openedApp) {
                    setSelectedNavIndex(2);
                    if (_activeSos != null &&
                        (_activeSos!.lat != 0 || _activeSos!.lng != 0)) {
                      focusLocation(LatLng(_activeSos!.lat, _activeSos!.lng));
                    }
                  }
                })
                .catchError((Object e) {
                  debugPrint('[AppState] FCM SOS fetch skipped ($sosId): $e');
                }),
          );
        }
      } else if (openedApp) {
        setSelectedNavIndex(2);
        if (_activeSos != null &&
            (_activeSos!.lat != 0 || _activeSos!.lng != 0)) {
          focusLocation(LatLng(_activeSos!.lat, _activeSos!.lng));
        }
      }
    }
  }

  Future<void> refreshSocialAndCircle() async {
    final api = _tryGetApi();
    if (api == null || _currentUserUid == null) return;
    // Safe zones are E2EE-encrypted with a member-specific key. Wait for
    // circle members to load before attempting to decode them; otherwise
    // startup can temporarily decode zero zones and overwrite the UI state.
    final membersAndZonesFuture = refreshCircleMembers().then(
      (_) => syncGuardianSafeZones(),
    );
    await Future.wait<void>(<Future<void>>[
      membersAndZonesFuture,
      refreshFamilyData(),
    ]);
  }

  Future<void> refreshCircleMembers() async {
    final api = _tryGetApi();
    if (api == null || _currentUserUid == null) return;
    try {
      final resp = await api.get('/api/users/me/members');
      final raw = resp['members'] as List<dynamic>? ?? const <dynamic>[];
      var changed = false;
      for (final item in raw) {
        if (item is! Map) continue;
        final data = Map<String, dynamic>.from(item);
        final peerUid = (data['uid'] ?? '').toString().trim();
        if (peerUid.isEmpty || peerUid == _currentUserUid) continue;
        final peerPubKey = (data['publicKey'] as String?)?.trim();
        if (peerPubKey != null && peerPubKey.isNotEmpty) {
          final previous = _userPublicKeyCache[peerUid];
          _userPublicKeyCache[peerUid] = peerPubKey;
          if (previous != null && previous != peerPubKey) {
            _invalidateChatCachesForPeer(peerUid);
          }
        }
        final relation =
            (data['relation'] as String?)?.trim().isNotEmpty == true
            ? (data['relation'] as String).trim()
            : 'Người thân';
        final isGuardian = data['isGuardian'] as bool? ?? false;
        final alertEnabled = data['alertEnabled'] as bool? ?? true;
        final canViewMyLocation = data['canViewLocation'] as bool? ?? true;
        final isGuardedByMember = data['isGuardedByMember'] as bool? ?? false;
        final guardianStatus = (data['guardianStatus'] as String?) ?? 'none';
        final outgoingGuardianStatus =
            (data['outgoingGuardianStatus'] as String?) ?? 'none';
        final outgoingGuardianLocked =
            data['outgoingGuardianLocked'] as bool? ?? false;
        final peerCanShareWithMe = data['peerCanShareWithMe'] as bool? ?? true;
        final peerIsGhost = data['isGhost'] as bool? ?? false;
        final peerGhostUntil = DateTime.tryParse('${data['ghostUntil'] ?? ''}');

        final existingIdx = _familyMembers.indexWhere((m) => m.id == peerUid);
        if (existingIdx == -1) {
          _familyMembers.add(
            _withSavedNickname(
              FamilyMemberItem(
                id: peerUid,
                name:
                    (data['displayName'] as String?)?.trim().isNotEmpty == true
                    ? (data['displayName'] as String).trim()
                    : 'Người thân',
                relation: relation,
                avatarColor:
                    memberPalette[_familyMembers.length % memberPalette.length],
                lastUpdated: 'Đã kết nối',
                email: data['email'] as String?,
                status: MemberConnectionStatus.accepted,
                photoUrl: data['photoUrl'] as String?,
                isGuardian: isGuardian,
                alertEnabled: alertEnabled,
                canViewMyLocation: canViewMyLocation,
                isGuardedByMember: isGuardedByMember,
                guardianStatus: guardianStatus,
                outgoingGuardianStatus: outgoingGuardianStatus,
                outgoingGuardianLocked: outgoingGuardianLocked,
                peerCanShareWithMe: peerCanShareWithMe,
                isGhost: peerIsGhost,
                ghostUntil: peerGhostUntil,
                isSharing: peerIsGhost ? false : peerCanShareWithMe,
              ),
            ),
          );
          changed = true;
        } else {
          final old = _familyMembers[existingIdx];
          final updated = old.copyWith(
            relation: relation,
            isGuardian: isGuardian,
            alertEnabled: alertEnabled,
            canViewMyLocation: canViewMyLocation,
            isGuardedByMember: isGuardedByMember,
            guardianStatus: guardianStatus,
            outgoingGuardianStatus: outgoingGuardianStatus,
            outgoingGuardianLocked: outgoingGuardianLocked,
            peerCanShareWithMe: peerCanShareWithMe,
            isGhost: peerIsGhost,
            ghostUntil: peerGhostUntil,
            clearGhost: !peerIsGhost,
            isSharing: peerIsGhost
                ? false
                : (peerCanShareWithMe ? old.isSharing : false),
            clearLocation: peerIsGhost || !peerCanShareWithMe,
          );
          if (updated.relation != old.relation ||
              updated.isGuardian != old.isGuardian ||
              updated.alertEnabled != old.alertEnabled ||
              updated.canViewMyLocation != old.canViewMyLocation ||
              updated.isGuardedByMember != old.isGuardedByMember ||
              updated.guardianStatus != old.guardianStatus ||
              updated.outgoingGuardianStatus != old.outgoingGuardianStatus ||
              updated.outgoingGuardianLocked != old.outgoingGuardianLocked ||
              updated.peerCanShareWithMe != old.peerCanShareWithMe ||
              updated.isGhost != old.isGhost) {
            _familyMembers[existingIdx] = updated;
            changed = true;
          }
        }
      }
      for (final entry in List<MapEntry<String, Map<String, dynamic>>>.from(
        _pendingLocationPayloads.entries,
      )) {
        if (_familyMembers.any((m) => m.id == entry.key)) {
          _pendingLocationPayloads.remove(entry.key);
          await _handleLocationPayload(entry.value);
        }
      }
      _hasSyncedCircleMembers = true;
      _circleSyncRetryAttempt = 0;
      _circleSyncRetryTimer?.cancel();
      _circleSyncRetryTimer = null;
      if (changed) {
        notifyListeners();
        _syncGlobalChatListeners();
        if (_lastPosition != null) {
          unawaited(_publishMyCurrentLocation(_lastPosition!, force: true));
        }
        api
            .get('/api/locations')
            .then((locResp) async {
              final rawLocs =
                  locResp['locations'] as List<dynamic>? ?? const <dynamic>[];
              for (final item in rawLocs) {
                if (item is Map) {
                  await _handleLocationPayload(Map<String, dynamic>.from(item));
                }
              }
            })
            .catchError((_) {});
      }
    } catch (e) {
      debugPrint('[AppState] refreshCircleMembers skipped: $e');
      _scheduleCircleSyncRetry();
    }
  }

  Future<void> syncGuardianSafeZones() async {
    final api = _tryGetApi();
    final myUid = _currentUserUid;
    if (api == null || myUid == null || myUid.isEmpty) return;
    try {
      final resp = await api.listSafeZones();
      final raw = resp['zones'] as List<dynamic>? ?? const <dynamic>[];
      final decodedZones = <Geofence>[];
      for (final item in raw) {
        if (item is! Map) continue;
        final zone = await _decodeRemoteSafeZone(
          Map<String, dynamic>.from(item),
        );
        if (zone != null) {
          final existing = _guardianSafeZones.where((z) => z.id == zone.id);
          decodedZones.add(
            existing.isNotEmpty
                ? zone.copyWith(isInside: existing.first.isInside)
                : zone,
          );
        }
      }
      // Do not erase already visible zones when the backend returned records
      // but they could not be decrypted yet because member keys are not ready.
      // A later sync, after members/keys are available, will replace this list.
      if (raw.isEmpty || decodedZones.isNotEmpty) {
        _guardianSafeZones = decodedZones;
        if (_currentLocation != null) {
          _evaluateGuardianSafeZones(_currentLocation!);
        }
        notifyListeners();
      } else {
        debugPrint(
          '[AppState] safe-zone sync deferred: ${raw.length} zone(s) could not be decrypted',
        );
      }
    } catch (e) {
      // Keep the last known zones on transient API or key-resolution errors.
      debugPrint('[AppState] syncGuardianSafeZones skipped: $e');
    }
  }

  Future<Geofence?> _decodeRemoteSafeZone(Map<String, dynamic> raw) async {
    final myUid = _currentUserUid;
    if (myUid == null || myUid.isEmpty) return null;
    final zoneId = (raw['zoneId'] ?? '').toString().trim();
    final guardianUid = (raw['guardianUid'] ?? '').toString().trim();
    final targetUid = (raw['targetUid'] ?? '').toString().trim();
    final zoneName = (raw['zoneName'] ?? 'Vùng an toàn').toString().trim();
    final zoneType = (raw['zoneType'] ?? 'custom').toString().trim();
    final radiusKm = (raw['radiusKm'] as num?)?.toDouble() ?? 1.0;
    final cooldownMinutes = (raw['cooldownMinutes'] as num?)?.toInt() ?? 5;
    final maxOutsideMinutes = (raw['maxOutsideMinutes'] as num?)?.toInt() ?? 0;
    final isActive = raw['isActive'] as bool? ?? true;
    final encryptedZone = (raw['encryptedZone'] ?? '').toString().trim();
    if (zoneId.isEmpty || encryptedZone.isEmpty) return null;

    final peerUid = guardianUid == myUid ? targetUid : guardianUid;
    final roomId = getCircleRoomId(peerUid: peerUid);
    try {
      final keyBytes = await resolveSosSessionKey(
        targetUid: peerUid,
        sessionKeyId: roomId,
      );
      final payload = await _crypto.decryptLocationPayload(
        encryptedBase64: encryptedZone,
        key: SecretKey(keyBytes),
      );
      final lat = (payload['lat'] as num).toDouble();
      final lng = (payload['lng'] as num).toDouble();
      final decodedRadiusKm =
          (payload['radiusKm'] as num?)?.toDouble() ?? radiusKm;
      final decodedType = (payload['zoneType'] as String?) ?? zoneType;
      final decodedMaxOutside =
          (payload['maxOutsideMinutes'] as num?)?.toInt() ?? maxOutsideMinutes;
      return Geofence(
        id: zoneId,
        name: zoneName,
        centerLatitude: lat,
        centerLongitude: lng,
        radiusMeters: decodedRadiusKm * 1000.0,
        radiusKm: decodedRadiusKm,
        isEnabled: isActive,
        guardianUid: guardianUid,
        targetUid: targetUid,
        zoneType: decodedType,
        cooldownMinutes: cooldownMinutes,
        maxOutsideMinutes: decodedMaxOutside < 0 ? 0 : decodedMaxOutside,
      );
    } catch (e) {
      debugPrint('[AppState] _decodeRemoteSafeZone($zoneId) error: $e');
      return null;
    }
  }

  void _initGuardianRealtimeListeners(RealtimeSocketService? realtime) {
    _safeZoneUpdatedSub?.cancel();
    _safeZoneDeletedSub?.cancel();
    _circleMemberUpdatedSub?.cancel();
    _circleMemberRemovedSub?.cancel();
    _circlePrivacyUpdatedSub?.cancel();
    _guardianRequestSub?.cancel();
    _journeyUpdatedSub?.cancel();
    if (realtime == null) return;

    _safeZoneUpdatedSub = realtime.events('safe_zone:updated').listen((
      data,
    ) async {
      final decoded = await _decodeRemoteSafeZone(data);
      if (decoded == null) return;
      final idx = _guardianSafeZones.indexWhere((z) => z.id == decoded.id);
      if (idx == -1) {
        _guardianSafeZones = [decoded, ..._guardianSafeZones];
      } else {
        final copy = List<Geofence>.from(_guardianSafeZones);
        copy[idx] = decoded.copyWith(isInside: copy[idx].isInside);
        _guardianSafeZones = copy;
      }
      if (_currentLocation != null) {
        _evaluateGuardianSafeZones(_currentLocation!);
      }
      notifyListeners();
    });

    _safeZoneDeletedSub = realtime.events('safe_zone:deleted').listen((data) {
      final zoneId = (data['zoneId'] ?? '').toString().trim();
      if (zoneId.isEmpty) return;
      _guardianSafeZones = _guardianSafeZones
          .where((z) => z.id != zoneId)
          .toList();
      notifyListeners();
    });

    _circleMemberUpdatedSub = realtime.events('circle:member_updated').listen((
      data,
    ) {
      unawaited(refreshCircleMembers());
      if (data['revokedByGuardian'] == true) {
        unawaited(syncGuardianSafeZones());
        final targetUid = (data['targetUid'] ?? '').toString().trim();
        final guardianUid = (data['guardianUid'] ?? '').toString().trim();
        if (targetUid == _currentUserUid && guardianUid.isNotEmpty) {
          final guardianName =
              findMemberById(guardianUid)?.displayName ?? 'Người giám hộ';
          final hhmm = DateTime.now().toIso8601String().substring(11, 16);
          addAuditLog(
            '$hhmm - "$guardianName" đã hủy tư cách người giám hộ của bạn',
          );
        }
      }
    });
    _circlePrivacyUpdatedSub = realtime.events('circle:privacy_updated').listen(
      (_) {
        unawaited(refreshCircleMembers());
        final api = _tryGetApi();
        api
            ?.get('/api/locations')
            .then((resp) async {
              final raw =
                  resp['locations'] as List<dynamic>? ?? const <dynamic>[];
              for (final item in raw) {
                if (item is Map) {
                  await _handleLocationPayload(Map<String, dynamic>.from(item));
                }
              }
            })
            .catchError((_) {});
      },
    );
    _guardianRequestSub = realtime.events('circle:guardian_request').listen((
      _,
    ) {
      unawaited(refreshCircleMembers());
    });
    _circleMemberRemovedSub = realtime.events('circle:member_removed').listen((
      data,
    ) {
      final byUid = (data['byUid'] ?? '').toString().trim();
      final memberUid = (data['memberUid'] ?? '').toString().trim();
      final targetUid = (byUid.isNotEmpty && byUid != _currentUserUid)
          ? byUid
          : memberUid;
      if (targetUid.isNotEmpty && targetUid != _currentUserUid) {
        final idx = _familyMembers.indexWhere((m) => m.id == targetUid);
        if (idx != -1) {
          final removed = _familyMembers.removeAt(idx);
          final hhmm = DateTime.now().toIso8601String().substring(11, 16);
          addAuditLog(
            '$hhmm - [GIA ĐÌNH] "${removed.displayName}" đã ngắt kết nối khỏi vòng tròn',
          );
          _syncGlobalChatListeners();
          notifyListeners();
        }
      }
      unawaited(refreshCircleMembers());
    });
    _journeyUpdatedSub = realtime.events('journey:updated').listen((data) {
      unawaited(_handleRemoteJourneyPayload(data));
    });
  }

  static bool isUidLike(String? value) {
    final normalized = (value ?? '').trim();
    if (normalized.isEmpty) return false;
    if (RegExp(r'^demo_m([1-9]|[1-4][0-9]|50)$').hasMatch(normalized)) {
      return true;
    }
    final lower = normalized.toLowerCase();
    if (normalized.contains('_') ||
        normalized.contains('-') ||
        lower.startsWith('uid_') ||
        lower.startsWith('mock_') ||
        lower.startsWith('anonymous')) {
      return false;
    }
    return normalized.length >= 20 &&
        RegExp(r'^[A-Za-z0-9]+$').hasMatch(normalized);
  }

  static bool isSyntheticMemberUid(String? value, {String? email}) {
    final normalized = (value ?? '').trim();
    if (normalized.isEmpty) return false;
    if (RegExp(r'^demo_m([1-9]|[1-4][0-9]|50)$').hasMatch(normalized)) {
      return false;
    }
    final lower = normalized.toLowerCase();
    if (lower.startsWith('mock_') ||
        lower.startsWith('uid_') ||
        lower == 'anonymous' ||
        lower.startsWith('anonymous') ||
        normalized.contains('_')) {
      return true;
    }
    final normalizedEmail = (email ?? '').trim().toLowerCase();
    if (normalizedEmail.isNotEmpty) {
      final expected =
          'uid_${normalizedEmail.replaceAll(RegExp(r'[^a-z0-9]'), '_')}';
      if (lower == expected) return true;
    }
    return false;
  }

  static String canonicalizeCircleSessionKeyId(String? value) {
    final normalized = (value ?? '').trim();
    if (normalized.isEmpty || !normalized.startsWith('circle_')) {
      return normalized;
    }
    final rawParts = normalized.substring('circle_'.length).split('___');
    final uniqueParts =
        rawParts
            .where((part) => part.trim().isNotEmpty)
            .map((part) => part.trim().toLowerCase())
            .toSet()
            .toList()
          ..sort();
    if (uniqueParts.length < 2) {
      return normalized;
    }
    return 'circle_${uniqueParts.join('___')}';
  }

  static String buildChatRoomId({
    required String myUid,
    String? peerUid,
    String? myEmail,
    String? peerEmail,
  }) {
    String left = (myUid.isNotEmpty ? myUid : (myEmail ?? '').trim()).trim();
    String right =
        (peerUid != null && peerUid.trim().isNotEmpty
                ? peerUid
                : (peerEmail ?? '').trim())
            .trim();

    if (left.isEmpty || right.isEmpty) {
      return 'chat_demo_room';
    }

    final roomParts = [left, right]..sort();
    return 'chat_${roomParts[0].replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_')}_${roomParts[1].replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_')}';
  }

  static MemberConnectionStatus resolveInvitationStatus({
    required String statusValue,
    required bool isIncoming,
    required bool isOutgoing,
  }) {
    final normalized = statusValue.toLowerCase();
    if (normalized == 'accepted') {
      return MemberConnectionStatus.accepted;
    }
    if (normalized == 'cancelled' || normalized == 'rejected') {
      return isIncoming
          ? MemberConnectionStatus.pendingIncoming
          : MemberConnectionStatus.pendingOutgoing;
    }
    if (normalized == 'pending') {
      if (isIncoming) {
        return MemberConnectionStatus.pendingIncoming;
      }
      return MemberConnectionStatus.pendingOutgoing;
    }
    return isIncoming
        ? MemberConnectionStatus.pendingIncoming
        : MemberConnectionStatus.pendingOutgoing;
  }

  BackendApiClient? _tryGetApi() {
    if (_injectedApiClient != null) return _injectedApiClient;
    if (HttpBackendApiClient.shared.hasDemoToken) {
      return HttpBackendApiClient.shared;
    }
    try {
      if (Firebase.apps.isNotEmpty) {
        return HttpBackendApiClient.shared;
      }
    } catch (_) {}
    return null;
  }

  RealtimeSocketService? _tryGetRealtime() {
    if (_injectedRealtime != null) return _injectedRealtime;
    if (SocketIoRealtimeService.shared.hasDemoToken) {
      return SocketIoRealtimeService.shared;
    }
    try {
      if (Firebase.apps.isNotEmpty) {
        return SocketIoRealtimeService.shared;
      }
    } catch (_) {}
    return null;
  }

  final Map<String, String> _userPhotoCache = {};
  final Map<String, String> _userPublicKeyCache = {};

  Future<String?> _lookupPhotoUrl({String? uid, String? email}) async {
    final cleanUid = (uid ?? '').trim();
    final cleanEmail = _normalizeEmail(email);

    if (cleanUid.isNotEmpty && _userPhotoCache.containsKey(cleanUid)) {
      return _userPhotoCache[cleanUid];
    }
    if (cleanEmail.isNotEmpty && _userPhotoCache.containsKey(cleanEmail)) {
      return _userPhotoCache[cleanEmail];
    }

    final api = _tryGetApi();
    if (api == null) return null;

    try {
      if (isUidLike(cleanUid)) {
        final resp = await api.get('/api/users/$cleanUid');
        final data = resp['user'] as Map<String, dynamic>?;
        final photo = data?['photoUrl'] as String?;
        if (photo != null && photo.isNotEmpty) {
          _userPhotoCache[cleanUid] = photo;
          if (cleanEmail.isNotEmpty) _userPhotoCache[cleanEmail] = photo;
          return photo;
        }
      }

      if (cleanEmail.isNotEmpty) {
        final resp = await api.get(
          '/api/users/by-email?email=${Uri.encodeQueryComponent(cleanEmail)}',
        );
        final data = resp['user'] as Map<String, dynamic>?;
        final photo = data?['photoUrl'] as String?;
        if (photo != null && photo.isNotEmpty) {
          if (cleanUid.isNotEmpty) _userPhotoCache[cleanUid] = photo;
          _userPhotoCache[cleanEmail] = photo;
          return photo;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<
    ({
      String? uid,
      String? displayName,
      String? photoUrl,
      bool found,
      bool offline,
    })
  >
  _lookupUserByEmail(String normalizedEmail) async {
    if (normalizedEmail.isEmpty) {
      return (
        uid: null,
        displayName: null,
        photoUrl: null,
        found: false,
        offline: false,
      );
    }
    final api = _tryGetApi();
    if (api == null) {
      return (
        uid: null,
        displayName: null,
        photoUrl: null,
        found: false,
        offline: true,
      );
    }
    try {
      final resp = await api.get(
        '/api/users/by-email?email=${Uri.encodeQueryComponent(normalizedEmail)}',
      );
      final data = resp['user'] as Map<String, dynamic>?;
      if (data == null) {
        return (
          uid: null,
          displayName: null,
          photoUrl: null,
          found: false,
          offline: false,
        );
      }
      final candidateUid = (data['uid'] ?? '').toString().trim();
      final realUid = isUidLike(candidateUid) ? candidateUid : null;
      final photo = data['photoUrl'] as String?;
      if (photo != null && photo.isNotEmpty) {
        if (realUid != null) _userPhotoCache[realUid] = photo;
        _userPhotoCache[normalizedEmail] = photo;
      }
      return (
        uid: realUid,
        displayName: data['displayName'] as String?,
        photoUrl: photo,
        found: realUid != null,
        offline: false,
      );
    } catch (e) {
      debugPrint(
        '[AppState] Tra cứu user theo email ($normalizedEmail) lỗi: $e',
      );
      return (
        uid: null,
        displayName: null,
        photoUrl: null,
        found: false,
        offline: true,
      );
    }
  }

  /// Chuẩn hóa member.id chưa phải UID thật (hoặc là synthetic UID) khi userProfile về.
  Future<void> _normalizeExistingMemberIds() async {
    final snapshot = List<FamilyMemberItem>.from(_familyMembers);
    var changed = false;
    for (final m in snapshot) {
      final email = _normalizeEmail(m.email);
      if (!isUidLike(m.id) || isSyntheticMemberUid(m.id, email: m.email)) {
        if (email.isNotEmpty) {
          final lookup = await _lookupUserByEmail(email);
          if (lookup.found && lookup.uid != null) {
            final idx = _familyMembers.indexWhere((item) => item.id == m.id);
            if (idx != -1) {
              _familyMembers[idx] = m.copyWith(
                id: lookup.uid,
                name:
                    (lookup.displayName != null &&
                        lookup.displayName!.isNotEmpty)
                    ? lookup.displayName
                    : m.name,
                photoUrl: lookup.photoUrl ?? m.photoUrl,
              );
              changed = true;
            }
            if (m.isAccepted) {
              await _addCircleMember(lookup.uid!);
            }
          } else if (!lookup.offline &&
              isSyntheticMemberUid(m.id, email: m.email)) {
            _familyMembers.removeWhere((item) => item.id == m.id);
            changed = true;
          }
        } else if (isSyntheticMemberUid(m.id, email: m.email)) {
          _familyMembers.removeWhere((item) => item.id == m.id);
          changed = true;
        }
      } else if (m.photoUrl == null || m.photoUrl!.isEmpty) {
        final photo = await _lookupPhotoUrl(
          uid: isUidLike(m.id) ? m.id : null,
          email: email,
        );
        if (photo != null && photo.isNotEmpty) {
          final idx = _familyMembers.indexWhere((item) => item.id == m.id);
          if (idx != -1) {
            _familyMembers[idx] = m.copyWith(photoUrl: photo);
            changed = true;
          }
        }
      }
    }
    if (changed) {
      notifyListeners();
      _syncGlobalChatListeners();
    }
  }

  /// Đảm bảo tất cả thành viên trong vòng tròn nếu thiếu photoUrl thì tự động tra cứu từ Firestore
  Future<void> resolveMembersPhotoUrls() async {
    var changed = false;
    for (int i = 0; i < _familyMembers.length; i++) {
      final m = _familyMembers[i];
      if (m.photoUrl == null || m.photoUrl!.isEmpty) {
        final photo = await _lookupPhotoUrl(
          uid: isUidLike(m.id) ? m.id : null,
          email: m.email,
        );
        if (photo != null && photo.isNotEmpty) {
          _familyMembers[i] = m.copyWith(photoUrl: photo);
          changed = true;
        }
      }
    }
    if (changed) {
      notifyListeners();
      _syncGlobalChatListeners();
    }
  }

  String _extractBackendErrorCode(Object error) {
    if (error is BackendApiException) {
      return error.code ?? '${error.statusCode}';
    }
    return error.toString();
  }

  Future<void> _writeCircleMemberDoc({
    required BackendApiClient? api,
    required String docUid,
    required String targetMemberUid,
    required bool add,
  }) async {
    final opName = add ? 'addMember' : 'removeMember';
    if (circleMembersWriter != null) {
      try {
        await circleMembersWriter!.updateUserMembers(
          docUid: docUid,
          targetMemberUid: targetMemberUid,
          add: add,
        );
        debugPrint('[AppState] circle_members OK doc=$docUid');
      } catch (e) {
        debugPrint(
          '[AppState] circle_members FAIL ($opName) doc=$docUid code=${_extractBackendErrorCode(e)} error=$e',
        );
      }
      return;
    }

    // Backend V2: thành viên đến từ gia đình (families), không còn endpoint
    // thêm/gỡ circle member riêng lẻ. Luồng thật dựa vào refreshFamilyData
    // + GET /api/users/me/members.
    return;
  }

  /// Thêm thành viên vào vòng tròn gia đình (MySQL `circle_members`).
  Future<void> _addCircleMember(String peerUid) async {
    final myUid = (_currentUserUid ?? _userProfile?.uid ?? '').trim();
    final targetUid = peerUid.trim();
    if (myUid.isEmpty || targetUid.isEmpty || myUid == targetUid) return;
    final api = _tryGetApi();
    if (api == null && circleMembersWriter == null) return;

    await _writeCircleMemberDoc(
      api: api,
      docUid: myUid,
      targetMemberUid: targetUid,
      add: true,
    );
    if (circleMembersWriter != null && isUidLike(targetUid)) {
      await _writeCircleMemberDoc(
        api: api,
        docUid: targetUid,
        targetMemberUid: myUid,
        add: true,
      );
    }
  }

  /// Gỡ thành viên khỏi vòng tròn gia đình (`circle_members`).
  Future<void> _removeCircleMember(String peerUid) async {
    final myUid = (_currentUserUid ?? _userProfile?.uid ?? '').trim();
    final targetUid = peerUid.trim();
    if (myUid.isEmpty || targetUid.isEmpty) return;
    final api = _tryGetApi();
    if (api == null && circleMembersWriter == null) return;

    await _writeCircleMemberDoc(
      api: api,
      docUid: myUid,
      targetMemberUid: targetUid,
      add: false,
    );
    if (circleMembersWriter != null && isUidLike(targetUid)) {
      await _writeCircleMemberDoc(
        api: api,
        docUid: targetUid,
        targetMemberUid: myUid,
        add: false,
      );
    }
  }

  static String reciprocalRelationFor(String relation) {
    switch (relation.trim()) {
      case 'Mẹ':
      case 'Bố':
      case 'Bố/Mẹ':
        return 'Con';
      case 'Con':
      case 'Con trai':
      case 'Con gái':
        return 'Bố/Mẹ';
      case 'Ông':
      case 'Bà':
      case 'Ông/Bà':
        return 'Cháu';
      case 'Cháu':
        return 'Ông/Bà';
      case 'Vợ':
        return 'Chồng';
      case 'Chồng':
        return 'Vợ';
      case 'Anh':
      case 'Chị':
      case 'Anh/Chị':
        return 'Em';
      case 'Em':
        return 'Anh/Chị';
      case 'Bạn bè':
      case 'Bạn thân':
        return 'Người thân';
      case 'Khác':
        return 'Khác';
      default:
        return 'Người thân';
    }
  }

  // ---- Sao lưu & Khôi phục khóa E2EE ----
  KeyBackupService get keyBackupService => KeyBackupService(
    apiClient: _tryGetApi() ?? HttpBackendApiClient.shared,
    secureStorage: _storage,
    cryptoService: _crypto,
  );

  bool get isWaitingForKeyRecovery => _userProfile?.needsKeyRecovery ?? false;
  bool get hasRemoteE2eeBackup => _userProfile?.hasRemoteBackup ?? false;
  bool get hasUnrecoverableHistory =>
      _userProfile?.hasUnrecoverableHistory ?? false;

  /// Kiểm tra lại trạng thái bản sao lưu khóa E2EE trên máy chủ.
  Future<bool> refreshRemoteBackupStatus() async {
    final uid = _currentUserUid;
    if (uid == null || uid.isEmpty) return false;
    final exists = await keyBackupService.hasRemoteBackup(uid);
    if (_userProfile != null && _userProfile!.hasRemoteBackup != exists) {
      _userProfile = _userProfile!.copyWith(hasRemoteBackup: exists);
      notifyListeners();
    }
    return exists;
  }

  /// Khôi phục khóa E2EE bằng mật mã do người dùng nhập.
  Future<bool> restoreE2eeKey(
    String passphrase, {
    bool overwriteExisting = false,
  }) async {
    final updated = await _auth.restoreUserKeyWithPassphrase(
      passphrase: passphrase,
      overwriteExisting: overwriteExisting,
    );
    _userProfile = updated;
    _chatKeyCache.clear();
    _chatKeyModeCache.clear();
    notifyListeners();
    return true;
  }

  /// Tạo hoặc cập nhật bản sao lưu khóa E2EE lên Firestore bằng mật mã.
  Future<bool> createOrUpdateE2eeBackup(
    String passphrase, {
    bool overwriteExisting = false,
  }) async {
    final uid = _currentUserUid;
    if (uid == null || uid.isEmpty) {
      throw StateError('Chưa có thông tin người dùng.');
    }
    final success = await keyBackupService.createBackup(
      uid: uid,
      passphrase: passphrase,
      overwriteExisting: overwriteExisting,
    );
    if (success && _userProfile != null) {
      _userProfile = _userProfile!.copyWith(hasRemoteBackup: true);
      notifyListeners();
    }
    return success;
  }

  /// Người dùng chủ động bỏ qua khôi phục và tạo cặp khóa mới (chấp nhận không đọc được tin cũ).
  Future<void> skipKeyRecoveryAndGenerateNew() async {
    final uid = _currentUserUid;
    if (uid == null || uid.isEmpty) return;
    final updated = await _auth.provisionOrLoadUserKeys(
      uid: uid,
      displayName: _userProfile?.displayName ?? 'Người dùng',
      email: _userProfile?.email ?? '',
      forceNewKey: true,
    );
    _userProfile = updated;
    _chatKeyCache.clear();
    _chatKeyModeCache.clear();
    notifyListeners();
  }

  // ---- Vị trí ----
  Position? _lastPosition;
  LatLng? _currentLocation;
  bool _isMockGps = false;
  bool get _hideSosPosition => ownMembership?.hideEmergencyPosition == true ||
      _prefs?.getBool('privateStop_$currentUserUid') == true;

  Future<void> restoreRoutineSharing() async {
    final api = _tryGetApi();
    final id = myFamily?.id;
    if (api == null || id == null) throw StateError('offline');
    await api.updateMyFamilySharingPolicy(id, canViewLocation: true, emergencyOnlySharing: false);
    await refreshFamilyData();
    await refreshCircleMembers();
  }

  Timer? _privacyExpiry;
  StreamSubscription<Map<String,dynamic>>? _privacyNoticeSub;
  String? privacyNotice;
  FamilyMember? get ownMembership => myFamily?.memberByUid(_currentUserUid ?? '');
  bool get routinePaused {
    final m = ownMembership;
    return m != null && (m.locationPaused || m.emergencyOnlySharing || (!m.canViewLocation && !m.guardianLocked));
  }

  Future<Map<String,dynamic>> privacyRequest(String path, {Map<String,dynamic>? body, bool put = false}) async {
    final api = _tryGetApi();
    if (api == null) throw StateError('offline');
    if (body == null) return api.get(path);
    final uid = currentUserUid;
    final res = await (put ? api.put(path,body) : api.post(path,body));
    if (body['action'] == 'safety' && uid != null) {
      final prefs = await _ensurePrefs();
      await prefs?.setBool('privateStop_$uid', true);
    }
    if (uid != currentUserUid) throw StateError('account changed');
    await refreshFamilyData();
    if (_familyError != null) throw StateError('Cannot confirm family policy');
    if (!_isDisposed && uid == currentUserUid) await refreshCircleMembers();
    return res;
  }

  void _schedulePrivacyRefresh() {
    _privacyExpiry?.cancel();
    final now = DateTime.now();
    final times = [for(final m in myFamily?.members ?? const <FamilyMember>[])
      if(m.pauseUntil != null) m.pauseUntil!];
    if (times.isEmpty) return;
    times.sort();
    final delay = times.first.difference(now);
    _privacyExpiry = Timer(delay.isNegative ? const Duration(seconds:30) : delay + const Duration(seconds:1), () async {
      if (_isDisposed) return;
      await refreshFamilyData();
      if (_isDisposed) return;
      if (_familyError != null) { _schedulePrivacyRefresh(); return; }
      if (!routinePaused) unawaited(_probeAndPublishLiveGpsHeartbeat());
    });
  }

  bool _isMyLocationSharingEnabled = true;

  // ---- Geofence ----
  late List<Geofence> _geofences;
  List<Geofence> _guardianSafeZones = <Geofence>[];
  final List<GeofenceTransition> _lastTransitions = [];

  // ---- SOS ----
  SosEvent? _activeSos;
  EncryptedSosPayload? _lastEncryptedSos;

  // ---- Nhật ký kiểm toán ----
  final List<String> _auditLogs = <String>[];
  final List<AuditLogLocationRef?> _auditLogLocations =
      <AuditLogLocationRef?>[];

  // ---- Vòng tròn gia đình (Thành viên động) ----
  final List<FamilyMemberItem> _familyMembers = <FamilyMemberItem>[];
  final Map<String, Map<String, dynamic>> _pendingLocationPayloads = {};
  final Map<String, ChatPreviewInfo> _chatPreviews = {};

  ChatPreviewInfo? getChatPreview(String memberId) => _chatPreviews[memberId];

  void markChatAsRead(String memberId) {
    final preview = _chatPreviews[memberId];
    if (preview != null && preview.unreadCount > 0) {
      _chatPreviews[memberId] = preview.copyWith(unreadCount: 0);
      notifyListeners();
    }
  }

  void updateChatPreviewAsSender(
    String memberId,
    String textContent, {
    bool isImage = false,
  }) {
    _chatPreviews[memberId] = ChatPreviewInfo(
      lastMessageText: isImage ? '[Hình ảnh]' : textContent,
      timestamp: DateTime.now(),
      unreadCount: 0,
      isFromMe: true,
    );
    notifyListeners();
  }

  void _updateChatPreview(String memberId, ChatPreviewInfo info) {
    _chatPreviews[memberId] = info;
    notifyListeners();
  }

  // Bảng màu mặc định cho avatar thành viên
  static const List<Color> memberPalette = [
    Color(0xFF7E57C2), // Tím
    Color(0xFF1E88E5), // Xanh dương
    Color(0xFF43A047), // Xanh lá
    Color(0xFFE53935), // Đỏ
    Color(0xFFFB8C00), // Cam
    Color(0xFF00ACC1), // Xanh cyan
    Color(0xFF8E24AA), // Tím đậm
  ];

  // ---- Bảo mật ----

  /// Trạng thái khoá sinh trắc học cục bộ (đã tắt mặc định — không yêu cầu mã PIN khóa app).
  bool _sensitiveDataLockEnabled = false;
  bool _hasExplicitSensitiveLockUpdate = false;

  /// Cờ chống chụp màn hình (`FLAG_SECURE` native).
  late final FlagSecureController _flagSecure = FlagSecureController(
    loadPreference: () => _storage.getFlagSecureEnabled(),
    savePreference: (enabled) => _storage.saveFlagSecureEnabled(enabled),
    applyNative: (enabled) => _tamper.setFlagSecure(enabled),
    defaultEnabled: kReleaseMode,
  );

  /// Báo cáo toàn vẹn thiết bị (root / GPS giả / FLAG_SECURE).
  TamperReport? _tamperReport;

  // ---------------------------------------------------------------------
  // Getters
  // ---------------------------------------------------------------------

  UserSecurityProfile? get userProfile => _userProfile;
  bool get isSignedIn => _userProfile != null;
  bool get isAuthLoading => _isAuthLoading;
  AuthService get authService => _auth;

  Position? get lastPosition => _lastPosition;
  LatLng? get currentLocation => _currentLocation;
  bool get isMockGps => _isMockGps;
  bool get isMyLocationSharingEnabled => _isMyLocationSharingEnabled && !routinePaused;

  /// Bật / tắt quyền chia sẻ vị trí của bản thân tới gia đình.
  /// Nếu tài khoản đang có Phụ huynh giám hộ (`hasGuardianLock`), việc tắt chỉ ẩn vị trí
  /// với người thân khác và vẫn giữ luồng chia sẻ bắt buộc cho Phụ huynh.
  void setMyLocationSharing(bool enabled) {
    _isMyLocationSharingEnabled = enabled;
    final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
    addAuditLog(
      enabled
          ? '$hhmm - [QUYỀN RIÊNG TƯ] Đã bật chia sẻ vị trí của thiết bị này'
          : (isLocationLockedByGuardian
                ? '$hhmm - [QUYỀN RIÊNG TƯ] Tạm ẩn vị trí với người thân (vẫn giữ chia sẻ bắt buộc cho Phụ huynh giám hộ)'
                : '$hhmm - [QUYỀN RIÊNG TƯ] Đã tắt chia sẻ vị trí của thiết bị này'),
    );
    final uid = _currentUserUid;
    if (uid != null && uid.isNotEmpty) {
      if (!enabled) {
        unawaited(_pauseLocationRespectingGuardians(uid, force: true));
      } else {
        if (_lastPosition != null) {
          _publishMyCurrentLocation(_lastPosition!, force: true);
        }
      }
    }
    unawaited(
      _foregroundTaskService.syncServiceState(
        isSharingLocation: _isMyLocationSharingEnabled,
        isSosActive: isSosActive,
      ),
    );
    notifyListeners();
  }

  Future<Map<String, String>?> _buildLocationRecipientKeys(
    String circleRoomId,
    Uint8List sessionKey,
  ) async {
    final peers = _familyMembers
        .where(
          (m) => m.status == MemberConnectionStatus.accepted && isUidLike(m.id),
        )
        .map((m) => m.id)
        .toList();
    if (peers.length < 2) return null;
    final result = <String, String>{};
    for (final peer in peers) {
      final peerKey = await resolveSosSessionKey(
        targetUid: peer,
        sessionKeyId: circleRoomId,
      );
      final wrapped = await _crypto.encryptMediaBytes(sessionKey, peerKey);
      result[peer] = base64Encode(wrapped.toTransportBytes());
    }
    return result;
  }

  DateTime? _lastPausedLocationAt;

  Future<void> _pauseLocationRespectingGuardians(
    String uid, {
    bool force = false,
  }) async {
    final now = DateTime.now();
    if (!force &&
        _lastPausedLocationAt != null &&
        now.difference(_lastPausedLocationAt!) < const Duration(seconds: 30)) {
      return;
    }
    _lastPausedLocationAt = now;

    final circleRoomId = getCircleRoomId();
    if (isLocationLockedByGuardian && _lastPosition != null) {
      try {
        final key = await resolveSosSessionKey(sessionKeyId: circleRoomId);
        final encryptedPos = await _crypto.encryptLocationPayload(
          lat: _lastPosition!.latitude,
          lng: _lastPosition!.longitude,
          key: SecretKey(key),
        );
        await _locationShareService.pauseLocation(
          uid: uid,
          senderEmail: _currentUserEmail ?? _userProfile?.email,
          sessionKeyId: circleRoomId,
          recipientKeys: await _buildLocationRecipientKeys(circleRoomId, key),
          keepPosForGuardian: true,
          familyId: myFamily?.id,
          signalStatus: 'guardian_locked',
          encryptedPos: encryptedPos,
          isMocked: _lastPosition!.isMocked,
          battery: _batteryLevel,
        );
        return;
      } catch (e) {
        debugPrint('[AppState] _pauseLocationRespectingGuardians error: $e');
      }
    }
    await _locationShareService.pauseLocation(
      uid: uid,
      senderEmail: _currentUserEmail ?? _userProfile?.email,
      sessionKeyId: circleRoomId,
      familyId: myFamily?.id,
    );
  }

  List<Geofence> get geofences => List.unmodifiable(_geofences);
  List<Geofence> get guardianSafeZones => List.unmodifiable(_guardianSafeZones);
  List<Geofence> safeZonesForMember(String targetUid) =>
      _guardianSafeZones.where((z) => z.targetUid == targetUid).toList();
  List<Geofence> get myTargetSafeZones =>
      _guardianSafeZones.where((z) => z.targetUid == _currentUserUid).toList();
  bool get hasGuardianLock => _familyMembers.any((m) => m.isGuardedByMember);
  List<FamilyMemberItem> get pendingGuardianRequests =>
      _familyMembers.where((m) => m.guardianStatus == 'pending').toList();
  List<GeofenceTransition> get lastTransitions =>
      List.unmodifiable(_lastTransitions);
  SosEvent? get activeSos => _activeSos;

  // --- Tôi đang tới / Tạm ẩn vị trí (ghost, chỉ phụ huynh) ---
  DateTime? _myGhostUntil;
  bool get isGhostMode =>
      _myGhostUntil != null && _myGhostUntil!.isAfter(DateTime.now());
  DateTime? get myGhostUntil => isGhostMode ? _myGhostUntil : null;
  Duration? get ghostRemaining =>
      isGhostMode ? _myGhostUntil!.difference(DateTime.now()) : null;

  List<Map<String, dynamic>> _sosResponders = const [];
  List<Map<String, dynamic>> get sosResponders =>
      List.unmodifiable(_sosResponders);
  bool get iAmRespondingToSos => _sosResponders.any(
    (r) => r['responderUid']?.toString() == _currentUserUid,
  );

  // Trạng thái SOS do CHÍNH tài khoản hiện tại phát (tách biệt hoàn toàn khỏi hàng đợi SOS đến).
  SosEvent? _myActiveSos;
  List<Map<String, dynamic>> _mySosResponders = const [];
  bool _mySosServerBacked = false;
  final Set<String> _restoredOwnSosIds = <String>{};

  SosEvent? get myActiveSos => _myActiveSos;

  // Quản lý hàng đợi nhiều sự kiện SOS đến đồng thời từ các thành viên khác nhau,
  // giữ tách biệt danh sách phản hồi, ghi âm và UID đã xác thực cho từng sosId.
  final LinkedHashMap<String, _IncomingSosEntry> _incomingSosEntries =
      LinkedHashMap<String, _IncomingSosEntry>();
  final Set<String> _resolvedSosIds = <String>{};
  final Set<String> _dismissedSosIds = <String>{};
  final Map<String, String> _trustedUserNameCache = <String, String>{};
  final Set<String> _hydratingSenderUids = <String>{};
  String? _selectedIncomingSosId;
  final Set<String> _ackingSosIds = <String>{};
  final Set<String> _syncingResponderSosIds = <String>{};

  /// UID đã được xác thực của người gửi SOS hiện tại (không suy đoán theo tên).
  String? get activeSosSenderUid {
    if (_isMySos) {
      final mine = (_currentUserUid ?? _userProfile?.uid ?? '').trim();
      return mine.isEmpty ? null : mine;
    }
    final active = _activeSos;
    if (active == null) return null;
    final fromEntry = (_incomingSosEntries[active.sosId]?.senderUid ?? '')
        .trim();
    if (fromEntry.isNotEmpty) return fromEntry;
    final fromEvent = (active.senderUid ?? '').trim();
    return fromEvent.isEmpty ? null : fromEvent;
  }

  /// Tất cả sự kiện SOS đang hoạt động từ các thành viên khác.
  List<SosEvent> get activeIncomingSosEvents => _incomingSosEntries.values
      .map((entry) => entry.event)
      .toList(growable: false);

  /// Chỉ số sự kiện SOS đang hiển thị trong danh sách SOS đến (0-based).
  int get activeIncomingSosIndex {
    final active = _activeSos;
    if (active == null || _incomingSosEntries.isEmpty) return 0;
    var index = 0;
    for (final key in _incomingSosEntries.keys) {
      if (key == active.sosId) return index;
      index++;
    }
    return 0;
  }

  void selectIncomingSos(String sosId) {
    if (_isMySos || !_incomingSosEntries.containsKey(sosId)) return;
    _selectedIncomingSosId = sosId;
    _syncActiveIncomingSosFromQueue();
    notifyListeners();
  }

  void cycleActiveIncomingSos() {
    if (_isMySos || _incomingSosEntries.length < 2) return;
    final keys = _incomingSosEntries.keys.toList(growable: false);
    final currentIdx = _activeSos == null
        ? -1
        : keys.indexOf(_activeSos!.sosId);
    final nextIdx = (currentIdx + 1) % keys.length;
    _selectedIncomingSosId = keys[nextIdx];
    _syncActiveIncomingSosFromQueue();
    notifyListeners();
  }

  /// Tra cứu thành viên CHỈ theo UID đã xác thực (tuyệt đối không khớp theo tên).
  FamilyMemberItem? findVerifiedMemberByUid(String? uid) {
    final cleanUid = (uid ?? '').trim();
    if (cleanUid.isEmpty) return null;
    for (final m in _familyMembers) {
      if (m.id.trim() == cleanUid) return m;
    }
    final famMember = myFamily?.memberByUid(cleanUid);
    if (famMember != null) {
      return FamilyMemberItem(
        id: famMember.uid,
        name: famMember.displayName,
        relation: famMember.relation ?? famMember.roleLabel,
        avatarColor: const Color(0xFF5145CB),
        email: famMember.email,
        photoUrl: famMember.photoUrl ?? _userPhotoCache[cleanUid],
      );
    }
    return null;
  }

  /// Tra cứu URL ảnh đại diện CHỈ theo UID đã xác thực.
  String? findVerifiedPhotoUrlByUid(String? uid) {
    final cleanUid = (uid ?? '').trim();
    if (cleanUid.isEmpty) return null;
    final verified = findVerifiedMemberByUid(cleanUid);
    final fromMember = (verified?.photoUrl ?? '').trim();
    if (fromMember.isNotEmpty) return fromMember;
    final fromCache = (_userPhotoCache[cleanUid] ?? '').trim();
    return fromCache.isNotEmpty ? fromCache : null;
  }

  /// Tra cứu tên đã lưu trong cache đáng tin cậy CHỈ theo đúng UID và đúng gia đình hiện tại.
  String? findTrustedCachedMemberName(String? uid) {
    final cleanUid = (uid ?? '').trim();
    if (cleanUid.isEmpty || cleanUid == _currentUserUid) return null;
    final cached = _trustedUserNameCache[cleanUid];
    if (cached == null || cached.trim().isEmpty) return null;
    return cached.trim();
  }

  bool isHydratingSosIdentity(String? uid) {
    final cleanUid = (uid ?? '').trim();
    if (cleanUid.isEmpty) return false;
    return _hydratingSenderUids.contains(cleanUid);
  }

  /// Tìm `FamilyAlert` khẩn cấp khớp chính xác `sosId` (và `senderUid` nếu có)
  /// để đồng bộ metadata/loại cảnh báo mà không tạo 2 khung trùng nhau.
  FamilyAlert? findMatchingEmergencyAlert({
    required String sosId,
    String? senderUid,
  }) {
    final cleanSosId = sosId.trim();
    if (cleanSosId.isEmpty) return null;
    final cleanUid = (senderUid ?? '').trim();
    for (final alert in _familyAlerts) {
      if (!alert.isSos) continue;
      final metaSosId = (alert.metadata['sosId']?.toString() ?? '').trim();
      if (metaSosId.isEmpty || metaSosId != cleanSosId) continue;
      if (cleanUid.isNotEmpty) {
        final metaUid =
            (alert.metadata['senderUid'] ?? alert.metadata['childUid'] ?? '')
                .toString()
                .trim();
        final alertUid = alert.childUid.trim();
        if (metaUid.isNotEmpty && alertUid.isNotEmpty && metaUid != alertUid) {
          continue;
        }
        final resolvedAlertUid = metaUid.isNotEmpty ? metaUid : alertUid;
        if (resolvedAlertUid.isEmpty || resolvedAlertUid != cleanUid) {
          continue;
        }
      }
      return alert;
    }
    return null;
  }

  void _recordTrustedMemberName(String? uid, String? displayName) {
    final cleanUid = (uid ?? '').trim();
    if (cleanUid.isEmpty || cleanUid == _currentUserUid) return;
    if (SosIdentityResolver.isValidRealSenderName(
      displayName,
      senderUid: cleanUid,
      forbiddenCurrentUserUid: _currentUserUid,
    )) {
      _trustedUserNameCache[cleanUid] = displayName!.trim();
    }
  }

  String _pickBestEventSenderName({
    required String? senderUid,
    String? decryptedName,
    String? envelopeName,
  }) {
    final cleanUid = (senderUid ?? '').trim();
    if (cleanUid.isNotEmpty && cleanUid != _currentUserUid) {
      final verified = findVerifiedMemberByUid(cleanUid);
      if (verified != null &&
          SosIdentityResolver.isValidRealSenderName(
            verified.displayName,
            senderUid: cleanUid,
            forbiddenCurrentUserUid: _currentUserUid,
          )) {
        return verified.displayName.trim();
      }
    }
    if (SosIdentityResolver.isValidRealSenderName(
      decryptedName,
      senderUid: cleanUid,
      forbiddenCurrentUserUid: _currentUserUid,
    )) {
      return decryptedName!.trim();
    }
    if (SosIdentityResolver.isValidRealSenderName(
      envelopeName,
      senderUid: cleanUid,
      forbiddenCurrentUserUid: _currentUserUid,
    )) {
      return envelopeName!.trim();
    }
    final cached = findTrustedCachedMemberName(cleanUid);
    if (cached != null) return cached;
    return '';
  }

  /// Tải bổ sung thông tin thành viên/người dùng bất đồng bộ theo đúng UID
  /// khi nhận SOS trước lúc danh sách gia đình sẵn sàng. Không chặn hiển thị banner
  /// và không ghi đè nhầm người đang xem nhờ lưu tách biệt theo từng `senderUid`.
  Future<void> hydrateSenderIdentityIfNeeded(String? senderUid) async {
    final cleanUid = (senderUid ?? '').trim();
    if (cleanUid.isEmpty ||
        cleanUid == _currentUserUid ||
        _isDisposed ||
        _hydratingSenderUids.contains(cleanUid)) {
      return;
    }
    final existing = findVerifiedMemberByUid(cleanUid);
    if (existing != null &&
        SosIdentityResolver.isValidRealSenderName(
          existing.displayName,
          senderUid: cleanUid,
          forbiddenCurrentUserUid: _currentUserUid,
        )) {
      _recordTrustedMemberName(cleanUid, existing.displayName);
      return;
    }
    final api = _tryGetApi();
    if (api == null) return;

    _hydratingSenderUids.add(cleanUid);
    notifyListeners();
    try {
      await refreshFamilyData();
      if (_isDisposed) return;

      final afterFamily = findVerifiedMemberByUid(cleanUid);
      if (afterFamily != null &&
          SosIdentityResolver.isValidRealSenderName(
            afterFamily.displayName,
            senderUid: cleanUid,
            forbiddenCurrentUserUid: _currentUserUid,
          )) {
        _recordTrustedMemberName(cleanUid, afterFamily.displayName);
        return;
      }

      if (isUidLike(cleanUid)) {
        final resp = await api.get('/api/users/$cleanUid');
        if (_isDisposed) return;
        final user = resp['user'] is Map
            ? Map<String, dynamic>.from(resp['user'] as Map)
            : null;
        if (user != null) {
          final fetchedName = (user['displayName'] ?? '').toString().trim();
          final fetchedPhoto = (user['photoUrl'] ?? '').toString().trim();
          _recordTrustedMemberName(cleanUid, fetchedName);
          if (fetchedPhoto.isNotEmpty) {
            _userPhotoCache[cleanUid] = fetchedPhoto;
          }
        }
      }
    } catch (e) {
      debugPrint(
        '[AppState] hydrateSenderIdentityIfNeeded($cleanUid) skipped: $e',
      );
    } finally {
      _hydratingSenderUids.remove(cleanUid);
      if (!_isDisposed) {
        notifyListeners();
      }
    }
  }

  void _registerIncomingSosEvent({
    required SosEvent event,
    required String senderUid,
    List<Map<String, dynamic>>? responders,
    Uint8List? audioBytes,
    int? audioDurationSec,
  }) {
    final cleanUid = senderUid.trim();
    _pendingEmergencies.remove(event.sosId);
    final existingEntry = _incomingSosEntries[event.sosId];
    final entry = _IncomingSosEntry(
      event: event,
      senderUid: cleanUid.isNotEmpty ? cleanUid : existingEntry?.senderUid,
      responders: responders != null
          ? List<Map<String, dynamic>>.from(responders)
          : (existingEntry?.responders ?? const <Map<String, dynamic>>[]),
      audioBytes: audioBytes ?? existingEntry?.audioBytes,
      audioDurationSec: audioDurationSec ?? existingEntry?.audioDurationSec,
    );
    _incomingSosEntries.remove(event.sosId);
    _incomingSosEntries[event.sosId] = entry;
    _selectedIncomingSosId = event.sosId;
    _syncDisplayedActiveSos();
    _persistLocal(
      _encryptedLocalDb.saveSosEvent(
        ownerUid: _currentUserUid ?? 'local_guest',
        event: event,
      ),
    );
    final resolvedIdentity = SosIdentityResolver.resolve(
      sosId: event.sosId,
      senderUid: entry.senderUid,
      eventSenderName: event.senderName,
      appState: this,
    );
    final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
    addAuditLog(
      '$hhmm - Nhận cảnh báo ${event.isAutomaticCheckInSos ? "SOS tự động" : "SOS"} hợp lệ từ "${resolvedIdentity.displayName}" '
      '(đã giải mã E2EE${event.hasAudio ? " + ghi âm ${event.audioDurationSec ?? 15}s" : ""})',
      location: event.hasValidLocation ? LatLng(event.lat, event.lng) : null,
    );
    unawaited(
      NotificationService.instance.showSosAlertNotification(
        id: event.sosId.hashCode,
        senderName: resolvedIdentity.displayName,
        lat: event.lat,
        lng: event.lng,
        batteryLevel: event.batteryLevel,
        hasAudio: event.hasAudio,
        payload: 'sos:${event.sosId}',
      ),
    );
    evaluateRisk(messageText: 'SOS khẩn cấp');
    if (entry.senderUid != null && !resolvedIdentity.isResolved) {
      unawaited(hydrateSenderIdentityIfNeeded(entry.senderUid));
    }
    notifyListeners();
  }

  void _clearSessionSosState() {
    _myActiveSos = null;
    _mySosResponders = const [];
    _mySosServerBacked = false;
    _restoredOwnSosIds.clear();
    _incomingSosEntries.clear();
    _resolvedSosIds.clear();
    _dismissedSosIds.clear();
    _selectedIncomingSosId = null;
    _activeSos = null;
    _isMySos = false;
    _isSosDelivered = false;
    _sosError = null;
    _sosNeedsFamily = false;
    _sosResponders = const [];
    _incomingSosAudioBytes = null;
    _incomingSosAudioDurationSec = null;
    _isRecordingSosAudio = false;
    _isPlayingSosAudio = false;
  }

  void _syncDisplayedActiveSos({SosEvent? fallbackResolvedEvent}) {
    if (_myActiveSos != null && _myActiveSos!.isActive) {
      _isMySos = true;
      _activeSos = _myActiveSos;
      _sosResponders = List<Map<String, dynamic>>.from(_mySosResponders);
      _incomingSosAudioBytes = null;
      _incomingSosAudioDurationSec = null;
      return;
    }
    _isMySos = false;
    if (_incomingSosEntries.isNotEmpty) {
      _syncActiveIncomingSosFromQueue();
      return;
    }
    _selectedIncomingSosId = null;
    _sosResponders = const [];
    _incomingSosAudioBytes = null;
    _incomingSosAudioDurationSec = null;
    _activeSos = fallbackResolvedEvent;
  }

  void _syncActiveIncomingSosFromQueue() {
    if (_isMySos) return;
    if (_incomingSosEntries.isEmpty) {
      _selectedIncomingSosId = null;
      _activeSos = null;
      _sosResponders = const [];
      _incomingSosAudioBytes = null;
      _incomingSosAudioDurationSec = null;
      return;
    }
    final entry =
        (_selectedIncomingSosId != null &&
            _incomingSosEntries.containsKey(_selectedIncomingSosId))
        ? _incomingSosEntries[_selectedIncomingSosId]!
        : _incomingSosEntries.values.last;
    _selectedIncomingSosId = entry.event.sosId;
    _activeSos = entry.event;
    _sosResponders = List<Map<String, dynamic>>.from(entry.responders);
    _incomingSosAudioBytes = entry.audioBytes;
    _incomingSosAudioDurationSec = entry.audioDurationSec;
  }

  /// Bật tạm ẩn vị trí [duration] (null = tắt). SOS vẫn hoạt động khi ẩn.
  /// Tài khoản con không được ẩn vị trí (backend trả 403).
  Future<bool> setGhostMode(Duration? duration) async {
    // Ghost chỉ dành cho phụ huynh; con không được tạm ẩn vị trí.
    if (duration != null && !isFamilyParentAccount) {
      addAuditLog(
        '[GHOST] Tài khoản con/chưa có gia đình không được tạm ẩn vị trí',
      );
      return false;
    }
    final api = _tryGetApi();
    if (api == null) return false;
    try {
      final resp = await api.setGhostMode(durationMinutes: duration?.inMinutes);
      final ghost = resp['ghost'] is Map
          ? Map<String, dynamic>.from(resp['ghost'] as Map)
          : const <String, dynamic>{};
      _myGhostUntil = DateTime.tryParse('${ghost['ghostUntil'] ?? ''}');
      notifyListeners();
      return true;
    } on BackendApiException catch (e) {
      if (e.code == 'CHILD_GHOST_FORBIDDEN' || e.code == 'GHOST_PARENT_ONLY') {
        _myGhostUntil = null;
        addAuditLog('[GHOST] Máy chủ từ chối tạm ẩn vị trí cho tài khoản con');
        notifyListeners();
      }
      debugPrint('[AppState] setGhostMode failed: $e');
      return false;
    } catch (e) {
      debugPrint('[AppState] setGhostMode failed: $e');
      return false;
    }
  }

  Future<void> refreshGhostMode() async {
    final api = _tryGetApi();
    if (api == null) return;
    try {
      final resp = await api.getGhostMode();
      final ghost = resp['ghost'] is Map
          ? Map<String, dynamic>.from(resp['ghost'] as Map)
          : const <String, dynamic>{};
      _myGhostUntil = DateTime.tryParse('${ghost['ghostUntil'] ?? ''}');
      notifyListeners();
    } catch (_) {}
  }

  static const String _prefGrandparentUiMode = 'grandparent_ui_mode_v1';

  // --- Gia đình: vai trò Phụ huynh/Con/Ông Bà, cảnh báo, việc nhà ---
  List<Family> _families = const [];
  List<FamilyAlert> _familyAlerts = const [];
  List<FamilyTask> _familyTasks = const [];
  List<ElderCheckin> _elderCheckinsToday = const [];
  List<LocationAccessLog> _locationAccessLogs = const [];
  bool _isLoadingLocationAccessLogs = false;
  bool _grandparentModeOverride = false;
  final Set<String> _scheduledMedicationAlertIds = <String>{};
  List<FamilyInvitation> _incomingFamilyInvitations = const [];
  List<FamilyInvitation> _outgoingFamilyInvitations = const [];
  bool _isLoadingFamily = false;
  String? _familyError;
  FamilyAlert? _lastFamilyAlertBanner;
  Timer? _familyAlertBannerTimer;
  // Family alerts may arrive independently of the detailed SOS event.
  final Map<String, FamilyAlert> _pendingEmergencies = {};
  FamilyAlert? get pendingEmergency => _pendingEmergencies.values.lastOrNull;

  void hideEmergencyNotice(String alertId) {
    final removedKeys = <String>[];
    _pendingEmergencies.forEach((key, alert) {
      if (alert.id == alertId) {
        removedKeys.add(key);
        final sosId = alert.metadata['sosId']?.toString().trim() ?? '';
        if (sosId.isNotEmpty) {
          _dismissedSosIds.add(sosId);
        }
      }
    });
    for (final key in removedKeys) {
      _pendingEmergencies.remove(key);
    }
    notifyListeners();
  }

  String? _lastFamilyTaskNotice;
  StreamSubscription<Map<String, dynamic>>? _familyAlertSub;
  StreamSubscription<Map<String, dynamic>>? _familyTaskSub;
  StreamSubscription<Map<String, dynamic>>? _familyDrillSub;
  StreamSubscription<Map<String, dynamic>>? _sosAckSub;
  StreamSubscription<Map<String, dynamic>>? _ghostSub;

  List<Family> get families => List.unmodifiable(_families);

  /// Gia đình chính của người dùng (gia đình đầu tiên backend trả về).
  Family? get myFamily => _families.isEmpty ? null : _families.first;
  bool get hasFamily => myFamily != null;

  /// 'parent' | 'child' | 'elder' | null (chưa có gia đình / chưa tải).
  String? get myFamilyRole => myFamily?.myRole;
  bool get isFamilyParentAccount => myFamily?.iAmParent ?? false;
  bool get isFamilyChildAccount => myFamily?.iAmChild ?? false;
  bool get isFamilyElderAccount => myFamily?.iAmElder ?? false;
  bool get isFamilyMonitoredAccount => myFamily?.iAmMonitoredRole ?? false;
  bool get isGrandparentModeOverride => _grandparentModeOverride;
  bool get isGrandparentMode =>
      (myFamily?.iAmElder ?? false) || _grandparentModeOverride;
  bool get isLoadingFamily => _isLoadingFamily;
  String? get familyError => _familyError;

  List<FamilyAlert> get familyAlerts => List.unmodifiable(_familyAlerts);
  List<FamilyTask> get familyTasks => List.unmodifiable(_familyTasks);
  List<ElderCheckin> get elderCheckinsToday =>
      List.unmodifiable(_elderCheckinsToday);
  List<LocationAccessLog> get locationAccessLogs =>
      List.unmodifiable(_locationAccessLogs);
  bool get isLoadingLocationAccessLogs => _isLoadingLocationAccessLogs;

  Future<void> fetchLocationAccessLogs({int limit = 50}) async {
    final api = _tryGetApi();
    if (api == null) return;
    _isLoadingLocationAccessLogs = true;
    notifyListeners();
    try {
      final resp = await api.get(
        '/api/locations/me/access-logs?limit=${limit.clamp(1, 200)}',
      );
      final raw = resp['logs'];
      final parsed = raw is List
          ? raw
                .whereType<Map>()
                .map(
                  (e) =>
                      LocationAccessLog.fromJson(Map<String, dynamic>.from(e)),
                )
                .where((l) => l.viewerUid.isNotEmpty)
                .toList()
          : <LocationAccessLog>[];
      parsed.sort(
        (a, b) =>
            (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0)),
      );
      _locationAccessLogs = List.unmodifiable(parsed);
    } catch (e) {
      debugPrint('[AppState] fetchLocationAccessLogs skipped: $e');
    } finally {
      _isLoadingLocationAccessLogs = false;
      if (!_isDisposed) notifyListeners();
    }
  }

  /// Ghi nhật ký minh bạch khi tôi xem vị trí của thành viên khác (`subjectUid != me`).
  Future<void> recordLocationView(
    String subjectUid, {
    String accessType = 'map_view',
  }) async {
    final cleanUid = subjectUid.trim();
    final api = _tryGetApi();
    if (cleanUid.isEmpty ||
        cleanUid == _currentUserUid ||
        api == null ||
        _isDisposed) {
      return;
    }
    try {
      await api.post('/api/locations/$cleanUid/access-log', <String, dynamic>{
        'accessType': accessType,
      });
    } catch (e) {
      debugPrint('[AppState] recordLocationView skipped ($cleanUid): $e');
    }
  }

  bool get hasElderCheckedInToday {
    final me = _currentUserUid;
    if (_elderCheckinsToday.isEmpty) return false;
    if (me == null || me.isEmpty) return true;
    return _elderCheckinsToday.any((c) => c.elderUid == me);
  }

  /// Danh sách nhắc uống thuốc hôm nay dành cho tài khoản hiện tại.
  List<FamilyTask> get todayMedicationTasks {
    final me = _currentUserUid;
    final list = _familyTasks.where((t) {
      if (t.category != 'medicine') return false;
      if (me != null && me.isNotEmpty && t.assigneeUid.isNotEmpty) {
        if (t.assigneeUid != me &&
            !(myFamily?.iAmParent == true && _grandparentModeOverride)) {
          return false;
        }
      }
      return t.isForToday || (t.remindAt == null && t.dueAt == null);
    }).toList();
    list.sort((a, b) {
      if (a.isOpen != b.isOpen) return a.isOpen ? -1 : 1;
      final ta = a.sortTime ?? DateTime(2100);
      final tb = b.sortTime ?? DateTime(2100);
      return ta.compareTo(tb);
    });
    return List.unmodifiable(list);
  }

  List<FamilyInvitation> get incomingFamilyInvitations =>
      List.unmodifiable(_incomingFamilyInvitations);
  List<FamilyInvitation> get outgoingFamilyInvitations =>
      List.unmodifiable(_outgoingFamilyInvitations);

  /// Cảnh báo gần nhất (cho banner phụ huynh trên bản đồ).
  FamilyAlert? get latestFamilyAlert =>
      _familyAlerts.isEmpty ? null : _familyAlerts.first;

  int get unreadFamilyAlertCount =>
      _familyAlerts.where((a) => !a.isReadBy(_currentUserUid)).length;

  /// Cảnh báo realtime vừa nhận để hiện banner trong app.
  FamilyAlert? get lastFamilyAlertBanner => _lastFamilyAlertBanner;

  /// Đưa [alert] lên banner thông báo gia đình và tự ẩn sau 5 giây.
  ///
  /// Chỉ xóa trạng thái banner tạm thời khi hết hạn: thông báo vẫn nằm
  /// trong lịch sử, không tự đánh dấu đã đọc và không đổi số chưa đọc.
  /// Thông báo mới thay thông báo cũ và có chu kỳ 5 giây riêng; cùng một
  /// thông báo nhận lại không khởi động lại chu kỳ đang chạy.
  void _showFamilyAlertBanner(FamilyAlert alert) {
    if (_lastFamilyAlertBanner?.id == alert.id &&
        _familyAlertBannerTimer?.isActive == true) {
      return;
    }
    _cancelFamilyAlertBannerTimer();
    _lastFamilyAlertBanner = alert;
    _familyAlertBannerTimer = Timer(const Duration(seconds: 5), () {
      _familyAlertBannerTimer = null;
      // Chỉ đóng đúng banner đã lập timer này; banner mới hơn có timer riêng
      // nên không bị callback cũ đóng nhầm.
      if (_isDisposed || _lastFamilyAlertBanner?.id != alert.id) return;
      _lastFamilyAlertBanner = null;
      notifyListeners();
    });
  }

  void _cancelFamilyAlertBannerTimer() {
    _familyAlertBannerTimer?.cancel();
    _familyAlertBannerTimer = null;
  }

  /// Đóng banner ngay (nút X hoặc nhấn vào banner) và hủy timer tự ẩn.
  void clearFamilyAlertBanner() {
    _cancelFamilyAlertBannerTimer();
    _lastFamilyAlertBanner = null;
    if (!_isDisposed) notifyListeners();
  }

  /// Thông báo việc nhà realtime vừa nhận (vd con đã làm xong).
  String? get lastFamilyTaskNotice => _lastFamilyTaskNotice;
  void clearFamilyTaskNotice() {
    _lastFamilyTaskNotice = null;
    notifyListeners();
  }

  String? familyRoleOf(String uid) => myFamily?.memberByUid(uid)?.role;
  bool isFamilyMemberUid(String uid) => myFamily?.hasMember(uid) ?? false;

  /// Chính sách giám hộ hiệu lực của tài khoản hiện tại từ server (nếu đã tham gia gia đình).
  MemberGuardianPolicy? get myGuardianPolicy =>
      myFamily?.memberByUid(_currentUserUid ?? '')?.effectiveGuardianPolicy;

  /// Con/thành viên bị khóa giám hộ theo chính sách server: không tự tắt chia sẻ vị trí với người giám hộ.
  bool get isLocationLockedByGuardian {
    final me = myFamily?.memberByUid(_currentUserUid ?? '');
    if (me != null) {
      if (me.guardianPolicy != null) {
        return me.guardianPolicy!.effectiveGuardianLocked;
      }
      if (me.isChild && me.guardianLocked) return true;
    }
    return hasGuardianLock;
  }

  // --- Chat nhóm gia đình (mỗi gia đình một nhóm, E2EE theo từng tin) ---
  String? _familyChatId;
  String? get familyChatId => _familyChatId ?? myFamily?.chatId;
  static const String familyGroupPreviewKey = 'family_group';
  ChatPreviewInfo? get familyGroupChatPreview =>
      _chatPreviews[familyGroupPreviewKey];
  int get familyGroupUnreadCount => familyGroupChatPreview?.unreadCount ?? 0;

  void markFamilyGroupChatAsRead() => markChatAsRead(familyGroupPreviewKey);

  /// Lấy (hoặc tạo idempotent) nhóm chat của gia đình. Trả null nếu chưa
  /// có gia đình/máy chủ từ chối (vd người ngoài gia đình).
  Future<String?> ensureFamilyChatId({String? peerUid}) async {
    final api = _tryGetApi();
    if (api == null) return familyChatId;
    final family = myFamily;
    if (family == null && (peerUid == null || peerUid.isEmpty)) return null;
    try {
      final resp = await api.ensureFamilyChat(
        familyId: family?.id,
        peerUid: family == null ? peerUid : null,
      );
      final chat = resp['chat'] is Map
          ? Map<String, dynamic>.from(resp['chat'] as Map)
          : resp;
      final chatId = (chat['chatId'] ?? chat['id'])?.toString();
      if (chatId != null && chatId.isNotEmpty) {
        _familyChatId = chatId;
        return chatId;
      }
    } catch (e) {
      debugPrint('[AppState] ensureFamilyChatId skipped: $e');
    }
    return familyChatId;
  }

  /// Khóa tự bọc cho chính người gửi để đọc lại lịch sử nhóm của mình.
  Future<Uint8List> familyChatSelfWrapKey() async {
    final uid = _currentUserUid ?? '';
    final priv = uid.isEmpty ? null : await _storage.getUserPrivateKey(uid);
    if (priv == null || priv.isEmpty) {
      throw MissingPeerPublicKeyException(
        peerUid: uid,
        message: 'Chưa có khóa riêng E2EE trên thiết bị này.',
      );
    }
    final hash = await _crypto.sha256Hash('family-chat-self:$priv');
    return Uint8List.fromList(hash.bytes);
  }

  /// Bọc khóa nội dung một tin nhóm cho từng thành viên khác + chính mình.
  /// Thành viên chưa đồng bộ khóa công khai bị bỏ qua (không hạ cấp
  /// plaintext) và được trả về trong [missingUids] để UI báo rõ.
  Future<({Map<String, dynamic> recipientKeys, List<String> missingUids})>
  wrapFamilyChatContentKey({
    required String chatId,
    required Uint8List contentKey,
    required List<String> memberUids,
  }) async {
    final recipientKeys = <String, dynamic>{};
    final missing = <String>[];
    final me = _currentUserUid ?? '';
    for (final uid in memberUids) {
      try {
        final wrapKey = uid == me
            ? await familyChatSelfWrapKey()
            : await resolveChatKeyForPeer(peerUid: uid, chatId: chatId);
        final payload = await _crypto.encryptMediaBytes(contentKey, wrapKey);
        recipientKeys[uid] = base64Encode(payload.toTransportBytes());
      } catch (_) {
        missing.add(uid);
      }
    }
    return (recipientKeys: recipientKeys, missingUids: missing);
  }

  /// Mở khóa nội dung một tin nhóm bằng recipientKeys của chính mình.
  Future<Uint8List> unwrapFamilyChatContentKey({
    required String chatId,
    required String senderUid,
    required Map<String, dynamic> recipientKeys,
  }) async {
    final me = _currentUserUid ?? '';
    final wrapped = recipientKeys[me]?.toString();
    if (wrapped == null || wrapped.isEmpty) {
      throw MissingPeerPublicKeyException(
        peerUid: senderUid,
        message: 'Tin nhắn nhóm không có khóa dành cho thiết bị này.',
      );
    }
    final wrapKey = senderUid == me
        ? await familyChatSelfWrapKey()
        : await resolveChatKeyForPeer(peerUid: senderUid, chatId: chatId);
    final payload = EncryptedPayload.fromTransportBytes(
      Uint8List.fromList(base64Decode(wrapped)),
    );
    return _crypto.decryptMediaBytes(payload, wrapKey);
  }

  /// Việc nhà hôm nay, việc chưa xong xếp trước theo giờ nhắc.
  List<FamilyTask> get todayFamilyTasks {
    final tasks = _familyTasks.where((t) => t.isForToday).toList()
      ..sort((a, b) {
        final openCmp = (a.isOpen ? 0 : 1).compareTo(b.isOpen ? 0 : 1);
        if (openCmp != 0) return openCmp;
        final at = a.sortTime, bt = b.sortTime;
        if (at == null && bt == null) return 0;
        if (at == null) return 1;
        if (bt == null) return -1;
        return at.compareTo(bt);
      });
    return List.unmodifiable(tasks);
  }

  /// Việc sắp tới hôm nay còn chưa xong (hiện gọn trên thẻ gia đình).
  List<FamilyTask> get upcomingTodayFamilyTasks =>
      todayFamilyTasks.where((t) => t.isOpen).toList(growable: false);

  /// Danh sách việc nhà thuộc phạm vi người dùng hiện tại (loại trừ nhắc uống thuốc).
  /// - Phụ huynh: toàn bộ việc nhà của các con trong gia đình.
  /// - Con: chỉ việc nhà được giao cho chính mình.
  List<FamilyTask> get householdTasks {
    final family = myFamily;
    final me = _currentUserUid?.trim();
    final isParent = family?.iAmParent ?? false;
    final isMonitored = family?.iAmMonitoredRole ?? false;

    return List.unmodifiable(
      _familyTasks.where((t) {
        if (t.isMedication) return false;
        if (isMonitored && me != null && me.isNotEmpty) {
          return t.assigneeUid == me;
        }
        if (isParent && family != null) {
          final assignee = family.memberByUid(t.assigneeUid);
          if (assignee != null && assignee.isParent) return false;
        }
        return true;
      }),
    );
  }

  /// Việc nhà chưa hoàn thành (pending / overdue cũ), mới nhất ở trên.
  List<FamilyTask> get pendingHouseholdTasks {
    final indexed = householdTasks
        .where((t) => t.isOpen)
        .toList()
        .asMap()
        .entries
        .toList();
    indexed.sort((a, b) {
      final at = a.value.createdAt ?? a.value.sortTime;
      final bt = b.value.createdAt ?? b.value.sortTime;
      if (at != null && bt != null) {
        final cmp = bt.compareTo(at);
        if (cmp != 0) return cmp;
      } else if (at != null || bt != null) {
        return at == null ? 1 : -1;
      }
      return a.key.compareTo(b.key);
    });
    return List.unmodifiable(indexed.map((e) => e.value));
  }

  /// Việc nhà đã hoàn thành (done / confirmed cũ), mới hoàn thành nhất ở trên.
  List<FamilyTask> get completedHouseholdTasks {
    final indexed = householdTasks
        .where((t) => t.isCompleted)
        .toList()
        .asMap()
        .entries
        .toList();
    indexed.sort((a, b) {
      final at = a.value.completedAt ?? a.value.createdAt ?? a.value.sortTime;
      final bt = b.value.completedAt ?? b.value.createdAt ?? b.value.sortTime;
      if (at != null && bt != null) {
        final cmp = bt.compareTo(at);
        if (cmp != 0) return cmp;
      } else if (at != null || bt != null) {
        return at == null ? 1 : -1;
      }
      return a.key.compareTo(b.key);
    });
    return List.unmodifiable(indexed.map((e) => e.value));
  }

  /// Số lượng việc nhà cần làm (chưa hoàn thành, bao gồm việc từ ngày trước,
  /// không đếm done/confirmed và không đếm nhắc uống thuốc).
  int get pendingHouseholdTaskCount => pendingHouseholdTasks.length;

  /// Nạp dữ liệu gia đình mẫu cho widget test / chụp ảnh (không gọi API).
  @visibleForTesting
  void debugSetFamilyData({
    List<Family> families = const [],
    List<FamilyAlert> alerts = const [],
    List<FamilyTask> tasks = const [],
  }) {
    _families = families;
    _familyAlerts = alerts;
    _familyTasks = tasks;
    _mergeFamilyRolesIntoMembers();
    notifyListeners();
  }

  /// Gắn vai trò Phụ huynh/Con vào danh sách thành viên bản đồ/chat.
  void _mergeFamilyRolesIntoMembers() {
    final family = myFamily;
    if (family == null) return;
    for (var i = 0; i < _familyMembers.length; i++) {
      final member = _familyMembers[i];
      final fm = family.memberByUid(member.id);
      if (fm == null) continue;
      final rel = member.relation.trim();
      final me = family.memberByUid(_currentUserUid ?? '');
      final myPolicy = me?.guardianPolicy;
      final bool guardedByThisMember;
      if (myPolicy != null) {
        guardedByThisMember =
            myPolicy.effectiveGuardianLocked &&
            myPolicy.guardianUid != null &&
            myPolicy.guardianUid == fm.uid;
      } else {
        final iAmLockedLegacy =
            me != null &&
            me.isChild &&
            me.guardianLocked &&
            fm.isParent &&
            (me.guardianUid == null || me.guardianUid == fm.uid);
        guardedByThisMember = member.isGuardedByMember || iAmLockedLegacy;
      }
      _familyMembers[i] = member.copyWith(
        clearLocation: fm.locationPaused,
        isSharing: fm.locationPaused ? false : member.isSharing,
        familyRole: fm.role,
        relation: (rel == 'Bạn bè' || rel == 'Bạn thân' || rel.isEmpty)
            ? (fm.relation ?? fm.roleLabel)
            : member.relation,
        photoUrl: fm.photoUrl ?? member.photoUrl,
        isGhost: fm.isGhost,
        ghostUntil: fm.ghostUntil,
        clearGhost: !fm.isGhost,
        isGuardedByMember: guardedByThisMember,
        guardianStatus: guardedByThisMember
            ? 'accepted'
            : (myPolicy != null && !myPolicy.effectiveGuardianLocked
                  ? 'none'
                  : member.guardianStatus),
      );
    }
  }

  Family? _parseFamily(dynamic raw) {
    if (raw is! Map) return null;
    final family = Family.fromJson(Map<String, dynamic>.from(raw));
    return family.id.isEmpty ? null : family;
  }

  void _upsertFamily(Family family) {
    final idx = _families.indexWhere((f) => f.id == family.id);
    _families = idx == -1
        ? [family, ..._families]
        : [
            for (var i = 0; i < _families.length; i++)
              i == idx ? family : _families[i],
          ];
    _mergeFamilyRolesIntoMembers();
  }

  String _familyErrorMessage(Object e, String fallback) {
    if (e is BackendApiException) {
      if (e.statusCode == 0 ||
          e.statusCode == 503 ||
          e.code == 'NETWORK_ERROR') {
        return 'Không có kết nối mạng. Vui lòng kiểm tra và thử lại.';
      }
      if (e.statusCode == 403) {
        return 'Bạn không có quyền thực hiện thao tác này.';
      }
      if (e.statusCode == 404) {
        return 'Không tìm thấy công việc này.';
      }
      if (e.statusCode == 409) {
        return 'Công việc đã được cập nhật trước đó.';
      }
      final msg = e.message.trim();
      final lower = msg.toLowerCase();
      if (msg.isNotEmpty &&
          !lower.contains('socketexception') &&
          !lower.contains('clientexception') &&
          !lower.contains('connection refused') &&
          !lower.contains('failed host lookup') &&
          !lower.contains('network is unreachable') &&
          !lower.contains('timed out')) {
        return msg;
      }
      return 'Không thể kết nối máy chủ. Vui lòng kiểm tra mạng và thử lại.';
    }
    final raw = e.toString().toLowerCase();
    if (raw.contains('socketexception') ||
        raw.contains('clientexception') ||
        raw.contains('connection refused') ||
        raw.contains('failed host lookup') ||
        raw.contains('network is unreachable') ||
        raw.contains('timed out') ||
        raw.contains('timeoutexception')) {
      return 'Không có kết nối mạng. Vui lòng kiểm tra và thử lại.';
    }
    return fallback;
  }

  /// Tải gia đình của tôi + cảnh báo + việc nhà. Lỗi mạng/backend chưa sẵn
  /// sàng chỉ ghi vào [familyError], không phá các luồng còn lại.
  Future<void> refreshFamilyData() async {
    final api = _tryGetApi();
    if (api == null) return;
    final refreshUid = currentUserUid;
    _isLoadingFamily = true;
    notifyListeners();
    try {
      final resp = await api.getMyFamilies();
      if (refreshUid != currentUserUid || _isDisposed) return;
      final raw = resp['families'];
      _families = raw is List
          ? raw.map(_parseFamily).whereType<Family>().toList(growable: false)
          : const [];
      _schedulePrivacyRefresh();
      if (refreshUid != null) {
        final hidden = ownMembership?.hideEmergencyPosition == true;
        final key = 'privateStop_$refreshUid';
        if ((_prefs?.getBool(key) ?? false) != hidden) {
          unawaited(_prefs?.setBool(key, hidden));
        }
      }
      _familyError = null;
      for (final fam in _families) {
        for (final m in fam.members) {
          _recordTrustedMemberName(m.uid, m.displayName);
          if (m.photoUrl != null && m.photoUrl!.trim().isNotEmpty) {
            _userPhotoCache[m.uid] = m.photoUrl!.trim();
          }
        }
      }
      _mergeFamilyRolesIntoMembers();
      final family = myFamily;
      if (family != null) {
        await Future.wait<void>([
          _refreshFamilyAlerts(api, family.id),
          _refreshFamilyTasks(api, family.id),
          _refreshIncomingInvitations(api),
          _protectionHealthService.fetchFamilyProtectionHealth(family.id),
          fetchElderCheckinsToday(),
          if (family.iAmParent) _refreshOutgoingInvitations(api, family.id),
        ]);
        if (enableTrustCircle && _trustCircleService != null) {
          unawaited(_trustCircleService!.refreshAll());
        }
        if (enableSosDrill && _sosDrillService != null) {
          unawaited(_sosDrillService!.fetchDrills(family.id));
        }
        if ((_currentUserUid ?? _userProfile?.uid ?? '').trim().isNotEmpty &&
            !_isDisposed) {
          unawaited(refreshSosEventsFromServer());
        }
        if (!family.iAmParent) _outgoingFamilyInvitations = const [];
      } else {
        _familyAlerts = const [];
        _pendingEmergencies.clear();
        _familyTasks = const [];
        _elderCheckinsToday = const [];
        _outgoingFamilyInvitations = const [];
        _clearMedicationReminders();
        await _refreshIncomingInvitations(api);
      }
    } catch (e) {
      _familyError = _familyErrorMessage(e, 'Chưa tải được thông tin gia đình');
      debugPrint('[AppState] refreshFamilyData skipped: $e');
    } finally {
      _isLoadingFamily = false;
      if (!_isDisposed) notifyListeners();
    }
  }

  Future<void> _refreshFamilyAlerts(
    BackendApiClient api,
    String familyId,
  ) async {
    try {
      final resp = await api.getFamilyAlerts(familyId);
      final raw = resp['alerts'];
      final alerts = raw is List
          ? raw
                .whereType<Map>()
                .map((e) => FamilyAlert.fromJson(Map<String, dynamic>.from(e)))
                .where((a) => a.id.isNotEmpty)
                .toList()
          : <FamilyAlert>[];
      alerts.sort(
        (a, b) =>
            (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0)),
      );
      _familyAlerts = alerts;
    } catch (e) {
      debugPrint('[AppState] family alerts skipped: $e');
    }
  }

  Future<void> _refreshFamilyTasks(
    BackendApiClient api,
    String familyId,
  ) async {
    try {
      final resp = await api.getFamilyTasks(familyId);
      final raw = resp['tasks'];
      _familyTasks = raw is List
          ? raw
                .whereType<Map>()
                .map((e) => FamilyTask.fromJson(Map<String, dynamic>.from(e)))
                .where((t) => t.id.isNotEmpty)
                .toList(growable: false)
          : const [];
      _syncMedicationRemindersForTasks();
    } catch (e) {
      debugPrint('[AppState] family tasks skipped: $e');
    }
  }

  /// Tải cài đặt Giao diện Ông/Bà (Chữ to) lưu cục bộ.
  Future<void> loadGrandparentModeSetting() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getBool(_prefGrandparentUiMode) ?? false;
      if (_isDisposed) return;
      if (_grandparentModeOverride != saved) {
        _grandparentModeOverride = saved;
        notifyListeners();
      }
    } catch (_) {}
  }

  /// Bật/tắt chế độ xem Giao diện Ông/Bà (Chữ to) và lưu bền vững.
  Future<void> toggleGrandparentMode(bool enabled) async {
    _grandparentModeOverride = enabled;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefGrandparentUiMode, enabled);
    } catch (_) {}
  }

  /// Lấy danh sách check-in buổi sáng hôm nay của Ông/Bà trong gia đình.
  Future<void> fetchElderCheckinsToday() async {
    final api = _tryGetApi();
    final family = myFamily;
    if (api == null || family == null) return;
    try {
      final resp = await api.get(
        '/api/families/${family.id}/elder-checkin/today',
      );
      final raw = resp['checkins'];
      _elderCheckinsToday = raw is List
          ? raw
                .whereType<Map>()
                .map((e) => ElderCheckin.fromJson(Map<String, dynamic>.from(e)))
                .where((c) => c.checkinId.isNotEmpty || c.elderUid.isNotEmpty)
                .toList(growable: false)
          : const [];
    } catch (e) {
      debugPrint('[AppState] elder checkins skipped: $e');
    }
  }

  /// Ông/Bà bấm check-in buổi sáng ("CHÀO BUỔI SÁNG — TÔI ỔN"), idempotent theo ngày.
  Future<({bool ok, bool alreadyCheckedIn, String? error})>
  submitElderMorningCheckin({String? note}) async {
    final api = _tryGetApi();
    final family = myFamily;
    if (api == null || family == null) {
      return (
        ok: false,
        alreadyCheckedIn: false,
        error: 'Chưa kết nối gia đình',
      );
    }
    try {
      final body = <String, dynamic>{};
      if (note != null && note.trim().isNotEmpty) {
        body['note'] = note.trim();
      }
      final resp = await api.post(
        '/api/families/${family.id}/elder-checkin',
        body,
      );
      final raw = resp['checkin'];
      if (raw is Map) {
        final checkin = ElderCheckin.fromJson(Map<String, dynamic>.from(raw));
        final exists = _elderCheckinsToday.any(
          (c) =>
              (c.checkinId.isNotEmpty && c.checkinId == checkin.checkinId) ||
              (c.elderUid == checkin.elderUid &&
                  c.checkinDate == checkin.checkinDate),
        );
        if (!exists) {
          _elderCheckinsToday = [checkin, ..._elderCheckinsToday];
        }
      }
      notifyListeners();
      return (
        ok: true,
        alreadyCheckedIn: resp['alreadyCheckedIn'] == true,
        error: null,
      );
    } catch (e) {
      return (
        ok: false,
        alreadyCheckedIn: false,
        error: _familyErrorMessage(e, 'Không thể gửi check-in buổi sáng'),
      );
    }
  }

  /// Phụ huynh tạo nhắc lịch uống thuốc cho Ông/Bà hoặc thành viên.
  Future<String?> createMedicationReminder({
    required String targetUid,
    required String medicationName,
    String? dosage,
    String? timeOfDay,
    DateTime? dueAt,
  }) async {
    final api = _tryGetApi();
    final family = myFamily;
    if (api == null || family == null) return 'Chưa kết nối gia đình';
    if (medicationName.trim().isEmpty) return 'Vui lòng nhập tên thuốc';
    try {
      final resp = await api.post(
        '/api/families/${family.id}/medication-reminders',
        <String, dynamic>{
          'targetUid': targetUid.trim(),
          'medicationName': medicationName.trim(),
          if (dosage != null && dosage.trim().isNotEmpty)
            'dosage': dosage.trim(),
          if (timeOfDay != null && timeOfDay.trim().isNotEmpty)
            'timeOfDay': timeOfDay.trim(),
          if (dueAt != null) 'dueAt': dueAt.toUtc().toIso8601String(),
        },
      );
      final raw = resp['task'];
      if (raw is Map) {
        final task = FamilyTask.fromJson(Map<String, dynamic>.from(raw));
        if (task.id.isNotEmpty) {
          _familyTasks = [task, ..._familyTasks.where((t) => t.id != task.id)];
          _syncMedicationRemindersForTasks();
        }
      }
      notifyListeners();
      return null;
    } catch (e) {
      return _familyErrorMessage(e, 'Không tạo được nhắc uống thuốc');
    }
  }

  int _medicationNotificationId(String taskId) =>
      ('med_task_$taskId').hashCode & 0x7FFFFFFF;

  void _syncMedicationRemindersForTasks() {
    final me = _currentUserUid;
    final activeIds = <String>{};
    final now = DateTime.now();
    for (final t in _familyTasks) {
      if (t.category != 'medicine' || !t.isOpen) continue;
      if (me != null && me.isNotEmpty && t.assigneeUid != me) continue;
      if (!(t.isForToday || (t.remindAt == null && t.dueAt == null))) continue;
      activeIds.add(t.id);
      if (!_scheduledMedicationAlertIds.contains(t.id)) {
        _scheduledMedicationAlertIds.add(t.id);
        final due = t.remindAt ?? t.dueAt;
        if (due == null || !due.isAfter(now)) {
          unawaited(
            NotificationService.instance.showFamilyAlertNotification(
              id: _medicationNotificationId(t.id),
              title: 'Nhắc uống thuốc',
              body: t.title,
              payload: 'med_task:${t.id}',
            ),
          );
        }
      }
    }
    final obsolete = _scheduledMedicationAlertIds
        .where((id) => !activeIds.contains(id))
        .toList(growable: false);
    for (final id in obsolete) {
      _scheduledMedicationAlertIds.remove(id);
      unawaited(
        NotificationService.instance.cancelNotification(
          _medicationNotificationId(id),
        ),
      );
    }
  }

  void _clearMedicationReminders() {
    final ids = _scheduledMedicationAlertIds.toList(growable: false);
    _scheduledMedicationAlertIds.clear();
    for (final id in ids) {
      unawaited(
        NotificationService.instance.cancelNotification(
          _medicationNotificationId(id),
        ),
      );
    }
  }

  Future<void> _refreshIncomingInvitations(BackendApiClient api) async {
    try {
      final resp = await api.getIncomingFamilyInvitations();
      final raw = resp['invitations'];
      final list = raw is List
          ? raw
                .whereType<Map>()
                .map(
                  (e) =>
                      FamilyInvitation.fromJson(Map<String, dynamic>.from(e)),
                )
                .where((i) => i.id.isNotEmpty)
                .toList(growable: false)
          : const <FamilyInvitation>[];
      _incomingFamilyInvitations = list;
      for (final inv in list) {
        _notifyIncomingFamilyInvitation(inv);
      }
    } catch (e) {
      debugPrint('[AppState] incoming family invitations skipped: $e');
    }
  }

  /// Hiện thông báo nổi kiểu Messenger + Android system notification khi nhận lời mời gia đình.
  void _notifyIncomingFamilyInvitation(FamilyInvitation inv) {
    if (_isDisposed) return;
    if (inv.id.isEmpty || inv.status != 'pending') return;
    if (_currentUserUid != null && inv.invitedByUid == _currentUserUid) return;
    if (!_notifiedFamilyInvitationIds.add(inv.id)) return;

    final famName = inv.familyName.isNotEmpty ? inv.familyName : 'gia đình';
    final relPart = (inv.relation != null && inv.relation!.trim().isNotEmpty)
        ? ' (${inv.relation!.trim()})'
        : '';
    final title = 'Lời mời vào "$famName"';
    final body =
        '${inv.inviterName} mời bạn làm ${inv.roleLabel}$relPart · Chạm để xem';

    _activeChatNotification = IncomingChatNotification(
      messageId: 'family_invite_${inv.id}',
      senderUid: inv.invitedByUid,
      senderName: title,
      text: body,
      timestamp: inv.createdAt ?? DateTime.now(),
      isFamilyInvitation: true,
    );
    notifyListeners();

    try {
      HapticFeedback.lightImpact();
    } catch (_) {}

    final notificationId = ('family_invite_${inv.id}').hashCode & 0x7FFFFFFF;
    unawaited(
      NotificationService.instance.showFamilyInvitationNotification(
        id: notificationId,
        title: title,
        body: body,
        payload: 'family_invite:${inv.id}',
      ),
    );
  }

  Future<void> _refreshOutgoingInvitations(
    BackendApiClient api,
    String familyId,
  ) async {
    try {
      final resp = await api.getFamilyInvitations(familyId);
      final raw = resp['invitations'];
      _outgoingFamilyInvitations = raw is List
          ? raw
                .whereType<Map>()
                .map(
                  (e) =>
                      FamilyInvitation.fromJson(Map<String, dynamic>.from(e)),
                )
                .where((i) => i.id.isNotEmpty)
                .toList(growable: false)
          : const [];
    } catch (e) {
      debugPrint('[AppState] outgoing family invitations skipped: $e');
    }
  }

  /// Phụ huynh gửi lời mời trực tiếp qua email (người kia bấm Chấp nhận là vào gia đình).
  Future<String?> sendFamilyEmailInvitation({
    required String email,
    required String role,
    String? relation,
  }) async {
    final api = _tryGetApi();
    final family = myFamily;
    if (api == null || family == null) return 'Chưa có gia đình';
    final normalized = email.trim().toLowerCase();
    if (normalized.isEmpty || !normalized.contains('@')) {
      return 'Vui lòng nhập email hợp lệ';
    }
    try {
      await api.sendFamilyInvitation(
        family.id,
        email: normalized,
        role: role,
        relation: relation,
      );
      await refreshFamilyData();
      return null;
    } catch (e) {
      return _familyErrorMessage(e, 'Không gửi được lời mời');
    }
  }

  /// Người được mời bấm Chấp nhận hoặc Từ chối lời mời vào gia đình.
  Future<String?> respondToFamilyInvitation(
    FamilyInvitation invitation, {
    required bool accept,
  }) async {
    final api = _tryGetApi();
    if (api == null) return 'Chưa kết nối máy chủ';
    try {
      final resp = await api.respondFamilyInvitation(
        invitation.id,
        accept: accept,
      );
      if (accept) {
        final family = _parseFamily(resp['family']);
        if (family != null) _upsertFamily(family);
      }
      await refreshFamilyData();
      if (accept) unawaited(refreshSocialAndCircle());
      return null;
    } catch (e) {
      return _familyErrorMessage(
        e,
        accept ? 'Không chấp nhận được lời mời' : 'Không từ chối được lời mời',
      );
    }
  }

  /// Phụ huynh hủy lời mời đang chờ phản hồi.
  Future<String?> revokeFamilyInvitation(FamilyInvitation invitation) async {
    final api = _tryGetApi();
    final family = myFamily;
    if (api == null || family == null) return 'Chưa có gia đình';
    try {
      await api.revokeFamilyInvitation(family.id, invitation.id);
      await refreshFamilyData();
      return null;
    } catch (e) {
      return _familyErrorMessage(e, 'Không hủy được lời mời');
    }
  }

  /// Tạo gia đình mới (người tạo là Phụ huynh). Trả null nếu thành công.
  Future<String?> createFamily(String name, {String? relation}) async {
    final api = _tryGetApi();
    if (api == null) return 'Chưa kết nối máy chủ';
    try {
      final resp = await api.createFamily(name.trim(), relation: relation);
      final family = _parseFamily(resp['family'] ?? resp);
      if (family != null) _upsertFamily(family);
      await refreshFamilyData();
      return null;
    } catch (e) {
      return _familyErrorMessage(e, 'Không tạo được gia đình, thử lại sau');
    }
  }

  /// Tham gia gia đình bằng mã mời 6 số. Trả null nếu thành công.
  Future<String?> joinFamilyWithCode(String code) async {
    final api = _tryGetApi();
    if (api == null) return 'Chưa kết nối máy chủ';
    try {
      final resp = await api.joinFamily(code.trim());
      final family = _parseFamily(resp['family'] ?? resp);
      if (family != null) _upsertFamily(family);
      await refreshFamilyData();
      unawaited(refreshSocialAndCircle());
      return null;
    } catch (e) {
      return _familyErrorMessage(
        e,
        'Mã mời không đúng hoặc đã hết hạn, kiểm tra lại nhé',
      );
    }
  }

  /// Phụ huynh tạo mã mời thêm thành viên. Trả (mã, lỗi).
  Future<({String? code, DateTime? expiresAt, String? error})>
  createFamilyInvite({required String role, String? relation}) async {
    final api = _tryGetApi();
    final family = myFamily;
    if (api == null || family == null) {
      return (code: null, expiresAt: null, error: 'Chưa có gia đình');
    }
    try {
      final resp = await api.createFamilyInviteCode(
        family.id,
        role: role,
        relation: relation,
      );
      return (
        code: resp['code']?.toString(),
        expiresAt: DateTime.tryParse('${resp['expiresAt'] ?? ''}'),
        error: null,
      );
    } catch (e) {
      return (
        code: null,
        expiresAt: null,
        error: _familyErrorMessage(e, 'Không tạo được mã mời'),
      );
    }
  }

  /// Phụ huynh thêm thẳng thành viên theo UID (nếu biết UID).
  Future<String?> addMemberToFamily({
    required String uid,
    required String role,
    String? relation,
  }) async {
    final api = _tryGetApi();
    final family = myFamily;
    if (api == null || family == null) return 'Chưa có gia đình';
    try {
      await api.addFamilyMember(
        family.id,
        uid: uid.trim(),
        role: role,
        relation: relation,
      );
      await refreshFamilyData();
      return null;
    } catch (e) {
      return _familyErrorMessage(e, 'Không thêm được thành viên');
    }
  }

  Future<String?> updateFamilyMemberRole(
    String uid, {
    String? role,
    String? relation,
  }) async {
    final api = _tryGetApi();
    final family = myFamily;
    if (api == null || family == null) return 'Chưa có gia đình';
    try {
      await api.updateFamilyMember(
        family.id,
        uid,
        role: role,
        relation: relation,
      );
      await refreshFamilyData();
      return null;
    } catch (e) {
      return _familyErrorMessage(e, 'Không đổi được vai trò');
    }
  }

  Future<String?> removeMemberFromFamily(String uid) async {
    final api = _tryGetApi();
    final family = myFamily;
    if (api == null || family == null) return 'Chưa có gia đình';
    try {
      await api.removeFamilyMember(family.id, uid);
      await refreshFamilyData();
      return null;
    } catch (e) {
      return _familyErrorMessage(e, 'Không xóa được thành viên');
    }
  }

  Future<String?> leaveMyFamily() async {
    final api = _tryGetApi();
    final family = myFamily;
    if (api == null || family == null) return 'Chưa có gia đình';
    if (family.iAmChild) {
      return 'Tài khoản con không thể tự rời khỏi gia đình.';
    }
    try {
      await api.leaveFamily(family.id);
      _families = _families.where((f) => f.id != family.id).toList();
      _familyAlerts = const [];
      _pendingEmergencies.clear();
      _familyTasks = const [];
      notifyListeners();
      await refreshFamilyData();
      return null;
    } catch (e) {
      return _familyErrorMessage(e, 'Không rời được gia đình');
    }
  }

  /// Phụ huynh cài ngưỡng mất tín hiệu định vị cho một con (phút).
  Future<String?> setChildSignalThreshold(
    String childUid,
    int thresholdMinutes,
  ) async {
    final api = _tryGetApi();
    final family = myFamily;
    if (api == null || family == null) return 'Chưa có gia đình';
    try {
      await api.setFamilySignalSettings(
        family.id,
        childUid,
        thresholdMinutes: thresholdMinutes,
      );
      // Cập nhật cục bộ để UI hiện ngay ngưỡng mới.
      _families = [
        for (final f in _families)
          f.id == family.id
              ? f.copyWith(
                  members: [
                    for (final m in f.members)
                      m.uid == childUid
                          ? m.copyWith(signalThresholdMinutes: thresholdMinutes)
                          : m,
                  ],
                )
              : f,
      ];
      notifyListeners();
      return null;
    } catch (e) {
      return _familyErrorMessage(e, 'Không lưu được ngưỡng mất tín hiệu');
    }
  }

  Future<void> markFamilyAlertRead(FamilyAlert alert) async {
    final api = _tryGetApi();
    final family = myFamily;
    if (api == null || family == null) return;
    try {
      await api.markFamilyAlertRead(family.id, alert.id);
      final me = _currentUserUid;
      _familyAlerts = [
        for (final a in _familyAlerts)
          a.id == alert.id && me != null
              ? a.copyWith(readBy: {...a.readBy, me}.toList())
              : a,
      ];
      notifyListeners();
    } catch (e) {
      debugPrint('[AppState] markFamilyAlertRead skipped: $e');
    }
  }

  /// Phụ huynh giao việc nhà cho con. Trả null nếu thành công.
  Future<String?> createFamilyTask({
    required String assigneeUid,
    required String title,
    String? description,
    DateTime? remindAt,
    DateTime? dueAt,
    String repeat = 'none',
    String category = 'chore',
  }) async {
    final api = _tryGetApi();
    final family = myFamily;
    if (api == null || family == null) return 'Chưa có gia đình';
    try {
      final resp = await api.createFamilyTask(
        family.id,
        assigneeUid: assigneeUid,
        title: title.trim(),
        description: description,
        remindAt: remindAt,
        dueAt: dueAt,
        repeat: repeat,
        category: category,
      );
      final raw = resp['task'] ?? resp;
      if (raw is Map) {
        final task = FamilyTask.fromJson(Map<String, dynamic>.from(raw));
        if (task.id.isNotEmpty) {
          _familyTasks = [task, ..._familyTasks.where((t) => t.id != task.id)];
          notifyListeners();
        }
      }
      await _refreshFamilyTasks(api, family.id);
      notifyListeners();
      return null;
    } catch (e) {
      return _familyErrorMessage(e, 'Không giao được việc, thử lại sau');
    }
  }

  Future<String?> updateFamilyTask(
    FamilyTask task, {
    String? title,
    String? description,
    String? assigneeUid,
    DateTime? remindAt,
    DateTime? dueAt,
    String? repeat,
    String? status,
    String? category,
  }) async {
    final api = _tryGetApi();
    final family = myFamily;
    if (api == null || family == null) return 'Chưa có gia đình';
    try {
      final resp = await api.updateFamilyTask(
        family.id,
        task.id,
        title: title,
        description: description,
        assigneeUid: assigneeUid,
        remindAt: remindAt,
        dueAt: dueAt,
        repeat: repeat,
        status: status,
        category: category,
      );
      final raw = resp['task'];
      if (raw is Map) {
        final updated = FamilyTask.fromJson(Map<String, dynamic>.from(raw));
        if (updated.id.isNotEmpty) {
          _familyTasks = [
            for (final t in _familyTasks) t.id == updated.id ? updated : t,
          ];
          notifyListeners();
        }
      }
      await _refreshFamilyTasks(api, family.id);
      notifyListeners();
      return null;
    } catch (e) {
      return _familyErrorMessage(e, 'Không sửa được việc nhà');
    }
  }

  /// Phụ huynh xóa/hủy một việc nhà chưa đóng.
  Future<String?> deleteFamilyTask(FamilyTask task) async {
    final api = _tryGetApi();
    final family = myFamily;
    if (api == null || family == null) return 'Chưa có gia đình';
    try {
      await api.deleteFamilyTask(family.id, task.id);
      _familyTasks = _familyTasks.where((t) => t.id != task.id).toList();
      _syncMedicationRemindersForTasks();
      notifyListeners();
      await _refreshFamilyTasks(api, family.id);
      notifyListeners();
      return null;
    } catch (e) {
      return _familyErrorMessage(e, 'Không xóa được việc nhà');
    }
  }

  /// Con bấm "Đã xong".
  Future<String?> markFamilyTaskDone(FamilyTask task) async {
    final api = _tryGetApi();
    final family = myFamily;
    if (api == null || family == null) return 'Chưa có gia đình';
    try {
      final resp = await api.markFamilyTaskDone(family.id, task.id);
      final raw = resp['task'];
      final serverTask = raw is Map
          ? FamilyTask.fromJson(Map<String, dynamic>.from(raw))
          : null;
      _familyTasks = [
        for (final t in _familyTasks)
          t.id == task.id
              ? (serverTask != null && serverTask.id.isNotEmpty
                    ? serverTask
                    : t.copyWith(status: 'done', doneAt: DateTime.now()))
              : t,
      ];
      _syncMedicationRemindersForTasks();
      notifyListeners();
      await _refreshFamilyTasks(api, family.id);
      notifyListeners();
      return null;
    } catch (e) {
      return _familyErrorMessage(e, 'Chưa gửi được, thử lại sau');
    }
  }

  /// Phụ huynh xác nhận việc con đã làm.
  Future<String?> confirmFamilyTask(FamilyTask task) async {
    final api = _tryGetApi();
    final family = myFamily;
    if (api == null || family == null) return 'Chưa có gia đình';
    try {
      await api.confirmFamilyTask(family.id, task.id);
      _familyTasks = [
        for (final t in _familyTasks)
          t.id == task.id
              ? t.copyWith(status: 'confirmed', confirmedAt: DateTime.now())
              : t,
      ];
      notifyListeners();
      await _refreshFamilyTasks(api, family.id);
      notifyListeners();
      return null;
    } catch (e) {
      return _familyErrorMessage(e, 'Không xác nhận được việc nhà');
    }
  }

  @visibleForTesting
  void simulateFamilyAlert(Map<String, dynamic> data) =>
      _handleFamilyAlertPayload(data);

  void _handleFamilyAlertPayload(Map<String, dynamic> data) {
    final raw = data['alert'] is Map ? data['alert'] : data;
    if (raw is! Map) return;
    final alert = FamilyAlert.fromJson(Map<String, dynamic>.from(raw));
    if (alert.id.isEmpty) return;

    // Tài khoản con không nhận cảnh báo vùng an toàn/việc nhà của phụ huynh,
    // và không nhận cảnh báo mất/khôi phục tín hiệu của chính mình (nhưng vẫn
    // nhận cảnh báo khi anh/chị/em khác bị mất tín hiệu để cả nhà cùng hỗ trợ).
    final isSelfSignalAlert =
        (alert.isSignalLost || alert.isSignalRecovered) &&
        alert.childUid != null &&
        alert.childUid == _currentUserUid;
    final isOtherChildTaskAlert =
        (alert.isTaskAssigned ||
            alert.isTaskReminder ||
            alert.isTaskConfirmed) &&
        alert.childUid.isNotEmpty &&
        _currentUserUid != null &&
        _currentUserUid!.isNotEmpty &&
        alert.childUid != _currentUserUid;
    if (myFamily?.iAmMonitoredRole == true &&
        (alert.isSafeZoneExit ||
            alert.isSafeZoneEnter ||
            isSelfSignalAlert ||
            isOtherChildTaskAlert ||
            alert.isTaskDone ||
            alert.isTaskOverdue)) {
      return;
    }

    final alreadyExists = _familyAlerts.any((a) => a.id == alert.id);
    _familyAlerts = [alert, ..._familyAlerts.where((a) => a.id != alert.id)];
    final eventId = alert.metadata['sosId']?.toString().trim() ?? '';
    if (alert.isSosResolved && eventId.isNotEmpty) {
      _resolvedSosIds.add(eventId);
      _pendingEmergencies.remove(eventId);
      clearIncomingSos(eventId);
    }
    if (alert.isSos) {
      final resolved =
          eventId.isNotEmpty &&
          (_resolvedSosIds.contains(eventId) ||
              _familyAlerts.any(
                (a) =>
                    a.isSosResolved &&
                    a.metadata['sosId']?.toString().trim() == eventId,
              ));
      final alreadyDetailed =
          eventId.isNotEmpty &&
          (_incomingSosEntries.containsKey(eventId) ||
              eventId == _activeSos?.sosId);
      final dismissedLocally =
          eventId.isNotEmpty && _dismissedSosIds.contains(eventId);
      if (!alreadyExists &&
          !resolved &&
          !alreadyDetailed &&
          !dismissedLocally &&
          alert.childUid != _currentUserUid) {
        _pendingEmergencies[eventId.isEmpty ? alert.id : eventId] = alert;
        if (alert.childUid.trim().isNotEmpty) {
          unawaited(hydrateSenderIdentityIfNeeded(alert.childUid));
        }
      }
    } else if (!alreadyExists && (enableSosDrill || !alert.isSosDrill)) {
      // !alreadyExists: sự kiện trùng lặp không hiện lại banner đã hết hạn
      // và không kéo dài thời gian hiển thị của banner đang hiện.
      _showFamilyAlertBanner(alert);
    }
    if (!alert.isSosDrill || enableSosDrill) {
      HapticFeedback.heavyImpact();
    }
    addAuditLog('[CẢNH BÁO GIA ĐÌNH] ${alert.title}: ${alert.body}');

    if (alert.isSignalLost || alert.isSignalRecovered) {
      unawaited(refreshFamilyData());
      if (alert.isSignalLost && !alreadyExists) {
        unawaited(RingtoneService().playSafeZoneAlarmBurst());
      }
    }

    // Hiện thông báo nổi kiểu Messenger + Android heads-up (trừ SOS khẩn cấp vì đã có banner đỏ riêng,
    // và không hiện thông báo nổi cho bản ghi diễn tập cũ khi tính năng Diễn tập SOS đã tắt).
    if (!alreadyExists &&
        !alert.isSos &&
        (enableSosDrill || !alert.isSosDrill)) {
      _activeChatNotification = IncomingChatNotification(
        messageId: 'family_alert_${alert.id}',
        senderUid: alert.childUid,
        senderName: alert.title,
        text: alert.body.isNotEmpty ? alert.body : alert.typeLabel,
        timestamp: alert.createdAt ?? DateTime.now(),
        isFamilyAlert: true,
      );
      final notificationId = ('family_alert_${alert.id}').hashCode & 0x7FFFFFFF;
      unawaited(
        NotificationService.instance.showFamilyAlertNotification(
          id: notificationId,
          title: alert.title,
          body: alert.body.isNotEmpty ? alert.body : alert.typeLabel,
          payload: 'family_alert:${alert.id}',
        ),
      );
    }
    notifyListeners();
  }

  @visibleForTesting
  void simulateFamilyTask(Map<String, dynamic> data) =>
      _handleFamilyTaskPayload(data);

  void _handleFamilyTaskPayload(Map<String, dynamic> data) {
    final deletedTaskId = (data['deletedTaskId'] ?? '').toString().trim();
    if (deletedTaskId.isNotEmpty) {
      _familyTasks = _familyTasks
          .where((t) => t.id != deletedTaskId)
          .toList(growable: false);
      _syncMedicationRemindersForTasks();
      notifyListeners();
      return;
    }

    final raw = data['task'] is Map ? data['task'] : data;
    if (raw is Map) {
      final task = FamilyTask.fromJson(Map<String, dynamic>.from(raw));
      if (task.id.isNotEmpty) {
        final me = _currentUserUid?.trim();
        if (myFamily?.iAmMonitoredRole == true &&
            me != null &&
            me.isNotEmpty &&
            task.assigneeUid != me) {
          final hadTask = _familyTasks.any((t) => t.id == task.id);
          if (hadTask) {
            _familyTasks = _familyTasks
                .where((t) => t.id != task.id)
                .toList(growable: false);
            _syncMedicationRemindersForTasks();
            notifyListeners();
          }
          return;
        }
        final exists = _familyTasks.any((t) => t.id == task.id);
        var updatedList = exists
            ? [for (final t in _familyTasks) t.id == task.id ? task : t]
            : [task, ..._familyTasks];
        final rawNext = data['nextTask'];
        if (rawNext is Map) {
          final nextTask = FamilyTask.fromJson(
            Map<String, dynamic>.from(rawNext),
          );
          if (nextTask.id.isNotEmpty &&
              !(myFamily?.iAmMonitoredRole == true &&
                  me != null &&
                  me.isNotEmpty &&
                  nextTask.assigneeUid != me)) {
            final nextExists = updatedList.any((t) => t.id == nextTask.id);
            updatedList = nextExists
                ? [
                    for (final t in updatedList)
                      t.id == nextTask.id ? nextTask : t,
                  ]
                : [nextTask, ...updatedList];
          }
        }
        _familyTasks = updatedList;
        _syncMedicationRemindersForTasks();
        _lastFamilyTaskNotice = switch (task.status) {
          'done' => 'Đã hoàn thành “${task.title}”.',
          'confirmed' => 'Đã xác nhận hoàn thành “${task.title}”.',
          _ => 'Có việc nhà mới: “${task.title}”.',
        };
        notifyListeners();
        return;
      }
    }
    unawaited(refreshFamilyData());
  }

  bool _isUpdatingAvatar = false;
  bool get isUpdatingAvatar => _isUpdatingAvatar;

  /// Tải ảnh đại diện tự chọn lên backend. [imageBytes] đã được nén phía
  /// client (image_picker max 512px). Trả null nếu thành công, chuỗi lỗi
  /// thân thiện nếu không. Thành công cập nhật avatar khắp app ngay.
  Future<String?> updateAvatar(Uint8List imageBytes) async {
    final api = _tryGetApi();
    if (api == null) return 'Chưa kết nối máy chủ';
    if (imageBytes.length > 2 * 1024 * 1024) {
      return 'Ảnh quá lớn (tối đa 2MB), hãy chọn ảnh khác';
    }
    _isUpdatingAvatar = true;
    notifyListeners();
    try {
      final resp = await api.uploadAvatar(base64Encode(imageBytes));
      final avatar = resp['avatar'] is Map
          ? Map<String, dynamic>.from(resp['avatar'] as Map)
          : const <String, dynamic>{};
      final photoUrl = avatar['photoUrl']?.toString();
      if (photoUrl == null || photoUrl.isEmpty) {
        return 'Máy chủ không trả về ảnh mới';
      }
      if (_userProfile != null) {
        _userProfile = _userProfile!.copyWith(photoUrl: photoUrl);
      }
      return null;
    } on BackendApiException catch (e) {
      return switch (e.statusCode) {
        413 => 'Ảnh quá lớn (tối đa 2MB), hãy chọn ảnh khác',
        429 => 'Bạn đổi ảnh hơi nhiều rồi, chờ một lúc nhé',
        400 => 'Ảnh không hợp lệ, hãy chọn ảnh JPEG/PNG/WebP khác',
        _ => e.message,
      };
    } catch (e) {
      debugPrint('[AppState] updateAvatar failed: $e');
      return 'Không tải được ảnh, kiểm tra kết nối rồi thử lại';
    } finally {
      _isUpdatingAvatar = false;
      notifyListeners();
    }
  }

  /// Xóa ảnh đại diện tự tải lên, quay về chữ cái (ảnh Google sẽ được nạp
  /// lại ở lần đồng bộ hồ sơ tiếp theo nếu có).
  Future<String?> deleteAvatar() async {
    final api = _tryGetApi();
    if (api == null) return 'Chưa kết nối máy chủ';
    _isUpdatingAvatar = true;
    notifyListeners();
    try {
      await api.deleteAvatar();
      if (_userProfile != null) {
        _userProfile = _userProfile!.copyWith(clearPhotoUrl: true);
      }
      return null;
    } catch (e) {
      debugPrint('[AppState] deleteAvatar failed: $e');
      return 'Không xóa được ảnh, thử lại sau';
    } finally {
      _isUpdatingAvatar = false;
      notifyListeners();
    }
  }

  /// "Tôi đang tới" cho SOS đang active của người khác (luôn gắn đúng `sosId`).
  Future<bool> ackActiveSos({String? sosId}) async {
    final api = _tryGetApi();
    final targetSosId = (sosId ?? _activeSos?.sosId ?? '').trim();
    if (_ackingSosIds.contains(targetSosId) ||
        api == null ||
        targetSosId.isEmpty ||
        _isMySos) {
      return false;
    }
    _ackingSosIds.add(targetSosId);
    try {
      final resp = await api.ackSos(
        targetSosId,
        responderName: _userProfile?.displayName,
      );
      final raw = resp['responders'] as List<dynamic>? ?? const [];
      final parsed = raw
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final entry = _incomingSosEntries[targetSosId];
      if (entry != null) {
        entry.responders = parsed;
      }
      if (_activeSos?.sosId == targetSosId) {
        _sosResponders = parsed;
      }
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('[AppState] ackActiveSos failed: $e');
      return false;
    } finally {
      _ackingSosIds.remove(targetSosId);
    }
  }

  @visibleForTesting
  void simulateSosAck(Map<String, dynamic> data) => _handleSosAckPayload(data);

  void _handleSosAckPayload(Map<String, dynamic> data) {
    final sosId = (data['sosId']?.toString() ?? '').trim();
    if (sosId.isEmpty) return;
    final raw = data['responders'] as List<dynamic>? ?? const [];
    final parsed = raw
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final entry = _incomingSosEntries[sosId];
    if (entry != null) {
      entry.responders = parsed;
    }
    if (_myActiveSos != null && _myActiveSos!.sosId == sosId) {
      _mySosResponders = parsed;
    }
    if (_activeSos != null && _activeSos!.sosId == sosId) {
      _sosResponders = parsed;
      notifyListeners();
    } else if (entry != null || _myActiveSos?.sosId == sosId) {
      notifyListeners();
    }
  }

  void _handleGhostPayload(Map<String, dynamic> data) {
    final uid = data['uid']?.toString() ?? '';
    if (uid.isEmpty) return;
    if (uid == _currentUserUid) {
      _myGhostUntil = DateTime.tryParse('${data['ghostUntil'] ?? ''}');
      notifyListeners();
      return;
    }
    final idx = _familyMembers.indexWhere((m) => m.id == uid);
    if (idx == -1) return;
    final ghost = data['isGhost'] as bool? ?? false;
    _familyMembers[idx] = _familyMembers[idx].copyWith(
      isGhost: ghost,
      ghostUntil: DateTime.tryParse('${data['ghostUntil'] ?? ''}'),
      clearGhost: !ghost,
      isSharing: ghost ? false : _familyMembers[idx].isSharing,
      clearLocation: ghost,
      lastUpdated: ghost ? 'Đang ẩn vị trí' : _familyMembers[idx].lastUpdated,
    );
    notifyListeners();
  }

  bool get isSosActive => _activeSos?.isActive ?? false;
  bool get isMySos => _isMySos;
  bool get isSosDelivered => _isSosDelivered;
  String? get sosError => _sosError;
  LatLng? get focusedLocation => _focusedLocation;
  String? get currentUserUid => _currentUserUid;
  String? get currentUserEmail => _currentUserEmail;
  GeofenceAlertEvent? get lastGeofenceAlert => _lastGeofenceAlert;

  /// Kiểm tra xem một thành viên (con) hiện có đang ở ngoài vùng an toàn hay không.
  bool isMemberOutsideSafeZone(String memberUid) {
    if (memberUid.isEmpty) return false;
    if (_lastGeofenceAlert != null &&
        _lastGeofenceAlert!.isExit &&
        _lastGeofenceAlert!.uid == memberUid) {
      return true;
    }
    final activeZones = _guardianSafeZones
        .where((z) => z.isEnabled && z.targetUid == memberUid)
        .toList();
    if (activeZones.isEmpty) return false;
    return activeZones.any((z) => _parentWatchZoneOutside.contains(z.id));
  }

  /// Trả về sự kiện rời vùng gần nhất của [memberUid] nếu đang hiệu lực.
  GeofenceAlertEvent? activeExitAlertFor(String memberUid) {
    if (_lastGeofenceAlert != null &&
        _lastGeofenceAlert!.isExit &&
        _lastGeofenceAlert!.uid == memberUid) {
      return _lastGeofenceAlert;
    }
    return null;
  }

  /// Ẩn banner cảnh báo rời vùng an toàn hiện tại trên máy phụ huynh.
  void dismissGeofenceAlert() {
    unawaited(RingtoneService().stopSafeZoneAlarm());
    if (_lastGeofenceAlert == null) return;
    _lastGeofenceAlert = null;
    notifyListeners();
  }

  void focusLocation(
    LatLng loc, {
    String? memberId,
    bool isolateMember = false,
  }) {
    _focusedLocation = loc;
    _focusedMemberId = memberId;
    _selectedNavIndex = 2;
    if (isolateMember && memberId != null) {
      _isolatedMapMemberId = memberId;
      if (_activeDirectionRoute?.targetMemberId != memberId) {
        _activeDirectionRoute = null;
      }
    }
    notifyListeners();
  }

  void clearFocusedLocation() {
    _focusedLocation = null;
    _focusedMemberId = null;
  }

  EncryptedSosPayload? get lastEncryptedSos => _lastEncryptedSos;
  List<String> get auditLogs => List.unmodifiable(_auditLogs);
  AuditLogLocationRef? auditLogLocationAt(int index) {
    if (index < 0 || index >= _auditLogLocations.length) return null;
    return _auditLogLocations[index];
  }

  AiRiskAssessment? get currentAiRisk => _currentAiRisk;
  ThreatLevel get currentThreatLevel =>
      _currentAiRisk?.level ?? ThreatLevel.low;
  List<FamilyMemberItem> get familyMembers => List.unmodifiable(
    _familyMembers.where((m) => !isSyntheticMemberUid(m.id, email: m.email)),
  );

  // ---------------------------------------------------------------------
  // Biệt danh / Tên gợi nhớ cho người thân (chỉ lưu cục bộ trên máy của tôi)
  // ---------------------------------------------------------------------

  /// Tiền tố key lưu biệt danh trong SharedPreferences.
  static const String memberNicknameKeyPrefix = 'member_nickname_';

  /// Key đầy đủ tương ứng với một thành viên.
  static String memberNicknameKey(String memberId) =>
      '$memberNicknameKeyPrefix$memberId';

  SharedPreferences? _prefs;
  bool _nicknamesLoaded = false;

  /// Bộ nhớ đệm RAM: memberId -> biệt danh đã lưu.
  /// Được nạp từ SharedPreferences bởi [loadMemberNicknames] và được
  /// [setMemberNickname]/[clearMemberNickname] cập nhật, nhờ đó các thành viên
  /// mới xuất hiện (khi doc invitation được xử lý lại) cũng tự nhận biệt danh.
  final Map<String, String> _nicknameCache = {};

  /// Lấy (hoặc khởi tạo lazy) instance SharedPreferences.
  ///
  /// Bọc try/catch vì plugin có thể chưa sẵn sàng (ví dụ trong unit test
  /// hoặc nền tảng không hỗ trợ) — khi đó biệt danh chỉ tồn tại trong RAM.
  Future<SharedPreferences?> _ensurePrefs() async {
    if (_prefs != null) return _prefs;
    try {
      _prefs = await SharedPreferences.getInstance();
    } catch (e) {
      debugPrint('[AppState] SharedPreferences không khả dụng: $e');
      return null;
    }
    return _prefs;
  }

  /// Nạp toàn bộ biệt danh đã lưu từ local storage (key `member_nickname_*`)
  /// vào bộ nhớ đệm và áp lên danh sách thành viên hiện tại.
  ///
  /// Gọi tự động khi khởi tạo [AppState] (fire-and-forget) và có thể gọi lại.
  Future<void> loadMemberNicknames() async {
    final prefs = await _ensurePrefs();
    if (prefs != null) {
      _nicknameCache.clear();
      for (final key in prefs.getKeys()) {
        if (key.startsWith(memberNicknameKeyPrefix)) {
          final id = key.substring(memberNicknameKeyPrefix.length);
          final value = prefs.getString(key)?.trim() ?? '';
          if (id.isNotEmpty && value.isNotEmpty) {
            _nicknameCache[id] = value;
          }
        }
      }
    }
    _nicknamesLoaded = true;
    _applySavedNicknames();
  }

  /// Áp bộ nhớ đệm biệt danh lên mọi thành viên (chạy đồng bộ, không I/O).
  void _applySavedNicknames() {
    var changed = false;
    for (int i = 0; i < _familyMembers.length; i++) {
      final m = _familyMembers[i];
      final cached = _nicknameCache[m.id];
      if (cached != null && m.nickname != cached) {
        _familyMembers[i] = m.copyWith(nickname: cached);
        changed = true;
      }
    }
    if (changed) {
      notifyListeners();
    }
  }

  /// `true` khi đã nạp xong biệt danh từ local storage.
  bool get memberNicknamesLoaded => _nicknamesLoaded;

  /// Đọc biệt danh đã lưu của một thành viên (null nếu chưa đặt).
  Future<String?> getMemberNickname(String memberId) async {
    final normalizedId = memberId.trim();
    if (normalizedId.isEmpty) return null;
    final cached = _nicknameCache[normalizedId];
    if (cached != null) return cached;
    final prefs = await _ensurePrefs();
    if (prefs == null) return null;
    final saved = prefs.getString(memberNicknameKey(normalizedId));
    final normalized = (saved ?? '').trim();
    return normalized.isEmpty ? null : normalized;
  }

  /// Tìm thành viên theo id trong danh sách hiện tại (bao gồm cả thành viên
  /// đang ở trạng thái synthetic — không qua filter `familyMembers`).
  FamilyMemberItem? findMemberById(String memberId) {
    final normalized = memberId.trim();
    if (normalized.isEmpty) return null;
    for (final m in _familyMembers) {
      if (m.id == normalized) return m;
    }
    return null;
  }

  /// Trả về [member] với biệt danh đã lưu (từ bộ nhớ đệm) được nạp lên.
  /// Dùng ở các luồng tạo/sync thành viên để biệt danh không bị mất khi
  /// tài khoản được khởi tạo lại sau khi app khởi động.
  FamilyMemberItem _withSavedNickname(FamilyMemberItem member) {
    final cached = _nicknameCache[member.id];
    if (cached == null || member.nickname == cached) return member;
    return member.copyWith(nickname: cached);
  }

  /// Đặt (hoặc đổi) biệt danh cho một thành viên.
  ///
  /// - Lưu bền vững vào SharedPreferences với key `member_nickname_<memberId>`.
  /// - Cập nhật [FamilyMemberItem] tương ứng trong danh sách `_familyMembers`.
  /// - Gọi `notifyListeners()` để UI vẽ lại.
  ///
  /// Truyền chuỗi rỗng sẽ tương đương xóa biệt danh (reset về tên gốc).
  Future<void> setMemberNickname(String memberId, String newNickname) async {
    final normalizedId = memberId.trim();
    if (normalizedId.isEmpty) return;

    final trimmed = newNickname.trim();
    if (trimmed.isEmpty) {
      await clearMemberNickname(normalizedId);
      return;
    }

    final prefs = await _ensurePrefs();
    try {
      await prefs?.setString(memberNicknameKey(normalizedId), trimmed);
      _nicknameCache[normalizedId] = trimmed;
    } catch (e) {
      debugPrint('[AppState] Lưu biệt danh thất bại: $e');
      _nicknameCache[normalizedId] = trimmed;
    }

    final index = _familyMembers.indexWhere((m) => m.id == normalizedId);
    if (index != -1) {
      _familyMembers[index] = _familyMembers[index].copyWith(nickname: trimmed);
      final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
      addAuditLog(
        '$hhmm - [BIỆT DANH] Đã đặt biệt danh "$trimmed" cho "${_familyMembers[index].name}" (chỉ hiển thị trên máy này)',
      );
    }
    notifyListeners();
  }

  /// Xóa biệt danh của một thành viên → hiển thị lại tên gốc của tài khoản.
  Future<void> clearMemberNickname(String memberId) async {
    final normalizedId = memberId.trim();
    if (normalizedId.isEmpty) return;

    final prefs = await _ensurePrefs();
    try {
      await prefs?.remove(memberNicknameKey(normalizedId));
      _nicknameCache.remove(normalizedId);
    } catch (e) {
      debugPrint('[AppState] Xóa biệt danh thất bại: $e');
      _nicknameCache.remove(normalizedId);
    }

    final index = _familyMembers.indexWhere((m) => m.id == normalizedId);
    if (index != -1) {
      final old = _familyMembers[index];
      _familyMembers[index] = old.copyWith(clearNickname: true);
      final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
      addAuditLog(
        '$hhmm - [BIỆT DANH] Đã xóa biệt danh của "${old.name}" — hiển thị lại tên gốc',
      );
    }
    notifyListeners();
  }

  Future<void> verifyPeerFingerprint({
    required String peerUid,
    required String fingerprint,
  }) async {
    await _storage.saveVerifiedPeerFingerprint(peerUid, fingerprint);
    final hhmm = DateTime.now().toIso8601String().substring(11, 16);
    addAuditLog('$hhmm - [OOB] Đã xác minh vân tay khóa của peer $peerUid');
  }

  Future<bool> isPeerFingerprintVerified(
    String peerUid,
    String currentFingerprint,
  ) => _storage.isPeerFingerprintVerified(peerUid, currentFingerprint);

  /// Khoá sinh trắc học cho dữ liệu nhạy cảm đang bật hay không.
  bool get sensitiveDataLockEnabled => _sensitiveDataLockEnabled;

  /// Phiên hiện tại đã vượt qua khóa sinh trắc học/PIN (hoặc khóa đang tắt).
  bool get isSensitiveSessionUnlocked =>
      !_sensitiveDataLockEnabled || _biometric.isUnlockedThisSession;

  void _onBiometricStateChanged() {
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  /// Cờ chống chụp màn hình đang bật hay không.
  bool get flagSecureEnabled => _flagSecure.desired;
  bool get flagSecureApplied => _flagSecure.applied;
  FlagSecureAppliedState get flagSecureAppliedState =>
      _flagSecure.appliedState;
  String? get flagSecureError => _flagSecure.error;

  /// Dịch vụ sinh trắc học (được dùng bởi `BiometricGate`).
  BiometricService get biometricService => _biometric;

  /// Báo cáo toàn vẹn thiết bị hiện tại (có thể null nếu chưa kiểm tra).
  TamperReport? get tamperReport => _tamperReport;

  /// Mức pin hiện tại (%) hoặc null nếu không khả dụng.
  int? get batteryLevel => _batteryLevel;

  int? _batteryLevel;
  DateTime? _lastBatteryRefreshAt;

  /// Cập nhật mức pin từ nguồn thiết bị thực tế (nếu có).
  void updateBatteryLevel(int? level) {
    _batteryLevel = level;
    notifyListeners();
  }

  /// Đọc mức pin hiện tại từ Android native và cập nhật state nếu hợp lệ.
  ///
  /// Khi native trả về `null` (ví dụ trong unit test hoặc nền tảng không hỗ trợ),
  /// giữ nguyên `_batteryLevel` hiện có để không ghi đè giá trị đã thiết lập.
  Future<int?> refreshBatteryLevel() async {
    _lastBatteryRefreshAt = DateTime.now();
    final int? level = await _batteryLevelReader();
    if (level == null) return _batteryLevel;
    final int clamped = level.clamp(0, 100);
    if (_batteryLevel != clamped) {
      _batteryLevel = clamped;
      if (!_isDisposed) {
        notifyListeners();
      }
    }
    return _batteryLevel;
  }

  // ---------------------------------------------------------------------
  // Vị trí
  // ---------------------------------------------------------------------

  /// Cập nhật vị trí mới nhất và đánh giá lại các vùng an toàn.
  void updatePosition(Position position) {
    final Position? previousPosition = _lastPosition;
    _lastPosition = position;
    _isMockGps = position.isMocked;
    final LatLng loc = LatLng(position.latitude, position.longitude);
    _currentLocation = loc;
    _fallCrashService.updateLatestSpeedMps(
      position.speed >= 0 ? position.speed : null,
    );

    if (position.isMocked) {
      unawaited(
        _deviceMdm.reportSecurityEvent(
          eventType: 'FAKE_GPS',
          severity: 'HIGH',
          metadata: const <String, dynamic>{'source': 'geolocator_update'},
        ),
      );
    }

    _persistLocal(
      _encryptedLocalDb.saveLocationSnapshot(
        ownerUid: _currentUserUid ?? 'local_guest',
        memberUid: _currentUserUid ?? 'local_guest',
        lat: position.latitude,
        lng: position.longitude,
        battery: _batteryLevel,
      ),
    );

    _evaluateGeofences(loc);
    _evaluateGuardianSafeZones(loc);

    final double? currentSpeedKmh = position.speed >= 0
        ? position.speed * 3.6
        : null;
    final double? prevSpeedKmh =
        previousPosition != null && previousPosition.speed >= 0
        ? previousPosition.speed * 3.6
        : null;

    evaluateRisk(
      speedKmh: currentSpeedKmh,
      previousSpeedKmh: prevSpeedKmh,
      isMockGps: position.isMocked,
    );

    final now = DateTime.now();
    if (_lastBatteryRefreshAt == null ||
        now.difference(_lastBatteryRefreshAt!) >= const Duration(seconds: 30)) {
      unawaited(refreshBatteryLevel());
    }

    if (_isMyLocationSharingEnabled) {
      _publishMyCurrentLocation(position);
    } else if (hasGuardianLock) {
      unawaited(_pauseLocationRespectingGuardians(_currentUserUid ?? ''));
    }
    if (_deadManSwitchService.isArmed && !_hideSosPosition) {
      unawaited(
        _deadManSwitchService.sendEncryptedHeartbeatIfNeeded(
          lat: position.latitude,
          lng: position.longitude,
        ),
      );
    }
    if (isJourneyActive) {
      unawaited(updateJourneyLocation(position));
    }
    notifyListeners();
  }

  // ---------------------------------------------------------------------
  // Chia sẻ hành trình thời gian thực (Realtime Journey Sharing)
  // ---------------------------------------------------------------------

  /// Khởi tạo và kích hoạt phiên chia sẻ hành trình thời gian thực bảo mật.
  Future<JourneySession> startJourney({
    required String destinationName,
    required double destLatitude,
    required double destLongitude,
    DateTime? estimatedArrival,
    String? shareCodeHash,
    DateTime? shareExpiresAt,
  }) async {
    final String journeyId = _uuid.v4();
    final String uid = _currentUserUid ?? 'me';
    final now = DateTime.now();

    final List<JourneyWaypoint> initialWaypoints = [];
    if (_lastPosition != null) {
      initialWaypoints.add(
        JourneyWaypoint(
          latitude: _lastPosition!.latitude,
          longitude: _lastPosition!.longitude,
          speed: _lastPosition!.speed >= 0 ? _lastPosition!.speed * 3.6 : 0.0,
          timestamp: now,
        ),
      );
    } else if (_currentLocation != null) {
      initialWaypoints.add(
        JourneyWaypoint(
          latitude: _currentLocation!.latitude,
          longitude: _currentLocation!.longitude,
          speed: 0.0,
          timestamp: now,
        ),
      );
    }

    final double? currentSpeedKmh =
        _lastPosition != null && _lastPosition!.speed >= 0
        ? _lastPosition!.speed * 3.6
        : null;
    final double? battery = _batteryLevel != null
        ? _batteryLevel! / 100.0
        : null;
    final enabledFences = _geofences.where((f) => f.isEnabled).toList();
    final bool insideSafeZone = enabledFences.any((f) => f.isInside);

    final int interval = _journeyStreamService.calculateAdaptiveInterval(
      currentSpeedKmh: currentSpeedKmh,
      batteryLevel: battery,
      isInsideSafeZone: insideSafeZone,
      threatLevel: currentThreatLevel,
    );

    final LatLng destLatLng = LatLng(destLatitude, destLongitude);
    final DateTime calculatedEta =
        estimatedArrival ??
        (initialWaypoints.isNotEmpty
            ? _journeyStreamService.calculateEta(
                currentPos: initialWaypoints.first.latLng,
                destination: destLatLng,
                currentSpeedKmh: currentSpeedKmh,
                currentTime: now,
              )
            : now.add(const Duration(minutes: 15)));

    final session = JourneySession(
      id: journeyId,
      userId: uid,
      destinationName: destinationName,
      destLatitude: destLatitude,
      destLongitude: destLongitude,
      startTime: now,
      estimatedArrival: calculatedEta,
      status: JourneyStatus.active,
      waypoints: initialWaypoints,
      adaptiveIntervalSeconds: interval,
    );

    final acceptedPeerUids = _familyMembers
        .where(
          (m) => m.status == MemberConnectionStatus.accepted && isUidLike(m.id),
        )
        .map((m) => m.id)
        .toList();

    final String journeySessionKeyId = 'journey_$journeyId';
    late final Uint8List rawJourneyKey;
    Map<String, String>? recipientKeys;
    if (acceptedPeerUids.isNotEmpty) {
      final rng = Random.secure();
      rawJourneyKey = Uint8List.fromList(
        List<int>.generate(32, (_) => rng.nextInt(256)),
      );
      recipientKeys = <String, String>{};
      for (final targetPeerUid in acceptedPeerUids) {
        final peerKey = await resolveSosSessionKey(
          targetUid: targetPeerUid,
          sessionKeyId: journeySessionKeyId,
        );
        final wrapped = await _crypto.encryptMediaBytes(rawJourneyKey, peerKey);
        recipientKeys[targetPeerUid] = base64Encode(wrapped.toTransportBytes());
      }
    } else {
      final rng = Random.secure();
      rawJourneyKey = Uint8List.fromList(
        List<int>.generate(32, (_) => rng.nextInt(256)),
      );
    }

    final journeyKey = SecretKey(rawJourneyKey);
    final encryptedWaypoints = await _journeyStreamService.encryptWaypoints(
      initialWaypoints,
      journeyKey,
    );
    final encryptedDestination = await _journeyStreamService.crypto
        .encryptLocationPayload(
          lat: destLatitude,
          lng: destLongitude,
          key: journeyKey,
          extra: <String, dynamic>{'destinationName': destinationName},
        );
    String? encryptedLatestLocation;
    if (initialWaypoints.isNotEmpty) {
      encryptedLatestLocation = await _journeyStreamService.crypto
          .encryptLocationPayload(
            lat: initialWaypoints.last.latitude,
            lng: initialWaypoints.last.longitude,
            key: journeyKey,
          );
    }

    final api = _tryGetApi();
    if (api != null) {
      try {
        final resp = await api.post('/api/journeys', <String, dynamic>{
          'id': session.id,
          'userId': session.userId,
          'encryptedDestination': encryptedDestination,
          'startTime': session.startTime.toIso8601String(),
          'estimatedArrival': session.estimatedArrival?.toIso8601String(),
          'status': session.status.name,
          'adaptiveIntervalSeconds': session.adaptiveIntervalSeconds,
          'waypointCount': initialWaypoints.length,
          'encryptedWaypoints': base64Encode(
            encryptedWaypoints.toTransportBytes(),
          ),
          'nonce': encryptedWaypoints.nonceBase64,
          'mac': encryptedWaypoints.macBase64,
          'encryptedLatestLocation': ?encryptedLatestLocation,
          'recipientKeys': ?recipientKeys,
          if (shareCodeHash != null && shareCodeHash.isNotEmpty)
            'shareCodeHash': shareCodeHash,
          if (shareExpiresAt != null)
            'expiresAt': shareExpiresAt.toUtc().toIso8601String(),
        });
        // Hạn server trả về là chuẩn (POST đồng bộ expiresAt như PATCH).
        _currentJourneyServerExpiresAt = DateTime.tryParse(
          '${(resp['journey'] as Map?)?['expiresAt'] ?? ''}',
        )?.toLocal();
      } catch (e) {
        debugPrint('[AppState] startJourney backend error: $e');
        rethrow;
      }
    }

    _currentJourney = session;
    _currentJourneyKey = journeyKey;
    final hhmm = now.toIso8601String().substring(11, 16);
    addAuditLog(
      '$hhmm - Bắt đầu chia sẻ hành trình đến "$destinationName" (E2EE)',
      location: initialWaypoints.isNotEmpty
          ? initialWaypoints.last.latLng
          : destLatLng,
    );
    notifyListeners();
    return session;
  }

  /// Lưu mã chia sẻ hành trình 6 số dưới dạng SHA-256 hash & TTL 60 phút lên Backend.
  ///
  /// Tuyệt đối không truyền mã 6 số gốc lên đường truyền/máy chủ.
  Future<TripShare> publishTripShare({
    required TripShare share,
    double? destLatitude,
    double? destLongitude,
    String destinationName = 'Chia sẻ hành trình 60 phút',
  }) async {
    final api = _tryGetApi();
    if (api == null) {
      // Không có backend thì mã khách không tồn tại phía máy chủ: báo lỗi rõ
      // ràng thay vì để UI thông báo chia sẻ thành công.
      throw StateError('Chưa kết nối được máy chủ để chia sẻ hành trình');
    }
    if (_currentJourney != null && isJourneyActive) {
      final journeyId = _currentJourney!.id;
      final resp = await api.patch('/api/journeys/$journeyId', <String, dynamic>{
        'shareCodeHash': share.codeHash,
        'expiresAt': share.expiresAt.toUtc().toIso8601String(),
      });
      // Hạn phía máy chủ là chuẩn cho đếm ngược UI.
      final serverExpiry = DateTime.tryParse(
        '${(resp['journey'] as Map?)?['expiresAt'] ?? ''}',
      );
      return TripShare(
        codeHash: share.codeHash,
        createdAt: share.createdAt,
        expiresAt: serverExpiry?.toLocal() ?? share.expiresAt,
        tripId: journeyId,
      );
    }

    final targetLat = destLatitude ?? _currentLocation?.latitude ?? 21.0285;
    final targetLng = destLongitude ?? _currentLocation?.longitude ?? 105.8542;
    final session = await startJourney(
      destinationName: destinationName,
      destLatitude: targetLat,
      destLongitude: targetLng,
      estimatedArrival: share.expiresAt,
      shareCodeHash: share.codeHash,
      shareExpiresAt: share.expiresAt,
    );
    return TripShare(
      codeHash: share.codeHash,
      createdAt: share.createdAt,
      expiresAt: _currentJourneyServerExpiresAt ?? share.expiresAt,
      tripId: session.id,
    );
  }

  /// Thu hồi riêng quyền guest của mã chia sẻ hiện tại.
  ///
  /// Chỉ gỡ shareCodeHash phía backend; hành trình gia đình vẫn tiếp tục,
  /// không hủy/kết thúc hành trình ngoài ý muốn.
  Future<void> revokeTripShare({String? journeyId, String? codeHash}) async {
    final api = _tryGetApi();
    // Không fallback _currentJourney: thiếu định danh phiên thì dừng, tránh
    // thu hồi nhầm hành trình khác khi currentJourney đã đổi.
    if (api == null || journeyId == null || codeHash == null) {
      throw StateError('Thiếu định danh phiên chia sẻ để thu hồi');
    }
    final targetJourneyId = journeyId;
    // Thu hồi đúng phiên đang hiển thị: backend đối chiếu expectedShareCodeHash,
    // mã đã rotate thì 409 thay vì thu hồi nhầm mã mới.
    await api.patch('/api/journeys/$targetJourneyId', <String, dynamic>{
      'shareCodeHash': null,
      'expectedShareCodeHash': codeHash,
    });
  }

  /// Kiểm tra/truy hồi kết quả publish khi mất phản hồi: tra cứu theo codeHash
  /// và xác nhận đúng hành trình + hạn phía server. Không tạo mã mới.
  Future<TripShareVerifyResult> verifyTripSharePublished(
    TripShare share,
  ) async {
    final api = _tryGetApi();
    // Không có API/chưa xác định danh tính = chưa thể xác minh, không phải
    // bằng chứng mã không tồn tại.
    if (api == null || _currentUserUid == null) {
      return const TripShareVerifyResult.unknown();
    }
    final Map<String, dynamic> resp;
    try {
      resp = await api.get('/api/journeys/by-code/${share.codeHash}');
    } on BackendApiException catch (e) {
      // Chỉ mã nghiệp vụ riêng của by-code mới là bằng chứng không tồn tại.
      // 404 NOT_FOUND chung (không phân biệt endpoint) và 410
      // REMOVED_FAMILY_MODEL đều là unknown.
      if ((e.statusCode == 404 && e.code == 'SHARE_CODE_NOT_FOUND') ||
          (e.statusCode == 410 &&
              (e.code == 'SHARE_CODE_EXPIRED' ||
                  e.code == 'SHARE_JOURNEY_ENDED'))) {
        return const TripShareVerifyResult.notFound();
      }
      return const TripShareVerifyResult.unknown();
    } catch (_) {
      return const TripShareVerifyResult.unknown();
    }
    final journey = resp['journey'] as Map?;
    if (journey == null) return const TripShareVerifyResult.unknown();
    // Verified chỉ khi response chứng minh đúng phiên: journeyId hợp lệ,
    // đúng hash + owner (+ tripId nếu đã biết), đang active và hạn phía
    // server parse được, còn ở tương lai. Thiếu/sai bất kỳ bằng chứng nào
    // đều là UNKNOWN, không tự tạo mã mới.
    final serverExpiry = DateTime.tryParse('${journey['expiresAt'] ?? ''}');
    if ('${journey['journeyId'] ?? ''}'.trim().isEmpty ||
        '${journey['shareCodeHash'] ?? ''}' != share.codeHash ||
        '${journey['userId'] ?? ''}' != _currentUserUid ||
        (share.tripId != null && '${journey['journeyId']}' != share.tripId) ||
        '${journey['status'] ?? ''}' != 'active' ||
        serverExpiry == null ||
        !serverExpiry.isAfter(DateTime.now())) {
      return const TripShareVerifyResult.unknown();
    }
    return TripShareVerifyResult.verified(TripShare(
      codeHash: share.codeHash,
      createdAt: share.createdAt,
      expiresAt: serverExpiry.toLocal(),
      tripId: '${journey['journeyId']}',
    ));
  }

  /// Tạo liên kết Web Guest Live-Tracking E2EE (`<WEB_PORTAL_URL>/track/<code>#key=<base64url>`).
  /// Khóa giải mã 256-bit nằm ở URL fragment `#key` nên trình duyệt không gửi lên Backend.
  Future<String?> buildCurrentJourneyGuestShareLink(
    String shareCode, {
    String? webPortalBaseUrl,
  }) async {
    final key = _currentJourneyKey;
    if (key == null) return null;
    final linkService = JourneyShareLinkService(
      webPortalBaseUrl: webPortalBaseUrl,
    );
    return linkService.buildGuestShareUrlFromSecretKey(
      shareCode: shareCode,
      journeyKey: key,
    );
  }

  /// Tra cứu hành trình được chia sẻ bằng mã 6 số (chỉ gửi SHA-256 codeHash lên Backend).
  Future<JourneySession?> lookupSharedJourneyByCode(String code) async {
    final cleanCode = code.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(cleanCode)) return null;
    final api = _tryGetApi();
    if (api == null) return null;
    final codeHash = await TripShareService(cryptoService: _crypto)
        .hashTripCode(cleanCode);
    final resp = await api.get('/api/journeys/by-code/$codeHash');
    final raw = resp['journey'];
    if (raw is! Map) return null;
    final decoded = await _decodeRemoteJourney(Map<String, dynamic>.from(raw));
    if (decoded == null) return null;
    _upsertCircleJourney(decoded);
    final focusPoint = decoded.currentLatLng ?? decoded.destinationLatLng;
    if (focusPoint.latitude != 0 || focusPoint.longitude != 0) {
      setSelectedNavIndex(2);
      focusLocation(focusPoint, memberId: decoded.userId);
    }
    notifyListeners();
    return decoded;
  }

  Future<void> syncCircleJourneys() async {
    final api = _tryGetApi();
    if (api == null || _currentUserUid == null) return;
    try {
      final resp = await api.get('/api/journeys');
      final raw = resp['journeys'] as List<dynamic>? ?? const <dynamic>[];
      final decodedList = <JourneySession>[];
      for (final item in raw) {
        if (item is! Map) continue;
        final map = Map<String, dynamic>.from(item);
        final ownerUid = (map['userId'] ?? '').toString().trim();
        if (ownerUid.isEmpty || ownerUid == _currentUserUid) continue;
        final decoded = await _decodeRemoteJourney(map);
        if (decoded != null) {
          decodedList.add(decoded);
        }
      }
      _circleJourneys
        ..clear()
        ..addAll(decodedList);
      notifyListeners();
    } catch (e) {
      debugPrint('[AppState] syncCircleJourneys skipped: $e');
    }
  }

  void _upsertCircleJourney(JourneySession decoded) {
    final idx = _circleJourneys.indexWhere((j) => j.id == decoded.id);
    if (decoded.isTerminal) {
      if (idx != -1) {
        _circleJourneys.removeAt(idx);
      }
      return;
    }
    if (idx == -1) {
      _circleJourneys.insert(0, decoded);
    } else {
      _circleJourneys[idx] = decoded;
    }
  }

  Future<void> _handleRemoteJourneyPayload(Map<String, dynamic> data) async {
    final ownerUid = (data['userId'] ?? '').toString().trim();
    if (ownerUid.isEmpty || ownerUid == _currentUserUid) return;
    final prevStatus = _circleJourneys
        .where(
          (j) => j.id == (data['id'] ?? data['journeyId'] ?? '').toString(),
        )
        .map((j) => j.status)
        .firstOrNull;
    final decoded = await _decodeRemoteJourney(data);
    if (decoded == null) return;
    _upsertCircleJourney(decoded);
    if (decoded.status == JourneyStatus.deviated &&
        prevStatus != JourneyStatus.deviated) {
      final member = findMemberById(ownerUid);
      final who = member?.displayName ?? 'Người thân';
      final hhmm = DateTime.now().toIso8601String().substring(11, 16);
      addAuditLog(
        '$hhmm - [CẢNH BÁO HÀNH TRÌNH] $who có dấu hiệu đi lệch tuyến đường (${decoded.destinationName})',
        location: decoded.currentLatLng ?? decoded.destinationLatLng,
        memberId: ownerUid,
      );
    }
    notifyListeners();
  }

  Future<JourneySession?> _decodeRemoteJourney(
    Map<String, dynamic> data,
  ) async {
    final journeyId = (data['id'] ?? data['journeyId'] ?? '').toString().trim();
    final ownerUid = (data['userId'] ?? '').toString().trim();
    if (journeyId.isEmpty || ownerUid.isEmpty) return null;

    Map<String, dynamic>? recipientKeysMap;
    final rawRecipientKeys = data['recipientKeys'];
    if (rawRecipientKeys is Map) {
      recipientKeysMap = Map<String, dynamic>.from(rawRecipientKeys);
    } else if (rawRecipientKeys is String && rawRecipientKeys.isNotEmpty) {
      try {
        final decodedMap = jsonDecode(rawRecipientKeys);
        if (decodedMap is Map) {
          recipientKeysMap = Map<String, dynamic>.from(decodedMap);
        }
      } catch (e) {
        debugPrint(
          '[AppState] _decodeRemoteJourney($journeyId) invalid recipientKeys JSON: $e',
        );
      }
    }
    final sessionKeyId = 'journey_$journeyId';
    SecretKey? journeyKey;
    try {
      final keyBytes = await resolveSosSessionKey(
        targetUid: ownerUid,
        sessionKeyId: sessionKeyId,
        recipientKeys: recipientKeysMap,
      );
      journeyKey = SecretKey(keyBytes);
    } catch (e) {
      debugPrint(
        '[AppState] _decodeRemoteJourney($journeyId) key unwrap failed: $e',
      );
      journeyKey = null;
    }

    double? destLat = (data['destLatitude'] as num?)?.toDouble();
    double? destLng = (data['destLongitude'] as num?)?.toDouble();
    final member = findMemberById(ownerUid);
    String destName = (data['destinationName'] as String?)?.trim() ?? '';

    final encDest = data['encryptedDestination'] as String?;
    if (encDest != null && encDest.isNotEmpty) {
      if (journeyKey == null) {
        debugPrint(
          '[AppState] _decodeRemoteJourney($journeyId) missing key for encryptedDestination',
        );
        if (destLat == null || destLng == null) return null;
      } else {
        try {
          final destPayload = await _journeyStreamService.crypto
              .decryptLocationPayload(
                encryptedBase64: encDest,
                key: journeyKey,
              );
          final decLat = (destPayload['lat'] as num?)?.toDouble();
          final decLng = (destPayload['lng'] as num?)?.toDouble();
          if (decLat != null && decLng != null) {
            destLat = decLat;
            destLng = decLng;
          }
          final decryptedName = (destPayload['destinationName'] as String?)
              ?.trim();
          if (decryptedName != null && decryptedName.isNotEmpty) {
            destName = decryptedName;
          }
        } catch (e) {
          debugPrint(
            '[AppState] _decodeRemoteJourney($journeyId) AEAD destination decrypt failed: $e',
          );
          if (destLat == null || destLng == null) return null;
        }
      }
    }
    if (destLat == null || destLng == null) {
      return null;
    }
    if (destName.isEmpty) {
      destName = 'Hành trình của ${member?.displayName ?? 'người thân'}';
    }

    List<JourneyWaypoint> waypoints = const <JourneyWaypoint>[];
    final encWaypointsB64 = data['encryptedWaypoints'] as String?;
    if (encWaypointsB64 != null &&
        encWaypointsB64.isNotEmpty &&
        journeyKey != null) {
      try {
        final wire = EncryptedPayload.fromTransportBytes(
          base64Decode(encWaypointsB64),
        );
        waypoints = await _journeyStreamService.decryptWaypoints(
          wire,
          journeyKey,
        );
      } catch (e) {
        debugPrint(
          '[AppState] _decodeRemoteJourney($journeyId) waypoint decrypt skipped: $e',
        );
      }
    }

    final encLatest = data['encryptedLatestLocation'] as String?;
    if (waypoints.isEmpty &&
        encLatest != null &&
        encLatest.isNotEmpty &&
        journeyKey != null) {
      try {
        final latest = await _journeyStreamService.crypto
            .decryptLocationPayload(
              encryptedBase64: encLatest,
              key: journeyKey,
            );
        final lat = (latest['lat'] as num?)?.toDouble();
        final lng = (latest['lng'] as num?)?.toDouble();
        if (lat != null && lng != null) {
          waypoints = <JourneyWaypoint>[
            JourneyWaypoint(
              latitude: lat,
              longitude: lng,
              timestamp: DateTime.now(),
            ),
          ];
        }
      } catch (e) {
        debugPrint(
          '[AppState] _decodeRemoteJourney($journeyId) latest location decrypt skipped: $e',
        );
      }
    }

    final rawStart = data['startTime'] ?? data['createdAt'];
    final startTime = rawStart is String
        ? (DateTime.tryParse(rawStart) ?? DateTime.now())
        : DateTime.now();
    final rawEta = data['estimatedArrival'];
    final eta = rawEta is String ? DateTime.tryParse(rawEta) : null;
    final rawStatus = (data['status'] ?? 'active').toString().toLowerCase();
    final status = JourneyStatus.values.firstWhere(
      (s) => s.name.toLowerCase() == rawStatus,
      orElse: () => JourneyStatus.active,
    );

    return JourneySession(
      id: journeyId,
      userId: ownerUid,
      destinationName: destName,
      destLatitude: destLat,
      destLongitude: destLng,
      startTime: startTime,
      estimatedArrival: eta,
      status: status,
      waypoints: waypoints,
      adaptiveIntervalSeconds:
          (data['adaptiveIntervalSeconds'] as num?)?.toInt() ?? 30,
    );
  }

  /// Cập nhật tọa độ di chuyển trong hành trình đang hoạt động.
  Future<void> updateJourneyLocation(Position position) async {
    if (!isJourneyActive || _currentJourney == null) return;

    final now = DateTime.now();
    final double speedKmh = position.speed >= 0 ? position.speed * 3.6 : 0.0;
    final newWaypoint = JourneyWaypoint(
      latitude: position.latitude,
      longitude: position.longitude,
      speed: speedKmh,
      timestamp: now,
    );

    final updatedWaypoints = List<JourneyWaypoint>.from(
      _currentJourney!.waypoints,
    )..add(newWaypoint);

    final double? battery = _batteryLevel != null
        ? _batteryLevel! / 100.0
        : null;
    final enabledFences = _geofences.where((f) => f.isEnabled).toList();
    final bool insideSafeZone = enabledFences.any((f) => f.isInside);

    final int newInterval = _journeyStreamService.calculateAdaptiveInterval(
      currentSpeedKmh: speedKmh,
      batteryLevel: battery,
      isInsideSafeZone: insideSafeZone,
      threatLevel: currentThreatLevel,
    );

    final LatLng currentLatLng = LatLng(position.latitude, position.longitude);
    final LatLng destLatLng = LatLng(
      _currentJourney!.destLatitude,
      _currentJourney!.destLongitude,
    );
    final double distanceToDest = GeofenceService.distanceBetween(
      currentLatLng,
      destLatLng,
    );

    if (distanceToDest <= 30.0) {
      await completeJourney();
      return;
    }

    JourneyStatus newStatus = _currentJourney!.status;
    bool newlyDeviated = false;
    if (updatedWaypoints.length >= 2) {
      final bool deviated = _journeyStreamService.isDeviated(
        currentPos: currentLatLng,
        startPos: LatLng(
          _currentJourney!.waypoints.first.latitude,
          _currentJourney!.waypoints.first.longitude,
        ),
        destPos: destLatLng,
        thresholdMeters: 300.0,
      );

      if (deviated && newStatus != JourneyStatus.deviated) {
        newStatus = JourneyStatus.deviated;
        newlyDeviated = true;
      } else if (!deviated && newStatus == JourneyStatus.deviated) {
        newStatus = JourneyStatus.active;
      }
    }

    final newEta = _journeyStreamService.calculateEta(
      currentPos: currentLatLng,
      destination: destLatLng,
      currentSpeedKmh: speedKmh,
      recentWaypoints: updatedWaypoints,
      currentTime: now,
    );

    final updatedJourney = _currentJourney!.copyWith(
      waypoints: updatedWaypoints,
      adaptiveIntervalSeconds: newInterval,
      status: newStatus,
      estimatedArrival: newEta,
    );

    final journeyKey =
        _currentJourneyKey ??
        SecretKey(
          await resolveSosSessionKey(
            sessionKeyId: 'journey_${updatedJourney.id}',
          ),
        );
    final encryptedWaypoints = await _journeyStreamService.encryptWaypoints(
      updatedWaypoints,
      journeyKey,
    );
    final encryptedLatestLocation = await _journeyStreamService.crypto
        .encryptLocationPayload(
          lat: position.latitude,
          lng: position.longitude,
          key: journeyKey,
        );

    final api = _tryGetApi();
    if (api != null) {
      try {
        await api.patch('/api/journeys/${updatedJourney.id}', <String, dynamic>{
          'status': updatedJourney.status.name,
          'adaptiveIntervalSeconds': updatedJourney.adaptiveIntervalSeconds,
          'estimatedArrival': updatedJourney.estimatedArrival
              ?.toIso8601String(),
          'latestSpeed': speedKmh,
          'waypointCount': updatedWaypoints.length,
          'encryptedWaypoints': base64Encode(
            encryptedWaypoints.toTransportBytes(),
          ),
          'nonce': encryptedWaypoints.nonceBase64,
          'mac': encryptedWaypoints.macBase64,
          'encryptedLatestLocation': encryptedLatestLocation,
        });
      } catch (e) {
        debugPrint('[AppState] updateJourneyLocation backend error: $e');
        rethrow;
      }
    }

    _currentJourneyKey = journeyKey;
    _currentJourney = updatedJourney;
    if (newlyDeviated) {
      final hhmm = now.toIso8601String().substring(11, 16);
      addAuditLog(
        '$hhmm - [CẢNH BÁO HÀNH TRÌNH] Phát hiện lệch hướng di chuyển',
        location: currentLatLng,
      );
    }
    notifyListeners();
  }

  /// Đánh dấu hoàn thành hành trình an toàn khi đã đến đích.
  Future<void> completeJourney() async {
    if (_currentJourney == null) return;
    final current = _currentJourney!;
    final destName = current.destinationName;
    final hhmm = DateTime.now().toIso8601String().substring(11, 16);

    final api = _tryGetApi();
    if (api != null) {
      try {
        await api.patch('/api/journeys/${current.id}', <String, dynamic>{
          'status': JourneyStatus.completed.name,
        });
      } catch (e) {
        debugPrint('[AppState] completeJourney backend error: $e');
        rethrow;
      }
    }

    _currentJourney = current.copyWith(status: JourneyStatus.completed);
    addAuditLog('$hhmm - Hành trình đến "$destName" đã hoàn thành an toàn');
    notifyListeners();
  }

  /// Hủy chia sẻ hành trình (người dùng chủ động hủy).
  Future<void> cancelJourney({String? reason}) async {
    if (_currentJourney == null) return;
    final current = _currentJourney!;
    final destName = current.destinationName;
    final hhmm = DateTime.now().toIso8601String().substring(11, 16);

    final api = _tryGetApi();
    if (api != null) {
      try {
        final updateData = <String, dynamic>{
          'status': JourneyStatus.cancelled.name,
          if (reason != null && reason.isNotEmpty) 'cancelReason': reason,
        };
        await api.patch('/api/journeys/${current.id}', updateData);
      } catch (e) {
        debugPrint('[AppState] cancelJourney backend error: $e');
        rethrow;
      }
    }

    _currentJourney = current.copyWith(status: JourneyStatus.cancelled);
    final reasonSuffix = (reason != null && reason.isNotEmpty)
        ? ' ($reason)'
        : '';
    addAuditLog(
      '$hhmm - Đã hủy chia sẻ hành trình đến "$destName"$reasonSuffix',
    );
    notifyListeners();
  }

  /// Đặt lại trạng thái hành trình về null.
  void resetJourney() {
    _currentJourney = null;
    _currentJourneyKey = null;
    notifyListeners();
  }

  /// Đánh giá nguy cơ khẩn cấp thông minh dựa trên mô hình Heuristic đa yếu tố và NLP tiếng Việt.
  AiRiskAssessment evaluateRisk({
    double? speedKmh,
    double? previousSpeedKmh,
    double? batteryLevel,
    bool? isMockGps,
    bool? isOutsideSafeZone,
    DateTime? timestamp,
    String? messageText,
  }) {
    final previousLevel = _currentAiRisk?.level ?? ThreatLevel.low;
    final now = timestamp ?? DateTime.now();
    final currentSpeed =
        speedKmh ??
        (_lastPosition != null && _lastPosition!.speed >= 0
            ? _lastPosition!.speed * 3.6
            : null);
    final battery =
        batteryLevel ?? (_batteryLevel != null ? _batteryLevel! / 100.0 : null);
    final mock = isMockGps ?? _isMockGps;

    final enabledFences = _geofences.where((f) => f.isEnabled).toList();
    final outsideSafeZone =
        isOutsideSafeZone ??
        (enabledFences.isNotEmpty && !enabledFences.any((f) => f.isInside));

    final assessment = _aiRiskService.evaluate(
      speedKmh: currentSpeed,
      previousSpeedKmh: previousSpeedKmh,
      batteryLevel: battery,
      isMockGps: mock,
      isOutsideSafeZone: outsideSafeZone,
      timestamp: now,
      messageText: messageText,
    );

    _currentAiRisk = assessment;

    // Ghi nhận nhật ký kiểm toán khi mức rủi ro thay đổi
    if (assessment.level != previousLevel) {
      final hhmm = now.toIso8601String().substring(11, 16);
      if (assessment.level.isElevatedOrAbove) {
        addAuditLog(
          '$hhmm - [AI RISK] Nguy cơ chuyển sang ${assessment.level.wireName} (${assessment.scorePercentage}%) — ${assessment.recommendation}',
        );
      } else {
        addAuditLog('$hhmm - [AI RISK] Mức độ rủi ro đã hạ về bình thường');
      }
    }

    notifyListeners();
    return assessment;
  }

  void _evaluateGuardianSafeZones(LatLng position) {
    if (routinePaused) return;
    final myUid = _currentUserUid;
    if (myUid == null || myUid.isEmpty) return;
    final targetZones = _guardianSafeZones
        .where((z) => z.targetUid == myUid)
        .toList();
    if (targetZones.isEmpty) return;

    final evaluation = GeofenceService.evaluateGuardianZones(
      currentPos: position,
      zones: targetZones,
      lastAlertByZoneId: _locationShareService.lastSafeZoneAlerts,
      outsideSinceByZoneId: _childOutsideSinceByZone,
    );

    final updatedById = <String, Geofence>{
      for (final z in evaluation.updatedZones) z.id: z,
    };
    _guardianSafeZones = _guardianSafeZones
        .map((z) => updatedById[z.id] ?? z)
        .toList();

    for (final alert in evaluation.alerts) {
      final hhmm = DateTime.now().toIso8601String().substring(11, 16);
      addAuditLog(
        '$hhmm - ⚠️ Rời vùng an toàn "${alert.zone.name}" (cách ${alert.distanceKm.toStringAsFixed(1)} km / ngưỡng ${alert.radiusKm.toStringAsFixed(1)} km)',
        location: position,
      );
      unawaited(_broadcastGuardianSafeZoneExit(alert, position));
    }
  }

  Future<void> _broadcastGuardianSafeZoneExit(
    GuardianZoneAlert alert,
    LatLng loc,
  ) async {
    final uid = _currentUserUid;
    if (uid == null || uid.isEmpty) return;
    final guardianUid = alert.zone.guardianUid;
    try {
      final roomId = (guardianUid != null && guardianUid.isNotEmpty)
          ? getCircleRoomId(peerUid: guardianUid)
          : getCircleRoomId();
      final key = await resolveSosSessionKey(
        targetUid: guardianUid,
        sessionKeyId: roomId,
      );
      await _locationShareService.publishSafeZoneExit(
        uid: uid,
        zoneId: alert.zone.id,
        zoneName: alert.zone.name,
        distanceKm: alert.distanceKm,
        radiusKm: alert.radiusKm,
        lat: loc.latitude,
        lng: loc.longitude,
        key: SecretKey(key),
        senderName: _userProfile?.displayName ?? 'Con',
        senderEmail: _currentUserEmail ?? _userProfile?.email,
        sessionKeyId: roomId,
        cooldownMinutes: alert.zone.cooldownMinutes,
        guardianUid: guardianUid,
        familyId: myFamily?.id,
      );
    } catch (e) {
      debugPrint('[AppState] _broadcastGuardianSafeZoneExit error: $e');
    }
  }

  void _evaluateGeofences(LatLng position) {
    final transitions = GeofenceService.evaluateTransitions(
      currentPos: position,
      fences: _geofences,
    );
    _lastTransitions
      ..clear()
      ..addAll(transitions);

    if (transitions.isNotEmpty) {
      _geofences = GeofenceService.updateFenceStatuses(
        currentPos: position,
        fences: _geofences,
      );
      for (final t in transitions) {
        final String action = t.isEnter ? 'Đã vào vùng' : 'Đã rời vùng';
        final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
        addAuditLog(
          '$hhmm - $action an toàn "${t.fence.name}"',
          location: position,
        );
        _broadcastGeofenceTransition(t, position);
      }
    }
  }

  /// Mã hóa và đăng tải vị trí của mình lên `locations/{uid}` (giới hạn 30s/lần)
  Future<void> _publishMyCurrentLocation(
    Position position, {
    bool force = false,
  }) async {
    final uid = _currentUserUid;
    if (uid == null || uid.isEmpty || routinePaused || !_isMyLocationSharingEnabled) return;

    try {
      final circleRoomId = getCircleRoomId();
      final acceptedPeerUids = _familyMembers
          .where(
            (m) =>
                m.status == MemberConnectionStatus.accepted && isUidLike(m.id),
          )
          .map((m) => m.id)
          .toList();
      final peerUid = acceptedPeerUids.length == 1
          ? acceptedPeerUids.first
          : null;
      late final Uint8List key;
      Map<String, String>? recipientKeys;
      if (acceptedPeerUids.length >= 2) {
        final rng = Random.secure();
        key = Uint8List.fromList(
          List<int>.generate(32, (_) => rng.nextInt(256)),
        );
        recipientKeys = <String, String>{};
        for (final targetUid in acceptedPeerUids) {
          final peerKey = await resolveSosSessionKey(
            targetUid: targetUid,
            sessionKeyId: circleRoomId,
          );
          final wrapped = await _crypto.encryptMediaBytes(key, peerKey);
          recipientKeys[targetUid] = base64Encode(wrapped.toTransportBytes());
        }
      } else {
        key = await resolveSosSessionKey(
          targetUid: peerUid,
          sessionKeyId: circleRoomId,
        );
      }
      await _locationShareService.publishLocation(
        uid: uid,
        lat: position.latitude,
        lng: position.longitude,
        isMocked: position.isMocked,
        battery: _batteryLevel,
        key: SecretKey(key),
        senderEmail: _currentUserEmail ?? _userProfile?.email,
        sessionKeyId: circleRoomId,
        recipientKeys: recipientKeys,
        force: force,
        familyId: myFamily?.id,
        gpsEnabled: true,
        networkStatus: 'online',
        signalStatus: 'ok',
      );
    } catch (e) {
      debugPrint('[AppState] _publishMyCurrentLocation error: $e');
    }
  }

  Future<void> refreshLocationsNow() async {
    await refreshBatteryLevel().timeout(
      const Duration(milliseconds: 300),
      onTimeout: () => _batteryLevel,
    );
    if (_lastPosition != null) {
      await _publishMyCurrentLocation(_lastPosition!, force: true);
    }
    initLocationListeners();
    _initGuardianRealtimeListeners(_tryGetRealtime());
    await syncGuardianSafeZones();
    unawaited(syncCircleJourneys());
  }

  /// Phát cảnh báo Geofence cho các thành viên trong gia đình
  Future<void> _broadcastGeofenceTransition(
    GeofenceTransition transition,
    LatLng loc,
  ) async {
    final uid = _currentUserUid;
    if (uid == null || uid.isEmpty) return;

    if (routinePaused) return;
    // Tài khoản con trong gia đình chỉ dùng vùng an toàn do phụ huynh thiết lập
    // (`_evaluateGuardianSafeZones`, có kiểm soát đúng `maxOutsideMinutes`),
    // tuyệt đối không phát cảnh báo từ vùng mẫu cục bộ (`fence_home`/`fence_work`).
    if (myFamily?.iAmChild == true ||
        transition.fence.id == 'fence_home' ||
        transition.fence.id == 'fence_work') {
      return;
    }

    final eventId =
        'geo_${DateTime.now().millisecondsSinceEpoch}_${_uuid.v4().substring(0, 8)}';
    try {
      final circleRoomId = getCircleRoomId();
      final acceptedPeerUids = _familyMembers
          .where(
            (m) =>
                m.status == MemberConnectionStatus.accepted && isUidLike(m.id),
          )
          .map((m) => m.id)
          .toList();
      final peerUid = acceptedPeerUids.length == 1
          ? acceptedPeerUids.first
          : null;
      late final Uint8List key;
      Map<String, String>? recipientKeys;
      if (acceptedPeerUids.length >= 2) {
        final rng = Random.secure();
        key = Uint8List.fromList(
          List<int>.generate(32, (_) => rng.nextInt(256)),
        );
        recipientKeys = await _buildLocationRecipientKeys(circleRoomId, key);
      } else {
        key = await resolveSosSessionKey(
          targetUid: peerUid,
          sessionKeyId: circleRoomId,
        );
      }
      await _locationShareService.publishGeofenceEvent(
        eventId: eventId,
        uid: uid,
        senderUid: uid,
        senderName: _userProfile?.displayName ?? 'Tôi',
        senderEmail: _currentUserEmail ?? _userProfile?.email,
        fenceName: transition.fence.name,
        action: transition.isEnter ? 'enter' : 'exit',
        lat: loc.latitude,
        lng: loc.longitude,
        key: SecretKey(key),
        sessionKeyId: circleRoomId,
        recipientKeys: recipientKeys,
        guardianUid: myFamily?.parents
            .where((m) => m.uid != uid)
            .firstOrNull
            ?.uid,
        zoneId: transition.fence.id,
        familyId: myFamily?.id,
      );
    } catch (e) {
      debugPrint('[AppState] _broadcastGeofenceTransition error: $e');
    }
  }

  Future<void> _handleLocationPayload(Map<String, dynamic> data) async {
    final docUid = (data['uid'] ?? '').toString().trim();
    if (docUid.isEmpty || docUid == _currentUserUid) return;

    final memberIndex = _familyMembers.indexWhere(
      (m) =>
          m.id == docUid ||
          (m.email != null &&
              m.email == (data['email'] ?? data['senderEmail'])),
    );
    if (memberIndex == -1) {
      _pendingLocationPayloads[docUid] = Map<String, dynamic>.from(data);
      return;
    }

    final bool isGhost = data['isGhost'] as bool? ?? false;
    final bool isSharing =
        data['isSharing'] as bool? ?? (data['encryptedPos'] != null);
    if (isGhost || !isSharing || data['encryptedPos'] == null) {
      _familyMembers[memberIndex] = _familyMembers[memberIndex].copyWith(
        isSharing: false,
        isGhost: isGhost,
        ghostUntil: DateTime.tryParse('${data['ghostUntil'] ?? ''}'),
        clearGhost: !isGhost,
        clearLocation: true,
        lastUpdated: isGhost ? 'Đang ẩn vị trí' : 'Đã tạm dừng chia sẻ',
      );
      notifyListeners();
      return;
    }

    try {
      final senderEmail =
          data['senderEmail'] as String? ?? data['email'] as String?;
      final sessId =
          data['sessionKeyId'] as String? ??
          getCircleRoomId(peerEmail: senderEmail, peerUid: docUid);
      final recipientKeysMap = data['recipientKeys'] is Map
          ? Map<String, dynamic>.from(data['recipientKeys'] as Map)
          : null;
      final previousCachedPubKey = _userPublicKeyCache[docUid];
      DecryptedLocation decrypted;
      try {
        final key = await resolveSosSessionKey(
          targetUid: docUid,
          senderEmail: senderEmail,
          sessionKeyId: sessId,
          recipientKeys: recipientKeysMap,
        );
        decrypted = await _locationShareService.decryptLocationDoc(
          docData: data,
          key: SecretKey(key),
        );
      } on SecretBoxAuthenticationError {
        DecryptedLocation? retried;
        if (previousCachedPubKey != null) {
          final freshKey = await resolveSosSessionKey(
            targetUid: docUid,
            senderEmail: senderEmail,
            sessionKeyId: sessId,
            recipientKeys: recipientKeysMap,
            forceRefreshPeerKey: true,
          );
          final refreshedPubKey = _userPublicKeyCache[docUid];
          if (refreshedPubKey != null &&
              refreshedPubKey != previousCachedPubKey) {
            debugPrint(
              '[AppState] 🔄 Public Key của $docUid đã thay đổi — thử giải mã lại vị trí',
            );
            try {
              retried = await _locationShareService.decryptLocationDoc(
                docData: data,
                key: SecretKey(freshKey),
              );
            } on SecretBoxAuthenticationError {
              retried = null;
            }
          }
        }
        if (retried != null) {
          decrypted = retried;
        } else {
          rethrow;
        }
      }

      final hhmm =
          '${decrypted.timestamp.hour.toString().padLeft(2, '0')}:${decrypted.timestamp.minute.toString().padLeft(2, '0')}';
      if (myFamily?.memberByUid(docUid)?.locationPaused == true ||
          memberIndex >= _familyMembers.length || _familyMembers[memberIndex].id != docUid) {
        return;
      }
      final newPos = LatLng(decrypted.lat, decrypted.lng);
      _familyMembers[memberIndex] = _familyMembers[memberIndex].copyWith(
        isSharing: true,
        clearGhost: true,
        location: newPos,
        isMocked: decrypted.isMocked,
        battery: decrypted.battery,
        lastUpdated: 'Cập nhật $hhmm',
      );
      _persistLocal(
        _encryptedLocalDb.saveLocationSnapshot(
          ownerUid: _currentUserUid ?? 'local_guest',
          memberUid: docUid,
          lat: decrypted.lat,
          lng: decrypted.lng,
          battery: decrypted.battery,
          timestamp: decrypted.timestamp,
        ),
      );
      _evaluateParentWatchSafeZones(
        memberUid: docUid,
        member: _familyMembers[memberIndex],
        position: newPos,
        observedAt: decrypted.timestamp,
      );
      notifyListeners();
    } catch (e) {
      debugPrint('[AppState] Error decrypting location for $docUid: $e');
    }
  }

  /// Lớp bảo vệ thứ 2 phía máy Phụ huynh: tự đánh giá [guardianSafeZones]
  /// mỗi khi nhận tọa độ GPS mới của Con (kể cả khi máy Con chưa kịp gửi `geofence:event`).
  void _evaluateParentWatchSafeZones({
    required String memberUid,
    required FamilyMemberItem member,
    required LatLng position,
    required DateTime observedAt,
  }) {
    final myUid = _currentUserUid;
    final memberZones = _guardianSafeZones
        .where(
          (z) =>
              z.isEnabled &&
              z.targetUid == memberUid &&
              (z.guardianUid == null ||
                  z.guardianUid!.isEmpty ||
                  z.guardianUid == myUid),
        )
        .toList();

    if (memberZones.isEmpty) {
      if (_lastGeofenceAlert?.uid == memberUid) {
        _lastGeofenceAlert = null;
      }
      return;
    }

    final now = DateTime.now();
    bool isInsideAny = false;
    Geofence? breachedZone;
    double breachedDistKm = 0.0;

    for (final z in memberZones) {
      final distMeters = GeofenceService.distanceToFence(position, z);
      final isInside = distMeters <= z.effectiveRadiusMeters;
      if (isInside) {
        isInsideAny = true;
        _parentWatchZoneOutside.remove(z.id);
        _parentWatchOutsideSinceByZone.remove(z.id);
      } else {
        final wasOutside = _parentWatchZoneOutside.contains(z.id);
        final outsideSince = _parentWatchOutsideSinceByZone.putIfAbsent(
          z.id,
          () => now,
        );
        final lastAlert = _parentWatchLastAlertByZone[z.id];
        final cooldown = Duration(
          minutes: z.cooldownMinutes > 0 ? z.cooldownMinutes : 5,
        );
        final cooldownReady =
            lastAlert == null || now.difference(lastAlert) >= cooldown;
        final outsideDurationReady =
            z.maxOutsideMinutes <= 0 ||
            now.difference(outsideSince) >=
                Duration(minutes: z.maxOutsideMinutes);
        _parentWatchZoneOutside.add(z.id);
        if (outsideDurationReady &&
            (z.maxOutsideMinutes > 0 || !wasOutside || cooldownReady) &&
            cooldownReady &&
            breachedZone == null) {
          breachedZone = z;
          breachedDistKm = distMeters / 1000.0;
        }
      }
    }

    if (isInsideAny) {
      for (final z in memberZones) {
        _parentWatchZoneOutside.remove(z.id);
        _parentWatchOutsideSinceByZone.remove(z.id);
      }
      if (_lastGeofenceAlert?.uid == memberUid) {
        _lastGeofenceAlert = null;
        unawaited(RingtoneService().stopSafeZoneAlarm());
      }
      return;
    }

    if (breachedZone != null && member.alertEnabled) {
      _parentWatchLastAlertByZone[breachedZone.id] = now;
      unawaited(RingtoneService().playSafeZoneAlarmBurst());
      final eventId =
          'parent_watch_${memberUid}_${breachedZone.id}_${now.millisecondsSinceEpoch}';
      final alertEvent = GeofenceAlertEvent(
        eventId: eventId,
        uid: memberUid,
        senderName: member.displayName,
        fenceName: breachedZone.name,
        action: 'exit_distance',
        lat: position.latitude,
        lng: position.longitude,
        timestamp: observedAt,
        distanceKm: breachedDistKm,
        radiusKm: breachedZone.effectiveRadiusKm,
        zoneId: breachedZone.id,
      );
      _lastGeofenceAlert = alertEvent;
      final hhmm =
          '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
      addAuditLog(
        '$hhmm - ⚠️ ${member.displayName} đã rời vùng an toàn "${breachedZone.name}" '
        '(cách ${breachedDistKm.toStringAsFixed(1)} km / giới hạn ${breachedZone.effectiveRadiusKm.toStringAsFixed(1)} km)',
        location: position,
        memberId: memberUid,
      );
      unawaited(
        NotificationService.instance.showGeofenceExitNotification(
          id: breachedZone.id.hashCode,
          childName: member.displayName,
          zoneName: breachedZone.name,
          distanceKm: breachedDistKm,
          payload: 'geofence:$memberUid',
        ),
      );
    }
  }

  Future<void> _handleGeofencePayload(
    Map<String, dynamic> data, {
    bool isHistorical = false,
  }) async {
    final senderUid = data['senderUid'] as String? ?? data['uid'] as String?;
    if (senderUid == null || senderUid == _currentUserUid) return;

    try {
      final senderEmail = data['senderEmail'] as String?;
      final sessId =
          data['sessionKeyId'] as String? ??
          getCircleRoomId(peerEmail: senderEmail, peerUid: senderUid);
      final key = await resolveSosSessionKey(
        targetUid: senderUid,
        senderEmail: senderEmail,
        sessionKeyId: sessId,
        recipientKeys: data['recipientKeys'] is Map
            ? Map<String, dynamic>.from(data['recipientKeys'] as Map)
            : null,
      );
      final geoEvent = await _locationShareService.decryptGeofenceDoc(
        docData: data,
        key: SecretKey(key),
      );
      if (geoEvent.isExit &&
          geoEvent.zoneId != null &&
          geoEvent.zoneId!.isNotEmpty) {
        _parentWatchLastAlertByZone[geoEvent.zoneId!] = DateTime.now();
        _parentWatchZoneOutside.add(geoEvent.zoneId!);
      } else if (geoEvent.isEnter &&
          geoEvent.zoneId != null &&
          geoEvent.zoneId!.isNotEmpty) {
        _parentWatchZoneOutside.remove(geoEvent.zoneId!);
      }

      final actionText = geoEvent.isEnter ? 'đã vào' : 'đã rời';
      final distSuffix = geoEvent.distanceKm != null
          ? ' (cách ${geoEvent.distanceKm!.toStringAsFixed(1)} km${geoEvent.radiusKm != null ? ' / giới hạn ${geoEvent.radiusKm!.toStringAsFixed(1)} km' : ''})'
          : '';
      final hhmm =
          '${geoEvent.timestamp.hour.toString().padLeft(2, '0')}:${geoEvent.timestamp.minute.toString().padLeft(2, '0')}';
      addAuditLog(
        '$hhmm - ⚠️ ${geoEvent.senderName} $actionText vùng an toàn "${geoEvent.fenceName}"$distSuffix',
        location: (geoEvent.lat != 0 || geoEvent.lng != 0)
            ? LatLng(geoEvent.lat, geoEvent.lng)
            : null,
        memberId: senderUid,
      );
      final isRecent =
          DateTime.now().difference(geoEvent.timestamp) <=
          const Duration(minutes: 2);
      if (!isHistorical || isRecent) {
        if (geoEvent.isEnter && _lastGeofenceAlert?.uid == senderUid) {
          _lastGeofenceAlert = null;
        } else if (geoEvent.isExit) {
          _lastGeofenceAlert = geoEvent;
        }
      }
      if (geoEvent.isExit && (!isHistorical || isRecent)) {
        final member = findMemberById(senderUid);
        final shouldNotify = member == null || member.alertEnabled;
        if (shouldNotify) {
          unawaited(RingtoneService().playSafeZoneAlarmBurst());
          double distKm = geoEvent.distanceKm ?? 0.0;
          if (distKm <= 0 && geoEvent.zoneId != null) {
            final matched = _guardianSafeZones.where(
              (z) => z.id == geoEvent.zoneId,
            );
            if (matched.isNotEmpty) {
              distKm = GeofenceService.distanceKm(
                LatLng(geoEvent.lat, geoEvent.lng),
                matched.first,
              );
            }
          }
          unawaited(
            NotificationService.instance.showGeofenceExitNotification(
              id: geoEvent.eventId.hashCode,
              eventId: geoEvent.eventId,
              childName: member?.displayName ?? geoEvent.senderName,
              zoneName: geoEvent.fenceName,
              distanceKm: distKm,
              payload: 'geofence:$senderUid',
            ),
          );
        }
      }
      notifyListeners();
    } catch (e) {
      debugPrint('[AppState] Error decrypting geofence event: $e');
    }
  }

  /// Lắng nghe vị trí và cảnh báo Geofence của các thành viên gia đình qua MySQL Backend + Socket.IO
  void initLocationListeners() {
    _locationsSub?.cancel();
    _geofenceEventsSub?.cancel();
    unawaited(refreshBatteryLevel());

    final api = _tryGetApi();
    final realtime = _tryGetRealtime();

    if (api != null) {
      api
          .get('/api/locations')
          .then((resp) async {
            final raw =
                resp['locations'] as List<dynamic>? ?? const <dynamic>[];
            for (final item in raw) {
              if (item is Map) {
                await _handleLocationPayload(Map<String, dynamic>.from(item));
              }
            }
          })
          .catchError((Object e) {
            debugPrint('[AppState] initial locations fetch skipped: $e');
          });

      api
          .get('/api/geofence-events?limit=10')
          .then((resp) async {
            final raw = resp['events'] as List<dynamic>? ?? const <dynamic>[];
            for (final item in raw) {
              if (item is Map) {
                await _handleGeofencePayload(
                  Map<String, dynamic>.from(item),
                  isHistorical: true,
                );
              }
            }
          })
          .catchError((Object e) {
            debugPrint('[AppState] initial geofence_events fetch skipped: $e');
          });
    }

    if (realtime != null) {
      _locationsSub = realtime.events('location:updated').listen((data) {
        _handleLocationPayload(data);
      });
      _geofenceEventsSub = realtime.events('geofence:event').listen((data) {
        _handleGeofencePayload(data);
      });
    }
  }

  /// Khởi tạo dịch vụ chạy nền Foreground Service cho Android
  Future<void> initForegroundTask() async {
    await _foregroundTaskService.init();
    await _foregroundTaskService.syncServiceState(
      isSharingLocation: _isMyLocationSharingEnabled,
      isSosActive: isSosActive,
    );
  }

  /// Nạp lại nhật ký bảo mật & snapshot vị trí từ SQLite mã hóa cục bộ (Data-at-Rest).
  Future<void> loadLocalEncryptedCaches() async {
    final ownerUid = _currentUserUid ?? 'local_guest';
    try {
      final persistedLogs = await _encryptedLocalDb.loadSecurityLogs(
        ownerUid,
        limit: 50,
      );
      if (persistedLogs.isNotEmpty && !_isDisposed) {
        final existing = _auditLogs.toSet();
        for (final entry in persistedLogs) {
          if (!existing.contains(entry) && _auditLogs.length < 50) {
            _auditLogs.add(entry);
            _auditLogLocations.add(null);
            existing.add(entry);
          }
        }
      }
      final snapshots = await _encryptedLocalDb.loadLocationSnapshots(
        ownerUid,
        limit: 50,
      );
      if (snapshots.isNotEmpty && !_isDisposed) {
        for (final snap in snapshots) {
          final memberUid = snap['memberUid']?.toString() ?? '';
          final lat = (snap['lat'] as num?)?.toDouble();
          final lng = (snap['lng'] as num?)?.toDouble();
          if (memberUid.isEmpty || lat == null || lng == null) continue;
          final pos = LatLng(lat, lng);
          if (memberUid == ownerUid && _currentLocation == null) {
            _currentLocation = pos;
          } else {
            final idx = _familyMembers.indexWhere((m) => m.id == memberUid);
            if (idx != -1 && _familyMembers[idx].location == null &&
                _familyMembers[idx].isSharing &&
                myFamily?.memberByUid(memberUid)?.locationPaused != true) {
              _familyMembers[idx] = _familyMembers[idx].copyWith(
                location: pos,
                battery:
                    (snap['battery'] as num?)?.toInt() ??
                    _familyMembers[idx].battery,
              );
            }
          }
        }
      }
      if (!_isDisposed) notifyListeners();
    } catch (_) {
      _markLocalStorageFailure();
    }
  }

  // ---------------------------------------------------------------------
  // Geofence
  // ---------------------------------------------------------------------

  /// Bật/tắt một vùng an toàn.
  void toggleGeofence(String id) {
    _geofences = _geofences.map((f) {
      if (f.id != id) return f;
      return f.copyWith(isEnabled: !f.isEnabled);
    }).toList();
    notifyListeners();
  }

  /// Thêm một vùng an toàn cá nhân mới.
  void addGeofence(Geofence fence) {
    final pos = _currentLocation;
    final isInside =
        pos != null &&
        GeofenceService.distanceToFence(pos, fence) <=
            fence.effectiveRadiusMeters;
    _geofences = <Geofence>[..._geofences, fence.copyWith(isInside: isInside)];
    addAuditLog(
      'Đã thêm vùng an toàn cá nhân "${fence.name}" (bán kính ${fence.effectiveRadiusMeters.round()}m)',
    );
    notifyListeners();
  }

  /// Cập nhật tên, tọa độ, bán kính hoặc loại của một vùng an toàn cá nhân.
  void updateGeofence(Geofence updated) {
    final pos = _currentLocation;
    bool found = false;
    _geofences = _geofences.map((f) {
      if (f.id != updated.id) return f;
      found = true;
      final isInside =
          pos != null &&
          GeofenceService.distanceToFence(pos, updated) <=
              updated.effectiveRadiusMeters;
      return updated.copyWith(isInside: isInside);
    }).toList();
    if (!found) return;
    addAuditLog(
      'Đã cập nhật vùng an toàn cá nhân "${updated.name}" (bán kính ${updated.effectiveRadiusMeters.round()}m)',
    );
    notifyListeners();
  }

  /// Xóa một vùng an toàn cá nhân theo [id].
  void deleteGeofence(String id) {
    Geofence? removed;
    final next = <Geofence>[];
    for (final f in _geofences) {
      if (f.id == id) {
        removed = f;
      } else {
        next.add(f);
      }
    }
    if (removed == null) return;
    _geofences = next;
    addAuditLog('Đã xóa vùng an toàn cá nhân "${removed.name}"');
    notifyListeners();
  }

  // ---------------------------------------------------------------------
  // SOS & VÒNG TRÒN GIA ĐÌNH - THỐNG NHẤT KHÓA MÃ HÓA
  // ---------------------------------------------------------------------

  /// Tính toán định danh phòng vòng tròn gia đình (circleRoomId) thống nhất:
  /// - Nếu có peerUid: sắp xếp UID [myUid, peerUid] -> `circle_uid1___uid2`
  /// - Nếu trong vòng tròn có thành viên có UID: sắp xếp UID các thành viên -> `circle_uid1___uid2...`
  /// - Fallback: sắp xếp Email các thành viên -> `circle_email1___email2...`
  /// - Nếu chỉ có 1 mình (chưa kết nối ai): trả về `circle_unpaired` (Fail-Closed, không dùng khóa demo cố định).
  String getCircleRoomId({String? peerEmail, String? peerUid}) {
    final normalizedPeerUid =
        (peerUid != null &&
            peerUid.trim().isNotEmpty &&
            isUidLike(peerUid) &&
            !isSyntheticMemberUid(peerUid, email: peerEmail))
        ? peerUid.trim()
        : null;

    final hasPeer =
        (normalizedPeerUid != null && normalizedPeerUid.isNotEmpty) ||
        (peerEmail != null && peerEmail.isNotEmpty) ||
        _familyMembers.any((m) => isUidLike(m.id) && m.id != _currentUserUid);

    if (!hasPeer) {
      return 'circle_unpaired';
    }

    // 1. Ưu tiên cặp UID nếu có peerUid trực tiếp
    if (normalizedPeerUid != null &&
        _currentUserUid != null &&
        _currentUserUid!.isNotEmpty &&
        isUidLike(_currentUserUid)) {
      final uids = [
        _currentUserUid!.toLowerCase(),
        normalizedPeerUid.toLowerCase(),
      ]..sort();
      return 'circle_${uids[0]}___${uids[1]}';
    }

    // 2. Gom UID của toàn bộ các thành viên trong vòng tròn
    final memberUids = <String>{};
    if (_currentUserUid != null &&
        _currentUserUid!.isNotEmpty &&
        isUidLike(_currentUserUid)) {
      memberUids.add(_currentUserUid!.toLowerCase());
    }
    for (final m in _familyMembers) {
      if (isUidLike(m.id)) {
        memberUids.add(m.id.toLowerCase());
      }
    }
    if (memberUids.length >= 2) {
      final sortedUids = memberUids.toList()..sort();
      return 'circle_${sortedUids.join('___')}';
    }

    // 3. Fallback theo Email
    final emails = <String>{};
    final myEmail = _currentUserEmail ?? _userProfile?.email;
    if (myEmail != null && myEmail.trim().isNotEmpty) {
      emails.add(myEmail.trim().toLowerCase());
    }
    if (peerEmail != null && peerEmail.trim().isNotEmpty) {
      emails.add(peerEmail.trim().toLowerCase());
    }
    for (final m in _familyMembers) {
      if (m.email != null && m.email!.trim().isNotEmpty) {
        emails.add(m.email!.trim().toLowerCase());
      }
    }
    if (emails.length >= 2) {
      final sortedEmails = emails.toList()..sort();
      final sanitized = sortedEmails
          .map((e) => e.replaceAll(RegExp(r'[^a-z0-9]'), '_'))
          .join('___');
      return 'circle_$sanitized';
    }

    return 'circle_unpaired';
  }

  /// Thỏa thuận hoặc dẫn xuất khóa phiên 32-byte dùng cho SOS, Vị trí và Geofence.
  /// Thỏa thuận hoặc dẫn xuất khóa phiên 32-byte dùng cho SOS, Vị trí và Geofence kèm phân loại bảo mật.
  Future<ResolvedSessionKey> resolveSosSessionKeyWithMode({
    String? targetUid,
    String? targetEmail,
    String? senderEmail,
    String? sessionKeyId,
    Map<String, dynamic>? recipientKeys,
    bool forceRefreshPeerKey = false,
  }) async {
    if (recipientKeys != null &&
        _currentUserUid != null &&
        _currentUserUid!.isNotEmpty) {
      final wrapped = recipientKeys[_currentUserUid];
      if (wrapped is String && wrapped.isNotEmpty) {
        final pairwise = await resolveSosSessionKeyWithMode(
          targetUid: targetUid,
          targetEmail: targetEmail,
          senderEmail: senderEmail,
          sessionKeyId: sessionKeyId,
          forceRefreshPeerKey: forceRefreshPeerKey,
        );
        final unwrappedKey = await _crypto.decryptMediaBytes(
          EncryptedPayload.fromTransportBytes(base64Decode(wrapped)),
          pairwise.keyBytes,
        );
        return ResolvedSessionKey(keyBytes: unwrappedKey, mode: pairwise.mode);
      }
    }

    String? peerUid =
        (targetUid != null &&
            targetUid.trim().isNotEmpty &&
            isUidLike(targetUid) &&
            !isSyntheticMemberUid(targetUid, email: targetEmail ?? senderEmail))
        ? targetUid.trim()
        : null;
    if (peerUid == null || peerUid.isEmpty) {
      for (final m in _familyMembers) {
        if (m.status == MemberConnectionStatus.accepted && isUidLike(m.id)) {
          peerUid = m.id;
          break;
        }
      }
    }

    final api = _tryGetApi();
    if (peerUid != null &&
        peerUid.isNotEmpty &&
        _currentUserUid != null &&
        _currentUserUid!.isNotEmpty) {
      try {
        String? peerPubKeyB64 = forceRefreshPeerKey
            ? null
            : _userPublicKeyCache[peerUid];
        if ((peerPubKeyB64 == null || peerPubKeyB64.isEmpty) && api != null) {
          final resp = await api.get('/api/users/$peerUid');
          final userData = resp['user'] as Map<String, dynamic>?;
          peerPubKeyB64 = (userData?['publicKey'] as String?)?.trim();
          if (peerPubKeyB64 != null && peerPubKeyB64.isNotEmpty) {
            final previous = _userPublicKeyCache[peerUid];
            _userPublicKeyCache[peerUid] = peerPubKeyB64;
            if (previous != null && previous != peerPubKeyB64) {
              _invalidateChatCachesForPeer(peerUid);
            }
          }
        }
        if (peerPubKeyB64 != null && peerPubKeyB64.isNotEmpty) {
          final storage = _storage;
          final myPrivB64 = await storage.getUserPrivateKey(_currentUserUid!);
          final myPubB64 =
              _userProfile?.publicKeyB64 ??
              await storage.getUserPublicKey(_currentUserUid!);
          if (myPrivB64 != null && myPubB64 != null) {
            final myKeyPair = await _crypto.importKeyPair(
              privateKeyB64: myPrivB64,
              publicKeyB64: myPubB64,
            );
            final e2eeKey = await _crypto.deriveChatKeyForPeer(
              myKeyPair: myKeyPair,
              theirPublicKeyB64: peerPubKeyB64,
            );
            debugPrint(
              '[AppState] ✅ SOS/Vị trí sử dụng khóa E2EE ECDH X25519 với peer: $peerUid',
            );
            return ResolvedSessionKey(
              keyBytes: e2eeKey,
              mode: SessionKeyMode.e2eeX25519,
            );
          }
        }
      } catch (e) {
        debugPrint('[AppState] Lỗi thỏa thuận ECDH X25519 cho SOS/Vị trí: $e');
      }
    }

    // Fail-Closed: tuyệt đối không hạ cấp sang deriveRoomKey hay khóa demo cố định.
    throw MissingPeerPublicKeyException(
      peerUid: peerUid,
      message:
          'Chưa đồng bộ được khóa bảo mật E2EE X25519 của thành viên${peerUid != null ? " ($peerUid)" : ""}. Vui lòng đồng bộ lại khóa trước khi gửi dữ liệu.',
    );
  }

  /// Thỏa thuận hoặc dẫn xuất khóa phiên 32-byte dùng cho SOS, Vị trí và Geofence.
  /// Thống nhất cùng một khóa đối xứng cho cả gửi và nhận:
  /// - Nếu cả hai đều có Public Key X25519: Thỏa thuận E2EE ECDH X25519 với khóa bí mật trong Keystore.
  /// - Nếu thiếu khóa công khai peer: Ném `MissingPeerPublicKeyException` (Fail-Closed, tuyệt đối không hạ cấp khóa yếu).
  Future<Uint8List> resolveSosSessionKey({
    String? targetUid,
    String? targetEmail,
    String? senderEmail,
    String? sessionKeyId,
    Map<String, dynamic>? recipientKeys,
    bool forceRefreshPeerKey = false,
  }) async {
    final resolved = await resolveSosSessionKeyWithMode(
      targetUid: targetUid,
      targetEmail: targetEmail,
      senderEmail: senderEmail,
      sessionKeyId: sessionKeyId,
      recipientKeys: recipientKeys,
      forceRefreshPeerKey: forceRefreshPeerKey,
    );
    return resolved.keyBytes;
  }

  void invalidateChatKeyCache(String chatId) {
    _chatKeyCache.removeWhere(
      (k, _) => k == chatId || k.startsWith('$chatId|'),
    );
    _chatKeyModeCache.removeWhere(
      (k, _) => k == chatId || k.startsWith('$chatId|'),
    );
  }

  void _invalidateChatCachesForPeer(String peerUid) {
    if (peerUid.isEmpty) return;
    _chatKeyCache.removeWhere((chatId, _) => chatId.contains(peerUid));
    _chatKeyModeCache.removeWhere((chatId, _) => chatId.contains(peerUid));
  }

  /// Dẫn xuất khóa E2EE ECDH X25519 hoặc khóa phòng dự phòng kèm phân loại bảo mật.
  Future<ResolvedSessionKey> resolveChatKeyForPeerWithMode({
    required String peerUid,
    required String chatId,
  }) async {
    // Khóa pairwise khác nhau theo từng người gửi trong cùng nhóm gia đình,
    // nên cache phải theo cặp (chatId, peerUid).
    final cacheKey = '$chatId|$peerUid';
    if (_chatKeyCache.containsKey(cacheKey)) {
      final cached = _chatKeyCache[cacheKey]!;
      final mode =
          _chatKeyModeCache[cacheKey] ?? SessionKeyMode.fallbackDerived;
      return ResolvedSessionKey(keyBytes: cached, mode: mode);
    }
    final api = _tryGetApi();
    if (isUidLike(peerUid) &&
        !isSyntheticMemberUid(peerUid) &&
        _currentUserUid != null &&
        _currentUserUid!.isNotEmpty &&
        api != null) {
      try {
        final resp = await api
            .get('/api/users/$peerUid')
            .timeout(const Duration(seconds: 2));
        final userData = resp['user'] as Map<String, dynamic>?;
        final peerPubKeyB64 = (userData?['publicKey'] as String?)?.trim();
        if (peerPubKeyB64 != null && peerPubKeyB64.isNotEmpty) {
          _userPublicKeyCache[peerUid] = peerPubKeyB64;
          final storage = _storage;
          final myPrivB64 = await storage.getUserPrivateKey(_currentUserUid!);
          final myPubB64 =
              _userProfile?.publicKeyB64 ??
              await storage.getUserPublicKey(_currentUserUid!);
          if (myPrivB64 != null && myPubB64 != null) {
            final myKeyPair = await _crypto.importKeyPair(
              privateKeyB64: myPrivB64,
              publicKeyB64: myPubB64,
            );
            final e2eeKey = await _crypto.deriveChatKeyForPeer(
              myKeyPair: myKeyPair,
              theirPublicKeyB64: peerPubKeyB64,
            );
            _chatKeyCache[cacheKey] = e2eeKey;
            _chatKeyModeCache[cacheKey] = SessionKeyMode.e2eeX25519;
            return ResolvedSessionKey(
              keyBytes: e2eeKey,
              mode: SessionKeyMode.e2eeX25519,
            );
          }
        }
      } catch (e) {
        debugPrint('[AppState] resolveChatKeyForPeer ECDH error: $e');
      }
    }
    // Fail-Closed: không hạ cấp sang khóa phòng tĩnh khi thiếu public key của peer.
    throw MissingPeerPublicKeyException(
      peerUid: peerUid,
      message:
          'Cần đồng bộ khóa bảo mật E2EE X25519 của thành viên ($peerUid) trước khi trao đổi tin nhắn.',
    );
  }

  /// Dẫn xuất khóa E2EE ECDH X25519 hoặc khóa phòng dự phòng cho tin nhắn trò chuyện
  Future<Uint8List> resolveChatKeyForPeer({
    required String peerUid,
    required String chatId,
  }) async {
    final resolved = await resolveChatKeyForPeerWithMode(
      peerUid: peerUid,
      chatId: chatId,
    );
    return resolved.keyBytes;
  }

  /// Giải mã preview một tin chat: ưu tiên khóa nội dung nhóm trong
  /// recipientKeys, sau đó khóa pairwise với người gửi (tin cũ).
  Future<String> _decryptChatPreviewText(
    Map<String, dynamic> data, {
    required String chatId,
    required String fallbackPeerUid,
  }) async {
    final cipherB64 = data['ciphertextBase64']?.toString() ?? '';
    final nonceB64 = data['nonceBase64']?.toString() ?? '';
    final macB64 = data['macBase64']?.toString() ?? '';
    if (cipherB64.isEmpty || nonceB64.isEmpty || macB64.isEmpty) {
      return '[Tin nhắn mã hóa]';
    }
    final senderUid = (data['senderUid']?.toString() ?? '').trim();
    final recipientKeys = data['recipientKeys'] is Map
        ? Map<String, dynamic>.from(data['recipientKeys'] as Map)
        : null;
    final Uint8List key;
    if (recipientKeys != null && recipientKeys.containsKey(_currentUserUid)) {
      key = await unwrapFamilyChatContentKey(
        chatId: chatId,
        senderUid: senderUid,
        recipientKeys: recipientKeys,
      );
    } else {
      final peer = senderUid.isNotEmpty && senderUid != _currentUserUid
          ? senderUid
          : fallbackPeerUid;
      key = await resolveChatKeyForPeer(peerUid: peer, chatId: chatId);
    }
    return _crypto.decryptTextMessage(
      EncryptedPayload.fromBase64(
        ciphertextBase64: cipherB64,
        nonceBase64: nonceB64,
        macBase64: macB64,
      ),
      key,
    );
  }

  /// Đồng bộ listener chat: đã có gia đình thì chỉ nghe một nhóm chat gia
  /// đình; chưa có gia đình giữ listener cục bộ theo thành viên (offline).
  void _syncGlobalChatListeners() {
    final myUid = _currentUserUid;
    final myEmail = _currentUserEmail;
    if (myUid == null || myUid.isEmpty) return;
    startIncomingCallListener();

    if (hasFamily) {
      final family = myFamily!;
      final representative =
          _familyMembers
              .where(
                (m) =>
                    m.status == MemberConnectionStatus.accepted &&
                    family.hasMember(m.id),
              )
              .firstOrNull ??
          FamilyMemberItem(
            id: myUid,
            name: family.name,
            relation: 'Nhóm gia đình',
            avatarColor: memberPalette.first,
          );
      void listen(String groupChatId) {
        if (_isDisposed) return;
        final activeChatIds = <String>{groupChatId};
        if (!_chatSubscriptions.containsKey(groupChatId)) {
          _startListeningToChatRoom(
            groupChatId,
            representative,
            isFamilyGroup: true,
          );
        }
        // Đồng thời lắng nghe phòng chat riêng 1-1 với từng thành viên trong gia đình.
        for (final fm in family.members) {
          if (fm.uid == myUid || !isUidLike(fm.uid)) continue;
          final pair = <String>[myUid, fm.uid]..sort();
          final dmChatId = 'dm_${family.id}_${pair[0]}_${pair[1]}';
          activeChatIds.add(dmChatId);
          if (!_chatSubscriptions.containsKey(dmChatId)) {
            final peerItem =
                findMemberById(fm.uid) ??
                FamilyMemberItem(
                  id: fm.uid,
                  name: fm.displayName,
                  email: fm.email,
                  photoUrl: fm.photoUrl,
                  relation: fm.relation ?? fm.roleLabel,
                  avatarColor: memberPalette.first,
                );
            _startListeningToChatRoom(dmChatId, peerItem, isFamilyGroup: false);
          }
        }
        final toRemove = _chatSubscriptions.keys
            .where((k) => !activeChatIds.contains(k))
            .toList();
        for (final k in toRemove) {
          _chatSubscriptions[k]?.cancel();
          _chatSubscriptions.remove(k);
        }
      }

      final known = familyChatId;
      if (known != null && known.isNotEmpty) {
        listen(known);
      } else {
        unawaited(
          ensureFamilyChatId().then((id) {
            if (id != null && id.isNotEmpty) listen(id);
          }),
        );
      }
      return;
    }

    final acceptedMembers = _familyMembers
        .where((m) => m.status == MemberConnectionStatus.accepted)
        .toList();
    final activeChatIds = <String>{};
    for (final member in acceptedMembers) {
      final chatId = buildChatRoomId(
        myUid: myUid,
        peerUid: member.id,
        myEmail: myEmail,
        peerEmail: member.email,
      );
      activeChatIds.add(chatId);
      if (!_chatSubscriptions.containsKey(chatId)) {
        _startListeningToChatRoom(chatId, member);
      }
    }
    final toRemove = _chatSubscriptions.keys
        .where((k) => !activeChatIds.contains(k))
        .toList();
    for (final k in toRemove) {
      _chatSubscriptions[k]?.cancel();
      _chatSubscriptions.remove(k);
    }
  }

  /// Bắt đầu lắng nghe tin nhắn mới thời gian thực từ một phòng chat qua Socket.IO
  void _startListeningToChatRoom(
    String chatId,
    FamilyMemberItem member, {
    bool isFamilyGroup = false,
  }) {
    if (_isDisposed) return;
    debugPrint(
      '[AppState] 👂 _startListeningToChatRoom: chatId=$chatId member=${member.name}(${member.id})',
    );
    final api = _tryGetApi();
    final realtime = _tryGetRealtime();
    if (api == null && realtime == null) return;
    final myUid = _currentUserUid;
    if (api != null &&
        myUid != null &&
        isUidLike(member.id) &&
        !isSyntheticMemberUid(member.id, email: member.email)) {
      (isFamilyGroup
              ? api.ensureFamilyChat(familyId: myFamily?.id)
              : api.put('/api/chats/$chatId', <String, dynamic>{
                  'members': <String>[myUid, member.id],
                }))
          .then((_) {
            if (_isDisposed)
              return Future<Map<String, dynamic>>.value(<String, dynamic>{});
            realtime?.joinRoom('chat:$chatId');
            return api.get('/api/chats/$chatId/messages');
          })
          .then((resp) async {
            if (_isDisposed) return;
            final raw = resp['messages'] as List<dynamic>? ?? const <dynamic>[];
            int unreadCount = 0;
            Map<String, dynamic>? latestMsg;
            for (final item in raw) {
              if (item is Map && item['id'] != null) {
                _processedChatMsgIds.add(item['id'].toString());

                final senderId = (item['senderUid'] as String? ?? '').trim();
                if (senderId != myUid && item['status'] != 'read') {
                  unreadCount++;
                }

                // Cập nhật tin nhắn mới nhất
                latestMsg = item as Map<String, dynamic>;
              }
            }

            if (latestMsg != null) {
              final typeStr = latestMsg['type'] as String? ?? 'text';
              final isImage = typeStr == 'image';
              String textPreview = '';
              final cipherB64 = latestMsg['ciphertextBase64'] as String? ?? '';
              final nonceB64 = latestMsg['nonceBase64'] as String? ?? '';
              final macB64 = latestMsg['macBase64'] as String? ?? '';
              final senderUid = (latestMsg['senderUid'] as String? ?? '')
                  .trim();
              final isFromMe = senderUid == myUid;

              if (cipherB64.isNotEmpty &&
                  nonceB64.isNotEmpty &&
                  macB64.isNotEmpty) {
                if (isImage) {
                  textPreview = '[Hình ảnh]';
                } else {
                  try {
                    textPreview = await _decryptChatPreviewText(
                      latestMsg,
                      chatId: chatId,
                      fallbackPeerUid: member.id,
                    );
                    if (_isDisposed) return;
                  } catch (e) {
                    textPreview = '[Tin nhắn mã hóa]';
                  }
                }
              }

              final ts =
                  DateTime.tryParse(
                    (latestMsg['createdAt'] ?? latestMsg['timestamp'] ?? '')
                        .toString(),
                  ) ??
                  DateTime.now();
              _updateChatPreview(
                isFamilyGroup ? familyGroupPreviewKey : member.id,
                ChatPreviewInfo(
                  lastMessageText: textPreview,
                  timestamp: ts,
                  unreadCount: unreadCount,
                  isFromMe: isFromMe,
                ),
              );
            }
          })
          .catchError((Object e) {
            debugPrint('[AppState] Upsert/bootstrap chat room skipped: $e');
          });
    } else {
      realtime?.joinRoom('chat:$chatId');
    }

    if (realtime == null) return;
    final sub = realtime
        .events('chat:message')
        .listen(
          (data) async {
            if (_isDisposed) return;
            if (data['chatId']?.toString() != chatId) return;
            final msgId = (data['id'] ?? '').toString();
            if (msgId.isEmpty || _processedChatMsgIds.contains(msgId)) return;
            _processedChatMsgIds.add(msgId);
            await _handleIncomingChatMessage(
              msgId,
              data,
              member,
              chatId,
              isFamilyGroup: isFamilyGroup,
            );
          },
          onError: (Object e) {
            debugPrint('[AppState] ❌ Error listening to chat room $chatId: $e');
          },
        );

    _chatSubscriptions[chatId] = sub;
  }

  /// Xử lý tin nhắn đến: giải mã E2EE, kích hoạt floating banner Messenger và thông báo Android
  Future<void> _handleIncomingChatMessage(
    String msgId,
    Map<String, dynamic> d,
    FamilyMemberItem member,
    String chatId, {
    bool isFamilyGroup = false,
  }) async {
    if (_isDisposed) return;
    final senderUid = (d['senderUid'] as String? ?? '').trim();
    final senderEmail = (d['senderEmail'] as String? ?? '')
        .trim()
        .toLowerCase();
    final senderId = (d['senderId'] as String? ?? '').trim();

    debugPrint(
      '[AppState] 📥 handleIncoming: docId=$msgId senderUid=$senderUid senderEmail=$senderEmail myUid=$_currentUserUid activePeer=$_activeChatPeerUid',
    );

    final typeStr = d['type'] as String? ?? 'text';
    final isSystemAlert = typeStr == 'system_alert' || typeStr == 'task_notice';

    // 1. Kiểm tra xem có phải tin nhắn của chính mình không (trừ tin cảnh báo hệ thống)
    final myNormalizedEmail = (_currentUserEmail ?? '').trim().toLowerCase();
    if (!isSystemAlert &&
        (senderUid == _currentUserUid ||
            (senderEmail.isNotEmpty && senderEmail == myNormalizedEmail) ||
            senderId == 'me' ||
            senderId == _currentUserUid)) {
      debugPrint('[AppState] ⏭️ Bỏ qua tin nhắn của chính mình');
      return;
    }

    // Cập nhật trạng thái 'delivered' cho tin nhắn của đối phương trên Backend
    final api = _tryGetApi();
    if (api != null && !isSystemAlert) {
      final currentStatus = d['status'] as String?;
      if (currentStatus != 'delivered' && currentStatus != 'read') {
        api
            .patch('/api/chats/$chatId/messages/$msgId', <String, dynamic>{
              'status': 'delivered',
            })
            .catchError((Object e) {
              debugPrint('[AppState] Failed to mark message delivered: $e');
              return <String, dynamic>{};
            });
      }
    }

    // 2. Kiểm tra xem có đang mở màn hình chat với thành viên này không
    final bool isActiveChatOpen =
        _activeChatPeerUid != null &&
        ((isFamilyGroup && _activeChatPeerUid == familyGroupPreviewKey) ||
            _activeChatPeerUid == member.id ||
            _activeChatPeerUid == senderUid ||
            (senderEmail.isNotEmpty && _activeChatPeerUid == senderEmail));

    // 3. Giải mã nội dung tin nhắn
    final cipherB64 = d['ciphertextBase64'] as String? ?? '';
    final nonceB64 = d['nonceBase64'] as String? ?? '';
    final macB64 = d['macBase64'] as String? ?? '';
    final isImage = typeStr == 'image';

    String textPreview = '';
    if (isSystemAlert) {
      final rk = d['recipientKeys'];
      if (rk is Map &&
          rk['text'] is String &&
          (rk['text'] as String).isNotEmpty) {
        textPreview = rk['text'] as String;
      } else if (cipherB64.isNotEmpty) {
        try {
          textPreview = utf8.decode(base64Decode(cipherB64));
        } catch (_) {
          textPreview = '⚠️ Cảnh báo hệ thống gia đình';
        }
      } else {
        textPreview = '⚠️ Cảnh báo hệ thống gia đình';
      }
    } else if (cipherB64.isNotEmpty &&
        nonceB64.isNotEmpty &&
        macB64.isNotEmpty) {
      if (isImage) {
        textPreview = '[Hình ảnh]';
      } else {
        try {
          textPreview = await _decryptChatPreviewText(
            d,
            chatId: chatId,
            fallbackPeerUid: member.id,
          );
          if (_isDisposed) return;
        } catch (e) {
          debugPrint('[AppState] Lỗi giải mã tin nhắn nhận được: $e');
          textPreview = '[Tin nhắn mã hóa E2EE]';
        }
      }
    } else {
      // Backend V2 không nhận plaintext; chỉ giữ nhánh này cho dữ liệu cục bộ cũ.
      textPreview = isImage ? '[Hình ảnh]' : '';
    }

    // Cập nhật preview tin nhắn (kể cả khi đang mở màn hình chat)
    final previewKey = isFamilyGroup ? familyGroupPreviewKey : member.id;
    final oldPreview = _chatPreviews[previewKey];
    final ts =
        DateTime.tryParse(
          (d['createdAt'] ?? d['timestamp'] ?? '').toString(),
        ) ??
        DateTime.now();
    _updateChatPreview(
      previewKey,
      ChatPreviewInfo(
        lastMessageText: textPreview,
        timestamp: ts,
        unreadCount: isActiveChatOpen ? 0 : (oldPreview?.unreadCount ?? 0) + 1,
        isFromMe: false,
      ),
    );

    // Tin cảnh báo hệ thống (signal_lost / signal_recovered) đã có banner + thông báo
    // từ family:alert, tránh hiện 2 thông báo chồng nhau.
    if (isSystemAlert) {
      notifyListeners();
      return;
    }

    if (textPreview.isNotEmpty && !isImage) {
      evaluateRisk(messageText: textPreview);
    }

    if (isActiveChatOpen) {
      debugPrint(
        '[AppState] ⏭️ Đã cập nhật preview; bỏ qua banner/thông báo do đang trong màn hình chat với thành viên này',
      );
      return;
    }

    final docSenderName = (d['senderName'] as String?)?.trim();
    final senderName =
        (member.nickname != null && member.nickname!.trim().isNotEmpty)
        ? member.nickname!.trim()
        : (docSenderName != null && docSenderName.isNotEmpty)
        ? docSenderName
        : member.name;

    final senderPhoto =
        (d['senderPhotoUrl'] as String?)?.trim().isNotEmpty == true
        ? (d['senderPhotoUrl'] as String).trim()
        : member.photoUrl;

    final notification = IncomingChatNotification(
      messageId: msgId,
      senderUid: senderUid.isNotEmpty ? senderUid : member.id,
      senderName: senderName,
      senderPhotoUrl: senderPhoto,
      peerEmail: senderEmail.isNotEmpty ? senderEmail : member.email,
      text: textPreview,
      timestamp: DateTime.now(),
    );

    _activeChatNotification = notification;
    notifyListeners();

    try {
      HapticFeedback.lightImpact();
    } catch (_) {}

    final notificationId = msgId.hashCode & 0x7FFFFFFF;
    await NotificationService.instance.showChatNotification(
      id: notificationId,
      messageId: msgId,
      title: senderName,
      body: textPreview,
      payload: senderUid.isNotEmpty ? senderUid : member.id,
    );
  }

  Future<void> _handleExternalSosTrigger(ExternalSosTriggerEvent event) async {
    if (_isDisposed) return;
    final hhmm = DateTime.now().toIso8601String().substring(11, 16);
    addAuditLog(
      '$hhmm - Nhận kích hoạt SOS nhanh (${ExternalSosTriggerSource.label(event.source)})',
    );
    try {
      await triggerSosFromExternal(event.source);
    } catch (e) {
      debugPrint(
        '[AppState] External SOS trigger (${event.source}) failed: $e',
      );
    }
  }

  /// Kích hoạt SOS từ bề mặt ngoài app (widget, Quick Settings tile, wearable, Bluetooth button).
  Future<SosEvent> triggerSosFromExternal(String triggerSource) {
    if (!ExternalSosTriggerService.isValidExternalSource(triggerSource)) {
      throw ArgumentError.value(
        triggerSource,
        'triggerSource',
        'Nguồn kích hoạt SOS ngoài không hợp lệ',
      );
    }
    return triggerSos(triggerSource: triggerSource);
  }

  /// Kích hoạt SOS tự động lấy tọa độ & tên người gửi hiện tại.
  Future<SosEvent> triggerSos({
    String triggerSource = 'manual',
    double? lat,
    double? lng,
  }) async {
    double effectiveLat =
        lat ?? _currentLocation?.latitude ?? _lastPosition?.latitude ?? 0.0;
    double effectiveLng =
        lng ?? _currentLocation?.longitude ?? _lastPosition?.longitude ?? 0.0;
    if (lat == null &&
        lng == null &&
        _currentLocation == null &&
        _lastPosition == null) {
      try {
        final lastKnown = await Geolocator.getLastKnownPosition();
        if (lastKnown != null) {
          effectiveLat = lastKnown.latitude;
          effectiveLng = lastKnown.longitude;
        }
      } catch (_) {}
    }
    final senderName = _userProfile?.displayName.trim().isNotEmpty == true
        ? _userProfile!.displayName.trim()
        : 'Thành viên';
    return activateSos(
      lat: effectiveLat,
      lng: effectiveLng,
      isMocked: _isMockGps,
      senderName: senderName,
      triggerSource: triggerSource,
    );
  }

  /// Kích hoạt sự kiện SOS khẩn cấp.
  ///
  /// Đóng gói payload, mã hóa AES-256-GCM và đẩy lên Backend `sos_events/{sosId}`.
  Future<SosEvent> activateSos({
    required double lat,
    required double lng,
    required bool isMocked,
    required String senderName,
    String triggerSource = 'manual',
  }) async {
    if (ownMembership == null && _prefs == null) await _ensurePrefs();
    if (_hideSosPosition) {
      lat = 0;
      lng = 0;
      isMocked = false;
    }
    await refreshBatteryLevel().timeout(
      const Duration(milliseconds: 400),
      onTimeout: () => _batteryLevel,
    );

    final event = SosEvent(
      sosId: _uuid.v4(),
      senderName: senderName,
      senderUid: _currentUserUid,
      triggerSource: triggerSource,
      lat: lat,
      lng: lng,
      isMocked: isMocked,
      batteryLevel: _batteryLevel,
      timestamp: DateTime.now(),
      status: SosStatus.active,
    );

    // Xác định toàn bộ peerUid hợp lệ trong vòng tròn gia đình
    final acceptedPeerUids = _familyMembers
        .where(
          (m) =>
              m.status == MemberConnectionStatus.accepted &&
              m.id.isNotEmpty &&
              !m.id.contains('-') &&
              isUidLike(m.id),
        )
        .map((m) => m.id)
        .toList();
    final String? peerUid = acceptedPeerUids.isNotEmpty
        ? acceptedPeerUids.first
        : null;

    final circleRoomId = getCircleRoomId(peerUid: peerUid);
    late final Uint8List key;
    Map<String, String>? recipientKeys;
    if (acceptedPeerUids.length >= 2) {
      final rng = Random.secure();
      key = Uint8List.fromList(List<int>.generate(32, (_) => rng.nextInt(256)));
      recipientKeys = <String, String>{};
      for (final targetPeerUid in acceptedPeerUids) {
        final peerKey = await resolveSosSessionKey(
          targetUid: targetPeerUid,
          sessionKeyId: circleRoomId,
        );
        final wrapped = await _crypto.encryptMediaBytes(key, peerKey);
        recipientKeys[targetPeerUid] = base64Encode(wrapped.toTransportBytes());
      }
    } else if (peerUid != null) {
      key = await resolveSosSessionKey(
        targetUid: peerUid,
        sessionKeyId: circleRoomId,
      );
    } else {
      // Người dùng chưa kết nối thành viên (Emergency Bypass đơn lẻ):
      // sinh khóa phiên ngẫu nhiên 256-bit bằng CSPRNG, tuyệt đối không dùng demo key.
      final rng = Random.secure();
      key = Uint8List.fromList(List<int>.generate(32, (_) => rng.nextInt(256)));
    }
    final encrypted = await _sosService.encryptEvent(event: event, key: key);

    _myActiveSos = event;
    _mySosResponders = const [];
    _mySosServerBacked = false;
    _lastEncryptedSos = encrypted;
    _isSosDelivered = false;
    _sosError = null;
    _sosNeedsFamily = false;
    _syncDisplayedActiveSos();
    unawaited(
      _foregroundTaskService.syncServiceState(
        isSharingLocation: _isMyLocationSharingEnabled,
        isSosActive: true,
      ),
    );

    // Lưu bản ghi SOS đã mã hóa AES-256-GCM vào SQLite cục bộ (Data-at-Rest).
    _persistLocal(
      _encryptedLocalDb.saveSosEvent(
        ownerUid: _currentUserUid ?? 'local_guest',
        event: event,
      ),
    );

    final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
    addAuditLog(
      '$hhmm - Bạn đã kích hoạt cảnh báo SOS (Đã mã hóa E2EE)',
      location: LatLng(lat, lng),
    );
    evaluateRisk(messageText: 'SOS khẩn cấp');

    notifyListeners();

    // 1. Đẩy lên Backend (`POST /api/sos-events`) kèm mắt xích bằng chứng #0 (`SOS_CREATED`)
    final api = _tryGetApi();
    if (api != null) {
      try {
        final trustCircleKeys =
            (enableTrustCircle && _trustCircleService != null)
            ? await _trustCircleService!.wrapSosKeyForTrustCircle(key)
            : const <String, String>{};
        final initialEvidence = await _sosEvidenceService
            .buildInitialSosCreatedEvidence(
              sosId: event.sosId,
              encryptedEvent: encrypted.encryptedEvent,
              encryptedLocation: encrypted.encryptedLocation,
              triggerSource: triggerSource,
              senderUidOverride: _currentUserUid ?? 'me',
            );
        await api.post('/api/sos-events', <String, dynamic>{
          'sosId': event.sosId,
          'encryptedEvent': encrypted.encryptedEvent,
          'encryptedLocation': encrypted.encryptedLocation,
          'senderUid': _currentUserUid ?? 'me',
          'senderEmail': _currentUserEmail ?? _userProfile?.email ?? '',
          'senderName': senderName,
          'familyId': ?myFamily?.id,
          'triggerSource': triggerSource,
          'status': 'active',
          'nonce': encrypted.nonceBase64,
          'sessionKeyId': circleRoomId,
          'recipientKeys': ?recipientKeys,
          if (trustCircleKeys.isNotEmpty) 'trustCircleKeys': trustCircleKeys,
          if (initialEvidence != null)
            'initialEvidence': initialEvidence.toJson(),
        });

        if (_myActiveSos?.sosId == event.sosId) {
          _mySosServerBacked = true;
          _isSosDelivered = true;
        }
        addAuditLog(
          '$hhmm - Đã gửi cảnh báo SOS thành công lên máy chủ tới gia đình',
        );
        notifyListeners();
      } catch (e) {
        debugPrint('[AppState] activateSos backend error: $e');
        _isSosDelivered = false;
        if (e is BackendApiException && e.code == 'FAMILY_REQUIRED') {
          _sosNeedsFamily = true;
          _sosError = 'Hãy tạo hoặc tham gia gia đình trước khi gửi SOS để người thân nhận được cảnh báo';
          addAuditLog('$hhmm - SOS chưa gửi được: chưa có gia đình');
          notifyListeners();
          throw StateError(_sosError!);
        }
        _sosError = 'Lỗi gửi máy chủ: $e';
        addAuditLog('$hhmm - LỖI GỬI SOS LÊN MÁY CHỦ: $e');
        if (e is! BackendApiException && _offlineSmsService.isEnabled) {
          final smsRes = await _offlineSmsService.sendOfflineSos(
            sosId: event.sosId,
            senderName: senderName,
            lat: lat,
            lng: lng,
            timestamp: event.timestamp,
            batteryPercent: _batteryLevel,
          );
          if (smsRes.ok) {
            addAuditLog(
              '$hhmm - [SMS DỰ PHÒNG] Mất mạng: đã chuyển sang SMS (${smsRes.mode}) tới ${smsRes.sentCount} liên hệ',
            );
          }
        }
        notifyListeners();
        rethrow;
      }
    } else if (_offlineSmsService.isEnabled) {
      final smsRes = await _offlineSmsService.sendOfflineSos(
        sosId: event.sosId,
        senderName: senderName,
        lat: lat,
        lng: lng,
        timestamp: event.timestamp,
        batteryPercent: _batteryLevel,
      );
      if (smsRes.ok) {
        addAuditLog(
          '$hhmm - [SMS DỰ PHÒNG] Không có kết nối máy chủ: đã chuyển sang SMS (${smsRes.mode})',
        );
      }
    }

    // 2. Tự động ghi âm môi trường xung quanh (tối đa 15s), mã hóa E2EE và đính kèm SOS.
    unawaited(_captureAndAttachSosAudio(sosId: event.sosId, sessionKey: key));

    return event;
  }

  Future<void> _captureAndAttachSosAudio({
    required String sosId,
    required Uint8List sessionKey,
  }) async {
    if (_isDisposed) return;
    try {
      _isRecordingSosAudio = true;
      if (!_isDisposed) notifyListeners();
      final encryptedAudio = await _sosAudioService.recordAndEncrypt(
        sessionKey: sessionKey,
      );
      _isRecordingSosAudio = false;
      if (_isDisposed) return;
      if (encryptedAudio == null) {
        notifyListeners();
        return;
      }

      if (_myActiveSos != null && _myActiveSos!.sosId == sosId) {
        _myActiveSos = _myActiveSos!.copyWith(
          hasAudio: true,
          audioDurationSec: encryptedAudio.durationSeconds,
          audioMimeType: encryptedAudio.mimeType,
        );
        if (_activeSos?.sosId == sosId) {
          _activeSos = _myActiveSos;
        }
        _persistLocal(
          _encryptedLocalDb.saveSosEvent(
            ownerUid: _currentUserUid ?? 'local_guest',
            event: _myActiveSos!,
          ),
        );
      }

      final api = _tryGetApi();
      if (api != null) {
        await api.patch('/api/sos-events/$sosId/audio', <String, dynamic>{
          'encryptedAudio': encryptedAudio.encryptedBase64,
          'audioDurationSec': encryptedAudio.durationSeconds,
          'audioMimeType': encryptedAudio.mimeType,
        });
        unawaited(
          _sosEvidenceService.recordAudioAttached(
            sosId: sosId,
            encryptedAudio: encryptedAudio.encryptedBase64,
          ),
        );
      }

      if (_isDisposed) return;
      final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
      addAuditLog(
        '$hhmm - Đã đính kèm bản ghi âm khẩn cấp ${encryptedAudio.durationSeconds}s (E2EE AES-256-GCM)',
      );
      notifyListeners();
    } catch (e) {
      _isRecordingSosAudio = false;
      debugPrint('[AppState] SOS audio capture/attach error: $e');
      if (!_isDisposed) notifyListeners();
    }
  }

  /// Nhận một gói tin SOS đến từ máy chủ và kích hoạt cảnh báo khẩn cấp.
  Future<SosEvent?> receiveIncomingSos({
    required String encryptedEventBase64,
    required String encryptedLocationBase64,
    required Uint8List key,
    String? sosId,
    String? senderUid,
    String? senderName,
    String? triggerSource,
    DateTime? serverCreatedAt,
    List<Map<String, dynamic>>? responders,
    String? encryptedAudioBase64,
    int? audioDurationSec,
    String? audioMimeType,
    bool rethrowMacError = false,
  }) async {
    try {
      SosEvent event = await _sosService.handleIncomingSos(
        encryptedPayload: EncryptedSosPayload(
          event: SosEvent.fromJson(const <String, dynamic>{}),
          encryptedEvent: encryptedEventBase64,
          encryptedLocation: encryptedLocationBase64,
          encryptedAudio: encryptedAudioBase64,
          audioDurationSec: audioDurationSec,
          audioMimeType: audioMimeType,
        ),
        sharedKey: SecretKey(key),
        fallbackSosId: sosId,
        fallbackSenderUid: senderUid,
        fallbackSenderName: senderName,
        fallbackTriggerSource: triggerSource,
        fallbackTimestamp: serverCreatedAt,
      );

      // Không cho phép sự kiện đã kết thúc hoặc đã bị người nhận ẩn xuất hiện lại
      // do gói tin realtime cũ đến muộn.
      if (event.isResolved ||
          _resolvedSosIds.contains(event.sosId) ||
          _dismissedSosIds.contains(event.sosId)) {
        return null;
      }

      final cleanSenderUid = (senderUid ?? event.senderUid ?? '').trim();
      final cleanTriggerSource = (triggerSource ?? event.triggerSource ?? '')
          .trim();
      final resolvedSenderName = _pickBestEventSenderName(
        senderUid: cleanSenderUid,
        decryptedName: event.senderName,
        envelopeName: senderName,
      );
      event = event.copyWith(
        sosId: event.sosId.trim().isNotEmpty
            ? event.sosId.trim()
            : (sosId ?? '').trim(),
        senderUid: cleanSenderUid.isNotEmpty ? cleanSenderUid : null,
        senderName: resolvedSenderName,
        triggerSource: cleanTriggerSource.isNotEmpty
            ? cleanTriggerSource
            : null,
      );
      _recordTrustedMemberName(cleanSenderUid, resolvedSenderName);

      Uint8List? decryptedAudioBytes;
      int? decryptedAudioDuration;
      if (encryptedAudioBase64 != null && encryptedAudioBase64.isNotEmpty) {
        try {
          final audioBytes = await _sosAudioService.decryptAudioBytes(
            encryptedBase64: encryptedAudioBase64,
            sessionKey: key,
          );
          decryptedAudioBytes = audioBytes;
          decryptedAudioDuration = audioDurationSec ?? 15;
          event = event.copyWith(
            hasAudio: true,
            audioDurationSec: decryptedAudioDuration,
            audioMimeType: audioMimeType ?? 'audio/mp4',
          );
        } catch (e) {
          debugPrint('[AppState] Không thể giải mã ghi âm SOS: $e');
        }
      }

      _registerIncomingSosEvent(
        event: event,
        senderUid: cleanSenderUid,
        responders: responders,
        audioBytes: decryptedAudioBytes,
        audioDurationSec: decryptedAudioDuration,
      );
      return event;
    } on ReplayAttackException catch (e) {
      final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
      final String reason = switch (e.verdict) {
        ReplayVerdict.expired => 'gói tin quá hạn',
        ReplayVerdict.duplicateNonce => 'nonce trùng (gói tin bị phát lại)',
        ReplayVerdict.accepted => 'không xác định',
      };
      debugPrint('[AppState] ⚠️ Từ chối gói tin SOS bị phát lại: $reason');
      addAuditLog(
        '$hhmm - CẢNH BÁO TẤN CÔNG: từ chối gói tin SOS bị phát lại ($reason)',
      );
      unawaited(
        _deviceMdm.reportSecurityEvent(
          eventType: 'REPLAY_BLOCKED',
          severity: 'HIGH',
          metadata: <String, dynamic>{
            'verdict': e.verdict.name,
            'source': 'client_replay_guard',
          },
        ),
      );
      notifyListeners();
      return null;
    } on SecretBoxAuthenticationError {
      if (rethrowMacError) rethrow;
      final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
      debugPrint(
        '[AppState] ⚠️ Từ chối gói tin SOS: MAC không khớp (SecretBoxAuthenticationError)',
      );
      addAuditLog(
        '$hhmm - CẢNH BÁO TẤN CÔNG: từ chối gói tin SOS bị can thiệp dữ liệu '
        '(MAC không khớp)',
      );
      notifyListeners();
      return null;
    }
  }

  /// Người dùng xác nhận an toàn → cập nhật Backend `PATCH /api/sos-events/:sosId` (`status = 'resolved'`).
  ///
  /// Bảo đảm:
  /// - Chỉ xử lý đúng SOS của chính người gửi (`_myActiveSos`), không chạm vào hàng đợi SOS đến.
  /// - Khi SOS đã được đồng bộ/khôi phục từ server, bắt buộc xác nhận thành công từ backend
  ///   trước khi tắt giao diện (không giả lập thành công khi mất mạng/lỗi request).
  /// - Chống phản hồi đến muộn đóng nhầm một SOS mới hơn.
  Future<void> resolveSos() async {
    final SosEvent? current = _myActiveSos ?? (_isMySos ? _activeSos : null);
    if (current == null || current.isResolved) return;

    final String sosId = current.sosId;
    final bool mustConfirmWithBackend = _mySosServerBacked || _isSosDelivered;

    final api = _tryGetApi();
    if (api == null && mustConfirmWithBackend) {
      const errMsg =
          'Chưa có kết nối máy chủ để xác nhận an toàn. Cảnh báo SOS vẫn đang bật.';
      final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
      addAuditLog('$hhmm - LỖI CẬP NHẬT AN TOÀN: $errMsg');
      throw StateError(errMsg);
    }

    if (api != null) {
      try {
        final resp = await api.patch(
          '/api/sos-events/$sosId',
          <String, dynamic>{'status': 'resolved'},
        );
        final rawEvent = resp['event'];
        if (rawEvent is Map) {
          final returnedId = (rawEvent['sosId'] ?? rawEvent['id'] ?? '')
              .toString()
              .trim();
          final returnedStatus = (rawEvent['status'] ?? '')
              .toString()
              .trim()
              .toLowerCase();
          if ((returnedId.isNotEmpty && returnedId != sosId) ||
              (returnedStatus.isNotEmpty && returnedStatus != 'resolved')) {
            throw StateError(
              'Máy chủ chưa xác nhận kết thúc đúng sự kiện SOS ($sosId).',
            );
          }
        }
        unawaited(_sosEvidenceService.recordSosResolved(sosId: sosId));
      } catch (e) {
        debugPrint('[AppState] Lỗi resolveSos lên Backend: $e');
        final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
        addAuditLog('$hhmm - LỖI CẬP NHẬT AN TOÀN: $e');
        rethrow;
      }
    }

    _resolvedSosIds.add(sosId);

    // Chống phản hồi đến muộn đóng nhầm một SOS mới hơn của chính mình.
    if (_myActiveSos != null && _myActiveSos!.sosId != sosId) {
      return;
    }

    unawaited(_sosAudioService.cancelRecording());
    unawaited(_sosAudioService.stopPlayback());
    _isRecordingSosAudio = false;
    _isPlayingSosAudio = false;

    final resolvedEvent = current.resolve();
    _myActiveSos = null;
    _mySosResponders = const [];
    _mySosServerBacked = false;
    _isSosDelivered = false;
    _sosError = null;
    _sosNeedsFamily = false;

    _syncDisplayedActiveSos(fallbackResolvedEvent: resolvedEvent);

    unawaited(
      _foregroundTaskService.syncServiceState(
        isSharingLocation: _isMyLocationSharingEnabled,
        isSosActive: false,
      ),
    );
    _persistLocal(
      _encryptedLocalDb.saveSosEvent(
        ownerUid: _currentUserUid ?? 'local_guest',
        event: resolvedEvent,
      ),
    );

    final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
    addAuditLog('$hhmm - Bạn đã xác nhận an toàn (SOS đã kết thúc)');
    evaluateRisk(isOutsideSafeZone: false);
    notifyListeners();
  }

  /// Hủy SOS có hỗ trợ Duress PIN (cưỡng bức):
  /// - PIN chính (`normal`) -> tắt SOS thật trên Backend & UI.
  /// - Duress PIN (`duress`) -> tắt ngụy trang trên UI nhưng giữ/nâng cấp SOS ngầm `duress_pin`.
  Future<PinVerificationOutcome> resolveSosWithPin(String pin) async {
    final current = _myActiveSos ?? (_isMySos ? _activeSos : null);
    final activeId = current?.sosId;
    final loc = _currentLocation;
    final outcome = await _duressPinService.evaluatePinInput(
      inputPin: pin,
      entryPoint: DuressEntryPoint.sosCancel,
      activeSosId: activeId,
      lat: loc?.latitude,
      lng: loc?.longitude,
    );
    if (outcome == PinVerificationOutcome.normal) {
      await resolveSos();
    } else if (outcome == PinVerificationOutcome.duress) {
      // Ngụy trang 100% trên UI: ẩn banner SOS mà KHÔNG gửi resolve lên Backend
      if (activeId != null && activeId.isNotEmpty) {
        _resolvedSosIds.add(activeId);
      }
      final resolvedEvent = current?.resolve();
      _myActiveSos = null;
      _mySosResponders = const [];
      _mySosServerBacked = false;
      _isSosDelivered = false;
      _isRecordingSosAudio = false;
      _sosError = null;
      _syncDisplayedActiveSos(fallbackResolvedEvent: resolvedEvent);
      notifyListeners();
    }
    return outcome;
  }

  Future<Map<String, String>> _wrapRawKeyForAcceptedPeers(
    Uint8List rawKey,
  ) async {
    final wrapped = <String, String>{};
    for (final m in List<FamilyMemberItem>.from(_familyMembers)) {
      if (m.status != MemberConnectionStatus.accepted) continue;
      if (m.id == _currentUserUid) continue;
      try {
        final peerKey = await resolveSosSessionKey(
          targetUid: m.id,
          sessionKeyId: 'dms_${m.id}',
        );
        final enc = await _crypto.encryptMediaBytes(rawKey, peerKey);
        wrapped[m.id] = base64Encode(enc.toTransportBytes());
      } catch (_) {
        // Fail-Closed: bỏ qua thành viên chưa đồng bộ khóa X25519
      }
    }
    return wrapped;
  }

  Future<Map<String, String>> _wrapRawKeyForParents(Uint8List rawKey) async {
    final family = myFamily;
    final parentUids = family == null
        ? const <String>[]
        : family.parents
              .map((m) => m.uid)
              .where((uid) => uid.isNotEmpty && uid != _currentUserUid)
              .toList(growable: false);
    if (parentUids.isEmpty) {
      return _wrapRawKeyForAcceptedPeers(rawKey);
    }
    final wrapped = <String, String>{};
    for (final uid in parentUids) {
      try {
        final peerKey = await resolveSosSessionKey(
          targetUid: uid,
          sessionKeyId: 'pickup_${family!.id}',
        );
        final enc = await _crypto.encryptMediaBytes(rawKey, peerKey);
        wrapped[uid] = base64Encode(enc.toTransportBytes());
      } catch (_) {}
    }
    return wrapped;
  }

  /// Gửi yêu cầu **"Đón con với" (R4.1)** kín đáo tới phụ huynh và chuẩn bị cuộc gọi giả.
  Future<PickupPingResult> triggerPickupPing({
    required String callerLabel,
    Duration delay = Duration.zero,
    String? note,
  }) async {
    final lat = _currentLocation?.latitude ?? _lastPosition?.latitude ?? 0.0;
    final lng = _currentLocation?.longitude ?? _lastPosition?.longitude ?? 0.0;
    final accuracy = _lastPosition?.accuracy;
    final result = await _pickupPingService.sendPickupPing(
      familyId: myFamily?.id,
      lat: lat,
      lng: lng,
      accuracy: accuracy,
      callerLabel: callerLabel,
      note: note,
    );
    final hhmm = DateTime.now().toIso8601String().substring(11, 16);
    addAuditLog(
      '$hhmm - Đã kích hoạt "Đón con với" ($callerLabel${delay.inSeconds > 0 ? ', trễ ${delay.inSeconds}s' : ''}${result.offlineFallback ? ', ngoại tuyến' : ''})',
      location: (lat != 0 || lng != 0) ? LatLng(lat, lng) : null,
    );
    return result;
  }

  Future<String?> _dispatchCovertDuressSos({
    required DuressEntryPoint entryPoint,
    String? activeSosId,
    double? lat,
    double? lng,
  }) async {
    final api = _tryGetApi();
    if (api == null) return activeSosId;
    if (activeSosId != null && activeSosId.isNotEmpty) {
      await api.patch('/api/sos-events/$activeSosId', <String, dynamic>{
        'status': 'active',
        'triggerSource': 'duress_pin',
      });
      unawaited(_sosEvidenceService.recordDuressEscalated(sosId: activeSosId));
      return activeSosId;
    }
    final rng = Random.secure();
    final rawKey = Uint8List.fromList(
      List<int>.generate(32, (_) => rng.nextInt(256)),
    );
    final secretKey = SecretKey(rawKey);
    final recipientKeys = await _wrapRawKeyForAcceptedPeers(rawKey);
    final effLat = lat ?? _currentLocation?.latitude ?? 0.0;
    final effLng = lng ?? _currentLocation?.longitude ?? 0.0;
    final encLoc = await _crypto.encryptLocationPayload(
      lat: effLat,
      lng: effLng,
      key: secretKey,
      extra: const <String, dynamic>{'triggerSource': 'duress_pin'},
    );
    final sosId = 'sos_duress_${DateTime.now().millisecondsSinceEpoch}';
    final initialEvidence = await _sosEvidenceService
        .buildInitialSosCreatedEvidence(
          sosId: sosId,
          encryptedEvent: encLoc,
          encryptedLocation: encLoc,
          triggerSource: 'duress_pin',
          senderUidOverride: _currentUserUid ?? 'me',
        );
    await api.post('/api/sos-events', <String, dynamic>{
      'sosId': sosId,
      'senderName': _userProfile?.displayName ?? 'Thành viên',
      'familyId': ?myFamily?.id,
      'triggerSource': 'duress_pin',
      'encryptedEvent': encLoc,
      'encryptedLocation': encLoc,
      'nonce': 'duress_${DateTime.now().microsecondsSinceEpoch}',
      if (recipientKeys.isNotEmpty) 'recipientKeys': recipientKeys,
      if (initialEvidence != null) 'initialEvidence': initialEvidence.toJson(),
    });
    return sosId;
  }

  Future<void> _recordCovertDuressAudio(String? sosId) async {
    if (sosId == null || sosId.isEmpty) return;
    final api = _tryGetApi();
    if (api == null) return;
    try {
      final rng = Random.secure();
      final key = Uint8List.fromList(
        List<int>.generate(32, (_) => rng.nextInt(256)),
      );
      final encryptedAudio = await _sosAudioService.recordAndEncrypt(
        sessionKey: key,
      );
      if (encryptedAudio == null) return;
      await api.patch('/api/sos-events/$sosId/audio', <String, dynamic>{
        'encryptedAudio': encryptedAudio.encryptedBase64,
        'audioDurationSec': encryptedAudio.durationSeconds,
        'audioMimeType': encryptedAudio.mimeType,
      });
      unawaited(
        _sosEvidenceService.recordAudioAttached(
          sosId: sosId,
          encryptedAudio: encryptedAudio.encryptedBase64,
        ),
      );
    } catch (_) {
      // Suppress all errors in covert mode
    }
  }

  Future<void> _resolveCovertDuressSos(String? covertSosId) async {
    final api = _tryGetApi();
    if (api != null && covertSosId != null && covertSosId.isNotEmpty) {
      await api.patch('/api/sos-events/$covertSosId', <String, dynamic>{
        'status': 'resolved',
      });
      unawaited(_sosEvidenceService.recordSosResolved(sosId: covertSosId));
    }
  }

  /// Cầu nối tối giản: tải và kiểm chứng toàn vẹn 2 tầng cho chuỗi bằng chứng SOS.
  Future<EvidenceVerificationReport> fetchAndVerifySosEvidence(String sosId) {
    return _sosEvidenceService.fetchAndVerifySosEvidence(sosId);
  }

  /// Người nhận xác nhận đã hỗ trợ sự kiện SOS (chỉ ẩn banner phía người nhận,
  /// tuyệt đối không kết thúc trạng thái SOS của người gặp nạn).
  void dismissIncomingSos({String? sosId}) {
    final targetId = (sosId ?? _activeSos?.sosId ?? '').trim();
    if (targetId.isEmpty || _isMySos) return;

    final removedEntry = _incomingSosEntries.remove(targetId);
    final pendingRemoved = _pendingEmergencies.remove(targetId);
    final isCurrentActive = _activeSos != null && _activeSos!.sosId == targetId;
    if (removedEntry == null && pendingRemoved == null && !isCurrentActive) {
      return;
    }

    _dismissedSosIds.add(targetId);
    final senderName =
        removedEntry?.event.senderName ??
        _activeSos?.senderName ??
        'Thành viên';
    if (isCurrentActive) {
      unawaited(_sosAudioService.stopPlayback());
      _isPlayingSosAudio = false;
      _selectedIncomingSosId = null;
      _syncActiveIncomingSosFromQueue();
    }
    unawaited(
      NotificationService.instance.cancelNotification(targetId.hashCode, tag: 'sos:$targetId'),
    );
    final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
    addAuditLog('$hhmm - Bạn đã xác nhận hỗ trợ sự kiện SOS của "$senderName"');
    notifyListeners();
  }

  /// Tự động xóa cảnh báo SOS khi đối phương đã xác nhận an toàn.
  void clearIncomingSos(String sosId) {
    final cleanId = sosId.trim();
    if (cleanId.isEmpty) return;
    _resolvedSosIds.add(cleanId);

    var changed = _pendingEmergencies.remove(cleanId) != null;
    final removedEntry = _incomingSosEntries.remove(cleanId);
    final isCurrentActive =
        _activeSos != null && _activeSos!.sosId == cleanId && !_isMySos;

    if (removedEntry != null || isCurrentActive) {
      final eventToResolve = removedEntry?.event ?? _activeSos!;
      final resolvedEvent = eventToResolve.resolve();
      final senderName = resolvedEvent.senderName;
      _persistLocal(
        _encryptedLocalDb.saveSosEvent(
          ownerUid: _currentUserUid ?? 'local_guest',
          event: resolvedEvent,
        ),
      );
      if (isCurrentActive) {
        unawaited(_sosAudioService.stopPlayback());
        _isPlayingSosAudio = false;
        _selectedIncomingSosId = null;
        _syncActiveIncomingSosFromQueue();
      }
      unawaited(
        NotificationService.instance.cancelNotification(cleanId.hashCode, tag: 'sos:$cleanId'),
      );
      final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
      addAuditLog('$hhmm - "$senderName" đã an toàn (Cảnh báo SOS kết thúc)');
      changed = true;
    }

    if (changed) {
      notifyListeners();
    }
  }

  Future<void> _handleOwnSosEventPayload({
    required Map<String, dynamic> data,
    required String sosId,
    required String senderUid,
    required String myUid,
    required String status,
  }) async {
    final normalizedStatus = status.trim().toLowerCase();
    final rawTriggerSource = (data['triggerSource'] ?? data['trigger_source'])
        ?.toString()
        .trim()
        .toLowerCase();
    final rawResponders = data['responders'] is List
        ? (data['responders'] as List<dynamic>)
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
        : null;
    final encAudio = (data['encryptedAudio'] as String?)?.trim();
    final audioDuration = (data['audioDurationSec'] as num?)?.toInt();
    final audioMime = data['audioMimeType'] as String?;

    if (normalizedStatus == 'resolved' || normalizedStatus == 'cancelled') {
      _resolvedSosIds.add(sosId);
      if (_myActiveSos != null && _myActiveSos!.sosId == sosId) {
        final resolvedEvent = _myActiveSos!.resolve();
        unawaited(_sosAudioService.cancelRecording());
        unawaited(_sosAudioService.stopPlayback());
        _isRecordingSosAudio = false;
        _isPlayingSosAudio = false;
        _myActiveSos = null;
        _mySosResponders = const [];
        _mySosServerBacked = false;
        _isSosDelivered = false;
        _sosError = null;
        _sosNeedsFamily = false;
        _syncDisplayedActiveSos(fallbackResolvedEvent: resolvedEvent);
        unawaited(
          _foregroundTaskService.syncServiceState(
            isSharingLocation: _isMyLocationSharingEnabled,
            isSosActive: false,
          ),
        );
        _persistLocal(
          _encryptedLocalDb.saveSosEvent(ownerUid: myUid, event: resolvedEvent),
        );
        notifyListeners();
      }
      return;
    }

    if (normalizedStatus != 'active') return;

    // Ràng buộc bảo mật Duress PIN: tuyệt đối không khôi phục hoặc làm lộ SOS ngầm
    // trên Emergency Panel phía người gửi.
    if (rawTriggerSource == 'duress_pin' || sosId.startsWith('sos_duress_')) {
      return;
    }

    if (_resolvedSosIds.contains(sosId)) {
      return;
    }

    // Xử lý idempotent nếu sự kiện này đã là SOS đang hoạt động của chính người gửi
    // (ví dụ REST và WebSocket cùng trả về một sosId).
    if (_myActiveSos != null && _myActiveSos!.sosId == sosId) {
      var changed = false;
      if (!_mySosServerBacked) {
        _mySosServerBacked = true;
        changed = true;
      }
      if (!_isSosDelivered) {
        _isSosDelivered = true;
        changed = true;
      }
      if (_sosError != null) {
        _sosError = null;
        changed = true;
      }
      if (rawResponders != null) {
        _mySosResponders = List<Map<String, dynamic>>.from(rawResponders);
        changed = true;
      }
      if (encAudio != null && encAudio.isNotEmpty && !_myActiveSos!.hasAudio) {
        _myActiveSos = _myActiveSos!.copyWith(
          hasAudio: true,
          audioDurationSec: audioDuration ?? _myActiveSos!.audioDurationSec,
          audioMimeType: audioMime ?? _myActiveSos!.audioMimeType,
        );
        changed = true;
      }
      if (changed) {
        _syncDisplayedActiveSos();
        notifyListeners();
      }
      return;
    }

    // Chỉ khôi phục SOS phía người gửi từ sự kiện server hợp lệ:
    // - Thuộc đúng tài khoản hiện tại (`senderUid == myUid`).
    // - Có nguồn tường minh `dead_man_switch` thông thường (không suy diễn khi thiếu triggerSource).
    if (senderUid != myUid || rawTriggerSource != 'dead_man_switch') {
      return;
    }

    final envelopeCreatedAt = DateTime.tryParse(
      '${data['createdAt'] ?? data['created_at'] ?? ''}',
    );

    // Không để sự kiện cũ ghi đè một SOS mới hơn đang hoạt động của chính mình.
    if (_myActiveSos != null && _myActiveSos!.isActive) {
      if (envelopeCreatedAt == null ||
          !envelopeCreatedAt.isAfter(_myActiveSos!.timestamp)) {
        return;
      }
    }

    final parsedFallbackTs = data['timestamp'] != null
        ? SosEvent.fromJson(<String, dynamic>{'timestamp': data['timestamp']})
              .timestamp
        : null;
    final DateTime activatedAt =
        envelopeCreatedAt ??
        ((parsedFallbackTs != null &&
                parsedFallbackTs.millisecondsSinceEpoch > 0)
            ? parsedFallbackTs
            : DateTime.now());

    final profileName = (_userProfile?.displayName ?? '').trim();
    final envelopeName = (data['senderName'] as String? ?? '').trim();
    final ownerName = profileName.isNotEmpty
        ? profileName
        : (envelopeName.isNotEmpty ? envelopeName : 'Thành viên');

    final restored = SosEvent(
      sosId: sosId,
      senderName: ownerName,
      senderUid: myUid,
      triggerSource: 'dead_man_switch',
      lat: 0.0,
      lng: 0.0,
      isMocked: false,
      timestamp: activatedAt,
      status: SosStatus.active,
      hasAudio: encAudio != null && encAudio.isNotEmpty,
      audioDurationSec: audioDuration,
      audioMimeType: audioMime,
    );

    _myActiveSos = restored;
    _mySosServerBacked = true;
    _mySosResponders = rawResponders != null
        ? List<Map<String, dynamic>>.from(rawResponders)
        : const <Map<String, dynamic>>[];
    _isSosDelivered = true;
    _sosError = null;
    _sosNeedsFamily = false;
    _isRecordingSosAudio = false;
    _syncDisplayedActiveSos();

    if (_restoredOwnSosIds.add(sosId)) {
      final hhmm = DateTime.now().toIso8601String().substring(11, 16);
      addAuditLog(
        '$hhmm - Đã khôi phục trạng thái SOS tự động từ máy chủ ($sosId)',
      );
    }

    notifyListeners();

    if (rawResponders == null) {
      unawaited(_syncRespondersForSos(sosId));
    }
  }

  Future<void> _handleSosEventPayload(Map<String, dynamic> data) async {
    final String sosId = (data['sosId'] ?? data['id'] ?? '').toString().trim();
    if (sosId.isEmpty) return;
    final String senderUid = (data['senderUid'] as String? ?? '').trim();
    final String status = (data['status'] as String? ?? 'active').trim();

    // Chờ xác định đúng tài khoản hiện tại trước khi phân loại sự kiện SOS.
    final String myUid = (_currentUserUid ?? _userProfile?.uid ?? '').trim();
    if (myUid.isEmpty) return;

    final bool isMine =
        (senderUid.isNotEmpty && senderUid == myUid) ||
        (senderUid == 'me' && _isMySos);
    if (isMine) {
      await _handleOwnSosEventPayload(
        data: data,
        sosId: sosId,
        senderUid: senderUid,
        myUid: myUid,
        status: status,
      );
      return;
    }

    if (status.toLowerCase() == 'active') {
      if (_resolvedSosIds.contains(sosId) || _dismissedSosIds.contains(sosId)) {
        return;
      }

      final encAudio = data['encryptedAudio'] as String?;
      final audioDuration = (data['audioDurationSec'] as num?)?.toInt();
      final audioMime = data['audioMimeType'] as String?;
      final senderEmail = data['senderEmail'] as String?;
      final envelopeSenderName = (data['senderName'] as String?)?.trim();
      final envelopeTriggerSource =
          (data['triggerSource'] ?? data['trigger_source'])?.toString().trim();
      final envelopeCreatedAt = DateTime.tryParse(
        '${data['createdAt'] ?? data['created_at'] ?? ''}',
      );
      final rawResponders = data['responders'] is List
          ? (data['responders'] as List<dynamic>)
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
          : null;
      final sessId =
          data['sessionKeyId'] as String? ??
          getCircleRoomId(peerEmail: senderEmail, peerUid: senderUid);

      final recipientKeysMap = data['recipientKeys'] is Map
          ? Map<String, dynamic>.from(data['recipientKeys'] as Map)
          : null;

      final existingEntry = _incomingSosEntries[sosId];
      if (existingEntry == null) {
        final encEvent = (data['encryptedEvent'] as String? ?? '').trim();
        final encLoc = (data['encryptedLocation'] as String? ?? '').trim();
        final isWatchdogNoCiphertext =
            (envelopeTriggerSource == 'dead_man_switch' ||
                envelopeTriggerSource == 'duress_pin') &&
            (encEvent.isEmpty || encEvent == 'E2EE_LOCATION_UNAVAILABLE');

        if (isWatchdogNoCiphertext) {
          final bestName = _pickBestEventSenderName(
            senderUid: senderUid,
            decryptedName: null,
            envelopeName: envelopeSenderName,
          );
          final fallbackEvent = SosEvent(
            sosId: sosId,
            senderName: bestName,
            senderUid: senderUid.isNotEmpty ? senderUid : null,
            triggerSource: envelopeTriggerSource,
            lat: 0,
            lng: 0,
            isMocked: false,
            timestamp: envelopeCreatedAt ?? DateTime.now(),
            status: SosStatus.active,
          );
          _recordTrustedMemberName(senderUid, bestName);
          _registerIncomingSosEvent(
            event: fallbackEvent,
            senderUid: senderUid,
            responders: rawResponders,
          );
          if (rawResponders == null) {
            unawaited(_syncRespondersForSos(sosId));
          }
          return;
        }

        if (encEvent.isNotEmpty && encLoc.isNotEmpty) {
          try {
            final previousCachedPubKey = _userPublicKeyCache[senderUid];
            SosEvent? received;
            try {
              final key = await resolveSosSessionKey(
                targetUid: senderUid,
                senderEmail: senderEmail,
                sessionKeyId: sessId,
                recipientKeys: recipientKeysMap,
              );
              received = await receiveIncomingSos(
                encryptedEventBase64: encEvent,
                encryptedLocationBase64: encLoc,
                key: key,
                sosId: sosId,
                senderUid: senderUid,
                senderName: envelopeSenderName,
                triggerSource: envelopeTriggerSource,
                serverCreatedAt: envelopeCreatedAt,
                responders: rawResponders,
                encryptedAudioBase64: encAudio,
                audioDurationSec: audioDuration,
                audioMimeType: audioMime,
                rethrowMacError: true,
              );
            } on SecretBoxAuthenticationError {
              var retriedWithFreshKey = false;
              if (previousCachedPubKey != null) {
                final freshKey = await resolveSosSessionKey(
                  targetUid: senderUid,
                  senderEmail: senderEmail,
                  sessionKeyId: sessId,
                  recipientKeys: recipientKeysMap,
                  forceRefreshPeerKey: true,
                );
                final refreshedPubKey = _userPublicKeyCache[senderUid];
                if (refreshedPubKey != null &&
                    refreshedPubKey != previousCachedPubKey) {
                  retriedWithFreshKey = true;
                  debugPrint(
                    '[AppState] 🔄 Public Key của $senderUid đã thay đổi — thử giải mã lại gói SOS ($sosId)',
                  );
                  received = await receiveIncomingSos(
                    encryptedEventBase64: encEvent,
                    encryptedLocationBase64: encLoc,
                    key: freshKey,
                    sosId: sosId,
                    senderUid: senderUid,
                    senderName: envelopeSenderName,
                    triggerSource: envelopeTriggerSource,
                    serverCreatedAt: envelopeCreatedAt,
                    responders: rawResponders,
                    encryptedAudioBase64: encAudio,
                    audioDurationSec: audioDuration,
                    audioMimeType: audioMime,
                  );
                }
              }
              if (!retriedWithFreshKey) {
                final String hhmm = DateTime.now().toIso8601String().substring(
                  11,
                  16,
                );
                debugPrint(
                  '[AppState] ⚠️ Từ chối gói tin SOS ($sosId): MAC không khớp',
                );
                addAuditLog(
                  '$hhmm - CẢNH BÁO TẤN CÔNG: từ chối gói tin SOS bị can thiệp dữ liệu '
                  '(MAC không khớp)',
                );
                notifyListeners();
              }
            }
            if (received != null && rawResponders == null) {
              unawaited(_syncRespondersForSos(received.sosId));
            }
          } catch (e) {
            debugPrint('[AppState] Lỗi xử lý gói tin SOS đến ($sosId): $e');
          }
        }
      } else {
        if (rawResponders != null) {
          existingEntry.responders = rawResponders;
          if (_activeSos?.sosId == sosId) {
            _sosResponders = List<Map<String, dynamic>>.from(rawResponders);
            notifyListeners();
          }
        }
        if (encAudio != null &&
            encAudio.isNotEmpty &&
            (existingEntry.audioBytes == null ||
                existingEntry.audioBytes!.isEmpty)) {
          // Bản cập nhật `sos:updated` mang đoạn ghi âm 15s vừa gửi bổ sung sau SOS ban đầu.
          try {
            final previousCachedPubKey = _userPublicKeyCache[senderUid];
            Uint8List audioBytes;
            try {
              final key = await resolveSosSessionKey(
                targetUid: senderUid,
                senderEmail: senderEmail,
                sessionKeyId: sessId,
                recipientKeys: recipientKeysMap,
              );
              audioBytes = await _sosAudioService.decryptAudioBytes(
                encryptedBase64: encAudio,
                sessionKey: key,
              );
            } on SecretBoxAuthenticationError {
              if (previousCachedPubKey == null) rethrow;
              final freshKey = await resolveSosSessionKey(
                targetUid: senderUid,
                senderEmail: senderEmail,
                sessionKeyId: sessId,
                recipientKeys: recipientKeysMap,
                forceRefreshPeerKey: true,
              );
              audioBytes = await _sosAudioService.decryptAudioBytes(
                encryptedBase64: encAudio,
                sessionKey: freshKey,
              );
            }
            final targetEntry = _incomingSosEntries[sosId];
            if (_isDisposed || targetEntry == null) {
              return;
            }
            targetEntry.audioBytes = audioBytes;
            targetEntry.audioDurationSec = audioDuration ?? 15;
            targetEntry.event = targetEntry.event.copyWith(
              hasAudio: true,
              audioDurationSec: targetEntry.audioDurationSec,
              audioMimeType: audioMime ?? 'audio/mp4',
            );
            _syncActiveIncomingSosFromQueue();
            _persistLocal(
              _encryptedLocalDb.saveSosEvent(
                ownerUid: _currentUserUid ?? 'local_guest',
                event: targetEntry.event,
              ),
            );
            notifyListeners();
          } catch (e) {
            debugPrint('[AppState] Lỗi giải mã bản ghi âm SOS bổ sung: $e');
          }
        }
      }
    } else if (status.toLowerCase() == 'resolved' ||
        status.toLowerCase() == 'cancelled') {
      clearIncomingSos(sosId);
    }
  }

  Future<void> _syncRespondersForSos(String sosId) async {
    final api = _tryGetApi();
    if (api == null ||
        _isDisposed ||
        sosId.isEmpty ||
        _syncingResponderSosIds.contains(sosId)) {
      return;
    }
    _syncingResponderSosIds.add(sosId);
    try {
      final resp = await api.get('/api/sos-events/$sosId');
      final raw = resp['responders'] as List<dynamic>? ?? const <dynamic>[];
      final parsed = raw
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final entry = _incomingSosEntries[sosId];
      if (entry != null) {
        entry.responders = parsed;
      }
      if (_myActiveSos?.sosId == sosId) {
        _mySosResponders = parsed;
      }
      if (!_isDisposed && _activeSos?.sosId == sosId) {
        _sosResponders = parsed;
        notifyListeners();
      }
    } catch (_) {
    } finally {
      _syncingResponderSosIds.remove(sosId);
    }
  }

  /// Đồng bộ lại danh sách sự kiện SOS mới nhất từ server (`GET /api/sos-events`).
  Future<void> refreshSosEventsFromServer() async {
    final api = _tryGetApi();
    final myUid = (_currentUserUid ?? _userProfile?.uid ?? '').trim();
    if (api == null || _isDisposed || myUid.isEmpty) return;
    try {
      final resp = await api.get('/api/sos-events');
      final raw = resp['events'] as List<dynamic>? ?? const <dynamic>[];
      for (final item in raw) {
        if (item is Map) {
          await _handleSosEventPayload(Map<String, dynamic>.from(item));
        }
      }
      final ownSosId = _myActiveSos?.sosId;
      if (ownSosId != null && ownSosId.isNotEmpty && _mySosResponders.isEmpty) {
        unawaited(_syncRespondersForSos(ownSosId));
      }
      for (final sosId in _incomingSosEntries.keys.toList(growable: false)) {
        unawaited(_syncRespondersForSos(sosId));
      }
    } catch (e) {
      debugPrint('[AppState] refreshSosEventsFromServer skipped: $e');
    }
  }

  /// Lắng nghe các sự kiện SOS theo thời gian thực từ MySQL Backend + Socket.IO.
  void initSosListener() {
    _sosEventsSub?.cancel();
    final api = _tryGetApi();
    final realtime = _tryGetRealtime();

    if (api != null) {
      unawaited(refreshSosEventsFromServer());
    }

    if (realtime != null) {
      _familyAlertSub?.cancel();
      _familyTaskSub?.cancel();
      _familyDrillSub?.cancel();
      _sosAckSub?.cancel();
      _ghostSub?.cancel();
      _familyAlertSub = realtime
          .events('family:alert')
          .listen(_handleFamilyAlertPayload);
      _familyTaskSub = realtime
          .events('family:task')
          .listen(_handleFamilyTaskPayload);
      if (enableSosDrill && _sosDrillService != null) {
        _familyDrillSub = realtime.events('family:drill').listen((data) {
          unawaited(
            _sosDrillService!.handleIncomingDrillSignal(
              data,
              fallbackFamilyId: myFamily?.id,
            ),
          );
        });
      }
      _sosAckSub = realtime.events('sos:ack').listen(_handleSosAckPayload);
      _ghostSub = realtime.events('ghost:updated').listen(_handleGhostPayload);
      _sosEventsSub = realtime
          .events('sos:updated')
          .listen(
            (data) {
              _handleSosEventPayload(data);
            },
            onError: (Object e) {
              debugPrint('[AppState] Lỗi lắng nghe sos_events: $e');
            },
          );
    }
  }

  // ---------------------------------------------------------------------
  // Nhật ký kiểm toán
  // ---------------------------------------------------------------------

  /// Ghi một dòng vào nhật ký kiểm toán (hiển thị ở `SecurityScreen` / `AuditLogScreen`).
  void addAuditLog(String entry, {LatLng? location, String? memberId}) {
    _auditLogs.insert(0, entry);
    _auditLogLocations.insert(
      0,
      location != null
          ? AuditLogLocationRef(location: location, memberId: memberId)
          : null,
    );
    if (_auditLogs.length > 50) {
      _auditLogs.removeLast();
    }
    if (_auditLogLocations.length > 50) {
      _auditLogLocations.removeLast();
    }
    _persistLocal(
      _encryptedLocalDb.appendSecurityLog(
        ownerUid: _currentUserUid ?? 'local_guest',
        logId:
            'log_${DateTime.now().microsecondsSinceEpoch}_${_auditLogs.length}',
        message: entry,
      ),
    );
    notifyListeners();
  }

  // ---------------------------------------------------------------------
  // Quản lý thành viên Vòng tròn gia đình & Xác thực Hai Chiều (Handshake)
  // ---------------------------------------------------------------------

  /// Gửi lời mời kết nối tới một người thân (Xác thực 2 chiều).
  ///
  /// Theo nguyên lý An toàn thông tin và Bảo vệ dữ liệu nhạy cảm (PII),
  /// vị trí của đối phương KHÔNG ĐƯỢC hiển thị cho đến khi đối phương
  /// chấp thuận ủy quyền chia sẻ vị trí.
  Future<String?> sendInvitation({
    required String name,
    required String relation,
    Color? color,
    LatLng? location,
    String? email,
    String? uid,
  }) async {
    final int count = _familyMembers.length;
    final Color memberColor =
        color ?? memberPalette[count % memberPalette.length];
    final String normalizedEmail = _normalizeEmail(email);

    final currentUser = _userProfile ?? _auth.currentProfile;
    final myEmail = _currentUserEmail ?? _normalizeEmail(currentUser?.email);
    String? peerUid = (uid != null && uid.trim().isNotEmpty && isUidLike(uid))
        ? uid.trim()
        : null;
    String? peerDisplayName;
    String? lookupError;

    if (normalizedEmail.isNotEmpty) {
      if (myEmail.isNotEmpty && normalizedEmail == myEmail) {
        return 'Không thể tự kết nối với chính mình';
      }

      if (peerUid == null) {
        final api = _tryGetApi();
        if (api == null) {
          // Offline / no-backend: fallback đồng bộ ngay lập tức để UI & unit test offline không bị suspend qua microtask.
          peerUid = _uuid.v4();
          peerDisplayName = name.trim().isEmpty ? 'Người thân' : name.trim();
        } else {
          final lookup = await _lookupUserByEmail(normalizedEmail);
          if (lookup.found && lookup.uid != null) {
            peerUid = lookup.uid;
            peerDisplayName = lookup.displayName;
          } else if (!lookup.offline) {
            final String hhmm = DateTime.now().toIso8601String().substring(
              11,
              16,
            );
            addAuditLog(
              '$hhmm - [KẾT NỐI THẤT BẠI] Tài khoản "$normalizedEmail" chưa đăng ký app',
            );
            peerUid = _uuid.v4();
            peerDisplayName = name.trim().isEmpty ? 'Người thân' : name.trim();
            lookupError = 'Tài khoản chưa đăng ký app';
          } else {
            peerUid = _uuid.v4();
            peerDisplayName = name.trim().isEmpty ? 'Người thân' : name.trim();
          }
        }
      }
    } else {
      if (uid != null && uid.trim().isNotEmpty && !isUidLike(uid)) {
        return 'UID của đối phương không hợp lệ';
      }
      peerUid ??= _uuid.v4();
    }

    final resolvedName = (peerDisplayName != null && peerDisplayName.isNotEmpty)
        ? peerDisplayName
        : (name.trim().isEmpty ? 'Người thân' : name.trim());

    // Gán FamilyMemberItem.id = peerUid (UID thật nếu tìm thấy, hoặc UUID tạm khi pending chưa có tài khoản).
    final member = _withSavedNickname(
      FamilyMemberItem(
        id: peerUid!,
        name: resolvedName,
        relation: relation.trim(),
        avatarColor: memberColor,
        isSharing: true,
        battery: null,
        lastUpdated: null,
        location: null,
        email: normalizedEmail.isEmpty ? null : normalizedEmail,
        status: MemberConnectionStatus.pendingOutgoing,
      ),
    );
    // (trạng thái sẽ được nâng lên accepted bên dưới nếu đã vào gia đình)

    // V2: phụ huynh đã có gia đình thì thêm thẳng người thân vào nhà theo
    // vai trò suy từ quan hệ; chưa có gia đình thì giữ trạng thái chờ cục bộ
    // và hướng dẫn tạo gia đình/tạo mã mời ở tab Gia đình.
    var addedToFamily = false;
    final api = _tryGetApi();
    if (api != null &&
        lookupError == null &&
        isFamilyParentAccount &&
        isUidLike(peerUid)) {
      final role = relation.trim().toLowerCase().startsWith('con')
          ? FamilyRole.child
          : FamilyRole.parent;
      final err = await addMemberToFamily(
        uid: peerUid,
        role: role,
        relation: relation.trim(),
      );
      addedToFamily = err == null;
      if (!addedToFamily) {
        debugPrint('[AppState] addMemberToFamily skipped: $err');
      }
    }

    final existing = _familyMembers.indexWhere(
      (element) =>
          element.id == peerUid ||
          (normalizedEmail.isNotEmpty &&
              element.email != null &&
              element.email == normalizedEmail),
    );
    final effectiveMember = addedToFamily
        ? member.copyWith(status: MemberConnectionStatus.accepted)
        : member;
    if (existing == -1) {
      _familyMembers.add(effectiveMember);
    } else {
      _familyMembers[existing] = effectiveMember;
    }

    final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
    addAuditLog(
      '$hhmm - [LỜI MỜI GỬI ĐI] Đã gửi yêu cầu kết nối tới "${member.name}" (${member.relation}) • Vị trí bị khóa cho đến khi đối phương chấp thuận • UID: $peerUid',
    );
    notifyListeners();
    return lookupError;
  }

  /// Nhận được một lời mời kết nối từ người khác đến tài khoản hiện tại.
  void receiveIncomingInvitation({
    required String name,
    required String relation,
    Color? color,
    LatLng? location,
    String? email,
  }) {
    final int count = _familyMembers.length;

    final member = FamilyMemberItem(
      id: _uuid.v4(),
      name: name.trim(),
      relation: relation.trim(),
      avatarColor: color ?? memberPalette[count % memberPalette.length],
      isSharing: true,
      battery: null,
      lastUpdated: null,
      location: null,
      email: email?.trim(),
      status: MemberConnectionStatus.pendingIncoming,
    );

    _familyMembers.add(member);
    final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
    addAuditLog(
      '$hhmm - [YÊU CẦU ĐẾN] Nhận yêu cầu kết nối & theo dõi vị trí từ "${member.name}"',
    );
    notifyListeners();
  }

  static bool matchesInvitationForAcceptance(
    Map<String, dynamic> data, {
    String? currentUserEmail,
    String? currentUserUid,
    required String targetId,
    bool incomingOnly = false,
    bool pendingOnly = false,
  }) {
    final status = (data['status'] ?? 'pending')
        .toString()
        .trim()
        .toLowerCase();
    if (pendingOnly && status != 'pending') {
      return false;
    }
    final normalizedTargetId = targetId.trim();
    final normalizedTargetLower = normalizedTargetId.toLowerCase();
    final fromUid = (data['fromUid'] ?? data['senderUid'])?.toString().trim();
    final toUid = (data['toUid'] ?? data['recipientUid'])?.toString().trim();
    final invitedEmail = (data['toEmail'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    final senderEmail = (data['fromEmail'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    final currentEmail = (currentUserEmail ?? '').trim().toLowerCase();
    final currentUid = (currentUserUid ?? '').trim();

    final isForCurrentUser =
        (currentUid.isNotEmpty && toUid != null && toUid == currentUid) ||
        (currentEmail.isNotEmpty && invitedEmail == currentEmail);
    final isNotSelfSent =
        currentUid.isEmpty || fromUid == null || fromUid != currentUid;

    final incomingMatch =
        isForCurrentUser &&
        isNotSelfSent &&
        ((fromUid != null && fromUid == normalizedTargetId) ||
            senderEmail == normalizedTargetLower);

    if (incomingOnly) {
      return incomingMatch;
    }

    final outgoingMatch =
        currentUid.isNotEmpty &&
        fromUid != null &&
        currentUid == fromUid &&
        ((toUid != null && toUid == normalizedTargetId) ||
            invitedEmail == normalizedTargetLower);

    return incomingMatch || outgoingMatch;
  }

  /// Chấp thuận lời mời kết nối (Phê duyệt quyền chia sẻ vị trí).
  Future<void> acceptInvitation(String id) async {
    final int index = _familyMembers.indexWhere((m) => m.id == id);
    if (index != -1) {
      final old = _familyMembers[index];
      _familyMembers[index] = old.copyWith(
        status: MemberConnectionStatus.accepted,
      );
      final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
      addAuditLog(
        '$hhmm - [ỦY QUYỀN VỊ TRÍ] Đã chấp thuận kết nối & chia sẻ vị trí bảo mật E2EE với "${old.name}"',
      );
    }

    final myUid = _currentUserUid;
    var targetPeerUid = id;
    if (!isUidLike(targetPeerUid) && index != -1) {
      final email = _normalizeEmail(_familyMembers[index].email);
      if (email.isNotEmpty) {
        final lookup = await _lookupUserByEmail(email);
        if (lookup.found && lookup.uid != null) {
          targetPeerUid = lookup.uid!;
        }
      }
    }

    if (myUid != null && myUid.isNotEmpty && targetPeerUid.isNotEmpty) {
      await _addCircleMember(targetPeerUid);
      if (isFamilyParentAccount && isUidLike(targetPeerUid)) {
        await addMemberToFamily(
          uid: targetPeerUid,
          role: FamilyRole.child,
          relation: 'Người thân',
        );
      }
    }
    await syncCircleMembersToFirestore();
    await refreshCircleMembers();
    notifyListeners();
  }

  /// Từ chối lời mời kết nối (Bảo vệ quyền riêng tư).
  Future<void> rejectInvitation(String id) async {
    final int index = _familyMembers.indexWhere((m) => m.id == id);
    if (index != -1) {
      final member = _familyMembers[index];
      _familyMembers.removeAt(index);
      final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
      addAuditLog(
        '$hhmm - [TỪ CHỐI ỦY QUYỀN] Đã từ chối chia sẻ vị trí với "${member.name}"',
      );
    }

    notifyListeners();
  }

  /// Mô phỏng đối phương bấm chấp thuận (chỉ dùng trong debug/test, không mở trên luồng thật).
  void simulatePeerApproval(String id) {
    if (!kDebugMode) {
      debugPrint(
        '[AppState] simulatePeerApproval blocked in production flow for id=$id',
      );
      return;
    }

    final int index = _familyMembers.indexWhere((m) => m.id == id);
    if (index != -1) {
      final old = _familyMembers[index];
      _familyMembers[index] = old.copyWith(
        status: MemberConnectionStatus.accepted,
        lastUpdated: 'Đã kết nối (MÔ PHỎNG)',
      );
      final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
      addAuditLog(
        '$hhmm - [MÔ PHỎNG - XÁC THỰC HAI CHIỀU] Đối phương "${old.name}" đã chấp thuận chia sẻ vị trí E2EE',
      );
      notifyListeners();
    }
  }

  /// Thêm một thành viên gia đình trực tiếp (hỗ trợ tương thích ngược).
  void addFamilyMember({
    required String name,
    required String relation,
    Color? color,
    LatLng? location,
    String? email,
    String? uid,
    MemberConnectionStatus status = MemberConnectionStatus.pendingOutgoing,
    String? photoUrl,
  }) {
    if (status == MemberConnectionStatus.pendingOutgoing) {
      sendInvitation(
        name: name,
        relation: relation,
        color: color,
        location: location,
        email: email,
        uid: uid,
      );
      return;
    }

    final normalizedUid = (uid ?? '').trim();
    if (normalizedUid.isNotEmpty &&
        (!isUidLike(normalizedUid) ||
            isSyntheticMemberUid(normalizedUid, email: email))) {
      final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
      addAuditLog(
        '$hhmm - [GIA ĐÌNH] Bị từ chối UID giả/không hợp lệ: $normalizedUid',
      );
      notifyListeners();
      return;
    }

    final int count = _familyMembers.length;
    final Color memberColor =
        color ?? memberPalette[count % memberPalette.length];
    final memberId = normalizedUid.isNotEmpty ? normalizedUid : _uuid.v4();

    final member = _withSavedNickname(
      FamilyMemberItem(
        id: memberId,
        name: name.trim(),
        relation: relation.trim(),
        avatarColor: memberColor,
        isSharing: true,
        battery: null,
        lastUpdated: status == MemberConnectionStatus.accepted
            ? 'Đã kết nối'
            : null,
        location: null,
        email: email?.trim(),
        status: status,
        photoUrl: photoUrl,
      ),
    );

    final existingIndex = _familyMembers.indexWhere(
      (element) =>
          element.id == memberId ||
          (email != null &&
              email.trim().isNotEmpty &&
              element.email != null &&
              element.email == email.trim()),
    );
    if (existingIndex == -1) {
      _familyMembers.add(member);
    } else {
      final existing = _familyMembers[existingIndex];
      _familyMembers[existingIndex] = member.copyWith(
        location: member.location ?? existing.location,
        battery: member.battery ?? existing.battery,
        photoUrl: photoUrl ?? existing.photoUrl,
      );
    }
    if (photoUrl == null || photoUrl.isEmpty) {
      _lookupPhotoUrl(
        uid: isUidLike(memberId) ? memberId : null,
        email: email,
      ).then((p) {
        if (p != null && p.isNotEmpty) {
          final idx = _familyMembers.indexWhere((m) => m.id == memberId);
          if (idx != -1) {
            _familyMembers[idx] = _familyMembers[idx].copyWith(photoUrl: p);
            notifyListeners();
          }
        }
      });
    }
    final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
    addAuditLog(
      '$hhmm - [GIA ĐÌNH] Đã kết nối thành viên "${member.name}" (${member.relation}) • Trao đổi khóa E2EE thành công',
    );
    _syncGlobalChatListeners();
    notifyListeners();
  }

  String? _myPairingCode;
  String? get myPairingCode => _myPairingCode;

  /// Tạo mã mời 6 số vào gia đình (TTL 10 phút, dùng một lần).
  /// Chưa có gia đình thì tạo gia đình mặc định để người dùng là phụ huynh.
  /// Không có máy chủ (offline/test cục bộ) thì sinh mã cục bộ và ghi rõ
  /// trong nhật ký là chưa kết nối — mã đó không dùng được với backend thật.
  Future<String> generatePairingCode({String role = FamilyRole.child}) async {
    final api = _tryGetApi();
    if (api == null) {
      final code = (100000 + Random.secure().nextInt(900000)).toString();
      _myPairingCode = code;
      final hhmm = DateTime.now().toIso8601String().substring(11, 16);
      addAuditLog(
        '$hhmm - [MÃ MỜI] Đã tạo mã cục bộ $code (chưa kết nối máy chủ, hết hạn sau 10 phút)',
      );
      notifyListeners();
      return code;
    }
    if (!hasFamily) {
      final err = await createFamily('Gia đình của bạn');
      if (err != null) throw StateError(err);
    }
    if (!isFamilyParentAccount) {
      throw StateError('Chỉ phụ huynh mới tạo được mã mời thêm thành viên');
    }
    final invite = await createFamilyInvite(role: role);
    final code = invite.code;
    if (code == null || code.isEmpty) {
      // Không lưu mã khi máy chủ từ chối để UI không hiện mã không dùng được.
      throw StateError(invite.error ?? 'Không tạo được mã mời');
    }
    _myPairingCode = code;
    final hhmm = DateTime.now().toIso8601String().substring(11, 16);
    addAuditLog(
      '$hhmm - [MÃ MỜI] Đã tạo mã mời vào gia đình: $code (hết hạn sau 10 phút)',
    );
    notifyListeners();
    return code;
  }

  /// Tham gia gia đình bằng mã mời 6 số (`POST /api/families/join`).
  /// Mã sai/hết hạn/đã dùng hoặc đã là thành viên đều trả false.
  Future<bool> connectWithPairingCode({
    required String code,
    String? memberName,
  }) async {
    final cleanCode = code.trim();
    if (!RegExp(r'^\d{6}$').hasMatch(cleanCode)) return false;
    final api = _tryGetApi();
    if (api == null) return false;
    final err = await joinFamilyWithCode(cleanCode);
    if (err != null) {
      debugPrint('[AppState] connectWithPairingCode join failed: $err');
      return false;
    }
    final family = myFamily;
    if (family != null) {
      for (final fm in family.members) {
        if (fm.uid == _currentUserUid) continue;
        addFamilyMember(
          name: fm.displayName,
          relation: fm.relation ?? fm.roleLabel,
          email: fm.email,
          uid: fm.uid,
          photoUrl: fm.photoUrl,
          status: MemberConnectionStatus.accepted,
        );
      }
    }
    await refreshCircleMembers();
    _syncGlobalChatListeners();
    final hhmm = DateTime.now().toIso8601String().substring(11, 16);
    addAuditLog(
      '$hhmm - [MÃ MỜI] Đã tham gia gia đình "${family?.name ?? ''}" bằng mã mời 6 số',
    );
    return true;
  }

  /// Đồng bộ vòng tròn gia đình. Backend V2 lấy thành viên từ gia đình;
  /// chỉ còn ghi qua [circleMembersWriter] khi được tiêm (kiểm thử).
  Future<void> syncCircleMembersToFirestore() async {
    final myUid = _currentUserUid;
    if (myUid == null || myUid.isEmpty) return;

    startIncomingCallListener();

    final syncedUids = <String>{};
    for (final m in List<FamilyMemberItem>.from(_familyMembers)) {
      if (m.status != MemberConnectionStatus.accepted) continue;
      String? peerUid = isUidLike(m.id) ? m.id : null;
      if (peerUid == null && m.email != null && m.email!.isNotEmpty) {
        final lookup = await _lookupUserByEmail(_normalizeEmail(m.email));
        if (lookup.found && lookup.uid != null) {
          peerUid = lookup.uid;
        }
      }
      if (peerUid != null && syncedUids.add(peerUid)) {
        await _addCircleMember(peerUid);
      }
    }
    if (syncedUids.isNotEmpty) {
      debugPrint(
        '[AppState] syncCircleMembersToFirestore hoàn tất: $syncedUids',
      );
      _syncGlobalChatListeners();
    }
  }

  /// Xóa thành viên khỏi gia đình theo ID.
  ///
  /// Thành viên thật trong gia đình: phụ huynh gọi
  /// `DELETE /api/families/:familyId/members/:uid` và chỉ xóa cục bộ khi
  /// máy chủ xác nhận (tôn trọng GUARDIAN_LOCKED/LAST_PARENT). Thành viên
  /// chờ cục bộ chỉ xóa ở máy này.
  Future<void> removeFamilyMember(String id) async {
    final int index = _familyMembers.indexWhere(
      (m) =>
          m.id == id ||
          (_normalizeEmail(m.email) == _normalizeEmail(id) &&
              _normalizeEmail(m.email).isNotEmpty),
    );
    if (index == -1) return;
    final member = _familyMembers[index];
    final targetUid = isUidLike(member.id)
        ? member.id
        : (isUidLike(id) ? id : null);
    final family = myFamily;
    if (family != null &&
        targetUid != null &&
        family.hasMember(targetUid) &&
        targetUid != _currentUserUid) {
      final err = await removeMemberFromFamily(targetUid);
      if (err != null) {
        addAuditLog('[GIA ĐÌNH] Không xóa được thành viên: $err');
        throw StateError(err);
      }
    } else if (circleMembersWriter != null) {
      await _removeCircleMember(member.id.isNotEmpty ? member.id : id);
    }
    _familyMembers.removeWhere((m) => m.id == member.id);
    _syncGlobalChatListeners();
    final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
    addAuditLog(
      '$hhmm - [GIA ĐÌNH] Đã ngắt kết nối thành viên "${member.name}" khỏi gia đình',
    );
    notifyListeners();
  }

  @visibleForTesting
  void markMemberGuardedForTest(String memberId, {bool guarded = true}) {
    final idx = _familyMembers.indexWhere((m) => m.id == memberId);
    if (idx != -1) {
      _familyMembers[idx] = _familyMembers[idx].copyWith(
        isGuardedByMember: guarded,
        canViewMyLocation: guarded
            ? true
            : _familyMembers[idx].canViewMyLocation,
      );
      notifyListeners();
    }
  }

  void markOutgoingGuardianForTest(
    String memberId, {
    bool isGuardian = true,
    bool locked = true,
    String status = 'active',
  }) {
    final idx = _familyMembers.indexWhere((m) => m.id == memberId);
    if (idx != -1) {
      _familyMembers[idx] = _familyMembers[idx].copyWith(
        isGuardian: isGuardian,
        outgoingGuardianLocked: locked,
        outgoingGuardianStatus: status,
      );
      notifyListeners();
    }
  }

  /// Bật / tắt quyền cho phép một thành viên xem vị trí của mình.
  /// Nếu thành viên này là Phụ huynh đang giám hộ (`isGuardedByMember == true`),
  /// không thể tắt chia sẻ vị trí.
  Future<bool> toggleMemberSharing(String id, bool canView) async {
    final int index = _familyMembers.indexWhere((m) => m.id == id);
    if (index == -1) return false;
    final old = _familyMembers[index];
    if (old.isGuardedByMember && !canView) {
      final hhmm = DateTime.now().toIso8601String().substring(11, 16);
      addAuditLog(
        '$hhmm - [BẢO VỆ GIÁM HỘ] Không thể tắt chia sẻ vị trí với Phụ huynh "${old.displayName}"',
      );
      return false;
    }

    _familyMembers[index] = old.copyWith(
      isSharing: canView,
      clearLocation: !canView,
      canViewMyLocation: canView,
    );
    final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
    addAuditLog(
      '$hhmm - [QUYỀN RIÊNG TƯ] ${canView ? "Bật" : "Tắt"} chia sẻ vị trí với "${old.name}"',
    );
    notifyListeners();

    final api = _tryGetApi();
    if (api != null && isUidLike(id)) {
      try {
        await api.updateMemberPrivacy(id, canViewLocation: canView);
      } on BackendApiException catch (e) {
        if (e.statusCode == 403) {
          _familyMembers[index] = old;
          notifyListeners();
          return false;
        }
      } catch (e) {
        debugPrint('[AppState] updateMemberPrivacy error: $e');
      }
    }
    return true;
  }

  Future<void> updateMemberRelationSettings({
    required String memberUid,
    required String relation,
    required bool isGuardian,
    required bool alertEnabled,
  }) async {
    final api = _tryGetApi();
    if (api != null) {
      await api.updateCircleMemberSettings(
        memberUid,
        relation: relation,
        isGuardian: isGuardian,
        alertEnabled: alertEnabled,
      );
    }
    final idx = _familyMembers.indexWhere((m) => m.id == memberUid);
    if (idx != -1) {
      final old = _familyMembers[idx];
      _familyMembers[idx] = old.copyWith(
        relation: relation,
        isGuardian: isGuardian,
        alertEnabled: alertEnabled,
        outgoingGuardianStatus: isGuardian
            ? old.outgoingGuardianStatus
            : 'none',
        outgoingGuardianLocked: isGuardian ? old.outgoingGuardianLocked : false,
      );
      if (!isGuardian && _currentUserUid != null) {
        _guardianSafeZones = _guardianSafeZones
            .where(
              (z) =>
                  !(z.guardianUid == _currentUserUid &&
                      z.targetUid == memberUid),
            )
            .toList();
      }
      notifyListeners();
    }
  }

  /// Chỉ Người giám hộ mới có quyền hủy tư cách giám hộ (hoặc hủy yêu cầu đang chờ)
  /// đối với thành viên [targetUid]. Người được giám hộ không thể gọi để tự gỡ giám hộ.
  Future<void> revokeGuardianRole(String targetUid) async {
    final idx = _familyMembers.indexWhere((m) => m.id == targetUid);
    final existing = idx != -1 ? _familyMembers[idx] : null;
    final canRevokeLocally = existing == null
        ? true
        : (existing.isGuardian ||
              existing.outgoingGuardianLocked ||
              existing.outgoingGuardianStatus == 'active' ||
              existing.outgoingGuardianStatus == 'pending');
    if (!canRevokeLocally) {
      throw StateError(
        existing.isGuardedByMember
            ? 'Người được giám hộ không thể hủy tư cách của Người giám hộ.'
            : 'Bạn không phải Người giám hộ của thành viên này.',
      );
    }

    final api = _tryGetApi();
    if (api != null) {
      await api.revokeGuardian(targetUid);
    }

    if (idx != -1) {
      final old = _familyMembers[idx];
      _familyMembers[idx] = old.copyWith(
        isGuardian: false,
        alertEnabled: false,
        outgoingGuardianStatus: 'none',
        outgoingGuardianLocked: false,
      );
    }
    if (_currentUserUid != null) {
      _guardianSafeZones = _guardianSafeZones
          .where(
            (z) =>
                !(z.guardianUid == _currentUserUid && z.targetUid == targetUid),
          )
          .toList();
    }
    final memberName = existing?.displayName ?? 'thành viên';
    final hhmm = DateTime.now().toIso8601String().substring(11, 16);
    addAuditLog('$hhmm - Bạn đã hủy tư cách người giám hộ cho "$memberName"');
    notifyListeners();

    if (api != null) {
      await refreshCircleMembers();
      await syncGuardianSafeZones();
    }
  }

  Future<void> requestGuardianRole(String targetUid) async {
    final api = _tryGetApi();
    if (api == null) return;
    final resp = await api.requestGuardian(targetUid);
    final guardian = resp['guardian'] as Map<String, dynamic>?;
    final status = (guardian?['guardianStatus'] as String?) ?? 'pending';
    final locked = guardian?['guardianLocked'] == true;
    final idx = _familyMembers.indexWhere((m) => m.id == targetUid);
    if (idx != -1) {
      _familyMembers[idx] = _familyMembers[idx].copyWith(
        isGuardian: true,
        outgoingGuardianStatus: status,
        outgoingGuardianLocked: locked,
      );
      notifyListeners();
    }
    unawaited(refreshCircleMembers());
  }

  Future<void> respondGuardianRequest(String guardianUid, bool accept) async {
    final api = _tryGetApi();
    if (api == null) return;
    await api.respondGuardian(guardianUid, accept: accept);
    final idx = _familyMembers.indexWhere((m) => m.id == guardianUid);
    if (idx != -1) {
      _familyMembers[idx] = _familyMembers[idx].copyWith(
        guardianStatus: accept ? 'active' : 'none',
        isGuardedByMember: accept,
        canViewMyLocation: accept
            ? true
            : _familyMembers[idx].canViewMyLocation,
      );
      notifyListeners();
    }
    await refreshCircleMembers();
    await syncGuardianSafeZones();
  }

  Future<Geofence> saveGuardianSafeZone({
    required String targetUid,
    required String zoneName,
    required String zoneType,
    required double lat,
    required double lng,
    required double radiusKm,
    String? zoneId,
    bool isActive = true,
    int cooldownMinutes = 5,
    int maxOutsideMinutes = 0,
  }) async {
    final api = _tryGetApi();
    final myUid = _currentUserUid;
    if (api == null || myUid == null || myUid.isEmpty) {
      throw StateError('Chưa kết nối Backend hoặc chưa đăng nhập.');
    }
    if (!hasFamily) {
      throw StateError(
        'Hãy tạo hoặc tham gia gia đình trước khi tạo vùng an toàn',
      );
    }
    if (!isFamilyParentAccount) {
      throw StateError('Chỉ phụ huynh mới tạo được vùng an toàn cho con');
    }
    if (!isFamilyMemberUid(targetUid) && targetUid != myUid) {
      throw StateError('Chỉ tạo vùng an toàn cho thành viên trong gia đình');
    }
    final roomId = getCircleRoomId(peerUid: targetUid);
    var resolved = await resolveSosSessionKeyWithMode(
      targetUid: targetUid,
      sessionKeyId: roomId,
    );
    if (isUidLike(targetUid) && resolved.mode != SessionKeyMode.e2eeX25519) {
      await refreshCircleMembers();
      resolved = await resolveSosSessionKeyWithMode(
        targetUid: targetUid,
        sessionKeyId: roomId,
      );
      if (resolved.mode != SessionKeyMode.e2eeX25519) {
        throw StateError(
          'Chưa đồng bộ được khóa bảo mật E2EE X25519 của thành viên này. Vui lòng thử lại sau vài giây.',
        );
      }
    }
    final keyBytes = resolved.keyBytes;
    final encryptedZone = await _crypto.encryptLocationPayload(
      lat: lat,
      lng: lng,
      key: SecretKey(keyBytes),
      extra: {
        'radiusKm': radiusKm,
        'zoneType': zoneType,
        'maxOutsideMinutes': maxOutsideMinutes,
      },
    );
    final Map<String, dynamic> resp;
    if (zoneId != null && zoneId.isNotEmpty) {
      resp = await api.updateSafeZone(
        zoneId,
        zoneName: zoneName,
        zoneType: zoneType,
        encryptedZone: encryptedZone,
        radiusKm: radiusKm,
        cooldownMinutes: cooldownMinutes,
        maxOutsideMinutes: maxOutsideMinutes,
        isActive: isActive,
      );
    } else {
      resp = await api.saveSafeZone(
        targetUid: targetUid,
        zoneName: zoneName,
        zoneType: zoneType,
        encryptedZone: encryptedZone,
        radiusKm: radiusKm,
        cooldownMinutes: cooldownMinutes,
        maxOutsideMinutes: maxOutsideMinutes,
        isActive: isActive,
        familyId: myFamily?.id,
      );
    }
    final raw = resp['zone'] as Map<String, dynamic>?;
    final savedZone = Geofence(
      id:
          (raw?['zoneId'] ??
                  zoneId ??
                  'zone_${DateTime.now().millisecondsSinceEpoch}')
              .toString(),
      name: zoneName,
      centerLatitude: lat,
      centerLongitude: lng,
      radiusMeters: radiusKm * 1000.0,
      radiusKm: radiusKm,
      isEnabled: isActive,
      guardianUid: myUid,
      targetUid: targetUid,
      zoneType: zoneType,
      cooldownMinutes: cooldownMinutes,
      maxOutsideMinutes: maxOutsideMinutes,
    );
    final idx = _guardianSafeZones.indexWhere((z) => z.id == savedZone.id);
    if (idx == -1) {
      _guardianSafeZones = [savedZone, ..._guardianSafeZones];
    } else {
      final copy = List<Geofence>.from(_guardianSafeZones);
      copy[idx] = savedZone;
      _guardianSafeZones = copy;
    }
    _parentWatchLastAlertByZone.remove(savedZone.id);
    _parentWatchZoneOutside.remove(savedZone.id);
    _parentWatchOutsideSinceByZone.remove(savedZone.id);
    _childOutsideSinceByZone.remove(savedZone.id);
    final targetMember = findMemberById(targetUid);
    if (targetMember != null && targetMember.location != null) {
      _evaluateParentWatchSafeZones(
        memberUid: targetUid,
        member: targetMember,
        position: targetMember.location!,
        observedAt: DateTime.now(),
      );
    }
    notifyListeners();
    return savedZone;
  }

  Future<void> toggleGuardianSafeZoneActive(
    String zoneId,
    bool isActive,
  ) async {
    final api = _tryGetApi();
    if (api != null) {
      await api.updateSafeZone(zoneId, isActive: isActive);
    }
    String? targetUid;
    _guardianSafeZones = _guardianSafeZones.map((z) {
      if (z.id == zoneId) {
        targetUid = z.targetUid;
        return z.copyWith(isEnabled: isActive);
      }
      return z;
    }).toList();
    _parentWatchLastAlertByZone.remove(zoneId);
    _parentWatchZoneOutside.remove(zoneId);
    if (targetUid != null && targetUid!.isNotEmpty) {
      final targetMember = findMemberById(targetUid!);
      if (targetMember != null && targetMember.location != null) {
        _evaluateParentWatchSafeZones(
          memberUid: targetUid!,
          member: targetMember,
          position: targetMember.location!,
          observedAt: DateTime.now(),
        );
      }
    }
    notifyListeners();
  }

  Future<void> deleteGuardianSafeZone(String zoneId) async {
    final api = _tryGetApi();
    if (api != null) {
      await api.deleteSafeZone(zoneId);
    }
    _guardianSafeZones = _guardianSafeZones
        .where((z) => z.id != zoneId)
        .toList();
    notifyListeners();
  }

  // ---------------------------------------------------------------------
  // Gọi thoại E2EE (signaling Firestore `calls/{callId}`)
  // ---------------------------------------------------------------------

  /// Bắt đầu một cuộc gọi thoại bảo mật (chuyển sang trạng thái `ringing`).
  ///
  /// Trả về [CallSession] đã khởi tạo, hoặc `null` nếu thiếu thông tin
  /// định danh hai bên (không thể tạo phiên gọi hợp lệ).
  Future<CallSession?> startVoiceCall({
    required String receiverUid,
    required String receiverName,
    String? receiverPhotoUrl,
    String? callerName,
    String? callerPhotoUrl,
    CallType type = CallType.voice,
  }) async {
    final myUid = (_currentUserUid ?? _userProfile?.uid ?? '').trim();
    final peerUid = receiverUid.trim();
    if (myUid.isEmpty || peerUid.isEmpty || myUid == peerUid) {
      debugPrint('[AppState] startVoiceCall bị bỏ qua: thiếu UID hợp lệ.');
      return null;
    }

    final callId = _uuid.v4();
    final session = await _callService.startCall(
      callId: callId,
      callerUid: myUid,
      callerName: (callerName ?? _userProfile?.displayName ?? 'Người gọi')
          .trim(),
      receiverUid: peerUid,
      receiverName: receiverName.trim(),
      callerPhotoUrl: callerPhotoUrl,
      receiverPhotoUrl: receiverPhotoUrl,
      type: type,
    );

    _activeCallSession = session;
    _attachCallListener(callId);
    notifyListeners();
    return session;
  }

  /// Nhận cuộc gọi đến → trạng thái `connected`.
  Future<void> acceptActiveCall() async {
    final session = _activeCallSession;
    if (session == null) return;
    await _callService.acceptCall(session.callId);
    _activeCallSession = session.copyWith(
      status: CallStatus.connected,
      connectedAt: DateTime.now(),
    );
    _attachCallListener(session.callId);
    notifyListeners();
  }

  /// Tiếp nhận một cuộc gọi đến làm phiên hoạt động (để UI mở màn hình
  /// nhận cuộc gọi và nút Nhận / Từ chối hoạt động).
  void adoptIncomingCall(CallSession session) {
    _activeCallSession = session;
    _attachCallListener(session.callId);
    notifyListeners();
  }

  /// Từ chối cuộc gọi đến → trạng thái `rejected`.
  Future<void> rejectActiveCall() async {
    final session = _activeCallSession;
    if (session == null) return;
    await _callService.rejectCall(session.callId);
    _clearActiveCall();
  }

  /// Kết thúc cuộc gọi đang diễn ra → trạng thái `ended`.
  Future<void> endActiveCall() async {
    final session = _activeCallSession;
    if (session == null) return;
    await _callService.endCall(session.callId);
    _clearActiveCall();
  }

  /// Xoá phiên gọi hiện tại khỏi bộ nhớ (không ghi Firestore).
  void _clearActiveCall() {
    _activeCallSub?.cancel();
    _activeCallSub = null;
    _activeCallSession = null;
    notifyListeners();
  }

  /// Lắng nghe trạng thái của phiên gọi hiện tại để đồng bộ realtime:
  /// bên kia bấm kết thúc / từ chối thì màn hình Call Screen tự đóng.
  void _attachCallListener(String callId) {
    _activeCallSub?.cancel();
    _activeCallSub = _callService
        .listenCallSession(callId)
        .listen(
          (session) {
            _activeCallSession = session;
            // Phiên đã kết thúc → dọn dẹp listener để không giữ tài nguyên.
            if (session.isTerminal) {
              _activeCallSub?.cancel();
              _activeCallSub = null;
              _activeCallSession = null;
            }
            notifyListeners();
          },
          onError: (Object e) {
            debugPrint('[AppState] listenCallSession lỗi: $e');
          },
        );
  }

  /// Bắt đầu lắng nghe các cuộc gọi đến cho tài khoản hiện tại.
  ///
  /// Gọi lại an toàn (đã có listener thì không tạo mới) — tránh nhân bộn
  /// Firestore listener khi màn hình được mở nhiều lần.
  void startIncomingCallListener() {
    if (_incomingCallsSub != null) return;
    final myUid = (_currentUserUid ?? _userProfile?.uid ?? '').trim();
    if (myUid.isEmpty) return;

    debugPrint('[AppState] 📞 Bắt đầu lắng nghe cuộc gọi đến cho UID: $myUid');
    _incomingCallsSub = _callService
        .listenIncomingCalls(myUid)
        .listen(
          (calls) {
            debugPrint(
              '[AppState] 🔔 Nhận sự kiện cuộc gọi đến: ${calls.length} cuộc gọi',
            );
            _incomingCalls
              ..clear()
              ..addAll(calls);
            notifyListeners();
          },
          onError: (Object e) {
            debugPrint('[AppState] listenIncomingCalls lỗi: $e');
          },
        );
  }

  /// Ngừng lắng nghe cuộc gọi đến (tiết kiệm pin khi không cần).
  void stopIncomingCallListener() {
    _incomingCallsSub?.cancel();
    _incomingCallsSub = null;
    _incomingCalls.clear();
  }

  // ---------------------------------------------------------------------
  // Bảo mật & Toàn vẹn thiết bị
  // ---------------------------------------------------------------------

  /// Nạp trạng thái bật/tắt khoá sinh trắc học đã lưu từ SecureStorage.
  Future<void> loadSensitiveDataLockSetting() async {
    final enabled = await _storage.getSensitiveDataLockEnabled();
    if (_isDisposed || _hasExplicitSensitiveLockUpdate) return;
    if (_sensitiveDataLockEnabled != enabled) {
      _sensitiveDataLockEnabled = enabled;
      notifyListeners();
    }
  }

  /// Bật/tắt khoá sinh trắc học cho vùng dữ liệu nhạy cảm và lưu bền vững.
  Future<void> setSensitiveDataLock(bool enabled) async {
    _hasExplicitSensitiveLockUpdate = true;
    _sensitiveDataLockEnabled = enabled;
    notifyListeners();
    await _storage.saveSensitiveDataLockEnabled(enabled);
  }

  /// Bật/tắt cờ chống chụp màn hình (gọi native FLAG_SECURE).
  Future<void> setFlagSecure(bool enabled) async {
    await _flagSecure.setEnabled(enabled);
    if (_isDisposed) return;
    await refreshTamperReport();
    if (!_isDisposed) notifyListeners();
  }

  Future<void> loadFlagSecureSetting() async {
    await _flagSecure.initialize();
    if (!_isDisposed) notifyListeners();
  }

  /// Làm mới báo cáo toàn vẹn thiết bị (root, GPS giả lập, FLAG_SECURE).
  Future<TamperReport> refreshTamperReport() async {
    final report = await _tamper.inspect(
      position: _lastPosition,
      screenCaptureProtected: _flagSecure.applied,
    );
    _tamperReport = report;
    if (!_isDisposed) notifyListeners();
    return report;
  }

  /// Đăng nhập bằng Google + Tự động sinh/nạp cặp khóa X25519 Keystore.
  Future<bool> signInWithGoogle() async {
    _isAuthLoading = true;
    notifyListeners();
    try {
      final profile = await _auth.signInWithGoogle();
      if (profile != null) {
        _userProfile = profile;
        _syncCurrentUserInvitationState(profile);
        addAuditLog(
          '[XÁC THỰC] Đăng nhập Google: ${profile.email} • Khóa X25519 Keystore: ${profile.publicKeyFingerprint}',
        );
        return true;
      }
      return false;
    } catch (e) {
      addAuditLog('[CẢNH BÁO] Đăng nhập Google thất bại: $e');
      rethrow;
    } finally {
      _isAuthLoading = false;
      notifyListeners();
    }
  }

  /// Đăng xuất tài khoản người dùng.
  Future<void> signOut() async {
    final email = _userProfile?.email ?? 'Người dùng';
    final prevUid = _currentUserUid;
    if (prevUid != null) {
      await _pushService.unregister(prevUid);
      await NotificationService.instance.clearSessionAlerts();
    }
    unawaited(_sosAudioService.cancelRecording());
    unawaited(_sosAudioService.stopPlayback());
    _isRecordingSosAudio = false;
    _isPlayingSosAudio = false;
    _incomingSosAudioBytes = null;
    _incomingSosAudioDurationSec = null;
    if (prevUid != null && prevUid.isNotEmpty) {
      _persistLocal(_encryptedLocalDb.clearOwnerData(prevUid));
    }
    _deviceMdm.resetSessionState();
    _protectionHealthService.clearSession();
    _trustCircleService?.clearSession();
    _sosDrillService?.clearSession();
    try {
      await _emergencyMedicalCardService.wipe();
    } catch (_) {}
    unawaited(_deadManSwitchService.resetLocalSession());
    unawaited(_foregroundTaskService.stop());
    _clearCurrentUserInvitationState();
    _elderCheckinsToday = const [];
    _locationAccessLogs = const [];
    _clearMedicationReminders();
    _userPublicKeyCache.clear();
    _trustedUserNameCache.clear();
    _hydratingSenderUids.clear();
    _chatKeyCache.clear();
    _chatKeyModeCache.clear();
    _activeDirectionRoute = null;
    _focusedLocation = null;
    _focusedMemberId = null;
    _selectedNavIndex = 0;
    _isDemoSessionActive = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefDemoEmail);
      await prefs.remove(_prefDemoName);
      await prefs.remove(_prefDemoUid);
    } catch (_) {}
    await _biometric.lock();
    HttpBackendApiClient.shared.setDemoToken(null);
    SocketIoRealtimeService.shared.setDemoToken(null);
    await _auth.signOut();
    _userProfile = null;
    addAuditLog('[XÁC THỰC] Đã đăng xuất tài khoản: $email');
  }

  /// Đăng nhập tài khoản kiểm thử (hỗ trợ nhập email & tên để kiểm thử nhanh
  /// nhiều tài khoản trên thiết bị, tự động nạp/sinh khóa Keystore X25519).
  Future<UserSecurityProfile> signInWithTestAccount({
    required String email,
    required String displayName,
    String? uid,
  }) async {
    _isAuthLoading = true;
    notifyListeners();
    try {
      final normalizedEmail = email.trim().toLowerCase();
      final demoMatch = RegExp(r'^m([1-9]|[1-4][0-9]|50)@gmail\.com$')
          .firstMatch(normalizedEmail);
      final sanitizedEmail = normalizedEmail.replaceAll(
        RegExp(r'[^a-z0-9]'),
        '',
      );
      final rawTestUid = 'testUid$sanitizedEmail';
      final safeUid =
          uid ??
          (demoMatch != null
              ? 'demo_m${demoMatch.group(1)}'
              : (rawTestUid.length >= 20
                    ? rawTestUid
                    : rawTestUid.padRight(20, '0')));

      if (demoMatch != null) {
        final demoKeyPair = await _crypto.generateDeterministicDemoKeyPair(
          safeUid,
        );
        final pubB64 = await _crypto.exportPublicKey(demoKeyPair);
        final privB64 = await _crypto.exportPrivateKey(demoKeyPair);
        await _storage.saveUserPrivateKey(safeUid, privB64);
        await _storage.saveUserPublicKey(safeUid, pubB64);
      }

      final prevDemoActive = _isDemoSessionActive;
      _isDemoSessionActive = true;
      HttpBackendApiClient.shared.setDemoToken('demo:$safeUid');
      SocketIoRealtimeService.shared.setDemoToken('demo:$safeUid');

      final UserSecurityProfile profile;
      try {
        profile = await _auth.provisionOrLoadUserKeys(
          uid: safeUid,
          displayName: displayName.trim().isEmpty
              ? (demoMatch != null
                    ? 'Thành viên M${demoMatch.group(1)}'
                    : 'Người dùng kiểm thử')
              : displayName.trim(),
          email: normalizedEmail,
        );
      } catch (_) {
        _isDemoSessionActive = prevDemoActive;
        rethrow;
      }
      _userProfile = profile;
      if (BackendConfig.allowDemoAuth) {
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_prefDemoEmail, profile.email);
          await prefs.setString(_prefDemoName, profile.displayName);
          await prefs.setString(_prefDemoUid, profile.uid);
        } catch (_) {}
      }
      _syncCurrentUserInvitationState(profile);
      addAuditLog(
        '[XÁC THỰC] Đăng nhập tài khoản kiểm thử: ${profile.email} • Khóa X25519 Keystore: ${profile.publicKeyFingerprint}',
      );
      return profile;
    } finally {
      _isAuthLoading = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _flagSecure.dispose();
    try {
      FlutterForegroundTask.removeTaskDataCallback(_onForegroundTaskData);
    } catch (_) {}
    _deadManSwitchService.dispose();
    _externalSosTriggerService.dispose();
    _offlineSmsService.dispose();
    _protectionHealthService.removeListener(_onProtectionHealthChanged);
    _protectionHealthService.dispose();
    _fallCrashService.removeListener(_onFallCrashChanged);
    _fallCrashService.dispose();
    _emergencyMedicalCardService.removeListener(_onMedicalCardChanged);
    _emergencyMedicalCardService.dispose();
    if (_trustCircleService != null) {
      _trustCircleService!.removeListener(_onTrustCircleChanged);
      _trustCircleService!.dispose();
    }
    if (_sosDrillService != null) {
      _sosDrillService!.removeListener(_onSosDrillChanged);
      _sosDrillService!.dispose();
    }
    _lifecycleListener?.dispose();
    _biometric.removeListener(_onBiometricStateChanged);
    _pushService.dispose();
    unawaited(_sosAudioService.dispose());
    _authSub?.cancel();
    _idTokenSub?.cancel();
    _cancelFamilyAlertBannerTimer();
    _circleSyncRetryTimer?.cancel();
    _circleSyncRetryTimer = null;
    _locationHeartbeatTimer?.cancel();
    _locationHeartbeatTimer = null;
    _privacyExpiry?.cancel();
    _privacyNoticeSub?.cancel();
    _familyUpdatedSub?.cancel();
    _familyInviteUsedSub?.cancel();
    _familyInvitationSub?.cancel();
    _socketConnectedSub?.cancel();
    _deviceCommandSub?.cancel();
    _sosEventsSub?.cancel();
    _locationsSub?.cancel();
    _geofenceEventsSub?.cancel();
    _safeZoneUpdatedSub?.cancel();
    _safeZoneDeletedSub?.cancel();
    _circleMemberUpdatedSub?.cancel();
    _circleMemberRemovedSub?.cancel();
    _circlePrivacyUpdatedSub?.cancel();
    _guardianRequestSub?.cancel();
    _journeyUpdatedSub?.cancel();
    _familyAlertSub?.cancel();
    _familyTaskSub?.cancel();
    _familyDrillSub?.cancel();
    _sosAckSub?.cancel();
    _ghostSub?.cancel();
    _globalPositionSub?.cancel();
    for (final sub in _chatSubscriptions.values) {
      sub.cancel();
    }
    _chatSubscriptions.clear();
    _chatKeyCache.clear();
    _chatKeyModeCache.clear();
    _processedChatMsgIds.clear();
    _activeCallSub?.cancel();
    _incomingCallsSub?.cancel();
    super.dispose();
  }
}

/// Cung cấp [AppState] cho cây widget.
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child})
    : super(notifier: state);

  static AppState of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope không tìm thấy trong cây widget.');
    return scope!.notifier!;
  }

  /// Đọc [AppState] mà không đăng ký lắng nghe thay đổi.
  static AppState read(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope không tìm thấy trong cây widget.');
    return scope!.notifier!;
  }

  /// Tra [AppState] nếu có; trả về `null` thay vì ném `AssertionError`
  /// khi widget được mount độc lập trong unit/widget test.
  static AppState? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<AppScope>()?.notifier;
  }
}

class _IncomingSosEntry {
  _IncomingSosEntry({
    required this.event,
    this.senderUid,
    this.responders = const [],
    this.audioBytes,
    this.audioDurationSec,
  });

  SosEvent event;
  String? senderUid;
  List<Map<String, dynamic>> responders;
  Uint8List? audioBytes;
  int? audioDurationSec;
}
