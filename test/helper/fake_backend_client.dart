import 'dart:async';
import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/realtime_socket_service.dart';

/// Bộ phát sự kiện Socket.IO giả lập trong bộ nhớ cho kiểm thử offline & đa thiết bị.
class FakeRealtimeSocketService implements RealtimeSocketService {
  final Map<String, StreamController<Map<String, dynamic>>> _controllers = {};
  final Set<String> joinedRooms = <String>{};
  bool connected = false;

  void emit(String eventName, Map<String, dynamic> payload) {
    final ctrl = _controllers[eventName];
    if (ctrl != null && !ctrl.isClosed) {
      ctrl.add(Map<String, dynamic>.from(payload));
    }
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
  Future<void> connect() async {
    connected = true;
  }

  @override
  Future<void> disconnect() async {
    connected = false;
    joinedRooms.clear();
  }

  @override
  void joinRoom(String room) {
    joinedRooms.add(room);
  }

  @override
  void leaveRoom(String room) {
    joinedRooms.remove(room);
  }

  Future<void> dispose() async {
    for (final ctrl in _controllers.values) {
      await ctrl.close();
    }
    _controllers.clear();
  }
}

/// Kho dữ liệu giả lập MySQL Backend dùng chung giữa các thiết bị trong test.
class FakeBackendStore {
  final Map<String, Map<String, dynamic>> users = {};
  final Map<String, Set<String>> circleMembers = {};
  final Map<String, Map<String, dynamic>> keyBackups = {};
  final Map<String, String> fcmTokens = {};
  final Map<String, Map<String, dynamic>> pairingCodes = {};
  final Map<String, Map<String, dynamic>> invitations = {};
  final Map<String, Map<String, dynamic>> locations = {};
  final List<Map<String, dynamic>> geofenceEvents = [];
  final Map<String, Map<String, dynamic>> sosEvents = {};
  final Map<String, Map<String, dynamic>> journeys = {};
  final Map<String, Map<String, dynamic>> chats = {};
  final Map<String, Map<String, Map<String, dynamic>>> messages = {};
  final Map<String, Map<String, dynamic>> calls = {};

  final FakeRealtimeSocketService realtime = FakeRealtimeSocketService();

  FakeBackendApiClient clientFor({required String uid, String? email}) {
    return FakeBackendApiClient(
      store: this,
      actingUid: uid,
      actingEmail: email,
    );
  }

  void addBidirectionalCircle(String uidA, String uidB) {
    circleMembers.putIfAbsent(uidA, () => <String>{}).add(uidB);
    circleMembers.putIfAbsent(uidB, () => <String>{}).add(uidA);
  }
}

/// Implementation giả lập của [BackendApiClient] cho unit/widget/e2e test offline.
class FakeBackendApiClient implements BackendApiClient {
  FakeBackendApiClient({
    FakeBackendStore? store,
    this.actingUid = 'test_uid_default_000001',
    this.actingEmail,
  }) : store = store ?? FakeBackendStore();

  final FakeBackendStore store;
  String actingUid;
  String? actingEmail;

  FakeRealtimeSocketService get realtime => store.realtime;

  @override
  Future<Map<String, dynamic>> get(String path) async {
    final uri = Uri.parse('http://localhost$path');
    final segs = uri.pathSegments;

    if (segs.length >= 3 && segs[0] == 'api' && segs[1] == 'users') {
      if (segs[2] == 'by-email') {
        final email = (uri.queryParameters['email'] ?? '').trim().toLowerCase();
        for (final u in store.users.values) {
          if ((u['email']?.toString().toLowerCase() ?? '') == email) {
            return <String, dynamic>{'user': Map<String, dynamic>.from(u)};
          }
        }
        return <String, dynamic>{'user': null};
      }
      if (segs[2] == 'me' && segs.length == 4 && segs[3] == 'members') {
        final ids = store.circleMembers[actingUid] ?? const <String>{};
        final list = ids
            .map((id) => store.users[id])
            .whereType<Map<String, dynamic>>()
            .map((u) => Map<String, dynamic>.from(u))
            .toList();
        return <String, dynamic>{'members': list};
      }
      if (segs[2] == 'me' && segs.length == 4 && segs[3] == 'fcm-token') {
        return <String, dynamic>{'fcmToken': store.fcmTokens[actingUid]};
      }
      final uid = segs[2];
      final user = store.users[uid];
      if (user == null) {
        throw const NotFoundException(404, 'User not found', code: 'NOT_FOUND');
      }
      return <String, dynamic>{'user': Map<String, dynamic>.from(user)};
    }

    if (segs.length == 3 &&
        segs[0] == 'api' &&
        segs[1] == 'key-backups' &&
        segs[2] == 'me') {
      final backup = store.keyBackups[actingUid];
      return <String, dynamic>{
        'exists': backup != null,
        'backup': backup == null ? null : Map<String, dynamic>.from(backup),
      };
    }

    if (segs.length == 3 && segs[0] == 'api' && segs[1] == 'pairing-codes') {
      final code = segs[2];
      final pairing = store.pairingCodes[code];
      if (pairing == null) {
        throw const NotFoundException(
          404,
          'Pairing code not found',
          code: 'NOT_FOUND',
        );
      }
      return <String, dynamic>{'pairing': Map<String, dynamic>.from(pairing)};
    }

    if (segs.length == 2 && segs[0] == 'api' && segs[1] == 'invitations') {
      final normEmail = actingEmail?.trim().toLowerCase();
      final list = store.invitations.values
          .where(
            (i) =>
                i['senderUid'] == actingUid ||
                i['recipientUid'] == actingUid ||
                (normEmail != null &&
                    (i['toEmail']?.toString().toLowerCase() ?? '') == normEmail),
          )
          .map((i) => Map<String, dynamic>.from(i))
          .toList();
      return <String, dynamic>{'invitations': list};
    }

    if (segs.length >= 2 && segs[0] == 'api' && segs[1] == 'locations') {
      if (segs.length == 3) {
        final loc = store.locations[segs[2]];
        if (loc == null) {
          throw const NotFoundException(404, 'Location not found');
        }
        return <String, dynamic>{'location': Map<String, dynamic>.from(loc)};
      }
      return <String, dynamic>{
        'locations': store.locations.values
            .map((l) => Map<String, dynamic>.from(l))
            .toList(),
      };
    }

    if (segs.length == 2 && segs[0] == 'api' && segs[1] == 'geofence-events') {
      return <String, dynamic>{
        'events': store.geofenceEvents
            .map((e) => Map<String, dynamic>.from(e))
            .toList(),
      };
    }

    if (segs.length >= 2 && segs[0] == 'api' && segs[1] == 'sos-events') {
      if (segs.length == 3) {
        final evt = store.sosEvents[segs[2]];
        if (evt == null) {
          throw const NotFoundException(404, 'SOS event not found');
        }
        return <String, dynamic>{'event': Map<String, dynamic>.from(evt)};
      }
      return <String, dynamic>{
        'events': store.sosEvents.values
            .map((e) => Map<String, dynamic>.from(e))
            .toList(),
      };
    }

    if (segs.length >= 2 && segs[0] == 'api' && segs[1] == 'journeys') {
      if (segs.length == 4 && segs[2] == 'by-code') {
        final codeHash = segs[3];
        final now = DateTime.now();
        for (final j in store.journeys.values) {
          if (j['shareCodeHash'] == codeHash) {
            final expRaw = j['expiresAt']?.toString();
            final exp = expRaw != null ? DateTime.tryParse(expRaw) : null;
            if (exp != null && now.isAfter(exp)) {
              throw const NotFoundException(404, 'Shared journey expired');
            }
            return <String, dynamic>{'journey': Map<String, dynamic>.from(j)};
          }
        }
        throw const NotFoundException(404, 'Shared journey not found');
      }
      if (segs.length == 3) {
        final j = store.journeys[segs[2]];
        if (j == null) {
          throw const NotFoundException(404, 'Journey not found');
        }
        return <String, dynamic>{'journey': Map<String, dynamic>.from(j)};
      }
      return <String, dynamic>{
        'journeys': store.journeys.values
            .map((j) => Map<String, dynamic>.from(j))
            .toList(),
      };
    }

    if (segs.length >= 3 && segs[0] == 'api' && segs[1] == 'chats') {
      final chatId = segs[2];
      if (segs.length == 4 && segs[3] == 'messages') {
        final list = (store.messages[chatId]?.values ?? const Iterable.empty())
            .map((m) => Map<String, dynamic>.from(m))
            .toList();
        return <String, dynamic>{'messages': list};
      }
      final chat = store.chats[chatId];
      if (chat == null) {
        throw const NotFoundException(404, 'Chat not found');
      }
      return <String, dynamic>{'chat': Map<String, dynamic>.from(chat)};
    }

    if (segs.length == 3 && segs[0] == 'api' && segs[1] == 'calls') {
      if (segs[2] == 'incoming') {
        final list = store.calls.values
            .where((c) => c['status'] == 'ringing')
            .map((c) => Map<String, dynamic>.from(c))
            .toList();
        return <String, dynamic>{'calls': list};
      }
      if (segs[2] == 'outgoing') {
        final list = store.calls.values
            .where(
              (c) =>
                  !const <String>['ended', 'rejected', 'busy']
                      .contains(c['status']),
            )
            .map((c) => Map<String, dynamic>.from(c))
            .toList();
        return <String, dynamic>{'calls': list};
      }
      final call = store.calls[segs[2]];
      if (call == null) {
        throw const NotFoundException(404, 'Call not found');
      }
      return <String, dynamic>{'call': Map<String, dynamic>.from(call)};
    }

    throw NotFoundException(404, 'Unknown GET route: $path');
  }

  @override
  Future<Map<String, dynamic>> post(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    final uri = Uri.parse('http://localhost$path');
    final segs = uri.pathSegments;
    final data = Map<String, dynamic>.from(body ?? const <String, dynamic>{});

    if (segs.length == 4 &&
        segs[0] == 'api' &&
        segs[1] == 'users' &&
        segs[2] == 'me' &&
        segs[3] == 'members') {
      final memberUid = (data['memberUid'] ?? '').toString().trim();
      if (memberUid.isNotEmpty && memberUid != actingUid) {
        store.circleMembers.putIfAbsent(actingUid, () => <String>{}).add(memberUid);
      }
      return <String, dynamic>{
        'ok': true,
        'members': (store.circleMembers[actingUid] ?? const <String>{}).toList(),
      };
    }

    if (segs.length >= 2 && segs[0] == 'api' && segs[1] == 'pairing-codes') {
      if (segs.length == 4 && segs[3] == 'redeem') {
        final code = segs[2];
        final record = store.pairingCodes[code];
        if (record == null) {
          throw const NotFoundException(404, 'Pairing code not found');
        }
        if (record['status'] != 'active') {
          throw const ConflictException(409, 'Pairing code not active');
        }
        if (record['uid'] == actingUid) {
          throw const BackendApiException(403, 'Cannot self pair');
        }
        record['status'] = 'used';
        record['usedByUid'] = actingUid;
        record['usedAt'] = DateTime.now().toIso8601String();
        store.addBidirectionalCircle(record['uid'].toString(), actingUid);
        store.realtime.emit('pairing:used', record);
        return <String, dynamic>{
          'ok': true,
          'pairing': Map<String, dynamic>.from(record),
        };
      }

      final code = data['code'].toString();
      final ownerUid = (data['uid']?.toString().isNotEmpty == true)
          ? data['uid'].toString()
          : actingUid;
      final record = <String, dynamic>{
        'code': code,
        'uid': ownerUid,
        'name': data['name'] ?? 'Thành viên',
        'email': data['email'] ?? actingEmail,
        'status': 'active',
        'createdAt': DateTime.now().toIso8601String(),
        'expiresAt': data['expiresAt'],
      };
      store.pairingCodes[code] = record;
      return <String, dynamic>{'pairing': Map<String, dynamic>.from(record)};
    }

    if (segs.length == 2 && segs[0] == 'api' && segs[1] == 'invitations') {
      final id = (data['id'] ?? 'inv_${store.invitations.length + 1}').toString();
      final record = <String, dynamic>{
        ...data,
        'id': id,
        'senderUid': data['senderUid'] ?? actingUid,
        'fromUid': data['fromUid'] ?? actingUid,
        'status': data['status'] ?? 'pending',
        'createdAt': DateTime.now().toIso8601String(),
      };
      store.invitations[id] = record;
      store.realtime.emit('invitation:updated', record);
      return <String, dynamic>{'invitation': Map<String, dynamic>.from(record)};
    }

    if (segs.length == 2 && segs[0] == 'api' && segs[1] == 'geofence-events') {
      final record = <String, dynamic>{
        ...data,
        'createdAt': DateTime.now().toIso8601String(),
      };
      store.geofenceEvents.insert(0, record);
      store.realtime.emit('geofence:event', record);
      return <String, dynamic>{'event': Map<String, dynamic>.from(record)};
    }

    if (segs.length == 2 && segs[0] == 'api' && segs[1] == 'sos-events') {
      final sosId = data['sosId'].toString();
      final record = <String, dynamic>{
        ...data,
        'sosId': sosId,
        'createdAt': DateTime.now().toIso8601String(),
      };
      store.sosEvents[sosId] = record;
      store.realtime.emit('sos:updated', record);
      return <String, dynamic>{'event': Map<String, dynamic>.from(record)};
    }

    if (segs.length == 2 && segs[0] == 'api' && segs[1] == 'journeys') {
      final journeyId = (data['id'] ?? data['journeyId']).toString();
      final record = <String, dynamic>{
        ...data,
        'id': journeyId,
        'journeyId': journeyId,
        'updatedAt': DateTime.now().toIso8601String(),
      };
      store.journeys[journeyId] = record;
      store.realtime.emit('journey:updated', record);
      return <String, dynamic>{'journey': Map<String, dynamic>.from(record)};
    }

    if (segs.length == 4 &&
        segs[0] == 'api' &&
        segs[1] == 'chats' &&
        segs[3] == 'messages') {
      final chatId = segs[2];
      final msgId = (data['id'] ?? 'msg_${DateTime.now().microsecondsSinceEpoch}')
          .toString();
      final record = <String, dynamic>{
        ...data,
        'id': msgId,
        'chatId': chatId,
        'createdAt': data['createdAt'] ?? DateTime.now().toIso8601String(),
      };
      store.messages.putIfAbsent(chatId, () => <String, Map<String, dynamic>>{})[msgId] =
          record;
      store.realtime.emit('chat:message', record);
      return <String, dynamic>{'message': Map<String, dynamic>.from(record)};
    }

    if (segs.length == 2 && segs[0] == 'api' && segs[1] == 'calls') {
      final callId = data['callId'].toString();
      final callerUid = (data['callerUid'] ?? actingUid).toString();
      final nowIso = DateTime.now().toIso8601String();
      for (final existing in store.calls.values) {
        if (existing['callerUid'] == callerUid &&
            existing['status'] == 'ringing') {
          existing['status'] = 'ended';
          existing['endedAt'] = nowIso;
          store.realtime.emit('call:updated', existing);
        }
      }
      final record = <String, dynamic>{
        'callId': callId,
        'callerUid': callerUid,
        'callerName': data['callerName'] ?? 'Người gọi',
        'callerPhotoUrl': data['callerPhotoUrl'],
        'receiverUid': data['receiverUid'],
        'receiverName': data['receiverName'] ?? 'Người nhận',
        'receiverPhotoUrl': data['receiverPhotoUrl'],
        'status': 'ringing',
        'type': data['type'] ?? 'voice',
        'isEncrypted': data['isEncrypted'] ?? true,
        'sdpOffer': null,
        'sdpAnswer': null,
        'callerCandidates': <Map<String, dynamic>>[],
        'receiverCandidates': <Map<String, dynamic>>[],
        'createdAt': nowIso,
        'connectedAt': null,
        'endedAt': null,
      };
      store.calls[callId] = record;
      store.realtime.emit('call:updated', record);
      return <String, dynamic>{'call': Map<String, dynamic>.from(record)};
    }

    throw NotFoundException(404, 'Unknown POST route: $path');
  }

  @override
  Future<Map<String, dynamic>> put(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    final uri = Uri.parse('http://localhost$path');
    final segs = uri.pathSegments;
    final data = Map<String, dynamic>.from(body ?? const <String, dynamic>{});

    if (segs.length == 3 &&
        segs[0] == 'api' &&
        segs[1] == 'users' &&
        segs[2] == 'me') {
      final uid = (data['uid']?.toString().isNotEmpty == true)
          ? data['uid'].toString()
          : actingUid;
      final prev = store.users[uid] ?? <String, dynamic>{};
      final next = <String, dynamic>{
        ...prev,
        ...data,
        'uid': uid,
        'updatedAt': DateTime.now().toIso8601String(),
      };
      store.users[uid] = next;
      return <String, dynamic>{'user': Map<String, dynamic>.from(next)};
    }

    if (segs.length == 4 &&
        segs[0] == 'api' &&
        segs[1] == 'users' &&
        segs[2] == 'me' &&
        segs[3] == 'fcm-token') {
      store.fcmTokens[actingUid] = (data['fcmToken'] ?? '').toString();
      return <String, dynamic>{'ok': true};
    }

    if (segs.length == 3 &&
        segs[0] == 'api' &&
        segs[1] == 'key-backups' &&
        segs[2] == 'me') {
      final overwrite = data['overwriteExisting'] == true;
      if (store.keyBackups.containsKey(actingUid) && !overwrite) {
        throw const ConflictException(
          409,
          'Backup already exists',
          code: 'EXISTING_BACKUP_CONFLICT',
        );
      }
      final saved = Map<String, dynamic>.from(data)
        ..remove('overwriteExisting')
        ..['createdAt'] = DateTime.now().toIso8601String();
      store.keyBackups[actingUid] = saved;
      return <String, dynamic>{
        'ok': true,
        'backup': Map<String, dynamic>.from(saved),
      };
    }

    if (segs.length == 3 &&
        segs[0] == 'api' &&
        segs[1] == 'locations' &&
        segs[2] == 'me') {
      final uid = (data['uid']?.toString().isNotEmpty == true)
          ? data['uid'].toString()
          : actingUid;
      final isSharing = data['isSharing'] != false;
      final record = <String, dynamic>{
        ...data,
        'uid': uid,
        'isSharing': isSharing,
        'encryptedPos': isSharing ? data['encryptedPos'] : null,
        'updatedAt': DateTime.now().toIso8601String(),
      };
      store.locations[uid] = record;
      store.realtime.emit('location:updated', record);
      return <String, dynamic>{'location': Map<String, dynamic>.from(record)};
    }

    if (segs.length == 3 && segs[0] == 'api' && segs[1] == 'chats') {
      final chatId = segs[2];
      final prev = store.chats[chatId] ?? <String, dynamic>{'chatId': chatId};
      final next = <String, dynamic>{
        ...prev,
        ...data,
        'chatId': chatId,
        'updatedAt': DateTime.now().toIso8601String(),
      };
      store.chats[chatId] = next;
      store.realtime.emit('chat:updated', next);
      return <String, dynamic>{'chat': Map<String, dynamic>.from(next)};
    }

    throw NotFoundException(404, 'Unknown PUT route: $path');
  }

  @override
  Future<Map<String, dynamic>> patch(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    final uri = Uri.parse('http://localhost$path');
    final segs = uri.pathSegments;
    final data = Map<String, dynamic>.from(body ?? const <String, dynamic>{});

    if (segs.length == 3 && segs[0] == 'api' && segs[1] == 'invitations') {
      final id = segs[2];
      final existing = store.invitations[id];
      if (existing == null) {
        throw const NotFoundException(404, 'Invitation not found');
      }
      existing['status'] = data['status'];
      existing['updatedAt'] = DateTime.now().toIso8601String();
      if (data['status'] == 'accepted') {
        final sUid = existing['senderUid']?.toString();
        final rUid = existing['recipientUid']?.toString() ?? actingUid;
        if (sUid != null && rUid.isNotEmpty && sUid != rUid) {
          store.addBidirectionalCircle(sUid, rUid);
        }
      }
      store.realtime.emit('invitation:updated', existing);
      return <String, dynamic>{
        'invitation': Map<String, dynamic>.from(existing),
      };
    }

    if (segs.length == 3 && segs[0] == 'api' && segs[1] == 'sos-events') {
      final sosId = segs[2];
      final existing = store.sosEvents[sosId];
      if (existing == null) {
        throw const NotFoundException(404, 'SOS not found');
      }
      existing['status'] = data['status'];
      if (data['status'] == 'resolved') {
        existing['resolvedAt'] = DateTime.now().toIso8601String();
      }
      store.realtime.emit('sos:updated', existing);
      return <String, dynamic>{'event': Map<String, dynamic>.from(existing)};
    }

    if (segs.length == 3 && segs[0] == 'api' && segs[1] == 'journeys') {
      final journeyId = segs[2];
      final existing = store.journeys[journeyId];
      if (existing == null) {
        throw const NotFoundException(404, 'Journey not found');
      }
      existing.addAll(data);
      existing['updatedAt'] = DateTime.now().toIso8601String();
      if (data['status'] == 'completed') {
        existing['completedAt'] = existing['updatedAt'];
      }
      if (data['status'] == 'cancelled') {
        existing['cancelledAt'] = existing['updatedAt'];
      }
      store.realtime.emit('journey:updated', existing);
      return <String, dynamic>{'journey': Map<String, dynamic>.from(existing)};
    }

    if (segs.length == 5 &&
        segs[0] == 'api' &&
        segs[1] == 'chats' &&
        segs[3] == 'messages') {
      final chatId = segs[2];
      final msgId = segs[4];
      final existing = store.messages[chatId]?[msgId];
      if (existing == null) {
        throw const NotFoundException(404, 'Message not found');
      }
      if (data['status'] != null) {
        existing['status'] = data['status'];
        if (data['status'] == 'delivered') {
          existing['deliveredAt'] = DateTime.now().toIso8601String();
        }
        if (data['status'] == 'read') {
          existing['readAt'] = DateTime.now().toIso8601String();
          final readBy = List<String>.from(
            (existing['readBy'] as List?) ?? const <String>[],
          );
          if (!readBy.contains(actingUid)) readBy.add(actingUid);
          existing['readBy'] = readBy;
        }
      }
      store.realtime.emit('chat:message', existing);
      return <String, dynamic>{'message': Map<String, dynamic>.from(existing)};
    }

    if (segs.length == 3 && segs[0] == 'api' && segs[1] == 'calls') {
      final callId = segs[2];
      final existing = store.calls[callId];
      if (existing == null) {
        throw const NotFoundException(404, 'Call not found');
      }
      final nowIso = DateTime.now().toIso8601String();
      if (data['status'] != null) {
        existing['status'] = data['status'];
        if (data['status'] == 'connected') {
          existing['connectedAt'] ??= nowIso;
        }
        if (const <String>['ended', 'rejected', 'busy'].contains(data['status'])) {
          existing['endedAt'] ??= nowIso;
        }
      }
      if (data.containsKey('sdpOffer')) existing['sdpOffer'] = data['sdpOffer'];
      if (data.containsKey('sdpAnswer')) {
        existing['sdpAnswer'] = data['sdpAnswer'];
      }
      if (data['appendCallerCandidate'] != null) {
        (existing['callerCandidates'] as List).add(data['appendCallerCandidate']);
      }
      if (data['appendReceiverCandidate'] != null) {
        (existing['receiverCandidates'] as List)
            .add(data['appendReceiverCandidate']);
      }
      store.realtime.emit('call:updated', existing);
      return <String, dynamic>{'call': Map<String, dynamic>.from(existing)};
    }

    throw NotFoundException(404, 'Unknown PATCH route: $path');
  }

  @override
  Future<void> delete(String path) async {
    final uri = Uri.parse('http://localhost$path');
    final segs = uri.pathSegments;

    if (segs.length == 5 &&
        segs[0] == 'api' &&
        segs[1] == 'users' &&
        segs[2] == 'me' &&
        segs[3] == 'members') {
      final memberUid = segs[4];
      store.circleMembers[actingUid]?.remove(memberUid);
      store.circleMembers[memberUid]?.remove(actingUid);
      return;
    }

    if (segs.length == 3 &&
        segs[0] == 'api' &&
        segs[1] == 'key-backups' &&
        segs[2] == 'me') {
      store.keyBackups.remove(actingUid);
      return;
    }

    if (segs.length == 3 && segs[0] == 'api' && segs[1] == 'pairing-codes') {
      store.pairingCodes.remove(segs[2]);
      return;
    }

    if (segs.length == 3 && segs[0] == 'api' && segs[1] == 'invitations') {
      store.invitations.remove(segs[2]);
      return;
    }

    if (segs.length == 5 &&
        segs[0] == 'api' &&
        segs[1] == 'chats' &&
        segs[3] == 'messages') {
      store.messages[segs[2]]?.remove(segs[4]);
      store.realtime.emit('chat:message_deleted', <String, dynamic>{
        'chatId': segs[2],
        'msgId': segs[4],
      });
      return;
    }

    if (segs.length == 3 && segs[0] == 'api' && segs[1] == 'calls') {
      store.calls.remove(segs[2]);
      return;
    }
  }
}
