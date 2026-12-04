import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:runquest/features/home/home_screen.dart';
import 'package:runquest/features/home/live_map_controller.dart';
import 'package:runquest/features/monetization/coin_frames.dart';
import 'package:runquest/features/monetization/profile_cosmetics.dart';
import 'package:runquest/features/profile/widgets/weekly_quest_panel.dart';
import 'package:runquest/features/run_history/run_history_controller.dart';
import 'package:runquest/shared/maps/run_map.dart';

import 'support/live_map_fakes.dart';
import 'support/map_fakes.dart';
import 'support/run_history_fakes.dart';
import 'support/wallet_fakes.dart';

Widget itemPage(WalletController wallet) => MaterialApp(
  home: MediaQuery(
    // 오라 맥동 애니메이션 때문에 pumpAndSettle이 끝나지 않도록 멈춥니다.
    data: const MediaQueryData(disableAnimations: true, size: Size(400, 900)),
    child: Scaffold(body: ProfileCosmetics.store(wallet: wallet)),
  ),
);

ButtonStyleButton button(WidgetTester tester, String key, String label) =>
    tester.widget<ButtonStyleButton>(
      find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.ancestor(
          of: find.text(label),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        ),
      ),
    );

void main() {
  testWidgets('완료한 퀘스트의 보상을 누르면 수령 완료와 새 잔액을 반영합니다', (tester) async {
    final service = FakeWalletService()
      ..weeklyQuests.addAll(const [
        WeeklyCoinQuest(progress: 2, reward: 20, awarded: false),
        WeeklyCoinQuest(
          code: 'single_3k',
          progress: 2000,
          goal: 3000,
          reward: 5,
          awarded: false,
        ),
      ]);
    final wallet = WalletController(service);
    addTearDown(wallet.dispose);
    await wallet.refresh();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: WeeklyQuestPanel(controller: wallet)),
      ),
    );

    expect(find.text('1/2개 완료 · 최대 25 코인'), findsOneWidget);
    final claim = find.widgetWithText(FilledButton, '보상 받기');
    expect(claim, findsOneWidget);
    await tester.tap(claim);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(service.calls, ['claim:two_days']);
    expect(wallet.wallet?.coins, 20);
    expect(find.text('수령 완료'), findsOneWidget);
    expect(claim, findsNothing);
  });

  test('충전 확인은 전체 잔액이 아닌 요청한 거래의 실제 지급량을 사용합니다', () async {
    final service = FakeWalletService()
      ..coins = 800
      ..purchaseStatuses['current'] = const CoinPurchaseStatus(
        CoinPurchaseState.credited,
        coins: 100,
      );
    final wallet = WalletController(service);
    addTearDown(wallet.dispose);
    final purchase = await wallet.waitForPurchase('current');
    expect(purchase.state, CoinPurchaseState.credited);
    expect(purchase.coins, 100);
    expect(service.calls, contains('transaction:current'));
    expect(wallet.wallet!.coins, 800);
  });

  test('초기 코인 묶음은 1,100원부터 5,500원까지 같은 단가입니다', () {
    expect(CoinPack.all.first.krw, 1100);
    expect(CoinPack.all.first.coins, 100);
    expect(CoinPack.all.last.krw, 5500);
    expect([for (final pack in CoinPack.all) pack.bonus], [0, 0, 0]);
    // 1,100원 = 100코인 기준으로 기본 테두리는 3,300원, 오라 테두리는 15,400원입니다.
    expect(FrameKind.basic.defaultPrice * 11, 3300);
    expect(FrameKind.aura.defaultPrice * 11, 15400);
    expect(formatNumber(1234567), '1,234,567');
    expect(formatNumber(-700), '-700');
    expect(colorHex(const Color(0xFF12AB9F)), '#12AB9F');
    expect(hexColor('#12AB9F'), const Color(0xFF12AB9F));
  });

  test('코인으로 테두리를 사고 착용·색 변경은 서버 결과로 바꿉니다', () async {
    final service = FakeWalletService()..coins = 500;
    final wallet = WalletController(service);
    addTearDown(wallet.dispose);
    await wallet.refresh();
    expect(await wallet.buy(FrameKind.aura), '코인이 부족합니다.');
    expect(await wallet.buy(FrameKind.basic), isNull);
    expect(wallet.wallet!.coins, 200);
    expect(await wallet.wear(FrameKind.basic), isNull);
    expect(wallet.equipped, FrameKind.basic);
    expect(await wallet.paint(const Color(0xFFEC4899)), isNull);
    expect(wallet.wallet!.color, '#EC4899');
    expect(wallet.equipped, FrameKind.basic);
    expect(await wallet.wear(null), isNull);
    expect(wallet.equipped, isNull);
    expect(wallet.wallet!.color, '#EC4899');
  });

  testWidgets('기본 빌드는 코인 내역을 제공하고 현금 충전 상품을 숨깁니다', (tester) async {
    final service = FakeWalletService()..coins = 1234;
    final wallet = WalletController(service);
    addTearDown(wallet.dispose);
    await wallet.refresh();
    await tester.pumpWidget(itemPage(wallet));
    await tester.pumpAndSettle();
    expect(find.text('1,234'), findsOneWidget);
    final title = tester.getCenter(find.text('아이템'));
    final coin = tester.getCenter(find.text('1,234'));
    expect(coin.dx, greaterThan(title.dx + 150));
    expect((coin.dy - title.dy).abs(), lessThan(20));

    expect(find.byTooltip('코인 충전'), findsNothing);
    await tester.tap(find.byTooltip('코인 내역'));
    await tester.pumpAndSettle();
    expect(find.text('코인 내역'), findsWidgets);
    expect(find.textContaining('보유 1,234코인'), findsOneWidget);
    for (final price in ['1,100원', '3,300원', '5,500원']) {
      expect(find.text(price), findsNothing);
    }
  });

  testWidgets('아이템 화면의 코인 잔액은 오른쪽 끝에 붙어 있습니다', (tester) async {
    final wallet = WalletController(FakeWalletService()..coins = 1234);
    addTearDown(wallet.dispose);
    await wallet.refresh();
    await tester.pumpWidget(itemPage(wallet));
    await tester.pumpAndSettle();
    final screen = tester.getRect(find.byType(Scaffold).first);
    final coins = tester.getRect(find.byType(CoinBalance));
    expect(screen.right - coins.right, lessThan(8));
    expect(
      (tester.getCenter(find.text('아이템')).dy - coins.center.dy).abs(),
      lessThan(8),
    );
  });

  testWidgets('상점에서 코인으로 테두리를 사고 보관함에서 착용·해제·색 변경을 합니다', (tester) async {
    final service = FakeWalletService()..coins = 1500;
    final wallet = WalletController(service);
    addTearDown(wallet.dispose);
    await wallet.refresh();
    await tester.pumpWidget(itemPage(wallet));
    await tester.pumpAndSettle();
    // 보관함도 상점처럼 분류로 나뉩니다. 비어 있으면 캐릭터 분류부터 보여 줍니다.
    expect(
      find.byKey(const ValueKey('inventory-empty-character')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('inventory-category-map')));
    await tester.pumpAndSettle();
    expect(find.textContaining('아직 테두리나 경로 색이 없어요'), findsOneWidget);

    // '상점 보기'는 상점의 같은 분류(지도: 테두리·경로 색)를 엽니다.
    await tester.tap(find.text('상점 보기'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('shop-basic')),
        matching: find.text('300코인'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('shop-aura')),
        matching: find.text('1,400코인'),
      ),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('shop-basic')),
        matching: find.text('구매'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '구매').last);
    await tester.pumpAndSettle();
    expect(service.calls, ['buy:basic']);
    expect(find.text('1,200'), findsOneWidget);
    expect(button(tester, 'shop-basic', '보유 중').onPressed, isNull);
    final aura = find.byKey(const ValueKey('shop-aura'));
    final auraBuy = find.descendant(of: aura, matching: find.text('구매'));
    await tester.ensureVisible(auraBuy);
    expect(find.text('200코인 부족'), findsNothing);
    await tester.tap(auraBuy);
    await tester.pumpAndSettle();
    expect(find.text('200코인 부족'), findsOneWidget);
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('보관함'));
    await tester.pumpAndSettle();
    expect(button(tester, 'frame-basic', '해제').onPressed, isNull);
    // 착용하기 전에는 색 선택 칸이 보이지 않습니다.
    expect(find.text('테두리 색'), findsNothing);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('frame-basic')),
        matching: find.text('착용'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('착용 중'), findsOneWidget);
    expect(button(tester, 'frame-basic', '착용').onPressed, isNull);
    expect(button(tester, 'frame-basic', '해제').onPressed, isNotNull);
    expect(find.text('테두리 색'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('테두리 색 #EC4899'));
    await tester.pumpAndSettle();
    expect(service.color, '#EC4899');
    expect(service.equipped, FrameKind.basic);

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('frame-basic')),
        matching: find.text('해제'),
      ),
    );
    await tester.pumpAndSettle();
    expect(service.equipped, isNull);
    expect(find.text('착용 중'), findsNothing);
    // 해제하면 색 선택 칸도 사라집니다.
    expect(find.text('테두리 색'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('착용한 테두리를 고른 색으로 러닝 지도 내 위치 원에 보냅니다', (tester) async {
    final location = FakeLocationService();
    final history = RunHistoryController(
      FakeRunRecordService(),
      outbox: FakeRunOutbox(),
    );
    final map = LiveMapController(
      locationService: location,
      runnerService: FakeRunnerService(),
      runHistory: history,
    );
    addTearDown(location.updates.close);
    final service = FakeWalletService()..owned.add(FrameKind.aura);
    final wallet = WalletController(service);
    await wallet.refresh();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeScreen(
            controller: map,
            mapBridgeFactory: FakeMapBridge.new,
            wallet: wallet,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    RunMapFrame? frame() =>
        tester.widget<RunMap>(find.byType(RunMap)).positionFrame;
    expect(frame(), isNull);

    await wallet.paint(const Color(0xFFF97316));
    await wallet.wear(FrameKind.aura);
    await tester.pump();
    expect(frame()!.toJson(), {'style': 'aura', 'color': '#F97316'});

    await wallet.wear(null);
    await tester.pump();
    expect(frame(), isNull);

    await tester.pumpWidget(const SizedBox());
    wallet.dispose();
    map.dispose();
    history.dispose();
  });
}
