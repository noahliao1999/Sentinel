import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../core/format.dart';
import '../analysis/market_repository.dart';

/// 大盘情绪区块的公共渲染：独立「大盘情绪」页与个股详情页的背景卡共用，
/// 保证两处读数、降级提示与文案完全一致。
Color macroPctColor(double? v) {
  if (v == null) return AppColors.muted;
  if (v > 0) return AppColors.up;
  if (v < 0) return AppColors.down;
  return AppColors.muted;
}

String macroPct(double? v) => v == null ? '—' : signedPct(v);

String macroBp(double? v) {
  if (v == null) return '—';
  final sign = v > 0 ? '+' : '';
  return '$sign${v.toStringAsFixed(1)}bp';
}

/// 温度分档配色：过热红（热）、活跃琥珀、偏冷蓝、冰点绿（冷）。
Color temperatureColor(String gradeKey) {
  switch (gradeKey) {
    case 'hot':
      return AppColors.up;
    case 'warm':
      return AppColors.warn;
    case 'cool':
      return AppColors.info;
    case 'ice':
      return AppColors.down;
    default:
      return AppColors.muted;
  }
}

Color temperatureScoreColor(double? score) {
  if (score == null) return AppColors.muted;
  if (score >= 85) return AppColors.up;
  if (score >= 60) return AppColors.warn;
  if (score >= 30) return AppColors.info;
  return AppColors.down;
}

/// 宏观区块小标题 + 内容。
Widget macroSection(String title, Widget child) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.inkSoft)),
          const SizedBox(height: 6),
          child,
        ],
      ),
    );

class _MetricChip extends StatelessWidget {
  const _MetricChip({required this.label, required this.value, this.color, this.foot});
  final String label;
  final String value;
  final Color? color;
  final String? foot;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 10, color: AppColors.muted)),
          const SizedBox(height: 2),
          Text(value,
              style: TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w700, color: color ?? AppColors.ink)),
          if (foot != null)
            Text(foot!, style: TextStyle(fontSize: 10, color: color ?? AppColors.muted)),
        ],
      ),
    );
  }
}

/// 指数与量能：三大指数涨跌幅 + 两市成交额/量能环比。
class MacroIndicesBlock extends StatelessWidget {
  const MacroIndicesBlock({super.key, required this.snap});
  final MacroSnapshot snap;

  @override
  Widget build(BuildContext context) {
    final s = snap.indices;
    if (!s.available || s.items.isEmpty) {
      return Text(s.note.isEmpty ? '指数数据暂不可用' : s.note,
          style: const TextStyle(fontSize: 11, color: AppColors.muted));
    }
    return Wrap(
      spacing: 10,
      runSpacing: 8,
      children: [
        ...s.items.map((i) => _MetricChip(
              label: i.name,
              value: macroPct(i.pct),
              color: macroPctColor(i.pct),
            )),
        _MetricChip(
          label: '两市成交',
          value: s.volume.totalYi == null
              ? '—'
              : '${s.volume.totalYi!.toStringAsFixed(0)}亿',
          foot: '量能 ${macroPct(s.volume.changePct)}',
          color: AppColors.ink,
        ),
      ],
    );
  }
}

/// 资金流向：主力净流入/净占比；北向与融资余额未披露时明确标注。
class MacroFundsBlock extends StatelessWidget {
  const MacroFundsBlock({super.key, required this.snap});
  final MacroSnapshot snap;

  @override
  Widget build(BuildContext context) {
    final main = snap.funds.mainFlow;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (main != null)
          Text(
              '主力净流入 ${main.netYi == null ? '—' : '${main.netYi!.toStringAsFixed(1)}亿'}'
              ' · 净占比 ${macroPct(main.netPct)}',
              style: TextStyle(fontSize: 11, color: macroPctColor(main.netYi)))
        else
          const Text('主力资金流暂不可用',
              style: TextStyle(fontSize: 11, color: AppColors.muted)),
        const SizedBox(height: 3),
        Text(
            '北向资金：${snap.funds.northbound.available ? '可用' : '未披露'}'
            ' · 融资余额：${snap.funds.margin.available ? '可用' : '未披露'}',
            style: const TextStyle(fontSize: 10, color: AppColors.muted)),
      ],
    );
  }
}

/// 海外与美联储：美元指数/恒生/美股三大 + 美债收益率与利差 + 美联储要闻。
class MacroOverseasBlock extends StatelessWidget {
  const MacroOverseasBlock({super.key, required this.snap, this.maxNews = 3});
  final MacroSnapshot snap;
  final int maxNews;

  @override
  Widget build(BuildContext context) {
    final o = snap.overseas;
    final t = o.treasury;
    final fed = snap.fedNews;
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
                .map((i) => _MetricChip(
                      label: i.name,
                      value: macroPct(i.pct),
                      color: macroPctColor(i.pct),
                    ))
                .toList(),
          ),
        if (t.available && t.yields.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            t.yields
                .map((y) => '${y.term.replaceFirst('美债', '')} '
                    '${y.yieldPct == null ? '—' : '${y.yieldPct!.toStringAsFixed(2)}%'}'
                    ' ${macroBp(y.changeBp)}')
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
          ...fed.items.take(maxNews).map((n) => Padding(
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
}

/// 情绪结构：涨停/跌停/封板/炸板/连板高度/炸板率/宽度/溢价/择时。
class MacroEmotionBlock extends StatelessWidget {
  const MacroEmotionBlock({super.key, required this.snap});
  final MacroSnapshot snap;

  @override
  Widget build(BuildContext context) {
    final e = snap.emotion;
    if (!e.available) {
      return Text(e.note.isEmpty ? '情绪结构暂不可用' : e.note,
          style: const TextStyle(fontSize: 11, color: AppColors.muted));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('涨停 ${e.limitUp} · 跌停 ${e.limitDown} · '
            '封板 ${e.sealedUp} · 炸板 ${e.broken} · '
            '最高 ${e.maxBoard}板',
            style: const TextStyle(fontSize: 11, color: AppColors.inkSoft)),
        const SizedBox(height: 3),
        Text('炸板率 ${e.brokenRate?.toStringAsFixed(1) ?? '—'}% · '
            '宽度 ${e.breadthPct?.toStringAsFixed(1) ?? '—'}% · '
            '昨涨停溢价 ${macroPct(e.premiumPct)} · '
            '择时 ${e.regime.isEmpty ? '—' : e.regime}',
            style: const TextStyle(fontSize: 10, color: AppColors.muted)),
        if (e.regimeNote.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(e.regimeNote,
              style: const TextStyle(fontSize: 10, color: AppColors.warn)),
        ],
      ],
    );
  }
}

/// 消息与政策：目标日及之前的公开宏观快讯（标题，最多 maxItems 条）。
class MacroNewsBlock extends StatelessWidget {
  const MacroNewsBlock({super.key, required this.snap, this.maxItems = 5});
  final MacroSnapshot snap;
  final int maxItems;

  @override
  Widget build(BuildContext context) {
    final n = snap.news;
    if (!n.available || n.items.isEmpty) {
      return Text(n.note.isEmpty ? '目标日及之前暂无宏观快讯' : n.note,
          style: const TextStyle(fontSize: 11, color: AppColors.muted));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: n.items.take(maxItems).map((item) => Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Text('· ${item.title}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 10, color: AppColors.inkSoft)),
          )).toList(),
    );
  }
}

/// 市场温度摘要（个股详情背景卡内嵌用）：分数 + 分档 + 一句话结论 + 跳转入口。
class TemperatureSummary extends StatelessWidget {
  const TemperatureSummary({super.key, required this.temp, this.onOpen});
  final MarketTemperature temp;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    if (!temp.available || temp.score == null) {
      return Text(temp.note.isEmpty ? '市场温度暂不可用' : temp.note,
          style: const TextStyle(fontSize: 11, color: AppColors.muted));
    }
    final color = temperatureColor(temp.gradeKey);
    final score = temp.score!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(score.toStringAsFixed(1),
                style: AppTheme.number.copyWith(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    color: temperatureScoreColor(score),
                    height: 1.0)),
            const SizedBox(width: 4),
            const Padding(
              padding: EdgeInsets.only(bottom: 2),
              child: Text('分', style: TextStyle(fontSize: 10, color: AppColors.muted)),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: color.withValues(alpha: 0.5)),
              ),
              child: Text(temp.grade,
                  style: TextStyle(
                      fontSize: 11, fontWeight: FontWeight.w700, color: color)),
            ),
            if (temp.change != null) ...[
              const SizedBox(width: 7),
              Text('较前日 ${temp.change! >= 0 ? '+' : ''}${temp.change!.toStringAsFixed(1)}',
                  style: TextStyle(
                      fontSize: 10, color: macroPctColor(temp.change))),
            ],
            const Spacer(),
            if (onOpen != null)
              TextButton.icon(
                onPressed: onOpen,
                icon: const Icon(Icons.thermostat, size: 14),
                label: const Text('查看完整大盘情绪'),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  minimumSize: const Size(0, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(temp.summary,
            style: const TextStyle(fontSize: 10, color: AppColors.inkSoft, height: 1.5)),
      ],
    );
  }
}
