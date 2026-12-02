import '../../shared/data/account_rpc.dart';
import 'training_plan_kind.dart';

class GuidedTraining {
  const GuidedTraining({
    required this.kind,
    required this.index,
    required this.planCreatedAt,
  });

  final TrainingPlanKind kind;
  final int index;
  final String planCreatedAt;
  int get week => index ~/ 3;
  String get title => kind.targetForWeek(week);

  // 서버 일정과 동일한 한국 날짜를 사용합니다.
  static GuidedTraining? today(Object? raw, {DateTime? now}) {
    if (raw is! Map) return null;
    final kind = TrainingPlanKind.values
        .where((item) => item.id == raw['kind'])
        .firstOrNull;
    final start = DateTime.tryParse('${raw['start_day']}T00:00:00Z');
    final createdAt = raw['created_at'];
    final today = (now ?? DateTime.now()).toUtc().add(const Duration(hours: 9));
    if (kind == null || start == null || createdAt is! String) return null;
    final day = DateTime.utc(
      today.year,
      today.month,
      today.day,
    ).difference(start).inDays;
    if (day < 0 || day >= 28 || ![0, 2, 4].contains(day % 7)) return null;
    final index = (day ~/ 7) * 3 + (day % 7) ~/ 2;
    if ((raw['completed'] as List).any(
      (row) => (row as Map)['index'] == index,
    )) {
      return null;
    }
    return GuidedTraining(kind: kind, index: index, planCreatedAt: createdAt);
  }

  Future<void> reserve(AccountRpc service, String id) async {
    await service.call('reserve_guided_training', {
      'run_key': id,
      'plan_created_at': planCreatedAt,
      'target_index': index,
    });
  }

  Map<String, Object> toJson() => {
    'kind': kind.id,
    'index': index,
    'created_at': planCreatedAt,
  };

  static GuidedTraining? fromJson(Object? data) {
    if (data is! Map) return null;
    final kind = TrainingPlanKind.values
        .where((item) => item.id == data['kind'])
        .firstOrNull;
    final index = data['index'];
    final createdAt = data['created_at'];
    if (kind == null ||
        index is! int ||
        index < 0 ||
        index > 11 ||
        createdAt is! String) {
      return null;
    }
    return GuidedTraining(kind: kind, index: index, planCreatedAt: createdAt);
  }

  int phase(Duration elapsed, double meters) {
    if (kind != TrainingPlanKind.habit) {
      return meters >= kind.distanceKilometers(week) * 1000 ? 1 : 0;
    }
    final minutes = elapsed.inMinutes;
    final target = kind.habitMinutes(week);
    if (minutes >= target) return target;
    if (minutes < 2) return 0;
    if (minutes >= target - 2) return target - 2;
    return minutes;
  }

  String cue(int phase) {
    const done = '목표에 도달했어요. 준비되면 러닝을 종료해 주세요.';
    if (kind != TrainingPlanKind.habit) {
      return phase == 0 ? '$title 달려요.' : done;
    }
    final target = kind.habitMinutes(week);
    if (phase == target) return done;
    if (phase == 0) return '먼저 2분 동안 걸으며 시작해요.';
    if (phase == target - 2) return '마지막 2분은 편하게 걸어요.';
    return phase.isEven ? '1분 동안 편하게 달려요.' : '1분 동안 걸어요.';
  }
}
