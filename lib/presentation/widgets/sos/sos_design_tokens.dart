import 'package:flutter/material.dart';

/// Design tokens cho khung cảnh báo SOS phía người nhận (Family Pulse V3).
class SosEmergencyTokens {
  const SosEmergencyTokens._();

  static const Color headerRed = Color(0xFFD7193F);
  static const Color bgStart = Color(0xFFB51232);
  static const Color bgEnd = Color(0xFF820D27);
  static const Color textPrimary = Color(0xFFFFFFFF);
  static const Color textSecondary = Color(0xFFFFE4E8);
  static const Color callGreen = Color(0xFF087A55);
  static const Color directionsBg = Color(0xFFFFFFFF);
  static const Color directionsText = Color(0xFF9F1239);

  static const double panelRadius = 24.0;
  static const double buttonRadius = 16.0;
  static const double outerPadding = 12.0;
  static const double innerPadding = 16.0;
  static const double buttonGap = 10.0;
  static const double sectionGap = 12.0;

  static const Duration pulseDuration = Duration(milliseconds: 1800);
  static const Duration expandDuration = Duration(milliseconds: 250);
  static const Duration statusSwitchDuration = Duration(milliseconds: 240);

  static const LinearGradient panelGradient = LinearGradient(
    colors: [bgStart, bgEnd],
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
  );

  static const List<BoxShadow> panelShadow = [
    BoxShadow(color: Color(0x3D4A0716), blurRadius: 16, offset: Offset(0, 6)),
    BoxShadow(color: Color(0x1F212142), blurRadius: 4, offset: Offset(0, 2)),
  ];

  static String formatTimeHHmm(DateTime? time) {
    if (time == null) return '';
    final local = time.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }
}

/// Thông tin người phản hồi SOS để hiển thị danh sách và tính số lượng chính xác.
class SosResponderInfo {
  const SosResponderInfo({
    required this.uid,
    required this.displayName,
    this.ackedAt,
  });

  final String uid;
  final String displayName;
  final DateTime? ackedAt;

  factory SosResponderInfo.fromMap(Map<String, dynamic> map) {
    final rawUid = (map['responderUid'] ?? map['uid'] ?? '').toString().trim();
    final rawName = (map['responderName'] ?? map['displayName'] ?? 'Thành viên')
        .toString()
        .trim();
    final rawTime = map['ackedAt'] ?? map['createdAt'];
    DateTime? parsed;
    if (rawTime is String && rawTime.isNotEmpty) {
      parsed = DateTime.tryParse(rawTime);
    } else if (rawTime is num) {
      parsed = DateTime.fromMillisecondsSinceEpoch(rawTime.toInt());
    }
    return SosResponderInfo(
      uid: rawUid,
      displayName: rawName.isEmpty ? 'Thành viên' : rawName,
      ackedAt: parsed,
    );
  }
}

/// Dữ liệu hiển thị đã chuẩn hóa cho khung cảnh báo SOS phía người nhận.
///
/// Tách biệt hoàn toàn khỏi logic `build()` và hỗ trợ cả hai trạng thái:
/// - A: Chỉ nhận được thông báo gia đình (`FamilyAlert`), chưa có chi tiết SOS.
/// - B: Đã nhận sự kiện SOS chi tiết (`SosEvent`).
class SosReceiverViewData {
  const SosReceiverViewData({
    required this.sosId,
    required this.heading,
    required this.senderName,
    this.senderUid,
    this.senderPhotoUrl,
    this.statusSubtitle = 'Đang cần trợ giúp',
    this.timestamp,
    this.batteryLevel,
    this.lat,
    this.lng,
    this.hasValidLocation = false,
    this.hasAudio = false,
    this.audioDurationSec,
    this.isPlayingAudio = false,
    this.responders = const [],
    this.currentUserUid,
    this.iAmResponding = false,
    this.canAck = false,
    this.isOnMapScreen = false,
    this.isDetailedSos = true,
    this.isSenderIdentityResolved = true,
    this.activeAlertsCount = 1,
    this.activeAlertIndex = 0,
  });

  final String sosId;
  final String heading;
  final String senderName;

  /// UID đã được xác thực từ máy chủ (tuyệt đối không suy đoán từ tên hiển thị).
  final String? senderUid;
  final String? senderPhotoUrl;
  final String statusSubtitle;
  final DateTime? timestamp;
  final int? batteryLevel;
  final double? lat;
  final double? lng;
  final bool hasValidLocation;
  final bool hasAudio;
  final int? audioDurationSec;
  final bool isPlayingAudio;
  final List<SosResponderInfo> responders;
  final String? currentUserUid;
  final bool iAmResponding;
  final bool canAck;
  final bool isOnMapScreen;
  final bool isDetailedSos;
  final bool isSenderIdentityResolved;
  final int activeAlertsCount;
  final int activeAlertIndex;

  bool get hasVerifiedCallerUid {
    final cleanUid = (senderUid ?? '').trim();
    if (cleanUid.isEmpty) return false;
    final myUid = (currentUserUid ?? '').trim();
    if (myUid.isNotEmpty && cleanUid == myUid) return false;
    return true;
  }

  /// Danh sách người hỗ trợ khác (không tính người dùng hiện tại).
  List<SosResponderInfo> get otherResponders {
    final myUid = (currentUserUid ?? '').trim();
    if (myUid.isEmpty) return responders;
    return responders
        .where((r) => r.uid.isEmpty || r.uid != myUid)
        .toList(growable: false);
  }

  String? get formattedCoordinates {
    if (!hasValidLocation || lat == null || lng == null) return null;
    return '${lat!.toStringAsFixed(6)}, ${lng!.toStringAsFixed(6)}';
  }
}

/// Icon SOS kèm hiệu ứng vòng sóng lan nhẹ chu kỳ 1.8 giây quanh icon.
///
/// Tự động tắt hiệu ứng khi thiết bị bật giảm chuyển động (`disableAnimations`).
class SosPulseIcon extends StatefulWidget {
  const SosPulseIcon({
    super.key,
    this.size = 24,
    this.containerSize = 36,
    this.icon = Icons.crisis_alert_rounded,
  });

  final double size;
  final double containerSize;
  final IconData icon;

  @override
  State<SosPulseIcon> createState() => _SosPulseIconState();
}

class _SosPulseIconState extends State<SosPulseIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: SosEmergencyTokens.pulseDuration,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (disableAnimations) {
      if (_controller.isAnimating) {
        _controller.stop();
        _controller.value = 0;
      }
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    return SizedBox(
      width: widget.containerSize,
      height: widget.containerSize,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (!disableAnimations)
            AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                final t = _controller.value;
                final scale = 0.72 + (0.48 * t);
                final opacity = (1.0 - t) * 0.42;
                return Transform.scale(
                  scale: scale,
                  child: Container(
                    width: widget.containerSize,
                    height: widget.containerSize,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Colors.white.withValues(alpha: opacity),
                        width: 2.0,
                      ),
                      color: Colors.white.withValues(alpha: opacity * 0.35),
                    ),
                  ),
                );
              },
            ),
          Container(
            width: widget.containerSize - 4,
            height: widget.containerSize - 4,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withValues(alpha: 0.16),
            ),
            alignment: Alignment.center,
            child: Icon(
              widget.icon,
              color: SosEmergencyTokens.textPrimary,
              size: widget.size,
            ),
          ),
        ],
      ),
    );
  }
}
