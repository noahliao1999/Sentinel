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

/// 单年数据概况（来自 /api/v1/data/status 的 summary.files）。
class DataYearInfo {
  const DataYearInfo({
    required this.year,
    required this.rows,
    required this.stocks,
    required this.tradingDays,
    required this.start,
    required this.end,
    required this.sizeBytes,
  });

  final int year;
  final int rows;
  final int stocks;
  final int tradingDays;
  final String? start;
  final String? end;
  final int sizeBytes;

  factory DataYearInfo.fromJson(Map<String, dynamic> json) => DataYearInfo(
        year: asInt(json['year']),
        rows: asInt(json['rows']),
        stocks: asInt(json['stocks']),
        tradingDays: asInt(json['trading_days']),
        start: json['start']?.toString(),
        end: json['end']?.toString(),
        sizeBytes: asInt(json['size_bytes']),
      );
}

/// 本机已有日线数据的概况：回答"现在有哪些数据"，也是拉取弹窗的数据源。
class DataSummary {
  const DataSummary({
    required this.hasData,
    required this.years,
    required this.start,
    required this.end,
    required this.tradingDays,
    required this.rows,
    required this.stocks,
    required this.sizeBytes,
    required this.files,
  });

  final bool hasData;
  final List<int> years;
  final String? start;
  final String? end;
  final int tradingDays;
  final int rows;
  final int stocks;
  final int sizeBytes;
  final List<DataYearInfo> files;

  factory DataSummary.fromJson(Map<String, dynamic> json) {
    final files = ((json['files'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => DataYearInfo.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    return DataSummary(
      hasData: json['has_data'] as bool? ?? files.isNotEmpty,
      years: ((json['years'] as List?) ?? const [])
          .map((e) => asInt(e))
          .where((e) => e > 0)
          .toList(),
      start: json['start']?.toString(),
      end: json['end']?.toString(),
      tradingDays: asInt(json['trading_days']),
      rows: asInt(json['rows']),
      stocks: asInt(json['stocks']),
      sizeBytes: asInt(json['size_bytes']),
      files: files,
    );
  }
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
    this.holdDays = 0,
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
  final int holdDays;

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
        holdDays: asInt(json['hold_days']),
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
    this.annualizedReturnPct = 0,
    this.annualizedVolatilityPct = 0,
    this.sharpeRatio = 0,
    this.calmarRatio = 0,
    this.maxDrawdownDays = 0,
    this.profitFactor,
    this.payoffRatio,
    this.avgWinPct = 0,
    this.avgLossPct = 0,
    this.expectancyPct = 0,
    this.avgHoldDays = 0,
    this.maxConsecutiveLosses = 0,
  });

  final double totalReturnPct;
  final double winRatePct;
  final double maxDrawdownPct;
  final int tradeCount;
  final double initialCash;
  final double finalEquity;
  final double annualizedReturnPct;
  final double annualizedVolatilityPct;
  final double sharpeRatio;
  final double calmarRatio;
  final int maxDrawdownDays;
  final double? profitFactor;
  final double? payoffRatio;
  final double avgWinPct;
  final double avgLossPct;
  final double expectancyPct;
  final double avgHoldDays;
  final int maxConsecutiveLosses;

  factory BacktestMetrics.fromJson(Map<String, dynamic> json) => BacktestMetrics(
        totalReturnPct: asDouble(json['total_return_pct']),
        winRatePct: asDouble(json['win_rate_pct']),
        maxDrawdownPct: asDouble(json['max_drawdown_pct']),
        tradeCount: asInt(json['trade_count']),
        initialCash: asDouble(json['initial_cash']),
        finalEquity: asDouble(json['final_equity']),
        annualizedReturnPct: asDouble(json['annualized_return_pct']),
        annualizedVolatilityPct: asDouble(json['annualized_volatility_pct']),
        sharpeRatio: asDouble(json['sharpe_ratio']),
        calmarRatio: asDouble(json['calmar_ratio']),
        maxDrawdownDays: asInt(json['max_drawdown_days']),
        profitFactor: json['profit_factor'] == null
            ? null
            : asDouble(json['profit_factor']),
        payoffRatio:
            json['payoff_ratio'] == null ? null : asDouble(json['payoff_ratio']),
        avgWinPct: asDouble(json['avg_win_pct']),
        avgLossPct: asDouble(json['avg_loss_pct']),
        expectancyPct: asDouble(json['expectancy_pct']),
        avgHoldDays: asDouble(json['avg_hold_days']),
        maxConsecutiveLosses: asInt(json['max_consecutive_losses']),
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

class MonthlyReturn {
  MonthlyReturn({
    required this.month,
    required this.returnPct,
    required this.equity,
  });

  final String month;
  final double returnPct;
  final double equity;

  factory MonthlyReturn.fromJson(Map<String, dynamic> json) => MonthlyReturn(
        month: json['month']?.toString() ?? '',
        returnPct: asDouble(json['return_pct']),
        equity: asDouble(json['equity']),
      );
}

class SensitivityRow {
  SensitivityRow({
    required this.slippagePct,
    required this.totalReturnPct,
    required this.annualizedReturnPct,
    required this.maxDrawdownPct,
    required this.tradeCount,
    required this.winRatePct,
    required this.sharpeRatio,
  });

  final double slippagePct;
  final double totalReturnPct;
  final double annualizedReturnPct;
  final double maxDrawdownPct;
  final int tradeCount;
  final double winRatePct;
  final double sharpeRatio;

  factory SensitivityRow.fromJson(Map<String, dynamic> json) => SensitivityRow(
        slippagePct: asDouble(json['slippage_pct']),
        totalReturnPct: asDouble(json['total_return_pct']),
        annualizedReturnPct: asDouble(json['annualized_return_pct']),
        maxDrawdownPct: asDouble(json['max_drawdown_pct']),
        tradeCount: asInt(json['trade_count']),
        winRatePct: asDouble(json['win_rate_pct']),
        sharpeRatio: asDouble(json['sharpe_ratio']),
      );
}

class SensitivityResult {
  SensitivityResult({
    required this.scenarios,
    required this.baseSlippagePct,
    required this.note,
  });

  final List<SensitivityRow> scenarios;
  final double baseSlippagePct;
  final String note;

  factory SensitivityResult.fromJson(Map<String, dynamic> json) =>
      SensitivityResult(
        scenarios: ((json['scenarios'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => SensitivityRow.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        baseSlippagePct: asDouble(json['base_slippage_pct'], 0.05),
        note: json['note']?.toString() ?? '',
      );
}

class BacktestReport {
  BacktestReport({
    required this.metrics,
    required this.equityCurve,
    required this.trades,
    this.benchmark,
    this.equalWeight,
    this.monthlyReturns = const [],
  });

  final BacktestMetrics metrics;
  final List<EquityPoint> equityCurve;
  final List<TradeRow> trades;
  final BenchmarkInfo? benchmark;
  final BenchmarkInfo? equalWeight;
  final List<MonthlyReturn> monthlyReturns;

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
        equalWeight: json['equal_weight'] == null
            ? null
            : BenchmarkInfo.fromJson(
                Map<String, dynamic>.from(json['equal_weight'] as Map)),
        monthlyReturns: ((json['monthly_returns'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => MonthlyReturn.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}
