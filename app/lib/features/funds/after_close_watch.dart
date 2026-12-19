import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/app_theme.dart';
import '../../core/format.dart';
import '../../core/local_store.dart';
import '../../core/ui.dart';
import '../leaders/leaders_store.dart';
import '../limitup/limitup_store.dart';
import 'funds_models.dart';

/// 持仓止损/止盈价触发的机械提醒：只比较本地最近收盘价与用户自己设的价位。
List<String> positionPriceAlerts(Position p, double close) {
  final out = <String>[];
  if (close <= 0) return out;
  if (p.stopPrice > 0 && close <= p.stopPrice) {
    out.add('收盘 ${money(close)} 跌破止损价 ${money(p.stopPrice)}');
  }
  if (p.targetPrice > 0 && close >= p.targetPrice) {
    out.add('收盘 ${money(close)} 达到止盈价 ${money(p.targetPrice)}');
  }
  return out;
}

/// 盘后提醒卡片：把资金页持仓、打板观察池、龙头记录里的代码汇总起来，
/// 用后端本地日线最近收盘做一次体检（MA20 偏离 / 20 日回撤 / 涨跌停 / 止损止盈）。
class AfterCloseWatchCard extends StatefulWidget {
  const AfterCloseWatchCard({
    super.key,
    required this.store,
    required this.positions,
    this.api,
  });

  final LocalStore store;
  final List<Position> positions;

  /// 可注入测试用客户端；不传则按 store 里的服务地址新建。
  final ApiClient? api;

  @override
  State<AfterCloseWatchCard> createState() => _AfterCloseWatchCardState();
}

class _AfterCloseWatchCardState extends State<AfterCloseWatchCard> {
  bool _loading = false;
  bool _checked = false;
  String? _error;
  String? _date;
  String _note = '';
  Map<String, String> _sources = const {};
  Map<String, Map<String, dynamic>> _items = const {};

  Future<void> _run() async {
    final sources = <String, String>{};
    for (final p in widget.positions) {
      final code = p.code.trim();
      if (code.isNotEmpty) sources.putIfAbsent(code, () => '持仓');
    }
    try {
      final limit = LimitUpStore(widget.store);
      await limit.load();
      for (final item in limit.items) {
        final code = item.code.trim();
        if (!item.isDemo && code.isNotEmpty) {
          sources.putIfAbsent(code, () => '打板池');
        }
      }
      final leaders = LeadersStore(widget.store);
      await leaders.load();
      for (final item in leaders.items) {
        final code = item.code.trim();
        if (!item.isDemo && code.isNotEmpty) {
          sources.putIfAbsent(code, () => '龙头池');
        }
      }
    } catch (_) {
      // 本地池读取失败不影响持仓体检
    }
    if (!mounted) return;
    if (sources.isEmpty) {
      setState(() {
        _checked = true;
        _sources = const {};
        _items = const {};
        _date = null;
        _note = '';
        _error = null;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = widget.api ??
          ApiClient(
              baseUrl: widget.store.readString('server.baseUrl') ??
                  ApiClient.defaultBaseUrl);
      final res = await api.get('/api/v1/analysis/market/watch',
          query: {'codes': sources.keys.join(',')},
          timeout: const Duration(seconds: 30));
      final data = res is Map ? Map<String, dynamic>.from(res) : {};
      final raw = (data['items'] as Map?) ?? const {};
      final items = <String, Map<String, dynamic>>{};
      raw.forEach((key, value) {
        if (value is Map) {
          items[key.toString()] = Map<String, dynamic>.from(value);
        }
      });
      if (!mounted) return;
      setState(() {
        _sources = sources;
        _items = items;
        _date = data['date']?.toString();
        _note = data['note']?.toString() ?? '';
        _checked = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  double _closeFor(Position p) {
    final item = _items[p.code.trim()];
    final close = asDouble(item?['close']);
    return close > 0 ? close : p.lastPrice;
  }

  List<Widget> _alerts() {
    final rows = <Widget>[];
    void add(String label, List<String> texts, Color color) {
      for (final text in texts) {
        rows.add(Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: color.withValues(alpha: 0.35)),
          ),
          child: Row(
            children: [
              Icon(Icons.notifications_active_outlined, size: 15, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text('$label：$text',
                    style: TextStyle(fontSize: 12, color: color, height: 1.4)),
              ),
            ],
          ),
        ));
      }
    }

    for (final p in widget.positions) {
      final close = _closeFor(p);
      final label = '${p.code}${p.name.isEmpty ? '' : ' ${p.name}'}';
      add(label, positionPriceAlerts(p, close), AppColors.down);
      final item = _items[p.code.trim()];
      final signals = ((item?['signals'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList();
      if (signals.isNotEmpty) add(label, signals, AppColors.warn);
      // 用户手工填的最新价与最近收盘不一致时提示
      if (item != null &&
          close > 0 &&
          p.lastPrice > 0 &&
          (p.lastPrice - close).abs() > 0.005) {
        add(
          label,
          [
            '最新价 ${money(p.lastPrice)} 与最近收盘 ${money(close)} 不一致，可点「按收盘价估值」同步',
          ],
          AppColors.info,
        );
      }
    }
    _sources.forEach((code, source) {
      if (source == '持仓') return;
      final item = _items[code];
      if (item == null) return;
      final signals = ((item['signals'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList();
      if (signals.isEmpty) return;
      final name = item['name']?.toString() ?? '';
      add('$source $code${name.isEmpty ? '' : ' $name'}', signals, AppColors.warn);
    });
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final alerts = _buildAlerts();
    return SectionCard(
      title: '盘后提醒',
      subtitle: '汇总持仓与打板池/龙头池记录，用本地日线最近收盘体检（MA20 偏离 / 20 日回撤 / 涨跌停 / 止损止盈）；非实时，仅陈述事实',
      action: FilledButton.icon(
        onPressed: _loading ? null : _run,
        icon: _loading
            ? const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.fact_check_outlined, size: 16),
        label: Text(_loading
            ? '检查中…'
            : _checked
                ? '重新检查'
                : '盘后检查'),
      ),
      children: [
        if (_error != null)
          NoticeBanner(text: '检查失败：$_error', color: AppColors.down),
        if (!_checked && _error == null)
          const Text(
            '点击右上角「盘后检查」：把持仓代码、打板观察池和龙头记录里非示例的代码一起送到后端，'
            '按本地日线最近交易日收盘计算涨跌停、MA20 偏离、20 日回撤与 5 日涨幅，并对照你填的止损价/止盈价。',
            style: TextStyle(fontSize: 12, color: AppColors.muted, height: 1.5),
          ),
        if (_checked && _sources.isEmpty)
          const EmptyHint(text: '暂无持仓或自选池记录可检查'),
        if (_checked && _sources.isNotEmpty) ...[
          if (_date != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text('数据日期：$_date · ${_note.isEmpty ? '本地日线，非实时' : _note}',
                  style: const TextStyle(fontSize: 11, color: AppColors.muted)),
            ),
          if (alerts.isEmpty)
            const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: Text('未触发机械提醒（止损/止盈价未触及，也没有涨跌停或跌破 MA20 等信号）。',
                  style: TextStyle(fontSize: 12, color: AppColors.muted)),
            )
          else
            ...alerts,
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columnSpacing: 18,
              columns: const [
                DataColumn(label: Text('来源')),
                DataColumn(label: Text('代码')),
                DataColumn(label: Text('名称')),
                DataColumn(label: Text('收盘')),
                DataColumn(label: Text('涨跌')),
                DataColumn(label: Text('MA20偏离')),
                DataColumn(label: Text('20日回撤')),
                DataColumn(label: Text('信号')),
              ],
              rows: _sources.entries.map((entry) {
                final code = entry.key;
                final item = _items[code];
                if (item == null) {
                  return DataRow(cells: [
                    DataCell(Text(entry.value)),
                    DataCell(Text(code)),
                    const DataCell(Text('—')),
                    const DataCell(Text('—')),
                    const DataCell(Text('—')),
                    const DataCell(Text('—')),
                    const DataCell(Text('—')),
                    const DataCell(Text('本地日线未找到')),
                  ]);
                }
                final pct = asDouble(item['pct_chg']);
                final vsMa = item['vs_ma20_pct'] == null
                    ? null
                    : asDouble(item['vs_ma20_pct']);
                final signals = ((item['signals'] as List?) ?? const [])
                    .map((e) => e.toString())
                    .join('、');
                return DataRow(cells: [
                  DataCell(Text(entry.value)),
                  DataCell(Text(code)),
                  DataCell(Text(item['name']?.toString() ?? '')),
                  DataCell(Text(money(asDouble(item['close'])))),
                  DataCell(Text(signedPct(pct),
                      style: TextStyle(
                          color: pct >= 0 ? AppColors.up : AppColors.down))),
                  DataCell(Text(
                    vsMa == null
                        ? '—'
                        : '${vsMa >= 0 ? '+' : ''}${vsMa.toStringAsFixed(1)}%',
                    style: TextStyle(
                      color: vsMa == null
                          ? AppColors.muted
                          : (vsMa >= 0 ? AppColors.up : AppColors.down),
                    ),
                  )),
                  DataCell(Text('${asDouble(item['drawdown20_pct']).toStringAsFixed(1)}%')),
                  DataCell(Text(signals.isEmpty ? '—' : signals)),
                ]);
              }).toList(),
            ),
          ),
        ],
      ],
    );
  }

  List<Widget> _buildAlerts() {
    if (!_checked) return const [];
    return _alerts();
  }
}
