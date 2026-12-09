import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:firebase_core/firebase_core.dart';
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
import 'package:sos_safe_family/data/models/geofence.dart';
import 'package:sos_safe_family/data/models/journey_session.dart';
import 'package:sos_safe_family/data/models/sos_event.dart';
import 'package:sos_safe_family/data/services/ai_risk_analysis_service.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/biometric_service.dart';
import 'package:sos_safe_family/data/services/call_service.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/encrypted_local_db_service.dart';
import 'package:sos_safe_family/data/services/key_backup_service.dart';
import 'package:sos_safe_family/data/services/geofence_service.dart';
import 'package:sos_safe_family/data/services/journey_stream_service.dart';
import 'package:sos_safe_family/data/services/location_share_service.dart';
import 'package:sos_safe_family/data/services/notification_service.dart';
import 'package:sos_safe_family/data/services/push_service.dart';
import 'package:sos_safe_family/data/services/realtime_socket_service.dart';
import 'package:sos_safe_family/data/services/replay_guard.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/data/services/sos_audio_service.dart';
import 'package:sos_safe_family/data/services/sos_service.dart';
import 'package:sos_safe_family/data/services/tamper_detector.dart';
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
    this.nickname,
    this.isGuardian = false,
    this.alertEnabled = true,
    this.canViewMyLocation = true,
    this.isGuardedByMember = false,
    this.guardianStatus = 'none',
    this.outgoingGuardianStatus = 'none',
    this.outgoingGuardianLocked = false,
    this.peerCanShareWithMe = true,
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

  String get relationLabel =>
      relation.trim().isNotEmpty ? relation.trim() : 'Người thân';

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
    String? nickname,
    bool? isGuardian,
    bool? alertEnabled,
    bool? canViewMyLocation,
    bool? isGuardedByMember,
    String? guardianStatus,
    String? outgoingGuardianStatus,
    bool? outgoingGuardianLocked,
    bool? peerCanShareWithMe,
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

/// Trạng thái ứng dụng dùng chung cho các màn hình.
///
/// Giữ vị trí GPS hiện tại, danh sách vùng an toàn, sự kiện SOS đang hoạt
/// động và nhật ký kiểm toán — nhờ đó nút SOS ở `MainScreen` và màn hình
/// `SecurityScreen` không phải truyền dữ liệu qua constructor.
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
           ) {
    if (preferences != null) {
      _prefs = preferences;
    }
    _encryptedLocalDb =
        encryptedLocalDb ??
        EncryptedLocalDbService(crypto: _crypto, secureStorage: _storage);
    _sosAudioService =
        sosAudioService ?? SosAudioService(crypto: _crypto);
    _sosService = SosService(cryptoService: _crypto);
    _locationShareService =
        locationShareService ??
        LocationShareService(cryptoService: _crypto, apiClient: apiClient);
    _pushService = pushService ?? PushService(apiClient: apiClient);
    _callService =
        callService ??
        CallService(apiClient: apiClient, realtimeService: realtimeService);
    _geofences = GeofenceService.seedGeofences();
    _initAuthListener();
    // Nạp biệt danh đã lưu từ local storage (chạy nền, không chặn UI khởi động).
    loadMemberNicknames();
  }

  final CryptoService _crypto;
  final BiometricService _biometric;
  final TamperDetector _tamper;
  final AuthService _auth;
  final SecureStorageService _storage;
  late final EncryptedLocalDbService _encryptedLocalDb;
  late final SosAudioService _sosAudioService;
  late final LocationShareService _locationShareService;

  EncryptedLocalDbService get encryptedLocalDb => _encryptedLocalDb;
  SosAudioService get sosAudioService => _sosAudioService;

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
  JourneySession? get currentJourney => _currentJourney;
  SecretKey? get currentJourneyKey => _currentJourneyKey;
  bool get isJourneyActive =>
      _currentJourney != null &&
      (_currentJourney!.status == JourneyStatus.active ||
          _currentJourney!.status == JourneyStatus.deviated);
  AiRiskAssessment? _currentAiRisk;

  BackendApiClient? get apiClient => _tryGetApi();
  RealtimeSocketService? get realtimeService => _tryGetRealtime();

  StreamSubscription<UserSecurityProfile?>? _authSub;
  StreamSubscription<Map<String, dynamic>>? _invitationEventSub;
  StreamSubscription<Map<String, dynamic>>? _pairingEventSub;
  StreamSubscription<Map<String, dynamic>>? _socketConnectedSub;
  StreamSubscription<Map<String, dynamic>>? _locationsSub;
  StreamSubscription<Map<String, dynamic>>? _geofenceEventsSub;
  StreamSubscription<Map<String, dynamic>>? _safeZoneUpdatedSub;
  StreamSubscription<Map<String, dynamic>>? _safeZoneDeletedSub;
  StreamSubscription<Map<String, dynamic>>? _circleMemberUpdatedSub;
  StreamSubscription<Map<String, dynamic>>? _circlePrivacyUpdatedSub;
  StreamSubscription<Map<String, dynamic>>? _guardianRequestSub;
  late final SosService _sosService;
  final Uuid _uuid = const Uuid();
  GeofenceAlertEvent? _lastGeofenceAlert;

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
  LatLng? _focusedLocation;
  String? _focusedMemberId;
  String? get focusedMemberId => _focusedMemberId;

  int _selectedNavIndex = 0;
  int get selectedNavIndex => _selectedNavIndex;

  void setSelectedNavIndex(int index) {
    if (_selectedNavIndex != index) {
      _selectedNavIndex = index;
      notifyListeners();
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

  final Map<String, String> _activeInvitationDocByPeer = {};
  final Map<String, int> _activeInvitationMsByPeer = {};

  // ---- Thông báo tin nhắn Messenger In-App & Android Notification ----
  IncomingChatNotification? _activeChatNotification;
  IncomingChatNotification? get activeChatNotification =>
      _activeChatNotification;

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

  static int _parseTimestampMillis(dynamic raw) {
    if (raw == null) return 0;
    if (raw is int) return raw;
    if (raw is DateTime) return raw.millisecondsSinceEpoch;
    if (raw is String) {
      return DateTime.tryParse(raw)?.millisecondsSinceEpoch ?? 0;
    }
    return 0;
  }

  Future<void> _processInvitationList(List<Map<String, dynamic>> items) async {
    final sortedDocs = List<Map<String, dynamic>>.from(items)
      ..sort((a, b) {
        final ta = _parseTimestampMillis(a['createdAt']);
        final tb = _parseTimestampMillis(b['createdAt']);
        if (ta != tb) return ta.compareTo(tb);
        int weight(String s) {
          final l = s.toLowerCase();
          if (l == 'cancelled' || l == 'rejected') return 0;
          if (l == 'pending') return 1;
          return 2;
        }

        return weight((a['status'] ?? '').toString())
            .compareTo(weight((b['status'] ?? '').toString()));
      });
    for (final item in sortedDocs) {
      final id = (item['id'] ?? '').toString();
      if (id.isNotEmpty) {
        await _upsertInvitationMember(id, item);
      }
    }
    _syncGlobalChatListeners();
  }

  void _initAuthListener() {
    try {
      _authSub = _auth.authStateChanges().listen(
        (profile) {
          final wasAuthenticated = _currentUserUid != null;
          _userProfile = profile;
          if (profile == null) {
            _clearCurrentUserInvitationState(
              preserveLocalMembers: !wasAuthenticated,
            );
          } else {
            _syncCurrentUserInvitationState(profile);
          }
          notifyListeners();
        },
        onError: (e) {
          debugPrint('[AppState] authStateChanges error: $e');
        },
      );
    } catch (e) {
      debugPrint('[AppState] auth init skipped: $e');
    }
  }

  void _clearCurrentUserInvitationState({bool preserveLocalMembers = false}) {
    _invitationEventSub?.cancel();
    _invitationEventSub = null;
    _pairingEventSub?.cancel();
    _pairingEventSub = null;
    _socketConnectedSub?.cancel();
    _socketConnectedSub = null;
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
    _circlePrivacyUpdatedSub?.cancel();
    _circlePrivacyUpdatedSub = null;
    _guardianRequestSub?.cancel();
    _globalPositionSub?.cancel();
    _guardianRequestSub = null;
    _globalPositionSub?.cancel();
    _globalPositionSub = null;
    for (final sub in _chatSubscriptions.values) {
      sub.cancel();
    }
    _chatSubscriptions.clear();
    _chatKeyCache.clear();
    _chatKeyModeCache.clear();
    _processedChatMsgIds.clear();
    _activeChatNotification = null;
    _activeChatPeerUid = null;
    _currentUserUid = null;
    _currentUserEmail = null;
    _activeInvitationDocByPeer.clear();
    _activeInvitationMsByPeer.clear();
    if (!preserveLocalMembers) {
      _familyMembers.clear();
    }
    _guardianSafeZones = <Geofence>[];
    _currentAiRisk = null;
  }

  StreamSubscription<Position>? _globalPositionSub;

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
      _clearCurrentUserInvitationState();
      return;
    }

    _currentUserUid = profile.uid;
    _currentUserEmail = normalizedEmail;

    _invitationEventSub?.cancel();
    _pairingEventSub?.cancel();
    _socketConnectedSub?.cancel();
    _normalizeExistingMemberIds();

    final realtime = _tryGetRealtime();
    realtime?.connect();

    initSosListener();
    initLocationListeners();
    unawaited(_initializeLocationSafely());
    syncCircleMembersToFirestore();
    _syncGlobalChatListeners();
    _pushService.initialize(
      currentUserUid: profile.uid,
      onForegroundMessage: (message) {
        final title = message.notification?.title ?? 'Cảnh báo an toàn';
        final body =
            message.notification?.body ?? 'Có thông báo mới từ gia đình';
        final hhmm = DateTime.now().toIso8601String().substring(11, 16);
        addAuditLog('$hhmm - [THÔNG BÁO ĐẨY] $title: $body');
      },
    );

    if (_tryGetApi() != null) {
      unawaited(refreshSocialAndCircle());
    }

    _initGuardianRealtimeListeners(realtime);

    if (realtime != null) {
      _socketConnectedSub = realtime.events('socket:connected').listen((_) {
        unawaited(refreshSocialAndCircle());
      });
      _invitationEventSub = realtime.events('invitation:updated').listen((
        data,
      ) {
        final id = (data['id'] ?? '').toString();
        if (id.isNotEmpty) {
          _upsertInvitationMember(id, data);
        }
      });
      _pairingEventSub = realtime.events('pairing:used').listen((data) async {
        final usedByUid = (data['usedByUid'] ?? '').toString().trim();
        if (usedByUid.isEmpty || usedByUid == _currentUserUid) return;
        final peer = await _lookupUserByUid(usedByUid);
        addFamilyMember(
          name: peer?.displayName ?? 'Người thân',
          relation: 'Người thân',
          email: peer?.email,
          uid: usedByUid,
          photoUrl: peer?.photoUrl,
          status: MemberConnectionStatus.accepted,
        );
        _syncGlobalChatListeners();
      });
    }
  }

  Future<void> refreshSocialAndCircle() async {
    final api = _tryGetApi();
    if (api == null || _currentUserUid == null) return;
    final invitationsFuture = api
        .get('/api/invitations')
        .then((resp) async {
          final raw =
              resp['invitations'] as List<dynamic>? ?? const <dynamic>[];
          final items = raw
              .whereType<Map<dynamic, dynamic>>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
          await _processInvitationList(items);
        })
        .catchError((Object e) {
          debugPrint('[AppState] invitations refresh skipped: $e');
        });
    // Safe zones are E2EE-encrypted with a member-specific key. Wait for
    // circle members to load before attempting to decode them; otherwise
    // startup can temporarily decode zero zones and overwrite the UI state.
    final membersAndZonesFuture = refreshCircleMembers().then(
      (_) => syncGuardianSafeZones(),
    );
    await Future.wait<void>(<Future<void>>[
      invitationsFuture,
      membersAndZonesFuture,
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
          _userPublicKeyCache[peerUid] = peerPubKey;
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
                isSharing: peerCanShareWithMe,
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
            isSharing: peerCanShareWithMe ? old.isSharing : false,
            clearLocation: !peerCanShareWithMe,
          );
          if (updated.relation != old.relation ||
              updated.isGuardian != old.isGuardian ||
              updated.alertEnabled != old.alertEnabled ||
              updated.canViewMyLocation != old.canViewMyLocation ||
              updated.isGuardedByMember != old.isGuardedByMember ||
              updated.guardianStatus != old.guardianStatus ||
              updated.outgoingGuardianStatus != old.outgoingGuardianStatus ||
              updated.outgoingGuardianLocked != old.outgoingGuardianLocked ||
              updated.peerCanShareWithMe != old.peerCanShareWithMe) {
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
      Map<String, dynamic> payload;
      try {
        payload = await _crypto.decryptLocationPayload(
          encryptedBase64: encryptedZone,
          key: SecretKey(keyBytes),
        );
      } on SecretBoxAuthenticationError {
        // Hỗ trợ giải mã vùng cũ lỡ mã hóa bằng khóa vòng tròn khi ECDH timeout trước đó.
        final canonical = canonicalizeCircleSessionKeyId(roomId);
        if (canonical.isEmpty) rethrow;
        final fallbackKey = await _crypto.deriveRoomKey(canonical);
        payload = await _crypto.decryptLocationPayload(
          encryptedBase64: encryptedZone,
          key: SecretKey(fallbackKey),
        );
      }
      final lat = (payload['lat'] as num).toDouble();
      final lng = (payload['lng'] as num).toDouble();
      final decodedRadiusKm =
          (payload['radiusKm'] as num?)?.toDouble() ?? radiusKm;
      final decodedType = (payload['zoneType'] as String?) ?? zoneType;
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
    _circlePrivacyUpdatedSub?.cancel();
    _guardianRequestSub?.cancel();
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
      _,
    ) {
      unawaited(refreshCircleMembers());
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

  Future<({String? displayName, String? photoUrl, String? email})?>
  _lookupUserByUid(String uid) async {
    final cleanUid = uid.trim();
    if (!isUidLike(cleanUid)) return null;
    final api = _tryGetApi();
    if (api == null) return null;
    try {
      final resp = await api.get('/api/users/$cleanUid');
      final data = resp['user'] as Map<String, dynamic>?;
      if (data == null) return null;
      final photo = data['photoUrl'] as String?;
      final name = data['displayName'] as String?;
      final email = data['email'] as String?;
      if (photo != null && photo.isNotEmpty) {
        _userPhotoCache[cleanUid] = photo;
        if (email != null && email.isNotEmpty) {
          _userPhotoCache[_normalizeEmail(email)] = photo;
        }
      }
      return (displayName: name, photoUrl: photo, email: email);
    } catch (_) {
      return null;
    }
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

    if (api == null) return;
    // Backend MySQL chỉ cho phép chính chủ thao tác trên vòng tròn của mình;
    // quan hệ 2 chiều được backend tạo tự động trong transaction khi accept/redeem.
    if (docUid != _currentUserUid) return;
    try {
      if (add) {
        await api.post('/api/users/me/members', <String, dynamic>{
          'memberUid': targetMemberUid,
        });
      } else {
        await api.delete('/api/users/me/members/$targetMemberUid');
      }
      debugPrint('[AppState] circle_members OK doc=$docUid');
    } catch (e) {
      debugPrint(
        '[AppState] circle_members FAIL ($opName) doc=$docUid code=${_extractBackendErrorCode(e)} error=$e',
      );
    }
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
        return 'Bạn bè';
      case 'Khác':
        return 'Khác';
      default:
        return 'Người thân';
    }
  }

  Future<void> _upsertInvitationMember(
    String id,
    Map<String, dynamic> data,
  ) async {
    final statusValue = (data['status'] ?? 'pending').toString().toLowerCase();
    final hasIncoming =
        _normalizeEmail(data['toEmail'] as String?) == _currentUserEmail;
    final hasOutgoing =
        (data['fromUid'] ?? data['senderUid'] ?? '').toString() ==
        _currentUserUid;

    var peerUid =
        ((hasIncoming
                    ? (data['fromUid'] ?? data['senderUid'])
                    : (data['toUid'] ?? data['recipientUid'])) ??
                id)
            .toString()
            .trim();

    final email =
        (hasIncoming ? data['fromEmail'] : data['toEmail'])?.toString() ??
        data['email']?.toString();
    final normalizedPeerEmail = _normalizeEmail(email);
    final docMs = _parseTimestampMillis(data['createdAt']);
    final peerKey = isUidLike(peerUid)
        ? peerUid
        : (normalizedPeerEmail.isNotEmpty ? normalizedPeerEmail : id);

    if (statusValue == 'rejected' || statusValue == 'cancelled') {
      final activeDocId = _activeInvitationDocByPeer[peerKey];
      final activeMs = _activeInvitationMsByPeer[peerKey] ?? 0;
      if (activeDocId != null &&
          activeDocId != id &&
          docMs > 0 &&
          activeMs > docMs) {
        // Doc hủy cũ hơn doc kết nối hiện tại -> bỏ qua, không xóa nhầm thành viên đang kết nối
        return;
      }
      _activeInvitationDocByPeer.remove(peerKey);
      _activeInvitationMsByPeer.remove(peerKey);
      final index = _familyMembers.indexWhere(
        (member) =>
            member.id == peerUid ||
            member.id == id ||
            (normalizedPeerEmail.isNotEmpty &&
                _normalizeEmail(member.email) == normalizedPeerEmail),
      );
      if (index != -1) {
        _familyMembers.removeAt(index);
        notifyListeners();
      }
      return;
    }

    _activeInvitationDocByPeer[peerKey] = id;
    if (docMs > (_activeInvitationMsByPeer[peerKey] ?? 0)) {
      _activeInvitationMsByPeer[peerKey] = docMs;
    }

    // Chống tự thêm chính mình hoặc hiển thị tài khoản bịa/synthetic
    if ((normalizedPeerEmail.isNotEmpty &&
            normalizedPeerEmail == _currentUserEmail) ||
        (peerUid.isNotEmpty && peerUid == _currentUserUid)) {
      return;
    }

    var resolvedDisplayName = (data['fromName'] ?? data['name'] ?? 'Người thân')
        .toString();
    String? resolvedPhotoUrl =
        (hasIncoming
                ? (data['fromPhotoUrl'] ?? data['photoUrl'])
                : (data['toPhotoUrl'] ?? data['photoUrl']))
            as String?;

    if (isSyntheticMemberUid(peerUid, email: email) || !isUidLike(peerUid)) {
      if (normalizedPeerEmail.isNotEmpty) {
        final lookup = await _lookupUserByEmail(normalizedPeerEmail);
        if (lookup.uid != null) {
          peerUid = lookup.uid!;
          if (lookup.displayName != null && lookup.displayName!.isNotEmpty) {
            resolvedDisplayName = lookup.displayName!;
          }
          if (lookup.photoUrl != null && lookup.photoUrl!.isNotEmpty) {
            resolvedPhotoUrl = lookup.photoUrl;
          }
        }
      }
      // Nếu sau khi tra lại vẫn là synthetic (không tìm thấy UID thật) -> ẩn khỏi UI
      if (isSyntheticMemberUid(peerUid, email: email)) {
        _familyMembers.removeWhere(
          (m) =>
              m.id == peerUid ||
              m.id == id ||
              isSyntheticMemberUid(m.id, email: m.email),
        );
        notifyListeners();
        return;
      }
    }

    // Tra cứu thông tin cập nhật thật của peer từ users/{peerUid}
    if (isUidLike(peerUid)) {
      final peerData = await _lookupUserByUid(peerUid);
      if (peerData?.photoUrl != null && peerData!.photoUrl!.isNotEmpty) {
        resolvedPhotoUrl = peerData.photoUrl;
      }
      if (peerData?.displayName != null && peerData!.displayName!.isNotEmpty) {
        resolvedDisplayName = peerData.displayName!;
      }
    } else if (resolvedPhotoUrl == null || resolvedPhotoUrl.isEmpty) {
      resolvedPhotoUrl = await _lookupPhotoUrl(
        uid: isUidLike(peerUid) ? peerUid : null,
        email: normalizedPeerEmail,
      );
    }

    final resolvedStatus = resolveInvitationStatus(
      statusValue: statusValue,
      isIncoming: hasIncoming,
      isOutgoing: hasOutgoing,
    );

    final rawRelation = (data['relation'] ?? 'Người thân').toString().trim();
    final baseRelation = rawRelation.isEmpty ? 'Người thân' : rawRelation;
    final relation = hasIncoming && !hasOutgoing
        ? reciprocalRelationFor(baseRelation)
        : baseRelation;
    final colorValue = data['avatarColor'];
    final memberColor = colorValue is int
        ? Color(colorValue)
        : memberPalette[_familyMembers.length % memberPalette.length];

    final index = _familyMembers.indexWhere(
      (m) =>
          m.id == peerUid ||
          (normalizedPeerEmail.isNotEmpty &&
              _normalizeEmail(m.email) == normalizedPeerEmail) ||
          m.id == id,
    );
    final existingMember = index != -1 ? _familyMembers[index] : null;
    final effectiveRelation =
        (resolvedStatus == MemberConnectionStatus.accepted &&
            existingMember != null &&
            existingMember.status == MemberConnectionStatus.accepted &&
            existingMember.relation.trim().isNotEmpty &&
            existingMember.relation.trim() != 'Người thân')
        ? existingMember.relation
        : relation;

    final member = _withSavedNickname(
      FamilyMemberItem(
        id: peerUid,
        name: resolvedDisplayName.trim().isEmpty
            ? 'Người thân'
            : resolvedDisplayName.trim(),
        relation: effectiveRelation,
        avatarColor: memberColor,
        isSharing: resolvedStatus == MemberConnectionStatus.accepted,
        battery: null,
        lastUpdated: resolvedStatus == MemberConnectionStatus.accepted
            ? 'Đã kết nối'
            : null,
        location: null,
        email: email,
        status: resolvedStatus,
        photoUrl: resolvedPhotoUrl,
      ),
    );

    if (index == -1) {
      _familyMembers.add(member);
    } else {
      final existing = _familyMembers[index];
      _familyMembers[index] = member.copyWith(
        location: member.location ?? existing.location,
        battery: member.battery ?? existing.battery,
        photoUrl: member.photoUrl ?? existing.photoUrl,
        isGuardian: existing.isGuardian,
        alertEnabled: existing.alertEnabled,
        canViewMyLocation: existing.canViewMyLocation,
        isGuardedByMember: existing.isGuardedByMember,
        guardianStatus: existing.guardianStatus,
        outgoingGuardianStatus: existing.outgoingGuardianStatus,
        outgoingGuardianLocked: existing.outgoingGuardianLocked,
        peerCanShareWithMe: existing.peerCanShareWithMe,
      );
    }
    if (resolvedStatus == MemberConnectionStatus.accepted) {
      syncCircleMembersToFirestore();
      unawaited(refreshCircleMembers());
      _syncGlobalChatListeners();
    }
    notifyListeners();
  }

  // ---- Sao lưu & Khôi phục khóa E2EE ----
  KeyBackupService get keyBackupService => KeyBackupService(
    apiClient: _tryGetApi() ?? HttpBackendApiClient.shared,
    secureStorage: _storage,
    cryptoService: _crypto,
  );

  bool get isWaitingForKeyRecovery => _userProfile?.needsKeyRecovery ?? false;
  bool get hasUnrecoverableHistory =>
      _userProfile?.hasUnrecoverableHistory ?? false;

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

  void updateChatPreviewAsSender(String memberId, String textContent, {bool isImage = false}) {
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

  /// Bật khoá sinh trắc học cho các vùng dữ liệu nhạy cảm.
  ///
  /// Bản đồ & SOS luôn miễn nhiễm theo nguyên tắc Emergency Bypass.
  bool _sensitiveDataLockEnabled = true;

  /// Cờ chống chụp màn hình (`FLAG_SECURE` native).
  bool _flagSecureEnabled = true;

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
  bool get isMyLocationSharingEnabled => _isMyLocationSharingEnabled;

  /// Bật / tắt quyền chia sẻ vị trí của bản thân tới gia đình.
  /// Nếu tài khoản đang có Phụ huynh giám hộ (`hasGuardianLock`), việc tắt chỉ ẩn vị trí
  /// với Bạn bè/Người thân khác và vẫn giữ luồng chia sẻ bắt buộc cho Phụ huynh.
  void setMyLocationSharing(bool enabled) {
    _isMyLocationSharingEnabled = enabled;
    final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
    addAuditLog(
      enabled
          ? '$hhmm - [QUYỀN RIÊNG TƯ] Đã bật chia sẻ vị trí của thiết bị này'
          : (hasGuardianLock
                ? '$hhmm - [QUYỀN RIÊNG TƯ] Tạm ẩn vị trí với Bạn bè (vẫn giữ chia sẻ bắt buộc cho Phụ huynh giám hộ)'
                : '$hhmm - [QUYỀN RIÊNG TƯ] Đã tắt chia sẻ vị trí của thiết bị này'),
    );
    final uid = _currentUserUid;
    if (uid != null && uid.isNotEmpty) {
      if (!enabled) {
        unawaited(_pauseLocationRespectingGuardians(uid));
      } else {
        if (_lastPosition != null) {
          _publishMyCurrentLocation(_lastPosition!, force: true);
        }
      }
    }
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

  Future<void> _pauseLocationRespectingGuardians(String uid) async {
    final circleRoomId = getCircleRoomId();
    if (hasGuardianLock && _lastPosition != null) {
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
  bool get isSosActive => _activeSos?.isActive ?? false;
  bool get isMySos => _isMySos;
  bool get isSosDelivered => _isSosDelivered;
  String? get sosError => _sosError;
  LatLng? get focusedLocation => _focusedLocation;
  String? get currentUserUid => _currentUserUid;
  String? get currentUserEmail => _currentUserEmail;
  GeofenceAlertEvent? get lastGeofenceAlert => _lastGeofenceAlert;

  void focusLocation(LatLng loc, {String? memberId, bool isolateMember = false}) {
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
  AiRiskAssessment? get currentAiRisk => _currentAiRisk;
  ThreatLevel get currentThreatLevel =>
      _currentAiRisk?.level ?? ThreatLevel.low;
  List<FamilyMemberItem> get familyMembers => List.unmodifiable(
    _familyMembers.where((m) => !isSyntheticMemberUid(m.id, email: m.email)),
  );

  // ---------------------------------------------------------------------
  // Biệt danh / Tên gợi nhớ cho bạn bè (chỉ lưu cục bộ trên máy của tôi)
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

  /// Cờ chống chụp màn hình đang bật hay không.
  bool get flagSecureEnabled => _flagSecureEnabled;

  /// Dịch vụ sinh trắc học (được dùng bởi `BiometricGate`).
  BiometricService get biometricService => _biometric;

  /// Báo cáo toàn vẹn thiết bị hiện tại (có thể null nếu chưa kiểm tra).
  TamperReport? get tamperReport => _tamperReport;

  /// Mức pin hiện tại (%) hoặc null nếu không khả dụng.
  int? get batteryLevel => _batteryLevel;

  int? _batteryLevel;

  /// Cập nhật mức pin từ nguồn thiết bị thực tế (nếu có).
  void updateBatteryLevel(int? level) {
    _batteryLevel = level;
    notifyListeners();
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

    if (_isMyLocationSharingEnabled) {
      _publishMyCurrentLocation(position);
    } else if (hasGuardianLock) {
      unawaited(_pauseLocationRespectingGuardians(_currentUserUid ?? ''));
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

    _currentJourney = session;
    _currentJourneyKey = SecretKey(
      await resolveSosSessionKey(sessionKeyId: 'journey_$journeyId'),
    );
    final encryptedWaypoints = await _journeyStreamService.encryptWaypoints(
      initialWaypoints,
      _currentJourneyKey!,
    );
    final encryptedDestination = await _journeyStreamService.crypto
        .encryptLocationPayload(
          lat: destLatitude,
          lng: destLongitude,
          key: _currentJourneyKey!,
        );
    String? encryptedLatestLocation;
    if (initialWaypoints.isNotEmpty) {
      encryptedLatestLocation = await _journeyStreamService.crypto
          .encryptLocationPayload(
            lat: initialWaypoints.last.latitude,
            lng: initialWaypoints.last.longitude,
            key: _currentJourneyKey!,
          );
    }

    final hhmm = now.toIso8601String().substring(11, 16);
    addAuditLog(
      '$hhmm - Bắt đầu chia sẻ hành trình đến "$destinationName" (E2EE)',
    );

    final api = _tryGetApi();
    if (api != null) {
      try {
        await api.post('/api/journeys', <String, dynamic>{
          'id': session.id,
          'userId': session.userId,
          'destinationName': session.destinationName,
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
        });
      } catch (e) {
        debugPrint('[AppState] startJourney backend error: $e');
        rethrow;
      }
    }

    notifyListeners();
    return session;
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
        final hhmm = now.toIso8601String().substring(11, 16);
        addAuditLog(
          '$hhmm - [CẢNH BÁO HÀNH TRÌNH] Phát hiện lệch hướng di chuyển',
        );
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

    _currentJourney = _currentJourney!.copyWith(
      waypoints: updatedWaypoints,
      adaptiveIntervalSeconds: newInterval,
      status: newStatus,
      estimatedArrival: newEta,
    );

    final encryptedWaypoints = await _journeyStreamService.encryptWaypoints(
      updatedWaypoints,
      _currentJourneyKey ??= SecretKey(
        await resolveSosSessionKey(
          sessionKeyId: 'journey_${_currentJourney!.id}',
        ),
      ),
    );
    final encryptedLatestLocation = await _journeyStreamService.crypto
        .encryptLocationPayload(
          lat: position.latitude,
          lng: position.longitude,
          key: _currentJourneyKey!,
        );

    final api = _tryGetApi();
    if (api != null) {
      try {
        await api.patch(
          '/api/journeys/${_currentJourney!.id}',
          <String, dynamic>{
            'status': _currentJourney!.status.name,
            'adaptiveIntervalSeconds': _currentJourney!.adaptiveIntervalSeconds,
            'estimatedArrival': _currentJourney!.estimatedArrival
                ?.toIso8601String(),
            'latestSpeed': speedKmh,
            'waypointCount': updatedWaypoints.length,
            'encryptedWaypoints': base64Encode(
              encryptedWaypoints.toTransportBytes(),
            ),
            'nonce': encryptedWaypoints.nonceBase64,
            'mac': encryptedWaypoints.macBase64,
            'encryptedLatestLocation': encryptedLatestLocation,
          },
        );
      } catch (e) {
        debugPrint('[AppState] updateJourneyLocation backend error: $e');
        rethrow;
      }
    }

    notifyListeners();
  }

  /// Đánh dấu hoàn thành hành trình an toàn khi đã đến đích.
  Future<void> completeJourney() async {
    if (_currentJourney == null) return;
    final destName = _currentJourney!.destinationName;
    final hhmm = DateTime.now().toIso8601String().substring(11, 16);

    _currentJourney = _currentJourney!.copyWith(
      status: JourneyStatus.completed,
    );
    addAuditLog('$hhmm - Hành trình đến "$destName" đã hoàn thành an toàn');

    final api = _tryGetApi();
    if (api != null) {
      try {
        await api.patch(
          '/api/journeys/${_currentJourney!.id}',
          <String, dynamic>{'status': JourneyStatus.completed.name},
        );
      } catch (e) {
        debugPrint('[AppState] completeJourney backend error: $e');
        rethrow;
      }
    }

    notifyListeners();
  }

  /// Hủy chia sẻ hành trình (người dùng chủ động hủy).
  Future<void> cancelJourney({String? reason}) async {
    if (_currentJourney == null) return;
    final destName = _currentJourney!.destinationName;
    final hhmm = DateTime.now().toIso8601String().substring(11, 16);

    _currentJourney = _currentJourney!.copyWith(
      status: JourneyStatus.cancelled,
    );
    final reasonSuffix = (reason != null && reason.isNotEmpty)
        ? ' ($reason)'
        : '';
    addAuditLog(
      '$hhmm - Đã hủy chia sẻ hành trình đến "$destName"$reasonSuffix',
    );

    final api = _tryGetApi();
    if (api != null) {
      try {
        final updateData = <String, dynamic>{
          'status': JourneyStatus.cancelled.name,
          if (reason != null && reason.isNotEmpty) 'cancelReason': reason,
        };
        await api.patch('/api/journeys/${_currentJourney!.id}', updateData);
      } catch (e) {
        debugPrint('[AppState] cancelJourney backend error: $e');
        rethrow;
      }
    }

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
        addAuditLog('$hhmm - $action an toàn "${t.fence.name}"');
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
    if (uid == null || uid.isEmpty) return;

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
      );
    } catch (e) {
      debugPrint('[AppState] _publishMyCurrentLocation error: $e');
    }
  }

  Future<void> refreshLocationsNow() async {
    if (_lastPosition != null) {
      await _publishMyCurrentLocation(_lastPosition!, force: true);
    }
    initLocationListeners();
    _initGuardianRealtimeListeners(_tryGetRealtime());
    await syncGuardianSafeZones();
  }

  /// Phát cảnh báo Geofence cho các thành viên trong gia đình
  Future<void> _broadcastGeofenceTransition(
    GeofenceTransition transition,
    LatLng loc,
  ) async {
    final uid = _currentUserUid;
    if (uid == null || uid.isEmpty) return;

    final eventId =
        'geo_${DateTime.now().millisecondsSinceEpoch}_${_uuid.v4().substring(0, 8)}';
    try {
      final circleRoomId = getCircleRoomId();
      final key = await resolveSosSessionKey(sessionKeyId: circleRoomId);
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

    final bool isSharing =
        data['isSharing'] as bool? ?? (data['encryptedPos'] != null);
    if (!isSharing || data['encryptedPos'] == null) {
      _familyMembers[memberIndex] = _familyMembers[memberIndex].copyWith(
        isSharing: false,
        clearLocation: true,
        lastUpdated: 'Đã tạm dừng chia sẻ',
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
      final key = await resolveSosSessionKey(
        targetUid: docUid,
        senderEmail: senderEmail,
        sessionKeyId: sessId,
        recipientKeys: data['recipientKeys'] is Map
            ? Map<String, dynamic>.from(data['recipientKeys'] as Map)
            : null,
      );
      DecryptedLocation decrypted;
      try {
        decrypted = await _locationShareService.decryptLocationDoc(
          docData: data,
          key: SecretKey(key),
        );
      } on SecretBoxAuthenticationError {
        final fallback = await _crypto.deriveRoomKey(
          canonicalizeCircleSessionKeyId(sessId),
        );
        decrypted = await _locationShareService.decryptLocationDoc(
          docData: data,
          key: SecretKey(fallback),
        );
      }

      final hhmm =
          '${decrypted.timestamp.hour.toString().padLeft(2, '0')}:${decrypted.timestamp.minute.toString().padLeft(2, '0')}';
      final newPos = LatLng(decrypted.lat, decrypted.lng);
      if (_lastGeofenceAlert?.uid == docUid) {
        final memberZones = _guardianSafeZones
            .where((z) => z.isEnabled && z.targetUid == docUid)
            .toList();
        final isNowInsideAny = memberZones.any(
          (z) =>
              GeofenceService.distanceToFence(newPos, z) <=
              z.effectiveRadiusMeters,
        );
        if (isNowInsideAny || memberZones.isEmpty) {
          _lastGeofenceAlert = null;
        }
      }
      _familyMembers[memberIndex] = _familyMembers[memberIndex].copyWith(
        isSharing: true,
        location: newPos,
        isMocked: decrypted.isMocked,
        battery: decrypted.battery,
        lastUpdated: 'Cập nhật $hhmm',
      );
      notifyListeners();
    } catch (e) {
      debugPrint('[AppState] Error decrypting location for $docUid: $e');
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
      );
      final geoEvent = await _locationShareService.decryptGeofenceDoc(
        docData: data,
        key: SecretKey(key),
      );

      final actionText = geoEvent.isEnter ? 'đã vào' : 'đã rời';
      final distSuffix = geoEvent.distanceKm != null
          ? ' (cách ${geoEvent.distanceKm!.toStringAsFixed(1)} km${geoEvent.radiusKm != null ? ' / giới hạn ${geoEvent.radiusKm!.toStringAsFixed(1)} km' : ''})'
          : '';
      final hhmm =
          '${geoEvent.timestamp.hour.toString().padLeft(2, '0')}:${geoEvent.timestamp.minute.toString().padLeft(2, '0')}';
      addAuditLog(
        '$hhmm - ⚠️ ${geoEvent.senderName} $actionText vùng an toàn "${geoEvent.fenceName}"$distSuffix',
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
    try {
      FlutterForegroundTask.init(
        androidNotificationOptions: AndroidNotificationOptions(
          channelId: 'sos_location_channel',
          channelName: 'SafeFamily Location Service',
          channelDescription:
              'Duy trì chia sẻ vị trí và giám sát an toàn gia đình',
          channelImportance: NotificationChannelImportance.LOW,
          priority: NotificationPriority.LOW,
        ),
        iosNotificationOptions: const IOSNotificationOptions(
          showNotification: true,
          playSound: false,
        ),
        foregroundTaskOptions: ForegroundTaskOptions(
          eventAction: ForegroundTaskEventAction.repeat(30000),
          autoRunOnBoot: false,
          autoRunOnMyPackageReplaced: false,
          allowWakeLock: true,
          allowWifiLock: true,
        ),
      );
    } catch (e) {
      debugPrint('[AppState] Foreground task init skipped: $e');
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

  // ---------------------------------------------------------------------
  // SOS & VÒNG TRÒN GIA ĐÌNH - THỐNG NHẤT KHÓA MÃ HÓA
  // ---------------------------------------------------------------------

  /// Tính toán định danh phòng vòng tròn gia đình (circleRoomId) thống nhất:
  /// - Nếu có peerUid: sắp xếp UID [myUid, peerUid] -> `circle_uid1___uid2`
  /// - Nếu trong vòng tròn có thành viên có UID: sắp xếp UID các thành viên -> `circle_uid1___uid2...`
  /// - Fallback: sắp xếp Email các thành viên -> `circle_email1___email2...`
  /// - Nếu chỉ có 1 mình (chưa kết nối ai): trả về `sos_safe_family_global_demo_key`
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
      return 'sos_safe_family_global_demo_key';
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

    return 'sos_safe_family_global_demo_key';
  }

  /// Thỏa thuận hoặc dẫn xuất khóa phiên 32-byte dùng cho SOS, Vị trí và Geofence.
  /// Thỏa thuận hoặc dẫn xuất khóa phiên 32-byte dùng cho SOS, Vị trí và Geofence kèm phân loại bảo mật.
  Future<ResolvedSessionKey> resolveSosSessionKeyWithMode({
    String? targetUid,
    String? targetEmail,
    String? senderEmail,
    String? sessionKeyId,
    Map<String, dynamic>? recipientKeys,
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
        String? peerPubKeyB64 = _userPublicKeyCache[peerUid];
        if ((peerPubKeyB64 == null || peerPubKeyB64.isEmpty) && api != null) {
          final resp = await api.get('/api/users/$peerUid');
          final userData = resp['user'] as Map<String, dynamic>?;
          peerPubKeyB64 = (userData?['publicKey'] as String?)?.trim();
          if (peerPubKeyB64 != null && peerPubKeyB64.isNotEmpty) {
            _userPublicKeyCache[peerUid] = peerPubKeyB64;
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

    if (sessionKeyId != null && sessionKeyId.isNotEmpty) {
      final canonicalKeyId = canonicalizeCircleSessionKeyId(sessionKeyId);
      if (canonicalKeyId.isNotEmpty) {
        final keyBytes = await _crypto.deriveRoomKey(canonicalKeyId);
        return ResolvedSessionKey(
          keyBytes: keyBytes,
          mode: SessionKeyMode.fallbackDerived,
        );
      }
    }

    final circleId = getCircleRoomId(
      peerEmail: targetEmail ?? senderEmail,
      peerUid: peerUid,
    );
    debugPrint(
      '[AppState] ⚠️ Fallback sử dụng khóa vòng tròn đối xứng: $circleId',
    );
    final fallbackKey = await _crypto.deriveRoomKey(circleId);
    return ResolvedSessionKey(
      keyBytes: fallbackKey,
      mode: SessionKeyMode.fallbackDerived,
    );
  }

  /// Thỏa thuận hoặc dẫn xuất khóa phiên 32-byte dùng cho SOS, Vị trí và Geofence.
  /// Thống nhất cùng một khóa đối xứng cho cả gửi và nhận:
  /// - Nếu cả hai đều có Public Key X25519: Thỏa thuận E2EE ECDH X25519 với khóa bí mật trong Keystore.
  /// - Nếu thiếu key hoặc test offline: Cả hai cùng fallback deriveRoomKey(circleRoomId).
  Future<Uint8List> resolveSosSessionKey({
    String? targetUid,
    String? targetEmail,
    String? senderEmail,
    String? sessionKeyId,
    Map<String, dynamic>? recipientKeys,
  }) async {
    final resolved = await resolveSosSessionKeyWithMode(
      targetUid: targetUid,
      targetEmail: targetEmail,
      senderEmail: senderEmail,
      sessionKeyId: sessionKeyId,
      recipientKeys: recipientKeys,
    );
    return resolved.keyBytes;
  }

  void invalidateChatKeyCache(String chatId) {
    _chatKeyCache.remove(chatId);
  }

  /// Dẫn xuất khóa E2EE ECDH X25519 hoặc khóa phòng dự phòng kèm phân loại bảo mật.
  Future<ResolvedSessionKey> resolveChatKeyForPeerWithMode({
    required String peerUid,
    required String chatId,
  }) async {
    if (_chatKeyCache.containsKey(chatId)) {
      final cached = _chatKeyCache[chatId]!;
      final mode = _chatKeyModeCache[chatId] ?? SessionKeyMode.fallbackDerived;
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
        final peerPubKeyB64 = userData?['publicKey'] as String?;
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
            _chatKeyCache[chatId] = e2eeKey;
            _chatKeyModeCache[chatId] = SessionKeyMode.e2eeX25519;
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
    final fallbackKey = await _crypto.deriveRoomKey(chatId);
    _chatKeyCache[chatId] = fallbackKey;
    _chatKeyModeCache[chatId] = SessionKeyMode.fallbackDerived;
    return ResolvedSessionKey(
      keyBytes: fallbackKey,
      mode: SessionKeyMode.fallbackDerived,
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

  /// Đồng bộ listeners lắng nghe tin nhắn đến cho toàn bộ thành viên đã kết nối
  void _syncGlobalChatListeners() {
    final myUid = _currentUserUid;
    final myEmail = _currentUserEmail;
    debugPrint(
      '[AppState] 🔄 _syncGlobalChatListeners: myUid=$myUid totalMembers=${_familyMembers.length}',
    );
    if (myUid == null || myUid.isEmpty) return;

    startIncomingCallListener();

    final acceptedMembers = _familyMembers
        .where((m) => m.status == MemberConnectionStatus.accepted)
        .toList();
    debugPrint(
      '[AppState] 🔄 acceptedMembers count=${acceptedMembers.length}: ${acceptedMembers.map((m) => '${m.name}(${m.id})').toList()}',
    );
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
  void _startListeningToChatRoom(String chatId, FamilyMemberItem member) {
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
      api
          .put('/api/chats/$chatId', <String, dynamic>{
            'members': <String>[myUid, member.id],
          })
          .then((_) {
            realtime?.joinRoom('chat:$chatId');
            return api.get('/api/chats/$chatId/messages');
          })
          .then((resp) async {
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
              final senderUid = (latestMsg['senderUid'] as String? ?? '').trim();
              final isFromMe = senderUid == myUid;

              if (cipherB64.isNotEmpty && nonceB64.isNotEmpty && macB64.isNotEmpty) {
                if (isImage) {
                  textPreview = '[Hình ảnh]';
                } else {
                  try {
                    final key = _chatKeyCache[chatId] ?? await resolveChatKeyForPeer(peerUid: member.id, chatId: chatId);
                    _chatKeyCache[chatId] = key;
                    textPreview = await _crypto.decryptTextMessage(
                      EncryptedPayload.fromBase64(
                        ciphertextBase64: cipherB64,
                        nonceBase64: nonceB64,
                        macBase64: macB64,
                      ),
                      key,
                    );
                  } catch (e) {
                    textPreview = '[Tin nhắn mã hóa]';
                  }
                }
              }

              final ts = DateTime.tryParse(latestMsg['timestamp']?.toString() ?? '') ?? DateTime.now();
              _updateChatPreview(
                member.id,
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
            if (data['chatId']?.toString() != chatId) return;
            final msgId = (data['id'] ?? '').toString();
            if (msgId.isEmpty || _processedChatMsgIds.contains(msgId)) return;
            _processedChatMsgIds.add(msgId);
            await _handleIncomingChatMessage(msgId, data, member, chatId);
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
    String chatId,
  ) async {
    final senderUid = (d['senderUid'] as String? ?? '').trim();
    final senderEmail = (d['senderEmail'] as String? ?? '')
        .trim()
        .toLowerCase();
    final senderId = (d['senderId'] as String? ?? '').trim();

    debugPrint(
      '[AppState] 📥 handleIncoming: docId=$msgId senderUid=$senderUid senderEmail=$senderEmail myUid=$_currentUserUid activePeer=$_activeChatPeerUid',
    );

    // 1. Kiểm tra xem có phải tin nhắn của chính mình không
    final myNormalizedEmail = (_currentUserEmail ?? '').trim().toLowerCase();
    if (senderUid == _currentUserUid ||
        (senderEmail.isNotEmpty && senderEmail == myNormalizedEmail) ||
        senderId == 'me' ||
        senderId == _currentUserUid) {
      debugPrint('[AppState] ⏭️ Bỏ qua tin nhắn của chính mình');
      return;
    }

    // Cập nhật trạng thái 'delivered' cho tin nhắn của đối phương trên MySQL Backend
    final api = _tryGetApi();
    if (api != null) {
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

    // 2. Nếu đang mở màn hình chat với thành viên này thì bỏ qua không làm phiền
    if (_activeChatPeerUid != null &&
        (_activeChatPeerUid == member.id ||
            _activeChatPeerUid == senderUid ||
            (senderEmail.isNotEmpty && _activeChatPeerUid == senderEmail))) {
      debugPrint(
        '[AppState] ⏭️ Bỏ qua do đang trong màn hình chat với thành viên này',
      );
      return;
    }

    // 3. Giải mã nội dung tin nhắn
    final cipherB64 = d['ciphertextBase64'] as String? ?? '';
    final nonceB64 = d['nonceBase64'] as String? ?? '';
    final macB64 = d['macBase64'] as String? ?? '';
    final typeStr = d['type'] as String? ?? 'text';
    final isImage = typeStr == 'image';

    String textPreview = '';
    if (cipherB64.isNotEmpty && nonceB64.isNotEmpty && macB64.isNotEmpty) {
      try {
        final key =
            _chatKeyCache[chatId] ??
            await resolveChatKeyForPeer(peerUid: member.id, chatId: chatId);
        _chatKeyCache[chatId] = key;

        if (isImage) {
          textPreview = '[Hình ảnh]';
        } else {
          textPreview = await _crypto.decryptTextMessage(
            EncryptedPayload.fromBase64(
              ciphertextBase64: cipherB64,
              nonceBase64: nonceB64,
              macBase64: macB64,
            ),
            key,
          );
        }
      } catch (e) {
        debugPrint('[AppState] Lỗi giải mã tin nhắn nhận được: $e');
        _chatKeyCache.remove(chatId);
        textPreview = isImage ? '[Hình ảnh mã hóa]' : '[Tin nhắn mã hóa E2EE]';
      }
    } else {
      textPreview =
          (d['plaintext'] as String?) ?? (isImage ? '[Hình ảnh]' : '');
    }
    
    // Cập nhật preview tin nhắn
    final oldPreview = _chatPreviews[member.id];
    final ts = DateTime.tryParse(d['timestamp']?.toString() ?? '') ?? DateTime.now();
    _updateChatPreview(
      member.id,
      ChatPreviewInfo(
        lastMessageText: textPreview,
        timestamp: ts,
        unreadCount: (oldPreview?.unreadCount ?? 0) + 1,
        isFromMe: false,
      ),
    );

    if (textPreview.isNotEmpty && !isImage) {
      evaluateRisk(messageText: textPreview);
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

    debugPrint(
      '[AppState] 🚀 Decrypted: sender=$senderName text="$textPreview". Posting Messenger banner & notification',
    );
    _activeChatNotification = notification;
    notifyListeners();

    try {
      HapticFeedback.lightImpact();
    } catch (_) {}

    final notificationId = msgId.hashCode & 0x7FFFFFFF;
    await NotificationService.instance.showChatNotification(
      id: notificationId,
      title: senderName,
      body: textPreview,
      payload: senderUid.isNotEmpty ? senderUid : member.id,
    );
  }

  /// Kích hoạt sự kiện SOS khẩn cấp.
  ///
  /// Đóng gói payload, mã hóa AES-256-GCM và đẩy lên Firestore `sos_events/{sosId}`.
  Future<SosEvent> activateSos({
    required double lat,
    required double lng,
    required bool isMocked,
    required String senderName,
  }) async {
    final event = SosEvent(
      sosId: _uuid.v4(),
      senderName: senderName,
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
    } else {
      key = await resolveSosSessionKey(
        targetUid: peerUid,
        sessionKeyId: circleRoomId,
      );
    }
    final encrypted = await _sosService.encryptEvent(event: event, key: key);

    _activeSos = event;
    _lastEncryptedSos = encrypted;
    _isMySos = true;
    _isSosDelivered = false;
    _sosError = null;
    _incomingSosAudioBytes = null;
    _incomingSosAudioDurationSec = null;

    // Lưu bản ghi SOS đã mã hóa AES-256-GCM vào SQLite cục bộ (Data-at-Rest).
    unawaited(
      _encryptedLocalDb.saveSosEvent(
        ownerUid: _currentUserUid ?? 'local_guest',
        event: event,
      ),
    );

    final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
    addAuditLog('$hhmm - Bạn đã kích hoạt cảnh báo SOS (Đã mã hóa E2EE)');
    evaluateRisk(messageText: 'SOS khẩn cấp');

    notifyListeners();

    // 1. Đẩy lên MySQL Backend (`POST /api/sos-events`)
    final api = _tryGetApi();
    if (api != null) {
      try {
        await api.post('/api/sos-events', <String, dynamic>{
          'sosId': event.sosId,
          'encryptedEvent': encrypted.encryptedEvent,
          'encryptedLocation': encrypted.encryptedLocation,
          'senderUid': _currentUserUid ?? 'me',
          'senderEmail': _currentUserEmail ?? _userProfile?.email ?? '',
          'senderName': senderName,
          'status': 'active',
          'nonce': encrypted.nonceBase64,
          'sessionKeyId': circleRoomId,
          'recipientKeys': ?recipientKeys,
        });

        _isSosDelivered = true;
        addAuditLog(
          '$hhmm - Đã gửi cảnh báo SOS thành công lên máy chủ tới gia đình',
        );
        notifyListeners();
      } catch (e) {
        debugPrint('[AppState] activateSos backend error: $e');
        _isSosDelivered = false;
        _sosError = 'Lỗi gửi máy chủ: $e';
        addAuditLog('$hhmm - LỖI GỬI SOS LÊN MÁY CHỦ: $e');
        notifyListeners();
        rethrow;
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

      if (_activeSos != null && _activeSos!.sosId == sosId) {
        _activeSos = _activeSos!.copyWith(
          hasAudio: true,
          audioDurationSec: encryptedAudio.durationSeconds,
          audioMimeType: encryptedAudio.mimeType,
        );
        unawaited(
          _encryptedLocalDb.saveSosEvent(
            ownerUid: _currentUserUid ?? 'local_guest',
            event: _activeSos!,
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
    String? encryptedAudioBase64,
    int? audioDurationSec,
    String? audioMimeType,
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
      );

      if (encryptedAudioBase64 != null && encryptedAudioBase64.isNotEmpty) {
        try {
          final audioBytes = await _sosAudioService.decryptAudioBytes(
            encryptedBase64: encryptedAudioBase64,
            sessionKey: key,
          );
          _incomingSosAudioBytes = audioBytes;
          _incomingSosAudioDurationSec = audioDurationSec ?? 15;
          event = event.copyWith(
            hasAudio: true,
            audioDurationSec: _incomingSosAudioDurationSec,
            audioMimeType: audioMimeType ?? 'audio/mp4',
          );
        } catch (e) {
          debugPrint('[AppState] Không thể giải mã ghi âm SOS: $e');
        }
      }

      _activeSos = event;
      _isMySos = false;
      unawaited(
        _encryptedLocalDb.saveSosEvent(
          ownerUid: _currentUserUid ?? 'local_guest',
          event: event,
        ),
      );
      final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
      addAuditLog(
        '$hhmm - Nhận cảnh báo SOS hợp lệ từ "${event.senderName}" '
        '(đã giải mã E2EE${event.hasAudio ? " + ghi âm ${event.audioDurationSec ?? 15}s" : ""})',
      );
      evaluateRisk(messageText: 'SOS khẩn cấp');
      notifyListeners();
      return event;
    } on ReplayAttackException catch (e) {
      final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
      final String reason = switch (e.verdict) {
        ReplayVerdict.expired => 'gói tin quá hạn',
        ReplayVerdict.duplicateNonce => 'nonce trùng (gói tin bị phát lại)',
        ReplayVerdict.accepted => 'không xác định',
      };
      addAuditLog(
        '$hhmm - CẢNH BÁO TẤN CÔNG: từ chối gói tin SOS bị phát lại ($reason)',
      );
      notifyListeners();
      return null;
    } on SecretBoxAuthenticationError {
      final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
      addAuditLog(
        '$hhmm - CẢNH BÁO TẤN CÔNG: từ chối gói tin SOS bị can thiệp dữ liệu '
        '(MAC không khớp)',
      );
      notifyListeners();
      return null;
    }
  }

  /// Người dùng xác nhận an toàn → cập nhật Firestore `sos_events/{sosId}.status = 'resolved'`.
  Future<void> resolveSos() async {
    final SosEvent? current = _activeSos;
    if (current == null || current.isResolved) return;

    final String sosId = current.sosId;

    final api = _tryGetApi();
    if (api != null) {
      try {
        await api.patch('/api/sos-events/$sosId', <String, dynamic>{
          'status': 'resolved',
        });
      } catch (e) {
        debugPrint('[AppState] Lỗi resolveSos lên Backend: $e');
        final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
        addAuditLog('$hhmm - LỖI CẬP NHẬT AN TOÀN: $e');
        rethrow;
      }
    }

    unawaited(_sosAudioService.cancelRecording());
    unawaited(_sosAudioService.stopPlayback());
    _isRecordingSosAudio = false;
    _isPlayingSosAudio = false;
    _incomingSosAudioBytes = null;
    _incomingSosAudioDurationSec = null;

    _activeSos = current.resolve();
    _isMySos = false;
    _isSosDelivered = false;
    _sosError = null;
    unawaited(
      _encryptedLocalDb.saveSosEvent(
        ownerUid: _currentUserUid ?? 'local_guest',
        event: _activeSos!,
      ),
    );

    final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
    addAuditLog('$hhmm - Bạn đã xác nhận an toàn (SOS đã kết thúc)');
    evaluateRisk(isOutsideSafeZone: false);
    notifyListeners();
  }

  /// Người nhận xác nhận đã hỗ trợ sự kiện SOS (ẩn banner phía người nhận).
  void dismissIncomingSos() {
    if (_activeSos != null && !_isMySos) {
      unawaited(_sosAudioService.stopPlayback());
      _isPlayingSosAudio = false;
      _incomingSosAudioBytes = null;
      _incomingSosAudioDurationSec = null;
      final senderName = _activeSos!.senderName;
      _activeSos = null;
      final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
      addAuditLog(
        '$hhmm - Bạn đã xác nhận hỗ trợ sự kiện SOS của "$senderName"',
      );
      notifyListeners();
    }
  }

  /// Tự động xóa cảnh báo SOS khi đối phương đã an toàn trên Firestore.
  void clearIncomingSos(String sosId) {
    if (_activeSos != null && _activeSos!.sosId == sosId && !_isMySos) {
      unawaited(_sosAudioService.stopPlayback());
      _isPlayingSosAudio = false;
      _incomingSosAudioBytes = null;
      _incomingSosAudioDurationSec = null;
      final senderName = _activeSos!.senderName;
      _activeSos = null;
      final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
      addAuditLog('$hhmm - "$senderName" đã an toàn (Cảnh báo SOS kết thúc)');
      notifyListeners();
    }
  }

  Future<void> _handleSosEventPayload(Map<String, dynamic> data) async {
    final String sosId = (data['sosId'] ?? data['id'] ?? '').toString();
    if (sosId.isEmpty) return;
    final String senderUid = data['senderUid'] as String? ?? '';
    final String status = data['status'] as String? ?? 'active';

    final bool isMine =
        (senderUid.isNotEmpty && senderUid == _currentUserUid) ||
        (senderUid == 'me' && _isMySos);
    if (isMine) return;

    if (status.toLowerCase() == 'active') {
      final encAudio = data['encryptedAudio'] as String?;
      final audioDuration = (data['audioDurationSec'] as num?)?.toInt();
      final audioMime = data['audioMimeType'] as String?;
      final senderEmail = data['senderEmail'] as String?;
      final sessId =
          data['sessionKeyId'] as String? ??
          getCircleRoomId(peerEmail: senderEmail, peerUid: senderUid);

      if (_activeSos == null || _activeSos!.sosId != sosId) {
        final encEvent = data['encryptedEvent'] as String? ?? '';
        final encLoc = data['encryptedLocation'] as String? ?? '';

        if (encEvent.isNotEmpty && encLoc.isNotEmpty) {
          final key = await resolveSosSessionKey(
            targetUid: senderUid,
            senderEmail: senderEmail,
            sessionKeyId: sessId,
            recipientKeys: data['recipientKeys'] as Map<String, dynamic>?,
          );
          await receiveIncomingSos(
            encryptedEventBase64: encEvent,
            encryptedLocationBase64: encLoc,
            key: key,
            encryptedAudioBase64: encAudio,
            audioDurationSec: audioDuration,
            audioMimeType: audioMime,
          );
        }
      } else if (encAudio != null &&
          encAudio.isNotEmpty &&
          !hasIncomingSosAudio) {
        // Bản cập nhật `sos:updated` mang đoạn ghi âm 15s vừa gửi bổ sung sau SOS ban đầu.
        try {
          final key = await resolveSosSessionKey(
            targetUid: senderUid,
            senderEmail: senderEmail,
            sessionKeyId: sessId,
            recipientKeys: data['recipientKeys'] as Map<String, dynamic>?,
          );
          final audioBytes = await _sosAudioService.decryptAudioBytes(
            encryptedBase64: encAudio,
            sessionKey: key,
          );
          _incomingSosAudioBytes = audioBytes;
          _incomingSosAudioDurationSec = audioDuration ?? 15;
          _activeSos = _activeSos!.copyWith(
            hasAudio: true,
            audioDurationSec: _incomingSosAudioDurationSec,
            audioMimeType: audioMime ?? 'audio/mp4',
          );
          notifyListeners();
        } catch (e) {
          debugPrint('[AppState] Lỗi giải mã bản ghi âm SOS bổ sung: $e');
        }
      }
    } else if (status.toLowerCase() == 'resolved' ||
        status.toLowerCase() == 'cancelled') {
      clearIncomingSos(sosId);
    }
  }

  /// Lắng nghe các sự kiện SOS theo thời gian thực từ MySQL Backend + Socket.IO.
  void initSosListener() {
    _sosEventsSub?.cancel();
    final api = _tryGetApi();
    final realtime = _tryGetRealtime();

    if (api != null) {
      api
          .get('/api/sos-events')
          .then((resp) async {
            final raw = resp['events'] as List<dynamic>? ?? const <dynamic>[];
            for (final item in raw) {
              if (item is Map) {
                await _handleSosEventPayload(Map<String, dynamic>.from(item));
              }
            }
          })
          .catchError((Object e) {
            debugPrint('[AppState] initial sos_events fetch skipped: $e');
          });
    }

    if (realtime != null) {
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

  /// Ghi một dòng vào nhật ký kiểm toán (hiển thị ở `SecurityScreen`).
  void addAuditLog(String entry) {
    _auditLogs.insert(0, entry);
    if (_auditLogs.length > 50) {
      _auditLogs.removeLast();
    }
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

    final api = _tryGetApi();
    if (api != null &&
        currentUser != null &&
        normalizedEmail.isNotEmpty &&
        lookupError == null) {
      try {
        final realPeerUid = isUidLike(peerUid) ? peerUid : null;
        final payload = <String, dynamic>{
          'fromUid': currentUser.uid,
          'fromName': currentUser.displayName,
          'fromEmail': _normalizeEmail(currentUser.email),
          'senderUid': currentUser.uid,
          'toEmail': normalizedEmail,
          'toUid': realPeerUid,
          'recipientUid': realPeerUid,
          'relation': relation.trim(),
          'avatarColor': memberColor.toARGB32(),
          'status': 'pending',
        };
        await api.post('/api/invitations', payload);
      } catch (e) {
        debugPrint('[AppState] Gửi invitation backend error: $e');
      }
    }

    final existing = _familyMembers.indexWhere(
      (element) =>
          element.id == peerUid ||
          (normalizedEmail.isNotEmpty &&
              element.email != null &&
              element.email == normalizedEmail),
    );
    if (existing == -1) {
      _familyMembers.add(member);
    } else {
      _familyMembers[existing] = member;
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
  }) {
    final normalizedTargetId = targetId.trim();
    final fromUid = (data['fromUid'] ?? data['senderUid'])?.toString();
    final toUid = (data['toUid'] ?? data['recipientUid'])?.toString();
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

    final incomingMatch =
        currentEmail.isNotEmpty &&
        invitedEmail == currentEmail &&
        ((fromUid != null && fromUid == normalizedTargetId) ||
            senderEmail == normalizedTargetId.trim().toLowerCase());

    final outgoingMatch =
        currentUid.isNotEmpty &&
        currentUid == (data['fromUid'] ?? data['senderUid'])?.toString() &&
        ((toUid != null && toUid == normalizedTargetId) ||
            invitedEmail == normalizedTargetId.trim().toLowerCase());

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

    final myEmail = _currentUserEmail;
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

    final api = _tryGetApi();
    if (api != null) {
      try {
        final resp = await api.get('/api/invitations');
        final raw = resp['invitations'] as List<dynamic>? ?? const <dynamic>[];
        for (final item in raw) {
          if (item is! Map) continue;
          final data = Map<String, dynamic>.from(item);
          final invId = (data['id'] ?? '').toString();
          if (invId.isEmpty) continue;
          if (matchesInvitationForAcceptance(
            data,
            currentUserEmail: myEmail,
            currentUserUid: myUid,
            targetId: id,
          )) {
            await api.patch('/api/invitations/$invId', <String, dynamic>{
              'status': 'accepted',
            });
          }
        }
      } catch (e) {
        debugPrint('[AppState] acceptInvitation invitations update failed: $e');
      }
    }

    if (myUid != null && myUid.isNotEmpty && targetPeerUid.isNotEmpty) {
      await _addCircleMember(targetPeerUid);
    }
    await syncCircleMembersToFirestore();
    unawaited(refreshCircleMembers());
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

    final api = _tryGetApi();
    if (api != null) {
      try {
        final myEmail = _currentUserEmail;
        final myUid = _currentUserUid;
        final resp = await api.get('/api/invitations');
        final raw = resp['invitations'] as List<dynamic>? ?? const <dynamic>[];
        for (final item in raw) {
          if (item is! Map) continue;
          final data = Map<String, dynamic>.from(item);
          final invId = (data['id'] ?? '').toString();
          if (invId.isEmpty) continue;
          if (matchesInvitationForAcceptance(
            data,
            currentUserEmail: myEmail,
            currentUserUid: myUid,
            targetId: id,
          )) {
            await api.patch('/api/invitations/$invId', <String, dynamic>{
              'status': 'rejected',
            });
          }
        }
      } catch (e) {
        debugPrint('[AppState] rejectInvitation failed: $e');
      }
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
    notifyListeners();
  }

  String? _myPairingCode;
  String? get myPairingCode => _myPairingCode;

  /// Sinh mã mời 6 số ngẫu nhiên mật mã an toàn (CSPRNG) và lưu lên MySQL Backend với thời hạn 10 phút.
  Future<String> generatePairingCode() async {
    final code = (100000 + Random.secure().nextInt(900000)).toString();
    _myPairingCode = code;
    final currentUser = _userProfile ?? _auth.currentProfile;
    final expiresAt = DateTime.now().add(const Duration(minutes: 10));
    final api = _tryGetApi();
    if (api != null) {
      try {
        await api.post('/api/pairing-codes', <String, dynamic>{
          'code': code,
          'uid': currentUser?.uid ?? _currentUserUid ?? 'anonymous',
          'name': currentUser?.displayName ?? 'Thành viên',
          'email': _currentUserEmail,
          'expiresAt': expiresAt.toIso8601String(),
        });
      } catch (e) {
        debugPrint('[AppState] generatePairingCode backend skipped: $e');
      }
    }
    final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
    addAuditLog(
      '$hhmm - [MÃ MỜI] Đã tạo mã kết nối mới: $code (hết hạn sau 10 phút)',
    );
    notifyListeners();
    return code;
  }

  /// Tra cứu và đổi mã mời 6 số trên MySQL Backend (`POST /api/pairing-codes/{code}/redeem`).
  Future<bool> connectWithPairingCode({
    required String code,
    String? memberName,
  }) async {
    final cleanCode = code.trim();
    if (cleanCode.length != 6) return false;
    final api = _tryGetApi();
    if (api == null) return false;

    try {
      final getResp = await api.get('/api/pairing-codes/$cleanCode');
      final data = getResp['pairing'] as Map<String, dynamic>?;
      if (data == null || data['status'] != 'active') {
        return false;
      }

      final rawExpiresAt = data['expiresAt'];
      if (rawExpiresAt == null) return false;
      final DateTime? expiresAtDate = rawExpiresAt is DateTime
          ? rawExpiresAt
          : DateTime.tryParse(rawExpiresAt.toString());
      if (expiresAtDate == null || !DateTime.now().isBefore(expiresAtDate)) {
        return false;
      }

      var fromUid = data['uid']?.toString().trim();
      final partnerEmail = data['email']?.toString();
      if (fromUid != null && fromUid == _currentUserUid) {
        return false;
      }
      if (fromUid == null ||
          !isUidLike(fromUid) ||
          isSyntheticMemberUid(fromUid, email: partnerEmail)) {
        final lookup = await _lookupUserByEmail(_normalizeEmail(partnerEmail));
        if (!lookup.found || lookup.uid == null) {
          return false;
        }
        fromUid = lookup.uid;
      }
      final partnerName = (memberName != null && memberName.trim().isNotEmpty)
          ? memberName.trim()
          : (data['name']?.toString() ?? 'Thành viên ($cleanCode)');

      await api.post('/api/pairing-codes/$cleanCode/redeem');

      addFamilyMember(
        name: partnerName,
        relation: 'Người thân',
        email: partnerEmail,
        uid: fromUid,
        status: MemberConnectionStatus.accepted,
      );

      final myUid = _currentUserUid;
      if (myUid != null &&
          myUid.isNotEmpty &&
          fromUid != null &&
          fromUid.isNotEmpty) {
        await _addCircleMember(fromUid);
      }
      await syncCircleMembersToFirestore();
      final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
      addAuditLog(
        '$hhmm - [MÃ MỜI 1 CHIỀU] Đã kết nối ngay với "$partnerName" bằng mã mời 6 số • không cần chấp thuận xác nhận',
      );
      return true;
    } catch (e) {
      debugPrint('[AppState] connectWithPairingCode backend error: $e');
      return false;
    }
  }

  /// Đồng bộ danh sách UID các thành viên trong vòng tròn gia đình vào users/{uid}.members trên Firestore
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

  /// Xóa thành viên khỏi vòng tròn gia đình theo ID.
  Future<void> removeFamilyMember(String id) async {
    final int index = _familyMembers.indexWhere(
      (m) =>
          m.id == id ||
          (_normalizeEmail(m.email) == _normalizeEmail(id) &&
              _normalizeEmail(m.email).isNotEmpty),
    );
    if (index != -1) {
      final member = _familyMembers[index];
      _familyMembers.removeAt(index);
      final String hhmm = DateTime.now().toIso8601String().substring(11, 16);
      addAuditLog(
        '$hhmm - [GIA ĐÌNH] Đã ngắt kết nối thành viên "${member.name}" khỏi vòng tròn',
      );

      final myUid = _currentUserUid;
      if (myUid != null && myUid.isNotEmpty) {
        final api = _tryGetApi();
        if (api != null) {
          try {
            final resp = await api.get('/api/invitations');
            final raw =
                resp['invitations'] as List<dynamic>? ?? const <dynamic>[];
            for (final item in raw) {
              if (item is! Map) continue;
              final data = Map<String, dynamic>.from(item);
              final invId = (data['id'] ?? '').toString();
              if (invId.isEmpty) continue;
              final toUid = (data['toUid'] ?? data['recipientUid'])?.toString();
              final fromUid = (data['fromUid'] ?? data['senderUid'])
                  ?.toString();
              final toEmail = (data['toEmail'] ?? '').toString();
              final isMatch =
                  (fromUid == myUid &&
                      ((toUid != null && toUid == id) ||
                          (_normalizeEmail(toEmail) ==
                                  _normalizeEmail(member.email) &&
                              _normalizeEmail(toEmail).isNotEmpty))) ||
                  (fromUid == id &&
                      _normalizeEmail(toEmail) ==
                          _normalizeEmail(_currentUserEmail));
              if (isMatch) {
                await api.patch('/api/invitations/$invId', <String, dynamic>{
                  'status': 'cancelled',
                });
              }
            }
          } catch (e) {
            debugPrint(
              '[AppState] removeFamilyMember invitations cancel error: $e',
            );
          }
        }

        await _removeCircleMember(member.id.isNotEmpty ? member.id : id);
      }
      notifyListeners();
    }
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
      notifyListeners();
    }
  }

  Future<void> requestGuardianRole(String targetUid) async {
    final api = _tryGetApi();
    if (api == null) return;
    final resp = await api.requestGuardian(targetUid);
    final guardian = resp['guardian'] as Map<String, dynamic>?;
    final status = (guardian?['guardianStatus'] as String?) ?? 'pending';
    final idx = _familyMembers.indexWhere((m) => m.id == targetUid);
    if (idx != -1) {
      _familyMembers[idx] = _familyMembers[idx].copyWith(
        isGuardian: true,
        outgoingGuardianStatus: status,
      );
      notifyListeners();
    }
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
  }) async {
    final api = _tryGetApi();
    final myUid = _currentUserUid;
    if (api == null || myUid == null || myUid.isEmpty) {
      throw StateError('Chưa kết nối Backend hoặc chưa đăng nhập.');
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
      extra: {'radiusKm': radiusKm, 'zoneType': zoneType},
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
        isActive: isActive,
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
    );
    final idx = _guardianSafeZones.indexWhere((z) => z.id == savedZone.id);
    if (idx == -1) {
      _guardianSafeZones = [savedZone, ..._guardianSafeZones];
    } else {
      final copy = List<Geofence>.from(_guardianSafeZones);
      copy[idx] = savedZone;
      _guardianSafeZones = copy;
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
    _guardianSafeZones = _guardianSafeZones
        .map((z) => z.id == zoneId ? z.copyWith(isEnabled: isActive) : z)
        .toList();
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

  /// Bật/tắt khoá sinh trắc học cho vùng dữ liệu nhạy cảm.
  void setSensitiveDataLock(bool enabled) {
    _sensitiveDataLockEnabled = enabled;
    notifyListeners();
  }

  /// Bật/tắt cờ chống chụp màn hình (gọi native FLAG_SECURE).
  Future<void> setFlagSecure(bool enabled) async {
    _flagSecureEnabled = enabled;
    await _tamper.setFlagSecure(enabled);
    await refreshTamperReport();
    notifyListeners();
  }

  /// Làm mới báo cáo toàn vẹn thiết bị (root, GPS giả lập, FLAG_SECURE).
  Future<TamperReport> refreshTamperReport() async {
    final report = await _tamper.inspect(
      position: _lastPosition,
      screenCaptureProtected: _flagSecureEnabled,
    );
    _tamperReport = report;
    notifyListeners();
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
        _auditLogs.insert(
          0,
          '[XÁC THỰC] Đăng nhập Google: ${profile.email} • Khóa X25519 Keystore: ${profile.publicKeyFingerprint}',
        );
        notifyListeners();
        return true;
      }
      return false;
    } catch (e) {
      _auditLogs.insert(0, '[CẢNH BÁO] Đăng nhập Google thất bại: $e');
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
    unawaited(_sosAudioService.cancelRecording());
    unawaited(_sosAudioService.stopPlayback());
    _isRecordingSosAudio = false;
    _isPlayingSosAudio = false;
    _incomingSosAudioBytes = null;
    _incomingSosAudioDurationSec = null;
    if (prevUid != null && prevUid.isNotEmpty) {
      unawaited(_encryptedLocalDb.clearOwnerData(prevUid));
    }
    _clearCurrentUserInvitationState();
    _activeDirectionRoute = null;
    _focusedLocation = null;
    _focusedMemberId = null;
    _selectedNavIndex = 0;
    await _biometric.lock();
    HttpBackendApiClient.shared.setDemoToken(null);
    SocketIoRealtimeService.shared.setDemoToken(null);
    await _auth.signOut();
    _userProfile = null;
    _auditLogs.insert(0, '[XÁC THỰC] Đã đăng xuất tài khoản: $email');
    notifyListeners();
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

      HttpBackendApiClient.shared.setDemoToken('demo:$safeUid');
      SocketIoRealtimeService.shared.setDemoToken('demo:$safeUid');

      final profile = await _auth.provisionOrLoadUserKeys(
        uid: safeUid,
        displayName: displayName.trim().isEmpty
            ? (demoMatch != null
                  ? 'Thành viên M${demoMatch.group(1)}'
                  : 'Người dùng kiểm thử')
            : displayName.trim(),
        email: normalizedEmail,
      );
      _userProfile = profile;
      _syncCurrentUserInvitationState(profile);
      _auditLogs.insert(
        0,
        '[XÁC THỰC] Đăng nhập tài khoản kiểm thử: ${profile.email} • Khóa X25519 Keystore: ${profile.publicKeyFingerprint}',
      );
      notifyListeners();
      return profile;
    } finally {
      _isAuthLoading = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    unawaited(_sosAudioService.dispose());
    _authSub?.cancel();
    _invitationEventSub?.cancel();
    _pairingEventSub?.cancel();
    _socketConnectedSub?.cancel();
    _sosEventsSub?.cancel();
    _locationsSub?.cancel();
    _geofenceEventsSub?.cancel();
    _safeZoneUpdatedSub?.cancel();
    _safeZoneDeletedSub?.cancel();
    _circleMemberUpdatedSub?.cancel();
    _circlePrivacyUpdatedSub?.cancel();
    _guardianRequestSub?.cancel();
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
