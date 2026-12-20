import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:app/core/api_client.dart';
import 'package:app/core/app_theme.dart';
import 'package:app/core/local_store.dart';
import 'package:app/features/analysis/market_repository.dart';
import 'package:app/features/funds/funds_models.dart';
import 'package:app/features/funds/funds_store.dart';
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

  @override
  Future<LimitUpPlaybookSnapshot> limitUpPlaybook(
      {String? day, String? code, bool refresh = false}) async {
    return LimitUpPlaybookSnapshot.fromJson(playbookSnapshotJson);
  }

  @override
  Future<LimitUpReviewSnapshot> limitUpReview(
      {String? day, int window = 20, bool refresh = false}) async {
    return LimitUpReviewSnapshot.fromJson(reviewSnapshotJson);
  }
}

Map<String, dynamic> _planJson({
  required String code,
  required String name,
  required String bias,
  required String biasLabel,
  required String setupLabel,
  required int boards,
  required bool oddsOk,
  Map<String, dynamic> extra = const {},
}) =>
    {
      'code': code,
      'ts_code': code.startsWith('6') ? '$code.SH' : '$code.SZ',
      'name': name,
      'industry': '元器件',
      'close': 13.46,
      'boards': boards,
      'stat': boards >= 3 ? '9天5板' : '$boards板',
      'one_word': false,
      't_word': false,
      'resume': false,
      'open_times': 0,
      'first_time': '09:30:00',
      'last_time': '09:30:00',
      'fund_wan': 3499.3,
      'seal_ratio_pct': 0.46,
      'float_mv_yi': 75.62,
      'turnover_rate': 12.12,
      'amount_wan': 91656.4,
      'seal_grade': 'strong',
      'seal_grade_label': '强封',
      'setup': 'one_word_high',
      'setup_label': setupLabel,
      'bias': bias,
      'bias_label': biasLabel,
      'max_position_pct': bias == 'avoid' ? 0 : (bias == 'focus' ? 20 : 10),
      'max_position_text':
          bias == 'avoid' ? '0成（只观察）' : (bias == 'focus' ? '≤2成' : '≤1成'),
      'score': 5,
      'summary': '$setupLabel·$biasLabel跟踪：竞价 ≥ +7.0% 且量能达标可等回封确认',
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
            'label': '竞价金额',
            'detail': '≥ 4583 万（昨日成交额的 5%）为量能达标；缩量高开谨防冲高回落',
          },
          {
            'label': '板块联动',
            'detail': '元器件 今日涨停 2 只、最高 3 板，观察同板块个股竞价是否同步高开',
          },
          {
            'label': '同梯队',
            'detail': '昨日3板+ 2 只今日已实现：晋级率 0.0%、平均开盘 6.63%',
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
          'condition': '竞价高开 ≥ +7.0%、竞价额 ≥ 4583 万，且同板块未集体低开',
          'hold': '继续持有：封板不动；冲高后放量开板且 15 分钟内不回封，减半仓',
          'entry': '不追缩量一字/秒板；等开板换手后回封确认，或放量突破分时前高再打板',
          'position': '≤2成',
        },
        {
          'key': 'neutral',
          'label': '符合预期',
          'condition': '竞价在 +1.0% ~ +7.0%（平开/小幅高开），量能一般',
          'hold': '持有观察：开盘不破昨收可继续拿；跌破分时均线且放量走弱减仓',
          'entry': '观察开盘 30 分钟能否分歧转一致（放量上攻或回封）再轻仓；冲高回落不接',
          'position': '≤1成',
        },
        {
          'key': 'weak',
          'label': '低于预期',
          'condition': '竞价 < +1.0% 或竞价缩量、同板块集体低开',
          'hold': '竞价或开盘反抽减仓/离场；跌破 12.79 元（-5%）止损，不补仓',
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
      'odds': oddsOk
          ? {
              'available': true,
              'prob_pct': 59.6,
              'raw_rate_pct': 63.1,
              'base_rate_pct': 21.9,
              'sample_count': 160,
              'level': '连板高度×封板形态×量能',
              'ci_low_pct': 55.4,
              'ci_high_pct': 70.2,
              'sample_warning': false,
            }
          : {'available': false, 'note': '目标日之前没有可用于统计的历史封板样本'},
      'risks': [
        '一字板次日多高开，买点需等开板换手回封，谨防冲高回落',
        '昨日3板+ 2 只晋级率仅 0.0%，高位接力赔率不佳',
      ],
      ...extra,
    };

final playbookSnapshotJson = {
  'available': true,
  'date': '2026-12-18',
  'next_label': '下一交易日',
  'source': 'eastmoney',
  'from_eastmoney': true,
  'note': '预演计划基于所选交易日收盘后的真实数据，不是预测也不构成投资建议。',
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
    'board_dist': {'1': 40, '2': 8, '3+': 2},
    'prev_premium': {
      'available': true,
      'date': '2026-12-18',
      'prev_date': '2026-12-17',
      'avg_pct': 1.97,
      'avg_open_pct': 3.31,
      'red_rate': 58.0,
      'promotion_rate': 22.0,
      'broken_rate': 12.0,
      'limit_down_rate': 2.0,
      'big_drop_rate': 14.0,
    },
    'ladder': [
      {
        'key': '1',
        'label': '首板',
        'total': 42,
        'promotion_rate': 21.4,
        'avg_pct': 1.78,
        'avg_open_pct': 3.0,
        'red_rate': 55.0,
      },
      {
        'key': '2',
        'label': '2板',
        'total': 6,
        'promotion_rate': 33.3,
        'avg_pct': 2.24,
        'avg_open_pct': 4.34,
        'red_rate': 66.7,
      },
      {
        'key': '3+',
        'label': '3板+',
        'total': 2,
        'promotion_rate': 0.0,
        'avg_pct': 4.97,
        'avg_open_pct': 6.63,
        'red_rate': 100.0,
      },
    ],
    'position': {
      'cap': '≤2成',
      'advice': '偏冷：仓位 ≤1~2 成，优先首板与低位，谨慎高位接力',
    },
    'summary': '市场温度 40.0·偏冷；今日封板率 74.6%；昨日涨停今日平均 1.97%、晋级率 22.0%。',
  },
  'counts': {'focus': 1, 'watch': 1, 'avoid': 1},
  'plans': [
    _planJson(
        code: '002045',
        name: '国光电器',
        bias: 'focus',
        biasLabel: '重点',
        setupLabel: '一字高标',
        boards: 3,
        oddsOk: true),
    _planJson(
        code: '000586',
        name: '汇源通信',
        bias: 'watch',
        biasLabel: '观察',
        setupLabel: '高标连板',
        boards: 3,
        oddsOk: false),
    _planJson(
        code: '000002',
        name: '弱封示例',
        bias: 'avoid',
        biasLabel: '回避',
        setupLabel: '首板弱封',
        boards: 1,
        oddsOk: false,
        extra: {'summary': '首板弱封·回避：封板或环境偏弱，仅作情绪观察，不参与接力'}),
  ],
};

final reviewSnapshotJson = {
  'available': true,
  'date': '2026-12-18',
  'window': 20,
  'start': '2026-11-20',
  'end': '2026-12-17',
  'days': 20,
  'stock_days': 1855,
  'overall': {
    'total': 1855,
    'quoted': 1852,
    'avg_pct': 3.36,
    'median_pct': 3.39,
    'avg_open_pct': 2.42,
    'red_rate': 66.7,
    'promotion_rate': 23.5,
    'broken_rate': 8.7,
    'limit_down_rate': 2.2,
    'big_drop_rate': 10.4,
  },
  'summary': {
    'verdict_key': 'mild',
    'verdict':
        '近 20 个交易日：重点组次日平均 +3.52%（351 条，晋级率 31.3%），回避组 +2.85%（262 条，晋级率 27.1%），差值 +0.67 个百分点。有一定区分度，但仍需结合个股定位与竞价确认。',
    'spread_pct': 0.67,
    'focus_avg_pct': 3.52,
    'avoid_avg_pct': 2.85,
    'focus_promotion_rate': 31.3,
    'avoid_promotion_rate': 27.1,
    'focus_total': 351,
    'avoid_total': 262,
  },
  'dimensions': [
    {
      'key': 'bias',
      'label': '优先级',
      'desc': '预演给出的重点 / 观察 / 回避，重点组应显著跑赢回避组',
      'groups': [
        {
          'key': 'focus',
          'label': '重点',
          'total': 351,
          'quoted': 351,
          'avg_pct': 3.52,
          'median_pct': 3.33,
          'avg_open_pct': 3.65,
          'red_rate': 69.0,
          'promotion_rate': 31.3,
          'broken_rate': 12.3,
          'limit_down_rate': 1.4,
          'big_drop_rate': 6.8,
        },
        {
          'key': 'watch',
          'label': '观察',
          'total': 1242,
          'quoted': 1242,
          'avg_pct': 3.42,
          'median_pct': 3.5,
          'avg_open_pct': 2.25,
          'red_rate': 66.4,
          'promotion_rate': 20.5,
          'broken_rate': 7.6,
          'limit_down_rate': 2.3,
          'big_drop_rate': 11.6,
        },
        {
          'key': 'avoid',
          'label': '回避',
          'total': 262,
          'quoted': 262,
          'avg_pct': 2.85,
          'median_pct': 3.03,
          'avg_open_pct': 1.54,
          'red_rate': 65.3,
          'promotion_rate': 27.1,
          'broken_rate': 9.5,
          'limit_down_rate': 2.7,
          'big_drop_rate': 9.2,
        },
      ],
    },
    {
      'key': 'setup',
      'label': '定位标签',
      'desc': '按连板高度、一字形态与封板强度划分的定位',
      'groups': [
        {
          'key': 'first_board',
          'label': '首板',
          'total': 1401,
          'quoted': 1401,
          'avg_pct': 3.58,
          'median_pct': 3.75,
          'avg_open_pct': 2.34,
          'red_rate': 68.0,
          'promotion_rate': 22.3,
          'broken_rate': 7.7,
          'limit_down_rate': 2.1,
          'big_drop_rate': 10.3,
        },
      ],
    },
  ],
  'daily': [],
  'note': '验证口径：对验证区间每个交易日的涨停股按预演计划同一套规则打标签，再看下一交易日真实表现。',
};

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
  void Function(String, String, String)? onPlaybookTap,
  LocalStore? store,
}) =>
    MaterialApp(
      theme: AppTheme.dark,
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: LimitUpMarketView(
            baseUrl: 'http://127.0.0.1:1',
            repository: _FakeMarketRepo(),
            store: store,
            onStockTap: onStockTap == null
                ? null
                : (item, day) => onStockTap(item, day),
            onTrackTap: onTrackTap == null
                ? null
                : (item, day) => onTrackTap(item, day),
            onPlaybookTap: onPlaybookTap,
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

  testWidgets('明日预演：市场环境 + 竞价条件 + 三档情景 + 筛选与详情跳转', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    String? tappedCode;
    String? tappedDay;
    String? tappedName;

    await tester.pumpWidget(_app(onPlaybookTap: (code, day, name) {
      tappedCode = code;
      tappedDay = day;
      tappedName = name;
    }));
    await tester.pumpAndSettle();

    await tester.tap(find.text('明日预演'));
    await tester.pumpAndSettle();

    // 市场环境条：温度 / 封板率 / 昨日涨停今日溢价 / 梯队晋级 / 仓位建议
    expect(find.text('40.0 · 偏冷'), findsOneWidget);
    expect(find.text('今日封板率'), findsOneWidget);
    expect(find.text('74.6%'), findsOneWidget);
    expect(find.text('昨日涨停今日'), findsOneWidget);
    expect(find.text('+1.97%'), findsOneWidget);
    expect(find.text('建议仓位'), findsOneWidget);
    expect(find.text('≤2成'), findsWidgets);
    expect(find.text('首板 21.4% · 42只'), findsOneWidget);
    expect(find.text('3板+ 0.0% · 2只'), findsOneWidget);
    expect(find.text('偏冷：仓位 ≤1~2 成，优先首板与低位，谨慎高位接力'), findsOneWidget);
    expect(find.text('2026-12-18 收盘后 → 下一交易日'), findsOneWidget);

    // 优先级筛选
    expect(find.text('全部 3'), findsOneWidget);
    expect(find.text('重点 1'), findsOneWidget);
    expect(find.text('观察 1'), findsOneWidget);
    expect(find.text('回避 1'), findsOneWidget);

    // 默认选中重点股：左侧列表 + 右侧完整预案
    expect(find.text('国光电器'), findsWidgets);
    expect(find.text('重点 · 一字高标'), findsOneWidget);
    expect(find.text('竞价观察'), findsOneWidget);
    expect(find.text('强 ≥ +7.0%'), findsOneWidget);
    expect(find.text('平 +1.0% ~ +7.0%'), findsOneWidget);
    expect(find.text('弱 < +1.0%'), findsOneWidget);
    expect(find.text('竞价额参考 ≥ 4583万'), findsOneWidget);
    expect(find.text('高开 ≥ +7.0% 为强；+1.0% ~ +7.0% 为平；< +1.0% 为弱'), findsOneWidget);
    expect(find.text('板块联动'), findsOneWidget);
    expect(find.textContaining('观察同板块个股竞价是否同步高开'), findsOneWidget);

    // 三档情景：条件 + 空仓/持仓动作 + 仓位
    expect(find.text('情景预演'), findsOneWidget);
    expect(find.text('强势超预期'), findsOneWidget);
    expect(find.text('符合预期'), findsOneWidget);
    expect(find.text('低于预期'), findsOneWidget);
    expect(find.textContaining('空仓：不追缩量一字/秒板'), findsOneWidget);
    expect(find.textContaining('持仓：继续持有：封板不动'), findsOneWidget);
    expect(find.textContaining('空仓：放弃，不抄底'), findsOneWidget);
    expect(find.textContaining('跌破 12.79 元（-5%）止损'), findsOneWidget);

    // 关键价位 / 概率 / 风控
    expect(find.text('关键价位'), findsOneWidget);
    expect(find.text('14.81'), findsOneWidget);
    expect(find.text('12.11'), findsOneWidget);
    expect(find.text('12.79（-5%）'), findsOneWidget);
    expect(find.text('次日再封概率'), findsOneWidget);
    expect(find.textContaining('历史同特征 160 例'), findsOneWidget);
    expect(find.text('风控提示'), findsOneWidget);
    expect(find.textContaining('一字板次日多高开'), findsOneWidget);

    // 预演规则验证面板：结论 + 维度表 + 切换维度
    expect(find.text('预演规则验证'), findsOneWidget);
    expect(find.text('2026-11-20 ~ 2026-12-17 · 近 20 个交易日 · 1855 条涨停样本'), findsOneWidget);
    expect(find.text('有一定区分度'), findsOneWidget);
    expect(find.textContaining('重点组次日平均 +3.52%'), findsOneWidget);
    expect(find.text('次日均涨'), findsOneWidget);
    expect(find.text('晋级率'), findsOneWidget);
    expect(find.text('+3.52%'), findsWidgets);
    expect(find.text('全样本基准：次日平均 +3.36% · 中位 +3.39% · 收红 66.7% · 晋级 23.5%'),
        findsOneWidget);
    await tester.ensureVisible(find.text('定位标签'));
    await tester.tap(find.text('定位标签'));
    await tester.pumpAndSettle();
    expect(find.text('+3.58%'), findsOneWidget);
    await tester.tap(find.text('优先级'));
    await tester.pumpAndSettle();

    // 切到「观察」：详情切换为汇源通信，无样本时降级提示
    await tester.ensureVisible(find.text('观察 1'));
    await tester.tap(find.text('观察 1'));
    await tester.pumpAndSettle();
    expect(find.text('汇源通信'), findsWidgets);
    expect(find.text('国光电器'), findsNothing);
    expect(find.text('观察 · 高标连板'), findsOneWidget);
    expect(find.text('目标日之前没有可用于统计的历史封板样本'), findsOneWidget);

    // 点击详情标题名称跳转个股详情
    await tester.tap(find.text('汇源通信').last);
    await tester.pump();
    expect(tappedCode, '000586.SZ');
    expect(tappedDay, '2026-12-18');
    expect(tappedName, '汇源通信');

    // 切到「回避」
    await tester.ensureVisible(find.text('回避 1'));
    await tester.tap(find.text('回避 1'));
    await tester.pumpAndSettle();
    expect(find.text('弱封示例'), findsWidgets);
    expect(find.text('回避 · 首板弱封'), findsOneWidget);
  });

  testWidgets('明日预演窄窗口不溢出', (tester) async {
    await tester.binding.setSurfaceSize(const Size(720, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();
    await tester.tap(find.text('明日预演'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('竞价观察'), findsOneWidget);
    expect(find.text('情景预演'), findsOneWidget);
  });

  testWidgets('按计划建仓：读取真实账户按仓位上限算股数并带入止损价', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(1400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final local = await LocalStore.create();
    final funds = FundStore(local);
    await funds.load();
    await funds.updateAccount(initialCash: 100000, cash: 100000);

    await tester.pumpWidget(_app(store: local));
    await tester.pumpAndSettle();
    await tester.tap(find.text('明日预演'));
    await tester.pumpAndSettle();

    // 重点股本预演仓位上限 ≤2 成，按钮在预案卡上
    await tester.ensureVisible(find.text('按计划建仓（≤2成）'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('按计划建仓（≤2成）'));
    await tester.pumpAndSettle();

    // 弹窗读取真实账户：总资产 10 万 × 2 成 = 2 万预算，13.46 元 → 1400 股
    expect(find.text('按计划建仓 · 国光电器'), findsOneWidget);
    expect(find.textContaining('真实账户：总资产 ¥100000.00'), findsOneWidget);
    expect(find.textContaining('计划预算 ¥20000.00（总资产 × 2 成'), findsOneWidget);
    expect(find.textContaining('按参考价可买 1,400 股'), findsOneWidget);
    expect(find.widgetWithText(TextField, '13.46'), findsOneWidget);
    expect(find.widgetWithText(TextField, '1400'), findsOneWidget);
    expect(find.widgetWithText(TextField, '12.79'), findsOneWidget);
    expect(find.textContaining('预计占用 ¥18844.00（占总资产 18.8%）'), findsOneWidget);

    await tester.tap(find.text('写入持仓'));
    await tester.pumpAndSettle();

    final check = FundStore(local);
    await check.load();
    final pos = check.account.positions.single;
    expect(pos.code, '002045');
    expect(pos.name, '国光电器');
    expect(pos.shares, 1400);
    expect(pos.costPrice, 13.46);
    expect(pos.lastPrice, 13.46);
    expect(pos.stopPrice, 12.79);
    expect(find.textContaining('已写入持仓：国光电器 1,400 股'), findsOneWidget);
  });

  testWidgets('按计划建仓：回避标的不允许写入，已有持仓提示覆盖', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(1400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final local = await LocalStore.create();
    final funds = FundStore(local);
    await funds.load();
    await funds.updateAccount(initialCash: 100000, cash: 100000);

    await tester.pumpWidget(_app(store: local));
    await tester.pumpAndSettle();
    await tester.tap(find.text('明日预演'));
    await tester.pumpAndSettle();

    // 切到回避标的
    await tester.ensureVisible(find.text('回避 1'));
    await tester.tap(find.text('回避 1'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('按计划建仓（0成（只观察））'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('按计划建仓（0成（只观察））'));
    await tester.pumpAndSettle();
    expect(find.text('按计划建仓 · 弱封示例'), findsOneWidget);
    expect(find.textContaining('该股预演为「回避」，计划仓位 0 成'), findsOneWidget);
    final btn = tester.widget<FilledButton>(find.widgetWithText(FilledButton, '写入持仓'));
    expect(btn.onPressed, isNull);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('按计划建仓 · 弱封示例'), findsNothing);

    // 重点股已有持仓时弹窗提示将覆盖
    await funds.addPosition(Position(
      code: '002045',
      name: '国光电器',
      shares: 300,
      costPrice: 12.5,
      lastPrice: 13.0,
      stopPrice: 12.0,
    ));
    await tester.ensureVisible(find.text('重点 1'));
    await tester.tap(find.text('重点 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('按计划建仓（≤2成）'));
    await tester.pumpAndSettle();
    expect(find.textContaining('该股已有持仓：300 股 · 成本 12.50 · 止损 12.00'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
  });
}
