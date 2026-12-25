import 'package:sos_safe_family/data/services/fall_crash_detector.dart';

/// Kịch bản cảm biến 50 Hz đã gán nhãn để kiểm chuẩn tỷ lệ báo nhầm (FPR) và bỏ sót (FNR).
class LabeledSensorScenario {
  const LabeledSensorScenario({
    required this.id,
    required this.description,
    required this.category,
    required this.expectedKind,
    required this.samples,
  });

  final String id;
  final String description;
  final String category; // 'positive_fall' | 'positive_crash' | 'negative_drop' | 'negative_adl' | 'negative_vehicle'
  /// `null` = âm tính (không được báo SOS), `'fall_detection'` hoặc `'crash_detection'` = dương tính.
  final String? expectedKind;
  final List<SensorSample> samples;
}

const double _g = FallCrashThresholds.standardGravityMs2;

SensorSample _sample(
  int tsMs, {
  double g = 1.0,
  double gx = 0.0,
  double gy = 0.0,
  double gz = 0.0,
  double? speedKmh,
}) {
  return SensorSample(
    timestampMs: tsMs,
    ax: 0.0,
    ay: 0.0,
    az: g * _g,
    gx: gx,
    gy: gy,
    gz: gz,
    speedMps: speedKmh == null ? null : speedKmh / 3.6,
  );
}

List<SensorSample> _buildScenario({
  required List<(double g, double omega, double? speedKmh)> frames,
  int startTsMs = 1000,
  int stepMs = 20,
}) {
  final out = <SensorSample>[];
  var ts = startTsMs;
  for (final f in frames) {
    out.add(_sample(ts, g: f.$1, gx: f.$2, speedKmh: f.$3));
    ts += stepMs;
  }
  return out;
}

void _appendSteady(
  List<(double, double, double?)> list,
  int count, {
  double g = 1.0,
  double omega = 0.04,
  double? speedKmh,
}) {
  for (var i = 0; i < count; i++) {
    final jitter = (i.isEven ? 0.01 : -0.01);
    list.add((g + jitter, omega, speedKmh));
  }
}

/// Tập 27 kịch bản chuẩn 50 Hz (11 dương tính: 7 ngã + 4 va chạm xe máy;
/// 16 âm tính khó: rơi điện thoại nhặt lên, rơi nền cứng nằm yên 5s, ổ gà 30 km/h, sinh hoạt hằng ngày).
List<LabeledSensorScenario> buildFallCrashBenchmarkDataset() {
  final scenarios = <LabeledSensorScenario>[];

  // ---------------- POSITIVE FALLS (7) ----------------

  // 1. Forward fall (walk -> free-fall + torso rotation -> damped body impact 100ms -> still 4.6s)
  {
    final f = <(double, double, double?)>[];
    _appendSteady(f, 25, g: 1.05, omega: 0.35); // 500ms walk
    _appendSteady(f, 7, g: 0.35, omega: 2.8); // 140ms free-fall + topple
    f.addAll([
      (2.1, 3.1, null),
      (3.15, 3.3, null),
      (2.9, 2.9, null),
      (2.4, 2.1, null),
      (1.85, 1.4, null),
    ]); // 100ms damped body impact >= 1.8g
    _appendSteady(f, 15, g: 1.02, omega: 0.15); // 300ms settle
    _appendSteady(f, 230, g: 1.0, omega: 0.05); // 4.6s motionless
    scenarios.add(
      LabeledSensorScenario(
        id: 'pos_forward_fall',
        description: 'Ngã chúi về phía trước khi đang đi bộ, bất động 4,6s',
        category: 'positive_fall',
        expectedKind: 'fall_detection',
        samples: _buildScenario(frames: f),
      ),
    );
  }

  // 2. Backward fall
  {
    final f = <(double, double, double?)>[];
    _appendSteady(f, 25, g: 1.0, omega: 0.1);
    _appendSteady(f, 6, g: 0.32, omega: 3.1); // 120ms free-fall
    f.addAll([
      (2.2, 3.2, null),
      (3.5, 3.6, null),
      (3.0, 2.8, null),
      (2.1, 1.9, null),
      (1.82, 1.1, null),
    ]);
    _appendSteady(f, 15, g: 1.04, omega: 0.18);
    _appendSteady(f, 230, g: 1.0, omega: 0.04);
    scenarios.add(
      LabeledSensorScenario(
        id: 'pos_backward_fall',
        description: 'Trượt chân ngã ngửa ra sau, nằm bất động',
        category: 'positive_fall',
        expectedKind: 'fall_detection',
        samples: _buildScenario(frames: f),
      ),
    );
  }

  // 3. Sideways fall
  {
    final f = <(double, double, double?)>[];
    _appendSteady(f, 25, g: 1.02, omega: 0.25);
    _appendSteady(f, 5, g: 0.38, omega: 2.7); // 100ms
    f.addAll([
      (2.0, 2.8, null),
      (2.9, 2.95, null),
      (2.5, 2.4, null),
      (1.9, 1.5, null),
    ]); // 80ms >= 1.8g
    _appendSteady(f, 15, g: 1.01, omega: 0.1);
    _appendSteady(f, 230, g: 1.0, omega: 0.05);
    scenarios.add(
      LabeledSensorScenario(
        id: 'pos_sideways_fall',
        description: 'Ngã ngang đập hông/vai, bất động sau va chạm',
        category: 'positive_fall',
        expectedKind: 'fall_detection',
        samples: _buildScenario(frames: f),
      ),
    );
  }

  // 4. Elderly slow collapse (no sharp free-fall, strong posture slump rotation + body impact)
  {
    final f = <(double, double, double?)>[];
    _appendSteady(f, 25, g: 1.0, omega: 0.1);
    _appendSteady(f, 10, g: 0.62, omega: 2.55); // slow slump
    f.addAll([
      (1.9, 2.7, null),
      (2.75, 2.8, null),
      (2.4, 2.2, null),
      (1.95, 1.5, null),
      (1.82, 0.9, null),
    ]);
    _appendSteady(f, 15, g: 1.0, omega: 0.1);
    _appendSteady(f, 230, g: 1.0, omega: 0.03);
    scenarios.add(
      LabeledSensorScenario(
        id: 'pos_elderly_slow_collapse',
        description: 'Người cao tuổi khuỵu ngã chậm do tụt huyết áp, nằm yên',
        category: 'positive_fall',
        expectedKind: 'fall_detection',
        samples: _buildScenario(frames: f),
      ),
    );
  }

  // 5. Stair fall
  {
    final f = <(double, double, double?)>[];
    _appendSteady(f, 25, g: 1.1, omega: 0.4);
    _appendSteady(f, 6, g: 0.30, omega: 3.7);
    f.addAll([
      (2.3, 3.6, null),
      (3.9, 4.0, null),
      (3.2, 3.1, null),
      (2.4, 2.2, null),
      (1.9, 1.2, null),
    ]);
    _appendSteady(f, 15, g: 1.03, omega: 0.2);
    _appendSteady(f, 230, g: 1.0, omega: 0.05);
    scenarios.add(
      LabeledSensorScenario(
        id: 'pos_stair_fall',
        description: 'Ngã hụt bậc cầu thang, va chạm mạnh và bất động',
        category: 'positive_fall',
        expectedKind: 'fall_detection',
        samples: _buildScenario(frames: f),
      ),
    );
  }

  // 6. Bathroom slip
  {
    final f = <(double, double, double?)>[];
    _appendSteady(f, 20, g: 1.0, omega: 0.2);
    _appendSteady(f, 6, g: 0.28, omega: 3.2);
    f.addAll([
      (2.05, 3.1, null),
      (3.2, 3.25, null),
      (2.6, 2.3, null),
      (1.85, 1.4, null),
    ]);
    _appendSteady(f, 15, g: 1.0, omega: 0.12);
    _appendSteady(f, 230, g: 1.0, omega: 0.04);
    scenarios.add(
      LabeledSensorScenario(
        id: 'pos_bathroom_slip',
        description: 'Trượt chân nền ướt nhà tắm, nằm bất động',
        category: 'positive_fall',
        expectedKind: 'fall_detection',
        samples: _buildScenario(frames: f),
      ),
    );
  }

  // 7. Nighttime syncope collapse
  {
    final f = <(double, double, double?)>[];
    _appendSteady(f, 20, g: 1.0, omega: 0.15);
    _appendSteady(f, 5, g: 0.42, omega: 2.5);
    f.addAll([
      (1.9, 2.6, null),
      (2.8, 2.75, null),
      (2.3, 2.0, null),
      (1.85, 1.1, null),
    ]);
    _appendSteady(f, 15, g: 1.0, omega: 0.08);
    _appendSteady(f, 230, g: 1.0, omega: 0.03);
    scenarios.add(
      LabeledSensorScenario(
        id: 'pos_night_syncope',
        description: 'Ngất xỉu ban đêm và bất động hoàn toàn',
        category: 'positive_fall',
        expectedKind: 'fall_detection',
        samples: _buildScenario(frames: f),
      ),
    );
  }

  // ---------------- POSITIVE MOTORBIKE CRASHES (4) ----------------

  // 8. Motorbike lowside 32 km/h -> 0 (impact 3.5g + rapid deceleration)
  {
    final f = <(double, double, double?)>[];
    _appendSteady(f, 30, g: 1.02, omega: 0.2, speedKmh: 32.0);
    f.addAll([
      (2.2, 3.0, 26.0),
      (3.5, 3.6, 16.0),
      (3.1, 3.2, 8.0),
      (2.4, 2.2, 3.0),
      (1.9, 1.4, 1.0),
    ]);
    _appendSteady(f, 20, g: 1.05, omega: 0.25, speedKmh: 0.0);
    _appendSteady(f, 230, g: 1.0, omega: 0.05, speedKmh: 0.0);
    scenarios.add(
      LabeledSensorScenario(
        id: 'pos_motorbike_lowside_32kmh',
        description: 'Trượt ngã xe máy ở 32 km/h, dừng hẳn và nằm bất động',
        category: 'positive_crash',
        expectedKind: 'crash_detection',
        samples: _buildScenario(frames: f),
      ),
    );
  }

  // 9. Motorbike frontal collision 35 km/h -> 0 (impact 4.9g)
  {
    final f = <(double, double, double?)>[];
    _appendSteady(f, 30, g: 1.03, omega: 0.18, speedKmh: 35.0);
    f.addAll([
      (2.8, 3.4, 25.0),
      (4.9, 4.5, 10.0),
      (4.1, 3.8, 3.0),
      (2.7, 2.4, 0.5),
      (1.95, 1.3, 0.0),
    ]);
    _appendSteady(f, 20, g: 1.02, omega: 0.15, speedKmh: 0.0);
    _appendSteady(f, 230, g: 1.0, omega: 0.04, speedKmh: 0.0);
    scenarios.add(
      LabeledSensorScenario(
        id: 'pos_motorbike_collision_35kmh',
        description: 'Va chạm xe máy ở 35 km/h (4,9g), dừng về 0 km/h',
        category: 'positive_crash',
        expectedKind: 'crash_detection',
        samples: _buildScenario(frames: f),
      ),
    );
  }

  // 10. High-G crash 50 km/h (7.2g) even with post-crash tumble (severe override)
  {
    final f = <(double, double, double?)>[];
    _appendSteady(f, 30, g: 1.04, omega: 0.22, speedKmh: 50.0);
    f.addAll([
      (3.5, 4.2, 34.0),
      (7.2, 5.6, 15.0),
      (5.4, 4.8, 5.0),
      (3.1, 3.0, 2.0),
      (2.1, 2.0, 0.0),
    ]);
    _appendSteady(f, 60, g: 1.3, omega: 1.6, speedKmh: 0.0); // 1.2s tumble
    _appendSteady(f, 180, g: 1.0, omega: 0.08, speedKmh: 0.0);
    scenarios.add(
      LabeledSensorScenario(
        id: 'pos_motorbike_high_g_50kmh',
        description: 'Tai nạn xe máy tốc độ cao 50 km/h (7,2g, có lăn sau va chạm)',
        category: 'positive_crash',
        expectedKind: 'crash_detection',
        samples: _buildScenario(frames: f),
      ),
    );
  }

  // 11. Motorbike T-bone 22 km/h -> 1 km/h (4.4g)
  {
    final f = <(double, double, double?)>[];
    _appendSteady(f, 30, g: 1.01, omega: 0.15, speedKmh: 22.0);
    f.addAll([
      (2.4, 3.1, 14.0),
      (4.4, 4.1, 5.0),
      (3.6, 3.3, 1.5),
      (2.2, 1.9, 1.0),
      (1.85, 1.0, 1.0),
    ]);
    _appendSteady(f, 20, g: 1.02, omega: 0.12, speedKmh: 1.0);
    _appendSteady(f, 230, g: 1.0, omega: 0.05, speedKmh: 1.0);
    scenarios.add(
      LabeledSensorScenario(
        id: 'pos_motorbike_tbone_22kmh',
        description: 'Va chạm ngang xe máy ở 22 km/h (4,4g), dừng hẳn',
        category: 'positive_crash',
        expectedKind: 'crash_detection',
        samples: _buildScenario(frames: f),
      ),
    );
  }

  // ---------------- HARD NEGATIVES: PHONE DROPS (6) ----------------

  // 12. Drop phone from desk 1m onto tile floor & pick up
  {
    final f = <(double, double, double?)>[];
    _appendSteady(f, 20, g: 1.0, omega: 0.2);
    _appendSteady(f, 22, g: 0.12, omega: 0.6); // 440ms free-fall
    f.addAll([
      (4.1, 2.7, null), // 20ms sharp rigid spike
      (0.85, 1.2, null),
      (1.1, 0.9, null),
      (1.9, 1.4, null), // elastic bounce at +60ms
    ]);
    _appendSteady(f, 50, g: 1.0, omega: 0.04); // 1.0s pause on floor
    _appendSteady(f, 80, g: 1.15, omega: 2.3); // picked up at +1.0s for 1.6s
    _appendSteady(f, 110, g: 1.0, omega: 0.2);
    scenarios.add(
      LabeledSensorScenario(
        id: 'neg_drop_desk_pickup',
        description: 'Rơi điện thoại từ bàn 1m xuống nền gạch rồi nhặt lên',
        category: 'negative_drop',
        expectedKind: null,
        samples: _buildScenario(frames: f),
      ),
    );
  }

  // 13. Drop phone onto hard floor and leave COMPLETELY STATIONARY 5s (NO pickup!)
  {
    final f = <(double, double, double?)>[];
    _appendSteady(f, 20, g: 1.0, omega: 0.15);
    _appendSteady(f, 22, g: 0.10, omega: 0.7); // 440ms free-fall, low pre-omega
    f.addAll([
      (3.8, 2.5, null), // 20ms rigid tile spike (< 60ms)
      (0.90, 0.9, null),
      (1.05, 0.8, null),
      (1.85, 1.3, null), // secondary elastic bounce
    ]);
    _appendSteady(f, 260, g: 1.0, omega: 0.02); // 5.2s motionless on floor!
    scenarios.add(
      LabeledSensorScenario(
        id: 'neg_drop_hard_floor_stationary_5s',
        description: 'Rơi điện thoại xuống sàn gạch và nằm yên hoàn toàn 5 giây',
        category: 'negative_drop',
        expectedKind: null,
        samples: _buildScenario(frames: f),
      ),
    );
  }

  // 14. Drop phone with slight spin onto concrete & stay stationary 5s
  {
    final f = <(double, double, double?)>[];
    _appendSteady(f, 20, g: 1.0, omega: 0.3);
    _appendSteady(f, 20, g: 0.15, omega: 1.4); // 400ms spin drop
    f.addAll([
      (3.4, 2.6, null),
      (2.1, 1.9, null), // 40ms rigid (< 60ms on 1.8g? wait 2 samples = 40ms)
      (0.95, 0.9, null),
      (1.75, 1.2, null), // elastic rebound
    ]);
    _appendSteady(f, 260, g: 1.0, omega: 0.02); // 5.2s motionless
    scenarios.add(
      LabeledSensorScenario(
        id: 'neg_drop_concrete_spin_stationary_5s',
        description: 'Rơi điện thoại xoay nhẹ xuống bê tông và nằm yên 5 giây',
        category: 'negative_drop',
        expectedKind: null,
        samples: _buildScenario(frames: f),
      ),
    );
  }

  // 15. Drop phone from chest height 1.3m onto tile & stay stationary 5s (4.5g spike!)
  {
    final f = <(double, double, double?)>[];
    _appendSteady(f, 20, g: 1.0, omega: 0.25);
    _appendSteady(f, 25, g: 0.08, omega: 0.9); // 500ms drop
    f.addAll([
      (4.5, 2.8, null), // 20ms narrow rigid spike
      (0.80, 1.0, null),
      (1.10, 0.7, null),
      (1.72, 1.1, null),
    ]);
    _appendSteady(f, 260, g: 1.0, omega: 0.01);
    scenarios.add(
      LabeledSensorScenario(
        id: 'neg_drop_chest_height_stationary_5s',
        description: 'Rơi điện thoại từ độ cao ngực 1,3m xuống sàn gạch nằm yên 5s',
        category: 'negative_drop',
        expectedKind: null,
        samples: _buildScenario(frames: f),
      ),
    );
  }

  // 16. Drop phone onto soft bed
  {
    final f = <(double, double, double?)>[];
    _appendSteady(f, 20, g: 1.0, omega: 0.2);
    _appendSteady(f, 18, g: 0.15, omega: 0.9);
    f.addAll([
      (1.75, 1.1, null),
      (1.9, 1.2, null),
      (1.6, 0.9, null),
      (1.3, 0.5, null),
    ]);
    _appendSteady(f, 250, g: 1.0, omega: 0.02);
    scenarios.add(
      LabeledSensorScenario(
        id: 'neg_drop_onto_bed',
        description: 'Làm rơi điện thoại lên nệm giường êm',
        category: 'negative_drop',
        expectedKind: null,
        samples: _buildScenario(frames: f),
      ),
    );
  }

  // 17. Toss phone onto sofa
  {
    final f = <(double, double, double?)>[];
    _appendSteady(f, 20, g: 1.0, omega: 0.5);
    _appendSteady(f, 15, g: 0.25, omega: 3.2);
    f.addAll([
      (2.1, 1.8, null),
      (1.9, 1.5, null),
      (1.4, 0.8, null),
    ]);
    _appendSteady(f, 250, g: 1.0, omega: 0.02);
    scenarios.add(
      LabeledSensorScenario(
        id: 'neg_toss_onto_sofa',
        description: 'Ném điện thoại lên ghế sofa',
        category: 'negative_drop',
        expectedKind: null,
        samples: _buildScenario(frames: f),
      ),
    );
  }

  // ---------------- HARD NEGATIVES: VEHICLE / POTHOLE (3) ----------------

  // 18. Motorbike speed bump 25 km/h
  {
    final f = <(double, double, double?)>[];
    _appendSteady(f, 30, g: 1.02, omega: 0.2, speedKmh: 25.0);
    f.addAll([
      (2.3, 1.6, 24.0),
      (3.15, 1.9, 23.0),
      (2.4, 1.4, 23.0),
      (1.85, 0.9, 23.5),
    ]);
    _appendSteady(f, 240, g: 1.05, omega: 0.25, speedKmh: 24.0);
    scenarios.add(
      LabeledSensorScenario(
        id: 'neg_motorbike_speed_bump_25kmh',
        description: 'Chạy xe máy qua gờ giảm tốc ở 25 km/h và đi tiếp',
        category: 'negative_vehicle',
        expectedKind: null,
        samples: _buildScenario(frames: f),
      ),
    );
  }

  // 19. Motorbike deep pothole 30 km/h
  {
    final f = <(double, double, double?)>[];
    _appendSteady(f, 30, g: 1.05, omega: 0.25, speedKmh: 30.0);
    f.addAll([
      (2.6, 2.2, 26.0),
      (3.85, 2.7, 22.0),
      (2.9, 2.1, 24.0),
      (1.9, 1.2, 26.0),
    ]);
    _appendSteady(f, 240, g: 1.08, omega: 0.3, speedKmh: 27.0);
    scenarios.add(
      LabeledSensorScenario(
        id: 'neg_motorbike_pothole_30kmh',
        description: 'Sụp ổ gà mạnh ở 30 km/h (3,85g) nhưng xe vẫn tiếp tục chạy 27 km/h',
        category: 'negative_vehicle',
        expectedKind: null,
        samples: _buildScenario(frames: f),
      ),
    );
  }

  // 20. Hard braking 40 -> 0 km/h without crash
  {
    final f = <(double, double, double?)>[];
    _appendSteady(f, 30, g: 1.01, omega: 0.12, speedKmh: 40.0);
    for (var i = 0; i < 40; i++) {
      final v = (40.0 - i).clamp(0.0, 40.0);
      f.add((1.55, 0.45, v));
    }
    _appendSteady(f, 230, g: 1.0, omega: 0.05, speedKmh: 0.0);
    scenarios.add(
      LabeledSensorScenario(
        id: 'neg_motorbike_hard_brake_40to0',
        description: 'Phanh gấp xe máy từ 40 về 0 km/h ở đèn đỏ (không va chạm)',
        category: 'negative_vehicle',
        expectedKind: null,
        samples: _buildScenario(frames: f),
      ),
    );
  }

  // ---------------- HARD NEGATIVES: ACTIVITIES OF DAILY LIVING (7) ----------------

  // 21. Sit down fast
  {
    final f = <(double, double, double?)>[];
    _appendSteady(f, 25, g: 1.0, omega: 0.2);
    f.addAll([(1.7, 1.1, null), (2.05, 1.3, null), (1.8, 1.0, null)]);
    _appendSteady(f, 240, g: 1.0, omega: 0.08);
    scenarios.add(
      LabeledSensorScenario(
        id: 'neg_sit_down_fast',
        description: 'Ngồi phịch xuống ghế nhanh',
        category: 'negative_adl',
        expectedKind: null,
        samples: _buildScenario(frames: f),
      ),
    );
  }

  // 22. Jumping jacks
  {
    final f = <(double, double, double?)>[];
    for (var j = 0; j < 12; j++) {
      _appendSteady(f, 8, g: 0.45, omega: 1.4);
      f.addAll([(2.8, 2.5, null), (2.9, 2.6, null), (2.0, 1.8, null)]);
      _appendSteady(f, 10, g: 1.1, omega: 1.1);
    }
    scenarios.add(
      LabeledSensorScenario(
        id: 'neg_jumping_jacks',
        description: 'Nhảy tại chỗ liên tục (bật nhảy thể dục)',
        category: 'negative_adl',
        expectedKind: null,
        samples: _buildScenario(frames: f),
      ),
    );
  }

  // 23. Jogging
  {
    final f = <(double, double, double?)>[];
    for (var s = 0; s < 15; s++) {
      _appendSteady(f, 10, g: 0.85, omega: 1.3, speedKmh: 9.0);
      f.addAll([(2.65, 2.4, 9.0), (2.1, 1.9, 9.0)]);
      _appendSteady(f, 6, g: 1.2, omega: 1.1, speedKmh: 9.0);
    }
    scenarios.add(
      LabeledSensorScenario(
        id: 'neg_jogging_pace',
        description: 'Chạy bộ tốc độ 9 km/h',
        category: 'negative_adl',
        expectedKind: null,
        samples: _buildScenario(frames: f),
      ),
    );
  }

  // 24. Brisk stairs descent
  {
    final f = <(double, double, double?)>[];
    for (var s = 0; s < 15; s++) {
      _appendSteady(f, 12, g: 0.9, omega: 0.9);
      f.addAll([(2.2, 1.6, null), (1.7, 1.2, null)]);
    }
    scenarios.add(
      LabeledSensorScenario(
        id: 'neg_brisk_stairs_descent',
        description: 'Đi bộ xuống cầu thang nhanh',
        category: 'negative_adl',
        expectedKind: null,
        samples: _buildScenario(frames: f),
      ),
    );
  }

  // 25. Pocket tap while walking
  {
    final f = <(double, double, double?)>[];
    _appendSteady(f, 25, g: 1.05, omega: 0.45);
    f.add((2.95, 1.1, null)); // 20ms hand tap on pocket
    _appendSteady(f, 240, g: 1.12, omega: 0.9); // walking continues
    scenarios.add(
      LabeledSensorScenario(
        id: 'neg_pocket_tap_walking',
        description: 'Vỗ tay vào túi quần khi đang đi bộ',
        category: 'negative_adl',
        expectedKind: null,
        samples: _buildScenario(frames: f),
      ),
    );
  }

  // 26. Vigorous phone shake
  {
    final f = <(double, double, double?)>[];
    for (var i = 0; i < 40; i++) {
      f.add((i.isEven ? 3.5 : 0.6, 5.0, null));
    }
    _appendSteady(f, 220, g: 1.05, omega: 0.85); // still holding in hand moving
    scenarios.add(
      LabeledSensorScenario(
        id: 'neg_vigorous_phone_shake',
        description: 'Lắc mạnh điện thoại trong tay rồi cầm di chuyển nhẹ',
        category: 'negative_adl',
        expectedKind: null,
        samples: _buildScenario(frames: f),
      ),
    );
  }

  // 27. Put phone firmly on desk
  {
    final f = <(double, double, double?)>[];
    _appendSteady(f, 20, g: 1.0, omega: 0.25);
    f.add((1.85, 0.4, null));
    _appendSteady(f, 240, g: 1.0, omega: 0.01);
    scenarios.add(
      LabeledSensorScenario(
        id: 'neg_place_firmly_on_table',
        description: 'Đặt điện thoại mạnh xuống mặt bàn rồi để yên',
        category: 'negative_adl',
        expectedKind: null,
        samples: _buildScenario(frames: f),
      ),
    );
  }

  return scenarios;
}
