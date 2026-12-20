import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/app_theme.dart';
import '../../core/format.dart';
import '../../core/local_store.dart';
import '../../core/ui.dart';
import '../analysis/market_repository.dart';
import '../analysis/market_widgets.dart';
import 'limit_pool_logic.dart';
import 'playbook_position_sheet.dart';
import 'playbook_widgets.dart';
import 'playbook_review_panel.dart';

/// 打板真实数据视图：页面从上到下只保留
/// ① 右上角极简日期按钮（点击选交易日，选中即自动取数）+ 数据来源角标
/// ② 一行市场温度条（封板率、封死率、最高板、梯队）
/// ③ 四池页签 + 搜索 + 筛选 ④ 表格（重点内容，首屏可见）
/// 市场情绪周期降级为底部可折叠的辅助参考。
class LimitUpMarketView extends StatefulWidget {
  const LimitUpMarketView({
    super.key,
    required this.baseUrl,
    this.repository,
    this.store,
    this.onStockTap,
    this.onTrackTap,
    this.onPlaybookTap,
  });

  final String baseUrl;

  /// 本地存储（预演计划一键建仓时读写资金管理账户）；为空时自动创建。
  final LocalStore? store;

  /// 测试时可注入假的仓库，避免真实网络请求。
  final MarketRepository? repository;

  /// 点击个股跳转详情（由外层页面用 Navigator 打开）。
  final void Function(LimitPoolItem item, String day)? onStockTap;

  /// 昨日涨停追踪表中点击个股跳转详情（日期为目标交易日）。
  final void Function(LimitUpTrackItem item, String day)? onTrackTap;

  /// 明日预演中点击个股名称跳转详情（code 含交易所后缀，day 为信号日）。
  final void Function(String code, String day, String name)? onPlaybookTap;

  @override
  State<LimitUpMarketView> createState() => _LimitUpMarketViewState();
}

class _LimitUpMarketViewState extends MarketDataState<LimitUpMarketView> {
  ApiClient? _api;
  late final MarketRepository _marketRepo;
  LimitPoolsSnapshot? _snapshot;
  String? _poolDay;
  SentimentSnapshot? _sentiment;

  // 0=当日四池；1=昨日涨停今日追踪；2=明日预演计划（均按需加载，切日期自动重取）
  int _mode = 0;
  LimitUpTrackSnapshot? _track;
  String? _trackDay;
  String _trackFilter = 'all';
  String _trackSort = 'boards';
  LimitUpPlaybookSnapshot? _playbook;
  String? _playbookDay;
  String _planFilter = 'all';
  String _planCode = '';
  LimitUpReviewSnapshot? _review;
  String? _reviewDay;
  bool _reviewLoading = false;
  String? _reviewError;

  int _pool = 0;
  String _filterId = 'all';
  String _industryFilter = '';
  String _keyword = '';
  String _poolSort = 'default';
  bool _poolSortDesc = true;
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
    if (widget.repository != null) {
      _marketRepo = widget.repository!;
      return;
    }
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
      setResult(note: null, error: null);
      return;
    }
    if (_mode == 1) {
      await _fetchTrack(force: force);
      return;
    }
    if (_mode == 2) {
      await _fetchPlaybook(force: force);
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
        _poolDay = selectedDay;
        _sentiment = mood;
        // 口径说明放进「数据来源」角标 tooltip，不在页面顶部占一条横幅
        note = null;
        error = null;
        loading = false;
        _filterId = 'all';
        _industryFilter = '';
        _poolSort = 'default';
        _poolSortDesc = true;
        _keyword = '';
        _searchCtrl.clear();
      });
    } catch (e) {
      setResult(error: e.toString(), note: null);
    }
  }

  Future<void> _fetchTrack({bool force = false}) async {
    if (selectedDay == null) {
      setResult(note: null, error: null);
      return;
    }
    if (!force && _track != null && _trackDay == selectedDay) return;
    if (mounted) {
      setState(() {
        loading = true;
        error = null;
      });
    }
    try {
      final t = await repo.limitUpTrack(day: selectedDay, history: 10);
      if (!mounted) return;
      setState(() {
        _track = t;
        _trackDay = selectedDay;
        _trackFilter = 'all';
        _keyword = '';
        _searchCtrl.clear();
        loading = false;
        error = null;
      });
    } catch (e) {
      setResult(error: e.toString());
    }
  }

  /// 预演规则验证：最近 20 个交易日各标签的次日真实表现（与预演并行加载）。
  Future<void> _fetchReview({bool force = false}) async {
    if (selectedDay == null) return;
    if (!force && _review != null && _reviewDay == selectedDay) return;
    if (!force && _reviewLoading && _reviewDay == selectedDay) return;
    final day = selectedDay;
    if (mounted) {
      setState(() {
        _reviewLoading = true;
        _reviewError = null;
        _reviewDay = day;
      });
    }
    try {
      final r = await repo.limitUpReview(day: day, window: 20);
      if (!mounted) return;
      setState(() {
        _review = r;
        _reviewDay = day;
        _reviewLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _reviewError = e.toString();
        _reviewLoading = false;
      });
    }
  }

  Future<void> _fetchPlaybook({bool force = false}) async {
    if (selectedDay == null) {
      setResult(note: null, error: null);
      return;
    }
    if (!force && _playbook != null && _playbookDay == selectedDay) return;
    if (mounted) {
      setState(() {
        loading = true;
        error = null;
      });
    }
    // 规则验证与预演计划并行计算，不阻塞主视图
    unawaited(_fetchReview(force: force));
    try {
      final p = await repo.limitUpPlaybook(day: selectedDay);
      if (!mounted) return;
      setState(() {
        _playbook = p;
        _playbookDay = selectedDay;
        _planFilter = 'all';
        _planCode = '';
        _keyword = '';
        _searchCtrl.clear();
        loading = false;
        error = null;
      });
    } catch (e) {
      setResult(error: e.toString());
    }
  }

  void _selectMode(int m) {
    if (_mode == m) return;
    setState(() {
      _mode = m;
      error = null;
      _keyword = '';
      _searchCtrl.clear();
      _trackFilter = 'all';
      _industryFilter = '';
      _poolSort = 'default';
      _poolSortDesc = true;
      _planFilter = 'all';
      _planCode = '';
    });
    if (m == 1) {
      _fetchTrack();
    } else if (m == 2) {
      _fetchPlaybook();
      _fetchReview();
    } else if (_snapshot == null || _poolDay != selectedDay) {
      _fetch();
    }
  }

  void _selectPool(int i) {
    if (_pool == i) return;
    setState(() {
      _pool = i;
      _filterId = 'all';
      _industryFilter = '';
      _poolSort = 'default';
      _poolSortDesc = true;
      _keyword = '';
      _searchCtrl.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _toolbar(),
        if (error != null) ...[
          const SizedBox(height: 10),
          NoticeBanner(text: error!, color: AppColors.up),
        ],
        const SizedBox(height: 12),
        buildBody(),
      ],
    );
  }

  // ---------------- 右上角：极简日期按钮 + 数据来源角标 ----------------

  Widget _toolbar() {
    final snap = _snapshot;
    final tr = _track;
    final pb = _playbook;
    return Row(
      children: [
        _modeSwitch(),
        const Spacer(),
        if (_mode == 0 && snap != null && _poolDay == selectedDay)
          _sourceBadge(snap),
        if (_mode == 1 && tr != null && _trackDay == selectedDay)
          _trackSourceBadge(tr),
        if (_mode == 2 && pb != null && _playbookDay == selectedDay)
          _playbookSourceBadge(pb),
        const SizedBox(width: 10),
        _dateButton(),
      ],
    );
  }

  /// 三个视图切换：当日打板四池 / 昨日涨停今日追踪 / 明日预演计划。
  Widget _modeSwitch() {
    Widget item(int m, String label, IconData icon, String tip) {
      final selected = _mode == m;
      return Tooltip(
        message: tip,
        child: InkWell(
          onTap: loading ? null : () => _selectMode(m),
          borderRadius: BorderRadius.circular(6),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: selected ? AppColors.brandSoft : null,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon,
                    size: 14,
                    color: selected ? AppColors.primary : AppColors.muted),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? AppColors.primary : AppColors.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          item(0, '当日四池', Icons.grid_view_rounded,
              '所选交易日的涨停/炸板/跌停/跌停炸板四池'),
          const SizedBox(width: 2),
          item(1, '昨日追踪', Icons.track_changes_rounded,
              '回看上一交易日涨停板在所选交易日的表现'),
          const SizedBox(width: 2),
          item(2, '明日预演', Icons.event_note_rounded,
              '按所选交易日的涨停池，生成下一交易日的竞价观察与条件化操作预案'),
        ],
      ),
    );
  }

  Widget _playbookSourceBadge(LimitUpPlaybookSnapshot p) {
    final east = p.fromEastmoney;
    final color = east ? AppColors.info : AppColors.warn;
    final label = east ? '东财榜单' : '本地日线近似';
    final tip = '${p.date} 涨停池来源：'
        '${east ? '东方财富盘后榜单' : '本地日线近似'}；预演为规则化推演，非实时行情。\n${p.note}';
    return Tooltip(
      message: tip,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          StatusChip(label: label, color: color),
          const SizedBox(width: 5),
          const Icon(Icons.info_outline, size: 14, color: AppColors.muted),
        ],
      ),
    );
  }

  Widget _trackSourceBadge(LimitUpTrackSnapshot t) {
    final east = t.fromEastmoney;
    final color = east ? AppColors.info : AppColors.warn;
    final label = east ? '东财昨日榜单' : '本地日线近似';
    final tip = '${t.prevDate} 涨停名单来源：'
        '${east ? '东方财富盘后榜单' : '本地日线近似（该日东财榜单不可回溯）'}；'
        '今日表现按 ${t.date} 本地收盘日线计算。\n${t.note}';
    return Tooltip(
      message: tip,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          StatusChip(label: label, color: color),
          const SizedBox(width: 5),
          const Icon(Icons.info_outline, size: 14, color: AppColors.muted),
        ],
      ),
    );
  }

  /// 右上角一个很小的日期按钮：点击弹出日期选择，选中即自动取数。
  Widget _dateButton() {
    final day = selectedDay ?? '选择日期';
    return Tooltip(
      message: '点击选择交易日，选中后自动获取当日打板数据',
      child: InkWell(
        onTap: loading ? null : _pickDate,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: AppColors.line),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.calendar_month_outlined,
                  size: 13, color: AppColors.muted),
              const SizedBox(width: 5),
              Text(day,
                  style: AppTheme.number.copyWith(
                      fontSize: 11,
                      color: AppColors.inkSoft,
                      fontWeight: FontWeight.w600)),
              if (loading) ...[
                const SizedBox(width: 6),
                const SizedBox(
                  width: 11,
                  height: 11,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// 弹出日期选择。只在本地已有交易日内可选，选中即触发自动取数。
  Future<void> _pickDate() async {
    if (days.isEmpty) return;
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime.tryParse(selectedDay ?? '') ?? DateTime.now(),
      firstDate: DateTime.tryParse(days.first) ?? DateTime(2020),
      lastDate: DateTime.tryParse(days.last) ?? DateTime.now(),
      selectableDayPredicate: (d) => days.contains(
          '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}'),
      helpText: '选择交易日',
    );
    if (picked == null || !mounted) return;
    final iso =
        '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
    await onDayChanged(iso);
  }

  Widget _sourceBadge(LimitPoolsSnapshot snap) {
    final east = snap.fromEastmoney;
    final color = east ? AppColors.info : AppColors.warn;
    final label = east ? '东财榜单' : '本地日线近似';
    final tip = east
        ? '${snap.date} 来源：东方财富盘后榜单（含连板数、开板/回封次数、封板时间、封单额）；'
            '跌停炸板由本地日线近似。\n${snap.note}'
        : '${snap.date} 来源：本地日线近似（该日东财榜单不可回溯）。\n${snap.note}';
    return Tooltip(
      message: tip,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          StatusChip(label: label, color: color),
          const SizedBox(width: 5),
          const Icon(Icons.info_outline, size: 14, color: AppColors.muted),
        ],
      ),
    );
  }

  @override
  Widget buildData() {
    if (_mode == 1) return _buildTrack();
    if (_mode == 2) return _buildPlaybook();
    final snap = _snapshot;
    if (snap == null) {
      return const EmptyHint(text: '点击右上角日期选择交易日，自动获取当日数据');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _pulseBar(snap),
        const SizedBox(height: 10),
        _tabsRow(snap),
        const SizedBox(height: 10),
        _poolSection(snap),
        if (_sentiment != null) ...[
          const SizedBox(height: 14),
          _sentimentSection(_sentiment!),
        ],
        const SizedBox(height: 24),
      ],
    );
  }

  // ---------------- 一行市场温度条 ----------------

  Widget _pulseBar(LimitPoolsSnapshot snap) {
    final s = snap.summary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.line),
      ),
      child: Wrap(
        spacing: 26,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _metric(
            '涨停封板率',
            '${s.upSealedRate.toStringAsFixed(1)}%',
            sub: '涨停 ${s.limitUp} · 触板 ${s.limitUp + s.brokenUp}',
            color: AppColors.up,
          ),
          _metric(
            '跌停封死率',
            '${s.downSealedRate.toStringAsFixed(1)}%',
            sub: '跌停 ${s.limitDown} · 触板 ${s.limitDown + s.brokenDown}',
            color: AppColors.down,
          ),
          _metric(
            '最高连板',
            '${s.maxBoard} 板',
            sub: '连板 ${s.multiBoard} 只',
            color: AppColors.warn,
          ),
          _ladder(s),
        ],
      ),
    );
  }

  Widget _metric(String label, String value,
      {String? sub, Color? color}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(label,
            style: const TextStyle(fontSize: 11, color: AppColors.muted)),
        const SizedBox(width: 6),
        Text(value,
            style: AppTheme.number.copyWith(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: color ?? AppColors.ink)),
        if (sub != null) ...[
          const SizedBox(width: 6),
          Text(sub,
              style: const TextStyle(fontSize: 11, color: AppColors.muted)),
        ],
      ],
    );
  }

  Widget _ladder(LimitPoolSummary s) {
    Widget chip(String label, int n) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: AppColors.surfaceAlt,
            borderRadius: BorderRadius.circular(5),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(label,
                  style:
                      const TextStyle(fontSize: 11, color: AppColors.muted)),
              const SizedBox(width: 4),
              Text('$n',
                  style: AppTheme.number.copyWith(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: n > 0 ? AppColors.ink : AppColors.muted)),
            ],
          ),
        );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('连板梯队',
            style: TextStyle(fontSize: 11, color: AppColors.muted)),
        const SizedBox(width: 6),
        chip('1板', s.boardDist['1'] ?? 0),
        const SizedBox(width: 4),
        chip('2板', s.boardDist['2'] ?? 0),
        const SizedBox(width: 4),
        chip('3板+', s.boardDist['3+'] ?? 0),
      ],
    );
  }

  // ---------------- 四池页签 + 搜索 ----------------

  Widget _tabsRow(LimitPoolsSnapshot snap) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: _poolTabs(snap),
          ),
        ),
        const SizedBox(width: 12),
        SizedBox(
          width: 190,
          child: TextField(
            controller: _searchCtrl,
            style: const TextStyle(fontSize: 12),
            decoration: const InputDecoration(
              hintText: '搜索名称 / 代码 / 行业',
              hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
              prefixIcon: Icon(Icons.search, size: 15),
              prefixIconConstraints:
                  BoxConstraints(minWidth: 30, minHeight: 30),
              isDense: true,
              contentPadding:
                  EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            ),
            onChanged: (v) => setState(() => _keyword = v),
          ),
        ),
      ],
    );
  }

  Widget _poolTabs(LimitPoolsSnapshot snap) {
    return Row(
      children: List.generate(4, (i) {
        final count = poolItems(snap, i).length;
        final selected = _pool == i;
        final color = _poolColors[i];
        return InkWell(
          onTap: () => _selectPool(i),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(
              color: selected ? color.withValues(alpha: 0.10) : null,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
              border: Border(
                bottom: BorderSide(
                  color: selected ? color : Colors.transparent,
                  width: 2,
                ),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  poolLabels[i],
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? AppColors.ink : AppColors.muted,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '$count',
                  style: AppTheme.number.copyWith(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: count > 0
                        ? (selected ? color : AppColors.inkSoft)
                        : AppColors.muted,
                  ),
                ),
              ],
            ),
          ),
        );
      }),
    );
  }

  // ---------------- 当前池筛选 + 表格（重点） ----------------

  Widget _poolSection(LimitPoolsSnapshot snap) {
    final all = poolItems(snap, _pool);
    final specs = buildPoolFilters(snap, _pool);
    var filtered = applyPoolFilter(all, _pool, _filterId);
    if (_pool == 0 && _industryFilter.isNotEmpty) {
      filtered = filtered
          .where((x) => x.industry.trim() == _industryFilter)
          .toList();
    }
    final searched = searchPoolItems(filtered, _keyword);
    final items = _pool == 0
        ? sortPoolItems(searched, _poolSort, desc: _poolSortDesc)
        : searched;
    final heat = _pool == 0 ? industryHeat(all) : const <IndustryHeat>[];
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_pool == 0) ...[
            _industryBar(all, heat),
            const SizedBox(height: 8),
          ],
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: specs.map((f) {
                    final selected = _filterId == f.id;
                    final label = f.id == 'all'
                        ? '${f.label} ${f.count}'
                        : '${f.label} ${f.count} · ${f.percent.toStringAsFixed(1)}%';
                    return ChoiceChip(
                      label: Text(
                        label,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected
                              ? AppColors.ink
                              : AppColors.inkSoft,
                        ),
                      ),
                      selected: selected,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onSelected: (_) => setState(() => _filterId = f.id),
                    );
                  }).toList(),
                ),
              ),
              if (_filterId != 'all' ||
                  _industryFilter.isNotEmpty ||
                  _keyword.trim().isNotEmpty) ...[
                const SizedBox(width: 10),
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    '显示 ${items.length} / ${all.length} 只',
                    style: const TextStyle(
                        fontSize: 11, color: AppColors.muted),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          if (items.isEmpty)
            const EmptyHint(text: '没有符合筛选条件的股票')
          else
            _table(snap, items),
          const SizedBox(height: 6),
          Text(
            _footnote(snap),
            style: const TextStyle(fontSize: 11, color: AppColors.muted),
          ),
        ],
      ),
    );
  }

  /// 行业热度条：涨停家数≥2 的行业按家数/最高板排序，点击筛选该行业。
  Widget _industryBar(List<LimitPoolItem> all, List<IndustryHeat> heat) {
    if (all.isEmpty) return const SizedBox.shrink();
    return Row(
      children: [
        const Text('行业热度',
            style: TextStyle(fontSize: 11, color: AppColors.muted)),
        const SizedBox(width: 8),
        Expanded(
          child: heat.isEmpty
              ? const Text('涨停分散，暂无板块效应（无行业涨停≥2只）',
                  style: TextStyle(fontSize: 11, color: AppColors.muted))
              : SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final h in heat) ...[
                        _industryChip(h),
                        const SizedBox(width: 6),
                      ],
                      if (_industryFilter.isNotEmpty)
                        InkWell(
                          onTap: () =>
                              setState(() => _industryFilter = ''),
                          borderRadius: BorderRadius.circular(6),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(
                                horizontal: 6, vertical: 4),
                            child: Text('× 清除行业',
                                style: TextStyle(
                                    fontSize: 11, color: AppColors.muted)),
                          ),
                        ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }

  Widget _industryChip(IndustryHeat h) {
    final selected = _industryFilter == h.industry;
    final tip = '${h.industry}：涨停 ${h.count} 只，最高 ${h.maxBoards} 板'
        '${h.oneWord > 0 ? '，一字 ${h.oneWord} 只' : ''}；点击筛选/取消';
    return Tooltip(
      message: tip,
      child: InkWell(
        onTap: () => setState(() {
          _industryFilter = selected ? '' : h.industry;
        }),
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: selected ? AppColors.brandSoft : AppColors.surfaceAlt,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
                color: selected ? AppColors.primary : Colors.transparent),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                h.industry,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? AppColors.primary : AppColors.inkSoft,
                ),
              ),
              const SizedBox(width: 5),
              Text('${h.count}只',
                  style: AppTheme.number.copyWith(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: selected ? AppColors.primary : AppColors.ink)),
              if (h.maxBoards >= 2) ...[
                const SizedBox(width: 4),
                Text('${h.maxBoards}板',
                    style: AppTheme.number.copyWith(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: AppColors.warn)),
              ],
            ],
          ),
        ),
      ),
    );
  }

  String _footnote(LimitPoolsSnapshot snap) {
    final local = snap.fromEastmoney
        ? ''
        : ' 当前为本地日线近似：无封单额、封板时间与开板次数，回封仅按 T 字板记 1 次。';
    switch (_pool) {
      case 0:
        return '涨停板＝收盘封在涨停价；连板＝连续封板天数（炸板打断）；回封＝开板后重新封板次数；'
            '封单比＝封单额/流通市值；强封＝一字板或封单比≥2%，或封单比≥1%且首封≤10:00且开板≤1；'
            '弱封＝开板≥3次、封单比<0.5%或14:00后首封；表头可点击排序。$local';
      case 1:
        return '涨停炸板＝盘中触及涨停价但收盘未封住；炸板次数＝当日开板次数；昨日连板＝昨日封板连板数。$local';
      case 2:
        return '跌停板＝收盘封在跌停价；连续跌停＝连续封死跌停天数；类型中的回封＝跌停被打开后重新封死次数。$local';
      default:
        return '跌停炸板＝盘中触及跌停价但收盘未封死（已剔除地天板）；昨日连跌＝此前连续封死跌停天数。$local';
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
    // 列数越多最小宽度越大；窗口够宽时由 FitDataTable 把列均分撑满卡片。
    const minWidths = [860.0, 720.0, 720.0, 580.0];
    return FitDataTable(
      minTableWidth: minWidths[_pool],
      horizontalPadding: 4,
      child: table,
    );
  }

  /// 整行可点击：给该行每个单元格挂同一个跳转回调。
  List<DataCell> _tappable(List<DataCell> cells, LimitPoolItem x) {
    final onTap = widget.onStockTap;
    if (onTap == null) return cells;
    final cb = () => onTap(x, selectedDay ?? _snapshot?.date ?? '');
    return cells.map((c) => DataCell(c.child, onTap: cb)).toList();
  }

  static const _headingStyle = TextStyle(
      fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.muted);

  DataCell _nameCell(LimitPoolItem x) {
    final name = Text(x.displayName,
        style: const TextStyle(
            color: AppColors.ink, fontWeight: FontWeight.w600));
    final code = Text(x.tsCode.isEmpty ? x.code : x.tsCode,
        style: const TextStyle(fontSize: 11, color: AppColors.muted));
    final child = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [name, code],
    );
    if (widget.onStockTap == null) return DataCell(child);
    return DataCell(Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        child,
        const SizedBox(width: 4),
        const Icon(Icons.chevron_right, size: 14, color: AppColors.muted),
      ],
    ));
  }

  DataCell _numCell(double? v, {int digits = 2, String suffix = ''}) =>
      DataCell(Text(
        v == null ? '—' : '${v.toStringAsFixed(digits)}$suffix',
        style: AppTheme.number,
      ));

  /// 金额列：自动带单位（≥1 亿显示「x.xx亿」，否则「x万」）。
  DataCell _amountCell(double? wan) => DataCell(Text(
        amountLabel(wan),
        style: AppTheme.number,
      ));

  DataCell _textCell(String s) => DataCell(Text(s.isEmpty ? '—' : s));

  /// 收盘价 + 涨跌幅（上下两行，省一列且保留红涨绿跌）。
  DataCell _priceCell(LimitPoolItem x) {
    final close = x.close;
    final pct = x.pctChg;
    return DataCell(Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(close == null ? '—' : close.toStringAsFixed(2),
            style: AppTheme.number.copyWith(fontSize: 12)),
        if (pct != null)
          Text(signedPct(pct),
              style: AppTheme.number.copyWith(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: pct >= 0 ? AppColors.up : AppColors.down)),
      ],
    ));
  }

  DataCell _pctCell(double? v) => DataCell(Text(
        v == null ? '—' : signedPct(v),
        style: AppTheme.number.copyWith(
            color: (v ?? 0) >= 0 ? AppColors.up : AppColors.down,
            fontWeight: FontWeight.w600),
      ));

  /// 上下两行紧凑单元格：主值 + 副行小字（不额外加列宽）。
  Widget _twoLine(Widget top, String sub, {Color? color}) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        top,
        const SizedBox(height: 1),
        Text(
          sub,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTheme.number.copyWith(
              fontSize: 10, color: color ?? AppColors.muted),
        ),
      ],
    );
  }

  /// 封单额 + 封单比（封单额/流通市值）。
  DataCell _fundCell(LimitPoolItem x) {
    final ratio = sealRatioPct(x);
    final top = Text(amountLabel(x.fundWan), style: AppTheme.number);
    if (ratio == null) return DataCell(top);
    return DataCell(_twoLine(
      top,
      '封单比 ${ratio.toStringAsFixed(2)}%',
      color: ratio >= 1.0 ? AppColors.warn : AppColors.muted,
    ));
  }

  /// 换手率 + 流通市值。
  DataCell _turnoverMvCell(LimitPoolItem x) {
    final top = Text(
      x.turnoverRate == null ? '—' : '${x.turnoverRate!.toStringAsFixed(1)}%',
      style: AppTheme.number,
    );
    final mv = x.floatMvYi;
    if (mv == null) return DataCell(top);
    final mvText = mv >= 100
        ? '流通 ${mv.toStringAsFixed(0)}亿'
        : '流通 ${mv.toStringAsFixed(1)}亿';
    return DataCell(_twoLine(top, mvText));
  }

  /// 连板 chip + 涨停统计（如 9天5板，与连板数等价时省略）。
  DataCell _boardsCell(LimitPoolItem x) {
    final b = x.boards ?? 1;
    final chip = StatusChip(
      label: '$b 板',
      color: b >= 3
          ? AppColors.up
          : b == 2
              ? AppColors.warn
              : AppColors.primary,
    );
    final stat = x.stat.trim();
    final redundant =
        stat.isEmpty || stat == '$b板' || stat == '${b}天${b}板';
    if (redundant) return DataCell(chip);
    return DataCell(_twoLine(chip, stat));
  }

  String _gradeLabel(String grade) {
    switch (grade) {
      case 'strong':
        return '强封';
      case 'weak':
        return '弱封';
      case 'normal':
        return '一般';
    }
    return '';
  }

  String _firstSealText(LimitPoolItem x) {
    final m = firstSealMinute(x);
    if (m == null) return '';
    final h = (m ~/ 60).toString().padLeft(2, '0');
    final mm = (m % 60).toString().padLeft(2, '0');
    return '$h:$mm';
  }

  /// 封板类型 chip + 副行（首封时间 · 封板强度）。
  DataCell _ztTypeCell(LimitPoolItem x) {
    final chip = _ztTypeChip(x);
    final first = _firstSealText(x);
    final grade = sealGrade(x);
    final gradeLabel = _gradeLabel(grade);
    final parts = <String>[
      if (first.isNotEmpty) '首封 $first',
      if (gradeLabel.isNotEmpty) gradeLabel,
    ];
    if (parts.isEmpty) return DataCell(chip);
    final color = grade == 'strong'
        ? AppColors.up
        : (grade == 'weak' ? AppColors.down : AppColors.muted);
    return DataCell(_twoLine(chip, parts.join(' · '), color: color));
  }

  /// 表头排序按钮：点击切换排序字段，再次点击切换升/降序。
  Widget _sortHeader(String label, String sortId) {
    final active = _poolSort == sortId;
    return InkWell(
      onTap: () => setState(() {
        if (active) {
          _poolSortDesc = !_poolSortDesc;
        } else {
          _poolSort = sortId;
          _poolSortDesc = true;
        }
      }),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: _headingStyle.copyWith(
                color: active ? AppColors.primary : AppColors.muted),
          ),
          const SizedBox(width: 2),
          Icon(
            active
                ? (_poolSortDesc
                    ? Icons.arrow_downward
                    : Icons.arrow_upward)
                : Icons.unfold_more,
            size: active ? 11 : 10,
            color: active ? AppColors.primary : AppColors.lineStrong,
          ),
        ],
      ),
    );
  }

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
      columnSpacing: 16,
      horizontalMargin: 12,
      headingTextStyle: _headingStyle,
      dataRowMinHeight: 42,
      dataRowMaxHeight: 48,
      columns: [
        const DataColumn(label: Text('名称 / 代码')),
        DataColumn(label: _sortHeader('连板', 'boards')),
        DataColumn(label: _sortHeader('类型 / 首封', 'first_time')),
        DataColumn(label: _sortHeader('封单额 / 封单比', 'seal_ratio')),
        DataColumn(label: _sortHeader('成交额', 'amount')),
        DataColumn(label: _sortHeader('换手 / 流通', 'turnover')),
        const DataColumn(label: Text('收盘 / 涨幅')),
        const DataColumn(label: Text('行业')),
      ],
      rows: items.map((x) {
        return DataRow(cells: _tappable([
          _nameCell(x),
          _boardsCell(x),
          _ztTypeCell(x),
          _fundCell(x),
          _amountCell(x.amountWan),
          _turnoverMvCell(x),
          _priceCell(x),
          _textCell(x.industry),
        ], x));
      }).toList(),
    );
  }

  Widget _tableBrokenUp(List<LimitPoolItem> items) {
    return DataTable(
      columnSpacing: 16,
      horizontalMargin: 12,
      headingTextStyle: _headingStyle,
      dataRowMinHeight: 42,
      dataRowMaxHeight: 48,
      columns: const [
        DataColumn(label: Text('名称 / 代码')),
        DataColumn(label: Text('炸板次数 / 首封')),
        DataColumn(label: Text('昨日连板')),
        DataColumn(label: Text('成交额')),
        DataColumn(label: Text('收盘 / 涨幅')),
        DataColumn(label: Text('换手 / 流通')),
        DataColumn(label: Text('行业')),
      ],
      rows: items.map((x) {
        final prev = x.prevBoards ?? 0;
        final first = _firstSealText(x);
        final openTop = x.openTimes == null
            ? const Text('—')
            : StatusChip(
                label: '${x.openTimes} 次', color: AppColors.warn);
        return DataRow(cells: _tappable([
          _nameCell(x),
          DataCell(first.isEmpty
              ? openTop
              : _twoLine(openTop, '首封 $first')),
          DataCell(prev == 0
              ? const Text('—')
              : StatusChip(
                  label: prev == 1 ? '昨日首板' : '昨${prev}连板',
                  color: prev >= 2 ? AppColors.up : AppColors.primary)),
          _amountCell(x.amountWan),
          _priceCell(x),
          _turnoverMvCell(x),
          _textCell(x.industry),
        ], x));
      }).toList(),
    );
  }

  Widget _tableLimitDown(List<LimitPoolItem> items) {
    return DataTable(
      columnSpacing: 16,
      horizontalMargin: 12,
      headingTextStyle: _headingStyle,
      dataRowMinHeight: 42,
      dataRowMaxHeight: 46,
      columns: const [
        DataColumn(label: Text('名称 / 代码')),
        DataColumn(label: Text('连续跌停')),
        DataColumn(label: Text('类型')),
        DataColumn(label: Text('封单额')),
        DataColumn(label: Text('成交额')),
        DataColumn(label: Text('换手%')),
        DataColumn(label: Text('收盘 / 跌幅')),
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
        return DataRow(cells: _tappable([
          _nameCell(x),
          DataCell(StatusChip(
              label: '$d 连跌',
              color: d >= 2 ? AppColors.down : AppColors.muted)),
          DataCell(typeChip),
          _amountCell(x.fundWan),
          _amountCell(x.amountWan),
          _numCell(x.turnoverRate, digits: 1),
          _priceCell(x),
          _textCell(x.industry),
        ], x));
      }).toList(),
    );
  }

  Widget _tableBrokenDown(List<LimitPoolItem> items) {
    return DataTable(
      columnSpacing: 16,
      horizontalMargin: 12,
      headingTextStyle: _headingStyle,
      dataRowMinHeight: 42,
      dataRowMaxHeight: 46,
      columns: const [
        DataColumn(label: Text('名称 / 代码')),
        DataColumn(label: Text('最低跌幅')),
        DataColumn(label: Text('收盘 / 涨跌幅')),
        DataColumn(label: Text('成交额')),
        DataColumn(label: Text('昨日连跌')),
        DataColumn(label: Text('行业')),
      ],
      rows: items.map((x) {
        final prev = x.prevDownStreak ?? 0;
        return DataRow(cells: _tappable([
          _nameCell(x),
          _pctCell(x.lowPct),
          _priceCell(x),
          _amountCell(x.amountWan),
          DataCell(prev <= 0
              ? const Text('—')
              : StatusChip(label: '昨$prev连跌', color: AppColors.down)),
          _textCell(x.industry),
        ], x));
      }).toList(),
    );
  }

  // ---------------- 明日预演计划（竞价观察 + 三档情景 + 关键价位 + 风控） ----------------

  void _openPlanDetail(PlaybookPlan p) {
    final cb = widget.onPlaybookTap;
    if (cb == null) return;
    final day = _playbookDay ?? selectedDay ?? '';
    cb(p.tsCode.isNotEmpty ? p.tsCode : p.code, day, p.displayName);
  }

  /// 按计划建仓：读取真实账户，按仓位上限算股数，带入预演止损价。
  Future<void> _openAddPosition(PlaybookPlan p) async {
    final day = _playbookDay ?? selectedDay ?? '';
    await showPlaybookPositionSheet(context,
        plan: p, date: day, store: widget.store);
  }

  List<PlaybookPlan> _filterPlans(List<PlaybookPlan> all) {
    var list = all
        .where((p) => _planFilter == 'all' || p.bias == _planFilter)
        .toList();
    final k = _keyword.trim().toLowerCase();
    if (k.isNotEmpty) {
      list = list
          .where((p) =>
              p.name.toLowerCase().contains(k) ||
              p.code.toLowerCase().contains(k) ||
              p.tsCode.toLowerCase().contains(k) ||
              p.industry.toLowerCase().contains(k))
          .toList();
    }
    return list;
  }

  PlaybookPlan? _selectedPlan(List<PlaybookPlan> filtered) {
    if (filtered.isEmpty) return null;
    for (final p in filtered) {
      if (p.code == _planCode) return p;
    }
    return filtered.first;
  }

  Widget _buildPlaybook() {
    final pb = _playbook;
    if (pb == null) {
      return const EmptyHint(text: '点击右上角日期选择交易日，自动生成下一交易日预演计划');
    }
    if (!pb.available) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          NoticeBanner(
            text: pb.note.isEmpty ? '所选交易日暂无涨停板数据，无法生成预演计划' : pb.note,
            color: AppColors.warn,
          ),
        ],
      );
    }
    final all = pb.plans;
    final filtered = _filterPlans(all);
    final selected = _selectedPlan(filtered);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PlaybookMarketStrip(
          market: pb.market,
          date: pb.date,
          nextLabel: pb.nextLabel,
        ),
        const SizedBox(height: 10),
        _planToolbar(pb, all.length, filtered.length),
        const SizedBox(height: 10),
        if (filtered.isEmpty || selected == null)
          const EmptyHint(text: '没有符合筛选条件的预演计划')
        else
          LayoutBuilder(builder: (context, c) {
            final wide = c.maxWidth >= 1000;
            final detail = PlaybookPlanDetail(
              plan: selected,
              nextLabel: pb.nextLabel,
              onTapName: widget.onPlaybookTap == null
                  ? null
                  : () => _openPlanDetail(selected),
              onAddPosition: () => _openAddPosition(selected),
            );
            if (wide) {
              return SizedBox(
                height: 690,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 330, child: _planList(filtered, selected)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: SingleChildScrollView(child: detail),
                    ),
                  ],
                ),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(height: 300, child: _planList(filtered, selected)),
                const SizedBox(height: 12),
                detail,
              ],
            );
          }),
        const SizedBox(height: 12),
        PlaybookReviewPanel(
          review: _reviewDay == selectedDay ? _review : null,
          loading: _reviewLoading,
          error: _reviewError,
        ),
        const SizedBox(height: 8),
        Text(
          pb.note,
          style: const TextStyle(
              fontSize: 11, color: AppColors.muted, height: 1.4),
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _planToolbar(LimitUpPlaybookSnapshot pb, int total, int shown) {
    int countOf(String bias) =>
        pb.plans.where((p) => p.bias == bias).length;
    final specs = <List<Object>>[
      ['all', '全部', total],
      ['focus', '重点', countOf('focus')],
      ['watch', '观察', countOf('watch')],
      ['avoid', '回避', countOf('avoid')],
    ];
    return Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final s in specs) ...[
                  Builder(builder: (context) {
                    final id = s[0] as String;
                    final selected = _planFilter == id;
                    return ChoiceChip(
                      label: Text(
                        '${s[1]} ${s[2]}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected ? AppColors.ink : AppColors.inkSoft,
                        ),
                      ),
                      selected: selected,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onSelected: (_) => setState(() {
                        _planFilter = id;
                        _planCode = '';
                      }),
                    );
                  }),
                  const SizedBox(width: 6),
                ],
                if (shown != total)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Text(
                      '显示 $shown / $total 只',
                      style: const TextStyle(
                          fontSize: 11, color: AppColors.muted),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 12),
        SizedBox(
          width: 190,
          child: TextField(
            controller: _searchCtrl,
            style: const TextStyle(fontSize: 12),
            decoration: const InputDecoration(
              hintText: '搜索名称 / 代码 / 行业',
              hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
              prefixIcon: Icon(Icons.search, size: 15),
              prefixIconConstraints:
                  BoxConstraints(minWidth: 30, minHeight: 30),
              isDense: true,
              contentPadding:
                  EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            ),
            onChanged: (v) => setState(() => _keyword = v),
          ),
        ),
      ],
    );
  }

  Widget _planList(List<PlaybookPlan> items, PlaybookPlan selected) {
    return ListView.separated(
      padding: EdgeInsets.zero,
      itemCount: items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (context, i) => _planTile(items[i], items[i].code == selected.code),
    );
  }

  Widget _planTile(PlaybookPlan p, bool selected) {
    final biasColor = playbookBiasColor(p.bias);
    final prob = p.odds.available ? p.odds.probPct : null;
    return InkWell(
      onTap: () => setState(() => _planCode = p.code),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? AppColors.brandSoft : AppColors.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
              color: selected ? AppColors.primary : AppColors.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                StatusChip(label: p.biasLabel, color: biasColor),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    p.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink),
                  ),
                ),
                Text(
                  '${p.boards}板',
                  style: AppTheme.number.copyWith(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: p.boards >= 3 ? AppColors.up : AppColors.warn),
                ),
              ],
            ),
            const SizedBox(height: 3),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${p.code} · ${p.setupLabel}'
                    '${p.industry.isEmpty ? '' : ' · ${p.industry}'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        const TextStyle(fontSize: 11, color: AppColors.muted),
                  ),
                ),
                if (prob != null)
                  Text(
                    '再封 ${prob.toStringAsFixed(1)}%',
                    style: AppTheme.number.copyWith(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: prob >= 40
                            ? AppColors.up
                            : (prob >= 25 ? AppColors.warn : AppColors.info)),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              p.summary,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 11, color: AppColors.inkSoft, height: 1.3),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------- 昨日涨停今日追踪 ----------------

  Widget _buildTrack() {
    final t = _track;
    if (t == null) {
      return const EmptyHint(text: '昨日涨停追踪暂无数据，点击右上角日期重新获取');
    }
    if (!t.available) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.line),
        ),
        child: Text(t.note.isEmpty ? '暂无上一交易日数据' : t.note,
            style: const TextStyle(fontSize: 12, color: AppColors.muted)),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _trackPulse(t),
        if (!t.breakdown.isEmpty) ...[
          const SizedBox(height: 10),
          _trackBreakdown(t.breakdown),
        ],
        const SizedBox(height: 10),
        _trackSection(t),
        if (t.history.isNotEmpty) ...[
          const SizedBox(height: 14),
          _trackHistory(t),
        ],
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _trackPulse(LimitUpTrackSnapshot t) {
    final s = t.summary;
    final avgColor = (s.avgPct ?? 0) >= 0 ? AppColors.up : AppColors.down;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.track_changes_rounded,
                  size: 15, color: AppColors.primary),
              const SizedBox(width: 6),
              Text(
                '昨日（${t.prevDate}）涨停 · 今日（${t.date}）表现',
                style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.inkSoft),
              ),
              const SizedBox(width: 8),
              Text('${s.total} 只',
                  style: AppTheme.number.copyWith(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink)),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 26,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _metric(
                '平均涨幅',
                s.avgPct == null ? '—' : signedPct(s.avgPct!),
                sub: s.medianPct == null
                    ? '中位数 —'
                    : '中位 ${signedPct(s.medianPct!)}',
                color: avgColor,
              ),
              _metric(
                '今日收红率',
                '${s.redRate.toStringAsFixed(1)}%',
                sub: '涨 ${s.redCount} · 跌 ${s.downCount} · 平 ${s.flatCount}',
                color: s.redRate >= 50 ? AppColors.up : AppColors.down,
              ),
              _metric(
                '晋级率',
                '${s.promotionRate.toStringAsFixed(1)}%',
                sub: '晋级 ${s.promotedCount} 只',
                color: AppColors.up,
              ),
              _metric(
                '炸板率',
                '${s.brokenRate.toStringAsFixed(1)}%',
                sub: '炸板 ${s.brokenCount} 只',
                color: AppColors.warn,
              ),
              _metric(
                '跌停 / 大跌',
                '${s.limitDownCount} / ${s.bigDropCount}',
                sub: '跌幅≥5% 占比 ${s.bigDropRate.toStringAsFixed(1)}%',
                color: s.limitDownCount > 0 ? AppColors.down : AppColors.inkSoft,
              ),
              _metric(
                '平均开盘',
                s.avgOpenPct == null ? '—' : signedPct(s.avgOpenPct!),
                sub: s.suspended > 0 ? '停牌 ${s.suspended} 只' : '全部有今日行情',
                color: (s.avgOpenPct ?? 0) >= 0 ? AppColors.up : AppColors.down,
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 昨日梯队赚钱效应：按连板高度/封板类型拆分，回答"打首板还是接力、一字能否接"。
  Widget _trackBreakdown(LimitUpTrackBreakdown bd) {
    final rows = <LimitUpTrackBucket>[...bd.boards, ...bd.types];
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: const [
              Text('昨日梯队赚钱效应',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.inkSoft)),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  '按昨日连板高度与封板类型拆分：看打首板还是接力、一字/回封能否接',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: AppColors.muted),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          FitDataTable(
            minTableWidth: 640,
            horizontalPadding: 4,
            child: DataTable(
              columnSpacing: 16,
              horizontalMargin: 12,
              headingTextStyle: _headingStyle,
              dataRowMinHeight: 32,
              dataRowMaxHeight: 36,
              columns: const [
                DataColumn(label: Text('分组')),
                DataColumn(label: Text('只数')),
                DataColumn(label: Text('晋级率')),
                DataColumn(label: Text('平均涨幅')),
                DataColumn(label: Text('收红率')),
                DataColumn(label: Text('炸板')),
                DataColumn(label: Text('平均开盘')),
              ],
              rows: rows.map((x) {
                final avg = x.avgPct;
                final openPct = x.avgOpenPct;
                return DataRow(cells: [
                  DataCell(Text(x.label,
                      style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppColors.inkSoft))),
                  DataCell(Text('${x.total} 只',
                      style: AppTheme.number.copyWith(fontSize: 12))),
                  DataCell(Text('${x.promotionRate.toStringAsFixed(1)}%',
                      style: AppTheme.number.copyWith(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: x.promotionRate >= 25
                              ? AppColors.up
                              : (x.promotionRate <= 10
                                  ? AppColors.down
                                  : AppColors.inkSoft)))),
                  DataCell(Text(avg == null ? '—' : signedPct(avg),
                      style: AppTheme.number.copyWith(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: avg == null
                              ? AppColors.muted
                              : (avg >= 0 ? AppColors.up : AppColors.down)))),
                  DataCell(Text('${x.redRate.toStringAsFixed(1)}%',
                      style: AppTheme.number.copyWith(
                          fontSize: 12,
                          color: x.redRate >= 50
                              ? AppColors.up
                              : AppColors.down))),
                  DataCell(Text('${x.brokenCount}',
                      style: AppTheme.number.copyWith(
                          fontSize: 12,
                          color: x.brokenCount > 0
                              ? AppColors.warn
                              : AppColors.muted))),
                  DataCell(Text(openPct == null ? '—' : signedPct(openPct),
                      style: AppTheme.number.copyWith(
                          fontSize: 12,
                          color: (openPct ?? 0) >= 0
                              ? AppColors.up
                              : AppColors.down))),
                ]);
              }).toList(),
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            '晋级率分母为该组昨日涨停只数；平均涨幅/收红率/平均开盘只统计有今日行情的股票。',
            style: TextStyle(fontSize: 10, color: AppColors.muted),
          ),
        ],
      ),
    );
  }

  bool _trackMatch(LimitUpTrackItem x) {
    switch (_trackFilter) {
      case 'promoted':
        return x.promoted;
      case 'broken':
        return x.broken;
      case 'up':
        return x.status == 'up';
      case 'down':
        return x.status == 'down';
      case 'limit_down':
        return x.limitDown;
      case 'suspended':
        return x.status == 'suspended';
      default:
        return true;
    }
  }

  List<LimitUpTrackItem> _trackVisible(LimitUpTrackSnapshot t) {
    final kw = _keyword.trim().toLowerCase();
    final list = t.items.where((x) {
      if (!_trackMatch(x)) return false;
      if (kw.isEmpty) return true;
      return x.displayName.toLowerCase().contains(kw) ||
          x.code.toLowerCase().contains(kw) ||
          x.tsCode.toLowerCase().contains(kw) ||
          x.industry.toLowerCase().contains(kw);
    }).toList();
    double pctOf(LimitUpTrackItem x) => x.todayPct ?? -999.0;
    if (_trackSort == 'pct') {
      list.sort((a, b) => pctOf(b).compareTo(pctOf(a)));
    } else {
      list.sort((a, b) {
        final c = b.yesterdayBoards.compareTo(a.yesterdayBoards);
        return c != 0 ? c : pctOf(b).compareTo(pctOf(a));
      });
    }
    return list;
  }

  Widget _trackSection(LimitUpTrackSnapshot t) {
    final all = t.items;
    final items = _trackVisible(t);
    int count(bool Function(LimitUpTrackItem) f) => all.where(f).length;
    final chips = <MapEntry<String, String>>[
      MapEntry('all', '全部 ${all.length}'),
      MapEntry('promoted', '晋级 ${count((x) => x.promoted)}'),
      MapEntry('broken', '炸板 ${count((x) => x.broken)}'),
      MapEntry('up', '红盘 ${count((x) => x.status == 'up')}'),
      MapEntry('down', '绿盘 ${count((x) => x.status == 'down')}'),
      MapEntry('limit_down', '跌停 ${count((x) => x.limitDown)}'),
      MapEntry('suspended', '停牌 ${count((x) => x.status == 'suspended')}'),
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: chips.map((c) {
                    final selected = _trackFilter == c.key;
                    return ChoiceChip(
                      label: Text(
                        c.value,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected ? AppColors.ink : AppColors.inkSoft,
                        ),
                      ),
                      selected: selected,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onSelected: (_) => setState(() => _trackFilter = c.key),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(width: 8),
              TextButton.icon(
                onPressed: () => setState(() =>
                    _trackSort = _trackSort == 'boards' ? 'pct' : 'boards'),
                icon: const Icon(Icons.swap_vert, size: 15),
                label: Text(
                  _trackSort == 'boards' ? '连板优先' : '涨幅优先',
                  style: const TextStyle(fontSize: 11),
                ),
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.inkSoft,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                width: 170,
                child: TextField(
                  controller: _searchCtrl,
                  style: const TextStyle(fontSize: 12),
                  decoration: const InputDecoration(
                    hintText: '搜索名称 / 代码 / 行业',
                    hintStyle: TextStyle(fontSize: 12, color: AppColors.muted),
                    prefixIcon: Icon(Icons.search, size: 15),
                    prefixIconConstraints:
                        BoxConstraints(minWidth: 30, minHeight: 30),
                    isDense: true,
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                  ),
                  onChanged: (v) => setState(() => _keyword = v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (items.isEmpty)
            const EmptyHint(text: '当前筛选下没有股票')
          else
            _trackTable(t, items),
          const SizedBox(height: 6),
          Text(
            t.note,
            style: const TextStyle(fontSize: 11, color: AppColors.muted),
          ),
        ],
      ),
    );
  }

  DataCell _trackNameCell(LimitUpTrackItem x) {
    final name = Text(x.displayName,
        style: const TextStyle(
            color: AppColors.ink, fontWeight: FontWeight.w600));
    final code = Text(x.tsCode.isEmpty ? x.code : x.tsCode,
        style: const TextStyle(fontSize: 11, color: AppColors.muted));
    final child = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [name, code],
    );
    if (widget.onTrackTap == null) return DataCell(child);
    return DataCell(Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        child,
        const SizedBox(width: 4),
        const Icon(Icons.chevron_right, size: 14, color: AppColors.muted),
      ],
    ));
  }

  Widget _trackStatusChip(LimitUpTrackItem x) {
    switch (x.status) {
      case 'promoted':
        return StatusChip(label: x.statusLabel, color: AppColors.up);
      case 'broken':
        return StatusChip(label: x.statusLabel, color: AppColors.warn);
      case 'limit_down':
        return StatusChip(label: x.statusLabel, color: AppColors.down);
      case 'up':
        return const StatusChip(label: '红盘', color: AppColors.up);
      case 'down':
        return const StatusChip(label: '绿盘', color: AppColors.down);
      case 'flat':
        return const StatusChip(label: '平盘', color: AppColors.muted);
      case 'suspended':
        return StatusChip(label: x.statusLabel, color: AppColors.muted);
      default:
        return Text(x.statusLabel.isEmpty ? '—' : x.statusLabel,
            style: const TextStyle(fontSize: 12, color: AppColors.muted));
    }
  }

  DataCell _trackPriceCell(LimitUpTrackItem x) {
    return DataCell(Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(x.todayClose == null ? '—' : x.todayClose!.toStringAsFixed(2),
            style: AppTheme.number.copyWith(fontSize: 12)),
        if (x.todayPct != null)
          Text(signedPct(x.todayPct!),
              style: AppTheme.number.copyWith(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: x.todayPct! >= 0 ? AppColors.up : AppColors.down)),
      ],
    ));
  }

  Widget _trackTable(LimitUpTrackSnapshot t, List<LimitUpTrackItem> items) {
    final onTap = widget.onTrackTap;
    List<DataCell> cells(List<DataCell> list, LimitUpTrackItem x) {
      if (onTap == null) return list;
      final cb = () => onTap(x, selectedDay ?? t.date);
      return list.map((c) => DataCell(c.child, onTap: cb)).toList();
    }

    return FitDataTable(
      minTableWidth: 860,
      horizontalPadding: 4,
      child: DataTable(
        columnSpacing: 14,
        horizontalMargin: 12,
        headingTextStyle: _headingStyle,
        dataRowMinHeight: 42,
        dataRowMaxHeight: 46,
        columns: const [
          DataColumn(label: Text('名称 / 代码')),
          DataColumn(label: Text('昨日连板')),
          DataColumn(label: Text('昨日类型')),
          DataColumn(label: Text('今开')),
          DataColumn(label: Text('最高')),
          DataColumn(label: Text('今日收盘 / 涨跌幅')),
          DataColumn(label: Text('今日状态')),
          DataColumn(label: Text('成交额')),
          DataColumn(label: Text('行业')),
        ],
        rows: items.map((x) {
          final b = x.yesterdayBoards <= 0 ? 1 : x.yesterdayBoards;
          return DataRow(cells: cells([
            _trackNameCell(x),
            DataCell(StatusChip(
              label: '$b 板',
              color: b >= 3
                  ? AppColors.up
                  : b == 2
                      ? AppColors.warn
                      : AppColors.primary,
            )),
            DataCell(Text(x.yesterdayType.isEmpty ? '—' : x.yesterdayType,
                style: const TextStyle(fontSize: 12, color: AppColors.inkSoft))),
            _pctCell(x.openPct),
            _pctCell(x.highPct),
            _trackPriceCell(x),
            DataCell(_trackStatusChip(x)),
            _amountCell(x.todayAmountWan),
            _textCell(x.industry),
          ], x));
        }).toList(),
      ),
    );
  }

  Widget _trackHistory(LimitUpTrackSnapshot t) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('近 ${t.history.length} 个交易日追踪',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.inkSoft)),
              const SizedBox(width: 8),
              const Text('看昨日涨停溢价与晋级率的连续变化',
                  style: TextStyle(fontSize: 11, color: AppColors.muted)),
            ],
          ),
          const SizedBox(height: 8),
          FitDataTable(
            minTableWidth: 680,
            horizontalPadding: 4,
            child: DataTable(
              columnSpacing: 16,
              horizontalMargin: 12,
              headingTextStyle: _headingStyle,
              dataRowMinHeight: 34,
              dataRowMaxHeight: 38,
              columns: const [
                DataColumn(label: Text('交易日')),
                DataColumn(label: Text('昨日涨停')),
                DataColumn(label: Text('平均涨幅')),
                DataColumn(label: Text('中位数')),
                DataColumn(label: Text('收红率')),
                DataColumn(label: Text('晋级率')),
                DataColumn(label: Text('炸板')),
                DataColumn(label: Text('跌停')),
                DataColumn(label: Text('大跌≥5%')),
              ],
              rows: t.history.map((h) {
                final avg = h.avgPct;
                return DataRow(cells: [
                  DataCell(Text(h.day,
                      style: AppTheme.number.copyWith(fontSize: 12))),
                  DataCell(Text('${h.total} 只',
                      style: AppTheme.number.copyWith(fontSize: 12))),
                  DataCell(Text(avg == null ? '—' : signedPct(avg),
                      style: AppTheme.number.copyWith(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: avg == null
                              ? AppColors.muted
                              : (avg >= 0 ? AppColors.up : AppColors.down)))),
                  DataCell(Text(h.medianPct == null
                      ? '—'
                      : signedPct(h.medianPct!),
                      style: AppTheme.number.copyWith(
                          fontSize: 12,
                          color: h.medianPct == null
                              ? AppColors.muted
                              : (h.medianPct! >= 0
                                  ? AppColors.up
                                  : AppColors.down)))),
                  DataCell(Text('${h.redRate.toStringAsFixed(1)}%',
                      style: AppTheme.number.copyWith(fontSize: 12))),
                  DataCell(Text('${h.promotionRate.toStringAsFixed(1)}%',
                      style: AppTheme.number.copyWith(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: h.promotionRate >= 20
                              ? AppColors.up
                              : AppColors.inkSoft))),
                  DataCell(Text('${h.brokenCount}',
                      style: AppTheme.number.copyWith(
                          fontSize: 12,
                          color: h.brokenCount > 0
                              ? AppColors.warn
                              : AppColors.muted))),
                  DataCell(Text('${h.limitDownCount}',
                      style: AppTheme.number.copyWith(
                          fontSize: 12,
                          color: h.limitDownCount > 0
                              ? AppColors.down
                              : AppColors.muted))),
                  DataCell(Text('${h.bigDropCount}',
                      style: AppTheme.number.copyWith(
                          fontSize: 12,
                          color: h.bigDropCount > 0
                              ? AppColors.down
                              : AppColors.muted))),
                ]);
              }).toList(),
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            '目标交易日沿用同日打板池名单（东财优先）；更早的历史日按本地日线近似。',
            style: TextStyle(fontSize: 10, color: AppColors.muted),
          ),
        ],
      ),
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
          FitDataTable(
            minTableWidth: 480,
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
