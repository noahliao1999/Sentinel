import 'package:flutter/material.dart';

import 'core/app_theme.dart';
import 'core/local_store.dart';
import 'features/leaders/leaders_page.dart';
import 'features/limitup/limitup_page.dart';
import 'features/quant/quant_page.dart';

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
  int _index = 0;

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
        icon: Icon(Icons.account_balance_wallet_outlined),
        selectedIcon: Icon(Icons.account_balance_wallet),
        label: Text('资金管理')),
  ];

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: '哨兵 Sentinel',
      theme: AppTheme.light,
      home: Scaffold(
        body: Row(
          children: [
            NavigationRail(
              selectedIndex: _index,
              onDestinationSelected: (value) => setState(() => _index = value),
              labelType: NavigationRailLabelType.all,
              groupAlignment: -0.85,
              minWidth: 96,
              leading: Padding(
                padding: const EdgeInsets.only(top: 18, bottom: 12),
                child: Column(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: AppColors.primary,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.radar, color: Colors.white),
                    ),
                    const SizedBox(height: 8),
                    const Text('哨兵',
                        style: TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w700)),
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
                      child: IconButton(
                        onPressed: () => showAboutDialog(
                          context: context,
                          applicationName: '哨兵 Sentinel',
                          applicationVersion: '1.0.0',
                          applicationLegalese: '仅供研究，不构成投资建议',
                        ),
                        icon: const Icon(Icons.info_outline, size: 18),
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
                index: _index,
                children: [
                  QuantPage(store: widget.store),
                  LeadersPage(store: widget.store),
                  LimitUpPage(store: widget.store),
                  const _SoonPage(title: '资金管理'),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 迭代过程中的占位页，模块完成后逐个替换。
class _SoonPage extends StatelessWidget {
  const _SoonPage({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.construction_outlined, size: 40, color: AppColors.muted),
          const SizedBox(height: 12),
          Text('$title 模块开发中',
              style: const TextStyle(fontSize: 16, color: AppColors.muted)),
        ],
      ),
    );
  }
}
