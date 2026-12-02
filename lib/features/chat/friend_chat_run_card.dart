import 'package:flutter/material.dart';

import '../../shared/formatters/run_format.dart';
import '../run_history/models/run_record.dart';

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

  String? get _dateLabel {
    final day = summary['run_date'];
    if (day is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(day)) {
      return null;
    }
    final date = DateTime.tryParse(day);
    return date == null ? null : '${date.year}년 ${date.month}월 ${date.day}일';
  }

  @override
  Widget build(BuildContext context) {
    final distance = (summary['distance_m'] as num).toInt();
    final seconds = (summary['duration_sec'] as num).toInt();
    final temperature = summary['temperature_c'];
    final hasTemperature = temperature is num && temperature.isFinite;
    final date = _dateLabel;
    final pace = distance > 0 && seconds > 0
        ? '${formatPaceDuration(Duration(seconds: (seconds * 1000 / distance).round()))} /km'
        : '—';
    final text = Theme.of(context).textTheme;
    const accent = Color(0xFFD9F991);
    const secondary = Color(0xFFC2D9D7);
    const radius = BorderRadius.all(Radius.circular(20));
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 318),
      child: Semantics(
        selected: onSelect == null ? null : selected,
        child: Material(
          color: const Color(0xFF102328),
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: Ink(
            decoration: BoxDecoration(
              borderRadius: radius,
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF21484A), Color(0xFF102328)],
              ),
              border: Border.all(
                color: selected ? accent : const Color(0xFF426061),
                width: selected ? 2 : 1,
              ),
            ),
            child: InkWell(
              onTap: onSelect,
              borderRadius: radius,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(15, 13, 15, 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.directions_run_rounded,
                          color: accent,
                          size: 21,
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            '달리기 기록',
                            style: text.titleSmall?.copyWith(
                              color: Colors.white,
                            ),
                          ),
                        ),
                        if (onSelect != null)
                          Icon(
                            selected
                                ? Icons.check_circle_rounded
                                : Icons.radio_button_unchecked,
                            color: selected ? accent : secondary,
                            size: 21,
                          ),
                      ],
                    ),
                    const SizedBox(height: 9),
                    Text(
                      '${(distance / 1000).toStringAsFixed(2)} km',
                      style: text.headlineMedium?.copyWith(
                        color: accent,
                        fontWeight: FontWeight.w800,
                        height: 1.1,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (date != null || hasTemperature) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 7,
                        runSpacing: 6,
                        children: [
                          if (date != null)
                            _RunMeta(
                              icon: Icons.calendar_today_outlined,
                              label: date,
                            ),
                          if (hasTemperature)
                            _RunMeta(
                              icon: Icons.thermostat_rounded,
                              label: '${temperature.toStringAsFixed(1)} °C',
                            ),
                        ],
                      ),
                    ],
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 10),
                      child: Divider(height: 1, color: Color(0xFF456365)),
                    ),
                    Wrap(
                      spacing: 24,
                      runSpacing: 8,
                      children: [
                        _RunMetric(
                          label: '시간',
                          value: formatRunDuration(Duration(seconds: seconds)),
                        ),
                        _RunMetric(label: '평균 페이스', value: pace),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RunMeta extends StatelessWidget {
  const _RunMeta({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0xFF315153),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: const Color(0xFFDBEEEB)),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: const Color(0xFFDBEEEB)),
            ),
          ),
        ],
      ),
    ),
  );
}

class _RunMetric extends StatelessWidget {
  const _RunMetric({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: text.labelSmall?.copyWith(color: const Color(0xFFC2D9D7)),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: text.titleSmall?.copyWith(
            color: Colors.white,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}
