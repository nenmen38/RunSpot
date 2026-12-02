import 'package:flutter/material.dart';

import '../../shared/data/account_rpc.dart';
import '../crew/models/crew.dart';
import 'saved_course.dart';

class CrewCoursePublication extends StatefulWidget {
  const CrewCoursePublication({
    required this.service,
    required this.crews,
    required this.region,
    super.key,
  });

  final AccountRpc service;
  final List<Crew> crews;
  final String region;

  @override
  State<CrewCoursePublication> createState() => _CrewCoursePublicationState();
}

class _CrewCoursePublicationState extends State<CrewCoursePublication> {
  late Future<List<Map<String, dynamic>>> _published = _load();
  bool _busy = false;

  Future<List<Map<String, dynamic>>> _load() async => [
    for (final row in await widget.service.call('crew_course_discovery', {
      'own_only': true,
    }) as List)
      Map<String, dynamic>.from(row as Map),
  ];

  Future<void> _change(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) setState(() => _published = _load());
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('처리하지 못했어요. 검증된 본인 러닝 코스와 크루장 권한을 확인해 주세요.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _publish() => _change(() async {
    final courses = await SupabaseCourseService(widget.service.client).load();
    if (!mounted) return;
    if (courses.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('먼저 내 기록에서 달린 경로를 내 코스로 저장해 주세요.')),
      );
      return;
    }
    final request = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _PublishCourseDialog(
        courses: courses,
        crews: widget.crews,
        initialRegion: widget.region,
      ),
    );
    if (request != null && mounted) {
      await widget.service.call('crew_course_publish', request);
    }
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('크루 코스 관리')),
    body: FutureBuilder<List<Map<String, dynamic>>>(
      future: _published,
      builder: (context, snapshot) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          FilledButton.icon(
            onPressed: _busy || widget.crews.isEmpty ? null : _publish,
            icon: const Icon(Icons.add),
            label: const Text('크루 코스 공개하기'),
          ),
          if (snapshot.connectionState == ConnectionState.waiting)
            const LinearProgressIndicator()
          else if (snapshot.hasError)
            TextButton(
              onPressed: () => setState(() => _published = _load()),
              child: const Text('다시 불러오기'),
            )
          else if (snapshot.data?.isEmpty ?? true)
            const ListTile(title: Text('공개한 코스가 없어요.')),
          for (final course in snapshot.data ?? const <Map<String, dynamic>>[])
            ListTile(
              title: Text(course['name'] as String),
              subtitle: Text('${course['crew_name']} · ${course['place']}'),
              trailing: TextButton(
                onPressed: _busy
                    ? null
                    : () => _change(() async {
                        await widget.service.call('crew_course_publish', {
                          'course_key': course['id'],
                          'crew_key': null,
                          'region_name': null,
                          'start_place': null,
                        });
                      }),
                child: const Text('공개 해제'),
              ),
            ),
        ],
      ),
    ),
  );
}

class _PublishCourseDialog extends StatefulWidget {
  const _PublishCourseDialog({
    required this.courses,
    required this.crews,
    required this.initialRegion,
  });

  final List<SavedCourse> courses;
  final List<Crew> crews;
  final String initialRegion;

  @override
  State<_PublishCourseDialog> createState() => _PublishCourseDialogState();
}

class _PublishCourseDialogState extends State<_PublishCourseDialog> {
  late final _region = TextEditingController(text: widget.initialRegion);
  final _place = TextEditingController();
  String? _course;
  String? _crew;
  bool _consent = false;

  @override
  void dispose() {
    _region.dispose();
    _place.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('크루 코스 공개'),
    scrollable: true,
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          isExpanded: true,
          decoration: const InputDecoration(labelText: '내 코스'),
          items: [
            for (final course in widget.courses)
              DropdownMenuItem(
                value: course.id,
                child: Text(course.name, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (id) => setState(() => _course = id),
        ),
        DropdownButtonFormField<String>(
          isExpanded: true,
          decoration: const InputDecoration(labelText: '크루'),
          items: [
            for (final crew in widget.crews)
              DropdownMenuItem(
                value: crew.id,
                child: Text(crew.name, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (id) => setState(() => _crew = id),
        ),
        TextField(
          controller: _region,
          maxLength: 40,
          decoration: const InputDecoration(labelText: '지역'),
          onChanged: (_) => setState(() {}),
        ),
        TextField(
          controller: _place,
          maxLength: 100,
          decoration: const InputDecoration(labelText: '공개 출발 장소'),
          onChanged: (_) => setState(() {}),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: _consent,
          onChanged: (value) => setState(() => _consent = value == true),
          title: const Text('출발·도착 지점을 포함한 전체 경로가 다른 러너에게 보이는 데 동의합니다.'),
          subtitle: const Text('공원 입구처럼 공개할 수 있는 장소에서 시작하고 끝난 코스만 선택해 주세요.'),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('취소'),
      ),
      FilledButton(
        onPressed:
            !_consent ||
                _crew == null ||
                _course == null ||
                _region.text.trim().isEmpty ||
                _place.text.trim().isEmpty
            ? null
            : () => Navigator.pop(context, {
                'course_key': _course,
                'crew_key': _crew,
                'region_name': _region.text.trim(),
                'start_place': _place.text.trim(),
              }),
        child: const Text('공개하기'),
      ),
    ],
  );
}
