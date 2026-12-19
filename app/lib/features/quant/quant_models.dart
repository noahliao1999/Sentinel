import '../../core/format.dart';

class StrategyField {
  StrategyField({
    required this.key,
    required this.label,
    required this.type,
    required this.value,
  });

  final String key;
  final String label;
  final String type;
  dynamic value;

  factory StrategyField.fromJson(Map<String, dynamic> json) => StrategyField(
        key: json['key'] as String? ?? '',
        label: json['label'] as String? ?? '',
        type: json['type'] as String? ?? 'float',
        value: json['value'],
      );
}

class StrategyGroup {
  StrategyGroup({required this.key, required this.name, required this.fields});

  final String key;
  final String name;
  final List<StrategyField> fields;

  factory StrategyGroup.fromJson(Map<String, dynamic> json) => StrategyGroup(
        key: json['key'] as String? ?? '',
        name: json['name'] as String? ?? '',
        fields: ((json['fields'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => StrategyField.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

/// 把界面上的分组参数还原成后端 StrategyParams 结构。
Map<String, dynamic> buildParams(List<StrategyGroup> groups) => {
      for (final group in groups)
        group.key: {
          for (final field in group.fields) field.key: field.value,
        },
    };

class EquityPoint {
  EquityPoint({required this.day, required this.equity});

  final DateTime day;
  final double equity;

  factory EquityPoint.fromJson(Map<String, dynamic> json) => EquityPoint(
        day: DateTime.tryParse(json['day']?.toString() ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0),
        equity: asDouble(json['equity']),
      );
}

class TradeRow {
  TradeRow({
    required this.code,
    required this.buyDate,
    required this.sellDate,
    required this.buyPrice,
    required this.sellPrice,
    required this.shares,
    required this.pnl,
    required this.pnlPct,
    required this.exitReason,
  });

  final String code;
  final String buyDate;
  final String sellDate;
  final double buyPrice;
  final double sellPrice;
  final int shares;
  final double pnl;
  final double pnlPct;
  final String exitReason;

  factory TradeRow.fromJson(Map<String, dynamic> json) => TradeRow(
        code: json['ts_code']?.toString() ?? '',
        buyDate: dateLabel(json['buy_date']),
        sellDate: dateLabel(json['sell_date']),
        buyPrice: asDouble(json['buy_price']),
        sellPrice: asDouble(json['sell_price']),
        shares: asInt(json['shares']),
        pnl: asDouble(json['pnl']),
        pnlPct: asDouble(json['pnl_pct']),
        exitReason: json['exit_reason']?.toString() ?? '',
      );
}

class BacktestMetrics {
  BacktestMetrics({
    required this.totalReturnPct,
    required this.winRatePct,
    required this.maxDrawdownPct,
    required this.tradeCount,
    required this.initialCash,
    required this.finalEquity,
  });

  final double totalReturnPct;
  final double winRatePct;
  final double maxDrawdownPct;
  final int tradeCount;
  final double initialCash;
  final double finalEquity;

  factory BacktestMetrics.fromJson(Map<String, dynamic> json) => BacktestMetrics(
        totalReturnPct: asDouble(json['total_return_pct']),
        winRatePct: asDouble(json['win_rate_pct']),
        maxDrawdownPct: asDouble(json['max_drawdown_pct']),
        tradeCount: asInt(json['trade_count']),
        initialCash: asDouble(json['initial_cash']),
        finalEquity: asDouble(json['final_equity']),
      );
}

class BenchmarkInfo {
  BenchmarkInfo({
    required this.benchmarkReturnPct,
    required this.strategyReturnPct,
    required this.outperformed,
    required this.excessPct,
  });

  final double benchmarkReturnPct;
  final double strategyReturnPct;
  final bool outperformed;
  final double excessPct;

  factory BenchmarkInfo.fromJson(Map<String, dynamic> json) => BenchmarkInfo(
        benchmarkReturnPct: asDouble(json['benchmark_return_pct']),
        strategyReturnPct: asDouble(json['strategy_return_pct']),
        outperformed: json['outperformed'] as bool? ?? false,
        excessPct: asDouble(json['excess_pct']),
      );
}

class BacktestReport {
  BacktestReport({
    required this.metrics,
    required this.equityCurve,
    required this.trades,
    this.benchmark,
  });

  final BacktestMetrics metrics;
  final List<EquityPoint> equityCurve;
  final List<TradeRow> trades;
  final BenchmarkInfo? benchmark;

  factory BacktestReport.fromJson(Map<String, dynamic> json) => BacktestReport(
        metrics: BacktestMetrics.fromJson(
            Map<String, dynamic>.from(json['metrics'] as Map? ?? {})),
        equityCurve: ((json['equity_curve'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => EquityPoint.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        trades: ((json['trades'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => TradeRow.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        benchmark: json['benchmark'] == null
            ? null
            : BenchmarkInfo.fromJson(
                Map<String, dynamic>.from(json['benchmark'] as Map)),
      );
}
