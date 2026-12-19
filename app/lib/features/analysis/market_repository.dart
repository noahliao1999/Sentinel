import '../../core/api_client.dart';

/// 从日线衍生的真实市场数据（涨停/连板、板块龙头）。
/// 数据口径说明由后端返回，前端原样展示，不伪装成实时行情。
class MarketRepository {
  MarketRepository(this._api);

  final ApiClient _api;

  /// 本地已有的交易日列表（升序）。
  Future<List<String>> tradingDays() async {
    final data = await _api.get('/api/v1/analysis/market/days');
    return (data['days'] as List? ?? []).map((e) => e.toString()).toList();
  }

  Map<String, dynamic> _asMap(Object? data) =>
      data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};

  Future<LimitUpSnapshot> limitUp({String? day, int limit = 60}) async {
    final data = await _api.get('/api/v1/analysis/market/limitup', query: {
      if (day != null) 'day': day,
      'limit': '$limit',
    });
    return LimitUpSnapshot.fromJson(_asMap(data));
  }

  Future<LeadersSnapshot> leaders({String? day, int limit = 40}) async {
    final data = await _api.get('/api/v1/analysis/market/leaders', query: {
      if (day != null) 'day': day,
      'limit': '$limit',
    });
    return LeadersSnapshot.fromJson(_asMap(data));
  }
}

class LimitUpSnapshot {
  LimitUpSnapshot({
    required this.date,
    required this.count,
    required this.note,
    required this.items,
  });

  final String date;
  final int count;
  final String note;
  final List<LimitUpItem> items;

  factory LimitUpSnapshot.fromJson(Map<String, dynamic> json) => LimitUpSnapshot(
        date: json['date']?.toString() ?? '',
        count: (json['count'] as num?)?.toInt() ?? 0,
        note: json['note']?.toString() ?? '',
        items: (json['items'] as List? ?? [])
            .map((e) => LimitUpItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class LimitUpItem {
  LimitUpItem({
    required this.code,
    required this.name,
    required this.industry,
    required this.pctChg,
    required this.close,
    required this.amountWan,
    required this.boards,
    required this.firstLimitDay,
  });

  final String code;
  final String name;
  final String industry;
  final double pctChg;
  final double close;
  final double amountWan;
  final int boards;
  final String firstLimitDay;

  factory LimitUpItem.fromJson(Map<String, dynamic> json) => LimitUpItem(
        code: json['ts_code']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        industry: json['industry']?.toString() ?? '',
        pctChg: (json['pct_chg'] as num?)?.toDouble() ?? 0,
        close: (json['close'] as num?)?.toDouble() ?? 0,
        amountWan: (json['amount'] as num?)?.toDouble() ?? 0,
        boards: (json['boards'] as num?)?.toInt() ?? 1,
        firstLimitDay: json['first_limit_day']?.toString() ?? '',
      );
}

class LeadersSnapshot {
  LeadersSnapshot({
    required this.date,
    required this.count,
    required this.note,
    required this.sectors,
  });

  final String date;
  final int count;
  final String note;
  final List<SectorLeader> sectors;

  factory LeadersSnapshot.fromJson(Map<String, dynamic> json) => LeadersSnapshot(
        date: json['date']?.toString() ?? '',
        count: (json['count'] as num?)?.toInt() ?? 0,
        note: json['note']?.toString() ?? '',
        sectors: (json['sectors'] as List? ?? [])
            .map((e) => SectorLeader.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class SectorLeader {
  SectorLeader({
    required this.industry,
    required this.avgPctChg,
    required this.count,
    required this.leaderCode,
    required this.leaderName,
    required this.leaderPctChg,
    required this.leaderClose,
  });

  final String industry;
  final double avgPctChg;
  final int count;
  final String leaderCode;
  final String leaderName;
  final double leaderPctChg;
  final double leaderClose;

  factory SectorLeader.fromJson(Map<String, dynamic> json) {
    final leader = Map<String, dynamic>.from(json['leader'] as Map? ?? {});
    return SectorLeader(
      industry: json['industry']?.toString() ?? '',
      avgPctChg: (json['avg_pct_chg'] as num?)?.toDouble() ?? 0,
      count: (json['count'] as num?)?.toInt() ?? 0,
      leaderCode: leader['ts_code']?.toString() ?? '',
      leaderName: leader['name']?.toString() ?? '',
      leaderPctChg: (leader['pct_chg'] as num?)?.toDouble() ?? 0,
      leaderClose: (leader['close'] as num?)?.toDouble() ?? 0,
    );
  }
}
