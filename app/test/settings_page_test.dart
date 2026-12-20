import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:app/core/api_client.dart';
import 'package:app/core/app_theme.dart';
import 'package:app/features/analysis/market_repository.dart';
import 'package:app/features/settings/settings_page.dart';

class _FakeRepo extends MarketRepository {
  _FakeRepo() : super(ApiClient(baseUrl: 'http://127.0.0.1:1'));

  LlmConfig config = LlmConfig(
      baseUrl: '', model: '', apiKeySet: false, configured: false);
  String? savedBase;
  String? savedModel;
  String? savedKey;
  bool cleared = false;

  @override
  Future<LlmConfig> llmConfig() async => config;

  @override
  Future<LlmConfig> saveLlmConfig({
    required String baseUrl,
    required String model,
    String apiKey = '',
  }) async {
    savedBase = baseUrl;
    savedModel = model;
    savedKey = apiKey;
    config = LlmConfig(
        baseUrl: baseUrl, model: model, apiKeySet: apiKey.isNotEmpty,
        configured: true);
    return config;
  }

  @override
  Future<void> clearLlmConfig() async {
    cleared = true;
    config = LlmConfig(
        baseUrl: '', model: '', apiKeySet: false, configured: false);
  }
}

void main() {
  testWidgets('设置页：显示已保存配置并保存新的模型参数', (tester) async {
    final repo = _FakeRepo()
      ..config = LlmConfig(
          baseUrl: 'https://api.example.com/v1',
          model: 'gpt-4o-mini',
          apiKeySet: true,
          configured: true);
    // 直接构造带自定义 repo 的页面：通过注入点替换默认仓库。
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: _SettingsHost(repo: repo),
    ));
    await tester.pumpAndSettle();

    expect(find.text('设置 · 大模型'), findsOneWidget);
    expect(find.text('https://api.example.com/v1'), findsWidgets);
    expect(find.text('gpt-4o-mini'), findsWidgets);
    expect(find.textContaining('已保存 API Key'), findsOneWidget);

    await tester.enterText(
        find.byType(TextField).at(2), 'sk-new-key');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(repo.savedKey, 'sk-new-key');
    expect(repo.savedModel, 'gpt-4o-mini');
    expect(tester.takeException(), isNull);
  });
}

/// 测试注入：用 _FakeRepo 替换设置页内部创建的仓库。
class _SettingsHost extends StatefulWidget {
  const _SettingsHost({required this.repo});

  final _FakeRepo repo;

  @override
  State<_SettingsHost> createState() => _SettingsHostState();
}

class _SettingsHostState extends State<_SettingsHost> {
  @override
  Widget build(BuildContext context) => SettingsPage(
        baseUrl: 'http://127.0.0.1:1',
        repository: widget.repo,
      );
}
