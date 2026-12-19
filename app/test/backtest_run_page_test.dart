import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/core/api_client.dart';
import 'package:app/core/app_theme.dart';
import 'package:app/features/quant/backtest_run_page.dart';

void main() {
  testWidgets('回测运行页：实时展示日志，完成后显示摘要与查看报告入口', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final client = MockClient((request) async {
      if (request.url.path.endsWith('/backtest/start')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['start'], '2025-01-01');
        expect(body['end'], '2025-12-31');
        expect(body['params'], contains('trend'));
        return http.Response(
          jsonEncode({'task_id': 't1'}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path.endsWith('/backtest/status/t1')) {
        return http.Response(
          jsonEncode({
            'task_id': 't1',
            'status': 'done',
            'done': 3,
            'total': 3,
            'message': '回测完成',
            'error': null,
            'has_report': true,
            'logs': [
              '[10:00:00] 开始回测：2025-01-01 至 2025-12-31',
              '[10:00:01] 2025-01-02 买入 X：收盘价 10.00，成交价 10.01，9900 股（99,000 元），止盈 11.21 / 止损 9.51',
              '[10:00:02] 2025-01-05 卖出 X（止盈）：成交价 11.21，盈亏 +11,800 元（+12.00%），持有 2 个交易日',
              '[10:00:03] 回测完成：最终权益 1,011,800 元（+1.18%），共 1 笔交易，胜率 100.0%',
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path.endsWith('/backtest/report/t1')) {
        return http.Response(
          jsonEncode({
            'metrics': {
              'total_return_pct': 1.18,
              'win_rate_pct': 100.0,
              'max_drawdown_pct': 0.5,
              'trade_count': 1,
              'initial_cash': 1000000.0,
              'final_equity': 1011800.0,
            },
            'equity_curve': [],
            'trades': [],
            'benchmark': null,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{"detail":"not found"}', 404);
    });

    final api = ApiClient(baseUrl: 'http://127.0.0.1:8002', client: client);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: BacktestRunPage(
        api: api,
        start: '2025-01-01',
        end: '2025-12-31',
        params: const {
          'trend': {'ma_window': 20},
        },
      ),
    ));

    // 让提交任务、首次轮询与报告加载依次完成
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    bool hasLog(String text) => find
        .byWidgetPredicate(
            (w) => w is SelectableText && (w.data ?? '').contains(text))
        .evaluate()
        .isNotEmpty;

    expect(hasLog('开始回测'), true);
    expect(hasLog('买入 X'), true);
    expect(hasLog('止盈'), true);
    expect(hasLog('回测完成'), true);
    expect(find.text('查看回测报告'), findsOneWidget);
    expect(find.text('已完成'), findsOneWidget);
  });
}
