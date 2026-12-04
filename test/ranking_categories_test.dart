import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:runquest/features/monetization/cosmetics.dart';
import 'package:runquest/features/social/data/ranking_service.dart';
import 'package:runquest/features/social/models/weekly_ranking.dart';
import 'package:runquest/features/social/widgets/friend_ranking.dart';

WeeklyRanking result(
  RankingCategory category,
  String name,
  int score, {
  Map<String, dynamic>? titleBadge,
}) => WeeklyRanking.fromJson({
  'can_interact': true,
  'week_started_at': '2026-11-02T00:00:00+09:00',
  'entries': [
    {
      'rank': 1,
      'nickname': name,
      'score': score,
      'is_me': false,
      'title_badge': ?titleBadge,
    },
  ],
}, category: category);

class _Service implements PeriodRankingService {
  Completer<WeeklyRanking>? pending;
  WeeklyRanking? response;
  final periods = <RankingPeriod>[];
  Completer<WeeklyRanking>? previousPending;

  @override
  Future<WeeklyRanking> loadRankingForPeriod(
    RankingCategory category,
    RankingAudience audience,
    RankingPeriod period,
  ) async {
    periods.add(period);
    if (period == RankingPeriod.previous) {
      requests.add((category, audience));
      if (previousPending case final request?) return request.future;
    }
    return loadRanking(category, audience);
  }

  final requests = <(RankingCategory, RankingAudience)>[];
  @override
  bool get isCurrentOwner => true;
  @override
  Future<WeeklyRanking> load() =>
      loadRanking(RankingCategory.distance, RankingAudience.friends);
  @override
  Future<WeeklyRanking> loadRanking(
    RankingCategory category,
    RankingAudience audience,
  ) async {
    requests.add((category, audience));
    if (category == RankingCategory.distance && pending != null) {
      return pending!.future;
    }
    return response ??
        result(
          category,
          audience == RankingAudience.all ? '전체 러너' : '친구 러너',
          category == RankingCategory.longest ? 1200 : 1500000000,
        );
  }
}

Future<void> selectRanking(WidgetTester tester, String label) async {
  await tester.tap(find.byType(OutlinedButton));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.tap(
    find.descendant(of: find.byType(BottomSheet), matching: find.text(label)),
  );
}

void main() {
  test('최장 거리와 5km 기록을 서로 다른 단위로 표시합니다', () {
    expect(
      result(RankingCategory.longest, '러너', 1200).entries.single.value,
      '1.2km',
    );
    expect(
      result(RankingCategory.fiveK, '러너', 1500000000).entries.single.value,
      '25:00',
    );
  });
  test('친구 랭킹 응답의 배지 정보로 칭호를 표시합니다', () {
    expect(
      result(
        RankingCategory.distance,
        '러너',
        1200,
        titleBadge: {'title': 'ten_k'},
      ).entries.single.titleBadge?.title,
      RunnerTitle.tenK,
    );
    expect(
      result(RankingCategory.distance, '러너', 1200).entries.single.titleBadge,
      isNull,
    );
  });
  testWidgets('기준·대상 전환 후 늦게 온 이전 순위를 표시하지 않습니다', (tester) async {
    final service = _Service()..pending = Completer<WeeklyRanking>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: FriendRanking(service: service)),
      ),
    );
    await tester.pump();
    await selectRanking(tester, '이번 주 · 최장 거리');
    await tester.pumpAndSettle();
    expect(find.text('1.2km'), findsOneWidget);
    service.pending!.complete(result(RankingCategory.distance, '이전 순위', 99999));
    await tester.pumpAndSettle();
    expect(find.text('이전 순위'), findsNothing);
    expect(service.requests.last, (
      RankingCategory.longest,
      RankingAudience.all,
    ));
    expect(find.text('전체 러너'), findsOneWidget);
    await tester.tap(find.text('친구'));
    await tester.pumpAndSettle();
    expect(service.requests.last, (
      RankingCategory.longest,
      RankingAudience.friends,
    ));
    expect(find.text('전체 러너'), findsNothing);
    expect(find.text('친구 러너'), findsOneWidget);
    await selectRanking(tester, '5km 최고 기록 · 전체 기간');
    await tester.pumpAndSettle();
    expect(service.requests.last, (
      RankingCategory.fiveK,
      RankingAudience.friends,
    ));
    expect(find.text('25:00'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('상위 목록 밖에 있는 내 순위는 한 번만 표시합니다', (tester) async {
    final service = _Service()
      ..response = WeeklyRanking.fromJson({
        'can_interact': true,
        'week_started_at': '2026-11-02T00:00:00+09:00',
        'entries': [
          {'rank': 1, 'nickname': '선두', 'score': 32000, 'is_me': false},
          {'rank': 12345, 'nickname': '내 기록', 'score': 300, 'is_me': true},
        ],
      });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: FriendRanking(service: service)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('내 순위'), findsOneWidget);
    expect(find.text('전체 12345위'), findsOneWidget);
    expect(find.text('선두'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('내 순위')).dy,
      lessThan(tester.getTopLeft(find.text('선두')).dy),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('선택한 랭킹 기준만 보이고 5km에는 주간 기간을 적용하지 않습니다', (tester) async {
    final service = _Service();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: FriendRanking(service: service, hasFriends: true)),
      ),
    );
    await tester.pumpAndSettle();
    expect(service.requests.last, (
      RankingCategory.distance,
      RankingAudience.friends,
    ));
    expect(find.text('이번 주 · 누적 거리'), findsOneWidget);
    expect(find.text('이번 주 · 최장 거리'), findsNothing);
    expect(find.text('지난주 · 누적 거리'), findsNothing);
    await selectRanking(tester, '지난주 · 누적 거리');
    await tester.pumpAndSettle();
    expect(service.periods.last, RankingPeriod.previous);
    expect(find.text('지난주 · 누적 거리'), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    await selectRanking(tester, '5km 최고 기록 · 전체 기간');
    await tester.pumpAndSettle();
    expect(service.periods.last, RankingPeriod.current);
    expect(find.text('지난주 · 누적 거리'), findsNothing);
    expect(find.text('5km 최고 기록 · 전체 기간'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('지난주 날짜와 내 거리, 순위를 표시합니다', (tester) async {
    final service = _Service()..previousPending = Completer<WeeklyRanking>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: FriendRanking(service: service)),
      ),
    );
    await tester.pumpAndSettle();
    await selectRanking(tester, '지난주 · 누적 거리');
    await tester.pump();
    service.previousPending!.complete(
      WeeklyRanking.fromJson({
        'can_interact': true,
        'week_started_at': '2026-11-29T15:00:00Z',
        'entries': [
          {'rank': 1, 'nickname': '내 기록', 'score': 12400, 'is_me': true},
        ],
      }, period: RankingPeriod.previous),
    );
    await tester.pumpAndSettle();
    expect(find.text('11.30~12.06 · 한국 시간'), findsOneWidget);
    expect(find.text('내 순위'), findsOneWidget);
    expect(find.text('전체 1위'), findsOneWidget);
    expect(find.text('지난주 누적 거리'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('5km 요약에서 본인의 최고 기록 달성일을 표시합니다', (tester) async {
    final service = _Service();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: FriendRanking(service: service)),
      ),
    );
    await tester.pumpAndSettle();
    service.response = WeeklyRanking.fromJson({
      'can_interact': true,
      'week_started_at': '2026-11-29T15:00:00Z',
      'entries': [
        {
          'rank': 1,
          'nickname': '내 기록',
          'score': 1500000000,
          'is_me': true,
          'recorded_on': '2026-11-16',
        },
      ],
    }, category: RankingCategory.fiveK);
    await selectRanking(tester, '5km 최고 기록 · 전체 기간');
    await tester.pumpAndSettle();
    expect(find.text('내 5km 최고 기록'), findsOneWidget);
    expect(find.text('2026년 11월 16일 달성'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
