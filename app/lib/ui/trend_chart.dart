import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;

import 'theme.dart';

/// Line with a soft area below: one point per entry, evenly spaced, first and
/// last date below, the last value above its point. Body weight and the
/// history of an exercise.
class TrendChart extends CustomPainter {
  TrendChart(this.points, this.dateFmt, this.valueFmt, this.c);

  final List<(DateTime, double)> points;
  final DateFormat dateFmt;
  final String Function(double) valueFmt;
  final Palette c;

  @override
  void paint(Canvas canvas, Size size) {
    const pad = 16.0;
    final values = points.map((p) => p.$2);
    final lo = values.reduce(math.min) - 1;
    final hi = values.reduce(math.max) + 1;
    final range = hi - lo;
    final w = size.width - 2 * pad;
    final h = size.height - 2 * pad;
    Offset pt(int i) => Offset(pad + i / (points.length - 1) * w, pad + (hi - points[i].$2) / range * h);

    final grid = Paint()
      ..color = c.border
      ..strokeWidth = 1;
    for (final f in [0.0, 0.5, 1.0]) {
      final y = pad + f * h;
      for (var x = pad; x < size.width - pad; x += 8) {
        canvas.drawLine(Offset(x, y), Offset(math.min(x + 4, size.width - pad), y), grid);
      }
    }

    final line = Path()..moveTo(pt(0).dx, pt(0).dy);
    for (var i = 1; i < points.length; i++) {
      line.lineTo(pt(i).dx, pt(i).dy);
    }
    final area = Path.from(line)
      ..lineTo(pad + w, pad + h)
      ..lineTo(pad, pad + h)
      ..close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [c.brandLine.withValues(alpha: 0.25), c.brandLine.withValues(alpha: 0)],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      line,
      Paint()
        ..color = c.brandLine
        ..strokeWidth = 2.5
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(pt(0), 4, Paint()..color = c.muted);
    final last = pt(points.length - 1);
    canvas.drawCircle(last, 6, Paint()..color = c.card);
    canvas.drawCircle(last, 4.5, Paint()..color = c.brandLine);

    void label(String text, Offset at, Color color, {bool bold = false}) {
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(color: color, fontSize: 11, fontWeight: bold ? FontWeight.bold : null),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final dx = (at.dx - tp.width / 2).clamp(0.0, size.width - tp.width);
      tp.paint(canvas, Offset(dx, at.dy));
    }

    label(dateFmt.format(points.first.$1), Offset(pad, size.height - 13), c.faint);
    label(dateFmt.format(points.last.$1), Offset(size.width - pad, size.height - 13), c.faint);
    label(valueFmt(points.last.$2), last.translate(0, -19), c.brandLine, bold: true);
  }

  @override
  bool shouldRepaint(TrendChart old) => old.points != points || old.c != c;
}
