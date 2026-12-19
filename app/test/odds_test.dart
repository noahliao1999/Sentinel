import 'package:flutter_test/flutter_test.dart';

import 'package:app/features/quant/odds_models.dart';

void main() {
  test('出手胜率报告解析与样本充足统计', () {
    final report = SignalOddsReport.fromJson({
      'as_of': '2026-12-18',
      'lookback_start': '2023-12-20',
      'lookback_end': '2026-12-18',
      'min_samples': 5,
      'candidate_count': 3,
      'candidates': [
        {
          'ts_code': '000037.SZ',
          'signal_count': 12,
          'win_rate_pct': 100.0,
          'avg_return_pct': 8.64,
          'avg_win_pct': 8.64,
          'avg_loss_pct': 0.0,
          'profit_factor': null,
          'recent': [
            {
              'signal_day': '2025-02-07',
              'sell_day': '2025-02-21',
              'pnl_pct': 3.97,
              'exit_reason': '到期',
            },
          ],
          'sample_warning': false,
        },
        {
          'ts_code': '600001.SH',
          'signal_count': 8,
          'win_rate_pct': 55.0,
          'avg_return_pct': 1.2,
          'avg_win_pct': 4.0,
          'avg_loss_pct': 2.4,
          'profit_factor': 1.67,
          'recent': [],
          'sample_warning': false,
        },
        {
          'ts_code': '002376.SZ',
          'signal_count': 4,
          'win_rate_pct': 50.0,
          'avg_return_pct': -1.2,
          'avg_win_pct': 3.0,
          'avg_loss_pct': 5.4,
          'profit_factor': 0.56,
          'recent': [],
          'sample_warning': true,
        },
      ],
    });

    expect(report.asOf, '2026-12-18');
    expect(report.candidateCount, 3);
    expect(report.candidates.length, 3);
    expect(report.solidCount, 2);

    final strong = report.candidates[0];
    expect(strong.profitFactor, isNull);
    expect(strong.recent.single.pnlPct, 3.97);
    expect(strong.recent.single.signalDay, '2025-02-07');
    expect(oddsVerdict(strong), OddsVerdict.solidGood);

    expect(oddsVerdict(report.candidates[1]), OddsVerdict.solidMid);
    expect(oddsVerdict(report.candidates[2]), OddsVerdict.warn);
    expect(oddsVerdictText(OddsVerdict.warn), '样本太少，仅供参考');
  });
}
