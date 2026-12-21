/// 市场模块：全量股票列表条目与一次拉取的响应。

class MarketStock {
  MarketStock({
    required this.tsCode,
    required this.name,
    required this.industry,
    required this.area,
    required this.listDate,
  });

  final String tsCode;
  final String name;
  final String industry;
  final String area;
  final String listDate;

  /// 详情接口只要代码主体，去掉 .SZ/.SH 后缀也能识别。
  String get code => tsCode.split('.').first;

  factory MarketStock.fromJson(Map<String, dynamic> json) => MarketStock(
        tsCode: json['ts_code']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        industry: json['industry']?.toString() ?? '',
        area: json['area']?.toString() ?? '',
        listDate: json['list_date']?.toString() ?? '',
      );
}

class MarketListResult {
  MarketListResult({
    required this.total,
    required this.count,
    required this.industries,
    required this.stocks,
    required this.source,
  });

  final int total;
  final int count;
  final List<String> industries;
  final List<MarketStock> stocks;
  final String source;

  factory MarketListResult.fromJson(Map<String, dynamic> json) => MarketListResult(
        total: (json['total'] as num?)?.toInt() ?? 0,
        count: (json['count'] as num?)?.toInt() ?? 0,
        industries: (json['industries'] as List?)
                ?.map((e) => e.toString())
                .toList() ??
            <String>[],
        stocks: (json['stocks'] as List?)
                ?.whereType<Map>()
                .map((e) => MarketStock.fromJson(Map<String, dynamic>.from(e)))
                .toList() ??
            <MarketStock>[],
        source: json['source']?.toString() ?? '',
      );
}
