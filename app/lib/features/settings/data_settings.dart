import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../core/format.dart';
import '../../core/ui.dart';
import '../quant/quant_models.dart';
import 'settings_repository.dart';
import 'settings_widgets.dart';

/// 数据管理：本地日线概况、按年限/自定义区间补拉、缓存清理。
/// 拉取进度来自后端后台任务；Token 沿用 Tushare 配置中保存的，不再重复填写。
class DataSettingsSection extends StatefulWidget {
  const DataSettingsSection({
    super.key,
    required this.repository,
    required this.overview,
    required this.onRefresh,
    required this.onJumpToTushare,
  });

  final SettingsRepository repository;
  final SettingsOverview overview;
  final Future<void> Function() onRefresh;
  final VoidCallback onJumpToTushare;

  @override
  State<DataSettingsSection> createState() => _DataSettingsSectionState();
}

class _DataSettingsSectionState extends State<DataSettingsSection> {
  final _start = TextEditingController();
  final _end = TextEditingController();
  int _years = 1;
  bool _custom = false;
  bool _starting = false;
  bool _polling = false;
  bool _clearing = false;
  String? _taskId;
  Map<String, dynamic>? _task;
  String? _error;
  String? _message;
  String? _cacheError;
  String? _cacheMessage;
  Timer? _timer;

  DataSummary get _summary => widget.overview.data;
  bool get _tokenReady => widget.overview.tushare.configured;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _start.text = _fmt(now.subtract(const Duration(days: 365)));
    _end.text = _fmt(now);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _start.dispose();
    _end.dispose();
    super.dispose();
  }

  String _fmt(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  bool _validDate(String s) => RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(s);

  Future<void> _startPull() async {
    if (!_tokenReady) {
      setState(() => _error = '尚未配置 Tushare Token，请先到「Tushare 配置」保存');
      return;
    }
    String? start;
    String? end;
    if (_custom) {
      start = _start.text.trim();
      end = _end.text.trim();
      if (!_validDate(start) || !_validDate(end)) {
        setState(() => _error = '自定义区间日期格式应为 YYYY-MM-DD');
        return;
      }
      if (start.compareTo(end) > 0) {
        setState(() => _error = '开始日期不能晚于结束日期');
        return;
      }
    }
    setState(() {
      _starting = true;
      _error = null;
      _message = null;
      _task = null;
    });
    try {
      final id = await widget.repository
          .startPull(years: _custom ? null : _years, start: start, end: end);
      if (!mounted) return;
      setState(() {
        _starting = false;
        _taskId = id;
        _message = '补拉任务已提交，正在后台执行…';
      });
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _poll() async {
    final id = _taskId;
    if (id == null || _polling) return;
    _polling = true;
    try {
      final status = await widget.repository.pullStatus(id);
      if (!mounted) return;
      final s = status['status']?.toString();
      setState(() => _task = status);
      if (s == 'done' || s == 'error') {
        _timer?.cancel();
        _timer = null;
        setState(() {
          _taskId = null;
          _message = status['message']?.toString() ?? '拉取结束';
          if (s == 'error') {
            _error = status['error']?.toString() ?? '拉取失败';
          }
        });
        await widget.onRefresh();
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      _polling = false;
    }
  }

  Future<void> _clearCache() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清理缓存'),
        content: const Text(
            '将清理打板榜单缓存与内存缓存，下次访问会自动重新获取；不会删除本地日线、拉取清单与配置。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('清理')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      _clearing = true;
      _cacheError = null;
      _cacheMessage = null;
    });
    try {
      final r = await widget.repository.clearCache();
      if (!mounted) return;
      setState(() {
        _clearing = false;
        _cacheMessage = r.message;
      });
      await widget.onRefresh();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _clearing = false;
        _cacheError = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _summary;
    final cache = widget.overview.cache;
    final task = _task;
    final taskStatus = task?['status']?.toString();
    final running = _taskId != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCard(
          title: '本地行情数据',
          subtitle: '所有模块共用这一份本地真实日线（数据目录下 daily_*.parquet）；不是实时行情。',
          action: IconButton(
            tooltip: '刷新数据状态',
            onPressed: widget.onRefresh,
            icon: const Icon(Icons.refresh, size: 18, color: AppColors.muted),
          ),
          children: [
            if (!s.hasData)
              const EmptyHint(
                  text: '本机还没有历史数据，在下方「补拉历史数据」拉取一次即可',
                  icon: Icons.storage_outlined)
            else ...[
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  _stat('覆盖区间', '${s.start ?? '—'} ~ ${s.end ?? '—'}'),
                  _stat('年份', '${s.years.length} 个'),
                  _stat('交易日', thousands(s.tradingDays)),
                  _stat('股票数', thousands(s.stocks)),
                  _stat('记录数', countLabel(s.rows)),
                  _stat('占用空间', fileSize(s.sizeBytes)),
                ],
              ),
              const SizedBox(height: 14),
              _yearTable(s.files),
            ],
            if (widget.overview.service.dataDir.isNotEmpty) ...[
              const SizedBox(height: 10),
              SettingsKv(
                  label: '数据目录',
                  value: widget.overview.service.dataDir,
                  mono: true),
            ],
          ],
        ),
        const SizedBox(height: 16),
        SectionCard(
          title: '补拉历史数据',
          subtitle: '只需拉一次；已拉过的交易日会自动跳过，只补缺的部分。Token 沿用「Tushare 配置」中保存的 Token。',
          action: SettingsStatusChip(
            ok: _tokenReady,
            okLabel: 'Token 已就绪',
            badLabel: '缺 Token',
          ),
          children: [
            if (!_tokenReady) ...[
              Row(
                children: [
                  const Expanded(
                    child: NoticeBanner(
                      text: '尚未保存 Tushare Token，无法拉取历史数据。',
                      color: AppColors.warn,
                    ),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton(
                    onPressed: widget.onJumpToTushare,
                    child: const Text('去配置 Tushare'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final y in const [1, 3, 5, 10])
                  ChoiceChip(
                    label: Text('$y 年'),
                    selected: !_custom && _years == y,
                    onSelected: (running || _starting)
                        ? null
                        : (_) => setState(() {
                              _custom = false;
                              _years = y;
                            }),
                  ),
                ChoiceChip(
                  label: const Text('自定义区间'),
                  selected: _custom,
                  onSelected: (running || _starting)
                      ? null
                      : (_) => setState(() => _custom = true),
                ),
              ],
            ),
            if (_custom) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: SettingsField('开始日期', _start,
                        hint: 'YYYY-MM-DD', enabled: !running && !_starting),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SettingsField('结束日期', _end,
                        hint: 'YYYY-MM-DD', enabled: !running && !_starting),
                  ),
                ],
              ),
            ] else
              const SizedBox(height: 12),
            if (running) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LinearProgressIndicator(
                      value: (taskStatus == 'running' &&
                              asInt(task?['total']) > 0)
                          ? (asInt(task?['done']) / asInt(task?['total']))
                              .clamp(0.0, 1.0)
                          : null,
                      minHeight: 4,
                      backgroundColor: AppColors.line,
                      color: AppColors.primary,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      task?['message']?.toString().isNotEmpty == true
                          ? '${task!['message']} · ${asInt(task['done'])}/${asInt(task['total'])}'
                          : '任务执行中…',
                      style: const TextStyle(
                          fontSize: 11, color: AppColors.inkSoft),
                    ),
                  ],
                ),
              ),
            ],
            if (_error != null) ...[
              NoticeBanner(text: _error!, color: AppColors.up),
              const SizedBox(height: 10),
            ],
            if (_message != null) ...[
              NoticeBanner(text: _message!, color: AppColors.down),
              const SizedBox(height: 10),
            ],
            Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SettingsPrimaryButton(
                  label: running ? '拉取中' : '开始拉取',
                  icon: Icons.download_outlined,
                  onPressed: (_tokenReady && !running) ? _startPull : null,
                  busy: _starting,
                ),
                if (running)
                  const Text('后台执行中，可切换其它设置页，完成后自动刷新',
                      style: TextStyle(fontSize: 11, color: AppColors.muted)),
              ],
            ),
          ],
        ),
        const SizedBox(height: 16),
        SectionCard(
          title: '缓存与维护',
          subtitle: '缓存可再生，清理后下次访问会重新取数；不会删除日线数据、拉取清单与配置。',
          children: [
            SettingsKv(
              label: '打板榜单缓存',
              value: cache.files == 0
                  ? '暂无缓存文件'
                  : '${cache.files} 个交易日${cache.latest.isEmpty ? '' : '（最新 ${cache.latest}）'} · ${fileSize(cache.sizeBytes)}',
            ),
            if (cache.dir.isNotEmpty)
              SettingsKv(label: '缓存目录', value: cache.dir, mono: true),
            if (_cacheError != null) ...[
              NoticeBanner(text: _cacheError!, color: AppColors.up),
              const SizedBox(height: 10),
            ],
            if (_cacheMessage != null) ...[
              NoticeBanner(text: _cacheMessage!, color: AppColors.down),
              const SizedBox(height: 10),
            ],
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                SettingsSecondaryButton(
                  label: '清理缓存',
                  icon: Icons.cleaning_services_outlined,
                  onPressed: _clearCache,
                  busy: _clearing,
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  Widget _stat(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label,
              style: const TextStyle(fontSize: 10, color: AppColors.muted)),
          const SizedBox(height: 3),
          Text(value,
              style: AppTheme.number.copyWith(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink)),
        ],
      ),
    );
  }

  Widget _yearTable(List<DataYearInfo> files) {
    Widget row({
      required String year,
      required String days,
      required String stocks,
      required String span,
      required String size,
      bool header = false,
    }) {
    final fontSize = header ? 11.0 : 12.0;
    final color = header ? AppColors.muted : AppColors.inkSoft;
    final numberStyle = AppTheme.number.copyWith(fontSize: fontSize, color: color);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 7),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
              color: AppColors.line.withValues(alpha: 0.6), width: 1),
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 56,
            child: Text(year,
                style: TextStyle(
                    fontSize: fontSize,
                    color: header ? AppColors.muted : AppColors.ink,
                    fontWeight: FontWeight.w600)),
          ),
          SizedBox(
              width: 66,
              child: Text(days, style: numberStyle, textAlign: TextAlign.right)),
          SizedBox(
              width: 66,
              child:
                  Text(stocks, style: numberStyle, textAlign: TextAlign.right)),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(span,
                  style: numberStyle,
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1),
            ),
          ),
          SizedBox(
              width: 62,
              child: Text(size, style: numberStyle, textAlign: TextAlign.right)),
        ],
      ),
    );
  }

    return Column(
      children: [
        row(
            year: '年份',
            days: '交易日',
            stocks: '股票数',
            span: '覆盖区间',
            size: '大小',
            header: true),
        ...files.map((f) => row(
              year: '${f.year}',
              days: thousands(f.tradingDays),
              stocks: thousands(f.stocks),
              span: '${f.start ?? '-'} ~ ${f.end ?? '-'}',
              size: fileSize(f.sizeBytes),
            )),
      ],
    );
  }
}
