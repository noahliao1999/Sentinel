import '../analysis/market_repository.dart';

/// 打板四池的筛选与占比逻辑（纯函数，便于单测）。
/// pool: 0=涨停板 1=涨停炸板 2=跌停板 3=跌停炸板

const poolLabels = ['涨停板', '涨停炸板', '跌停板', '跌停炸板'];

List<LimitPoolItem> poolItems(LimitPoolsSnapshot snap, int pool) {
  switch (pool) {
    case 0:
      return snap.limitUp;
    case 1:
      return snap.brokenUp;
    case 2:
      return snap.limitDown;
    default:
      return snap.brokenDown;
  }
}

/// 该池在同一对（涨停板+涨停炸板 或 跌停板+跌停炸板）中的占比（%）。
double poolShare(LimitPoolsSnapshot snap, int pool) {
  final s = snap.summary;
  if (pool < 2) {
    final total = s.limitUp + s.brokenUp;
    final count = pool == 0 ? s.limitUp : s.brokenUp;
    return total == 0 ? 0 : count / total * 100;
  }
  final total = s.limitDown + s.brokenDown;
  final count = pool == 2 ? s.limitDown : s.brokenDown;
  return total == 0 ? 0 : count / total * 100;
}

bool isChinextOrStar(String code) =>
    code.startsWith('300') ||
    code.startsWith('301') ||
    code.startsWith('688') ||
    code.startsWith('689');

bool matchPoolFilter(LimitPoolItem x, int pool, String id) {
  if (id == 'all') return true;
  switch (pool) {
    case 0:
      switch (id) {
        case 'one_word':
          return x.oneWord;
        case 'resume':
          return (x.openTimes ?? 0) > 0;
        case 'first':
          return (x.boards ?? 1) <= 1;
        case 'board2':
          return x.boards == 2;
        case 'board3':
          return (x.boards ?? 0) >= 3;
      }
      break;
    case 1:
      switch (id) {
        case 'prev_first':
          return (x.prevBoards ?? 0) == 1;
        case 'prev_multi':
          return (x.prevBoards ?? 0) >= 2;
        case 'open2':
          return (x.openTimes ?? 0) >= 2;
        case 'open5':
          return (x.openTimes ?? 0) >= 5;
      }
      break;
    case 2:
      switch (id) {
        case 'one_word_down':
          return x.oneWord;
        case 'resume':
          return (x.openTimes ?? 0) > 0;
        case 'first_day':
          return (x.days ?? 1) <= 1;
        case 'multi_day':
          return (x.days ?? 0) >= 2;
      }
      break;
    default:
      switch (id) {
        case 'prev_down':
          return (x.prevDownStreak ?? 0) >= 1;
        case 'chinext':
          return isChinextOrStar(x.code);
      }
  }
  return true;
}

class PoolFilterSpec {
  const PoolFilterSpec({
    required this.id,
    required this.label,
    required this.count,
    required this.percent,
  });

  final String id;
  final String label;
  final int count;
  final double percent;
}

/// 各池筛选项与命中数/占比（占该池总数）。
/// 历史日期本地近似时没有开板次数数据，自动隐藏依赖 openTimes 的筛选项。
List<PoolFilterSpec> buildPoolFilters(LimitPoolsSnapshot snap, int pool) {
  final items = poolItems(snap, pool);
  final defs = <List<String>>[
    ['all', '全部'],
  ];
  switch (pool) {
    case 0:
      defs.addAll([
        ['one_word', '一字板'],
        ['resume', '回封'],
        ['first', '首板'],
        ['board2', '2板'],
        ['board3', '3板+'],
      ]);
      break;
    case 1:
      defs.addAll([
        ['prev_first', '昨日首板'],
        ['prev_multi', '昨日连板'],
      ]);
      if (snap.fromEastmoney) {
        defs.addAll([
          ['open2', '炸板≥2次'],
          ['open5', '炸板≥5次'],
        ]);
      }
      break;
    case 2:
      defs.addAll([
        ['one_word_down', '一字跌停'],
        ['multi_day', '连跌≥2天'],
        ['first_day', '首跌'],
      ]);
      if (snap.fromEastmoney) {
        defs.add(['resume', '回封(开板)']);
      }
      break;
    default:
      defs.addAll([
        ['prev_down', '昨日跌停'],
        ['chinext', '20cm'],
      ]);
  }
  final total = items.length;
  return defs.map((d) {
    final n = items.where((x) => matchPoolFilter(x, pool, d[0])).length;
    return PoolFilterSpec(
      id: d[0],
      label: d[1],
      count: n,
      percent: total == 0 ? 0 : n / total * 100,
    );
  }).toList();
}

List<LimitPoolItem> applyPoolFilter(
        List<LimitPoolItem> items, int pool, String filterId) =>
    filterId == 'all'
        ? items
        : items.where((x) => matchPoolFilter(x, pool, filterId)).toList();

/// 金额（单位：万元）格式化为带单位的易读文本：
/// ≥1 亿元显示「x.xx亿」，否则显示「x万」；无数据显示「—」。
String amountLabel(double? wan) {
  if (wan == null || wan.isNaN) return '—';
  if (wan.abs() >= 10000) {
    return '${(wan / 10000).toStringAsFixed(2)}亿';
  }
  return '${wan.toStringAsFixed(0)}万';
}

/// 按名称/代码/行业模糊搜索。
List<LimitPoolItem> searchPoolItems(List<LimitPoolItem> items, String keyword) {
  final k = keyword.trim().toLowerCase();
  if (k.isEmpty) return items;
  return items
      .where((x) =>
          x.name.toLowerCase().contains(k) ||
          x.code.toLowerCase().contains(k) ||
          x.tsCode.toLowerCase().contains(k) ||
          x.industry.toLowerCase().contains(k))
      .toList();
}
