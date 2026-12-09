import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:sos_safe_family/data/models/call_session.dart';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/realtime_socket_service.dart';

/// Dịch vụ signaling cuộc gọi thoại E2EE qua Backend MySQL (`calls`) + Socket.IO.
class CallService {
  CallService({
    BackendApiClient? apiClient,
    RealtimeSocketService? realtimeService,
  })  : _apiClient = apiClient ?? HttpBackendApiClient.shared,
        _realtime = realtimeService ?? SocketIoRealtimeService.shared;

  final BackendApiClient _apiClient;
  final RealtimeSocketService _realtime;

  static const Duration ringTimeout = Duration(seconds: 30);

  Future<CallSession> startCall({
    required String callId,
    required String callerUid,
    required String callerName,
    required String receiverUid,
    required String receiverName,
    String? callerPhotoUrl,
    String? receiverPhotoUrl,
    CallType type = CallType.voice,
  }) async {
    final resp = await _apiClient.post('/api/calls', <String, dynamic>{
      'callId': callId,
      'callerUid': callerUid,
      'callerName': callerName,
      'callerPhotoUrl': callerPhotoUrl,
      'receiverUid': receiverUid,
      'receiverName': receiverName,
      'receiverPhotoUrl': receiverPhotoUrl,
      'type': type.name,
      'isEncrypted': true,
    });

    final callMap = resp['call'] as Map<String, dynamic>?;
    if (callMap != null) {
      return CallSession.fromJson(callMap, callId: callId);
    }

    return CallSession(
      callId: callId,
      callerUid: callerUid,
      callerName: callerName,
      callerPhotoUrl: callerPhotoUrl,
      receiverUid: receiverUid,
      receiverName: receiverName,
      receiverPhotoUrl: receiverPhotoUrl,
      status: CallStatus.ringing,
      type: type,
      createdAt: DateTime.now(),
    );
  }

  Future<void> acceptCall(String callId) async {
    await _updateStatus(callId, CallStatus.connected);
  }

  Future<void> rejectCall(String callId) async {
    await _updateStatus(callId, CallStatus.rejected);
  }

  Future<void> endCall(String callId) async {
    await _updateStatus(callId, CallStatus.ended);
  }

  Future<void> markBusy(String callId) async {
    await _updateStatus(callId, CallStatus.busy);
  }

  Future<void> _updateStatus(String callId, CallStatus status) async {
    await _apiClient.patch('/api/calls/$callId', <String, dynamic>{
      'status': status.name,
    });
  }

  Future<CallSession?> getCall(String callId) async {
    try {
      final resp = await _apiClient.get('/api/calls/$callId');
      final callMap = resp['call'] as Map<String, dynamic>?;
      if (callMap == null) return null;
      return CallSession.fromJson(callMap, callId: callId);
    } catch (e) {
      debugPrint('[CallService] getCall lỗi: $e');
      return null;
    }
  }

  Stream<CallSession> listenCallSession(String callId) {
    final controller = StreamController<CallSession>.broadcast();
    StreamSubscription<Map<String, dynamic>>? sub;

    controller.onListen = () {
      _realtime.joinRoom('call:$callId');
      getCall(callId).then((initial) {
        if (initial != null && !controller.isClosed) {
          controller.add(initial);
        }
      });

      sub = _realtime.events('call:updated').listen((data) {
        if (data['callId']?.toString() != callId) return;
        if (!controller.isClosed) {
          controller.add(CallSession.fromJson(data, callId: callId));
        }
      });
    };

    controller.onCancel = () {
      sub?.cancel();
      _realtime.leaveRoom('call:$callId');
    };

    return controller.stream;
  }

  Stream<List<CallSession>> listenIncomingCalls(String myUid) {
    final cleanUid = myUid.trim();
    if (cleanUid.isEmpty) return const Stream<List<CallSession>>.empty();

    final controller = StreamController<List<CallSession>>.broadcast();
    final Map<String, CallSession> activeById = {};
    StreamSubscription<Map<String, dynamic>>? sub;

    void emitFiltered() {
      if (controller.isClosed) return;
      final now = DateTime.now();
      final list = activeById.values.where((c) {
        if (c.receiverUid != cleanUid) return false;
        if (c.status != CallStatus.ringing || c.isTerminal) return false;
        if (now.difference(c.createdAt).inSeconds > 45) return false;
        return true;
      }).toList(growable: true)
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      controller.add(list);
    }

    controller.onListen = () {
      _apiClient.get('/api/calls/incoming').then((resp) {
        final raw = resp['calls'] as List<dynamic>? ?? const <dynamic>[];
        for (final item in raw) {
          if (item is Map) {
            final session =
                CallSession.fromJson(Map<String, dynamic>.from(item));
            activeById[session.callId] = session;
          }
        }
        emitFiltered();
      }).catchError((Object e) {
        debugPrint('[CallService] initial incoming calls fetch skipped: $e');
        emitFiltered();
      });

      sub = _realtime.events('call:updated').listen((data) {
        final session = CallSession.fromJson(data);
        if (session.receiverUid != cleanUid) return;
        activeById[session.callId] = session;
        emitFiltered();
      });
    };

    controller.onCancel = () {
      sub?.cancel();
    };

    return controller.stream;
  }

  Stream<List<CallSession>> listenOutgoingCalls(String myUid) {
    final cleanUid = myUid.trim();
    if (cleanUid.isEmpty) return const Stream<List<CallSession>>.empty();

    final controller = StreamController<List<CallSession>>.broadcast();
    final Map<String, CallSession> activeById = {};
    StreamSubscription<Map<String, dynamic>>? sub;

    void emitFiltered() {
      if (controller.isClosed) return;
      final list = activeById.values
          .where((c) => c.callerUid == cleanUid && !c.isTerminal)
          .toList(growable: true)
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      controller.add(list);
    }

    controller.onListen = () {
      _apiClient.get('/api/calls/outgoing').then((resp) {
        final raw = resp['calls'] as List<dynamic>? ?? const <dynamic>[];
        for (final item in raw) {
          if (item is Map) {
            final session =
                CallSession.fromJson(Map<String, dynamic>.from(item));
            activeById[session.callId] = session;
          }
        }
        emitFiltered();
      }).catchError((Object e) {
        debugPrint('[CallService] initial outgoing calls fetch skipped: $e');
        emitFiltered();
      });

      sub = _realtime.events('call:updated').listen((data) {
        final session = CallSession.fromJson(data);
        if (session.callerUid != cleanUid) return;
        activeById[session.callId] = session;
        emitFiltered();
      });
    };

    controller.onCancel = () {
      sub?.cancel();
    };

    return controller.stream;
  }

  Future<void> deleteCall(String callId) async {
    try {
      await _apiClient.delete('/api/calls/$callId');
    } catch (e) {
      debugPrint('[CallService] deleteCall lỗi: $e');
    }
  }
}
