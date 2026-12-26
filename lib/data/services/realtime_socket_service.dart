import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:sos_safe_family/core/backend_config.dart';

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
  })  : _customAuth = auth,
        _explicitBaseUrl = baseUrl;

  static final SocketIoRealtimeService shared = SocketIoRealtimeService();

  final FirebaseAuth? _customAuth;
  final String? _explicitBaseUrl;
  String? _demoToken;
  String? _connectedBaseUrl;
  String? _connectedToken;
  bool _isProbing = false;
  bool _hasEverConnected = false;
  bool _lastConnectFailed = false;

  @override
  bool? get isConnected {
    final sock = _socket;
    if (sock != null && sock.connected) return true;
    if (_lastConnectFailed || _hasEverConnected) return false;
    return null;
  }

  String get _effectiveBaseUrl =>
      _explicitBaseUrl ?? BackendConfig.apiBaseUrl;

  bool get hasDemoToken => _demoToken != null;

  void setDemoToken(String? token) {
    if (kReleaseMode) {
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

  @override
  Future<void> connect() async {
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
    if (token == null || token.isEmpty) {
      return;
    }

    final targetBaseUrl = _effectiveBaseUrl;
    if (_socket != null) {
      if (_connectedBaseUrl != targetBaseUrl || _connectedToken != token) {
        _socket!.disconnect();
        _socket!.dispose();
        _socket = null;
        _connectedBaseUrl = null;
        _connectedToken = null;
      } else {
        _socket!.auth = <String, dynamic>{'token': token};
        if (!_socket!.connected) {
          _socket!.connect();
        }
        return;
      }
    }

    final socket = io.io(
      targetBaseUrl,
      io.OptionBuilder()
          .setTransports(<String>['websocket', 'polling'])
          .setAuth(<String, dynamic>{'token': token})
          .enableReconnection()
          .enableAutoConnect()
          .build(),
    );
    _connectedBaseUrl = targetBaseUrl;
    _connectedToken = token;

    socket.onConnect((_) {
      _hasEverConnected = true;
      _lastConnectFailed = false;
      for (final room in _joinedRooms) {
        socket.emit('join', room);
      }
      if (_explicitBaseUrl == null &&
          BackendConfig.hasDynamicCandidates &&
          _connectedBaseUrl != null) {
        BackendConfig.setResolvedBaseUrl(_connectedBaseUrl!);
      }
      final connCtrl = _controllers['socket:connected'];
      if (connCtrl != null && !connCtrl.isClosed) {
        connCtrl.add(const <String, dynamic>{'connected': true});
      }
    });

    socket.onDisconnect((_) {
      final connCtrl = _controllers['socket:connected'];
      if (connCtrl != null && !connCtrl.isClosed) {
        connCtrl.add(const <String, dynamic>{'connected': false});
      }
    });

    socket.onAny((String event, dynamic data) {
      if (data is Map) {
        final ctrl = _controllers[event];
        if (ctrl != null && !ctrl.isClosed) {
          ctrl.add(Map<String, dynamic>.from(data));
        }
      }
    });

    socket.onConnectError((dynamic err) async {
      _lastConnectFailed = true;
      final connCtrl = _controllers['socket:connected'];
      if (connCtrl != null && !connCtrl.isClosed) {
        connCtrl.add(const <String, dynamic>{'connected': false});
      }
      debugPrint(
        '[RealtimeSocketService] Connect error ($_connectedBaseUrl): $err',
      );
      if (_explicitBaseUrl == null &&
          BackendConfig.hasDynamicCandidates &&
          !_isProbing) {
        _isProbing = true;
        try {
          final newBase = await BackendConfig.probeReachableBaseUrl();
          if (newBase != _connectedBaseUrl) {
            _socket?.disconnect();
            _socket?.dispose();
            _socket = null;
            _connectedBaseUrl = null;
            unawaited(connect());
          }
        } finally {
          _isProbing = false;
        }
      }
    });

    _socket = socket;
  }

  @override
  Stream<Map<String, dynamic>> events(String name) {
    return _controllers
        .putIfAbsent(name, () => StreamController<Map<String, dynamic>>.broadcast())
        .stream;
  }

  @override
  void joinRoom(String room) {
    if (room.trim().isEmpty) return;
    _joinedRooms.add(room);
    _socket?.emit('join', room);
  }

  @override
  void leaveRoom(String room) {
    _joinedRooms.remove(room);
    _socket?.emit('leave', room);
  }

  @override
  Future<void> disconnect() async {
    _joinedRooms.clear();
    _socket?.disconnect();
    _socket?.dispose();
    _socket = null;
    _connectedBaseUrl = null;
    _hasEverConnected = false;
    _lastConnectFailed = false;
  }
}
