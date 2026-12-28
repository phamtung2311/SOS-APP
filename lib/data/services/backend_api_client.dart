import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:sos_safe_family/core/backend_config.dart';
import 'package:sos_safe_family/data/services/certificate_pinning_service.dart';
import 'package:sos_safe_family/data/services/pinned_http_client.dart';

/// Giao diện truy cập REST API của Backend Node.js + PostgreSQL.
///
/// Mọi yêu cầu đều tự động đính kèm `Authorization: Bearer <Firebase_ID_Token>`.
/// Hỗ trợ tiêm fake client (`FakeBackendApiClient`) khi chạy unit/widget/e2e test offline.
abstract interface class BackendApiClient {
  Future<Map<String, dynamic>> get(String path);
  Future<Map<String, dynamic>> post(String path, [Map<String, dynamic>? body]);
  Future<Map<String, dynamic>> put(String path, [Map<String, dynamic>? body]);
  Future<Map<String, dynamic>> patch(String path, [Map<String, dynamic>? body]);
  Future<void> delete(String path);
}

extension BackendApiClientExtensions on BackendApiClient {
  Future<Map<String, dynamic>> updateCircleMemberSettings(
    String memberUid, {
    required String relation,
    required bool isGuardian,
    required bool alertEnabled,
  }) => patch('/api/users/circle/$memberUid/relation', {
    'relation': relation,
    'isGuardian': isGuardian,
    'alertEnabled': alertEnabled,
  });

  Future<Map<String, dynamic>> updateMemberPrivacy(
    String memberUid, {
    required bool canViewLocation,
  }) => patch('/api/users/circle/$memberUid/privacy', {
    'canViewLocation': canViewLocation,
  });

  Future<Map<String, dynamic>> requestGuardian(String targetUid) =>
      post('/api/users/circle/$targetUid/guardian-request', {});

  Future<Map<String, dynamic>> respondGuardian(
    String guardianUid, {
    required bool accept,
  }) => post('/api/users/circle/$guardianUid/guardian-respond', {
    'accept': accept,
  });

  Future<Map<String, dynamic>> revokeGuardian(String targetUid) =>
      post('/api/users/circle/$targetUid/guardian-revoke', {});

  Future<Map<String, dynamic>> listSafeZones() => get('/api/geofences/zones');

  Future<Map<String, dynamic>> saveSafeZone({
    required String targetUid,
    required String zoneName,
    required String encryptedZone,
    required double radiusKm,
    String zoneType = 'custom',
    int cooldownMinutes = 5,
    int maxOutsideMinutes = 0,
    bool isActive = true,
    String? zoneId,
    String? familyId,
    Map<String, dynamic>? recipientKeys,
  }) => post('/api/geofences/zones', {
    'zoneId': ?zoneId,
    'familyId': ?familyId,
    'recipientKeys': ?recipientKeys,
    'targetUid': targetUid,
    'zoneName': zoneName,
    'zoneType': zoneType,
    'encryptedZone': encryptedZone,
    'radiusKm': radiusKm,
    'cooldownMinutes': cooldownMinutes,
    'maxOutsideMinutes': maxOutsideMinutes,
    'isActive': isActive,
  });

  Future<Map<String, dynamic>> updateSafeZone(
    String zoneId, {
    String? zoneName,
    String? zoneType,
    String? encryptedZone,
    double? radiusKm,
    int? cooldownMinutes,
    int? maxOutsideMinutes,
    bool? isActive,
  }) => patch('/api/geofences/zones/$zoneId', {
    'zoneName': ?zoneName,
    'zoneType': ?zoneType,
    'encryptedZone': ?encryptedZone,
    'radiusKm': ?radiusKm,
    'cooldownMinutes': ?cooldownMinutes,
    'maxOutsideMinutes': ?maxOutsideMinutes,
    'isActive': ?isActive,
  });

  Future<Map<String, dynamic>> ackSos(
    String sosId, {
    String? responderName,
  }) => post('/api/sos-events/$sosId/ack', {
    'responderName': ?responderName,
  });

  /// Chat nội bộ gia đình V2: `direct: false` trả về nhóm chung của gia đình;
  /// `direct: true` tạo/trả về phòng chat riêng 1-1 E2EE giữa 2 thành viên cùng gia đình.
  Future<Map<String, dynamic>> ensureFamilyChat({
    String? familyId,
    String? peerUid,
    bool direct = false,
  }) => post('/api/chats', {
    'familyId': ?familyId,
    'peerUid': ?peerUid,
    if (direct) 'direct': true,
  });

  Future<Map<String, dynamic>> getFamilyChat(String familyId) =>
      get('/api/families/$familyId/chat');

  Future<Map<String, dynamic>> setGhostMode({int? durationMinutes}) =>
      put('/api/users/me/ghost', {
        'enabled': durationMinutes != null,
        'durationMinutes': ?durationMinutes,
      });

  Future<Map<String, dynamic>> getGhostMode() => get('/api/users/me/ghost');

  /// Tải ảnh đại diện tự chọn lên backend (base64, server kiểm tra magic
  /// bytes + giới hạn 2MB). Trả về { avatar: { photoUrl, ... } }.
  Future<Map<String, dynamic>> uploadAvatar(String imageBase64) =>
      post('/api/users/me/avatar', {'imageBase64': imageBase64});

  /// Xóa ảnh đại diện tự tải lên, quay về chữ cái/ảnh Google.
  Future<Map<String, dynamic>> deleteAvatar() async {
    await delete('/api/users/me/avatar');
    return const <String, dynamic>{};
  }

  Future<void> deleteSafeZone(String zoneId) =>
      delete('/api/geofences/zones/$zoneId');

  // --- Gia đình: quản lý thành viên, cảnh báo, việc nhà ---
  Future<Map<String, dynamic>> createFamily(
    String name, {
    String? relation,
  }) => post('/api/families', {'name': name, 'relation': ?relation});

  Future<Map<String, dynamic>> getFamily(String familyId) =>
      get('/api/families/$familyId');

  Future<Map<String, dynamic>> getMyFamilies() => get('/api/families/me');

  Future<Map<String, dynamic>> createFamilyInviteCode(
    String familyId, {
    required String role,
    String? relation,
  }) => post('/api/families/$familyId/invite-codes', {
    'role': role,
    'relation': ?relation,
  });

  Future<Map<String, dynamic>> sendFamilyInvitation(
    String familyId, {
    required String email,
    required String role,
    String? relation,
  }) => post('/api/families/$familyId/invitations', {
    'email': email,
    'role': role,
    'relation': ?relation,
  });

  Future<Map<String, dynamic>> getIncomingFamilyInvitations() =>
      get('/api/families/invitations/incoming');

  Future<Map<String, dynamic>> getFamilyInvitations(String familyId) =>
      get('/api/families/$familyId/invitations');

  Future<Map<String, dynamic>> respondFamilyInvitation(
    String invitationId, {
    required bool accept,
  }) => post('/api/families/invitations/$invitationId/respond', {
    'accept': accept,
  });

  Future<void> revokeFamilyInvitation(String familyId, String invitationId) =>
      delete('/api/families/$familyId/invitations/$invitationId');

  Future<Map<String, dynamic>> joinFamily(String code) =>
      post('/api/families/join', {'code': code});

  Future<Map<String, dynamic>> addFamilyMember(
    String familyId, {
    required String uid,
    required String role,
    String? relation,
  }) => post('/api/families/$familyId/members', {
    'uid': uid,
    'role': role,
    'relation': ?relation,
  });

  Future<Map<String, dynamic>> updateFamilyMember(
    String familyId,
    String uid, {
    String? role,
    String? relation,
  }) => patch('/api/families/$familyId/members/$uid', {
    'role': ?role,
    'relation': ?relation,
  });

  Future<void> removeFamilyMember(String familyId, String uid) =>
      delete('/api/families/$familyId/members/$uid');

  Future<void> leaveFamily(String familyId) =>
      delete('/api/families/$familyId/members/me');

  Future<Map<String, dynamic>> getFamilyAlerts(String familyId) =>
      get('/api/families/$familyId/alerts');

  Future<Map<String, dynamic>> markFamilyAlertRead(
    String familyId,
    String alertId,
  ) => post('/api/families/$familyId/alerts/$alertId/read', {});

  Future<Map<String, dynamic>> setFamilySignalSettings(
    String familyId,
    String uid, {
    required int thresholdMinutes,
  }) => put('/api/families/$familyId/members/$uid/signal-settings', {
    'thresholdMinutes': thresholdMinutes,
  });

  /// Khai báo / cập nhật có kiểm soát ngày sinh chuẩn `YYYY-MM-DD` cho chủ tài khoản.
  Future<Map<String, dynamic>> updateMyBirthDate(String birthDateYmd) =>
      put('/api/users/me/birth-date', {'birthDate': birthDateYmd});

  /// Phụ huynh xác nhận ngày sinh đã khai báo của thành viên con (< 18 tuổi).
  Future<Map<String, dynamic>> confirmFamilyMemberBirthDate(
    String familyId,
    String memberUid, {
    String? expectedBirthDate,
  }) => post('/api/families/$familyId/members/$memberUid/birth-date/confirm', {
    'birthDate': ?expectedBirthDate,
  });

  /// Đọc chính sách giám hộ & nhóm tuổi do server tính toán cho thành viên trong gia đình.
  Future<Map<String, dynamic>> getFamilyMemberGuardianPolicy(
    String familyId,
    String memberUid,
  ) => get('/api/families/$familyId/members/$memberUid/guardian-policy');

  /// Cập nhật chế độ chia sẻ vị trí của chính người dùng trong gia đình (vd `emergencyOnlySharing`).
  Future<Map<String, dynamic>> updateMyFamilySharingPolicy(
    String familyId, {
    bool? canViewLocation,
    bool? emergencyOnlySharing,
  }) => patch('/api/families/$familyId/members/me/sharing-policy', {
    'canViewLocation': ?canViewLocation,
    'emergencyOnlySharing': ?emergencyOnlySharing,
  });

  Future<Map<String, dynamic>> getFamilyTasks(String familyId) =>
      get('/api/families/$familyId/tasks');

  Future<Map<String, dynamic>> createFamilyTask(
    String familyId, {
    required String assigneeUid,
    required String title,
    String? description,
    DateTime? remindAt,
    DateTime? dueAt,
    String repeat = 'none',
    String category = 'chore',
  }) => post('/api/families/$familyId/tasks', {
    'assigneeUid': assigneeUid,
    'title': title,
    'category': category,
    'description': ?description,
    'remindAt': ?remindAt?.toUtc().toIso8601String(),
    'dueAt': ?dueAt?.toUtc().toIso8601String(),
    'repeat': repeat,
  });

  Future<Map<String, dynamic>> updateFamilyTask(
    String familyId,
    String taskId, {
    String? title,
    String? description,
    String? assigneeUid,
    DateTime? remindAt,
    DateTime? dueAt,
    String? repeat,
    String? status,
    String? category,
  }) => patch('/api/families/$familyId/tasks/$taskId', {
    'title': ?title,
    'category': ?category,
    'description': ?description,
    'assigneeUid': ?assigneeUid,
    'remindAt': ?remindAt?.toUtc().toIso8601String(),
    'dueAt': ?dueAt?.toUtc().toIso8601String(),
    'repeat': ?repeat,
    'status': ?status,
  });

  Future<Map<String, dynamic>> markFamilyTaskDone(
    String familyId,
    String taskId,
  ) => post('/api/families/$familyId/tasks/$taskId/done', {});

  Future<Map<String, dynamic>> confirmFamilyTask(
    String familyId,
    String taskId,
  ) => post('/api/families/$familyId/tasks/$taskId/confirm', {});

  Future<void> deleteFamilyTask(String familyId, String taskId) =>
      delete('/api/families/$familyId/tasks/$taskId');
}

class BackendApiException implements Exception {
  const BackendApiException(this.statusCode, this.message, {this.code});

  final int statusCode;
  final String message;
  final String? code;

  @override
  String toString() => 'BackendApiException($statusCode, $code, $message)';
}

class ConflictException extends BackendApiException {
  const ConflictException(super.statusCode, super.message, {super.code});
}

class NotFoundException extends BackendApiException {
  const NotFoundException(super.statusCode, super.message, {super.code});
}

class AccountLockedException extends BackendApiException {
  const AccountLockedException(super.statusCode, super.message, {super.code});
}

class HttpBackendApiClient implements BackendApiClient {
  HttpBackendApiClient({
    http.Client? client,
    FirebaseAuth? auth,
    String? baseUrl,
    CertificatePinningService? pinningService,
    bool? isReleaseMode,
    this.timeout = const Duration(seconds: 10),
  }) : _ownsClient = client == null,
       _isReleaseMode = isReleaseMode ?? kReleaseMode,
       _pinningService =
           pinningService ??
           BackendConfig.createBackendPinningService(
             isReleaseMode: isReleaseMode ?? kReleaseMode,
             apiBaseUrlOverride: baseUrl,
           ),
       _client =
           client ??
           createPinnedHttpClient(
             pinningService:
                 pinningService ??
                 BackendConfig.createBackendPinningService(
                   isReleaseMode: isReleaseMode ?? kReleaseMode,
                   apiBaseUrlOverride: baseUrl,
                 ),
             requirePinForHttps:
                 (isReleaseMode ?? kReleaseMode) ||
                 (pinningService?.config.requirePinsForAllHttpsHosts ?? false),
             allowCrossOriginRedirects: false,
           ),
       _customAuth = auth,
       _explicitBaseUrl = baseUrl;

  static final HttpBackendApiClient shared = HttpBackendApiClient();

  final bool _ownsClient;
  final bool _isReleaseMode;
  final CertificatePinningService _pinningService;
  final http.Client _client;
  final FirebaseAuth? _customAuth;
  final String? _explicitBaseUrl;
  final Duration timeout;
  String? _demoToken;
  void Function(String message)? onAccountLocked;

  bool get _requirePinForBackend =>
      _isReleaseMode || _pinningService.config.requirePinsForAllHttpsHosts;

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

  bool get _canFallbackDynamically =>
      !_isReleaseMode &&
      _ownsClient &&
      _explicitBaseUrl == null &&
      BackendConfig.hasDynamicCandidates;

  bool get hasDemoToken => _demoToken != null;

  void setDemoToken(String? token) {
    if (_isReleaseMode || kReleaseMode) {
      _demoToken = null;
      return;
    }
    _demoToken = (token == null || token.trim().isEmpty) ? null : token.trim();
  }

  FirebaseAuth? get _safeAuth {
    if (_customAuth != null) return _customAuth;
    try {
      return FirebaseAuth.instance;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, String>> _headers({bool refresh = false}) async {
    String? token;
    final user = _safeAuth?.currentUser;
    if (user != null) {
      try {
        token = await user
            .getIdToken(refresh)
            .timeout(const Duration(seconds: 6));
      } catch (e) {
        debugPrint(
          '[BackendApiClient] getIdToken(refresh=$refresh) failed: $e',
        );
        token = null;
      }
    }
    if (token == null || token.isEmpty) {
      token = _demoToken;
    }
    return <String, String>{
      'Content-Type': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
  }

  Uri _uri(String baseUrl, String path) {
    final normalized = path.startsWith('/') ? path : '/$path';
    return Uri.parse('$baseUrl$normalized');
  }

  Future<http.Response> _sendOnce(
    String method,
    Uri uri,
    Map<String, String> headers,
    String? encoded,
  ) {
    final future = switch (method) {
      'GET' => _client.get(uri, headers: headers),
      'POST' => _client.post(uri, headers: headers, body: encoded),
      'PUT' => _client.put(uri, headers: headers, body: encoded),
      'PATCH' => _client.patch(uri, headers: headers, body: encoded),
      'DELETE' => _client.delete(uri, headers: headers),
      _ => throw ArgumentError('Unsupported HTTP method: $method'),
    };
    return future.timeout(timeout);
  }

  static bool _isSecurityOrTlsFailure(Object error) {
    if (error is CertificatePinningException ||
        error is InsecureTransportException ||
        error is BackendConfigurationException) {
      return true;
    }
    final typeName = error.runtimeType.toString();
    if (typeName.contains('HandshakeException') ||
        typeName.contains('TlsException') ||
        typeName.contains('CertificateException')) {
      return true;
    }
    final msg = error.toString();
    return msg.contains('CertificatePinningException') ||
        msg.contains('InsecureTransportException') ||
        msg.contains('HandshakeException') ||
        msg.contains('CERTIFICATE_VERIFY_FAILED');
  }

  Future<http.Response> _request(
    String method,
    String path, [
    Map<String, dynamic>? body,
    bool refresh = false,
  ]) async {
    // 1. Xác minh cấu hình HTTPS & Certificate Pinning TRƯỚC KHI đọc token / tạo header xác thực.
    String activeBase = _resolveValidatedBaseUrl();
    final initialUri = _uri(activeBase, path);
    _pinningService.validateEndpointUri(
      initialUri,
      requirePin: _requirePinForBackend,
    );

    final isInitialHttps = initialUri.scheme.toLowerCase() == 'https';
    final canProbeLocalHttp = _canFallbackDynamically && !isInitialHttps;
    // A lost response does not mean a write failed. Discover the debug host
    // with GET /health before the first write, never by replaying that write.
    final canRetry = method == 'GET' && _ownsClient;
    if (!canRetry && canProbeLocalHttp && BackendConfig.needsLocalProbe) {
      activeBase = await BackendConfig.probeReachableBaseUrl(
        isRelease: _isReleaseMode,
        pinConfig: _pinningService.config,
      );
    }
    final headers = await _headers(refresh: refresh);
    final encoded = body == null ? null : jsonEncode(body);
    final maxAttempts = canRetry ? (canProbeLocalHttp ? 3 : 2) : 1;
    bool probed = false;
    for (int attempt = 0; attempt < maxAttempts; attempt++) {
      final uri = _uri(activeBase, path);
      // Cấm tuyệt đối hạ cấp từ HTTPS xuống HTTP trong mọi vòng thử lại.
      if (isInitialHttps && uri.scheme.toLowerCase() != 'https') {
        throw InsecureTransportException(
          uri,
          'Blocked HTTPS-to-HTTP fallback downgrade for "$uri".',
          code: 'HTTPS_DOWNGRADE_BLOCKED',
        );
      }
      _pinningService.validateEndpointUri(
        uri,
        requirePin: _requirePinForBackend,
      );
      try {
        final reqHeaders = attempt == 0
            ? headers
            : <String, String>{...headers, 'Connection': 'close'};
        final response = await _sendOnce(method, uri, reqHeaders, encoded);
        if (canProbeLocalHttp) {
          BackendConfig.setResolvedBaseUrl(activeBase);
        }
        return response;
      } catch (e) {
        // Lỗi bảo mật TLS / Certificate Pinning / Cấu hình Fail-Closed: ném ngay lập tức,
        // KHÔNG thử lại và KHÔNG bao giờ fallback sang ứng viên HTTP.
        if (_isSecurityOrTlsFailure(e)) {
          rethrow;
        }
        final isLast = attempt + 1 >= maxAttempts;
        final isTransientTransport =
            e is http.ClientException ||
            e is TimeoutException ||
            e.runtimeType.toString().contains('SocketException');
        if (isLast || !isTransientTransport) rethrow;
        // Other requests may still be using this client. Keep its pool open.
        if (canProbeLocalHttp && !probed) {
          probed = true;
          activeBase = await BackendConfig.probeReachableBaseUrl(
            isRelease: _isReleaseMode,
            pinConfig: _pinningService.config,
          );
        } else {
          await Future<void>.delayed(const Duration(milliseconds: 120));
        }
      }
    }
    throw StateError('Unreachable');
  }

  Future<Map<String, dynamic>> _send(
    String method,
    String path, [
    Map<String, dynamic>? body,
  ]) async {
    var response = await _request(method, path, body);
    if (response.statusCode == 401 && _safeAuth?.currentUser != null) {
      await Future<void>.delayed(const Duration(milliseconds: 350));
      response = await _request(method, path, body, true);
    }

    final dynamic decoded = response.body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(response.body);
    final map = decoded is Map
        ? Map<String, dynamic>.from(decoded)
        : <String, dynamic>{'data': decoded};

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = '${map['message'] ?? 'Request failed'}';
      final code = map['error']?.toString();
      if (response.statusCode == 403 && code == 'ACCOUNT_LOCKED') {
        onAccountLocked?.call(message);
        throw AccountLockedException(response.statusCode, message, code: code);
      }
      if (response.statusCode == 409) {
        throw ConflictException(response.statusCode, message, code: code);
      }
      if (response.statusCode == 404) {
        throw NotFoundException(response.statusCode, message, code: code);
      }
      throw BackendApiException(response.statusCode, message, code: code);
    }
    return map;
  }

  @override
  Future<Map<String, dynamic>> get(String path) => _send('GET', path);

  @override
  Future<Map<String, dynamic>> post(
    String path, [
    Map<String, dynamic>? body,
  ]) => _send('POST', path, body);

  @override
  Future<Map<String, dynamic>> put(String path, [Map<String, dynamic>? body]) =>
      _send('PUT', path, body);

  @override
  Future<Map<String, dynamic>> patch(
    String path, [
    Map<String, dynamic>? body,
  ]) => _send('PATCH', path, body);

  @override
  Future<void> delete(String path) async {
    await _send('DELETE', path);
  }
}
