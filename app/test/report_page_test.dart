import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/core/api_client.dart';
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

  test('滑点敏感性模型解析', () {
    final res = SensitivityResult.fromJson({
      'base_slippage_pct': 0.05,
      'note': '仅改变滑点',
      'scenarios': [
        {
          'slippage_pct': 0.0,
          'total_return_pct': 30.0,
          'annualized_return_pct': 10.0,
          'max_drawdown_pct': 8.0,
          'trade_count': 9,
          'win_rate_pct': 55.6,
          'sharpe_ratio': 0.6,
        },
        {
          'slippage_pct': 0.5,
          'total_return_pct': 22.0,
          'annualized_return_pct': 7.5,
          'max_drawdown_pct': 9.0,
          'trade_count': 9,
          'win_rate_pct': 44.4,
          'sharpe_ratio': 0.45,
        },
      ],
    });
    expect(res.scenarios.length, 2);
    expect(res.baseSlippagePct, 0.05);
    expect(res.scenarios.first.tradeCount, 9);
    expect(res.scenarios.last.totalReturnPct, 22.0);
  });

  testWidgets('报告页按需运行滑点敏感性并展示各档结果', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var requested = 0;
    final client = MockClient((request) async {
      expect(request.url.path, '/api/v1/backtest/sensitivity');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['start'], '2025-01-01');
      expect(body['params'], contains('trend'));
      requested++;
      return http.Response(
        jsonEncode({
          'base_slippage_pct': 0.05,
          'note': '仅改变滑点重跑撮合',
          'scenarios': [
            {
              'slippage_pct': 0.0,
              'total_return_pct': 30.0,
              'annualized_return_pct': 10.0,
              'max_drawdown_pct': 8.0,
              'trade_count': 9,
              'win_rate_pct': 55.6,
              'sharpe_ratio': 0.6,
            },
            {
              'slippage_pct': 0.05,
              'total_return_pct': 28.5,
              'annualized_return_pct': 9.5,
              'max_drawdown_pct': 8.2,
              'trade_count': 9,
              'win_rate_pct': 55.6,
              'sharpe_ratio': 0.57,
            },
            {
              'slippage_pct': 0.5,
              'total_return_pct': 22.0,
              'annualized_return_pct': 7.5,
              'max_drawdown_pct': 9.0,
              'trade_count': 9,
              'win_rate_pct': 44.4,
              'sharpe_ratio': 0.45,
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final report = BacktestReport.fromJson({
      'metrics': {
        'total_return_pct': 28.5,
        'win_rate_pct': 55.6,
        'max_drawdown_pct': 8.2,
        'trade_count': 9,
        'initial_cash': 1000000.0,
        'final_equity': 1285000.0,
      },
      'equity_curve': [],
      'trades': [],
    });
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: ReportPage(
        report: report,
        api: ApiClient(
            baseUrl: 'http://127.0.0.1:8002', client: client),
        start: '2025-01-01',
        end: '2025-12-31',
        params: const {
          'trend': {'ma_window': 20},
        },
      ),
    ));
    expect(find.text('滑点敏感性'), findsOneWidget);
    expect(find.text('运行滑点敏感性'), findsOneWidget);

    await tester.tap(find.text('运行滑点敏感性'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(requested, 1);
    expect(find.text('0.05%（默认）'), findsOneWidget);
    expect(find.text('0.50%'), findsOneWidget);
    expect(find.text('+30.00%'), findsOneWidget);
    expect(find.text('仅改变滑点重跑撮合'), findsOneWidget);
  });
}
