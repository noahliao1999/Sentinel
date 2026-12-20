import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/app_theme.dart';
import '../../core/local_store.dart';
import '../../core/ui.dart';
import '../analysis/market_repository.dart' as market;
import 'limit_pool_logic.dart';
import 'limitup_market_view.dart';
import 'limitup_models.dart';
import 'limitup_store.dart';
import 'stock_detail_page.dart';

class LimitUpPage extends StatefulWidget {
  const LimitUpPage({super.key, required this.store});

  final LocalStore store;

  @override
  State<LimitUpPage> createState() => _LimitUpPageState();
}

class _LimitUpPageState extends State<LimitUpPage> {
  late final LimitUpStore _store;
  String _statusFilter = '全部';
  int _tab = 0; // 0=真实数据 1=我的观察池

  String get _baseUrl {
    final url = widget.store.readString('server.baseUrl') ?? '';
    return url.trim().isEmpty ? ApiClient.defaultBaseUrl : url;
  }

  @override
  void initState() {
    super.initState();
    _store = LimitUpStore(widget.store);
    _store.load().then((_) {
      if (mounted) setState(() {});
    });
  }

  List<LimitUpItem> get _filtered => _statusFilter == '全部'
      ? _store.items
      : _store.items.where((e) => e.status == _statusFilter).toList();

  Future<void> _openForm({LimitUpItem? item}) async {
    final saved = await showModalBottomSheet<LimitUpItem>(
      context: context,
      isScrollControlled: true,
      builder: (_) => LimitUpFormSheet(item: item),
    );
    if (saved == null) return;
    if (item == null) {
      await _store.add(saved);
    } else {
      await _store.update(item.id, saved);
    }
    if (mounted) setState(() {});
  }

  void _openStockDetail(market.LimitPoolItem item, String day) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => StockDetailPage(
        code: item.tsCode.isNotEmpty ? item.tsCode : item.code,
        day: day,
        baseUrl: _baseUrl,
        name: item.displayName,
      ),
    ));
  }

  Color _statusColor(String status) {
    switch (status) {
      case '已封板':
        return AppColors.up;
      case '开板':
        return AppColors.down;
      case '已买入':
        return AppColors.primary;
      case '放弃':
        return AppColors.muted;
      default:
        return AppColors.warn;
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _store.items;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PageHeader(
            title: '打板池',
            description: '涨停 / 涨停炸板 / 跌停 / 跌停炸板 四池，支持按一字板、回封、连板筛选',
            trailing: SegmentedButton<int>(
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
              ),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                    value: 0,
                    label: Text('真实数据'),
                    icon: Icon(Icons.insights_outlined, size: 16)),
                ButtonSegment(
                    value: 1,
                    label: Text('我的观察池'),
                    icon: Icon(Icons.edit_note_outlined, size: 16)),
              ],
              selected: {_tab},
              onSelectionChanged: (v) => setState(() => _tab = v.first),
            ),
          ),
          const SizedBox(height: 4),
          if (_tab == 0)
            LimitUpMarketView(baseUrl: _baseUrl, onStockTap: _openStockDetail)
          else
            _buildLocalView(items),
        ],
      ),
    );
  }

  Widget _buildLocalView(List<LimitUpItem> items) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.only(bottom: 12),
          child: NoticeBanner(text: '打板风险高。这里只做记录与提醒，不自动交易、不构成投资建议。'),
        ),
        if (_store.hasDemo)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: NoticeBanner(text: '当前含内置示例数据（非实时行情），可一键清空。'),
          ),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            SizedBox(
                width: 150,
                child: StatTile(label: '候选总数', value: '${items.length}')),
            SizedBox(
                width: 150,
                child: StatTile(
                    label: '观察中',
                    value: '${items.where((e) => e.status == '观察中').length}',
                    color: AppColors.warn)),
            SizedBox(
                width: 150,
                child: StatTile(
                    label: '已封板',
                    value: '${items.where((e) => e.status == '已封板').length}',
                    color: AppColors.up)),
            SizedBox(
                width: 150,
                child: StatTile(
                    label: '已买入',
                    value: '${items.where((e) => e.status == '已买入').length}',
                    color: AppColors.primary)),
          ],
        ),
        const SizedBox(height: 16),
        SectionCard(
          title: '观察清单',
          subtitle: '计划仓位仅为记录，实际下单请自行决策',
          action: FilledButton.icon(
            onPressed: () => _openForm(),
            icon: const Icon(Icons.add, size: 16),
            label: const Text('新增'),
          ),
          children: [
            Wrap(
              spacing: 8,
              children: ['全部', ...limitUpStatuses]
                  .map((s) => ChoiceChip(
                        label: Text(s),
                        selected: _statusFilter == s,
                        onSelected: (_) => setState(() => _statusFilter = s),
                      ))
                  .toList(),
            ),
            const SizedBox(height: 12),
            if (_filtered.isEmpty)
              const EmptyHint(text: '没有符合条件的记录')
            else
              ..._filtered.map((item) => _card(item)),
            if (_store.hasDemo)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () async {
                    await _store.clearDemo();
                    if (mounted) setState(() {});
                  },
                  icon: const Icon(Icons.delete_sweep_outlined, size: 16),
                  label: const Text('清空示例数据'),
                ),
              ),
          ],
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _card(LimitUpItem item) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('${item.name}  ${item.code}',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
                StatusChip(label: '${item.boards} 板', color: AppColors.primary),
                if (item.isDemo) ...[
                  const SizedBox(width: 6),
                  const StatusChip(label: '示例', color: AppColors.muted),
                ],
                const SizedBox(width: 8),
                DropdownButton<String>(
                  value: limitUpStatuses.contains(item.status)
                      ? item.status
                      : '观察中',
                  items: limitUpStatuses
                      .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                      .toList(),
                  onChanged: (value) async {
                    if (value == null) return;
                    await _store.setStatus(item.id, value);
                    if (mounted) setState(() {});
                  },
                  style:
                      TextStyle(fontSize: 12, color: _statusColor(item.status)),
                  underline: const SizedBox(),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 20,
              children: [
                _detail('封单额', '${item.sealAmount.toStringAsFixed(0)} 万'),
                _detail('计划价', item.planPrice.toStringAsFixed(2)),
                _detail('计划仓位', '${item.positionPct.toStringAsFixed(0)}%'),
              ],
            ),
            if (item.note.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('备注：${item.note}',
                  style: const TextStyle(fontSize: 12, color: AppColors.muted)),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                TextButton.icon(
                  onPressed: () => _openForm(item: item),
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: const Text('编辑'),
                ),
                TextButton.icon(
                  onPressed: () async {
                    await _store.remove(item.id);
                    if (mounted) setState(() {});
                  },
                  icon: const Icon(Icons.delete_outline, size: 16),
                  label: const Text('删除'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _detail(String label, String value) => Text(
        '$label $value',
        style: const TextStyle(fontSize: 12, color: AppColors.muted),
      );
}

class LimitUpFormSheet extends StatefulWidget {
  const LimitUpFormSheet({super.key, this.item});

  final LimitUpItem? item;

  @override
  State<LimitUpFormSheet> createState() => _LimitUpFormSheetState();
}

class _LimitUpFormSheetState extends State<LimitUpFormSheet> {
  final _code = TextEditingController();
  final _name = TextEditingController();
  final _boards = TextEditingController(text: '1');
  final _seal = TextEditingController(text: '0');
  final _price = TextEditingController(text: '0');
  final _position = TextEditingController(text: '10');
  final _note = TextEditingController();
  String _status = '观察中';

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    if (item != null) {
      _code.text = item.code;
      _name.text = item.name;
      _boards.text = '${item.boards}';
      _seal.text = '${item.sealAmount}';
      _price.text = '${item.planPrice}';
      _position.text = '${item.positionPct}';
      _note.text = item.note;
      _status = item.status;
    }
  }

  @override
  void dispose() {
    _code.dispose();
    _name.dispose();
    _boards.dispose();
    _seal.dispose();
    _price.dispose();
    _position.dispose();
    _note.dispose();
    super.dispose();
  }

  void _save() {
    if (_code.text.trim().isEmpty || _name.text.trim().isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('代码和名称不能为空')));
      return;
    }
    Navigator.of(context).pop(LimitUpItem(
      id: widget.item?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
      code: _code.text.trim(),
      name: _name.text.trim(),
      boards: int.tryParse(_boards.text) ?? 1,
      sealAmount: double.tryParse(_seal.text) ?? 0,
      planPrice: double.tryParse(_price.text) ?? 0,
      positionPct: double.tryParse(_position.text) ?? 0,
      status: _status,
      note: _note.text.trim(),
      source: 'local',
      createdAt: DateTime.now().toIso8601String(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 24,
        right: 24,
        top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.item == null ? '新增打板候选' : '编辑打板候选',
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 16),
            Row(children: [
              Expanded(
                  child: TextField(
                      controller: _code,
                      decoration: const InputDecoration(labelText: '代码'))),
              const SizedBox(width: 12),
              Expanded(
                  child: TextField(
                      controller: _name,
                      decoration: const InputDecoration(labelText: '名称'))),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                  child: TextField(
                      controller: _boards,
                      decoration: const InputDecoration(labelText: '连板数'),
                      keyboardType: TextInputType.number)),
              const SizedBox(width: 12),
              Expanded(
                  child: TextField(
                      controller: _seal,
                      decoration: const InputDecoration(labelText: '封单额（万元）'),
                      keyboardType: TextInputType.number)),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                  child: TextField(
                      controller: _price,
                      decoration: const InputDecoration(labelText: '计划买入价'),
                      keyboardType: TextInputType.number)),
              const SizedBox(width: 12),
              Expanded(
                  child: TextField(
                      controller: _position,
                      decoration: const InputDecoration(labelText: '计划仓位 %'),
                      keyboardType: TextInputType.number)),
            ]),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: _status,
              decoration: const InputDecoration(labelText: '状态'),
              items: limitUpStatuses
                  .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                  .toList(),
              onChanged: (v) => setState(() => _status = v ?? '观察中'),
            ),
            const SizedBox(height: 12),
            TextField(
                controller: _note,
                decoration: const InputDecoration(labelText: '备注')),
            const SizedBox(height: 20),
            FilledButton(onPressed: _save, child: const Text('保存')),
          ],
        ),
      ),
    );
  }
}
