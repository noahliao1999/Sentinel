import 'package:flutter_test/flutter_test.dart';

import 'package:app/core/format.dart';
import 'package:app/features/quant/quant_models.dart';

void main() {
  test('参数分组还原为后端结构', () {
    final groups = [
      StrategyGroup(key: 'trend', name: '大方向', fields: [
        StrategyField(key: 'long_term_up', label: '长期向上', type: 'bool', value: true),
        StrategyField(key: 'max_deviation_pct', label: '偏离', type: 'float', value: 8.0),
      ]),
    ];
    final params = buildParams(groups);
    expect(params['trend']['long_term_up'], true);
    expect(params['trend']['max_deviation_pct'], 8.0);
  });

  test('日期和涨跌格式化', () {
    expect(dateLabel('2026-12-19T00:00:00'), '2026-12-19');
    expect(signedPct(2.5), '+2.50%');
    expect(signedPct(-1.25), '-1.25%');
  });
}
