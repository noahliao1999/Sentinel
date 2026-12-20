import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:app/core/app_theme.dart';
import 'package:app/core/local_store.dart';
import 'package:app/features/funds/after_close_watch.dart';
import 'package:app/features/funds/funds_models.dart';
import 'package:app/features/funds/funds_store.dart';
import 'package:app/features/funds/position_sizer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  TradeRecord trade({
    required String type,
    required double price,
    required int shares,
  }) =>
      TradeRecord(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        type: type,
        code: '000001',
        name: '测试股',
        date: '2026-12-19',
        price: price,
        shares: shares,
        fee: 5,
        realizedPnl: 0,
        note: '',
      );

  test('买入扣减资金并建立持仓', () async {
    final store = FundStore(await LocalStore.create());
    await store.load();
    await store.addTrade(trade(type: 'buy', price: 10, shares: 100));
    expect(store.account.cash, 100000 - 10 * 100 - 5);
    expect(store.account.positions.single.shares, 100);
    expect(store.account.marketValue, 1000);
  });

  test('卖出按持仓成本计算已实现盈亏', () async {
    final store = FundStore(await LocalStore.create());
    await store.load();
    await store.addTrade(trade(type: 'buy', price: 10, shares: 100));
    await store.addTrade(trade(type: 'sell', price: 12, shares: 100));
    expect(store.account.cash, 100000 - 1000 - 5 + 1200 - 5);
    expect(store.account.positions, isEmpty);
    expect(store.account.trades.first.realizedPnl, 200 - 5);
  });

  test('按本地收盘价批量刷新持仓最新价并持久化', () async {
    final local = await LocalStore.create();
    final store = FundStore(local);
    await store.load();
    await store.addPosition(Position(
      code: '000001',
      name: '',
      shares: 200,
      costPrice: 10,
      lastPrice: 10,
    ));
    await store.addPosition(Position(
      code: '600000.SH',
      name: '浦发银行',
      shares: 100,
      costPrice: 8,
      lastPrice: 8,
    ));

    final updated = await store.updateLatestPrices(
      {'000001': 12.5, '600000.SH': 9.0, '999999.SZ': 30.0},
      names: {'000001': '平安银行'},
    );
    expect(updated, 2);
    expect(store.account.positions[0].lastPrice, 12.5);
    expect(store.account.positions[0].name, '平安银行');
    expect(store.account.positions[1].lastPrice, 9.0);

    // 重新加载后仍在
    final reloaded = FundStore(local);
    await reloaded.load();
    expect(reloaded.account.positions[0].lastPrice, 12.5);
    expect(reloaded.account.marketValue,
        closeTo(200 * 12.5 + 100 * 9.0, 0.001));
  });

  test('导出 JSON 可导入恢复，非法内容不覆盖现有账户', () async {
    final store = FundStore(await LocalStore.create());
    await store.load();
    await store.addTrade(trade(type: 'buy', price: 10, shares: 100));
    final exported = store.exportJson();
    expect(exported, contains('"positions"'));

    final other = FundStore(await LocalStore.create());
    await other.load();
    await other.reset();
    expect(await other.importJson('不是 JSON'), false);
    expect(await other.importJson('{"foo": 1}'), false);
    expect(other.account.positions, isEmpty);

    expect(await other.importJson(exported), true);
    expect(other.account.positions.single.shares, 100);
    expect(other.account.cash, store.account.cash);
  });

  test('仓位计算：风险预算、100 股取整与资金上限', () {
    final plan = planPosition(
      capital: 100000,
      riskPct: 2,
      stopLossPct: 8,
      entryPrice: 10,
    );
    expect(plan.riskBudget, 2000);
    expect(plan.shares, 2500); // 2000 / (10*8%) = 2500
    expect(plan.maxLoss, closeTo(2000, 0.001));
    expect(plan.positionValue, 25000);
    expect(plan.positionPct, 25.0);
    expect(plan.cappedByCapital, false);

    // 风险预算过大时按总资金上限截断
    final capped = planPosition(
      capital: 100000,
      riskPct: 10,
      stopLossPct: 1,
      entryPrice: 10,
    );
    expect(capped.cappedByCapital, true);
    expect(capped.shares, 10000);
    expect(capped.positionValue, 100000);

    // 不足一手或输入非法时返回 0 股
    expect(
        planPosition(capital: 100000, riskPct: 0.05, stopLossPct: 8, entryPrice: 10)
            .shares,
        0);
    expect(
        planPosition(capital: 100000, riskPct: 2, stopLossPct: 0, entryPrice: 10)
            .shares,
        0);

    // 非整手向下取整：50000*1.5%/(12.34*7%)≈868 -> 800 股
    expect(
        planPosition(capital: 50000, riskPct: 1.5, stopLossPct: 7, entryPrice: 12.34)
            .shares,
        800);
  });

  testWidgets('仓位计算器随输入实时更新', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: const Scaffold(
        body: SingleChildScrollView(child: PositionSizerCard(capital: 100000)),
      ),
    ));
    expect(find.text('2,500 股'), findsOneWidget);
    expect(find.text('25.0%'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, '买入价（元）'), '20');
    await tester.pump();
    expect(find.text('1,200 股'), findsOneWidget);
    expect(find.text('24.0%'), findsOneWidget);
  });

  test('持仓止损/止盈价持久化，刷新收盘价与加减仓不丢失', () async {
    final local = await LocalStore.create();
    final store = FundStore(local);
    await store.load();
    await store.addPosition(Position(
      code: '000001.SZ',
      name: '平安银行',
      shares: 1000,
      costPrice: 10,
      lastPrice: 10,
      stopPrice: 9.2,
      targetPrice: 12.5,
    ));
    await store.updateLatestPrices({'000001.SZ': 9.1}, names: {'000001.SZ': '平安银行'});
    expect(store.account.positions.single.stopPrice, 9.2);
    expect(store.account.positions.single.targetPrice, 12.5);
    expect(store.account.positions.single.lastPrice, 9.1);

    // 再买一笔摊薄成本后止损止盈仍保留
    await store.addTrade(TradeRecord(
      id: 't2',
      type: 'buy',
      code: '000001.SZ',
      name: '平安银行',
      date: '2026-12-19',
      price: 9,
      shares: 1000,
      fee: 5,
      realizedPnl: 0,
      note: '',
    ));
    expect(store.account.positions.single.stopPrice, 9.2);
    expect(store.account.positions.single.targetPrice, 12.5);

    final reloaded = FundStore(local);
    await reloaded.load();
    expect(reloaded.account.positions.single.stopPrice, 9.2);
    expect(reloaded.account.positions.single.targetPrice, 12.5);
  });

  test('复盘统计：平仓笔数、胜率、费用与月度已实现盈亏', () async {
    final store = FundStore(await LocalStore.create());
    await store.load();
    await store.addTrade(trade(type: 'buy', price: 10, shares: 100));
    await store.addTrade(TradeRecord(
      id: 's1',
      type: 'sell',
      code: '000001',
      name: '测试股',
      date: '2026-11-10',
      price: 12,
      shares: 100,
      fee: 5,
      realizedPnl: 0,
      note: '',
    ));
    await store.addTrade(trade(type: 'buy', price: 10, shares: 100));
    await store.addTrade(TradeRecord(
      id: 's2',
      type: 'sell',
      code: '000001',
      name: '测试股',
      date: '2026-12-15',
      price: 9,
      shares: 100,
      fee: 5,
      realizedPnl: 0,
      note: '',
    ));
    final a = store.account;
    expect(a.closedCount, 2);
    expect(a.winRatePct, 50.0);
    expect(a.totalFees, 20.0); // 买卖各两笔，每笔 5 元
    expect(a.monthlyRealized.keys.toList(), ['2026-12', '2026-11']);
    expect(a.monthlyRealized['2026-11'], closeTo(195.0, 0.001));
    expect(a.monthlyRealized['2026-12'], closeTo(-105.0, 0.001));
  });

  test('止损/止盈价机械提醒', () {
    final p = Position(
      code: '000001.SZ',
      name: '测试',
      shares: 100,
      costPrice: 10,
      lastPrice: 10,
      stopPrice: 9.2,
      targetPrice: 12.5,
    );
    expect(positionPriceAlerts(p, 9.1).single, contains('跌破止损价'));
    expect(positionPriceAlerts(p, 12.6).single, contains('达到止盈价'));
    expect(positionPriceAlerts(p, 10.5), isEmpty);
    // 未设置止损止盈或收盘价缺失时不提醒
    final none = Position(
        code: '600000.SH', name: '测试', shares: 100, costPrice: 8, lastPrice: 8);
    expect(positionPriceAlerts(none, 5.0), isEmpty);
    expect(positionPriceAlerts(p, 0), isEmpty);
  });

  test('按预演仓位上限与真实可用现金计算可买股数', () {
    final p = planByCap(
        totalAssets: 100000, cash: 100000, capPct: 20, price: 13.46);
    expect(p.budget, 20000);
    expect(p.shares, 1400);
    expect(p.value, closeTo(18844, 0.001));
    expect(p.positionPct, closeTo(18.844, 0.001));
    expect(p.cappedByCash, isFalse);
    // 可用现金不足时按现金截断
    final q = planByCap(totalAssets: 100000, cash: 5000, capPct: 20, price: 10);
    expect(q.cappedByCash, isTrue);
    expect(q.budget, 5000);
    expect(q.shares, 500);
    // 回避（0 成）/ 价格缺失 / 不足 100 股 → 0 股
    expect(
        planByCap(totalAssets: 100000, cash: 100000, capPct: 0, price: 10)
            .shares,
        0);
    expect(
        planByCap(totalAssets: 100000, cash: 100000, capPct: 20, price: 0)
            .shares,
        0);
    expect(
        planByCap(totalAssets: 100000, cash: 1000, capPct: 20, price: 50)
            .shares,
        0);
  });
}
