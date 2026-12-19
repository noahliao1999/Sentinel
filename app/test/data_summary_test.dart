import 'package:flutter_test/flutter_test.dart';

import 'package:app/core/format.dart';
import 'package:app/features/quant/quant_models.dart';

void main() {
  test('数据概况解析：逐年明细与总体汇总', () {
    final s = DataSummary.fromJson({
      'has_data': true,
      'years': [2025, 2026],
      'start': '2025-01-02',
      'end': '2026-12-18',
      'trading_days': 366,
      'rows': 1250000,
      'stocks': 5611,
      'size_bytes': 78000000,
      'files': [
        {
          'year': 2025,
          'rows': 600000,
          'stocks': 5500,
          'trading_days': 242,
          'start': '2025-01-02',
          'end': '2025-12-31',
          'size_bytes': 38000000,
        },
        {
          'year': 2026,
          'rows': 650000,
          'stocks': 5611,
          'trading_days': 124,
          'start': '2026-01-05',
          'end': '2026-12-18',
          'size_bytes': 40000000,
        },
      ],
    });
    expect(s.hasData, true);
    expect(s.years, [2025, 2026]);
    expect(s.files.length, 2);
    expect(s.files[1].tradingDays, 124);
    expect(s.files[1].stocks, 5611);
    expect(s.files[1].end, '2026-12-18');
  });

  test('空数据概况', () {
    final s = DataSummary.fromJson({});
    expect(s.hasData, false);
    expect(s.files, isEmpty);
    expect(s.years, isEmpty);
    expect(s.stocks, 0);
    expect(s.sizeBytes, 0);
  });

  test('数据量与文件大小格式化', () {
    expect(thousands(5781), '5,781');
    expect(thousands(999), '999');
    expect(countLabel(6378862), '637.9 万');
    expect(countLabel(1234), '1,234');
    expect(fileSize(191758579), '183 MB');
    expect(fileSize(1536), '2 KB');
    expect(fileSize(512), '512 B');
  });
}
