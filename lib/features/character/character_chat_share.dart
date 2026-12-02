import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../monetization/coin_frames.dart';
import '../progress/data/progress_service.dart';
import 'character_background.dart';
import 'character_profile_card.dart';

Future<CharacterCardData> loadChatCharacterCard(
  SupabaseClient client,
  String? ownerId,
) async {
  final session = client.auth.currentSession;
  if (ownerId == null || session == null || session.user.id != ownerId) {
    throw const AuthException('계정이 변경되었습니다. 다시 로그인해 주세요.');
  }
  const timeout = Duration(seconds: 12);
  final (profile, progress, wallet) = await (
    client
        .from('profiles')
        .select('nickname')
        .eq('id', ownerId)
        .setHeader('Authorization', 'Bearer ${session.accessToken}')
        .single()
        .timeout(timeout),
    SupabaseProgressService(client).load().timeout(timeout),
    SupabaseWalletService(client).load().timeout(timeout),
  ).wait;
  if (client.auth.currentUser?.id != ownerId) {
    throw const AuthException('계정이 변경되었습니다. 다시 로그인해 주세요.');
  }
  return CharacterCardData.fromWallet(
    wallet,
    nickname: profile['nickname'] as String? ?? '러너',
    level: progress.level,
    background: CharacterBackground.instance.provider,
  );
}

/// 현재 대화에 보낼 카드를 미리 보여 주고, 보낼 때만 이미지를 만듭니다.
Future<Uint8List?> pickChatCharacterCard(
  BuildContext context, {
  required Future<CharacterCardData> Function() load,
}) => showModalBottomSheet<Uint8List>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => _ChatCharacterCardPicker(load: load),
);

class _ChatCharacterCardPicker extends StatefulWidget {
  const _ChatCharacterCardPicker({required this.load});

  final Future<CharacterCardData> Function() load;

  @override
  State<_ChatCharacterCardPicker> createState() =>
      _ChatCharacterCardPickerState();
}

class _ChatCharacterCardPickerState extends State<_ChatCharacterCardPicker> {
  final _card = GlobalKey();
  late Future<CharacterCardData> _data = widget.load();
  bool _rendering = false;
  String? _error;

  Future<void> _confirm(CharacterCardData data) async {
    if (_rendering) return;
    setState(() {
      _rendering = true;
      _error = null;
    });
    try {
      if (data.background case final background?) {
        await precacheImage(background, context, onError: (_, _) {});
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      }
      final jpeg = await encodeCharacterCardJpeg(
        await renderCharacterCardPng(_card),
      );
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context, jpeg);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _rendering = false;
          _error = '카드 이미지를 만들지 못했어요. 다시 시도해 주세요.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<CharacterCardData>(
    future: _data,
    builder: (context, snapshot) => SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('캐릭터 자랑하기', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 16),
            if (snapshot.data case final data?) ...[
              Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 280),
                  child: FittedBox(
                    child: RepaintBoundary(
                      key: _card,
                      child: CharacterProfileCard(data: data),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (_error case final error?) ...[
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                const SizedBox(height: 8),
              ],
              FilledButton(
                onPressed: _rendering ? null : () => _confirm(data),
                child: Text(_rendering ? '카드 만드는 중…' : '보내기'),
              ),
            ] else if (snapshot.connectionState == ConnectionState.done) ...[
              const Text('캐릭터 카드를 불러오지 못했어요.'),
              TextButton(
                onPressed: () => setState(() => _data = widget.load()),
                child: const Text('다시 불러오기'),
              ),
            ] else
              const Center(child: CircularProgressIndicator()),
          ],
        ),
      ),
    ),
  );
}
