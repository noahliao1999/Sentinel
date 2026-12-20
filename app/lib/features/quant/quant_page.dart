import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/app_theme.dart';
import '../../core/format.dart';
import '../../core/local_store.dart';
import '../../core/ui.dart';
import 'backtest_run_page.dart';
import 'odds_page.dart';
import 'quant_models.dart';
import 'quant_repository.dart';

class QuantPage extends StatefulWidget {
  const QuantPage({
    super.key,
    required this.store,
    this.onOpenSettings,
    this.onOpenData,
  });

  final LocalStore store;

  /// 跳转到设置模块的「服务配置」「数据管理」。
  final VoidCallback? onOpenSettings;
  final VoidCallback? onOpenData;

  @override
  State<QuantPage> createState() => _QuantPageState();
}

class _QuantPageState extends State<QuantPage> {
  late final ApiClient _api;
  late final QuantRepository _repo;

  final _startController = TextEditingController();
  final _endController = TextEditingController();
  final Map<StrategyField, TextEditingController> _fieldControllers = {};

  DataSummary? _summary;
  List<StrategyGroup> _groups = [];

  String? _error;
  String _message = '';
  bool _busy = false;
  bool _connected = false;

  @override
  void initState() {
    super.initState();
    _api = ApiClient(
        baseUrl: widget.store.readString('server.baseUrl') ??
            ApiClient.defaultBaseUrl);
    _repo = QuantRepository(_api);
    final now = DateTime.now();
    _startController.text = _date(now.subtract(const Duration(days: 365)));
    _endController.text = _date(now);
    _load();
  }

  @override
  void dispose() {
    _startController.dispose();
    _endController.dispose();
    for (final controller in _fieldControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  String _date(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _load() async {
    setState(() => _busy = true);
    final errors = <String>[];
    var connected = false;
    try {
      _summary = await _repo.dataSummary();
      connected = true;
    } catch (e) {
      errors.add('数据状态：$e');
    }
    if (connected) {
      try {
        _groups = await _repo.strategyParams();
      } catch (e) {
        errors.add('策略参数：$e');
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _connected = connected;
      _error = errors.isEmpty ? null : errors.join('\n');
      if (errors.isEmpty) _message = '已连接服务，可以开始回测。';
    });
  }

  void _openBacktest() {
    if (_groups.isEmpty) {
      setState(() => _error = '策略参数未加载，请先检查服务连接');
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => BacktestRunPage(
          api: _api,
          start: _startController.text.trim(),
          end: _endController.text.trim(),
          params: buildParams(_groups),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Expanded(
                child: PageHeader(
                  title: '量化回测',
                  description: '复用 H5 同一套后端接口。系统只做筛选与验证，买卖由你决定。',
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: _connectionButton(),
              ),
            ],
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: NoticeBanner(text: _error!, color: AppColors.up),
            ),
          if (_message.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: NoticeBanner(
                text: _message,
                color: AppColors.down,
              ),
            ),
          _dataSummaryBar(),
          const SizedBox(height: 16),
          SectionCard(
            title: '① 策略参数',
            subtitle: '每项都配了大白话说明，只改数字即可；默认值来自需求文档',
            children: _groups.isEmpty
                ? const [EmptyHint(text: '尚未加载参数，请先确认服务地址')]
                : [
                    ..._groups.expand((group) => [
                          Text(group.name,
                              style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.primary)),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 14,
                            runSpacing: 12,
                            children: group.fields
                                .map((f) => _fieldInput(f))
                                .toList(),
                          ),
                          const SizedBox(height: 16),
                        ]),
                  ],
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: '② 运行回测',
            subtitle: '进入独立运行页实时看日志：发现信号、买卖价格、风控动作',
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _startController,
                      decoration: const InputDecoration(labelText: '开始日期'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _endController,
                      decoration: const InputDecoration(labelText: '结束日期'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  onPressed: _busy ? null : _openBacktest,
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('开始回测'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: '③ 出手胜率',
            subtitle: '看今日符合策略的票，历史上同类信号赢面多大；与回测互补',
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => OddsPage(api: _api, groups: _groups),
                    ),
                  ),
                  icon: const Icon(Icons.insights, size: 18),
                  label: const Text('查看出手胜率'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _dataSummaryBar() {
    final s = _summary;
    final hasData = s?.hasData ?? false;
    final title = hasData
        ? '本地行情数据 ${s!.start ?? ''} ~ ${s.end ?? ''}'
        : '还没有本地行情数据';
    final detail = hasData
        ? '${s!.years.length} 个年份 · ${thousands(s.tradingDays)} 个交易日 · '
            '${thousands(s.stocks)} 只股票 · ${countLabel(s.rows)}条 · ${fileSize(s.sizeBytes)}'
        : '回测和出手胜率都要先拉一次历史数据（只需拉一次，之后自动增量）';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: hasData
              ? AppColors.line
              : AppColors.warn.withValues(alpha: 0.45),
        ),
      ),
      child: Row(
        children: [
          Icon(
            hasData ? Icons.storage_outlined : Icons.storage_rounded,
            size: 18,
            color: hasData ? AppColors.primary : AppColors.warn,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  detail,
                  style: const TextStyle(fontSize: 11, color: AppColors.muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          OutlinedButton.icon(
            onPressed: _busy ? null : widget.onOpenData,
            icon: const Icon(Icons.tune, size: 15),
            label: Text(hasData ? '数据管理' : '拉取数据'),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.inkSoft,
              side: const BorderSide(color: AppColors.lineStrong),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              textStyle:
                  const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _connectionButton() {
    final host = Uri.tryParse(_api.baseUrl)?.authority ?? _api.baseUrl;
    final color = _connected ? AppColors.down : AppColors.up;
    return OutlinedButton.icon(
      onPressed: _busy ? null : widget.onOpenSettings,
      icon: Icon(
        _connected ? Icons.cloud_done_outlined : Icons.cloud_off_outlined,
        size: 16,
        color: color,
      ),
      label: Text(_connected ? '已连接 $host · 设置' : '未连接 · 连接设置'),
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.inkSoft,
        side: const BorderSide(color: AppColors.lineStrong),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }

  Widget _fieldInput(StrategyField field) {
    if (field.type == 'bool') {
      return SizedBox(
        width: 280,
        child: SwitchListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          title: Text(field.label, style: const TextStyle(fontSize: 12)),
          value: field.value == true,
          onChanged: (v) => setState(() => field.value = v),
        ),
      );
    }
    final controller = _fieldControllers.putIfAbsent(
        field, () => TextEditingController(text: '${field.value}'));
    return SizedBox(
      width: 280,
      child: TextField(
        controller: controller,
        decoration: InputDecoration(labelText: field.label),
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        onChanged: (v) {
          final n = double.tryParse(v);
          if (n != null) field.value = field.type == 'int' ? n.toInt() : n;
        },
      ),
    );
  }
}
