import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/app_theme.dart';
import '../../core/ui.dart';
import '../analysis/market_repository.dart';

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

/// 大模型连接设置：OpenAI 兼容接口，配置只保存在运行后端的本机。
/// API Key 不回传前端明文；留空保存表示沿用已保存的密钥。
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.baseUrl, this.repository});

  final String baseUrl;
  final MarketRepository? repository;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final MarketRepository _repo;
  final _base = TextEditingController();
  final _model = TextEditingController();
  final _key = TextEditingController();
  bool _obscure = true;
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String? _savedHint;

  @override
  void initState() {
    super.initState();
    _repo = widget.repository ??
        MarketRepository(ApiClient(baseUrl: widget.baseUrl));
    _load();
  }

  @override
  void dispose() {
    _base.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final cfg = await _repo.llmConfig();
      if (!mounted) return;
      setState(() {
        _base.text = cfg.baseUrl;
        _model.text = cfg.model;
        _key.clear();
        _savedHint = cfg.apiKeySet
            ? '已保存 API Key，留空保存表示继续使用原密钥。'
            : '尚未保存 API Key。';
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _save() async {
    if (_base.text.trim().isEmpty || _model.text.trim().isEmpty) {
      setState(() => _error = '请填写 API 地址与模型名');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await _repo.saveLlmConfig(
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
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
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
          TextButton(onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true),
              child: const Text('清除')),
        ],
      ),
    );
    if (ok != true) return;
    await _repo.clearLlmConfig();
    if (!mounted) return;
    _load();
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
      _savedHint = '已切换到 ${preset.label}，请填写该平台的 API Key。';
    });
  }

  Widget _field(String label, TextEditingController controller,
      {bool obscure = false, String? hint, Widget? suffix}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: const TextStyle(
                  fontSize: 12, color: AppColors.inkSoft, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          TextField(
            controller: controller,
            obscureText: obscure,
            enabled: !_saving,
            decoration: InputDecoration(
              hintText: hint,
              suffixIcon: suffix,
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentPreset = _matchedPreset();
    return Scaffold(
      appBar: AppBar(
        title: const Text('设置 · 大模型'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: '返回',
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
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
                              onSelected: _saving
                                  ? null
                                  : (_) => _applyPreset(preset),
                            ),
                        ],
                      ),
                      if (currentPreset != null) ...[
                        const SizedBox(height: 10),
                        Text(currentPreset.note,
                            style: const TextStyle(
                                fontSize: 11,
                                color: AppColors.muted,
                                height: 1.5)),
                      ],
                    ],
                  ),
                  const SizedBox(height: 16),
                  SectionCard(
                    title: 'OpenAI 兼容接口',
                    subtitle: '详情页「AI 研判」会把本地真实统计发到这个接口；密钥只保存在本机。',
                    children: [
                      _field('API 地址', _base,
                          hint: 'https://api.deepseek.com 等，可从上方选择'),
                      _field('模型名', _model,
                          hint: 'glm-5.4 / deepseek-flash / qwen-plus 等'),
                      _field('API Key', _key,
                          obscure: _obscure,
                          hint: _savedHint ?? '',
                          suffix: IconButton(
                            icon: Icon(_obscure
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined),
                            onPressed: () =>
                                setState(() => _obscure = !_obscure),
                          )),
                      if (_error != null) ...[
                        NoticeBanner(text: _error!, color: AppColors.muted),
                        const SizedBox(height: 12),
                      ],
                      Row(
                        children: [
                          FilledButton.icon(
                            icon: const Icon(Icons.save_outlined, size: 16),
                            label: Text(_saving ? '保存中…' : '保存'),
                            onPressed: _saving ? null : _save,
                          ),
                          const SizedBox(width: 12),
                          OutlinedButton(
                            onPressed: _saving ? null : _clear,
                            child: const Text('清除配置'),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    '说明：模型输出仅供参考；所有统计来自本地真实日线，是历史经验频率而非预测，不构成投资建议。',
                    style: TextStyle(fontSize: 11, color: AppColors.muted, height: 1.6),
                  ),
                ],
              ),
            ),
    );
  }
}
