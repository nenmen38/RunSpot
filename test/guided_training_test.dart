import 'package:flutter_test/flutter_test.dart';
import 'package:runquest/features/training/guided_training.dart';
import 'package:runquest/features/training/training_plan_kind.dart';

void main() {
  test('한국 날짜와 일정에 맞는 미완료 회차만 고릅니다', () {
    final plan = {
      'kind': 'habit',
      'start_day': '2026-12-01',
      'created_at': '2026-12-01T00:00:00Z',
      'completed': [],
    };
    expect(
      GuidedTraining.today(plan, now: DateTime.utc(2026, 12, 2, 14, 59)),
      isNull,
    );
    final now = DateTime.utc(2026, 12, 2, 15);
    expect(GuidedTraining.today(plan, now: now)?.index, 1);
    expect(
      GuidedTraining.today({
        ...plan,
        'completed': [
          {'index': 1},
        ],
      }, now: now),
      isNull,
    );
  });

  test('걷기·달리기 전환, 마무리와 거리 목표의 경계를 구분합니다', () {
    const habit = GuidedTraining(
      kind: TrainingPlanKind.habit,
      index: 0,
      planCreatedAt: 'plan',
    );
    const fiveK = GuidedTraining(
      kind: TrainingPlanKind.fiveK,
      index: 9,
      planCreatedAt: 'plan',
    );
    expect(
      habit.cue(habit.phase(const Duration(seconds: 119), 100)),
      contains('2분 동안 걸으며'),
    );
    expect(
      habit.cue(habit.phase(const Duration(minutes: 2), 100)),
      contains('달려요'),
    );
    expect(
      habit.cue(habit.phase(const Duration(minutes: 3), 100)),
      contains('걸어요'),
    );
    expect(
      habit.cue(habit.phase(const Duration(minutes: 8), 100)),
      contains('마지막 2분'),
    );
    expect(
      habit.cue(habit.phase(const Duration(minutes: 10), 100)),
      contains('도달'),
    );
    expect(fiveK.phase(Duration.zero, 4999), 0);
    expect(fiveK.phase(Duration.zero, 5000), 1);
    expect(GuidedTraining.fromJson(habit.toJson())?.toJson(), habit.toJson());
  });
}
