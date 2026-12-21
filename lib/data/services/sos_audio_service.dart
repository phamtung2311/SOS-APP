import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:sos_safe_family/core/constants.dart';
import 'package:sos_safe_family/data/services/crypto_service.dart';

/// Kết quả ghi âm khẩn cấp SOS sau khi đã mã hóa đầu cuối AES-256-GCM.
class EncryptedSosAudio {
  const EncryptedSosAudio({
    required this.encryptedBase64,
    required this.durationSeconds,
    this.mimeType = 'audio/mp4',
  });

  /// Ciphertext Base64 (`nonce(12) || mac(16) || ciphertext`).
  final String encryptedBase64;

  /// Thời lượng bản ghi (giây).
  final int durationSeconds;

  /// Định dạng âm thanh (mặc định AAC/MP4).
  final String mimeType;
}

/// Giao diện phần cứng ghi âm & phát lại cho SOS (dễ dàng giả lập trong unit test).
abstract interface class SosAudioHardwareBackend {
  Future<bool> startRecording({required int maxSeconds});
  Future<Uint8List?> stopRecording();
  Future<bool> playAudio(Uint8List bytes);
  Future<void> stopAudio();
  void setOnPlaybackCompleted(VoidCallback? callback);
}

/// Kết nối tới `MainActivity.kt` qua MethodChannel `vn.atbm.sos/audio`.
class NativeSosAudioBackend implements SosAudioHardwareBackend {
  NativeSosAudioBackend({
    MethodChannel? channel,
  }) : _channel = channel ?? const MethodChannel('vn.atbm.sos/audio');

  final MethodChannel _channel;
  static final Map<String, NativeSosAudioBackend> _activeBackends =
      <String, NativeSosAudioBackend>{};

  @override
  void setOnPlaybackCompleted(VoidCallback? callback) {
    try {
      if (callback == null) {
        if (identical(_activeBackends[_channel.name], this)) {
          _activeBackends.remove(_channel.name);
          _channel.setMethodCallHandler(null);
        }
        return;
      }
      _activeBackends[_channel.name] = this;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'onSosAudioCompleted') {
          callback();
        }
      });
    } catch (_) {
      // No-op trên môi trường unit test pure-Dart chưa khởi tạo ServicesBinding.
    }
  }

  @override
  Future<bool> startRecording({required int maxSeconds}) async {
    try {
      final started = await _channel.invokeMethod<bool>(
        'startSosRecording',
        <String, dynamic>{'maxSeconds': maxSeconds},
      );
      return started ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<Uint8List?> stopRecording() async {
    try {
      return await _channel.invokeMethod<Uint8List>('stopSosRecording');
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> playAudio(Uint8List bytes) async {
    try {
      final ok = await _channel.invokeMethod<bool>(
        'playSosAudio',
        <String, dynamic>{'bytes': bytes},
      );
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> stopAudio() async {
    try {
      await _channel.invokeMethod<bool>('stopSosAudio');
    } catch (_) {
      // No-op trên môi trường không hỗ trợ hoặc unit test chưa khởi tạo binding.
    }
  }
}

/// Dịch vụ ghi âm khẩn cấp SOS (mặc định 15 giây) và mã hóa đầu cuối AES-256-GCM.
///
/// Luồng bảo mật:
/// 1. Khi người dùng kích hoạt SOS, micro thu âm môi trường xung quanh tối đa 15 giây.
/// 2. Tệp tạm trên Android được đọc thành `Uint8List` và xóa ngay trên ổ đĩa.
/// 3. Dữ liệu âm thanh được mã hóa AES-256-GCM bằng khóa phiên E2EE của sự kiện SOS
///    trước khi truyền lên máy chủ — máy chủ tuyệt đối không nghe được nội dung ghi âm.
class SosAudioService {
  SosAudioService({
    CryptoService? crypto,
    SosAudioHardwareBackend? backend,
  }) : _crypto = crypto ?? CryptoService(),
       _backend = backend ?? NativeSosAudioBackend();

  final CryptoService _crypto;
  final SosAudioHardwareBackend _backend;

  bool _isRecording = false;
  bool _isPlaying = false;
  DateTime? _recordingStartedAt;
  Timer? _autoStopTimer;
  Completer<Uint8List?>? _activeRecordingCompleter;
  VoidCallback? _onPlaybackCompleted;

  bool get isRecording => _isRecording;
  bool get isPlaying => _isPlaying;

  /// Đăng ký callback khi phần cứng phát xong đoạn ghi âm SOS (ví dụ hết 15s).
  void setOnPlaybackCompleted(VoidCallback? callback) {
    _onPlaybackCompleted = callback;
    if (callback == null) {
      _backend.setOnPlaybackCompleted(null);
    } else {
      _backend.setOnPlaybackCompleted(_handleHardwarePlaybackCompleted);
    }
  }

  void _handleHardwarePlaybackCompleted() {
    _isPlaying = false;
    _onPlaybackCompleted?.call();
  }

  /// Mã hóa trực tiếp byte âm thanh thô bằng AES-256-GCM.
  Future<EncryptedSosAudio> encryptAudioBytes({
    required Uint8List rawAudioBytes,
    required Uint8List sessionKey,
    int durationSeconds = AppConstants.sosAudioSeconds,
    String mimeType = 'audio/mp4',
  }) async {
    if (rawAudioBytes.isEmpty) {
      throw ArgumentError('rawAudioBytes must not be empty');
    }
    final encrypted = await _crypto.encryptMediaBytes(rawAudioBytes, sessionKey);
    return EncryptedSosAudio(
      encryptedBase64: base64Encode(encrypted.toTransportBytes()),
      durationSeconds: durationSeconds.clamp(1, 60),
      mimeType: mimeType,
    );
  }

  /// Giải mã đoạn ghi âm SOS (AEAD AES-256-GCM kiểm tra toàn vẹn MAC).
  Future<Uint8List> decryptAudioBytes({
    required String encryptedBase64,
    required Uint8List sessionKey,
  }) async {
    final wire = EncryptedPayload.fromTransportBytes(
      base64Decode(encryptedBase64),
    );
    return _crypto.decryptMediaBytes(wire, sessionKey);
  }

  /// Bắt đầu ghi âm tối đa [maxDuration] (mặc định 15s), sau đó tự động dừng và mã hóa E2EE.
  ///
  /// Trả về `null` nếu thiết bị không có micro/quyền ghi âm hoặc phiên ghi âm bị hủy.
  Future<EncryptedSosAudio?> recordAndEncrypt({
    required Uint8List sessionKey,
    Duration maxDuration = const Duration(seconds: AppConstants.sosAudioSeconds),
    String mimeType = 'audio/mp4',
  }) async {
    await cancelRecording();

    final maxSec = maxDuration.inSeconds.clamp(1, 60);
    final started = await _backend.startRecording(maxSeconds: maxSec);
    if (!started) {
      return null;
    }

    _isRecording = true;
    _recordingStartedAt = DateTime.now();
    final completer = Completer<Uint8List?>();
    _activeRecordingCompleter = completer;

    _autoStopTimer = Timer(maxDuration, () {
      _finishRecordingInternal();
    });

    final rawBytes = await completer.future;
    final elapsedSec = _recordingStartedAt == null
        ? maxSec
        : DateTime.now().difference(_recordingStartedAt!).inSeconds.clamp(1, maxSec);
    _recordingStartedAt = null;

    if (rawBytes == null || rawBytes.isEmpty) {
      return null;
    }

    return encryptAudioBytes(
      rawAudioBytes: rawBytes,
      sessionKey: sessionKey,
      durationSeconds: elapsedSec,
      mimeType: mimeType,
    );
  }

  /// Dừng phiên ghi âm đang chạy sớm hơn (nhưng vẫn lấy đoạn đã thu để mã hóa gửi đi).
  Future<void> stopRecordingEarly() async {
    await _finishRecordingInternal();
  }

  /// Hủy hẳn phiên ghi âm đang chạy (không gửi âm thanh).
  Future<void> cancelRecording() async {
    _autoStopTimer?.cancel();
    _autoStopTimer = null;
    if (_isRecording) {
      _isRecording = false;
      await _backend.stopRecording();
    }
    final completer = _activeRecordingCompleter;
    _activeRecordingCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete(null);
    }
  }

  Future<void> _finishRecordingInternal() async {
    _autoStopTimer?.cancel();
    _autoStopTimer = null;
    if (!_isRecording) return;
    _isRecording = false;
    final bytes = await _backend.stopRecording();
    final completer = _activeRecordingCompleter;
    _activeRecordingCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete(bytes);
    }
  }

  /// Giải mã và phát lại đoạn ghi âm SOS phía người nhận.
  Future<bool> decryptAndPlay({
    required String encryptedBase64,
    required Uint8List sessionKey,
  }) async {
    final rawBytes = await decryptAudioBytes(
      encryptedBase64: encryptedBase64,
      sessionKey: sessionKey,
    );
    return playDecryptedBytes(rawBytes);
  }

  /// Phát lại byte âm thanh đã giải mã sẵn trong RAM.
  Future<bool> playDecryptedBytes(Uint8List rawBytes) async {
    if (rawBytes.isEmpty) return false;
    final ok = await _backend.playAudio(rawBytes);
    _isPlaying = ok;
    return ok;
  }

  /// Dừng phát lại ghi âm SOS.
  Future<void> stopPlayback() async {
    final wasPlaying = _isPlaying;
    _isPlaying = false;
    if (wasPlaying) {
      await _backend.stopAudio();
    }
  }

  Future<void> dispose() async {
    setOnPlaybackCompleted(null);
    await cancelRecording();
    await stopPlayback();
  }
}
