import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../core/format.dart';
import '../../core/ui.dart';
import 'equity_chart.dart';
import 'quant_models.dart';

class ReportPage extends StatelessWidget {
  const ReportPage({super.key, required this.report});

  final BacktestReport report;

  @override
  Widget build(BuildContext context) {
    final m = report.metrics;
    return Scaffold(
      appBar: AppBar(title: const Text('回测报告')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                _tile('总收益率', signedPct(m.totalReturnPct),
                    color: m.totalReturnPct >= 0 ? AppColors.up : AppColors.down),
                _tile('胜率', '${m.winRatePct.toStringAsFixed(1)}%'),
                _tile('最大回撤', '${m.maxDrawdownPct.toStringAsFixed(2)}%',
                    color: AppColors.down),
                _tile('交易笔数', '${m.tradeCount}'),
                _tile('年化收益', signedPct(m.annualizedReturnPct),
                    color: m.annualizedReturnPct >= 0
                        ? AppColors.up
                        : AppColors.down),
                _tile('年化波动', '${m.annualizedVolatilityPct.toStringAsFixed(1)}%'),
                _tile('夏普比率', m.sharpeRatio.toStringAsFixed(2)),
                _tile('卡玛比率', m.calmarRatio.toStringAsFixed(2)),
                _tile('回撤持续', '${m.maxDrawdownDays} 天'),
                _tile('利润因子', _ratio(m.profitFactor)),
                _tile('盈亏比', _ratio(m.payoffRatio)),
                _tile('单笔期望', signedPct(m.expectancyPct),
                    color: m.expectancyPct >= 0 ? AppColors.up : AppColors.down),
                _tile('平均持有', '${m.avgHoldDays.toStringAsFixed(1)} 天'),
                _tile('最长连亏', '${m.maxConsecutiveLosses} 笔'),
                _tile('初始资金', money(m.initialCash)),
                _tile('期末权益', money(m.finalEquity)),
              ],
            ),
            const SizedBox(height: 16),
            if (report.benchmark != null)
              NoticeBanner(
                text: '沪深300 ${signedPct(report.benchmark!.benchmarkReturnPct)}，'
                    '策略 ${signedPct(report.benchmark!.strategyReturnPct)}，'
                    '${report.benchmark!.outperformed ? '跑赢大盘' : '跑输大盘'} '
                    '${signedPct(report.benchmark!.excessPct)}',
                color: report.benchmark!.outperformed
                    ? AppColors.up
                    : AppColors.down,
              ),
            if (report.equalWeight != null) ...[
              const SizedBox(height: 8),
              NoticeBanner(
                text: '全市场等权 ${signedPct(report.equalWeight!.benchmarkReturnPct)}，'
                    '策略 ${signedPct(report.equalWeight!.strategyReturnPct)}，'
                    '${report.equalWeight!.outperformed ? '跑赢等权' : '跑输等权'} '
                    '${signedPct(report.equalWeight!.excessPct)}',
                color: report.equalWeight!.outperformed
                    ? AppColors.up
                    : AppColors.down,
              ),
            ],
            const SizedBox(height: 16),
            SectionCard(
              title: '收益曲线',
              subtitle: '已扣除佣金、印花税与滑点；复权口径（分红再投资）',
              children: [EquityChart(points: report.equityCurve)],
            ),
            const SizedBox(height: 16),
            SectionCard(
              title: '月度收益',
              subtitle: '按月权益变化，红涨绿跌；首月基准为初始资金，其后为上月最后交易日权益',
              children: report.monthlyReturns.isEmpty
                  ? const [EmptyHint(text: '本次回测没有月度收益数据')]
                  : [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: report.monthlyReturns.map((m) {
                          final up = m.returnPct >= 0;
                          final color = up ? AppColors.up : AppColors.down;
                          return Container(
                            width: 96,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 8),
                            decoration: BoxDecoration(
                              color: color.withValues(alpha: 0.10),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                  color: color.withValues(alpha: 0.30)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(m.month,
                                    style: const TextStyle(
                                        fontSize: 11, color: AppColors.muted)),
                                const SizedBox(height: 4),
                                Text(signedPct(m.returnPct),
                                    style: AppTheme.number.copyWith(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: color)),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                    ],
            ),
            const SizedBox(height: 16),
            SectionCard(
              title: '交易明细',
              subtitle: '共 ${report.trades.length} 笔',
              children: report.trades.isEmpty
                  ? const [EmptyHint(text: '本次回测没有成交')]
                  : [
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: DataTable(
                          columnSpacing: 20,
                          columns: const [
                            DataColumn(label: Text('代码')),
                            DataColumn(label: Text('买入日')),
                            DataColumn(label: Text('卖出日')),
                            DataColumn(label: Text('买入价')),
                            DataColumn(label: Text('卖出价')),
                            DataColumn(label: Text('股数')),
                            DataColumn(label: Text('持有')),
                            DataColumn(label: Text('盈亏')),
                            DataColumn(label: Text('原因')),
                          ],
                          rows: report.trades.map((t) {
                            return DataRow(cells: [
                              DataCell(Text(t.code)),
                              DataCell(Text(t.buyDate)),
                              DataCell(Text(t.sellDate)),
                              DataCell(Text(money(t.buyPrice))),
                              DataCell(Text(money(t.sellPrice))),
                              DataCell(Text('${t.shares}')),
                              DataCell(Text('${t.holdDays}天')),
                              DataCell(Text(
                                '${money(t.pnl)} (${signedPct(t.pnlPct)})',
                                style: TextStyle(
                                    color: t.pnl >= 0
                                        ? AppColors.up
                                        : AppColors.down),
                              )),
                              DataCell(Text(t.exitReason)),
                            ]);
                          }).toList(),
                        ),
                      ),
                    ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _tile(String label, String value, {Color? color}) => SizedBox(
        width: 150,
        child: StatTile(label: label, value: value, color: color),
      );

  String _ratio(double? v) => v == null ? '—' : v.toStringAsFixed(2);
}
