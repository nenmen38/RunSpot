import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:runquest/features/home/live_map_controller.dart';
import 'package:runquest/features/home/models/live_runner.dart';
import 'package:runquest/features/home/widgets/run_controls.dart';
import 'package:runquest/features/run_history/run_history_controller.dart';
import 'package:runquest/features/safety/run_safety.dart';

import 'support/live_map_fakes.dart';
import 'support/run_history_fakes.dart';

void main() {
  final fix = LocationFix(
    latitude: 37.5665,
    longitude: 126.978,
    accuracy: 8,
    recordedAt: DateTime(2026, 12, 5, 21, 7),
  );

  test('위치 링크와 시각을 담는다', () {
    final text = safetyMessage(fix);
    expect(text, contains('21:07 기준'));
    expect(
      text,
      contains('https://map.kakao.com/link/map/내위치,37.566500,126.978000'),
    );
  });

  test('위치를 못 잡았으면 전화 부탁 문구', () {
    expect(safetyMessage(null), contains('전화 부탁해요'));
  });

  testWidgets('안전 메뉴에 위치 보내기와 112·119가 있다', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showRunSafetySheet(context, () async => fix),
              child: const Text('열기'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
    for (final key in [
      'safety-share-location',
      'safety-call-112',
      'safety-call-119',
    ]) {
      expect(find.byKey(ValueKey(key)), findsOneWidget);
    }
  });

  testWidgets('공유 버튼을 누를 때 새 위치를 요청하고 오래된 좌표는 제외한다', (tester) async {
    const share = MethodChannel('dev.fluttercommunity.plus/share');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    String? message;
    messenger.setMockMethodCallHandler(share, (call) async {
      message = (call.arguments as Map)['text'] as String?;
      return '';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(share, null));
    var locationRequests = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showRunSafetySheet(context, () async {
                locationRequests++;
                return fix;
              }),
              child: const Text('열기'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
    expect(locationRequests, 0);
    await tester.tap(find.byKey(const ValueKey('safety-share-location')));
    await tester.pumpAndSettle();
    expect(locationRequests, 1);
    expect(message, contains('전화 부탁해요'));
    expect(message, isNot(contains('map.kakao.com')));
  });

  for (final width in [296.0, 328.0, 380.0, 412.0]) {
    testWidgets('러닝 중 버튼 줄이 폭 $width에서 넘치지 않고 안전 버튼이 보인다', (tester) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final location = FakeLocationService();
      addTearDown(location.updates.close);
      final controller = LiveMapController(
        locationService: location,
        runnerService: FakeRunnerService(),
        runHistory: RunHistoryController(
          FakeRunRecordService(),
          outbox: FakeRunOutbox(),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: ListenableBuilder(
                listenable: controller,
                builder: (context, _) =>
                    RunControls(controller: controller, onFinish: () {}),
              ),
            ),
          ),
        ),
      );
      await controller.start();
      await tester.pump();
      await tester.tap(find.text('러닝 시작'));
      await tester.pump();
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pumpAndSettle();
      expect(controller.runSession?.isRunning, isTrue);
      expect(find.byKey(const ValueKey('run-safety')), findsOneWidget);
      expect(tester.takeException(), isNull);
      controller.dispose();
      await tester.pumpWidget(const SizedBox());
    });
  }
}
