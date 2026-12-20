import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:app/core/api_client.dart';
import 'package:app/core/app_theme.dart';
import 'package:app/features/analysis/market_repository.dart';
import 'package:app/features/limitup/limitup_market_view.dart';

class _FakeMarketRepo extends MarketRepository {
  _FakeMarketRepo() : super(ApiClient(baseUrl: 'http://127.0.0.1:1'));

  @override
  Future<List<String>> tradingDays() async => ['2026-12-18'];

  @override
  Future<LimitPoolsSnapshot> limitPools({String? day, bool refresh = false}) async {
    return LimitPoolsSnapshot.fromJson(snapshotJson);
  }

  @override
  Future<SentimentSnapshot> sentiment({String? day, int recent = 10}) async {
    throw Exception('测试不加载情绪');
  }

  @override
  Future<LimitUpTrackSnapshot> limitUpTrack(
      {String? day, int history = 10, bool refresh = false}) async {
    return LimitUpTrackSnapshot.fromJson(trackSnapshotJson);
  }
}

final trackSnapshotJson = {
  'available': true,
  'date': '2026-12-18',
  'prev_date': '2026-12-17',
  'source': 'local_daily',
  'from_eastmoney': false,
  'note': '昨日（2026-12-17）涨停板 4 只追踪至 2026-12-18 收盘',
  'summary': {
    'total': 4, 'traded': 4, 'suspended': 0,
    'avg_pct': 1.75, 'median_pct': 3.5, 'max_pct': 10.0, 'min_pct': -10.0,
    'red_count': 2, 'red_rate': 50.0, 'down_count': 2, 'flat_count': 0,
    'avg_open_pct': 1.88,
    'promoted_count': 1, 'promotion_rate': 25.0,
    'broken_count': 1, 'broken_rate': 25.0,
    'limit_down_count': 1, 'limit_down_rate': 25.0,
    'big_drop_count': 1, 'big_drop_rate': 25.0,
  },
  'breakdown': {
    'boards': [
      {
        'key': '1', 'label': '首板', 'total': 2, 'traded': 2,
        'promoted_count': 0, 'promotion_rate': 0.0, 'broken_count': 1,
        'avg_pct': -2.5, 'red_rate': 50.0, 'avg_open_pct': -1.5,
      },
      {
        'key': '2', 'label': '2板', 'total': 1, 'traded': 1,
        'promoted_count': 1, 'promotion_rate': 100.0, 'broken_count': 0,
        'avg_pct': 10.0, 'red_rate': 100.0, 'avg_open_pct': 9.95,
      },
    ],
    'types': [
      {
        'key': 'one_word', 'label': '一字板', 'total': 1, 'traded': 1,
        'promoted_count': 1, 'promotion_rate': 100.0, 'broken_count': 0,
        'avg_pct': 10.0, 'red_rate': 100.0, 'avg_open_pct': 9.95,
      },
      {
        'key': 'normal', 'label': '普通封板', 'total': 2, 'traded': 2,
        'promoted_count': 0, 'promotion_rate': 0.0, 'broken_count': 1,
        'avg_pct': -2.5, 'red_rate': 50.0, 'avg_open_pct': -1.5,
      },
    ],
  },
  'items': [
    {
      'code': '000586', 'ts_code': '000586.SZ', 'name': '汇源通信', 'industry': '通信',
      'yesterday_boards': 2, 'yesterday_type': '一字板', 'yesterday_stat': '2板',
      'today_close': 11.0, 'today_pct': 10.0, 'open_pct': 9.95, 'high_pct': 10.04,
      'low_pct': 9.5, 'today_amount_wan': 58237.0,
      'status': 'promoted', 'status_label': '晋级3板',
      'promoted': true, 'broken': false, 'limit_down': false, 'next_boards': 3,
    },
    {
      'code': '000002', 'ts_code': '000002.SZ', 'name': '炸板示例', 'industry': '测试',
      'yesterday_boards': 1, 'yesterday_type': '封板', 'yesterday_stat': '1板',
      'today_close': 10.5, 'today_pct': 5.0, 'open_pct': 2.0, 'high_pct': 10.0,
      'low_pct': 1.0, 'today_amount_wan': 15000.0,
      'status': 'broken', 'status_label': '炸板',
      'promoted': false, 'broken': true, 'limit_down': false, 'next_boards': null,
    },
    {
      'code': '000003', 'ts_code': '000003.SZ', 'name': '跌停示例', 'industry': '测试',
      'yesterday_boards': 1, 'yesterday_type': '封板', 'yesterday_stat': '1板',
      'today_close': 9.0, 'today_pct': -10.0, 'open_pct': -5.0, 'high_pct': -2.0,
      'low_pct': -10.0, 'today_amount_wan': 9000.0,
      'status': 'limit_down', 'status_label': '跌停',
      'promoted': false, 'broken': false, 'limit_down': true, 'next_boards': null,
    },
  ],
  'history': [
    {
      'day': '2026-12-18', 'prev_day': '2026-12-17', 'total': 4,
      'avg_pct': 1.75, 'median_pct': 3.5, 'red_rate': 50.0,
      'promoted_count': 1, 'promotion_rate': 25.0, 'broken_count': 1,
      'limit_down_count': 1, 'big_drop_count': 1,
    },
    {
      'day': '2026-12-17', 'prev_day': '2026-12-16', 'total': 5,
      'avg_pct': -0.5, 'median_pct': -0.2, 'red_rate': 40.0,
      'promoted_count': 1, 'promotion_rate': 20.0, 'broken_count': 0,
      'limit_down_count': 0, 'big_drop_count': 1,
    },
  ],
};

Map<String, dynamic> _item(String code, String name, Map<String, dynamic> extra) => {
      'code': code,
      'ts_code': code.startsWith('6') ? '$code.SH' : '$code.SZ',
      'name': name,
      'industry': '测试行业',
      'close': 12.5,
      'pct_chg': 10.0,
      'amount_wan': 58237.0,
      'turnover_rate': 8.2,
      ...extra,
    };

final snapshotJson = {
  'date': '2026-12-18',
  'source': 'eastmoney',
  'from_eastmoney': true,
  'note': '东方财富盘后榜单',
  'summary': {
    'limit_up': 2,
    'broken_up': 1,
    'limit_down': 1,
    'broken_down': 1,
    'up_sealed_rate': 66.7,
    'down_sealed_rate': 50.0,
    'one_word': 1,
    'one_word_rate': 50.0,
    'resume': 1,
    'resume_rate': 50.0,
    'multi_board': 1,
    'multi_board_rate': 50.0,
    'max_board': 3,
    'board_dist': {'1': 1, '2': 0, '3+': 1},
  },
  'limit_up': [
    _item('002045', '国光电器', {
      'boards': 3,
      'open_times': 0,
      'one_word': true,
      'first_time': '09:25:00',
      'last_time': '09:25:00',
      'fund_wan': 3499.3,
      'float_mv_yi': 75.62,
      'industry': '测试行业',
    }),
    _item('000586', '汇源通信', {
      'boards': 1,
      'open_times': 5,
      'one_word': false,
      'first_time': '09:35:00',
      'last_time': '14:48:51',
      'fund_wan': 33454.0,
      'float_mv_yi': 131.52,
      'industry': '测试行业',
    }),
    _item('000881', '中广核技', {
      'boards': 2,
      'open_times': 0,
      'one_word': false,
      'first_time': '10:20:00',
      'last_time': '10:20:00',
      'fund_wan': 10000.0,
      'float_mv_yi': 50.0,
      'industry': '通信设备',
    }),
  ],
  'broken_up': [
    _item('600376', '首开股份', {'open_times': 7, 'prev_boards': 4, 'stat': '5天4板'}),
  ],
  'limit_down': [
    _item('000656', '金科股份', {'days': 5, 'open_times': 0, 'one_word': true}),
  ],
  'broken_down': [
    _item('000001', '平安银行', {'low_pct': -10.0, 'pct_chg': -7.0, 'prev_down_streak': 1}),
  ],
};

Widget _app({
  void Function(dynamic, String)? onStockTap,
  void Function(dynamic, String)? onTrackTap,
}) =>
    MaterialApp(
      theme: AppTheme.dark,
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: LimitUpMarketView(
            baseUrl: 'http://127.0.0.1:1',
            repository: _FakeMarketRepo(),
            onStockTap: onStockTap == null
                ? null
                : (item, day) => onStockTap(item, day),
            onTrackTap: onTrackTap == null
                ? null
                : (item, day) => onTrackTap(item, day),
          ),
        ),
      ),
    );

void main() {
  testWidgets('打板页首屏：温度条 + 四池页签 + 筛选 + 表格', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    // 右上角极简日期按钮（显示当前交易日）+ 数据来源角标；不再有大的获取按钮/下拉框
    expect(find.text('2026-12-18'), findsOneWidget);
    expect(find.text('选择日期'), findsNothing);
    expect(find.text('获取打板数据'), findsNothing);
    expect(find.text('交易日'), findsNothing);
    expect(find.text('东财榜单'), findsOneWidget);
    // 隐藏的口径横幅不再占据页面顶部（只在 tooltip 中）
    expect(find.text('东方财富盘后榜单'), findsNothing);

    // 市场温度条
    expect(find.text('涨停封板率'), findsOneWidget);
    expect(find.text('66.7%'), findsOneWidget);
    expect(find.text('跌停封死率'), findsOneWidget);
    expect(find.text('最高连板'), findsOneWidget);
    expect(find.text('连板梯队'), findsOneWidget);

    // 四池页签 + 数量
    expect(find.text('涨停板'), findsOneWidget);
    expect(find.text('涨停炸板'), findsOneWidget);
    expect(find.text('跌停板'), findsOneWidget);
    expect(find.text('跌停炸板'), findsOneWidget);

    // 主线行业热度条：同一行业涨停≥2 只才展示
    expect(find.text('行业热度'), findsOneWidget);
    expect(find.text('2只'), findsOneWidget);
    expect(find.text('3板'), findsOneWidget);

    // 筛选 chip 带命中数与占比
    expect(find.text('全部 3'), findsOneWidget);
    expect(find.text('一字板 1 · 33.3%'), findsOneWidget);
    expect(find.text('回封 1 · 33.3%'), findsOneWidget);
    expect(find.text('非一字 2 · 66.7%'), findsOneWidget);
    expect(find.text('强封 2 · 66.7%'), findsOneWidget);
    expect(find.text('早盘板 2 · 66.7%'), findsOneWidget);
    expect(find.text('小盘 2 · 66.7%'), findsOneWidget);

    // 表格内容：封单额+封单比、类型+首封时间与封板强度、换手+流通市值
    expect(find.text('国光电器'), findsOneWidget);
    expect(find.text('一字板'), findsOneWidget);
    expect(find.text('回封5次'), findsOneWidget);
    expect(find.text('封单额 / 封单比'), findsOneWidget);
    expect(find.text('成交额'), findsWidgets);
    expect(find.text('封板时间'), findsNothing);
    expect(find.text('涨停统计'), findsNothing);
    expect(find.text('封单比 0.46%'), findsOneWidget);
    expect(find.text('封单比 2.54%'), findsOneWidget);
    expect(find.text('首封 09:25 · 强封'), findsOneWidget);
    expect(find.text('首封 09:35 · 弱封'), findsOneWidget);
    expect(find.text('流通 75.6亿'), findsOneWidget);
    expect(find.text('流通 132亿'), findsOneWidget);
    expect(find.text('3.35亿'), findsWidgets);
    expect(find.text('3499万'), findsWidgets);

    // 点击行业热度筛出该行业，再点取消
    await tester.tap(find.text('测试行业').first);
    await tester.pumpAndSettle();
    expect(find.text('显示 2 / 3 只'), findsOneWidget);
    expect(find.text('中广核技'), findsNothing);
    await tester.tap(find.text('× 清除行业'));
    await tester.pumpAndSettle();
    expect(find.text('中广核技'), findsOneWidget);

    // 切换池子
    await tester.tap(find.text('涨停炸板'));
    await tester.pumpAndSettle();
    expect(find.text('首开股份'), findsOneWidget);
    expect(find.text('昨日连板'), findsOneWidget);
  });

  testWidgets('点击连板个股触发详情回调，并带上交易日', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    LimitPoolItem? tapped;
    String? tappedDay;
    await tester.pumpWidget(_app(onStockTap: (item, day) {
      tapped = item as LimitPoolItem;
      tappedDay = day;
    }));
    await tester.pumpAndSettle();

    // 3 连板的国光电器：点击名称进入详情
    await tester.tap(find.text('国光电器'));
    await tester.pumpAndSettle();

    expect(tapped, isNotNull);
    expect(tapped!.code, '002045');
    expect(tappedDay, '2026-12-18');
  });

  testWidgets('整行可点击：点行业单元格也能进详情', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    LimitPoolItem? tapped;
    await tester.pumpWidget(_app(onStockTap: (item, day) {
      tapped = item as LimitPoolItem;
    }));
    await tester.pumpAndSettle();

    // 点国光电器那一行的行业单元格（非名称列；排除上方行业热度条）
    final rowIndustry = find.descendant(
        of: find.byType(DataTable), matching: find.text('测试行业')).first;
    await tester.tap(rowIndustry);
    await tester.pumpAndSettle();

    expect(tapped, isNotNull);
    expect(tapped!.code, '002045');
  });

  testWidgets('涨停池表头排序：按封单比降序/升序', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();
    double y(String name) => tester.getTopLeft(find.text(name)).dy;

    // 默认顺序（连板优先）：国光电器在最前
    expect(y('国光电器') < y('中广核技'), isTrue);

    // 点击「封单额 / 封单比」：降序 汇源 2.54% > 中广核技 2.00% > 国光 0.46%
    await tester.tap(find.text('封单额 / 封单比'));
    await tester.pumpAndSettle();
    expect(y('汇源通信') < y('中广核技'), isTrue);
    expect(y('中广核技') < y('国光电器'), isTrue);

    // 再点一次切换为升序
    await tester.tap(find.text('封单额 / 封单比'));
    await tester.pumpAndSettle();
    expect(y('国光电器') < y('中广核技'), isTrue);
    expect(y('中广核技') < y('汇源通信'), isTrue);
  });

  testWidgets('窄窗口下不溢出', (tester) async {
    await tester.binding.setSurfaceSize(const Size(720, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('涨停封板率'), findsOneWidget);
  });

  testWidgets('宽窗口下四池表格撑满可用宽度，右边不留空白', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    // 1400 窗口扣除外层 padding 与卡片 padding 后仍应有 1200+ 的表格宽度；
    // 旧实现按内容收缩只有 ~750，右侧会空一大块。
    expect(tester.getSize(find.byType(DataTable)).width, greaterThan(1200));
  });

  testWidgets('昨日追踪：切换后展示汇总、明细与历史并可跳转详情', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Object? tapped;
    String? tappedDay;

    await tester.pumpWidget(_app(onTrackTap: (item, day) {
      tapped = item;
      tappedDay = day;
    }));
    await tester.pumpAndSettle();

    expect(find.text('当日四池'), findsOneWidget);
    expect(find.text('昨日追踪'), findsOneWidget);

    await tester.tap(find.text('昨日追踪'));
    await tester.pumpAndSettle();

    // 汇总指标
    expect(find.text('昨日（2026-12-17）涨停 · 今日（2026-12-18）表现'), findsOneWidget);
    expect(find.text('平均涨幅'), findsWidgets);
    expect(find.text('+1.75%'), findsWidgets);
    expect(find.text('今日收红率'), findsWidgets);
    expect(find.text('50.0%'), findsWidgets);
    expect(find.text('晋级率'), findsWidgets);
    expect(find.text('25.0%'), findsWidgets);
    expect(find.text('炸板率'), findsWidgets);
    expect(find.text('全部有今日行情'), findsOneWidget);

    // 分梯队/分封板类型拆解
    expect(find.text('昨日梯队赚钱效应'), findsOneWidget);
    expect(find.text('首板'), findsOneWidget);
    expect(find.text('2板'), findsOneWidget);
    expect(find.text('普通封板'), findsOneWidget);
    expect(find.text('一字板'), findsWidgets);
    expect(find.text('-2.50%'), findsWidgets);
    expect(find.text('平均开盘'), findsWidgets);

    // 筛选 chip 与明细状态
    expect(find.text('全部 3'), findsOneWidget);
    expect(find.text('晋级 1'), findsOneWidget);
    expect(find.text('汇源通信'), findsOneWidget);
    expect(find.text('晋级3板'), findsOneWidget);
    expect(find.text('昨日连板'), findsOneWidget);
    expect(find.text('昨日类型'), findsOneWidget);
    expect(find.text('今日状态'), findsOneWidget);

    // 历史序列
    expect(find.text('近 2 个交易日追踪'), findsOneWidget);
    expect(find.text('2026-12-17'), findsOneWidget);

    // 筛选只看炸板
    await tester.tap(find.text('炸板 1'));
    await tester.pumpAndSettle();
    expect(find.text('炸板示例'), findsOneWidget);
    expect(find.text('汇源通信'), findsNothing);

    // 点击行回调详情，日期为目标交易日
    await tester.tap(find.text('炸板示例'));
    await tester.pump();
    expect(tapped, isNotNull);
    expect(tappedDay, '2026-12-18');
  });
}
