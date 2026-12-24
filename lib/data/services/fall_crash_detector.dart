import 'dart:math';

import 'package:flutter/foundation.dart';

/// Ngưỡng phát hiện Ngã & Va chạm xe máy công bố chính thức (50 Hz IMU + GPS).
abstract final class FallCrashThresholds {
  static const double standardGravityMs2 = 9.80665;
  static const int samplingRateHz = 50;

  /// Pha rơi tự do: `|a| < 0.48g` liên tục >= 60 ms trong cửa sổ 900 ms trước va chạm.
  static const double freeFallMaxG = 0.48;
  static const int freeFallMinDurationMs = 60;
  static const int freeFallLookbackMs = 900;

  /// Va chạm ngã người: `a_peak >= 2.6g`, `omega_peak >= 2.4 rad/s`,
  /// bề rộng xung va chạm >= 60 ms trên ngưỡng `1.8g`.
  static const double fallImpactMinG = 2.6;
  static const double fallImpactMinOmegaRadS = 2.4;
  static const double fallPulseThresholdG = 1.8;
  static const int fallMinPulseWidthMs = 60;

  /// Va chạm xe máy: `a_peak >= 4.2g`, hoặc `>= 3.0g` kèm `v_pre >= 15 km/h`
  /// và giảm tốc `deltaV >= 12 km/h` xuống `v_post <= 4 km/h`.
  static const double crashImpactMinG = 4.2;
  static const double crashAssistedMinG = 3.0;
  static const double crashPreSpeedMinKmh = 15.0;
  static const double crashDeltaVMinKmh = 12.0;
  static const double crashPostSpeedMaxKmh = 4.0;

  /// Ngoại lệ va chạm cực mạnh: `a_peak >= 6.5g` & `v_pre >= 20 -> v_post <= 3 km/h`.
  static const double severeCrashOverrideMinG = 6.5;
  static const double severeCrashPreSpeedMinKmh = 20.0;
  static const double severeCrashPostSpeedMaxKmh = 3.0;

  /// Bộ lọc ổ gà / gờ giảm tốc: `v_pre >= 15`, `a_peak < 4.2g`, `v_post > 8 km/h`.
  static const double potholePostSpeedMinKmh = 8.0;

  /// Cửa sổ đánh giá bất động sau va chạm: `[500 ms .. 4500 ms]`, bất động >= 2.5 s.
  static const int postImpactEvalStartMs = 500;
  static const int postImpactEvalEndMs = 4500;
  static const int postImpactStillnessMinMs = 2500;
  static const double stillnessAccelToleranceG = 0.22;
  static const double stillnessMaxOmegaRadS = 0.60;

  /// Bộ lọc nhặt điện thoại: `std(a) > 0.18g` hoặc `omega > 1.2 rad/s` >= 0.8 s.
  static const double pickupAccelStdMinG = 0.18;
  static const double pickupOmegaMinRadS = 1.2;
  static const int pickupMinDurationMs = 800;

  /// Bộ lọc rơi nền cứng nằm yên: xung cứng hẹp < 45 ms trên `2.0g` kèm
  /// nảy đàn hồi phụ >= 1.6g trong 150 ms và xoay trước rơi < 1.8 rad/s.
  static const double rigidDropPulseThresholdG = 2.0;
  static const int rigidDropMaxPulseWidthMs = 45;
  static const double rigidDropElasticDipMaxG = 1.3;
  static const double rigidDropElasticReboundMinG = 1.6;
  static const int rigidDropReboundWindowMs = 150;
  static const double rigidDropMaxPreOmegaRadS = 1.8;

  /// Thời gian hồi phục giữa 2 lần kích hoạt (30 giây).
  static const int cooldownMs = 30000;
}

/// Một mẫu dữ liệu cảm biến IMU 6 trục (+ vận tốc GPS tùy chọn) ở ~50 Hz.
@immutable
class SensorSample {
  const SensorSample({
    required this.timestampMs,
    required this.ax,
    required this.ay,
    required this.az,
    required this.gx,
    required this.gy,
    required this.gz,
    this.speedMps,
  });

  final int timestampMs;
  final double ax;
  final double ay;
  final double az;
  final double gx;
  final double gy;
  final double gz;
  final double? speedMps;

  double get accelMagG =>
      sqrt(ax * ax + ay * ay + az * az) /
      FallCrashThresholds.standardGravityMs2;

  double get omegaMagRadS => sqrt(gx * gx + gy * gy + gz * gz);

  double? get speedKmh =>
      (speedMps != null && speedMps! >= 0) ? speedMps! * 3.6 : null;

  factory SensorSample.fromMap(
    Map<dynamic, dynamic> map, {
    double? fallbackSpeedMps,
  }) {
    return SensorSample(
      timestampMs: (map['timestampMs'] as num?)?.toInt() ?? 0,
      ax: (map['ax'] as num?)?.toDouble() ?? 0.0,
      ay: (map['ay'] as num?)?.toDouble() ?? 0.0,
      az: (map['az'] as num?)?.toDouble() ?? 0.0,
      gx: (map['gx'] as num?)?.toDouble() ?? 0.0,
      gy: (map['gy'] as num?)?.toDouble() ?? 0.0,
      gz: (map['gz'] as num?)?.toDouble() ?? 0.0,
      speedMps: (map['speedMps'] as num?)?.toDouble() ?? fallbackSpeedMps,
    );
  }
}

/// Sự kiện phát hiện ngã hoặc va chạm xe máy đã vượt qua toàn bộ bộ lọc báo nhầm.
@immutable
class FallCrashDetectionEvent {
  const FallCrashDetectionEvent({
    required this.kind,
    required this.detectedAtMs,
    required this.peakG,
    required this.peakOmegaRadS,
    required this.reason,
    this.preSpeedKmh,
    this.postSpeedKmh,
  });

  /// `'fall_detection'` | `'crash_detection'`
  final String kind;
  final int detectedAtMs;
  final double peakG;
  final double peakOmegaRadS;
  final String reason;
  final double? preSpeedKmh;
  final double? postSpeedKmh;

  bool get isCrash => kind == 'crash_detection';
  bool get isFall => kind == 'fall_detection';
}

enum _DetectorPhase { idle, collectingImpact, evaluatingPostImpact }

class _HistoryPoint {
  const _HistoryPoint({
    required this.tsMs,
    required this.aMagG,
    required this.omegaMag,
    required this.speedKmh,
  });

  final int tsMs;
  final double aMagG;
  final double omegaMag;
  final double? speedKmh;
}

/// Bộ phát hiện ngã & va chạm xe máy thuần Dart (xử lý luồng 50 Hz tuần tự).
class FallCrashDetector {
  static const int _impactCollectWindowMs = 240;
  static const int _sampleIntervalFallbackMs = 20;

  final List<_HistoryPoint> _preBuffer = <_HistoryPoint>[];
  final List<_HistoryPoint> _evalWindowBuffer = <_HistoryPoint>[];

  _DetectorPhase _phase = _DetectorPhase.idle;
  int? _lastTriggeredAtMs;

  // Trạng thái trong pha thu thập xung va chạm
  int _impactStartTsMs = 0;
  int _impactPeakTsMs = 0;
  double _peakG = 0.0;
  double _peakOmega = 0.0;
  double _preOmegaPeak = 0.0;
  double? _preSpeedKmh;
  bool _hadFreeFall = false;

  int _curPulse18StartMs = -1;
  int _maxPulse18Ms = 0;
  int _curPulse20StartMs = -1;
  int _maxPulse20Ms = 0;
  bool _sawPrimaryPeak20 = false;
  bool _sawPostPeakDip13 = false;
  int _dipTsMs = 0;
  bool _hasElasticRebound = false;

  // Trạng thái trong pha đánh giá bất động sau va chạm
  int _stillStartMs = -1;
  int _maxStillMs = 0;
  int _activeStartMs = -1;
  int _maxActiveMs = 0;
  int _lastSampleTsMs = 0;
  double? _postSpeedKmh;

  void reset() {
    _preBuffer.clear();
    _evalWindowBuffer.clear();
    _phase = _DetectorPhase.idle;
    _lastTriggeredAtMs = null;
    _resetCandidate();
  }

  void _resetCandidate() {
    _impactStartTsMs = 0;
    _impactPeakTsMs = 0;
    _peakG = 0.0;
    _peakOmega = 0.0;
    _preOmegaPeak = 0.0;
    _preSpeedKmh = null;
    _hadFreeFall = false;
    _curPulse18StartMs = -1;
    _maxPulse18Ms = 0;
    _curPulse20StartMs = -1;
    _maxPulse20Ms = 0;
    _sawPrimaryPeak20 = false;
    _sawPostPeakDip13 = false;
    _dipTsMs = 0;
    _hasElasticRebound = false;
    _stillStartMs = -1;
    _maxStillMs = 0;
    _activeStartMs = -1;
    _maxActiveMs = 0;
    _evalWindowBuffer.clear();
    _postSpeedKmh = null;
  }

  FallCrashDetectionEvent? processSample(SensorSample sample) {
    final ts = sample.timestampMs;
    final aMagG = sample.accelMagG;
    final omega = sample.omegaMagRadS;
    final speedKmh = sample.speedKmh;

    final dtMs = _lastSampleTsMs > 0
        ? max(1, ts - _lastSampleTsMs)
        : _sampleIntervalFallbackMs;
    _lastSampleTsMs = ts;

    if (_phase == _DetectorPhase.idle) {
      _preBuffer.add(
        _HistoryPoint(
          tsMs: ts,
          aMagG: aMagG,
          omegaMag: omega,
          speedKmh: speedKmh,
        ),
      );
      _preBuffer.removeWhere((p) => ts - p.tsMs > 1500);

      final inCooldown =
          _lastTriggeredAtMs != null &&
          (ts - _lastTriggeredAtMs!) < FallCrashThresholds.cooldownMs;
      if (inCooldown) return null;

      final recentSpeed = _estimatePreSpeed();
      final crashThresholdTrigger =
          recentSpeed != null &&
          recentSpeed >= FallCrashThresholds.crashPreSpeedMinKmh &&
          aMagG >= FallCrashThresholds.crashAssistedMinG;
      if (aMagG >= FallCrashThresholds.fallImpactMinG || crashThresholdTrigger) {
        _startImpactCollection(ts, dtMs, aMagG, omega, speedKmh);
      }
      return null;
    }

    if (_phase == _DetectorPhase.collectingImpact) {
      _updateImpactCollection(ts, dtMs, aMagG, omega, speedKmh);
      if (ts - _impactStartTsMs >= _impactCollectWindowMs) {
        _phase = _DetectorPhase.evaluatingPostImpact;
        _stillStartMs = -1;
        _maxStillMs = 0;
        _activeStartMs = -1;
        _maxActiveMs = 0;
        _evalWindowBuffer.clear();
      }
      return null;
    }

    // _DetectorPhase.evaluatingPostImpact
    return _updatePostImpactEval(ts, dtMs, aMagG, omega, speedKmh);
  }

  double? _estimatePreSpeed() {
    double? maxSpeed;
    for (final p in _preBuffer) {
      if (p.speedKmh != null) {
        maxSpeed = maxSpeed == null ? p.speedKmh! : max(maxSpeed, p.speedKmh!);
      }
    }
    return maxSpeed;
  }

  void _startImpactCollection(
    int ts,
    int dtMs,
    double aMagG,
    double omega,
    double? speedKmh,
  ) {
    _resetCandidate();
    _phase = _DetectorPhase.collectingImpact;
    _impactStartTsMs = ts;
    _impactPeakTsMs = ts;
    _peakG = aMagG;
    _peakOmega = omega;
    _preSpeedKmh = _estimatePreSpeed() ?? speedKmh;

    // Kiểm tra pha rơi tự do trong 900 ms trước va chạm & vận tốc góc trước va chạm
    int? ffStart;
    var maxFfDuration = 0;
    var preOmega = 0.0;
    for (final p in _preBuffer) {
      if (ts - p.tsMs <= FallCrashThresholds.freeFallLookbackMs &&
          p.tsMs < ts) {
        if (p.aMagG < FallCrashThresholds.freeFallMaxG) {
          ffStart ??= p.tsMs;
          maxFfDuration = max(maxFfDuration, p.tsMs - ffStart + 20);
        } else {
          ffStart = null;
        }
      }
      if (ts - p.tsMs <= 700 && ts - p.tsMs >= 40) {
        if (p.omegaMag > preOmega) preOmega = p.omegaMag;
      }
    }
    _hadFreeFall =
        maxFfDuration >= FallCrashThresholds.freeFallMinDurationMs;
    _preOmegaPeak = preOmega;

    // Tính cả các mẫu liền kề ngay trước thời điểm kích hoạt đạt ngưỡng >= 1.8g / >= 2.0g
    // (ví dụ chuỗi ramp [1.80g, 2.60g, 1.80g] = 60 ms).
    if (_preBuffer.isNotEmpty) {
      if (aMagG >= FallCrashThresholds.fallPulseThresholdG) {
        var pulse18Start = ts;
        var prevTs18 = ts;
        for (var i = _preBuffer.length - 1; i >= 0; i--) {
          final p = _preBuffer[i];
          if (p.tsMs >= ts) continue;
          if (p.aMagG >= FallCrashThresholds.fallPulseThresholdG &&
              (prevTs18 - p.tsMs) <= 60) {
            pulse18Start = p.tsMs;
            prevTs18 = p.tsMs;
          } else {
            break;
          }
        }
        _curPulse18StartMs = pulse18Start;
      }
      if (aMagG >= FallCrashThresholds.rigidDropPulseThresholdG) {
        var pulse20Start = ts;
        var prevTs20 = ts;
        for (var i = _preBuffer.length - 1; i >= 0; i--) {
          final p = _preBuffer[i];
          if (p.tsMs >= ts) continue;
          if (p.aMagG >= FallCrashThresholds.rigidDropPulseThresholdG &&
              (prevTs20 - p.tsMs) <= 60) {
            pulse20Start = p.tsMs;
            prevTs20 = p.tsMs;
          } else {
            break;
          }
        }
        _curPulse20StartMs = pulse20Start;
      }
    }

    _updatePulseMetrics(ts, dtMs, aMagG);
  }

  void _updateImpactCollection(
    int ts,
    int dtMs,
    double aMagG,
    double omega,
    double? speedKmh,
  ) {
    if (aMagG > _peakG) {
      _peakG = aMagG;
      _impactPeakTsMs = ts;
    }
    if (omega > _peakOmega) _peakOmega = omega;
    if (speedKmh != null) _postSpeedKmh = speedKmh;
    _updatePulseMetrics(ts, dtMs, aMagG);
  }

  void _updatePulseMetrics(int ts, int dtMs, double aMagG) {
    if (aMagG >= FallCrashThresholds.fallPulseThresholdG) {
      if (_curPulse18StartMs < 0) _curPulse18StartMs = ts;
      final dur = ts - _curPulse18StartMs + dtMs;
      if (dur > _maxPulse18Ms) _maxPulse18Ms = dur;
    } else {
      _curPulse18StartMs = -1;
    }

    if (aMagG >= FallCrashThresholds.rigidDropPulseThresholdG) {
      _sawPrimaryPeak20 = true;
      if (_curPulse20StartMs < 0) _curPulse20StartMs = ts;
      final dur = ts - _curPulse20StartMs + dtMs;
      if (dur > _maxPulse20Ms) _maxPulse20Ms = dur;
    } else {
      _curPulse20StartMs = -1;
    }

    // Phát hiện đỉnh nảy đàn hồi thứ cấp (rơi điện thoại xuống sàn gạch/bê tông)
    _updateElasticRebound(ts, aMagG);
  }

  void _updateElasticRebound(int ts, double aMagG) {
    if (!_sawPrimaryPeak20 || _hasElasticRebound) return;
    if (aMagG < FallCrashThresholds.rigidDropElasticDipMaxG) {
      _sawPostPeakDip13 = true;
      _dipTsMs = ts;
    } else if (_sawPostPeakDip13 &&
        (ts - _dipTsMs) <= FallCrashThresholds.rigidDropReboundWindowMs &&
        aMagG >= FallCrashThresholds.rigidDropElasticReboundMinG) {
      _hasElasticRebound = true;
    }
  }

  FallCrashDetectionEvent? _updatePostImpactEval(
    int ts,
    int dtMs,
    double aMagG,
    double omega,
    double? speedKmh,
  ) {
    final elapsedSincePeak = ts - _impactPeakTsMs;
    if (elapsedSincePeak <= 450) {
      _updateElasticRebound(ts, aMagG);
    }
    if (speedKmh != null && elapsedSincePeak >= 1000) {
      _postSpeedKmh = speedKmh;
    }

    if (elapsedSincePeak >= FallCrashThresholds.postImpactEvalStartMs &&
        elapsedSincePeak <= FallCrashThresholds.postImpactEvalEndMs) {
      _evalWindowBuffer.add(
        _HistoryPoint(
          tsMs: ts,
          aMagG: aMagG,
          omegaMag: omega,
          speedKmh: speedKmh,
        ),
      );
      _evalWindowBuffer.removeWhere((p) => ts - p.tsMs > 400);

      // 1. Đếm thời gian bất động liên tục
      final isStillSample =
          (aMagG - 1.0).abs() <= FallCrashThresholds.stillnessAccelToleranceG &&
          omega <= FallCrashThresholds.stillnessMaxOmegaRadS;
      if (isStillSample) {
        if (_stillStartMs < 0) _stillStartMs = ts;
        final stillDur = ts - _stillStartMs + dtMs;
        if (stillDur > _maxStillMs) _maxStillMs = stillDur;
      } else {
        _stillStartMs = -1;
      }

      // 2. Đếm chuyển động nhặt máy / di chuyển tiếp sau va chạm
      final accelStd = _stdDevAccel(_evalWindowBuffer);
      final isActiveSample =
          omega > FallCrashThresholds.pickupOmegaMinRadS ||
          accelStd > FallCrashThresholds.pickupAccelStdMinG;
      if (isActiveSample) {
        if (_activeStartMs < 0) _activeStartMs = ts;
        final actDur = ts - _activeStartMs + dtMs;
        if (actDur > _maxActiveMs) _maxActiveMs = actDur;
      } else {
        _activeStartMs = -1;
      }
    }

    if (elapsedSincePeak < FallCrashThresholds.postImpactEvalEndMs) {
      return null;
    }

    // Kết thúc cửa sổ [500ms .. 4500ms]: ra quyết định cuối cùng
    final decision = _evaluateCandidate(ts);
    _phase = _DetectorPhase.idle;
    _resetCandidate();
    if (decision != null) {
      _lastTriggeredAtMs = ts;
    }
    return decision;
  }

  double _stdDevAccel(List<_HistoryPoint> points) {
    if (points.length < 3) return 0.0;
    var sum = 0.0;
    for (final p in points) {
      sum += p.aMagG;
    }
    final mean = sum / points.length;
    var sq = 0.0;
    for (final p in points) {
      final d = p.aMagG - mean;
      sq += d * d;
    }
    return sqrt(sq / points.length);
  }

  FallCrashDetectionEvent? _evaluateCandidate(int ts) {
    final preV = _preSpeedKmh;
    final postV = _postSpeedKmh;

    // 1. Bộ lọc ổ gà / gờ giảm tốc: xe vẫn tiếp tục di chuyển > 8 km/h
    final continuingToRide =
        preV != null &&
        preV >= FallCrashThresholds.crashPreSpeedMinKmh &&
        postV != null &&
        postV > FallCrashThresholds.potholePostSpeedMinKmh;
    if (continuingToRide) {
      return null;
    }

    // 2. Ngoại lệ va chạm cực mạnh (>= 6.5g + dừng hẳn từ >= 20 km/h)
    if (_peakG >= FallCrashThresholds.severeCrashOverrideMinG &&
        preV != null &&
        preV >= FallCrashThresholds.severeCrashPreSpeedMinKmh &&
        (postV == null ||
            postV <= FallCrashThresholds.severeCrashPostSpeedMaxKmh)) {
      return FallCrashDetectionEvent(
        kind: 'crash_detection',
        detectedAtMs: ts,
        peakG: _peakG,
        peakOmegaRadS: _peakOmega,
        preSpeedKmh: preV,
        postSpeedKmh: postV,
        reason: 'severe_crash_override',
      );
    }

    // 3. Yêu cầu bất động >= 2.5s và không có hoạt động nhặt máy / đi lại >= 0.8s
    if (_maxActiveMs >= FallCrashThresholds.pickupMinDurationMs ||
        _maxStillMs < FallCrashThresholds.postImpactStillnessMinMs) {
      return null;
    }

    // 4. Bộ lọc rơi điện thoại xuống nền cứng nằm yên 5s:
    //    (a) xung va chạm rất hẹp < 60ms trên 1.8g (sàn cứng nảy sắc)
    //    hoặc (b) xung >= 2.0g hẹp < 45ms + nảy đàn hồi phụ (kể cả fumble-drop có xoay nhẹ)
    final isRigidFloorPhoneDrop =
        _maxPulse18Ms < FallCrashThresholds.fallMinPulseWidthMs ||
        (_maxPulse20Ms < FallCrashThresholds.rigidDropMaxPulseWidthMs &&
            _hasElasticRebound);

    // 5. Va chạm xe máy
    final hasRidingSpeed =
        preV != null && preV >= FallCrashThresholds.crashPreSpeedMinKmh;
    final hasRapidStop =
        hasRidingSpeed &&
        postV != null &&
        (preV - postV) >= FallCrashThresholds.crashDeltaVMinKmh &&
        postV <= FallCrashThresholds.crashPostSpeedMaxKmh;

    if (hasRidingSpeed &&
        !continuingToRide &&
        (_peakG >= FallCrashThresholds.crashImpactMinG ||
            (_peakG >= FallCrashThresholds.crashAssistedMinG && hasRapidStop))) {
      return FallCrashDetectionEvent(
        kind: 'crash_detection',
        detectedAtMs: ts,
        peakG: _peakG,
        peakOmegaRadS: _peakOmega,
        preSpeedKmh: preV,
        postSpeedKmh: postV,
        reason: hasRapidStop ? 'crash_deceleration_stop' : 'crash_high_g_still',
      );
    }

    if (isRigidFloorPhoneDrop) {
      return null;
    }

    // Trường hợp không có GPS speed nhưng xung đủ rộng & gia tốc va chạm >= 4.2g
    if (preV == null && _peakG >= FallCrashThresholds.crashImpactMinG) {
      return FallCrashDetectionEvent(
        kind: 'crash_detection',
        detectedAtMs: ts,
        peakG: _peakG,
        peakOmegaRadS: _peakOmega,
        reason: 'crash_high_g_still',
      );
    }

    // 6. Ngã người (damped body impact >= 60ms, >= 2.6g, >= 2.4 rad/s, bất động >= 2.5s)
    if (_peakG >= FallCrashThresholds.fallImpactMinG &&
        _peakOmega >= FallCrashThresholds.fallImpactMinOmegaRadS &&
        (_hadFreeFall || _preOmegaPeak >= 1.4)) {
      return FallCrashDetectionEvent(
        kind: 'fall_detection',
        detectedAtMs: ts,
        peakG: _peakG,
        peakOmegaRadS: _peakOmega,
        preSpeedKmh: preV,
        postSpeedKmh: postV,
        reason: _hadFreeFall ? 'free_fall_impact_still' : 'collapse_rotation_still',
      );
    }

    return null;
  }
}
