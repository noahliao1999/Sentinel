import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:app/core/local_store.dart';
import 'package:app/features/funds/funds_models.dart';
import 'package:app/features/funds/funds_store.dart';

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
}
