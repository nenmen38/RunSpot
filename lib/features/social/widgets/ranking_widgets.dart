import 'package:flutter/material.dart';
import 'package:runquest/features/social/models/runner_rank.dart';
import 'package:runquest/shared/theme/app_colors.dart';

import '../../titles/badge_directory.dart';
import '../models/weekly_ranking.dart';

typedef RankingChoice = (RankingCategory, RankingPeriod);

class RankingChoiceButton extends StatelessWidget {
  const RankingChoiceButton({
    required this.selected,
    required this.includePreviousWeek,
    required this.onSelected,
    super.key,
  });

  final RankingChoice selected;
  final bool includePreviousWeek;
  final ValueChanged<RankingChoice> onSelected;

  String _label(RankingChoice choice) {
    final (category, period) = choice;
    return switch (category) {
      RankingCategory.distance => '${period.label} · 누적 거리',
      RankingCategory.longest => '${period.label} · 최장 거리',
      RankingCategory.fiveK => '5km 최고 기록 · 전체 기간',
    };
  }

  Future<void> _openChoices(BuildContext context) async {
    final choices = [
      (RankingCategory.distance, RankingPeriod.current),
      (RankingCategory.longest, RankingPeriod.current),
      if (includePreviousWeek) ...[
        (RankingCategory.distance, RankingPeriod.previous),
        (RankingCategory.longest, RankingPeriod.previous),
      ],
      (RankingCategory.fiveK, RankingPeriod.current),
    ];
    final choice = await showModalBottomSheet<RankingChoice>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                '랭킹 기준',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            for (final option in choices)
              ListTile(
                title: Text(_label(option)),
                selected: selected == option,
                trailing: selected == option
                    ? const Icon(Icons.check_rounded)
                    : null,
                onTap: () => Navigator.pop(context, option),
              ),
          ],
        ),
      ),
    );
    if (context.mounted && choice != null && choice != selected) {
      onSelected(choice);
    }
  }

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: () => _openChoices(context),
      child: Row(
        children: [
          Expanded(child: Text(_label(selected))),
          const SizedBox(width: 8),
          const Icon(Icons.expand_more_rounded, size: 20),
        ],
      ),
    );
  }
}

class RankRow extends StatelessWidget {
  const RankRow({required this.runner, super.key});

  final RunnerRank runner;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 58),
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: runner.isMe ? AppColors.blueSoft : AppColors.bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stack =
              MediaQuery.textScalerOf(context).scale(14) * 21 >
              constraints.maxWidth;
          final value = Text(
            runner.value,
            style: const TextStyle(fontWeight: FontWeight.w900),
          );
          return Row(
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: 38,
                  maxWidth: constraints.maxWidth * .35,
                ),
                child: Text(
                  runner.rank == 0 ? '—' : '#${runner.rank}',
                  style: const TextStyle(
                    color: AppColors.blue,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TitledNickname(
                      runner.name,
                      badge: runner.titleBadge,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Text(
                      runner.badge,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppColors.gray,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (stack) value,
                  ],
                ),
              ),
              if (!stack) ...[const SizedBox(width: 8), value],
            ],
          );
        },
      ),
    );
  }
}

class TinyTab extends StatelessWidget {
  const TinyTab({
    required this.label,
    required this.selected,
    required this.onTap,
    super.key,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? AppColors.blue : AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: selected ? AppColors.blue : AppColors.line),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: selected ? Colors.white : AppColors.gray,
            fontSize: 12,
            fontWeight: FontWeight.w900,
          ),
        ),
      ),
    );
  }
}
