import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:app/core/api_client.dart';
import 'package:app/core/app_theme.dart';
import 'package:app/core/local_store.dart';
import 'package:app/features/quant/quant_page.dart';

Map<String, dynamic> _item({
  required String code,
  required String name,
  required String grade,
  required String gradeText,
  double winRate = 80,
  int samples = 10,
  bool warning = false,
}) {
  return {
    'ts_code': code,
    'name': name,
    'industry': '半导体',
    'close': 11.7,
    'pct_chg': 1.25,
    'amount_wan': 4213.9,
    'drawdown_pct': 41.6,
    'gain_pct': 8.8,
    'ma_value': 11.45,
    'ma_dev_pct': 2.18,
    'support': 10.9,
    'resistance': 12.3,
    'stop_price': 11.12,
    'take_price': 13.1,
    'sealed_up': false,
    'signal_count': samples,
    'win_rate_pct': winRate,
    'win_rate_ci_low_pct': winRate - 10,
    'win_rate_ci_high_pct': 100,
    'expectancy_pct': 4.2,
    'avg_return_pct': 4.2,
    'profit_factor': 2.1,
    'avg_hold_days': 4.0,
    'sample_warning': warning,
    'grade': grade,
    'grade_text': gradeText,
    'grade_reason': '测试规则原因',
    'reasons': ['较历史高点回撤 41.6%', '近20日涨跌 +8.8%'],
  };
}

Map<String, dynamic> _report({List<Map<String, dynamic>>? items}) {
  final list = items ??
      [
        _item(
            code: '000001.SZ',
            name: '深南电A',
            grade: 'focus',
            gradeText: '重点',
            winRate: 100,
            samples: 11),
        _item(
            code: '600676.SH',
            name: '久事动娱',
            grade: 'watch',
            gradeText: '关注',
            winRate: 55,
            samples: 8),
        _item(
            code: '002376.SZ',
            name: '新北洋',
            grade: 'observe',
            gradeText: '观察',
            winRate: 100,
            samples: 2,
            warning: true),
      ];
  return {
    'as_of': '2026-12-18',
    'lookback_start': '2023-12-21',
    'lookback_end': '2026-12-18',
    'min_samples': 5,
    'regime_enabled': true,
    'regime_ok': true,
    'regime_ma_window': 20,
    'regime_note': '全市场等权指数在 MA20 上方，允许按策略出手',
    'levels': {
      'entry_note': '参考买入价 = 筛选日收盘价（策略按尾盘信号买入）；次日高开过多不追，低开破止损放弃',
      'stop_loss_pct': 5.0,
      'take_profit_pct': 12.0,
      'trailing_stop_pct': 0.0,
      'max_hold_days': 10,
      'position_size_pct': 100.0,
      'exit_on_support_break': false,
      'support_window': 20,
      'resistance_window': 20,
      'ma_window': 20,
      'gain_window': 20,
      'drawdown_window': 0,
      'min_amount_wan': 3000.0,
    },
    'counts': {
      'total': list.length,
      'focus': list.where((e) => e['grade'] == 'focus').length,
      'watch': list.where((e) => e['grade'] == 'watch').length,
      'observe': list.where((e) => e['grade'] == 'observe').length,
      'solid': list.where((e) => e['sample_warning'] != true).length,
      'pool': list
          .where((e) => e['grade'] == 'focus' || e['grade'] == 'watch')
          .length,
    },
    'items': list,
    'baseline_win_rate_pct': 39.2,
    'baseline_count': 212818,
    'baseline_expectancy_pct': 0.0,
    'note': '数据截至 2026-12-18 收盘，以下名单供下一交易日参考。',
  };
}

void main() {
  Future<LocalStore> makeStore() async {
    SharedPreferences.setMockInitialValues({'server.baseUrl': 'http://127.0.0.1:8002'});
    return LocalStore.create();
  }

  testWidgets('量化选股页：自动筛选出下一交易日关注池，默认看重点，可切换等级与搜索', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    var watchlistCalls = 0;
    final client = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/data/status')) {
        return http.Response(
          jsonEncode({
            'summary': {
              'has_data': true,
              'years': [2025, 2026],
              'start': '2025-01-02',
              'end': '2026-12-18',
              'trading_days': 300,
              'rows': 1200000,
              'stocks': 5000,
              'size_bytes': 70000000,
              'files': [],
            }
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path.endsWith('/strategy/params')) {
        return http.Response(
          jsonEncode({
            'groups': [
              {
                'key': 'trend',
                'name': '一、大方向',
                'fields': [
                  {
                    'key': 'long_term_up',
                    'label': '只看长期走好的票',
                    'type': 'bool',
                    'value': true
                  },
                ],
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path.endsWith('/analysis/signal-odds/days')) {
        return http.Response(
          jsonEncode({
            'days': ['2026-12-17', '2026-12-18'],
            'latest': '2026-12-18',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path.endsWith('/analysis/watchlist') && request.method == 'POST') {
        watchlistCalls++;
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['day'], '2026-12-18');
        expect(body['lookback_days'], 1095);
        expect(body['params'], contains('trend'));
        return http.Response(
          jsonEncode(_report()),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{"detail":"not found"}', 404);
    });

    final store = await makeStore();
    final api = ApiClient(baseUrl: 'http://127.0.0.1:8002', client: client);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: Scaffold(body: QuantPage(store: store, api: api)),
    ));
    await tester.pumpAndSettle();

    // 页面定位：量化选股为主功能，回测退到下方验证区
    expect(find.text('量化选股'), findsOneWidget);
    expect(find.text('下一交易日关注池'), findsOneWidget);
    expect(find.textContaining('数据截至 2026-12-18 收盘'), findsWidgets);
    expect(find.text('大盘择时：允许出手'), findsOneWidget);
    expect(find.textContaining('全市场同类基准 39.2%'), findsOneWidget);
    // 关注池只算重点+关注（2 只），初筛通过 3 只，观察不纳入
    expect(find.text('2 只'), findsOneWidget);
    expect(find.text('3 只'), findsOneWidget);
    expect(find.text('观察（不纳入）'), findsOneWidget);
    expect(watchlistCalls, 1);

    // 默认停在「重点」页签：只有重点票显示
    expect(find.text('深南电A'), findsOneWidget);
    expect(find.text('久事动娱'), findsNothing);
    expect(find.text('100.0%'), findsOneWidget);
    expect(find.text('11 次'), findsOneWidget);

    // 切到「关注」页签
    await tester.tap(find.text('关注 1'));
    await tester.pumpAndSettle();
    expect(find.text('久事动娱'), findsOneWidget);
    expect(find.text('深南电A'), findsNothing);
    expect(find.text('55.0%'), findsOneWidget);

    // 切到「观察」：样本不足标注
    await tester.tap(find.text('观察 1'));
    await tester.pumpAndSettle();
    expect(find.text('2 次 · 样本不足'), findsOneWidget);

    // 搜索：按名称过滤
    await tester.tap(find.text('初筛全部 3'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '动娱');
    await tester.pumpAndSettle();
    expect(find.text('久事动娱'), findsOneWidget);
    expect(find.text('深南电A'), findsNothing);

    // 参数折叠卡：展开后出现策略参数与重新筛选按钮
    await tester.tap(find.text('展开'));
    await tester.pumpAndSettle();
    expect(find.text('一、大方向'), findsOneWidget);
    expect(find.text('用当前参数重新筛选'), findsOneWidget);

    // 回测验证卡仍在，定位为验证策略是否合理
    await tester.scrollUntilVisible(find.text('回测验证'), 300,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('开始回测'), findsOneWidget);
    expect(find.text('查看出手胜率明细'), findsOneWidget);
  });

  testWidgets('量化选股页：没有候选时给出说明而不是空白', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final client = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/data/status')) {
        return http.Response(
          jsonEncode({'summary': {'has_data': false, 'years': [], 'files': []}}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path.endsWith('/strategy/params')) {
        return http.Response(jsonEncode({'groups': []}), 200,
            headers: {'content-type': 'application/json'});
      }
      if (path.endsWith('/analysis/signal-odds/days')) {
        return http.Response(
          jsonEncode({'days': ['2026-12-18'], 'latest': '2026-12-18'}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path.endsWith('/analysis/watchlist')) {
        final report = _report(items: []);
        report['note'] = '目标日没有通过策略筛选的票：要么市场里暂时没有符合条件的机会，要么参数过严。';
        return http.Response(jsonEncode(report), 200,
            headers: {'content-type': 'application/json'});
      }
      return http.Response('{"detail":"not found"}', 404);
    });

    final store = await makeStore();
    final api = ApiClient(baseUrl: 'http://127.0.0.1:8002', client: client);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: Scaffold(body: QuantPage(store: store, api: api)),
    ));
    await tester.pumpAndSettle();

    expect(find.textContaining('目标日没有通过策略筛选的票'), findsOneWidget);
    expect(find.textContaining('当前等级下没有票'), findsOneWidget);
  });

  testWidgets('今天数据未同步：下拉标注未同步并说明，可一键补拉今日数据', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    var pulled = false;
    var polls = 0;
    final watchDays = <String>[];
    final client = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/data/status')) {
        return http.Response(
          jsonEncode({
            'summary': {
              'has_data': true,
              'years': [2026],
              'start': '2021-12-20',
              'end': pulled ? '2026-12-21' : '2026-12-18',
              'trading_days': 300,
              'rows': 1200000,
              'stocks': 5000,
              'size_bytes': 70000000,
              'files': [],
            }
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path.endsWith('/strategy/params')) {
        return http.Response(jsonEncode({'groups': []}), 200,
            headers: {'content-type': 'application/json'});
      }
      if (path.endsWith('/analysis/signal-odds/days')) {
        final days = pulled
            ? ['2026-12-17', '2026-12-18', '2026-12-21']
            : ['2026-12-17', '2026-12-18'];
        return http.Response(
          jsonEncode({'days': days, 'latest': days.last}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path.endsWith('/data/pull') && request.method == 'POST') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['start'], '2026-12-21');
        expect(body['end'], '2026-12-21');
        return http.Response(
            jsonEncode({'task_id': 't1', 'status': 'queued'}), 200,
            headers: {'content-type': 'application/json'});
      }
      if (path.endsWith('/data/pull/t1')) {
        polls++;
        if (polls >= 2) {
          pulled = true;
          return http.Response(
              jsonEncode({'status': 'done', 'message': '已补拉 1 个交易日'}), 200,
              headers: {'content-type': 'application/json'});
        }
        return http.Response(
            jsonEncode({'status': 'running', 'message': '拉取中 1/2'}), 200,
            headers: {'content-type': 'application/json'});
      }
      if (path.endsWith('/analysis/watchlist') && request.method == 'POST') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        watchDays.add(body['day']?.toString() ?? '');
        return http.Response(jsonEncode(_report()), 200,
            headers: {'content-type': 'application/json'});
      }
      return http.Response('{"detail":"not found"}', 404);
    });

    final store = await makeStore();
    final api = ApiClient(baseUrl: 'http://127.0.0.1:8002', client: client);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: Scaffold(
          body: QuantPage(
              store: store, api: api, today: DateTime(2026, 12, 21))),
    ));
    await tester.pumpAndSettle();

    // 今天不在本地交易日列表：提示原因，默认仍用最近交易日筛选
    expect(find.textContaining('今天 2026-12-21 的收盘日线还没同步到本地'), findsOneWidget);
    expect(find.text('拉取今日数据'), findsOneWidget);
    expect(watchDays, ['2026-12-18']);

    // 下拉菜单顶部有置灰的「今天 · 未同步」项，其余日期倒序（最新在前）
    await tester.tap(find.text('2026-12-18'));
    await tester.pumpAndSettle();
    expect(find.text('2026-12-21（今天 · 未同步，见下方提示）'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    // 一键补拉：轮询两次后完成，自动切到今天并重新筛选
    await tester.tap(find.text('拉取今日数据'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 2));
    }
    await tester.pumpAndSettle();

    expect(pulled, isTrue);
    expect(polls, 2);
    expect(watchDays, ['2026-12-18', '2026-12-21']);
    expect(find.textContaining('今天 2026-12-21 的收盘日线还没同步到本地'), findsNothing);
    expect(find.text('2026-12-21'), findsOneWidget);
    // 补拉后自动用今天重新筛选，并通过提示条给出结果
    expect(find.textContaining('数据截至 2026-12-18 收盘'), findsWidgets);
  });
}
