import 'dart:async';
import 'dart:ui';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/core/backend_config.dart';
import 'package:sos_safe_family/core/constants.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/core/theme/app_theme.dart';
import 'package:sos_safe_family/data/models/call_session.dart';
import 'package:sos_safe_family/data/models/chat_notification.dart';
import 'package:sos_safe_family/data/services/location_share_service.dart';
import 'package:sos_safe_family/data/services/notification_service.dart';
import 'package:sos_safe_family/data/services/pinned_http_client.dart';
import 'package:sos_safe_family/data/services/ringtone_service.dart';
import 'package:sos_safe_family/data/services/native_security_service.dart';
import 'package:sos_safe_family/data/services/secure_storage_service.dart';
import 'package:sos_safe_family/presentation/screens/call_screen.dart';
import 'package:sos_safe_family/presentation/screens/chat_list_screen.dart';
import 'package:sos_safe_family/presentation/screens/fall_crash_countdown_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_chat_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_management_screen.dart';
import 'package:sos_safe_family/presentation/screens/family_tasks_screen.dart';
import 'package:sos_safe_family/presentation/screens/grandparent_home_screen.dart';
import 'package:sos_safe_family/presentation/screens/profile_screen.dart';
import 'package:sos_safe_family/presentation/screens/safety_map_screen.dart';
import 'package:sos_safe_family/presentation/screens/sos_countdown_screen.dart';
import 'package:sos_safe_family/presentation/widgets/emergency_panel.dart';
import 'package:sos_safe_family/presentation/widgets/incoming_call_banner.dart';
import 'package:sos_safe_family/presentation/widgets/radar_sos_fab.dart';
import 'package:sos_safe_family/presentation/widgets/safety_hub_sheet.dart';
import 'package:sos_safe_family/presentation/widgets/sos/sos_emergency_banner.dart';

export 'package:sos_safe_family/presentation/screens/safety_timeline_screen.dart'
    show AuditLogScreen;
export 'package:sos_safe_family/presentation/widgets/sos/sos_emergency_banner.dart'
    show SosEmergencyBanner;

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

@pragma('vm:entry-point')
Future<void> handleBackgroundPush(RemoteMessage message) async {
  // Android already displays the push. Do not create a second notification.
  await NotificationService.instance.reconcile(message.notification?.android?.tag);
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  installPinnedBackendHttpOverrides(
    pinningServiceProvider: BackendConfig.createBackendPinningService,
  );
  final productionConfigError = BackendConfig.checkProductionReadiness();
  if (productionConfigError != null) {
    runApp(
      ProductionSecurityConfigBlockedApp(message: productionConfigError),
    );
    return;
  }
  try {
    await Firebase.initializeApp();
    FirebaseMessaging.onBackgroundMessage(handleBackgroundPush);
  } catch (e) {
    debugPrint('[Firebase] Khởi tạo bỏ qua hoặc ngoại lệ: $e');
  }
  try {
    final desired = await SecureStorageService()
            .getFlagSecureEnabled()
            .timeout(const Duration(seconds: 3)) ??
        kReleaseMode;
    await const NativeSecurityService().setFlagSecure(desired);
  } catch (_) {}
  runApp(const SOSFamilyApp());
}

/// Màn hình khóa bảo mật Fail-Closed khi bản Release thiếu cấu hình HTTPS hoặc
/// Certificate Pinning bắt buộc, thay vì âm thầm fallback sang HTTP.
class ProductionSecurityConfigBlockedApp extends StatelessWidget {
  const ProductionSecurityConfigBlockedApp({
    super.key,
    required this.message,
  });

  final String message;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: const Color(0xFF121826),
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const Icon(
                    Icons.gpp_bad_rounded,
                    color: Color(0xFFEF4444),
                    size: 64,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Chặn Khởi Động Bảo Mật (Fail-Closed)',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Color(0xFFD1D5DB),
                      fontSize: 14,
                      height: 1.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SOSFamilyApp extends StatefulWidget {
  const SOSFamilyApp({super.key});

  @override
  State<SOSFamilyApp> createState() => _SOSFamilyAppState();
}

class _SOSFamilyAppState extends State<SOSFamilyApp> {
  final AppState _state = AppState();
  bool _isFallCrashScreenOpen = false;

  @override
  void initState() {
    super.initState();
    _state.onFallCrashCountdownRequested = (event) {
      if (!mounted || _isFallCrashScreenOpen) return;
      final nav = navigatorKey.currentState;
      if (nav == null) return;
      _isFallCrashScreenOpen = true;
      nav
          .push(
            MaterialPageRoute<void>(
              builder: (_) => const FallCrashCountdownScreen(),
            ),
          )
          .whenComplete(() {
            _isFallCrashScreenOpen = false;
          });
    };
    _state.onPushTabRequested = () {
      if (mounted && !_isFallCrashScreenOpen && _state.isSensitiveSessionUnlocked &&
          _state.activeCallSession == null && _state.activeSos == null) {
        navigatorKey.currentState?.popUntil((route) => route.isFirst);
      }
    };
    NotificationService.instance.initialize(
      onSelectNotification: (payload) {
        if (payload == null || payload.isEmpty) return;

        // 1. Nhấn thông báo rời vùng an toàn -> mở thẳng Bản đồ & định vị con.
        if (payload.startsWith('geofence:')) {
          final targetUid = payload.substring('geofence:'.length).trim();
          navigatorKey.currentState?.popUntil((route) => route.isFirst);
          _state.setSelectedNavIndex(2);
          final alert = _state.lastGeofenceAlert;
          if (alert != null &&
              (alert.uid == targetUid || targetUid.isEmpty) &&
              (alert.lat != 0 || alert.lng != 0)) {
            _state.focusLocation(
              LatLng(alert.lat, alert.lng),
              memberId: targetUid.isNotEmpty ? targetUid : alert.uid,
            );
          } else if (targetUid.isNotEmpty) {
            final member = _state.findMemberById(targetUid);
            if (member?.location != null) {
              _state.focusLocation(member!.location!, memberId: member.id);
            }
          }
          return;
        }

        // 2. Nhấn thông báo khẩn cấp SOS -> mở thẳng Bản đồ & định vị điểm SOS.
        if (payload.startsWith('sos:')) {
          navigatorKey.currentState?.popUntil((route) => route.isFirst);
          _state.setSelectedNavIndex(2);
          final active = _state.activeSos;
          if (active != null && (active.lat != 0 || active.lng != 0)) {
            _state.focusLocation(LatLng(active.lat, active.lng));
          }
          return;
        }

        // 2b. Nhấn thông báo lời mời gia đình -> mở thẳng tab Gia đình.
        if (payload.startsWith('family_invite:')) {
          navigatorKey.currentState?.popUntil((route) => route.isFirst);
          _state.setSelectedNavIndex(1);
          return;
        }

        // 2c. Nhấn thông báo sự kiện gia đình -> việc nhà mở FamilyTasksScreen,
        // các cảnh báo khác mở màn hình Thông báo gia đình.
        if (payload.startsWith('family_alert:')) {
          final alertId = payload.substring('family_alert:'.length).trim();
          final matched = _state.familyAlerts
              .where((a) => a.id == alertId)
              .firstOrNull;
          if (matched != null &&
              (matched.isTaskAssigned || matched.isTaskDone)) {
            navigatorKey.currentState?.push(
              MaterialPageRoute(builder: (_) => const FamilyTasksScreen()),
            );
          } else {
            navigatorKey.currentState?.push(
              MaterialPageRoute(builder: (_) => const FamilyAlertsScreen()),
            );
          }
          return;
        }

        // 3. Nhấn thông báo tin nhắn chat E2EE -> mở phòng chat nhóm
        // gia đình (cả nhà dùng chung một phòng, không chat 1-1).
        navigatorKey.currentState?.push(
          MaterialPageRoute(
            builder: (c) => FamilyChatScreen.familyGroup(
              familyId: _state.myFamily?.id,
              familyName: _state.myFamily?.name,
            ),
          ),
        );
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _state.initForegroundTask();
    });
  }

  @override
  void dispose() {
    _state.onFallCrashCountdownRequested = null;
    _state.onPushTabRequested = null;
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
        theme: AppTheme.lightTheme,
        darkTheme: AppTheme.darkTheme,
        themeMode: ThemeMode.system,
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
    if (notification.isFamilyInvitation) {
      nav?.popUntil((route) => route.isFirst);
      appState.setSelectedNavIndex(1);
      return;
    }
    if (notification.isFamilyAlert) {
      nav?.push(MaterialPageRoute(builder: (_) => const FamilyAlertsScreen()));
      return;
    }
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
      debugPrint(
        '[MessengerOverlay] 🎨 build notification: ${notification.text}',
      );
    }

    if (notification != null) {
      if (_displayNotification != notification) {
        _displayNotification = notification;
        _scheduleAutoDismiss(appState);
      }
    }

    final hasActiveEmergency =
        appState.isSosActive || appState.pendingEmergency != null;
    // Không để thông báo chat hoặc thông báo thông thường ghi đè cảnh báo khẩn cấp.
    final isVisible =
        !hasActiveEmergency &&
        notification != null &&
        _displayNotification != null;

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
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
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
        // Banner khẩn cấp SOS toàn cục — luôn nổi trên mọi màn hình (kể cả khi đang mở phòng chat).
        if (!appState.isSosActive && appState.pendingEmergency != null)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: FamilyEmergencyPanel(
              alert: appState.pendingEmergency!,
              appState: appState,
              navigatorKey: navigatorKey,
              onDetails: () {
                final alert = appState.pendingEmergency;
                final nav = navigatorKey.currentState;
                if (alert == null || nav == null) return;
                appState.hideEmergencyNotice(alert.id);
                nav.push(
                  MaterialPageRoute<void>(
                    builder: (_) => const FamilyAlertsScreen(),
                  ),
                );
              },
            ),
          ),
        if (appState.isSosActive)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Material(
              type: MaterialType.transparency,
              child: SosEmergencyBanner(
                appState: appState,
                navigatorKey: navigatorKey,
                onOpenMap: () {
                  navigatorKey.currentState?.popUntil((route) => route.isFirst);
                  appState.setSelectedNavIndex(2);
                  final active = appState.activeSos;
                  if (active != null && active.hasValidLocation) {
                    final targetMemberId = !appState.isMySos
                        ? appState.activeSosSenderUid
                        : null;
                    appState.focusLocation(
                      LatLng(active.lat, active.lng),
                      memberId: targetMemberId,
                      isolateMember:
                          targetMemberId != null && targetMemberId.isNotEmpty,
                    );
                  }
                },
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
                    child: Builder(
                      builder: (context) {
                        final resolvedSenderUrl = BackendConfig.resolvePhotoUrl(
                          notification.senderPhotoUrl,
                        );
                        if (resolvedSenderUrl.isNotEmpty) {
                          return Image.network(
                            resolvedSenderUrl,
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
                            errorBuilder: (context, error, stackTrace) =>
                                Center(
                                  child: Text(
                                    notification.senderName.isNotEmpty
                                        ? notification.senderName[0]
                                              .toUpperCase()
                                        : '?',
                                    style: const TextStyle(
                                      color: Color(0xFF0084FF),
                                      fontWeight: FontWeight.bold,
                                      fontSize: 19,
                                    ),
                                  ),
                                ),
                          );
                        }
                        return Center(
                          child: notification.isFamilyInvitation
                              ? const Icon(
                                  Icons.mark_email_unread_rounded,
                                  color: Color(0xFF0084FF),
                                  size: 22,
                                )
                              : notification.isFamilyAlert
                              ? const Icon(
                                  Icons.notifications_active_rounded,
                                  color: Color(0xFF0084FF),
                                  size: 22,
                                )
                              : Text(
                                  notification.senderName.isNotEmpty
                                      ? notification.senderName[0]
                                            .toUpperCase()
                                      : '?',
                                  style: const TextStyle(
                                    color: Color(0xFF0084FF),
                                    fontWeight: FontWeight.bold,
                                    fontSize: 19,
                                  ),
                                ),
                        );
                      },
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
                        child: Icon(
                          notification.isFamilyInvitation
                              ? Icons.people_rounded
                              : notification.isFamilyAlert
                              ? Icons.notifications_rounded
                              : Icons.chat_bubble,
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
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0084FF)
                                .withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text(
                            'Tin nhắn gia đình',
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

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  // Giao diện kiểu Bump: bản đồ là màn hình chính khi mở app.
  int _selectedIndex = 2;
  bool _isSosCountdownOpen = false;
  bool _isTriggeringSos = false;
  bool _preferStandardMap = false;

  /// Cuộc gọi đến đang chờ người dùng xử lý (null = không có).
  CallSession? _incomingCall;
  final Set<String> _handledIncomingCallIds = <String>{};

  final List<Widget> _pages = const [
    ChatListScreen(),
    FamilyManagementScreen(),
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
    final palette = AppPalette.of(context);
    final activeColor = palette.accent;
    final inactiveColor = palette.textSecondary;

    return Expanded(
      child: _BottomNavItem(
        isSelected: isSelected,
        icon: icon,
        activeIcon: activeIcon,
        label: label,
        activeColor: activeColor,
        inactiveColor: inactiveColor,
        showBadge:
            (index == 1 && appState.incomingFamilyInvitations.isNotEmpty) ||
            (index == 2 &&
                (appState.isSosActive ||
                    (appState.lastGeofenceAlert?.isExit ?? false))),
        onTap: () => _handleNavTap(index, appState),
      ),
    );
  }

  /// Điều hướng trực tiếp giữa các tab mà không yêu cầu mã PIN khóa ứng dụng.
  void _handleNavTap(int index, AppState appState) {
    if (index == _selectedIndex) return;
    appState.setSelectedNavIndex(index);
    setState(() => _selectedIndex = index);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppScope.read(context),
      builder: (context, _) {
        final appState = AppScope.read(context);
        final targetIndex = appState.selectedNavIndex.clamp(
          0,
          _pages.length - 1,
        );
        if (_selectedIndex != targetIndex) {
          _selectedIndex = targetIndex;
        }
        // AppState báo có cuộc gọi đến mới -> cập nhật banner.
        _syncIncomingCall(appState);
        final forcedNotice = appState.forcedSecurityNotice;
        if (forcedNotice != null && forcedNotice.isNotEmpty) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            appState.clearForcedSecurityNotice();
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Row(
                  children: [
                    const Icon(
                      Icons.security_rounded,
                      color: Colors.white,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(child: Text(forcedNotice)),
                  ],
                ),
                backgroundColor: const Color(0xFFB91C1C),
                duration: const Duration(seconds: 6),
              ),
            );
          });
        }
        return Scaffold(
          extendBody: true,
          body: Stack(
            children: [
              SizedBox.expand(
                child: IndexedStack(
                  index: _selectedIndex,
                  children: [
                    _pages[0],
                    _pages[1],
                    (appState.isGrandparentMode && !_preferStandardMap)
                        ? GrandparentHomeScreen(
                            showStandardViewAction: true,
                            onOpenStandardView: () {
                              if (mounted) {
                                setState(() => _preferStandardMap = true);
                              }
                            },
                          )
                        : _pages[2],
                    _pages[3],
                  ],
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
                      onAccept: () =>
                          _openIncomingCall(appState, _incomingCall!),
                      onReject: () =>
                          _rejectIncomingCall(appState, _incomingCall!),
                    ),
                  ),
                ),

              // Banner cảnh báo gia đình realtime khi đang ở tab khác (không ghi đè cảnh báo SOS).
              if (_selectedIndex != 2 &&
                  !appState.isSosActive &&
                  appState.pendingEmergency == null &&
                  appState.lastFamilyAlertBanner != null)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                      child: Material(
                        color: const Color(0xFFFEF2F2),
                        elevation: 4,
                        borderRadius: BorderRadius.circular(14),
                        child: ListTile(
                          leading: const Icon(
                            Icons.warning_amber_rounded,
                            color: Color(0xFFDC2626),
                          ),
                          title: Text(
                            appState.lastFamilyAlertBanner!.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF991B1B),
                            ),
                          ),
                          subtitle: Text(
                            appState.lastFamilyAlertBanner!.body,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: IconButton(
                            icon: const Icon(Icons.close_rounded),
                            onPressed: appState.clearFamilyAlertBanner,
                          ),
                          onTap: () {
                            appState.clearFamilyAlertBanner();
                            navigatorKey.currentState?.push(
                              MaterialPageRoute<void>(
                                builder: (_) => const FamilyAlertsScreen(),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              // Banner cảnh báo rời vùng an toàn toàn cục (đỏ nhấp nháy gấp gáp) khi đang ở tab khác ngoài Bản đồ.
              if (_selectedIndex != 2 &&
                  !appState.isSosActive &&
                  appState.pendingEmergency == null &&
                  appState.lastGeofenceAlert != null &&
                  appState.lastGeofenceAlert!.isExit)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                      child: _UrgentGeofenceBanner(
                        alert: appState.lastGeofenceAlert!,
                        onViewMap: () {
                          final alert = appState.lastGeofenceAlert;
                          RingtoneService().stopSafeZoneAlarm();
                          _handleNavTap(2, appState);
                          if (alert != null &&
                              (alert.lat != 0 || alert.lng != 0)) {
                            appState.focusLocation(
                              LatLng(alert.lat, alert.lng),
                              memberId: alert.uid,
                            );
                          }
                        },
                        onDismiss: appState.dismissGeofenceAlert,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          floatingActionButton: _buildSosFab(context, appState),
          floatingActionButtonLocation: const _ElevatedCenterSosFabLocation(),
          bottomNavigationBar: _FlatBottomNavBar(
            child: Row(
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
                  icon: Icons.people_outline_rounded,
                  activeIcon: Icons.people_rounded,
                  label: AppConstants.navTabs[1],
                  appState: appState,
                ),
                // Chừa khoảng giữa cân đối cho nút SOS tròn đỏ lớn 72dp.
                const SizedBox(width: 80),
                _buildNavItem(
                  index: 2,
                  icon: Icons.explore_outlined,
                  activeIcon: Icons.explore_rounded,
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

  /// Nút SOS tròn đỏ to nhất ở chính giữa thanh điều hướng Xanh đêm.
  /// Giữ nguyên cơ chế kích hoạt:
  /// - Chạm: mở bảng Công cụ an toàn (có nút Phát SOS 3-2-1 ở đầu bảng).
  /// - Nhấn giữ: vào thẳng đếm ngược SOS 3-2-1.
  Widget _buildSosFab(BuildContext context, AppState appState) {
    final disabled = appState.isSosActive || _isTriggeringSos;
    return RadarSosFab(
      isActive: appState.isSosActive,
      hubMode: false,
      onTap: () => showSafetyHubSheet(
        context: context,
        appState: appState,
        onTriggerSos: () => _openSosCountdown(appState),
      ),
      onLongPressStart: disabled ? null : (_) => _openSosCountdown(appState),
    );
  }

  /// Mở màn hình đếm ngược 3-2-1 trước khi phát tín hiệu SOS (chống bấm nhầm).
  void _openSosCountdown(AppState appState) {
    if (_isSosCountdownOpen || _isTriggeringSos || appState.isSosActive) return;
    _isSosCountdownOpen = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => SosCountdownScreen(
        onConfirm: () {
          Navigator.of(dialogContext).pop();
          _isSosCountdownOpen = false;
          _isTriggeringSos = true;
          unawaited(_triggerSos(appState));
        },
        onCancel: () {
          Navigator.of(dialogContext).pop();
          _isSosCountdownOpen = false;
        },
      ),
    ).whenComplete(() {
      _isSosCountdownOpen = false;
    });
  }

  Future<void> _triggerSos(AppState appState) async {
    final Position? position = appState.lastPosition;
    final LatLng fallback =
        appState.currentLocation ?? const LatLng(21.0285, 105.8542);
    final double lat = position?.latitude ?? fallback.latitude;
    final double lng = position?.longitude ?? fallback.longitude;
    final bool mocked = position == null ? true : appState.isMockGps;

    _isTriggeringSos = true;
    try {
      await appState.activateSos(
        lat: lat,
        lng: lng,
        isMocked: mocked,
        senderName: appState.userProfile?.displayName ?? 'Chính chủ',
      );
    } catch (e) {
      if (mounted) {
        final needsFamily = appState.sosNeedsFamily;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(
                  Icons.warning_amber_rounded,
                  color: Colors.white,
                  size: 18,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    needsFamily
                        ? 'Hãy tạo hoặc tham gia gia đình trước khi gửi SOS để người thân nhận được cảnh báo'
                        : 'Lỗi gửi cảnh báo SOS lên máy chủ: $e',
                  ),
                ),
              ],
            ),
            backgroundColor: const Color(0xFFD32F2F),
            action: needsFamily
                ? SnackBarAction(
                    label: 'Tạo gia đình',
                    textColor: Colors.white,
                    onPressed: () => appState.setSelectedNavIndex(1),
                  )
                : null,
            duration: Duration(seconds: needsFamily ? 8 : 4),
          ),
        );
        if (needsFamily) appState.setSelectedNavIndex(1);
      }
    } finally {
      _isTriggeringSos = false;
    }
  }
}

/// Định vị nút SOS tròn đỏ to nhất (72dp) ở chính giữa thanh điều hướng.
class _ElevatedCenterSosFabLocation extends FloatingActionButtonLocation {
  const _ElevatedCenterSosFabLocation();

  @override
  Offset getOffset(ScaffoldPrelayoutGeometry scaffoldGeometry) {
    final double fabX =
        (scaffoldGeometry.scaffoldSize.width -
            scaffoldGeometry.floatingActionButtonSize.width) /
        2.0;
    final double fabY = scaffoldGeometry.contentBottom - 22.0;
    return Offset(fabX, fabY);
  }
}

/// Thanh Điều Hướng Xanh Đêm `#17324D` — phong cách "Ngọn đèn nhà".
class _FlatBottomNavBar extends StatelessWidget {
  const _FlatBottomNavBar({required this.child});

  final Widget child;

  static const Key navBarKey = Key('flat_bottom_nav_bar');

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: Container(
          key: navBarKey,
          height: 74,
          decoration: BoxDecoration(
            color: palette.navBar,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: palette.border, width: 1.1),
            boxShadow: AppColors.dockShadow,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Một mục điều hướng trong Floating Pill Dock V2:
/// tab đang chọn có nền viên thuốc xanh nhạt `#EFF6FF`, icon đậm `#2563EB` và chữ `w700`.
/// Banner cảnh báo rời vùng an toàn kiểu gấp gáp: nền đỏ đậm nhấp nháy nhịp 650ms.
class _UrgentGeofenceBanner extends StatefulWidget {
  const _UrgentGeofenceBanner({
    required this.alert,
    required this.onViewMap,
    required this.onDismiss,
  });

  final GeofenceAlertEvent alert;
  final VoidCallback onViewMap;
  final VoidCallback onDismiss;

  @override
  State<_UrgentGeofenceBanner> createState() => _UrgentGeofenceBannerState();
}

class _UrgentGeofenceBannerState extends State<_UrgentGeofenceBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseCtrl;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _pulseCtrl,
      builder: (context, _) {
        final t = _pulseCtrl.value;
        final bgStart = Color.lerp(
          const Color(0xFF991B1B),
          const Color(0xFFDC2626),
          t,
        )!;
        final bgEnd = Color.lerp(
          const Color(0xFFDC2626),
          const Color(0xFFEF4444),
          t,
        )!;
        return Material(
          color: Colors.transparent,
          elevation: 8,
          borderRadius: BorderRadius.circular(16),
          shadowColor: const Color(0xFFDC2626).withValues(alpha: 0.45),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [bgStart, bgEnd]),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.45 + 0.45 * t),
                width: 1.6,
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.warning_amber_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'CẢNH BÁO RỜI VÙNG AN TOÀN',
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 10.5,
                          letterSpacing: 0.6,
                          color: Color(0xFFFEE2E2),
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        '${widget.alert.senderName} đã rời "${widget.alert.fenceName}"',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.5,
                          color: Colors.white,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (widget.alert.distanceKm != null)
                        Text(
                          'Hiện cách ${widget.alert.distanceKm!.toStringAsFixed(1)} km',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFFFECACA),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                FilledButton(
                  onPressed: widget.onViewMap,
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: const Color(0xFFB91C1C),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: const Text(
                    'Xem ngay',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: Colors.white,
                  ),
                  onPressed: widget.onDismiss,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _BottomNavItem extends StatefulWidget {
  const _BottomNavItem({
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
  State<_BottomNavItem> createState() => _BottomNavItemState();
}

class _BottomNavItemState extends State<_BottomNavItem> {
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
        scale: _pressed ? 0.93 : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOutCubic,
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
            decoration: BoxDecoration(
              color: selected
                  ? AppPalette.of(context).accentBg
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      transitionBuilder: (child, animation) =>
                          FadeTransition(opacity: animation, child: child),
                      child: Icon(
                        selected ? widget.activeIcon : widget.icon,
                        key: ValueKey<bool>(selected),
                        color: color,
                        size: 24,
                      ),
                    ),
                    if (widget.showBadge)
                      Positioned(
                        top: -2,
                        right: -4,
                        child: Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            color: AppColors.danger,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: AppColors.nightBlue,
                              width: 1.5,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 3),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: AnimatedDefaultTextStyle(
                    duration: const Duration(milliseconds: 180),
                    style: TextStyle(
                      fontFamily: AppTheme.fontFamily,
                      fontSize: 12,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                      color: color,
                      height: 1.1,
                    ),
                    child: Text(widget.label, maxLines: 1),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
