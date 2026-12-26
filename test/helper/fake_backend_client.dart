import 'dart:async';
import 'dart:math';

import 'package:sos_safe_family/data/services/backend_api_client.dart';
import 'package:sos_safe_family/data/services/realtime_socket_service.dart';

/// Bộ phát sự kiện Socket.IO giả lập trong bộ nhớ cho kiểm thử offline & đa thiết bị.
class FakeRealtimeSocketService implements RealtimeSocketService {
  final Map<String, StreamController<Map<String, dynamic>>> _controllers = {};
  final Set<String> joinedRooms = <String>{};
  bool connected = false;
  bool _hasKnownConnectionState = false;

  @override
  bool? get isConnected => _hasKnownConnectionState ? connected : null;

  void setConnectionStateForTest(bool? state) {
    if (state == null) {
      _hasKnownConnectionState = false;
      connected = false;
    } else {
      _hasKnownConnectionState = true;
      connected = state;
      emit('socket:connected', <String, dynamic>{'connected': state});
    }
  }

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
    _hasKnownConnectionState = true;
  }

  @override
  Future<void> disconnect() async {
    connected = false;
    _hasKnownConnectionState = true;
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
  // --- Schema Gia đình V2 ---
  final Map<String, Map<String, dynamic>> families = {};
  final Map<String, Map<String, dynamic>> familyInviteCodes = {};
  final Map<String, List<Map<String, dynamic>>> familyAlerts = {};
  final Map<String, List<Map<String, dynamic>>> familyTasks = {};
  final Map<String, List<Map<String, dynamic>>> sosResponders = {};
  final Map<String, Map<String, dynamic>> ghostByUid = {};
  final Map<String, Map<String, dynamic>> protectionHealthByUid = {};
  final Map<String, DateTime> protectionHealthLastAlertAtByUid = {};
  final Map<String, Map<String, dynamic>> disasterSessionsByFamily = {};
  final Map<String, Map<String, Map<String, dynamic>>>
  disasterCheckinsByFamily = {};
  final Map<String, List<Map<String, dynamic>>> elderCheckinsByFamily = {};
  final Map<String, Map<String, dynamic>> trustCircleContacts = {};
  final Map<String, Map<String, dynamic>> trustCircleGrants = {};
  final Map<String, List<Map<String, dynamic>>> sosDrillsByFamily = {};
  final Map<String, Map<String, Map<String, dynamic>>> sosDrillReceiptsByDrill =
      {};
  final Map<String, Map<String, dynamic>> safeZones = {};
  final Map<String, String> avatarByUid = {};
  bool enforceFamilyForSos = false;
  final List<String> removedApiCalls = [];
  int _familySeq = 0;
  int _taskSeq = 0;
  int _alertSeq = 0;
  int _checkinSeq = 0;
  int _trustContactSeq = 0;
  int _trustGrantSeq = 0;
  int _drillSeq = 0;
  int _locationLogSeq = 0;
  final Map<String, Map<String, dynamic>> locations = {};
  final List<Map<String, dynamic>> locationAccessLogs = [];
  final List<Map<String, dynamic>> geofenceEvents = [];
  final Map<String, Map<String, dynamic>> sosEvents = {};
  final Map<String, Map<String, dynamic>> deadManSwitches = {};
  final Map<String, Map<String, dynamic>> journeys = {};
  final Map<String, Map<String, dynamic>> chats = {};
  final Map<String, Map<String, Map<String, dynamic>>> messages = {};
  final Map<String, Map<String, dynamic>> calls = {};
  int _dmsSeq = 0;
  DateTime Function() nowProvider = DateTime.now;

  final FakeRealtimeSocketService realtime = FakeRealtimeSocketService();

  Map<String, dynamic>? triggerDeadManSwitchAtomically(
    String timerId, {
    String triggerSource = 'dead_man_switch',
    String? overrideEncryptedLocation,
    String? overrideEncryptedNote,
    String? overrideEncryptedEvent,
    Map<String, dynamic>? overrideRecipientKeys,
  }) {
    final timer = deadManSwitches[timerId];
    if (timer == null || timer['status'] != 'armed') {
      return null;
    }
    final userId = timer['userId'].toString();
    final nonce = 'dms_trigger_$timerId';
    if (sosEvents.values.any(
      (e) => e['senderUid'] == userId && e['nonce'] == nonce,
    )) {
      return null;
    }

    final nowIso = nowProvider().toIso8601String();
    final sosId =
        'sos_${triggerSource == 'duress_pin' ? 'duress' : 'dms'}_$timerId';
    final encryptedLocation =
        (overrideEncryptedLocation != null &&
            overrideEncryptedLocation.trim().isNotEmpty)
        ? overrideEncryptedLocation.trim()
        : (timer['encryptedLocation']?.toString() ??
              'E2EE_LOCATION_UNAVAILABLE');
    final encryptedEvent =
        (overrideEncryptedEvent != null &&
            overrideEncryptedEvent.trim().isNotEmpty)
        ? overrideEncryptedEvent.trim()
        : (overrideEncryptedNote != null &&
              overrideEncryptedNote.trim().isNotEmpty)
        ? overrideEncryptedNote.trim()
        : (timer['encryptedNote']?.toString() ?? encryptedLocation);
    final recipientKeys =
        overrideRecipientKeys != null && overrideRecipientKeys.isNotEmpty
        ? Map<String, dynamic>.from(overrideRecipientKeys)
        : Map<String, dynamic>.from(
            (timer['recipientKeys'] as Map?) ?? const <String, dynamic>{},
          );

    final event = <String, dynamic>{
      'sosId': sosId,
      'familyId': timer['familyId'],
      'senderUid': userId,
      'senderName': users[userId]?['displayName']?.toString() ?? 'Thành viên',
      'senderEmail': users[userId]?['email'],
      'status': 'active',
      'triggerSource': triggerSource,
      'encryptedEvent': encryptedEvent,
      'encryptedLocation': encryptedLocation,
      'nonce': nonce,
      'recipientKeys': recipientKeys,
      'createdAt': nowIso,
    };

    timer['status'] = 'triggered';
    timer['triggeredSosId'] = sosId;
    timer['resolvedAt'] = nowIso;
    timer['updatedAt'] = nowIso;
    sosEvents[sosId] = event;
    createTrustGrantsForSos(event, timer['trustCircleKeys'] as Map?);
    realtime.emit('sos:updated', event);
    return <String, dynamic>{
      'timer': Map<String, dynamic>.from(timer),
      'sosEvent': Map<String, dynamic>.from(event),
    };
  }

  Map<String, dynamic>? recordLocationAccessLog({
    required String viewerUid,
    required String subjectUid,
    required String accessType,
  }) {
    if (viewerUid.isEmpty || subjectUid.isEmpty || viewerUid == subjectUid) {
      return null;
    }
    final now = nowProvider();
    final cutoff = now.subtract(const Duration(seconds: 60));
    final recent = locationAccessLogs.where((l) {
      if (l['viewerUid'] != viewerUid ||
          l['subjectUid'] != subjectUid ||
          l['accessType'] != accessType) {
        return false;
      }
      final ts = DateTime.tryParse('${l['createdAt']}');
      return ts != null && ts.isAfter(cutoff);
    }).firstOrNull;
    if (recent != null) {
      return Map<String, dynamic>.from(recent);
    }

    final family = familyOf(subjectUid) ?? familyOf(viewerUid);
    final members =
        (family?['members'] as List<Map<String, dynamic>>?) ?? const [];
    final viewerMember = members
        .where((m) => m['uid'] == viewerUid)
        .firstOrNull;
    final viewerUser = users[viewerUid] ?? const <String, dynamic>{};

    final log = <String, dynamic>{
      'logId': 'loclog_${++_locationLogSeq}',
      'familyId': family?['id'],
      'viewerUid': viewerUid,
      'subjectUid': subjectUid,
      'viewerName':
          viewerUser['displayName'] ??
          viewerMember?['displayName'] ??
          'Thành viên',
      'viewerRelation': viewerMember?['relation'],
      'viewerRole': viewerMember?['role'],
      'viewerPhotoUrl': viewerUser['photoUrl'],
      'accessType': accessType,
      'createdAt': now.toIso8601String(),
    };
    locationAccessLogs.insert(0, log);
    return Map<String, dynamic>.from(log);
  }

  void createTrustGrantsForSos(
    Map<String, dynamic> sosEvent,
    Map? trustCircleKeys,
  ) {
    final ownerUid = sosEvent['senderUid']?.toString() ?? '';
    final sosId = sosEvent['sosId']?.toString() ?? '';
    if (ownerUid.isEmpty || sosId.isEmpty) return;
    final now = nowProvider();
    final nowIso = now.toIso8601String();
    final ownerName =
        users[ownerUid]?['displayName']?.toString() ??
        sosEvent['senderName']?.toString() ??
        'Người dùng SOS';
    final ownerPublicKey = users[ownerUid]?['publicKey']?.toString();

    for (final c in trustCircleContacts.values) {
      if (c['ownerUid'] != ownerUid || c['status'] != 'active') continue;
      final trustedUid = c['trustedUid']?.toString() ?? '';
      if (trustedUid.isEmpty) continue;
      final contactId = c['contactId'].toString();
      final dup = trustCircleGrants.values.any(
        (g) => g['contactId'] == contactId && g['sosId'] == sosId,
      );
      if (dup) continue;
      final ttl = (c['defaultTtlMinutes'] as num?)?.toInt() ?? 120;
      final grantId = 'tgrant_${++_trustGrantSeq}';
      trustCircleGrants[grantId] = <String, dynamic>{
        'grantId': grantId,
        'contactId': contactId,
        'sosId': sosId,
        'ownerUid': ownerUid,
        'trustedUid': trustedUid,
        'ownerName': ownerName,
        'relationshipLabel': c['relationshipLabel'],
        if (ownerPublicKey != null) 'ownerPublicKey': ownerPublicKey,
        'encryptedSosKey': trustCircleKeys?[trustedUid],
        'encryptedLocation': sosEvent['encryptedLocation'],
        'encryptedEvent': sosEvent['encryptedEvent'],
        'status': 'active',
        'expiresAt': now.add(Duration(minutes: ttl)).toIso8601String(),
        'revokedAt': null,
        'createdAt': nowIso,
      };
    }
  }

  List<Map<String, dynamic>> sweepExpiredDeadManSwitches({DateTime? now}) {
    final cutoff = now ?? nowProvider();
    final triggered = <Map<String, dynamic>>[];
    for (final entry in deadManSwitches.values.toList()) {
      if (entry['status'] != 'armed') continue;
      final expiresAt = DateTime.tryParse('${entry['expiresAt']}');
      if (expiresAt != null && !expiresAt.isAfter(cutoff)) {
        final res = triggerDeadManSwitchAtomically(entry['id'].toString());
        if (res != null) triggered.add(res);
      }
    }
    return triggered;
  }

  Map<String, dynamic>? familyOf(String uid) {
    for (final f in families.values) {
      final members = f['members'] as List<Map<String, dynamic>>;
      if (members.any((m) => m['uid'] == uid)) return f;
    }
    return null;
  }

  void syncCircleFromFamily(Map<String, dynamic> family) {
    final members = (family['members'] as List<Map<String, dynamic>>)
        .map((m) => m['uid'].toString())
        .toList();
    for (final uid in members) {
      circleMembers[uid] = members.where((e) => e != uid).toSet();
    }
  }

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
  bool simulateOffline = false;
  final List<({String method, String path, Map<String, dynamic>? body})>
  recordedCalls = [];

  static const Set<String> _forbiddenDmsKeys = {
    'lat',
    'lng',
    'latitude',
    'longitude',
    'plaintext',
    'noteplaintext',
    'note_plaintext',
    'pin',
    'duresspin',
    'duress_pin',
    'privatekey',
    'private_key',
    'password',
    'passphrase',
  };

  void _rejectPlaintextDmsKeys(Map<String, dynamic> data) {
    for (final k in data.keys) {
      if (_forbiddenDmsKeys.contains(k.trim().toLowerCase())) {
        throw BackendApiException(
          400,
          'Sensitive plaintext field "$k" forbidden',
          code: 'ZERO_KNOWLEDGE_VIOLATION',
        );
      }
    }
  }

  void _checkOnline() {
    if (simulateOffline) {
      throw Exception('Simulated network offline');
    }
  }

  FakeRealtimeSocketService get realtime => store.realtime;

  Never _removed(String method, String path) {
    store.removedApiCalls.add('$method $path');
    throw const BackendApiException(
      410,
      'Removed in family model',
      code: 'REMOVED_FAMILY_MODEL',
    );
  }

  bool _isRemoved(List<String> segs) =>
      segs.length >= 2 &&
      segs[0] == 'api' &&
      const {
        'buzzes',
        'pairing-codes',
        'invitations',
        'community-risks',
      }.contains(segs[1]);

  Map<String, dynamic> _memberJson(Map<String, dynamic> m) {
    final user = store.users[m['uid']] ?? const <String, dynamic>{};
    final ghost = store.ghostByUid[m['uid']];
    return <String, dynamic>{
      'uid': m['uid'],
      'displayName': user['displayName'] ?? m['displayName'] ?? 'Người thân',
      'email': user['email'] ?? m['email'],
      'photoUrl': store.avatarByUid[m['uid']] ?? user['photoUrl'],
      'role': m['role'],
      'dbRole': m['dbRole'] ?? m['role'],
      'relation': m['relation'],
      'guardianUid': m['guardianUid'],
      'guardianLocked': m['guardianLocked'] ?? false,
      'isGhost': ghost?['isGhost'] ?? false,
      'ghostUntil': ghost?['ghostUntil'],
      'signalThresholdMinutes': m['signalThresholdMinutes'] ?? 30,
      'joinedAt': m['joinedAt'],
    };
  }

  Map<String, dynamic> _familyJson(Map<String, dynamic> f) {
    final members = f['members'] as List<Map<String, dynamic>>;
    final me = members.where((m) => m['uid'] == actingUid).firstOrNull;
    return <String, dynamic>{
      'id': f['id'],
      'name': f['name'],
      'description': f['description'],
      'createdBy': f['createdBy'],
      'chatId': 'chat_${f['id']}',
      'myRole': me?['role'],
      'members': members.map(_memberJson).toList(),
    };
  }

  Map<String, dynamic> _requireFamily(String familyId) {
    final f = store.families[familyId];
    if (f == null) {
      throw const NotFoundException(404, 'Family not found');
    }
    final members = f['members'] as List<Map<String, dynamic>>;
    if (!members.any((m) => m['uid'] == actingUid)) {
      throw const BackendApiException(
        403,
        'Not a family member',
        code: 'NOT_SAME_FAMILY',
      );
    }
    return f;
  }

  bool _isParent(Map<String, dynamic> f) =>
      (f['members'] as List<Map<String, dynamic>>).any(
        (m) => m['uid'] == actingUid && m['role'] == 'parent',
      );

  void _requireParent(Map<String, dynamic> f) {
    if (!_isParent(f)) {
      throw const BackendApiException(403, 'Parent only', code: 'PARENT_ONLY');
    }
  }

  Map<String, dynamic> _addAlert(
    String familyId,
    String type,
    String title,
    String body, {
    String? childUid,
  }) {
    final alert = <String, dynamic>{
      'id': 'alert_${++store._alertSeq}',
      'familyId': familyId,
      'childUid': childUid ?? actingUid,
      'subjectUid': childUid ?? actingUid,
      'type': type,
      'title': title,
      'body': body,
      'metadata': <String, dynamic>{},
      'createdAt': DateTime.now().toIso8601String(),
      'readBy': <String>[],
    };
    store.familyAlerts.putIfAbsent(familyId, () => []).insert(0, alert);
    store.realtime.emit('family:alert', {'alert': alert});
    return alert;
  }

  Map<String, dynamic> _ensureFamilyChat(Map<String, dynamic> f) {
    final chatId = 'chat_${f['id']}';
    final members = (f['members'] as List<Map<String, dynamic>>)
        .map((m) => m['uid'].toString())
        .toList();
    final chat = <String, dynamic>{
      'chatId': chatId,
      'familyId': f['id'],
      'members': members,
      'typing': null,
    };
    store.chats[chatId] = chat;
    return Map<String, dynamic>.from(chat);
  }

  Map<String, dynamic> _buildDrillReport(
    Map<String, dynamic> family,
    Map<String, dynamic> drill,
  ) {
    final drillId = drill['drillId'].toString();
    final familyId = family['id'].toString();
    final membersList = family['members'] as List<Map<String, dynamic>>;
    final receiptsMap =
        store.sosDrillReceiptsByDrill[drillId] ??
        const <String, Map<String, dynamic>>{};
    final memberReceipts = <Map<String, dynamic>>[];
    for (final m in membersList) {
      final uid = m['uid'].toString();
      final r = receiptsMap[uid];
      final user = store.users[uid] ?? const <String, dynamic>{};
      memberReceipts.add(<String, dynamic>{
        'uid': uid,
        'displayName': user['displayName'] ?? m['displayName'] ?? 'Thành viên',
        'familyRole': m['role'],
        'delivered': r?['delivered'] == true,
        'deliveredAt': r?['deliveredAt'],
        'participated': r?['participated'] == true,
        'participatedAt': r?['participatedAt'],
        'healthSnapshot': r?['healthSnapshot'],
        'deviceLabel': r?['deviceLabel'],
      });
    }
    final notReceived = memberReceipts
        .where((m) => m['delivered'] != true)
        .toList();
    final drills = store.sosDrillsByFamily[familyId] ?? const [];
    final latestCreated = drills.isEmpty
        ? null
        : DateTime.tryParse('${drills.first['createdAt']}');
    final now = store.nowProvider();
    final nextRec = latestCreated?.add(const Duration(days: 30));
    final isDue =
        latestCreated == null || now.difference(latestCreated).inDays >= 30;
    return <String, dynamic>{
      'drill': Map<String, dynamic>.from(drill),
      'totalMembers': memberReceipts.length,
      'deliveredCount': memberReceipts
          .where((m) => m['delivered'] == true)
          .length,
      'participatedCount': memberReceipts
          .where((m) => m['participated'] == true)
          .length,
      'notReceivedCount': notReceived.length,
      'notReceivedMembers': notReceived,
      'members': memberReceipts,
      'cadence': <String, dynamic>{
        'lastDrillAt': latestCreated?.toIso8601String(),
        'nextRecommendedAt': nextRec?.toIso8601String(),
        'isDue': isDue,
      },
    };
  }

  @override
  Future<Map<String, dynamic>> get(String path) async {
    recordedCalls.add((method: 'GET', path: path, body: null));
    _checkOnline();
    final uri = Uri.parse('http://localhost$path');
    final segs = uri.pathSegments;
    if (_isRemoved(segs)) _removed('GET', path);
    if (path == '/api/dead-man-switches/active') {
      final active = store.deadManSwitches.values
          .where((t) => t['userId'] == actingUid && t['status'] == 'armed')
          .firstOrNull;
      return <String, dynamic>{
        'timer': active == null ? null : Map<String, dynamic>.from(active),
        'serverNow': store.nowProvider().toIso8601String(),
      };
    }
    if (segs.length == 4 &&
        segs[0] == 'api' &&
        segs[1] == 'dead-man-switches' &&
        segs[3] == 'status') {
      final timerId = segs[2];
      final timer = store.deadManSwitches[timerId];
      if (timer == null) {
        throw const NotFoundException(404, 'Dead man switch timer not found');
      }
      if (timer['userId'] != actingUid) {
        throw const BackendApiException(403, 'Forbidden', code: 'FORBIDDEN');
      }
      final rawStatus = (timer['status'] ?? '').toString();
      final triggeredSosId = (timer['triggeredSosId'] ?? '').toString().trim();
      var isDuressCamouflage = false;
      if (rawStatus == 'triggered') {
        if (triggeredSosId.startsWith('sos_duress_')) {
          isDuressCamouflage = true;
        } else if (triggeredSosId.isNotEmpty) {
          final linked = store.sosEvents[triggeredSosId];
          if (linked?['triggerSource'] == 'duress_pin') {
            isDuressCamouflage = true;
          }
        }
      }
      final publicStatus = isDuressCamouflage ? 'cancelled' : rawStatus;
      return <String, dynamic>{
        'timer': <String, dynamic>{
          'id': timer['id'],
          'status': publicStatus,
          'durationSec': timer['durationSec'],
          'gracePeriodSec': timer['gracePeriodSec'],
          'expiresAt': timer['expiresAt'],
          'lastHeartbeatAt': timer['lastHeartbeatAt'],
          'resolvedAt': timer['resolvedAt'],
          'updatedAt': timer['updatedAt'],
          if (publicStatus == 'triggered' && triggeredSosId.isNotEmpty)
            'triggeredSosId': triggeredSosId,
        },
        'serverNow': store.nowProvider().toUtc().toIso8601String(),
      };
    }
    if (segs.length >= 2 && segs[0] == 'api' && segs[1] == 'families') {
      if (segs.length == 3 && segs[2] == 'me') {
        return {
          'families': store.families.values
              .where(
                (f) => (f['members'] as List<Map<String, dynamic>>).any(
                  (m) => m['uid'] == actingUid,
                ),
              )
              .map(_familyJson)
              .toList(),
        };
      }
      if (segs.length >= 3) {
        final f = _requireFamily(segs[2]);
        if (segs.length == 3) return {'family': _familyJson(f)};
        if (segs.length == 4 && segs[3] == 'alerts') {
          final isParent = _isParent(f);
          final list = (store.familyAlerts[segs[2]] ?? const [])
              .where(
                (a) =>
                    isParent ||
                    (a['type'] != 'pickup_request' &&
                        a['type'] != 'gps_disabled'),
              )
              .map((a) => Map<String, dynamic>.from(a))
              .toList();
          return {'alerts': list};
        }
        if (segs.length == 4 && segs[3] == 'tasks') {
          final me = (f['members'] as List<Map<String, dynamic>>)
              .where((m) => m['uid'] == actingUid)
              .firstOrNull;
          var tasks = store.familyTasks[segs[2]] ?? const [];
          if (me?['role'] == 'child' || me?['role'] == 'elder') {
            tasks = tasks.where((t) => t['assigneeUid'] == actingUid).toList();
          }
          return {
            'tasks': tasks.map((t) => Map<String, dynamic>.from(t)).toList(),
          };
        }
        if (segs.length == 5 &&
            segs[3] == 'elder-checkin' &&
            segs[4] == 'today') {
          final now = store.nowProvider().toUtc();
          final today =
              '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
          final list = (store.elderCheckinsByFamily[segs[2]] ?? const [])
              .where((c) => c['checkinDate'] == today)
              .map((c) => Map<String, dynamic>.from(c))
              .toList();
          return <String, dynamic>{
            'familyId': segs[2],
            'date': today,
            'checkins': list,
          };
        }
        if (segs.length == 4 && segs[3] == 'chat') {
          return {'chat': _ensureFamilyChat(f)};
        }
        if (segs.length == 4 && segs[3] == 'drills') {
          final drills = store.sosDrillsByFamily[segs[2]] ?? const [];
          final latest = drills.isEmpty ? null : drills.first;
          final latestReport = latest == null
              ? null
              : _buildDrillReport(f, latest);
          final latestCreated = latest == null
              ? null
              : DateTime.tryParse('${latest['createdAt']}');
          final now = store.nowProvider();
          final isDue =
              latestCreated == null ||
              now.difference(latestCreated).inDays >= 30;
          return <String, dynamic>{
            'familyId': segs[2],
            'drills': drills.map((d) => Map<String, dynamic>.from(d)).toList(),
            'latestReport': latestReport,
            'cadence': <String, dynamic>{
              'lastDrillAt': latestCreated?.toIso8601String(),
              'nextRecommendedAt': latestCreated
                  ?.add(const Duration(days: 30))
                  .toIso8601String(),
              'isDue': isDue,
            },
          };
        }
        if (segs.length == 6 && segs[3] == 'drills' && segs[5] == 'report') {
          final drills = store.sosDrillsByFamily[segs[2]] ?? const [];
          final drill = drills
              .where((d) => d['drillId'] == segs[4])
              .firstOrNull;
          if (drill == null) {
            throw const NotFoundException(404, 'Drill not found');
          }
          return _buildDrillReport(f, drill);
        }
        if (segs.length == 4 && segs[3] == 'disaster') {
          final session = store.disasterSessionsByFamily[segs[2]];
          final checkins =
              (store.disasterCheckinsByFamily[segs[2]]?.values ?? const [])
                  .map((c) => Map<String, dynamic>.from(c))
                  .toList();
          return <String, dynamic>{
            'familyId': segs[2],
            'activeSession': session == null
                ? null
                : Map<String, dynamic>.from(session),
            'checkins': checkins,
            'members': (f['members'] as List<Map<String, dynamic>>)
                .map(_memberJson)
                .toList(),
          };
        }
        if (segs.length == 4 && segs[3] == 'protection-health') {
          final members = (f['members'] as List<Map<String, dynamic>>).map((m) {
            final uid = m['uid'].toString();
            final user = store.users[uid] ?? const <String, dynamic>{};
            final saved = store.protectionHealthByUid[uid];
            return <String, dynamic>{
              'uid': uid,
              'displayName':
                  user['displayName'] ?? m['displayName'] ?? 'Thành viên',
              'familyRole': m['role'],
              'status': saved?['status'] ?? 'healthy',
              'issues': saved?['issues'] ?? const <String>[],
              'oemManufacturer': saved?['oemManufacturer'] ?? '',
              'batteryOptExempt': saved?['batteryOptExempt'] ?? true,
              'gpsEnabled': saved?['gpsEnabled'] ?? true,
              'backgroundLocationGranted':
                  saved?['backgroundLocationGranted'] ?? true,
              'notificationsEnabled': saved?['notificationsEnabled'] ?? true,
              'backgroundServiceRunning':
                  saved?['backgroundServiceRunning'] ?? true,
              'checkedAt': saved?['checkedAt'],
            };
          }).toList();
          return <String, dynamic>{'familyId': segs[2], 'members': members};
        }
        if (segs.length == 5 && segs[3] == 'chat' && segs[4] == 'messages') {
          final chatId = 'chat_${segs[2]}';
          return {
            'messages': (store.messages[chatId]?.values ?? const [])
                .map((m) => Map<String, dynamic>.from(m))
                .toList(),
          };
        }
      }
    }
    if (path == '/api/geofences/zones') {
      return {
        'zones': store.safeZones.values
            .map((z) => Map<String, dynamic>.from(z))
            .toList(),
      };
    }
    if (path == '/api/users/me/ghost') {
      return {
        'ghost':
            store.ghostByUid[actingUid] ??
            {'isGhost': false, 'ghostUntil': null},
      };
    }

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

    if (segs.length >= 2 && segs[0] == 'api' && segs[1] == 'locations') {
      // Register /api/locations/me/access-logs BEFORE /api/locations/:uid
      if (segs.length == 4 && segs[2] == 'me' && segs[3] == 'access-logs') {
        final limit =
            int.tryParse(uri.queryParameters['limit'] ?? '50')?.clamp(1, 200) ??
            50;
        final logs = store.locationAccessLogs
            .where((l) => l['subjectUid'] == actingUid)
            .take(limit)
            .map((l) => Map<String, dynamic>.from(l))
            .toList();
        return <String, dynamic>{'logs': logs};
      }
      if (segs.length == 3) {
        final targetUid = segs[2];
        final loc = store.locations[targetUid];
        if (loc == null) {
          throw const NotFoundException(404, 'Location not found');
        }
        if (targetUid != actingUid) {
          store.recordLocationAccessLog(
            viewerUid: actingUid,
            subjectUid: targetUid,
            accessType: 'map_view',
          );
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
        if (evt['status'] == 'active' && evt['senderUid'] != actingUid) {
          store.recordLocationAccessLog(
            viewerUid: actingUid,
            subjectUid: evt['senderUid'].toString(),
            accessType: 'sos_view',
          );
        }
        return <String, dynamic>{
          'event': Map<String, dynamic>.from(evt),
          'responders': store.sosResponders[segs[2]] ?? const [],
        };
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
              (c) => !const <String>[
                'ended',
                'rejected',
                'busy',
              ].contains(c['status']),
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

    if (segs.length >= 3 && segs[0] == 'api' && segs[1] == 'trust-circle') {
      if (segs.length == 3 && segs[2] == 'contacts') {
        Map<String, dynamic> hydrateContact(Map<String, dynamic> c) {
          final owner = store.users[c['ownerUid']];
          final trusted = store.users[c['trustedUid']];
          return <String, dynamic>{
            ...c,
            if (owner?['publicKey'] != null)
              'ownerPublicKey': owner!['publicKey'],
            if (owner?['displayName'] != null)
              'ownerName': owner!['displayName'],
            if (trusted?['publicKey'] != null)
              'trustedPublicKey': trusted!['publicKey'],
          };
        }

        final owned = store.trustCircleContacts.values
            .where(
              (c) => c['ownerUid'] == actingUid && c['status'] != 'revoked',
            )
            .map(hydrateContact)
            .toList();
        final incoming = store.trustCircleContacts.values
            .where(
              (c) => c['trustedUid'] == actingUid && c['status'] != 'revoked',
            )
            .map(hydrateContact)
            .toList();
        return <String, dynamic>{'owned': owned, 'incoming': incoming};
      }
      if (segs.length == 3 && segs[2] == 'sos-feed') {
        final now = store.nowProvider();
        final grants = <Map<String, dynamic>>[];
        for (final g in store.trustCircleGrants.values) {
          if (g['trustedUid'] != actingUid) continue;
          final sos = store.sosEvents[g['sosId']];
          final exp = DateTime.tryParse('${g['expiresAt']}');
          if (g['status'] == 'active' && exp != null && !exp.isAfter(now)) {
            g['status'] = 'expired';
          }
          if (sos == null || sos['status'] != 'active') {
            if (g['status'] == 'active') g['status'] = 'revoked';
          }
          if (g['status'] == 'active') {
            final ownerPub = store.users[g['ownerUid']]?['publicKey'];
            grants.add(<String, dynamic>{
              ...g,
              if (ownerPub != null) 'ownerPublicKey': ownerPub,
              'encryptedLocation': sos!['encryptedLocation'],
              'encryptedEvent': sos['encryptedEvent'],
            });
          }
        }
        return <String, dynamic>{'grants': grants};
      }
      if (segs.length == 4 && segs[2] == 'sos-feed') {
        final sosId = segs[3];
        final g = store.trustCircleGrants.values
            .where((e) => e['sosId'] == sosId && e['trustedUid'] == actingUid)
            .firstOrNull;
        if (g == null) {
          throw const NotFoundException(404, 'Trust grant not found');
        }
        final now = store.nowProvider();
        final exp = DateTime.tryParse('${g['expiresAt']}');
        final sos = store.sosEvents[sosId];
        if (g['status'] == 'active' && exp != null && !exp.isAfter(now)) {
          g['status'] = 'expired';
        }
        if (g['status'] != 'active' ||
            sos == null ||
            sos['status'] != 'active') {
          throw const BackendApiException(
            403,
            'Trust Circle SOS grant expired or revoked',
            code: 'TRUST_GRANT_EXPIRED',
          );
        }
        final ownerPub = store.users[g['ownerUid']]?['publicKey'];
        return <String, dynamic>{
          'grant': <String, dynamic>{
            ...g,
            if (ownerPub != null) 'ownerPublicKey': ownerPub,
            'encryptedLocation': sos['encryptedLocation'],
            'encryptedEvent': sos['encryptedEvent'],
          },
          'sosEvent': Map<String, dynamic>.from(sos),
        };
      }
    }

    throw NotFoundException(404, 'Unknown GET route: $path');
  }

  Map<String, dynamic> _postChatMessage(
    String chatId,
    Map<String, dynamic> data,
  ) {
    if (data['plaintext'] != null) {
      throw const BackendApiException(
        400,
        'Plaintext forbidden',
        code: 'ZERO_KNOWLEDGE_VIOLATION',
      );
    }
    final msgId = (data['id'] ?? 'msg_${DateTime.now().microsecondsSinceEpoch}')
        .toString();
    final record = <String, dynamic>{
      ...data,
      'id': msgId,
      'chatId': chatId,
      'createdAt': data['createdAt'] ?? DateTime.now().toIso8601String(),
    };
    store.messages.putIfAbsent(
      chatId,
      () => <String, Map<String, dynamic>>{},
    )[msgId] = record;
    store.realtime.emit('chat:message', record);
    return <String, dynamic>{'message': Map<String, dynamic>.from(record)};
  }

  @override
  Future<Map<String, dynamic>> post(
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    final data = Map<String, dynamic>.from(body ?? const <String, dynamic>{});
    recordedCalls.add((method: 'POST', path: path, body: data));
    _checkOnline();
    final uri = Uri.parse('http://localhost$path');
    final segs = uri.pathSegments;
    if (_isRemoved(segs)) _removed('POST', path);
    if (path == '/api/users/me/members') _removed('POST', path);

    if (segs.length >= 2 &&
        segs[0] == 'api' &&
        segs[1] == 'dead-man-switches') {
      _rejectPlaintextDmsKeys(data);
      if (segs.length == 2) {
        final durationSec = (data['durationSec'] as num?)?.round() ?? 900;
        if (durationSec < 60 || durationSec > 86400) {
          throw const BackendApiException(
            400,
            'durationSec must be between 60 and 86400',
            code: 'INVALID_DURATION',
          );
        }
        final existingArmed = store.deadManSwitches.values
            .where((t) => t['userId'] == actingUid && t['status'] == 'armed')
            .firstOrNull;
        if (existingArmed != null) {
          throw const ConflictException(
            409,
            'User already has an armed dead man switch',
            code: 'ACTIVE_TIMER_EXISTS',
          );
        }
        final id = (data['id'] ?? 'dms_${++store._dmsSeq}').toString();
        final now = store.nowProvider();
        final record = <String, dynamic>{
          'id': id,
          'familyId': store.familyOf(actingUid)?['id'] ?? data['familyId'],
          'userId': actingUid,
          'status': 'armed',
          'durationSec': durationSec,
          'gracePeriodSec': (data['gracePeriodSec'] as num?)?.round() ?? 60,
          'expiresAt': now
              .add(Duration(seconds: durationSec))
              .toIso8601String(),
          'encryptedLocation': data['encryptedLocation'],
          'encryptedNote': data['encryptedNote'],
          'recipientKeys': Map<String, dynamic>.from(
            (data['recipientKeys'] as Map?) ?? const <String, dynamic>{},
          ),
          if (data['trustCircleKeys'] is Map)
            'trustCircleKeys': Map<String, dynamic>.from(
              data['trustCircleKeys'] as Map,
            ),
          'lastHeartbeatAt': null,
          'triggeredSosId': null,
          'createdAt': now.toIso8601String(),
          'updatedAt': now.toIso8601String(),
        };
        store.deadManSwitches[id] = record;
        return <String, dynamic>{
          'timer': Map<String, dynamic>.from(record),
          'serverNow': now.toUtc().toIso8601String(),
        };
      }
      if (segs.length == 4) {
        final timerId = segs[2];
        final action = segs[3];
        final timer = store.deadManSwitches[timerId];
        if (timer == null) {
          throw const NotFoundException(404, 'Dead man switch timer not found');
        }
        if (timer['userId'] != actingUid) {
          throw const BackendApiException(403, 'Forbidden', code: 'FORBIDDEN');
        }
        if (action == 'duress-fake-cancel') {
          if (timer['status'] == 'armed') {
            store.triggerDeadManSwitchAtomically(
              timerId,
              triggerSource: 'duress_pin',
              overrideEncryptedLocation: data['encryptedLocation']?.toString(),
              overrideEncryptedNote: data['encryptedNote']?.toString(),
              overrideEncryptedEvent: data['encryptedEvent']?.toString(),
              overrideRecipientKeys: data['recipientKeys'] is Map
                  ? Map<String, dynamic>.from(data['recipientKeys'] as Map)
                  : null,
            );
          }
          return <String, dynamic>{'ok': true, 'status': 'cancelled'};
        }
        if (timer['status'] != 'armed') {
          throw const ConflictException(
            409,
            'Timer is no longer armed',
            code: 'TIMER_NOT_ARMED',
          );
        }
        final nowIso = store.nowProvider().toIso8601String();
        if (action == 'extend') {
          final addSeconds = (data['addSeconds'] as num?)?.round() ?? 900;
          final currentExp =
              DateTime.tryParse('${timer['expiresAt']}') ?? store.nowProvider();
          timer['durationSec'] =
              ((timer['durationSec'] as num?)?.toInt() ?? 900) + addSeconds;
          timer['expiresAt'] = currentExp
              .add(Duration(seconds: addSeconds))
              .toIso8601String();
          timer['updatedAt'] = nowIso;
          return <String, dynamic>{
            'timer': Map<String, dynamic>.from(timer),
            'serverNow': store.nowProvider().toUtc().toIso8601String(),
          };
        }
        if (action == 'checkin') {
          timer['status'] = 'checked_in';
          timer['resolvedAt'] = nowIso;
          timer['updatedAt'] = nowIso;
          return <String, dynamic>{
            'ok': true,
            'timer': Map<String, dynamic>.from(timer),
          };
        }
        if (action == 'cancel') {
          timer['status'] = 'cancelled';
          timer['resolvedAt'] = nowIso;
          timer['updatedAt'] = nowIso;
          return <String, dynamic>{
            'ok': true,
            'status': 'cancelled',
            'timer': Map<String, dynamic>.from(timer),
          };
        }
      }
    }

    // --- Gia đình V2 ---
    if (path == '/api/families') {
      final id = 'fam_${++store._familySeq}';
      final user = store.users[actingUid] ?? const <String, dynamic>{};
      final family = <String, dynamic>{
        'id': id,
        'name': data['name'] ?? 'Gia đình của bạn',
        'description': data['description'],
        'createdBy': actingUid,
        'members': <Map<String, dynamic>>[
          {
            'uid': actingUid,
            'displayName': user['displayName'] ?? 'Phụ huynh',
            'email': user['email'] ?? actingEmail,
            'role': 'parent',
            'dbRole': 'head',
            'relation': data['relation'] ?? 'Bố',
            'signalThresholdMinutes': 30,
            'joinedAt': DateTime.now().toIso8601String(),
          },
        ],
      };
      store.families[id] = family;
      store.syncCircleFromFamily(family);
      return {'family': _familyJson(family)};
    }
    if (path == '/api/families/join') {
      final code = (data['code'] ?? '').toString();
      final invite = store.familyInviteCodes[code];
      if (invite == null) {
        throw const NotFoundException(
          404,
          'Invite not found',
          code: 'INVITE_NOT_FOUND',
        );
      }
      if (invite['usedByUid'] != null) {
        throw const ConflictException(409, 'Invite used', code: 'INVITE_USED');
      }
      final expires = DateTime.tryParse('${invite['expiresAt']}');
      if (expires == null || DateTime.now().isAfter(expires)) {
        throw const BackendApiException(
          400,
          'Invite expired',
          code: 'INVITE_EXPIRED',
        );
      }
      final family = store.families[invite['familyId']]!;
      final members = family['members'] as List<Map<String, dynamic>>;
      if (members.any((m) => m['uid'] == actingUid)) {
        throw const ConflictException(
          409,
          'Already member',
          code: 'ALREADY_MEMBER',
        );
      }
      final user = store.users[actingUid] ?? const <String, dynamic>{};
      members.add({
        'uid': actingUid,
        'displayName': user['displayName'] ?? 'Người thân',
        'email': user['email'] ?? actingEmail,
        'role': invite['role'],
        'dbRole': invite['role'],
        'relation': invite['relation'],
        'signalThresholdMinutes': 30,
        'joinedAt': DateTime.now().toIso8601String(),
      });
      invite['usedByUid'] = actingUid;
      invite['status'] = 'used';
      invite['usedAt'] = DateTime.now().toIso8601String();
      store.syncCircleFromFamily(family);
      store.realtime.emit('family:updated', {'familyId': family['id']});
      return {'family': _familyJson(family)};
    }
    if (segs.length >= 4 && segs[0] == 'api' && segs[1] == 'families') {
      final familyId = segs[2];
      final family = _requireFamily(familyId);
      final members = family['members'] as List<Map<String, dynamic>>;
      if (segs.length == 5 && segs[3] == 'disaster') {
        final action = segs[4];
        if (action == 'activate') {
          _requireParent(family);
          _rejectPlaintextDmsKeys(data);
          final nowIso = store.nowProvider().toIso8601String();
          final session = <String, dynamic>{
            'id':
                'dis_${familyId}_${store.nowProvider().millisecondsSinceEpoch}',
            'familyId': familyId,
            'createdByUid': actingUid,
            'title': (data['title'] ?? 'Cảnh báo thiên tai').toString(),
            'disasterType': (data['disasterType'] ?? 'storm').toString(),
            'meetingPointName': (data['meetingPointName'] ?? 'Điểm hẹn an toàn')
                .toString(),
            if (data['encryptedMeetingPoint'] != null)
              'encryptedMeetingPoint': data['encryptedMeetingPoint'],
            'recipientKeys': data['recipientKeys'] ?? const <String, dynamic>{},
            'status': 'active',
            'createdAt': nowIso,
          };
          store.disasterSessionsByFamily[familyId] = session;
          store.disasterCheckinsByFamily[familyId] =
              <String, Map<String, dynamic>>{};
          _addAlert(
            familyId,
            'disaster_activated',
            session['title'].toString(),
            'Điểm hẹn: ${session['meetingPointName']}',
          );
          return <String, dynamic>{
            'session': Map<String, dynamic>.from(session),
          };
        }
        if (action == 'resolve') {
          _requireParent(family);
          final existing = store.disasterSessionsByFamily[familyId];
          if (existing != null) {
            existing['status'] = 'resolved';
            existing['resolvedAt'] = store.nowProvider().toIso8601String();
          }
          store.disasterSessionsByFamily.remove(familyId);
          _addAlert(
            familyId,
            'disaster_resolved',
            'Đã kết thúc chế độ thiên tai',
            'Gia đình đã an toàn',
          );
          return <String, dynamic>{'ok': true};
        }
        if (action == 'checkin') {
          _rejectPlaintextDmsKeys(data);
          final active = store.disasterSessionsByFamily[familyId];
          if (active == null || active['status'] != 'active') {
            throw const NotFoundException(404, 'No active disaster session');
          }
          final status = (data['status'] ?? 'safe').toString();
          final user = store.users[actingUid] ?? const <String, dynamic>{};
          final checkin = <String, dynamic>{
            'id': 'chk_${actingUid}_${active['id']}',
            'sessionId': active['id'],
            'userUid': actingUid,
            'displayName': user['displayName'] ?? 'Thành viên',
            'status': status,
            if (data['encryptedLocation'] != null)
              'encryptedLocation': data['encryptedLocation'],
            'recipientKeys': data['recipientKeys'] ?? const <String, dynamic>{},
            if (data['note'] != null) 'note': data['note'],
            'updatedAt': store.nowProvider().toIso8601String(),
          };
          store.disasterCheckinsByFamily.putIfAbsent(
            familyId,
            () => <String, Map<String, dynamic>>{},
          )[actingUid] = checkin;
          _addAlert(
            familyId,
            status == 'need_help' ? 'disaster_need_help' : 'disaster_safe',
            status == 'need_help'
                ? 'Thành viên CẦN GIÚP!'
                : 'Thành viên báo Tôi ổn',
            (data['note'] ?? '').toString(),
            childUid: actingUid,
          );
          return <String, dynamic>{
            'checkin': Map<String, dynamic>.from(checkin),
          };
        }
      }
      if (segs.length == 4 && segs[3] == 'pickup-ping') {
        _rejectPlaintextDmsKeys({
          for (final k in data.keys)
            if (k == 'note' ||
                k == 'lat' ||
                k == 'lng' ||
                k == 'latitude' ||
                k == 'longitude' ||
                k == 'plaintext' ||
                k == 'notePlaintext')
              k: data[k],
        });
        final encLoc = (data['encryptedLocation'] ?? '').toString().trim();
        if (encLoc.isEmpty) {
          throw const BackendApiException(
            400,
            'encryptedLocation is required',
            code: 'BAD_REQUEST',
          );
        }
        final callerLabel = (data['callerLabel'] ?? 'Mẹ').toString().trim();
        final alert = _addAlert(
          familyId,
          'pickup_request',
          'Con cần đón kín đáo',
          'Gửi qua nút Đón con với ($callerLabel)',
          childUid: actingUid,
        );
        alert['notifyScope'] = 'parents_only';
        alert['metadata'] = <String, dynamic>{
          'callerLabel': callerLabel,
          'encryptedLocation': encLoc,
          if (data['encryptedNote'] != null)
            'encryptedNote': data['encryptedNote'],
          if (data['recipientKeys'] != null)
            'recipientKeys': data['recipientKeys'],
        };
        return <String, dynamic>{'ok': true, 'alert': alert};
      }
      if (segs.length == 4 && segs[3] == 'invite-codes') {
        _requireParent(family);
        String code;
        do {
          code = (100000 + Random.secure().nextInt(900000)).toString();
        } while (store.familyInviteCodes.containsKey(code));
        final expiresAt = DateTime.now().add(const Duration(minutes: 10));
        store.familyInviteCodes[code] = {
          'code': code,
          'familyId': familyId,
          'uid': actingUid,
          'role': data['role'] ?? 'child',
          'relation': data['relation'],
          'status': 'active',
          'createdAt': DateTime.now().toIso8601String(),
          'expiresAt': expiresAt.toIso8601String(),
          'usedByUid': null,
        };
        return {
          'code': code,
          'expiresAt': expiresAt.toIso8601String(),
          'role': data['role'] ?? 'child',
          'relation': data['relation'],
          'familyId': familyId,
        };
      }
      if (segs.length == 4 && segs[3] == 'members') {
        _requireParent(family);
        final uid = (data['uid'] ?? '').toString();
        if (!members.any((m) => m['uid'] == uid)) {
          final user = store.users[uid] ?? const <String, dynamic>{};
          members.add({
            'uid': uid,
            'displayName': user['displayName'] ?? 'Người thân',
            'email': user['email'],
            'role': data['role'] ?? 'child',
            'dbRole': data['role'] ?? 'child',
            'relation': data['relation'],
            'signalThresholdMinutes': 30,
            'joinedAt': DateTime.now().toIso8601String(),
          });
          store.syncCircleFromFamily(family);
        }
        return {'family': _familyJson(family)};
      }
      if (segs.length == 6 && segs[3] == 'alerts' && segs[5] == 'read') {
        final alerts = store.familyAlerts[familyId] ?? const [];
        for (final a in alerts) {
          if (a['id'] == segs[4]) {
            final readBy = List<String>.from(a['readBy'] as List? ?? const []);
            if (!readBy.contains(actingUid)) readBy.add(actingUid);
            a['readBy'] = readBy;
            return {'alert': Map<String, dynamic>.from(a)};
          }
        }
        throw const NotFoundException(404, 'Alert not found');
      }
      if (segs.length == 4 && segs[3] == 'drills') {
        _requireParent(family);
        final now = store.nowProvider();
        final drillId = 'drill_${++store._drillSeq}';
        final initiator = members
            .where((m) => m['uid'] == actingUid)
            .firstOrNull;
        final drill = <String, dynamic>{
          'drillId': drillId,
          'familyId': familyId,
          'initiatedByUid': actingUid,
          'initiatedByName': initiator?['displayName'] ?? 'Phụ huynh',
          'isDrill': true,
          'title':
              (data['title'] ??
                      '[DIỄN TẬP AN TOÀN] Kiểm tra phản ứng SOS hằng tháng')
                  .toString(),
          'createdAt': now.toIso8601String(),
        };
        store.sosDrillsByFamily
            .putIfAbsent(familyId, () => [])
            .insert(0, drill);
        final receipts = store.sosDrillReceiptsByDrill.putIfAbsent(
          drillId,
          () => <String, Map<String, dynamic>>{},
        );
        for (final m in members) {
          final uid = m['uid'].toString();
          receipts[uid] = <String, dynamic>{
            'uid': uid,
            'delivered': uid == actingUid,
            'deliveredAt': uid == actingUid ? now.toIso8601String() : null,
            'participated': false,
            'participatedAt': null,
            'healthSnapshot': null,
            'deviceLabel': null,
          };
        }
        _addAlert(
          familyId,
          'sos_drill',
          '[DIỄN TẬP AN TOÀN] Diễn tập SOS hằng tháng',
          'Đây là buổi diễn tập kiểm tra thiết bị, KHÔNG phải SOS thật.',
          childUid: actingUid,
        );
        store.realtime.emit('family:drill', <String, dynamic>{
          'familyId': familyId,
          'drill': Map<String, dynamic>.from(drill),
        });
        final report = _buildDrillReport(family, drill);
        return <String, dynamic>{
          'ok': true,
          'drill': Map<String, dynamic>.from(drill),
          'report': report,
        };
      }
      if (segs.length == 6 && segs[3] == 'drills' && segs[5] == 'ack') {
        final drillId = segs[4];
        final drills = store.sosDrillsByFamily[familyId] ?? const [];
        final drill = drills.where((d) => d['drillId'] == drillId).firstOrNull;
        if (drill == null) {
          throw const NotFoundException(404, 'Drill not found');
        }
        final receipts = store.sosDrillReceiptsByDrill.putIfAbsent(
          drillId,
          () => <String, Map<String, dynamic>>{},
        );
        final nowIso = store.nowProvider().toIso8601String();
        final r = receipts.putIfAbsent(
          actingUid,
          () => <String, dynamic>{
            'uid': actingUid,
            'delivered': false,
            'deliveredAt': null,
            'participated': false,
            'participatedAt': null,
            'healthSnapshot': null,
            'deviceLabel': null,
          },
        );
        final ackType = (data['ackType'] ?? 'delivered').toString();
        r['delivered'] = true;
        r['deliveredAt'] ??= nowIso;
        if (ackType == 'participated') {
          r['participated'] = true;
          r['participatedAt'] ??= nowIso;
          if (data['healthSnapshot'] is Map) {
            r['healthSnapshot'] = Map<String, dynamic>.from(
              data['healthSnapshot'] as Map,
            );
          }
        }
        if (data['deviceLabel'] != null) {
          r['deviceLabel'] = data['deviceLabel'];
        }
        return <String, dynamic>{
          'ok': true,
          'receipt': Map<String, dynamic>.from(r),
          'report': _buildDrillReport(family, drill),
        };
      }
      if (segs.length == 4 && segs[3] == 'elder-checkin') {
        final now = store.nowProvider().toUtc();
        final today =
            '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
        final list = store.elderCheckinsByFamily.putIfAbsent(
          familyId,
          () => <Map<String, dynamic>>[],
        );
        final existing = list
            .where(
              (c) => c['elderUid'] == actingUid && c['checkinDate'] == today,
            )
            .firstOrNull;
        if (existing != null) {
          return <String, dynamic>{
            'ok': true,
            'alreadyCheckedIn': true,
            'checkin': Map<String, dynamic>.from(existing),
          };
        }
        final checkin = <String, dynamic>{
          'checkinId': 'checkin_${++store._checkinSeq}',
          'familyId': familyId,
          'elderUid': actingUid,
          'checkinDate': today,
          'checkedInAt': now.toIso8601String(),
          if (data['note'] != null) 'note': data['note'],
        };
        list.insert(0, checkin);
        final me = members.where((m) => m['uid'] == actingUid).firstOrNull;
        _addAlert(
          familyId,
          'elder_morning_checkin',
          'Ông/Bà đã check-in buổi sáng',
          '${me?['displayName'] ?? 'Ông/Bà'} báo an toàn buổi sáng',
          childUid: actingUid,
        );
        return <String, dynamic>{
          'ok': true,
          'alreadyCheckedIn': false,
          'checkin': Map<String, dynamic>.from(checkin),
        };
      }
      if (segs.length == 4 && segs[3] == 'medication-reminders') {
        _requireParent(family);
        final targetUid = (data['targetUid'] ?? '').toString().trim();
        final assignee = members
            .where((m) => m['uid'] == targetUid)
            .firstOrNull;
        if (assignee == null) {
          throw const BackendApiException(
            400,
            'Target member not found in family',
            code: 'INVALID_ASSIGNEE',
          );
        }
        final medName = (data['medicationName'] ?? '').toString().trim();
        if (medName.isEmpty) {
          throw const BackendApiException(
            400,
            'medicationName is required',
            code: 'BAD_REQUEST',
          );
        }
        final dosage = (data['dosage'] ?? '').toString().trim();
        final timeOfDay = (data['timeOfDay'] ?? '').toString().trim();
        final title = dosage.isNotEmpty ? '$medName ($dosage)' : medName;
        final id = 'task_${++store._taskSeq}';
        final now = store.nowProvider();
        final task = <String, dynamic>{
          'id': id,
          'occurrenceId': id,
          'taskId': id,
          'familyId': familyId,
          'createdBy': actingUid,
          'assigneeUid': targetUid,
          'title': title,
          'description': timeOfDay.isNotEmpty ? 'Giờ uống: $timeOfDay' : null,
          'category': 'medicine',
          'remindAt': data['dueAt'] ?? now.toIso8601String(),
          'dueAt': data['dueAt'] ?? now.toIso8601String(),
          'repeat': 'daily',
          'status': 'pending',
          'doneAt': null,
          'confirmedAt': null,
          'confirmedBy': null,
          'createdAt': now.toIso8601String(),
        };
        store.familyTasks.putIfAbsent(familyId, () => []).insert(0, task);
        store.realtime.emit('family:task', {'task': task});
        return <String, dynamic>{
          'ok': true,
          'task': Map<String, dynamic>.from(task),
        };
      }
      if (segs.length == 4 && segs[3] == 'tasks') {
        _requireParent(family);
        final assignee = members
            .where((m) => m['uid'] == data['assigneeUid'])
            .firstOrNull;
        if (assignee == null ||
            (assignee['role'] != 'child' && assignee['role'] != 'elder')) {
          throw const BackendApiException(
            400,
            'Assignee must be a child or elder in family',
            code: 'INVALID_ASSIGNEE',
          );
        }
        final id = 'task_${++store._taskSeq}';
        final task = <String, dynamic>{
          'id': id,
          'occurrenceId': id,
          'taskId': id,
          'familyId': familyId,
          'createdBy': actingUid,
          'assigneeUid': data['assigneeUid'],
          'title': data['title'],
          'description': data['description'],
          'category': data['category'] ?? 'chore',
          'remindAt': data['remindAt'],
          'dueAt': data['dueAt'],
          'repeat': data['repeat'] ?? 'none',
          'status': 'pending',
          'doneAt': null,
          'confirmedAt': null,
          'confirmedBy': null,
          'createdAt': DateTime.now().toIso8601String(),
        };
        store.familyTasks.putIfAbsent(familyId, () => []).insert(0, task);
        store.realtime.emit('family:task', {'task': task});
        return {'task': Map<String, dynamic>.from(task)};
      }
      if (segs.length == 6 && segs[3] == 'tasks') {
        final tasks = store.familyTasks[familyId] ?? const [];
        final task = tasks.where((t) => t['id'] == segs[4]).firstOrNull;
        if (task == null) throw const NotFoundException(404, 'Task not found');
        if (segs[5] == 'done') {
          if (task['assigneeUid'] != actingUid) {
            throw const BackendApiException(403, 'Assignee only');
          }
          task['status'] = 'done';
          task['doneAt'] = DateTime.now().toIso8601String();
          _addAlert(
            familyId,
            'task_done',
            'Con đã làm xong việc',
            '${task['title']}',
            childUid: actingUid,
          );
        } else if (segs[5] == 'confirm') {
          _requireParent(family);
          if (task['status'] != 'done') {
            throw const ConflictException(
              409,
              'Task not done',
              code: 'TASK_NOT_DONE',
            );
          }
          task['status'] = 'confirmed';
          task['confirmedAt'] = DateTime.now().toIso8601String();
          task['confirmedBy'] = actingUid;
        }
        store.realtime.emit('family:task', {'task': task});
        return {'task': Map<String, dynamic>.from(task)};
      }
      if (segs.length == 5 && segs[3] == 'chat' && segs[4] == 'messages') {
        return _postChatMessage('chat_$familyId', data);
      }
    }
    if (path == '/api/chats') {
      final familyId = data['familyId']?.toString();
      final peerUid = data['peerUid']?.toString();
      if (familyId != null && familyId.isNotEmpty) {
        return {'chat': _ensureFamilyChat(_requireFamily(familyId))};
      }
      if (peerUid != null && peerUid.isNotEmpty) {
        final mine = store.familyOf(actingUid);
        final theirs = store.familyOf(peerUid);
        if (mine != null && theirs != null && mine['id'] == theirs['id']) {
          return {'chat': _ensureFamilyChat(mine)};
        }
        if (mine != null || theirs != null) {
          throw const BackendApiException(
            403,
            'Not same family',
            code: 'NOT_SAME_FAMILY',
          );
        }
        final parts = [actingUid, peerUid]..sort();
        final chatId =
            'chat_${parts[0].replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_')}_${parts[1].replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_')}';
        final chat = <String, dynamic>{
          'chatId': chatId,
          'members': parts,
          'typing': null,
        };
        store.chats[chatId] = chat;
        return {'chat': Map<String, dynamic>.from(chat)};
      }
      throw const BackendApiException(400, 'familyId or peerUid required');
    }
    if (path == '/api/geofences/zones') {
      final family = store.familyOf(actingUid);
      if (family == null || !_isParent(family)) {
        throw const BackendApiException(
          403,
          'Only parents create safe zones',
          code: 'PARENT_ONLY',
        );
      }
      final zoneId =
          data['zoneId']?.toString() ?? 'zone_${store.safeZones.length + 1}';
      final zone = <String, dynamic>{...data, 'zoneId': zoneId};
      store.safeZones[zoneId] = zone;
      return {'zone': Map<String, dynamic>.from(zone)};
    }
    if (path == '/api/users/me/avatar') {
      final url = '/api/avatars/$actingUid?v=fake';
      store.avatarByUid[actingUid] = url;
      return {
        'avatar': {'photoUrl': url},
      };
    }
    if (segs.length == 4 && segs[1] == 'sos-events' && segs[3] == 'ack') {
      final evt = store.sosEvents[segs[2]];
      if (evt == null) throw const NotFoundException(404, 'SOS not found');
      if (evt['senderUid'] == actingUid) {
        throw const BackendApiException(400, 'Sender cannot ack own SOS');
      }
      final responders = store.sosResponders.putIfAbsent(segs[2], () => []);
      if (!responders.any((r) => r['responderUid'] == actingUid)) {
        responders.add({
          'responderUid': actingUid,
          'responderName': data['responderName'] ?? 'Người thân',
          'createdAt': DateTime.now().toIso8601String(),
        });
      }
      store.realtime.emit('sos:ack', {
        'sosId': segs[2],
        'responders': responders,
      });
      return {'responder': responders.last, 'responders': responders};
    }

    if (segs.length == 2 && segs[0] == 'api' && segs[1] == 'geofence-events') {
      final record = <String, dynamic>{
        ...data,
        'createdAt': DateTime.now().toIso8601String(),
      };
      store.geofenceEvents.insert(0, record);
      store.realtime.emit('geofence:event', record);
      final family = store.familyOf(actingUid);
      Map<String, dynamic>? alert;
      if (family != null) {
        final action = (data['action'] ?? '').toString();
        if (action.contains('exit')) {
          alert = _addAlert(
            family['id'].toString(),
            'safe_zone_exit',
            'Con đã ra khỏi vùng an toàn',
            '${data['senderName'] ?? 'Con'} rời ${data['fenceName'] ?? 'vùng an toàn'}',
          );
        } else if (action == 'enter') {
          alert = _addAlert(
            family['id'].toString(),
            'safe_zone_enter',
            'Con đã về vùng an toàn',
            '${data['senderName'] ?? 'Con'} vào ${data['fenceName'] ?? 'vùng an toàn'}',
          );
        }
      }
      return <String, dynamic>{
        'event': Map<String, dynamic>.from(record),
        if (alert != null) 'alert': alert,
      };
    }

    if (segs.length == 2 && segs[0] == 'api' && segs[1] == 'sos-events') {
      if (store.enforceFamilyForSos && store.familyOf(actingUid) == null) {
        throw const ConflictException(
          409,
          'Create or join a family before sending SOS',
          code: 'FAMILY_REQUIRED',
        );
      }
      const validTriggerSources = <String>{
        'manual',
        'duress_pin',
        'dead_man_switch',
        'shake',
        'power_button',
        'widget',
        'quick_tile',
        'wearable',
        'bluetooth_button',
        'fall_detection',
        'crash_detection',
      };
      final triggerSource = data['triggerSource']?.toString().trim();
      if (triggerSource != null &&
          triggerSource.isNotEmpty &&
          !validTriggerSources.contains(triggerSource)) {
        throw BackendApiException(
          400,
          'Invalid triggerSource: $triggerSource',
          code: 'INVALID_TRIGGER_SOURCE',
        );
      }
      final nonce = data['nonce']?.toString();
      if (nonce != null &&
          nonce.isNotEmpty &&
          store.sosEvents.values.any(
            (e) => e['senderUid'] == actingUid && e['nonce'] == nonce,
          )) {
        throw const ConflictException(
          409,
          'Duplicate SOS nonce',
          code: 'DUPLICATE_SOS_NONCE',
        );
      }
      final sosId = data['sosId'].toString();
      data['familyId'] ??= store.familyOf(actingUid)?['id'];
      final record = <String, dynamic>{
        ...data,
        'sosId': sosId,
        'senderUid': data['senderUid'] ?? actingUid,
        'createdAt': store.nowProvider().toIso8601String(),
      };
      store.sosEvents[sosId] = record;
      store.createTrustGrantsForSos(record, data['trustCircleKeys'] as Map?);
      store.realtime.emit('sos:updated', record);
      return <String, dynamic>{'event': Map<String, dynamic>.from(record)};
    }

    if (segs.length == 4 &&
        segs[0] == 'api' &&
        segs[1] == 'locations' &&
        segs[3] == 'access-log') {
      final subjectUid = segs[2];
      const validTypes = <String>{
        'map_view',
        'sos_view',
        'journey_view',
        'safe_zone_check',
      };
      final accessType = (data['accessType'] ?? 'map_view').toString().trim();
      if (!validTypes.contains(accessType)) {
        throw BackendApiException(
          400,
          'Invalid accessType: $accessType',
          code: 'INVALID_ACCESS_TYPE',
        );
      }
      if (subjectUid == actingUid) {
        return const <String, dynamic>{'ok': true, 'ignored': true};
      }
      final providedFamilyId = (data['familyId'] ?? '').toString().trim();
      if (providedFamilyId.isNotEmpty) {
        final fam = store.families[providedFamilyId];
        final members =
            (fam?['members'] as List<Map<String, dynamic>>?) ?? const [];
        final viewerInFam = members.any((m) => m['uid'] == actingUid);
        final subjectInFam = members.any((m) => m['uid'] == subjectUid);
        if (fam == null || !viewerInFam || !subjectInFam) {
          throw const BackendApiException(
            403,
            'Family mismatch for location access log',
            code: 'NOT_SAME_FAMILY',
          );
        }
      }
      final log = store.recordLocationAccessLog(
        viewerUid: actingUid,
        subjectUid: subjectUid,
        accessType: accessType,
      );
      return <String, dynamic>{'ok': true, 'log': log};
    }

    if (segs.length >= 3 && segs[0] == 'api' && segs[1] == 'trust-circle') {
      if (segs.length == 3 && segs[2] == 'contacts') {
        final rawEmail = data['trustedEmail']?.toString().trim().toLowerCase();
        var trustedUid = data['trustedUid']?.toString().trim() ?? '';
        Map<String, dynamic>? trustedUser = trustedUid.isNotEmpty
            ? store.users[trustedUid]
            : null;
        if (trustedUser == null && rawEmail != null && rawEmail.isNotEmpty) {
          trustedUser = store.users.values
              .where(
                (u) => u['email']?.toString().trim().toLowerCase() == rawEmail,
              )
              .firstOrNull;
          trustedUid = trustedUser?['uid']?.toString() ?? '';
        }
        if (trustedUid.isEmpty) {
          throw const NotFoundException(404, 'Trusted user not found');
        }
        if (trustedUid == actingUid) {
          throw const BackendApiException(
            400,
            'Cannot invite yourself',
            code: 'INVALID_TRUST_TARGET',
          );
        }
        final existing = store.trustCircleContacts.values
            .where(
              (c) =>
                  c['ownerUid'] == actingUid && c['trustedUid'] == trustedUid,
            )
            .firstOrNull;
        final ttl = ((data['defaultTtlMinutes'] as num?)?.toInt() ?? 120).clamp(
          5,
          1440,
        );
        final contactId =
            existing?['contactId']?.toString() ??
            'tcontact_${++store._trustContactSeq}';
        final nowIso = store.nowProvider().toIso8601String();
        final owner = store.users[actingUid];
        final record = <String, dynamic>{
          'contactId': contactId,
          'ownerUid': actingUid,
          'familyId': store.familyOf(actingUid)?['id'],
          'trustedUid': trustedUid,
          'contactName':
              (data['contactName'] ??
                      trustedUser?['displayName'] ??
                      'Người tin cậy')
                  .toString()
                  .trim(),
          'relationshipLabel': (data['relationshipLabel'] ?? 'Hàng xóm')
              .toString()
              .trim(),
          'status': 'pending',
          'defaultTtlMinutes': ttl,
          if (trustedUser?['publicKey'] != null)
            'trustedPublicKey': trustedUser!['publicKey'],
          if (owner?['publicKey'] != null)
            'ownerPublicKey': owner!['publicKey'],
          if (owner?['displayName'] != null) 'ownerName': owner!['displayName'],
          'createdAt': existing?['createdAt'] ?? nowIso,
          'updatedAt': nowIso,
        };
        store.trustCircleContacts[contactId] = record;
        return <String, dynamic>{
          'ok': true,
          'contact': Map<String, dynamic>.from(record),
        };
      }
      if (segs.length == 5 && segs[2] == 'contacts' && segs[4] == 'respond') {
        final contactId = segs[3];
        final c = store.trustCircleContacts[contactId];
        if (c == null) {
          throw const NotFoundException(404, 'Contact not found');
        }
        if (c['trustedUid'] != actingUid) {
          throw const BackendApiException(403, 'Forbidden', code: 'FORBIDDEN');
        }
        final action = (data['action'] ?? '').toString().trim();
        c['status'] = action == 'accept' ? 'active' : 'revoked';
        c['updatedAt'] = store.nowProvider().toIso8601String();
        final trustedUser = store.users[actingUid];
        if (trustedUser?['publicKey'] != null) {
          c['trustedPublicKey'] = trustedUser!['publicKey'];
        }
        return <String, dynamic>{
          'ok': true,
          'contact': Map<String, dynamic>.from(c),
        };
      }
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
      return _postChatMessage(segs[2], data);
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
    final data = Map<String, dynamic>.from(body ?? const <String, dynamic>{});
    recordedCalls.add((method: 'PUT', path: path, body: data));
    _checkOnline();
    final uri = Uri.parse('http://localhost$path');
    final segs = uri.pathSegments;
    if (_isRemoved(segs)) _removed('PUT', path);
    if (path == '/api/users/me/ghost') {
      final enabled =
          data['enabled'] == true ||
          (data['durationMinutes'] is num &&
              (data['durationMinutes'] as num) > 0);
      if (enabled) {
        final family = store.familyOf(actingUid);
        final me = family == null
            ? null
            : (family['members'] as List<Map<String, dynamic>>)
                  .where((m) => m['uid'] == actingUid)
                  .firstOrNull;
        if (me == null || me['role'] != 'parent') {
          throw const BackendApiException(
            403,
            'Child cannot ghost',
            code: 'CHILD_GHOST_FORBIDDEN',
          );
        }
        final minutes = (data['durationMinutes'] as num?)?.toInt() ?? 60;
        final until = DateTime.now().add(Duration(minutes: minutes));
        store.ghostByUid[actingUid] = {
          'isGhost': true,
          'ghostUntil': until.toIso8601String(),
        };
      } else {
        store.ghostByUid[actingUid] = {'isGhost': false, 'ghostUntil': null};
      }
      store.realtime.emit('ghost:updated', {
        'uid': actingUid,
        ...store.ghostByUid[actingUid]!,
      });
      return {'ghost': store.ghostByUid[actingUid]};
    }
    if (segs.length == 6 &&
        segs[1] == 'families' &&
        segs[3] == 'members' &&
        segs[5] == 'signal-settings') {
      final family = _requireFamily(segs[2]);
      _requireParent(family);
      final members = family['members'] as List<Map<String, dynamic>>;
      final target = members.where((m) => m['uid'] == segs[4]).firstOrNull;
      if (target == null ||
          (target['role'] != 'child' && target['role'] != 'elder')) {
        throw const BackendApiException(400, 'Target must be child or elder');
      }
      target['signalThresholdMinutes'] = data['thresholdMinutes'];
      return {'ok': true, 'thresholdMinutes': data['thresholdMinutes']};
    }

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

    if (segs.length == 4 &&
        segs[0] == 'api' &&
        segs[1] == 'users' &&
        segs[2] == 'me' &&
        segs[3] == 'protection-health') {
      final now = store.nowProvider();
      final status = (data['status'] ?? 'healthy').toString();
      final issues = (data['issues'] is List)
          ? (data['issues'] as List).map((e) => e.toString()).toList()
          : <String>[];
      final prev = store.protectionHealthByUid[actingUid];
      final prevStatus = prev?['status']?.toString() ?? 'healthy';
      final snapshot = <String, dynamic>{
        'status': status,
        'issues': issues,
        'oemManufacturer': (data['oemManufacturer'] ?? '').toString(),
        'batteryOptExempt': data['batteryOptExempt'] != false,
        'gpsEnabled': data['gpsEnabled'] != false,
        'backgroundLocationGranted': data['backgroundLocationGranted'] != false,
        'notificationsEnabled': data['notificationsEnabled'] != false,
        'backgroundServiceRunning': data['backgroundServiceRunning'] != false,
        'checkedAt': (data['checkedAt'] ?? now.toIso8601String()).toString(),
      };
      store.protectionHealthByUid[actingUid] = snapshot;

      final family = store.familyOf(actingUid);
      if (family != null) {
        final famId = family['id'].toString();
        final lastAlertAt = store.protectionHealthLastAlertAtByUid[actingUid];
        final withinCooldown =
            lastAlertAt != null &&
            now.difference(lastAlertAt) < const Duration(minutes: 30);

        if (status == 'degraded' || status == 'critical') {
          if (prevStatus != status || !withinCooldown) {
            _addAlert(
              famId,
              'protection_health_degraded',
              'Cảnh báo sức khỏe bảo vệ',
              'Thiết bị thành viên đang ở mức $status',
              childUid: actingUid,
            );
            store.protectionHealthLastAlertAtByUid[actingUid] = now;
          }
        } else if (status == 'healthy' &&
            (prevStatus == 'degraded' || prevStatus == 'critical')) {
          _addAlert(
            famId,
            'protection_health_recovered',
            'Sức khỏe bảo vệ đã khôi phục',
            'Thiết bị thành viên đã an toàn trở lại',
            childUid: actingUid,
          );
          store.protectionHealthLastAlertAtByUid.remove(actingUid);
        }
      }
      return Map<String, dynamic>.from(snapshot);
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
    final data = Map<String, dynamic>.from(body ?? const <String, dynamic>{});
    recordedCalls.add((method: 'PATCH', path: path, body: data));
    _checkOnline();
    final uri = Uri.parse('http://localhost$path');
    final segs = uri.pathSegments;
    if (_isRemoved(segs)) _removed('PATCH', path);
    if (segs.length == 4 &&
        segs[0] == 'api' &&
        segs[1] == 'dead-man-switches' &&
        segs[3] == 'heartbeat') {
      _rejectPlaintextDmsKeys(data);
      final timer = store.deadManSwitches[segs[2]];
      if (timer == null) {
        throw const NotFoundException(404, 'Dead man switch timer not found');
      }
      if (timer['userId'] != actingUid) {
        throw const BackendApiException(403, 'Forbidden', code: 'FORBIDDEN');
      }
      if (timer['status'] != 'armed') {
        throw const ConflictException(
          409,
          'Timer is no longer armed',
          code: 'TIMER_NOT_ARMED',
        );
      }
      if (data.containsKey('encryptedLocation')) {
        timer['encryptedLocation'] = data['encryptedLocation'];
      }
      if (data.containsKey('encryptedNote')) {
        timer['encryptedNote'] = data['encryptedNote'];
      }
      if (data['recipientKeys'] is Map) {
        timer['recipientKeys'] = Map<String, dynamic>.from(
          data['recipientKeys'] as Map,
        );
      }
      if (data['trustCircleKeys'] is Map) {
        timer['trustCircleKeys'] = Map<String, dynamic>.from(
          data['trustCircleKeys'] as Map,
        );
      }
      final nowIso = store.nowProvider().toIso8601String();
      timer['lastHeartbeatAt'] = nowIso;
      timer['updatedAt'] = nowIso;
      return <String, dynamic>{'timer': Map<String, dynamic>.from(timer)};
    }
    if (segs.length == 5 && segs[1] == 'families' && segs[3] == 'members') {
      final family = _requireFamily(segs[2]);
      _requireParent(family);
      final members = family['members'] as List<Map<String, dynamic>>;
      final target = members.where((m) => m['uid'] == segs[4]).firstOrNull;
      if (target == null) {
        throw const NotFoundException(404, 'Member not found');
      }
      if (data['role'] == 'child' &&
          target['role'] == 'parent' &&
          members.where((m) => m['role'] == 'parent').length <= 1) {
        throw const ConflictException(409, 'Last parent', code: 'LAST_PARENT');
      }
      if (data['role'] != null) target['role'] = data['role'];
      if (data['relation'] != null) target['relation'] = data['relation'];
      return {'family': _familyJson(family)};
    }
    if (segs.length == 5 && segs[1] == 'families' && segs[3] == 'tasks') {
      final family = _requireFamily(segs[2]);
      _requireParent(family);
      final task = (store.familyTasks[segs[2]] ?? const [])
          .where((t) => t['id'] == segs[4])
          .firstOrNull;
      if (task == null) throw const NotFoundException(404, 'Task not found');
      if (task['status'] == 'done' || task['status'] == 'confirmed') {
        throw const ConflictException(409, 'Task closed', code: 'TASK_CLOSED');
      }
      task.addAll(data);
      if (task['status'] == 'overdue') task['status'] = 'pending';
      store.realtime.emit('family:task', {'task': task});
      return {'task': Map<String, dynamic>.from(task)};
    }
    if (segs.length == 4 && segs[1] == 'geofences' && segs[2] == 'zones') {
      final zone = store.safeZones[segs[3]];
      if (zone == null) throw const NotFoundException(404, 'Zone not found');
      zone.addAll(data);
      return {'zone': Map<String, dynamic>.from(zone)};
    }
    if (segs.length == 5 && segs[1] == 'users' && segs[2] == 'circle') {
      return {'ok': true};
    }

    if (segs.length == 3 && segs[0] == 'api' && segs[1] == 'sos-events') {
      final sosId = segs[2];
      final existing = store.sosEvents[sosId];
      if (existing == null) {
        throw const NotFoundException(404, 'SOS not found');
      }
      existing['status'] = data['status'];
      if (data['status'] == 'resolved') {
        final resolvedAt = store.nowProvider().toIso8601String();
        existing['resolvedAt'] = resolvedAt;
        for (final g in store.trustCircleGrants.values) {
          if (g['sosId'] == sosId && g['status'] == 'active') {
            g['status'] = 'revoked';
            g['revokedAt'] = resolvedAt;
          }
        }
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
        if (const <String>[
          'ended',
          'rejected',
          'busy',
        ].contains(data['status'])) {
          existing['endedAt'] ??= nowIso;
        }
      }
      if (data.containsKey('sdpOffer')) existing['sdpOffer'] = data['sdpOffer'];
      if (data.containsKey('sdpAnswer')) {
        existing['sdpAnswer'] = data['sdpAnswer'];
      }
      if (data['appendCallerCandidate'] != null) {
        (existing['callerCandidates'] as List).add(
          data['appendCallerCandidate'],
        );
      }
      if (data['appendReceiverCandidate'] != null) {
        (existing['receiverCandidates'] as List).add(
          data['appendReceiverCandidate'],
        );
      }
      store.realtime.emit('call:updated', existing);
      return <String, dynamic>{'call': Map<String, dynamic>.from(existing)};
    }

    throw NotFoundException(404, 'Unknown PATCH route: $path');
  }

  @override
  Future<void> delete(String path) async {
    recordedCalls.add((method: 'DELETE', path: path, body: null));
    _checkOnline();
    final uri = Uri.parse('http://localhost$path');
    final segs = uri.pathSegments;

    if (_isRemoved(segs)) _removed('DELETE', path);
    if (segs.length == 5 &&
        segs[1] == 'users' &&
        segs[2] == 'me' &&
        segs[3] == 'members') {
      _removed('DELETE', path);
    }
    if (segs.length == 5 && segs[1] == 'families' && segs[3] == 'members') {
      final family = _requireFamily(segs[2]);
      final members = family['members'] as List<Map<String, dynamic>>;
      final targetUid = segs[4] == 'me' ? actingUid : segs[4];
      final target = members.where((m) => m['uid'] == targetUid).firstOrNull;
      if (target == null) {
        throw const NotFoundException(404, 'Member not found');
      }
      if (targetUid != actingUid) _requireParent(family);
      if (target['guardianLocked'] == true && targetUid == actingUid) {
        throw const BackendApiException(
          403,
          'Guardian locked',
          code: 'GUARDIAN_LOCKED',
        );
      }
      if (target['role'] == 'parent' &&
          members.where((m) => m['role'] == 'parent').length <= 1 &&
          members.length > 1) {
        throw const ConflictException(409, 'Last parent', code: 'LAST_PARENT');
      }
      members.removeWhere((m) => m['uid'] == targetUid);
      store.circleMembers.remove(targetUid);
      store.syncCircleFromFamily(family);
      store.realtime.emit('family:updated', {'familyId': segs[2]});
      return;
    }
    if (segs.length == 5 && segs[1] == 'families' && segs[3] == 'tasks') {
      final family = _requireFamily(segs[2]);
      _requireParent(family);
      store.familyTasks[segs[2]]?.removeWhere((t) => t['id'] == segs[4]);
      store.realtime.emit('family:task', {
        'task': null,
        'deletedTaskId': segs[4],
      });
      return;
    }
    if (segs.length == 4 && segs[1] == 'geofences' && segs[2] == 'zones') {
      store.safeZones.remove(segs[3]);
      return;
    }
    if (path == '/api/users/me/avatar') {
      store.avatarByUid.remove(actingUid);
      return;
    }

    if (segs.length == 3 &&
        segs[0] == 'api' &&
        segs[1] == 'key-backups' &&
        segs[2] == 'me') {
      store.keyBackups.remove(actingUid);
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

    if (segs.length == 4 &&
        segs[0] == 'api' &&
        segs[1] == 'trust-circle' &&
        segs[2] == 'contacts') {
      final contactId = segs[3];
      final c = store.trustCircleContacts[contactId];
      if (c == null) {
        throw const NotFoundException(404, 'Contact not found');
      }
      if (c['ownerUid'] != actingUid && c['trustedUid'] != actingUid) {
        throw const BackendApiException(403, 'Forbidden', code: 'FORBIDDEN');
      }
      final nowIso = store.nowProvider().toIso8601String();
      c['status'] = 'revoked';
      c['updatedAt'] = nowIso;
      for (final g in store.trustCircleGrants.values) {
        if (g['contactId'] == contactId && g['status'] == 'active') {
          g['status'] = 'revoked';
          g['revokedAt'] = nowIso;
        }
      }
      return;
    }

    if (segs.length == 3 && segs[0] == 'api' && segs[1] == 'calls') {
      store.calls.remove(segs[2]);
      return;
    }
  }
}
