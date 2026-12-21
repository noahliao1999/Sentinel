import 'package:flutter/material.dart';

import 'core/api_client.dart';
import 'core/app_theme.dart';
import 'core/local_store.dart';
import 'features/funds/funds_page.dart';
import 'features/leaders/leaders_page.dart';
import 'features/limitup/limitup_page.dart';
import 'features/macro/macro_page.dart';
import 'features/market/market_page.dart';
import 'features/quant/quant_page.dart';
import 'features/settings/settings_page.dart';

/// 面向 macOS 桌面的哨兵客户端。
/// 与 H5 共用后端 API；全部本地数据无需登录。
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = await LocalStore.create();
  runApp(SentinelApp(store: store));
}

class SentinelApp extends StatefulWidget {
  const SentinelApp({super.key, required this.store});

  final LocalStore store;

  @override
  State<SentinelApp> createState() => _SentinelAppState();
}

class _SentinelAppState extends State<SentinelApp> {
  static const _moduleCount = 6; // 设置之前的业务模块数量

  int _index = 0;
  SettingsTab _settingsTab = SettingsTab.service;
  int _settingsEpoch = 0;
  int _fundsEpoch = 0;

  @override
  void initState() {
    super.initState();
    // 设置模块里的「启动默认页」：仅接受业务模块下标，缺省停在量化回测。
    final saved = int.tryParse(widget.store.readString('ui.startPage') ?? '');
    if (saved != null && saved >= 0 && saved < _moduleCount) {
      _index = saved;
    }
  }

  String get _baseUrl {
    final url = widget.store.readString('server.baseUrl') ?? '';
    return url.trim().isEmpty ? ApiClient.defaultBaseUrl : url;
  }

  static const _destinations = <NavigationRailDestination>[
    NavigationRailDestination(
        icon: Icon(Icons.analytics_outlined),
        selectedIcon: Icon(Icons.analytics),
        label: Text('量化')),
    NavigationRailDestination(
        icon: Icon(Icons.leaderboard_outlined),
        selectedIcon: Icon(Icons.leaderboard),
        label: Text('板块龙头')),
    NavigationRailDestination(
        icon: Icon(Icons.bolt_outlined),
        selectedIcon: Icon(Icons.bolt),
        label: Text('打板')),
    NavigationRailDestination(
        icon: Icon(Icons.thermostat_outlined),
        selectedIcon: Icon(Icons.thermostat),
        label: Text('大盘情绪')),
    NavigationRailDestination(
        icon: Icon(Icons.account_balance_wallet_outlined),
        selectedIcon: Icon(Icons.account_balance_wallet),
        label: Text('资金管理')),
    NavigationRailDestination(
        icon: Icon(Icons.storefront_outlined),
        selectedIcon: Icon(Icons.storefront),
        label: Text('市场')),
  ];

  void _openSettings([SettingsTab? tab]) {
    setState(() {
      if (tab != null) {
        _settingsTab = tab;
        _settingsEpoch++;
      }
      _index = _moduleCount;
    });
  }

  @override
  Widget build(BuildContext context) {
    final baseUrl = _baseUrl;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: '哨兵 Sentinel',
      theme: AppTheme.dark,
      home: Scaffold(
        body: Row(
          children: [
            NavigationRail(
              // 设置页不在主导航中，只由左下角齿轮进入；停在设置页时无导航项高亮
              selectedIndex: _index < _moduleCount ? _index : null,
              onDestinationSelected: (value) => setState(() {
                // 每次切到资金管理都重新读取本地账户，确保打板页写入的计划持仓立即出现
                if (value == 4 && _index != 4) _fundsEpoch++;
                _index = value;
              }),
              labelType: NavigationRailLabelType.all,
              groupAlignment: -0.85,
              minWidth: 104,
              indicatorColor: AppColors.brandSoft,
              selectedIconTheme:
                  const IconThemeData(color: AppColors.primary, size: 22),
              unselectedIconTheme:
                  const IconThemeData(color: AppColors.muted, size: 22),
              selectedLabelTextStyle: const TextStyle(
                  color: AppColors.primary,
                  fontSize: 11,
                  fontWeight: FontWeight.w700),
              unselectedLabelTextStyle:
                  const TextStyle(color: AppColors.muted, fontSize: 11),
              leading: Padding(
                padding: const EdgeInsets.only(top: 20, bottom: 16),
                child: Column(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: AppColors.primary,
                        borderRadius: BorderRadius.circular(11),
                        boxShadow: [
                          BoxShadow(
                            color: AppColors.primary.withValues(alpha: 0.25),
                            blurRadius: 14,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: const Icon(Icons.radar, color: Color(0xFF14161C)),
                    ),
                    const SizedBox(height: 8),
                    const Text('哨兵',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: AppColors.ink)),
                  ],
                ),
              ),
              trailing: Expanded(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Tooltip(
                      message: '仅供研究，不构成投资建议',
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: const BoxDecoration(
                              color: AppColors.down,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(height: 10),
                          IconButton(
                            tooltip: '设置',
                            onPressed: () => _openSettings(),
                            icon: Icon(
                              _index == _moduleCount
                                  ? Icons.settings
                                  : Icons.settings_outlined,
                              size: 18,
                              color: _index == _moduleCount
                                  ? AppColors.primary
                                  : null,
                            ),
                          ),
                          IconButton(
                            onPressed: () => showAboutDialog(
                              context: context,
                              applicationName: '哨兵 Sentinel',
                              applicationVersion: '1.0.0',
                              applicationLegalese: '仅供研究，不构成投资建议',
                            ),
                            icon: const Icon(Icons.info_outline, size: 18),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              destinations: _destinations,
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: IndexedStack(
                // 服务地址变更后整体重建业务页，保证各模块按新地址重新取数。
                key: ValueKey('pages-$baseUrl'),
                index: _index,
                children: [
                  QuantPage(
                    store: widget.store,
                    onOpenSettings: () => _openSettings(SettingsTab.service),
                    onOpenData: () => _openSettings(SettingsTab.data),
                  ),
                  LeadersPage(store: widget.store),
                  LimitUpPage(store: widget.store),
                  MacroPage(store: widget.store),
                  FundsPage(
                    key: ValueKey('funds-$_fundsEpoch'),
                    store: widget.store,
                  ),
                  MarketPage(store: widget.store),
                  SettingsPage(
                    key: ValueKey('settings-$baseUrl-$_settingsEpoch'),
                    baseUrl: baseUrl,
                    store: widget.store,
                    embedded: true,
                    initialTab: _settingsTab,
                    onTabChanged: (tab) => _settingsTab = tab,
                    onServerChanged: () => setState(() {}),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
