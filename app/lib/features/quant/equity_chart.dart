import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import 'quant_models.dart';

/// 纯 Flutter 绘制的收益曲线，不引入图表依赖。
class EquityChart extends StatelessWidget {
  const EquityChart({super.key, required this.points});

  final List<EquityPoint> points;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 240,
      child: points.length < 2
          ? const Center(child: Text('数据点不足，无法绘制曲线'))
          : CustomPaint(
              painter: _EquityPainter(points),
              size: Size.infinite,
            ),
    );
  }
}

class _EquityPainter extends CustomPainter {
  _EquityPainter(this.points);

  final List<EquityPoint> points;

  @override
  void paint(Canvas canvas, Size size) {
    final left = 46.0;
    final right = 12.0;
    final top = 18.0;
    final bottom = 28.0;
    final width = size.width - left - right;
    final height = size.height - top - bottom;
    if (width <= 0 || height <= 0) return;

    final values = points.map((p) => p.equity).toList();
    final low = values.reduce(math.min);
    final high = values.reduce(math.max);
    final range = high == low ? 1.0 : high - low;

    final gridPaint = Paint()
      ..color = AppColors.line
      ..strokeWidth = 1;
    for (var i = 0; i <= 4; i++) {
      final y = top + height * i / 4;
      canvas.drawLine(Offset(left, y), Offset(left + width, y), gridPaint);
      _text(
        canvas,
        (high - range * i / 4).toStringAsFixed(0),
        Offset(2, y - 7),
        color: AppColors.muted,
        size: 10,
      );
    }

    final path = Path();
    for (var i = 0; i < points.length; i++) {
      final x = left + width * i / (points.length - 1);
      final y = top + height * (1 - (points[i].equity - low) / range);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    final linePaint = Paint()
      ..color = AppColors.primary
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    canvas.drawPath(path, linePaint);

    _text(canvas, points.first.day.toString().substring(0, 10),
        Offset(left, size.height - 18),
        color: AppColors.muted, size: 10);
    final lastLabel = points.last.day.toString().substring(0, 10);
    _text(canvas, lastLabel,
        Offset(size.width - right - 68, size.height - 18),
        color: AppColors.muted, size: 10);
  }

  void _text(
    Canvas canvas,
    String text,
    Offset offset, {
    required Color color,
    required double size,
  }) {
    final painter = TextPainter(
      text: TextSpan(
          text: text, style: TextStyle(color: color, fontSize: size)),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, offset);
  }

  @override
  bool shouldRepaint(covariant _EquityPainter oldDelegate) =>
      oldDelegate.points != points;
}
