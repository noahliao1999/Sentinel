import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api_client.dart';
import '../../core/app_theme.dart';
import '../../core/format.dart';
import '../../core/local_store.dart';
import '../../core/ui.dart';
import '../stock/stock_detail_route.dart';
import 'after_close_watch.dart';
import 'funds_models.dart';
import 'funds_store.dart';
import 'position_sizer.dart';

class FundsPage extends StatefulWidget {
  const FundsPage({super.key, required this.store});

  final LocalStore store;

  @override
  State<FundsPage> createState() => _FundsPageState();
}

class _FundsPageState extends State<FundsPage> {
  late final FundStore _store;
  bool _loadingQuotes = false;

  String get _serverUrl {
    final url = widget.store.readString('server.baseUrl') ?? '';
    return url.trim().isEmpty ? ApiClient.defaultBaseUrl : url;
  }

  @override
  void initState() {
    super.initState();
    _store = FundStore(widget.store);
    _store.load().then((_) {
      if (mounted) setState(() {});
    });
  }

  Color _pnlColor(double value) =>
      value >= 0 ? AppColors.up : AppColors.down;

  Future<void> _editAccount() async {
    final values = await showModalBottomSheet<Map<String, double>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => AccountFormSheet(account: _store.account),
    );
    if (values == null) return;
    await _store.updateAccount(
        initialCash: values['initialCash'], cash: values['cash']);
    if (mounted) setState(() {});
  }

  Future<void> _editPosition({Position? position}) async {
    final saved = await showModalBottomSheet<Position>(
      context: context,
      isScrollControlled: true,
      builder: (_) => PositionFormSheet(position: position),
    );
    if (saved == null) return;
    if (position == null) {
      await _store.addPosition(saved);
    } else {
      await _store.updatePosition(position.code, saved);
    }
    if (mounted) setState(() {});
  }

  Future<void> _addTrade() async {
    final trade = await showModalBottomSheet<TradeRecord>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const TradeFormSheet(),
    );
    if (trade == null) return;
    await _store.addTrade(trade);
    if (mounted) setState(() {});
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  /// 用后端本地日线最近交易日收盘价批量刷新持仓最新价（非实时行情）。
  Future<void> _refreshQuotes() async {
    final codes = _store.account.positions
        .map((p) => p.code.trim())
        .where((c) => c.isNotEmpty)
        .toList();
    if (codes.isEmpty) {
      _toast('暂无持仓，请先新增持仓');
      return;
    }
    setState(() => _loadingQuotes = true);
    try {
      final api = ApiClient(
          baseUrl: widget.store.readString('server.baseUrl') ??
              ApiClient.defaultBaseUrl);
      final res = await api.get('/api/v1/analysis/market/quotes',
          query: {'codes': codes.join(',')},
          timeout: const Duration(seconds: 20));
      final data = res is Map ? Map<String, dynamic>.from(res) : <String, dynamic>{};
      final items = (data['items'] as Map?) ?? const {};
      final prices = <String, double>{};
      final names = <String, String>{};
      items.forEach((key, value) {
        if (value is! Map) return;
        final close = asDouble(value['close']);
        if (close <= 0) return;
        final code = key.toString();
        prices[code] = close;
        final name = value['name']?.toString() ?? '';
        if (name.isNotEmpty) names[code] = name;
      });
      final updated = await _store.updateLatestPrices(prices, names: names);
      final date = data['date']?.toString();
      if (!mounted) return;
      setState(() {});
      if (updated == 0) {
        _toast('本地日线里没找到这些持仓代码（请用 000001.SZ 或 000001 格式）');
      } else {
        final missing = codes.length - updated;
        _toast('已按 ${date ?? '最近交易日'} 本地收盘价更新 $updated 只持仓'
            '${missing > 0 ? '，$missing 只未匹配' : ''}（非实时行情）');
      }
    } catch (e) {
      _toast('刷新收盘价失败：${e.toString()}');
    } finally {
      if (mounted) setState(() => _loadingQuotes = false);
    }
  }

  Future<void> _exportData() async {
    final text = _store.exportJson();
    final controller = TextEditingController(text: text);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('导出资金数据'),
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('复制下面的 JSON 保存或备份；换机时用「导入」粘贴回来。',
                  style: TextStyle(fontSize: 12, color: AppColors.muted)),
              const SizedBox(height: 10),
              TextField(
                controller: controller,
                readOnly: true,
                maxLines: 12,
                style: const TextStyle(fontSize: 12, fontFamily: 'Menlo'),
                decoration: const InputDecoration(border: OutlineInputBorder()),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: text));
              Navigator.pop(ctx);
              _toast('已复制到剪贴板');
            },
            child: const Text('复制'),
          ),
          FilledButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('关闭')),
        ],
      ),
    );
    controller.dispose();
  }

  Future<void> _importData() async {
    final controller = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('导入资金数据'),
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('粘贴之前导出的 JSON。导入会覆盖当前账户、持仓与流水。',
                  style: TextStyle(fontSize: 12, color: AppColors.muted)),
              const SizedBox(height: 10),
              TextField(
                controller: controller,
                maxLines: 10,
                style: const TextStyle(fontSize: 12, fontFamily: 'Menlo'),
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  hintText: '{ "initialCash": 100000, ... }',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('导入并覆盖')),
        ],
      ),
    );
    final raw = controller.text;
    controller.dispose();
    if (confirmed != true) return;
    final ok = await _store.importJson(raw);
    if (mounted) setState(() {});
    _toast(ok ? '导入成功，已恢复账户与持仓' : '导入失败：不是有效的资金备份 JSON');
  }

  Future<void> _reset() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重置资金账户'),
        content: const Text('将清空本机所有持仓与交易流水，恢复到初始资金。此操作不可撤销。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('确认重置')),
        ],
      ),
    );
    if (confirmed != true) return;
    await _store.reset();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final account = _store.account;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const PageHeader(
            title: '资金管理',
            description: '本地记录本金、持仓与交易，盈亏只是为了复盘，不接券商、不需要登录。',
          ),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              SizedBox(
                  width: 160,
                  child: StatTile(label: '总资产', value: money(account.totalAssets))),
              SizedBox(
                  width: 160,
                  child: StatTile(label: '可用资金', value: money(account.cash))),
              SizedBox(
                  width: 160,
                  child: StatTile(label: '持仓市值', value: money(account.marketValue))),
              SizedBox(
                  width: 160,
                  child: StatTile(
                      label: '浮动盈亏',
                      value: money(account.floatingPnl),
                      color: _pnlColor(account.floatingPnl))),
              SizedBox(
                  width: 160,
                  child: StatTile(
                      label: '总收益率',
                      value: signedPct(account.totalReturnPct),
                      color: _pnlColor(account.totalReturnPct))),
            ],
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: '账户',
            subtitle: '初始资金 ${money(account.initialCash)} · 已实现盈亏 ${money(account.realizedPnl)}',
            action: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton.icon(
                  onPressed: _exportData,
                  icon: const Icon(Icons.upload_file_outlined, size: 16),
                  label: const Text('导出'),
                ),
                TextButton.icon(
                  onPressed: _importData,
                  icon: const Icon(Icons.download_outlined, size: 16),
                  label: const Text('导入'),
                ),
                TextButton.icon(
                  onPressed: _editAccount,
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: const Text('编辑'),
                ),
              ],
            ),
            children: [
              Row(
                children: [
                  Expanded(
                      child: Text('可用资金 ${money(account.cash)} 元',
                          style: const TextStyle(fontSize: 15))),
                  TextButton.icon(
                    onPressed: _reset,
                    icon: const Icon(Icons.restart_alt, size: 16),
                    label: const Text('重置账户'),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: '持仓',
            subtitle: '最新价可手工维护，也可用本地日线最近收盘价一键估值（非实时行情）',
            action: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton.icon(
                  onPressed: _loadingQuotes ? null : _refreshQuotes,
                  icon: _loadingQuotes
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.sync_outlined, size: 16),
                  label: Text(_loadingQuotes ? '估值中…' : '按收盘价估值'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: () => _editPosition(),
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('新增'),
                ),
              ],
            ),
            children: account.positions.isEmpty
                ? const [EmptyHint(text: '暂无持仓')]
                : [
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        columnSpacing: 18,
                        columns: const [
                          DataColumn(label: Text('代码')),
                          DataColumn(label: Text('名称')),
                          DataColumn(label: Text('股数')),
                          DataColumn(label: Text('成本价')),
                          DataColumn(label: Text('最新价')),
                          DataColumn(label: Text('止损价')),
                          DataColumn(label: Text('止盈价')),
                          DataColumn(label: Text('市值')),
                          DataColumn(label: Text('浮动盈亏')),
                          DataColumn(label: Text('操作')),
                        ],
                        rows: account.positions.map((p) {
                          return DataRow(cells: [
                            DataCell(
                              Text(p.code,
                                  style: const TextStyle(
                                      color: AppColors.primary,
                                      fontWeight: FontWeight.w600)),
                              onTap: () => openStockDetail(context,
                                  code: p.code,
                                  name: p.name,
                                  baseUrl: _serverUrl),
                            ),
                            DataCell(Text(p.name)),
                            DataCell(Text('${p.shares}')),
                            DataCell(Text(money(p.costPrice))),
                            DataCell(Text(money(p.lastPrice))),
                            DataCell(Text(
                                p.stopPrice > 0 ? money(p.stopPrice) : '—')),
                            DataCell(Text(
                                p.targetPrice > 0 ? money(p.targetPrice) : '—')),
                            DataCell(Text(money(p.marketValue))),
                            DataCell(Text(
                              money(p.floatingPnl),
                              style: TextStyle(color: _pnlColor(p.floatingPnl)),
                            )),
                            DataCell(Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: '编辑',
                                  icon: const Icon(Icons.edit_outlined, size: 16),
                                  onPressed: () => _editPosition(position: p),
                                ),
                                IconButton(
                                  tooltip: '删除',
                                  icon: const Icon(Icons.delete_outline, size: 16),
                                  onPressed: () async {
                                    await _store.removePosition(p.code);
                                    if (mounted) setState(() {});
                                  },
                                ),
                              ],
                            )),
                          ]);
                        }).toList(),
                      ),
                    ),
                  ],
          ),
          const SizedBox(height: 16),
          AfterCloseWatchCard(
            store: widget.store,
            positions: account.positions,
          ),
          const SizedBox(height: 16),
          PositionSizerCard(capital: account.totalAssets),
          const SizedBox(height: 16),
          SectionCard(
            title: '交易流水',
            subtitle: '买入会自动扣减可用资金并更新持仓；卖出自动回款。流水不删除。',
            action: FilledButton.icon(
              onPressed: _addTrade,
              icon: const Icon(Icons.add, size: 16),
              label: const Text('记一笔'),
            ),
            children: account.trades.isEmpty
                ? const [EmptyHint(text: '暂无交易记录')]
                : [
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        columnSpacing: 18,
                        columns: const [
                          DataColumn(label: Text('日期')),
                          DataColumn(label: Text('方向')),
                          DataColumn(label: Text('代码')),
                          DataColumn(label: Text('价格')),
                          DataColumn(label: Text('股数')),
                          DataColumn(label: Text('费用')),
                          DataColumn(label: Text('已实现盈亏')),
                          DataColumn(label: Text('备注')),
                        ],
                        rows: account.trades.map((t) {
                          return DataRow(cells: [
                            DataCell(Text(t.date)),
                            DataCell(Text(t.isBuy ? '买入' : '卖出',
                                style: TextStyle(
                                    color: t.isBuy ? AppColors.up : AppColors.down))),
                            DataCell(
                              Text('${t.code} ${t.name}',
                                  style: const TextStyle(color: AppColors.primary)),
                              onTap: () => openStockDetail(context,
                                  code: t.code,
                                  name: t.name,
                                  baseUrl: _serverUrl),
                            ),
                            DataCell(Text(money(t.price))),
                            DataCell(Text('${t.shares}')),
                            DataCell(Text(money(t.fee))),
                            DataCell(Text(
                              t.isBuy ? '—' : money(t.realizedPnl),
                              style: TextStyle(
                                  color: t.isBuy
                                      ? AppColors.muted
                                      : _pnlColor(t.realizedPnl)),
                            )),
                            DataCell(Text(t.note)),
                          ]);
                        }).toList(),
                      ),
                    ),
                  ],
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: '交易复盘',
            subtitle: '按已记录的卖出（平仓）笔数统计；不含持仓浮盈浮亏，费用为流水里填写的费用合计',
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  SizedBox(
                    width: 150,
                    child: StatTile(
                      label: '已平仓',
                      value: '${account.closedCount} 笔',
                    ),
                  ),
                  SizedBox(
                    width: 150,
                    child: StatTile(
                      label: '平仓胜率',
                      value: account.closedCount == 0
                          ? '—'
                          : '${account.winRatePct.toStringAsFixed(1)}%',
                      color: account.closedCount == 0
                          ? null
                          : (account.winRatePct >= 50
                              ? AppColors.up
                              : AppColors.down),
                    ),
                  ),
                  SizedBox(
                    width: 170,
                    child: StatTile(
                      label: '已实现盈亏',
                      value: '¥ ${money(account.realizedPnl)}',
                      color: _pnlColor(account.realizedPnl),
                    ),
                  ),
                  SizedBox(
                    width: 150,
                    child: StatTile(
                      label: '累计费用',
                      value: '¥ ${money(account.totalFees)}',
                    ),
                  ),
                ],
              ),
              if (account.monthlyRealized.isNotEmpty) ...[
                const SizedBox(height: 14),
                const Text('月度已实现盈亏',
                    style: TextStyle(fontSize: 11, color: AppColors.muted)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: account.monthlyRealized.entries.map((e) {
                    final color = _pnlColor(e.value);
                    return Container(
                      width: 136,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: color.withValues(alpha: 0.3)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(e.key,
                              style: const TextStyle(
                                  fontSize: 11, color: AppColors.muted)),
                          const SizedBox(height: 3),
                          Text(
                            '${e.value >= 0 ? '+' : ''}${money(e.value)}',
                            style: AppTheme.number.copyWith(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: color),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ],
            ],
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

class AccountFormSheet extends StatefulWidget {
  const AccountFormSheet({super.key, required this.account});

  final FundAccount account;

  @override
  State<AccountFormSheet> createState() => _AccountFormSheetState();
}

class _AccountFormSheetState extends State<AccountFormSheet> {
  final _initial = TextEditingController();
  final _cash = TextEditingController();

  @override
  void initState() {
    super.initState();
    _initial.text = '${widget.account.initialCash}';
    _cash.text = '${widget.account.cash}';
  }

  @override
  void dispose() {
    _initial.dispose();
    _cash.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _sheet(
      title: '编辑账户',
      child: Column(
        children: [
          TextField(
              controller: _initial,
              decoration: const InputDecoration(labelText: '初始资金（元）'),
              keyboardType: TextInputType.number),
          const SizedBox(height: 12),
          TextField(
              controller: _cash,
              decoration: const InputDecoration(labelText: '当前可用资金（元）'),
              keyboardType: TextInputType.number),
          const SizedBox(height: 8),
          const Text('修改可用资金不会改动流水；需要精确复盘请用“记一笔”。',
              style: TextStyle(fontSize: 11, color: AppColors.muted)),
        ],
      ),
      onSave: () => Navigator.pop(context, {
        'initialCash': double.tryParse(_initial.text) ?? 0,
        'cash': double.tryParse(_cash.text) ?? 0,
      }),
    );
  }
}

class PositionFormSheet extends StatefulWidget {
  const PositionFormSheet({super.key, this.position});

  final Position? position;

  @override
  State<PositionFormSheet> createState() => _PositionFormSheetState();
}

class _PositionFormSheetState extends State<PositionFormSheet> {
  final _code = TextEditingController();
  final _name = TextEditingController();
  final _shares = TextEditingController(text: '100');
  final _cost = TextEditingController(text: '0');
  final _last = TextEditingController(text: '0');
  final _stop = TextEditingController(text: '0');
  final _target = TextEditingController(text: '0');

  @override
  void initState() {
    super.initState();
    final p = widget.position;
    if (p != null) {
      _code.text = p.code;
      _name.text = p.name;
      _shares.text = '${p.shares}';
      _cost.text = '${p.costPrice}';
      _last.text = '${p.lastPrice}';
      _stop.text = '${p.stopPrice}';
      _target.text = '${p.targetPrice}';
    }
  }

  @override
  void dispose() {
    _code.dispose();
    _name.dispose();
    _shares.dispose();
    _cost.dispose();
    _last.dispose();
    _stop.dispose();
    _target.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _sheet(
      title: widget.position == null ? '新增持仓' : '编辑持仓',
      child: Column(
        children: [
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
                    controller: _shares,
                    decoration: const InputDecoration(labelText: '股数'),
                    keyboardType: TextInputType.number)),
            const SizedBox(width: 12),
            Expanded(
                child: TextField(
                    controller: _cost,
                    decoration: const InputDecoration(labelText: '成本价'),
                    keyboardType: TextInputType.number)),
            const SizedBox(width: 12),
            Expanded(
                child: TextField(
                    controller: _last,
                    decoration: const InputDecoration(labelText: '最新价'),
                    keyboardType: TextInputType.number)),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
                child: TextField(
                    controller: _stop,
                    decoration: const InputDecoration(
                        labelText: '止损价（0=不设）'),
                    keyboardType: TextInputType.number)),
            const SizedBox(width: 12),
            Expanded(
                child: TextField(
                    controller: _target,
                    decoration: const InputDecoration(
                        labelText: '止盈价（0=不设）'),
                    keyboardType: TextInputType.number)),
          ]),
        ],
      ),
      onSave: () {
        if (_code.text.trim().isEmpty) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('请填写代码')));
          return;
        }
        Navigator.pop(context, Position(
          code: _code.text.trim(),
          name: _name.text.trim(),
          shares: int.tryParse(_shares.text) ?? 0,
          costPrice: double.tryParse(_cost.text) ?? 0,
          lastPrice: double.tryParse(_last.text) ?? 0,
          stopPrice: double.tryParse(_stop.text) ?? 0,
          targetPrice: double.tryParse(_target.text) ?? 0,
        ));
      },
    );
  }
}

class TradeFormSheet extends StatefulWidget {
  const TradeFormSheet({super.key});

  @override
  State<TradeFormSheet> createState() => _TradeFormSheetState();
}

class _TradeFormSheetState extends State<TradeFormSheet> {
  final _code = TextEditingController();
  final _name = TextEditingController();
  final _date = TextEditingController(
      text: DateTime.now().toString().substring(0, 10));
  final _price = TextEditingController(text: '0');
  final _shares = TextEditingController(text: '100');
  final _fee = TextEditingController(text: '0');
  final _note = TextEditingController();
  String _type = 'buy';

  @override
  void dispose() {
    _code.dispose();
    _name.dispose();
    _date.dispose();
    _price.dispose();
    _shares.dispose();
    _fee.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _sheet(
      title: '记一笔交易',
      child: Column(
        children: [
          DropdownButtonFormField<String>(
            value: _type,
            decoration: const InputDecoration(labelText: '方向'),
            items: const [
              DropdownMenuItem(value: 'buy', child: Text('买入')),
              DropdownMenuItem(value: 'sell', child: Text('卖出')),
            ],
            onChanged: (v) => setState(() => _type = v ?? 'buy'),
          ),
          const SizedBox(height: 12),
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
                    controller: _date,
                    decoration: const InputDecoration(labelText: '日期'))),
            const SizedBox(width: 12),
            Expanded(
                child: TextField(
                    controller: _price,
                    decoration: const InputDecoration(labelText: '成交价'),
                    keyboardType: TextInputType.number)),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
                child: TextField(
                    controller: _shares,
                    decoration: const InputDecoration(labelText: '股数'),
                    keyboardType: TextInputType.number)),
            const SizedBox(width: 12),
            Expanded(
                child: TextField(
                    controller: _fee,
                    decoration: const InputDecoration(labelText: '费用'),
                    keyboardType: TextInputType.number)),
          ]),
          const SizedBox(height: 12),
          TextField(
              controller: _note,
              decoration: const InputDecoration(labelText: '备注')),
        ],
      ),
      onSave: () {
        if (_code.text.trim().isEmpty) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('请填写代码')));
          return;
        }
        final price = double.tryParse(_price.text) ?? 0;
        final shares = int.tryParse(_shares.text) ?? 0;
        final fee = double.tryParse(_fee.text) ?? 0;
        Navigator.pop(context, TradeRecord(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          type: _type,
          code: _code.text.trim(),
          name: _name.text.trim(),
          date: _date.text.trim(),
          price: price,
          shares: shares,
          fee: fee,
          realizedPnl: 0, // 由 FundStore 按持仓成本计算
          note: _note.text.trim(),
        ));
      },
    );
  }
}

/// 底部表单统一外壳。
Widget _sheet({
  required String title,
  required Widget child,
  required VoidCallback onSave,
}) {
  return Builder(builder: (context) {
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
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 16),
            child,
            const SizedBox(height: 20),
            FilledButton(onPressed: onSave, child: const Text('保存')),
          ],
        ),
      ),
    );
  });
}
