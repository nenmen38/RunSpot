import 'package:uuid/uuid.dart';

import '../training/guided_training.dart';
import 'run_guide/run_guide.dart';

import 'dart:async';

import '../diagnostics/error_reporter.dart';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../run_history/run_history_controller.dart';
import '../run_history/models/run_temperature.dart';
import '../profile/data/run_sharing_preference_service.dart';

import 'data/live_runner_service.dart';
import 'data/location_service.dart';
import 'data/location_tracker.dart';
import 'data/run_checkpoint_store.dart';
import 'models/live_runner.dart';
import 'models/run_session.dart';

class LiveMapController extends ChangeNotifier {
  LiveMapController({
    required this.locationService,
    required this.runnerService,
    required this.runHistory,
    this.sharingPreferenceService,
    this.checkpointStore,
    this.runGuide,
    this.autoPauseEnabled,
    this.hideRadiusMeters,
  });

  /// 러닝 시작 지점에서 이 거리(m) 안에서는 내 위치를 다른 사람에게 보내지 않습니다(집·직장 보호).
  /// 없거나 0이면 항상 보냅니다.
  final int Function()? hideRadiusMeters;

  /// 10초 이상 멈추면 자동 일시정지할지 매번 확인합니다. 없으면 자동 일시정지를 쓰지 않습니다.
  final bool Function()? autoPauseEnabled;

  /// 러닝 중 알림 내용과 1km 음성 안내를 맡습니다. 없으면 안내하지 않습니다.
  final RunGuide? runGuide;
  GuidedTraining? guidedTraining;

  final LocationService locationService;
  final LiveRunnerService runnerService;
  final RunHistoryController runHistory;
  final RunCheckpointStore? checkpointStore;
  Future<void>? _restoring;
  bool _recoveryLoaded = false;
  bool recoveredRun = false;
  Timer? _checkpointTimer;
  Future<void> _checkpointWrites = Future.value();
  RunSummary? _persistedFinish;

  Future<void> restoreRun() =>
      _restoring ??= _restoreRun().whenComplete(() => _restoring = null);

  Future<void> _restoreRun() async {
    if (_recoveryLoaded || checkpointStore == null) {
      _recoveryLoaded = true;
      return;
    }
    if (!runHistory.service.isCurrentOwner) return;
    try {
      final checkpoint = await checkpointStore!.load();
      if (_disposed || !runHistory.service.isCurrentOwner) return;
      if (checkpoint?.discarded == true) {
        await checkpointStore!.clear();
      } else if (checkpoint != null && runSession == null) {
        runSession = RunSession.restore(
          checkpoint.summary,
          finished: checkpoint.finished,
          autoPauseEnabled: autoPauseEnabled,
        );
        guidedTraining = checkpoint.training;
        recoveredRun = true;
      }
      _recoveryLoaded = true;
      runError = null;
    } catch (_) {
      runError = '진행 중 러닝을 복구하지 못했습니다. 다시 시도해 주세요.';
    }
    _notify();
  }

  String? _lastCheckpointKey;

  /// 5초마다 부르지만, 멈춰 있거나 일시정지 중이라 바뀐 게 없으면 기기에 다시 쓰지 않습니다
  /// (러닝이 길어질수록 커지는 경로 전체를 매번 쓰지 않아 배터리를 아낍니다).
  /// 위치가 안 들어와도 흐르는 시간은 30초마다 한 번씩 남겨 둡니다.
  Future<void> _saveCheckpointIfChanged() async {
    final session = runSession;
    if (session == null) return;
    final key = [
      session.distanceMeters.toStringAsFixed(1),
      session.routeSegments.fold<int>(
        0,
        (sum, segment) => sum + segment.length,
      ),
      session.isRunning,
      session.isAutoPaused,
      session.isFinished,
      session.duration.inSeconds ~/ 30,
    ].join('|');
    if (key == _lastCheckpointKey) return;
    _lastCheckpointKey = key;
    await _saveCheckpoint();
  }

  Future<void> _saveCheckpoint({
    bool finishing = false,
    bool discarded = false,
  }) async {
    final session = runSession;
    if (checkpointStore == null ||
        session == null ||
        _disposed ||
        (savingRun && !finishing) ||
        !runHistory.service.isCurrentOwner) {
      return;
    }
    try {
      final checkpoint = RunCheckpoint(
        session.checkpoint(),
        finished: session.isFinished,
        discarded: discarded,
        training: guidedTraining,
      );
      final write = _checkpointWrites.then(
        (_) => checkpointStore!.save(checkpoint),
      );
      _checkpointWrites = write.catchError((Object _) {});
      await write;
    } catch (_, stack) {
      ErrorReporter.report('run_storage', stack);
      if (!_disposed && !savingRun) {
        runError = '진행 중 러닝을 기기에 보관하지 못했습니다. 저장 공간을 확인해 주세요.';
        _notify();
      }
    }
  }

  final RunSharingPreferenceService? sharingPreferenceService;
  bool shareWhileRunning = false;
  bool loadingSharingPreference = false;
  bool savingSharingPreference = false;
  String? sharingPreferenceError;
  bool _preferenceLoaded = false;
  bool? _unsavedPreference;
  int _preferenceGeneration = 0;

  bool get sharingPreferenceLoaded =>
      sharingPreferenceService == null || _preferenceLoaded;
  LocationFix? position;
  List<LiveRunner> runners = [];
  int _runnerRevision = 0;
  LocationFailure? locationFailure;
  String? sharingError;
  String? runError;
  RunSession? runSession;
  bool startingRun = false;
  bool groupPreparing = false;
  bool groupPrepared = false;

  Future<bool> prepareGroupRun() async {
    await restoreRun();
    if (_disposed ||
        !_active ||
        !_recoveryLoaded ||
        runSession != null ||
        startingRun ||
        groupPreparing) {
      return false;
    }
    groupPreparing = true;
    final generation = ++_activityGeneration;
    try {
      final fix = await locationService.current(requestPermission: true);
      if (_disposed ||
          !_active ||
          generation != _activityGeneration ||
          !fix.isUsable) {
        return false;
      }
      locationFailure = null;
      final ready = await _tracker.setMode(
        LocationTrackingMode.recording,
        waitForFix: true,
      );
      if (_disposed ||
          !_active ||
          generation != _activityGeneration ||
          ready?.isUsable != true ||
          runSession != null) {
        return false;
      }
      position = ready;
      groupPrepared = true;
      return true;
    } catch (_) {
      return false;
    } finally {
      groupPreparing = false;
      if (!groupPrepared) unawaited(_syncTracking());
      _notify();
    }
  }

  Future<void> cancelGroupPreparation() async {
    if (groupPrepared || groupPreparing) _activityGeneration++;
    groupPreparing = false;
    groupPrepared = false;
    if (!_disposed) await _syncTracking();
    _notify();
  }

  Future<String?> startPreparedGroupRun() async {
    final fix = position;
    if (_disposed ||
        !_active ||
        !groupPrepared ||
        runSession != null ||
        fix?.isUsable != true ||
        locationFailure != null ||
        !runHistory.service.isCurrentOwner) {
      return null;
    }
    groupPrepared = false;
    runSession = RunSession(fix!, autoPauseEnabled: autoPauseEnabled);
    final clientRunId = runSession!.clientRunId;
    _startTimers();
    await _saveCheckpoint();
    if (!_disposed &&
        runSession?.isFinished == false &&
        checkpointStore != null) {
      _checkpointTimer ??= Timer.periodic(
        const Duration(seconds: 5),
        (_) => unawaited(_saveCheckpointIfChanged()),
      );
    }
    _notify();
    if (shareWhileRunning) unawaited(_applySharingPreference());
    return clientRunId;
  }

  bool savingRun = false;
  bool locating = false;
  bool _mapVisible = true;
  bool _nearbySubscribed = false;
  int _nearbyGeneration = 0;
  Future<void> _nearbyWork = Future.value();
  String? nearbyError;
  bool nearbyLoaded = false;
  bool get canViewNearby =>
      !_disposed &&
      _active &&
      _mapVisible &&
      runHistory.service.isCurrentOwner &&
      position?.isUsable == true &&
      locationFailure == null;

  void setMapVisible(bool visible) {
    if (_disposed || _mapVisible == visible) return;
    _mapVisible = visible;
    unawaited(_syncNearby());
  }

  Future<void> _syncNearby() async {
    if (!canViewNearby) {
      final wasSubscribed = _nearbySubscribed;
      ++_nearbyGeneration;
      _nearbySubscribed = false;
      _refreshTimer?.cancel();
      runners = [];
      connected = false;
      nearbyLoaded = false;
      nearbyError = null;
      if (wasSubscribed) {
        final work = _nearbyWork.then((_) => runnerService.disconnect());
        _nearbyWork = work.catchError((Object _) {});
        await _nearbyWork;
      }
      _notify();
      return;
    }
    if (_nearbySubscribed) return;
    _nearbySubscribed = true;
    final generation = _nearbyGeneration;
    unawaited(refresh());
    final work = _nearbyWork.then((_) async {
      if (!canViewNearby || generation != _nearbyGeneration) return;
      await runnerService.connect(_scheduleRefresh, (value) {
        if (!canViewNearby || generation != _nearbyGeneration) return;
        connected = value;
        if (!value) {
          runners = [];
          nearbyLoaded = false;
        }
        _notify();
        if (value) _scheduleRefresh();
      });
    });
    _nearbyWork = work.catchError((Object _) {
      if (!_disposed && generation == _nearbyGeneration) {
        _nearbySubscribed = false;
        connected = false;
        _notify();
      }
    });
    await _nearbyWork;
  }

  bool sharing = false;
  bool changingSharing = false;
  bool connected = false;
  int radiusMeters = 1000;
  bool _disposed = false;
  bool _active = true;
  bool _refreshing = false;
  int _generation = 0;
  int _activityGeneration = 0;
  int? _runStartGeneration;
  DateTime? _lastPublished;
  Timer? _heartbeat;
  Timer? _refreshTimer;
  Timer? _runTimer;
  late final _tracker = LocationTracker(
    locationService,
    onFix: _acceptPosition,
    onFailure: (error) => unawaited(_locationLost(error)),
  );
  Future<void> _writes = Future.value();

  /// 러닝 중이면 화면이 꺼져 있거나 앱이 뒤로 가 있어도 공유할 수 있습니다
  /// (주머니에 넣고 달려도 친구 지도에 보이도록). 러닝 중이 아니면 화면이 켜져 있을 때만입니다.
  bool get canShareLocation =>
      !_disposed &&
      (_active || runSession?.isRunning == true) &&
      !startingRun &&
      !savingRun &&
      (sharingPreferenceService == null ||
          (sharingPreferenceLoaded &&
              shareWhileRunning &&
              sharingPreferenceService!.isCurrentOwner)) &&
      runSession?.isRunning == true &&
      locationFailure == null &&
      position?.isUsable == true;

  Future<void> loadSharingPreference() async {
    final service = sharingPreferenceService;
    if (_disposed ||
        service == null ||
        loadingSharingPreference ||
        savingSharingPreference) {
      return;
    }
    final generation = ++_preferenceGeneration;
    loadingSharingPreference = true;
    sharingPreferenceError = null;
    _notify();
    try {
      final enabled = await service.load().timeout(const Duration(seconds: 15));
      if (_disposed || generation != _preferenceGeneration) return;
      if (!service.isCurrentOwner) throw const AuthException('계정이 변경되었습니다.');
      shareWhileRunning = enabled;
      _preferenceLoaded = true;
    } catch (_) {
      if (_disposed || generation != _preferenceGeneration) return;
      shareWhileRunning = false;
      _preferenceLoaded = false;
      sharingPreferenceError = '위치 공유 설정을 불러오지 못했습니다. 공유는 꺼진 상태로 유지합니다.';
    } finally {
      if (!_disposed && generation == _preferenceGeneration) {
        loadingSharingPreference = false;
        _notify();
        unawaited(_applySharingPreference());
      }
    }
  }

  Future<void> setShareWhileRunning(bool enabled) async {
    if (_disposed ||
        loadingSharingPreference ||
        savingSharingPreference ||
        !sharingPreferenceLoaded) {
      return;
    }
    final generation = ++_preferenceGeneration;
    savingSharingPreference = true;
    sharingPreferenceError = null;
    _unsavedPreference = enabled;
    // 끄기는 저장 응답보다 먼저 적용하여 저장 실패 시에도 추가 전송을 막습니다.
    if (!enabled) {
      shareWhileRunning = false;
      if (sharing || changingSharing) unawaited(setSharing(false));
    }
    _notify();
    try {
      final service = sharingPreferenceService;
      if (service != null) {
        if (!service.isCurrentOwner) throw const AuthException('계정이 변경되었습니다.');
        await service.save(enabled).timeout(const Duration(seconds: 15));
        if (!service.isCurrentOwner) throw const AuthException('계정이 변경되었습니다.');
      }
      if (_disposed || generation != _preferenceGeneration) return;
      shareWhileRunning = enabled;
      _unsavedPreference = null;
    } catch (_) {
      if (_disposed || generation != _preferenceGeneration) return;
      shareWhileRunning = false;
      sharingPreferenceError = '위치 공유 설정을 저장하지 못했습니다. 공유는 꺼진 상태로 유지합니다.';
      if (sharing || changingSharing) unawaited(setSharing(false));
    } finally {
      if (!_disposed && generation == _preferenceGeneration) {
        savingSharingPreference = false;
        _notify();
        unawaited(_applySharingPreference());
      }
    }
  }

  Future<void> retrySharingPreference() => _unsavedPreference != null
      ? setShareWhileRunning(_unsavedPreference!)
      : loadSharingPreference();

  Future<void> _applySharingPreference() async {
    if (_disposed || loadingSharingPreference || savingSharingPreference) {
      return;
    }
    if (!shareWhileRunning) {
      if (sharing || changingSharing) await setSharing(false);
    } else if (canShareLocation && !sharing && !changingSharing) {
      await setSharing(true);
    }
  }

  LocationTrackingMode get _trackingMode {
    if (_disposed || locationFailure != null) {
      return LocationTrackingMode.stopped;
    }
    if (savingRun) {
      return _active ? LocationTrackingMode.map : LocationTrackingMode.stopped;
    }
    if (runSession?.isRunning == true ||
        ((_active && (groupPreparing || groupPrepared))) ||
        (startingRun &&
            _active &&
            _runStartGeneration == _activityGeneration)) {
      return LocationTrackingMode.recording;
    }
    return _active ? LocationTrackingMode.map : LocationTrackingMode.stopped;
  }

  Future<void> _syncTracking() async {
    try {
      await _tracker.setMode(_trackingMode);
    } catch (_) {
      if (_disposed) return;
      locationFailure = const LocationFailure(LocationProblem.unavailable);
      groupPrepared = false;
      runSession?.pause(reason: 1);
      unawaited(_saveCheckpoint());
      _runTimer?.cancel();
      position = null;
      unawaited(_syncNearby());
      if (sharing || changingSharing) unawaited(setSharing(false));
      _notify();
    }
  }

  void _startTimers() {
    _heartbeat?.cancel();
    _runTimer?.cancel();
    if (!_active || _disposed) return;
    _heartbeat = Timer.periodic(const Duration(seconds: 15), (_) => _tick());
    if (runSession?.isRunning == true) {
      _runTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        // 위치가 오지 않아도 멈춘 지 10초가 지나면 자동 일시정지합니다.
        final session = runSession;
        final wasAutoPaused = session?.isAutoPaused == true;
        session?.tick();
        if (session != null) runGuide?.updateTraining(session, guidedTraining);
        if (session != null && session.isAutoPaused != wasAutoPaused) {
          unawaited(_saveCheckpoint());
        }
        _notify();
      });
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> start() async {
    if (_disposed || locating || !_active) return;
    await restoreRun();
    if (_disposed || locating || !_active) return;
    if (!sharingPreferenceLoaded) unawaited(loadSharingPreference());
    locating = true;
    locationFailure = null;
    _notify();
    final generation = _activityGeneration;
    try {
      final fix = await locationService.current(requestPermission: true);
      if (_disposed || !_active || generation != _activityGeneration) return;
      _acceptPosition(fix);
      await _syncTracking();
      _startTimers();
    } on LocationFailure catch (error, stack) {
      if (error.problem == LocationProblem.unavailable) {
        ErrorReporter.report('run_tracking', stack);
      }
      if (!_disposed && generation == _activityGeneration) {
        locationFailure = error;
      }
    } catch (_) {
      if (!_disposed && generation == _activityGeneration) {
        locationFailure = const LocationFailure(LocationProblem.unavailable);
      }
    } finally {
      if (!_disposed) {
        locating = false;
        unawaited(_syncNearby());
        _notify();
        if (_active && generation != _activityGeneration && !startingRun) {
          unawaited(start());
        }
      }
    }
  }

  void _acceptPosition(LocationFix fix) {
    if (_disposed || (!_active && runSession?.isRunning != true)) return;
    final wasAutoPaused = runSession?.isAutoPaused == true;
    runSession?.accept(fix);
    if (wasAutoPaused && runSession?.isAutoPaused == false) {
      unawaited(_saveCheckpoint());
    }
    // 화면이 꺼져 있어도 위치가 들어올 때마다 알림과 음성 안내를 갱신합니다.
    if (runSession case final session?) {
      runGuide?.update(session, training: guidedTraining);
    }
    if (!fix.isUsable) {
      // 러닝 중 GPS가 한 번 튀었다고 공유를 끊으면 친구 지도에서 깜빡이며 사라집니다.
      // 직전 정확한 위치가 아직 1분 안이면 그 위치로 공유·조회를 이어 갑니다.
      if (runSession?.isRunning == true && position?.isUsable == true) return;
      // 부정확한 위치는 제외하되 측정 스트림은 유지합니다.
      position = null;
      if (sharing || changingSharing) unawaited(setSharing(false));
      if (_active) {
        unawaited(_syncNearby());
        _notify();
      }
      return;
    }
    position = fix;
    locationFailure = null;
    if (_active) {
      _notify();
      unawaited(_syncNearby());
      _scheduleRefresh();
    }
    // 러닝 중에는 화면이 꺼져 있어도 위치를 계속 보냅니다.
    if ((_active || runSession?.isRunning == true) &&
        sharing &&
        !changingSharing) {
      unawaited(_publish());
    } else {
      _resumeSharingIfWanted();
    }
  }

  Future<void> _tick() async {
    if (_disposed || !_active || locating) return;
    if (_tracker.isRecording) {
      // 측정 중에는 별도의 현재 위치 요청 실패가 정상 스트림을 중단하지 않게 합니다.
      await refresh();
      return;
    }
    final generation = _activityGeneration;
    try {
      final fix = await locationService.current();
      if (_disposed || !_active || generation != _activityGeneration) return;
      _acceptPosition(fix);
      await _syncNearby();
      await refresh();
    } on LocationFailure catch (error, stack) {
      if (error.problem == LocationProblem.unavailable) {
        ErrorReporter.report('run_tracking', stack);
      }
      if (_active && generation == _activityGeneration) {
        await _locationLost(error);
      }
    } catch (_) {
      if (_active && generation == _activityGeneration) {
        await _locationLost(const LocationFailure(LocationProblem.unavailable));
      }
    }
  }

  Future<void> _locationLost(LocationFailure error) async {
    if (_disposed) return;
    locationFailure = error;
    groupPrepared = false;
    runSession?.pause(reason: 1);
    unawaited(_saveCheckpoint());
    _runTimer?.cancel();
    _activityGeneration++;
    position = null;
    unawaited(_syncNearby());
    unawaited(_syncTracking());
    if (sharing || changingSharing) await setSharing(false);
    _notify();
  }

  Future<void> startRun({
    GuidedTraining? training,
    Future<void> Function(String)? reserveTraining,
  }) async {
    await restoreRun();
    if (!_recoveryLoaded || !runHistory.service.isCurrentOwner) return;
    if (_disposed ||
        !_active ||
        startingRun ||
        groupPreparing ||
        groupPrepared ||
        savingRun ||
        runSession?.isRunning == true ||
        runSession?.isFinished == true) {
      return;
    }
    if (training != null && (runSession != null || reserveTraining == null)) {
      return;
    }
    startingRun = true;
    if (!sharingPreferenceLoaded) unawaited(loadSharingPreference());
    final generation = _runStartGeneration = ++_activityGeneration;
    runError = null;
    _notify();
    try {
      final fix = await locationService.current(requestPermission: true);
      if (_disposed || !_active || generation != _activityGeneration) return;
      if (!fix.isUsable) {
        runError = '정확한 현재 위치를 확인한 뒤 러닝을 시작해 주세요.';
        return;
      }
      locationFailure = null;
      final ready = await _tracker.setMode(
        LocationTrackingMode.recording,
        waitForFix: true,
      );
      if (_disposed || !_active || generation != _activityGeneration) return;
      if (ready == null || locationFailure != null || !ready.isUsable) {
        runError = locationFailure?.message ?? '위치 측정을 시작하지 못했습니다.';
        return;
      }
      String? runId;
      if (training != null) {
        runId = const Uuid().v4();
        try {
          await reserveTraining!(runId);
        } catch (_) {
          if (!_disposed && generation == _activityGeneration) {
            runError = '오늘의 훈련을 시작하지 못했어요. 연결과 훈련 계획을 확인해 주세요.';
          }
          return;
        }
        if (_disposed || !_active || generation != _activityGeneration) return;
        if (locationFailure != null) {
          runError = locationFailure!.message;
          return;
        }
      }
      _acceptPosition(ready);
      if (runSession == null) {
        guidedTraining = training;
        runSession = RunSession(
          ready,
          autoPauseEnabled: autoPauseEnabled,
          clientRunId: runId,
        );
      } else {
        runSession!.resume(ready);
      }
      runGuide?.update(runSession!, training: guidedTraining);
      _startTimers();
      recoveredRun = false;
      await _saveCheckpoint();
      if (!_disposed &&
          runSession?.isFinished == false &&
          checkpointStore != null) {
        _checkpointTimer ??= Timer.periodic(
          const Duration(seconds: 5),
          (_) => unawaited(_saveCheckpointIfChanged()),
        );
      }
    } on LocationFailure catch (error, stack) {
      if (error.problem == LocationProblem.unavailable) {
        ErrorReporter.report('run_tracking', stack);
      }
      if (!_disposed && generation == _activityGeneration) {
        runError = error.message;
        locationFailure = error;
      }
    } catch (_) {
      if (!_disposed && generation == _activityGeneration) {
        runError = '러닝을 시작하지 못했습니다. 다시 시도해 주세요.';
        locationFailure = const LocationFailure(LocationProblem.unavailable);
      }
    } finally {
      if (!_disposed) {
        startingRun = false;
        await _syncTracking();
        _notify();
        if (shareWhileRunning) unawaited(_applySharingPreference());
      }
    }
  }

  void pauseRun() {
    if (runSession?.isRunning != true || savingRun) return;
    runSession!.pause();
    unawaited(_saveCheckpoint());
    _activityGeneration++;
    _runTimer?.cancel();
    if (sharing || changingSharing) unawaited(setSharing(false));
    unawaited(_syncTracking());
    _notify();
  }

  Future<RunSummary?> finishRun({
    RunTemperature? Function(DateTime)? temperatureAtEnd,
  }) async {
    final session = runSession;
    if (_disposed || session == null || savingRun) return null;
    savingRun = true;
    runError = null;
    _checkpointTimer?.cancel();
    _checkpointTimer = null;
    _activityGeneration++;
    _runTimer?.cancel();
    final trackingStopped = _syncTracking();
    var clearingCheckpoint = false;
    try {
      final RunSummary summary;
      try {
        summary = session.finish(temperatureAtEnd: temperatureAtEnd);
      } finally {
        // 복구본을 쓰기 전에 위치 전송을 멈추고 서버 위치 삭제를 요청합니다.
        if (sharing || changingSharing) unawaited(setSharing(false));
      }
      _notify();
      if (!identical(_persistedFinish, summary)) {
        await _saveCheckpoint(
          finishing: true,
          discarded: !summary.canSaveRecord,
        );
        if (summary.canSaveRecord) await runHistory.save(summary);
        _persistedFinish = summary;
      }
      if (checkpointStore != null) {
        clearingCheckpoint = true;
        final cleared = _checkpointWrites.then((_) => checkpointStore!.clear());
        _checkpointWrites = cleared.catchError((Object _) {});
        await cleared;
      }
      await trackingStopped;
      if (_disposed) return null;
      runSession = null;
      guidedTraining = null;
      _persistedFinish = null;
      recoveredRun = false;
      _checkpointTimer?.cancel();
      _checkpointTimer = null;
      return summary;
    } catch (error, stack) {
      ErrorReporter.report('run_tracking', stack);
      if (!_disposed) {
        runError = clearingCheckpoint
            ? '이전 러닝 복구본을 정리하지 못했습니다. 종료를 다시 시도해 주세요.'
            : session.isFinished
            ? RunHistoryController.message(error)
            : '러닝을 종료하지 못했습니다. 다시 시도해 주세요.';
      }
      return null;
    } finally {
      if (!_disposed) {
        savingRun = false;
        _notify();
      }
    }
  }

  // 쓰기와 삭제를 직렬화하여 공유를 끈 뒤 늦은 업로드가 되살아나지 않게 합니다.
  Future<void> _enqueue(Future<void> Function() action) {
    final next = _writes.then((_) => action());
    _writes = next.catchError((Object _) {});
    return next;
  }

  Future<void> setSharing(bool value) async {
    if (_disposed ||
        (value &&
            (changingSharing || (!_active && runSession?.isRunning != true)))) {
      return;
    }
    if (value && !canShareLocation) {
      sharingError = '러닝 중 정확한 현재 위치가 확인될 때만 공유할 수 있습니다.';
      _notify();
      return;
    }
    final generation = ++_generation;
    changingSharing = true;
    sharingError = null;
    sharing = false;
    _notify();
    try {
      if (!value) {
        await _enqueue(runnerService.stopSharing);
        return;
      }
      if (!canShareLocation || generation != _generation) return;
      final fix = position;
      if (fix == null || !fix.isUsable) {
        sharingError = '정확한 현재 위치를 확인한 뒤 공유할 수 있습니다.';
        return;
      }
      // 시작 지점(집) 근처라면 '시작 지점 근처' 표시를 붙여 보내고, 서버는 친구에게만 보여 줍니다.
      final nearStart = _insidePrivateZone(fix);
      await _enqueue(() async {
        if (canShareLocation && generation == _generation) {
          await runnerService.publish(
            fix,
            paceSecPerKm: _sharedPace,
            nearStart: nearStart,
          );
        }
      });
      if (!canShareLocation || generation != _generation) return;
      sharing = true;
      _sharingRetryAt = null;
      _lastNearStart = nearStart;
      _lastPublished = DateTime.now();
      await _syncNearby();
      await refresh();
    } catch (error, stack) {
      if (value) ErrorReporter.report('run_tracking', stack);
      // 서버가 거절했으면 위치가 들어올 때마다 다시 켜지 않도록 잠시 기다립니다.
      if (value) _sharingRetryAt = DateTime.now().add(_sharingRetryDelay);
      if (!_disposed && generation == _generation) {
        sharing = false;
        if (value) sharingError = _message(error);
        try {
          await _enqueue(runnerService.stopSharing);
        } catch (_, retryStack) {
          if (!value) {
            ErrorReporter.report('run_tracking', retryStack);
            if (!_disposed && generation == _generation) {
              // 서버에서는 갱신되지 않은 위치가 2분 뒤 조회 대상에서 제외됩니다.
              sharingError = '위치 공유 중단을 서버에서 확인하지 못했습니다.';
            }
          }
        }
      }
    } finally {
      if (!_disposed && generation == _generation) {
        changingSharing = false;
        _notify();
      }
    }
  }

  /// 마지막으로 보낸 위치가 시작 지점 근처였는지입니다. 바뀌면 보내는 주기를 기다리지 않습니다.
  bool? _lastNearStart;

  /// 공유 켜기가 실패한 뒤 자동으로 다시 시도할 수 있는 시각입니다.
  DateTime? _sharingRetryAt;
  static const _sharingRetryDelay = Duration(seconds: 30);

  /// 지금 위치가 러닝 시작 지점의 보호 반경 안인지입니다.
  bool _insidePrivateZone(LocationFix fix) {
    final radius = hideRadiusMeters?.call() ?? 0;
    final session = runSession;
    if (radius <= 0 || session == null) return false;
    final first = session.routeSegments
        .where((segment) => segment.isNotEmpty)
        .firstOrNull
        ?.first;
    if (first == null) return false;
    return const Distance()(
          LatLng(first.latitude, first.longitude),
          LatLng(fix.latitude, fix.longitude),
        ) <
        radius;
  }

  /// '러닝 중 위치 공유'를 켜 두었는데 잠깐의 GPS 끊김 등으로 공유가 꺼졌으면 다시 켭니다.
  void _resumeSharingIfWanted() {
    if (!shareWhileRunning || sharing || changingSharing || !canShareLocation) {
      return;
    }
    final retry = _sharingRetryAt;
    if (retry != null && DateTime.now().isBefore(retry)) return;
    unawaited(_applySharingPreference());
  }

  Future<void> _publish() async {
    final fix = position;
    final generation = _generation;
    if (!canShareLocation || !sharing || fix == null || !fix.isUsable) return;
    final nearStart = _insidePrivateZone(fix);
    // 시작 지점 근처에 들고 나는 순간은 보내는 주기와 관계없이 바로 보냅니다.
    if (nearStart == _lastNearStart &&
        _lastPublished != null &&
        DateTime.now().difference(_lastPublished!) < _publishInterval) {
      return;
    }
    _lastPublished = DateTime.now();
    _lastNearStart = nearStart;
    try {
      await _enqueue(() async {
        if (canShareLocation && sharing && generation == _generation) {
          await runnerService.publish(
            fix,
            paceSecPerKm: _sharedPace,
            nearStart: nearStart,
          );
        }
      });
    } catch (error, stack) {
      ErrorReporter.report('run_tracking', stack);
      _sharingRetryAt = DateTime.now().add(_sharingRetryDelay);
      if (!_disposed && sharing && generation == _generation) {
        await setSharing(false);
        if (!_disposed &&
            generation + 1 == _generation &&
            runSession?.isRunning == true) {
          sharingError ??= _message(error);
          _notify();
        }
      }
    }
  }

  void _scheduleRefresh() {
    if (!canViewNearby || _refreshTimer?.isActive == true) {
      return;
    }
    _refreshTimer = Timer(_refreshDelay, refresh);
  }

  bool _crewNearby = false;

  /// 오라를 합칠 수 있는 친구가 빛줄기 거리(600m) 안에 있으면 위치를 더 자주 주고받습니다.
  /// 멀리 있으면 주기를 늘려 통신과 배터리 사용을 줄입니다.
  void setCrewNearby(bool nearby) {
    if (_disposed || _crewNearby == nearby) return;
    _crewNearby = nearby;
    if (nearby && _refreshTimer?.isActive == true) {
      _refreshTimer!.cancel();
      _scheduleRefresh();
    }
  }

  // 서버 조회 한도가 1분 60회라 가까울 때도 2초 간격(+15초 점검)으로 한도 안에 둡니다.
  Duration get _refreshDelay => Duration(seconds: _crewNearby ? 2 : 4);
  Duration get _publishInterval => Duration(seconds: _crewNearby ? 3 : 5);

  /// 달리는 중일 때만 현재 페이스를 함께 공유합니다.
  int? get _sharedPace {
    final seconds = runSession?.currentPace?.inSeconds;
    return seconds != null && seconds >= 120 && seconds <= 1800
        ? seconds
        : null;
  }

  Future<void> refresh() async {
    if (!canViewNearby || _refreshing) return;
    _refreshing = true;
    final generation = _nearbyGeneration;
    final origin = position!;
    final radius = radiusMeters;
    final revision = _runnerRevision;
    try {
      final result = await runnerService.nearby(radius, origin);
      if (!_disposed &&
          canViewNearby &&
          generation == _nearbyGeneration &&
          radius == radiusMeters &&
          revision == _runnerRevision) {
        runners = result;
        nearbyLoaded = true;
        nearbyError = null;
        _notify();
      }
    } catch (error, stack) {
      ErrorReporter.report('run_tracking', stack);
      if (canViewNearby && generation == _nearbyGeneration) {
        // 조회 한도 초과 같은 일시적 실패에 친구가 사라지지 않게, 서버 만료(2분) 전의 러너는 남겨 둡니다.
        final now = DateTime.now();
        runners = runners
            .where(
              (runner) =>
                  now.difference(runner.updatedAt) < const Duration(minutes: 2),
            )
            .toList();
        nearbyError = _message(error);
        _notify();
      }
    } finally {
      _refreshing = false;
      if (generation != _nearbyGeneration || revision != _runnerRevision) {
        unawaited(refresh());
      }
    }
  }

  void setRadius(int radius) {
    if (![500, 1000, 3000, 5000].contains(radius)) return;
    radiusMeters = radius;
    runners = [];
    nearbyLoaded = false;
    _notify();
    _scheduleRefresh();
  }

  void hideBlockedRunner(String userId) {
    // 차단 이전에 시작한 지도 조회 응답에서도 해당 러너가 되살아나지 않게 합니다.
    _runnerRevision++;
    runners = runners.where((runner) => runner.id != userId).toList();
    _notify();
  }

  Future<void> setActive(bool active) async {
    if (_disposed || _active == active) return;
    _active = active;
    _activityGeneration++;
    if (!active) unawaited(_syncNearby());
    if (active) {
      if (runSession?.isRunning == true) {
        await _syncTracking();
        _startTimers();
        _notify();
      } else {
        await start();
      }
      unawaited(_syncNearby());
      unawaited(refresh());
      if (shareWhileRunning) unawaited(_applySharingPreference());
    } else {
      groupPrepared = false;
      unawaited(_saveCheckpoint());
      _heartbeat?.cancel();
      _runTimer?.cancel();
      // 러닝 중이면 화면이 꺼져도 측정과 위치 공유를 이어 갑니다(친구 지도에 계속 보임).
      // 러닝 중이 아닐 때만 공개 위치를 바로 비공개로 돌립니다.
      final stopSharing =
          runSession?.isRunning != true && (sharing || changingSharing)
          ? setSharing(false)
          : null;
      await _syncTracking();
      await stopSharing;
      if (!_active && runSession?.isRunning != true) position = null;
      _notify();
    }
  }

  String _message(Object error) {
    if (error is PostgrestException) {
      if (error.code == '42501') return error.message;
      if (error.code == 'PGRST202' || error.code == '42883') {
        return '서버의 실시간 위치 기능 설정이 필요합니다.';
      }
    }
    return '위치 공유 서버에 연결하지 못했습니다. 다시 시도해 주세요.';
  }

  @override
  void dispose() {
    _checkpointTimer?.cancel();
    runSession?.pause(reason: 3);
    unawaited(_saveCheckpoint());
    _disposed = true;
    _preferenceGeneration++;
    _nearbyGeneration++;
    _generation++;
    _activityGeneration++;
    _heartbeat?.cancel();
    _refreshTimer?.cancel();
    _runTimer?.cancel();
    runSession?.pause();
    unawaited(
      _checkpointWrites
          .then((_) => checkpointStore?.close())
          .catchError((Object _) {}),
    );
    unawaited(_tracker.close().catchError((Object _) {}));
    unawaited(
      _nearbyWork
          .then((_) => runnerService.disconnect())
          .catchError((Object _) {}),
    );
    unawaited(_enqueue(runnerService.stopSharing).catchError((Object _) {}));
    super.dispose();
  }
}
