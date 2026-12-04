import 'package:flutter/material.dart';

import '../../shared/formatters/run_format.dart';
import '../run_history/models/run_record.dart';

const _cardTop = Color(0xFF21484A);
const _cardBottom = Color(0xFF0E2024);
const _accent = Color(0xFFD9F991);
const _soft = Color(0xFFC2D9D7);
const _line = Color(0xFF3C5B5D);

/// 거리 이정표입니다. 기록이 이 거리를 넘으면 카드에 배지로 자랑합니다.
String? runMilestone(int meters) => switch (meters) {
  >= 42195 => '풀코스 완주',
  >= 21097 => '하프 마라톤',
  >= 10000 => '10K 돌파',
  >= 5000 => '5K 완주',
  _ => null,
};

/// 채팅으로 자랑하는 달리기 기록 카드입니다. 날짜·거리·시간·평균 페이스·기온을 보여 줍니다.
class FriendChatRunCard extends StatelessWidget {
  const FriendChatRunCard({
    required this.summary,
    this.selected = false,
    this.onSelect,
    super.key,
  });

  final Map<dynamic, dynamic> summary;
  final bool selected;
  final VoidCallback? onSelect;

  static Map<String, Object?> preview(RunRecord record) {
    final day = record.startedAt.toUtc().add(const Duration(hours: 9));
    return {
      'distance_m': record.distanceMeters,
      'duration_sec': record.durationSeconds,
      'run_date': day.toIso8601String().substring(0, 10),
      'temperature_c': record.temperature?.celsius,
    };
  }

  DateTime? get _date {
    final day = summary['run_date'];
    if (day is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(day)) {
      return null;
    }
    return DateTime.tryParse(day);
  }

  @override
  Widget build(BuildContext context) {
    final distance = (summary['distance_m'] as num).toInt();
    final seconds = (summary['duration_sec'] as num).toInt();
    final temperature = summary['temperature_c'];
    final hasTemperature = temperature is num && temperature.isFinite;
    final date = _date;
    final pace = distance > 0 && seconds > 0
        ? '${formatPaceDuration(Duration(seconds: (seconds * 1000 / distance).round()))} /km'
        : '—';
    final milestone = runMilestone(distance);
    final text = Theme.of(context).textTheme;
    const radius = BorderRadius.all(Radius.circular(22));
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 318),
      child: Semantics(
        selected: onSelect == null ? null : selected,
        child: Material(
          color: _cardBottom,
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: Ink(
            decoration: BoxDecoration(
              borderRadius: radius,
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [_cardTop, _cardBottom],
              ),
              border: Border.all(
                color: selected ? _accent : _line,
                width: selected ? 2 : 1,
              ),
            ),
            child: InkWell(
              onTap: onSelect,
              borderRadius: radius,
              child: Stack(
                children: [
                  // 오른쪽 아래에 옅게 깔린 달리는 사람.
                  Positioned(
                    right: -18,
                    bottom: -22,
                    child: ExcludeSemantics(
                      child: Icon(
                        Icons.directions_run_rounded,
                        size: 120,
                        color: Colors.white.withValues(alpha: 0.05),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 15),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 30,
                              height: 30,
                              decoration: const BoxDecoration(
                                color: _accent,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.directions_run_rounded,
                                color: _cardBottom,
                                size: 19,
                              ),
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '달리기 기록',
                                    style: text.titleSmall?.copyWith(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  if (date != null)
                                    Text(
                                      '${date.year}년 ${date.month}월 ${date.day}일',
                                      style: text.labelSmall?.copyWith(
                                        color: _soft,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            if (onSelect != null)
                              Icon(
                                selected
                                    ? Icons.check_circle_rounded
                                    : Icons.radio_button_unchecked,
                                color: selected ? _accent : _soft,
                                size: 22,
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        // 거리는 크게, 단위는 작게.
                        Text.rich(
                          TextSpan(
                            text: (distance / 1000).toStringAsFixed(2),
                            children: [
                              TextSpan(
                                text: ' km',
                                style: text.titleMedium?.copyWith(
                                  color: _accent,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                          style: text.displaySmall?.copyWith(
                            color: _accent,
                            fontWeight: FontWeight.w900,
                            height: 1.05,
                            letterSpacing: -1,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (milestone != null) ...[
                          const SizedBox(height: 8),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: _Badge(milestone),
                          ),
                        ],
                        const SizedBox(height: 14),
                        // 시간 · 평균 페이스 · 기온을 같은 너비로 나란히.
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 10,
                            ),
                            child: IntrinsicHeight(
                              child: Row(
                                children: [
                                  Expanded(
                                    child: _RunMetric(
                                      icon: Icons.timer_outlined,
                                      label: '시간',
                                      value: formatRunDuration(
                                        Duration(seconds: seconds),
                                      ),
                                    ),
                                  ),
                                  const VerticalDivider(
                                    width: 1,
                                    thickness: 1,
                                    color: _line,
                                  ),
                                  Expanded(
                                    child: _RunMetric(
                                      icon: Icons.speed_rounded,
                                      label: '평균 페이스',
                                      value: pace,
                                    ),
                                  ),
                                  if (hasTemperature) ...[
                                    const VerticalDivider(
                                      width: 1,
                                      thickness: 1,
                                      color: _line,
                                    ),
                                    Expanded(
                                      child: _RunMetric(
                                        icon: Icons.thermostat_rounded,
                                        label: '기온',
                                        value:
                                            '${temperature.toStringAsFixed(1)} °C',
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: _accent.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: _accent.withValues(alpha: 0.5)),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.emoji_events_rounded, size: 13, color: _accent),
          const SizedBox(width: 4),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: _accent, fontWeight: FontWeight.w800),
          ),
        ],
      ),
    ),
  );
}

class _RunMetric extends StatelessWidget {
  const _RunMetric({
    required this.icon,
    required this.label,
    required this.value,
  });
  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 12, color: _soft),
              const SizedBox(width: 3),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.labelSmall?.copyWith(color: _soft),
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              maxLines: 1,
              style: text.titleSmall?.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
