import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import '../../core/ui.dart';
import '../analysis/market_repository.dart';
import 'settings_repository.dart';
import 'settings_widgets.dart';

/// 常用 OpenAI 兼容服务商预设。地址和模型名按各家官方文档填写，
/// 用户仍可手动改成自己的专属域名或其他模型。
class LlmPreset {
  const LlmPreset({
    required this.label,
    required this.baseUrl,
    required this.model,
    required this.note,
  });

  final String label;
  final String baseUrl;
  final String model;
  final String note;
}

const List<LlmPreset> kLlmPresets = [
  LlmPreset(
    label: '智谱 GLM',
    baseUrl: 'https://open.bigmodel.cn/api/paas/v4/',
    model: 'glm-5.4',
    note: '可改：glm-4.7-flash（免费）、glm-5.3-flash。',
  ),
  LlmPreset(
    label: 'DeepSeek',
    baseUrl: 'https://api.deepseek.com',
    model: 'deepseek-flash',
    note: '可改：deepseek-v4-pro（更强，费用更高）。',
  ),
  LlmPreset(
    label: '通义千问',
    baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
    model: 'qwen-plus',
    note: '按量付费北京域名；其他地域或业务空间专属域名请手动修改。',
  ),
  LlmPreset(
    label: 'Kimi',
    baseUrl: 'https://api.moonshot.cn/v1',
    model: 'kimi-k3',
    note: '可改：kimi-k3.1-pro（旗舰）。',
  ),
  LlmPreset(
    label: 'OpenAI',
    baseUrl: 'https://api.openai.com/v1',
    model: 'gpt-4o-mini',
    note: '也可填写任意 OpenAI 兼容的中转或自建服务地址。',
  ),
];

/// 大模型配置：OpenAI 兼容接口，配置只保存在运行后端的本机。
/// API Key 不回传前端明文；留空保存表示沿用已保存的密钥。
class LlmSettingsSection extends StatefulWidget {
  const LlmSettingsSection({
    super.key,
    required this.repository,
    required this.overview,
    required this.onRefresh,
  });

  final SettingsRepository repository;
  final SettingsOverview overview;
  final Future<void> Function() onRefresh;

  @override
  State<LlmSettingsSection> createState() => _LlmSettingsSectionState();
}

class _LlmSettingsSectionState extends State<LlmSettingsSection> {
  final _base = TextEditingController();
  final _model = TextEditingController();
  final _key = TextEditingController();
  bool _obscure = true;
  bool _saving = false;
  bool _testing = false;
  String? _error;
  String _savedHint = '';
  CheckResult? _testResult;

  LlmConfig get _cfg => widget.overview.llm;

  @override
  void initState() {
    super.initState();
    _resetFromConfig(_cfg, clearKey: true);
  }

  @override
  void didUpdateWidget(covariant LlmSettingsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldCfg = oldWidget.overview.llm;
    final newCfg = widget.overview.llm;
    if (oldCfg.baseUrl != newCfg.baseUrl || oldCfg.model != newCfg.model) {
      _base.text = newCfg.baseUrl;
      _model.text = newCfg.model;
    }
    if (oldCfg.apiKeySet != newCfg.apiKeySet) {
      _savedHint = newCfg.apiKeySet
          ? '已保存 API Key，留空保存表示继续使用原密钥。'
          : '尚未保存 API Key。';
    }
  }

  @override
  void dispose() {
    _base.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  void _resetFromConfig(LlmConfig cfg, {bool clearKey = false}) {
    _base.text = cfg.baseUrl;
    _model.text = cfg.model;
    if (clearKey) _key.clear();
    _savedHint = cfg.apiKeySet
        ? '已保存 API Key，留空保存表示继续使用原密钥。'
        : '尚未保存 API Key。';
  }

  Future<void> _save() async {
    if (_base.text.trim().isEmpty || _model.text.trim().isEmpty) {
      setState(() => _error = '请填写 API 地址与模型名');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
      _testResult = null;
    });
    try {
      await widget.repository.saveLlmConfig(
        baseUrl: _base.text.trim(),
        model: _model.text.trim(),
        apiKey: _key.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        _saving = false;
        _key.clear();
        _savedHint = '已保存，模型配置仅存于本机。';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('大模型配置已保存')),
      );
      await widget.onRefresh();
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
      _testResult = null;
    });
    try {
      final r = await widget.repository.testLlm();
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testResult = r;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清除大模型配置'),
        content: const Text('将删除本机保存的 API 地址、模型名与密钥。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('清除')),
        ],
      ),
    );
    if (ok != true) return;
    await widget.repository.clearLlmConfig();
    if (!mounted) return;
    setState(() {
      _resetFromConfig(LlmConfig(
          baseUrl: '', model: '', apiKeySet: false, configured: false),
          clearKey: true);
      _testResult = null;
      _error = null;
    });
    await widget.onRefresh();
  }

  LlmPreset? _matchedPreset() {
    final current = _base.text.trim().replaceAll(RegExp(r'/+$'), '');
    for (final preset in kLlmPresets) {
      if (current == preset.baseUrl.replaceAll(RegExp(r'/+$'), '')) {
        return preset;
      }
    }
    return null;
  }

  void _applyPreset(LlmPreset preset) {
    if (_base.text.trim() == preset.baseUrl &&
        _model.text.trim() == preset.model) {
      return;
    }
    setState(() {
      _base.text = preset.baseUrl;
      _model.text = preset.model;
      _key.clear();
      _error = null;
      _testResult = null;
      _savedHint = '已切换到 ${preset.label}，请填写该平台的 API Key。';
    });
  }

  @override
  Widget build(BuildContext context) {
    final currentPreset = _matchedPreset();
    final configured = _cfg.configured;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCard(
          title: '常用服务商',
          subtitle: '点一下填入地址和推荐模型名；API Key 不跨平台通用，切换后请重新填写。',
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final preset in kLlmPresets)
                  ChoiceChip(
                    label: Text(preset.label),
                    selected: currentPreset == preset,
                    onSelected: _saving ? null : (_) => _applyPreset(preset),
                  ),
              ],
            ),
            if (currentPreset != null) ...[
              const SizedBox(height: 10),
              SettingsNote(currentPreset.note),
            ],
          ],
        ),
        const SizedBox(height: 16),
        SectionCard(
          title: 'OpenAI 兼容接口',
          subtitle: '详情页「AI 研判」与「大盘情绪 · 宏观解读」都会把本地真实统计发到这个接口；密钥只保存在本机。',
          action: SettingsStatusChip(
            ok: configured,
            okLabel: '已配置',
            badLabel: '未配置',
          ),
          children: [
            SettingsField('API 地址', _base,
                hint: 'https://api.deepseek.com 等，可从上方选择',
                enabled: !_saving),
            SettingsField('模型名', _model,
                hint: 'glm-5.4 / deepseek-flash / qwen-plus 等',
                enabled: !_saving),
            SettingsField(
              'API Key',
              _key,
              obscure: _obscure,
              enabled: !_saving,
              hint: _savedHint,
              suffix: IconButton(
                icon: Icon(_obscure
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
            if (_cfg.baseUrl.isNotEmpty || _cfg.model.isNotEmpty) ...[
              SettingsKv(
                  label: '当前已保存',
                  value: '${_cfg.model.isEmpty ? '（未填模型）' : _cfg.model} · '
                      '${_cfg.baseUrl.isEmpty ? '（未填地址）' : _cfg.baseUrl}'),
              SettingsKv(
                  label: '密钥状态',
                  value: _cfg.apiKeySet ? '已保存（不回显明文）' : '未保存'),
            ],
            if (widget.overview.llmFile.isNotEmpty)
              SettingsKv(
                  label: '配置文件', value: widget.overview.llmFile, mono: true),
            if (_error != null) ...[
              const SizedBox(height: 4),
              NoticeBanner(text: _error!, color: AppColors.up),
              const SizedBox(height: 12),
            ],
            if (_testResult != null) ...[
              const SizedBox(height: 4),
              NoticeBanner(
                text: _testResult!.latencyMs == null
                    ? _testResult!.message
                    : '${_testResult!.message}（${_testResult!.latencyMs} ms）',
                color: _testResult!.ok ? AppColors.down : AppColors.up,
              ),
              const SizedBox(height: 12),
            ],
            Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SettingsPrimaryButton(
                    label: '保存', onPressed: _save, busy: _saving),
                SettingsSecondaryButton(
                  label: '测试连接',
                  icon: Icons.network_check,
                  onPressed: (configured && !_saving) ? _test : null,
                  busy: _testing,
                ),
                TextButton(
                  onPressed: _saving ? null : _clear,
                  child: const Text('清除配置'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const SettingsNote('「测试连接」使用已保存的地址/模型/密钥发送一条最小请求；修改后请先保存再测试。'),
          ],
        ),
      ],
    );
  }
}
