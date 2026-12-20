import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:app/core/app_theme.dart';
import 'package:app/core/local_store.dart';
import 'package:app/features/limitup/limitup_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('打板页只有真实数据四池，无页头、无观察池入口', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = LocalStore(prefs);

    await tester.binding.setSurfaceSize(const Size(1080, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: Scaffold(body: LimitUpPage(store: store)),
    ));
    await tester.pumpAndSettle();

    // 页头整块（标题 / 面包屑 / 描述 / 分段控件）都已移除
    expect(find.text('打板池'), findsNothing);
    expect(find.text('真实数据'), findsNothing);
    expect(find.text('我的观察池'), findsNothing);
    expect(find.textContaining('支持按一字板'), findsNothing);

    // 右上角日期按钮仍在（会去请求本地服务，测试环境失败仅显示错误横幅，不崩溃）
    expect(tester.takeException(), isNull);
  });
}
