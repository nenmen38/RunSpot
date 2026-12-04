import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:runquest/features/chat/friend_chat_content.dart';
import 'package:runquest/features/home/models/run_session.dart';
import 'package:runquest/features/run_history/data/run_record_service.dart';
import 'package:runquest/features/run_history/models/run_record.dart';
import 'package:runquest/features/run_history/models/run_route.dart';

class _Runs implements RunRecordService {
  _Runs(this.records);
  final List<RunRecord> records;
  @override
  String get ownerId => 'me';
  @override
  bool get isCurrentOwner => true;
  @override
  Future<RunRecord> save(RunSummary summary) => throw UnimplementedError();
  @override
  Future<RunRoute> loadRoute(String runId) => throw UnimplementedError();
  @override
  Future<void> setHidden(String runId, bool hidden) async {}
  @override
  Future<List<RunRecord>> list({
    required int offset,
    required int limit,
  }) async => offset == 0 ? records : const [];
}

RunRecord run(
  String id,
  DateTime start,
  int meters,
  int seconds, {
  bool hidden = false,
}) => RunRecord(
  id: id,
  clientRunId: id,
  startedAt: start,
  endedAt: start.add(Duration(seconds: seconds)),
  distanceMeters: meters,
  durationSeconds: seconds,
  hidden: hidden,
);

void main() {
  test('거리 이정표 배지', () {
    expect(runMilestone(4999), isNull);
    expect(runMilestone(5000), '5K 완주');
    expect(runMilestone(10050), '10K 돌파');
    expect(runMilestone(21097), '하프 마라톤');
    expect(runMilestone(42195), '풀코스 완주');
  });

  testWidgets('카드는 거리를 크게, 시간·페이스·기온을 나란히, 이정표를 배지로 보여 줍니다', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: FriendChatRunCard(
              summary: {
                'distance_m': 10050,
                'duration_sec': 3312,
                'run_date': '2026-12-03',
                'temperature_c': -2.5,
              },
            ),
          ),
        ),
      ),
    );
    expect(find.text('10.05 km'), findsOneWidget);
    expect(find.text('10K 돌파'), findsOneWidget);
    expect(find.text('2026년 12월 3일'), findsOneWidget);
    for (final label in ['시간', '평균 페이스', '기온']) {
      expect(find.text(label), findsOneWidget);
    }
    final time = tester.getCenter(find.text('55:12'));
    final temp = tester.getCenter(find.text('-2.5 °C'));
    expect((time.dy - temp.dy).abs(), lessThan(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('기록 고르기는 달별로 묶고, 최근 기록을 미리 골라 미리보기와 함께 보냅니다', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final service = _Runs([
      run('dec', DateTime.utc(2026, 12, 3, 11), 10050, 3312),
      run('hidden', DateTime.utc(2026, 12, 2, 11), 4000, 1300, hidden: true),
      run('nov', DateTime.utc(2026, 11, 28, 12), 7420, 2466),
    ]);
    String? picked = 'none';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  picked = await pickFriendChatRunFrom(context, service),
              child: const Text('열기'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
    expect(find.text('2026년 12월'), findsOneWidget);
    expect(find.text('2026년 11월'), findsOneWidget);
    // 숨긴 기록은 목록에 없습니다.
    expect(find.byKey(const ValueKey('run-row-hidden')), findsNothing);
    // 가장 최근 기록이 미리 골라져 미리보기로 보입니다.
    expect(find.byKey(const ValueKey('run-preview-dec')), findsOneWidget);
    final nov = find.byKey(const ValueKey('run-row-nov'));
    await tester.scrollUntilVisible(
      nov,
      80,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(nov);
    await tester.pump();
    expect(find.byKey(const ValueKey('run-preview-nov')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('send-run')));
    await tester.pumpAndSettle();
    expect(picked, 'nov');
  });

  testWidgets('기록이 없으면 안내하고 보내기 버튼을 보이지 않습니다', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => pickFriendChatRunFrom(context, _Runs(const [])),
              child: const Text('열기'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
    expect(find.text('공유할 기록이 없습니다.'), findsOneWidget);
    expect(find.byKey(const ValueKey('send-run')), findsNothing);
  });
}
