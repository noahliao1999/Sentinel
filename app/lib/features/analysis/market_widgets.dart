import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../core/ui.dart';
import 'market_repository.dart';

/// 真实市场数据的公共外壳：加载交易日、选择日期、展示口径说明。
/// 子类实现 [reload] 与 [buildData] 即可。
abstract class MarketDataState<T extends StatefulWidget> extends State<T> {
  MarketRepository get repo;

  List<String> days = [];
  String? selectedDay;
  bool loading = false;
  String? error;
  String? note;

  @override
  void initState() {
    super.initState();
    _loadDays();
  }

  Future<void> initRepository();

  /// 可选：打开时优先选中的交易日（需在本地交易日列表中，否则回退最近一日）。
  String? get initialDay => null;

  Future<void> _loadDays() async {
    setState(() => loading = true);
    try {
      await initRepository();
      final list = await repo.tradingDays();
      if (!mounted) return;
      final preferred = initialDay;
      setState(() {
        days = list;
        selectedDay = list.isEmpty
            ? null
            : (preferred != null && list.contains(preferred) ? preferred : list.last);
        error = null;
      });
      await reload();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        error = e.toString();
        loading = false;
      });
    }
  }

  Future<void> reload();

  void setResult({String? note, String? error}) {
    if (mounted) {
      setState(() {
        this.note = note;
        this.error = error;
        loading = false;
      });
    }
  }

  Future<void> onDayChanged(String? day) async {
    if (day == null) return;
    setState(() => selectedDay = day);
    await reload();
  }

  Widget buildControls({
    required String label,
    String actionLabel = '刷新',
    String actionLoadingLabel = '加载中…',
    VoidCallback? onAction,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                // 用 value 兼容 Flutter 3.27 / 3.50（3.50 仍支持，仅标记弃用）
                value: selectedDay,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: label,
                  prefixIcon: const Icon(Icons.calendar_month_outlined, size: 18),
                ),
                items: days
                    .map((d) => DropdownMenuItem(value: d, child: Text(d)))
                    .toList(),
                onChanged: loading ? null : onDayChanged,
              ),
            ),
            const SizedBox(width: 10),
            FilledButton.icon(
              onPressed: loading ? null : (onAction ?? reload),
              icon: loading
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.refresh, size: 16),
              label: Text(loading ? actionLoadingLabel : actionLabel),
            ),
          ],
        ),
        if (error != null) ...[
          const SizedBox(height: 12),
          NoticeBanner(text: error!, color: AppColors.up),
        ],
        if (note != null) ...[
          const SizedBox(height: 12),
          NoticeBanner(text: note!, color: AppColors.info),
        ],
      ],
    );
  }

  Widget buildBody() {
    if (loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 40),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    return buildData();
  }

  Widget buildData();
}
