import 'dart:async';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../home/models/live_runner.dart';

/// 보호자에게 보낼 문자입니다. 카카오맵 링크라 앱이 없는 사람도 웹에서 위치를 볼 수 있습니다.
String safetyMessage(LocationFix? fix) {
  if (fix == null) {
    return '[뜀터] 러닝 중 도움이 필요해요. 위치를 아직 못 잡았어요. 전화 부탁해요.';
  }
  final lat = fix.latitude.toStringAsFixed(6);
  final lng = fix.longitude.toStringAsFixed(6);
  final time = fix.recordedAt.toLocal();
  final hhmm =
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
  return '[뜀터] 러닝 중 도움이 필요해요. $hhmm 기준 내 위치: '
      'https://map.kakao.com/link/map/내위치,$lat,$lng';
}

/// 러닝 중 안전 메뉴입니다. 보호자에게 위치 보내기와 112·119 전화를 한곳에 둡니다.
Future<void> showRunSafetySheet(
  BuildContext context,
  Future<LocationFix> Function() locate,
) => showModalBottomSheet<void>(
  context: context,
  showDragHandle: true,
  builder: (sheetContext) {
    Future<void> call(String number) async {
      final ok = await launchUrl(Uri(scheme: 'tel', path: number));
      if (!ok && sheetContext.mounted) {
        ScaffoldMessenger.maybeOf(sheetContext)?.showSnackBar(
          SnackBar(content: Text('전화를 걸 수 없어요. $number에 직접 전화해 주세요.')),
        );
      }
    }

    var sharing = false;
    return StatefulBuilder(
      builder: (context, setState) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const ValueKey('safety-share-location'),
              leading: const Icon(Icons.share_location_rounded),
              title: const Text('보호자에게 내 위치 보내기'),
              subtitle: Text(
                sharing ? '현재 위치를 확인하고 있어요' : '카카오톡·문자로 위치 링크를 보내요',
              ),
              onTap: sharing
                  ? null
                  : () async {
                      setState(() => sharing = true);
                      LocationFix? fix;
                      try {
                        final current = await locate().timeout(
                          const Duration(seconds: 3),
                        );
                        if (current.isUsable) fix = current;
                      } on Exception {
                        // 위치를 확인할 수 없어도 도움 요청 문구는 보낼 수 있습니다.
                      }
                      if (!context.mounted) return;
                      final box = context.findRenderObject() as RenderBox?;
                      try {
                        await SharePlus.instance.share(
                          ShareParams(
                            text: safetyMessage(fix),
                            sharePositionOrigin: box == null
                                ? null
                                : box.localToGlobal(Offset.zero) & box.size,
                          ),
                        );
                      } on Exception {
                        if (context.mounted) {
                          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                            const SnackBar(content: Text('공유 화면을 열지 못했어요.')),
                          );
                        }
                      } finally {
                        if (context.mounted) setState(() => sharing = false);
                      }
                    },
            ),
            ListTile(
              key: const ValueKey('safety-call-112'),
              leading: const Icon(Icons.local_police_rounded),
              title: const Text('112 경찰에 전화'),
              onTap: () => unawaited(call('112')),
            ),
            ListTile(
              key: const ValueKey('safety-call-119'),
              leading: const Icon(
                Icons.emergency_rounded,
                color: Color(0xFFE5484D),
              ),
              title: const Text('119 구급·소방에 전화'),
              onTap: () => unawaited(call('119')),
            ),
          ],
        ),
      ),
    );
  },
);
