import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/app_theme.dart';
import '../../core/local_store.dart';
import '../../core/ui.dart';
import '../stock/stock_detail_route.dart';
import 'leaders_market_view.dart';
import 'leaders_models.dart';
import 'leaders_store.dart';

class LeadersPage extends StatefulWidget {
  const LeadersPage({super.key, required this.store});

  final LocalStore store;

  @override
  State<LeadersPage> createState() => _LeadersPageState();
}

class _LeadersPageState extends State<LeadersPage> {
  late final LeadersStore _leaders;
  final _search = TextEditingController();
  String _sector = '全部';
  int _tab = 0; // 0=真实数据 1=我的记录

  String get _baseUrl {
    final url = widget.store.readString('server.baseUrl') ?? '';
    return url.trim().isEmpty ? ApiClient.defaultBaseUrl : url;
  }

  @override
  void initState() {
    super.initState();
    _leaders = LeadersStore(widget.store);
    _leaders.load().then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<LeaderItem> get _filtered {
    final keyword = _search.text.trim().toLowerCase();
    return _leaders.items.where((item) {
      final matchesSector = _sector == '全部' || item.sector == _sector;
      final matchesKeyword = keyword.isEmpty ||
          '${item.code} ${item.name} ${item.sector} ${item.reason}'
              .toLowerCase()
              .contains(keyword);
      return matchesSector && matchesKeyword;
    }).toList();
  }

  Future<void> _openForm({LeaderItem? item}) async {
    final saved = await showModalBottomSheet<LeaderItem>(
      context: context,
      isScrollControlled: true,
      builder: (_) => LeaderFormSheet(item: item),
    );
    if (saved == null) return;
    if (item == null) {
      await _leaders.add(saved);
    } else {
      await _leaders.update(item.id, saved);
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final items = _leaders.items;
    final sectors = <String>{'全部', ...items.map((e) => e.sector)}.toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const PageHeader(
            title: '板块龙头',
            description: '真实数据由本地日线与行业分类计算得出；也可自己记录关注标的。',
          ),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(
                  value: 0,
                  label: Text('真实数据'),
                  icon: Icon(Icons.insights_outlined)),
              ButtonSegment(
                  value: 1,
                  label: Text('我的记录'),
                  icon: Icon(Icons.edit_note_outlined)),
            ],
            selected: {_tab},
            onSelectionChanged: (v) => setState(() => _tab = v.first),
          ),
          const SizedBox(height: 16),
          if (_tab == 0)
            LeadersMarketView(
              baseUrl: _baseUrl,
              onStockTap: (code, day, name) => openStockDetail(
                context,
                code: code,
                day: day,
                name: name,
                baseUrl: _baseUrl,
              ),
            )
          else
            _buildLocalView(items, sectors),
        ],
      ),
    );
  }

  Widget _buildLocalView(List<LeaderItem> items, List<String> sectors) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_leaders.hasDemo)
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
                child: StatTile(
                    label: '板块数',
                    value: '${items.map((e) => e.sector).toSet().length}')),
            SizedBox(
                width: 150,
                child: StatTile(label: '龙头数', value: '${items.length}')),
            SizedBox(
                width: 150,
                child: StatTile(
                    label: '已关注',
                    value: '${items.where((e) => e.watched).length}',
                    color: AppColors.up)),
          ],
        ),
        const SizedBox(height: 16),
        SectionCard(
          title: '龙头清单',
          subtitle: '数据保存在本机，无需登录',
          action: FilledButton.icon(
            onPressed: () => _openForm(),
            icon: const Icon(Icons.add, size: 16),
            label: const Text('新增'),
          ),
          children: [
            TextField(
              controller: _search,
              decoration: const InputDecoration(
                  labelText: '搜索代码 / 名称 / 理由', prefixIcon: Icon(Icons.search)),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: sectors
                  .map((s) => ChoiceChip(
                        label: Text(s),
                        selected: _sector == s,
                        onSelected: (_) => setState(() => _sector = s),
                      ))
                  .toList(),
            ),
            const SizedBox(height: 12),
            if (_filtered.isEmpty)
              const EmptyHint(text: '没有符合条件的记录')
            else
              ..._filtered.map((item) => _card(item)),
            if (_leaders.hasDemo)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () async {
                    await _leaders.clearDemo();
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

  Widget _card(LeaderItem item) {
    return Card(
      color: item.watched ? AppColors.surfaceAlt : AppColors.surface,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: item.watched ? AppColors.primary : AppColors.line,
          width: item.watched ? 1.2 : 1,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${item.name}  ${item.code}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                StatusChip(label: item.sector, color: AppColors.primary),
                if (item.isDemo) ...[
                  const SizedBox(width: 6),
                  const StatusChip(label: '示例', color: AppColors.muted),
                ],
                const SizedBox(width: 6),
                Text(
                  '${item.changePct >= 0 ? '+' : ''}${item.changePct.toStringAsFixed(2)}%',
                  style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color:
                          item.changePct >= 0 ? AppColors.up : AppColors.down),
                ),
              ],
            ),
            if (item.reason.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(item.reason, style: const TextStyle(fontSize: 13)),
            ],
            if (item.note.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text('备注：${item.note}',
                  style: const TextStyle(fontSize: 12, color: AppColors.muted)),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                TextButton.icon(
                  onPressed: () async {
                    await _leaders.toggleWatch(item.id);
                    if (mounted) setState(() {});
                  },
                  icon: Icon(item.watched ? Icons.star : Icons.star_border,
                      size: 16),
                  label: Text(item.watched ? '取消关注' : '加入关注'),
                ),
                TextButton.icon(
                  onPressed: () => _openForm(item: item),
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: const Text('编辑'),
                ),
                TextButton.icon(
                  onPressed: () async {
                    await _leaders.remove(item.id);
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
}

class LeaderFormSheet extends StatefulWidget {
  const LeaderFormSheet({super.key, this.item});

  final LeaderItem? item;

  @override
  State<LeaderFormSheet> createState() => _LeaderFormSheetState();
}

class _LeaderFormSheetState extends State<LeaderFormSheet> {
  final _code = TextEditingController();
  final _name = TextEditingController();
  final _sector = TextEditingController();
  final _change = TextEditingController(text: '0');
  final _reason = TextEditingController();
  final _note = TextEditingController();

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    if (item != null) {
      _code.text = item.code;
      _name.text = item.name;
      _sector.text = item.sector;
      _change.text = item.changePct.toString();
      _reason.text = item.reason;
      _note.text = item.note;
    }
  }

  @override
  void dispose() {
    _code.dispose();
    _name.dispose();
    _sector.dispose();
    _change.dispose();
    _reason.dispose();
    _note.dispose();
    super.dispose();
  }

  void _save() {
    if (_code.text.trim().isEmpty ||
        _name.text.trim().isEmpty ||
        _sector.text.trim().isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('代码、名称、板块不能为空')));
      return;
    }
    Navigator.of(context).pop(LeaderItem(
      id: widget.item?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
      code: _code.text.trim(),
      name: _name.text.trim(),
      sector: _sector.text.trim(),
      changePct: double.tryParse(_change.text) ?? 0,
      reason: _reason.text.trim(),
      note: _note.text.trim(),
      watched: widget.item?.watched ?? false,
      source: 'local',
      updatedAt: DateTime.now().toIso8601String(),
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
            Text(widget.item == null ? '新增龙头' : '编辑龙头',
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                    child: TextField(
                        controller: _code,
                        decoration: const InputDecoration(labelText: '代码'))),
                const SizedBox(width: 12),
                Expanded(
                    child: TextField(
                        controller: _name,
                        decoration: const InputDecoration(labelText: '名称'))),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                    child: TextField(
                        controller: _sector,
                        decoration: const InputDecoration(labelText: '板块'))),
                const SizedBox(width: 12),
                Expanded(
                    child: TextField(
                        controller: _change,
                        decoration: const InputDecoration(labelText: '涨跌幅 %'),
                        keyboardType: TextInputType.number)),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
                controller: _reason,
                decoration: const InputDecoration(labelText: '入选理由')),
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
