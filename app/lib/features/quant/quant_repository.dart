import '../../core/api_client.dart';
import 'quant_models.dart';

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

  Future<List<int>> dataStatus() async {
    final data = await _api.get('/api/v1/data/status') as Map;
    final years = (data['available_years'] as List?) ?? const [];
    return years.map((e) => e is num ? e.toInt() : int.tryParse('$e') ?? 0)
        .where((e) => e > 0)
        .toList();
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
}
