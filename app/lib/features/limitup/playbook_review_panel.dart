import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../core/ui.dart';
import '../analysis/market_repository.dart';

/// 预演规则验证面板：结论条 + 维度切换 + 分组胜率表。
/// 放在打板页「明日预演」视图底部，验证优先级等标签在次日的真实表现。
class PlaybookReviewPanel extends StatefulWidget {
  const PlaybookReviewPanel({
    super.key,
    required this.review,
    this.loading = false,
    this.error,
    this.window = 20,
  });

  final LimitUpReviewSnapshot? review;
  final bool loading;
  final String? error;
  final int window;

  @override
  State<PlaybookReviewPanel> createState() => _PlaybookReviewPanelState();
}

class _PlaybookReviewPanelState extends State<PlaybookReviewPanel> {
  String _dimKey = 'bias';

  Color _verdictColor(String key) {
    switch (key) {
      case 'good':
        return AppColors.up;
      case 'mild':
        return AppColors.warn;
      case 'inverted':
        return AppColors.down;
      case 'flat':
        return AppColors.info;
    }
    return AppColors.muted;
  }

  String _verdictLabel(String key) {
    switch (key) {
      case 'good':
        return '区分度明显';
      case 'mild':
        return '有一定区分度';
      case 'inverted':
        return '规则近期倒挂';
      case 'flat':
        return '区分度不明显';
      case 'insufficient':
        return '样本偏少';
    }
    return '待验证';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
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
              Container(width: 3, height: 13, color: AppColors.primary),
              const SizedBox(width: 6),
              const Text('预演规则验证',
                  style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink)),
              const SizedBox(width: 8),
              const Tooltip(
                message: '按预演计划同一套规则给每个验证日的涨停股打标签，'
                    '再看它们下一交易日的真实表现；历史统计，不构成投资建议',
                child: Icon(Icons.info_outline, size: 13, color: AppColors.muted),
              ),
              const Spacer(),
              if (widget.review?.available == true &&
                  widget.review?.summary != null)
                StatusChip(
                  label: _verdictLabel(widget.review!.summary!.verdictKey),
                  color: _verdictColor(widget.review!.summary!.verdictKey),
                ),
            ],
          ),
          const SizedBox(height: 8),
          _body(),
        ],
      ),
    );
  }

  Widget _body() {
    final r = widget.review;
    if (widget.loading && r == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2)),
            SizedBox(width: 8),
            Expanded(
              child: Text(
                '正在回测最近几个交易日的预演标签（首次计算约十几秒）…',
                style: TextStyle(fontSize: 11.5, color: AppColors.muted),
              ),
            ),
          ],
        ),
      );
    }
    if (widget.error != null && r == null) {
      return NoticeBanner(text: '规则验证暂不可用：${widget.error}', color: AppColors.warn);
    }
    if (r == null) {
      return const EmptyHint(text: '等待预演计划生成后自动验证规则');
    }
    if (!r.available) {
      return NoticeBanner(
        text: r.note.isEmpty ? '验证区间内暂无可统计样本' : r.note,
        color: AppColors.warn,
      );
    }
    final dims = r.dimensions.where((d) => d.groups.isNotEmpty).toList();
    final dim = dims.firstWhere(
      (d) => d.key == _dimKey,
      orElse: () => dims.isEmpty ? ReviewDimension(key: '', label: '', desc: '', groups: []) : dims.first,
    );
    final summary = r.summary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${r.start} ~ ${r.end} · 近 ${r.days} 个交易日 · ${r.stockDays} 条涨停样本',
          style: const TextStyle(fontSize: 11, color: AppColors.muted),
        ),
        if (summary != null && summary.verdict.isNotEmpty) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: _verdictColor(summary.verdictKey).withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                  color: _verdictColor(summary.verdictKey)
                      .withValues(alpha: 0.35)),
            ),
            child: Text(
              summary.verdict,
              style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppColors.ink,
                  height: 1.4),
            ),
          ),
        ],
        const SizedBox(height: 10),
        if (dims.isNotEmpty) ...[
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: dims.map((d) {
              final selected = d.key == dim.key;
              return ChoiceChip(
                label: Text(
                  d.label,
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
                onSelected: (_) => setState(() => _dimKey = d.key),
              );
            }).toList(),
          ),
          if (dim.desc.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(dim.desc,
                style: const TextStyle(fontSize: 11, color: AppColors.muted)),
          ],
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: _table(dim),
          ),
        ],
        if (r.overall != null) ...[
          const SizedBox(height: 6),
          Text(
            '全样本基准：次日平均 ${_pctText(r.overall!.avgPct)} · '
            '中位 ${_pctText(r.overall!.medianPct)} · '
            '收红 ${r.overall!.redRate.toStringAsFixed(1)}% · '
            '晋级 ${r.overall!.promotionRate.toStringAsFixed(1)}%',
            style: const TextStyle(fontSize: 11, color: AppColors.muted),
          ),
        ],
        if (r.note.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(r.note,
              style: const TextStyle(
                  fontSize: 11, color: AppColors.muted, height: 1.4)),
        ],
      ],
    );
  }

  String _pctText(double? v) {
    if (v == null) return '—';
    return '${v >= 0 ? '+' : ''}${v.toStringAsFixed(2)}%';
  }

  Widget _table(ReviewDimension dim) {
    return DataTable(
      columnSpacing: 20,
      horizontalMargin: 6,
      headingTextStyle: const TextStyle(
          fontSize: 11, color: AppColors.muted, fontWeight: FontWeight.w600),
      dataRowMinHeight: 34,
      dataRowMaxHeight: 38,
      columns: const [
        DataColumn(label: Text('分组')),
        DataColumn(label: Text('样本'), numeric: true),
        DataColumn(label: Text('次日均涨'), numeric: true),
        DataColumn(label: Text('中位'), numeric: true),
        DataColumn(label: Text('平均开盘'), numeric: true),
        DataColumn(label: Text('收红率'), numeric: true),
        DataColumn(label: Text('晋级率'), numeric: true),
        DataColumn(label: Text('炸板率'), numeric: true),
        DataColumn(label: Text('大跌率'), numeric: true),
      ],
      rows: dim.groups.map((g) {
        final s = g.stats;
        return DataRow(cells: [
          DataCell(Text(g.label,
              style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppColors.ink))),
          DataCell(_num('${s.total}')),
          DataCell(_pctCell(s.avgPct, digits: 2)),
          DataCell(_pctCell(s.medianPct, digits: 2)),
          DataCell(_pctCell(s.avgOpenPct, digits: 2)),
          DataCell(_num('${s.redRate.toStringAsFixed(1)}%',
              color: s.redRate >= 60
                  ? AppColors.up
                  : (s.redRate < 40 ? AppColors.down : AppColors.inkSoft))),
          DataCell(_num('${s.promotionRate.toStringAsFixed(1)}%',
              color: s.promotionRate >= 30
                  ? AppColors.up
                  : (s.promotionRate < 15
                      ? AppColors.down
                      : AppColors.inkSoft))),
          DataCell(_num('${s.brokenRate.toStringAsFixed(1)}%')),
          DataCell(_num('${s.bigDropRate.toStringAsFixed(1)}%',
              color: s.bigDropRate >= 15 ? AppColors.down : AppColors.inkSoft)),
        ]);
      }).toList(),
    );
  }

  Widget _pctCell(double? v, {int digits = 2}) {
    if (v == null) {
      return _num('—');
    }
    final color =
        v > 0 ? AppColors.up : (v < 0 ? AppColors.down : AppColors.inkSoft);
    final sign = v > 0 ? '+' : '';
    return _num('$sign${v.toStringAsFixed(digits)}%', color: color);
  }

  Widget _num(String text, {Color color = AppColors.ink}) {
    return Text(
      text,
      style: AppTheme.number.copyWith(
          fontSize: 12, fontWeight: FontWeight.w600, color: color),
    );
  }
}
