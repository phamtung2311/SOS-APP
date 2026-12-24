import 'dart:async';

import 'package:flutter/material.dart';
import 'package:sos_safe_family/core/theme/app_colors.dart';
import 'package:sos_safe_family/data/services/ringtone_service.dart';

/// Giao diện phát chuông cuộc gọi giả (dễ thay bằng mock/no-op khi test).
abstract interface class FakeCallRingtonePlayer {
  Future<void> startIncomingRingtone();
  Future<void> stop();
}

class SystemFakeCallRingtonePlayer implements FakeCallRingtonePlayer {
  const SystemFakeCallRingtonePlayer();

  @override
  Future<void> startIncomingRingtone() =>
      RingtoneService().playIncomingRingtone();

  @override
  Future<void> stop() => RingtoneService().stop();
}

class NoopFakeCallRingtonePlayer implements FakeCallRingtonePlayer {
  const NoopFakeCallRingtonePlayer();

  @override
  Future<void> startIncomingRingtone() async {}

  @override
  Future<void> stop() async {}
}

enum _FakeCallPhase { ringing, connected }

/// Màn hình **Cuộc gọi giả kín đáo ("Đón con với" — R4.1)**.
///
/// Giao diện giống cuộc gọi thoại thông thường:
/// - Trạng thái đổ chuông: nút `"Từ chối"` và `"Nghe máy"`.
/// - Khi bấm `"Nghe máy"`: chuyển sang bộ đếm `MM:SS`, nút Tắt tiếng / Loa ngoài và `"Kết thúc"`.
class FakeCallScreen extends StatefulWidget {
  const FakeCallScreen({
    super.key,
    required this.callerLabel,
    FakeCallRingtonePlayer? ringtonePlayer,
    this.onEnded,
  }) : ringtonePlayer = ringtonePlayer ?? const SystemFakeCallRingtonePlayer();

  final String callerLabel;
  final FakeCallRingtonePlayer ringtonePlayer;
  final VoidCallback? onEnded;

  @override
  State<FakeCallScreen> createState() => _FakeCallScreenState();
}

class _FakeCallScreenState extends State<FakeCallScreen> {
  _FakeCallPhase _phase = _FakeCallPhase.ringing;
  Timer? _callTimer;
  int _elapsedSeconds = 0;
  bool _muted = false;
  bool _speakerOn = false;

  @override
  void initState() {
    super.initState();
    unawaited(_safeStartRingtone());
  }

  @override
  void dispose() {
    _callTimer?.cancel();
    _callTimer = null;
    unawaited(_safeStopRingtone());
    super.dispose();
  }

  Future<void> _safeStartRingtone() async {
    try {
      await widget.ringtonePlayer.startIncomingRingtone();
    } catch (_) {}
  }

  Future<void> _safeStopRingtone() async {
    try {
      await widget.ringtonePlayer.stop();
    } catch (_) {}
  }

  String _formatDuration(int totalSeconds) {
    final mins = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final secs = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  Future<void> _acceptCall() async {
    await _safeStopRingtone();
    if (!mounted) return;
    setState(() {
      _phase = _FakeCallPhase.connected;
      _elapsedSeconds = 0;
    });
    _callTimer?.cancel();
    _callTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _elapsedSeconds++);
    });
  }

  Future<void> _endCall() async {
    _callTimer?.cancel();
    _callTimer = null;
    await _safeStopRingtone();
    widget.onEnded?.call();
    if (mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final initial = widget.callerLabel.trim().isNotEmpty
        ? widget.callerLabel.trim().substring(0, 1).toUpperCase()
        : 'M';

    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 44, 28, 36),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                children: [
                  CircleAvatar(
                    radius: 48,
                    backgroundColor: const Color(0xFF1E3A5F),
                    child: Text(
                      initial,
                      style: const TextStyle(
                        fontSize: 38,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    widget.callerLabel,
                    style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (_phase == _FakeCallPhase.ringing)
                    const Text(
                      'Cuộc gọi thoại đến...',
                      style: TextStyle(fontSize: 15, color: Colors.white70),
                    )
                  else
                    Text(
                      _formatDuration(_elapsedSeconds),
                      key: const Key('fake_call_timer_text'),
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF6EE7B7),
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                ],
              ),
              if (_phase == _FakeCallPhase.ringing)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _CallActionCircle(
                      key: const Key('fake_call_decline_btn'),
                      icon: Icons.call_end_rounded,
                      label: 'Từ chối',
                      backgroundColor: AppColors.danger,
                      onTap: _endCall,
                    ),
                    _CallActionCircle(
                      key: const Key('fake_call_accept_btn'),
                      icon: Icons.call_rounded,
                      label: 'Nghe máy',
                      backgroundColor: AppColors.safeGreen,
                      onTap: _acceptCall,
                    ),
                  ],
                )
              else
                Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _CallToggleControl(
                          key: const Key('fake_call_mute_btn'),
                          icon: _muted
                              ? Icons.mic_off_rounded
                              : Icons.mic_rounded,
                          label: 'Tắt tiếng',
                          active: _muted,
                          onTap: () => setState(() => _muted = !_muted),
                        ),
                        _CallToggleControl(
                          key: const Key('fake_call_speaker_btn'),
                          icon: Icons.volume_up_rounded,
                          label: 'Loa ngoài',
                          active: _speakerOn,
                          onTap: () => setState(() => _speakerOn = !_speakerOn),
                        ),
                      ],
                    ),
                    const SizedBox(height: 32),
                    _CallActionCircle(
                      key: const Key('fake_call_end_btn'),
                      icon: Icons.call_end_rounded,
                      label: 'Kết thúc',
                      backgroundColor: AppColors.danger,
                      onTap: _endCall,
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CallActionCircle extends StatelessWidget {
  const _CallActionCircle({
    super.key,
    required this.icon,
    required this.label,
    required this.backgroundColor,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color backgroundColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: backgroundColor,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: 68,
              height: 68,
              child: Icon(icon, color: Colors.white, size: 30),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          label,
          style: const TextStyle(color: Colors.white70, fontSize: 13),
        ),
      ],
    );
  }
}

class _CallToggleControl extends StatelessWidget {
  const _CallToggleControl({
    super.key,
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: active ? Colors.white : Colors.white12,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: 56,
              height: 56,
              child: Icon(
                icon,
                color: active ? const Color(0xFF0F172A) : Colors.white,
                size: 24,
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          label,
          style: const TextStyle(color: Colors.white70, fontSize: 12),
        ),
      ],
    );
  }
}
