import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../shared/formatters/run_format.dart';
import '../board/data/board_photo_service.dart';
import '../run_history/data/run_record_service.dart';
import '../run_history/models/run_record.dart';
import 'friend_chat_run_card.dart';

export 'friend_chat_run_card.dart';

enum ChatAttachment { photo, run, character }

Future<ChatAttachment?> pickChatAttachment(
  BuildContext context, {
  bool includeRun = false,
}) => showModalBottomSheet<ChatAttachment>(
  context: context,
  builder: (context) => SafeArea(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          leading: const Icon(Icons.photo_outlined),
          title: const Text('갤러리 사진'),
          onTap: () => Navigator.pop(context, ChatAttachment.photo),
        ),
        if (includeRun)
          ListTile(
            leading: const Icon(Icons.directions_run_rounded),
            title: const Text('기록 자랑하기'),
            onTap: () => Navigator.pop(context, ChatAttachment.run),
          ),
        ListTile(
          leading: const Icon(Icons.emoji_people_rounded),
          title: const Text('캐릭터 자랑하기'),
          onTap: () => Navigator.pop(context, ChatAttachment.character),
        ),
      ],
    ),
  ),
);

class FriendChatDraft {
  const FriendChatDraft({
    required this.id,
    this.body,
    this.replyTo,
    this.photo,
    this.runId,
  });

  final String id;
  final String? body;
  final int? replyTo;
  final String? photo;
  final String? runId;
}

class FriendChatPhotoException implements Exception {
  const FriendChatPhotoException(this.message);

  final String message;
}

Future<Uint8List?> pickFriendChatPhoto(BuildContext context) async {
  Uint8List bytes;
  try {
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1200,
      maxHeight: 1200,
      imageQuality: 90,
      requestFullMetadata: false,
    );
    if (file == null) return null;
    if (await file.length() > 20 * 1024 * 1024) {
      throw const BoardPhotoException('20MB 이하의 사진을 선택해 주세요.');
    }
    bytes = await encodeBoardPhoto(await file.readAsBytes());
  } on BoardPhotoException catch (error) {
    throw FriendChatPhotoException(error.message);
  } catch (_) {
    throw const FriendChatPhotoException('사진을 불러올 수 없습니다. 사진 접근 권한을 확인해 주세요.');
  }
  if (bytes.length > 1024 * 1024) {
    bytes = await compute(_compressChatPhoto, bytes);
  }
  if (!context.mounted) return null;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('사진 보내기'),
      content: Image.memory(bytes, fit: BoxFit.contain),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('보내기'),
        ),
      ],
    ),
  );
  return confirmed == true ? bytes : null;
}

// 메타데이터가 제거된 사진을 줄여 서버의 전송 한도에 맞춥니다.
Uint8List _compressChatPhoto(Uint8List bytes) {
  var image = img.decodeJpg(bytes);
  if (image == null) throw const FriendChatPhotoException('사진을 읽을 수 없습니다.');
  var result = bytes;
  while (result.length > 1024 * 1024 &&
      image!.width > 160 &&
      image.height > 160) {
    image = img.copyResize(image, width: (image.width * .8).round());
    result = img.encodeJpg(image, quality: 78);
  }
  if (result.length > 1024 * 1024) {
    throw const FriendChatPhotoException('사진을 압축하지 못했습니다. 다른 사진을 선택해 주세요.');
  }
  return result;
}

class FriendChatPhoto extends StatefulWidget {
  const FriendChatPhoto({required this.load, super.key});

  final Future<Uint8List> Function() load;

  @override
  State<FriendChatPhoto> createState() => _FriendChatPhotoState();
}

class _FriendChatPhotoState extends State<FriendChatPhoto> {
  late Future<Uint8List> _photo = widget.load();

  Future<void> _enlarge(Uint8List bytes) => showDialog<void>(
    context: context,
    builder: (context) => Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(
                maxScale: 5,
                child: Center(child: Image.memory(bytes)),
              ),
            ),
            Positioned(
              top: 0,
              right: 0,
              child: IconButton(
                color: Colors.white,
                tooltip: '닫기',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: _photo,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return TextButton(
          onPressed: () => setState(() => _photo = widget.load()),
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.onSurface,
          ),
          child: const Text('사진 다시 불러오기'),
        );
      }
      if (snapshot.data case final bytes?) {
        return GestureDetector(
          onTap: () => _enlarge(bytes),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 210, maxHeight: 263),
              child: Image.memory(
                bytes,
                fit: BoxFit.contain,
                cacheWidth: 420,
                semanticLabel: '사진 확대',
                errorBuilder: (_, _, _) => const Text('사진을 표시할 수 없습니다.'),
              ),
            ),
          ),
        );
      }
      return const SizedBox(
        width: 210,
        height: 150,
        child: Center(child: CircularProgressIndicator()),
      );
    },
  );
}

Future<String?> pickFriendChatRun(
  BuildContext context,
  SupabaseClient client,
) => pickFriendChatRunFrom(context, SupabaseRunRecordService(client));

/// 내 러닝 기록 중 하나를 골라 그 ID를 돌려줍니다(고르지 않으면 null).
Future<String?> pickFriendChatRunFrom(
  BuildContext context,
  RunRecordService service,
) => showModalBottomSheet<String>(
  isScrollControlled: true,
  showDragHandle: true,
  useSafeArea: true,
  context: context,
  builder: (context) => _RunPicker(service: service),
);

class _RunPicker extends StatefulWidget {
  const _RunPicker({required this.service});

  final RunRecordService service;

  @override
  State<_RunPicker> createState() => _RunPickerState();
}

class _RunPickerState extends State<_RunPicker> {
  final _records = <RunRecord>[];
  int _offset = 0;
  bool _more = true;
  bool _loading = false;
  bool _failed = false;
  RunRecord? _selected;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    const limit = 30;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final page = await widget.service.list(offset: _offset, limit: limit);
      if (!mounted) return;
      setState(() {
        _records.addAll(page.where((record) => !record.hidden));
        _offset += page.length;
        _more = page.length == limit;
        // 처음에는 가장 최근 기록을 골라 둡니다.
        _selected ??= _records.firstOrNull;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  static DateTime _localDay(RunRecord record) =>
      record.startedAt.toUtc().add(const Duration(hours: 9));

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    // 달별로 묶어 보여 줍니다.
    final rows = <Widget>[];
    String? month;
    for (final record in _records) {
      final day = _localDay(record);
      final label = '${day.year}년 ${day.month}월';
      if (label != month) {
        month = label;
        rows.add(
          Padding(
            padding: EdgeInsets.fromLTRB(4, rows.isEmpty ? 4 : 18, 4, 8),
            child: Text(
              label,
              style: text.labelLarge?.copyWith(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        );
      }
      rows.add(
        _RunRow(
          record: record,
          day: day,
          selected: _selected?.id == record.id,
          onTap: () => setState(() => _selected = record),
        ),
      );
    }
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * .82,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '기록 자랑하기',
                  style: text.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 2),
                Text(
                  '날짜, 거리, 시간, 평균 페이스와 기록된 기온을 공유합니다.',
                  style: text.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              children: [
                ...rows,
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_more || _failed)
                  TextButton(
                    onPressed: _load,
                    child: Text(_failed ? '다시 불러오기' : '이전 기록 더 보기'),
                  )
                else if (_records.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 40),
                    child: Center(child: Text('공유할 기록이 없습니다.')),
                  ),
              ],
            ),
          ),
          // 고른 기록이 친구에게 이렇게 보여요 + 보내기.
          if (_selected case final record?)
            DecoratedBox(
              decoration: BoxDecoration(
                color: scheme.surface,
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x1A000000),
                    blurRadius: 12,
                    offset: Offset(0, -4),
                  ),
                ],
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '친구에게 이렇게 보여요',
                      style: text.labelMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 8),
                    // 목록이 넉넉히 보이도록 미리보기는 조금 작게 보여 줍니다.
                    SizedBox(
                      height: 172,
                      child: FittedBox(
                        child: FriendChatRunCard(
                          key: ValueKey('run-preview-${record.id}'),
                          summary: FriendChatRunCard.preview(record),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      key: const ValueKey('send-run'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(50),
                      ),
                      onPressed: () => Navigator.pop(context, record.id),
                      icon: const Icon(Icons.send_rounded, size: 18),
                      label: const Text('이 기록 자랑하기'),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 고르기 목록의 기록 한 줄입니다: 날짜 · 거리 · 시간과 페이스.
class _RunRow extends StatelessWidget {
  const _RunRow({
    required this.record,
    required this.day,
    required this.selected,
    required this.onTap,
  });

  final RunRecord record;
  final DateTime day;
  final bool selected;
  final VoidCallback onTap;

  static const _weekdays = ['월', '화', '수', '목', '금', '토', '일'];

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final distance = record.distanceMeters;
    final seconds = record.durationSeconds;
    final pace = distance > 0 && seconds > 0
        ? '${formatPaceDuration(Duration(seconds: (seconds * 1000 / distance).round()))} /km'
        : '—';
    final milestone = runMilestone(distance);
    final color = selected ? scheme.primary : scheme.outlineVariant;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: selected
            ? scheme.primaryContainer.withValues(alpha: 0.35)
            : scheme.surface,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          key: ValueKey('run-row-${record.id}'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: color, width: selected ? 2 : 1),
            ),
            child: Row(
              children: [
                // 날짜 칸: 큰 일(日)과 요일.
                SizedBox(
                  width: 44,
                  child: Column(
                    children: [
                      Text(
                        '${day.day}',
                        style: text.titleLarge?.copyWith(
                          fontWeight: FontWeight.w900,
                          height: 1.1,
                        ),
                      ),
                      Text(
                        _weekdays[day.weekday - 1],
                        style: text.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              '${(distance / 1000).toStringAsFixed(2)} km',
                              style: text.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          if (milestone != null) ...[
                            const SizedBox(width: 6),
                            Icon(
                              Icons.emoji_events_rounded,
                              size: 16,
                              color: scheme.primary,
                              semanticLabel: milestone,
                            ),
                          ],
                        ],
                      ),
                      Text(
                        '${formatRunDuration(Duration(seconds: seconds))} · $pace',
                        style: text.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  selected
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked,
                  color: selected ? scheme.primary : scheme.outline,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
