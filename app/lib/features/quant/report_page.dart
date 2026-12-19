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
            const SizedBox(height: 16),
            SectionCard(
              title: '收益曲线',
              subtitle: '已扣除佣金、印花税与滑点',
              children: [EquityChart(points: report.equityCurve)],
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
}
