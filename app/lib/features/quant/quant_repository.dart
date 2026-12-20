import '../../core/api_client.dart';
import 'odds_models.dart';
import 'quant_models.dart';
import 'watchlist_models.dart';

/// 与 H5 完全共用 /api/v1 下的接口，本模块不引入任何新后端路由。
class QuantRepository {
  QuantRepository(this._api);

  final ApiClient _api;

  Future<String> getToken() async {
    final data = await _api.get('/api/v1/config/token') as Map;
    return data['token']?.toString() ?? '';
  }

  Future<void> saveToken(String token) =>
      _api.put('/api/v1/config/token', body: {'token': token});

  Future<void> clearToken() => _api.delete('/api/v1/config/token');

  Future<DataSummary> dataSummary() async {
    final data = await _api.get('/api/v1/data/status') as Map;
    return DataSummary.fromJson(
        Map<String, dynamic>.from(data['summary'] as Map? ?? {}));
  }

  Future<String> startPull({
    required String token,
    int? years,
    String? start,
    String? end,
  }) async {
    final body = <String, dynamic>{
      'token': token,
      if (years != null) 'years': years,
      if (start != null && end != null) 'start': start,
      if (start != null && end != null) 'end': end,
    };
    final data = await _api.post('/api/v1/data/pull', body: body) as Map;
    return data['task_id']?.toString() ?? '';
  }

  Future<Map<String, dynamic>> pullStatus(String taskId) async =>
      Map<String, dynamic>.from(
          await _api.get('/api/v1/data/pull/$taskId') as Map);

  Future<List<StrategyGroup>> strategyParams() async {
    final data = await _api.get('/api/v1/strategy/params') as Map;
    final groups = (data['groups'] as List?) ?? const [];
    return groups
        .whereType<Map>()
        .map((e) => StrategyGroup.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<String> startBacktest({
    required String start,
    required String end,
    required Map<String, dynamic> params,
  }) async {
    final data = await _api.post(
      '/api/v1/backtest/start',
      body: {'start': start, 'end': end, 'params': params},
    ) as Map;
    return data['task_id']?.toString() ?? '';
  }

  Future<Map<String, dynamic>> backtestStatus(String taskId) async =>
      Map<String, dynamic>.from(
          await _api.get('/api/v1/backtest/status/$taskId') as Map);

  Future<BacktestReport> backtestReport(String taskId) async {
    final data = await _api.get('/api/v1/backtest/report/$taskId') as Map;
    return BacktestReport.fromJson(Map<String, dynamic>.from(data));
  }

  /// 滑点敏感性：同一区间/参数多档滑点重跑撮合（后端需数秒，放宽超时）。
  Future<SensitivityResult> sensitivity({
    required String start,
    required String end,
    required Map<String, dynamic> params,
    List<double>? slippages,
  }) async {
    final data = await _api.post(
      '/api/v1/backtest/sensitivity',
      body: {
        'start': start,
        'end': end,
        'params': params,
        if (slippages != null) 'slippages': slippages,
      },
      timeout: const Duration(seconds: 300),
    ) as Map;
    return SensitivityResult.fromJson(Map<String, dynamic>.from(data));
  }

  /// 可选的目标交易日列表（出手胜率用）。
  Future<List<String>> signalOddsDays() async {
    final data = await _api.get('/api/v1/analysis/signal-odds/days') as Map;
    final days = (data['days'] as List?) ?? const [];
    return days.map((e) => e.toString()).toList();
  }

  /// 目标日候选股 + 每只票历史同类信号的胜率/盈亏比/样本数。
  /// 3 年回溯约十几秒，单独放宽超时。
  Future<SignalOddsReport> signalOdds({
    String? day,
    Map<String, dynamic>? params,
    int lookbackDays = 1095,
  }) async {
    final data = await _api.post(
      '/api/v1/analysis/signal-odds',
      body: {
        if (day != null) 'day': day,
        if (params != null) 'params': params,
        'lookback_days': lookbackDays,
      },
      timeout: const Duration(seconds: 120),
    ) as Map;
    return SignalOddsReport.fromJson(Map<String, dynamic>.from(data));
  }

  /// 量化选股：目标日收盘后的下一交易日关注池（首次计算约 20 秒，后端有缓存）。
  Future<WatchlistReport> watchlist({
    String? day,
    Map<String, dynamic>? params,
    int lookbackDays = 1095,
  }) async {
    final data = await _api.post(
      '/api/v1/analysis/watchlist',
      body: {
        if (day != null) 'day': day,
        if (params != null) 'params': params,
        'lookback_days': lookbackDays,
      },
      timeout: const Duration(seconds: 120),
    ) as Map;
    return WatchlistReport.fromJson(Map<String, dynamic>.from(data));
  }
}
