import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/app_theme.dart';
import '../../core/format.dart';
import '../../core/ui.dart';
import '../analysis/market_repository.dart';
import '../analysis/market_widgets.dart';

/// 打板真实数据视图：从本地日线计算的历史涨停/连板。
class LimitUpMarketView extends StatefulWidget {
  const LimitUpMarketView({super.key, required this.baseUrl});

  final String baseUrl;

  @override
  State<LimitUpMarketView> createState() => _LimitUpMarketViewState();
}

class _LimitUpMarketViewState extends MarketDataState<LimitUpMarketView> {
  ApiClient? _api;
  LimitUpSnapshot? _snapshot;
  late final MarketRepository _marketRepo;

  @override
  MarketRepository get repo => _marketRepo;

  @override
  Future<void> initRepository() async {
    _api = ApiClient(baseUrl: widget.baseUrl);
    _marketRepo = MarketRepository(_api!);
  }

  @override
  Future<void> reload() async {
    if (selectedDay == null) {
      setResult(note: '暂无可用的交易日数据', error: null);
      return;
    }
    setState(() => loading = true);
    try {
      final snap = await repo.limitUp(day: selectedDay, limit: 80);
      if (!mounted) return;
      setState(() {
        _snapshot = snap;
        note = snap.note;
        error = null;
        loading = false;
      });
    } catch (e) {
      setResult(error: e.toString(), note: null);
    }
  }

  @override
  Widget buildData() {
    final snap = _snapshot;
    if (snap == null || snap.items.isEmpty) {
      return const EmptyHint(text: '该交易日没有涨停封板的股票');
    }
    final maxBoards = snap.items.map((e) => e.boards).reduce((a, b) => a > b ? a : b);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            SizedBox(
                width: 150,
                child: StatTile(label: '涨停家数', value: '${snap.count}')),
            SizedBox(
                width: 150,
                child: StatTile(
                    label: '最高连板',
                    value: '$maxBoards 板',
                    color: AppColors.up)),
          ],
        ),
        const SizedBox(height: 16),
        SectionCard(
          title: '涨停 / 连板榜',
          subtitle: '按连板数与成交额排序；封单额无逐笔数据，以成交额代替',
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columnSpacing: 20,
                columns: const [
                  DataColumn(label: Text('名称')),
                  DataColumn(label: Text('代码')),
                  DataColumn(label: Text('连板')),
                  DataColumn(label: Text('涨幅')),
                  DataColumn(label: Text('收盘')),
                  DataColumn(label: Text('成交额(万)')),
                  DataColumn(label: Text('所属行业')),
                ],
                rows: snap.items.map((item) {
                  return DataRow(cells: [
                    DataCell(Text(item.name,
                        style: const TextStyle(
                            color: AppColors.ink, fontWeight: FontWeight.w600))),
                    DataCell(Text(item.code)),
                    DataCell(StatusChip(
                        label: '${item.boards} 板',
                        color: item.boards >= 3
                            ? AppColors.up
                            : AppColors.primary)),
                    DataCell(Text(signedPct(item.pctChg),
                        style: AppTheme.number.copyWith(color: AppColors.up))),
                    DataCell(Text(item.close.toStringAsFixed(2),
                        style: AppTheme.number)),
                    DataCell(Text(item.amountWan.toStringAsFixed(0),
                        style: AppTheme.number)),
                    DataCell(Text(item.industry)),
                  ]);
                }).toList(),
              ),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        buildControls(label: '选择交易日（真实历史数据）'),
        const SizedBox(height: 16),
        buildBody(),
      ],
    );
  }
}
