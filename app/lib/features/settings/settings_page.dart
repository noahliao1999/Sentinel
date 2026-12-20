import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/app_theme.dart';
import '../../core/local_store.dart';
import '../../core/ui.dart';
import 'data_settings.dart';
import 'general_settings.dart';
import 'llm_settings.dart';
import 'service_settings.dart';
import 'settings_repository.dart';
import 'settings_widgets.dart';
import 'tushare_settings.dart';

export 'llm_settings.dart' show LlmPreset, kLlmPresets;
export 'settings_repository.dart';

/// 设置模块的分类页签。
enum SettingsTab { service, data, tushare, llm, general }

class _TabDef {
  const _TabDef(this.tab, this.label, this.icon, this.hint);
  final SettingsTab tab;
  final String label;
  final IconData icon;
  final String hint;
}

const _tabs = <_TabDef>[
  _TabDef(SettingsTab.service, '服务配置', Icons.dns_outlined, '地址 · 连接 · 环境'),
  _TabDef(SettingsTab.data, '数据管理', Icons.storage_outlined, '行情 · 补拉 · 缓存'),
  _TabDef(SettingsTab.tushare, 'Tushare', Icons.vpn_key_outlined, 'Token · 行业分类'),
  _TabDef(SettingsTab.llm, '大模型', Icons.auto_awesome_outlined, '地址 · 模型 · 密钥'),
  _TabDef(SettingsTab.general, '偏好与关于', Icons.tune_outlined, '启动页 · 版本 · 说明'),
];

/// 设置模块：左侧分类导航 + 右侧内容区。
/// 主界面以嵌入方式（embedded=true）显示在左侧 NavigationRail「设置」模块里；
/// 个股详情页/大盘情绪页的「去设置」则作为独立路由打开，可指定 initialTab 直达对应页签。
class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.baseUrl,
    this.repository,
    this.store,
    this.initialTab = SettingsTab.service,
    this.embedded = false,
    this.onTabChanged,
    this.onServerChanged,
  });

  final String baseUrl;
  final SettingsRepository? repository;
  final LocalStore? store;
  final SettingsTab initialTab;
  final bool embedded;
  final ValueChanged<SettingsTab>? onTabChanged;
  final VoidCallback? onServerChanged;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late SettingsRepository _repo;
  late SettingsTab _tab;
  SettingsOverview? _overview;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab;
    _repo = widget.repository ??
        SettingsRepository(ApiClient(baseUrl: widget.baseUrl));
    _load();
  }

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.baseUrl != widget.baseUrl && widget.repository == null) {
      _repo = SettingsRepository(ApiClient(baseUrl: widget.baseUrl));
      _load();
    }
    if (oldWidget.initialTab != widget.initialTab &&
        oldWidget.initialTab != _tab) {
      _tab = widget.initialTab;
    }
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final ov = await _repo.overview();
      if (!mounted) return;
      setState(() {
        _overview = ov;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _refresh() => _load(silent: _overview != null);

  void _select(SettingsTab tab) {
    if (_tab == tab) return;
    setState(() => _tab = tab);
    widget.onTabChanged?.call(tab);
  }

  @override
  Widget build(BuildContext context) {
    final body = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: 196, child: _nav()),
        const VerticalDivider(width: 1),
        Expanded(child: _body()),
      ],
    );
    if (widget.embedded) return body;
    return Scaffold(
      appBar: AppBar(
        title: const Text('设置'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: '返回',
          onPressed: () => Navigator.of(context).pop(),
        ),
        actions: [
          IconButton(
            tooltip: '刷新环境信息',
            onPressed: () => _load(silent: _overview != null),
            icon: const Icon(Icons.refresh, size: 18),
          ),
        ],
      ),
      body: body,
    );
  }

  Widget _nav() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 22, 12, 20),
      children: [
        const Padding(
          padding: EdgeInsets.only(left: 8, bottom: 12),
          child: Text('SETTINGS / 设置',
              style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.1,
                  color: AppColors.primary)),
        ),
        for (final def in _tabs) _navItem(def),
        const SizedBox(height: 18),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 8),
          child: SettingsNote('所有配置仅保存在本机数据目录，不进 git、不上传。\n\n后端不常驻托管：需要时在项目根目录执行 ./restart.sh 启动。'),
        ),
      ],
    );
  }

  Widget _navItem(_TabDef def) {
    final selected = _tab == def.tab;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => _select(def.tab),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: selected ? AppColors.brandSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: selected
                ? Border.all(color: AppColors.primary.withValues(alpha: 0.35))
                : null,
          ),
          child: Row(
            children: [
              Icon(def.icon,
                  size: 17,
                  color: selected ? AppColors.primary : AppColors.muted),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(def.label,
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight:
                                selected ? FontWeight.w700 : FontWeight.w500,
                            color: selected ? AppColors.ink : AppColors.inkSoft)),
                    const SizedBox(height: 1),
                    Text(def.hint,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 9, color: AppColors.muted)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body() {
    final ov = _overview;
    final children = <Widget>[
      if (widget.embedded)
        PageHeader(
          title: '设置',
          description: '服务连接、数据管理、Tushare 与大模型配置、界面偏好集中在这里；密钥只保存在本机。',
          trailing: OutlinedButton.icon(
            onPressed: () => _load(silent: ov != null),
            icon: const Icon(Icons.refresh, size: 15),
            label: const Text('刷新环境'),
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
        ),
    ];

    if (_loading && ov == null) {
      children.add(const Padding(
        padding: EdgeInsets.symmetric(vertical: 80),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      ));
    } else if (ov == null) {
      children.add(Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          NoticeBanner(
            text: _error ?? '无法连接服务，请确认已运行 ./restart.sh',
            color: AppColors.warn,
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => _load(),
            icon: const Icon(Icons.refresh, size: 16),
            label: const Text('重试'),
          ),
        ],
      ));
    } else {
      if (_error != null) {
        children.add(Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: NoticeBanner(text: _error!, color: AppColors.warn),
        ));
      }
      children.add(_sectionFor(ov));
      children.add(const SizedBox(height: 24));
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }

  Widget _sectionFor(SettingsOverview ov) {
    switch (_tab) {
      case SettingsTab.service:
        return ServiceSettingsSection(
          repository: _repo,
          overview: ov,
          baseUrl: _repo.baseUrl,
          store: widget.store,
          onRefresh: _refresh,
          onServerChanged: widget.onServerChanged,
        );
      case SettingsTab.data:
        return DataSettingsSection(
          repository: _repo,
          overview: ov,
          onRefresh: _refresh,
          onJumpToTushare: () => _select(SettingsTab.tushare),
        );
      case SettingsTab.tushare:
        return TushareSettingsSection(
          repository: _repo,
          overview: ov,
          onRefresh: _refresh,
        );
      case SettingsTab.llm:
        return LlmSettingsSection(
          repository: _repo,
          overview: ov,
          onRefresh: _refresh,
        );
      case SettingsTab.general:
        return GeneralSettingsSection(overview: ov, store: widget.store);
    }
  }
}
