import 'package:flutter_test/flutter_test.dart';

import 'package:app/features/analysis/market_repository.dart';
import 'package:app/features/limitup/limit_pool_logic.dart';

Map<String, dynamic> _item({
  required String code,
  required String name,
  Map<String, dynamic> extra = const {},
}) =>
    {
      'code': code,
      'ts_code': code.startsWith('6') ? '$code.SH' : '$code.SZ',
      'name': name,
      'industry': '测试行业',
      'close': 10.0,
      'pct_chg': 10.0,
      'amount_wan': 10000.0,
      ...extra,
    };

Map<String, dynamic> _snapshotJson({required bool eastmoney}) => {
      'date': '2026-12-18',
      'source': eastmoney ? 'eastmoney' : 'local_daily',
      'from_eastmoney': eastmoney,
      'note': '测试口径',
      'summary': {
        'limit_up': 3,
        'broken_up': 1,
        'limit_down': 2,
        'broken_down': 2,
        'up_sealed_rate': 75.0,
        'down_sealed_rate': 50.0,
        'one_word': 1,
        'one_word_rate': 33.3,
        'resume': 2,
        'resume_rate': 66.7,
        'multi_board': 2,
        'multi_board_rate': 66.7,
        'max_board': 3,
        'board_dist': {'1': 1, '2': 1, '3+': 1},
      },
      'limit_up': [
        _item(
            code: '002045',
            name: '国光电器',
            extra: {
              'boards': 3,
              'open_times': 0,
              'one_word': true,
              if (eastmoney) ...{
                'first_time': '09:25:00',
                'fund_wan': 3499.3,
                'float_mv_yi': 75.62,
              },
            }),
        _item(
            code: '000586',
            name: '汇源通信',
            extra: {
              'boards': 2,
              'open_times': 5,
              'one_word': false,
              't_word': false,
              'last_time': '14:48:51',
              if (eastmoney) ...{
                'first_time': '09:30:03',
                'fund_wan': 2408.4,
                'float_mv_yi': 23.69,
              },
            }),
        _item(
            code: '600001',
            name: '测试封板',
            extra: {
              'boards': 1,
              'open_times': 1,
              'one_word': false,
              if (eastmoney) ...{
                'first_time': '10:30:00',
                'fund_wan': 20000.0,
                'float_mv_yi': 50.0,
              },
            }),
      ],
      'broken_up': [
        _item(
            code: '600376',
            name: '首开股份',
            extra: {'open_times': 7, 'prev_boards': 4, 'stat': '5天4板'}),
      ],
      'limit_down': [
        _item(
            code: '000656',
            name: '金科股份',
            extra: {
              'days': 5,
              'open_times': 0,
              'one_word': true,
              'pct_chg': -10.53,
            }),
        _item(
            code: '000926',
            name: '福星股份',
            extra: {'days': 2, 'open_times': 16, 'one_word': false}),
      ],
      'broken_down': [
        _item(
            code: '000001',
            name: '平安银行',
            extra: {'low_pct': -10.0, 'pct_chg': -7.0, 'prev_down_streak': 1}),
        _item(
            code: '300338',
            name: '*ST开元',
            extra: {
              'low_pct': -19.85,
              'pct_chg': -2.29,
              'prev_down_streak': 0,
            }),
      ],
    };

void main() {
  test('LimitPoolsSnapshot 解析四池与汇总', () {
    final snap = LimitPoolsSnapshot.fromJson(_snapshotJson(eastmoney: true));
    expect(snap.date, '2026-12-18');
    expect(snap.fromEastmoney, isTrue);
    expect(snap.limitUp.length, 3);
    expect(snap.brokenUp.single.prevBoards, 4);
    expect(snap.limitDown.length, 2);
    expect(snap.brokenDown.length, 2);
    expect(snap.summary.upSealedRate, 75.0);
    expect(snap.summary.boardDist['3+'], 1);
    expect(snap.limitUp.first.displayName, '国光电器');
    expect(snap.limitUp.first.tsCode, '002045.SZ');
    expect(snap.limitUp.first.fundWan, 3499.3);
    expect(snap.brokenDown[1].lowPct, -19.85);
    expect(snap.brokenUp.first.tsCode, '600376.SH');
  });

  test('四池占比与筛选项命中数/占比', () {
    final snap = LimitPoolsSnapshot.fromJson(_snapshotJson(eastmoney: true));
    expect(poolShare(snap, 0), closeTo(75.0, 0.01));
    expect(poolShare(snap, 1), closeTo(25.0, 0.01));
    expect(poolShare(snap, 2), closeTo(50.0, 0.01));
    expect(poolShare(snap, 3), closeTo(50.0, 0.01));

    final f0 = {for (final s in buildPoolFilters(snap, 0)) s.id: s};
    expect(f0['all']!.count, 3);
    expect(f0['one_word']!.count, 1);
    expect(f0['one_word']!.percent, closeTo(33.3, 0.1));
    expect(f0['resume']!.count, 2);
    expect(f0['first']!.count, 1);
    expect(f0['board2']!.count, 1);
    expect(f0['board3']!.count, 1);
    expect(f0['non_one']!.count, 2);
    expect(f0['strong']!.count, 2); // 一字板国光 + 封单比4%的测试封板
    expect(f0['early']!.count, 2); // 首封 09:25 / 09:30
    expect(f0['small']!.count, 3); // 流通市值均 ≤100 亿
    expect(applyPoolFilter(snap.limitUp, 0, 'resume').length, 2);
    expect(applyPoolFilter(snap.limitUp, 0, 'all').length, 3);
    expect(applyPoolFilter(snap.limitUp, 0, 'non_one').length, 2);
    expect(applyPoolFilter(snap.limitUp, 0, 'strong').map((e) => e.name),
        containsAll(['国光电器', '测试封板']));
    expect(searchPoolItems(snap.limitUp, '平安'), isEmpty);
    expect(searchPoolItems(snap.limitUp, '000586').single.name, '汇源通信');
    expect(searchPoolItems(snap.limitUp, '国光').single.code, '002045');

    final f1 = {for (final s in buildPoolFilters(snap, 1)) s.id: s};
    expect(f1['prev_first']!.count, 0);
    expect(f1['prev_multi']!.count, 1);
    expect(f1['open2']!.count, 1);
    expect(f1['open5']!.count, 1);

    final f2 = {for (final s in buildPoolFilters(snap, 2)) s.id: s};
    expect(f2['one_word_down']!.count, 1);
    expect(f2['resume']!.count, 1);
    expect(f2['multi_day']!.count, 2);
    expect(f2['first_day']!.count, 0);

    final f3 = {for (final s in buildPoolFilters(snap, 3)) s.id: s};
    expect(f3['prev_down']!.count, 1);
    expect(f3['chinext']!.count, 1);
    expect(applyPoolFilter(snap.brokenDown, 3, 'chinext').single.name, '*ST开元');
  });

  test('金额列带单位：不足 1 亿显示 xx万，达到 1 亿显示 x.xx亿', () {
    expect(amountLabel(3499.3), '3499万');
    expect(amountLabel(91656), '9.17亿');
    expect(amountLabel(10000), '1.00亿');
    expect(amountLabel(9999), '9999万');
    expect(amountLabel(0), '0万');
    expect(amountLabel(null), '—');
  });

  test('本地日线近似时隐藏依赖东财字段的筛选项', () {
    final snap = LimitPoolsSnapshot.fromJson(_snapshotJson(eastmoney: false));
    expect(snap.fromEastmoney, isFalse);
    final ids0 = buildPoolFilters(snap, 0).map((e) => e.id).toSet();
    final ids1 = buildPoolFilters(snap, 1).map((e) => e.id).toSet();
    final ids2 = buildPoolFilters(snap, 2).map((e) => e.id).toSet();
    expect(ids0.contains('resume'), isTrue); // T 字板近似仍可用
    expect(ids0.contains('non_one'), isTrue);
    expect(ids0.contains('strong'), isFalse); // 无封单额/流通市值
    expect(ids0.contains('early'), isFalse); // 无首封时间
    expect(ids0.contains('small'), isFalse);
    expect(ids1.contains('open2'), isFalse);
    expect(ids1.contains('open5'), isFalse);
    expect(ids2.contains('resume'), isFalse);
  });

  test('封单比 = 封单额 / 流通市值，缺失返回 null', () {
    final snap = LimitPoolsSnapshot.fromJson(_snapshotJson(eastmoney: true));
    final byName = {for (final x in snap.limitUp) x.name: x};
    expect(sealRatioPct(byName['国光电器']!), closeTo(0.46, 0.01));
    expect(sealRatioPct(byName['汇源通信']!), closeTo(1.02, 0.01));
    expect(sealRatioPct(byName['测试封板']!), closeTo(4.0, 0.01));

    final local = LimitPoolsSnapshot.fromJson(_snapshotJson(eastmoney: false));
    expect(sealRatioPct(local.limitUp.first), isNull);
  });

  test('封板强度：一字强封，多次开板弱封，高封单比强封', () {
    final snap = LimitPoolsSnapshot.fromJson(_snapshotJson(eastmoney: true));
    final byName = {for (final x in snap.limitUp) x.name: x};
    expect(sealGrade(byName['国光电器']!), 'strong');
    expect(sealGrade(byName['汇源通信']!), 'weak'); // 开板 5 次
    expect(sealGrade(byName['测试封板']!), 'strong'); // 封单比 4%

    // 东财字段全缺时无法判断强度
    final bare = LimitPoolItem(
        code: '000001', tsCode: '000001.SZ', name: '测试', industry: '测试');
    expect(sealGrade(bare), '');

    // 低封单比 / 尾盘首封均判弱封；中等封单比且早封为一般
    LimitPoolItem mk({double? fund, String first = '', int? open = 0}) =>
        LimitPoolItem(
          code: '000001',
          tsCode: '000001.SZ',
          name: '测试',
          industry: '测试',
          floatMvYi: 100.0,
          fundWan: fund,
          firstTime: first,
          openTimes: open,
        );
    expect(sealGrade(mk(fund: 300, first: '09:31:00')), 'weak'); // 0.3%
    expect(sealGrade(mk(fund: 15000, first: '14:05:00', open: 1)), 'weak'); // 尾盘
    expect(sealGrade(mk(fund: 12000, first: '10:30:00', open: 1)), 'normal'); // 1.2% 但非早盘
    expect(sealGrade(mk(fund: 12000, first: '09:45:00', open: 1)), 'strong'); // 1.2%+早盘+开板≤1
  });

  test('行业热度：按涨停家数聚合，只保留≥2只的行业', () {
    LimitPoolItem mk(String name, String industry, int boards,
            {bool oneWord = false}) =>
        LimitPoolItem(
          code: name,
          tsCode: name,
          name: name,
          industry: industry,
          boards: boards,
          oneWord: oneWord,
        );
    final items = [
      mk('A', '通信设备', 3, oneWord: true),
      mk('B', '通信设备', 1),
      mk('C', '通信设备', 1),
      mk('D', '元器件', 2),
      mk('E', '元器件', 1),
      mk('F', '地产', 1),
    ];
    final heat = industryHeat(items);
    expect(heat.length, 2);
    expect(heat[0].industry, '通信设备');
    expect(heat[0].count, 3);
    expect(heat[0].maxBoards, 3);
    expect(heat[0].oneWord, 1);
    expect(heat[1].industry, '元器件');
    expect(heat[1].count, 2);
    expect(heat[1].maxBoards, 2);
    // 全部行业都只有 1 只涨停时没有主线
    expect(industryHeat([mk('F', '地产', 1), mk('G', '银行', 1)]), isEmpty);
  });

  test('表头排序：连板/封单比/首封/成交额/换手，缺失值排最后', () {
    final snap = LimitPoolsSnapshot.fromJson(_snapshotJson(eastmoney: true));
    List<String> names(String sortId, {bool desc = true}) =>
        sortPoolItems(snap.limitUp, sortId, desc: desc).map((e) => e.name).toList();

    expect(names('default'), ['国光电器', '汇源通信', '测试封板']);
    expect(names('boards'), ['国光电器', '汇源通信', '测试封板']);
    expect(names('boards', desc: false), ['测试封板', '汇源通信', '国光电器']);
    expect(names('seal_ratio'), ['测试封板', '汇源通信', '国光电器']);
    expect(names('first_time'), ['国光电器', '汇源通信', '测试封板']);
    expect(names('amount'), ['国光电器', '汇源通信', '测试封板']); // 成交额相同保持原顺序

    final local = LimitPoolsSnapshot.fromJson(_snapshotJson(eastmoney: false));
    final sorted = sortPoolItems(local.limitUp, 'seal_ratio');
    expect(sorted.map((e) => e.code).toList(),
        local.limitUp.map((e) => e.code).toList());
  });
}
