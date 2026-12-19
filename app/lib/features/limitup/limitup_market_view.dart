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
  SentimentSnapshot? _sentiment;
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
      SentimentSnapshot? mood;
      try {
        mood = await repo.sentiment(day: selectedDay, recent: 8);
      } catch (_) {
        mood = null; // 情绪接口失败不影响涨停榜
      }
      if (!mounted) return;
      setState(() {
        _snapshot = snap;
        _sentiment = mood;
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
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_sentiment != null) ...[
            _sentimentCard(_sentiment!),
            const SizedBox(height: 12),
          ],
          const EmptyHint(text: '该交易日没有涨停封板的股票'),
        ],
      );
    }
    final maxBoards = snap.items.map((e) => e.boards).reduce((a, b) => a > b ? a : b);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_sentiment != null) ...[
          _sentimentCard(_sentiment!),
          const SizedBox(height: 16),
        ],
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

  Widget _sentimentCard(SentimentSnapshot s) {
    final moodColor = s.regimeOn ? AppColors.warn : AppColors.info;
    final premium = s.premiumPct == null
        ? '—'
        : '${s.premiumPct! >= 0 ? '+' : ''}${s.premiumPct!.toStringAsFixed(2)}%';
    return SectionCard(
      title: '市场情绪周期',
      subtitle:
          '${s.date} 收盘后静态数据；等权指数 MA${s.maWindow} 择时=${s.regimeOn ? '开（站上均线）' : '关（均线下方）'}',
      children: [
        NoticeBanner(text: s.regimeNote, color: moodColor),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _moodTile('涨停 / 封板', '${s.limitUp} / ${s.sealedUp}'),
            _moodTile('跌停 / 封死', '${s.limitDown} / ${s.sealedDown}'),
            _moodTile('炸板率', '${s.brokenRate.toStringAsFixed(1)}%'),
            _moodTile('昨涨停溢价', premium),
            _moodTile('涨跌宽度', '${s.breadthPct.toStringAsFixed(1)}%'),
            _moodTile('最高连板', '${s.maxBoard} 板', color: AppColors.up),
            _moodTile(
                '连板梯队',
                '1板 ${s.boardDist['1'] ?? 0} · 2板 ${s.boardDist['2'] ?? 0} · '
                    '3板+ ${s.boardDist['3+'] ?? 0}'),
            _moodTile('等权 5日 / 20日',
                '${signedPct(s.index5dPct)} / ${signedPct(s.index20dPct)}'),
          ],
        ),
        if (s.recent.isNotEmpty) ...[
          const SizedBox(height: 14),
          const Text('最近几个交易日情绪',
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppColors.muted)),
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 18,
              columns: const [
                DataColumn(label: Text('日期')),
                DataColumn(label: Text('涨停/封板')),
                DataColumn(label: Text('炸板率')),
                DataColumn(label: Text('昨涨停溢价')),
                DataColumn(label: Text('宽度')),
              ],
              rows: s.recent.reversed.map((d) {
                return DataRow(cells: [
                  DataCell(Text(d.day)),
                  DataCell(Text('${d.limitUp} / ${d.sealedUp}')),
                  DataCell(Text('${d.brokenRate.toStringAsFixed(1)}%')),
                  DataCell(Text(d.premiumPct == null
                      ? '—'
                      : '${d.premiumPct! >= 0 ? '+' : ''}${d.premiumPct!.toStringAsFixed(2)}%')),
                  DataCell(Text('${d.breadthPct.toStringAsFixed(1)}%')),
                ]);
              }).toList(),
            ),
          ),
        ],
        if (s.note.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(s.note,
              style: const TextStyle(fontSize: 11, color: AppColors.muted)),
        ],
      ],
    );
  }

  Widget _moodTile(String label, String value, {Color? color}) => SizedBox(
        width: 150,
        child: StatTile(label: label, value: value, color: color),
      );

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
