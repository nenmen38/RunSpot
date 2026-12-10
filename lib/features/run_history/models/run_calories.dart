import 'dart:math' as math;

import 'run_split.dart';

/// 체중과 페이스로 활동 중 총 소모 칼로리(kcal)를 추정합니다.
///
/// 미국스포츠의학회(ACSM)의 산소 소비량 식을 씁니다.
/// 달리기(분속 134m 이상)는 0.2 × 분속, 걷기는 0.1 × 분속을 이동 중 산소 소비량으로 씁니다.
/// 키가 있으면 뒤부아 체표면적과 성인 휴식 기준으로 같은 시간의 기본 소모량을 더합니다.
/// 키가 없으면 기존 ACSM 기본값(3.5 mL/kg/분)을 사용합니다.
///
/// 1km 구간 기록이 있으면 구간마다 따로 계산해 더하므로 중간에 페이스가 달라져도 반영됩니다.
/// 일시 정지한 시간은 빼고 계산합니다. 거리, 시간, 체중 중 하나라도 없으면 null입니다.
int? estimateRunCalories({
  required double distanceMeters,
  required int durationSeconds,
  List<RunSplit>? splits,
  required double? weightKg,
  double? heightCm,
}) {
  if (!distanceMeters.isFinite ||
      distanceMeters <= 0 ||
      durationSeconds <= 0 ||
      weightKg == null ||
      !weightKg.isFinite ||
      weightKg <= 0) {
    return null;
  }
  final restingKcalPerMinute =
      heightCm != null && heightCm.isFinite && heightCm > 0
      ? _restingEnergyPerMinute(heightCm, weightKg)
      : 3.5 * weightKg / 1000 * 5;
  final parts = [
    for (final split in splits ?? const <RunSplit>[])
      if (split.distanceMeters > 0 && split.duration.inMicroseconds > 0)
        (split.distanceMeters, split.duration.inMicroseconds / 6e7),
  ];
  if (parts.isEmpty) parts.add((distanceMeters, durationSeconds / 60));
  var kcal = 0.0;
  for (final (meters, minutes) in parts) {
    // GPS가 튄 구간이 칼로리를 부풀리지 않도록 분속은 시속 30km(500m)까지만 셉니다.
    final speed = (meters / minutes).clamp(0, 500).toDouble();
    final movementOxygen = (speed >= 134 ? 0.2 : 0.1) * speed;
    final movementKcalPerMinute = movementOxygen * weightKg / 1000 * 5;
    kcal += (movementKcalPerMinute + restingKcalPerMinute) * minutes;
  }
  return kcal.round();
}

double _restingEnergyPerMinute(double heightCm, double weightKg) {
  final area = 0.007184 * math.pow(heightCm, 0.725) * math.pow(weightKg, 0.425);
  // ASHRAE의 누운 자세 휴식 기준은 체표면적 1m²당 45 W입니다.
  return area * 45 * 60 / 4184;
}
