import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/app_theme.dart';
import '../../core/format.dart';
import '../../core/ui.dart';
import '../analysis/market_repository.dart';
import '../analysis/market_widgets.dart';
import 'limit_pool_logic.dart';

/// 打板真实数据视图：重点展示 涨停板 / 涨停炸板 / 跌停板 / 跌停炸板 四池，
/// 支持按 一字板、回封、连板等筛选并显示命中数量与占比；
/// 市场情绪周期降级为底部可折叠的辅助参考。
class LimitUpMarketView extends StatefulWidget {
  const LimitUpMarketView({super.key, required this.baseUrl});

  final String baseUrl;

  @override
  State<LimitUpMarketView> createState() => _LimitUpMarketViewState();
}

class _LimitUpMarketViewState extends MarketDataState<LimitUpMarketView> {
  ApiClient? _api;
  late final MarketRepository _marketRepo;
  LimitPoolsSnapshot? _snapshot;
  SentimentSnapshot? _sentiment;

  int _pool = 0;
  String _filterId = 'all';
  String _keyword = '';
  final _searchCtrl = TextEditingController();

  static const _poolColors = [
    AppColors.up,
    AppColors.warn,
    AppColors.down,
    AppColors.info,
  ];

  @override
  MarketRepository get repo => _marketRepo;

  @override
  Future<void> initRepository() async {
    _api = ApiClient(baseUrl: widget.baseUrl);
    _marketRepo = MarketRepository(_api!);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Future<void> reload() => _fetch(force: false);

  Future<void> _fetch({bool force = false}) async {
    if (selectedDay == null) {
      setResult(note: '暂无可用的交易日数据', error: null);
      return;
    }
    if (mounted) setState(() => loading = true);
    try {
      final snap = await repo.limitPools(day: selectedDay, refresh: force);
      SentimentSnapshot? mood;
      try {
        mood = await repo.sentiment(day: selectedDay, recent: 8);
      } catch (_) {
        mood = null; // 情绪接口失败不影响四池
      }
      if (!mounted) return;
      setState(() {
        _snapshot = snap;
        _sentiment = mood;
        note = snap.note;
        error = null;
        loading = false;
        _filterId = 'all';
        _keyword = '';
        _searchCtrl.clear();
      });
    } catch (e) {
      setResult(error: e.toString(), note: null);
    }
  }

  void _selectPool(int i) {
    if (_pool == i) return;
    setState(() {
      _pool = i;
      _filterId = 'all';
      _keyword = '';
      _searchCtrl.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        buildControls(
          label: '选择交易日',
          actionLabel: '获取打板数据',
          actionLoadingLabel: '获取中…',
          onAction: () => _fetch(force: true),
        ),
        const SizedBox(height: 16),
        buildBody(),
      ],
    );
  }

  @override
  Widget buildData() {
    final snap = _snapshot;
    if (snap == null) {
      return const EmptyHint(text: '请选择交易日并点击「获取打板数据」');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _poolCards(snap),
        const SizedBox(height: 14),
        _summaryCard(snap),
        const SizedBox(height: 14),
        _poolSection(snap),
        if (_sentiment != null) ...[
          const SizedBox(height: 14),
          _sentimentSection(_sentiment!),
        ],
        const SizedBox(height: 24),
      ],
    );
  }

  // ---------------- 四池切换卡片 ----------------

  Widget _poolCards(LimitPoolsSnapshot snap) {
    final s = snap.summary;
    return Row(
      children: List.generate(4, (i) {
        final count = poolItems(snap, i).length;
        final share = poolShare(snap, i);
        final color = _poolColors[i];
        final selected = _pool == i;
        final hint = i == 0
            ? '封板率 ${s.upSealedRate.toStringAsFixed(1)}%'
            : i == 1
                ? '炸板占比 ${share.toStringAsFixed(1)}%'
                : i == 2
                    ? '封死率 ${s.downSealedRate.toStringAsFixed(1)}%'
                    : '炸板占比 ${share.toStringAsFixed(1)}%';
        return Expanded(
          child: Padding(
            padding: EdgeInsets.only(right: i == 3 ? 0 : 10),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => _selectPool(i),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: selected ? AppColors.surfaceHover : AppColors.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                      color: selected ? color : AppColors.line,
                      width: selected ? 1.4 : 1),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(poolLabels[i],
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: selected ? AppColors.ink : AppColors.muted)),
                        const Spacer(),
                        if (selected)
                          Icon(Icons.check_circle, size: 14, color: color),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text('$count',
                            style: AppTheme.number.copyWith(
                                fontSize: 26,
                                fontWeight: FontWeight.w700,
                                color: count > 0 ? color : AppColors.muted)),
                        const SizedBox(width: 6),
                        const Text('只',
                            style: TextStyle(
                                fontSize: 11, color: AppColors.muted)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '$hint · 占比 ${share.toStringAsFixed(1)}%',
                      style: const TextStyle(
                          fontSize: 11, color: AppColors.muted),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }),
    );
  }

  // ---------------- 关键占比 ----------------

  Widget _summaryCard(LimitPoolsSnapshot snap) {
    final s = snap.summary;
    final source = snap.fromEastmoney
        ? '东方财富盘后榜单 + 本地日线'
        : '本地日线近似（该日东财榜单不可回溯）';
    return SectionCard(
      title: '关键占比',
      subtitle: '${snap.date} · $source',
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _tile(
              '涨停封板率',
              '${s.upSealedRate.toStringAsFixed(1)}%',
              hint: '涨停 ${s.limitUp} / 触板 ${s.limitUp + s.brokenUp}',
              color: AppColors.up,
              width: 180,
            ),
            _tile(
              '一字板占比',
              '${s.oneWordRate.toStringAsFixed(1)}%',
              hint: '一字板 ${s.oneWord} 只',
              color: AppColors.warn,
              width: 160,
            ),
            _tile(
              '回封占比',
              '${s.resumeRate.toStringAsFixed(1)}%',
              hint: '回封 ${s.resume} 只',
              color: AppColors.primary,
              width: 160,
            ),
            _tile(
              '连板占比',
              '${s.multiBoardRate.toStringAsFixed(1)}%',
              hint: '连板 ${s.multiBoard} 只 · 最高 ${s.maxBoard} 板',
              color: AppColors.up,
              width: 190,
            ),
            _tile(
              '连板梯队',
              '1板 ${s.boardDist['1'] ?? 0} · 2板 ${s.boardDist['2'] ?? 0} · 3板+ ${s.boardDist['3+'] ?? 0}',
              hint: '炸板会打断连板',
              width: 210,
            ),
            _tile(
              '跌停封死率',
              '${s.downSealedRate.toStringAsFixed(1)}%',
              hint: '跌停 ${s.limitDown} / 触板 ${s.limitDown + s.brokenDown}',
              color: AppColors.down,
              width: 180,
            ),
          ],
        ),
      ],
    );
  }

  Widget _tile(String label, String value,
          {String? hint, Color? color, double width = 160}) =>
      SizedBox(
        width: width,
        child: StatTile(label: label, value: value, hint: hint, color: color),
      );

  // ---------------- 当前池筛选 + 表格 ----------------

  Widget _poolSection(LimitPoolsSnapshot snap) {
    final all = poolItems(snap, _pool);
    final specs = buildPoolFilters(snap, _pool);
    final filtered = applyPoolFilter(all, _pool, _filterId);
    final items = searchPoolItems(filtered, _keyword);
    return SectionCard(
      title: '${poolLabels[_pool]}（${all.length} 只）',
      subtitle: _poolSubtitle(_pool),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: specs.map((f) {
            final selected = _filterId == f.id;
            return ChoiceChip(
              label: Text(
                '${f.label} ${f.count} · ${f.percent.toStringAsFixed(1)}%',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? AppColors.ink : AppColors.inkSoft,
                ),
              ),
              selected: selected,
              onSelected: (_) => setState(() => _filterId = f.id),
            );
          }).toList(),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _searchCtrl,
                decoration: const InputDecoration(
                  hintText: '搜索名称 / 代码 / 行业',
                  prefixIcon: Icon(Icons.search, size: 16),
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _keyword = v),
              ),
            ),
            const SizedBox(width: 12),
            Text('显示 ${items.length} / ${all.length} 只',
                style:
                    const TextStyle(fontSize: 11, color: AppColors.muted)),
          ],
        ),
        const SizedBox(height: 12),
        if (items.isEmpty)
          const EmptyHint(text: '没有符合筛选条件的股票')
        else
          _table(snap, items),
      ],
    );
  }

  String _poolSubtitle(int pool) {
    final localNote = _snapshot?.fromEastmoney == true
        ? ''
        : ' · 本地日线近似：无开板次数/封单额/封板时间，回封仅 T 字板记 1 次';
    switch (pool) {
      case 0:
        return '连板=连续涨停封板天数（炸板打断连板）；回封次数=开板后重新封板次数；'
            '排序=连板数→封单额$localNote';
      case 1:
        return '盘中触及涨停价但收盘未封住；炸板次数=当日开板次数；昨日连板=昨日封板连板数$localNote';
      case 2:
        return '收盘封死跌停；连续跌停=连续封死跌停天数；开板次数=跌停被打开后重新封死次数$localNote';
      default:
        return '盘中触及跌停价但收盘未封死（已剔除地天板）；昨日连跌=此前连续封死跌停天数$localNote';
    }
  }

  Widget _table(LimitPoolsSnapshot snap, List<LimitPoolItem> items) {
    final Widget table;
    switch (_pool) {
      case 0:
        table = _tableLimitUp(items);
        break;
      case 1:
        table = _tableBrokenUp(items);
        break;
      case 2:
        table = _tableLimitDown(items);
        break;
      default:
        table = _tableBrokenDown(items);
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: table,
    );
  }

  static const _headingStyle = TextStyle(
      fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.muted);

  DataCell _nameCell(LimitPoolItem x) {
    return DataCell(Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(x.displayName,
            style: const TextStyle(
                color: AppColors.ink, fontWeight: FontWeight.w600)),
        Text(x.tsCode.isEmpty ? x.code : x.tsCode,
            style: const TextStyle(fontSize: 11, color: AppColors.muted)),
      ],
    ));
  }

  DataCell _numCell(double? v, {int digits = 2, String suffix = ''}) => DataCell(Text(
        v == null ? '—' : '${v.toStringAsFixed(digits)}$suffix',
        style: AppTheme.number,
      ));

  /// 金额列：自动带单位（≥1 亿显示「x.xx亿」，否则「x万」）。
  DataCell _amountCell(double? wan) => DataCell(Text(
        amountLabel(wan),
        style: AppTheme.number,
      ));

  DataCell _textCell(String s) => DataCell(Text(s.isEmpty ? '—' : s));

  DataCell _timeCell(String t) => DataCell(Text(t.isEmpty ? '—' : t,
      style: AppTheme.number.copyWith(fontSize: 12)));

  DataCell _pctCell(double? v) => DataCell(Text(
        v == null ? '—' : signedPct(v),
        style: AppTheme.number.copyWith(
            color: (v ?? 0) >= 0 ? AppColors.up : AppColors.down,
            fontWeight: FontWeight.w600),
      ));

  Widget _ztTypeChip(LimitPoolItem x) {
    if (x.oneWord) {
      return const StatusChip(label: '一字板', color: AppColors.warn);
    }
    final ot = x.openTimes;
    if (x.tWord) {
      return StatusChip(
          label: ot != null && ot > 0 ? 'T字·回封$ot次' : 'T字板',
          color: AppColors.info);
    }
    if (ot != null && ot > 0) {
      return StatusChip(label: '回封$ot次', color: AppColors.primary);
    }
    return Text(ot == null ? '封板' : '普通封板',
        style: const TextStyle(fontSize: 12, color: AppColors.inkSoft));
  }

  Widget _tableLimitUp(List<LimitPoolItem> items) {
    return DataTable(
      columnSpacing: 18,
      headingTextStyle: _headingStyle,
      dataRowMinHeight: 42,
      dataRowMaxHeight: 46,
      columns: const [
        DataColumn(label: Text('名称 / 代码')),
        DataColumn(label: Text('连板')),
        DataColumn(label: Text('类型')),
        DataColumn(label: Text('首次封板')),
        DataColumn(label: Text('最后封板')),
        DataColumn(label: Text('回封次数')),
        DataColumn(label: Text('封单额')),
        DataColumn(label: Text('成交额')),
        DataColumn(label: Text('换手%')),
        DataColumn(label: Text('收盘')),
        DataColumn(label: Text('涨幅')),
        DataColumn(label: Text('行业')),
        DataColumn(label: Text('涨停统计')),
      ],
      rows: items.map((x) {
        final b = x.boards ?? 1;
        return DataRow(cells: [
          _nameCell(x),
          DataCell(StatusChip(
            label: '$b 板',
            color: b >= 3
                ? AppColors.up
                : b == 2
                    ? AppColors.warn
                    : AppColors.primary,
          )),
          DataCell(_ztTypeChip(x)),
          _timeCell(x.firstTime),
          _timeCell(x.lastTime),
          DataCell(Text(x.openTimes == null ? '—' : '${x.openTimes} 次',
              style: AppTheme.number)),
          _amountCell(x.fundWan),
          _amountCell(x.amountWan),
          _numCell(x.turnoverRate, digits: 1),
          _numCell(x.close),
          _pctCell(x.pctChg),
          _textCell(x.industry),
          _textCell(x.stat),
        ]);
      }).toList(),
    );
  }

  Widget _tableBrokenUp(List<LimitPoolItem> items) {
    return DataTable(
      columnSpacing: 18,
      headingTextStyle: _headingStyle,
      dataRowMinHeight: 42,
      dataRowMaxHeight: 46,
      columns: const [
        DataColumn(label: Text('名称 / 代码')),
        DataColumn(label: Text('炸板次数')),
        DataColumn(label: Text('昨日连板')),
        DataColumn(label: Text('首次触板')),
        DataColumn(label: Text('涨停价')),
        DataColumn(label: Text('收盘')),
        DataColumn(label: Text('涨幅')),
        DataColumn(label: Text('成交额')),
        DataColumn(label: Text('换手%')),
        DataColumn(label: Text('行业')),
        DataColumn(label: Text('涨停统计')),
      ],
      rows: items.map((x) {
        final prev = x.prevBoards ?? 0;
        return DataRow(cells: [
          _nameCell(x),
          DataCell(x.openTimes == null
              ? const Text('—')
              : StatusChip(
                  label: '${x.openTimes} 次', color: AppColors.warn)),
          DataCell(prev == 0
              ? const Text('—')
              : StatusChip(
                  label: prev == 1 ? '昨日首板' : '昨${prev}连板',
                  color: prev >= 2 ? AppColors.up : AppColors.primary)),
          _timeCell(x.firstTime),
          _numCell(x.limitPrice),
          _numCell(x.close),
          _pctCell(x.pctChg),
          _amountCell(x.amountWan),
          _numCell(x.turnoverRate, digits: 1),
          _textCell(x.industry),
          _textCell(x.stat),
        ]);
      }).toList(),
    );
  }

  Widget _tableLimitDown(List<LimitPoolItem> items) {
    return DataTable(
      columnSpacing: 18,
      headingTextStyle: _headingStyle,
      dataRowMinHeight: 42,
      dataRowMaxHeight: 46,
      columns: const [
        DataColumn(label: Text('名称 / 代码')),
        DataColumn(label: Text('连续跌停')),
        DataColumn(label: Text('类型')),
        DataColumn(label: Text('最后封板')),
        DataColumn(label: Text('开板次数')),
        DataColumn(label: Text('封单额')),
        DataColumn(label: Text('成交额')),
        DataColumn(label: Text('换手%')),
        DataColumn(label: Text('收盘')),
        DataColumn(label: Text('跌幅')),
        DataColumn(label: Text('行业')),
      ],
      rows: items.map((x) {
        final d = x.days ?? 1;
        final Widget typeChip;
        if (x.oneWord) {
          typeChip = const StatusChip(label: '一字跌停', color: AppColors.down);
        } else if ((x.openTimes ?? 0) > 0) {
          typeChip =
              StatusChip(label: '回封${x.openTimes}次', color: AppColors.warn);
        } else {
          typeChip = const StatusChip(label: '封死', color: AppColors.down);
        }
        return DataRow(cells: [
          _nameCell(x),
          DataCell(StatusChip(
              label: '$d 连跌', color: d >= 2 ? AppColors.down : AppColors.muted)),
          DataCell(typeChip),
          _timeCell(x.lastTime),
          DataCell(Text(x.openTimes == null ? '—' : '${x.openTimes} 次',
              style: AppTheme.number)),
          _amountCell(x.fundWan),
          _amountCell(x.amountWan),
          _numCell(x.turnoverRate, digits: 1),
          _numCell(x.close),
          _pctCell(x.pctChg),
          _textCell(x.industry),
        ]);
      }).toList(),
    );
  }

  Widget _tableBrokenDown(List<LimitPoolItem> items) {
    return DataTable(
      columnSpacing: 18,
      headingTextStyle: _headingStyle,
      dataRowMinHeight: 42,
      dataRowMaxHeight: 46,
      columns: const [
        DataColumn(label: Text('名称 / 代码')),
        DataColumn(label: Text('最低跌幅')),
        DataColumn(label: Text('跌停价')),
        DataColumn(label: Text('收盘')),
        DataColumn(label: Text('涨跌幅')),
        DataColumn(label: Text('成交额')),
        DataColumn(label: Text('昨日连跌')),
        DataColumn(label: Text('行业')),
      ],
      rows: items.map((x) {
        final prev = x.prevDownStreak ?? 0;
        return DataRow(cells: [
          _nameCell(x),
          _pctCell(x.lowPct),
          _numCell(x.limitPrice),
          _numCell(x.close),
          _pctCell(x.pctChg),
          _amountCell(x.amountWan),
          DataCell(prev <= 0
              ? const Text('—')
              : StatusChip(label: '昨$prev连跌', color: AppColors.down)),
          _textCell(x.industry),
        ]);
      }).toList(),
    );
  }

  // ---------------- 情绪周期（底部折叠辅助参考） ----------------

  Widget _sentimentSection(SentimentSnapshot s) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.line),
      ),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 16),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          title: const Text('市场情绪周期（辅助参考）',
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.ink)),
          subtitle: Text(
            '涨停 ${s.limitUp} / 封板 ${s.sealedUp} · 跌停 ${s.limitDown} / 封死 ${s.sealedDown} · '
            '炸板率 ${s.brokenRate.toStringAsFixed(1)}% · 最高 ${s.maxBoard} 板',
            style: const TextStyle(fontSize: 11, color: AppColors.muted),
          ),
          children: [_sentimentCard(s)],
        ),
      ),
    );
  }

  Widget _sentimentCard(SentimentSnapshot s) {
    final moodColor = s.regimeOn ? AppColors.warn : AppColors.info;
    final premium = s.premiumPct == null
        ? '—'
        : '${s.premiumPct! >= 0 ? '+' : ''}${s.premiumPct!.toStringAsFixed(2)}%';
    return SectionCard(
      title: '市场情绪周期',
      subtitle:
          '${s.date} 收盘后静态数据；等权指数 MA${s.maWindow} 择时=${s.regimeOn ? '开（站上均线）' : '关（均线下方）'}',
      children: [
        NoticeBanner(text: s.regimeNote, color: moodColor),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _moodTile('涨停 / 封板', '${s.limitUp} / ${s.sealedUp}'),
            _moodTile('跌停 / 封死', '${s.limitDown} / ${s.sealedDown}'),
            _moodTile('炸板率', '${s.brokenRate.toStringAsFixed(1)}%'),
            _moodTile('昨涨停溢价', premium),
            _moodTile('涨跌宽度', '${s.breadthPct.toStringAsFixed(1)}%'),
            _moodTile('最高连板', '${s.maxBoard} 板', color: AppColors.up),
            _moodTile(
                '连板梯队',
                '1板 ${s.boardDist['1'] ?? 0} · 2板 ${s.boardDist['2'] ?? 0} · '
                    '3板+ ${s.boardDist['3+'] ?? 0}'),
            _moodTile('等权 5日 / 20日',
                '${signedPct(s.index5dPct)} / ${signedPct(s.index20dPct)}'),
          ],
        ),
        if (s.recent.isNotEmpty) ...[
          const SizedBox(height: 14),
          const Text('最近几个交易日情绪',
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppColors.muted)),
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 18,
              columns: const [
                DataColumn(label: Text('日期')),
                DataColumn(label: Text('涨停/封板')),
                DataColumn(label: Text('炸板率')),
                DataColumn(label: Text('昨涨停溢价')),
                DataColumn(label: Text('宽度')),
              ],
              rows: s.recent.reversed.map((d) {
                return DataRow(cells: [
                  DataCell(Text(d.day)),
                  DataCell(Text('${d.limitUp} / ${d.sealedUp}')),
                  DataCell(Text('${d.brokenRate.toStringAsFixed(1)}%')),
                  DataCell(Text(d.premiumPct == null
                      ? '—'
                      : '${d.premiumPct! >= 0 ? '+' : ''}${d.premiumPct!.toStringAsFixed(2)}%')),
                  DataCell(Text('${d.breadthPct.toStringAsFixed(1)}%')),
                ]);
              }).toList(),
            ),
          ),
        ],
        if (s.note.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(s.note,
              style: const TextStyle(fontSize: 11, color: AppColors.muted)),
        ],
      ],
    );
  }

  Widget _moodTile(String label, String value, {Color? color}) => SizedBox(
        width: 150,
        child: StatTile(label: label, value: value, color: color),
      );
}
