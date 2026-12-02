import 'package:flutter/material.dart';
import 'package:runquest/features/social/models/runner_rank.dart';
import 'package:runquest/shared/theme/app_colors.dart';

import '../../titles/badge_directory.dart';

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
