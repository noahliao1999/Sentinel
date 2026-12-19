import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:app/core/app_theme.dart';
import 'package:app/features/quant/quant_models.dart';
import 'package:app/features/quant/report_page.dart';

void main() {
  test('报告模型解析月度收益', () {
    final report = BacktestReport.fromJson({
      'metrics': {
        'total_return_pct': 12.5,
        'win_rate_pct': 60.0,
        'max_drawdown_pct': 8.0,
        'trade_count': 5,
        'initial_cash': 1000000.0,
        'final_equity': 1125000.0,
      },
      'equity_curve': [],
      'trades': [],
      'monthly_returns': [
        {'month': '2025-01', 'return_pct': 5.0, 'equity': 1050000.0},
        {'month': '2025-02', 'return_pct': -2.5, 'equity': 1023750.0},
      ],
    });
    expect(report.monthlyReturns.length, 2);
    expect(report.monthlyReturns.first.month, '2025-01');
    expect(report.monthlyReturns.last.returnPct, -2.5);
  });

  testWidgets('报告页展示月度收益红涨绿跌', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final report = BacktestReport.fromJson({
      'metrics': {
        'total_return_pct': 12.5,
        'win_rate_pct': 60.0,
        'max_drawdown_pct': 8.0,
        'trade_count': 5,
        'initial_cash': 1000000.0,
        'final_equity': 1125000.0,
      },
      'equity_curve': [
        {'day': '2025-01-02', 'equity': 1000000.0},
        {'day': '2025-02-28', 'equity': 1125000.0},
      ],
      'trades': [],
      'monthly_returns': [
        {'month': '2025-01', 'return_pct': 5.0, 'equity': 1050000.0},
        {'month': '2025-02', 'return_pct': -2.5, 'equity': 1023750.0},
      ],
    });
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: ReportPage(report: report),
    ));
    expect(find.text('月度收益'), findsOneWidget);
    expect(find.text('2025-01'), findsOneWidget);
    expect(find.text('+5.00%'), findsOneWidget);
    expect(find.text('-2.50%'), findsOneWidget);
  });
}
