import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/sample.dart';

class HistoryChart extends CustomPainter {
  HistoryChart(
    this.samples,
    this.metric,
    this.days,
    this.end,
    this.colors,
    this.fontFamily,
  );
  final String? fontFamily;
  final ColorScheme colors;
  final List<Sample> samples;
  final Metric metric;
  final int days;
  final DateTime end;

  @override
  void paint(Canvas canvas, Size size) {
    final start = end.subtract(Duration(days: days));
    final points = <({DateTime time, double? value})>[];
    double low = double.infinity, high = double.negativeInfinity;
    for (final row in samples.reversed) {
      final time = row.measuredAt;
      if (time.isBefore(start) || time.isAfter(end)) continue;
      final value = row[metric]?.toDouble();
      points.add((time: time, value: value));
      if (value != null) {
        low = math.min(low, value);
        high = math.max(high, value);
      }
    }
    void label(String value, double x, double y, {double align = 0}) {
      final painter = TextPainter(
        text: TextSpan(
          text: value,
          style: TextStyle(
            fontFamily: fontFamily,
            color: colors.onSurfaceVariant,
            fontSize: 12,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(
        canvas,
        Offset(
          (x - align * painter.width).clamp(
            0.0,
            math.max(0.0, size.width - painter.width),
          ),
          y - painter.height / 2,
        ),
      );
      painter.dispose();
    }

    if (!low.isFinite) {
      label(
        'No readings in this period',
        size.width / 2,
        size.height / 2,
        align: 0.5,
      );
      return;
    }
    final padding = math.max(
      metric == Metric.voltage ? 0.01 : 0.1,
      (high - low) * 0.12,
    );
    low -= padding;
    high += padding;
    final decimals = high - low >= 5
        ? 0
        : high - low >= 0.5
        ? 1
        : 2;
    final left = metric.unit.contains('hPa') ? 82.0 : 54.0;
    final width = size.width - left - 16, height = size.height - 42;
    final grid = Paint()
      ..color = colors.outlineVariant.withValues(alpha: .5)
      ..strokeWidth = 1;
    for (int i = 0; i < 3; i++) {
      final y = 10 + height * i / 2;
      canvas.drawLine(Offset(left, y), Offset(left + width, y), grid);
      label(
        '${(high - (high - low) * i / 2).toStringAsFixed(decimals)}${metric.unit}',
        0,
        10 + height * i / 2,
      );
    }
    String pad(int n) => n.toString().padLeft(2, '0');
    final step = width < 190 ? 2 : 1;
    for (int i = 0; i <= 4; i += step) {
      final time = start.add(Duration(hours: days * 6 * i)).toLocal();
      label(
        days == 1
            ? '${pad(time.hour)}:${pad(time.minute)}'
            : '${time.day}/${time.month}',
        left + width * i / 4,
        size.height - 10,
        align: 0.5,
      );
    }
    final pen = Paint()
      ..color = colors.primary
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;
    Offset? previous;
    for (final point in points) {
      if (point.value == null) {
        previous = null;
        continue;
      }
      final x =
          left +
          width *
              point.time.difference(start).inMilliseconds /
              Duration(days: days).inMilliseconds;
      final y = 10 + height * (high - point.value!) / (high - low);
      final pos = Offset(x, y);
      if (previous == null) {
        canvas.drawCircle(pos, 1.8, pen);
      } else {
        canvas.drawLine(previous, pos, pen);
      }
      previous = pos;
    }
    if (previous != null) {
      canvas.drawCircle(
        previous,
        7,
        Paint()..color = colors.primary.withValues(alpha: 0.2),
      );
      canvas.drawCircle(previous, 3.5, pen);
    }
  }

  @override
  bool shouldRepaint(HistoryChart old) =>
      old.fontFamily != fontFamily ||
      old.colors != colors ||
      old.samples != samples ||
      old.days != days ||
      old.end != end ||
      old.metric != metric;
}
