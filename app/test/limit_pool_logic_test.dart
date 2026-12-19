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
              'first_time': '09:25:00',
              'fund_wan': 3499.3,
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
            }),
        _item(
            code: '600001',
            name: '测试封板',
            extra: {'boards': 1, 'open_times': 1, 'one_word': false}),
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
    expect(applyPoolFilter(snap.limitUp, 0, 'resume').length, 2);
    expect(applyPoolFilter(snap.limitUp, 0, 'all').length, 3);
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

  test('本地日线近似时隐藏依赖开板次数的筛选项', () {
    final snap = LimitPoolsSnapshot.fromJson(_snapshotJson(eastmoney: false));
    expect(snap.fromEastmoney, isFalse);
    final ids0 = buildPoolFilters(snap, 0).map((e) => e.id).toSet();
    final ids1 = buildPoolFilters(snap, 1).map((e) => e.id).toSet();
    final ids2 = buildPoolFilters(snap, 2).map((e) => e.id).toSet();
    expect(ids0.contains('resume'), isTrue); // T 字板近似仍可用
    expect(ids1.contains('open2'), isFalse);
    expect(ids1.contains('open5'), isFalse);
    expect(ids2.contains('resume'), isFalse);
  });
}
