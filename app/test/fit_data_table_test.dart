import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:app/core/ui.dart';

Widget _app(double minTableWidth) {
  return MaterialApp(
    home: Scaffold(
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: FitDataTable(
          minTableWidth: minTableWidth,
          horizontalPadding: 4,
          child: DataTable(
            columns: const [
              DataColumn(label: Text('A')),
              DataColumn(label: Text('B')),
            ],
            rows: const [
              DataRow(cells: [DataCell(Text('1')), DataCell(Text('2'))]),
            ],
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('宽窗口时表格撑满容器', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_app(720));

    final width = tester.getSize(find.byType(Table)).width;
    // 1000 - 左右各 20 padding - FitDataTable 左右各 4 padding
    expect(width, 952);
  });

  testWidgets('窄窗口时保持最小宽度并允许横向滚动', (tester) async {
    await tester.binding.setSurfaceSize(const Size(600, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(_app(720));

    final width = tester.getSize(find.byType(Table)).width;
    expect(width, 720);
    expect(find.byType(SingleChildScrollView), findsOneWidget);
  });
}
