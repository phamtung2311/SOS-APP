// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:sos_safe_family/core/backend_config.dart';
import 'package:sos_safe_family/data/services/certificate_pinning_service.dart';
import 'package:sos_safe_family/data/services/pinned_http_client.dart';
import 'package:sos_safe_family/data/services/pinned_socket_adapter.dart';

/// Giao diện đồng bộ realtime qua Socket.IO thay thế Firestore `.snapshots()`.
abstract interface class RealtimeSocketService {
  bool? get isConnected;
  Stream<Map<String, dynamic>> events(String name);
  Future<void> connect();
  Future<void> disconnect();
  void joinRoom(String room);
  void leaveRoom(String room);
}

class SocketIoRealtimeService implements RealtimeSocketService {
  SocketIoRealtimeService({
    FirebaseAuth? auth,
    String? baseUrl,
    CertificatePinningService? pinningService,
    bool? isReleaseMode,
    List<String> transports = const <String>['websocket', 'polling'],
    this.enableAutoReconnect = true,
  }) : _customAuth = auth,
       _explicitBaseUrl = baseUrl,
       _isReleaseMode = isReleaseMode ?? kReleaseMode,
       _pinningService =
           pinningService ??
           BackendConfig.createBackendPinningService(
             isReleaseMode: isReleaseMode ?? kReleaseMode,
             apiBaseUrlOverride: baseUrl,
           ),
       _transports =
           transports.isEmpty
               ? const <String>['websocket', 'polling']
               : List<String>.unmodifiable(transports);

  static final SocketIoRealtimeService shared = SocketIoRealtimeService();

  final FirebaseAuth? _customAuth;
  final String? _explicitBaseUrl;
  final bool _isReleaseMode;
  final CertificatePinningService _pinningService;
  final List<String> _transports;
  final bool enableAutoReconnect;

  String? _demoToken;
  String? _connectedBaseUrl;
  String? _connectedToken;
  bool _isProbing = false;
  bool _isFallingBackToPolling = false;
  bool _hasEverConnected = false;
  bool _lastConnectFailed = false;
  bool _currentTransportVerified = false;
  Object? _lastSecurityError;

  PinnedSocketHttpClientAdapter? _wsAdapter;
  _PinnedEngineIoPollingSession? _pollingSession;

  Object? get lastSecurityError => _lastSecurityError;

  /// Tên transport đang hoạt động thực tế (`'websocket'`, `'polling'`, hoặc `null`).
  String? get activeTransport {
    final poll = _pollingSession;
    if (poll != null && poll.isConnected) return 'polling';
    final sock = _socket;
    if (sock != null && sock.connected) return 'websocket';
    return null;
  }

  bool get _requirePinForBackend =>
      _isReleaseMode || _pinningService.config.requirePinsForAllHttpsHosts;

  bool get _supportsWebSocket =>
      _transports.any((t) => t.toLowerCase() == 'websocket');

  bool get _supportsPolling =>
      _transports.any((t) => t.toLowerCase() == 'polling');

  @override
  bool? get isConnected {
    final poll = _pollingSession;
    if (poll != null && poll.isConnected) return true;
    final sock = _socket;
    if (sock != null && sock.connected) return true;
    if (_lastConnectFailed || _hasEverConnected) return false;
    return null;
  }

  String _resolveValidatedBaseUrl() {
    if (_explicitBaseUrl != null) {
      return BackendConfig.resolveApiBaseUrl(
        isRelease: _isReleaseMode,
        envApiBaseUrl: _explicitBaseUrl,
        pinConfig: _pinningService.config,
      );
    }
    return BackendConfig.resolveApiBaseUrl(
      isRelease: _isReleaseMode,
      pinConfig: _pinningService.config,
    );
  }

  bool get hasDemoToken => _demoToken != null;

  void setDemoToken(String? token) {
    if (_isReleaseMode || kReleaseMode) {
      _demoToken = null;
      return;
    }
    _demoToken = (token == null || token.trim().isEmpty) ? null : token.trim();
  }

  io.Socket? _socket;
  final Map<String, StreamController<Map<String, dynamic>>> _controllers = {};
  final Set<String> _joinedRooms = <String>{};

  FirebaseAuth? get _safeAuth {
    if (_customAuth != null) return _customAuth;
    try {
      return FirebaseAuth.instance;
    } catch (_) {
      return null;
    }
  }

  void _emitEvent(String name, Map<String, dynamic> payload) {
    final ctrl = _controllers[name];
    if (ctrl != null && !ctrl.isClosed) {
      ctrl.add(payload);
    }
  }

  void _recordSecurityFailure(Object error) {
    _lastSecurityError = error;
    _lastConnectFailed = true;
    _currentTransportVerified = false;
    _emitEvent('socket:connected', const <String, dynamic>{'connected': false});
    _emitEvent('socket:security_error', <String, dynamic>{
      'error': error.runtimeType.toString(),
      'message': error.toString(),
    });
  }

  static bool _isAuthOrPolicyRejection(Object? error) {
    if (error == null) return false;
    final raw = error.toString().toUpperCase();
    return raw.contains('UNAUTHORIZED') ||
        raw.contains('ACCOUNT_LOCKED') ||
        raw.contains('FORBIDDEN') ||
        raw.contains('HTTPS_REQUIRED') ||
        raw.contains('INVALID FIREBASE ID TOKEN') ||
        raw.contains('INVALID DEMO TOKEN');
  }

  bool _mustBlockFallbackAndReconnect(Object? error) {
    if (_lastSecurityError != null) return true;
    if (error == null) return false;
    if (error is BackendConfigurationException ||
        isFatalTransportSecurityError(error)) {
      return true;
    }
    return _isAuthOrPolicyRejection(error);
  }

  Future<String?> _resolveAuthToken() async {
    String? token;
    final user = _safeAuth?.currentUser;
    if (user != null) {
      try {
        token = await user.getIdToken().timeout(const Duration(seconds: 6));
      } catch (_) {
        token = null;
      }
      if (token == null || token.isEmpty) {
        try {
          await Future<void>.delayed(const Duration(milliseconds: 350));
          token = await user
              .getIdToken(true)
              .timeout(const Duration(seconds: 6));
        } catch (_) {
          token = null;
        }
      }
    }
    if (token == null || token.isEmpty) {
      token = _demoToken;
    }
    return (token == null || token.isEmpty) ? null : token;
  }

  /// Kết nối tới Socket.IO tuân thủ nghiêm ngặt chính sách bảo mật:
  /// 1. Xác minh cấu hình HTTPS/WSS & Pin **trước khi đọc token hoặc mở kết nối**.
  /// 2. Trên native (`!kIsWeb`), vì `socket_io_client` 3.1.6 chỉ cài đặt `WebSocketTransport`
  ///    ở tầng `dart:io`, khi cấu hình mặc định gồm `['websocket', 'polling']`:
  ///    - Ưu tiên kết nối `websocket` qua `PinnedSocketHttpClientAdapter`.
  ///    - Nếu `websocket` thất bại vì lỗi mạng / proxy chặn HTTP Upgrade thông thường,
  ///      tự động fallback sang phiên Engine.IO HTTPS/HTTP Long-Polling đã ghim chứng chỉ
  ///      (`_PinnedEngineIoPollingSession`) trên **cùng URL an toàn**.
  ///    - **TUYỆT ĐỐI KHÔNG fallback** khi gặp lỗi TLS, Certificate Pinning, sai SAN/hostname,
  ///      cấu hình Fail-Closed hoặc lỗi xác thực (`UNAUTHORIZED` / `ACCOUNT_LOCKED`).
  @override
  Future<void> connect() async {
    _lastSecurityError = null;
    _isFallingBackToPolling = false;

    // 1. Kiểm tra chính sách HTTPS & Certificate Pinning Fail-Closed TRƯỚC KHI lấy token.
    final String targetBaseUrl;
    final Uri targetUri;
    try {
      targetBaseUrl = _resolveValidatedBaseUrl();
      targetUri = Uri.parse(targetBaseUrl);
      _pinningService.validateEndpointUri(
        targetUri,
        requirePin: _requirePinForBackend,
      );
    } catch (e) {
      _recordSecurityFailure(e);
      rethrow;
    }

    // 2. Chỉ đọc token sau khi chính sách endpoint đã hợp lệ.
    final token = await _resolveAuthToken();
    if (token == null || token.isEmpty) {
      return;
    }

    final isSecureTarget =
        targetUri.scheme.toLowerCase() == 'https' ||
        targetUri.scheme.toLowerCase() == 'wss';

    // Chế độ chỉ định riêng `polling` trên native (`!kIsWeb`)
    if (!kIsWeb && !_supportsWebSocket && _supportsPolling) {
      await _connectViaPinnedPolling(
        targetBaseUrl: targetBaseUrl,
        targetUri: targetUri,
        initialToken: token,
        rethrowInitialErrors: true,
      );
      return;
    }

    if (_pollingSession != null) {
      await _pollingSession!.close();
      _pollingSession = null;
    }

    if (_socket != null) {
      if (_connectedBaseUrl != targetBaseUrl || _connectedToken != token) {
        _teardownWebSocket();
      } else {
        if (!_socket!.connected) {
          _currentTransportVerified = !isSecureTarget && !kIsWeb;
          _socket!.connect();
        }
        return;
      }
    }

    _currentTransportVerified = kIsWeb || !isSecureTarget;
    final adapter = createPinnedSocketAdapter(
      pinningService: _pinningService,
      requirePinForHttps: _requirePinForBackend,
      requireSecureScheme: isSecureTarget || _isReleaseMode,
      onTransportVerified: () {
        _currentTransportVerified = true;
      },
      onSecurityViolation: (Object error) {
        _recordSecurityFailure(error);
        // Dừng ngay vòng lặp tự kết nối lại và khóa fallback khi phát hiện lỗi chứng chỉ / MITM.
        _socket?.io.skipReconnect = true;
        _socket?.disconnect();
      },
    );
    _wsAdapter = adapter;

    final effectiveSocketTransports =
        kIsWeb
            ? _transports
            : <String>['websocket', if (_supportsPolling) 'polling'];

    final optionBuilder = io.OptionBuilder()
        .enableForceNew()
        .setTransports(effectiveSocketTransports)
        .setAuthFn((void Function(Map<dynamic, dynamic>) callback) {
          // Chốt chặn tuyệt đối: chỉ trao token cho Socket.IO sau khi transport
          // hiện tại đã hoàn tất kiểm tra TLS + Certificate Pinning!
          if (!_currentTransportVerified) {
            return;
          }
          final latestToken = _connectedToken;
          if (latestToken == null || latestToken.isEmpty) {
            return;
          }
          callback(<String, dynamic>{'token': latestToken});
        });

    if (enableAutoReconnect) {
      optionBuilder.enableReconnection();
    } else {
      optionBuilder.disableReconnection();
    }
    if (adapter != null) {
      optionBuilder.setHttpClientAdapter(adapter);
    }
    optionBuilder.disableAutoConnect();

    final socket = io.io(targetBaseUrl, optionBuilder.build());
    _connectedBaseUrl = targetBaseUrl;
    _connectedToken = token;

    socket.onReconnectAttempt((_) {
      // Mỗi lần reconnect bắt buộc xác minh lại TLS & Certificate Pin từ đầu
      // trước khi `authFn` được phép phát hành lại token, đồng thời làm mới token nếu có.
      if (!kIsWeb && isSecureTarget) {
        _currentTransportVerified = false;
      }
      unawaited(
        _resolveAuthToken().then((fresh) {
          if (fresh != null && fresh.isNotEmpty) {
            _connectedToken = fresh;
          }
        }),
      );
    });

    socket.onConnect((_) {
      _hasEverConnected = true;
      _lastConnectFailed = false;
      _lastSecurityError = null;
      _isFallingBackToPolling = false;
      for (final room in _joinedRooms) {
        socket.emit('join', room);
      }
      if (!_isReleaseMode &&
          !isSecureTarget &&
          _explicitBaseUrl == null &&
          BackendConfig.hasDynamicCandidates &&
          _connectedBaseUrl != null) {
        BackendConfig.setResolvedBaseUrl(_connectedBaseUrl!);
      }
      _emitEvent('socket:connected', const <String, dynamic>{
        'connected': true,
        'transport': 'websocket',
      });
    });

    socket.onDisconnect((_) {
      if (!kIsWeb && isSecureTarget) {
        _currentTransportVerified = false;
      }
      _emitEvent(
        'socket:connected',
        const <String, dynamic>{'connected': false},
      );
    });

    socket.onAny((String event, dynamic data) {
      if (data is Map) {
        _emitEvent(event, Map<String, dynamic>.from(data));
      }
    });

    socket.onReconnectError((dynamic err) {
      if (err != null && isFatalTransportSecurityError(err)) {
        _recordSecurityFailure(err);
        socket.io.skipReconnect = true;
        socket.disconnect();
      }
    });

    socket.onConnectError((dynamic err) async {
      // Bỏ qua sự kiện trễ nếu socket này đã bị thay thế/đóng.
      if (!identical(_socket, socket)) return;

      _lastConnectFailed = true;
      _emitEvent(
        'socket:connected',
        const <String, dynamic>{'connected': false},
      );
      debugPrint(
        '[RealtimeSocketService] Connect error ($_connectedBaseUrl): $err',
      );

      // 1. Nếu là lỗi TLS / Certificate Pinning / Hostname / Xác thực (401/UNAUTHORIZED):
      //    Khóa Fail-Closed ngay, KHÔNG reconnect vô hạn và TUYỆT ĐỐI KHÔNG fallback sang polling hay HTTP.
      if (_mustBlockFallbackAndReconnect(err)) {
        if (err != null &&
            _lastSecurityError == null &&
            (err is BackendConfigurationException ||
                isFatalTransportSecurityError(err))) {
          _recordSecurityFailure(err);
        }
        socket.io.skipReconnect = true;
        socket.disconnect();
        return;
      }

      // 2. Fallback sang Engine.IO Long-Polling đã ghim chứng chỉ trên CÙNG URL an toàn
      //    khi WebSocket gặp lỗi transport/upgrade thông thường (ví dụ proxy/firewall chặn Upgrade).
      if (!kIsWeb && _supportsPolling && !_isFallingBackToPolling) {
        _isFallingBackToPolling = true;
        final fallbackBaseUrl = targetBaseUrl;
        final fallbackUri = targetUri;
        final fallbackToken = _connectedToken ?? token;
        _teardownWebSocket();
        try {
          await _connectViaPinnedPolling(
            targetBaseUrl: fallbackBaseUrl,
            targetUri: fallbackUri,
            initialToken: fallbackToken,
            rethrowInitialErrors: false,
          );
          if (_pollingSession?.isConnected == true) {
            return;
          }
        } finally {
          _isFallingBackToPolling = false;
        }
      }

      // 3. Chỉ cho phép dò giữa 127.0.0.1 và 10.0.2.2 khi ở chế độ Debug HTTP cục bộ
      //    (TUYỆT ĐỐI không bao giờ hạ cấp từ HTTPS xuống HTTP).
      if (!_isReleaseMode &&
          !isSecureTarget &&
          _explicitBaseUrl == null &&
          BackendConfig.hasDynamicCandidates &&
          !_isProbing) {
        _isProbing = true;
        try {
          final newBase = await BackendConfig.probeReachableBaseUrl(
            isRelease: false,
            pinConfig: _pinningService.config,
          );
          if (newBase != targetBaseUrl) {
            _teardownWebSocket();
            await _pollingSession?.close();
            _pollingSession = null;
            unawaited(connect());
          }
        } finally {
          _isProbing = false;
        }
      }
    });

    _socket = socket;
    socket.connect();
  }

  Future<void> _connectViaPinnedPolling({
    required String targetBaseUrl,
    required Uri targetUri,
    required String initialToken,
    required bool rethrowInitialErrors,
  }) async {
    _teardownWebSocket();
    if (_pollingSession != null) {
      if (_connectedBaseUrl == targetBaseUrl &&
          _connectedToken == initialToken &&
          _pollingSession!.isConnected) {
        return;
      }
      await _pollingSession!.close();
      _pollingSession = null;
    }

    _connectedBaseUrl = targetBaseUrl;
    _connectedToken = initialToken;
    final session = _PinnedEngineIoPollingSession(
      baseUri: targetUri,
      initialToken: initialToken,
      tokenResolver: _resolveAuthToken,
      pinningService: _pinningService,
      requirePinForHttps: _requirePinForBackend,
      enableAutoReconnect: enableAutoReconnect,
      initialRoomsProvider: () => Set<String>.from(_joinedRooms),
      onConnected: () {
        _hasEverConnected = true;
        _lastConnectFailed = false;
        _lastSecurityError = null;
        _emitEvent('socket:connected', const <String, dynamic>{
          'connected': true,
          'transport': 'polling',
        });
      },
      onDisconnected: () {
        _emitEvent(
          'socket:connected',
          const <String, dynamic>{'connected': false},
        );
      },
      onEvent: _emitEvent,
      onSecurityError: _recordSecurityFailure,
      onConnectFailed: () {
        _lastConnectFailed = true;
        _emitEvent(
          'socket:connected',
          const <String, dynamic>{'connected': false},
        );
      },
    );
    _pollingSession = session;
    await session.start(rethrowOnFailure: rethrowInitialErrors);
  }

  void _teardownWebSocket() {
    _socket?.io.skipReconnect = true;
    _socket?.disconnect();
    _socket?.dispose();
    _socket = null;
    _wsAdapter?.dispose();
    _wsAdapter = null;
    _connectedBaseUrl = null;
    _connectedToken = null;
    _currentTransportVerified = false;
  }

  @override
  Stream<Map<String, dynamic>> events(String name) {
    return _controllers
        .putIfAbsent(
          name,
          () => StreamController<Map<String, dynamic>>.broadcast(),
        )
        .stream;
  }

  @override
  void joinRoom(String room) {
    if (room.trim().isEmpty) return;
    _joinedRooms.add(room);
    _socket?.emit('join', room);
    unawaited(_pollingSession?.emit('join', room));
  }

  @override
  void leaveRoom(String room) {
    _joinedRooms.remove(room);
    _socket?.emit('leave', room);
    unawaited(_pollingSession?.emit('leave', room));
  }

  @override
  Future<void> disconnect() async {
    _joinedRooms.clear();
    _isFallingBackToPolling = false;
    _teardownWebSocket();
    final poll = _pollingSession;
    _pollingSession = null;
    if (poll != null) {
      await poll.close();
    }
    _hasEverConnected = false;
    _lastConnectFailed = false;
  }
}

/// Phiên Engine.IO v4 / Socket.IO v4 HTTP Long-Polling trên `dart:io` sử dụng
/// trực tiếp `createPinnedHttpClient`:
/// - Bước 1 (`GET /socket.io/?EIO=4&transport=polling`): KHÔNG đính kèm token;
///   `PinnedIOHttpClient` kiểm tra TLS & Certificate Pin ngay trong `connectionFactory`
///   trước khi gửi dòng `GET` đầu tiên.
/// - Bước 2 (`POST ...&sid=<sid>` gửi `40{"token":"..."}`): chỉ chạy SAU KHI bước 1
///   đã xác thực chứng chỉ thành công và làm mới token mới nhất từ [tokenResolver].
/// - Khi reconnect: áp dụng exponential backoff + jitter (`500ms..5000ms`), làm mới token,
///   và dừng ngay nếu phát hiện lỗi bảo mật TLS/Pinning hoặc lỗi xác thực `401/UNAUTHORIZED`.
class _PinnedEngineIoPollingSession {
  _PinnedEngineIoPollingSession({
    required this.baseUri,
    required this.initialToken,
    required this.tokenResolver,
    required this.pinningService,
    required this.requirePinForHttps,
    required this.enableAutoReconnect,
    required this.initialRoomsProvider,
    required this.onConnected,
    required this.onDisconnected,
    required this.onEvent,
    required this.onSecurityError,
    required this.onConnectFailed,
  });

  final Uri baseUri;
  final String initialToken;
  final Future<String?> Function() tokenResolver;
  final CertificatePinningService pinningService;
  final bool requirePinForHttps;
  final bool enableAutoReconnect;
  final Set<String> Function() initialRoomsProvider;
  final void Function() onConnected;
  final void Function() onDisconnected;
  final void Function(String event, Map<String, dynamic> data) onEvent;
  final void Function(Object error) onSecurityError;
  final void Function() onConnectFailed;

  static final math.Random _jitterRng = math.Random();
  static const int _baseBackoffMs = 500;
  static const int _maxBackoffMs = 5000;

  http.Client? _httpClient;
  String? _sid;
  bool _closed = false;
  bool _namespaceConnected = false;
  int _reconnectAttempts = 0;
  Timer? _reconnectTimer;

  bool get isConnected => !_closed && _namespaceConnected && _sid != null;

  Uri _pollingUri({String? sid}) {
    final normalizedScheme = switch (baseUri.scheme.toLowerCase()) {
      'wss' => 'https',
      'ws' => 'http',
      final s => s,
    };
    final basePath =
        baseUri.path.endsWith('/')
            ? '${baseUri.path}socket.io/'
            : '${baseUri.path}/socket.io/';
    return Uri(
      scheme: normalizedScheme,
      host: baseUri.host,
      port: baseUri.hasPort ? baseUri.port : null,
      path: basePath,
      queryParameters: <String, String>{
        'EIO': '4',
        'transport': 'polling',
        't': DateTime.now().microsecondsSinceEpoch.toRadixString(36),
        'sid': ?sid,
      },
    );
  }

  Future<void> start({
    bool rethrowOnFailure = true,
    bool isReconnectAttempt = false,
  }) async {
    if (_closed) return;
    _httpClient?.close();
    _httpClient = createPinnedHttpClient(
      pinningService: pinningService,
      requirePinForHttps: requirePinForHttps,
      allowCrossOriginRedirects: false,
    );
    _sid = null;
    _namespaceConnected = false;

    try {
      // Bước 1: Mở phiên Engine.IO KHÔNG chứa token — xác minh TLS & Pin trước!
      final openUri = _pollingUri();
      pinningService.validateEndpointUri(
        openUri,
        requirePin: requirePinForHttps,
      );
      final openResp = await _httpClient!
          .get(openUri)
          .timeout(const Duration(seconds: 10));
      if (openResp.statusCode == 401 ||
          openResp.statusCode == 403 ||
          openResp.statusCode == 426) {
        throw _PollingAuthOrPolicyException(
          'Engine.IO handshake rejected with HTTP ${openResp.statusCode}: ${openResp.body}',
        );
      }
      if (openResp.statusCode != 200) {
        throw StateError(
          'Engine.IO polling handshake failed with HTTP ${openResp.statusCode}',
        );
      }

      final packets = openResp.body.split('\x1e');
      String? sid;
      for (final pkt in packets) {
        if (pkt.startsWith('0')) {
          final decoded = jsonDecode(pkt.substring(1));
          if (decoded is Map && decoded['sid'] is String) {
            sid = decoded['sid'] as String;
          }
        }
      }
      if (sid == null || sid.isEmpty) {
        throw StateError('Missing Engine.IO sid in polling handshake response');
      }

      // Bước 2: Làm mới token mới nhất (đặc biệt khi auto-reconnect sau thời gian dài)
      final activeToken =
          isReconnectAttempt
              ? ((await tokenResolver()) ?? initialToken)
              : initialToken;
      if (activeToken.isEmpty) {
        throw const _PollingAuthOrPolicyException(
          'Missing auth token during Socket.IO polling handshake.',
        );
      }
      _sid = sid;

      // Bước 3: Sau khi phiên TLS đã xác minh pin thành công, gửi gói `40` xác thực Socket.IO.
      final authPayload = '40${jsonEncode(<String, String>{'token': activeToken})}';
      final postResp = await _httpClient!
          .post(
            _pollingUri(sid: sid),
            headers: const <String, String>{
              'Content-Type': 'text/plain;charset=UTF-8',
            },
            body: authPayload,
          )
          .timeout(const Duration(seconds: 10));
      if (postResp.statusCode == 401 ||
          postResp.statusCode == 403 ||
          postResp.statusCode == 426) {
        throw _PollingAuthOrPolicyException(
          'Socket.IO auth POST rejected with HTTP ${postResp.statusCode}',
        );
      }
      if (postResp.statusCode != 200) {
        throw StateError(
          'Socket.IO namespace auth POST failed with HTTP ${postResp.statusCode}',
        );
      }

      // Bước 4: Đọc phản hồi xác nhận kết nối namespace (`40{...}`) hoặc từ chối (`44{...}`).
      final confirmResp = await _httpClient!
          .get(_pollingUri(sid: sid))
          .timeout(const Duration(seconds: 10));
      if (confirmResp.statusCode != 200) {
        throw StateError(
          'Socket.IO namespace confirm poll failed with HTTP ${confirmResp.statusCode}',
        );
      }
      await _handlePayloadBatch(confirmResp.body, sid);
      if (!_namespaceConnected) {
        throw StateError('Socket.IO polling namespace was not accepted');
      }

      _reconnectAttempts = 0;
      // Bước 5: Duy trì vòng lặp long-polling bất đồng bộ.
      unawaited(_runPollLoop(sid));
    } catch (e) {
      _namespaceConnected = false;
      _sid = null;

      if (isFatalTransportSecurityError(e) ||
          e is BackendConfigurationException) {
        _reconnectTimer?.cancel();
        _reconnectTimer = null;
        onSecurityError(e);
        if (rethrowOnFailure) rethrow;
        return;
      }

      onConnectFailed();
      if (e is _PollingAuthOrPolicyException ||
          SocketIoRealtimeService._isAuthOrPolicyRejection(e)) {
        // Từ chối xác thực/chính sách: không lặp lại reconnect với token không hợp lệ.
        _reconnectTimer?.cancel();
        _reconnectTimer = null;
        if (rethrowOnFailure) rethrow;
        return;
      }

      if (rethrowOnFailure) {
        rethrow;
      }
      _scheduleReconnectIfEnabled();
    }
  }

  Future<void> _runPollLoop(String activeSid) async {
    while (!_closed && _sid == activeSid && _httpClient != null) {
      try {
        final resp = await _httpClient!
            .get(_pollingUri(sid: activeSid))
            .timeout(const Duration(seconds: 30));
        if (_closed || _sid != activeSid) return;
        if (resp.statusCode == 401 ||
            resp.statusCode == 403 ||
            resp.statusCode == 426) {
          throw _PollingAuthOrPolicyException(
            'Polling rejected with HTTP ${resp.statusCode}',
          );
        }
        if (resp.statusCode != 200) {
          throw StateError('Polling HTTP ${resp.statusCode}');
        }
        await _handlePayloadBatch(resp.body, activeSid);
      } catch (e) {
        if (_closed) return;
        final wasConnected = _namespaceConnected;
        _namespaceConnected = false;
        _sid = null;
        if (wasConnected) {
          onDisconnected();
        }
        if (isFatalTransportSecurityError(e)) {
          onSecurityError(e);
          return;
        }
        onConnectFailed();
        if (e is _PollingAuthOrPolicyException ||
            SocketIoRealtimeService._isAuthOrPolicyRejection(e)) {
          return;
        }
        _scheduleReconnectIfEnabled();
        return;
      }
    }
  }

  Future<void> _handlePayloadBatch(String body, String activeSid) async {
    final packets = body.split('\x1e');
    for (final packet in packets) {
      if (packet.isEmpty) continue;
      if (packet == '2') {
        await _postRawPacket(activeSid, '3');
      } else if (packet == '1' || packet.startsWith('41')) {
        final wasConnected = _namespaceConnected;
        _namespaceConnected = false;
        _sid = null;
        if (wasConnected) onDisconnected();
        _scheduleReconnectIfEnabled();
        return;
      } else if (packet.startsWith('40')) {
        if (!_namespaceConnected) {
          _namespaceConnected = true;
          onConnected();
          for (final room in initialRoomsProvider()) {
            await emit('join', room);
          }
        }
      } else if (packet.startsWith('44')) {
        _namespaceConnected = false;
        throw _PollingAuthOrPolicyException(
          'Socket.IO connect rejected: ${packet.substring(2)}',
        );
      } else if (packet.startsWith('42')) {
        final rawJson = packet.substring(2);
        final decoded = jsonDecode(rawJson);
        if (decoded is List && decoded.length >= 2 && decoded[0] is String) {
          final eventName = decoded[0] as String;
          final payload = decoded[1];
          if (payload is Map) {
            onEvent(eventName, Map<String, dynamic>.from(payload));
          }
        }
      }
    }
  }

  Future<void> emit(String event, dynamic data) async {
    final activeSid = _sid;
    if (_closed || !_namespaceConnected || activeSid == null) return;
    final encoded = '42${jsonEncode(<dynamic>[event, data])}';
    try {
      await _postRawPacket(activeSid, encoded);
    } catch (e) {
      if (isFatalTransportSecurityError(e)) {
        onSecurityError(e);
      }
    }
  }

  Future<void> _postRawPacket(String activeSid, String packet) async {
    final client = _httpClient;
    if (_closed || client == null) return;
    await client
        .post(
          _pollingUri(sid: activeSid),
          headers: const <String, String>{
            'Content-Type': 'text/plain;charset=UTF-8',
          },
          body: packet,
        )
        .timeout(const Duration(seconds: 10));
  }

  int _nextBackoffDelayMs() {
    final expFactor = math.min(_reconnectAttempts, 6);
    _reconnectAttempts += 1;
    final rawMs = math.min(
      _maxBackoffMs,
      _baseBackoffMs * (1 << expFactor),
    );
    // Jitter ±25% để tránh thundering herd khi mạng khôi phục
    final jitterSpan = (rawMs * 0.25).round();
    final delta =
        jitterSpan > 0 ? _jitterRng.nextInt(jitterSpan * 2 + 1) - jitterSpan : 0;
    return math.max(250, math.min(_maxBackoffMs, rawMs + delta));
  }

  void _scheduleReconnectIfEnabled() {
    if (_closed || !enableAutoReconnect) return;
    _reconnectTimer?.cancel();
    final delayMs = _nextBackoffDelayMs();
    _reconnectTimer = Timer(Duration(milliseconds: delayMs), () {
      if (_closed) return;
      unawaited(
        start(rethrowOnFailure: false, isReconnectAttempt: true),
      );
    });
  }

  Future<void> close() async {
    _closed = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    final activeSid = _sid;
    final client = _httpClient;
    _sid = null;
    _namespaceConnected = false;
    _httpClient = null;
    if (activeSid != null && client != null) {
      try {
        await client
            .post(
              _pollingUri(sid: activeSid),
              headers: const <String, String>{
                'Content-Type': 'text/plain;charset=UTF-8',
              },
              body: '1',
            )
            .timeout(const Duration(milliseconds: 800));
      } catch (_) {}
    }
    client?.close();
  }
}

class _PollingAuthOrPolicyException implements Exception {
  const _PollingAuthOrPolicyException(this.message);
  final String message;

  @override
  String toString() => '_PollingAuthOrPolicyException($message)';
}
