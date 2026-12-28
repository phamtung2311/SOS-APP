import 'dart:async';
import 'package:sos_safe_family/core/backend_config.dart';

import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/app_state.dart';
import 'package:sos_safe_family/data/models/call_session.dart';
import 'package:sos_safe_family/data/services/ringtone_service.dart';
import 'package:sos_safe_family/data/services/webrtc_audio_service.dart';

/// Màn hình gọi thoại E2EE — phẳng, tối, tinh gọn.
///
/// Thiết kế tiết kiệm pin/RAM cho máy Android yếu (RAM 2–3GB):
///  - Nền tối phẳng `#0F172A`, KHÔNG dùng shader/gradient nặng.
///  - Vòng sóng âm chỉ là `AnimatedContainer` (transform scale + opacity),
///    không dùng `BackdropFilter` hay shader.
///  - Bộ đếm thời gian dùng `Timer.periodic` 1s — rẻ hơn nhiều so với
///    animation frame liên tục.
///  - Chỉ 1 listener Firestore cho trạng thái cuộc gọi.
class CallScreen extends StatefulWidget {
  const CallScreen({
    super.key,
    required this.session,
    required this.isIncoming,
  });

  /// Phiên cuộc gọi hiện tại.
  final CallSession session;

  /// `true` nếu đây là cuộc gọi đến (cần nút Nhận / Từ chối).
  final bool isIncoming;

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  Timer? _tickTimer;
  Timer? _ringTimeoutTimer;
  bool _isMuted = false;
  bool _isSpeakerOn = false;
  bool _isDisposed = false;
  bool _webRtcInitialized = false;
  bool _hasSeenActiveSession = false;

  final WebRtcAudioService _webRtcService = WebRtcAudioService();
  final RingtoneService _ringtoneService = RingtoneService();

  CallSession get _session => widget.session;

  @override
  void initState() {
    super.initState();
    _startTicker();
    _initAudio();
  }

  Future<void> _initAudio() async {
    if (!widget.isIncoming) {
      // Bên gọi (Caller): Đổ âm chuông chờ & phát khởi tạo WebRTC offer
      await _ringtoneService.playOutgoingDialTone();
      if (_isDisposed || !mounted) return;
      await _webRtcService.startAsCaller(_session.callId);
      if (_isDisposed || !mounted) return;
      _webRtcInitialized = true;

      // Hết 40s không ai bắt máy -> tự động dập máy
      _ringTimeoutTimer = Timer(const Duration(seconds: 40), () {
        if (_isDisposed || !mounted) return;
        final appState = AppScope.of(context);
        _endCall(appState);
      });
    } else {
      // Bên nhận (Receiver):
      if (_session.isLive) {
        // Đã bấm nhận (từ banner hoặc notification)
        await _ringtoneService.stop();
        if (_isDisposed || !mounted) return;
        await _webRtcService.answerCall(_session.callId);
        if (_isDisposed || !mounted) return;
        _webRtcInitialized = true;
      } else {
        // Đang rung/chuông chờ người dùng bấm nhận
        await _ringtoneService.playIncomingRingtone();
        if (_isDisposed || !mounted) return;
      }
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _tickTimer?.cancel();
    _tickTimer = null;
    _ringTimeoutTimer?.cancel();
    _ringTimeoutTimer = null;
    _ringtoneService.stop();
    _webRtcService.dispose();
    super.dispose();
  }

  /// Bộ đếm 1 giây — đọc phiên realtime, không dùng snapshot ban đầu.
  ///
  /// Khi màn hình gọi được mở, phiên thường còn ở trạng thái `ringing`;
  /// sau đó Firestore chuyển sang `connected`. Dùng `_session` ở đây sẽ giữ
  /// ticker ở trạng thái cũ và hiển thị 00:00 mãi trên máy gọi.
  void _startTicker() {
    _tickTimer?.cancel();
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_isDisposed || !mounted) return;
      final liveSession = AppScope.read(context).activeCallSession;
      if (liveSession?.isLive == true || _session.isLive) {
        setState(() {});
      }
    });
  }

  Future<void> _endCall(AppState appState) async {
    await _ringtoneService.stop();
    await _webRtcService.dispose();
    await appState.endActiveCall();
    if (mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _rejectCall(AppState appState) async {
    await _ringtoneService.stop();
    await _webRtcService.dispose();
    await appState.rejectActiveCall();
    if (mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _acceptCall(AppState appState) async {
    _ringTimeoutTimer?.cancel();
    _ringTimeoutTimer = null;
    await _ringtoneService.stop();
    await appState.acceptActiveCall();
    if (!_webRtcInitialized) {
      _webRtcInitialized = true;
      await _webRtcService.answerCall(_session.callId);
    }
    if (mounted) setState(() {});
  }

  void _toggleMute() {
    setState(() => _isMuted = !_isMuted);
    _webRtcService.setMuted(_isMuted);
  }

  Future<void> _toggleSpeaker() async {
    setState(() => _isSpeakerOn = !_isSpeakerOn);
    await _webRtcService.setSpeakerphone(_isSpeakerOn);
  }

  @override
  Widget build(BuildContext context) {
    // Dùng `AppScope.of` (phụ thuộc notifier) để màn hình cập nhật khi
    // trạng thái cuộc gọi thay đổi: bên kia bấm nhận → chuyển sang
    // "đang đàm thoại"; bên kia dập máy → tự đóng màn hình.
    final appState = AppScope.of(context);
    final live = appState.activeCallSession;
    if (live != null) {
      _hasSeenActiveSession = true;
    }
    final session = live ?? _session;
    final isConnected = session.isLive;

    // Khi cuộc gọi đã nối máy -> huỷ timeout chuông 40s & ngắt âm báo ngay
    if (isConnected) {
      _ringTimeoutTimer?.cancel();
      _ringTimeoutTimer = null;
      if (_ringtoneService.isPlaying) {
        _ringtoneService.stop();
      }
    }

    // Nếu bên nhận vào màn hình này và cuộc gọi vừa chuyển sang connected
    if (widget.isIncoming && isConnected && !_webRtcInitialized) {
      _webRtcInitialized = true;
      _webRtcService.answerCall(session.callId);
    }

    // Phiên đã kết thúc (bên kia dập máy / từ chối / huỷ bỏ) → tự đóng màn hình ngay lập tức.
    final isTerminal = session.isTerminal || (_hasSeenActiveSession && live == null);
    if (isTerminal) {
      _ringtoneService.stop();
      _webRtcService.dispose();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      });
    }

    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) {
          _ringTimeoutTimer?.cancel();
          _ringtoneService.stop();
          _webRtcService.dispose();
          appState.endActiveCall();
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF171730),
        body: SafeArea(
          child: Container(
            // Nền phẳng tối — cố tình không dùng gradient/shader để nhẹ máy.
            color: const Color(0xFF171730),
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              children: [
                const SizedBox(height: 20),
                _TopBar(session: session),
                const Spacer(),
                _AvatarBlock(
                  session: session,
                  isIncoming: widget.isIncoming,
                  isRinging: !isConnected,
                ),
                const SizedBox(height: 22),
                _CallerName(session: session, isIncoming: widget.isIncoming),
                const SizedBox(height: 8),
                _StatusLabel(session: session, isConnected: isConnected),
                const SizedBox(height: 14),
                const _EncryptionBadge(),
                const Spacer(),
                _Controls(
                  isConnected: isConnected,
                  isIncoming: widget.isIncoming,
                  isMuted: _isMuted,
                  isSpeakerOn: _isSpeakerOn,
                  onToggleMute: _toggleMute,
                  onToggleSpeaker: _toggleSpeaker,
                  onAccept: () => _acceptCall(appState),
                  onReject: () => _rejectCall(appState),
                  onEnd: () => _endCall(appState),
                ),
                const SizedBox(height: 36),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Thanh trên cùng: nhãn "Cuộc gọi bảo mật" + loại cuộc gọi.
class _TopBar extends StatelessWidget {
  const _TopBar({required this.session});

  final CallSession session;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const Icon(Icons.shield_moon_rounded, size: 18, color: Color(0xFF656681)),
        const SizedBox(width: 8),
        Text(
          session.type == CallType.video
              ? 'CUỘC GỌI VIDEO BẢO MẬT'
              : 'CUỘC GỌI THOẠI BẢO MẬT',
          style: const TextStyle(
            color: Color(0xFFA5A5C3),
            fontSize: 12,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.2,
          ),
        ),
      ],
    );
  }
}

/// Avatar lớn 110dp + hiệu ứng sóng âm lan tỏa nhẹ (AnimatedContainer).
class _AvatarBlock extends StatefulWidget {
  const _AvatarBlock({
    required this.session,
    required this.isIncoming,
    required this.isRinging,
  });

  final CallSession session;
  final bool isIncoming;
  final bool isRinging;

  @override
  State<_AvatarBlock> createState() => _AvatarBlockState();
}

class _AvatarBlockState extends State<_AvatarBlock>
    with SingleTickerProviderStateMixin {
  late final AnimationController _waveController;

  @override
  void initState() {
    super.initState();
    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat();
  }

  @override
  void dispose() {
    _waveController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final peerPhotoUrl = widget.isIncoming
        ? widget.session.callerPhotoUrl
        : widget.session.receiverPhotoUrl;
    final peerName = widget.isIncoming
        ? widget.session.callerName
        : widget.session.receiverName;
    final resolvedPeerPhoto = BackendConfig.resolvePhotoUrl(peerPhotoUrl);
    final hasPhoto = resolvedPeerPhoto.isNotEmpty;

    return SizedBox(
      width: 200,
      height: 200,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // 2 vòng sóng âm lan tỏa (chỉ khi đang chuông).
          if (widget.isRinging)
            AnimatedBuilder(
              animation: _waveController,
              builder: (context, _) {
                return Stack(
                  alignment: Alignment.center,
                  children: List.generate(2, (i) {
                    final t = (_waveController.value + i * 0.5) % 1.0;
                    final scale = 0.75 + 0.5 * t;
                    final opacity = (1.0 - t) * 0.35;
                    return Transform.scale(
                      scale: scale,
                      child: Container(
                        width: 150,
                        height: 150,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: const Color(0xFF887AFF).withValues(alpha: opacity),
                            width: 2,
                          ),
                        ),
                      ),
                    );
                  }),
                );
              },
            ),
          // Avatar 110dp.
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: const Color(0xFF887AFF).withValues(alpha: 0.6),
                width: 2,
              ),
            ),
            child: CircleAvatar(
              radius: 55,
              backgroundColor: const Color(0xFF272745),
              foregroundColor: Colors.white,
              backgroundImage: hasPhoto ? NetworkImage(resolvedPeerPhoto) : null,
              onBackgroundImageError: hasPhoto ? (e, s) {} : null,
              child: hasPhoto
                  ? null
                  : Text(
                      peerName.isNotEmpty ? peerName.characters.first : '?',
                      style: const TextStyle(
                        fontSize: 42,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Tên hiển thị của đối phương.
class _CallerName extends StatelessWidget {
  const _CallerName({required this.session, required this.isIncoming});

  final CallSession session;
  final bool isIncoming;

  @override
  Widget build(BuildContext context) {
    final peerName = isIncoming ? session.callerName : session.receiverName;
    return Text(
      peerName.isEmpty ? 'Người dùng không xác định' : peerName,
      textAlign: TextAlign.center,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 26,
        fontWeight: FontWeight.w700,
      ),
    );
  }
}

/// Nhãn trạng thái: "Đang đổ chuông..." / "Cuộc gọi thoại bảo mật đến..." /
/// bộ đếm thời gian realtime.
class _StatusLabel extends StatelessWidget {
  const _StatusLabel({required this.session, required this.isConnected});

  final CallSession session;
  final bool isConnected;

  @override
  Widget build(BuildContext context) {
    final String label;
    if (isConnected) {
      label = session.connectedFormatted;
    } else if (session.status == CallStatus.ringing) {
      label = 'Đang đổ chuông...';
    } else {
      label = 'Cuộc gọi thoại bảo mật đến...';
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (isConnected) ...[
          const Icon(Icons.graphic_eq_rounded, size: 16, color: Color(0xFF34D399)),
          const SizedBox(width: 8),
        ],
        Text(
          label,
          style: const TextStyle(
            color: Color(0xFFA5A5C3),
            fontSize: 15,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}

/// Huy hiệu "🔒 Cuộc gọi mã hóa E2EE".
class _EncryptionBadge extends StatelessWidget {
  const _EncryptionBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF10B981).withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: const Color(0xFF10B981).withValues(alpha: 0.3),
          width: 1,
        ),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.lock_rounded, size: 13, color: Color(0xFF34D399)),
          SizedBox(width: 6),
          Text(
            'Cuộc gọi mã hóa E2EE',
            style: TextStyle(
              color: Color(0xFF34D399),
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

/// Cụm nút điều khiển dưới cùng.
class _Controls extends StatelessWidget {
  const _Controls({
    required this.isConnected,
    required this.isIncoming,
    required this.isMuted,
    required this.isSpeakerOn,
    required this.onToggleMute,
    required this.onToggleSpeaker,
    required this.onAccept,
    required this.onReject,
    required this.onEnd,
  });

  final bool isConnected;
  final bool isIncoming;
  final bool isMuted;
  final bool isSpeakerOn;
  final VoidCallback onToggleMute;
  final VoidCallback onToggleSpeaker;
  final VoidCallback? onAccept;
  final VoidCallback? onReject;
  final VoidCallback? onEnd;

  @override
  Widget build(BuildContext context) {
    // Cuộc gọi đến → 2 nút lớn (Nhận / Từ chối).
    if (isIncoming && !isConnected) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _RoundButton(
            icon: Icons.call_end_rounded,
            color: const Color(0xFFE53935),
            size: 68,
            label: 'Từ chối',
            onTap: onReject,
          ),
          _RoundButton(
            icon: Icons.call_rounded,
            color: const Color(0xFF10B981),
            size: 68,
            label: 'Nhận cuộc gọi',
            onTap: onAccept,
          ),
        ],
      );
    }

    // Đang đàm thoại → Mute / Speaker / Kết thúc.
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _RoundButton(
          icon: isMuted ? Icons.mic_off_rounded : Icons.mic_rounded,
          color: isMuted ? const Color(0xFFE53935) : const Color(0xFF393957),
          size: 58,
          label: isMuted ? 'Bật mic' : 'Tắt mic',
          onTap: onToggleMute,
        ),
        _RoundButton(
          icon: isSpeakerOn
              ? Icons.volume_up_rounded
              : Icons.volume_down_rounded,
          color: isSpeakerOn ? const Color(0xFF5145CB) : const Color(0xFF393957),
          size: 58,
          label: isSpeakerOn ? 'Tắt loa ngoài' : 'Bật loa ngoài',
          onTap: onToggleSpeaker,
        ),
        _RoundButton(
          icon: Icons.call_end_rounded,
          color: const Color(0xFFE53935),
          size: 58,
          label: 'Kết thúc',
          onTap: onEnd,
        ),
      ],
    );
  }
}

/// Nút tròn bo tròn cỡ lớn (dùng cho cả nút hành động lẫn nút dừng).
class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.color,
    required this.size,
    required this.label,
    this.onTap,
  });

  final IconData icon;
  final Color color;
  final double size;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          button: true,
          label: label,
          child: SizedBox(
            width: size,
            height: size,
            child: Material(
              color: color,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onTap,
                child: Icon(icon, color: Colors.white, size: size * 0.42),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        ExcludeSemantics(
          child: Text(
            label,
            style: const TextStyle(color: Color(0xFFA5A5C3), fontSize: 11),
          ),
        ),
      ],
    );
  }
}
