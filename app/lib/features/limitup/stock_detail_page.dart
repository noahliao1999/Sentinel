import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/app_theme.dart';
import '../../core/format.dart';
import '../../core/ui.dart';
import '../analysis/market_repository.dart';
import 'limit_pool_logic.dart';

/// 个股详情（从打板四池点击个股进入）。
/// 信息层级：① 次日涨停概率（重点）② 依据（分层因子 + 样本）③ 近期真实日线。
class StockDetailPage extends StatefulWidget {
  const StockDetailPage({
    super.key,
    required this.code,
    required this.day,
    required this.baseUrl,
    required this.name,
    this.repository,
  });

  final String code;
  final String day;
  final String baseUrl;
  final String name;
  final MarketRepository? repository;

  @override
  State<StockDetailPage> createState() => _StockDetailPageState();
}

class _StockDetailPageState extends State<StockDetailPage> {
  MarketRepository? _repo;
  StockDetail? _detail;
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
          tooltip: '返回打板池',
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
                      _oddsCard(d),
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
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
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
