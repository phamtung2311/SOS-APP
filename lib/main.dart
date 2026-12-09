import 'dart:async';
import 'dart:ui';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/data/models/sos_event.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/constants.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/data/models/call_session.dart';
import 'package:sos_safe_family/data/models/chat_notification.dart';
import 'package:sos_safe_family/data/services/biometric_service.dart';
import 'package:sos_safe_family/data/services/notification_service.dart';
import 'package:sos_safe_family/data/services/ringtone_service.dart';
import 'package:sos_safe_family/presentation/screens/call_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_chat_screen.dart';
import 'package:sos_safe_family/presentation/screens/sos_countdown_screen.dart';
import 'package:sos_safe_family/presentation/screens/safety_map_screen.dart';
import 'package:sos_safe_family/presentation/screens/contacts_screen.dart';
import 'package:sos_safe_family/presentation/screens/safety_timeline_screen.dart';
import 'package:sos_safe_family/presentation/screens/profile_screen.dart';
import 'package:sos_safe_family/presentation/screens/chat_list_screen.dart';
export 'package:sos_safe_family/presentation/screens/safety_timeline_screen.dart' show AuditLogScreen;
import 'package:sos_safe_family/presentation/widgets/incoming_call_banner.dart';
import 'package:sos_safe_family/presentation/widgets/radar_sos_fab.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Firebase.initializeApp();
  } catch (e) {
    debugPrint('[Firebase] Khởi tạo bỏ qua hoặc ngoại lệ: $e');
  }
  runApp(const SOSFamilyApp());
}

class SOSFamilyApp extends StatefulWidget {
  const SOSFamilyApp({super.key});

  @override
  State<SOSFamilyApp> createState() => _SOSFamilyAppState();
}

class _SOSFamilyAppState extends State<SOSFamilyApp> with WidgetsBindingObserver {
  final AppState _state = AppState();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NotificationService.instance.initialize(
      onSelectNotification: (payload) {
        if (payload != null && payload.isNotEmpty) {
          final member = _state.familyMembers.firstWhere(
            (m) => m.id == payload,
            orElse: () => FamilyMemberItem(
              id: payload,
              name: 'Người thân',
              relation: 'Người thân',
              avatarColor: const Color(0xFF0084FF),
            ),
          );
          navigatorKey.currentState?.push(
            MaterialPageRoute(
              builder: (c) => FamilyChatScreen(
                memberName: member.displayName,
                memberId: member.id,
                peerEmail: member.email,
                peerPhotoUrl: member.photoUrl,
              ),
            ),
          );
        }
      },
    );
    // Kích hoạt cờ chống chụp màn hình nếu được cấu hình mặc định (bật trên Release mode để bảo vệ dữ liệu, cho phép chụp ảnh kiểm thử trên Debug mode)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (kReleaseMode && _state.flagSecureEnabled) {
        _state.setFlagSecure(true);
      }
      _state.initForegroundTask();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      _state.biometricService.onBackgrounded();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: _state,
      child: MaterialApp(
        navigatorKey: navigatorKey,
        title: 'SOS An Toàn Gia Đình',
        debugShowCheckedModeBanner: false,
        scrollBehavior: const MaterialScrollBehavior().copyWith(
          dragDevices: const {
            PointerDeviceKind.touch,
            PointerDeviceKind.mouse,
            PointerDeviceKind.trackpad,
            PointerDeviceKind.stylus,
          },
        ),
        theme: ThemeData(
          useMaterial3: true,
          scaffoldBackgroundColor: const Color(0xFFF5F7FA),
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFFE53935),
            brightness: Brightness.light,
          ),
        ),
        builder: (context, child) {
          return MessengerNotificationOverlay(
            child: child ?? const SizedBox.shrink(),
          );
        },
        home: const MainScreen(),
      ),
    );
  }
}

/// Apple iOS Native Top Bar (thay thế ZaloTopBar kiểu cũ).
/// Thiết kế chuẩn Apple: nền kính mờ (frosted glass blur 20), Cupertino search input,
/// hairline border 0.5dp, hỗ trợ dark/light mode và đảm bảo không overflow trên màn hình 320dp.
class ZaloTopBar extends StatelessWidget {
  const ZaloTopBar({super.key, required this.onSos, required this.onQr});

  final VoidCallback onSos;
  final VoidCallback onQr;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final iconColor = isDark ? Colors.white70 : const Color(0xFF3C3C43);

    return Material(
      color: Colors.transparent,
      child: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: Container(
            decoration: BoxDecoration(
              color: isDark
                  ? const Color(0xCC1C1C1E)
                  : Colors.white.withValues(alpha: 0.85),
              border: Border(
                bottom: BorderSide(
                  color: isDark
                      ? const Color(0x2EFFFFFF)
                      : const Color(0x1F000000),
                  width: 0.5,
                ),
              ),
            ),
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Container(
                        height: 36,
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0x24767680)
                              : const Color(0x1F767680),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          children: [
                            const SizedBox(width: 10),
                            Icon(
                              Icons.search_rounded,
                              color: isDark
                                  ? Colors.white60
                                  : const Color(0xFF8E8E93),
                              size: 20,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'Tìm kiếm gia đình',
                                style: TextStyle(
                                  color: isDark
                                      ? Colors.white60
                                      : const Color(0xFF8E8E93),
                                  fontSize: 14,
                                  fontWeight: FontWeight.w400,
                                  letterSpacing: -0.2,
                                ),
                                overflow: TextOverflow.ellipsis,
                                maxLines: 1,
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: onQr,
                      color: iconColor,
                      tooltip: 'Quét QR',
                      icon: const Icon(Icons.qr_code_scanner_rounded, size: 22),
                      visualDensity: VisualDensity.compact,
                    ),
                    IconButton(
                      onPressed: onSos,
                      color: iconColor,
                      tooltip: 'SOS khẩn cấp',
                      icon: const Icon(Icons.warning_amber_rounded, size: 22),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Lớp bọc hiển thị thông báo tin nhắn dạng floating banner kiểu Facebook Messenger
class MessengerNotificationOverlay extends StatefulWidget {
  final Widget child;

  const MessengerNotificationOverlay({super.key, required this.child});

  @override
  State<MessengerNotificationOverlay> createState() =>
      _MessengerNotificationOverlayState();
}

class _MessengerNotificationOverlayState
    extends State<MessengerNotificationOverlay> {
  Timer? _autoDismissTimer;
  IncomingChatNotification? _displayNotification;

  void _scheduleAutoDismiss(AppState appState) {
    _autoDismissTimer?.cancel();
    _autoDismissTimer = Timer(const Duration(milliseconds: 4500), () {
      if (mounted && appState.activeChatNotification != null) {
        appState.clearChatNotification();
      }
    });
  }

  void _openChat(AppState appState, IncomingChatNotification notification) {
    _autoDismissTimer?.cancel();
    appState.clearChatNotification();

    final nav = navigatorKey.currentState;
    if (nav != null) {
      nav.push(
        MaterialPageRoute(
          builder: (context) => FamilyChatScreen(
            memberName: notification.senderName,
            memberId: notification.senderUid,
            peerEmail: notification.peerEmail,
            peerPhotoUrl: notification.senderPhotoUrl,
          ),
        ),
      );
    }
  }

  @override
  void dispose() {
    _autoDismissTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appState = AppScope.of(context);
    final notification = appState.activeChatNotification;
    if (notification != null) {
      debugPrint('[MessengerOverlay] 🎨 build notification: ${notification.text}');
    }

    if (notification != null) {
      if (_displayNotification != notification) {
        _displayNotification = notification;
        _scheduleAutoDismiss(appState);
      }
    }

    final isVisible = notification != null && _displayNotification != null;

    return Stack(
      children: [
        widget.child,
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SafeArea(
            child: IgnorePointer(
              ignoring: !isVisible,
              child: AnimatedSlide(
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeOutBack,
                offset: isVisible ? Offset.zero : const Offset(0, -1.3),
                onEnd: () {
                  if (!isVisible && mounted) {
                    setState(() {
                      _displayNotification = null;
                    });
                  }
                },
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 280),
                  opacity: isVisible ? 1.0 : 0.0,
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    child: _displayNotification != null
                        ? _MessengerBannerCard(
                            notification: _displayNotification!,
                            onTap: () =>
                                _openChat(appState, _displayNotification!),
                            onDismiss: () {
                              _autoDismissTimer?.cancel();
                              appState.clearChatNotification();
                            },
                          )
                        : const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Thẻ thông báo nổi mang phong cách Facebook Messenger
class _MessengerBannerCard extends StatelessWidget {
  final IncomingChatNotification notification;
  final VoidCallback onTap;
  final VoidCallback onDismiss;

  const _MessengerBannerCard({
    required this.notification,
    required this.onTap,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      onVerticalDragEnd: (details) {
        if ((details.primaryVelocity ?? 0) < -80) {
          onDismiss();
        }
      },
      child: Material(
        color: Colors.transparent,
        elevation: 8,
        borderRadius: BorderRadius.circular(20),
        shadowColor: Colors.black.withValues(alpha: 0.35),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: const Color(0xFF0084FF).withValues(alpha: 0.2),
              width: 1.2,
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Avatar với Messenger badge màu xanh
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFF0084FF).withValues(alpha: 0.15),
                    ),
                    child: (notification.senderPhotoUrl != null &&
                            notification.senderPhotoUrl!.isNotEmpty)
                        ? Image.network(
                            notification.senderPhotoUrl!,
                            width: 46,
                            height: 46,
                            fit: BoxFit.cover,
                            loadingBuilder: (context, child, progress) {
                              if (progress == null) return child;
                              return Center(
                                child: Text(
                                  notification.senderName.isNotEmpty
                                      ? notification.senderName[0].toUpperCase()
                                      : '?',
                                  style: const TextStyle(
                                    color: Color(0xFF0084FF),
                                    fontWeight: FontWeight.bold,
                                    fontSize: 19,
                                  ),
                                ),
                              );
                            },
                            errorBuilder: (context, error, stackTrace) => Center(
                              child: Text(
                                notification.senderName.isNotEmpty
                                    ? notification.senderName[0].toUpperCase()
                                    : '?',
                                style: const TextStyle(
                                  color: Color(0xFF0084FF),
                                  fontWeight: FontWeight.bold,
                                  fontSize: 19,
                                ),
                              ),
                            ),
                          )
                        : Center(
                            child: Text(
                              notification.senderName.isNotEmpty
                                  ? notification.senderName[0].toUpperCase()
                                  : '?',
                              style: const TextStyle(
                                color: Color(0xFF0084FF),
                                fontWeight: FontWeight.bold,
                                fontSize: 19,
                              ),
                            ),
                          ),
                  ),
                  Positioned(
                    right: -2,
                    bottom: -2,
                    child: Container(
                      padding: const EdgeInsets.all(2),
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        shape: BoxShape.circle,
                      ),
                      child: Container(
                        width: 16,
                        height: 16,
                        decoration: const BoxDecoration(
                          color: Color(0xFF0084FF), // Facebook Messenger Blue
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.chat_bubble,
                          color: Colors.white,
                          size: 9,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 12),
              // Thông tin người gửi & nội dung tin nhắn
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            notification.senderName,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 14.5,
                              color: Color(0xFF1C1E21),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 5, vertical: 1),
                          decoration: BoxDecoration(
                            color:
                                const Color(0xFF0084FF).withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text(
                            'Messenger',
                            style: TextStyle(
                              fontSize: 10.5,
                              color: Color(0xFF0084FF),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      notification.text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        color: Color(0xFF4B4F56),
                        height: 1.25,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              // Nút đóng nhanh
              GestureDetector(
                onTap: onDismiss,
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade100,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.close_rounded,
                    size: 16,
                    color: Colors.grey.shade700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Hộp thoại nhập / đăng ký mã PIN dự phòng khi thiết bị không có cảm biến sinh trắc học.
Future<bool> _showPinFallbackDialog(
    BuildContext context, BiometricService biometricService) async {
  final hasPin = await biometricService.hasRegisteredPin();
  final pinController = TextEditingController();
  String? errorMessage;

  if (!context.mounted) return false;

  final bool? success = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            title: const Text('Bảo mật'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  hasPin
                      ? 'Nhập mã PIN 6 chữ số để xác thực mở khoá vùng riêng tư:'
                      : 'Thiết bị không hỗ trợ sinh trắc học. Vui lòng đăng ký mã PIN 6 chữ số để bảo vệ thông tin gia đình:',
                  style: const TextStyle(fontSize: 14),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: pinController,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  decoration: InputDecoration(
                    labelText: 'Mã PIN (6 chữ số)',
                    errorText: errorMessage,
                    border: const OutlineInputBorder(),
                    counterText: '',
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Hủy'),
              ),
              ElevatedButton(
                onPressed: () async {
                  final pin = pinController.text.trim();
                  if (pin.length != 6 || !RegExp(r'^\d{6}$').hasMatch(pin)) {
                    setDialogState(() {
                      errorMessage = 'Mã PIN phải đúng 6 chữ số';
                    });
                    return;
                  }
                  if (!hasPin) {
                    try {
                      await biometricService.registerPin(pin);
                      if (dialogContext.mounted) {
                        Navigator.of(dialogContext).pop(true);
                      }
                    } catch (e) {
                      setDialogState(() {
                        errorMessage = 'Lỗi đăng ký PIN: $e';
                      });
                    }
                  } else {
                    final ok = await biometricService.verifyPin(pin);
                    if (ok) {
                      if (dialogContext.mounted) {
                        Navigator.of(dialogContext).pop(true);
                      }
                    } else {
                      setDialogState(() {
                        errorMessage = 'Mã PIN không đúng. Vui lòng thử lại';
                      });
                    }
                  }
                },
                child: Text(hasPin ? 'Xác nhận' : 'Đăng ký PIN lần đầu'),
              ),
            ],
          );
        },
      );
    },
  );

  return success ?? false;
}

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int _selectedIndex = 0;
  Timer? _sosTimer;

  /// Cuộc gọi đến đang chờ người dùng xử lý (null = không có).
  CallSession? _incomingCall;
  final Set<String> _handledIncomingCallIds = <String>{};

  final List<Widget> _pages = const [
    ChatListScreen(),
    CircleScreen(),
    MapScreen(),
    ProfileScreen(),
  ];

  @override
  void initState() {
    super.initState();
    // Lắng nghe cuộc gọi đến (Firestore realtime listener — không polling).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final appState = AppScope.read(context);
      appState.startIncomingCallListener();
      _syncIncomingCall(appState);
    });
  }

  /// Đồng bộ cuộc gọi đến mới nhất từ AppState vào state cục bộ.
  ///
  /// Được gọi từ trong `build` nên phải trì hoãn `setState` sang frame kế
  /// tiếp — tránh "setState() called during build".
  void _syncIncomingCall(AppState appState) {
    appState.startIncomingCallListener();
    final calls = appState.incomingCalls;
    final latest = calls.isEmpty ? null : calls.first;
    final currentId = _incomingCall?.callId;
    if (latest?.callId == currentId) return;

    if (latest != null && !_handledIncomingCallIds.contains(latest.callId)) {
      // Đổ chuông cuộc gọi đến
      RingtoneService().playIncomingRingtone();

      // Tự động điều hướng tới CallScreen nhận cuộc gọi (bất kể đang ở màn hình nào)
      if (appState.activeCallSession?.callId != latest.callId) {
        _handledIncomingCallIds.add(latest.callId);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _openIncomingCall(appState, latest);
        });
      }
    } else if (latest == null) {
      // Dừng chuông khi không còn cuộc gọi đến nào
      RingtoneService().stop();
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _incomingCall = latest);
    });
  }

  Future<void> _openIncomingCall(AppState appState, CallSession session) async {
    await RingtoneService().stop();
    appState.adoptIncomingCall(session);
    await navigatorKey.currentState?.push(
      MaterialPageRoute(
        builder: (_) => CallScreen(session: session, isIncoming: true),
      ),
    );
    // Đã rời màn hình gọi -> bỏ banner cuộc gọi đến.
    if (mounted) setState(() => _incomingCall = null);
  }

  void _rejectIncomingCall(AppState appState, CallSession session) {
    RingtoneService().stop();
    appState.adoptIncomingCall(session);
    appState.rejectActiveCall();
    if (mounted) setState(() => _incomingCall = null);
  }

  Widget _buildNavItem({
    required int index,
    required IconData icon,
    required IconData activeIcon,
    required String label,
    required AppState appState,
  }) {
    final isSelected = _selectedIndex == index;
    const activeColor = AppColors.sosRed;
    const inactiveColor = AppColors.textSecondary;

    return Expanded(
      child: _DockNavItem(
        isSelected: isSelected,
        icon: icon,
        activeIcon: activeIcon,
        label: label,
        activeColor: activeColor,
        inactiveColor: inactiveColor,
        showBadge: index == 2 && appState.isSosActive,
        onTap: () => _handleNavTap(index, appState),
      ),
    );
  }

  /// Điều hướng tab theo nguyên tắc Emergency Bypass:
  /// - Tab 0 (Bản đồ): Zero Barrier — mở ngay lập tức, không bao giờ hỏi mật khẩu/vân tay.
  /// - Tab 1, 2, 3: Vùng nhạy cảm — xác thực sinh trắc học nếu tính năng đang bật và chưa mở trong phiên.
  Future<void> _handleNavTap(int index, AppState appState) async {
    if (index == _selectedIndex) return;

    if (index == 2) {
      appState.setSelectedNavIndex(2);
      setState(() => _selectedIndex = 2);
      return;
    }

    if (appState.sensitiveDataLockEnabled &&
        !appState.biometricService.isUnlockedThisSession) {
      final BiometricResult result =
          await appState.biometricService.authenticateSensitiveAccess(
        localizedReason:
            'Xác thực vân tay/mật khẩu để mở vùng riêng tư gia đình',
      );
      if (result.name == 'unavailableNeedsPin') {
        if (!mounted) return;
        final ok =
            await _showPinFallbackDialog(context, appState.biometricService);
        if (!ok) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content:
                    Text('Yêu cầu xác thực mã PIN để truy cập dữ liệu gia đình'),
                duration: Duration(seconds: 2),
              ),
            );
          }
          return;
        }
      } else if (result != BiometricResult.success) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Yêu cầu xác thực để truy cập dữ liệu gia đình'),
              duration: Duration(seconds: 2),
            ),
          );
        }
        return;
      }
    }

    if (mounted) {
      appState.setSelectedNavIndex(index);
      setState(() => _selectedIndex = index);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppScope.read(context),
      builder: (context, _) {
        final appState = AppScope.read(context);
        final targetIndex = appState.selectedNavIndex.clamp(0, _pages.length - 1);
        if (_selectedIndex != targetIndex) {
          _selectedIndex = targetIndex;
        }
        // AppState báo có cuộc gọi đến mới -> cập nhật banner.
        _syncIncomingCall(appState);
        return Scaffold(
          body: Stack(
            children: [
              SizedBox.expand(
                child: IndexedStack(
                  index: _selectedIndex,
                  children: _pages,
                ),
              ),
              // Nút Thông báo (Nhật ký) ở góc trên bên phải thanh tiêu đề.
              Positioned(
                top: 0,
                right: 16,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: _buildNotificationButton(context, appState),
                  ),
                ),
              ),
              // Banner cuộc gọi đến (nằm trên tất cả màn hình).
              if (_incomingCall != null)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: SafeArea(
                    bottom: false,
                    child: IncomingCallBanner(
                      session: _incomingCall!,
                      onAccept: () => _openIncomingCall(appState, _incomingCall!),
                      onReject: () => _rejectIncomingCall(appState, _incomingCall!),
                    ),
                  ),
                ),
              // Banner trạng thái khẩn cấp (nằm trên tất cả màn hình).
              if (appState.isSosActive)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: _SosEmergencyBanner(
                    appState: appState,
                    onOpenMap: () {
                      _handleNavTap(2, appState);
                      final active = appState.activeSos;
                      if (active != null) {
                        appState.focusLocation(LatLng(active.lat, active.lng));
                      }
                    },
                  ),
                ),
            ],
          ),
          bottomNavigationBar: _FloatingNavDock(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _buildNavItem(
                  index: 0,
                  icon: Icons.chat_bubble_outline_rounded,
                  activeIcon: Icons.chat_bubble_rounded,
                  label: AppConstants.navTabs[0],
                  appState: appState,
                ),
                _buildNavItem(
                  index: 1,
                  icon: Icons.contacts_outlined,
                  activeIcon: Icons.contacts_rounded,
                  label: AppConstants.navTabs[1],
                  appState: appState,
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6.0),
                  child: _buildSosFab(context, appState),
                ),
                _buildNavItem(
                  index: 2,
                  icon: Icons.map_outlined,
                  activeIcon: Icons.map,
                  label: AppConstants.navTabs[2],
                  appState: appState,
                ),
                _buildNavItem(
                  index: 3,
                  icon: Icons.person_outline_rounded,
                  activeIcon: Icons.person_rounded,
                  label: AppConstants.navTabs[3],
                  appState: appState,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Nút Thông báo (mở màn hình Nhật ký / Thông báo) ở góc trên bên phải.
  Widget _buildNotificationButton(BuildContext context, AppState appState) {
    final hasLogs = appState.auditLogs.isNotEmpty;
    return Tooltip(
      message: 'Thông báo & Nhật ký',
      child: Material(
        color: const Color(0x14007AFF),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const AuditLogScreen()),
            );
          },
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 36,
            height: 36,
            child: Stack(
              alignment: Alignment.center,
              children: [
                const Icon(
                  Icons.notifications_none_rounded,
                  size: 21,
                  color: Color(0xFF007AFF),
                ),
                if (hasLogs)
                  Positioned(
                    top: 7,
                    right: 8,
                    child: Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: AppColors.sosRed,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 1.2),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Nút SOS kiểu Radar đặt ở chính giữa thanh điều hướng dưới cùng.
  Widget _buildSosFab(BuildContext context, AppState appState) {
    return Transform.scale(
      scale: 0.84,
      child: RadarSosFab(
        isActive: appState.isSosActive,
        onTap: appState.isSosActive
            ? null
            : () {
                _showSosConfirmDialog(appState);
              },
      ),
    );
  }

  /// Hiển thị hộp thoại xác nhận gửi SOS khi người dùng bấm vào nút SOS.
  void _showSosConfirmDialog(AppState appState) {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Phát tín hiệu khẩn cấp'),
        content: const Text(
          'Bạn có chắc chắn muốn phát tín hiệu khẩn cấp (SOS) ngay lập tức không?',
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Hủy', style: TextStyle(color: Colors.grey)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.sosRed,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            onPressed: () async {
              Navigator.of(dialogContext).pop();
              
              final Position? position = appState.lastPosition;
              final LatLng fallback =
                  appState.currentLocation ?? const LatLng(21.0285, 105.8542);
              final double lat = position?.latitude ?? fallback.latitude;
              final double lng = position?.longitude ?? fallback.longitude;
              final bool mocked = position == null ? true : appState.isMockGps;

              try {
                await appState.activateSos(
                  lat: lat,
                  lng: lng,
                  isMocked: mocked,
                  senderName: appState.userProfile?.displayName ?? 'Chính chủ',
                );
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('⚠️ Lỗi gửi cảnh báo SOS lên máy chủ: $e'),
                      backgroundColor: const Color(0xFFD32F2F),
                    ),
                  );
                }
              }
            },
            child: const Text('Xác nhận gửi'),
          ),
        ],
      ),
    );
  }
}

/// Thanh điều hướng dạng "Dock" nổi — thay thế `BottomAppBar` cũ.
///
/// Đặc điểm thiết kế:
/// - Nổi cách đáy màn hình 16dp, bo góc 28dp.
/// - Nền trắng mờ (opacity 0.96) + viền vi tế + đổ bóng sâu mềm mại.
/// - Giữ nguyên nguyên tắc **Emergency Bypass**: Tab 0 (Bản đồ) mở tức thì
///   không rào cản; các Tab 1, 2, 3 yêu cầu xác thực sinh trắc học nếu đã bật
///   (logic nằm ở `_handleNavTap` — Dock chỉ là lớp trình bày).
class _FloatingNavDock extends StatelessWidget {
  const _FloatingNavDock({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Container(
          height: 68,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.96),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: AppColors.borderLight, width: 1),
            boxShadow: AppColors.dockShadow,
          ),
          clipBehavior: Clip.antiAlias,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Một mục điều hướng trong Dock: icon + chuyển màu mượt mà, có hiệu ứng
/// đệm nhấn tinh tế khi được chọn.
class _DockNavItem extends StatefulWidget {
  const _DockNavItem({
    required this.isSelected,
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.activeColor,
    required this.inactiveColor,
    required this.onTap,
    this.showBadge = false,
  });

  final bool isSelected;
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final Color activeColor;
  final Color inactiveColor;
  final VoidCallback onTap;
  final bool showBadge;

  @override
  State<_DockNavItem> createState() => _DockNavItemState();
}

class _DockNavItemState extends State<_DockNavItem> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.isSelected;
    final color = selected ? widget.activeColor : widget.inactiveColor;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _pressed ? 0.92 : 1.0,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          margin: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
          decoration: BoxDecoration(
            gradient: selected
                ? LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      widget.activeColor.withValues(alpha: 0.15),
                      widget.activeColor.withValues(alpha: 0.08),
                    ],
                  )
                : null,
            borderRadius: BorderRadius.circular(22),
            border: selected
                ? Border.all(
                    color: widget.activeColor.withValues(alpha: 0.20),
                    width: 1.0,
                  )
                : null,
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: widget.activeColor.withValues(alpha: 0.12),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    transitionBuilder: (child, animation) => ScaleTransition(
                      scale: animation,
                      child: FadeTransition(opacity: animation, child: child),
                    ),
                    child: Icon(
                      selected ? widget.activeIcon : widget.icon,
                      key: ValueKey<bool>(selected),
                      color: color,
                      size: 23,
                    ),
                  ),
                  const SizedBox(height: 2),
                  AnimatedDefaultTextStyle(
                    duration: const Duration(milliseconds: 220),
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: color,
                    ),
                    child: Text(
                      widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              if (widget.showBadge)
                Positioned(
                  top: 2,
                  right: 6,
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: const BoxDecoration(
                      color: AppColors.sosRed,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Banner khẩn cấp thiết kế theo phong cách Apple Dynamic Island / Floating Notification Pill.
///
/// Nổi trên đỉnh ứng dụng với kính mờ mỏng (frosted glass), bo tròn 22dp, đổ bóng mềm
/// và phân tầng thị giác tương phản cao. Bảo toàn 100% các chuỗi text định danh, sự kiện
/// và widget type `SosEmergencyBanner` / `_SosEmergencyBanner`.
class SosEmergencyBanner extends StatelessWidget {
  const SosEmergencyBanner({
    super.key,
    required this.appState,
    this.onOpenMap,
  });

  final AppState appState;
  final VoidCallback? onOpenMap;

  String _formatTime(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final SosEvent? active = appState.activeSos;
    if (active == null || active.isResolved || !appState.isSosActive) {
      return const SizedBox.shrink();
    }

    final bool isSender = appState.isMySos;
    final Color baseColor = isSender
        ? const Color(0xFFB71C1C).withValues(alpha: 0.94)
        : const Color(0xFFC62828).withValues(alpha: 0.94);
    final Color glowColor = isSender
        ? const Color(0xFFB71C1C)
        : const Color(0xFFC62828);

    return SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
        child: Container(
          decoration: BoxDecoration(
            color: baseColor,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.22),
              width: 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.18),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
              BoxShadow(
                color: glowColor.withValues(alpha: 0.35),
                blurRadius: 12,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
            child: isSender
                ? _buildSenderPill(context, active)
                : _buildReceiverPill(context, active),
          ),
        ),
      ),
    );
  }

  Widget _buildSenderPill(BuildContext context, SosEvent active) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.18),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.warning_amber_rounded,
                  color: Colors.white,
                  size: 20,
                ),
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'TRẠNG THÁI KHẨN CẤP ĐANG BẬT',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 12.5,
                    letterSpacing: 0.5,
                  ),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Padding(
            padding: const EdgeInsets.only(left: 40),
            child: Text(
              appState.isSosDelivered
                  ? 'Đã mã hóa E2EE • Đã gửi tới gia đình lúc ${_formatTime(active.timestamp)}'
                  : appState.sosError != null
                      ? '⚠️ Chưa gửi được tới máy chủ (Đang lưu cục bộ)'
                      : 'Đã mã hóa E2EE • Đang gửi tới gia đình…',
              style: TextStyle(
                color: appState.sosError != null
                    ? const Color(0xFFFFCDD2)
                    : Colors.white.withValues(alpha: 0.82),
                fontSize: 11,
                fontWeight: appState.sosError != null
                    ? FontWeight.bold
                    : FontWeight.normal,
              ),
            ),
          ),
          if (appState.isRecordingSosAudio || active.hasAudio)
            Padding(
              padding: const EdgeInsets.only(left: 40, top: 3),
              child: Text(
                appState.isRecordingSosAudio
                    ? '🎙️ Đang ghi âm khẩn cấp 15s (mã hóa E2EE)...'
                    : '🎙️ Đã đính kèm bản ghi âm ${active.audioDurationSec ?? 15}s (E2EE)',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.92),
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(left: 40),
            child: FilledButton.icon(
              onPressed: () async {
                try {
                  await appState.resolveSos();
                } catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('❌ Lỗi cập nhật trạng thái an toàn: $e'),
                        backgroundColor: const Color(0xFFD32F2F),
                      ),
                    );
                  }
                }
              },
              icon: const Icon(Icons.check_rounded, size: 15),
              label: const Text(
                'TÔI ĐÃ AN TOÀN',
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 11,
                  letterSpacing: 0.5,
                ),
              ),
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFFB71C1C),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                minimumSize: const Size(0, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                elevation: 0,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReceiverPill(BuildContext context, SosEvent active) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.18),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.warning_rounded,
                  color: Colors.white,
                  size: 20,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '⚠️ ${active.senderName.toUpperCase()} GỬI SOS',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w900,
                    fontSize: 13,
                    letterSpacing: 0.4,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Padding(
            padding: const EdgeInsets.only(left: 40),
            child: Text(
              'Tọa độ: ${active.lat.toStringAsFixed(4)}, ${active.lng.toStringAsFixed(4)} • Pin: ${active.batteryLevel != null ? "${active.batteryLevel}%" : "—"} lúc ${_formatTime(active.timestamp)}',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.82),
                fontSize: 11,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(left: 40),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                FilledButton.icon(
                  onPressed: onOpenMap,
                  icon: const Icon(Icons.map_rounded, size: 14),
                  label: const Text(
                    'Mở bản đồ',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 11),
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: const Color(0xFFC62828),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    minimumSize: const Size(0, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    elevation: 0,
                  ),
                ),
                if (appState.hasIncomingSosAudio)
                  FilledButton.icon(
                    onPressed: () {
                      if (appState.isPlayingSosAudio) {
                        appState.stopIncomingSosAudio();
                      } else {
                        appState.playIncomingSosAudio();
                      }
                    },
                    icon: Icon(
                      appState.isPlayingSosAudio
                          ? Icons.stop_rounded
                          : Icons.mic_rounded,
                      size: 14,
                    ),
                    label: Text(
                      appState.isPlayingSosAudio
                          ? 'Dừng phát'
                          : 'Nghe ghi âm (${appState.incomingSosAudioDurationSec ?? 15}s)',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 11,
                      ),
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white.withValues(alpha: 0.2),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      elevation: 0,
                    ),
                  ),
                OutlinedButton.icon(
                  onPressed: () => appState.dismissIncomingSos(),
                  icon: const Icon(
                    Icons.check_circle_outline_rounded,
                    size: 14,
                    color: Colors.white,
                  ),
                  label: const Text(
                    'Tôi đã hỗ trợ',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 11,
                      color: Colors.white,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(
                      color: Colors.white.withValues(alpha: 0.65),
                      width: 1.0,
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    minimumSize: const Size(0, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

typedef _SosEmergencyBanner = SosEmergencyBanner;

