import 'package:flutter/material.dart';

import '../../core/api_client.dart';
import '../../core/local_store.dart';
import '../analysis/market_repository.dart' as market;
import '../stock/stock_detail_route.dart';
import 'limitup_market_view.dart';

/// 打板页：只保留真实数据（涨停/涨停炸板/跌停/跌停炸板 四池 + 表格）。
/// 无页头、无观察池；右上角小日期按钮选交易日即自动取数。
class LimitUpPage extends StatefulWidget {
  const LimitUpPage({super.key, required this.store});

  final LocalStore store;

  @override
  State<LimitUpPage> createState() => _LimitUpPageState();
}

class _LimitUpPageState extends State<LimitUpPage> {
  String get _baseUrl {
    final url = widget.store.readString('server.baseUrl') ?? '';
    return url.trim().isEmpty ? ApiClient.defaultBaseUrl : url;
  }

  void _openStockDetail(market.LimitPoolItem item, String day) {
    openStockDetail(context,
        code: item.tsCode.isNotEmpty ? item.tsCode : item.code,
        day: day,
        baseUrl: _baseUrl,
        name: item.displayName);
  }

  void _openTrackDetail(market.LimitUpTrackItem item, String day) {
    openStockDetail(context,
        code: item.tsCode.isNotEmpty ? item.tsCode : item.code,
        day: day,
        baseUrl: _baseUrl,
        name: item.displayName);
  }

  void _openPlaybookDetail(String code, String day, String name) {
    openStockDetail(context,
        code: code, day: day, baseUrl: _baseUrl, name: name);
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: LimitUpMarketView(
        baseUrl: _baseUrl,
        store: widget.store,
        onStockTap: _openStockDetail,
        onTrackTap: _openTrackDetail,
        onPlaybookTap: _openPlaybookDetail,
      ),
    );
  }
}
