import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/app_theme.dart';
import '../../core/format.dart';
import '../../core/local_store.dart';
import '../../core/ui.dart';
import '../stock/stock_detail_route.dart';
import 'backtest_run_page.dart';
import 'odds_page.dart';
import 'quant_models.dart';
import 'quant_repository.dart';
import 'watchlist_models.dart';

/// 量化选股：每个交易日收盘后，用定好的策略筛出下一交易日要关注的票。
/// 回测（BacktestRunPage）只用来验证这套策略是否合理，降为次要入口。
class QuantPage extends StatefulWidget {
  const QuantPage({
    super.key,
    required this.store,
    this.onOpenSettings,
    this.onOpenData,
    this.api,
    this.today,
  });

  final LocalStore store;

  /// 测试注入「今天」；为空时用本机当前日期。
  final DateTime? today;

  /// 测试注入用；为空时按本地保存的服务地址创建。
  final ApiClient? api;

  /// 跳转到设置模块的「服务配置」「数据管理」。
  final VoidCallback? onOpenSettings;
  final VoidCallback? onOpenData;

  @override
  State<QuantPage> createState() => _QuantPageState();
}

class _QuantPageState extends State<QuantPage> {
  static const _pageSize = 40;

  late final ApiClient _api;
  late final QuantRepository _repo;

  final _startController = TextEditingController();
  final _endController = TextEditingController();
  final _searchController = TextEditingController();
  final Map<StrategyField, TextEditingController> _fieldControllers = {};

  DataSummary? _summary;
  List<StrategyGroup> _groups = [];
  List<String> _days = [];
  String? _day;
  int _lookbackDays = 1095;

  WatchlistReport? _report;
  String? _gradeFilter; // null=全部，其余 focus/watch/observe
  String _query = '';
  int _limit = _pageSize;
  bool _paramsOpen = false;
  bool _paramsDirty = false;

  String? _error;
  String _message = '';
  bool _booting = true;
  bool _busy = false;
  bool _connected = false;

  /// 今天（YYYY-MM-DD）；本地交易日列表不含今天时给出「未同步」提示与补拉入口。
  String _today = '';
  bool _pulling = false;
  String _pullText = '';

  @override
  void initState() {
    super.initState();
    _api = widget.api ??
        ApiClient(
            baseUrl: widget.store.readString('server.baseUrl') ??
                ApiClient.defaultBaseUrl);
    _repo = QuantRepository(_api);
    final now = widget.today ?? DateTime.now();
    _today = _date(now);
    _startController.text = _date(now.subtract(const Duration(days: 365)));
    _endController.text = _date(now);
    _load();
  }

  @override
  void dispose() {
    _startController.dispose();
    _endController.dispose();
    _searchController.dispose();
    for (final controller in _fieldControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  String _date(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _load() async {
    setState(() {
      _booting = true;
      _error = null;
    });
    final errors = <String>[];
    var connected = false;
    try {
      _summary = await _repo.dataSummary();
      connected = true;
    } catch (e) {
      errors.add('数据状态：$e');
    }
    if (connected) {
      try {
        _groups = await _repo.strategyParams();
      } catch (e) {
        errors.add('策略参数：$e');
      }
      try {
        _days = await _repo.signalOddsDays();
        if (_days.isNotEmpty && (_day == null || !_days.contains(_day))) {
          _day = _days.last;
        }
      } catch (e) {
        errors.add('交易日列表：$e');
      }
    }
    if (!mounted) return;
    setState(() {
      _booting = false;
      _connected = connected;
      _error = errors.isEmpty ? null : errors.join('\n');
    });
    if (connected && _days.isNotEmpty) {
      await _runWatchlist(autoPick: true);
    }
  }

  /// 今天是工作日但本地行情还没同步到今天（周末休市不算缺口）。
  bool get _todayPending {
    if (_days.isEmpty || _today.isEmpty) return false;
    final parsed = DateTime.tryParse(_today);
    if (parsed == null || parsed.weekday > 5) return false;
    return !_days.contains(_today) && _days.last.compareTo(_today) < 0;
  }

  /// 重新拉一次本地交易日列表（例如在设置页补拉数据后回到这里）。
  Future<void> _refreshDays() async {
    try {
      final days = await _repo.signalOddsDays();
      if (!mounted || days.isEmpty) return;
      setState(() {
        _days = days;
        if (_day == null || !_days.contains(_day)) {
          _day = _days.last;
        }
      });
    } catch (_) {
      // 刷新失败不影响本次筛选，沿用已有列表
    }
  }

  /// 一键补拉今天收盘日线，拉完自动切到今天并重新筛选。
  Future<void> _pullToday() async {
    if (_pulling) return;
    setState(() {
      _pulling = true;
      _pullText = '提交补拉任务…';
      _error = null;
      _message = '';
    });
    try {
      final id = await _repo.startPull(
          token: '', start: _today, end: _today);
      var status = '';
      var message = '';
      for (var i = 0; i < 90 && mounted; i++) {
        await Future.delayed(const Duration(seconds: 2));
        if (!mounted) return;
        final st = await _repo.pullStatus(id);
        status = st['status']?.toString() ?? '';
        message = st['message']?.toString() ?? '';
        if (mounted) {
          setState(() => _pullText = message.isEmpty ? '拉取中…' : message);
        }
        if (status == 'done' || status == 'error') break;
      }
      if (!mounted) return;
      if (status == 'error') {
        throw Exception(message.isEmpty ? '拉取失败' : message);
      }
      if (status != 'done') {
        throw Exception('拉取超时，请稍后到「设置 → 数据管理」查看进度');
      }
      setState(() {
        _pulling = false;
        _pullText = '';
        _message = message.isNotEmpty ? message : '今日数据补拉完成';
      });
      try {
        _summary = await _repo.dataSummary();
      } catch (_) {}
      await _refreshDays();
      if (!mounted) return;
      if (_days.contains(_today)) {
        setState(() => _day = _today);
      }
      await _runWatchlist(autoPick: true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _pulling = false;
        _pullText = '';
        _error = '拉取今日数据失败：$e';
      });
    }
  }

  /// 筛选下一交易日关注池。autoPick=true 时按结果自动选一个默认等级页签。
  Future<void> _runWatchlist({bool autoPick = false}) async {
    if (_busy) return;
    await _refreshDays();
    if (!mounted) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = '';
    });
    try {
      final report = await _repo.watchlist(
        day: _day,
        params: _groups.isEmpty ? null : buildParams(_groups),
        lookbackDays: _lookbackDays,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _report = report;
        _paramsDirty = false;
        _limit = _pageSize;
        if (autoPick || _gradeFilter == null) {
          _gradeFilter = report.focusCount > 0
              ? 'focus'
              : report.watchCount > 0
                  ? 'watch'
                  : null;
        }
        _message = '已用 ${report.lookbackStart} ~ ${report.lookbackEnd} 的历史筛出 '
            '${report.total} 只，供下一交易日参考。';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '筛选失败：$e';
      });
    }
  }

  void _openBacktest() {
    if (_groups.isEmpty) {
      setState(() => _error = '策略参数未加载，请先检查服务连接');
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => BacktestRunPage(
          api: _api,
          start: _startController.text.trim(),
          end: _endController.text.trim(),
          params: buildParams(_groups),
        ),
      ),
    );
  }

  void _openOdds() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => OddsPage(api: _api, groups: _groups),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Expanded(
                child: PageHeader(
                  title: '量化选股',
                  description: '每个交易日收盘后，用你定下的策略筛出下一交易日要关注的票；'
                      '回测只用来验证策略是否合理。系统只做筛选与验证，买卖由你决定。',
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: _connectionButton(),
              ),
            ],
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: NoticeBanner(text: _error!, color: AppColors.up),
            ),
          if (_message.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: NoticeBanner(text: _message, color: AppColors.down),
            ),
          _dataSummaryBar(),
          const SizedBox(height: 16),
          _watchlistCard(),
          const SizedBox(height: 16),
          _paramsCard(),
          const SizedBox(height: 16),
          _backtestCard(),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- 关注池主卡

  Widget _watchlistCard() {
    final report = _report;
    return SectionCard(
      title: '下一交易日关注池',
      subtitle: '先用策略初筛，再按历史同类信号赢面定级；只有「重点 / 关注」算关注池，「观察」是初筛通过但赢面未达标，不纳入；点行看个股详情',
      action: FilledButton.icon(
        onPressed: _busy || _booting ? null : () => _runWatchlist(),
        icon: _busy
            ? const SizedBox(
                width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.filter_alt_outlined, size: 18),
        label: Text(_busy ? '筛选中…' : '重新筛选'),
      ),
      children: [
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                // 用 value 兼容 Flutter 3.27 / 3.50（3.50 仍支持，仅标记弃用）
                value: _days.contains(_day) ? _day : null,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: '筛选日（收盘数据）',
                  prefixIcon: Icon(Icons.calendar_month_outlined, size: 18),
                ),
                items: [
                  if (_todayPending)
                    DropdownMenuItem<String>(
                      value: _today,
                      enabled: false,
                      child: Text('$_today（今天 · 未同步，见下方提示）',
                          style: const TextStyle(color: AppColors.muted)),
                    ),
                  ..._days.reversed.map((d) => DropdownMenuItem(
                        value: d,
                        child: Text(d == _today ? '$d（今天）' : d),
                      )),
                ],
                onChanged: _booting || _busy
                    ? null
                    : (v) => setState(() => _day = v),
              ),
            ),
            const SizedBox(width: 12),
            Wrap(
              spacing: 8,
              children: [365, 1095, 1825].map((days) {
                final label = switch (days) {
                  365 => '回溯 1 年',
                  1095 => '回溯 3 年',
                  _ => '回溯 5 年',
                };
                return ChoiceChip(
                  label: Text(label),
                  selected: _lookbackDays == days,
                  onSelected: _busy
                      ? null
                      : (_) => setState(() => _lookbackDays = days),
                );
              }).toList(),
            ),
          ],
        ),
        if (_todayPending) ..._todaySyncBar(),
        const SizedBox(height: 14),
        if (_busy && report != null) ...[
          const LinearProgressIndicator(minHeight: 2),
          const SizedBox(height: 10),
        ],
        if (_busy && report == null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 28),
            child: Column(
              children: [
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(height: 12),
                const Text(
                  '正在用历史数据初筛并计算同类信号胜率，首次约 20 秒…',
                  style: TextStyle(fontSize: 12, color: AppColors.muted),
                ),
              ],
            ),
          )
        else if (report == null)
          const EmptyHint(
            text: '还没有结果：确认服务已连接、本地行情已有数据后，点右上角「重新筛选」',
            icon: Icons.filter_alt_outlined,
          )
        else ...[
          _metaBar(report),
          const SizedBox(height: 14),
          _countsRow(report),
          const SizedBox(height: 12),
          _filterRow(report),
          const SizedBox(height: 8),
          ..._tableBlock(report),
          const SizedBox(height: 12),
          _footnote(report),
        ],
      ],
    );
  }

  /// 今天还没同步到本地时：说明为什么选不了今天 + 一键补拉 / 数据管理入口。
  List<Widget> _todaySyncBar() {
    return [
      const SizedBox(height: 10),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.surfaceAlt,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.warn.withValues(alpha: 0.45)),
        ),
        child: Row(
          children: [
            const Icon(Icons.info_outline, size: 16, color: AppColors.warn),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '今天 $_today 的收盘日线还没同步到本地，所以下拉里选不了今天'
                '（当前用最近交易日 ${_days.last} 筛选下一交易日）。'
                '若今天休市可忽略；盘后点右侧一键补拉，拉完会自动切到今天重新筛选。',
                style: const TextStyle(
                    fontSize: 12, color: AppColors.muted, height: 1.5),
              ),
            ),
            const SizedBox(width: 10),
            if (_pulling)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 8),
                  Text(_pullText.isEmpty ? '拉取中…' : _pullText,
                      style: const TextStyle(
                          fontSize: 12, color: AppColors.muted)),
                ],
              )
            else ...[
              FilledButton.tonalIcon(
                onPressed: _pullToday,
                icon: const Icon(Icons.cloud_download_outlined, size: 16),
                label: const Text('拉取今日数据'),
              ),
              if (widget.onOpenData != null)
                TextButton(
                  onPressed: widget.onOpenData,
                  child: const Text('数据管理'),
                ),
            ],
          ],
        ),
      ),
    ];
  }

  /// 数据口径条：数据截至哪天、回溯区间、全市场基准、大盘择时（启用时）。
  Widget _metaBar(WatchlistReport report) {
    final base = report.baselineCount == 0
        ? '全市场同类基准：暂无'
        : '全市场同类基准 ${report.baselineWinRatePct.toStringAsFixed(1)}%'
            '（${thousands(report.baselineCount)} 次，期望 ${signedPct(report.baselineExpectancyPct)}）';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.line),
      ),
      child: Wrap(
        spacing: 10,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          StatusChip(
            label: '数据截至 ${report.asOf} 收盘 → 供下一交易日参考',
            color: AppColors.primary,
          ),
          Text(
            '回溯 ${report.lookbackStart} ~ ${report.lookbackEnd}',
            style: const TextStyle(fontSize: 11, color: AppColors.muted),
          ),
          Text(base,
              style: const TextStyle(fontSize: 11, color: AppColors.muted)),
          if (report.regimeEnabled)
            Tooltip(
              message: report.regimeNote,
              child: StatusChip(
                label: report.regimeOk ? '大盘择时：允许出手' : '大盘择时：未走强，建议空仓',
                color: report.regimeOk ? AppColors.down : AppColors.warn,
              ),
            ),
        ],
      ),
    );
  }

  Widget _countsRow(WatchlistReport report) {
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        StatTile(
          label: '关注池',
          value: '${report.poolCount} 只',
          hint: '重点 + 关注，明日重点盯',
        ),
        StatTile(
          label: '重点',
          value: '${report.focusCount} 只',
          color: AppColors.up,
          hint: '样本≥8、胜率≥60%、置信下界≥50%',
        ),
        StatTile(
          label: '关注',
          value: '${report.watchCount} 只',
          color: AppColors.warn,
          hint: '赢面及格或样本不足 / 择时降级',
        ),
        StatTile(
          label: '观察（不纳入）',
          value: '${report.observeCount} 只',
          color: AppColors.muted,
          hint: '初筛通过但历史赢面未达标',
        ),
        StatTile(label: '初筛通过', value: '${report.total} 只'),
      ],
    );
  }

  Widget _filterRow(WatchlistReport report) {
    Widget chip(String? key, String label, int count) {
      final selected = _gradeFilter == key;
      return ChoiceChip(
        label: Text('$label $count'),
        selected: selected,
        onSelected: _busy
            ? null
            : (_) => setState(() {
                  _gradeFilter = key;
                  _limit = _pageSize;
                }),
      );
    }

    return Row(
      children: [
        Wrap(
          spacing: 8,
          children: [
            chip(null, '初筛全部', report.total),
            chip('focus', '重点', report.focusCount),
            chip('watch', '关注', report.watchCount),
            chip('observe', '观察', report.observeCount),
          ],
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: SizedBox(
              width: 240,
              child: TextField(
                controller: _searchController,
                decoration: const InputDecoration(
                  isDense: true,
                  hintText: '搜索代码 / 名称 / 行业',
                  prefixIcon: Icon(Icons.search, size: 16),
                ),
                style: const TextStyle(fontSize: 12),
                onChanged: (v) => setState(() {
                  _query = v.trim().toLowerCase();
                  _limit = _pageSize;
                }),
              ),
            ),
          ),
        ),
      ],
    );
  }

  List<WatchItem> _filtered(WatchlistReport report) {
    final grade = _gradeFilter;
    return report.items.where((x) {
      if (grade != null && x.grade != grade) return false;
      if (_query.isEmpty) return true;
      return x.tsCode.toLowerCase().contains(_query) ||
          x.name.toLowerCase().contains(_query) ||
          x.industry.toLowerCase().contains(_query);
    }).toList();
  }

  List<Widget> _tableBlock(WatchlistReport report) {
    final filtered = _filtered(report);
    if (filtered.isEmpty) {
      return [
        EmptyHint(
          text: _query.isNotEmpty
              ? '没有匹配「$_query」的票'
              : '当前等级下没有票，换一个等级页签看看',
          icon: Icons.filter_alt_outlined,
        ),
      ];
    }
    final shown = filtered.take(_limit).toList();
    final remain = filtered.length - _limit;
    final lv = report.levels;
    return [
      FitDataTable(
        minTableWidth: 1080,
        horizontalPadding: 4,
        child: _watchTable(shown, report, lv),
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          Text(
            '显示 ${shown.length} / ${filtered.length} 只',
            style: const TextStyle(fontSize: 11, color: AppColors.muted),
          ),
          const Spacer(),
          if (remain > 0)
            OutlinedButton(
              onPressed: () => setState(() => _limit += _pageSize),
              child: Text(
                  '再显示 ${remain < _pageSize ? remain : _pageSize} 只（还有 $remain 只）'),
            ),
        ],
      ),
    ];
  }

  static const _headingStyle = TextStyle(
      fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.muted);

  Widget _watchTable(
      List<WatchItem> items, WatchlistReport report, WatchLevels lv) {
    return DataTable(
      headingRowHeight: 40,
      dataRowMinHeight: 52,
      dataRowMaxHeight: 60,
      horizontalMargin: 10,
      columnSpacing: 14,
      // 整行点击：水波纹覆盖整行，不再只在被点的单元格里显示一小块。
      // onSelectChanged 场景下默认会出现勾选列，这里不需要，显式关掉。
      showCheckboxColumn: false,
      columns: [
        const DataColumn(label: Text('名称 / 代码', style: _headingStyle)),
        const DataColumn(label: Text('收盘 / 今日', style: _headingStyle)),
        const DataColumn(label: Text('回撤', style: _headingStyle), numeric: true),
        DataColumn(
            label: Text('近${lv.gainWindow}日', style: _headingStyle),
            numeric: true),
        DataColumn(
            label: Text('MA${lv.maWindow}偏离', style: _headingStyle),
            numeric: true),
        const DataColumn(label: Text('成交额', style: _headingStyle), numeric: true),
        const DataColumn(
            label: Text('历史胜率', style: _headingStyle), numeric: true),
        const DataColumn(
            label: Text('单笔期望', style: _headingStyle), numeric: true),
        const DataColumn(
            label: Text('止损 / 止盈', style: _headingStyle), numeric: true),
        const DataColumn(label: Text('等级', style: _headingStyle)),
      ],
      rows: items.map((x) {
        return DataRow(
          // 整行可点：点任意单元格都能打开个股详情，点击反馈覆盖整行。
          onSelectChanged: (_) => _openDetail(x, report),
          cells: [
            DataCell(_nameCell(x)),
            DataCell(_priceCell(x)),
            DataCell(_pctCell(x.drawdownPct)),
            DataCell(_pctCell(x.gainPct)),
            DataCell(_pctCell(x.maDevPct)),
            DataCell(Text(_amountLabel(x.amountWan), style: AppTheme.number)),
            DataCell(_winCell(x)),
            DataCell(_expectCell(x)),
            DataCell(_levelCell(x)),
            DataCell(_gradeChip(x)),
          ],
        );
      }).toList(),
    );
  }

  void _openDetail(WatchItem x, WatchlistReport report) {
    openStockDetail(context,
        code: x.tsCode,
        day: report.asOf,
        name: x.name,
        baseUrl: _api.baseUrl);
  }

  Widget _nameCell(WatchItem x) {
    final sub = [
      if (x.name.isNotEmpty) x.tsCode,
      if (x.industry.isNotEmpty) x.industry,
    ].join(' · ');
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(x.name.isEmpty ? x.tsCode : x.name,
                style: const TextStyle(
                    color: AppColors.ink, fontWeight: FontWeight.w600)),
            if (sub.isNotEmpty)
              Text(sub,
                  style: const TextStyle(fontSize: 10, color: AppColors.muted)),
          ],
        ),
        const SizedBox(width: 4),
        const Icon(Icons.chevron_right, size: 14, color: AppColors.muted),
      ],
    );
  }

  Widget _priceCell(WatchItem x) {
    final pct = x.pctChg;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(x.close.toStringAsFixed(2),
            style: AppTheme.number.copyWith(fontSize: 12)),
        if (pct != null)
          Text(signedPct(pct),
              style: AppTheme.number.copyWith(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: pct >= 0 ? AppColors.up : AppColors.down)),
      ],
    );
  }

  Widget _pctCell(double? v) => Text(
        v == null ? '—' : signedPct(v),
        style: AppTheme.number.copyWith(
            fontSize: 12,
            color: v == null
                ? AppColors.muted
                : (v >= 0 ? AppColors.up : AppColors.down)),
      );

  Widget _winCell(WatchItem x) {
    final color = x.winRatePct >= 50 ? AppColors.up : AppColors.down;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text('${x.winRatePct.toStringAsFixed(1)}%',
            style: AppTheme.number.copyWith(
                fontSize: 12, fontWeight: FontWeight.w700, color: color)),
        Text(
          x.sampleWarning ? '${x.signalCount} 次 · 样本不足' : '${x.signalCount} 次',
          style: TextStyle(
              fontSize: 10,
              color: x.sampleWarning ? AppColors.warn : AppColors.muted),
        ),
      ],
    );
  }

  Widget _expectCell(WatchItem x) => Text(
        signedPct(x.expectancyPct),
        style: AppTheme.number.copyWith(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: x.expectancyPct >= 0 ? AppColors.up : AppColors.down),
      );

  Widget _levelCell(WatchItem x) {
    final stop = x.stopPrice?.toStringAsFixed(2) ?? '—';
    final take = x.takePrice?.toStringAsFixed(2) ?? '—';
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text('$stop / $take',
            style: AppTheme.number.copyWith(fontSize: 12)),
        Text(
          '支撑 ${x.support?.toStringAsFixed(2) ?? '—'}',
          style: const TextStyle(fontSize: 10, color: AppColors.muted),
        ),
      ],
    );
  }

  Widget _gradeChip(WatchItem x) {
    final color = switch (x.grade) {
      'focus' => AppColors.up,
      'watch' => AppColors.warn,
      _ => AppColors.muted,
    };
    return Tooltip(
      message: x.gradeReason.isEmpty
          ? x.reasons.join('；')
          : '${x.gradeReason}\n${x.reasons.join('；')}',
      child: StatusChip(label: x.gradeText, color: color),
    );
  }

  String _amountLabel(double? wan) {
    if (wan == null || wan.isNaN) return '—';
    if (wan >= 10000) return '${(wan / 10000).toStringAsFixed(2)}亿';
    return '${wan.toStringAsFixed(0)}万';
  }

  Widget _footnote(WatchlistReport report) {
    final lv = report.levels;
    final parts = <String>[
      report.note,
      '等级规则：重点＝历史同类信号≥8 次、胜率≥60%、单笔期望>0、盈亏比≥1.2（或全胜）、'
          '胜率 95% 置信下界≥50%，且大盘择时允许；关注＝胜率≥50%、期望>0、置信下界≥40%，'
          '或赢面达标但样本不足 / 择时未走强；观察＝样本不足 / 置信下界不足 / 期望为负 / 胜率偏低 / 当日涨停封板。'
          '关注池只算重点+关注，观察不纳入。',
      '参考价位：${lv.entryNote}；止损 -${lv.stopLossPct.toStringAsFixed(1)}%、'
          '止盈 +${lv.takeProfitPct.toStringAsFixed(1)}%、最长持有 ${lv.maxHoldDays} 个交易日；'
          '支撑/压力取近 ${lv.supportWindow} 日低/高点。',
    ];
    return Text(parts.join('\n'),
        style: const TextStyle(fontSize: 11, color: AppColors.muted, height: 1.6));
  }

  // ---------------------------------------------------------------- 参数与回测

  Widget _paramsCard() {
    return SectionCard(
      title: '筛选参数',
      subtitle: '量化选股与回测共用这套参数；平时不用动，改完记得重新筛选',
      action: TextButton.icon(
        onPressed: () => setState(() => _paramsOpen = !_paramsOpen),
        icon: Icon(_paramsOpen ? Icons.expand_less : Icons.expand_more, size: 18),
        label: Text(_paramsOpen ? '收起' : '展开'),
      ),
      children: [
        if (!_paramsOpen)
          Row(
            children: [
              const Expanded(
                child: Text(
                  '当前参数会原样用于筛选：回撤门槛、均线偏离、近期涨幅、成交额门槛、止盈止损与择时开关。',
                  style: TextStyle(fontSize: 12, color: AppColors.muted),
                ),
              ),
              if (_paramsDirty)
                const StatusChip(label: '已修改，待重新筛选', color: AppColors.warn),
            ],
          )
        else ...[
          if (_groups.isEmpty)
            const EmptyHint(text: '尚未加载参数，请先确认服务地址')
          else
            ..._groups.expand((group) => [
                  Text(group.name,
                      style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primary)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 14,
                    runSpacing: 12,
                    children:
                        group.fields.map((f) => _fieldInput(f)).toList(),
                  ),
                  const SizedBox(height: 16),
                ]),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              onPressed: _busy || _booting ? null : () => _runWatchlist(),
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('用当前参数重新筛选'),
            ),
          ),
        ],
      ],
    );
  }

  Widget _backtestCard() {
    return SectionCard(
      title: '回测验证',
      subtitle: '回测只用来验证这套策略是否合理：用历史区间跑账户级模拟，看收益、回撤、胜率能不能接受。'
          '日常选股看上面的关注池即可，不必每天回测。',
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _startController,
                decoration: const InputDecoration(labelText: '开始日期'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _endController,
                decoration: const InputDecoration(labelText: '结束日期'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 12,
          runSpacing: 10,
          children: [
            FilledButton.icon(
              onPressed: _busy || _booting ? null : _openBacktest,
              icon: const Icon(Icons.play_arrow),
              label: const Text('开始回测'),
            ),
            OutlinedButton.icon(
              onPressed: _openOdds,
              icon: const Icon(Icons.insights, size: 18),
              label: const Text('查看出手胜率明细'),
            ),
          ],
        ),
      ],
    );
  }

  // ---------------------------------------------------------------- 公共小件

  Widget _dataSummaryBar() {
    final s = _summary;
    final hasData = s?.hasData ?? false;
    final title = hasData
        ? '本地行情数据 ${s!.start ?? ''} ~ ${s.end ?? ''}'
        : '还没有本地行情数据';
    final detail = hasData
        ? '${s!.years.length} 个年份 · ${thousands(s.tradingDays)} 个交易日 · '
            '${thousands(s.stocks)} 只股票 · ${countLabel(s.rows)}条 · ${fileSize(s.sizeBytes)}'
        : '选股、出手胜率和回测都要先拉一次历史数据（只需拉一次，之后自动增量）';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: hasData
              ? AppColors.line
              : AppColors.warn.withValues(alpha: 0.45),
        ),
      ),
      child: Row(
        children: [
          Icon(
            hasData ? Icons.storage_outlined : Icons.storage_rounded,
            size: 18,
            color: hasData ? AppColors.primary : AppColors.warn,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  detail,
                  style: const TextStyle(fontSize: 11, color: AppColors.muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          OutlinedButton.icon(
            onPressed: _booting ? null : widget.onOpenData,
            icon: const Icon(Icons.tune, size: 15),
            label: Text(hasData ? '数据管理' : '拉取数据'),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.inkSoft,
              side: const BorderSide(color: AppColors.lineStrong),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              textStyle: const TextStyle(
                  fontFamily: 'Roboto',
                  fontSize: 12,
                  fontWeight: FontWeight.w600),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _connectionButton() {
    final host = Uri.tryParse(_api.baseUrl)?.authority ?? _api.baseUrl;
    final color = _connected ? AppColors.down : AppColors.up;
    return OutlinedButton.icon(
      onPressed: _booting ? null : widget.onOpenSettings,
      icon: Icon(
        _connected ? Icons.cloud_done_outlined : Icons.cloud_off_outlined,
        size: 16,
        color: color,
      ),
      label: Text(_connected ? '已连接 $host · 设置' : '未连接 · 连接设置'),
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.inkSoft,
        side: const BorderSide(color: AppColors.lineStrong),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        textStyle: const TextStyle(
            fontFamily: 'Roboto', fontSize: 12, fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }

  Widget _fieldInput(StrategyField field) {
    if (field.type == 'bool') {
      return SizedBox(
        width: 280,
        child: SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(field.label, style: const TextStyle(fontSize: 12)),
          value: field.value == true,
          onChanged: (v) => setState(() {
            field.value = v;
            _paramsDirty = true;
          }),
        ),
      );
    }
    final controller = _fieldControllers.putIfAbsent(
        field, () => TextEditingController(text: '${field.value}'));
    return SizedBox(
      width: 280,
      child: TextField(
        controller: controller,
        decoration: InputDecoration(labelText: field.label),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        onChanged: (v) {
          final n = double.tryParse(v);
          if (n != null) {
            field.value = field.type == 'int' ? n.toInt() : n;
            setState(() => _paramsDirty = true);
          }
        },
      ),
    );
  }
}
