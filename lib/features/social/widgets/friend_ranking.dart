import 'package:flutter/material.dart';

import '../../../shared/widgets/account_query_panel.dart';
import '../data/ranking_service.dart';
import '../models/runner_rank.dart';
import '../models/weekly_ranking.dart';
import 'ranking_widgets.dart';

class FriendRanking extends StatefulWidget {
  const FriendRanking({
    required this.service,
    this.revision = 0,
    this.hasFriends = false,
    super.key,
  });
  final RankingService service;
  final int revision;
  final bool hasFriends;

  @override
  State<FriendRanking> createState() => _FriendRankingState();
}

class _FriendRankingState extends State<FriendRanking>
    with AutomaticKeepAliveClientMixin<FriendRanking> {
  RankingChoice _choice = (RankingCategory.distance, RankingPeriod.current);
  RankingAudience? _selectedAudience;

  /// 아래로 당길 때마다 늘려 랭킹을 다시 불러옵니다.
  int _pulled = 0;

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final service = widget.service;
    final filtered = service is FilteredRankingService ? service : null;
    final periods = service is PeriodRankingService ? service : null;
    final audience = filtered == null
        ? RankingAudience.friends
        : _selectedAudience ??
              (widget.hasFriends
                  ? RankingAudience.friends
                  : RankingAudience.all);
    final (category, period) = filtered == null
        ? (RankingCategory.distance, RankingPeriod.current)
        : (_choice.$1, periods == null ? RankingPeriod.current : _choice.$2);
    return RefreshIndicator(
      onRefresh: () async {
        setState(() => _pulled++);
        await Future<void>.delayed(const Duration(milliseconds: 350));
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          const SizedBox(height: 12),
          if (filtered != null) ...[
            SegmentedButton<RankingAudience>(
              segments: const [
                ButtonSegment(value: RankingAudience.all, label: Text('전체')),
                ButtonSegment(
                  value: RankingAudience.friends,
                  label: Text('친구'),
                ),
              ],
              selected: {audience},
              showSelectedIcon: false,
              onSelectionChanged: (value) =>
                  setState(() => _selectedAudience = value.single),
            ),
            const SizedBox(height: 8),
            RankingChoiceButton(
              selected: (category, period),
              includePreviousWeek: periods != null,
              onSelected: (value) => setState(() => _choice = value),
            ),
          ],
          const SizedBox(height: 16),
          AccountQueryPanel<WeeklyRanking>(
            key: ValueKey((category, audience, period)),
            source: service,
            revision: widget.revision + _pulled,
            load: periods != null
                ? () => periods.loadRankingForPeriod(category, audience, period)
                : filtered != null
                ? () => filtered.loadRanking(category, audience)
                : service.load,
            isCurrentOwner: () => service.isCurrentOwner,
            errorMessage: '랭킹을 불러오지 못했습니다.',
            builder: (context, ranking) {
              if (!ranking.canInteract) {
                return const Text('이메일 인증과 닉네임 등록 후 랭킹을 확인할 수 있습니다.');
              }
              final myRank = ranking.entries
                  .where((entry) => entry.isMe)
                  .firstOrNull;
              final entries = ranking.entries.where(
                (entry) => !entry.isMe || (entry.rank > 0 && entry.rank <= 100),
              );
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (category != RankingCategory.fiveK)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        '${ranking.weekDateRange} · 한국 시간',
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                    ),
                  if (myRank != null)
                    _MyRankingSummary(
                      runner: myRank,
                      category: category,
                      audience: audience,
                    ),
                  if (entries.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Text('아직 표시할 기록이 없습니다.'),
                    ),
                  for (final runner in entries) RankRow(runner: runner),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _MyRankingSummary extends StatelessWidget {
  const _MyRankingSummary({
    required this.runner,
    required this.category,
    required this.audience,
  });

  final RunnerRank runner;
  final RankingCategory category;
  final RankingAudience audience;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isFiveK = category == RankingCategory.fiveK;
    final scope = audience == RankingAudience.friends ? '친구 중' : '전체';
    final rank = runner.rank == 0 ? '순위 없음' : '$scope ${runner.rank}위';
    final day = runner.recordedOn;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            isFiveK ? '내 5km 최고 기록' : '내 순위',
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.onPrimaryContainer,
            ),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 10,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                runner.value,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: theme.colorScheme.onPrimaryContainer,
                ),
              ),
              Text(
                rank,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onPrimaryContainer,
                ),
              ),
            ],
          ),
          if (isFiveK && day != null) ...[
            const SizedBox(height: 5),
            Text(
              '${day.year}년 ${day.month}월 ${day.day}일 달성',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onPrimaryContainer,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
