import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:app/core/api_client.dart';
import 'package:app/core/local_store.dart';
import 'package:app/features/market/market_page.dart';
import 'package:app/features/market/market_repository.dart';

Map<String, dynamic> _stock(String code, String name, String industry) => {
      'ts_code': code,
      'name': name,
      'industry': industry,
      'area': '深圳',
      'list_date': '19910403',
    };

Map<String, dynamic> _body() => {
      'total': 3,
      'count': 3,
      'industries': ['全国地产', '银行', '酿酒行业'],
      'stocks': [
        _stock('000001.SZ', '平安银行', '银行'),
        _stock('600519.SH', '贵州茅台', '酿酒行业'),
        _stock('000002.SZ', '万科A', '全国地产'),
      ],
      'source': 'Tushare stock_basic（实时拉取，未使用缓存）',
    };

Future<LocalStore> makeStore() async {
  SharedPreferences.setMockInitialValues({'server.baseUrl': 'http://127.0.0.1:8002'});
  return LocalStore.create();
}

Widget _host(LocalStore store, MarketRepository repo) => MaterialApp(
      home: MarketPage(store: store, repository: repo),
    );

void main() {
  testWidgets('市场页：拉取全量股票，行业筛选与代码/名称搜索', (tester) async {
    final store = await makeStore();
    int pulls = 0;
    final client = MockClient((request) async {
      if (request.url.path == '/api/v1/market/stocks') {
        pulls++;
        return http.Response(jsonEncode(_body()), 200,
          headers: {'content-type': 'application/json; charset=utf-8'});
      }
      return http.Response('{}', 200);
    });
    final repo = MarketRepository(ApiClient(
        baseUrl: 'http://127.0.0.1:8002', client: client));

    await tester.pumpWidget(_host(store, repo));
    await tester.pumpAndSettle();

    expect(pulls, 1); // 进入页面拉一次
    expect(find.text('市场'), findsWidgets);
    expect(find.textContaining('全量 3 只'), findsOneWidget);
    expect(find.text('平安银行'), findsOneWidget);
    expect(find.text('贵州茅台'), findsOneWidget);
    expect(find.text('万科A'), findsOneWidget);

    // 行业筛选：银行只剩平安银行
    await tester.tap(find.widgetWithText(DropdownButtonFormField<String>, '全部行业'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('银行').last);
    await tester.pumpAndSettle();
    expect(find.text('平安银行'), findsOneWidget);
    expect(find.text('贵州茅台'), findsNothing);

    // 切回全部，按代码搜索
    await tester.tap(find.widgetWithText(DropdownButtonFormField<String>, '银行'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部行业').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '如 000001 / 600519 / 平安银行 / 茅台'), '600519');
    await tester.pumpAndSettle();
    expect(find.text('贵州茅台'), findsOneWidget);
    expect(find.text('平安银行'), findsNothing);

    // 按名称搜索（数字后缀也可）
    await tester.enterText(find.byType(TextField), '000001.SZ');
    await tester.pumpAndSettle();
    expect(find.text('平安银行'), findsOneWidget);
    expect(find.text('贵州茅台'), findsNothing);

    // 点重新拉取：再拉一次
    await tester.tap(find.widgetWithText(FilledButton, '重新拉取'));
    await tester.pumpAndSettle();
    expect(pulls, 2);
  });

  testWidgets('市场页：拉取失败给出明确提示', (tester) async {
    final store = await makeStore();
    final client = MockClient((request) async =>
        http.Response(jsonEncode({'detail': '尚未保存 Tushare Token'}), 400));
    final repo = MarketRepository(ApiClient(
        baseUrl: 'http://127.0.0.1:8002', client: client));

    await tester.pumpWidget(_host(store, repo));
    await tester.pumpAndSettle();

    expect(find.textContaining('尚未保存 Tushare Token'), findsOneWidget);
    expect(find.text('尚未加载'), findsOneWidget);
  });
}
