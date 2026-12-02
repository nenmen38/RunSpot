import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../shared/data/account_rpc.dart';
import '../../../shared/formatters/run_format.dart';
import '../../courses/crew_course_publication.dart';
import '../../courses/saved_course.dart';
import '../../crew/crew_controller.dart';
import '../../meetups/meetup_screen.dart';

class NeighborhoodDiscovery extends StatefulWidget {
  const NeighborhoodDiscovery({
    required this.client,
    required this.onOpenGroup,
    required this.onSelectCourse,
    this.crews,
    super.key,
  });

  final SupabaseClient client;
  final Future<void> Function() onOpenGroup;
  final ValueChanged<SavedCourse> onSelectCourse;
  final CrewController? crews;

  @override
  State<NeighborhoodDiscovery> createState() => _NeighborhoodDiscoveryState();
}

class _NeighborhoodDiscoveryState extends State<NeighborhoodDiscovery> {
  late final _service = AccountRpc(widget.client);
  final _preferences = SharedPreferencesAsync();
  late final _regionKey =
      'neighborhood:${widget.client.rest.url}:${_service.owner}';
  String _region = '';
  Future<List<Map<String, dynamic>>>? _meetups;
  Future<List<Map<String, dynamic>>>? _courses;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _restoreRegion();
  }

  Future<void> _restoreRegion() async {
    try {
      _region =
          await _preferences.getString(_regionKey) ??
          (await _service.call('my_board_region', {}) as String? ?? '');
    } catch (_) {
      // 기기 설정을 읽지 못해도 전체 지역에서 검색할 수 있습니다.
    }
    if (mounted) {
      setState(() {
        _ready = true;
        _reload();
      });
    }
  }

  Future<List<Map<String, dynamic>>> _rows(
    String method,
    Map<String, dynamic> params,
  ) async => [
    for (final row in await _service.call(method, params) as List)
      Map<String, dynamic>.from(row as Map),
  ];

  void _reload() {
    final now = DateTime.now();
    final local = now.toUtc().add(const Duration(hours: 9));
    final nextMonday = DateTime.utc(
      local.year,
      local.month,
      local.day + 8 - local.weekday,
    ).subtract(const Duration(hours: 9));
    _meetups = _rows('meetup_list_with_tags', {'region_filter': _region}).then(
      (rows) => rows
          .where((row) {
            final starts = DateTime.parse(row['starts_at'] as String);
            return !starts.isBefore(now) && starts.isBefore(nextMonday);
          })
          .take(3)
          .toList(),
    );
    _courses = _rows('crew_course_discovery', {'region_filter': _region});
  }

  Future<void> _chooseRegion() async {
    var value = _region;
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('러닝 지역 선택'),
        content: TextFormField(
          initialValue: value,
          maxLength: 40,
          onChanged: (text) => value = text,
          decoration: const InputDecoration(hintText: '예. 마포구'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, ''),
            child: const Text('전체 지역'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, value.trim()),
            child: const Text('적용'),
          ),
        ],
      ),
    );
    if (result == null || !mounted || result == _region) return;
    setState(() {
      _region = result;
      _reload();
    });
    try {
      await _preferences.setString(_regionKey, result);
    } catch (_) {
      // 현재 화면의 지역 검색은 계속 사용할 수 있습니다.
    }
  }

  Future<void> _openMeetups([String? id]) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => MeetupScreen(
          service: _service,
          initialRegion: _region,
          highlightedMeetupId: id,
          onGroup: widget.onOpenGroup,
        ),
      ),
    );
    if (mounted) setState(_reload);
  }

  Future<void> _manageCourses() async {
    final owners =
        widget.crews?.crews.where((crew) => crew.isOwner).toList() ?? [];
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CrewCoursePublication(
          service: _service,
          crews: owners,
          region: _region,
        ),
      ),
    );
    if (mounted) setState(_reload);
  }

  Widget _results(
    Future<List<Map<String, dynamic>>>? future,
    String empty,
    Widget Function(Map<String, dynamic>) tile,
  ) => FutureBuilder(
    future: future,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const LinearProgressIndicator();
      }
      if (snapshot.hasError) {
        return TextButton(
          onPressed: () => setState(_reload),
          child: const Text('다시 불러오기'),
        );
      }
      final rows = snapshot.data ?? const <Map<String, dynamic>>[];
      if (rows.isEmpty) return ListTile(title: Text(empty));
      return Column(children: rows.map(tile).toList());
    },
  );

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            leading: const Icon(Icons.place_outlined),
            title: const Text('동네에서 달리기'),
            trailing: TextButton(
              onPressed: _ready ? _chooseRegion : null,
              child: Text(_region.isEmpty ? '지역 선택' : '지역 변경'),
            ),
            subtitle: Text(_region.isEmpty ? '전체 지역' : _region),
          ),
          ListTile(
            title: const Text('이번 주 러닝 모임'),
            trailing: TextButton(
              onPressed: _openMeetups,
              child: const Text('전체 보기'),
            ),
          ),
          _results(_meetups, '이 지역에 예정된 모임이 없어요.', (row) {
            final start = DateTime.parse(row['starts_at'] as String).toLocal();
            final dates = MaterialLocalizations.of(context);
            return ListTile(
              dense: true,
              title: Text(row['title'] as String),
              subtitle: Text(
                '${dates.formatCompactDate(start)} ${dates.formatTimeOfDay(TimeOfDay.fromDateTime(start))} · ${row['place']}\\n'
                '${row['distance_km']}km · ${formatPaceDuration(Duration(seconds: row['pace_seconds'] as int))}/km',
              ),
              onTap: () => _openMeetups(row['id'] as String),
            );
          }),
          const Divider(height: 1),
          ListTile(
            title: const Text('크루 추천 코스'),
            trailing: widget.crews == null
                ? null
                : ListenableBuilder(
                    listenable: widget.crews!,
                    builder: (context, _) =>
                        widget.crews!.crews.any((crew) => crew.isOwner)
                        ? TextButton(
                            onPressed: _manageCourses,
                            child: const Text('관리'),
                          )
                        : const SizedBox.shrink(),
                  ),
          ),
          _results(_courses, '이 지역에 공개된 크루 코스가 없어요.', (row) {
            final course = SavedCourse.fromJson(row);
            return ListTile(
              dense: true,
              title: Text(course.name),
              subtitle: Text(
                '${row['crew_name']} · ${course.distanceLabel}\\n출발 ${row['place']}',
              ),
              trailing: IconButton(
                tooltip: '지도에 코스 표시',
                icon: const Icon(Icons.route_outlined),
                onPressed: () => widget.onSelectCourse(course),
              ),
              onTap: () => widget.onSelectCourse(course),
            );
          }),
        ],
      ),
    ),
  );
}
