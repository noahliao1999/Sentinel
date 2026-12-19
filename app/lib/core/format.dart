/// 统一的显示格式，避免各页面各写一套。
String dateLabel(dynamic value) {
  final s = value?.toString() ?? '';
  return s.length >= 10 ? s.substring(0, 10) : s;
}

String money(double value, {int digits = 2}) => value.toStringAsFixed(digits);

String signedPct(double value) =>
    '${value >= 0 ? '+' : ''}${value.toStringAsFixed(2)}%';

double asDouble(dynamic value, [double fallback = 0]) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? fallback;
  return fallback;
}

int asInt(dynamic value, [int fallback = 0]) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}
