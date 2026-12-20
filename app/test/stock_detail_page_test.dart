import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:app/core/api_client.dart';
import 'package:app/core/app_theme.dart';
import 'package:app/features/analysis/market_repository.dart';
import 'package:app/features/limitup/stock_detail_page.dart';

class _FakeRepo extends MarketRepository {
  _FakeRepo() : super(ApiClient(baseUrl: 'http://127.0.0.1:1'));

  @override
  Future<StockDetail> stockDetail(String code,
      {String? day, int lookback = 420, int bars = 30}) async {
    return StockDetail.fromJson(detailJson);
  }
}

final detailJson = {
  'code': '002045.SZ',
  'name': '国光电器',
  'industry': '电子元件',
  'date': '2026-12-18',
  'available': true,
  'source': 'local_daily',
  'note': '基于本地真实日线',
  'quote': {
    'close': 13.46,
    'pct_chg': 9.97,
    'amount_wan': 916.6,
    'vol_ratio': 1.6,
    'boards': 3,
    'one_word': true,
    't_word': false,
    'sealed_up': true,
  },
  'stats': {
    'pct_5d': 40.94,
    'pct_10d': 54.71,
    'pct_20d': 67.62,
    'limitup_20d': 6,
    'broken_20d': 0,
    'max_boards_20d': 3,
    'avg_vol_ratio_20d': 1.09,
    'vs_ma20_pct': 40.51,
  },
  'bars': [
    {
      'day': '2026-12-18',
      'open': 13.46,
      'high': 13.46,
      'low': 13.46,
      'close': 13.46,
      'pct_chg': 9.97,
      'amount_wan': 916.6,
      'vol_ratio': 1.6,
      'boards': 3,
      'state': '涨停封板',
      'one_word': true,
      't_word': false,
    },
  ],
  'odds': {
    'available': true,
    'prob_pct': 59.6,
    'raw_rate_pct': 63.1,
    'base_rate_pct': 21.9,
    'sample_count': 160,
    'total_samples': 34675,
    'level': '连板高度×封板形态×量能',
    'ci_low_pct': 55.4,
    'ci_high_pct': 70.2,
    'sample_warning': false,
    'features': {
      'boards': 3,
      'board_bucket': '3板+',
      'shape': '一字',
      'vol_ratio': 1.6,
      'vol_bucket': '温和',
    },
    'factors': [
      {'name': '连板高度', 'value': '3板+', 'samples': 2891, 'rate_pct': 46.7},
      {'name': '封板形态', 'value': '一字', 'samples': 2524, 'rate_pct': 61.1},
      {'name': '量能', 'value': '温和', 'samples': 15657, 'rate_pct': 19.0},
    ],
    'note': '基于目标日之前 34675 个真实封板样本，历史经验频率非预测。',
  },
  'factors': {
    'available': true,
    'date': '2026-12-18',
    'overall': 66.1,
    'overall_level': '中性偏强',
    'dimensions': [
      {
        'name': '资金面',
        'score': 57.0,
        'level': '中性偏强',
        'items': [
          {'name': '量比（量能）', 'value': '1.60', 'score': 49.9, 'desc': '量比说明'},
        ],
        'note': '资金面为量价代理指标。',
      },
      {
        'name': '技术面',
        'score': 80.0,
        'level': '偏强',
        'items': [
          {'name': '均线排列', 'value': '4/4', 'score': 100.0, 'desc': '多头排列'},
        ],
        'note': '技术面说明。',
      },
      {
        'name': '情绪面',
        'score': 61.3,
        'level': '中性偏强',
        'items': [
          {'name': '封板质量', 'value': '一字板', 'score': 95.0, 'desc': '封板分层'},
        ],
        'note': '情绪面说明。',
      },
    ],
    'note': '资金面为量价代理，分数仅作参考刻度。',
  },
  'pool_detail': {
    'available': true,
    'pool': '涨停板',
    'source': 'eastmoney',
    'first_time': '09:25:00',
    'last_time': '09:25:00',
    'fund_wan': 3499.3,
    'amount_wan': 91656.4,
    'stat': '9天5板',
    'turnover_rate': 12.1,
    'open_times': 0,
    'boards': 3,
    'note': '来自东方财富盘后榜单',
  },
};

Widget _app() => MaterialApp(
      theme: AppTheme.dark,
      home: StockDetailPage(
        code: '002045.SZ',
        day: '2026-12-18',
        baseUrl: 'http://127.0.0.1:1',
        name: '国光电器',
        repository: _FakeRepo(),
      ),
    );

void main() {
  testWidgets('详情页：概率为重点，展示依据与日线', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    // 标题 + 行情条
    expect(find.text('国光电器'), findsWidgets);
    expect(find.text('3 板'), findsWidgets);

    // 概率是重点：大字 + 基准 + 样本 + 区间
    expect(find.text('下一交易日涨停概率'), findsOneWidget);
    expect(find.text('59.6'), findsOneWidget);
    expect(find.textContaining('全市场基准'), findsOneWidget);
    expect(find.text('160 例'), findsOneWidget);
    expect(find.text('55%–70%'), findsOneWidget);

    // 当日打板明细（从列表移到这里）
    expect(find.text('当日打板明细'), findsOneWidget);
    expect(find.text('09:25:00'), findsWidgets);
    expect(find.text('3499万'), findsOneWidget);

    // 依据：分层因子
    expect(find.text('概率依据：同特征历史表现'), findsOneWidget);
    expect(find.text('连板高度 · 3板+'), findsOneWidget);
    expect(find.text('封板形态 · 一字'), findsOneWidget);
    expect(find.text('量能 · 温和'), findsOneWidget);

    // 近期强度 + 日线
    expect(find.text('近期强度'), findsOneWidget);
    expect(find.text('近期日线'), findsOneWidget);
    expect(find.text('涨停封板'), findsWidgets);

    expect(tester.takeException(), isNull);
  });

  testWidgets('详情页：三维研判展示综合分与三个维度，可展开分项', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    expect(find.text('三维研判 · 资金 / 技术 / 情绪'), findsOneWidget);
    expect(find.text('66.1'), findsOneWidget); // 综合分
    expect(find.text('资金面'), findsOneWidget);
    expect(find.text('技术面'), findsOneWidget);
    expect(find.text('情绪面'), findsOneWidget);

    // 分项默认收起
    expect(find.text('量比（量能）  1.60'), findsNothing);

    // 点击资金面行展开分项
    await tester.tap(find.text('资金面'));
    await tester.pumpAndSettle();
    expect(find.textContaining('量比（量能）'), findsOneWidget);
    expect(find.text('资金面为量价代理指标。'), findsOneWidget);

    expect(tester.takeException(), isNull);
  });
}
