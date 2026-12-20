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
        case 'non_one':
          return !x.oneWord;
        case 'strong':
          return sealGrade(x) == 'strong';
        case 'early':
          final m = firstSealMinute(x);
          return m != null && m <= 10 * 60;
        case 'small':
          return x.floatMvYi != null && x.floatMvYi! <= 100.0;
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
        ['non_one', '非一字'],
      ]);
      // 封单比/首封时间/流通市值来自东财榜单，本地日线近似时自动隐藏
      if (items.any((x) => sealRatioPct(x) != null)) {
        defs.add(['strong', '强封']);
      }
      if (items.any((x) => firstSealMinute(x) != null)) {
        defs.add(['early', '早盘板']);
      }
      if (items.any((x) => x.floatMvYi != null)) {
        defs.add(['small', '小盘']);
      }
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

/// 封单比（%）= 封单额 / 流通市值。缺失封单额或流通市值返回 null。
/// 封单额单位万元、流通市值单位亿元：3499.3 万 / 75.62 亿 ≈ 0.46%。
double? sealRatioPct(LimitPoolItem x) {
  final fund = x.fundWan;
  final mv = x.floatMvYi;
  if (fund == null || mv == null || mv <= 0) return null;
  return fund / (mv * 10000.0) * 100.0;
}

/// 首封时间（HH:MM:SS）转为距零点的分钟数；缺省/格式异常返回 null。
int? firstSealMinute(LimitPoolItem x) {
  final t = x.firstTime.trim();
  if (t.isEmpty) return null;
  final parts = t.split(':');
  if (parts.length < 2) return null;
  final h = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  if (h == null || m == null) return null;
  return h * 60 + m;
}

/// 封板强度：strong（强封）/ normal（一般）/ weak（弱封）。
/// 规则（仅用东财榜单字段，字段全缺时返回空串）：
/// - 一字板恒为强封；
/// - 开板≥3 次、封单比<0.5%、或首次封板晚于 14:00 任一命中为弱封；
/// - 封单比≥2%，或封单比≥1% 且首封≤10:00 且开板≤1 为强封；
/// - 其余为一般。
String sealGrade(LimitPoolItem x) {
  if (x.oneWord) return 'strong';
  final ratio = sealRatioPct(x);
  final open = x.openTimes;
  final minute = firstSealMinute(x);
  if (ratio == null && open == null && minute == null) return '';
  if ((open ?? 0) >= 3) return 'weak';
  if (ratio != null && ratio < 0.5) return 'weak';
  if (minute != null && minute >= 14 * 60) return 'weak';
  if (ratio != null && ratio >= 2.0) return 'strong';
  if (ratio != null &&
      ratio >= 1.0 &&
      minute != null &&
      minute <= 10 * 60 &&
      (open ?? 0) <= 1) {
    return 'strong';
  }
  return 'normal';
}

/// 主线行业热度：按行业聚合涨停家数、最高连板与一字板数。
/// 只保留涨停家数 ≥ [minCount] 的行业（分散时返回空，提示无明显主线）。
class IndustryHeat {
  const IndustryHeat({
    required this.industry,
    required this.count,
    required this.maxBoards,
    required this.oneWord,
  });

  final String industry;
  final int count;
  final int maxBoards;
  final int oneWord;
}

List<IndustryHeat> industryHeat(
  List<LimitPoolItem> items, {
  int top = 6,
  int minCount = 2,
}) {
  final agg = <String, List<int>>{}; // [家数, 最高板, 一字数]
  for (final x in items) {
    final ind = x.industry.trim();
    if (ind.isEmpty) continue;
    final b = x.boards ?? 1;
    final a = agg.putIfAbsent(ind, () => [0, 0, 0]);
    a[0] += 1;
    if (b > a[1]) a[1] = b;
    if (x.oneWord) a[2] += 1;
  }
  final list = agg.entries
      .where((e) => e.value[0] >= minCount)
      .map((e) => IndustryHeat(
            industry: e.key,
            count: e.value[0],
            maxBoards: e.value[1],
            oneWord: e.value[2],
          ))
      .toList()
    ..sort((a, b) {
      final c = b.count.compareTo(a.count);
      if (c != 0) return c;
      final d = b.maxBoards.compareTo(a.maxBoards);
      if (d != 0) return d;
      final e = b.oneWord.compareTo(a.oneWord);
      if (e != 0) return e;
      return a.industry.compareTo(b.industry);
    });
  return list.take(top).toList();
}

/// 涨停池表头排序。sortId: default/boards/seal_ratio/first_time/amount/turnover。
/// 缺失值恒排最后；first_time 以降序表示"越早首封越靠前"。
List<LimitPoolItem> sortPoolItems(
  List<LimitPoolItem> items,
  String sortId, {
  bool desc = true,
}) {
  if (sortId == 'default') return List.of(items);
  double? valueOf(LimitPoolItem x) {
    switch (sortId) {
      case 'boards':
        return (x.boards ?? 0).toDouble();
      case 'seal_ratio':
        return sealRatioPct(x);
      case 'first_time':
        final m = firstSealMinute(x);
        return m == null ? null : -m.toDouble();
      case 'amount':
        return x.amountWan;
      case 'turnover':
        return x.turnoverRate;
    }
    return null;
  }

  final indexed = items.asMap().entries.toList();
  indexed.sort((a, b) {
    final va = valueOf(a.value);
    final vb = valueOf(b.value);
    if (va == null && vb == null) return a.key.compareTo(b.key);
    if (va == null) return 1;
    if (vb == null) return -1;
    final c = va.compareTo(vb);
    if (c == 0) return a.key.compareTo(b.key);
    return desc ? -c : c;
  });
  return indexed.map((e) => e.value).toList();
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
