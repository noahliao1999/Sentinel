import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../core/format.dart';
import '../../core/ui.dart';
import '../analysis/market_repository.dart';

/// 预演计划共享组件：市场环境条 + 单只股票完整预案卡片。
/// 打板页「明日预演」与个股详情页复用，保证口径与文案一致。

Color playbookBiasColor(String bias) {
  switch (bias) {
    case 'focus':
      return AppColors.up;
    case 'watch':
      return AppColors.info;
    case 'avoid':
      return AppColors.muted;
  }
  return AppColors.muted;
}

Color _tempColor(String key) {
  switch (key) {
    case 'hot':
      return AppColors.up;
    case 'warm':
      return AppColors.warn;
    case 'cool':
      return AppColors.info;
    case 'ice':
      return AppColors.down;
  }
  return AppColors.muted;
}

String _pct(double v) => '${v >= 0 ? '+' : ''}${v.toStringAsFixed(1)}%';

String _wanText(double wan) {
  if (wan >= 10000) return '${(wan / 10000).toStringAsFixed(2)}亿';
  return '${wan.toStringAsFixed(0)}万';
}

/// 市场环境条：温度、封板率、昨日涨停今日溢价、梯队晋级、仓位建议。
class PlaybookMarketStrip extends StatelessWidget {
  const PlaybookMarketStrip({
    super.key,
    required this.market,
    required this.date,
    required this.nextLabel,
  });

  final PlaybookMarket market;
  final String date;
  final String nextLabel;

  @override
  Widget build(BuildContext context) {
    final m = market;
    final tc = _tempColor(m.tempGradeKey);
    final tempText = m.tempScore == null
        ? '—'
        : '${m.tempScore!.toStringAsFixed(1)} · ${m.tempGrade}';
    final change = m.tempChange;
    final prev = m.prevPremium;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 22,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _metric(
                '市场温度',
                tempText,
                sub: change == null
                    ? null
                    : '较前日 ${change >= 0 ? '+' : ''}${change.toStringAsFixed(1)}',
                color: tc,
              ),
              _metric(
                '今日封板率',
                m.sealRate == null
                    ? '—'
                    : '${m.sealRate!.toStringAsFixed(1)}%',
                sub: '涨停 ${m.limitUp} · 炸板 ${m.brokenUp}',
                color: AppColors.up,
              ),
              if (prev.available && prev.avgPct != null)
                _metric(
                  '昨日涨停今日',
                  signedPct(prev.avgPct!),
                  sub: '收红 ${prev.redRate?.toStringAsFixed(1) ?? '—'}% · '
                      '晋级 ${prev.promotionRate?.toStringAsFixed(1) ?? '—'}%',
                  color: prev.avgPct! >= 0 ? AppColors.up : AppColors.down,
                ),
              _positionChip(m.positionCap),
            ],
          ),
          if (m.ladder.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('今日梯队晋级',
                    style: TextStyle(fontSize: 11, color: AppColors.muted)),
                for (final l in m.ladder)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceAlt,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      '${l.label} ${l.promotionRate.toStringAsFixed(1)}% · ${l.total}只',
                      style: AppTheme.number.copyWith(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: l.promotionRate >= 30
                            ? AppColors.up
                            : l.promotionRate >= 15
                                ? AppColors.warn
                                : AppColors.muted,
                      ),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 1),
                child: Icon(Icons.shield_outlined,
                    size: 13, color: AppColors.muted),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  m.positionAdvice,
                  style: const TextStyle(
                      fontSize: 11, color: AppColors.inkSoft, height: 1.35),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                '$date 收盘后 → $nextLabel',
                style: const TextStyle(fontSize: 11, color: AppColors.muted),
              ),
            ],
          ),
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
                fontSize: 16,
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

  Widget _positionChip(String cap) {
    if (cap.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.brandSoft,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.5)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('建议仓位',
              style: TextStyle(fontSize: 11, color: AppColors.muted)),
          const SizedBox(width: 5),
          Text(cap,
              style: AppTheme.number.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primary)),
        ],
      ),
    );
  }
}

/// 单只涨停股的完整预演卡片：定位与结论、竞价观察、三档情景、关键价位、概率、风控。
class PlaybookPlanDetail extends StatelessWidget {
  const PlaybookPlanDetail({
    super.key,
    required this.plan,
    this.nextLabel = '下一交易日',
    this.showName = true,
    this.onTapName,
    this.onAddPosition,
    this.embedded = false,
  });

  final PlaybookPlan plan;
  final String nextLabel;
  final bool showName;
  final VoidCallback? onTapName;

  /// 按计划建仓回调：读取真实资金账户并按仓位上限/止损价预填弹窗。
  final VoidCallback? onAddPosition;

  /// 嵌入已有卡片（如个股详情页 SectionCard）时去掉外层边框与内边距。
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final p = plan;
    final body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _header(p),
          const SizedBox(height: 8),
          _summaryBox(p),
          if (onAddPosition != null) ...[
            const SizedBox(height: 8),
            _addPositionRow(p),
          ],
          const SizedBox(height: 12),
          _sectionTitle('竞价观察', '09:15–09:25（$nextLabel）'),
          const SizedBox(height: 6),
          _auctionChips(p),
          const SizedBox(height: 6),
          for (final w in p.auction.watch) _watchRow(w),
          const SizedBox(height: 10),
          _sectionTitle('情景预演', '先看竞价落在哪个区间，再按空仓 / 持仓分别执行'),
          const SizedBox(height: 6),
          _scenarios(p),
          const SizedBox(height: 12),
          _sectionTitle('关键价位', '按今日收盘价与涨跌幅档位计算'),
          const SizedBox(height: 6),
          _levels(p),
          const SizedBox(height: 12),
          _oddsRow(p),
          if (p.risks.isNotEmpty) ...[
            const SizedBox(height: 12),
            _sectionTitle('风控提示', null),
            const SizedBox(height: 4),
            for (final r in p.risks) _riskRow(r),
          ],
        ],
    );
    if (embedded) return body;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.line),
      ),
      child: body,
    );
  }

  Widget _header(PlaybookPlan p) {
    final biasColor = playbookBiasColor(p.bias);
    final boardsColor = p.boards >= 3
        ? AppColors.up
        : (p.boards == 2 ? AppColors.warn : AppColors.primary);
    final gradeColor = p.sealGrade == 'strong'
        ? AppColors.up
        : (p.sealGrade == 'weak' ? AppColors.down : AppColors.muted);
    final prob = p.odds.available ? p.odds.probPct : null;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (showName) ...[
          InkWell(
            onTap: onTapName,
            borderRadius: BorderRadius.circular(5),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(p.displayName,
                    style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink)),
                if (onTapName != null) ...[
                  const SizedBox(width: 2),
                  const Icon(Icons.chevron_right,
                      size: 15, color: AppColors.muted),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(p.tsCode.isEmpty ? p.code : p.tsCode,
              style: const TextStyle(fontSize: 11, color: AppColors.muted)),
          if (p.industry.isNotEmpty) ...[
            const SizedBox(width: 8),
            Text(p.industry,
                style: const TextStyle(fontSize: 11, color: AppColors.muted)),
          ],
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Wrap(
            spacing: 5,
            runSpacing: 5,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              StatusChip(label: '${p.biasLabel} · ${p.setupLabel}', color: biasColor),
              StatusChip(label: p.stat, color: boardsColor),
              if (p.sealGradeLabel.isNotEmpty)
                StatusChip(label: p.sealGradeLabel, color: gradeColor),
              if (prob != null)
                StatusChip(
                  label: '再封 ${prob.toStringAsFixed(1)}%',
                  color: prob >= 40
                      ? AppColors.up
                      : (prob >= 25 ? AppColors.warn : AppColors.info),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _addPositionRow(PlaybookPlan p) {
    final cheng = p.maxPositionPct / 10;
    final cap = p.maxPositionText.isNotEmpty
        ? p.maxPositionText
        : (p.maxPositionPct > 0
            ? '${cheng == cheng.roundToDouble() ? cheng.toStringAsFixed(0) : cheng.toStringAsFixed(1)}成'
            : '回避');
    return Row(
      children: [
        OutlinedButton.icon(
          onPressed: onAddPosition,
          icon: const Icon(Icons.add_task_rounded, size: 15),
          label: Text('按计划建仓（$cap）'),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.primary,
            side: BorderSide(color: AppColors.primary.withValues(alpha: 0.5)),
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            textStyle:
                const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
        const SizedBox(width: 8),
        const Expanded(
          child: Text(
            '读取资金管理真实账户，按仓位上限算股数并带入止损价',
            style: TextStyle(fontSize: 11, color: AppColors.muted),
          ),
        ),
      ],
    );
  }

  Widget _summaryBox(PlaybookPlan p) {
    final color = playbookBiasColor(p.bias);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        p.summary,
        style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: AppColors.ink,
            height: 1.35),
      ),
    );
  }

  Widget _sectionTitle(String title, String? sub) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Container(width: 3, height: 12, color: AppColors.primary),
        const SizedBox(width: 6),
        Text(title,
            style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: AppColors.ink)),
        if (sub != null) ...[
          const SizedBox(width: 8),
          Expanded(
            child: Text(sub,
                style:
                    const TextStyle(fontSize: 11, color: AppColors.muted)),
          ),
        ],
      ],
    );
  }

  Widget _auctionChips(PlaybookPlan p) {
    final a = p.auction;
    Widget pill(String text, Color color) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(5),
          ),
          child: Text(text,
              style: AppTheme.number.copyWith(
                  fontSize: 11.5, fontWeight: FontWeight.w600, color: color)),
        );
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        pill('强 ≥ ${_pct(a.strongOpenPct)}', AppColors.up),
        pill('平 ${_pct(a.neutralOpenPct)} ~ ${_pct(a.strongOpenPct)}',
            AppColors.warn),
        pill('弱 < ${_pct(a.neutralOpenPct)}', AppColors.down),
        if (a.refAmountWan != null)
          pill('竞价额参考 ≥ ${_wanText(a.refAmountWan!)}', AppColors.info),
      ],
    );
  }

  Widget _watchRow(PlaybookWatch w) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 60,
            child: Text(w.label,
                style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.inkSoft)),
          ),
          Expanded(
            child: Text(w.detail,
                style: const TextStyle(
                    fontSize: 12, color: AppColors.inkSoft, height: 1.4)),
          ),
        ],
      ),
    );
  }

  Widget _scenarios(PlaybookPlan p) {
    if (p.scenarios.isEmpty) return const SizedBox.shrink();
    return LayoutBuilder(builder: (context, c) {
      final wide = c.maxWidth >= 780;
      final cards = p.scenarios.map(_scenarioCard).toList();
      if (wide) {
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < cards.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: cards[i]),
            ],
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < cards.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            cards[i],
          ],
        ],
      );
    });
  }

  Widget _scenarioCard(PlaybookScenario s) {
    final color = s.key == 'strong'
        ? AppColors.up
        : (s.key == 'weak' ? AppColors.down : AppColors.warn);
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              StatusChip(label: s.label, color: color),
              const Spacer(),
              Text('仓位 ${s.position}',
                  style: AppTheme.number.copyWith(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppColors.inkSoft)),
            ],
          ),
          const SizedBox(height: 6),
          Text('触发：${s.condition}',
              style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppColors.ink,
                  height: 1.35)),
          const SizedBox(height: 4),
          Text('空仓：${s.entry}',
              style: const TextStyle(
                  fontSize: 11.5, color: AppColors.inkSoft, height: 1.4)),
          const SizedBox(height: 3),
          Text('持仓：${s.hold}',
              style: const TextStyle(
                  fontSize: 11.5, color: AppColors.inkSoft, height: 1.4)),
        ],
      ),
    );
  }

  Widget _levels(PlaybookPlan p) {
    final lv = p.levels;
    Widget kv(String label, String value, {Color? color}) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label,
                style:
                    const TextStyle(fontSize: 10.5, color: AppColors.muted)),
            const SizedBox(height: 1),
            Text(value,
                style: AppTheme.number.copyWith(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: color ?? AppColors.ink)),
          ],
        );
    return Wrap(
      spacing: 22,
      runSpacing: 8,
      children: [
        kv('今日收盘', lv.prevClose?.toStringAsFixed(2) ?? '—'),
        kv('明日涨停', lv.limitUp?.toStringAsFixed(2) ?? '—',
            color: AppColors.up),
        kv('明日跌停', lv.limitDown?.toStringAsFixed(2) ?? '—',
            color: AppColors.down),
        kv('防守位（昨收）', lv.defense?.toStringAsFixed(2) ?? '—'),
        kv(
          '止损参考',
          lv.stopLoss == null || lv.stopPct == null
              ? '—'
              : '${lv.stopLoss!.toStringAsFixed(2)}（${lv.stopPct!.toStringAsFixed(0)}%）',
          color: AppColors.warn,
        ),
        kv('涨跌幅档位', '${lv.limitRatioPct.toStringAsFixed(0)}%'),
      ],
    );
  }

  Widget _oddsRow(PlaybookPlan p) {
    final o = p.odds;
    if (!o.available) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('次日再封概率：',
              style: TextStyle(fontSize: 11, color: AppColors.muted)),
          Expanded(
            child: Text(
              o.note.isEmpty ? '暂无历史封板样本' : o.note,
              style: const TextStyle(fontSize: 11, color: AppColors.muted),
            ),
          ),
        ],
      );
    }
    final prob = o.probPct ?? 0;
    final color = prob >= 40
        ? AppColors.up
        : (prob >= 25 ? AppColors.warn : AppColors.info);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          const Text('次日再封概率',
              style: TextStyle(fontSize: 11, color: AppColors.muted)),
          const SizedBox(width: 8),
          Text('${prob.toStringAsFixed(1)}%',
              style: AppTheme.number.copyWith(
                  fontSize: 16, fontWeight: FontWeight.w700, color: color)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '历史同特征 ${o.sampleCount} 例 · 基准 ${o.baseRatePct?.toStringAsFixed(1) ?? '—'}%'
              ' · 95%区间 ${o.ciLowPct?.toStringAsFixed(1) ?? '—'}–${o.ciHighPct?.toStringAsFixed(1) ?? '—'}%'
              '${o.sampleWarning ? ' · 样本偏少' : ''}',
              style: const TextStyle(fontSize: 11, color: AppColors.muted),
            ),
          ),
          const Tooltip(
            message: '历史经验频率，不是对下一交易日的预测，不构成投资建议',
            child: Icon(Icons.info_outline, size: 13, color: AppColors.muted),
          ),
        ],
      ),
    );
  }

  Widget _riskRow(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(Icons.warning_amber_rounded,
                size: 12, color: AppColors.warn),
          ),
          const SizedBox(width: 5),
          Expanded(
            child: Text(text,
                style: const TextStyle(
                    fontSize: 11.5, color: AppColors.inkSoft, height: 1.4)),
          ),
        ],
      ),
    );
  }
}
