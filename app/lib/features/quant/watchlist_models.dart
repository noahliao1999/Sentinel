import '../../core/format.dart';

/// 统一的参考价位口径（与后端 WatchLevelsItem 对应）。
class WatchLevels {
  WatchLevels({
    required this.entryNote,
    required this.stopLossPct,
    required this.takeProfitPct,
    required this.trailingStopPct,
    required this.maxHoldDays,
    required this.positionSizePct,
    required this.exitOnSupportBreak,
    required this.supportWindow,
    required this.resistanceWindow,
    required this.maWindow,
    required this.gainWindow,
    required this.drawdownWindow,
    required this.minAmountWan,
  });

  final String entryNote;
  final double stopLossPct;
  final double takeProfitPct;
  final double trailingStopPct;
  final int maxHoldDays;
  final double positionSizePct;
  final bool exitOnSupportBreak;
  final int supportWindow;
  final int resistanceWindow;
  final int maWindow;
  final int gainWindow;
  final int drawdownWindow;
  final double minAmountWan;

  factory WatchLevels.fromJson(Map<String, dynamic> json) => WatchLevels(
        entryNote: json['entry_note']?.toString() ?? '',
        stopLossPct: asDouble(json['stop_loss_pct']),
        takeProfitPct: asDouble(json['take_profit_pct']),
        trailingStopPct: asDouble(json['trailing_stop_pct']),
        maxHoldDays: asInt(json['max_hold_days']),
        positionSizePct: asDouble(json['position_size_pct'], 100),
        exitOnSupportBreak: json['exit_on_support_break'] as bool? ?? false,
        supportWindow: asInt(json['support_window'], 20),
        resistanceWindow: asInt(json['resistance_window'], 20),
        maWindow: asInt(json['ma_window'], 20),
        gainWindow: asInt(json['gain_window'], 20),
        drawdownWindow: asInt(json['drawdown_window']),
        minAmountWan: asDouble(json['min_amount_wan']),
      );
}

/// 一只下一交易日要关注的票（与后端 WatchItemSchema 对应）。
class WatchItem {
  WatchItem({
    required this.tsCode,
    required this.name,
    required this.industry,
    required this.close,
    required this.pctChg,
    required this.amountWan,
    required this.drawdownPct,
    required this.gainPct,
    required this.maValue,
    required this.maDevPct,
    required this.support,
    required this.resistance,
    required this.stopPrice,
    required this.takePrice,
    required this.sealedUp,
    required this.signalCount,
    required this.winRatePct,
    required this.winRateCiLowPct,
    required this.winRateCiHighPct,
    required this.expectancyPct,
    required this.profitFactor,
    required this.avgHoldDays,
    required this.sampleWarning,
    required this.grade,
    required this.gradeText,
    required this.gradeReason,
    required this.reasons,
  });

  final String tsCode;
  final String name;
  final String industry;
  final double close;
  final double? pctChg;
  final double? amountWan;
  final double? drawdownPct;
  final double? gainPct;
  final double? maValue;
  final double? maDevPct;
  final double? support;
  final double? resistance;
  final double? stopPrice;
  final double? takePrice;
  final bool sealedUp;
  final int signalCount;
  final double winRatePct;
  final double winRateCiLowPct;
  final double winRateCiHighPct;
  final double expectancyPct;
  final double? profitFactor;
  final double avgHoldDays;
  final bool sampleWarning;
  final String grade; // focus / watch / observe
  final String gradeText;
  final String gradeReason;
  final List<String> reasons;

  bool get isFocus => grade == 'focus';
  bool get isWatch => grade == 'watch';

  factory WatchItem.fromJson(Map<String, dynamic> json) => WatchItem(
        tsCode: json['ts_code']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        industry: json['industry']?.toString() ?? '',
        close: asDouble(json['close']),
        pctChg: _nullableDouble(json['pct_chg']),
        amountWan: _nullableDouble(json['amount_wan']),
        drawdownPct: _nullableDouble(json['drawdown_pct']),
        gainPct: _nullableDouble(json['gain_pct']),
        maValue: _nullableDouble(json['ma_value']),
        maDevPct: _nullableDouble(json['ma_dev_pct']),
        support: _nullableDouble(json['support']),
        resistance: _nullableDouble(json['resistance']),
        stopPrice: _nullableDouble(json['stop_price']),
        takePrice: _nullableDouble(json['take_price']),
        sealedUp: json['sealed_up'] as bool? ?? false,
        signalCount: asInt(json['signal_count']),
        winRatePct: asDouble(json['win_rate_pct']),
        winRateCiLowPct: asDouble(json['win_rate_ci_low_pct']),
        winRateCiHighPct: asDouble(json['win_rate_ci_high_pct'], 100),
        expectancyPct: asDouble(json['expectancy_pct']),
        profitFactor:
            json['profit_factor'] == null ? null : asDouble(json['profit_factor']),
        avgHoldDays: asDouble(json['avg_hold_days']),
        sampleWarning: json['sample_warning'] as bool? ?? false,
        grade: json['grade']?.toString() ?? 'observe',
        gradeText: json['grade_text']?.toString() ?? '观察',
        gradeReason: json['grade_reason']?.toString() ?? '',
        reasons: ((json['reasons'] as List?) ?? const [])
            .map((e) => e.toString())
            .toList(),
      );
}

/// 量化选股报告：目标日收盘后的下一交易日关注池（与后端 WatchlistReport 对应）。
class WatchlistReport {
  WatchlistReport({
    required this.asOf,
    required this.lookbackStart,
    required this.lookbackEnd,
    required this.minSamples,
    required this.regimeEnabled,
    required this.regimeOk,
    required this.regimeMaWindow,
    required this.regimeNote,
    required this.levels,
    required this.total,
    required this.focusCount,
    required this.watchCount,
    required this.observeCount,
    required this.solidCount,
    required this.poolCount,
    required this.items,
    required this.baselineWinRatePct,
    required this.baselineCount,
    required this.baselineExpectancyPct,
    required this.note,
  });

  final String asOf;
  final String lookbackStart;
  final String lookbackEnd;
  final int minSamples;
  final bool regimeEnabled;
  final bool regimeOk;
  final int regimeMaWindow;
  final String regimeNote;
  final WatchLevels levels;
  final int total;
  final int focusCount;
  final int watchCount;
  final int observeCount;
  final int solidCount;

  /// 关注池 = 重点 + 关注（初筛通过但赢面未达标的「观察」不纳入）。
  final int poolCount;
  final List<WatchItem> items;
  final double baselineWinRatePct;
  final int baselineCount;
  final double baselineExpectancyPct;
  final String note;

  factory WatchlistReport.fromJson(Map<String, dynamic> json) {
    final counts = Map<String, dynamic>.from(json['counts'] as Map? ?? {});
    return WatchlistReport(
      asOf: dateLabel(json['as_of']),
      lookbackStart: dateLabel(json['lookback_start']),
      lookbackEnd: dateLabel(json['lookback_end']),
      minSamples: asInt(json['min_samples'], 5),
      regimeEnabled: json['regime_enabled'] as bool? ?? false,
      regimeOk: json['regime_ok'] as bool? ?? true,
      regimeMaWindow: asInt(json['regime_ma_window'], 20),
      regimeNote: json['regime_note']?.toString() ?? '',
      levels: WatchLevels.fromJson(
          Map<String, dynamic>.from(json['levels'] as Map? ?? {})),
      total: asInt(counts['total']),
      focusCount: asInt(counts['focus']),
      watchCount: asInt(counts['watch']),
      observeCount: asInt(counts['observe']),
      solidCount: asInt(counts['solid']),
      poolCount: counts['pool'] == null
          ? asInt(counts['focus']) + asInt(counts['watch'])
          : asInt(counts['pool']),
      items: ((json['items'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => WatchItem.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      baselineWinRatePct: asDouble(json['baseline_win_rate_pct']),
      baselineCount: asInt(json['baseline_count']),
      baselineExpectancyPct: asDouble(json['baseline_expectancy_pct']),
      note: json['note']?.toString() ?? '',
    );
  }
}

double? _nullableDouble(dynamic value) {
  if (value == null) return null;
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value);
  return null;
}
