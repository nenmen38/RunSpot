import 'package:flutter/material.dart';
import 'package:runquest/shared/theme/app_colors.dart';

import '../../../shared/widgets/account_query_panel.dart';
import '../../../shared/widgets/page_layout.dart';
import '../models/runner_rank.dart';
import '../data/ranking_service.dart';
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
  RankingCategory _category = RankingCategory.distance;
  RankingAudience? _selectedAudience;
  RankingPeriod _selectedPeriod = RankingPeriod.current;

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
    final category = _category;
    final showPeriod = periods != null && category != RankingCategory.fiveK;
    final period = showPeriod ? _selectedPeriod : RankingPeriod.current;
    return RefreshIndicator(
      onRefresh: () async {
        setState(() => _pulled++);
        await Future<void>.delayed(const Duration(milliseconds: 350));
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          const SizedBox(height: 12),
          SectionHeader(
            title: '랭킹',
            subtitle: category == RankingCategory.fiveK
                ? '5km 최고 기록 · 전체 기간'
                : '한국 시간 월요일에 새 주 시작',
            icon: Icons.leaderboard_outlined,
          ),
          const SizedBox(height: 12),
          if (filtered != null)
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
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Text(
              audience == RankingAudience.all
                  ? '볼 수 있는 러너의 상위 100위 · 전체 공개 러너와 친구 포함'
                  : '친구 랭킹 · 공개 범위가 허용된 친구와 내 기록',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          if (filtered != null)
            Row(
              children: [
                for (final item in RankingCategory.values)
                  Expanded(
                    child: Semantics(
                      selected: category == item,
                      child: InkWell(
                        onTap: () => setState(() => _category = item),
                        child: Container(
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(
                                color: category == item
                                    ? Theme.of(context).colorScheme.primary
                                    : AppColors.line,
                                width: _category == category ? 2 : 1,
                              ),
                            ),
                          ),
                          child: Text(
                            item.label,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 14,
                              color: category == item
                                  ? Theme.of(context).colorScheme.primary
                                  : Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                              fontWeight: category == item
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          if (showPeriod) ...[
            const SizedBox(height: 12),
            SegmentedButton<RankingPeriod>(
              segments: [
                for (final item in RankingPeriod.values)
                  ButtonSegment(value: item, label: Text(item.label)),
              ],
              selected: {period},
              showSelectedIcon: false,
              onSelectionChanged: (value) =>
                  setState(() => _selectedPeriod = value.single),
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
