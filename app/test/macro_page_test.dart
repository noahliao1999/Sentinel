import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:app/core/api_client.dart';
import 'package:app/core/app_theme.dart';
import 'package:app/features/analysis/market_repository.dart';
import 'package:app/features/macro/macro_market_view.dart';

class _FakeRepo extends MarketRepository {
  _FakeRepo() : super(ApiClient(baseUrl: 'http://127.0.0.1:1'));

  String? lastDay;
  String lastCode = '';
  String lastFocus = '';
  int macroCalls = 0;

  @override
  Future<List<String>> tradingDays() async => ['2026-12-17', '2026-12-18'];

  @override
  Future<MacroSnapshot> macroSnapshot({String? day, bool news = true}) async {
    macroCalls++;
    lastDay = day;
    return MacroSnapshot.fromJson(macroJson);
  }

  @override
  Future<AiReview> aiReview(String code,
      {String? day, List<String> dimensions = const [], String focus = 'stock'}) async {
    lastCode = code;
    lastFocus = focus;
    return AiReview.fromJson({
      'available': true,
      'code': code.isEmpty ? null : code,
      'date': day ?? '2026-12-18',
      'model': 'glm-5.4',
      'content': '市场温度偏冷（40.3分），广度不足，控制仓位等待修复。',
      'note': '模型输出仅供参考。',
      'focus': focus,
    });
  }
}

final macroJson = {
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
    'available': true,
    'date': '2026-12-18',
    'score': 40.3,
    'grade': '偏冷',
    'grade_key': 'cool',
    'summary': '温度偏冷：赚钱效应不足，控制仓位、减少试错。最强项：赚钱效应 73.6 分；最弱项：市场广度 17.3 分。',
    'change': -9.4,
    'weights_covered': 100,
    'dimensions': [
      {'key': 'breadth', 'name': '市场广度', 'weight': 18, 'score': 17.3, 'available': true,
        'value': '上涨占比 30.4%', 'desc': '上涨家数占比折算', 'level': '偏弱', 'level_key': 'weak'},
      {'key': 'structure', 'name': '涨停/跌停结构', 'weight': 16, 'score': 38.8, 'available': true,
        'value': '涨停 67 / 跌停 5', 'desc': '净效应', 'level': '偏弱', 'level_key': 'weak'},
      {'key': 'seal', 'name': '封板质量', 'weight': 12, 'score': 70.3, 'available': true,
        'value': '封板率 72.2%（炸板 17 家）', 'desc': '封板率折算', 'level': '偏强', 'level_key': 'strong'},
      {'key': 'height', 'name': '连板高度', 'weight': 10, 'score': 40.0, 'available': true,
        'value': '最高 3 板', 'desc': '连板高度折算', 'level': '偏弱', 'level_key': 'weak'},
      {'key': 'premium', 'name': '赚钱效应', 'weight': 10, 'score': 73.6, 'available': true,
        'value': '昨涨停溢价 +1.2%', 'desc': '溢价折算', 'level': '偏强', 'level_key': 'strong'},
      {'key': 'volume', 'name': '量能强度', 'weight': 14, 'score': 28.4, 'available': true,
        'value': '两市成交 13564 亿（20日均量 ×0.83）', 'desc': '量能折算', 'level': '偏弱', 'level_key': 'weak'},
      {'key': 'flow', 'name': '主力资金', 'weight': 12, 'score': 26.5, 'available': true,
        'value': '主力净占比 -2.35%', 'desc': '资金流折算', 'level': '偏弱', 'level_key': 'weak'},
      {'key': 'trend', 'name': '指数趋势', 'weight': 8, 'score': 50.3, 'available': true,
        'value': '三大指数均涨幅 -0.6%；等权指数站上 MA20', 'desc': '指数趋势折算', 'level': '中性', 'level_key': 'mid'},
    ],
    'history': [
      {'day': '2026-12-16', 'score': 33.3, 'grade': '偏冷', 'grade_key': 'cool'},
      {'day': '2026-12-17', 'score': 49.7, 'grade': '偏冷', 'grade_key': 'cool'},
      {'day': '2026-12-18', 'score': 40.3, 'grade': '偏冷', 'grade_key': 'cool'},
    ],
    'rule': '八维度加权合计 100 分；<30 冰点，30-59 偏冷，60-84 活跃，>=85 过热。',
    'note': '全部按目标日及之前数据计算，非实时行情。',
  },
  'dimensions': {
    '市场温度': true, '指数与量能': true, '资金流向': true, '情绪结构': true,
    '消息与政策': true, '海外与美联储': true,
  },
  'note': '按目标日取数',
};

Widget _app(MarketRepository repo, {String? initialDay}) => MaterialApp(
      key: UniqueKey(),
      theme: AppTheme.dark,
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: MacroMarketView(
            baseUrl: 'http://127.0.0.1:1',
            repository: repo,
            initialDay: initialDay,
          ),
        ),
      ),
    );

void main() {
  testWidgets('大盘情绪页：市场温度主卡、八维度明细、走势与规则展开', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 2600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repo = _FakeRepo();

    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    // 默认取最近交易日
    expect(repo.lastDay, '2026-12-18');
    expect(find.text('大盘情绪'), findsOneWidget);

    // 温度主卡：大字分数 + 分档 + 较前日 + 权重覆盖 + 结论
    expect(find.text('市场温度'), findsOneWidget);
    expect(find.text('40.3'), findsOneWidget);
    expect(find.text('偏冷'), findsOneWidget);
    expect(find.textContaining('较前一日 -9.4'), findsOneWidget);
    expect(find.text('权重覆盖 100%'), findsOneWidget);
    expect(find.textContaining('最强项：赚钱效应 73.6 分'), findsOneWidget);

    // 历史走势 + 八个分项
    expect(find.text('温度走势'), findsOneWidget);
    expect(find.byKey(const ValueKey('temp-trend')), findsOneWidget);
    for (final name in [
      '市场广度', '涨停/跌停结构', '封板质量', '连板高度',
      '赚钱效应', '量能强度', '主力资金', '指数趋势',
    ]) {
      expect(find.text(name), findsWidgets, reason: '缺少分项 $name');
    }
    expect(find.text('上涨占比 30.4%'), findsOneWidget);
    expect(find.text('权重 18'), findsOneWidget);

    // 计算规则默认收起，点击展开分档与折算说明
    expect(find.text('分档规则'), findsNothing);
    await tester.tap(find.text('计算规则'));
    await tester.pumpAndSettle();
    expect(find.text('分档规则'), findsOneWidget);
    expect(find.textContaining('冰点 <30分'), findsOneWidget);
    expect(find.textContaining('市场广度（权重 18）'), findsOneWidget);
    await tester.tap(find.text('收起规则'));
    await tester.pumpAndSettle();
    expect(find.text('分档规则'), findsNothing);

    expect(tester.takeException(), isNull);
  });

  testWidgets('大盘情绪页：五大宏观维度齐全 + AI 宏观解读不带个股代码', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 3400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repo = _FakeRepo();

    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    // 五大宏观区块
    expect(find.text('指数与量能'), findsOneWidget);
    expect(find.text('情绪结构'), findsOneWidget);
    expect(find.text('资金流向'), findsOneWidget);
    expect(find.text('海外与美联储'), findsOneWidget);
    expect(find.text('消息与政策'), findsOneWidget);
    expect(find.textContaining('两市成交'), findsWidgets);
    expect(find.textContaining('北向资金：未披露'), findsOneWidget);
    expect(find.text('美元指数'), findsOneWidget);
    expect(find.textContaining('10年 4.98% -1.0bp'), findsOneWidget);
    expect(find.textContaining('中美10年利差 -3.47%'), findsOneWidget);
    expect(find.textContaining('美联储动向（按标题识别）：加息'), findsOneWidget);
    expect(find.textContaining('尾盘大资金发力'), findsOneWidget);

    // AI 宏观解读：独立页不要求个股代码，focus=macro
    expect(find.text('AI 宏观解读'), findsOneWidget);
    await tester.tap(find.text('宏观解读'));
    await tester.pumpAndSettle();
    expect(repo.lastFocus, 'macro');
    expect(repo.lastCode, '');
    expect(find.textContaining('市场温度偏冷（40.3分）'), findsOneWidget);
    expect(find.textContaining('模型 glm-5.4'), findsOneWidget);

    expect(tester.takeException(), isNull);
  });

  testWidgets('大盘情绪页：initialDay 生效，无效日期回退最近交易日', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final repo = _FakeRepo();
    await tester.pumpWidget(_app(repo, initialDay: '2026-12-17'));
    await tester.pumpAndSettle();
    expect(repo.lastDay, '2026-12-17');

    final repo2 = _FakeRepo();
    await tester.pumpWidget(_app(repo2, initialDay: '2020-01-01'));
    await tester.pumpAndSettle();
    expect(repo2.lastDay, '2026-12-18');
    expect(tester.takeException(), isNull);
  });

  testWidgets('大盘情绪页：温度不可用时只显示降级说明，不显示假分数', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 2200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final repo = _DegradedRepo();

    await tester.pumpWidget(_app(repo));
    await tester.pumpAndSettle();

    expect(find.text('市场温度'), findsOneWidget);
    expect(find.text('目标日数据不足，无法计算市场温度'), findsOneWidget);
    expect(find.text('计算规则'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

class _DegradedRepo extends _FakeRepo {
  @override
  Future<MacroSnapshot> macroSnapshot({String? day, bool news = true}) async {
    final json = Map<String, dynamic>.from(macroJson);
    json['temperature'] = {
      'available': false,
      'date': '2026-12-18',
      'note': '目标日数据不足，无法计算市场温度',
      'dimensions': [],
      'history': [],
    };
    return MacroSnapshot.fromJson(json);
  }
}
