import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// 本地持久化封装。全部数据只存本机，无账号、无注册登录。
class LocalStore {
  LocalStore(this._prefs);

  final SharedPreferences _prefs;

  static Future<LocalStore> create() async =>
      LocalStore(await SharedPreferences.getInstance());

  String? readString(String key) => _prefs.getString(key);

  Future<void> writeString(String key, String value) =>
      _prefs.setString(key, value);

  List<Map<String, dynamic>> readList(String key) {
    final raw = _prefs.getString(key);
    if (raw == null || raw.isEmpty) return <Map<String, dynamic>>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map((m) => Map<String, dynamic>.from(m))
            .toList();
      }
    } catch (_) {
      // 数据损坏时按空处理，下次写入会覆盖
    }
    return <Map<String, dynamic>>[];
  }

  Future<void> writeList(String key, List<Map<String, dynamic>> rows) =>
      _prefs.setString(key, jsonEncode(rows));

  Future<void> remove(String key) => _prefs.remove(key);
}
