import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:sos_safe_family/core/backend_config.dart';

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/data/models/chat_message.dart';
import 'package:sos_safe_family/data/services/auth_service.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';
import 'package:sos_safe_family/data/services/realtime_socket_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/presentation/screens/call_screen.dart';
import 'package:sos_safe_family/presentation/widgets/key_recovery_dialog.dart';
import 'package:sos_safe_family/presentation/screens/member_detail_screen.dart';
import 'package:uuid/uuid.dart';

/// Key của nút gọi điện thoại bảo mật trên AppBar (dùng cho test).
const Key callButtonKey = Key('call_button');

/// Màn hình nhắn tin bảo mật E2EE của gia đình.
///
/// Backend V2: mỗi gia đình có một nhóm chat duy nhất. Mở từ một thành viên
/// vẫn vào nhóm gia đình đó; khóa nội dung từng tin được bọc riêng cho từng
/// thành viên (recipientKeys), máy chủ chỉ thấy ciphertext.
class FamilyChatScreen extends StatefulWidget {
  const FamilyChatScreen({
    super.key,
    required this.memberName,
    this.peerEmail,
    this.memberId,
    this.peerPhotoUrl,
    this.isGroup = false,
    this.familyId,
    this.familyName,
    this.profileWaitTimeout = const Duration(seconds: 15),
    this.apiClient,
    this.realtimeService,
    this.secureStorage,
  });

  /// Nhóm chat gia đình (toàn bộ thành viên cùng một phòng).
  const FamilyChatScreen.familyGroup({
    super.key,
    this.familyId,
    this.familyName,
    this.profileWaitTimeout = const Duration(seconds: 15),
    this.apiClient,
    this.realtimeService,
    this.secureStorage,
  }) : memberName = familyName ?? 'Nhóm gia đình',
       peerEmail = null,
       memberId = null,
       peerPhotoUrl = null,
       isGroup = true;

  final String memberName;
  final String? peerEmail;
  final String? memberId;
  final String? peerPhotoUrl;
  final bool isGroup;
  final String? familyId;
  final String? familyName;
  final Duration profileWaitTimeout;
  final BackendApiClient? apiClient;
  final RealtimeSocketService? realtimeService;
  final SecureStorageService? secureStorage;

  @override
  State<FamilyChatScreen> createState() => _FamilyChatScreenState();
}

class _FamilyChatScreenState extends State<FamilyChatScreen> {
  final CryptoService _crypto = CryptoService();
  late final SecureStorageService _storage;
  final ImagePicker _picker = ImagePicker();
  final TextEditingController _inputController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final List<ChatMessage> _messages = [];

  StreamSubscription<Map<String, dynamic>>? _chatSub;
  StreamSubscription<Map<String, dynamic>>? _chatDeleteSub;
  AppState? _observedAppState;
  VoidCallback? _lateAuthListener;
  Timer? _waitPollTimer;
  String _chatId = '';
  String? _myEmail;
  String? _myUid;
  String _myName = 'Tôi';

  Uint8List? _sharedKey;
  String? _peerPublicKeyB64;
  bool _isE2EE = false;
  bool _isLoading = true;
  bool _hasConnectionError = false;
  bool _authMissingError = false;

  bool _isInspectorEnabled = true;
  bool _isSending = false;

  String _peerDisplayName = '';
  String? _peerEmail;
  String? _peerPhotoUrl;
  String? _myPhotoUrl;
  String _resolvedPeerUid = '';
  bool _isDemoFallbackRoom = false;
  bool _isFamilyGroupChat = false;
  List<String> _groupMemberUids = const [];
  String? _groupFamilyName;

  bool get _groupMode => widget.isGroup || _isFamilyGroupChat;
  String get _titleName => _groupMode
      ? (_groupFamilyName ?? widget.familyName ?? 'Nhóm gia đình')
      : _peerTitleName;

  String _peerNickname = '';
  String _peerOriginalName = '';

  String get _peerTitleName =>
      _peerNickname.trim().isNotEmpty ? _peerNickname.trim() : _peerDisplayName;

  int _selectedEphemeralSeconds = 0;
  StreamSubscription<Map<String, dynamic>>? _chatDocSub;
  bool _isPeerTyping = false;
  Timer? _peerTypingExpiryTimer;
  bool _isCurrentlyTyping = false;
  Timer? _typingDebounceTimer;
  DateTime? _lastTypingWriteTime;

  @override
  void initState() {
    super.initState();
    _peerPhotoUrl = widget.peerPhotoUrl;
    _storage = widget.secureStorage ?? SecureStorageService();
    _inputController.addListener(_onTextChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        try {
          _observedAppState = AppScope.read(context);
          final peerId = widget.isGroup
              ? AppState.familyGroupPreviewKey
              : (widget.memberId ?? _resolvedPeerUid);
          _observedAppState?.setActiveChatPeerUid(peerId);
          _observedAppState?.markChatAsRead(peerId);
        } catch (_) {}
      }
      _bootstrap();
    });
  }

  @override
  void dispose() {
    _inputController.removeListener(_onTextChanged);
    _stopTyping();
    if (_chatId.isNotEmpty) {
      _tryGetRealtime()?.leaveRoom('chat:$_chatId');
    }
    _chatDocSub?.cancel();
    _peerTypingExpiryTimer?.cancel();
    _typingDebounceTimer?.cancel();
    try {
      if (_observedAppState != null &&
          (_observedAppState!.activeChatPeerUid == widget.memberId ||
              _observedAppState!.activeChatPeerUid ==
                  AppState.familyGroupPreviewKey ||
              _observedAppState!.activeChatPeerUid == _resolvedPeerUid)) {
        _observedAppState!.setActiveChatPeerUid(null);
      }
    } catch (_) {}
    _waitPollTimer?.cancel();
    if (_lateAuthListener != null && _observedAppState != null) {
      _observedAppState!.removeListener(_lateAuthListener!);
    }
    _chatSub?.cancel();
    _chatDeleteSub?.cancel();
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  BackendApiClient? _tryGetApi() {
    return widget.apiClient ?? _observedAppState?.apiClient;
  }

  RealtimeSocketService? _tryGetRealtime() {
    return widget.realtimeService ?? _observedAppState?.realtimeService;
  }

  static DateTime? _parseDate(dynamic raw) {
    if (raw == null) return null;
    if (raw is DateTime) return raw.toLocal();
    if (raw is int) return DateTime.fromMillisecondsSinceEpoch(raw).toLocal();
    if (raw is String) return DateTime.tryParse(raw)?.toLocal();
    return null;
  }

  /// Chờ `AppState.userProfile` sẵn sàng (poll 300ms + listener) tối đa [widget.profileWaitTimeout].
  Future<UserSecurityProfile?> _waitForProfile() async {
    AppState? appState;
    try {
      appState = AppScope.read(context);
      _observedAppState = appState;
    } catch (_) {
      return null;
    }

    final immediate = appState.userProfile;
    if (immediate != null && immediate.uid.isNotEmpty) {
      return immediate;
    }

    final completer = Completer<UserSecurityProfile?>();
    Timer? timeoutTimer;
    void Function()? listener;

    void finish(UserSecurityProfile? profile) {
      if (completer.isCompleted) return;
      _waitPollTimer?.cancel();
      _waitPollTimer = null;
      timeoutTimer?.cancel();
      if (listener != null) {
        appState?.removeListener(listener);
      }
      completer.complete(profile);
    }

    listener = () {
      if (!mounted) {
        finish(null);
        return;
      }
      final current = appState?.userProfile;
      if (current != null && current.uid.isNotEmpty) {
        finish(current);
      }
    };
    appState.addListener(listener);

    _waitPollTimer?.cancel();
    _waitPollTimer = Timer.periodic(const Duration(milliseconds: 300), (_) {
      if (!mounted) {
        finish(null);
        return;
      }
      final current = appState?.userProfile;
      if (current != null && current.uid.isNotEmpty) {
        finish(current);
      }
    });

    timeoutTimer = Timer(widget.profileWaitTimeout, () {
      final current = appState?.userProfile;
      finish((current != null && current.uid.isNotEmpty) ? current : null);
    });

    return completer.future;
  }

  void _ensureLateAuthAutoRetry(AppState? appState) {
    if (appState == null || _lateAuthListener != null) return;
    _lateAuthListener = () {
      if (!mounted) return;
      final profile = appState.userProfile;
      if (profile != null && profile.uid.isNotEmpty && _authMissingError) {
        appState.removeListener(_lateAuthListener!);
        _lateAuthListener = null;
        _bootstrap();
      }
    };
    appState.addListener(_lateAuthListener!);
  }

  /// Thiết lập khóa phiên phòng chat và lắng nghe tin nhắn Firestore.
  ///
  /// Quy trình thỏa thuận khóa E2EE thật:
  /// 1. Chờ `AppState.userProfile` hợp lệ (không tính room/key khi `_myUid` null).
  /// 2. Lấy `publicKey` của đối phương (peer) từ Firestore collection `users/{peerUid}`.
  /// 3. Nạp khóa bí mật của chính mình từ Android Keystore (SecureStorage).
  /// 4. Thực hiện ECDH X25519 + HKDF-SHA256 để sinh ra cùng 1 khóa phiên AES-256.
  /// 5. Nếu thiếu peer key: Từ chối Fail-Closed (`MissingPeerPublicKeyException`), tuyệt đối không hạ cấp khóa tĩnh.
  Future<void> _bootstrap() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _hasConnectionError = false;
      _authMissingError = false;
    });

    final user = await _waitForProfile();
    if (!mounted) return;

    if (user == null || user.uid.isEmpty) {
      _ensureLateAuthAutoRetry(_observedAppState);
      setState(() {
        _myEmail = null;
        _myUid = null;
        _chatId = '';
        _sharedKey = null;
        _isLoading = false;
        _hasConnectionError = true;
        _authMissingError = true;
      });
      return;
    }

    _myEmail = user.email;
    _myUid = user.uid;
    _myName = user.displayName.isNotEmpty ? user.displayName : 'Tôi';
    _myPhotoUrl = user.photoUrl;

    _peerDisplayName = widget.memberName;
    _peerEmail = widget.peerEmail;
    _resolvedPeerUid = (widget.memberId ?? '').trim();

    final api = _tryGetApi();

    if (_resolvedPeerUid.isNotEmpty && AppState.isUidLike(_resolvedPeerUid)) {
      // giữ UID thật
    } else if (api != null &&
        widget.peerEmail != null &&
        widget.peerEmail!.trim().isNotEmpty) {
      try {
        final emailLookup = await api.get(
          '/api/users/by-email?email=${Uri.encodeQueryComponent(widget.peerEmail!.trim().toLowerCase())}',
        );
        final u = emailLookup['user'] as Map<String, dynamic>?;
        if (u != null && (u['uid'] as String? ?? '').isNotEmpty) {
          _resolvedPeerUid = u['uid'] as String;
          final p = u['photoUrl'] as String?;
          if (p != null && p.isNotEmpty) {
            _peerPhotoUrl = p;
          }
        }
      } catch (_) {}
    }

    if (_myUid != null &&
        _myUid!.isNotEmpty &&
        _resolvedPeerUid.isNotEmpty &&
        AppState.isUidLike(_resolvedPeerUid)) {
      _chatId = AppState.buildChatRoomId(
        myUid: _myUid!,
        peerUid: _resolvedPeerUid,
      );
      _isDemoFallbackRoom = false;
    } else {
      final myE = (_myEmail ?? 'user_a').trim().toLowerCase();
      final peerE = (widget.peerEmail ?? widget.memberName)
          .trim()
          .toLowerCase();
      final sorted = [myE, peerE]..sort();
      _chatId =
          'chat_${sorted[0].replaceAll(RegExp(r'[^a-z0-9]'), '_')}___${sorted[1].replaceAll(RegExp(r'[^a-z0-9]'), '_')}';
      _isDemoFallbackRoom = true;
    }

    // 0. Backend V2: nếu mở nhóm chung (`widget.isGroup`) -> lấy nhóm chat gia đình;
    // nếu mở từ 1 thành viên cụ thể -> tạo/lấy phòng chat riêng 1-1 E2EE trong gia đình.
    final appState = _observedAppState;
    if (api != null && widget.isGroup) {
      try {
        if (appState != null && appState.myFamily == null) {
          await appState.refreshFamilyData();
        }
        final effectiveFamilyId = widget.familyId ?? appState?.myFamily?.id;
        if (effectiveFamilyId != null) {
          final resp = await api.ensureFamilyChat(familyId: effectiveFamilyId);
          final chat = resp['chat'] is Map
              ? Map<String, dynamic>.from(resp['chat'] as Map)
              : resp;
          final chatId = (chat['chatId'] ?? chat['id'])?.toString();
          if (chatId != null && chatId.isNotEmpty) {
            _chatId = chatId;
            _isDemoFallbackRoom = false;
            _isFamilyGroupChat = true;
            final members = chat['members'];
            _groupMemberUids = members is List
                ? members.map((e) => e.toString()).toList()
                : (appState?.myFamily?.members.map((m) => m.uid).toList() ??
                      const []);
            _groupFamilyName = widget.familyName ?? appState?.myFamily?.name;
            _peerDisplayName = _groupFamilyName ?? 'Nhóm gia đình';
          }
        }
      } catch (e) {
        debugPrint('[FamilyChatScreen] ensureFamilyChat skipped: $e');
      }
    } else if (api != null &&
        _resolvedPeerUid.isNotEmpty &&
        AppState.isUidLike(_resolvedPeerUid)) {
      // Mở chat riêng 1-1 E2EE với bố/mẹ/con trong cùng gia đình.
      try {
        final resp = await api.ensureFamilyChat(
          peerUid: _resolvedPeerUid,
          direct: true,
        );
        final chat = resp['chat'] is Map
            ? Map<String, dynamic>.from(resp['chat'] as Map)
            : resp;
        final chatId = (chat['chatId'] ?? chat['id'])?.toString();
        final chatType = chat['chatType']?.toString();
        final members = chat['members'];
        if (chatId != null && chatId.isNotEmpty) {
          _chatId = chatId;
          _isDemoFallbackRoom = false;
          if (chatType == 'direct' || chatId.startsWith('dm_')) {
            _isFamilyGroupChat = false;
            _groupMemberUids = members is List
                ? members.map((e) => e.toString()).toList()
                : <String>[_myUid!, _resolvedPeerUid];
          } else if (members is List) {
            _groupMemberUids = members.map((e) => e.toString()).toList();
            _isFamilyGroupChat = true;
            _groupFamilyName = widget.familyName ?? appState?.myFamily?.name;
          }
        }
      } catch (e) {
        debugPrint('[FamilyChatScreen] ensure direct chat by peer skipped: $e');
      }
    }

    // 1. Thử truy vấn Public Key của peer từ MySQL Backend
    String? peerPublicKeyB64;
    if (api != null) {
      try {
        final peerLookupUid = _resolvedPeerUid.isNotEmpty
            ? _resolvedPeerUid
            : widget.memberId;
        if (peerLookupUid != null &&
            peerLookupUid.isNotEmpty &&
            AppState.isUidLike(peerLookupUid)) {
          final resp = await api.get('/api/users/$peerLookupUid');
          final data = resp['user'] as Map<String, dynamic>?;
          if (data != null) {
            peerPublicKeyB64 = data['publicKey'] as String?;
            final dbName = data['displayName'] as String?;
            if (dbName != null && dbName.isNotEmpty) {
              _peerDisplayName = dbName;
            }
            final dbEmail = data['email'] as String?;
            if (dbEmail != null && dbEmail.isNotEmpty) {
              _peerEmail = dbEmail;
            }
            final dbPhoto = data['photoUrl'] as String?;
            if (dbPhoto != null && dbPhoto.isNotEmpty) {
              _peerPhotoUrl = dbPhoto;
            }
          }
        }

        if (peerPublicKeyB64 == null &&
            widget.peerEmail != null &&
            widget.peerEmail!.isNotEmpty) {
          final resp = await api.get(
            '/api/users/by-email?email=${Uri.encodeQueryComponent(widget.peerEmail!.trim().toLowerCase())}',
          );
          final data = resp['user'] as Map<String, dynamic>?;
          if (data != null) {
            peerPublicKeyB64 = data['publicKey'] as String?;
            final dbName = data['displayName'] as String?;
            if (dbName != null && dbName.isNotEmpty) {
              _peerDisplayName = dbName;
            }
            final dbEmail = data['email'] as String?;
            if (dbEmail != null && dbEmail.isNotEmpty) {
              _peerEmail = dbEmail;
            }
            final dbPhoto = data['photoUrl'] as String?;
            if (dbPhoto != null && dbPhoto.isNotEmpty) {
              _peerPhotoUrl = dbPhoto;
            }
            final foundUid = (data['uid'] ?? '').toString();
            if (AppState.isUidLike(foundUid)) {
              _resolvedPeerUid = foundUid;
              if (_myUid != null && _myUid!.isNotEmpty) {
                _chatId = AppState.buildChatRoomId(
                  myUid: _myUid!,
                  peerUid: _resolvedPeerUid,
                );
                _isDemoFallbackRoom = false;
              }
            }
          }
        }
      } catch (e) {
        debugPrint('[FamilyChatScreen] Lỗi truy vấn Backend lấy peer key: $e');
      }
    }

    Uint8List? keyBytes;
    bool isE2eeSuccess = false;

    if (peerPublicKeyB64 != null &&
        peerPublicKeyB64.isNotEmpty &&
        _myUid != null) {
      try {
        final privB64 = await _storage.getUserPrivateKey(_myUid!);
        final pubB64 = user.publicKeyB64.isNotEmpty
            ? user.publicKeyB64
            : await _storage.getUserPublicKey(_myUid!);
        if (privB64 != null && pubB64 != null) {
          final myKeyPair = await _crypto.importKeyPair(
            privateKeyB64: privB64,
            publicKeyB64: pubB64,
          );
          keyBytes = await _crypto.deriveChatKeyForPeer(
            myKeyPair: myKeyPair,
            theirPublicKeyB64: peerPublicKeyB64,
          );
          isE2eeSuccess = true;
          debugPrint(
            '[FamilyChatScreen] ✅ Thiết lập khóa E2EE ECDH X25519 thành công.',
          );
        }
      } catch (e) {
        debugPrint('[FamilyChatScreen] Lỗi thỏa thuận ECDH X25519: $e');
      }
    }

    if (_groupMode && appState != null) {
      // Nhóm không dùng một khóa pairwise duy nhất: mỗi tin có khóa nội
      // dung riêng bọc cho từng thành viên. Khóa tự bọc chỉ để mở lịch sử
      // của chính mình và làm cổng fail-closed khi thiếu khóa riêng.
      try {
        keyBytes = await appState.familyChatSelfWrapKey();
        isE2eeSuccess = true;
      } catch (e) {
        debugPrint('[FamilyChatScreen] Thiếu khóa riêng cho nhóm: $e');
        keyBytes = null;
        isE2eeSuccess = false;
      }
    }

    if (!isE2eeSuccess || keyBytes == null) {
      // Fail-Closed: tuyệt đối không hạ cấp sang khóa dẫn xuất từ roomId.
      keyBytes = null;
      isE2eeSuccess = false;
      debugPrint(
        '[FamilyChatScreen] ❌ Thiếu khóa công khai E2EE X25519 của thành viên — Fail-Closed (không hạ cấp khóa yếu).',
      );
    }

    final canWriteChatMembers =
        !_groupMode &&
        api != null &&
        _myUid != null &&
        _myUid!.isNotEmpty &&
        _resolvedPeerUid.isNotEmpty &&
        _myUid != _resolvedPeerUid &&
        AppState.isUidLike(_resolvedPeerUid) &&
        !_isDemoFallbackRoom;
    if (canWriteChatMembers) {
      try {
        await api.put('/api/chats/$_chatId', <String, dynamic>{
          'members': <String>[_myUid!, _resolvedPeerUid],
        });
      } catch (e) {
        debugPrint('[FamilyChatScreen] Cập nhật chat members skipped: $e');
      }
    }

    if (!mounted) return;
    setState(() {
      _sharedKey = keyBytes;
      _peerPublicKeyB64 = peerPublicKeyB64;
      _isE2EE = isE2eeSuccess;
      _isLoading = api != null && keyBytes != null;
      _hasConnectionError = keyBytes == null;
      _authMissingError = false;
    });

    debugPrint(
      '[CHAT] bootstrap myUid=${_myUid ?? 'null'} peerUid=${_resolvedPeerUid.isNotEmpty ? _resolvedPeerUid : 'null'} room=$_chatId kind=${_isDemoFallbackRoom ? 'email-fallback' : 'uid'} key=${_isE2EE ? 'E2EE' : 'fail-closed'} myEmail=${_myEmail ?? 'null'} peerEmail=${_peerEmail ?? 'null'}',
    );
    _observedAppState?.setActiveChatPeerUid(
      _groupMode
          ? AppState.familyGroupPreviewKey
          : (_resolvedPeerUid.isNotEmpty ? _resolvedPeerUid : widget.memberId),
    );
    if (_groupMode) {
      _observedAppState?.markFamilyGroupChatAsRead();
    }
    await _loadPeerNickname();
    if (keyBytes != null) {
      _listenToMessages(keyBytes);
      _listenToChatDoc();
    }
  }

  /// Làm mới khóa phiên và giải mã lại toàn bộ tin nhắn sau khi khôi phục khóa E2EE.
  void _reloadAfterKeyRecovery() {
    if (!mounted) return;
    setState(() {
      _sharedKey = null;
      _messages.clear();
    });
    _bootstrap();
  }

  /// Mở tùy chọn Sao lưu hoặc Khôi phục khóa E2EE từ nút trên AppBar.
  Future<void> _handleKeyBackupSyncAction() async {
    final appState = _observedAppState ?? AppScope.read(context);
    if (appState.isWaitingForKeyRecovery) {
      await KeyRecoveryDialog.showRecovery(
        context,
        onSuccess: _reloadAfterKeyRecovery,
      );
      return;
    }

    final hasRemote = await appState.refreshRemoteBackupStatus();
    if (!mounted) return;

    if (!hasRemote) {
      await KeyRecoveryDialog.showBackupSetup(context);
      return;
    }

    await showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ListTile(
                title: Text(
                  'Quản lý bản sao lưu khóa E2EE',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: Text(
                  'Tài khoản đã có bản sao lưu khóa trên máy chủ.',
                  style: TextStyle(fontSize: 12),
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.lock_reset, color: AppColors.accentBlue),
                title: const Text('Khôi phục khóa E2EE từ máy chủ'),
                subtitle: const Text(
                  'Nhập mật mã để khôi phục khóa cũ và giải mã lại lịch sử tin nhắn.',
                  style: TextStyle(fontSize: 12),
                ),
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  KeyRecoveryDialog.showRecovery(
                    context,
                    onSuccess: _reloadAfterKeyRecovery,
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.security, color: Colors.orange),
                title: const Text('Cập nhật mật mã sao lưu E2EE'),
                subtitle: const Text(
                  'Sao lưu cặp khóa hiện tại trên thiết bị này (ghi đè bản cũ).',
                  style: TextStyle(fontSize: 12),
                ),
                onTap: () {
                  Navigator.of(sheetCtx).pop();
                  KeyRecoveryDialog.showBackupSetup(context);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Nạp biệt danh (từ SharedPreferences của tôi) và tên gốc của đối phương.
  ///
  /// `widget.memberName` có thể đã là `displayName` (kèm biệt danh) truyền từ
  /// màn hình chính, nên tên gốc được ưu tiên lấy từ [AppState.findMemberById].
  Future<void> _loadPeerNickname() async {
    final appState = _observedAppState ?? AppScope.read(context);
    final uid =
        (_resolvedPeerUid.isNotEmpty ? _resolvedPeerUid : widget.memberId ?? '')
            .trim();
    _peerOriginalName = _peerDisplayName;
    if (uid.isNotEmpty) {
      final member = appState.findMemberById(uid);
      if (member != null && member.name.trim().isNotEmpty) {
        _peerOriginalName = member.name;
      }
      try {
        _peerNickname = (await appState.getMemberNickname(uid)) ?? '';
      } catch (_) {
        _peerNickname = '';
      }
    } else {
      _peerNickname = '';
    }
    if (mounted) {
      setState(() {});
    }
  }

  /// Lắng nghe trạng thái phòng chat ("Đang nhập...") realtime qua Socket.IO
  void _listenToChatDoc() {
    _chatDocSub?.cancel();
    final realtime = _tryGetRealtime();
    if (realtime == null || _chatId.isEmpty) return;

    realtime.joinRoom('chat:$_chatId');
    _chatDocSub = realtime
        .events('chat:updated')
        .listen(
          (data) {
            if (data['chatId']?.toString() != _chatId) return;
            final typingMap = data['typing'] as Map<String, dynamic>?;
            if (typingMap != null) {
              final typingUid = (typingMap['uid'] as String? ?? '').trim();
              final atTime = _parseDate(typingMap['at']);
              final isPeer =
                  typingUid.isNotEmpty &&
                  typingUid != _myUid &&
                  (_groupMode ||
                      typingUid == _resolvedPeerUid ||
                      typingUid == widget.memberId ||
                      (_peerEmail != null && typingUid == _peerEmail));
              if (isPeer &&
                  (atTime == null ||
                      DateTime.now().difference(atTime).inSeconds.abs() <=
                          10)) {
                _showPeerTyping();
                return;
              }
            }
            _hidePeerTyping();
          },
          onError: (Object e) {
            debugPrint('[FamilyChatScreen] Error listening to chat doc: $e');
          },
        );
  }

  void _showPeerTyping() {
    _peerTypingExpiryTimer?.cancel();
    if (!_isPeerTyping && mounted) {
      setState(() => _isPeerTyping = true);
      _scrollToBottom();
    }
    _peerTypingExpiryTimer = Timer(const Duration(seconds: 5), () {
      if (mounted && _isPeerTyping) {
        setState(() => _isPeerTyping = false);
      }
    });
  }

  void _hidePeerTyping() {
    _peerTypingExpiryTimer?.cancel();
    if (_isPeerTyping && mounted) {
      setState(() => _isPeerTyping = false);
    }
  }

  void _onTextChanged() {
    final text = _inputController.text;
    final myUid = _myUid;
    final api = _tryGetApi();
    if (api == null || _chatId.isEmpty || myUid == null || myUid.isEmpty) {
      return;
    }

    if (text.trim().isNotEmpty) {
      final now = DateTime.now();
      if (!_isCurrentlyTyping ||
          _lastTypingWriteTime == null ||
          now.difference(_lastTypingWriteTime!).inMilliseconds > 2500) {
        _isCurrentlyTyping = true;
        _lastTypingWriteTime = now;
        api
            .put('/api/chats/$_chatId', <String, dynamic>{
              'typing': <String, dynamic>{
                'uid': myUid,
                'at': now.toIso8601String(),
              },
            })
            .catchError((Object e) {
              debugPrint('[FamilyChatScreen] Error updating typing: $e');
              return <String, dynamic>{};
            });
      }

      _typingDebounceTimer?.cancel();
      _typingDebounceTimer = Timer(const Duration(milliseconds: 3500), () {
        _stopTyping();
      });
    } else {
      _stopTyping();
    }
  }

  void _stopTyping() {
    _typingDebounceTimer?.cancel();
    if (!_isCurrentlyTyping) return;
    _isCurrentlyTyping = false;
    _lastTypingWriteTime = null;
    final api = _tryGetApi();
    if (api == null || _chatId.isEmpty) return;
    api
        .put('/api/chats/$_chatId', <String, dynamic>{'typing': null})
        .catchError((Object e) {
          debugPrint('[FamilyChatScreen] Error clearing typing: $e');
          return <String, dynamic>{};
        });
  }

  void _handleEphemeralExpired(ChatMessage msg) {
    if (!mounted) return;
    setState(() {
      final idx = _messages.indexWhere((m) => m.id == msg.id);
      if (idx != -1) {
        _messages[idx] = _messages[idx].purgedFromMemory();
      }
    });

    final api = _tryGetApi();
    if (api != null && _chatId.isNotEmpty) {
      api.delete('/api/chats/$_chatId/messages/${msg.id}').catchError((
        Object e,
      ) {
        debugPrint('[FamilyChatScreen] Ephemeral delete error: $e');
      });
    }
  }

  void _showEphemeralPicker() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                  child: Row(
                    children: [
                      Icon(
                        Icons.timer_outlined,
                        color: AppColors.accentBlue,
                        size: 22,
                      ),
                      SizedBox(width: 10),
                      Text(
                        'Thời gian tự hủy tin nhắn',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.timer_off_outlined),
                  title: const Text('Tắt (Giữ vĩnh viễn)'),
                  trailing: _selectedEphemeralSeconds == 0
                      ? const Icon(
                          Icons.check_circle_rounded,
                          color: AppColors.accentBlue,
                        )
                      : null,
                  onTap: () {
                    setState(() => _selectedEphemeralSeconds = 0);
                    Navigator.pop(ctx);
                  },
                ),
                ListTile(
                  leading: const Icon(
                    Icons.timer_outlined,
                    color: Color(0xFFE65100),
                  ),
                  title: const Text('30 giây'),
                  trailing: _selectedEphemeralSeconds == 30
                      ? const Icon(
                          Icons.check_circle_rounded,
                          color: Color(0xFFE65100),
                        )
                      : null,
                  onTap: () {
                    setState(() => _selectedEphemeralSeconds = 30);
                    Navigator.pop(ctx);
                  },
                ),
                ListTile(
                  leading: const Icon(
                    Icons.timer_outlined,
                    color: Color(0xFFE65100),
                  ),
                  title: const Text('1 phút'),
                  trailing: _selectedEphemeralSeconds == 60
                      ? const Icon(
                          Icons.check_circle_rounded,
                          color: Color(0xFFE65100),
                        )
                      : null,
                  onTap: () {
                    setState(() => _selectedEphemeralSeconds = 60);
                    Navigator.pop(ctx);
                  },
                ),
                ListTile(
                  leading: const Icon(
                    Icons.timer_outlined,
                    color: Color(0xFFE65100),
                  ),
                  title: const Text('5 phút'),
                  trailing: _selectedEphemeralSeconds == 300
                      ? const Icon(
                          Icons.check_circle_rounded,
                          color: Color(0xFFE65100),
                        )
                      : null,
                  onTap: () {
                    setState(() => _selectedEphemeralSeconds = 300);
                    Navigator.pop(ctx);
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildEphemeralButton() {
    final hasEphemeral = _selectedEphemeralSeconds > 0;
    String badgeText = '';
    if (_selectedEphemeralSeconds == 30) badgeText = '30s';
    if (_selectedEphemeralSeconds == 60) badgeText = '1m';
    if (_selectedEphemeralSeconds == 300) badgeText = '5m';

    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        IconButton(
          tooltip: 'Tin nhắn tự hủy (${hasEphemeral ? badgeText : 'Tắt'})',
          icon: Icon(
            hasEphemeral ? Icons.timer_rounded : Icons.timer_outlined,
            color: hasEphemeral
                ? const Color(0xFFE65100)
                : const Color(0xFF546E7A),
          ),
          onPressed: _showEphemeralPicker,
        ),
        if (hasEphemeral)
          Positioned(
            top: 4,
            right: 4,
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: 1.5,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFE65100),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Text(
                  badgeText,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 8.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// Bong bóng hiển thị trạng thái đối phương đang gõ phím trực quan (Messenger style)
  Widget _buildTypingIndicatorBubble() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      color: Colors.transparent,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Builder(
            builder: (context) {
              final resolvedPeerUrl = BackendConfig.resolvePhotoUrl(
                _peerPhotoUrl,
              );
              final hasPeerPhoto = resolvedPeerUrl.isNotEmpty;
              return CircleAvatar(
                radius: 14,
                backgroundColor: const Color(0xFF7E57C2),
                foregroundColor: Colors.white,
                backgroundImage:
                    hasPeerPhoto ? NetworkImage(resolvedPeerUrl) : null,
                onBackgroundImageError: hasPeerPhoto ? (e, s) {} : null,
                child:
                    hasPeerPhoto
                        ? null
                        : Text(
                          _titleName.characters.firstOrNull?.toUpperCase() ??
                              '?',
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
              );
            },
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(16),
                topRight: Radius.circular(16),
                bottomRight: Radius.circular(16),
                bottomLeft: Radius.circular(4),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.08),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const _BouncingDots(),
                const SizedBox(width: 8),
                Text(
                  _groupMode
                      ? 'Thành viên đang nhập...'
                      : '$_peerTitleName đang nhập...',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    fontStyle: FontStyle.italic,
                    color: Colors.grey.shade700,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Làm mới khóa E2EE từ Public Key mới nhất của đối phương trên Backend khi gặp sai MAC.
  Future<Uint8List?> _refreshSharedKeyFromServer(BackendApiClient? api) async {
    if (api == null ||
        _myUid == null ||
        _myUid!.isEmpty ||
        _resolvedPeerUid.isEmpty ||
        !AppState.isUidLike(_resolvedPeerUid)) {
      return null;
    }
    try {
      final resp = await api.get('/api/users/$_resolvedPeerUid');
      final data = resp['user'] as Map<String, dynamic>?;
      final latestPub = (data?['publicKey'] as String?)?.trim();
      if (latestPub == null ||
          latestPub.isEmpty ||
          latestPub == _peerPublicKeyB64) {
        return null;
      }
      final privB64 = await _storage.getUserPrivateKey(_myUid!);
      final pubB64 =
          (_observedAppState?.userProfile?.publicKeyB64 ?? '').isNotEmpty
          ? _observedAppState!.userProfile!.publicKeyB64
          : await _storage.getUserPublicKey(_myUid!);
      if (privB64 == null || pubB64 == null) return null;

      final myKeyPair = await _crypto.importKeyPair(
        privateKeyB64: privB64,
        publicKeyB64: pubB64,
      );
      final refreshedKey = await _crypto.deriveChatKeyForPeer(
        myKeyPair: myKeyPair,
        theirPublicKeyB64: latestPub,
      );
      _observedAppState?.invalidateChatKeyCache(_chatId);
      if (mounted) {
        setState(() {
          _peerPublicKeyB64 = latestPub;
          _sharedKey = refreshedKey;
          _isE2EE = true;
        });
      } else {
        _peerPublicKeyB64 = latestPub;
        _sharedKey = refreshedKey;
      }
      debugPrint(
        '[FamilyChatScreen] 🔄 Đã tự động cập nhật khóa E2EE mới nhất của peer $_resolvedPeerUid',
      );
      return refreshedKey;
    } catch (e) {
      debugPrint('[FamilyChatScreen] Không thể làm mới khóa peer: $e');
      return null;
    }
  }

  Future<void> _postChatMessageWithEnsureRoom(
    BackendApiClient api,
    Map<String, dynamic> docMap,
  ) async {
    try {
      await api.post('/api/chats/$_chatId/messages', docMap);
    } on NotFoundException {
      if (_groupMode) {
        final familyId = widget.familyId ?? _observedAppState?.myFamily?.id;
        if (familyId == null) rethrow;
        await api.ensureFamilyChat(familyId: familyId);
        await api.post('/api/chats/$_chatId/messages', docMap);
      } else if (_myUid != null &&
          _myUid!.isNotEmpty &&
          _resolvedPeerUid.isNotEmpty &&
          _myUid != _resolvedPeerUid) {
        await api.put('/api/chats/$_chatId', <String, dynamic>{
          'members': <String>[_myUid!, _resolvedPeerUid],
        });
        await api.post('/api/chats/$_chatId/messages', docMap);
      } else {
        rethrow;
      }
    }
  }

  Future<ChatMessage> _decodeServerMessage(
    Map<String, dynamic> d,
    Uint8List key,
    BackendApiClient? api,
  ) async {
    final msgId = (d['id'] ?? '').toString();
    final senderEmail = (d['senderEmail'] as String? ?? '')
        .toLowerCase()
        .trim();
    final senderUid = (d['senderUid'] as String? ?? '').trim();
    final senderId = (d['senderId'] as String? ?? '').trim();
    final senderName = d['senderName'] as String? ?? widget.memberName;
    final myNormalizedEmail = (_myEmail ?? '').toLowerCase().trim();
    final bool isMine;
    if (senderEmail.isNotEmpty && myNormalizedEmail.isNotEmpty) {
      isMine = senderEmail == myNormalizedEmail;
    } else if (senderUid.isNotEmpty && _myUid != null && _myUid!.isNotEmpty) {
      isMine = senderUid == _myUid;
    } else if (senderId.isNotEmpty &&
        senderId != 'me' &&
        _myUid != null &&
        _myUid!.isNotEmpty) {
      isMine = senderId == _myUid;
    } else {
      isMine = senderId == 'me';
    }

    final readByList =
        (d['readBy'] as List?)?.map((e) => e.toString()).toList() ?? <String>[];
    if (!isMine &&
        api != null &&
        _myUid != null &&
        _myUid!.isNotEmpty &&
        msgId.isNotEmpty) {
      if (!readByList.contains(_myUid)) {
        api
            .patch('/api/chats/$_chatId/messages/$msgId', <String, dynamic>{
              'status': 'read',
              'markRead': true,
            })
            .catchError((Object e) {
              debugPrint('[FamilyChatScreen] Error updating read: $e');
              return <String, dynamic>{};
            });
      }
    }

    final statusStr = (d['status'] as String? ?? 'sent').toLowerCase();
    MessageStatus status;
    if (statusStr == 'read' ||
        (readByList.isNotEmpty &&
            _resolvedPeerUid.isNotEmpty &&
            readByList.contains(_resolvedPeerUid))) {
      status = MessageStatus.read;
    } else if (statusStr == 'delivered' || d['deliveredAt'] != null) {
      status = MessageStatus.delivered;
    } else if (statusStr == 'sending') {
      status = MessageStatus.sending;
    } else if (statusStr == 'failed') {
      status = MessageStatus.failed;
    } else {
      status = MessageStatus.sent;
    }

    final isEphemeral = d['ephemeral'] == true;
    final ephemeralDuration = (d['ephemeralDuration'] as num?)?.toInt();
    final ephemeralUntil = _parseDate(d['ephemeralUntil']);
    final deliveredAt = _parseDate(d['deliveredAt']);
    final readAt = _parseDate(d['readAt']);

    final isExpired =
        isEphemeral &&
        ephemeralUntil != null &&
        DateTime.now().isAfter(ephemeralUntil);

    if (isExpired && api != null && msgId.isNotEmpty) {
      api.delete('/api/chats/$_chatId/messages/$msgId').catchError((_) {});
    }

    final cipherB64 = d['ciphertextBase64'] as String? ?? '';
    final nonceB64 = d['nonceBase64'] as String? ?? '';
    final macB64 = d['macBase64'] as String? ?? '';
    final typeStr = d['type'] as String? ?? 'text';
    final isSystemAlert = typeStr == 'system_alert' || typeStr == 'task_notice';
    final type = isSystemAlert
        ? MessageType.systemAlert
        : (typeStr == 'image' ? MessageType.image : MessageType.text);

    final existingIndex = _messages.indexWhere((m) => m.id == msgId);
    String? text;
    Uint8List? imgBytes;
    if (isSystemAlert) {
      final rk = d['recipientKeys'];
      if (rk is Map && rk['text'] is String && (rk['text'] as String).isNotEmpty) {
        text = rk['text'] as String;
      } else if (cipherB64.isNotEmpty) {
        try {
          text = utf8.decode(base64Decode(cipherB64));
        } catch (_) {
          text = '⚠️ Cảnh báo hệ thống gia đình';
        }
      } else {
        text = '⚠️ Cảnh báo hệ thống gia đình';
      }
    } else if (!isExpired) {
      if (existingIndex != -1) {
        final cachedText = _messages[existingIndex].plaintext;
        if (cachedText != null &&
            cachedText != '[Không thể giải mã: Sai khóa E2EE]') {
          text = cachedText;
        }
        imgBytes = _messages[existingIndex].decryptedImageBytes;
      }

      if (text == null || (type == MessageType.image && imgBytes == null)) {
        if (cipherB64.isNotEmpty && nonceB64.isNotEmpty && macB64.isNotEmpty) {
          final encPayload = EncryptedPayload.fromBase64(
            ciphertextBase64: cipherB64,
            nonceBase64: nonceB64,
            macBase64: macB64,
          );
          var activeKey = _sharedKey ?? key;
          final recipientKeys = d['recipientKeys'] is Map
              ? Map<String, dynamic>.from(d['recipientKeys'] as Map)
              : null;
          if (recipientKeys != null &&
              _myUid != null &&
              recipientKeys.containsKey(_myUid) &&
              _observedAppState != null) {
            try {
              activeKey = await _observedAppState!.unwrapFamilyChatContentKey(
                chatId: _chatId,
                senderUid: senderUid,
                recipientKeys: recipientKeys,
              );
            } catch (e) {
              debugPrint('[FamilyChatScreen] Mở khóa nhóm lỗi: $e');
            }
          } else if (_groupMode &&
              senderUid.isNotEmpty &&
              senderUid != _myUid &&
              _observedAppState != null) {
            try {
              activeKey = await _observedAppState!.resolveChatKeyForPeer(
                peerUid: senderUid,
                chatId: _chatId,
              );
            } catch (_) {}
          }
          try {
            if (type == MessageType.text) {
              text = await _crypto.decryptTextMessage(encPayload, activeKey);
            } else {
              imgBytes = await _crypto.decryptMediaBytes(encPayload, activeKey);
              text = '[Hình ảnh]';
            }
          } catch (e) {
            final refreshed = await _refreshSharedKeyFromServer(api);
            if (refreshed != null) {
              try {
                if (type == MessageType.text) {
                  text = await _crypto.decryptTextMessage(
                    encPayload,
                    refreshed,
                  );
                } else {
                  imgBytes = await _crypto.decryptMediaBytes(
                    encPayload,
                    refreshed,
                  );
                  text = '[Hình ảnh]';
                }
              } catch (e2) {
                debugPrint(
                  '[FamilyChatScreen] Lỗi giải mã sau khi làm mới khóa: $e2',
                );
                text = '[Không thể giải mã: Sai khóa E2EE]';
              }
            } else {
              debugPrint('[FamilyChatScreen] Lỗi giải mã: $e');
              text = '[Không thể giải mã: Sai khóa E2EE]';
            }
          }
        } else {
          text = '[Tin nhắn mã hóa E2EE]';
        }
      }
    }

    final time = _parseDate(d['createdAt']) ?? DateTime.now();

    return ChatMessage(
      id: msgId,
      senderId: isSystemAlert ? 'system' : (isMine ? 'me' : 'other'),
      senderName: isSystemAlert
          ? 'Hệ thống cảnh báo'
          : (isMine ? 'Tôi' : senderName),
      timestamp: time,
      type: type,
      plaintext: text,
      ciphertextBase64: cipherB64,
      nonceBase64: nonceB64,
      macBase64: macB64,
      decryptedImageBytes: imgBytes,
      isEncrypted: isSystemAlert ? false : _isE2EE,
      status: status,
      senderPhotoUrl:
          (d['senderPhotoUrl'] as String?) ??
          (isMine ? _myPhotoUrl : _peerPhotoUrl),
      deliveredAt: deliveredAt,
      readAt: readAt,
      readBy: readByList,
      isEphemeral: isEphemeral,
      ephemeralDuration: ephemeralDuration,
      ephemeralUntil: ephemeralUntil,
      recipientKeys: d['recipientKeys'] is Map
          ? Map<String, dynamic>.from(d['recipientKeys'] as Map)
          : null,
      senderUid: senderUid.isEmpty ? null : senderUid,
    );
  }

  /// Lắng nghe các tin nhắn mã hóa thời gian thực từ MySQL Backend + Socket.IO và giải mã E2EE.
  void _listenToMessages(Uint8List key) {
    _chatSub?.cancel();
    _chatDeleteSub?.cancel();
    final api = _tryGetApi();
    final realtime = _tryGetRealtime();
    if (api == null && realtime == null) return;

    if (api != null) {
      api
          .get('/api/chats/$_chatId/messages')
          .then((resp) async {
            final raw = resp['messages'] as List<dynamic>? ?? const <dynamic>[];
            final loaded = <ChatMessage>[];
            for (final item in raw) {
              if (item is Map) {
                loaded.add(
                  await _decodeServerMessage(
                    Map<String, dynamic>.from(item),
                    key,
                    api,
                  ),
                );
              }
            }
            final pending = _messages
                .where(
                  (m) =>
                      (m.status == MessageStatus.failed ||
                          m.status == MessageStatus.sending) &&
                      !loaded.any((l) => l.id == m.id),
                )
                .toList();
            if (mounted) {
              setState(() {
                _messages
                  ..clear()
                  ..addAll(loaded)
                  ..addAll(pending);
                _isLoading = false;
                _hasConnectionError = false;
              });
              _scrollToBottom();
            }
          })
          .catchError((Object e) {
            debugPrint('[FamilyChatScreen] Backend offline: $e');
            if (mounted) {
              setState(() {
                _isLoading = false;
                _hasConnectionError = true;
              });
            }
          });
    } else if (mounted) {
      setState(() {
        _isLoading = false;
        _hasConnectionError = false;
      });
    }

    if (realtime != null) {
      realtime.joinRoom('chat:$_chatId');
      _chatSub = realtime.events('chat:message').listen((data) async {
        if (data['chatId']?.toString() != _chatId) return;
        final decoded = await _decodeServerMessage(data, key, api);
        if (!mounted) return;
        setState(() {
          final idx = _messages.indexWhere((m) => m.id == decoded.id);
          if (idx == -1) {
            _messages.add(decoded);
          } else {
            _messages[idx] = decoded;
          }
          _isLoading = false;
          _hasConnectionError = false;
        });
        _scrollToBottom();
      });

      _chatDeleteSub = realtime.events('chat:message_deleted').listen((data) {
        if (data['chatId']?.toString() != _chatId) return;
        final msgId = (data['msgId'] ?? '').toString();
        if (!mounted || msgId.isEmpty) return;
        setState(() {
          final idx = _messages.indexWhere((m) => m.id == msgId);
          if (idx != -1) {
            _messages[idx] = _messages[idx].purgedFromMemory();
          }
        });
      });
    }
  }

  // ---------------------------------------------------------------------
  // Gửi tin nhắn E2EE (Không gửi plaintext lên Backend/MySQL)
  // ---------------------------------------------------------------------

  /// Chuẩn bị khóa mã hóa cho một tin: nhóm dùng khóa nội dung ngẫu nhiên
  /// bọc cho từng thành viên; 1-1 cũ dùng khóa pairwise.
  Future<({Uint8List key, Map<String, dynamic>? recipientKeys})>
  _prepareOutgoingKey(Uint8List pairwiseKey) async {
    if (!_groupMode || _observedAppState == null) {
      return (key: pairwiseKey, recipientKeys: null);
    }
    final rng = Random.secure();
    final contentKey = Uint8List.fromList(
      List<int>.generate(32, (_) => rng.nextInt(256)),
    );
    final memberUids = _groupMemberUids.isNotEmpty
        ? _groupMemberUids
        : (_observedAppState!.myFamily?.members.map((m) => m.uid).toList() ??
              const <String>[]);
    final wrapped = await _observedAppState!.wrapFamilyChatContentKey(
      chatId: _chatId,
      contentKey: contentKey,
      memberUids: memberUids,
    );
    if (wrapped.missingUids.isNotEmpty && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${wrapped.missingUids.length} thành viên chưa đồng bộ khóa E2EE nên chưa đọc được tin này',
          ),
        ),
      );
    }
    if (wrapped.recipientKeys.isEmpty) {
      throw StateError('Chưa bọc được khóa cho thành viên nào trong gia đình');
    }
    return (key: contentKey, recipientKeys: wrapped.recipientKeys);
  }

  Future<void> _sendText() async {
    final text = _inputController.text.trim();
    if (text.isEmpty) return;
    await _sendPlaintext(text, previewText: text, clearInput: true);
  }

  /// Gửi tin nhắn văn bản qua kênh E2EE hiện có (server chỉ thấy ciphertext).
  Future<void> _sendPlaintext(
    String text, {
    required String previewText,
    bool clearInput = false,
  }) async {
    if (text.isEmpty || _isSending) return;

    var key = _sharedKey;
    if (key == null) {
      await _bootstrap();
      key = _sharedKey;
      if (key == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Chưa thiết lập được khóa E2EE để gửi tin nhắn. Vui lòng thử lại.',
              ),
              backgroundColor: Color(0xFFD32F2F),
            ),
          );
        }
        return;
      }
    }

    if (clearInput) _inputController.clear();
    _stopTyping();

    final outgoing = await _prepareOutgoingKey(key);
    final payload = await _crypto.encryptTextMessage(text, outgoing.key);
    final msgId = const Uuid().v4();

    final expireTime = _selectedEphemeralSeconds > 0
        ? DateTime.now().add(Duration(seconds: _selectedEphemeralSeconds))
        : null;

    final localMsg = ChatMessage(
      id: msgId,
      senderId: 'me',
      senderName: _myName,
      timestamp: DateTime.now(),
      type: MessageType.text,
      plaintext: text,
      ciphertextBase64: payload.ciphertextBase64,
      nonceBase64: payload.nonceBase64,
      macBase64: payload.macBase64,
      isEncrypted: _isE2EE,
      status: MessageStatus.sending,
      senderPhotoUrl: _myPhotoUrl,
      isEphemeral: _selectedEphemeralSeconds > 0,
      ephemeralDuration: _selectedEphemeralSeconds > 0
          ? _selectedEphemeralSeconds
          : null,
      ephemeralUntil: expireTime,
      recipientKeys: outgoing.recipientKeys,
      senderUid: _myUid,
    );

    setState(() {
      _messages.add(localMsg);
      _isSending = true;
    });
    _scrollToBottom();

    try {
      final api = _tryGetApi();
      if (api == null) {
        throw StateError('Backend API không khả dụng');
      }
      final docMap = localMsg.toFirestoreMap(
        senderEmail: _myEmail ?? '',
        senderUid: _myUid,
        senderPhotoUrl: _myPhotoUrl,
        createdAt: DateTime.now().toIso8601String(),
        ephemeralUntilTimestamp: expireTime?.toIso8601String(),
      )..['id'] = msgId;
      await _postChatMessageWithEnsureRoom(api, docMap);

      if (mounted) {
        final appState = AppScope.read(context);
        final memberId = _groupMode
            ? AppState.familyGroupPreviewKey
            : (widget.memberId ?? _resolvedPeerUid);
        appState.updateChatPreviewAsSender(memberId, previewText);
        setState(() {
          final idx = _messages.indexWhere((m) => m.id == msgId);
          if (idx != -1) {
            _messages[idx] = _messages[idx].copyWith(
              status: MessageStatus.sent,
            );
          }
        });
      }
    } catch (e) {
      debugPrint('[FamilyChatScreen] Backend send error: $e');
      if (mounted) {
        setState(() {
          final idx = _messages.indexWhere((m) => m.id == msgId);
          if (idx != -1) {
            _messages[idx] = _messages[idx].copyWith(
              status: MessageStatus.failed,
            );
          }
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Không gửi được tin nhắn: $e'),
            backgroundColor: const Color(0xFFD32F2F),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSending = false);
        _scrollToBottom();
      }
    }
  }

  Future<void> _pickAndSendImage() async {
    final key = _sharedKey;
    if (key == null) return;

    final XFile? picked = await _picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 1600,
      maxHeight: 1600,
    );
    if (picked == null) return;

    final rawBytes = await picked.readAsBytes();
    if (!mounted) return;

    final sanitized = _stripExif(rawBytes);
    final outgoing = await _prepareOutgoingKey(key);
    final payload = await _crypto.encryptMediaBytes(sanitized, outgoing.key);
    final msgId = const Uuid().v4();

    final expireTime = _selectedEphemeralSeconds > 0
        ? DateTime.now().add(Duration(seconds: _selectedEphemeralSeconds))
        : null;

    final localMsg = ChatMessage(
      id: msgId,
      senderId: 'me',
      senderName: _myName,
      timestamp: DateTime.now(),
      type: MessageType.image,
      plaintext: '[Hình ảnh]',
      ciphertextBase64: payload.ciphertextBase64,
      nonceBase64: payload.nonceBase64,
      macBase64: payload.macBase64,
      localImagePath: picked.path,
      decryptedImageBytes: sanitized,
      isEncrypted: _isE2EE,
      status: MessageStatus.sending,
      senderPhotoUrl: _myPhotoUrl,
      isEphemeral: _selectedEphemeralSeconds > 0,
      ephemeralDuration: _selectedEphemeralSeconds > 0
          ? _selectedEphemeralSeconds
          : null,
      ephemeralUntil: expireTime,
      recipientKeys: outgoing.recipientKeys,
      senderUid: _myUid,
    );

    setState(() {
      _messages.add(localMsg);
    });
    _scrollToBottom();

    try {
      final api = _tryGetApi();
      if (api == null) {
        throw StateError('Backend API không khả dụng');
      }
      final docMap = localMsg.toFirestoreMap(
        senderEmail: _myEmail ?? '',
        senderUid: _myUid,
        senderPhotoUrl: _myPhotoUrl,
        createdAt: DateTime.now().toIso8601String(),
        ephemeralUntilTimestamp: expireTime?.toIso8601String(),
      )..['id'] = msgId;
      await _postChatMessageWithEnsureRoom(api, docMap);

      if (mounted) {
        final appState = AppScope.read(context);
        final memberId = _groupMode
            ? AppState.familyGroupPreviewKey
            : (widget.memberId ?? _resolvedPeerUid);
        appState.updateChatPreviewAsSender(memberId, '', isImage: true);
        setState(() {
          final idx = _messages.indexWhere((m) => m.id == msgId);
          if (idx != -1) {
            _messages[idx] = _messages[idx].copyWith(
              status: MessageStatus.sent,
            );
          }
        });
      }
    } catch (e) {
      debugPrint('[FamilyChatScreen] Gửi ảnh Backend error: $e');
      if (mounted) {
        setState(() {
          final idx = _messages.indexWhere((m) => m.id == msgId);
          if (idx != -1) {
            _messages[idx] = _messages[idx].copyWith(
              status: MessageStatus.failed,
            );
          }
        });
      }
    } finally {
      if (mounted) _scrollToBottom();
    }
  }

  /// Thử gửi lại tin nhắn bị lỗi
  Future<void> _retrySendMessage(ChatMessage failedMsg) async {
    final key = _sharedKey;
    if (key == null) return;

    setState(() {
      final idx = _messages.indexWhere((m) => m.id == failedMsg.id);
      if (idx != -1) {
        _messages[idx] = _messages[idx].copyWith(status: MessageStatus.sending);
      }
    });

    try {
      final api = _tryGetApi();
      if (api == null) {
        throw StateError('Backend API không khả dụng');
      }
      final docMap = failedMsg.toFirestoreMap(
        senderEmail: _myEmail ?? '',
        senderUid: _myUid,
        senderPhotoUrl: _myPhotoUrl,
        createdAt: DateTime.now().toIso8601String(),
        ephemeralUntilTimestamp: failedMsg.ephemeralUntil?.toIso8601String(),
      )..['id'] = failedMsg.id;
      await _postChatMessageWithEnsureRoom(api, docMap);

      if (mounted) {
        final appState = AppScope.read(context);
        final memberId = _groupMode
            ? AppState.familyGroupPreviewKey
            : (widget.memberId ?? _resolvedPeerUid);
        appState.updateChatPreviewAsSender(
          memberId,
          failedMsg.plaintext ?? '',
          isImage: failedMsg.type == MessageType.image,
        );
        setState(() {
          final idx = _messages.indexWhere((m) => m.id == failedMsg.id);
          if (idx != -1) {
            _messages[idx] = _messages[idx].copyWith(
              status: MessageStatus.sent,
            );
          }
        });
      }
    } catch (e) {
      debugPrint('[FamilyChatScreen] Retry write error: $e');
      if (mounted) {
        setState(() {
          final idx = _messages.indexWhere((m) => m.id == failedMsg.id);
          if (idx != -1) {
            _messages[idx] = _messages[idx].copyWith(
              status: MessageStatus.failed,
            );
          }
        });
      }
    }
  }

  /// Loại bỏ vùng dữ liệu EXIF (APP1) ở đầu file JPEG.
  /// Đây là bước "ẩn metadata" — metadata ảnh có thể chứa GPS của người chụp.
  Uint8List _stripExif(Uint8List bytes) {
    if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) {
      return bytes; // không phải JPEG → giữ nguyên
    }
    var i = 2;
    while (i + 4 <= bytes.length) {
      if (bytes[i] != 0xFF) break;
      final marker = bytes[i + 1];
      final length = (bytes[i + 2] << 8) | bytes[i + 3];
      // APP1 = 0xE1 (chứa EXIF), APP2 = 0xE2 (chứa ICC profile)
      if (marker == 0xE1 || marker == 0xE2) {
        final out = Uint8List.fromList(bytes);
        out.removeRange(i, i + 2 + length);
        return out;
      }
      i += 2 + length;
    }
    return bytes;
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  // ---------------------------------------------------------------------
  // Gọi thoại E2EE
  // ---------------------------------------------------------------------

  /// Khởi tạo cuộc gọi thoại bảo mật rồi mở [CallScreen].
  Future<void> _startSecureCall() async {
    final appState = _observedAppState;
    if (appState == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Chưa đăng nhập — không thể khởi tạo cuộc gọi E2EE.'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }

    final peerUid = _resolvedPeerUid.trim();
    if (peerUid.isEmpty || !AppState.isUidLike(peerUid)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Chưa xác định được định danh bảo mật của người nhận — '
            'không thể gọi thoại E2EE.',
          ),
          duration: Duration(seconds: 3),
        ),
      );
      return;
    }

    final session = await appState.startVoiceCall(
      receiverUid: peerUid,
      receiverName: _peerTitleName,
      receiverPhotoUrl: widget.peerPhotoUrl,
      callerName: _myName,
    );

    if (session == null || !mounted) return;

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CallScreen(session: session, isIncoming: false),
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Crypto Inspector
  // ---------------------------------------------------------------------

  void _openInspector(ChatMessage message) {
    if (!_isInspectorEnabled) return;
    if (message.isExpired) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Row(
            children: [
              Icon(Icons.lock_clock_rounded, color: Colors.white, size: 18),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Tin nhắn đã tự hủy và được giải phóng hoàn toàn khỏi bộ nhớ thiết bị',
                ),
              ),
            ],
          ),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (context) => _CryptoInspectorSheet(message: message),
    );
  }

  // ---------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final chatPalette = AppPalette.of(context);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: chatPalette.surface,
        elevation: 0,
        titleSpacing: 0,
        toolbarHeight: 78,
        title: Row(
          children: [
            Stack(
              children: [
                Builder(
                  builder: (context) {
                    final resolvedPeerUrl = BackendConfig.resolvePhotoUrl(
                      _peerPhotoUrl,
                    );
                    final hasPeerPhoto = resolvedPeerUrl.isNotEmpty;
                    return CircleAvatar(
                      radius: 20,
                      backgroundColor: AppColors.nightBlue,
                      foregroundColor: AppColors.lanternGold,
                      backgroundImage:
                          hasPeerPhoto ? NetworkImage(resolvedPeerUrl) : null,
                      onBackgroundImageError: hasPeerPhoto ? (e, s) {} : null,
                      child:
                          hasPeerPhoto
                              ? null
                              : Text(
                                _peerTitleName.characters.firstOrNull
                                        ?.toUpperCase() ??
                                    '?',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                    );
                  },
                ),
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: _isE2EE
                          ? const Color(0xFF43A047)
                          : const Color(0xFFE65100),
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(width: 10),
            Expanded(
              child: GestureDetector(
                onTap: () {
                  final memberId = widget.memberId ?? _resolvedPeerUid;
                  try {
                    final state = AppScope.read(context);
                    final member = state.findMemberById(memberId);
                    if (member != null) {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => MemberDetailScreen(member: member),
                        ),
                      );
                    }
                  } catch (_) {}
                },
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            _titleName,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 16,
                              color: AppColors.nightBlue,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (AppScope.maybeOf(context)
                                ?.findMemberById(widget.memberId ?? '')
                            case final peer?) ...[
                          Flexible(
                            child: Text(
                              '(${peer.relationLabel})',
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF535471),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 4),
                        ],
                        const SizedBox(width: 4),
                        Icon(
                          Icons.edit_outlined,
                          size: 15,
                          color: AppColors.accentBlue,
                        ),
                      ],
                    ),
                    if (_peerNickname.trim().isNotEmpty &&
                        _peerOriginalName.isNotEmpty &&
                        _peerNickname.trim() != _peerOriginalName)
                      Text(
                        '(Tên thật: $_peerOriginalName)',
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: Color(0xFF757575),
                          fontWeight: FontWeight.w400,
                        ),
                      )
                    else if (_groupMode)
                      Text(
                        '${_groupMemberUids.isEmpty ? '' : '${_groupMemberUids.length} thành viên · '}Mã hóa đầu cuối',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFF757575),
                          fontWeight: FontWeight.w400,
                        ),
                      )
                    else if (_peerEmail != null && _peerEmail!.isNotEmpty)
                      Text(
                        _peerEmail!,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFF757575),
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    if (_isPeerTyping)
                      const Row(
                        children: [
                          SizedBox(
                            width: 10,
                            height: 10,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.5,
                              color: AppColors.accentBlue,
                            ),
                          ),
                          SizedBox(width: 5),
                          Icon(
                            Icons.edit_rounded,
                            size: 12,
                            color: AppColors.accentBlue,
                          ),
                          SizedBox(width: 3),
                          Flexible(
                            child: Text(
                              'Đang soạn tin...',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold,
                                color: AppColors.accentBlue,
                              ),
                            ),
                          ),
                        ],
                      )
                    else
                      const Text(
                        'Đang hoạt động',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: Color(0xFF2E7D32),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
        actions: [
          // Gọi thoại là 1-1 với một người thân; nhóm gia đình không hiện
          // nút gọi để tránh hiểu nhầm là gọi nhóm.
          if (!_groupMode)
            IconButton(
              key: callButtonKey,
              tooltip: 'Gọi điện thoại bảo mật',
              icon: const Icon(Icons.phone_rounded, color: AppColors.accentBlue),
              onPressed: _startSecureCall,
            ),
          IconButton(
            tooltip: 'Soi mật mã',
            isSelected: _isInspectorEnabled,
            icon: Icon(
              Icons.security_rounded,
              color: _isInspectorEnabled
                  ? AppColors.accentBlue
                  : Colors.grey.shade400,
            ),
            onPressed: () {
              setState(() => _isInspectorEnabled = !_isInspectorEnabled);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  duration: const Duration(seconds: 2),
                  content: Text(
                    _isInspectorEnabled
                        ? 'Đã bật Chế độ soi mật mã — chạm vào tin nhắn để xem ciphertext'
                        : 'Đã tắt Chế độ soi mật mã',
                  ),
                ),
              );
            },
          ),
          IconButton(
            tooltip: 'Sao lưu / Khôi phục khóa E2EE',
            icon: const Icon(Icons.cloud_sync, color: AppColors.accentBlue),
            onPressed: _handleKeyBackupSyncAction,
          ),
        ],
      ),
      body: Column(
        children: [
          if (_observedAppState?.isWaitingForKeyRecovery == true)
            Container(
              width: double.infinity,
              color: const Color(0xFFFFF8E1),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  const Icon(
                    Icons.lock_clock,
                    size: 20,
                    color: Color(0xFFF57F17),
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Thiết bị mới chưa khôi phục khóa E2EE',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFFF57F17),
                          ),
                        ),
                        Text(
                          'Nhập mật mã để giải mã lịch sử trò chuyện cũ.',
                          style: TextStyle(
                            fontSize: 11,
                            color: Color(0xFF5D4037),
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      backgroundColor: const Color(0xFFF57F17),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                    ),
                    icon: const Icon(Icons.vpn_key, size: 14),
                    label: const Text(
                      'Khôi phục',
                      style: TextStyle(fontSize: 12),
                    ),
                    onPressed: () => KeyRecoveryDialog.showRecovery(
                      context,
                      onSuccess: _reloadAfterKeyRecovery,
                    ),
                  ),
                ],
              ),
            )
          else if (_observedAppState?.hasUnrecoverableHistory == true)
            Container(
              width: double.infinity,
              color: const Color(0xFFFFEBEE),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: const Row(
                children: [
                  Icon(
                    Icons.history_toggle_off,
                    size: 18,
                    color: Color(0xFFC62828),
                  ),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Cảnh báo: Bạn đang dùng cặp khóa mới trên thiết bị này. Các tin nhắn cũ trước đó không thể giải mã được.',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFFC62828),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          // Messages View
          Expanded(
            child: _isLoading && _messages.isEmpty && !_hasConnectionError
                ? const Center(child: CircularProgressIndicator())
                : _hasConnectionError && _messages.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.cloud_off_rounded,
                            size: 54,
                            color: Colors.grey.shade400,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _authMissingError
                                ? 'Chưa đăng nhập, không thể mở khóa E2EE'
                                : 'Không kết nối được máy chủ',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF37474F),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            _authMissingError
                                ? 'Vui lòng hoàn tất đăng nhập tài khoản trước khi nhắn tin bảo mật E2EE.'
                                : 'Vui lòng kiểm tra lại kết nối mạng và thử lại.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              color: Colors.grey.shade600,
                            ),
                          ),
                          const SizedBox(height: 16),
                          ElevatedButton.icon(
                            onPressed: () {
                              setState(() {
                                _isLoading = true;
                                _hasConnectionError = false;
                              });
                              _bootstrap();
                            },
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: const Text('Thử lại'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.accentBlue,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : _messages.isEmpty
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.chat_bubble_outline_rounded,
                          size: 54,
                          color: Colors.grey.shade300,
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Chưa có tin nhắn nào',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF546E7A),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Hãy gửi tin nhắn đầu tiên để bắt đầu trò chuyện',
                          style: TextStyle(
                            fontSize: 13,
                            color: Colors.grey.shade500,
                          ),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 14,
                    ),
                    itemCount: _messages.length,
                    itemBuilder: (context, index) {
                      final msg = _messages[index];
                      return _MessageBubble(
                        message: msg,
                        peerPhotoUrl: _peerPhotoUrl,
                        myPhotoUrl: _myPhotoUrl,
                        onTap: () => _openInspector(msg),
                        onRetry: msg.status == MessageStatus.failed
                            ? () => _retrySendMessage(msg)
                            : null,
                        onEphemeralExpired: _handleEphemeralExpired,
                      );
                    },
                  ),
          ),

          // Bong bóng thông báo trạng thái đối phương đang gõ phím (Messenger/Telegram style)
          if (_isPeerTyping) _buildTypingIndicatorBubble(),

          // Input bar
          _buildInputBar(),
        ],
      ),
    );
  }

  Widget _buildInputBar() {
    return Container(
      padding: EdgeInsets.fromLTRB(
        12,
        6,
        12,
        MediaQuery.of(context).padding.bottom + 10,
      ),
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.fromLTRB(4, 4, 6, 4),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(26),
          boxShadow: AppColors.ambientShadow,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            IconButton(
              tooltip: 'Gửi ảnh',
              icon: const Icon(
                Icons.image_outlined,
                color: AppColors.textSecondary,
                size: 22,
              ),
              onPressed: _sharedKey == null ? null : _pickAndSendImage,
            ),
            _buildEphemeralButton(),
            Expanded(
              child: TextField(
                controller: _inputController,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _sendText(),
                minLines: 1,
                maxLines: 4,
                style: const TextStyle(
                  fontSize: 14.5,
                  color: AppColors.textPrimary,
                ),
                decoration: const InputDecoration(
                  hintText: 'Nhắn tin…',
                  isDense: true,
                  filled: true,
                  fillColor: Colors.transparent,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 11,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            _isSending
                ? const Padding(
                    padding: EdgeInsets.all(10),
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.accentBlue,
                      ),
                    ),
                  )
                : Container(
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: AppColors.brandGradient,
                    ),
                    child: IconButton(
                      tooltip: 'Gửi',
                      constraints: const BoxConstraints(
                        minWidth: 40,
                        minHeight: 40,
                      ),
                      padding: EdgeInsets.zero,
                      icon: const Icon(
                        Icons.send_rounded,
                        color: Colors.white,
                        size: 19,
                      ),
                      onPressed: _isSending ? null : _sendText,
                    ),
                  ),
          ],
        ),
      ),
    );
  }
}

/// Bong bóng chat: căn phải cho tin của "Tôi", căn trái cho tin của thành viên.
/// Hỗ trợ realtime message states (✓, ✓✓ xám, ✓✓ xanh) và đếm ngược tự hủy (ephemeral countdown).
class _MessageBubble extends StatefulWidget {
  const _MessageBubble({
    required this.message,
    required this.onTap,
    this.onRetry,
    this.peerPhotoUrl,
    this.myPhotoUrl,
    this.onEphemeralExpired,
  });

  final ChatMessage message;
  final VoidCallback onTap;
  final VoidCallback? onRetry;
  final String? peerPhotoUrl;
  final String? myPhotoUrl;
  final ValueChanged<ChatMessage>? onEphemeralExpired;

  @override
  State<_MessageBubble> createState() => _MessageBubbleState();
}

class _MessageBubbleState extends State<_MessageBubble> {
  Timer? _countdownTimer;

  @override
  void initState() {
    super.initState();
    _startCountdownIfNeeded();
  }

  @override
  void didUpdateWidget(covariant _MessageBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.message.ephemeralUntil != widget.message.ephemeralUntil) {
      _startCountdownIfNeeded();
    }
  }

  void _startCountdownIfNeeded() {
    _countdownTimer?.cancel();
    if (widget.message.isEphemeral && widget.message.ephemeralUntil != null) {
      if (DateTime.now().isAfter(widget.message.ephemeralUntil!)) {
        widget.onEphemeralExpired?.call(widget.message);
        return;
      }
      _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        if (DateTime.now().isAfter(widget.message.ephemeralUntil!)) {
          timer.cancel();
          setState(() {});
          widget.onEphemeralExpired?.call(widget.message);
        } else {
          setState(() {});
        }
      });
    }
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    super.dispose();
  }

  Widget _buildStatusIcon(MessageStatus status) {
    switch (status) {
      case MessageStatus.sending:
        return const Icon(
          Icons.access_time_rounded,
          size: 13,
          color: Colors.white70,
        );
      case MessageStatus.sent:
        return const Icon(Icons.check_rounded, size: 14, color: Colors.white70);
      case MessageStatus.delivered:
        return const Icon(
          Icons.done_all_rounded,
          size: 15,
          color: Colors.white70,
        );
      case MessageStatus.read:
        return const Icon(
          Icons.done_all_rounded,
          size: 15,
          color: Color(0xFF80D8FF),
        );
      case MessageStatus.failed:
        return const Icon(
          Icons.error_outline_rounded,
          size: 14,
          color: Color(0xFFFF8A80),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final message = widget.message;
    if (message.type == MessageType.systemAlert) {
      final isRecovered =
          message.recipientKeys?['alertType'] == 'signal_recovered' ||
          (message.plaintext ?? '').startsWith('✅');
      final accent = isRecovered
          ? const Color(0xFF15803D)
          : const Color(0xFFDC2626);
      final bg = isRecovered
          ? const Color(0xFFF0FDF4)
          : const Color(0xFFFEF2F2);
      final border = isRecovered
          ? const Color(0xFF86EFAC)
          : const Color(0xFFFCA5A5);
      final hh = message.timestamp.hour.toString().padLeft(2, '0');
      final mm = message.timestamp.minute.toString().padLeft(2, '0');
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: border, width: 1.4),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                isRecovered
                    ? Icons.check_circle_rounded
                    : Icons.warning_amber_rounded,
                color: accent,
                size: 22,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            message.senderName,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: accent,
                            ),
                          ),
                        ),
                        Text(
                          '$hh:$mm',
                          style: TextStyle(
                            fontSize: 11,
                            color: accent.withValues(alpha: 0.75),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      message.plaintext ?? 'Cảnh báo từ hệ thống gia đình',
                      style: const TextStyle(
                        fontSize: 13.5,
                        height: 1.35,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }
    final isMine = message.isMine;
    final isExpired =
        message.isExpired ||
        (message.isEphemeral &&
            message.ephemeralUntil != null &&
            DateTime.now().isAfter(message.ephemeralUntil!));

    final textColor = isMine ? Colors.white : AppColors.textPrimary;
    final rawAvatarUrl = !isMine
        ? (message.senderPhotoUrl ?? widget.peerPhotoUrl)
        : (message.senderPhotoUrl ?? widget.myPhotoUrl);
    final resolvedAvatarUrl = BackendConfig.resolvePhotoUrl(rawAvatarUrl);
    final hasValidAvatar = resolvedAvatarUrl.isNotEmpty;

    int? remainingSeconds;
    if (message.isEphemeral && message.ephemeralUntil != null && !isExpired) {
      remainingSeconds = message.ephemeralUntil!
          .difference(DateTime.now())
          .inSeconds;
      if (remainingSeconds < 0) remainingSeconds = 0;
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: isMine
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          if (!isMine)
            Padding(
              padding: const EdgeInsets.only(left: 42, bottom: 3),
              child: Text(
                message.senderName,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: Colors.grey.shade600,
                ),
              ),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisAlignment: isMine
                ? MainAxisAlignment.end
                : MainAxisAlignment.start,
            children: [
              if (!isMine) ...[
                CircleAvatar(
                  radius: 16,
                  backgroundColor: const Color(0xFF7E57C2),
                  foregroundColor: Colors.white,
                  backgroundImage:
                      hasValidAvatar ? NetworkImage(resolvedAvatarUrl) : null,
                  onBackgroundImageError: hasValidAvatar ? (e, s) {} : null,
                  child:
                      hasValidAvatar
                          ? null
                          : Text(
                            message.senderName.characters.firstOrNull
                                    ?.toUpperCase() ??
                                '?',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                ),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: GestureDetector(
                  onTap: widget.onTap,
                  child: Container(
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.of(context).size.width * 0.72,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 13,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: isMine ? null : AppColors.surface,
                      gradient: isMine
                          ? (isExpired
                                ? LinearGradient(
                                    colors: [
                                      AppColors.accentBlue.withValues(
                                        alpha: 0.45,
                                      ),
                                      AppColors.accentBlueDark.withValues(
                                        alpha: 0.45,
                                      ),
                                    ],
                                  )
                                : AppColors.brandGradient)
                          : null,
                      borderRadius: BorderRadius.only(
                        topLeft: const Radius.circular(18),
                        topRight: const Radius.circular(18),
                        bottomLeft: Radius.circular(isMine ? 18 : 7),
                        bottomRight: Radius.circular(isMine ? 7 : 18),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: isMine
                              ? const Color(0x225145CB)
                              : const Color(0x0B0F172A),
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isExpired) ...[
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.lock_clock_rounded,
                                size: 16,
                                color: isMine
                                    ? Colors.white70
                                    : Colors.grey.shade600,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'Tin nhắn đã tự hủy',
                                style: TextStyle(
                                  fontStyle: FontStyle.italic,
                                  fontSize: 13.5,
                                  color: isMine
                                      ? Colors.white70
                                      : Colors.grey.shade600,
                                ),
                              ),
                            ],
                          ),
                        ] else ...[
                          if (message.isEphemeral && remainingSeconds != null)
                            Container(
                              margin: const EdgeInsets.only(bottom: 6),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: isMine
                                    ? Colors.white24
                                    : const Color(0xFFFFF3E0),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.hourglass_bottom_rounded,
                                    size: 12,
                                    color: isMine
                                        ? Colors.white
                                        : const Color(0xFFE65100),
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    'còn ${remainingSeconds}s',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: isMine
                                          ? Colors.white
                                          : const Color(0xFFE65100),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (message.type == MessageType.image)
                            _buildImageContent(message)
                          else
                            Text(
                              message.plaintext ?? '',
                              style: TextStyle(
                                color: textColor,
                                fontSize: 14.5,
                                height: 1.35,
                              ),
                            ),
                        ],
                        const SizedBox(height: 5),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (message.status == MessageStatus.failed) ...[
                              const Icon(
                                Icons.warning_amber_rounded,
                                size: 13,
                                color: Color(0xFFFFCDD2),
                              ),
                              const SizedBox(width: 3),
                              const Text(
                                'Gửi thất bại',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFFFFCDD2),
                                ),
                              ),
                              const SizedBox(width: 8),
                              if (widget.onRetry != null)
                                InkWell(
                                  onTap: widget.onRetry,
                                  child: const Padding(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 2,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.refresh_rounded,
                                          size: 11,
                                          color: Colors.white,
                                        ),
                                        SizedBox(width: 2),
                                        Text(
                                          'Thử gửi lại',
                                          style: TextStyle(
                                            fontSize: 10,
                                            color: Colors.white,
                                            decoration:
                                                TextDecoration.underline,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            ] else ...[
                              Text(
                                _formatTime(message.timestamp),
                                style: TextStyle(
                                  fontSize: 10,
                                  color: isMine
                                      ? Colors.white70
                                      : Colors.grey.shade400,
                                ),
                              ),
                              if (isMine) ...[
                                const SizedBox(width: 5),
                                _buildStatusIcon(message.status),
                              ],
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildImageContent(ChatMessage msg) {
    final bytes = msg.decryptedImageBytes;
    if (bytes == null) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: const [
          Icon(Icons.image_not_supported_outlined, color: Colors.white70),
          SizedBox(width: 8),
          Text(
            'Ảnh (đã mã hóa)',
            style: TextStyle(color: Colors.white70, fontSize: 13),
          ),
        ],
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Image.memory(
        bytes,
        width: 190,
        height: 130,
        fit: BoxFit.cover,
        errorBuilder: (context, error, stack) => Container(
          width: 190,
          height: 130,
          color: const Color(0xFFE3E7EC),
          child: const Center(
            child: Icon(
              Icons.image_rounded,
              size: 34,
              color: Color(0xFF90A4AE),
            ),
          ),
        ),
      ),
    );
  }

  String _formatTime(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
}

/// Bottom sheet trình diễn báo cáo mật mã: plaintext ↔ ciphertext.
class _CryptoInspectorSheet extends StatelessWidget {
  const _CryptoInspectorSheet({required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.72,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scrollController) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
          child: ListView(
            controller: scrollController,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: 5,
                  decoration: BoxDecoration(
                    color: const Color(0xFFE0E0E0),
                    borderRadius: BorderRadius.circular(100),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Row(
                children: [
                  Icon(
                    Icons.biotech_rounded,
                    size: 18,
                    color: AppColors.nightBlue,
                  ),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'SOI MẬT MÃ (CRYPTO INSPECTOR)',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                        color: AppColors.nightBlue,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Từ ${message.senderName} • ${_fmt(message.timestamp)}',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
              ),
              const SizedBox(height: 18),

              // --- Plaintext ---
              _Section(
                title: 'Nội dung gốc (Plaintext)',
                icon: Icons.text_snippet_outlined,
                iconColor: const Color(0xFF43A047),
                child: message.type == MessageType.image
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (message.decryptedImageBytes != null)
                            ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: Image.memory(
                                message.decryptedImageBytes!,
                                width: double.infinity,
                                fit: BoxFit.contain,
                                errorBuilder: (_, _, _) => Container(
                                  height: 120,
                                  color: AppColors.surfaceSubtle,
                                  child: const Center(
                                    child: Icon(Icons.image_rounded, size: 40),
                                  ),
                                ),
                              ),
                            ),
                          const SizedBox(height: 8),
                          Text(
                            'Ảnh gốc (đã khử EXIF) — chỉ tồn tại trong RAM của thiết bị.',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.grey.shade700,
                            ),
                          ),
                        ],
                      )
                    : Text(
                        message.plaintext ?? '(trống)',
                        style: const TextStyle(fontSize: 14.5, height: 1.4),
                      ),
              ),
              const SizedBox(height: 14),

              // --- Ciphertext ---
              _Section(
                title: 'Dữ liệu trên đường truyền (Ciphertext)',
                icon: Icons.lock_outline_rounded,
                iconColor: AppColors.accentBlue,
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF263238),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    message.ciphertextBase64 ?? '(không có)',
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      height: 1.45,
                      color: Color(0xFF80CBC4),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),

              // --- Thuật toán ---
              _Section(
                title: 'Thuật toán áp dụng',
                icon: Icons.security_rounded,
                iconColor: const Color(0xFF7E57C2),
                child: const Text(
                  'AES-256-GCM (Authenticated Encryption)',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
              const SizedBox(height: 14),

              // --- Nonce ---
              _Section(
                title: 'Nonce (IV)',
                icon: Icons.casino_outlined,
                iconColor: const Color(0xFFF9A825),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      message.nonceBase64 ?? '(không có)',
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11.5,
                        color: AppColors.nightBlue,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '12 byte (96-bit) ngẫu nhiên — sinh mới cho MỖI lần mã hóa, '
                      'không bao giờ tái sử dụng với cùng một khóa.',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: Colors.grey.shade700,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // --- MAC ---
              _Section(
                title: 'Khóa xác thực (Auth Tag / MAC)',
                icon: Icons.verified_outlined,
                iconColor: const Color(0xFFE53935),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      message.macBase64 ?? '(không có)',
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11.5,
                        color: AppColors.nightBlue,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '16 byte (128-bit) đảm bảo TÍNH TOÀN VẸN — nếu 1 byte ciphertext '
                      'bị sửa, quá trình giải mã sẽ thất bại và ứng dụng báo lỗi.',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: Colors.grey.shade700,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              // --- Luồng ---
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.surfaceSubtle,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    Text(
                      'LUỒNG BẢO MẬT',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF546E7A),
                      ),
                    ),
                    SizedBox(height: 8),
                    Text(
                      'ECDH X25519  →  HKDF-SHA256  →  AES-256-GCM\n'
                      'Khóa phiên chỉ tồn tại trên thiết bị hai bên.\n'
                      'Máy chủ chỉ chuyển tiếp ciphertext, không thể đọc.',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.55,
                        color: Color(0xFF37474F),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  String _fmt(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:'
      '${t.second.toString().padLeft(2, '0')}';
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.icon,
    required this.iconColor,
    required this.child,
  });

  final String title;
  final IconData icon;
  final Color iconColor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 16, color: iconColor),
            const SizedBox(width: 6),
            Text(
              title,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: iconColor,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        child,
      ],
    );
  }
}

/// Hiệu ứng 3 chấm nảy sinh động kiểu Facebook Messenger / Telegram
class _BouncingDots extends StatefulWidget {
  const _BouncingDots();

  @override
  State<_BouncingDots> createState() => _BouncingDotsState();
}

class _BouncingDotsState extends State<_BouncingDots>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(3, (index) {
            final delay = index * 0.2;
            final val = (_controller.value - delay) % 1.0;
            final bounce = val < 0.5 ? (val * 2) : (2 - val * 2);
            return Container(
              margin: const EdgeInsets.symmetric(horizontal: 1.5),
              width: 5.5,
              height: 5.5,
              decoration: BoxDecoration(
                color: Color.lerp(
                  AppColors.accentBlue.withValues(alpha: 0.35),
                  AppColors.accentBlue,
                  bounce.clamp(0.0, 1.0),
                ),
                shape: BoxShape.circle,
              ),
            );
          }),
        );
      },
    );
  }
}
