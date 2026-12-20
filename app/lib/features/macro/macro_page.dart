import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/local_store.dart';
import '../analysis/market_repository.dart';
import 'macro_market_view.dart';

/// 大盘情绪独立页：左侧导航入口（无 AppBar，保留 NavigationRail）。
class MacroPage extends StatefulWidget {
  const MacroPage({super.key, required this.store});

  final LocalStore store;

  @override
  State<MacroPage> createState() => _MacroPageState();
}

class _MacroPageState extends State<MacroPage> {
  String get _baseUrl {
    final url = widget.store.readString('server.baseUrl') ?? '';
    return url.trim().isEmpty ? ApiClient.defaultBaseUrl : url;
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: MacroMarketView(baseUrl: _baseUrl),
    );
  }
}

/// 从个股详情等页面打开完整大盘情绪（带返回栏），day 缺省取最近交易日。
void openMacroPage(
  BuildContext context, {
  String? baseUrl,
  String? day,
  MarketRepository? repository,
}) {
  Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (routeContext) => Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: '返回',
          onPressed: () => Navigator.of(routeContext).pop(),
        ),
        title: const Text('大盘情绪'),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: MacroMarketView(
          baseUrl: baseUrl ?? ApiClient.defaultBaseUrl,
          initialDay: day,
          repository: repository,
        ),
      ),
    ),
  ));
}
