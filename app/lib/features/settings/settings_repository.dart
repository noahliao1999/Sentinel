import '../../core/api_client.dart';
import '../../core/format.dart';
import '../analysis/market_repository.dart';
import '../quant/quant_models.dart';

/// 设置模块统一接口封装：环境总览、服务自检、Tushare、大模型、数据维护。
/// 密钥只保存在运行后端的本机，本仓库只读取脱敏状态。
class SettingsRepository {
  SettingsRepository(this._api);

  final ApiClient _api;

  String get baseUrl => _api.baseUrl;

  Map<String, dynamic> _map(Object? data) =>
      data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};

  /// 环境总览：服务运行信息、Tushare / 大模型状态、本地数据与缓存。
  Future<SettingsOverview> overview() async =>
      SettingsOverview.fromJson(_map(await _api.get('/api/v1/config/overview')));

  /// 服务健康检查（/health），用于「测试连接」。
  Future<int> ping() async {
    final started = DateTime.now();
    final data = await _api.get('/health', timeout: const Duration(seconds: 5));
    if (data is! Map || data['status'] != 'ok') {
      throw const ApiException('服务健康检查返回异常');
    }
    return DateTime.now().difference(started).inMilliseconds;
  }

  // ---------------- Tushare ----------------

  Future<void> saveToken(String token) =>
      _api.put('/api/v1/config/token', body: {'token': token});

  Future<void> clearToken() => _api.delete('/api/v1/config/token');

  /// 验证 Token：传空串时由后端验证已保存的 Token。
  Future<CheckResult> checkTushare({String token = ''}) async =>
      CheckResult.fromJson(_map(await _api.post(
        '/api/v1/config/tushare/check',
        body: {'token': token},
        timeout: const Duration(seconds: 40),
      )));

  /// 实测当前 Token 的接口权限并推断档位（后端 15 分钟内缓存）。
  Future<TusharePermission> tusharePermission({bool refresh = false}) async =>
      TusharePermission.fromJson(_map(await _api.get(
        '/api/v1/config/tushare/permission',
        query: {'refresh': refresh.toString()},
        timeout: const Duration(seconds: 60),
      )));

  /// 用已保存的 Token 刷新行业分类缓存，返回覆盖股票数。
  Future<int> refreshIndustry() async {
    final data = _map(await _api.post(
      '/api/v1/analysis/market/refresh-industry',
      timeout: const Duration(seconds: 90),
    ));
    return asInt(data['count']);
  }

  // ---------------- 大模型 ----------------

  Future<LlmConfig> saveLlmConfig({
    required String baseUrl,
    required String model,
    String apiKey = '',
  }) async =>
      LlmConfig.fromJson(_map(await _api.put('/api/v1/config/llm', body: {
        'base_url': baseUrl,
        'model': model,
        'api_key': apiKey,
      })));

  Future<void> clearLlmConfig() => _api.delete('/api/v1/config/llm');

  /// 用已保存的大模型配置发一条最小请求验证连接。
  Future<CheckResult> testLlm() async => CheckResult.fromJson(_map(
      await _api.post('/api/v1/config/llm/test',
          timeout: const Duration(seconds: 40))));

  // ---------------- 数据管理 ----------------

  Future<DataSummary> dataSummary() async {
    final data = _map(await _api.get('/api/v1/data/status'));
    return DataSummary.fromJson(_map(data['summary']));
  }

  /// 启动后台补拉任务；token 可省略（后端沿用已保存的 Tushare Token）。
  Future<String> startPull({int? years, String? start, String? end}) async {
    final data = _map(await _api.post('/api/v1/data/pull', body: {
      if (years != null) 'years': years,
      if (start != null && end != null) 'start': start,
      if (start != null && end != null) 'end': end,
    }));
    return data['task_id']?.toString() ?? '';
  }

  Future<Map<String, dynamic>> pullStatus(String taskId) async =>
      _map(await _api.get('/api/v1/data/pull/$taskId'));

  /// 清理可再生缓存（打板榜单缓存 + 内存缓存），不删除日线。
  Future<CacheClearResult> clearCache() async => CacheClearResult.fromJson(
      _map(await _api.post('/api/v1/data/cache/clear')));
}

class SettingsOverview {
  SettingsOverview({
    required this.service,
    required this.tushare,
    required this.llm,
    required this.llmFile,
    required this.data,
    required this.cache,
    required this.note,
  });

  final ServiceInfo service;
  final TushareInfo tushare;
  final LlmConfig llm;
  final String llmFile;
  final DataSummary data;
  final CacheInfo cache;
  final String note;

  factory SettingsOverview.fromJson(Map<String, dynamic> json) =>
      SettingsOverview(
        service: ServiceInfo.fromJson(_sub(json['service'])),
        tushare: TushareInfo.fromJson(_sub(json['tushare'])),
        llm: LlmConfig.fromJson(_sub(json['llm'])),
        llmFile: _sub(json['llm'])['config_file']?.toString() ?? '',
        data: DataSummary.fromJson(_sub(json['data'])),
        cache: CacheInfo.fromJson(_sub(json['cache'])),
        note: json['note']?.toString() ?? '',
      );
}

class ServiceInfo {
  ServiceInfo({
    required this.name,
    required this.version,
    required this.serverUrl,
    required this.python,
    required this.platform,
    required this.dataDir,
    required this.startedAt,
    required this.uptimeSec,
  });

  final String name;
  final String version;
  final String serverUrl;
  final String python;
  final String platform;
  final String dataDir;
  final String startedAt;
  final int uptimeSec;

  factory ServiceInfo.fromJson(Map<String, dynamic> json) => ServiceInfo(
        name: json['name']?.toString() ?? '哨兵 Sentinel',
        version: json['version']?.toString() ?? '',
        serverUrl: json['server_url']?.toString() ?? '',
        python: json['python']?.toString() ?? '',
        platform: json['platform']?.toString() ?? '',
        dataDir: json['data_dir']?.toString() ?? '',
        startedAt: json['started_at']?.toString() ?? '',
        uptimeSec: asInt(json['uptime_sec']),
      );

  String get uptimeLabel {
    final s = uptimeSec;
    if (s < 60) return '$s 秒';
    if (s < 3600) return '${s ~/ 60} 分钟';
    if (s < 86400) return '${s ~/ 3600} 小时 ${(s % 3600) ~/ 60} 分钟';
    return '${s ~/ 86400} 天 ${(s % 86400) ~/ 3600} 小时';
  }
}

class IndustryInfo {
  IndustryInfo({
    required this.ready,
    required this.file,
    required this.updatedAt,
    required this.sizeBytes,
  });

  final bool ready;
  final String file;
  final String updatedAt;
  final int sizeBytes;

  factory IndustryInfo.fromJson(Map<String, dynamic> json) => IndustryInfo(
        ready: json['ready'] == true,
        file: json['file']?.toString() ?? '',
        updatedAt: json['updated_at']?.toString() ?? '',
        sizeBytes: asInt(json['size_bytes']),
      );
}

class TushareInfo {
  TushareInfo({
    required this.configured,
    required this.preview,
    required this.tokenFile,
    required this.industry,
  });

  final bool configured;
  final String preview;
  final String tokenFile;
  final IndustryInfo industry;

  factory TushareInfo.fromJson(Map<String, dynamic> json) => TushareInfo(
        configured: json['configured'] == true,
        preview: json['preview']?.toString() ?? '',
        tokenFile: json['token_file']?.toString() ?? '',
        industry: IndustryInfo.fromJson(_sub(json['industry'])),
      );
}

class CacheInfo {
  CacheInfo({
    required this.dir,
    required this.files,
    required this.latest,
    required this.sizeBytes,
  });

  final String dir;
  final int files;
  final String latest;
  final int sizeBytes;

  factory CacheInfo.fromJson(Map<String, dynamic> json) => CacheInfo(
        dir: json['dir']?.toString() ?? '',
        files: asInt(json['files']),
        latest: json['latest']?.toString() ?? '',
        sizeBytes: asInt(json['size_bytes']),
      );
}

/// 当前 Token 的数据权限（按代表接口实测推断，非官方积分数字）。
class PermissionCheck {
  PermissionCheck({
    required this.api,
    required this.name,
    required this.minPoints,
    this.category = 'points',
    required this.allowed,
    this.rows = 0,
    required this.reason,
    this.status = '',
  });

  final String api;
  final String name;
  final String minPoints;
  final String category;   // points=积分接口 / standalone=独立权限
  final bool allowed;
  final int rows;          // 实测返回数据行数：>0 才算真的能拉到数据
  final String reason;
  final String status;     // ok=拉到数据 / limited=限频未拉到 / denied=无权限或未拉到

  /// 状态标签：限频不能显示成「未开通」，那是两回事。
  String get statusLabel {
    if (allowed || status == 'ok') return '拉到数据';
    if (status == 'limited') return '限频未取到';
    return '未拉到数据';
  }

  factory PermissionCheck.fromJson(Map<String, dynamic> json) => PermissionCheck(
        api: json['api']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        minPoints: json['min_points']?.toString() ?? '',
        category: json['category']?.toString() ?? 'points',
        allowed: json['allowed'] == true,
        rows: (json['rows'] as num?)?.toInt() ?? 0,
        reason: json['reason']?.toString() ?? '',
        status: json['status']?.toString() ?? '',
      );
}

class TusharePermission {
  TusharePermission({
    required this.ok,
    required this.tier,
    required this.tierLabel,
    required this.message,
    required this.note,
    required this.checkedAt,
    required this.checks,
    this.points = const [],
    this.standalone = const [],
  });

  final bool ok;
  final String tier;
  final String tierLabel;
  final String message;
  final String note;
  final String checkedAt;
  final List<PermissionCheck> checks;
  final List<PermissionCheck> points;
  final List<PermissionCheck> standalone;

  factory TusharePermission.fromJson(Map<String, dynamic> json) => TusharePermission(
        ok: json['ok'] == true,
        tier: json['tier']?.toString() ?? '',
        tierLabel: json['tier_label']?.toString() ?? '',
        message: json['message']?.toString() ?? '',
        note: json['note']?.toString() ?? '',
        checkedAt: json['checked_at']?.toString() ?? '',
        checks: ((json['checks'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => PermissionCheck.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        points: ((json['points'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => PermissionCheck.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        standalone: ((json['standalone'] as List?) ?? const [])
            .whereType<Map>()
            .map((e) => PermissionCheck.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

/// 后端自检类接口（Tushare / 大模型）的统一返回。
class CheckResult {
  CheckResult({required this.ok, required this.message, this.latencyMs, this.model = ''});

  final bool ok;
  final String message;
  final int? latencyMs;
  final String model;

  factory CheckResult.fromJson(Map<String, dynamic> json) => CheckResult(
        ok: json['ok'] == true,
        message: json['message']?.toString() ?? '',
        latencyMs: json['latency_ms'] == null ? null : asInt(json['latency_ms']),
        model: json['model']?.toString() ?? '',
      );
}

class CacheClearResult {
  CacheClearResult({
    required this.ok,
    required this.removedFiles,
    required this.freedBytes,
    required this.message,
  });

  final bool ok;
  final int removedFiles;
  final int freedBytes;
  final String message;

  factory CacheClearResult.fromJson(Map<String, dynamic> json) => CacheClearResult(
        ok: json['ok'] == true,
        removedFiles: asInt(json['removed_files']),
        freedBytes: asInt(json['freed_bytes']),
        message: json['message']?.toString() ?? '',
      );
}

Map<String, dynamic> _sub(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};
