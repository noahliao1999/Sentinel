import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/core/api_client.dart';
import 'package:app/core/app_theme.dart';
import 'package:app/features/quant/odds_page.dart';
import 'package:app/features/quant/quant_models.dart';

void main() {
  testWidgets('出手胜率页面：加载交易日并渲染候选股', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final reportJson = {
      'as_of': '2026-12-18',
      'lookback_start': '2023-12-20',
      'lookback_end': '2026-12-18',
      'min_samples': 5,
      'candidate_count': 2,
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
    };

    final client = MockClient((request) async {
      if (request.url.path.endsWith('/analysis/signal-odds/days')) {
        return http.Response(
          jsonEncode({
            'days': ['2026-12-17', '2026-12-18'],
            'latest': '2026-12-18',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path.endsWith('/analysis/signal-odds') &&
          request.method == 'POST') {
        // 确认请求体带上了策略参数与回溯天数
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['day'], '2026-12-18');
        expect(body['lookback_days'], 1095);
        expect(body['params'], contains('trend'));
        return http.Response(
          jsonEncode(reportJson),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{"detail":"not found"}', 404);
    });

    final api = ApiClient(baseUrl: 'http://127.0.0.1:8002', client: client);
    final groups = [
      StrategyGroup(key: 'trend', name: '大方向', fields: [
        StrategyField(key: 'long_term_up', label: '长期向上', type: 'bool', value: true),
      ]),
    ];

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: OddsPage(api: api, groups: groups),
    ));
    await tester.pumpAndSettle();

    // 点击「计算出手胜率」后渲染结果
    await tester.tap(find.text('计算出手胜率'));
    await tester.pumpAndSettle();

    // 默认只看样本充足 → 样本不足的 002376.SZ 不显示
    expect(find.text('历史赢面较高'), findsOneWidget);
    expect(find.text('000037.SZ'), findsOneWidget);
    expect(find.text('002376.SZ'), findsNothing);
    expect(find.text('100.0%'), findsOneWidget);
    expect(find.text('最近几次出手'), findsOneWidget);
    expect(find.textContaining('2025-02-07'), findsOneWidget);
  });
}
