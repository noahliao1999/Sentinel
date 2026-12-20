import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/app_theme.dart';
import '../../core/format.dart';
import '../../core/ui.dart';
import '../analysis/market_repository.dart';
import '../analysis/market_widgets.dart';

/// 板块龙头的真实数据视图：从本地日线 + 行业分类计算得出。
class LeadersMarketView extends StatefulWidget {
  const LeadersMarketView({super.key, required this.baseUrl, this.onStockTap});

  final String baseUrl;

  /// 点击板块龙头进入共用个股详情页。
  final void Function(String code, String? day, String name)? onStockTap;

  @override
  State<LeadersMarketView> createState() => _LeadersMarketViewState();
}

class _LeadersMarketViewState extends MarketDataState<LeadersMarketView> {
  ApiClient? _api;
  LeadersSnapshot? _snapshot;

  @override
  MarketRepository get repo => _marketRepo;
  late final MarketRepository _marketRepo;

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
      final snap = await repo.leaders(day: selectedDay, limit: 60);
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
    if (snap == null || snap.sectors.isEmpty) {
      return const EmptyHint(text: '该交易日没有可用的板块数据');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            SizedBox(
                width: 150,
                child: StatTile(label: '板块数', value: '${snap.count}')),
            SizedBox(
                width: 150,
                child: StatTile(
                    label: '最强板块',
                    value: snap.sectors.first.industry,
                    color: AppColors.up)),
            SizedBox(
                width: 150,
                child: StatTile(
                    label: '封板涨停股',
                    value:
                        '${snap.sectors.fold<int>(0, (a, s) => a + s.sealedCount)}',
                    color: AppColors.up)),
            SizedBox(
                width: 150,
                child: StatTile(
                    label: '最高连板',
                    value:
                        '${snap.sectors.fold<int>(0, (a, s) => a > s.boardsMax ? a : s.boardsMax)} 板')),
          ],
        ),
        const SizedBox(height: 16),
        SectionCard(
          title: '板块龙头榜',
          subtitle: '按行业当日均涨幅排序；龙头=行业内涨幅第一，附板块涨停/连板/5日强度',
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columnSpacing: 20,
                columns: const [
                  DataColumn(label: Text('板块')),
                  DataColumn(label: Text('成分数')),
                  DataColumn(label: Text('板块均涨')),
                  DataColumn(label: Text('涨停/封板')),
                  DataColumn(label: Text('最高连板')),
                  DataColumn(label: Text('5日涨幅')),
                  DataColumn(label: Text('5日热度')),
                  DataColumn(label: Text('龙头')),
                  DataColumn(label: Text('龙头涨幅')),
                  DataColumn(label: Text('收盘价')),
                ],
                rows: snap.sectors.map((s) {
                  return DataRow(cells: [
                    DataCell(Text(s.industry,
                        style: const TextStyle(
                            color: AppColors.ink, fontWeight: FontWeight.w600))),
                    DataCell(Text('${s.count}')),
                    DataCell(Text(signedPct(s.avgPctChg),
                        style: AppTheme.number.copyWith(
                            color: s.avgPctChg >= 0
                                ? AppColors.up
                                : AppColors.down))),
                    DataCell(Text('${s.limitUpCount} / ${s.sealedCount}',
                        style: AppTheme.number.copyWith(
                            color: s.sealedCount > 0
                                ? AppColors.up
                                : AppColors.inkSoft))),
                    DataCell(Text(
                        s.boardsMax > 0 ? '${s.boardsMax} 板' : '—',
                        style: AppTheme.number.copyWith(
                            color: s.boardsMax >= 2
                                ? AppColors.up
                                : AppColors.inkSoft))),
                    DataCell(Text(
                        s.pct5d == null ? '—' : signedPct(s.pct5d!),
                        style: AppTheme.number.copyWith(
                            color: (s.pct5d ?? 0) >= 0
                                ? AppColors.up
                                : AppColors.down))),
                    DataCell(Text('${s.hotDays5d} / 5 天',
                        style: AppTheme.number.copyWith(
                            color: s.hotDays5d >= 3
                                ? AppColors.primary
                                : AppColors.inkSoft))),
                    DataCell(
                      Text('${s.leaderName} ${s.leaderCode}'
                          '${s.leaderBoards > 0 ? ' · ${s.leaderBoards}板' : ''}'),
                      onTap: widget.onStockTap == null
                          ? null
                          : () => widget.onStockTap!(
                              s.leaderCode, selectedDay, s.leaderName),
                    ),
                    DataCell(Text(signedPct(s.leaderPctChg),
                        style: AppTheme.number.copyWith(
                            color: s.leaderPctChg >= 0
                                ? AppColors.up
                                : AppColors.down))),
                    DataCell(Text(s.leaderClose.toStringAsFixed(2),
                        style: AppTheme.number)),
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
