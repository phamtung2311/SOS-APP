import 'dart:async';

enum FlagSecureAppliedState { unknown, on, off }

/// Điều phối FLAG_SECURE: desired / applied tách bạch, tuần tự hóa mọi thao
/// tác để lệnh cũ không ghi đè lựa chọn mới, timeout cho storage/native,
/// reapply thất bại chuyển applied về unknown thay vì giữ trạng thái cũ.
class FlagSecureController {
  FlagSecureController({
    required Future<bool?> Function() loadPreference,
    required Future<void> Function(bool enabled) savePreference,
    required Future<bool> Function(bool enabled) applyNative,
    required bool defaultEnabled,
    Duration timeout = const Duration(seconds: 3),
  })  : _loadPreference = loadPreference,
        _savePreference = savePreference,
        _applyNative = applyNative,
        _defaultEnabled = defaultEnabled,
        _timeout = timeout;

  final Future<bool?> Function() _loadPreference;
  final Future<void> Function(bool enabled) _savePreference;
  final Future<bool> Function(bool enabled) _applyNative;
  final bool _defaultEnabled;
  final Duration _timeout;

  bool _desired = false;
  FlagSecureAppliedState _appliedState = FlagSecureAppliedState.unknown;
  bool _loaded = false;
  bool _disposed = false;
  String? _error;
  int _generation = 0;
  Future<void> _queue = Future<void>.value();
  final Set<void Function()> _pendingTimeoutCancels = {};

  bool get desired => _desired;
  FlagSecureAppliedState get appliedState => _appliedState;
  bool get applied => _appliedState == FlagSecureAppliedState.on;
  bool get loaded => _loaded;
  String? get error => _error;

  void dispose() {
    _disposed = true;
    _generation += 1;
    // Hủy timer timeout còn chờ và làm thao tác đang chờ kết thúc ngay:
    // không để timer cũ sống sau dispose/ghi đè trạng thái mới.
    for (final cancel in List.of(_pendingTimeoutCancels)) {
      cancel();
    }
    _pendingTimeoutCancels.clear();
  }

  Future<T> _withTimeout<T>(Future<T> future) {
    final completer = Completer<T>();
    late final void Function() cancel;
    final timer = Timer(_timeout, () {
      _pendingTimeoutCancels.remove(cancel);
      if (!completer.isCompleted) {
        completer.completeError(TimeoutException('FLAG_SECURE timeout'));
      }
    });
    cancel = () {
      timer.cancel();
      if (!completer.isCompleted) {
        completer.completeError(StateError('FlagSecureController disposed'));
      }
    };
    _pendingTimeoutCancels.add(cancel);
    future.then(
      (value) {
        timer.cancel();
        _pendingTimeoutCancels.remove(cancel);
        if (!completer.isCompleted) completer.complete(value);
      },
      onError: (Object error, StackTrace stackTrace) {
        timer.cancel();
        _pendingTimeoutCancels.remove(cancel);
        if (!completer.isCompleted) {
          completer.completeError(error, stackTrace);
        }
      },
    );
    return completer.future;
  }

  Future<void> _enqueue(Future<void> Function(int generation) op) {
    final generation = ++_generation;
    final run = _queue.then((_) async {
      if (_disposed || generation != _generation) {
        // Lệnh cũ bị lựa chọn mới thay thế: vẫn chạy op mới nhất trong hàng
        // đợi; op cũ bỏ qua để không ghi đè native/preference.
        if (generation != _generation) return;
      }
      await op(generation);
    });
    _queue = run.catchError((_) {});
    return run;
  }

  Future<void> initialize() {
    return _enqueue((generation) async {
      bool? stored;
      try {
        stored = await _withTimeout(_loadPreference());
      } catch (_) {
        stored = null;
        _error = 'Chưa đọc được lựa chọn chống chụp màn hình đã lưu.';
      }
      if (_disposed || generation != _generation) return;
      // Preference đọc muộn không ghi đè lựa chọn người dùng đã gạt.
      if (!_loaded) {
        _desired = stored ?? _defaultEnabled;
        _loaded = true;
      }
      await _applyDesired(generation);
    });
  }

  Future<void> setEnabled(bool enabled) {
    _desired = enabled;
    _loaded = true;
    return _enqueue((generation) async {
      try {
        await _withTimeout(_savePreference(enabled));
      } catch (_) {
        if (!_disposed && generation == _generation) {
          _error = 'Chưa lưu được lựa chọn chống chụp màn hình.';
        }
      }
      if (_disposed || generation != _generation) return;
      await _applyDesired(generation);
    });
  }

  Future<void> reapply() {
    if (!_loaded) return initialize();
    return _enqueue((generation) => _applyDesired(generation));
  }

  Future<void> _applyDesired(int generation) async {
    final target = _desired;
    bool ok;
    try {
      ok = await _withTimeout(_applyNative(target));
    } catch (_) {
      ok = false;
    }
    if (_disposed || generation != _generation) return;
    if (ok) {
      _appliedState =
          target ? FlagSecureAppliedState.on : FlagSecureAppliedState.off;
      _error = null;
    } else {
      // Recreate/reapply lỗi: trạng thái thật chưa rõ, không giữ applied cũ.
      _appliedState = FlagSecureAppliedState.unknown;
      _error = target
          ? 'Chưa xác thực được FLAG_SECURE trên thiết bị; trạng thái bảo vệ chưa rõ.'
          : 'Chưa xác thực được việc tắt FLAG_SECURE trên thiết bị.';
    }
  }
}
