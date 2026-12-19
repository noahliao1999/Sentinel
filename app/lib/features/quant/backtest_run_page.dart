import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/app_theme.dart';
import '../../core/format.dart';
import '../../core/ui.dart';
import 'quant_models.dart';
import 'quant_repository.dart';
import 'report_page.dart';

/// 回测运行页：进入即提交后台任务，实时打印过程日志（信号、买卖价格、风控），
/// 完成后给出摘要并进入完整报告。日志每秒轮询一次。
class BacktestRunPage extends StatefulWidget {
  const BacktestRunPage({
    super.key,
    required this.api,
    required this.start,
    required this.end,
    required this.params,
  });

  final ApiClient api;
  final String start;
  final String end;
  final Map<String, dynamic> params;

  @override
  State<BacktestRunPage> createState() => _BacktestRunPageState();
}

class _BacktestRunPageState extends State<BacktestRunPage> {
  late final QuantRepository _repo;
  final _scrollController = ScrollController();

  Timer? _timer;
  String? _taskId;
  String _status = 'pending';
  int _done = 0;
  int _total = 0;
  String _message = '正在提交回测任务…';
  List<String> _logs = const [];
  String? _error;
  BacktestReport? _report;
  int _lastLogCount = 0;
  bool _starting = true;

  @override
  void initState() {
    super.initState();
    _repo = QuantRepository(widget.api);
    _start();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() {
      _starting = true;
      _error = null;
      _status = 'pending';
      _taskId = null;
      _logs = const [];
      _lastLogCount = 0;
      _done = 0;
      _total = 0;
      _report = null;
      _message = '正在提交回测任务…';
    });
    try {
      final id = await _repo.startBacktest(
        start: widget.start,
        end: widget.end,
        params: widget.params,
      );
      if (!mounted) return;
      setState(() {
        _starting = false;
        _taskId = id;
        _status = 'running';
        _message = '任务已提交，正在准备…';
      });
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) => _poll());
      _poll();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _status = 'error';
        _error = e.toString();
        _message = '提交失败';
      });
    }
  }

  Future<void> _poll() async {
    final id = _taskId;
    if (id == null) return;
    try {
      final s = await _repo.backtestStatus(id);
      if (!mounted) return;
      final status = s['status']?.toString() ?? '';
      final logs = ((s['logs'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(growable: false);
      final message = s['message']?.toString() ?? '';
      final reportReady = s['has_report'] == true;

      setState(() {
        _status = status;
        _logs = logs;
        _done = asInt(s['done']);
        _total = asInt(s['total']);
        _message = message;
      });
      if (logs.length != _lastLogCount) {
        _lastLogCount = logs.length;
        _scrollToBottom();
      }

      if (status == 'done' && _report == null && reportReady) {
        _timer?.cancel();
        final report = await _repo.backtestReport(id);
        if (!mounted) return;
        setState(() => _report = report);
      } else if (status == 'error') {
        _timer?.cancel();
        setState(() => _error = s['error']?.toString() ?? message);
      }
    } catch (_) {
      // 单次轮询失败不终止页面，下一秒继续
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final running =
        _starting || _status == 'pending' || _status == 'running';
    return Scaffold(
      appBar: AppBar(
        title: const Text('回测运行'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(child: _statusChip(running)),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '${widget.start} ~ ${widget.end}',
              style: AppTheme.number.copyWith(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.inkSoft,
              ),
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                minHeight: 6,
                value: _total > 0
                    ? _done / _total
                    : (_status == 'done' ? 1 : null),
                backgroundColor: AppColors.surfaceAlt,
                color: AppColors.primary,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    _message,
                    style: const TextStyle(
                        fontSize: 12, color: AppColors.inkSoft),
                  ),
                ),
                if (_total > 0)
                  Text(
                    '$_done/$_total',
                    style: AppTheme.number
                        .copyWith(fontSize: 12, color: AppColors.muted),
                  ),
              ],
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              NoticeBanner(text: _error!, color: AppColors.up),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: _start,
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('重新运行'),
                ),
              ),
            ],
            const SizedBox(height: 14),
            Expanded(child: _logPanel()),
            if (_report != null) ...[
              const SizedBox(height: 14),
              _resultSummary(_report!),
            ],
          ],
        ),
      ),
    );
  }

  Widget _statusChip(bool running) {
    final String text;
    final Color color;
    if (_status == 'done') {
      text = '已完成';
      color = AppColors.down;
    } else if (_status == 'error') {
      text = '失败';
      color = AppColors.up;
    } else if (running) {
      text = '运行中';
      color = AppColors.primary;
    } else {
      text = '等待中';
      color = AppColors.muted;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        text,
        style: TextStyle(
            fontSize: 11, fontWeight: FontWeight.w600, color: color),
      ),
    );
  }

  Widget _logPanel() {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.canvas,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            child: Row(
              children: [
                const Icon(Icons.terminal, size: 15, color: AppColors.primary),
                const SizedBox(width: 8),
                const Text(
                  '实时日志',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink),
                ),
                const SizedBox(width: 10),
                if (_status == 'running' && !_starting)
                  const SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: AppColors.primary),
                  ),
                const Spacer(),
                Text(
                  '${_logs.length} 条',
                  style: AppTheme.number
                      .copyWith(fontSize: 11, color: AppColors.muted),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: AppColors.line),
          Expanded(
            child: _logs.isEmpty
                ? Center(
                    child: Text(
                      _starting ? '等待任务提交…' : '等待日志…',
                      style: const TextStyle(
                          fontSize: 12, color: AppColors.muted),
                    ),
                  )
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.all(12),
                    itemCount: _logs.length,
                    itemBuilder: (_, i) {
                      final line = _logs[i];
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: SelectableText(
                          line,
                          style: TextStyle(
                            fontFamily: 'Menlo',
                            fontFamilyFallback: const ['monospace', 'Courier'],
                            fontSize: 12,
                            height: 1.6,
                            color: _logColor(line),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Color _logColor(String line) {
    if (line.contains('回测完成') ||
        line.contains('开始回测') ||
        line.contains('策略参数')) {
      return AppColors.primary;
    }
    if (line.contains(' 买入 ')) return AppColors.info;
    if (line.contains('止盈')) return AppColors.up;
    if (line.contains('止损')) return AppColors.down;
    if (line.contains('已模拟')) return AppColors.muted;
    return AppColors.inkSoft;
  }

  Widget _resultSummary(BacktestReport report) {
    final m = report.metrics;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 22,
              runSpacing: 8,
              children: [
                _metric('总收益率', signedPct(m.totalReturnPct),
                    m.totalReturnPct >= 0 ? AppColors.up : AppColors.down),
                _metric('胜率', '${m.winRatePct.toStringAsFixed(1)}%',
                    AppColors.ink),
                _metric('最大回撤', '${m.maxDrawdownPct.toStringAsFixed(2)}%',
                    AppColors.down),
                _metric('交易笔数', '${m.tradeCount}', AppColors.ink),
              ],
            ),
          ),
          const SizedBox(width: 12),
          FilledButton.icon(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => ReportPage(
                  report: report,
                  api: widget.api,
                  start: widget.start,
                  end: widget.end,
                  params: widget.params,
                ),
              ),
            ),
            icon: const Icon(Icons.bar_chart, size: 16),
            label: const Text('查看回测报告'),
          ),
        ],
      ),
    );
  }

  Widget _metric(String label, String value, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: const TextStyle(fontSize: 10, color: AppColors.muted)),
        const SizedBox(height: 3),
        Text(
          value,
          style: AppTheme.number
              .copyWith(fontSize: 16, fontWeight: FontWeight.w700, color: color),
        ),
      ],
    );
  }
}
