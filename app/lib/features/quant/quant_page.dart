import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/app_theme.dart';
import '../../core/local_store.dart';
import '../../core/ui.dart';
import 'odds_page.dart';
import 'quant_models.dart';
import 'quant_repository.dart';
import 'report_page.dart';

class QuantPage extends StatefulWidget {
  const QuantPage({super.key, required this.store});

  final LocalStore store;

  @override
  State<QuantPage> createState() => _QuantPageState();
}

class _QuantPageState extends State<QuantPage> {
  late final ApiClient _api;
  late final QuantRepository _repo;

  final _tokenController = TextEditingController();
  final _startController = TextEditingController();
  final _endController = TextEditingController();
  final Map<StrategyField, TextEditingController> _fieldControllers = {};

  List<int> _availableYears = [];
  List<StrategyGroup> _groups = [];
  int _years = 1;

  String? _error;
  String _message = '';
  bool _busy = false;
  bool _connected = false;
  String? _pullTaskId;
  String? _backtestTaskId;
  Timer? _timer;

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
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
    _load();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _tokenController.dispose();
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
      final token = await _repo.getToken();
      _tokenController.text = token;
      connected = true;
    } catch (e) {
      errors.add('服务连接：$e');
    }
    if (connected) {
      try {
        _availableYears = await _repo.dataStatus();
      } catch (e) {
        errors.add('数据状态：$e');
      }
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

  Future<void> _run(Future<void> Function() action, {String? okMessage}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (okMessage != null) _message = okMessage;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _clearToken() async {
    await _repo.clearToken();
    _tokenController.clear();
  }

  Future<void> _openSettings() async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _ConnectionDialog(
        initialUrl: _api.baseUrl,
        initialToken: _tokenController.text,
        onSave: _applyConnection,
        onClearToken: _clearToken,
      ),
    );
    if (!mounted || saved != true) return;
    setState(() => _message = '连接设置已保存。');
    await _load();
  }

  Future<void> _applyConnection(String url, String token) async {
    await widget.store.writeString('server.baseUrl', url);
    _api.baseUrl = url;
    await _repo.saveToken(token);
    _tokenController.text = token;
  }

  Future<void> _pull() {
    final token = _tokenController.text.trim();
    if (token.isEmpty) {
      setState(() => _error = '还没有填 Tushare Token，请点右上角「连接设置」填好再来');
      return Future.value();
    }
    return _run(() async {
      _pullTaskId = await _repo.startPull(token: token, years: _years);
      _message = '数据拉取任务已提交，正在后台执行…';
    });
  }

  Future<void> _startBacktest() {
    if (_groups.isEmpty) {
      setState(() => _error = '策略参数未加载，请先检查服务连接');
      return Future.value();
    }
    final start = _startController.text.trim();
    final end = _endController.text.trim();
    return _run(() async {
      _backtestTaskId = await _repo.startBacktest(
        start: start,
        end: end,
        params: buildParams(_groups),
      );
      _message = '回测任务已提交，正在逐日模拟…';
    });
  }

  void _poll() {
    if (_pullTaskId != null) {
      _repo.pullStatus(_pullTaskId!).then((status) {
        if (!mounted) return;
        final s = status['status']?.toString();
        if (s == 'done' || s == 'error') {
          _pullTaskId = null;
          _message = status['message']?.toString() ?? '拉取结束';
          if (s == 'error') _error = status['error']?.toString();
          _loadDataStatus();
        } else if (s == 'running') {
          setState(() =>
              _message = '拉取中 ${status['done']}/${status['total']} · ${status['message']}');
        }
      }).catchError((e) {
        if (mounted) setState(() => _error = e.toString());
      });
    }
    if (_backtestTaskId != null) {
      _repo.backtestStatus(_backtestTaskId!).then((status) async {
        final s = status['status']?.toString();
        if (s == 'done') {
          final id = _backtestTaskId!;
          _backtestTaskId = null;
          final report = await _repo.backtestReport(id);
          if (!mounted) return;
          Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => ReportPage(report: report)));
        } else if (s == 'error') {
          _backtestTaskId = null;
          if (!mounted) return;
          setState(() {
            _error = status['error']?.toString() ?? '回测失败';
            _message = '';
          });
        } else if (s == 'running' && mounted) {
          setState(() => _message =
              '回测中 ${status['done']}/${status['total']} · ${status['message']}');
        }
      }).catchError((e) {
        if (mounted) setState(() => _error = e.toString());
      });
    }
  }

  Future<void> _loadDataStatus() async {
    try {
      final years = await _repo.dataStatus();
      if (mounted) setState(() => _availableYears = years);
    } catch (_) {
      // 拉取完成后的刷新失败不影响主流程
    }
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
          SectionCard(
            title: '① 拉取历史数据',
            subtitle: _availableYears.isEmpty
                ? '本机还没有日线数据'
                : '已有年份：${_availableYears.join('、')}',
            children: [
              Wrap(
                spacing: 10,
                children: [1, 3, 5, 10].map((year) {
                  return ChoiceChip(
                    label: Text('$year 年'),
                    selected: _years == year,
                    onSelected: (_) => setState(() => _years = year),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  onPressed: _busy || _pullTaskId != null ? null : _pull,
                  icon: const Icon(Icons.download),
                  label: const Text('开始拉取'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: '② 策略参数',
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
            title: '③ 运行回测',
            subtitle: '用历史数据逐日模拟，先看能不能赚钱，再考虑实盘',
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
                  onPressed: _busy || _backtestTaskId != null ? null : _startBacktest,
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('开始回测'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SectionCard(
            title: '④ 出手胜率',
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

  Widget _connectionButton() {
    final host = Uri.tryParse(_api.baseUrl)?.authority ?? _api.baseUrl;
    final color = _connected ? AppColors.down : AppColors.up;
    return OutlinedButton.icon(
      onPressed: _busy ? null : _openSettings,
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

/// 连接设置弹窗：服务地址和 Token 是一次性配置，收在右上角按钮里。
class _ConnectionDialog extends StatefulWidget {
  const _ConnectionDialog({
    required this.initialUrl,
    required this.initialToken,
    required this.onSave,
    required this.onClearToken,
  });

  final String initialUrl;
  final String initialToken;
  final Future<void> Function(String url, String token) onSave;
  final Future<void> Function() onClearToken;

  @override
  State<_ConnectionDialog> createState() => _ConnectionDialogState();
}

class _ConnectionDialogState extends State<_ConnectionDialog> {
  late final TextEditingController _urlController;
  late final TextEditingController _tokenController;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: widget.initialUrl);
    _tokenController = TextEditingController(text: widget.initialToken);
  }

  @override
  void dispose() {
    _urlController.dispose();
    _tokenController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final url = _urlController.text.trim();
    if (url.isEmpty) {
      setState(() => _error = '服务地址不能为空');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSave(url, _tokenController.text.trim());
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _clear() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onClearToken();
      if (!mounted) return;
      _tokenController.clear();
      setState(() => _busy = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('连接设置'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              '服务地址和 Token 只需配置一次，之后会自动记住。\n'
              'Token 只保存在运行服务的这台电脑上，不会上传。',
              style: TextStyle(fontSize: 12, color: AppColors.muted, height: 1.5),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _urlController,
              decoration: const InputDecoration(
                labelText: '服务地址',
                helperText: '桌面端默认 http://127.0.0.1:8002',
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _tokenController,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Tushare Token',
                helperText: '只用于拉数据',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!,
                  style: const TextStyle(fontSize: 12, color: AppColors.up)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : _clear,
          child: const Text('清除 Token'),
        ),
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: const Text('保存并连接'),
        ),
      ],
    );
  }
}
