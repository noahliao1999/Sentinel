import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/app_theme.dart';
import '../../core/local_store.dart';
import '../../core/ui.dart';
import 'settings_repository.dart';
import 'settings_widgets.dart';

/// 服务配置：服务地址保存/测试连接、环境状态总览、后端运行信息。
class ServiceSettingsSection extends StatefulWidget {
  const ServiceSettingsSection({
    super.key,
    required this.repository,
    required this.overview,
    required this.baseUrl,
    required this.store,
    required this.onRefresh,
    this.onServerChanged,
  });

  final SettingsRepository repository;
  final SettingsOverview overview;
  final String baseUrl;
  final LocalStore? store;
  final Future<void> Function() onRefresh;
  final VoidCallback? onServerChanged;

  @override
  State<ServiceSettingsSection> createState() => _ServiceSettingsSectionState();
}

class _ServiceSettingsSectionState extends State<ServiceSettingsSection> {
  late final TextEditingController _url;
  bool _testing = false;
  bool _saving = false;
  String? _error;
  String? _pingMessage;
  bool _pingOk = true;

  @override
  void initState() {
    super.initState();
    _url = TextEditingController(text: widget.baseUrl);
  }

  @override
  void didUpdateWidget(covariant ServiceSettingsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.baseUrl != widget.baseUrl) {
      _url.text = widget.baseUrl;
    }
  }

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _saveUrl() async {
    final url = _url.text.trim().replaceAll(RegExp(r'/+$'), '');
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      setState(() => _error = '服务地址需以 http:// 或 https:// 开头');
      return;
    }
    if (widget.store == null) {
      setState(() => _error = '请从左侧导航「设置」进入修改服务地址');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
      _pingMessage = null;
    });
    try {
      await widget.store!.writeString('server.baseUrl', url);
      if (!mounted) return;
      setState(() {
        _saving = false;
        _pingMessage = '服务地址已保存：$url，正在重新连接…';
        _pingOk = true;
      });
      widget.onServerChanged?.call();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _error = null;
      _pingMessage = null;
    });
    try {
      final ms = await widget.repository.ping();
      if (!mounted) return;
      setState(() {
        _testing = false;
        _pingOk = true;
        _pingMessage = '服务连接正常（${widget.repository.baseUrl}，耗时 $ms ms）';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _pingOk = false;
        _pingMessage = '连接失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ov = widget.overview;
    final svc = ov.service;
    final data = ov.data;
    final editable = widget.store != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCard(
          title: '环境状态',
          subtitle: '服务、Tushare、大模型、本地数据与缓存一眼看清；缺什么去对应页签补齐。',
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _statusBox('服务连接', '已连接', true),
                _statusBox(
                  '本地行情',
                  data.hasData ? '${data.start} ~ ${data.end}' : '暂无数据',
                  data.hasData,
                ),
                _statusBox(
                  'Tushare',
                  ov.tushare.configured
                      ? '已配置 ${ov.tushare.preview}'
                      : '未配置',
                  ov.tushare.configured,
                ),
                _statusBox(
                  '大模型',
                  ov.llm.configured ? ov.llm.model : '未配置',
                  ov.llm.configured,
                ),
                _statusBox(
                  '行业分类',
                  ov.tushare.industry.ready ? '已就绪' : '未刷新',
                  ov.tushare.industry.ready,
                ),
                _statusBox(
                  '榜单缓存',
                  '${ov.cache.files} 个交易日',
                  true,
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 16),
        SectionCard(
          title: '服务连接',
          subtitle: '桌面端默认 http://127.0.0.1:8002；后端由你手动启动（项目根目录 ./restart.sh），App 不托管服务进程。',
          action: SettingsSecondaryButton(
            label: '测试连接',
            icon: Icons.network_check,
            onPressed: _test,
            busy: _testing,
          ),
          children: [
            SettingsField(
              '服务地址',
              _url,
              hint: ApiClient.defaultBaseUrl,
              enabled: editable && !_saving,
              helper: editable
                  ? '保存后立即重新连接，各模块会按新地址重新取数。'
                  : '当前从其它页面进入：请从左侧导航「设置」修改服务地址。',
            ),
            if (!editable)
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: SettingsNote('提示：地址、Token 等全局配置以左侧导航「设置」中的内容为准。'),
              ),
            if (_error != null) ...[
              NoticeBanner(text: _error!, color: AppColors.up),
              const SizedBox(height: 10),
            ],
            if (_pingMessage != null) ...[
              NoticeBanner(
                  text: _pingMessage!,
                  color: _pingOk ? AppColors.down : AppColors.up),
              const SizedBox(height: 10),
            ],
            Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SettingsPrimaryButton(
                  label: '保存并连接',
                  icon: Icons.save_outlined,
                  onPressed: editable ? _saveUrl : null,
                  busy: _saving,
                ),
                if (editable)
                  TextButton(
                    onPressed: _saving
                        ? null
                        : () => _url.text = ApiClient.defaultBaseUrl,
                    child: const Text('填入默认地址'),
                  ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 16),
        SectionCard(
          title: '服务信息',
          subtitle: '由后端进程提供；配置与密钥只保存在本机数据目录，不进 git。',
          action: IconButton(
            tooltip: '刷新环境信息',
            onPressed: widget.onRefresh,
            icon: const Icon(Icons.refresh, size: 18, color: AppColors.muted),
          ),
          children: [
            SettingsKv(
                label: '服务名称',
                value: '${svc.name} v${svc.version}'),
            SettingsKv(
                label: '接口地址',
                value: svc.serverUrl.isEmpty ? widget.baseUrl : svc.serverUrl),
            SettingsKv(
                label: '运行环境',
                value: '${svc.platform} · Python ${svc.python}'),
            SettingsKv(label: '数据目录', value: svc.dataDir, mono: true),
            SettingsKv(
                label: '启动时间',
                value: svc.startedAt.isEmpty
                    ? '—'
                    : svc.startedAt.replaceFirst('T', ' ')),
            SettingsKv(label: '已运行', value: svc.uptimeLabel),
            if (ov.note.isNotEmpty) ...[
              const SizedBox(height: 4),
              SettingsNote(ov.note),
            ],
          ],
        ),
      ],
    );
  }

  Widget _statusBox(String label, String value, bool ok) {
    final color = ok ? AppColors.down : AppColors.warn;
    return Container(
      constraints: const BoxConstraints(minWidth: 150, maxWidth: 240),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      decoration: BoxDecoration(
        color: AppColors.surfaceAlt,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.30)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
              Text(label,
                  style: const TextStyle(
                      fontSize: 10, color: AppColors.muted)),
            ],
          ),
          const SizedBox(height: 4),
          Text(value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink)),
        ],
      ),
    );
  }
}
