import '../../core/api_client.dart';
import 'market_models.dart';

/// 市场模块接口封装：全量股票列表（每次访问实时拉取）。
class MarketRepository {
  MarketRepository(this._api);

  final ApiClient _api;

  /// industry: 行业名（全部=不筛选）；keyword: 代码或名称包含匹配。
  Future<MarketListResult> stocks({String industry = '', String keyword = ''}) async {
    final data = await _api.get(
      '/api/v1/market/stocks',
      query: {
        'industry': industry,
        'keyword': keyword,
      },
      // 全量拉取可能较慢，给足超时
      timeout: const Duration(seconds: 60),
    );
    if (data is! Map) throw const ApiException('股票列表返回格式异常');
    return MarketListResult.fromJson(Map<String, dynamic>.from(data));
  }
}
