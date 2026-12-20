import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../analysis/market_repository.dart';
import 'stock_detail_page.dart';

/// 共用详情页统一入口：任何模块拿到股票代码即可打开，day 为空表示最近交易日。
void openStockDetail(
  BuildContext context, {
  required String code,
  String? day,
  String? name,
  String? baseUrl,
  MarketRepository? repository,
}) {
  Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => StockDetailPage(
      code: code,
      day: day,
      name: name ?? '',
      baseUrl: baseUrl ?? ApiClient.defaultBaseUrl,
      repository: repository,
    ),
  ));
}
