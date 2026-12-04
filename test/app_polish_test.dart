import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:runquest/app/mobile_app_viewport.dart';
import 'package:runquest/shared/widgets/pull_to_reload.dart';
import 'package:runquest/app/run_quest_shell.dart';
import 'package:runquest/features/home/live_map_controller.dart';
import 'package:runquest/features/run_conditions/conditions_controller.dart';
import 'package:runquest/features/run_history/run_history_controller.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/conditions_fakes.dart';
import 'support/friend_fakes.dart';
import 'support/live_map_fakes.dart';
import 'support/map_fakes.dart';
import 'support/run_history_fakes.dart';
import 'support/statistics_fakes.dart';

class _Storage extends GotrueAsyncStorage {
  final values = <String, String>{};
  @override
  Future<String?> getItem({required String key}) async => values[key];
  @override
  Future<void> setItem({required String key, required String value}) async =>
      values[key] = value;
  @override
  Future<void> removeItem({required String key}) async => values.remove(key);
}

class _Counter extends StatefulWidget {
  const _Counter({required this.onInit});
  final VoidCallback onInit;
  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) => ListView(
    physics: const AlwaysScrollableScrollPhysics(),
    children: const [SizedBox(height: 900, child: Text('내용'))],
  );
}

void main() {
  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-public-key',
      debug: false,
      authOptions: FlutterAuthClientOptions(
        autoRefreshToken: false,
        persistSession: false,
        detectSessionInUri: false,
        pkceAsyncStorage: _Storage(),
      ),
      httpClient: MockClient(
        (request) async => http.Response(
          jsonEncode(null),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        ),
      ),
    );
  });
  tearDownAll(() => Supabase.instance.dispose());

  Future<LiveMapController> shell(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final location = FakeLocationService();
    addTearDown(location.updates.close);
    final map = LiveMapController(
      locationService: location,
      runnerService: FakeRunnerService(),
      runHistory: RunHistoryController(
        FakeRunRecordService(),
        outbox: FakeRunOutbox(),
      ),
    );
    final conditions = ConditionsController(FakeConditionsService());
    addTearDown(conditions.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: MobileAppViewport(
          child: RunQuestShell(
            mapController: map,
            mapBridgeFactory: FakeMapBridge.new,
            friendService: FakeFriendService(),
            rankingService: FakeRankingService(),
            conditionsController: conditions,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return map;
  }

  testWidgets('뒤로 가기: 다른 탭이면 홈으로, 홈에서는 한 번 더 눌러야 종료 안내', (tester) async {
    await shell(tester);
    await tester.tap(find.text('프로필').last);
    await tester.pumpAndSettle();
    expect(find.text('러닝 시작'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('러닝 시작'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.text('한 번 더 누르면 앱이 종료돼요.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('뒤로 가기: 러닝 중에는 앱이 닫히지 않고 안내만 합니다', (tester) async {
    final map = await shell(tester);
    await map.startRun();
    await tester.pump();
    expect(map.runSession?.isRunning, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(find.textContaining('러닝 중에는 뒤로 가기로 앱이 닫히지 않아요'), findsOneWidget);
    expect(map.runSession?.isRunning, isTrue);
    map.pauseRun();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('홈 아래 판 손잡이를 내리면 지도가 커지고 러닝 시작은 그대로 보입니다', (tester) async {
    await shell(tester);
    final handle = find.byKey(const ValueKey('home-sheet-handle'));
    final before = tester.getTopLeft(handle).dy;
    expect(find.text('주변 러너'), findsOneWidget);
    // 아래로 빠르게 끌어 내리면 가장 작은 판(러닝 버튼만)으로 붙습니다.
    await tester.fling(handle, const Offset(0, 300), 1500);
    await tester.pumpAndSettle();
    final after = tester.getTopLeft(handle).dy;
    expect(after, greaterThan(before + 100));
    expect(find.text('주변 러너'), findsNothing);
    expect(find.text('러닝 시작'), findsOneWidget);
    // 손잡이를 누르면 반쯤 다시 펼쳐집니다.
    await tester.tap(handle);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(handle).dy, lessThan(after - 50));
    expect(find.text('주변 러너'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('손잡이가 아니라 판 내용 어디를 잡고 끌어도 판이 내려가고 올라갑니다', (tester) async {
    await shell(tester);
    final handle = find.byKey(const ValueKey('home-sheet-handle'));
    final before = tester.getTopLeft(handle).dy;
    // 내용(주변 러너 글자)을 잡고 아래로 내립니다.
    await tester.fling(find.text('주변 러너'), const Offset(0, 300), 1500);
    await tester.pumpAndSettle();
    final small = tester.getTopLeft(handle).dy;
    expect(small, greaterThan(before + 100));
    expect(find.text('러닝 시작'), findsOneWidget);
    // 남은 러닝 버튼 근처를 잡고 위로 올리면 다시 펼쳐집니다.
    await tester.fling(find.text('러닝 시작'), const Offset(0, -400), 1500);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(handle).dy, lessThan(small - 50));
    expect(find.text('주변 러너'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('아래로 당기면 화면을 새로 만들어 다시 불러옵니다', (tester) async {
    var inits = 0;
    var refreshed = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PullToReload(
            onRefresh: () async => refreshed++,
            builder: (_) => _Counter(onInit: () => inits++),
          ),
        ),
      ),
    );
    expect(inits, 1);
    await tester.fling(find.text('내용'), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(refreshed, 1);
    expect(inits, 2);
  });
}
