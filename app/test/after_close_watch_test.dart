import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:app/core/api_client.dart';
import 'package:app/core/app_theme.dart';
import 'package:app/core/local_store.dart';
import 'package:app/features/funds/after_close_watch.dart';
import 'package:app/features/funds/funds_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('盘后提醒：检查持仓与本地池，展示止损提醒与观察信号', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(1400, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = await LocalStore.create();
    String? requestedCodes;
    final client = MockClient((request) async {
      expect(request.url.path, '/api/v1/analysis/market/watch');
      requestedCodes = request.url.queryParameters['codes'];
      return http.Response(
        jsonEncode({
          'date': '2026-12-18',
          'source': 'local_daily',
          'note': '本地日线最近收盘口径，非实时行情',
          'items': {
            '000001': {
              'close': 9.1,
              'pct_chg': -2.15,
              'name': '平安银行',
              'vs_ma20_pct': -4.2,
              'drawdown20_pct': 16.5,
              'pct_5d': -3.1,
              'limit_status': '',
              'signals': ['跌破MA20（-4.2%）', '距20日高点回撤16.5%'],
            },
          },
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final api = ApiClient(baseUrl: 'http://127.0.0.1:8002', client: client);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: AfterCloseWatchCard(
            store: store,
            api: api,
            positions: [
              Position(
                code: '000001',
                name: '平安银行',
                shares: 1000,
                costPrice: 10,
                lastPrice: 9.1,
                stopPrice: 9.2,
              ),
            ],
          ),
        ),
      ),
    ));
    expect(find.text('盘后提醒'), findsOneWidget);
    expect(find.text('盘后检查'), findsOneWidget);

    await tester.tap(find.text('盘后检查'));
    await tester.pumpAndSettle();

    expect(requestedCodes, '000001');
    expect(find.textContaining('数据日期：2026-12-18'), findsOneWidget);
    expect(find.textContaining('跌破止损价'), findsOneWidget);
    expect(find.textContaining('跌破MA20'), findsWidgets);
    expect(find.text('持仓'), findsWidgets);
  });

  testWidgets('盘后提醒：没有持仓与自选记录时不发请求', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(1200, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = await LocalStore.create();
    final client = MockClient((request) async {
      fail('不应发起请求：${request.url}');
    });
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: AfterCloseWatchCard(
            store: store,
            api: ApiClient(baseUrl: 'http://127.0.0.1:8002', client: client),
            positions: const [],
          ),
        ),
      ),
    ));
    await tester.tap(find.text('盘后检查'));
    await tester.pumpAndSettle();
    expect(find.text('暂无持仓或自选池记录可检查'), findsOneWidget);
  });
}
