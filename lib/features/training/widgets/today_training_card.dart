import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/data/account_rpc.dart';
import '../guided_training.dart';
import '../training_screen.dart';

class TodayTrainingCard extends StatefulWidget {
  const TodayTrainingCard({
    required this.client,
    required this.onStart,
    required this.active,
    required this.enabled,
    super.key,
  });

  final SupabaseClient client;
  final Future<void> Function(GuidedTraining, AccountRpc) onStart;
  final bool active;
  final bool enabled;

  @override
  State<TodayTrainingCard> createState() => _TodayTrainingCardState();
}

class _TodayTrainingCardState extends State<TodayTrainingCard>
    with WidgetsBindingObserver {
  late final _service = AccountRpc(widget.client);
  Future<GuidedTraining?>? _today;
  bool _starting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.active) _load();
  }

  @override
  void didUpdateWidget(covariant TodayTrainingCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active) _load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (widget.active && state == AppLifecycleState.resumed) {
      setState(_load);
    }
  }

  void _load() {
    _today = _service.call('training_plan', {}).then(GuidedTraining.today);
  }

  Future<void> _openPlan() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => TrainingScreen(client: widget.client)),
    );
    if (mounted) setState(_load);
  }

  Future<void> _start(GuidedTraining training) async {
    setState(() => _starting = true);
    try {
      await widget.onStart(training, _service);
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<GuidedTraining?>(
    future: _today,
    builder: (context, snapshot) {
      if (!widget.active || snapshot.connectionState != ConnectionState.done) {
        return const SizedBox.shrink();
      }
      if (snapshot.hasError) {
        return TextButton.icon(
          onPressed: () => setState(_load),
          icon: const Icon(Icons.refresh, size: 18),
          label: const Text('훈련 계획 다시 불러오기'),
        );
      }
      final training = snapshot.data;
      if (training == null) {
        return TextButton.icon(
          onPressed: widget.enabled && !_starting ? _openPlan : null,
          icon: const Icon(Icons.calendar_today_outlined, size: 18),
          label: const Text('나의 훈련 계획'),
        );
      }
      return Card(
        child: ListTile(
          leading: Icon(training.kind.icon),
          title: const Text('오늘 훈련 시작'),
          subtitle: Text('${training.week + 1}주차 · ${training.title}'),
          trailing: const Icon(Icons.play_arrow_rounded),
          onTap: widget.enabled && !_starting ? () => _start(training) : null,
        ),
      );
    },
  );
}
