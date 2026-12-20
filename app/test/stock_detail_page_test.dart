import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:app/core/api_client.dart';
import 'package:app/core/app_theme.dart';
import 'package:app/features/analysis/market_repository.dart';
import 'package:app/features/stock/stock_detail_page.dart';

class _FakeRepo extends MarketRepository {
  _FakeRepo() : super(ApiClient(baseUrl: 'http://127.0.0.1:1'));

  @override
  Future<StockDetail> stockDetail(String code,
      {String? day, int lookback = 420, int bars = 30}) async {
    return StockDetail.fromJson(detailJson);
  }

  String lastScope = 'stock';

  @override
  Future<ReturnDistribution> returnDistribution(String code, String day,
      {List<String> dimensions = const [], int lookback = 420,
      String scope = 'stock'}) async {
    lastScope = scope;
    return ReturnDistribution.fromJson(distJson(dimensions, scope));
  }

  String lastFocus = 'stock';

  @override
  Future<AiReview> aiReview(String code,
      {String? day, List<String> dimensions = const [], String focus = 'stock'}) async {
    lastFocus = focus;
    return AiReview.fromJson({
      'available': true,
      'code': code,
      'date': day ?? '2026-12-18',
      'model': 'gpt-4o-mini',
      'content': focus == 'macro' ? '大盘处于温和放量分歧期，注意高位连板风险。'
                                  : '次日上涨概率偏高，注意炸板风险。',
      'note': '模型输出仅供参考。',
      'focus': focus,
    });
  }

  @override
  Future<MacroSnapshot> macroSnapshot({String? day, bool news = true}) async {
    return MacroSnapshot.fromJson(macroJson);
  }

  String? lastPlanCode;

  @override
  Future<LimitUpPlaybookSnapshot> limitUpPlaybook(
      {String? day, String? code, bool refresh = false}) async {
    lastPlanCode = code;
    return LimitUpPlaybookSnapshot.fromJson(playbookDetailJson);
  }
}

final playbookDetailJson = {
  'available': true,
  'date': '2026-12-18',
  'next_label': '下一交易日',
  'source': 'eastmoney',
  'from_eastmoney': true,
  'note': '预演计划基于所选交易日收盘后的真实数据，不是预测。',
  'market': {
    'temperature': {
      'available': true,
      'score': 40.0,
      'grade': '偏冷',
      'grade_key': 'cool',
      'change': -10.7,
    },
    'limit_up': 50,
    'broken_up': 17,
    'seal_rate': 74.6,
    'max_board': 3,
    'prev_premium': {
      'available': true,
      'avg_pct': 1.97,
      'red_rate': 58.0,
      'promotion_rate': 22.0,
    },
    'position': {'cap': '≤2成', 'advice': '偏冷：仓位 ≤1~2 成'},
  },
  'plans': [
    {
      'code': '002045',
      'ts_code': '002045.SZ',
      'name': '国光电器',
      'industry': '元器件',
      'close': 13.46,
      'boards': 3,
      'stat': '9天5板',
      'seal_grade': 'strong',
      'seal_grade_label': '强封',
      'setup': 'one_word_high',
      'setup_label': '一字高标',
      'bias': 'focus',
      'bias_label': '重点',
      'score': 6,
      'summary': '一字高标·重点跟踪：竞价 ≥ +7.0% 且量能达标可等回封确认，< +1.0% 放弃',
      'auction': {
        'strong_open_pct': 7.0,
        'neutral_open_pct': 1.0,
        'ref_amount_wan': 4582.8,
        'watch': [
          {
            'label': '竞价涨幅',
            'detail': '高开 ≥ +7.0% 为强；+1.0% ~ +7.0% 为平；< +1.0% 为弱',
          },
          {
            'label': '封板质量',
            'detail': '一字板：竞价若继续一字则买不到，重点看开板换手后能否回封',
          },
        ],
      },
      'scenarios': [
        {
          'key': 'strong',
          'label': '强势超预期',
          'condition': '竞价高开 ≥ +7.0%、竞价额 ≥ 4583 万',
          'hold': '继续持有：封板不动',
          'entry': '等开板换手后回封确认，或放量突破分时前高再打板',
          'position': '≤2成',
        },
        {
          'key': 'neutral',
          'label': '符合预期',
          'condition': '竞价在 +1.0% ~ +7.0%，量能一般',
          'hold': '开盘不破昨收可继续拿',
          'entry': '观察开盘 30 分钟能否分歧转一致再轻仓',
          'position': '≤1成',
        },
        {
          'key': 'weak',
          'label': '低于预期',
          'condition': '竞价 < +1.0%（一字开板）',
          'hold': '跌破 12.79 元（-5%）止损，不补仓',
          'entry': '放弃，不抄底、不接飞刀',
          'position': '0成',
        },
      ],
      'levels': {
        'prev_close': 13.46,
        'limit_up': 14.81,
        'limit_down': 12.11,
        'defense': 13.46,
        'stop_loss': 12.79,
        'stop_pct': -5.0,
        'limit_ratio_pct': 10.0,
      },
      'odds': {
        'available': true,
        'prob_pct': 59.6,
        'raw_rate_pct': 63.1,
        'base_rate_pct': 21.9,
        'sample_count': 160,
        'level': '连板高度×封板形态×量能',
        'ci_low_pct': 55.4,
        'ci_high_pct': 70.2,
        'sample_warning': false,
      },
      'risks': ['一字板次日多高开，买点需等开板换手回封，谨防冲高回落'],
    },
  ],
};

Map<String, dynamic> macroJson = {
  'date': '2026-12-18',
  'indices': {
    'available': true,
    'indices': [
      {'名称': '上证指数', '收盘': 3619.74, '涨跌幅%': 0.1, '成交额亿元': 6204.3},
      {'名称': '创业板指', '收盘': 2338.39, '涨跌幅%': -1.19, '成交额亿元': 3359.8},
    ],
    'volume': {'两市成交额亿元': 13466.4, '量能环比%': -0.4},
    'note': '按目标日真实历史K线计算',
  },
  'funds': {
    'available': true,
    'main_flow': {'主力净流入亿元': -146.0, '主力净占比%': -2.35},
    'northbound': {'available': false, 'note': '已停止披露'},
    'margin': {'available': false, 'note': '接口下线'},
    'note': '',
  },
  'emotion': {
    'available': true,
    '涨停家数': 67, '跌停家数': 5, '封板家数': 50, '炸板数': 17,
    '炸板率%': 25.4, '连板高度': 3, '市场宽度%': 30.4,
    '昨日涨停溢价%': 1.2, '择时状态': 'on', 'regime_note': '情绪偏强',
  },
  'news': {
    'available': true,
    'items': [
      {'时间': '2026-12-18 22:00:00', '标题': '尾盘大资金发力', '摘要': 'x', '来源': '证券时报'},
    ],
    'note': '',
  },
  'overseas': {
    'available': true,
    'indices': [
      {'名称': '美元指数', '收盘': 106.44, '涨跌幅%': 0.36},
      {'名称': '纳斯达克', '收盘': 24888.18, '涨跌幅%': 1.92},
    ],
    'treasury': {
      'available': true,
      'yields': [
        {'期限': '美债2年', '收益率%': 4.81, '变动bp': 0.0},
        {'期限': '美债10年', '收益率%': 4.98, '变动bp': -1.0},
      ],
      'spread_10y_2y': 0.17,
      'cn_us_10y_spread': -3.47,
      'note': '',
    },
    'note': '按目标日真实历史数据',
  },
  'fed_news': {
    'available': true,
    'items': [
      {'时间': '2026-12-18 22:45:00', '标题': '多位美联储官员预计明年将继续加息', '摘要': 'x', '来源': '财联社'},
    ],
    'latest_event': {
      'stance': '加息',
      'title': '多位美联储官员预计明年将继续加息',
      'time': '2026-12-18 22:45:00',
    },
    'note': '',
  },
  'temperature': {
    'available': true, 'date': '2026-12-18', 'score': 40.3,
    'grade': '偏冷', 'grade_key': 'cool',
    'summary': '温度偏冷：赚钱效应不足。最强项：赚钱效应 73.6 分；最弱项：市场广度 17.3 分。',
    'change': -9.4, 'weights_covered': 100,
    'dimensions': [], 'history': [], 'rule': '', 'note': '',
  },
  'dimensions': {
    '市场温度': true,
    '指数与量能': true, '资金流向': true, '情绪结构': true,
    '消息与政策': true, '海外与美联储': true,
  },
  'note': '按目标日取数',
};

Map<String, dynamic> distJson(List<String> dims, [String scope = 'stock']) {
  final names = {'fund': '资金面', 'tech': '技术面', 'emotion': '情绪面'};
  final isEmotion = dims.contains('emotion');
  final isStock = scope == 'stock';
  final scopeLabel = isStock ? '个股历史' : '涨停封板基准';
  return {
    'available': true,
    'code': '002045.SZ',
    'date': '2026-12-18',
    'dimensions': dims,
    'dimension_label': dims.isEmpty
        ? scopeLabel
        : dims.map((d) => names[d] ?? d).join(' + '),
    'scope': scope,
    'scope_label': scopeLabel,
    'stock_samples': 20,
    'smoothed': isStock,
    'context': 'limit_up',
    'context_label': '涨停封板',
    'feature': {
      'label': isEmotion ? '3板+' : (dims.isEmpty ? '全部' : '同档'),
      'value': isEmotion ? '连板 3 板' : '测试特征',
    },
    'features': dims
        .map((d) => {'dim': d, 'name': names[d] ?? d,
              'label': isEmotion ? '3板+' : '同档', 'value': '测试特征'})
        .toList(),
    'samples': isEmotion ? 2891 : (dims.length > 1 ? 15888 : 34675),
    'total_samples': 34675,
    'shrunk': false,
    'relaxed': 0,
    'up': {
      'prob_pct': isEmotion ? 67.2 : (isStock ? 53.9 : 58.5),
      'base_pct': 58.5,
      'buckets': [
        {'label': '0-3%', 'prob_pct': 8.6, 'base_pct': 38.5, 'samples': 1},
        {'label': '3-5%', 'prob_pct': 5.1, 'base_pct': 6.3, 'samples': 1},
        {'label': '5-7%', 'prob_pct': 3.9, 'base_pct': 2.5, 'samples': 1},
        {'label': '7-9%', 'prob_pct': 2.0, 'base_pct': 0.9, 'samples': 1},
        {'label': '9%+未封', 'prob_pct': 0.9, 'base_pct': 0.7, 'samples': 1},
        {'label': '封板', 'prob_pct': isEmotion ? 46.7 : 1.3, 'base_pct': 1.3, 'samples': 1},
      ],
    },
    'down': {
      'prob_pct': isEmotion ? 32.9 : (isStock ? 46.1 : 41.4),
      'base_pct': 41.4,
      'buckets': [
        {'label': '0~-3%', 'prob_pct': 20.1, 'base_pct': 30.0, 'samples': 1},
        {'label': '3~5%', 'prob_pct': 8.0, 'base_pct': 12.0, 'samples': 1},
        {'label': '5~7%', 'prob_pct': 3.0, 'base_pct': 4.5, 'samples': 1},
        {'label': '7~9%', 'prob_pct': 1.2, 'base_pct': 1.8, 'samples': 1},
        {'label': '9%+跌停', 'prob_pct': 0.5, 'base_pct': 1.4, 'samples': 1},
      ],
    },
    'note': '测试分布说明',
  };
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
    'fund_ratio_pct': 0.46,
    'float_mv_yi': 75.62,
    'amount_wan': 91656.4,
    'stat': '9天5板',
    'turnover_rate': 12.1,
    'open_times': 0,
    'boards': 3,
    'note': '来自东方财富盘后榜单',
  },
};

Widget _app({MarketRepository? repository}) => MaterialApp(
      theme: AppTheme.dark,
      home: StockDetailPage(
        code: '002045.SZ',
        day: '2026-12-18',
        baseUrl: 'http://127.0.0.1:1',
        name: '国光电器',
        repository: repository ?? _FakeRepo(),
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

    // 当日打板明细（从列表移到这里），含封单比与流通市值
    expect(find.text('当日打板明细'), findsOneWidget);
    expect(find.text('封单比'), findsOneWidget);
    expect(find.text('0.46%'), findsOneWidget);
    expect(find.text('流通市值'), findsOneWidget);
    expect(find.text('76亿'), findsOneWidget);
    expect(find.text('09:25:00'), findsWidgets);
    expect(find.text('3499万'), findsOneWidget);

    // 明日预演计划（涨停池个股）：竞价观察 / 三档情景 / 关键价位 / 风控
    expect(find.text('明日预演计划'), findsOneWidget);
    expect(find.text('重点 · 一字高标'), findsOneWidget);
    expect(find.text('竞价观察'), findsOneWidget);
    expect(find.text('强 ≥ +7.0%'), findsOneWidget);
    expect(find.text('强势超预期'), findsOneWidget);
    expect(find.textContaining('空仓：等开板换手后回封确认'), findsOneWidget);
    expect(find.text('14.81'), findsOneWidget);
    expect(find.text('12.79（-5%）'), findsWidgets);
    expect(find.text('风控提示'), findsOneWidget);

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

  testWidgets('详情页：涨幅分布默认个股历史，可切市场基准并叠加情绪面', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final repo = _FakeRepo();
    await tester.pumpWidget(_app(repository: repo));
    await tester.pumpAndSettle();

    // 默认个股视角：同一只票用自己的历史样本，不再是所有涨停票共用的 58.5%
    expect(find.text('次日涨幅分布'), findsOneWidget);
    expect(find.widgetWithText(FilterChip, '个股历史'), findsOneWidget);
    expect(find.widgetWithText(FilterChip, '涨停封板基准'), findsOneWidget);
    expect(find.text('上涨'), findsOneWidget);
    expect(find.text('下跌'), findsOneWidget);
    expect(find.text('封板'), findsOneWidget);
    expect(find.text('9%+跌停'), findsOneWidget);
    expect(find.text('53.9%'), findsOneWidget);
    expect(repo.lastScope, 'stock');

    // 切到市场基准：回到原来的同状态全市场口径，用于对照
    await tester.tap(find.widgetWithText(FilterChip, '涨停封板基准'));
    await tester.pumpAndSettle();
    expect(repo.lastScope, 'market');
    expect(find.text('58.5%'), findsOneWidget);

    // 切回个股，再叠加情绪面：同档 2891 例，重新拉数据
    await tester.tap(find.widgetWithText(FilterChip, '个股历史'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, '情绪面'));
    await tester.pumpAndSettle();
    expect(find.textContaining('同档 2891 例'), findsOneWidget);
    expect(find.text('46.7%'), findsWidgets);
    expect(find.textContaining('情绪面'), findsWidgets);

    expect(tester.takeException(), isNull);
  });

  testWidgets('详情页：涨幅分布可多选资金面+技术面组合重新分析', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_app(repository: _FakeRepo()));
    await tester.pumpAndSettle();

    // 依次选中资金面、技术面，两个 chip 同时处于选中态
    await tester.tap(find.widgetWithText(FilterChip, '资金面'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, '技术面'));
    await tester.pumpAndSettle();

    expect(find.textContaining('资金面 + 技术面'), findsWidgets);
    expect(find.textContaining('同档 15888 例'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('详情页：三维研判展示综合分与三个维度，可展开分项', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    expect(find.text('三维研判 · 资金 / 技术 / 情绪'), findsOneWidget);
    expect(find.text('66.1'), findsOneWidget); // 综合分
    expect(find.text('资金面'), findsWidgets);
    expect(find.text('技术面'), findsWidgets);
    expect(find.text('情绪面'), findsWidgets);

    // 分项默认收起
    expect(find.text('量比（量能）  1.60'), findsNothing);

    // 点击三维研判卡里的资金面行展开分项（分布卡里也有资金面 chip，取最后一个）
    await tester.ensureVisible(find.text('资金面').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('资金面').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('量比（量能）'), findsOneWidget);
    expect(find.text('资金面为量价代理指标。'), findsOneWidget);

    expect(tester.takeException(), isNull);
  });

  testWidgets('详情页：AI 研判卡可生成并展示模型输出', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    expect(find.text('AI 研判'), findsOneWidget);
    expect(find.text('生成研判'), findsOneWidget);
    await tester.ensureVisible(find.text('生成研判'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('生成研判'));
    await tester.pumpAndSettle();

    expect(find.text('次日上涨概率偏高，注意炸板风险。'), findsOneWidget);
    expect(find.textContaining('模型 gpt-4o-mini'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('详情页：不传交易日时使用后端返回的最近交易日', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: StockDetailPage(
        code: '002045.SZ',
        baseUrl: 'http://127.0.0.1:1',
        repository: _FakeRepo(),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('国光电器'), findsWidgets);
    expect(find.textContaining('2026-12-18'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('详情页：大盘情绪背景卡五维度展示，含海外与美联储，宏观解读按 macro focus 调用', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final repo = _FakeRepo();
    await tester.pumpWidget(_app(repository: repo));
    await tester.pumpAndSettle();

    // 五个宏观维度 + 市场温度摘要
    expect(find.text('大盘情绪背景'), findsOneWidget);
    expect(find.text('市场温度'), findsOneWidget);
    expect(find.text('40.3'), findsOneWidget);
    expect(find.textContaining('最强项：赚钱效应 73.6 分'), findsOneWidget);
    expect(find.text('完整大盘情绪'), findsOneWidget);
    expect(find.text('查看完整大盘情绪'), findsOneWidget);
    expect(find.text('指数与量能'), findsOneWidget);
    expect(find.text('资金流向'), findsOneWidget);
    expect(find.text('海外与美联储'), findsOneWidget);
    expect(find.text('情绪结构'), findsOneWidget);
    expect(find.text('消息与政策'), findsOneWidget);
    expect(find.text('宏观解读'), findsOneWidget);
    expect(find.textContaining('两市成交'), findsWidgets);
    expect(find.textContaining('北向资金：未披露'), findsOneWidget);
    // 海外与美联储：美元指数、美债收益率与变动、政策性新闻
    expect(find.text('美元指数'), findsOneWidget);
    expect(find.textContaining('10年 4.98% -1.0bp'), findsOneWidget);
    expect(find.textContaining('中美10年利差 -3.47%'), findsOneWidget);
    expect(find.textContaining('美联储动向（按标题识别）：加息'), findsOneWidget);

    // 点宏观解读：模型返回宏观口径内容，且 focus=macro
    await tester.tap(find.text('宏观解读'));
    await tester.pumpAndSettle();
    expect(repo.lastFocus, 'macro');
    expect(find.textContaining('大盘处于温和放量分歧期'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('详情页：宽窗口下近期日线表格撑满卡片', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    expect(tester.getSize(find.byType(DataTable)).width, greaterThan(1200));
  });
}
