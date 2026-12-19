import '../../core/format.dart';

/// 一次历史信号的模拟结果（与后端 OutcomeItem 对应）。
class OddsOutcome {
  OddsOutcome({
    required this.signalDay,
    required this.sellDay,
    required this.pnlPct,
    required this.exitReason,
  });

  final String signalDay;
  final String sellDay;
  final double pnlPct;
  final String exitReason;

  factory OddsOutcome.fromJson(Map<String, dynamic> json) => OddsOutcome(
        signalDay: dateLabel(json['signal_day']),
        sellDay: dateLabel(json['sell_day']),
        pnlPct: asDouble(json['pnl_pct']),
        exitReason: json['exit_reason']?.toString() ?? '',
      );
}

/// 今日候选股的历史同类信号胜率（与后端 CandidateOddsItem 对应）。
class CandidateOdds {
  CandidateOdds({
    required this.tsCode,
    required this.signalCount,
    required this.winRatePct,
    required this.avgReturnPct,
    required this.avgWinPct,
    required this.avgLossPct,
    required this.profitFactor,
    required this.recent,
    required this.sampleWarning,
    this.winRateCiLowPct = 0,
    this.winRateCiHighPct = 100,
    this.expectancyPct = 0,
    this.avgHoldDays = 0,
  });

  final String tsCode;
  final int signalCount;
  final double winRatePct;
  final double avgReturnPct;
  final double avgWinPct;
  final double avgLossPct;
  final double? profitFactor; // null = 全胜（没有亏损样本）
  final List<OddsOutcome> recent;
  final bool sampleWarning;
  final double winRateCiLowPct;
  final double winRateCiHighPct;
  final double expectancyPct;
  final double avgHoldDays;

  factory CandidateOdds.fromJson(Map<String, dynamic> json) => CandidateOdds(
        tsCode: json['ts_code']?.toString() ?? '',
        signalCount: asInt(json['signal_count']),
        winRatePct: asDouble(json['win_rate_pct']),
        avgReturnPct: asDouble(json['avg_return_pct']),
        avgWinPct: asDouble(json['avg_win_pct']),
        avgLossPct: asDouble(json['avg_loss_pct']),
        profitFactor:
            json['profit_factor'] == null ? null : asDouble(json['profit_factor']),
        recent: ((json['recent'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => OddsOutcome.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        sampleWarning: json['sample_warning'] as bool? ?? false,
        winRateCiLowPct: asDouble(json['win_rate_ci_low_pct']),
        winRateCiHighPct: asDouble(json['win_rate_ci_high_pct'], 100),
        expectancyPct: asDouble(json['expectancy_pct']),
        avgHoldDays: asDouble(json['avg_hold_days']),
      );
}

/// 出手胜率报告（与后端 SignalOddsReport 对应）。
class SignalOddsReport {
  SignalOddsReport({
    required this.asOf,
    required this.lookbackStart,
    required this.lookbackEnd,
    required this.minSamples,
    required this.candidateCount,
    required this.candidates,
    this.baselineWinRatePct = 0,
    this.baselineCount = 0,
    this.baselineExpectancyPct = 0,
  });

  final String asOf;
  final String lookbackStart;
  final String lookbackEnd;
  final int minSamples;
  final int candidateCount;
  final List<CandidateOdds> candidates;
  final double baselineWinRatePct;
  final int baselineCount;
  final double baselineExpectancyPct;

  /// 样本充足（未触发 sample_warning）的候选数量。
  int get solidCount => candidates.where((c) => !c.sampleWarning).length;

  factory SignalOddsReport.fromJson(Map<String, dynamic> json) =>
      SignalOddsReport(
        asOf: dateLabel(json['as_of']),
        lookbackStart: dateLabel(json['lookback_start']),
        lookbackEnd: dateLabel(json['lookback_end']),
        minSamples: asInt(json['min_samples']),
        candidateCount: asInt(json['candidate_count']),
        candidates: ((json['candidates'] as List?) ?? [])
            .whereType<Map>()
            .map((e) => CandidateOdds.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        baselineWinRatePct: asDouble(json['baseline_win_rate_pct']),
        baselineCount: asInt(json['baseline_count']),
        baselineExpectancyPct: asDouble(json['baseline_expectancy_pct']),
      );
}

/// 大白话结论，与 H5 的 verdict 判定保持一致。
enum OddsVerdict { solidGood, solidMid, solidBad, warn }

OddsVerdict oddsVerdict(CandidateOdds c) {
  if (c.sampleWarning) return OddsVerdict.warn;
  if (c.winRatePct >= 60 && (c.profitFactor == null || c.profitFactor! >= 1.2)) {
    return OddsVerdict.solidGood;
  }
  if (c.winRatePct >= 50) return OddsVerdict.solidMid;
  return OddsVerdict.solidBad;
}

String oddsVerdictText(OddsVerdict v) => switch (v) {
      OddsVerdict.solidGood => '历史赢面较高',
      OddsVerdict.solidMid => '赢面一般',
      OddsVerdict.solidBad => '历史赢面偏低',
      OddsVerdict.warn => '样本太少，仅供参考',
    };
