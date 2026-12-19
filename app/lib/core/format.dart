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

/// 千分位：5781 -> 5,781
String thousands(int value) {
  final digits = value.abs().toString();
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return value < 0 ? '-$buffer' : buffer.toString();
}

/// 中文计数：上万后按"万"显示，避免长串数字。6378862 -> 637.9 万
String countLabel(int value) {
  if (value >= 10000) {
    return '${(value / 10000).toStringAsFixed(1)} 万';
  }
  return thousands(value);
}

/// 文件大小：191758579 -> 183 MB
String fileSize(int bytes) {
  const kb = 1024;
  const mb = kb * 1024;
  const gb = mb * 1024;
  if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(2)} GB';
  if (bytes >= mb) return '${(bytes / mb).toStringAsFixed(0)} MB';
  if (bytes >= kb) return '${(bytes / kb).toStringAsFixed(0)} KB';
  return '$bytes B';
}
