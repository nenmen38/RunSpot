import 'dart:async';

// flutter_test에 함께 들어 있는 가짜 시계로 5초 주기 저장을 빠르게 확인합니다.
// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:runquest/features/home/data/location_service.dart';
import 'package:runquest/features/home/data/run_checkpoint_store.dart';
import 'package:runquest/features/home/live_map_controller.dart';
import 'package:runquest/features/home/models/live_runner.dart';
import 'package:runquest/features/home/models/run_session.dart';
import 'package:runquest/features/run_history/run_history_controller.dart';
import 'package:runquest/features/training/guided_training.dart';
import 'package:runquest/features/training/training_plan_kind.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/live_map_fakes.dart';
import 'support/run_history_fakes.dart';

class _CheckpointStore implements RunCheckpointStore {
  RunCheckpoint? checkpoint;
  Completer<void>? pendingSave;
  bool failClear = false;

  @override
  Future<RunCheckpoint?> load() async => checkpoint;

  int saves = 0;

  @override
  Future<void> save(RunCheckpoint value) async {
    saves++;
    await pendingSave?.future;
    checkpoint = value;
  }

  @override
  Future<void> clear() async {
    if (failClear) throw StateError('복구본 삭제 실패');
    checkpoint = null;
  }

  @override
  Future<void> close() async {}
}

void main() {
  late FakeLocationService location;
  late FakeRunnerService service;
  late LiveMapController controller;
  late FakeRunRecordService historyService;
  late RunHistoryController history;
  late FakeRunOutbox outbox;
  late _CheckpointStore checkpointStore;

  setUp(() {
    location = FakeLocationService();
    service = FakeRunnerService();
    historyService = FakeRunRecordService();
    outbox = FakeRunOutbox();
    checkpointStore = _CheckpointStore();
    history = RunHistoryController(historyService, outbox: outbox);
    controller = LiveMapController(
      locationService: location,
      runnerService: service,
      runHistory: history,
      checkpointStore: checkpointStore,
    );
  });
  tearDown(() async {
    controller.dispose();
    history.dispose();
    await location.updates.close();
  });

  test('오늘 훈련을 등록한 식별자로 측정하고 복구본에 남깁니다', () async {
    const training = GuidedTraining(
      kind: TrainingPlanKind.habit,
      index: 0,
      planCreatedAt: '2026-12-01T00:00:00Z',
    );
    String? registered;
    await controller.startRun(
      training: training,
      reserveTraining: (id) async => registered = id,
    );
    expect(registered, isNotNull);
    expect(controller.runSession?.clientRunId, registered);
    expect(checkpointStore.checkpoint?.training, training);
  });

  void restoreDistance(double distance) {
    final now = DateTime.now().toUtc();
    controller.runSession = RunSession.restore(
      RunSummary(
        clientRunId: 'minimum-distance-test',
        startedAt: now.subtract(const Duration(minutes: 5)),
        endedAt: now,
        distanceMeters: distance,
        duration: const Duration(minutes: 5),
      ),
    );
  }

  for (final distance in [0.0, 100.0, 299.49, 299.99, 300.0, 300.01]) {
    test('$distance미터 종료 시 최소 거리 기준을 적용합니다', () async {
      restoreDistance(distance);
      final summary = await controller.finishRun();
      final recordable = distance >= 300;
      expect(summary!.canSaveRecord, recordable);
      expect(historyService.attempts.length, recordable ? 1 : 0);
      expect(outbox.rows, isEmpty);
      expect(history.visibleRecords.length, recordable ? 1 : 0);
      expect(controller.runSession, isNull);
      await controller.startRun();
      expect(controller.runSession!.isRunning, isTrue);
    });
  }

  test('일시정지 중처럼 바뀐 게 없으면 5초마다 기기에 다시 쓰지 않습니다', () {
    fakeAsync((async) {
      // 가짜 시계 안에서 만든 컨트롤러여야 저장 작업도 가짜 시계로 처리됩니다.
      final store = _CheckpointStore();
      final paused = LiveMapController(
        locationService: location,
        runnerService: service,
        runHistory: RunHistoryController(
          FakeRunRecordService(),
          outbox: FakeRunOutbox(),
        ),
        checkpointStore: store,
      );
      paused.start();
      async.flushMicrotasks();
      paused.startRun();
      async.flushMicrotasks();
      expect(paused.runSession?.isRunning, isTrue);
      paused.pauseRun();
      async.elapse(const Duration(seconds: 6));
      final before = store.saves;
      expect(before, greaterThan(0));
      // 일시정지한 채 1분이 지나도 같은 내용은 다시 쓰지 않습니다.
      async.elapse(const Duration(minutes: 1));
      expect(store.saves - before, lessThanOrEqualTo(2));
      paused.dispose();
      async.flushMicrotasks();
    });
  });

  test('홈 조회는 러닝이나 위치 공개 없이 주변 러너를 표시합니다', () async {
    service.runners = [
      LiveRunner(
        id: 'other',
        nickname: '러닝중',
        latitude: 37.567,
        longitude: 126.978,
        distanceMeters: 50,
        updatedAt: DateTime.now(),
      ),
    ];
    await controller.start();
    await controller.refresh();
    expect(controller.runners.single.id, 'other');
    expect(controller.nearbyLoaded, isTrue);
    expect(controller.runSession, isNull);
    expect(history.visibleRecords, isEmpty);
    expect(service.actions, isEmpty);
    expect(controller.sharing, isFalse);
    controller.setMapVisible(false);
    await Future<void>.delayed(Duration.zero);
    expect(controller.runners, isEmpty);
    expect(service.onChanged, isNull);
    controller.setMapVisible(true);
    await Future<void>.delayed(Duration.zero);
    await controller.refresh();
    expect(controller.runners.single.id, 'other');
    expect(service.actions, isEmpty);
  });

  test('홈을 벗어난 뒤 도착한 조회 응답은 표시하지 않습니다', () async {
    service.pendingNearby = Completer<List<LiveRunner>>();
    await controller.start();
    expect(controller.nearbyLoaded, isFalse);
    controller.setMapVisible(false);
    service.pendingNearby!.complete([
      LiveRunner(
        id: 'late',
        nickname: '이전러너',
        latitude: 37.567,
        longitude: 126.978,
        distanceMeters: 50,
        updatedAt: DateTime.now(),
      ),
    ]);
    await Future<void>.delayed(Duration.zero);
    expect(controller.runners, isEmpty);
    expect(controller.nearbyLoaded, isFalse);
    expect(service.actions, isEmpty);
  });

  test('조회 실패는 내 위치를 공개하거나 개인 측정을 중단하지 않습니다', () async {
    service.nearbyFailure = StateError('조회 실패');
    await controller.startRun();
    await controller.refresh();
    expect(controller.runners, isEmpty);
    expect(controller.nearbyError, isNotNull);
    expect(controller.runSession!.isRunning, isTrue);
    expect(controller.sharing, isFalse);
    expect(service.actions, isEmpty);
  });

  test('위치 권한을 잃으면 주변 러너와 조회 구독을 제거합니다', () async {
    service.runners = [
      LiveRunner(
        id: 'other',
        nickname: '러너',
        latitude: 37.567,
        longitude: 126.978,
        distanceMeters: 50,
        updatedAt: DateTime.now(),
      ),
    ];
    await controller.start();
    await controller.refresh();
    expect(controller.runners, isNotEmpty);
    location.failure = const LocationFailure(LocationProblem.denied);
    await controller.start();
    await Future<void>.delayed(Duration.zero);
    expect(controller.runners, isEmpty);
    expect(service.onChanged, isNull);
    expect(service.actions, isEmpty);
  });

  test('현재 위치는 기본적으로 서버에 전송하지 않습니다', () async {
    await controller.start();
    expect(controller.position, isNotNull);
    expect(controller.sharing, isFalse);
    expect(service.actions, isEmpty);
    location.updates.add(testFix(latitude: 37.567));
    await Future<void>.delayed(Duration.zero);
    expect(controller.position!.latitude, 37.567);
    expect(service.actions, isEmpty);
  });

  test('러닝 전에도 주변은 조회하지만 내 위치는 공개하지 않습니다', () async {
    await controller.start();
    expect(controller.position, isNotNull);
    expect(controller.canShareLocation, isFalse);
    await controller.setSharing(true);
    await controller.refresh();
    expect(controller.sharing, isFalse);
    expect(service.actions, isEmpty);
    expect(service.lastRadius, 1000);
    expect(service.lastOrigin?.latitude, controller.position?.latitude);
    expect(service.onChanged, isNotNull);
  });

  test('일시 정지 시 공유를 중단하고 러닝을 계속해도 자동 공개하지 않습니다', () async {
    await controller.startRun();
    expect(controller.canShareLocation, isTrue);
    await controller.setSharing(true);
    controller.pauseRun();
    expect(controller.sharing, isFalse);
    expect(controller.canShareLocation, isFalse);
    await Future<void>.delayed(Duration.zero);
    await controller.setSharing(true);
    location.updates.add(testFix(latitude: 37.568));
    await Future<void>.delayed(Duration.zero);
    expect(service.actions, ['publish', 'stop']);
    expect(controller.runners, isEmpty);
    await controller.startRun();
    expect(controller.canShareLocation, isTrue);
    expect(controller.sharing, isFalse);
    expect(service.actions, ['publish', 'stop']);
    await controller.setSharing(true);
    expect(controller.sharing, isTrue);
    expect(service.actions, ['publish', 'stop', 'publish']);
  });

  test('러닝 시작 지점 근처 위치는 친구에게만 보이게 표시해 보내고, 반경을 드나들면 바로 보냅니다', () async {
    final hidden = LiveMapController(
      locationService: location,
      runnerService: service,
      runHistory: history,
      hideRadiusMeters: () => 300,
    );
    addTearDown(hidden.dispose);
    await hidden.start();
    await hidden.startRun();
    // 시작 지점(집)에서 공유를 켜면 '시작 지점 근처' 표시를 붙여 바로 보냅니다(서버가 친구에게만 보여 줌).
    await hidden.setSharing(true);
    expect(hidden.sharing, isTrue);
    expect(service.actions, ['publish']);
    expect(service.publishedNearStart, [true]);

    // 약 100m(위도 0.0009도) 떨어져도 아직 보호 반경 안이라 주기에 맞춰서만 보냅니다.
    location.updates.add(testFix(latitude: 37.5665 + 0.0009));
    await Future<void>.delayed(Duration.zero);
    expect(service.publishedNearStart, [true]);

    // 약 450m(위도 0.004도) 떨어지면 주기를 기다리지 않고 표시 없이 보냅니다.
    location.updates.add(testFix(latitude: 37.5665 + 0.004));
    await Future<void>.delayed(Duration.zero);
    expect(service.publishedNearStart, [true, false]);

    // 다시 시작 지점 근처로 돌아오면 곧바로 다시 표시를 붙여 보냅니다. 위치를 지우지는 않습니다.
    location.updates.add(testFix(latitude: 37.5665 + 0.0005));
    await Future<void>.delayed(Duration.zero);
    expect(service.publishedNearStart, [true, false, true]);
    expect(service.actions, isNot(contains('stop')));
    expect(hidden.sharing, isTrue);
  });

  test('보호 반경이 0이면 시작 지점에서도 바로 보냅니다', () async {
    final open = LiveMapController(
      locationService: location,
      runnerService: service,
      runHistory: history,
      hideRadiusMeters: () => 0,
    );
    addTearDown(open.dispose);
    await open.start();
    await open.startRun();
    await open.setSharing(true);
    expect(service.actions, ['publish']);
  });

  test('공유 준비 중 일시 정지하면 위치를 전송하지 않습니다', () async {
    await controller.startRun();
    final sharing = controller.setSharing(true);
    controller.pauseRun();
    await sharing;
    await Future<void>.delayed(Duration.zero);
    expect(service.actions, ['stop']);
    expect(controller.sharing, isFalse);
    expect(controller.changingSharing, isFalse);
    expect(service.onChanged, isNotNull);
  });

  for (final finish in [false, true]) {
    test('위치 전송 중 ${finish ? '종료' : '일시 정지'}하면 마지막 서버 작업은 삭제입니다', () async {
      await controller.startRun();
      service.pendingPublish = Completer<void>();
      final sharing = controller.setSharing(true);
      await Future<void>.delayed(Duration.zero);
      Future<RunSummary?>? ending;
      if (finish) {
        ending = controller.finishRun();
      } else {
        controller.pauseRun();
      }
      expect(controller.sharing, isFalse);
      service.pendingPublish!.complete();
      await sharing;
      await ending;
      await Future<void>.delayed(Duration.zero);
      expect(service.actions, ['publish', 'stop']);
      expect(controller.sharing, isFalse);
      expect(controller.changingSharing, isFalse);
      expect(service.onChanged, isNotNull);
      await controller.setSharing(true);
      expect(service.actions, ['publish', 'stop']);
    });
  }

  test('러닝 시작은 위치를 공개하지 않고 종료 후 새 측정을 시작합니다', () async {
    await controller.startRun();
    expect(controller.runSession!.isRunning, isTrue);
    expect(controller.sharing, isFalse);
    expect(service.actions, isEmpty);
    final session = controller.runSession;
    final summary = await controller.finishRun();
    expect(summary, isNotNull);
    expect(session!.isRunning, isFalse);
    expect(controller.runSession, isNull);
    await controller.startRun();
    expect(controller.runSession, isNot(same(session)));
    expect(controller.runSession!.distanceMeters, 0);
  });

  test('러닝 종료 시 공유도 중단합니다', () async {
    await controller.startRun();
    await controller.setSharing(true);
    await controller.finishRun();
    await Future<void>.delayed(Duration.zero);
    expect(controller.sharing, isFalse);
    expect(controller.runSession, isNull);
    expect(service.actions, ['publish', 'stop']);
    expect(historyService.records, isEmpty);
  });

  test('종료 복구본 저장이 지연돼도 위치 공유와 백그라운드 측정은 먼저 중단합니다', () async {
    await controller.startRun();
    await controller.setSharing(true);
    checkpointStore.pendingSave = Completer<void>();
    final ending = controller.finishRun();
    try {
      await Future<void>.delayed(Duration.zero);
      expect(controller.savingRun, isTrue);
      expect(controller.sharing, isFalse);
      expect(service.actions, ['publish', 'stop']);
      expect(location.watchModes.last, isFalse);
    } finally {
      checkpointStore.pendingSave!.complete();
      await ending;
    }
    expect(checkpointStore.checkpoint, isNull);
  });

  test('위치 삭제 재시도가 성공하면 첫 시도의 오류를 표시하지 않습니다', () async {
    await controller.startRun();
    await controller.setSharing(true);
    final firstStop = service.pendingStop = Completer<void>();
    final ending = controller.finishRun();
    await Future<void>.delayed(Duration.zero);
    service.pendingStop = null;
    firstStop.completeError(StateError('일시 연결 실패'));
    await ending;
    await Future<void>.delayed(Duration.zero);
    expect(service.actions, ['publish', 'stop', 'stop']);
    expect(controller.sharingError, isNull);
    expect(controller.runError, isNull);
  });

  test('복구본 정리만 실패했다면 재시도할 때 기록을 다시 전송하지 않습니다', () async {
    restoreDistance(300);
    checkpointStore.failClear = true;
    expect(await controller.finishRun(), isNull);
    expect(historyService.records, hasLength(1));
    expect(controller.runError, contains('복구본을 정리하지 못했습니다'));
    expect(checkpointStore.checkpoint?.finished, isTrue);

    checkpointStore.failClear = false;
    expect(await controller.finishRun(), isNotNull);
    expect(historyService.attempts, hasLength(1));
    expect(checkpointStore.checkpoint, isNull);
    expect(controller.runSession, isNull);
  });

  test('서버 저장 실패 시 기기에 보관하고 다음 러닝을 시작할 수 있습니다', () async {
    await controller.startRun();
    restoreDistance(300);
    historyService.saveFailure = StateError('연결 실패');
    final result = await controller.finishRun();
    expect(result, isNotNull);
    expect(controller.runSession, isNull);
    expect(controller.runError, isNull);
    final summary = historyService.attempts.single;
    expect(outbox.rows.values.single, same(summary));
    expect(history.isPending(summary.clientRunId), isTrue);
    await controller.startRun();
    expect(controller.runSession!.isRunning, isTrue);
    historyService.saveFailure = null;
    await history.syncPending();
    expect(historyService.attempts.last, same(summary));
    expect(historyService.records, hasLength(1));
    expect(outbox.rows, isEmpty);
  });

  test('기기 저장 실패 시 종료 결과를 유지하고 서버에 보내지 않습니다', () async {
    await controller.startRun();
    restoreDistance(300);
    outbox.putFailure = StateError('저장 공간 부족');
    expect(await controller.finishRun(), isNull);
    expect(controller.runSession!.isFinished, isTrue);
    expect(controller.runError, isNotNull);
    expect(historyService.attempts, isEmpty);
    final summary = controller.runSession!.finish();
    await controller.startRun();
    expect(controller.runSession!.isFinished, isTrue);
    outbox.putFailure = null;
    expect(await controller.finishRun(), same(summary));
    expect(historyService.records, hasLength(1));
  });

  test('저장 중에는 종료와 시작을 중복 실행하지 않습니다', () async {
    await controller.startRun();
    restoreDistance(300);
    historyService.pendingSave = Completer<void>();
    final finish = controller.finishRun();
    expect(controller.savingRun, isTrue);
    expect(await controller.finishRun(), isNull);
    await controller.startRun();
    await Future<void>.delayed(Duration.zero);
    expect(historyService.attempts, hasLength(1));
    historyService.pendingSave!.complete();
    await finish;
    expect(historyService.records, hasLength(1));
    expect(controller.savingRun, isFalse);
  });

  test('백그라운드에서도 같은 러닝의 시간과 거리를 계속 측정합니다', () async {
    location.fix = testFix(
      recordedAt: DateTime.now().subtract(const Duration(seconds: 8)),
    );
    await controller.startRun();
    final session = controller.runSession;
    final duration = session!.duration;
    final modes = List<bool>.of(location.watchModes);
    await controller.setActive(false);
    expect(session.isRunning, isTrue);
    location.updates.add(testFix(latitude: 37.567));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(session.duration, greaterThan(duration));
    expect(session.distanceMeters, greaterThan(40));
    await controller.setActive(true);
    expect(controller.runSession, same(session));
    expect(session.isRunning, isTrue);
    expect(location.watchModes, modes);
    expect(service.actions, isEmpty);
  });

  test('러닝 중에는 화면이 꺼져도 GPS와 위치 공유를 이어 갑니다', () async {
    final hidden = LiveMapController(
      locationService: location,
      runnerService: service,
      runHistory: history,
      hideRadiusMeters: () => 300,
    );
    addTearDown(hidden.dispose);
    await hidden.start();
    await hidden.startRun();
    await hidden.setSharing(true);
    await hidden.setActive(false);
    // 주머니에 넣고 달려도 친구 지도에 계속 보이도록 공유를 끄지 않습니다.
    expect(hidden.sharing, isTrue);
    expect(location.activeWatches, 1);
    expect(service.actions, ['publish']);
    // 화면이 꺼진 채 시작 지점을 벗어나면 새 위치를 바로 보냅니다.
    location.updates.add(testFix(latitude: 37.5665 + 0.004));
    await Future<void>.delayed(Duration.zero);
    expect(hidden.runSession!.isRunning, isTrue);
    expect(service.actions, ['publish', 'publish']);
    expect(service.publishedNearStart.last, isFalse);
    await hidden.setActive(true);
    expect(hidden.sharing, isTrue);
    expect(service.actions, isNot(contains('stop')));
  });

  test('일시 정지와 종료는 백그라운드 실행 설정을 해제합니다', () async {
    await controller.startRun();
    expect(location.watchModes.last, isTrue);
    controller.pauseRun();
    await Future<void>.delayed(Duration.zero);
    expect(location.watchModes.last, isFalse);
    await controller.setActive(false);
    expect(location.activeWatches, 0);
    await controller.setActive(true);
    await controller.startRun();
    expect(location.watchModes.last, isTrue);
    await controller.finishRun();
    expect(location.watchModes.last, isFalse);
  });

  test('백그라운드에서 종료하면 GPS를 완전히 해제합니다', () async {
    await controller.startRun();
    await controller.setActive(false);
    await controller.finishRun();
    await Future<void>.delayed(Duration.zero);
    expect(location.activeWatches, 0);
    expect(controller.runSession, isNull);
  });

  test('백그라운드 GPS 오류도 러닝을 정지하고 구독을 해제합니다', () async {
    await controller.startRun();
    await controller.setActive(false);
    location.updates.addError(StateError('위치 중단'));
    await Future<void>.delayed(Duration.zero);
    expect(controller.runSession!.isRunning, isFalse);
    expect(controller.locationFailure, isNotNull);
    expect(location.activeWatches, 0);
    await controller.setActive(true);
    expect(controller.runSession!.isRunning, isFalse);
    expect(location.watchModes.last, isFalse);
  });

  test('네이티브 GPS가 응답하기 전에는 러닝을 시작하지 않습니다', () async {
    location.emitInitialFix = false;
    final start = controller.startRun();
    await Future<void>.delayed(Duration.zero);
    expect(controller.startingRun, isTrue);
    expect(controller.runSession, isNull);
    location.updates.add(testFix());
    await start;
    expect(controller.runSession!.isRunning, isTrue);
  });

  test('GPS 준비 중 백그라운드로 가면 러닝 시작을 취소합니다', () async {
    location.emitInitialFix = false;
    final start = controller.startRun();
    await Future<void>.delayed(Duration.zero);
    await controller.setActive(false);
    await start;
    expect(controller.startingRun, isFalse);
    expect(controller.runSession, isNull);
    expect(location.activeWatches, 0);
  });

  test('네이티브 측정 시작 실패를 성공으로 표시하지 않습니다', () async {
    location.watchFailure = StateError('서비스 시작 실패');
    await controller.startRun();
    expect(controller.runSession, isNull);
    expect(controller.runError, isNotNull);
    expect(location.activeWatches, 0);
  });

  test('늦은 지도 구독 해제 중 백그라운드로 가면 측정을 시작하지 않습니다', () async {
    await controller.start();
    location.pendingCancellation = Completer<void>();
    final start = controller.startRun();
    await Future<void>.delayed(Duration.zero);
    final background = controller.setActive(false);
    location.pendingCancellation!.complete();
    await start;
    await background;
    expect(controller.runSession, isNull);
    expect(location.watchModes, [false]);
    expect(location.activeWatches, 0);
  });

  test('시작 위치 확인 중 앱을 닫았다 열어도 취소된 러닝은 시작하지 않습니다', () async {
    await controller.start();
    location.pendingCurrent = Completer<LocationFix>();
    final start = controller.startRun();
    await controller.setActive(false);
    final resume = controller.setActive(true);
    location.pendingCurrent!.complete(testFix());
    await start;
    await resume;
    expect(controller.runSession, isNull);
    expect(location.watchModes, [false, false]);
    expect(controller.startingRun, isFalse);
  });

  test('부정확한 위치 또는 권한 거부 시 러닝을 시작하지 않습니다', () async {
    location.fix = testFix(accuracy: 500);
    await controller.startRun();
    expect(controller.runSession, isNull);
    expect(controller.runError, isNotNull);
    location.failure = const LocationFailure(LocationProblem.denied);
    await controller.startRun();
    expect(controller.runSession, isNull);
    expect(controller.runError, location.failure!.message);
  });

  test('러닝 중 GPS가 중단되면 일시 정지합니다', () async {
    await controller.startRun();
    location.updates.addError(StateError('위치 중단'));
    await Future<void>.delayed(Duration.zero);
    expect(controller.runSession!.isRunning, isFalse);
    expect(controller.locationFailure, isNotNull);
    expect(service.actions, isEmpty);
  });

  test('권한 거부를 표시하고 공유하지 않습니다', () async {
    location.failure = const LocationFailure(LocationProblem.denied);
    await controller.start();
    expect(controller.locationFailure!.problem, LocationProblem.denied);
    expect(controller.position, isNull);
    await controller.setSharing(true);
    expect(service.actions, isEmpty);
    expect(controller.sharing, isFalse);
  });

  test('정확도가 낮은 위치는 공유하지 않습니다', () async {
    location.fix = testFix(accuracy: 300);
    await controller.startRun();
    await controller.setSharing(true);
    expect(controller.sharing, isFalse);
    expect(service.actions, isEmpty);
  });

  test('공유를 꺼도 주변 러너는 유지하고 내 공개 위치만 삭제합니다', () async {
    service.runners = [
      LiveRunner(
        id: 'runner',
        nickname: '함께러너',
        latitude: 37.567,
        longitude: 126.978,
        distanceMeters: 55,
        updatedAt: DateTime.now(),
      ),
    ];
    await controller.startRun();
    await controller.setSharing(true);
    expect(controller.sharing, isTrue);
    expect(controller.connected, isTrue);
    expect(controller.runners.single.nickname, '함께러너');
    expect(service.lastRadius, 1000);
    await controller.setSharing(false);
    expect(controller.runners.single.nickname, '함께러너');
    expect(service.actions, ['publish', 'stop']);
  });

  test('전송 중 공유를 꺼도 마지막 서버 작업은 삭제입니다', () async {
    await controller.startRun();
    service.pendingPublish = Completer<void>();
    final startSharing = controller.setSharing(true);
    await Future<void>.delayed(Duration.zero);
    final stopSharing = controller.setSharing(false);
    service.pendingPublish!.complete();
    await Future.wait([startSharing, stopSharing]);
    expect(service.actions, ['publish', 'stop']);
    expect(controller.sharing, isFalse);
    expect(controller.changingSharing, isFalse);
  });

  test('일시 정지하면 공유를 멈추고, 다시 달리면 공유 설정대로 다시 켭니다', () async {
    controller.shareWhileRunning = true;
    await controller.startRun();
    await Future<void>.delayed(Duration.zero);
    expect(controller.sharing, isTrue);
    controller.pauseRun();
    await Future<void>.delayed(Duration.zero);
    expect(controller.sharing, isFalse);
    expect(service.actions.last, 'stop');
    // 일시 정지 중에는 화면을 꺼도 다시 공개하지 않습니다.
    await controller.setActive(false);
    await controller.setActive(true);
    expect(controller.sharing, isFalse);
    await controller.startRun();
    await Future<void>.delayed(Duration.zero);
    expect(controller.sharing, isTrue);
    expect(service.actions.last, 'publish');
  });

  test('공유 설정을 꺼 두었으면 러닝 중에도 자동으로 공개하지 않습니다', () async {
    await controller.startRun();
    location.updates.add(testFix(latitude: 37.567));
    await Future<void>.delayed(Duration.zero);
    expect(controller.sharing, isFalse);
    expect(service.actions, isEmpty);
  });

  test('러닝 중 GPS가 잠깐 부정확해도 마지막 정확한 위치로 공유를 이어 갑니다', () async {
    controller.shareWhileRunning = true;
    await controller.startRun();
    await Future<void>.delayed(Duration.zero);
    expect(controller.sharing, isTrue);
    location.updates.add(testFix(accuracy: 500));
    await Future<void>.delayed(Duration.zero);
    expect(controller.sharing, isTrue);
    expect(controller.position!.accuracy, 10);
    expect(service.actions, isNot(contains('stop')));
  });

  test('서버가 공유를 거절하면 위치가 올 때마다 다시 시도하지 않습니다', () async {
    service.publishFailure = const PostgrestException(
      message: '이메일 인증이 필요합니다.',
      code: '42501',
    );
    controller.shareWhileRunning = true;
    await controller.startRun();
    await Future<void>.delayed(Duration.zero);
    expect(controller.sharing, isFalse);
    final attempts = service.actions.where((a) => a == 'publish').length;
    for (var i = 1; i <= 3; i++) {
      location.updates.add(testFix(latitude: 37.5665 + i * 0.0002));
      await Future<void>.delayed(Duration.zero);
    }
    expect(service.actions.where((a) => a == 'publish').length, attempts);
    expect(controller.sharingError, '이메일 인증이 필요합니다.');
  });

  test('러닝 중 화면이 꺼졌다 켜져도 현재 위치와 공유가 그대로입니다', () async {
    await controller.startRun();
    await controller.setSharing(true);
    final background = controller.setActive(false);
    await Future<void>.delayed(Duration.zero);
    await controller.setActive(true);
    await background;
    expect(controller.position, isNotNull);
    expect(controller.sharing, isTrue);
    expect(service.actions, isNot(contains('stop')));
    expect(location.activeWatches, 1);
  });

  test('미인증 또는 비공개 서버 거절을 우회하지 않습니다', () async {
    service.publishFailure = const PostgrestException(
      message: '이메일 인증이 필요합니다.',
      code: '42501',
    );
    await controller.startRun();
    await controller.setSharing(true);
    expect(controller.sharing, isFalse);
    expect(controller.sharingError, '이메일 인증이 필요합니다.');
    expect(service.onChanged, isNotNull);
  });

  test('마지막 정확한 위치가 1분을 넘긴 뒤 부정확한 위치가 오면 공유를 멈춥니다', () async {
    await controller.startRun();
    await controller.setSharing(true);
    controller.position = testFix(
      recordedAt: DateTime.now().subtract(const Duration(minutes: 2)),
    );
    location.updates.add(testFix(accuracy: 500));
    await Future<void>.delayed(Duration.zero);
    expect(controller.sharing, isFalse);
    expect(service.actions.last, 'stop');
    expect(controller.position, isNull);
    expect(controller.runSession!.isRunning, isTrue);
  });

  test('조회가 잠깐 실패해도(조회 한도 등) 방금 본 친구는 지도에 남깁니다', () async {
    service.runners = [
      LiveRunner(
        id: 'friend',
        nickname: '친구',
        latitude: 37.567,
        longitude: 126.978,
        distanceMeters: 50,
        updatedAt: DateTime.now(),
        isFriend: true,
      ),
      LiveRunner(
        id: 'old',
        nickname: '예전',
        latitude: 37.567,
        longitude: 126.978,
        distanceMeters: 60,
        updatedAt: DateTime.now().subtract(const Duration(minutes: 3)),
      ),
    ];
    await controller.startRun();
    await controller.refresh();
    expect(controller.runners, hasLength(2));
    service.nearbyFailure = const PostgrestException(
      message: '위치 조회가 너무 많습니다.',
      code: 'PT429',
    );
    await controller.refresh();
    expect(controller.runners.single.id, 'friend');
    expect(controller.nearbyError, isNotNull);
  });

  test('실시간 변경 신호로 갱신하고 연결 중단 시 이전 위치를 숨깁니다', () async {
    await controller.startRun();
    await controller.setSharing(true);
    service.runners = [
      LiveRunner(
        id: 'nearby',
        nickname: '새러너',
        latitude: 37.567,
        longitude: 126.978,
        distanceMeters: 100,
        updatedAt: DateTime.now(),
      ),
    ];
    // 오라를 합칠 친구가 멀리 있으면 4초, 가까우면 2초 뒤 갱신합니다(서버 조회 한도 1분 60회 안).
    service.onChanged!();
    await Future<void>.delayed(const Duration(milliseconds: 2100));
    expect(controller.runners, isEmpty);
    controller.setCrewNearby(true);
    await Future<void>.delayed(const Duration(milliseconds: 2100));
    expect(controller.runners.single.nickname, '새러너');
    service.onConnection!(false);
    expect(controller.runners, isEmpty);
  });

  test('막 출발해 페이스를 아직 모르면 위치만 공유합니다', () async {
    await controller.startRun();
    await controller.setSharing(true);
    expect(service.publishedPaces, [null]);
  });
}
