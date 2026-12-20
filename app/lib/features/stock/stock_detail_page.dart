import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/app_theme.dart';
import '../../core/format.dart';
import '../../core/ui.dart';
import '../analysis/market_repository.dart';
import '../limitup/limit_pool_logic.dart';
import '../settings/settings_page.dart';

/// 共用个股详情页：打板、龙头、量化候选、持仓等任何入口都可进入。
/// day 为空时由后端取最近交易日；页内所有模块使用详情返回的实际日期。
/// 信息层级：① 行情与涨停概率 ② 涨跌分布与三维研判 ③ 近期真实日线 ④ AI 研判。
class StockDetailPage extends StatefulWidget {
  const StockDetailPage({
    super.key,
    required this.code,
    this.day,
    required this.baseUrl,
    this.name = '',
    this.repository,
  });

  final String code;
  final String? day;
  final String baseUrl;
  final String name;
  final MarketRepository? repository;

  @override
  State<StockDetailPage> createState() => _StockDetailPageState();
}

class _StockDetailPageState extends State<StockDetailPage> {
  MarketRepository? _repo;
  StockDetail? _detail;
  String? _effectiveDay;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _repo = widget.repository ?? MarketRepository(ApiClient(baseUrl: widget.baseUrl));
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final d = await _repo!.stockDetail(widget.code, day: widget.day);
      if (!mounted) return;
      setState(() {
        _detail = d;
        _effectiveDay = d.date.isNotEmpty ? d.date : widget.day;
        _error = d.available ? null : (d.note.isEmpty ? '暂无该股数据' : d.note);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _detail;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: '返回',
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Row(
          children: [
            Text(d != null && d.name.isNotEmpty ? d.name : widget.name),
            const SizedBox(width: 10),
            Text(widget.code,
                style: const TextStyle(
                    fontSize: 13, color: AppColors.muted, fontWeight: FontWeight.w400)),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, size: 18),
            tooltip: '重新计算',
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: NoticeBanner(text: _error!, color: AppColors.up),
                  ),
                )
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _quoteStrip(d!),
                      const SizedBox(height: 16),
                      _poolDetailCard(d),
                      const SizedBox(height: 16),
                      _oddsCard(d),
                      const SizedBox(height: 16),
                      _DistributionCard(
                        code: d.code.isNotEmpty ? d.code : widget.code,
                        day: _effectiveDay ?? '',
                        baseUrl: widget.baseUrl,
                        repository: _repo,
                      ),
                      const SizedBox(height: 16),
                      _MacroCard(
                        day: _effectiveDay,
                        repository: _repo,
                        code: d.code.isNotEmpty ? d.code : widget.code,
                        baseUrl: widget.baseUrl,
                      ),
                      const SizedBox(height: 16),
                      _AiReviewCard(
                        code: d.code.isNotEmpty ? d.code : widget.code,
                        day: _effectiveDay,
                        repository: _repo,
                        baseUrl: widget.baseUrl,
                      ),
                      const SizedBox(height: 16),
                      _factorsCard(d),
                      const SizedBox(height: 16),
                      _factorCard(d),
                      const SizedBox(height: 16),
                      _statsCard(d),
                      const SizedBox(height: 16),
                      _barsCard(d),
                      const SizedBox(height: 24),
                    ],
                  ),
                ),
    );
  }

  // ---------------- 顶部行情条 ----------------
  Widget _quoteStrip(StockDetail d) {
    final q = d.quote;
    final pct = q?.pctChg;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.line),
      ),
      child: Wrap(
        spacing: 28,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _kv('收盘', q?.close?.toStringAsFixed(2) ?? '—'),
          _kv('涨跌幅',
              pct == null ? '—' : signedPct(pct),
              color: pct == null
                  ? null
                  : (pct >= 0 ? AppColors.up : AppColors.down)),
          _kv('连板', '${q?.boards ?? 0} 板', color: AppColors.warn),
          _kv('成交额', amountLabel(q?.amountWan)),
          _kv('量比', q?.volRatio?.toStringAsFixed(2) ?? '—'),
          if (q != null && (q.oneWord || q.tWord))
            StatusChip(
                label: q.oneWord ? '一字板' : 'T字板', color: AppColors.primary),
          if (d.industry.isNotEmpty)
            StatusChip(label: d.industry, color: AppColors.info),
        ],
      ),
    );
  }

  Widget _kv(String label, String value, {Color? color}) => Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(label, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
          const SizedBox(width: 6),
          Text(value,
              style: AppTheme.number.copyWith(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: color ?? AppColors.ink)),
        ],
      );

  // ---------------- 当日打板榜单细节（从列表移到这里） ----------------
  Widget _poolDetailCard(StockDetail d) {
    final p = d.poolDetail;
    if (p == null || !p.available) {
      return SectionCard(
        title: '当日打板明细',
        subtitle: d.date,
        children: [NoticeBanner(text: p?.note ?? '暂无榜单记录', color: AppColors.muted)],
      );
    }
    final east = p.source == 'eastmoney';
    return SectionCard(
      title: '当日打板明细',
      subtitle: '${d.date} · ${p.pool}${p.stat.isEmpty ? '' : ' · ${p.stat}'}',
      action: StatusChip(label: east ? '东财榜单' : '本地近似', color: AppColors.info),
      children: [
        Wrap(
          spacing: 22,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _kv('首次封板', p.firstTime.isEmpty ? '—' : p.firstTime),
            _kv('最后封板', p.lastTime.isEmpty ? '—' : p.lastTime),
            _kv('封单额', amountLabel(p.fundWan)),
            _kv('成交额', amountLabel(p.amountWan)),
            _kv('换手%',
                p.turnoverRate == null ? '—' : p.turnoverRate!.toStringAsFixed(1)),
            if (p.openTimes != null && p.openTimes! > 0)
              _kv('回封', '${p.openTimes} 次', color: AppColors.warn),
            if (p.boards != null)
              _kv('连板', '${p.boards} 板', color: AppColors.warn),
            if (p.days != null && p.days! > 1)
              _kv('连续跌停', '${p.days} 天', color: AppColors.down),
          ],
        ),
        const SizedBox(height: 10),
        Text(p.note,
            style: const TextStyle(fontSize: 11, color: AppColors.muted)),
      ],
    );
  }

  // ---------------- 次日涨停概率（重点） ----------------
  Widget _oddsCard(StockDetail d) {
    final o = d.odds;
    if (o == null || !o.available) {
      return SectionCard(
        title: '次日涨停概率',
        subtitle: d.date,
        children: [NoticeBanner(text: o?.note ?? d.note, color: AppColors.muted)],
      );
    }
    final prob = o.probPct ?? 0;
    final color = prob >= 50
        ? AppColors.up
        : (prob >= 25 ? AppColors.warn : AppColors.info);
    final lift = o.baseRatePct == null || o.baseRatePct == 0
        ? 0.0
        : prob / o.baseRatePct!;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            color.withValues(alpha: 0.12),
            AppColors.surface,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.local_fire_department, color: color, size: 20),
              const SizedBox(width: 8),
              const Text('下一交易日涨停概率',
                  style: TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.ink)),
              const Spacer(),
              StatusChip(label: '${d.date} 收盘后测算', color: AppColors.muted),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('${prob.toStringAsFixed(1)}',
                  style: AppTheme.number.copyWith(
                      fontSize: 58, fontWeight: FontWeight.w800, color: color, height: 1)),
              const SizedBox(width: 4),
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text('%',
                    style: AppTheme.number.copyWith(
                        fontSize: 24, fontWeight: FontWeight.w700, color: color)),
              ),
              const SizedBox(width: 20),
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('全市场基准 ${o.baseRatePct?.toStringAsFixed(1) ?? '—'}%',
                        style: const TextStyle(fontSize: 12, color: AppColors.inkSoft)),
                    const SizedBox(height: 4),
                    Text('约为基准 ${lift.toStringAsFixed(1)} 倍',
                        style: TextStyle(
                            fontSize: 12,
                            color: lift >= 1 ? AppColors.up : AppColors.muted)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // 概率刻度条：区间 + 当前概率
          _probBar(prob, o),
          const SizedBox(height: 12),
          Wrap(
            spacing: 18,
            runSpacing: 8,
            children: [
              _kv('统计口径', o.level),
              _kv('样本数', '${o.sampleCount} 例'),
              _kv('原始命中率', '${o.rawRatePct?.toStringAsFixed(1) ?? '—'}%'),
              _kv('95% 区间',
                  '${o.ciLowPct?.toStringAsFixed(0) ?? '—'}%–${o.ciHighPct?.toStringAsFixed(0) ?? '—'}%'),
            ],
          ),
          if (o.sampleWarning) ...[
            const SizedBox(height: 10),
            const NoticeBanner(
                text: '样本偏少（少于 60 例），概率已向全市场基准收缩，仅供参考。',
                color: AppColors.warn),
          ],
          const SizedBox(height: 10),
          Text('历史经验频率，非预测，不构成投资建议。',
              style: const TextStyle(fontSize: 11, color: AppColors.muted)),
        ],
      ),
    );
  }

  Widget _probBar(double prob, NextLimitOdds o) {
    final lo = o.ciLowPct ?? 0;
    final hi = o.ciHighPct ?? 0;
    return Column(
      children: [
        SizedBox(
          height: 12,
          child: Stack(
            children: [
              Container(
                decoration: BoxDecoration(
                  color: AppColors.surfaceAlt,
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
              Positioned(
                left: lo.clamp(0, 100),
                right: (100 - hi).clamp(0, 100),
                child: Container(
                  decoration: BoxDecoration(
                    color: AppColors.lineStrong,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
              ),
              Positioned(
                left: (prob - 1.5).clamp(0, 98.5),
                child: Container(
                  width: 3,
                  height: 12,
                  color: prob >= 50 ? AppColors.up : AppColors.warn,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: const [
            Text('0%', style: TextStyle(fontSize: 10, color: AppColors.muted)),
            Text('100%', style: TextStyle(fontSize: 10, color: AppColors.muted)),
          ],
        ),
      ],
    );
  }

  // ---------------- 资金/技术/情绪 三维研判 ----------------
  Widget _factorsCard(StockDetail d) {
    final f = d.factors;
    if (f == null || !f.available) {
      return SectionCard(
        title: '三维研判 · 资金 / 技术 / 情绪',
        subtitle: d.date,
        children: [NoticeBanner(text: f?.note ?? d.note, color: AppColors.muted)],
      );
    }
    return _FactorsCard(f: f);
  }

  // ---------------- 分层因子 ----------------
  Widget _factorCard(StockDetail d) {
    final o = d.odds;
    final factors = o?.factors ?? [];
    return SectionCard(
      title: '概率依据：同特征历史表现',
      subtitle: o == null
          ? ''
          : '从 ${o.totalSamples} 个历史封板样本中，按目标股当日特征分层统计次日封板率',
      children: [
        if (factors.isEmpty)
          const EmptyHint(text: '暂无分层样本')
        else
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: factors.map((f) => SizedBox(
                  width: 180,
                  child: StatTile(
                    label: '${f.name} · ${f.value}',
                    value: '${f.ratePct.toStringAsFixed(1)}%',
                    color: f.ratePct >= 40
                        ? AppColors.up
                        : (f.ratePct >= 20 ? AppColors.warn : AppColors.muted),
                    hint: '${f.samples} 例历史样本',
                  ),
                )).toList(),
          ),
        if (o != null && o.note.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text(o.note,
              style: const TextStyle(fontSize: 11, color: AppColors.muted, height: 1.5)),
        ],
      ],
    );
  }

  // ---------------- 区间统计 ----------------
  Widget _statsCard(StockDetail d) {
    double? num(String k) => d.stats[k] == null ? null : asDouble(d.stats[k]);
    String pct(String k) {
      final v = num(k);
      return v == null ? '—' : signedPct(v);
    }
    String n(String k) => num(k)?.toStringAsFixed(2) ?? '—';
    return SectionCard(
      title: '近期强度',
      subtitle: '${d.date} 收盘 · 基于真实日线，涨幅按复权累计',
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            SizedBox(width: 150, child: StatTile(label: '5日涨幅', value: pct('pct_5d'), color: AppColors.up)),
            SizedBox(width: 150, child: StatTile(label: '10日涨幅', value: pct('pct_10d'), color: AppColors.up)),
            SizedBox(width: 150, child: StatTile(label: '20日涨幅', value: pct('pct_20d'), color: AppColors.up)),
            SizedBox(width: 150, child: StatTile(label: '20日涨停', value: '${d.stats['limitup_20d'] ?? 0} 次', color: AppColors.warn)),
            SizedBox(width: 150, child: StatTile(label: '20日炸板', value: '${d.stats['broken_20d'] ?? 0} 次', color: AppColors.muted)),
            SizedBox(width: 150, child: StatTile(label: '最高连板', value: '${d.stats['max_boards_20d'] ?? 0} 板', color: AppColors.warn)),
            SizedBox(width: 150, child: StatTile(label: '均量比', value: n('avg_vol_ratio_20d'))),
            SizedBox(width: 150, child: StatTile(label: '距MA20', value: pct('vs_ma20_pct'), color: AppColors.info)),
          ],
        ),
      ],
    );
  }

  // ---------------- 近期日线 ----------------
  Widget _barsCard(StockDetail d) {
    final bars = d.bars.reversed.toList(); // 新→旧，交易终端习惯
    return SectionCard(
      title: '近期日线',
      subtitle: '红涨绿跌 · 最近 ${bars.length} 个交易日 · 非实时行情',
      children: [
        if (bars.isEmpty)
          const EmptyHint(text: '暂无日线')
        else
          FitDataTable(
            minTableWidth: 760,
            child: DataTable(
              columnSpacing: 16,
              headingTextStyle: const TextStyle(
                  fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.muted),
              dataRowMinHeight: 34,
              dataRowMaxHeight: 36,
              columns: const [
                DataColumn(label: Text('日期')),
                DataColumn(label: Text('开盘')),
                DataColumn(label: Text('最高')),
                DataColumn(label: Text('最低')),
                DataColumn(label: Text('收盘')),
                DataColumn(label: Text('涨幅')),
                DataColumn(label: Text('成交额')),
                DataColumn(label: Text('量比')),
                DataColumn(label: Text('连板')),
                DataColumn(label: Text('状态')),
              ],
              rows: bars.map((b) {
                final pct = b.pctChg;
                final up = (pct ?? 0) >= 0;
                return DataRow(cells: [
                  DataCell(Text(b.day, style: AppTheme.number.copyWith(fontSize: 11))),
                  DataCell(Text(b.open?.toStringAsFixed(2) ?? '—', style: AppTheme.number)),
                  DataCell(Text(b.high?.toStringAsFixed(2) ?? '—', style: AppTheme.number)),
                  DataCell(Text(b.low?.toStringAsFixed(2) ?? '—', style: AppTheme.number)),
                  DataCell(Text(b.close?.toStringAsFixed(2) ?? '—', style: AppTheme.number)),
                  DataCell(Text(pct == null ? '—' : signedPct(pct),
                      style: AppTheme.number.copyWith(
                          fontWeight: FontWeight.w600,
                          color: up ? AppColors.up : AppColors.down))),
                  DataCell(Text(amountLabel(b.amountWan), style: AppTheme.number)),
                  DataCell(Text(b.volRatio?.toStringAsFixed(2) ?? '—', style: AppTheme.number)),
                  DataCell(Text('${b.boards} 板', style: AppTheme.number)),
                  DataCell(Text(b.state.isEmpty ? '—' : b.state,
                      style: TextStyle(
                          fontSize: 11,
                          color: b.state == '涨停封板' ? AppColors.up : AppColors.muted))),
                ]);
              }).toList(),
            ),
          ),
      ],
    );
  }
}

/// 三维研判卡片：综合分 + 资金/技术/情绪三条评分条，可点开展开分项依据。
class _FactorsCard extends StatefulWidget {
  const _FactorsCard({required this.f});

  final StockFactors f;

  @override
  State<_FactorsCard> createState() => _FactorsCardState();
}

class _FactorsCardState extends State<_FactorsCard> {
  final Set<String> _expanded = {};

  Color _scoreColor(double? s) {
    if (s == null) return AppColors.muted;
    if (s >= 70) return AppColors.up;
    if (s >= 50) return AppColors.warn;
    return AppColors.down;
  }

  IconData _dimIcon(String name) {
    if (name.contains('资金')) return Icons.account_balance_wallet_outlined;
    if (name.contains('技术')) return Icons.show_chart;
    return Icons.people_outline;
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.f;
    final overall = f.overall;
    final oc = _scoreColor(overall);
    return SectionCard(
      title: '三维研判 · 资金 / 技术 / 情绪',
      subtitle: '${f.overallLevel} · 0-100 相对刻度，50 为中性，仅作参考',
      action: overall == null
          ? null
          : Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: oc.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: oc.withValues(alpha: 0.35)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  const Text('综合',
                      style: TextStyle(fontSize: 11, color: AppColors.muted)),
                  const SizedBox(width: 6),
                  Text(overall.toStringAsFixed(1),
                      style: AppTheme.number.copyWith(
                          fontSize: 22, fontWeight: FontWeight.w800, color: oc)),
                ],
              ),
            ),
      children: [
        ...f.dimensions.map((d) => _dimRow(d)),
        const SizedBox(height: 10),
        Text(f.note,
            style: const TextStyle(fontSize: 11, color: AppColors.muted, height: 1.5)),
      ],
    );
  }

  Widget _dimRow(FactorDimension d) {
    final s = d.score;
    final c = _scoreColor(s);
    final expanded = _expanded.contains(d.name);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() {
              if (expanded) {
                _expanded.remove(d.name);
              } else {
                _expanded.add(d.name);
              }
            }),
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Icon(_dimIcon(d.name), size: 16, color: c),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 56,
                    child: Text(d.name,
                        style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppColors.ink)),
                  ),
                  Expanded(child: _bar(s, c)),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 44,
                    child: Text(s == null ? '—' : s.toStringAsFixed(1),
                        textAlign: TextAlign.right,
                        style: AppTheme.number.copyWith(
                            fontSize: 17, fontWeight: FontWeight.w800, color: c)),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 68,
                    child: Text(d.level,
                        textAlign: TextAlign.right,
                        style: TextStyle(fontSize: 11, color: c)),
                  ),
                  const SizedBox(width: 2),
                  Icon(expanded ? Icons.expand_less : Icons.expand_more,
                      size: 18, color: AppColors.muted),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surfaceAlt,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ...d.items.map((it) => Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              flex: 3,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('${it.name}  ${it.value}',
                                      style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.inkSoft)),
                                  const SizedBox(height: 2),
                                  Text(it.desc,
                                      style: const TextStyle(
                                          fontSize: 10, color: AppColors.muted)),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            SizedBox(
                              width: 38,
                              child: Text(
                                  it.score == null
                                      ? '—'
                                      : it.score!.toStringAsFixed(0),
                                  textAlign: TextAlign.right,
                                  style: AppTheme.number.copyWith(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: _scoreColor(it.score))),
                            ),
                          ],
                        ),
                      )),
                  if (d.note.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(d.note,
                        style: const TextStyle(
                            fontSize: 10, color: AppColors.muted, height: 1.5)),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _bar(double? s, Color c) {
    final v = (s ?? 0).clamp(0.0, 100.0);
    return SizedBox(
      height: 8,
      child: Stack(
        children: [
          Container(
            decoration: BoxDecoration(
              color: AppColors.surfaceAlt,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          if (s != null)
            FractionallySizedBox(
              widthFactor: v / 100.0,
              child: Container(
                decoration: BoxDecoration(
                  color: c,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
          // 50 中性刻度线
          const Positioned(
            left: 49.5,
            top: 0,
            bottom: 0,
            child: SizedBox(width: 1, child: ColoredBox(color: AppColors.lineStrong)),
          ),
        ],
      ),
    );
  }
}

/// 大模型研判卡：把本页的结构化统计交给用户自配的 OpenAI 兼容接口分析。
/// 模型配置在设置页填写，密钥只存本机；模型输出仅作研究参考。
/// 大盘情绪背景卡：从宏观角度展示指数与量能、资金流向、情绪结构、消息与政策。
/// 单项不可用只显示降级说明，不编造数值；可一键让大模型做宏观解读。
class _MacroCard extends StatefulWidget {
  const _MacroCard({
    required this.day,
    required this.repository,
    required this.code,
    required this.baseUrl,
  });

  final String? day;
  final MarketRepository? repository;
  final String code;
  final String baseUrl;

  @override
  State<_MacroCard> createState() => _MacroCardState();
}

class _MacroCardState extends State<_MacroCard> {
  MacroSnapshot? _snap;
  String? _error;
  bool _loading = true;
  bool _interpreting = false;
  AiReview? _review;
  String? _reviewError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (widget.repository == null) return;
    setState(() => _loading = true);
    try {
      final s = await widget.repository!.macroSnapshot(day: widget.day);
      if (!mounted) return;
      setState(() {
        _snap = s;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _interpret() async {
    if (widget.repository == null) return;
    setState(() {
      _interpreting = true;
      _reviewError = null;
    });
    try {
      final r = await widget.repository!.aiReview(widget.code, day: widget.day, focus: 'macro');
      if (!mounted) return;
      setState(() {
        _review = r.available ? r : null;
        _reviewError = r.available ? null : (r.note.isEmpty ? '未获得分析结果' : r.note);
        _interpreting = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _reviewError = e.toString();
        _interpreting = false;
      });
    }
  }

  Color _pctColor(double? v) {
    if (v == null) return AppColors.muted;
    if (v > 0) return AppColors.up;
    if (v < 0) return AppColors.down;
    return AppColors.muted;
  }

  String _pct(double? v) => v == null ? '—' : signedPct(v);

  String _bp(double? v) {
    if (v == null) return '—';
    final sign = v > 0 ? '+' : '';
    return '$sign${v.toStringAsFixed(1)}bp';
  }

  Widget _overseas(MacroSnapshot s) {
    final o = s.overseas;
    final t = o.treasury;
    final fed = s.fedNews;
    if (!o.available && o.indices.isEmpty && fed.items.isEmpty) {
      return Text(o.note.isEmpty ? '海外数据暂不可用' : o.note,
          style: const TextStyle(fontSize: 11, color: AppColors.muted));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (o.indices.isNotEmpty)
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: o.indices
                .map((i) => Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceAlt,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(i.name,
                              style: const TextStyle(fontSize: 10, color: AppColors.muted)),
                          const SizedBox(height: 2),
                          Text(_pct(i.pct),
                              style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: _pctColor(i.pct))),
                        ],
                      ),
                    ))
                .toList(),
          ),
        if (t.available && t.yields.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            t.yields
                .map((y) => '${y.term.replaceFirst('美债', '')} '
                    '${y.yieldPct == null ? '—' : '${y.yieldPct!.toStringAsFixed(2)}%'}'
                    ' ${_bp(y.changeBp)}')
                .join(' · '),
            style: const TextStyle(fontSize: 11, color: AppColors.inkSoft),
          ),
          const SizedBox(height: 2),
          Text(
            '10Y-2Y 利差 ${t.spread10y2y == null ? '—' : '${t.spread10y2y!.toStringAsFixed(2)}%'}'
            ' · 中美10年利差 ${t.cnUs10ySpread == null ? '—' : '${t.cnUs10ySpread!.toStringAsFixed(2)}%'}',
            style: const TextStyle(fontSize: 10, color: AppColors.muted),
          ),
        ] else if (t.note.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(t.note, style: const TextStyle(fontSize: 10, color: AppColors.muted)),
        ],
        if (fed.event != null) ...[
          const SizedBox(height: 6),
          Text(
            '美联储动向（按标题识别）：${fed.event!.stance} · ${fed.event!.title}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 10, color: AppColors.warn),
          ),
        ],
        if (fed.items.isNotEmpty) ...[
          const SizedBox(height: 4),
          ...fed.items.take(3).map((n) => Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text('· ${n.title}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 10, color: AppColors.inkSoft)),
              )),
        ] else if (fed.note.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(fed.note, style: const TextStyle(fontSize: 10, color: AppColors.muted)),
        ],
      ],
    );
  }

  Widget _section(String title, Widget child) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700,
                    color: AppColors.inkSoft)),
            const SizedBox(height: 6),
            child,
          ],
        ),
      );

  Widget _indices(MacroSnapshot s) {
    if (!s.indices.available || s.indices.items.isEmpty) {
      return Text(s.indices.note.isEmpty ? '指数数据暂不可用' : s.indices.note,
          style: const TextStyle(fontSize: 11, color: AppColors.muted));
    }
    return Wrap(
      spacing: 10,
      runSpacing: 8,
      children: [
        ...s.indices.items.map((i) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.surfaceAlt,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(i.name, style: const TextStyle(fontSize: 10, color: AppColors.muted)),
                  const SizedBox(height: 2),
                  Text(_pct(i.pct),
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700,
                          color: _pctColor(i.pct))),
                ],
              ),
            )),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: AppColors.surfaceAlt,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('两市成交', style: TextStyle(fontSize: 10, color: AppColors.muted)),
              const SizedBox(height: 2),
              Text(s.indices.volume.totalYi == null
                      ? '—'
                      : '${s.indices.volume.totalYi!.toStringAsFixed(0)}亿',
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700,
                      color: AppColors.ink)),
              Text('量能 ${_pct(s.indices.volume.changePct)}',
                  style: TextStyle(fontSize: 10, color: _pctColor(s.indices.volume.changePct))),
            ],
          ),
        ),
      ],
    );
  }

  Widget _funds(MacroSnapshot s) {
    final main = s.funds.mainFlow;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (main != null)
          Text('主力净流入 ${main.netYi == null ? '—' : '${main.netYi!.toStringAsFixed(1)}亿'}'
              ' · 净占比 ${_pct(main.netPct)}',
              style: TextStyle(fontSize: 11, color: _pctColor(main.netYi))),
        if (main == null)
          Text('主力资金流暂不可用', style: const TextStyle(fontSize: 11, color: AppColors.muted)),
        const SizedBox(height: 3),
        Text('北向资金：${s.funds.northbound.available ? '可用' : '未披露'}'
            ' · 融资余额：${s.funds.margin.available ? '可用' : '未披露'}',
            style: const TextStyle(fontSize: 10, color: AppColors.muted)),
      ],
    );
  }

  Widget _emotion(MacroSnapshot s) {
    if (!s.emotion.available) {
      return Text(s.emotion.note.isEmpty ? '情绪结构暂不可用' : s.emotion.note,
          style: const TextStyle(fontSize: 11, color: AppColors.muted));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('涨停 ${s.emotion.limitUp} · 跌停 ${s.emotion.limitDown} · '
            '封板 ${s.emotion.sealedUp} · 炸板 ${s.emotion.broken} · '
            '最高 ${s.emotion.maxBoard}板',
            style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
        const SizedBox(height: 3),
        Text('炸板率 ${s.emotion.brokenRate?.toStringAsFixed(1) ?? '—'}% · '
            '宽度 ${s.emotion.breadthPct?.toStringAsFixed(1) ?? '—'}% · '
            '昨涨停溢价 ${_pct(s.emotion.premiumPct)} · '
            '择时 ${s.emotion.regime.isEmpty ? '—' : s.emotion.regime}',
            style: const TextStyle(fontSize: 10, color: AppColors.muted)),
        if (s.emotion.regimeNote.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(s.emotion.regimeNote,
              style: const TextStyle(fontSize: 10, color: AppColors.warn)),
        ],
      ],
    );
  }

  Widget _news(MacroSnapshot s) {
    if (!s.news.available || s.news.items.isEmpty) {
      return Text(s.news.note.isEmpty ? '目标日及之前暂无宏观快讯' : s.news.note,
          style: const TextStyle(fontSize: 11, color: AppColors.muted));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: s.news.items.take(5).map((n) => Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Text('· ${n.title}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 10, color: AppColors.inkSoft)),
          )).toList(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = _snap;
    final needsConfig = _reviewError != null && _reviewError!.contains('配置大模型');
    return SectionCard(
      title: '大盘情绪背景',
      subtitle: '${widget.day ?? '最近交易日'} · 宏观视角 · 公开资讯仅作参考',
      action: OutlinedButton.icon(
        icon: Icon(_interpreting ? Icons.hourglass_top : Icons.travel_explore, size: 14),
        label: Text(_interpreting ? '解读中…' : '宏观解读'),
        onPressed: (_interpreting || _loading || s == null) ? null : _interpret,
      ),
      children: [
        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          )
        else if (_error != null)
          NoticeBanner(text: _error!, color: AppColors.muted)
        else if (s != null) ...[
          _section('指数与量能', _indices(s)),
          _section('资金流向', _funds(s)),
          _section('海外与美联储', _overseas(s)),
          _section('情绪结构', _emotion(s)),
          _section('消息与政策', _news(s)),
          const SizedBox(height: 4),
          Text(s.note, style: const TextStyle(fontSize: 9, color: AppColors.muted)),
          if (_reviewError != null) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: NoticeBanner(text: _reviewError!, color: AppColors.warn)),
                if (needsConfig)
                  OutlinedButton(
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => SettingsPage(baseUrl: widget.baseUrl),
                    )),
                    child: const Text('去设置'),
                  ),
              ],
            ),
          ],
          if (_review != null) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surfaceAlt,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.line),
              ),
              child: SelectableText(_review!.content,
                  style: const TextStyle(fontSize: 12, height: 1.6, color: AppColors.ink)),
            ),
          ],
        ],
      ],
    );
  }
}

class _AiReviewCard extends StatefulWidget {
  const _AiReviewCard({
    required this.code,
    required this.day,
    required this.repository,
    required this.baseUrl,
  });

  final String code;
  final String? day;
  final MarketRepository? repository;
  final String baseUrl;

  @override
  State<_AiReviewCard> createState() => _AiReviewCardState();
}

class _AiReviewCardState extends State<_AiReviewCard> {
  AiReview? _review;
  String? _error;
  bool _busy = false;

  Future<void> _generate() async {
    if (widget.repository == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await widget.repository!.aiReview(widget.code, day: widget.day);
      if (!mounted) return;
      setState(() {
        _review = r.available ? r : null;
        _error = r.available ? null : (r.note.isEmpty ? '未获得分析结果' : r.note);
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _busy = false;
      });
    }
  }

  void _openSettings() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => SettingsPage(baseUrl: widget.baseUrl),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final review = _review;
    final needsConfig = _error != null && _error!.contains('配置大模型');
    return SectionCard(
      title: 'AI 研判',
      subtitle: '${widget.day ?? '最近交易日'} · 结构化数据（含三维组合）交由自配模型分析，仅供参考',
      action: OutlinedButton.icon(
        icon: Icon(_busy ? Icons.hourglass_top : Icons.auto_awesome, size: 14),
        label: Text(_busy ? '分析中…' : (review == null ? '生成研判' : '重新生成')),
        onPressed: _busy ? null : _generate,
      ),
      children: [
        if (needsConfig)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                Expanded(child: NoticeBanner(text: _error!, color: AppColors.warn)),
                const SizedBox(width: 10),
                OutlinedButton(onPressed: _openSettings, child: const Text('去设置')),
              ],
            ),
          )
        else if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: NoticeBanner(text: _error!, color: AppColors.muted),
          ),
        if (_busy)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          )
        else if (review != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surfaceAlt,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.line),
            ),
            child: SelectableText(
              review.content,
              style: const TextStyle(fontSize: 12, height: 1.6, color: AppColors.ink),
            ),
          ),
        if (review != null) ...[
          const SizedBox(height: 8),
          Text('模型 ${review.model} · ${review.note}',
              style: const TextStyle(fontSize: 10, color: AppColors.muted)),
        ],
        if (review == null && !_busy && !needsConfig)
          Text('未配置模型时，请到左下角设置中填写 OpenAI 兼容的 API 地址与模型名。',
              style: const TextStyle(fontSize: 11, color: AppColors.muted)),
      ],
    );
  }
}

/// 次日涨幅分布卡：可多选资金/技术/情绪维度组合，按同档样本重算；
/// 上涨/下跌左右分区，各含阶段档位概率。
class _DistributionCard extends StatefulWidget {
  const _DistributionCard({
    required this.code,
    required this.day,
    required this.baseUrl,
    required this.repository,
  });

  final String code;
  final String day;
  final String baseUrl;
  final MarketRepository? repository;

  @override
  State<_DistributionCard> createState() => _DistributionCardState();
}

class _DistributionCardState extends State<_DistributionCard> {
  static const _dims = [
    ('fund', '资金面'),
    ('tech', '技术面'),
    ('emotion', '情绪面'),
  ];

  late final MarketRepository _repo;
  final Set<String> _selected = {};
  String _scope = 'stock';
  ReturnDistribution? _data;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _repo = widget.repository ??
        MarketRepository(ApiClient(baseUrl: widget.baseUrl));
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await _repo.returnDistribution(
        widget.code,
        widget.day,
        dimensions: _selected.toList(),
        scope: _scope,
      );
      if (!mounted) return;
      setState(() {
        _data = r;
        _error = r.available ? null : (r.note.isEmpty ? '暂无分布数据' : r.note);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  void _toggle(String dim) {
    if (_loading) return;
    setState(() {
      if (dim == 'all') {
        _selected.clear();
      } else if (_selected.contains(dim)) {
        _selected.remove(dim);
      } else {
        _selected.add(dim);
      }
    });
    _load();
  }

  void _setScope(String scope) {
    if (_loading || _scope == scope) return;
    setState(() => _scope = scope);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final baseLabel =
        data?.scopeLabel.isNotEmpty == true ? data!.scopeLabel : (data?.contextLabel ?? '');
    return SectionCard(
      title: '次日涨幅分布',
      subtitle: '${widget.day} 收盘后 · 可多选维度组合 · 历史经验频率非预测',
      action: data != null && data.available
          ? StatusChip(
              label: '同档 ${data.samples} 例',
              color: data.shrunk ? AppColors.warn : AppColors.info,
            )
          : null,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilterChip(
              label: const Text('个股历史'),
              selected: _scope == 'stock',
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onSelected: _loading ? null : (_) => _setScope('stock'),
              labelStyle: TextStyle(
                fontSize: 12,
                fontWeight: _scope == 'stock' ? FontWeight.w700 : FontWeight.w500,
                color: _scope == 'stock' ? AppColors.ink : AppColors.muted,
              ),
            ),
            FilterChip(
              label: Text((data?.contextLabel ?? '').isNotEmpty
                  ? '${data!.contextLabel}基准'
                  : '市场基准'),
              selected: _scope == 'market',
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onSelected: _loading ? null : (_) => _setScope('market'),
              labelStyle: TextStyle(
                fontSize: 12,
                fontWeight: _scope == 'market' ? FontWeight.w700 : FontWeight.w500,
                color: _scope == 'market' ? AppColors.ink : AppColors.muted,
              ),
            ),
            ..._dims.map((d) {
              final selected = _selected.contains(d.$1);
              return FilterChip(
                label: Text(d.$2),
                selected: selected,
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onSelected: _loading ? null : (_) => _toggle(d.$1),
                labelStyle: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? AppColors.ink : AppColors.muted,
                ),
              );
            }),
            if (_selected.isNotEmpty)
              TextButton(
                onPressed: _loading ? null : () => _toggle('all'),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('清除维度',
                    style: TextStyle(fontSize: 11, color: AppColors.muted)),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          )
        else if (_error != null)
          NoticeBanner(text: _error!, color: AppColors.muted)
        else if (data != null) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.surfaceAlt,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Icon(Icons.filter_alt_outlined, size: 14, color: AppColors.muted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${data.dimensionLabel} · ${data.featureLabel}（${data.featureValue}）'
                    ' · 个股历史 ${data.stockSamples} 例 · 基准样本 ${data.totalSamples} 例',
                    style: const TextStyle(fontSize: 11, color: AppColors.inkSoft),
                  ),
                ),
              ],
            ),
          ),
          if (data.relaxed > 0 || data.shrunk) ...[
            const SizedBox(height: 8),
            NoticeBanner(
              text: data.shrunk
                  ? '该组合同档样本不足${data.scopeLabel == '个股历史' ? ' 3 ' : ' 60 '}例，已回退'
                      '${data.scopeLabel.isNotEmpty ? data.scopeLabel : data.contextLabel}。'
                  : '组合样本不足，已放宽 ${data.relaxed} 个维度约束。',
              color: AppColors.warn,
            ),
          ],
          const SizedBox(height: 14),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _sideCard(
                    title: '上涨',
                    prob: data.up?.probPct ?? 0,
                    base: data.up?.basePct ?? 0,
                    buckets: data.up?.buckets ?? [],
                    isUp: true,
                    baseLabel: baseLabel,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _sideCard(
                    title: '下跌',
                    prob: data.down?.probPct ?? 0,
                    base: data.down?.basePct ?? 0,
                    buckets: data.down?.buckets ?? [],
                    isUp: false,
                    baseLabel: baseLabel,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text(data.note,
              style: const TextStyle(
                  fontSize: 11, color: AppColors.muted, height: 1.5)),
        ],
      ],
    );
  }

  Widget _sideCard({
    required String title,
    required double prob,
    required double base,
    required List<ReturnBucket> buckets,
    required bool isUp,
    required String baseLabel,
  }) {
    final color = isUp ? AppColors.up : AppColors.down;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(title,
                  style: TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w700, color: color)),
              const Spacer(),
              Text('${prob.toStringAsFixed(1)}%',
                  style: AppTheme.number.copyWith(
                      fontSize: 22, fontWeight: FontWeight.w800, color: color)),
            ],
          ),
          const SizedBox(height: 2),
          Text('$baseLabel基准 ${base.toStringAsFixed(1)}%',
              style: const TextStyle(fontSize: 10, color: AppColors.muted)),
          const SizedBox(height: 12),
          ...buckets.map((b) => _bucketRow(b, isUp)),
        ],
      ),
    );
  }

  Widget _bucketRow(ReturnBucket b, bool isUp) {
    final strong = b.label == '封板' ||
        b.label == '9%+未封' ||
        b.label == '9%+跌停' ||
        b.label == '7-9%' ||
        b.label == '7~9%';
    final color = strong ? AppColors.warn : (isUp ? AppColors.up : AppColors.down);
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        children: [
          SizedBox(
            width: 46,
            child: Text(b.label,
                style: TextStyle(fontSize: 10, color: color)),
          ),
          Expanded(
            child: SizedBox(
              height: 12,
              child: Stack(
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  Positioned(
                    left: b.basePct.clamp(0, 100),
                    child: SizedBox(
                      width: 1,
                      height: 12,
                      child: ColoredBox(color: AppColors.lineStrong),
                    ),
                  ),
                  FractionallySizedBox(
                    widthFactor: (b.probPct / 100.0).clamp(0.0, 1.0),
                    child: Container(
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.75),
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: 38,
            child: Text('${b.probPct.toStringAsFixed(1)}%',
                textAlign: TextAlign.right,
                style: AppTheme.number.copyWith(
                    fontSize: 11, fontWeight: FontWeight.w700, color: color)),
          ),
        ],
      ),
    );
  }
}
