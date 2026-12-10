import 'location_privacy.dart';
import '../auth/community_policy.dart';
import '../moderation/moderation_screen.dart';
import 'run_auto_pause_settings.dart';
import '../notifications/push_settings_screen.dart';

import 'package:runquest/features/notifications/data/push_service.dart';
import 'package:flutter/material.dart';

import '../health/data/run_health_service.dart';
import '../health/health_settings_screen.dart';
import '../home/live_map_controller.dart';
import '../profile/privacy_controls.dart';

import 'package:url_launcher/url_launcher.dart';

import 'appearance/app_appearance.dart';
import 'body_measurements.dart';
import 'run_voice_settings.dart';
import 'appearance/appearance_settings_screen.dart';
import 'data/account_service.dart';
import 'data/password_service.dart';
import 'password_change_screen.dart';
import 'legal_links.dart';
import 'widgets/delete_account_dialog.dart';

import 'package:supabase_flutter/supabase_flutter.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    required this.adminBuilder,
    required this.isCurrentOwner,
    this.onBlockedUsersTap,
    this.onReplayTour,
    this.mapController,
    this.canManage = false,
    this.managementAccess,
    this.accountService,
    super.key,
  });

  final WidgetBuilder adminBuilder;
  final LiveMapController? mapController;
  final bool canManage;
  final Future<bool>? managementAccess;
  final VoidCallback? onBlockedUsersTap;
  final VoidCallback? onReplayTour;
  final bool Function() isCurrentOwner;

  /// 없으면 현재 Supabase 계정으로 탈퇴를 처리합니다.
  final AccountService? accountService;

  Future<void> _open(BuildContext context, Uri uri) async {
    final opened = await launchUrl(
      uri,
      mode: LaunchMode.externalApplication,
    ).catchError((_) => false);
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('페이지를 열지 못했습니다. 잠시 후 다시 시도해 주세요.')),
      );
    }
  }

  Future<void> _deleteAccount(BuildContext context) async {
    if (!isCurrentOwner()) return;
    if (mapController?.runSession != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('진행 중인 러닝을 종료한 뒤 탈퇴할 수 있어요.')),
      );
      return;
    }
    final service =
        accountService ?? SupabaseAccountService(Supabase.instance.client);
    final deleted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => DeleteAccountDialog(
        onDelete: () async {
          await service.deleteMyAccount();
          // 서버 계정이 지워진 뒤에는 기기에 남은 기록과 로그인 정보도 지웁니다.
          final map = mapController;
          if (map != null) {
            await Future.wait([
              map.runHistory.outbox.clear(),
              if (map.checkpointStore != null) map.checkpointStore!.clear(),
            ]).catchError((_) => <void>[]);
          }
          await service.signOutLocally().catchError((_) {});
        },
      ),
    );
    if (deleted == true && context.mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('설정')),
    body: ListView(
      children: [
        const _SettingsSection('러닝'),
        ListenableBuilder(
          listenable: BodyMeasurements.instance,
          builder: (context, _) {
            final measurements = BodyMeasurements.instance;
            final height = measurements.heightCm;
            final weight = measurements.weightKg;
            final details = [
              if (height != null) '${formatBodyMeasurement(height)}cm',
              if (weight != null) '${formatBodyMeasurement(weight)}kg',
            ];
            return ListTile(
              leading: const Icon(Icons.monitor_weight_outlined),
              title: const Text('키와 체중'),
              subtitle: Text(details.isEmpty ? '미설정' : details.join(' · ')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => showBodyMeasurementsDialog(context, measurements),
            );
          },
        ),
        ListenableBuilder(
          listenable: RunVoiceSettings.instance,
          builder: (context, _) => SwitchListTile(
            secondary: const Icon(Icons.record_voice_over_outlined),
            title: const Text('러닝 음성 안내'),
            subtitle: const Text('1km마다 구간 기록과 평균 페이스를 읽어 줍니다.'),
            value: RunVoiceSettings.instance.enabled,
            onChanged: RunVoiceSettings.instance.setEnabled,
          ),
        ),
        if (onReplayTour case final replay?)
          ListTile(
            key: const ValueKey('replay-tour'),
            leading: const Icon(Icons.explore_outlined),
            title: const Text('튜토리얼 다시 보기'),
            subtitle: const Text('앱 시작 화면을 거쳐 튜토리얼을 처음부터 보여드려요.'),
            onTap: () {
              final map = mapController;
              if (map != null &&
                  (map.runSession != null ||
                      map.startingRun ||
                      map.savingRun)) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('러닝을 마친 뒤 튜토리얼을 다시 볼 수 있어요.')),
                );
                return;
              }
              replay();
            },
          ),
        ListenableBuilder(
          listenable: LocationPrivacy.instance,
          builder: (context, _) => ListTile(
            key: const ValueKey('location-privacy-setting'),
            leading: const Icon(Icons.home_outlined),
            title: const Text('집·직장 근처 위치 숨기기'),
            subtitle: Text(
              '${LocationPrivacy.instance.summary} · 시작 지점 주변은 친구에게만 보여요',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => const LocationPrivacyScreen()),
            ),
          ),
        ),
        ListenableBuilder(
          listenable: RunAutoPauseSettings.instance,
          builder: (context, _) => SwitchListTile(
            key: const ValueKey('auto-pause-setting'),
            secondary: const Icon(Icons.pause_circle_outline),
            title: const Text('자동 일시정지'),
            subtitle: const Text('10초 이상 멈추면 시간을 멈추고, 다시 달리면 같은 경로로 이어서 잽니다.'),
            value: RunAutoPauseSettings.instance.enabled,
            onChanged: RunAutoPauseSettings.instance.setEnabled,
          ),
        ),
        ListTile(
          leading: const Icon(Icons.favorite_border),
          title: const Text('건강 데이터 연동'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => HealthSettingsScreen(
                service: DeviceRunHealthService(),
                isCurrentOwner: isCurrentOwner,
              ),
            ),
          ),
        ),
        const Divider(),
        const _SettingsSection('알림·화면'),
        ListTile(
          leading: const Icon(Icons.notifications_outlined),
          title: const Text('알림 설정'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push<void>(
            MaterialPageRoute(builder: (_) => const PushSettingsScreen()),
          ),
        ),
        ListenableBuilder(
          listenable: AppAppearance.instance,
          builder: (context, _) => ListTile(
            leading: const Icon(Icons.contrast),
            title: const Text('화면'),
            subtitle: Text(appearanceSummary(AppAppearance.instance)),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => const AppearanceSettingsScreen(),
              ),
            ),
          ),
        ),
        const Divider(),
        const _SettingsSection('계정·지원'),
        ListTile(
          leading: const Icon(Icons.privacy_tip_outlined),
          title: const Text('계정·공개 설정'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => Scaffold(
                appBar: AppBar(title: const Text('계정·공개 설정')),
                body: ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    PrivacyControls(
                      sharingController: mapController,
                      showIdentity: false,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (onBlockedUsersTap != null)
          ListTile(
            leading: const Icon(Icons.block_outlined),
            title: const Text('차단한 사용자'),
            trailing: const Icon(Icons.chevron_right),
            onTap: onBlockedUsersTap,
          ),
        ListTile(
          leading: const Icon(Icons.lock_outline),
          title: const Text('비밀번호 변경'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            if (!isCurrentOwner()) return;
            Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => PasswordChangeScreen(
                  service: PasswordService(Supabase.instance.client),
                ),
              ),
            );
          },
        ),
        ListTile(
          leading: const Icon(Icons.policy_outlined),
          title: const Text('이용 제한·이의신청'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            if (!isCurrentOwner()) return;
            Navigator.push<void>(
              context,
              MaterialPageRoute(
                builder: (_) => ModerationScreen(
                  service: ModerationService(Supabase.instance.client),
                ),
              ),
            );
          },
        ),
        FutureBuilder<bool>(
          future: managementAccess,
          builder: (context, snapshot) =>
              (managementAccess == null
                  ? canManage
                  : snapshot.connectionState == ConnectionState.done &&
                        snapshot.data == true)
              ? ListTile(
                  leading: const Icon(Icons.admin_panel_settings_outlined),
                  title: const Text('관리'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (context) => Scaffold(
                        appBar: AppBar(title: const Text('관리')),
                        body: SafeArea(
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
                            child: adminBuilder(context),
                          ),
                        ),
                      ),
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        const Divider(),
        ListTile(
          leading: const Icon(Icons.rule_outlined),
          title: const Text(CommunityPolicy.title),
          onTap: () => showDialog<void>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text(CommunityPolicy.title),
              content: const SingleChildScrollView(
                child: Text(CommunityPolicy.text),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('닫기'),
                ),
              ],
            ),
          ),
        ),
        for (final (icon, title, url) in [
          (Icons.shield_outlined, '개인정보처리방침', LegalLinks.privacyPolicy),
          (Icons.description_outlined, '서비스 이용약관', LegalLinks.terms),
          (Icons.open_in_browser, '웹에서 계정 삭제 요청', LegalLinks.accountDeletion),
          (Icons.place_outlined, '위치기반서비스 이용약관', LegalLinks.locationTerms),
        ])
          if (url.isNotEmpty)
            ListTile(
              leading: Icon(icon),
              title: Text(title),
              trailing: const Icon(Icons.open_in_new, size: 18),
              onTap: () => _open(context, Uri.parse(url)),
            ),
        if (LegalLinks.supportEmail.isNotEmpty)
          ListTile(
            leading: const Icon(Icons.mail_outline),
            title: const Text('문의하기'),
            subtitle: const Text(LegalLinks.supportEmail),
            onTap: () => _open(
              context,
              Uri(scheme: 'mailto', path: LegalLinks.supportEmail),
            ),
          ),
        ListTile(
          leading: const Icon(Icons.code),
          title: const Text('오픈소스 라이선스'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => showLicensePage(context: context),
        ),
        const Divider(),
        ListTile(
          leading: const Icon(Icons.logout),
          title: const Text('로그아웃'),
          onTap: () async {
            if (!isCurrentOwner()) return;
            final confirmed = await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('로그아웃할까요?'),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('취소'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('로그아웃'),
                  ),
                ],
              ),
            );
            if (confirmed == true && context.mounted && isCurrentOwner()) {
              try {
                await PushService.instance.signOut();
              } catch (_) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('로그아웃하지 못했습니다. 다시 시도해 주세요.')),
                  );
                }
              }
            }
          },
        ),
        ListTile(
          leading: const Icon(Icons.person_remove_outlined, color: Colors.red),
          title: const Text('회원 탈퇴', style: TextStyle(color: Colors.red)),
          onTap: () => _deleteAccount(context),
        ),
      ],
    ),
  );
}

class _SettingsSection extends StatelessWidget {
  const _SettingsSection(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Semantics(
      header: true,
      child: Text(title, style: Theme.of(context).textTheme.titleSmall),
    ),
  );
}
