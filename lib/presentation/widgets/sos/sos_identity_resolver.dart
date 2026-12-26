import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/family.dart';

/// Trạng thái phân giải danh tính người gửi SOS.
enum SosIdentityStatus {
  /// Đã xác định được tên thật hợp lệ từ dữ liệu đáng tin cậy.
  resolved,

  /// Chưa có tên thật và hệ thống đang tải dữ liệu thành viên/người dùng.
  loading,

  /// Đã hoàn tất tải nhưng không xác định được tên thật hợp lệ.
  unknown,
}

/// Kết quả phân giải danh tính người gửi SOS dùng chung cho toàn bộ giao diện nhận.
class SosResolvedIdentity {
  const SosResolvedIdentity({
    required this.displayName,
    required this.status,
    this.photoUrl,
    this.verifiedUid,
  });

  final String displayName;
  final SosIdentityStatus status;
  final String? photoUrl;
  final String? verifiedUid;

  bool get isResolved => status == SosIdentityStatus.resolved;
}

/// Kết quả phân loại nguyên nhân phát SOS theo dữ liệu có cấu trúc.
class SosClassification {
  const SosClassification({
    required this.heading,
    required this.subtitle,
    required this.isAutomaticCheckIn,
    required this.isDuressPin,
  });

  final String heading;
  final String subtitle;
  final bool isAutomaticCheckIn;
  final bool isDuressPin;
}

/// Logic dùng chung để phân giải danh tính người gửi SOS và phân loại nguyên nhân SOS.
///
/// Thứ tự ưu tiên phân giải tên (tuyệt đối không đoán theo tên hiển thị hay chọn bừa thành viên đầu tiên):
/// 1. Tên thành viên đã xác minh trong dữ liệu gia đình, đối chiếu chính xác theo `senderUid`.
/// 2. Tên hợp lệ từ sự kiện SOS thuộc đúng `senderUid`.
/// 3. Tên hợp lệ từ `metadata` cảnh báo đã đối chiếu đúng `sosId` và `senderUid`.
/// 4. Tên đã lưu trong cache đáng tin cậy của đúng thành viên và gia đình hiện tại.
class SosIdentityResolver {
  const SosIdentityResolver._();

  static const String loadingLabel = 'Đang xác định người gửi…';
  static const String unknownLabel = 'Chưa xác định được người gửi';

  static const Set<String> _placeholderNames = <String>{
    'thành viên',
    'thanh vien',
    'thành viên gia đình',
    'thanh vien gia dinh',
    'người dùng',
    'nguoi dung',
    'chính chủ',
    'chinh chu',
    'người gửi',
    'nguoi gui',
    'user',
    'member',
    'unknown',
    'hệ thống cảnh báo',
    'he thong canh bao',
    'sos',
    'sos khẩn cấp',
    'sos tự động',
    'cảnh báo khẩn cấp tự động',
    'cảnh báo gia đình',
    'đang xác định người gửi…',
    'đang xác định người gửi...',
    'chưa xác định được người gửi',
  };

  /// Kiểm tra một chuỗi có phải là tên thật hợp lệ của thành viên hay không.
  ///
  /// Loại bỏ placeholder chung chung, UID thô, email, mã kỹ thuật hoặc cả câu nội dung cảnh báo.
  static bool isValidRealSenderName(
    String? raw, {
    String? senderUid,
    String? forbiddenCurrentUserUid,
  }) {
    final trimmed = (raw ?? '').trim();
    if (trimmed.isEmpty) return false;
    final lower = trimmed.toLowerCase();

    if (_placeholderNames.contains(lower)) return false;

    // Không chấp nhận email làm tên hiển thị.
    if (trimmed.contains('@')) return false;

    // Không chấp nhận UID thô hoặc định danh kỹ thuật.
    final cleanUid = (senderUid ?? '').trim();
    if (cleanUid.isNotEmpty && lower == cleanUid.toLowerCase()) return false;
    final cleanMyUid = (forbiddenCurrentUserUid ?? '').trim();
    if (cleanMyUid.isNotEmpty && lower == cleanMyUid.toLowerCase()) {
      return false;
    }
    if (AppState.isUidLike(trimmed)) return false;
    if (RegExp(r'^(demo_m\d+|uid_|mock_|sos_|fam_|dms_)').hasMatch(lower)) {
      return false;
    }

    // Không dùng nguyên câu mô tả/nội dung cảnh báo làm tên người gửi.
    if (lower.contains('vừa phát sos') ||
        lower.contains('đã phát sos') ||
        lower.contains('không xác nhận an toàn') ||
        lower.contains('cảnh báo khẩn cấp') ||
        lower.contains('quá hạn xác nhận')) {
      return false;
    }

    return true;
  }

  /// Phân giải danh tính người gửi cho cảnh báo SOS đến theo 4 cấp ưu tiên.
  static SosResolvedIdentity resolve({
    required String sosId,
    required String? senderUid,
    String? eventSenderName,
    Map<String, dynamic>? alertMetadata,
    FamilyAlert? matchedAlert,
    AppState? appState,
    bool isLoadingOverride = false,
  }) {
    final cleanUid = (senderUid ?? '').trim();
    final myUid = (appState?.currentUserUid ?? '').trim();
    final isIncomingFromSelf =
        cleanUid.isNotEmpty && myUid.isNotEmpty && cleanUid == myUid;
    final verifiedUid = (cleanUid.isNotEmpty && !isIncomingFromSelf)
        ? cleanUid
        : null;

    final photoUrl = verifiedUid != null
        ? appState?.findVerifiedPhotoUrlByUid(verifiedUid)
        : null;

    // 1. Ưu tiên cao nhất: Tên thành viên đã xác minh theo đúng senderUid.
    if (verifiedUid != null && appState != null) {
      final verifiedMember = appState.findVerifiedMemberByUid(verifiedUid);
      if (verifiedMember != null &&
          isValidRealSenderName(
            verifiedMember.displayName,
            senderUid: verifiedUid,
            forbiddenCurrentUserUid: myUid,
          )) {
        return SosResolvedIdentity(
          displayName: verifiedMember.displayName.trim(),
          status: SosIdentityStatus.resolved,
          photoUrl: photoUrl ?? verifiedMember.photoUrl,
          verifiedUid: verifiedUid,
        );
      }
    }

    // 2. Tên hợp lệ từ sự kiện SOS thuộc đúng senderUid.
    if (!isIncomingFromSelf &&
        isValidRealSenderName(
          eventSenderName,
          senderUid: verifiedUid,
          forbiddenCurrentUserUid: myUid,
        )) {
      return SosResolvedIdentity(
        displayName: eventSenderName!.trim(),
        status: SosIdentityStatus.resolved,
        photoUrl: photoUrl,
        verifiedUid: verifiedUid,
      );
    }

    // 3. Tên hợp lệ từ metadata cảnh báo CHỈ khi đối chiếu chính xác cả sosId VÀ senderUid
    //    (không bao giờ coi chuỗi trống hoặc null là khớp).
    final cleanSosId = sosId.trim();
    if (cleanSosId.isNotEmpty && verifiedUid != null) {
      final effectiveAlert =
          matchedAlert ??
          appState?.findMatchingEmergencyAlert(
            sosId: cleanSosId,
            senderUid: verifiedUid,
          );

      // Nguồn metadata trực tiếp (phải có cả meta['sosId'] và meta['senderUid']/'childUid' không rỗng và khớp)
      if (alertMetadata != null) {
        final candidate = _extractVerifiedMetadataSenderName(
          metadata: alertMetadata,
          expectedSosId: cleanSosId,
          expectedUid: verifiedUid,
          forbiddenCurrentUserUid: myUid,
        );
        if (candidate != null) {
          return SosResolvedIdentity(
            displayName: candidate,
            status: SosIdentityStatus.resolved,
            photoUrl: photoUrl,
            verifiedUid: verifiedUid,
          );
        }
      }

      // Nguồn từ FamilyAlert đã xác minh (có thể lấy UID cấu trúc từ alert.childUid nếu không mâu thuẫn)
      if (effectiveAlert != null) {
        final candidate = _extractVerifiedMetadataSenderName(
          metadata: effectiveAlert.metadata,
          expectedSosId: cleanSosId,
          expectedUid: verifiedUid,
          forbiddenCurrentUserUid: myUid,
          structuredAlertUid: effectiveAlert.childUid,
        );
        if (candidate != null) {
          return SosResolvedIdentity(
            displayName: candidate,
            status: SosIdentityStatus.resolved,
            photoUrl: photoUrl,
            verifiedUid: verifiedUid,
          );
        }
      }
    }

    // 4. Tên trong cache đáng tin cậy của đúng thành viên và gia đình hiện tại.
    if (verifiedUid != null && appState != null) {
      final cachedName = appState.findTrustedCachedMemberName(verifiedUid);
      if (isValidRealSenderName(
        cachedName,
        senderUid: verifiedUid,
        forbiddenCurrentUserUid: myUid,
      )) {
        return SosResolvedIdentity(
          displayName: cachedName!.trim(),
          status: SosIdentityStatus.resolved,
          photoUrl: photoUrl,
          verifiedUid: verifiedUid,
        );
      }
    }

    // Chưa xác định được: nếu đang tải dữ liệu thành viên/người dùng -> báo đang xác định.
    final isLoading =
        isLoadingOverride ||
        (appState != null &&
            (appState.isLoadingFamily ||
                (verifiedUid != null &&
                    appState.isHydratingSosIdentity(verifiedUid))));
    if (isLoading) {
      return SosResolvedIdentity(
        displayName: loadingLabel,
        status: SosIdentityStatus.loading,
        photoUrl: photoUrl,
        verifiedUid: verifiedUid,
      );
    }

    return SosResolvedIdentity(
      displayName: unknownLabel,
      status: SosIdentityStatus.unknown,
      photoUrl: photoUrl,
      verifiedUid: verifiedUid,
    );
  }

  /// Trích xuất `senderName` từ metadata cảnh báo CHỈ KHI có đủ cả `sosId` và `senderUid`
  /// không rỗng và khớp chính xác với sự kiện mục tiêu.
  static String? _extractVerifiedMetadataSenderName({
    required Map<String, dynamic> metadata,
    required String expectedSosId,
    required String expectedUid,
    required String forbiddenCurrentUserUid,
    String? structuredAlertUid,
  }) {
    final cleanExpectedSosId = expectedSosId.trim();
    final cleanExpectedUid = expectedUid.trim();
    if (cleanExpectedSosId.isEmpty || cleanExpectedUid.isEmpty) return null;

    final metaSosId = (metadata['sosId']?.toString() ?? '').trim();
    if (metaSosId.isEmpty || metaSosId != cleanExpectedSosId) {
      return null;
    }

    final metaUid = (metadata['senderUid'] ?? metadata['childUid'] ?? '')
        .toString()
        .trim();
    final alertUid = (structuredAlertUid ?? '').trim();

    // Nếu cả metadata lẫn trường cấu trúc FamilyAlert đều có UID nhưng mâu thuẫn -> loại bỏ.
    if (metaUid.isNotEmpty && alertUid.isNotEmpty && metaUid != alertUid) {
      return null;
    }

    final effectiveMetaUid = metaUid.isNotEmpty ? metaUid : alertUid;
    if (effectiveMetaUid.isEmpty || effectiveMetaUid != cleanExpectedUid) {
      return null;
    }

    final candidate = (metadata['senderName']?.toString() ?? '').trim();
    if (!isValidRealSenderName(
      candidate,
      senderUid: cleanExpectedUid,
      forbiddenCurrentUserUid: forbiddenCurrentUserUid,
    )) {
      return null;
    }
    return candidate;
  }

  /// Phân loại nguyên nhân phát SOS chỉ dựa trên dữ liệu có cấu trúc
  /// (`triggerSource`, `FamilyAlert.type`), tuyệt đối không suy đoán từ nội dung văn bản.
  static SosClassification classify({
    String? triggerSource,
    String? familyAlertType,
    String? familyAlertTriggerSource,
  }) {
    final primarySource = (triggerSource ?? '').trim().toLowerCase();
    final alertSource = (familyAlertTriggerSource ?? '').trim().toLowerCase();
    final alertType = (familyAlertType ?? '').trim().toLowerCase();

    // Không bao giờ đồng nhất hoặc làm lộ duress_pin với Check-in quá hạn.
    if (primarySource == 'duress_pin' || alertSource == 'duress_pin') {
      return const SosClassification(
        heading: 'SOS KHẨN CẤP',
        subtitle: 'Đang cần trợ giúp',
        isAutomaticCheckIn: false,
        isDuressPin: true,
      );
    }

    // Trường hợp B: SOS tự động do quá hạn Hẹn giờ Check-in.
    final isDeadMan =
        primarySource == 'dead_man_switch' ||
        (primarySource.isEmpty &&
            (alertSource == 'dead_man_switch' ||
                alertType == 'dead_man_triggered'));
    if (isDeadMan) {
      return const SosClassification(
        heading: 'SOS TỰ ĐỘNG',
        subtitle: 'Quá hạn xác nhận an toàn',
        isAutomaticCheckIn: true,
        isDuressPin: false,
      );
    }

    // Trường hợp A: SOS chủ động / dữ liệu cũ thiếu triggerSource / các nguồn khác.
    return const SosClassification(
      heading: 'SOS KHẨN CẤP',
      subtitle: 'Đang cần trợ giúp',
      isAutomaticCheckIn: false,
      isDuressPin: false,
    );
  }
}
