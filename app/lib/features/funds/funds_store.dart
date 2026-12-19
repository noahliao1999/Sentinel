import 'dart:convert';

import '../../core/local_store.dart';
import 'funds_models.dart';

class FundStore {
  FundStore(this._store);

  final LocalStore _store;
  static const key = 'app.funds.v1';

  late FundAccount account;

  Future<void> load() async {
    final raw = _store.readString(key);
    if (raw == null || raw.isEmpty) {
      account = FundAccount();
      await save();
      return;
    }
    try {
      account = FundAccount.fromJson(
          Map<String, dynamic>.from(jsonDecode(raw) as Map));
    } catch (_) {
      account = FundAccount();
    }
  }

  Future<void> save() => _store.writeString(key, jsonEncode(account.toJson()));

  Future<void> updateAccount({double? initialCash, double? cash}) async {
    if (initialCash != null) account.initialCash = initialCash;
    if (cash != null) account.cash = cash;
    await save();
  }

  Future<void> addPosition(Position position) async {
    account.positions.removeWhere((p) => p.code == position.code);
    account.positions.add(position);
    await save();
  }

  Future<void> updatePosition(String code, Position position) async {
    final index = account.positions.indexWhere((p) => p.code == code);
    if (index < 0) return;
    account.positions[index] = position;
    await save();
  }

  Future<void> removePosition(String code) async {
    account.positions.removeWhere((p) => p.code == code);
    await save();
  }

  /// 记一笔交易会同步调整可用资金与持仓，流水只增不删。
  Future<void> addTrade(TradeRecord input) async {
    final amount = input.price * input.shares;
    final costIndex =
        account.positions.indexWhere((p) => p.code == input.code);
    final double realized = input.isBuy
        ? 0
        : (costIndex >= 0
            ? (input.price - account.positions[costIndex].costPrice) *
                    input.shares -
                input.fee
            : -input.fee);
    final trade = input.copyWith(realizedPnl: realized);
    if (trade.isBuy) {
      account.cash -= amount + trade.fee;
      final index =
          account.positions.indexWhere((p) => p.code == trade.code);
      if (index < 0) {
        account.positions.add(Position(
          code: trade.code,
          name: trade.name,
          shares: trade.shares,
          costPrice: trade.price,
          lastPrice: trade.price,
        ));
      } else {
        final old = account.positions[index];
        final totalShares = old.shares + trade.shares;
        final avg = (old.costPrice * old.shares + amount) / totalShares;
        account.positions[index] = Position(
          code: old.code,
          name: trade.name.isEmpty ? old.name : trade.name,
          shares: totalShares,
          costPrice: avg,
          lastPrice: old.lastPrice,
          stopPrice: old.stopPrice,
          targetPrice: old.targetPrice,
        );
      }
    } else {
      account.cash += amount - trade.fee;
      final index =
          account.positions.indexWhere((p) => p.code == trade.code);
      if (index >= 0) {
        final old = account.positions[index];
        final remaining = old.shares - trade.shares;
        if (remaining <= 0) {
          account.positions.removeAt(index);
        } else {
          account.positions[index] = Position(
            code: old.code,
            name: old.name,
            shares: remaining,
            costPrice: old.costPrice,
            lastPrice: old.lastPrice,
            stopPrice: old.stopPrice,
            targetPrice: old.targetPrice,
          );
        }
      }
    }
    account.trades.insert(0, trade);
    await save();
  }

  /// 用本地日线收盘价批量刷新持仓最新价；返回实际更新的持仓数。
  Future<int> updateLatestPrices(
    Map<String, double> prices, {
    Map<String, String>? names,
  }) async {
    var updated = 0;
    for (var i = 0; i < account.positions.length; i++) {
      final p = account.positions[i];
      final price = prices[p.code.trim()];
      if (price == null || price <= 0) continue;
      final fresh = (names?[p.code.trim()] ?? '').trim();
      account.positions[i] = Position(
        code: p.code,
        name: fresh.isEmpty ? p.name : fresh,
        shares: p.shares,
        costPrice: p.costPrice,
        lastPrice: price,
        stopPrice: p.stopPrice,
        targetPrice: p.targetPrice,
      );
      updated++;
    }
    if (updated > 0) await save();
    return updated;
  }

  /// 导出可读 JSON（账户 + 持仓 + 流水），用于备份或换机迁移。
  String exportJson() =>
      const JsonEncoder.withIndent('  ').convert(account.toJson());

  /// 从导出的 JSON 恢复；结构不合法时返回 false 且不改动当前数据。
  Future<bool> importJson(String raw) async {
    try {
      final decoded = jsonDecode(raw.trim());
      if (decoded is! Map) return false;
      final obj = Map<String, dynamic>.from(decoded);
      if (!obj.containsKey('initialCash') || !obj.containsKey('positions')) {
        return false;
      }
      account = FundAccount.fromJson(obj);
      await save();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> reset() async {
    account = FundAccount();
    await save();
  }
}
