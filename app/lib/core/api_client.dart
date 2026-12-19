import 'dart:convert';

import 'package:http/http.dart' as http;

class ApiException implements Exception {
  const ApiException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// 与 H5 共用同一套后端接口的轻量客户端。
/// 默认连本机服务（macOS 桌面应用），地址可在界面里改。
class ApiClient {
  ApiClient({required this.baseUrl, http.Client? client})
      : _client = client ?? http.Client();

  static const defaultBaseUrl = 'http://127.0.0.1:8002';

  String baseUrl;
  final http.Client _client;

  Uri _uri(String path, [Map<String, String>? query]) {
    final trimmed = baseUrl.trim().isEmpty ? defaultBaseUrl : baseUrl.trim();
    final base = trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
    return Uri.parse('$base$path').replace(queryParameters: query);
  }

  Future<dynamic> get(String path,
          {Map<String, String>? query, Duration? timeout}) =>
      _send('GET', path, query: query, timeout: timeout);

  Future<dynamic> post(String path, {Object? body, Duration? timeout}) =>
      _send('POST', path, body: body, timeout: timeout);

  Future<dynamic> put(String path, {Object? body}) =>
      _send('PUT', path, body: body);

  Future<dynamic> delete(String path) => _send('DELETE', path);

  Future<dynamic> _send(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    Duration? timeout,
  }) async {
    try {
      final request = http.Request(method, _uri(path, query))
        ..headers.addAll(const {'Content-Type': 'application/json'})
        ..body = body == null ? '' : jsonEncode(body);
      final streamed = await _client
          .send(request)
          .timeout(timeout ?? const Duration(seconds: 30));
      final response = await http.Response.fromStream(streamed);

      if (response.statusCode >= 200 && response.statusCode < 300) {
        if (response.body.isEmpty) return null;
        return jsonDecode(response.body);
      }
      throw ApiException(_errorText(response.body, response.statusCode));
    } on ApiException {
      rethrow;
    } on FormatException {
      throw const ApiException('服务器返回的数据格式异常');
    } catch (e) {
      final raw = e.toString().replaceFirst('Exception: ', '');
      throw ApiException('连接服务失败：$raw（请确认已运行 ./restart.sh）');
    }
  }

  String _errorText(String body, int status) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['detail'] is String) {
        return decoded['detail'] as String;
      }
      if (decoded is Map && decoded['detail'] is List) {
        final first = (decoded['detail'] as List).first;
        if (first is Map && first['msg'] is String) return first['msg'] as String;
      }
    } catch (_) {
      // 非 JSON 响应，用下面的兜底文案
    }
    return '请求失败（HTTP $status）';
  }
}
