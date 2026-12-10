import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:runquest/features/run_history/models/run_calories.dart';
import 'package:runquest/features/run_history/models/run_record.dart';
import 'package:runquest/features/run_history/models/run_split.dart';
import 'package:runquest/features/run_history/widgets/run_record_details.dart';
import 'package:runquest/features/settings/appearance/app_appearance.dart';
import 'package:runquest/features/settings/body_measurements.dart';

class _Store implements AppearanceStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

void main() {
  test('페이스로 칼로리를 추정하고 빠를수록 같은 시간에 더 많이 씁니다', () {
    // 5km를 25분(분속 200m)에 달리면 65kg 기준 약 353kcal입니다.
    expect(
      estimateRunCalories(
        distanceMeters: 5000,
        durationSeconds: 1500,
        weightKg: 65,
      ),
      353,
    );
    // 체중이 무거우면 더 많이 씁니다.
    expect(
      estimateRunCalories(
        distanceMeters: 5000,
        durationSeconds: 1500,
        weightKg: 80,
      ),
      435,
    );
    // 걷는 속도(3km 36분)는 걷기 식으로 계산합니다.
    expect(
      estimateRunCalories(
        distanceMeters: 3000,
        durationSeconds: 2160,
        weightKg: 65,
      ),
      138,
    );
    // 구간 기록이 있으면 구간마다 계산해 더합니다.
    final mixed = estimateRunCalories(
      distanceMeters: 2000,
      durationSeconds: 900,
      weightKg: 65,
      splits: const [
        RunSplit(distanceMeters: 1000, duration: Duration(minutes: 4)),
        RunSplit(distanceMeters: 1000, duration: Duration(minutes: 11)),
      ],
    )!;
    // 4분 달린 1km(약 70kcal) + 11분 걸은 1km(약 45kcal)
    expect(mixed, 115);
    expect(
      estimateRunCalories(
        distanceMeters: 0,
        durationSeconds: 100,
        weightKg: 65,
      ),
      isNull,
    );
  });

  test('같은 페이스에서도 키와 체중에 따라 추정 칼로리가 달라집니다', () {
    int? calories(double heightCm, double weightKg) => estimateRunCalories(
      distanceMeters: 5000,
      durationSeconds: 1500,
      heightCm: heightCm,
      weightKg: weightKg,
    );

    expect(calories(150, 65), 351);
    expect(calories(195, 65), 356);
    expect(calories(195, 80), 434);
  });

  test('기존 체중 설정은 유지하고, 지운 값은 앱을 다시 열어도 복원하지 않습니다', () async {
    final store = _Store()..values['body.weight_kg'] = '72.5';
    final body = BodyMeasurements(store: store);
    addTearDown(body.dispose);
    await body.load();
    expect(body.weightKg, 72.5);
    expect(body.heightCm, isNull);

    await body.save(heightCm: 175.5, weightKg: null);
    final restored = BodyMeasurements(store: store);
    addTearDown(restored.dispose);
    await restored.load();
    expect(restored.heightCm, 175.5);
    expect(restored.weightKg, isNull);
  });

  testWidgets('키와 체중을 입력하고 수정하거나 지울 수 있습니다', (tester) async {
    final body = BodyMeasurements(store: _Store());
    addTearDown(body.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showBodyMeasurementsDialog(context, body),
              child: const Text('신체 정보 입력'),
            ),
          ),
        ),
      ),
    );

    Future<void> open() async {
      await tester.tap(find.text('신체 정보 입력'));
      await tester.pumpAndSettle();
    }

    Future<void> close(String button) async {
      await tester.tap(find.text(button));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();
      expect(find.byType(TextFormField), findsNothing);
      expect(tester.takeException(), isNull);
    }

    final height = find.byType(TextFormField).first;
    final weight = find.byType(TextFormField).last;
    await open();
    await tester.enterText(height, '99');
    await tester.tap(find.text('저장'));
    await tester.pumpAndSettle();
    expect(find.text('100~250cm 사이로 입력해 주세요.'), findsOneWidget);
    await tester.enterText(height, '171.5');
    await tester.enterText(weight, '72,5');
    await close('저장');
    expect(body.heightCm, 171.5);
    expect(body.weightKg, 72.5);

    await open();
    await tester.enterText(height, '180');
    await close('취소');
    expect(body.heightCm, 171.5);

    await open();
    await tester.enterText(height, '');
    await close('저장');
    expect(body.heightCm, isNull);
    expect(body.weightKg, 72.5);
  });

  testWidgets('체중을 설정한 경우에만 러닝 칼로리를 계산합니다', (tester) async {
    final body = BodyMeasurements(store: _Store());
    addTearDown(body.dispose);
    final record = RunRecord(
      id: 'r',
      clientRunId: 'c',
      startedAt: DateTime.utc(2026, 11, 19, 6),
      endedAt: DateTime.utc(2026, 11, 19, 6, 25),
      distanceMeters: 5000,
      durationSeconds: 1500,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RunRecordDetails(record: record, measurements: body),
        ),
      ),
    );
    expect(find.text('칼로리'), findsOneWidget);
    expect(body.weightKg, isNull);
    expect(find.text('--'), findsOneWidget);
    expect(find.textContaining('추정값'), findsNothing);

    await body.save(heightCm: null, weightKg: 80);
    await tester.pump();
    expect(find.text('435 kcal'), findsOneWidget);
    expect(find.textContaining('추정값'), findsNothing);

    await body.save(heightCm: 195, weightKg: 80);
    await tester.pump();
    expect(find.text('434 kcal'), findsOneWidget);
  });
}
