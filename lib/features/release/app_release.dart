import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

/// 이 앱의 빌드 번호입니다. pubspec.yaml `version`의 `+` 뒤 숫자와 같아야 합니다(테스트가 확인).
const appBuildNumber = 1;

// shortcut: 안드로이드 스토어 주소만 둡니다. iOS를 출시하면 App Store 주소를 더합니다.
final _storeUrl = Uri.parse(
  'https://play.google.com/store/apps/details?id=com.runspot.runquest',
);

const _dismissedKey = 'release.dismissed_notice';

/// 서버(`app_release` 표)가 알려 주는 최소·최신 빌드 번호와 공지입니다.
class AppRelease {
  const AppRelease({
    required this.minBuild,
    required this.latestBuild,
    this.notice,
  });

  factory AppRelease.fromJson(Map<String, dynamic> json) {
    final notice = (json['notice'] as String?)?.trim();
    return AppRelease(
      minBuild: (json['min_build'] as num?)?.toInt() ?? 1,
      latestBuild: (json['latest_build'] as num?)?.toInt() ?? 1,
      notice: notice == null || notice.isEmpty ? null : notice,
    );
  }

  final int minBuild;
  final int latestBuild;
  final String? notice;
}

/// 서버에서 출시 정보를 읽습니다. 표가 없는 예전 서버나 오프라인이면 null입니다.
typedef AppReleaseLoader = Future<AppRelease?> Function();

AppReleaseLoader supabaseReleaseLoader(SupabaseClient client) => () async {
  final row = await client.from('app_release').select().maybeSingle();
  return row == null ? null : AppRelease.fromJson(row);
};

/// 앱 위에 업데이트·공지 띠를 띄웁니다. 최소 빌드보다 낮으면 앱 대신 업데이트 안내만 보여 줍니다.
class AppReleaseGate extends StatefulWidget {
  const AppReleaseGate({
    required this.child,
    this.load,
    this.build = appBuildNumber,
    super.key,
  });

  final Widget child;

  /// 없으면(테스트) 아무것도 띄우지 않습니다.
  final AppReleaseLoader? load;
  final int build;

  @override
  State<AppReleaseGate> createState() => _AppReleaseGateState();
}

class _AppReleaseGateState extends State<AppReleaseGate> {
  AppRelease? _release;
  String? _dismissedNotice;
  bool _updateHidden = false;

  @override
  void initState() {
    super.initState();
    unawaited(_fetch());
  }

  Future<void> _fetch() async {
    final load = widget.load;
    if (load == null) return;
    AppRelease? release;
    try {
      release = await load();
    } catch (_) {
      return; // 출시 정보는 없어도 앱은 그대로 씁니다.
    }
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _release = release;
      _dismissedNotice = prefs.getString(_dismissedKey);
    });
  }

  Future<void> _dismissNotice(String notice) async {
    setState(() => _dismissedNotice = notice);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_dismissedKey, notice);
  }

  void _openStore() =>
      unawaited(launchUrl(_storeUrl, mode: LaunchMode.externalApplication));

  @override
  Widget build(BuildContext context) {
    final release = _release;
    if (release != null && widget.build < release.minBuild) {
      return _ForcedUpdate(onUpdate: _openStore);
    }
    final _Banner? banner;
    if (release != null &&
        widget.build < release.latestBuild &&
        !_updateHidden) {
      banner = _Banner(
        key: const ValueKey('release-update-banner'),
        icon: Icons.system_update_rounded,
        text: '새 버전이 나왔어요. 업데이트하면 더 안정적으로 쓸 수 있어요.',
        action: '업데이트',
        onAction: _openStore,
        onClose: () => setState(() => _updateHidden = true),
      );
    } else if (release?.notice case final notice?
        when notice != _dismissedNotice) {
      banner = _Banner(
        key: const ValueKey('release-notice-banner'),
        icon: Icons.campaign_rounded,
        text: notice,
        onClose: () => unawaited(_dismissNotice(notice)),
      );
    } else {
      banner = null;
    }
    if (banner == null) return widget.child;
    return Column(
      children: [
        banner,
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: widget.child,
          ),
        ),
      ],
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.icon,
    required this.text,
    required this.onClose,
    this.action,
    this.onAction,
    super.key,
  });

  final IconData icon;
  final String text;
  final String? action;
  final VoidCallback? onAction;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return Material(
      color: const Color(0xFF13233F),
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, top + 6, 4, 6),
        child: Semantics(
          liveRegion: true,
          child: Row(
            children: [
              Icon(icon, color: Colors.white, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  text,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    height: 1.3,
                  ),
                ),
              ),
              if (action case final action?)
                TextButton(
                  onPressed: onAction,
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFF8FC0FF),
                  ),
                  child: Text(action),
                ),
              IconButton(
                tooltip: '닫기',
                onPressed: onClose,
                icon: const Icon(Icons.close_rounded, size: 18),
                color: Colors.white70,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ForcedUpdate extends StatelessWidget {
  const _ForcedUpdate({required this.onUpdate});

  final VoidCallback onUpdate;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      key: const ValueKey('release-forced-update'),
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.system_update_rounded, size: 56),
                const SizedBox(height: 16),
                Text(
                  '업데이트가 필요해요',
                  style: text.titleLarge?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                Text(
                  '이 버전은 더 이상 지원하지 않아요. 기록을 안전하게 저장하려면 최신 버전으로 업데이트해 주세요.',
                  textAlign: TextAlign.center,
                  style: text.bodyMedium,
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: onUpdate,
                  child: const Text('업데이트하러 가기'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
