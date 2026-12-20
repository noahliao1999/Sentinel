import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/app_theme.dart';
import '../../core/format.dart';
import '../../core/ui.dart';
import '../stock/stock_detail_route.dart';
import 'odds_models.dart';
import 'quant_models.dart';
import 'quant_repository.dart';

/// 出手胜率：看目标日符合策略的票，历史上同类信号的胜率/盈亏比/样本数。
/// 信号级统计与账户级回测互补，只摆结论，不替用户做决定。
class OddsPage extends StatefulWidget {
  const OddsPage({super.key, required this.api, this.groups});

  final ApiClient api;

  /// 量化回测页当前使用的策略参数；为空时本页自行从后端加载。
  final List<StrategyGroup>? groups;

  @override
  State<OddsPage> createState() => _OddsPageState();
}

class _OddsPageState extends State<OddsPage> {
  static const _pageSize = 40;

  late final QuantRepository _repo;
  late List<StrategyGroup> _groups;

  List<String> _days = [];
  String? _day;
  int _lookbackDays = 1095;
  bool _onlySolid = true;
  SignalOddsReport? _report;
  bool _busy = false;
  bool _loadingDays = true;
  String? _error;
  int _limit = _pageSize;

  @override
  void initState() {
    super.initState();
    _repo = QuantRepository(widget.api);
    _groups = widget.groups ?? [];
    _loadOptions();
  }

  Future<void> _loadOptions() async {
    try {
      final days = await _repo.signalOddsDays();
      if (_groups.isEmpty) {
        _groups = await _repo.strategyParams();
      }
      if (!mounted) return;
      setState(() {
        _days = days;
        _day = days.isEmpty ? null : days.last;
        _loadingDays = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingDays = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _run() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final report = await _repo.signalOdds(
        day: _day,
        params: _groups.isEmpty ? null : buildParams(_groups),
        lookbackDays: _lookbackDays,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _report = report;
        _limit = _pageSize;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    return Scaffold(
      appBar: AppBar(title: const Text('出手胜率')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const PageHeader(
              title: '出手胜率',
              description: '看今日符合策略的票，历史上同类信号赢面多大。信号级统计，由你决定要不要出手。',
            ),
            const NoticeBanner(
              text: '口径：目标日通过策略筛选的票为候选；目标日之前的同类信号逐笔独立模拟（止盈/止损/到期卖出，计入佣金、印花税、滑点）。'
                  '样本不足会标「样本太少，仅供参考」。非实时行情，不构成投资建议。',
              color: AppColors.info,
            ),
            const SizedBox(height: 12),
            if (_error != null) ...[
              NoticeBanner(text: _error!, color: AppColors.up),
              const SizedBox(height: 12),
            ],
            SectionCard(
              title: '① 计算设置',
              subtitle: '策略参数沿用「量化回测」页当前设置；目标日默认最近交易日',
              children: [
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        // 用 value 兼容 Flutter 3.27 / 3.50（3.50 仍支持，仅标记弃用）
                        value: _day,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: '目标交易日',
                          prefixIcon:
                              Icon(Icons.calendar_month_outlined, size: 18),
                        ),
                        items: _days
                            .map((d) =>
                                DropdownMenuItem(value: d, child: Text(d)))
                            .toList(),
                        onChanged: _loadingDays || _busy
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
                const SizedBox(height: 12),
                Row(
                  children: [
                    SizedBox(
                      width: 190,
                      child: SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        title: const Text('只看样本充足',
                            style: TextStyle(fontSize: 13)),
                        value: _onlySolid,
                        onChanged: (v) => setState(() => _onlySolid = v),
                      ),
                    ),
                    const Spacer(),
                    FilledButton.icon(
                      onPressed: _busy || _loadingDays ? null : _run,
                      icon: _busy
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.play_arrow, size: 18),
                      label: Text(_busy ? '计算中…' : '计算出手胜率'),
                    ),
                  ],
                ),
              ],
            ),
            if (report != null) ...[
              const SizedBox(height: 16),
              _summary(report),
              const SizedBox(height: 16),
              _candidateList(report),
            ],
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _summary(SignalOddsReport report) {
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        StatTile(label: '目标日', value: report.asOf),
        StatTile(label: '候选股', value: '${report.candidateCount} 只'),
        StatTile(
          label: '样本充足',
          value: '${report.solidCount} 只',
          color: AppColors.primary,
        ),
        StatTile(label: '样本门槛', value: '≥ ${report.minSamples} 次'),
        StatTile(
          label: '全市场同类基准',
          value: report.baselineCount == 0
              ? '—'
              : '${report.baselineWinRatePct.toStringAsFixed(1)}% · '
                  '期望 ${report.baselineExpectancyPct >= 0 ? '+' : ''}'
                  '${report.baselineExpectancyPct.toStringAsFixed(1)}%',
        ),
        StatTile(
          label: '回溯区间',
          value: '${report.lookbackStart} ~ ${report.lookbackEnd}',
        ),
      ],
    );
  }

  Widget _candidateList(SignalOddsReport report) {
    final filtered = _onlySolid
        ? report.candidates.where((c) => !c.sampleWarning).toList()
        : report.candidates;
    final shown = filtered.take(_limit).toList();
    final remain = filtered.length - _limit;
    return SectionCard(
      title: '② 候选股胜率榜',
      subtitle:
          '全部 ${report.candidateCount} 只，样本充足 ${report.solidCount} 只；${_onlySolid ? '当前只看样本充足' : '当前显示全部'}',
      children: [
        if (shown.isEmpty)
          const EmptyHint(text: '这个筛选条件下没有候选股，试试关掉「只看样本充足」')
        else ...[
          ...shown.map(_oddsTile),
          if (remain > 0) ...[
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                onPressed: () => setState(() => _limit += _pageSize),
                child: Text(
                    '再显示 ${remain < _pageSize ? remain : _pageSize} 只（还有 $remain 只）'),
              ),
            ),
          ],
        ],
      ],
    );
  }

  Widget _oddsTile(CandidateOdds c) {
    final v = oddsVerdict(c);
    final vColor = switch (v) {
      OddsVerdict.solidGood => AppColors.up,
      OddsVerdict.solidMid => AppColors.warn,
      OddsVerdict.solidBad => AppColors.down,
      OddsVerdict.warn => AppColors.muted,
    };
    final winColor = c.winRatePct >= 50 ? AppColors.up : AppColors.down;
    final avgColor = c.avgReturnPct >= 0 ? AppColors.up : AppColors.down;
    final pf = c.profitFactor == null
        ? '全胜'
        : c.profitFactor!.toStringAsFixed(2);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              InkWell(
                onTap: () => openStockDetail(context,
                    code: c.tsCode,
                    day: _day,
                    baseUrl: widget.api.baseUrl),
                child: Text(c.tsCode,
                    style: AppTheme.number.copyWith(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary)),
              ),
              const SizedBox(width: 10),
              StatusChip(label: oddsVerdictText(v), color: vColor),
              const Spacer(),
              Text('${c.winRatePct.toStringAsFixed(1)}%',
                  style: AppTheme.number.copyWith(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: winColor)),
              const SizedBox(width: 6),
              const Text('历史胜率',
                  style: TextStyle(fontSize: 11, color: AppColors.muted)),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 18,
            runSpacing: 8,
            children: [
              _stat('历史出手', '${c.signalCount} 次'),
              _stat(
                '胜率95%区间',
                '${c.winRateCiLowPct.toStringAsFixed(1)}% ~ '
                    '${c.winRateCiHighPct.toStringAsFixed(1)}%',
              ),
              _stat('盈亏比', pf),
              _stat('单笔期望', signedPct(c.expectancyPct), color: avgColor),
              _stat('平均持有', '${c.avgHoldDays.toStringAsFixed(1)} 天'),
              _stat(
                '均赚 / 均亏',
                '+${c.avgWinPct.toStringAsFixed(1)}% / ${c.avgLossPct.toStringAsFixed(1)}%',
              ),
            ],
          ),
          if (c.recent.isNotEmpty) ...[
            const SizedBox(height: 12),
            const Text('最近几次出手',
                style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: AppColors.muted)),
            const SizedBox(height: 6),
            ...c.recent.map(_recentRow),
          ],
        ],
      ),
    );
  }

  Widget _stat(String label, String value, {Color? color}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label,
            style: const TextStyle(fontSize: 10, color: AppColors.muted)),
        const SizedBox(height: 2),
        Text(value,
            style: AppTheme.number.copyWith(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: color ?? AppColors.ink)),
      ],
    );
  }

  Widget _recentRow(OddsOutcome o) {
    final up = o.pnlPct > 0;
    final color = up ? AppColors.up : AppColors.down;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          Text('${o.signalDay} → ${o.sellDay}',
              style: AppTheme.number
                  .copyWith(fontSize: 11, color: AppColors.inkSoft)),
          const Spacer(),
          Text('${up ? '+' : ''}${o.pnlPct.toStringAsFixed(1)}% · ${o.exitReason}',
              style: AppTheme.number.copyWith(
                  fontSize: 11, fontWeight: FontWeight.w600, color: color)),
        ],
      ),
    );
  }
}
