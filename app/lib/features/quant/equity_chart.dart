import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/app_theme.dart';
import 'quant_models.dart';

/// 纯 Flutter 绘制的收益曲线，不引入图表依赖。
/// 按最终盈亏着色（A 股：红涨绿跌），带渐变面积填充与基准虚线。
class EquityChart extends StatelessWidget {
  const EquityChart({super.key, required this.points});

  final List<EquityPoint> points;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 260,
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
    final left = 56.0;
    final right = 14.0;
    final top = 18.0;
    final bottom = 30.0;
    final width = size.width - left - right;
    final height = size.height - top - bottom;
    if (width <= 0 || height <= 0) return;

    final values = points.map((p) => p.equity).toList();
    final low = values.reduce(math.min);
    final high = values.reduce(math.max);
    final range = high == low ? 1.0 : high - low;
    final rising = points.last.equity >= points.first.equity;
    final tone = rising ? AppColors.up : AppColors.down;

    // 网格 + 左侧刻度
    final gridPaint = Paint()
      ..color = AppColors.line
      ..strokeWidth = 1;
    for (var i = 0; i <= 4; i++) {
      final y = top + height * i / 4;
      canvas.drawLine(Offset(left, y), Offset(left + width, y), gridPaint);
      _text(
        canvas,
        (high - range * i / 4).toStringAsFixed(0),
        Offset(left - 8, y - 7),
        color: AppColors.muted,
        size: 10,
        alignRight: true,
      );
    }

    // 起始资金基准虚线
    final baseY = top + height * (1 - (points.first.equity - low) / range);
    final dashPaint = Paint()
      ..color = AppColors.lineStrong
      ..strokeWidth = 1;
    _dashedLine(canvas, Offset(left, baseY), Offset(left + width, baseY), dashPaint);

    // 曲线各点坐标
    final coords = <Offset>[];
    for (var i = 0; i < points.length; i++) {
      final x = left + width * i / (points.length - 1);
      final y = top + height * (1 - (points[i].equity - low) / range);
      coords.add(Offset(x, y));
    }

    // 渐变面积填充
    final area = Path()..moveTo(coords.first.dx, coords.first.dy);
    for (var i = 1; i < coords.length; i++) {
      area.lineTo(coords[i].dx, coords[i].dy);
    }
    area
      ..lineTo(coords.last.dx, top + height)
      ..lineTo(coords.first.dx, top + height)
      ..close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            tone.withValues(alpha: 0.32),
            tone.withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromLTWH(left, top, width, height)),
    );

    // 曲线描边
    final path = Path()..moveTo(coords.first.dx, coords.first.dy);
    for (var i = 1; i < coords.length; i++) {
      path.lineTo(coords[i].dx, coords[i].dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = tone
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round,
    );

    // 末端强调点
    canvas.drawCircle(
      coords.last,
      3.5,
      Paint()..color = tone,
    );

    // 日期标签
    _text(canvas, points.first.day.toString().substring(0, 10),
        Offset(left, size.height - 18),
        color: AppColors.muted, size: 10);
    _text(canvas, points.last.day.toString().substring(0, 10),
        Offset(left + width - 68, size.height - 18),
        color: AppColors.muted, size: 10);
  }

  void _dashedLine(Canvas canvas, Offset from, Offset to, Paint paint) {
    const dash = 5.0;
    const gap = 4.0;
    var x = from.dx;
    while (x < to.dx) {
      canvas.drawLine(Offset(x, from.dy), Offset(x + dash, from.dy), paint);
      x += dash + gap;
    }
  }

  void _text(
    Canvas canvas,
    String text,
    Offset offset, {
    required Color color,
    required double size,
    bool alignRight = false,
  }) {
    final painter = TextPainter(
      text: TextSpan(
          text: text,
          style: AppTheme.number.copyWith(color: color, fontSize: size)),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(
        canvas, alignRight ? offset.translate(-painter.width, 0) : offset);
  }

  @override
  bool shouldRepaint(covariant _EquityPainter oldDelegate) =>
      oldDelegate.points != points;
}
