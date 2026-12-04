import '../run_share/data/share_template_store.dart';
import 'widgets/run_visibility_button.dart';
import '../run_share/models/share_highlights.dart';

import 'package:runquest/features/monetization/cosmetics.dart';

import 'models/run_session.dart';

import 'package:runquest/features/profile/widgets/personal_records_card.dart';
import 'package:runquest/features/profile/data/personal_records_service.dart';

import '../run_history/run_history_controller.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../profile/profile_sections.dart';

import 'package:runquest/shared/layout/readable_width.dart';
import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';

import '../../shared/theme/app_colors.dart';
import '../../shared/maps/run_map.dart';
import '../progress/data/progress_service.dart';
import '../progress/widgets/run_reward_section.dart';
import '../run_history/data/run_record_service.dart';
import '../run_history/models/run_record.dart';
import '../run_history/run_history_screen.dart';
import '../run_conditions/conditions_controller.dart';
import '../run_conditions/widgets/conditions_panel.dart';
import '../run_share/run_share_screen.dart';
import '../social/data/block_service.dart';
import '../social/widgets/block_button.dart';
import '../social/widgets/user_interaction_sheet.dart';
import '../social/data/friend_service.dart';
import '../group_running/group_controller.dart';
import '../monetization/coin_frames.dart';
import '../notifications/notification_controller.dart';
import '../notifications/widgets/notification_bell.dart';
import 'models/crew_aura.dart';
import 'models/live_runner.dart';
import 'models/runner_cluster.dart';
import 'data/location_service.dart';
import 'live_map_controller.dart';
import 'widgets/run_controls.dart';
import 'widgets/neighborhood_discovery.dart';
import '../crew/crew_controller.dart';
import '../group_running/group_running_screen.dart';
import '../social/friend_controller.dart';
import 'widgets/run_completion_screen.dart';
import '../run_share/models/share_route.dart';
import '../character/character_outfit.dart';
import '../character/runner_celebration.dart';
import '../character/runner_character_card.dart';
import '../courses/saved_course.dart';
import '../settings/location_privacy.dart';
import '../feedback/review_prompt.dart';
import '../settings/run_voice_settings.dart';
import '../social/data/cheer_service.dart';

/// 함께 달리기를 신청한 사람이 테두리를 착용하지 않았을 때 쓰는 무리 오라 색입니다.
const defaultCrewColor = '#8B5CF6';

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    required this.controller,
    this.mapBridgeFactory,
    this.conditionsController,
    this.progressService,
    this.personalRecordsService,
    this.blockService,
    this.friendService,
    this.groupController,
    this.crewController,
    this.notificationController,
    this.onOpenPost,
    this.wallet,
    this.cheerService,
    this.isActive = true,
    super.key,
  });
  final LiveMapController controller;
  final MapBridgeFactory? mapBridgeFactory;
  final ConditionsController? conditionsController;
  final ProgressService? progressService;

  /// 있으면 러닝 완료 창에 '신기록!'을 알려 줍니다.
  final PersonalRecordsService? personalRecordsService;
  final BlockService? blockService;
  final FriendService? friendService;
  final GroupController? groupController;
  final CrewController? crewController;

  /// 있으면 오른쪽 위에 확성기 알림 버튼을 보여줍니다.
  final NotificationController? notificationController;
  final void Function(String postId)? onOpenPost;

  /// 착용한 테두리를 고른 색으로 내 위치 원에 표시합니다.
  final WalletController? wallet;

  /// 러닝 중 친구 응원을 보내고 받습니다.
  final CheerService? cheerService;
  final bool isActive;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  static const _overviewZoom = 15.5;
  static const _runningZoom = 16.5;
  final _map = RunMapController();
  final _mapScrollController = ScrollController();

  /// 아래 판의 높이(px)입니다. null이면 처음처럼 가장 높게, 작으면 러닝 버튼만 보입니다.
  double? _sheetHeight;
  bool _sheetDragging = false;

  /// 끝까지 펼친 판의 내용 맨 위에서 아래로 당겨 판을 내리는 중인지입니다.
  bool _sheetPulledFromContent = false;
  final _runControlsKey = GlobalKey();
  final _sheetKey = GlobalKey();
  final _sheetContentKey = GlobalKey();

  /// 판 내용의 원래 높이(마지막으로 잰 값)입니다. 내용이 짧으면 그보다 높은 멈춤 자리는 쓰지 않습니다.
  double? _sheetContentHeight;

  /// 손을 떼면 가장 가까운(빠르게 밀었으면 그 방향의) 높이로 붙습니다: 작게 · 반 · 크게.
  void _snapSheet(double velocity, List<double> allStops) {
    var stops = allStops;
    final current = _sheetHeight ?? stops.last;
    // 내용이 반 높이보다 짧으면 '반'과 '크게'가 같아 보이므로, 내용 높이에서 멈춤 자리를 자릅니다.
    final natural =
        _sheetContentKey.currentContext?.size?.height ?? _sheetContentHeight;
    if (natural != null) {
      _sheetContentHeight = natural;
      final cap = natural > stops.first ? natural : stops.first;
      stops = {for (final h in stops) h < cap ? h : cap}.toList()..sort();
    }
    double target;
    if (velocity.abs() > 400) {
      target = velocity > 0
          ? stops.lastWhere((h) => h < current - 1, orElse: () => stops.first)
          : stops.firstWhere((h) => h > current + 1, orElse: () => stops.last);
    } else {
      target = stops.reduce(
        (a, b) => (a - current).abs() <= (b - current).abs() ? a : b,
      );
    }
    setState(() {
      _sheetDragging = false;
      _sheetHeight = target;
    });
  }

  // 친구와 합쳐지는 오라의 거리 판정과 현재 상태입니다.
  final _crew = CrewAuraTracker();
  CrewAuraState? _aura;
  bool _mapReady = false;
  bool _following = true;
  Timer? _mapReturnTimer;
  final _touchPointers = <int>{};
  bool _endingRun = false;
  String? _selectedId;
  bool _foreground = true;
  late bool _hasRun;
  double? _pendingZoom;
  bool _animateZoom = false;

  double get _recommendedZoom =>
      widget.controller.runSession == null ? _overviewZoom : _runningZoom;

  void _scheduleMapReturn() {
    _mapReturnTimer?.cancel();
    if (_following ||
        _touchPointers.isNotEmpty ||
        !_foreground ||
        !widget.isActive) {
      return;
    }
    _mapReturnTimer = Timer(const Duration(seconds: 5), () {
      if (!mounted ||
          !_foreground ||
          !widget.isActive ||
          _touchPointers.isNotEmpty ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
      _returnToPosition();
    });
  }

  void _returnToPosition() {
    _mapReturnTimer?.cancel();
    setState(() {
      _following = true;
      _selectedId = null;
      _pendingZoom = _recommendedZoom;
      _animateZoom = true;
    });
    _changed();
  }

  void _touchEnded(int pointer) {
    _touchPointers.remove(pointer);
    _scheduleMapReturn();
  }

  Future<void> _inviteRunner(LiveRunner runner) async {
    final groups = widget.groupController;
    if (groups == null) return;
    final message = await groups.inviteAndStart(runner.id);
    if (!mounted || message == null) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<bool> _openRunner(LiveRunner runner) async {
    final blocks = widget.blockService;
    if (blocks == null ||
        runner.id == widget.controller.runHistory.service.ownerId) {
      return false;
    }
    final blocked = await showUserInteraction(
      context,
      userId: runner.id,
      nickname: runner.nickname,
      blocks: blocks,
      friends: widget.friendService,
      onRunInvite: widget.groupController == null
          ? null
          : () => _inviteRunner(runner),
      // 달리고 있는 친구에게는 응원을 보낼 수 있습니다.
      onCheer: widget.cheerService == null || !runner.isFriend
          ? null
          : () => unawaited(_sendCheer(runner)),
    );
    if (mounted && blocked) {
      setState(() => _selectedId = null);
      widget.controller.hideBlockedRunner(runner.id);
      unawaited(widget.controller.refresh());
    }
    _scheduleMapReturn();
    return blocked;
  }

  CheerListener? _cheers;

  Future<void> _sendCheer(LiveRunner runner) async {
    Object? failure;
    try {
      await widget.cheerService!.send(runner.id);
      unawaited(HapticFeedback.lightImpact());
    } catch (error) {
      failure = error;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(cheerResultMessage(failure, runner.nickname))),
    );
  }

  /// 달리는 중에 친구 응원이 오면 진동과 함께 화면에 띄우고 음성 안내가 켜져 있으면 읽어 줍니다.
  void _heardCheer(String nickname) {
    if (!mounted) return;
    unawaited(HapticFeedback.mediumImpact());
    if (RunVoiceSettings.instance.enabled) {
      unawaited(
        widget.controller.runGuide?.output.speak('$nickname님이 응원을 보냈어요. 힘내세요!'),
      );
    }
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('👏 $nickname님이 응원을 보냈어요!')));
  }

  @override
  void initState() {
    super.initState();
    if (widget.cheerService case final service?) {
      _cheers = CheerListener(service: service, onCheer: _heardCheer)
        ..setRunning(widget.controller.runSession?.isRunning == true);
    }
    _hasRun = widget.controller.runSession != null;
    WidgetsBinding.instance.addObserver(this);
    widget.controller.addListener(_changed);
    widget.groupController?.addListener(_groupChanged);
    widget.wallet?.addListener(_groupChanged);
    CourseGuide.instance.addListener(_groupChanged);
    widget.conditionsController?.setActive(widget.isActive);
    widget.conditionsController?.setLocation(widget.controller.position);
    widget.notificationController?.setActive(widget.isActive);
    unawaited(widget.controller.runHistory.setActive(true));
    widget.controller.setMapVisible(widget.isActive);
    unawaited(widget.controller.start());
  }

  void _groupChanged() {
    if (!mounted) return;
    _updateAura();
    setState(() {});
  }

  /// 내가 오라 테두리를 착용했을 때만, 오라를 착용한 친구와의 실제 거리로 합체 여부를 정합니다.
  void _updateAura() {
    final state = widget.controller;
    final wallet = widget.wallet;
    final position = state.position;
    if (wallet?.equipped != FrameKind.aura ||
        position == null ||
        !position.isUsable) {
      _crew.reset();
      _aura = null;
      state.setCrewNearby(false);
      return;
    }
    final aura = _aura = _crew.update(
      self: AuraRunner(
        id: CrewAuraState.selfId,
        latitude: position.latitude,
        longitude: position.longitude,
        at: position.recordedAt,
        color: wallet!.wallet!.color,
        paceSecPerKm: state.runSession?.currentPace?.inSeconds,
      ),
      friends: [
        for (final runner in state.runners)
          // 나만 오라를 착용해도 친구와 합쳐집니다. 테두리가 없는 친구는 내 오라 색을 씁니다.
          if (runner.isFriend)
            AuraRunner(
              id: runner.id,
              latitude: runner.latitude,
              longitude: runner.longitude,
              at: runner.updatedAt,
              color: runner.frameColor ?? wallet.wallet!.color,
              paceSecPerKm: runner.paceSecPerKm,
            ),
      ],
    );
    final nearest = aura.nearestMeters;
    state.setCrewNearby(
      nearest != null && nearest < CrewAuraTracker.beamMeters,
    );
    if (aura.joinedSelf) unawaited(HapticFeedback.mediumImpact());
  }

  void _changed() {
    if (!mounted) return;
    _cheers?.setRunning(widget.controller.runSession?.isRunning == true);
    final hasRun = widget.controller.runSession != null;
    if (hasRun != _hasRun) {
      _hasRun = hasRun;
      _following = true;
      _mapReturnTimer?.cancel();
      _pendingZoom = _recommendedZoom;
      _animateZoom = hasRun;
    }
    final position = widget.controller.position;
    widget.conditionsController?.setLocation(position);
    if (_following && _mapReady && position != null) {
      _map.move(
        LatLng(position.latitude, position.longitude),
        _pendingZoom ?? _map.camera.zoom,
        animate: _animateZoom,
      );
      _pendingZoom = null;
      _animateZoom = false;
    }
    _updateAura();
    setState(() {});
  }

  void _previewCrewCourse(SavedCourse course) {
    CourseGuide.instance.select(course);
    final start = course.segments.firstOrNull?.firstOrNull;
    if (start != null && _mapReady) {
      _following = false;
      _scheduleMapReturn();
      _map.move(start, _overviewZoom, animate: true);
    }
    final scroller = _mapScrollController;
    if (scroller.hasClients) {
      unawaited(
        scroller.animateTo(
          0,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        ),
      );
    }
  }

  Future<void> _openMeetupGroup() async {
    final groups = widget.groupController;
    final service = widget.friendService;
    if (groups == null || service == null) return;
    final friends = FriendController(service);
    try {
      await Future.wait([groups.refresh(), friends.refresh()]);
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) =>
              GroupRunningScreen(controller: groups, friends: friends),
        ),
      );
    } finally {
      friends.dispose();
    }
  }

  Future<void> _finishRun() async {
    if (_endingRun) return;
    setState(() => _endingRun = true);
    try {
      final shortRun =
          (widget.controller.runSession?.distanceMeters ?? 0) <
          RunSummary.minimumRecordDistanceMeters;
      final confirmed = widget.controller.runSession?.isFinished == true
          ? true
          : await showDialog<bool>(
              context: context,
              builder: (dialogContext) => AlertDialog(
                scrollable: true,
                actionsOverflowAlignment: OverflowBarAlignment.end,
                actionsOverflowButtonSpacing: 8,
                title: const Text('러닝을 종료할까요?'),
                content: shortRun ? const Text('300m 미만 러닝은 저장되지 않습니다.') : null,
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext),
                    child: const Text('취소'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(dialogContext, true),
                    child: const Text('종료'),
                  ),
                ],
              ),
            );
      if (confirmed != true || !mounted) return;
      final training = widget.controller.guidedTraining;
      final summary = await widget.controller.finishRun(
        temperatureAtEnd: (endedAt) => widget.conditionsController
            ?.temperatureAt(widget.controller.position, endedAt),
      );
      if (!mounted || summary == null) return;
      if (!summary.canSaveRecord) return;
      final history = widget.controller.runHistory;
      RunRecord currentRecord() =>
          history.visibleRecords
              .where((record) => record.clientRunId == summary.clientRunId)
              .firstOrNull ??
          RunRecord.pending(summary);
      final record = currentRecord();
      // 러닝 보상으로 레벨이 오르면 레벨 보상 코인이 늘어나므로 다시 불러옵니다.
      if (widget.wallet case final wallet?) unawaited(wallet.refresh());
      final service = history.service;
      final client = service is SupabaseRunRecordService
          ? service.client
          : null;
      final action = await Navigator.of(context).push<RunCompletionAction>(
        MaterialPageRoute(
          builder: (_) => RunCompletionScreen(
            record: record,
            route: ShareRoute.shape(summary.route),
            isCurrentOwner: () => service.isCurrentOwner,
            ownerChanges: client?.auth.onAuthStateChange,
            details: [
              if (training != null)
                Text(
                  record.pendingSync
                      ? '서버에 저장되면 오늘의 훈련 회차에 연결됩니다.'
                      : '나의 훈련 계획에서 연결된 기록을 확인할 수 있어요.',
                ),
              if (widget.personalRecordsService case final records?
                  when !record.pendingSync)
                NewRecordBanner(service: records, runId: record.id),
              if (widget.progressService case final progress?)
                RunRewardSection(
                  service: progress,
                  runId: record.id,
                  pendingSync: record.pendingSync,
                  outfit: characterOutfit(
                    wornCharacterItems(widget.wallet?.wallet).values,
                  ),
                ),
              // 내 캐릭터가 깡충 뛰며 완주를 축하합니다.
              RunnerCelebration.forWallet(widget.wallet),
              if (widget.controller.sharingPreferenceService != null)
                ListenableBuilder(
                  listenable: widget.controller,
                  builder: (context, _) => Text(
                    widget.controller.changingSharing
                        ? '위치 공유 종료를 확인하는 중입니다.'
                        : widget.controller.sharingError ?? '러닝 위치 공유가 꺼져 있어요.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
            ],
          ),
        ),
      );
      if (!mounted || !history.service.isCurrentOwner) return;
      // 최고 기록·레벨 업을 본 뒤 완료 화면을 닫으면 가끔 평가를 부탁합니다.
      if (action == null) {
        unawaited(
          ReviewPrompt.instance.askIfHappy(
            completedRuns: history.visibleRecords.length,
          ),
        );
      }
      if (action == RunCompletionAction.hide) {
        try {
          await history.setHidden(currentRecord(), true);
        } catch (error) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(RunHistoryController.message(error))),
            );
          }
        }
      } else if (action == RunCompletionAction.history) {
        _openHistory();
      } else if (action == RunCompletionAction.share) {
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => RunShareScreen(
              templateStore: ShareTemplateStore(service.ownerId),
              record: currentRecord(),
              wallet: widget.wallet,
              hideMeters: LocationPrivacy.instance.radiusMeters,
              isCurrentOwner: () => service.isCurrentOwner,
              loadRoute: () async => summary.route,
              ownerChanges: client?.auth.onAuthStateChange,
              loadHighlights: client == null
                  ? null
                  : () => loadShareHighlights(client, currentRecord()),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _endingRun = false);
    }
  }

  void _openHistory() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RunHistoryScreen(
          controller: widget.controller.runHistory,
          wallet: widget.wallet,
        ),
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.inactive) {
      _foreground = state == AppLifecycleState.resumed;
    }
    if (!_foreground) _touchPointers.clear();
    _scheduleMapReturn();
    widget.controller.setMapVisible(widget.isActive);
    widget.conditionsController?.setActive(_foreground && widget.isActive);
    widget.notificationController?.setActive(_foreground && widget.isActive);
    // 권한 대화상자의 일시적인 inactive 상태에서는 공유를 중단하지 않습니다.
    if (state == AppLifecycleState.resumed) {
      unawaited(widget.controller.runHistory.setActive(true));
      unawaited(widget.controller.setActive(true));
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      if (state == AppLifecycleState.detached) widget.controller.pauseRun();
      unawaited(widget.controller.runHistory.setActive(false));
      unawaited(widget.controller.setActive(false));
    }
  }

  @override
  void didUpdateWidget(covariant HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.groupController != widget.groupController) {
      oldWidget.groupController?.removeListener(_groupChanged);
      widget.groupController?.addListener(_groupChanged);
    }
    if (oldWidget.wallet != widget.wallet) {
      oldWidget.wallet?.removeListener(_groupChanged);
      widget.wallet?.addListener(_groupChanged);
    }
    if (oldWidget.conditionsController != widget.conditionsController) {
      oldWidget.conditionsController?.setActive(false);
      widget.conditionsController?.setLocation(widget.controller.position);
    }
    if (oldWidget.notificationController != widget.notificationController) {
      oldWidget.notificationController?.setActive(false);
    }
    if (oldWidget.isActive != widget.isActive) {
      if (!widget.isActive) _touchPointers.clear();
      _scheduleMapReturn();
    }
    widget.controller.setMapVisible(widget.isActive);
    widget.conditionsController?.setActive(_foreground && widget.isActive);
    widget.notificationController?.setActive(_foreground && widget.isActive);
  }

  @override
  void dispose() {
    _mapScrollController.dispose();
    _cheers?.dispose();
    _mapReturnTimer?.cancel();
    widget.conditionsController?.setActive(false);
    widget.notificationController?.setActive(false);
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_changed);
    widget.controller.setMapVisible(false);
    widget.groupController?.removeListener(_groupChanged);
    widget.wallet?.removeListener(_groupChanged);
    CourseGuide.instance.removeListener(_groupChanged);
    _map.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.controller;
    final position = state.position;
    final selected = state.runners
        .where((runner) => runner.id == _selectedId)
        .firstOrNull;
    final groups = widget.groupController;
    final notifications = widget.notificationController;
    final ownerId = state.runHistory.service.ownerId;
    final visible = [...state.runners];
    if (state.sharing &&
        position != null &&
        position.isUsable &&
        groups?.service.isCurrentOwner == true) {
      visible.removeWhere((runner) => runner.id == ownerId);
      visible.add(
        LiveRunner(
          id: ownerId,
          nickname: '나',
          latitude: position.latitude,
          longitude: position.longitude,
          distanceMeters: state.runSession?.distanceMeters ?? 0,
          updatedAt: position.recordedAt,
        ),
      );
    }
    // 오라가 이어진 친구는 무리 표식으로 묶지 않고 각자 자리에 보여줍니다.
    // 함께 달리는 참여자가 300m 안에 모이면 한 덩어리(숫자가 적힌 동그라미 하나)로 묶습니다.
    final clusters = clusterRunners(
      visible,
      groups?.service.isCurrentOwner == true ? groups!.groups : [],
    );
    final ownClustered = clusters.any(
      (cluster) =>
          cluster.members.length > 1 &&
          cluster.members.any((member) => member.id == ownerId),
    );
    // 덩어리로 묶인 참여자는 오라도 덩어리로 그리므로, 친구 오라 합체에서는 뺍니다.
    final grouped = {
      for (final cluster in clusters)
        if (cluster.members.length > 1)
          for (final member in cluster.members) member.id,
    };
    final aura = _aura == null || _aura!.isSolo || ownClustered
        ? null
        : _aura!.without(grouped);
    final auraNodes = {
      for (final node in aura?.nodes ?? const []) node.id: node,
    };
    // 무리 오라 색은 함께 달리기를 신청한 사람(방장)의 테두리 색입니다.
    RunMapFrame? hostFrame(RunnerCluster cluster) {
      final host = cluster.hostId;
      final color = host == ownerId
          ? widget.wallet?.wallet?.color
          : state.runners
                .where((runner) => runner.id == host)
                .firstOrNull
                ?.frameColor;
      return RunMapFrame(aura: true, color: color ?? defaultCrewColor);
    }

    // 경로 색 아이템을 착용했으면 지나온 길을 그 색으로 칠합니다.
    final route = skinRoute(
      state.runSession?.routeSegments
              .map(
                (s) => s.map((p) => LatLng(p.latitude, p.longitude)).toList(),
              )
              .toList() ??
          const <List<LatLng>>[],
      widget.wallet?.equippedIn(CosmeticSlot.route),
    );
    Widget buildBody(double height) => Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        _touchPointers.add(event.pointer);
        _mapReturnTimer?.cancel();
      },
      onPointerUp: (event) => _touchEnded(event.pointer),
      onPointerCancel: (event) => _touchEnded(event.pointer),
      onPointerSignal: (_) => _scheduleMapReturn(),
      child: Column(
        children: [
          if (notifications != null)
            GroupInviteBanner(
              controller: notifications,
              onOpenPost: widget.onOpenPost ?? (_) {},
            ),
          Expanded(
            child: Stack(
              children: [
                RunMap(
                  controller: _map,
                  bridgeFactory: widget.mapBridgeFactory,
                  guide: CourseGuide.instance.selected?.segments ?? const [],
                  position: position == null || ownClustered
                      ? null
                      : LatLng(position.latitude, position.longitude),
                  positionFrame: switch (widget.wallet) {
                    final wallet? when wallet.equipped != null => RunMapFrame(
                      aura: wallet.equipped == FrameKind.aura,
                      color: wallet.wallet!.color,
                    ),
                    _ => null,
                  },
                  aura: aura?.toJson(),
                  segments: route.segments,
                  segmentColors: route.colors,
                  markers: clusters
                      .where(
                        (cluster) =>
                            cluster.members.length > 1 ||
                            cluster.members.single.id != ownerId,
                      )
                      .map(
                        (cluster) => RunMapMarker(
                          id: cluster.id,
                          // 오라가 이어진 친구는 보정한 위치에 그려 오라와 어긋나지 않게 합니다.
                          point: switch (auraNodes[cluster.id]) {
                            final node? => LatLng(
                              node.latitude,
                              node.longitude,
                            ),
                            null => cluster.point,
                          },
                          frame: switch (cluster.members) {
                            [LiveRunner(:final frame?, :final frameColor?)] =>
                              RunMapFrame(
                                aura: frame == 'aura',
                                color: frameColor,
                              ),
                            [_] => null,
                            _ => hostFrame(cluster),
                          },
                          nickname: cluster.members.length > 1
                              ? '함께 달리기 ${cluster.members.length}명'
                              : cluster.members.single.nickname,
                          memberCount: cluster.members.length,
                          selected: cluster.members.any(
                            (member) => member.id == _selectedId,
                          ),
                        ),
                      )
                      .toList(),
                  onReady: () {
                    _mapReady = true;
                    _pendingZoom = _recommendedZoom;
                    _changed();
                  },
                  onGesture: () {
                    if (_following) setState(() => _following = false);
                    _scheduleMapReturn();
                  },
                  onTap: () {
                    setState(() => _selectedId = null);
                    _scheduleMapReturn();
                  },
                  onMarkerTap: (id) async {
                    final cluster = clusters
                        .where((item) => item.id == id)
                        .firstOrNull;
                    if (cluster == null) return;
                    if (cluster.members.length == 1) {
                      setState(() => _selectedId = id);
                      await _openRunner(cluster.members.single);
                      return;
                    }
                    final member = await showModalBottomSheet<LiveRunner>(
                      context: context,
                      builder: (context) => SafeArea(
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const ListTile(title: Text('함께 달리는 참여자')),
                              for (final member in cluster.members)
                                ListTile(
                                  leading: const Icon(Icons.directions_run),
                                  title: Text(member.nickname),
                                  subtitle: Text(
                                    '${_distance(member.distanceMeters)} 거리',
                                  ),
                                  onTap: () => Navigator.pop(context, member),
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                    if (!mounted ||
                        member == null ||
                        !state.runHistory.service.isCurrentOwner) {
                      return;
                    }
                    // 선택하는 동안 공유가 중단된 참여자의 이전 위치는 사용하지 않습니다.
                    final current = state.runners
                        .where((runner) => runner.id == member.id)
                        .firstOrNull;
                    final target = member.id == ownerId ? state.position : null;
                    if (current == null && target == null) return;
                    setState(() {
                      _selectedId = current?.id;
                      _following = member.id == ownerId;
                    });
                    if (await _openRunner(member) || !mounted) return;
                    _map.move(
                      current == null
                          ? LatLng(target!.latitude, target.longitude)
                          : LatLng(current.latitude, current.longitude),
                      _runningZoom,
                    );
                  },
                ),
                if (state.locating || state.locationFailure != null)
                  Positioned(
                    left: 12,
                    // 확성기 버튼을 가리지 않도록 오른쪽을 비웁니다.
                    right: notifications == null ? 12 : 64,
                    top: 12,
                    child: Material(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            if (state.locating) ...[
                              const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                              const SizedBox(width: 10),
                            ],
                            Expanded(
                              child: Text(
                                state.locating
                                    ? '현재 위치 확인 중'
                                    : state.locationFailure!.message,
                              ),
                            ),
                            if (!state.locating)
                              // 권한을 아주 거절했거나 위치 서비스가 꺼졌으면 설정을 열고,
                              // 설정에서 돌아오면 위치를 다시 확인합니다. 그 밖에는 다시 시도합니다.
                              switch (state.locationFailure?.problem) {
                                final problem?
                                    when problem == LocationProblem.disabled ||
                                        problem ==
                                            LocationProblem.deniedForever =>
                                  TextButton.icon(
                                    onPressed: () => unawaited(
                                      state.locationService.openSettings(
                                        problem,
                                      ),
                                    ),
                                    icon: const Icon(
                                      Icons.settings_outlined,
                                      size: 18,
                                    ),
                                    label: const Text('설정 열기'),
                                  ),
                                _ => TextButton.icon(
                                  onPressed: () => unawaited(state.start()),
                                  icon: const Icon(Icons.refresh, size: 18),
                                  label: const Text('다시 시도'),
                                ),
                              },
                          ],
                        ),
                      ),
                    ),
                  ),
                if (notifications != null)
                  Positioned(
                    right: 12,
                    top: 12,
                    child: NotificationBell(
                      controller: notifications,
                      onOpenPost: (postId) => widget.onOpenPost?.call(postId),
                    ),
                  ),
                Positioned(
                  right: 12,
                  bottom: 46,
                  child: IconButton.filled(
                    tooltip: '내 위치로 이동',
                    onPressed: () {
                      _returnToPosition();
                      if (position == null) unawaited(state.start());
                    },
                    style: IconButton.styleFrom(
                      backgroundColor: AppColors.surface,
                      foregroundColor: _following
                          ? AppColors.blue
                          : AppColors.ink,
                    ),
                    icon: const Icon(Icons.my_location),
                  ),
                ),
                if (selected != null)
                  Positioned(
                    left: 12,
                    right: 68,
                    bottom: 46,
                    child: Material(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(8),
                      child: ListTile(
                        leading: const Icon(
                          Icons.directions_run,
                          color: Color(0xFF16836F),
                        ),
                        title: Text(
                          selected.nickname,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${_distance(selected.distanceMeters)} 거리',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (widget.blockService case final service?)
                              BlockButton(
                                service: service,
                                userId: selected.id,
                                nickname: selected.nickname,
                                onChanged: () {
                                  setState(() => _selectedId = null);
                                  state.hideBlockedRunner(selected.id);
                                  unawaited(state.refresh());
                                },
                              ),
                            IconButton(
                              tooltip: '닫기',
                              icon: const Icon(Icons.close),
                              onPressed: () =>
                                  setState(() => _selectedId = null),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          // 넓은 화면에서는 지도는 끝까지 보여주고 아래 정보와 버튼만 읽기 좋은 폭으로 둡니다.
          // 위쪽 손잡이를 끌어 판을 내리면 지도가 커집니다(네이버 지도처럼 작게·반·크게).
          Builder(
            builder: (context) {
              final full = height * (state.runSession == null ? 0.62 : 0.8);
              final stops = [height * 0.12, height * 0.36, full];
              final sheet = (_sheetHeight ?? full).clamp(stops.first, full);
              final compact = sheet < height * 0.2;
              final atFull = sheet >= full - 1;
              void toggle() => setState(
                () => _sheetHeight = compact ? stops[1] : stops.first,
              );
              void dragBy(double dy) => setState(() {
                _sheetDragging = true;
                _sheetHeight = ((_sheetHeight ?? sheet) - dy).clamp(
                  stops.first,
                  full,
                );
              });
              // 판 어디를 잡고 끌어도 높이가 바뀝니다. 끝까지 펼쳤을 때는 내용이 먼저 스크롤되고,
              // 내용 맨 위에서 더 당기면 판이 내려갑니다.
              return GestureDetector(
                key: const ValueKey('home-sheet'),
                behavior: HitTestBehavior.translucent,
                // 내용이 짧으면 실제 보이는 높이에서 시작해야 손가락을 바로 따라옵니다.
                onVerticalDragStart: (_) => setState(() {
                  _sheetDragging = true;
                  _sheetHeight = compact
                      ? stops.first
                      : _sheetKey.currentContext?.size?.height ?? sheet;
                }),
                onVerticalDragUpdate: (details) => dragBy(details.delta.dy),
                onVerticalDragEnd: (details) =>
                    _snapSheet(details.primaryVelocity ?? 0, stops),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Semantics(
                      button: true,
                      label: compact ? '아래 판 펼치기' : '지도 크게 보기',
                      child: GestureDetector(
                        key: const ValueKey('home-sheet-handle'),
                        behavior: HitTestBehavior.opaque,
                        onTap: toggle,
                        child: Container(
                          width: double.infinity,
                          height: 24,
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(18),
                            ),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x14000000),
                                blurRadius: 8,
                                offset: Offset(0, -2),
                              ),
                            ],
                          ),
                          alignment: Alignment.center,
                          child: Container(
                            width: 40,
                            height: 5,
                            decoration: BoxDecoration(
                              color: AppColors.line,
                              borderRadius: BorderRadius.circular(9),
                            ),
                          ),
                        ),
                      ),
                    ),
                    AnimatedContainer(
                      key: _sheetKey,
                      duration: _sheetDragging
                          ? Duration.zero
                          : const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      constraints: BoxConstraints(
                        maxHeight: compact ? full : sheet,
                      ),
                      child: compact
                          // 가장 작을 때도 러닝 시작·기록 판은 늘 보입니다.
                          // (ReadableWidth가 높이를 꽉 채우지 않도록 스크롤 없는 스크롤 뷰에 둡니다.)
                          ? SingleChildScrollView(
                              physics: const NeverScrollableScrollPhysics(),
                              child: Material(
                                color: AppColors.surface,
                                child: ReadableWidth(
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      16,
                                      0,
                                      16,
                                      8,
                                    ),
                                    child: RunControls(
                                      key: _runControlsKey,
                                      controller: state,
                                      busy: _endingRun,
                                      onFinish: _finishRun,
                                      active: widget.isActive,
                                      trainingClient:
                                          switch (state.runHistory.service) {
                                            SupabaseRunRecordService(
                                              :final client,
                                            ) =>
                                              client,
                                            _ => null,
                                          },
                                    ),
                                  ),
                                ),
                              ),
                            )
                          : NotificationListener<ScrollNotification>(
                              onNotification: (notification) {
                                // 내용 맨 위에서 아래로 더 당기면(넘친 만큼) 판을 내립니다.
                                if (notification is OverscrollNotification &&
                                    notification.dragDetails != null &&
                                    notification.overscroll < 0) {
                                  _sheetPulledFromContent = true;
                                  dragBy(-notification.overscroll);
                                } else if (notification
                                        is ScrollEndNotification &&
                                    _sheetPulledFromContent) {
                                  _sheetPulledFromContent = false;
                                  _snapSheet(
                                    notification.dragDetails?.primaryVelocity ??
                                        0,
                                    stops,
                                  );
                                }
                                return false;
                              },
                              child: SingleChildScrollView(
                                controller: _mapScrollController,
                                // 덜 펼쳤을 때는 내용 대신 판이 끌리도록 스크롤을 막습니다.
                                physics: atFull || _sheetPulledFromContent
                                    ? const ClampingScrollPhysics()
                                    : const NeverScrollableScrollPhysics(),
                                child: Column(
                                  key: _sheetContentKey,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (widget.conditionsController != null)
                                      ColoredBox(
                                        color: AppColors.surface,
                                        child: ReadableWidth(
                                          child: ConditionsPanel(
                                            controller:
                                                widget.conditionsController!,
                                          ),
                                        ),
                                      ),
                                    Material(
                                      color: AppColors.surface,
                                      child: ReadableWidth(
                                        child: Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                            16,
                                            6,
                                            16,
                                            8,
                                          ),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                children: [
                                                  Expanded(
                                                    child: Column(
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .start,
                                                      children: [
                                                        const Text(
                                                          '주변 러너',
                                                          style: TextStyle(
                                                            fontSize: 16,
                                                            fontWeight:
                                                                FontWeight.w800,
                                                          ),
                                                        ),
                                                        Text(
                                                          state.canViewNearby &&
                                                                  state
                                                                      .nearbyLoaded
                                                              ? '${state.runners.length}명 · 내 위치 ${state.sharing ? '공유 중' : '비공개'}'
                                                              : '내 위치 ${state.sharing ? '공유 중' : '비공개'}',
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                  if (state.changingSharing)
                                                    const SizedBox(
                                                      width: 20,
                                                      height: 20,
                                                      child:
                                                          CircularProgressIndicator(
                                                            strokeWidth: 2,
                                                          ),
                                                    ),
                                                ],
                                              ),
                                              if (state.canViewNearby &&
                                                  !state.nearbyLoaded &&
                                                  state.nearbyError == null)
                                                const Text('주변 러너 확인 중'),
                                              if (state.nearbyError != null)
                                                Text(
                                                  state.nearbyError!,
                                                  style: const TextStyle(
                                                    color: Colors.red,
                                                  ),
                                                ),
                                              if (state.sharingError != null)
                                                Text(
                                                  state.sharingError!,
                                                  style: const TextStyle(
                                                    color: Colors.red,
                                                  ),
                                                ),
                                              if (groups?.error
                                                  case final error?)
                                                Text(
                                                  error,
                                                  style: const TextStyle(
                                                    color: Colors.red,
                                                  ),
                                                ),
                                              if (state.recoveredRun)
                                                Text(
                                                  state
                                                              .runSession
                                                              ?.isFinished ==
                                                          true
                                                      ? '종료한 러닝을 복구했습니다. 저장을 다시 시도해 주세요.'
                                                      : '이전 러닝을 일시 정지 상태로 복구했습니다. 앱이 종료된 동안의 거리와 시간은 포함하지 않습니다.',
                                                ),
                                              if (state.runHistory.service
                                                  case SupabaseRunRecordService(
                                                    :final client,
                                                  )
                                                  when state.runSession ==
                                                      null) ...[
                                                const SizedBox(height: 10),
                                                Material(
                                                  color: AppColors.bg,
                                                  shape: RoundedRectangleBorder(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          12,
                                                        ),
                                                    side: BorderSide(
                                                      color: AppColors.line,
                                                    ),
                                                  ),
                                                  clipBehavior: Clip.antiAlias,
                                                  child: Column(
                                                    children: [
                                                      CourseGuideButton(
                                                        service:
                                                            SupabaseCourseService(
                                                              client,
                                                            ),
                                                      ),
                                                      Divider(
                                                        height: 1,
                                                        thickness: 1,
                                                        indent: 12,
                                                        endIndent: 12,
                                                        color: AppColors.line,
                                                      ),
                                                      RunVisibilityButton(
                                                        controller: state,
                                                        client: client,
                                                        active: widget.isActive,
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ],
                                              RunControls(
                                                key: _runControlsKey,
                                                controller: state,
                                                busy: _endingRun,
                                                onFinish: _finishRun,
                                                active: widget.isActive,
                                                trainingClient: switch (state
                                                    .runHistory
                                                    .service) {
                                                  SupabaseRunRecordService(
                                                    :final client,
                                                  ) =>
                                                    client,
                                                  _ => null,
                                                },
                                              ),
                                              if (state.runHistory.service
                                                  case SupabaseRunRecordService(
                                                    :final client,
                                                  )
                                                  when state.runSession ==
                                                          null &&
                                                      widget.isActive)
                                                // 러닝 시작 버튼 아래는 접고 펼 수 있습니다(상태는 기기에 저장).
                                                ListenableBuilder(
                                                  listenable:
                                                      ProfileSections.instance,
                                                  builder: (context, _) => Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .stretch,
                                                    children: [
                                                      Row(
                                                        children: [
                                                          const SizedBox(
                                                            width: 4,
                                                          ),
                                                          Expanded(
                                                            child: Text(
                                                              '동네 탐색',
                                                              style:
                                                                  Theme.of(
                                                                        context,
                                                                      )
                                                                      .textTheme
                                                                      .titleSmall,
                                                            ),
                                                          ),
                                                          const SectionToggle(
                                                            section:
                                                                ProfileSection
                                                                    .homeExplore,
                                                            label: '동네 탐색',
                                                          ),
                                                        ],
                                                      ),
                                                      Collapsible(
                                                        open: ProfileSections
                                                            .instance
                                                            .isOpen(
                                                              ProfileSection
                                                                  .homeExplore,
                                                            ),
                                                        child: NeighborhoodDiscovery(
                                                          key: ValueKey(
                                                            client
                                                                .auth
                                                                .currentUser
                                                                ?.id,
                                                          ),
                                                          client: client,
                                                          crews: widget
                                                              .crewController,
                                                          onSelectCourse:
                                                              _previewCrewCourse,
                                                          onOpenGroup:
                                                              _openMeetupGroup,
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
                                  ],
                                ),
                              ),
                            ),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) => buildBody(constraints.maxHeight),
    );
  }

  String _distance(double meters) => meters < 1000
      ? '${meters.round()} m'
      : '${(meters / 1000).toStringAsFixed(meters % 1000 == 0 ? 0 : 1)} km';
}
