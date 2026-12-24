import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_ringtone_player/flutter_ringtone_player.dart';

/// Dịch vụ quản lý âm thanh chuông cuộc gọi (đến & đi).
///
/// - Cuộc gọi đến: Nhạc chuông hệ thống lặp lại liên tục qua FlutterRingtonePlayer.
/// - Cuộc gọi đi: Âm báo viễn thông (tút... tút... tút...) qua Android ToneGenerator gốc (TONE_SUP_RINGTONE).
/// - Tự động dừng sạch sẽ khi nối máy, từ chối, kết thúc hoặc huỷ cuộc gọi.
class RingtoneService {
  factory RingtoneService() => _instance;
  RingtoneService._internal();
  static final RingtoneService _instance = RingtoneService._internal();

  static const MethodChannel _nativeAudioChannel =
      MethodChannel('vn.atbm.sos/audio');
  final FlutterRingtonePlayer _player = FlutterRingtonePlayer();
  bool _isPlaying = false;
  bool _isSafeZoneAlarmPlaying = false;
  Timer? _safeZoneAlarmStopTimer;

  /// Đang phát âm thanh chuông hay không.
  bool get isPlaying => _isPlaying;

  /// Phát hồi chuông báo động gấp gáp (4 giây) + rung dồn dập khi con rời vùng an toàn.
  Future<void> playSafeZoneAlarmBurst({
    Duration duration = const Duration(seconds: 4),
  }) async {
    // Rung dồn dập 3 nhịp cảnh báo gấp.
    for (int i = 0; i < 3; i++) {
      Future<void>.delayed(Duration(milliseconds: i * 380), () {
        try {
          HapticFeedback.heavyImpact();
        } catch (_) {}
      });
    }
    if (_isPlaying) return; // Không đè lên chuông cuộc gọi đang kêu.
    _safeZoneAlarmStopTimer?.cancel();
    try {
      _isSafeZoneAlarmPlaying = true;
      debugPrint('[RingtoneService] 🚨 Phát chuông cảnh báo rời vùng an toàn...');
      await _player.playAlarm(
        looping: true,
        asAlarm: true,
        volume: 1.0,
      );
      _safeZoneAlarmStopTimer = Timer(duration, () {
        unawaited(stopSafeZoneAlarm());
      });
    } catch (e) {
      _isSafeZoneAlarmPlaying = false;
      debugPrint('[RingtoneService] Lỗi phát chuông cảnh báo vùng an toàn: $e');
    }
  }

  /// Dừng chuông cảnh báo rời vùng an toàn.
  Future<void> stopSafeZoneAlarm() async {
    _safeZoneAlarmStopTimer?.cancel();
    _safeZoneAlarmStopTimer = null;
    if (!_isSafeZoneAlarmPlaying) return;
    _isSafeZoneAlarmPlaying = false;
    if (_isPlaying) return;
    try {
      await _player.stop();
    } catch (e) {
      debugPrint('[RingtoneService] Lỗi dừng chuông vùng an toàn: $e');
    }
  }

  /// Bắt đầu phát chuông cuộc gọi đến (loop liên tục, âm lượng tối đa).
  Future<void> playIncomingRingtone() async {
    if (_isPlaying) return;
    try {
      _isPlaying = true;
      debugPrint('[RingtoneService] 🔔 Bắt đầu đổ chuông cuộc gọi đến...');
      await _player.playRingtone(
        looping: true,
        asAlarm: false,
        volume: 1.0,
      );
    } catch (e) {
      debugPrint('[RingtoneService] Lỗi phát chuông cuộc gọi đến: $e');
    }
  }

  /// Bắt đầu phát âm báo chuông cho cuộc gọi đi (tút... tút... tút...).
  /// Sử dụng ToneGenerator TONE_SUP_RINGTONE của Android để tạo nhịp điệu viễn thông chuẩn.
  Future<void> playOutgoingDialTone() async {
    if (_isPlaying) return;
    try {
      _isPlaying = true;
      debugPrint('[RingtoneService] 📞 Bắt đầu phát âm báo gọi đi (tút... tút...)...');
      try {
        await _nativeAudioChannel.invokeMethod('startDialTone');
      } catch (nativeError) {
        debugPrint('[RingtoneService] Fallback flutter_ringtone_player: $nativeError');
        await _player.play(
          android: AndroidSounds.ringtone,
          ios: IosSounds.electronic,
          looping: true,
          volume: 0.5,
        );
      }
    } catch (e) {
      debugPrint('[RingtoneService] Lỗi phát âm báo gọi đi: $e');
    }
  }

  /// Dừng toàn bộ âm thanh chuông (cả dial tone gốc lẫn player).
  Future<void> stop() async {
    if (!_isPlaying) return;
    try {
      _isPlaying = false;
      debugPrint('[RingtoneService] 🔕 Dừng phát âm thanh chuông & dial tone');
      try {
        await _nativeAudioChannel.invokeMethod('stopDialTone');
      } catch (_) {}
      await _player.stop();
    } catch (e) {
      debugPrint('[RingtoneService] Lỗi dừng âm thanh chuông: $e');
    }
  }
}
