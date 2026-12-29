import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/sample.dart';

class HistoryChart extends CustomPainter {
  HistoryChart(
    this.samples,
    this.metric,
    this.days,
    this.end,
    this.pixel,
    this.ink,
    this.accent,
    this.muted,
    this.fontFamily,
  );
  final double pixel;
  final Color ink, accent, muted;
  final String? fontFamily;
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
    final p = pixel;
    final fontSize = (p * (size.width >= 460 ? 6.4 : 7)).clamp(11.0, 28.0);
    final style = TextStyle(
      fontSize: fontSize,
      fontFamily: fontFamily,
      color: muted,
      fontWeight: FontWeight.w500,
    );
    final painter = TextPainter(textDirection: TextDirection.ltr);
    double measure(String value) {
      painter.text = TextSpan(text: value, style: style);
      painter.layout(maxWidth: size.width);
      return painter.width;
    }

    void label(String value, double x, double y, {double align = 0}) {
      final length = measure(value);
      painter.paint(
        canvas,
        Offset(
          (x - align * length).clamp(0, size.width - length),
          y - painter.height / 2,
        ),
      );
    }

    if (!low.isFinite) {
      label(
        'No readings in this period',
        size.width / 2,
        size.height / 2,
        align: .5,
      );
      painter.dispose();
      return;
    }
    // Choose tick spacing in whole multiples of the sensor resolution.
    final resolution = metric == Metric.voltage ? .01 : .1;
    final target = math.max(resolution, (high - low) / 5);
    final magnitude = math
        .pow(10, (math.log(target) / math.ln10).floor())
        .toDouble();
    final step =
        [1, 2, 5, 10].firstWhere((n) => n * magnitude >= target) * magnitude;
    low = (low / step - .12).floor() * step;
    high = (high / step + .12).ceil() * step;
    while (high - low < step * 3.99) {
      low -= step;
      high += step;
    }
    final ticks = ((high - low) / step).round();
    final digits = step >= 1
        ? 0
        : step >= .099
        ? 1
        : 2;
    final unit = metric.unit == '°' || metric.unit == '%' ? metric.unit : '';
    String tick(double v) =>
        '${(v.abs() < step / 2 ? 0 : v).toStringAsFixed(digits)}$unit';
    final left = math.max(measure(tick(high)), measure(tick(low))) + 4 * p;
    final top = fontSize * .7, bottom = size.height - fontSize * 2.15;
    final timeWidth = measure(days == 1 ? '00:00' : '00/00');
    final width = size.width - left - timeWidth / 2, height = bottom - top;
    final grid = Paint()
      ..color = muted.withValues(alpha: .42)
      ..strokeWidth = .45 * p
      ..strokeCap = StrokeCap.round;
    final stride = (ticks * fontSize * 1.25 / height).ceil().clamp(1, ticks);
    for (int i = 0; i <= ticks; i += stride) {
      final y = top + height * i / ticks;
      label(tick(high - step * i), 0, y);
      for (double x = left; x < left + width + 2 * p; x += 2.5 * p) {
        canvas.drawLine(Offset(x, y), Offset(x + .1 * p, y), grid);
      }
    }
    String pad(int n) => n.toString().padLeft(2, '0');
    final capacity = width / (timeWidth + fontSize * .55);
    final divisions = capacity >= 6 && size.width >= 460
        ? 6
        : capacity >= 4
        ? 4
        : capacity >= 3
        ? 3
        : 2;
    final span = end.difference(start).inMilliseconds;
    for (int i = 0; i <= divisions; i++) {
      final time = start
          .add(Duration(milliseconds: span * i ~/ divisions))
          .toLocal();
      final x = left + width * i / divisions;
      label(
        days == 1
            ? '${pad(time.hour)}:${pad(time.minute)}'
            : '${time.day}/${time.month}',
        x,
        size.height - fontSize * .65,
        align: .5,
      );
    }
    painter.dispose();
    final pen = Paint()
      ..color = ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = .95 * p
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final run = <Offset>[];
    Offset? latest;
    for (final point in points) {
      if (point.value == null) {
        _drawRun(canvas, run, pen);
        run.clear();
        continue;
      }
      latest = Offset(
        left + width * point.time.difference(start).inMilliseconds / span,
        top + height * (high - point.value!) / (high - low),
      );
      run.add(latest);
    }
    _drawRun(canvas, run, pen);
    if (latest != null) {
      canvas.drawCircle(latest, 2.1 * p, Paint()..color = accent);
      canvas.drawCircle(latest, 2.1 * p, pen..strokeWidth = .7 * p);
    }
  }

  // Limit each tangent to both adjacent slopes so the curve never invents
  // extrema, including when observations are unevenly spaced.
  void _drawRun(Canvas canvas, List<Offset> run, Paint pen) {
    if (run.isEmpty) return;
    if (run.length == 1) {
      canvas.drawCircle(run.first, pixel, Paint()..color = ink);
      return;
    }
    double slope(int i) {
      final delta = run[i + 1] - run[i];
      return delta.dx > 0 ? delta.dy / delta.dx : 0;
    }

    double tangent(int i) {
      if (i == 0) return slope(0);
      if (i == run.length - 1) return slope(i - 1);
      final a = slope(i - 1), b = slope(i);
      return a * b <= 0 ? 0 : 2 * a * b / (a + b);
    }

    final path = Path()..moveTo(run.first.dx, run.first.dy);
    for (int i = 1; i < run.length; i++) {
      final a = run[i - 1], b = run[i], dx = (b.dx - a.dx) / 3;
      path.cubicTo(
        a.dx + dx,
        a.dy + dx * tangent(i - 1),
        b.dx - dx,
        b.dy - dx * tangent(i),
        b.dx,
        b.dy,
      );
    }
    canvas.drawPath(path, pen);
  }

  @override
  bool shouldRepaint(HistoryChart old) =>
      old.pixel != pixel ||
      old.fontFamily != fontFamily ||
      old.muted != muted ||
      old.ink != ink ||
      old.accent != accent ||
      old.samples != samples ||
      old.days != days ||
      old.end != end ||
      old.metric != metric;
}
