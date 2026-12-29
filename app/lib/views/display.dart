import 'package:material_ui/material_ui.dart';

import '../bitmaps.dart' as bits;
import '../models/sample.dart';
import 'pixels.dart';

const yellow = Color(0xffffc000), red = Color(0xffff2010);

String forecastAgeLabel(Sample sample) {
  final age = sample.forecastAge;
  return age == null
      ? '--'
      : age < 60
      ? '$age min'
      : age >= 5940
      ? '99h+'
      : '${age ~/ 60}h ${age % 60}m';
}

class DisplayPainter extends CustomPainter {
  DisplayPainter(this.sample, {this.readingsOnly = false, bool? darkOverride})
    : dark = darkOverride ?? sample.dark;
  final Sample sample;
  late Canvas canvas;
  final brush = Paint()..isAntiAlias = false;
  final bool dark;
  final bool readingsOnly;
  static const readings = Rect.fromLTWH(8, 28, 184, 153);
  Color get ink => dark ? Colors.white : Colors.black;
  Color get paper => dark
      ? Colors.black
      : readingsOnly
      ? paperWhite
      : Colors.white;

  void box(int x, int y, int w, int h, [Color? color]) {
    canvas.drawRect(
      Rect.fromLTWH(x.toDouble(), y.toDouble(), w.toDouble(), h.toDouble()),
      brush..color = color ?? ink,
    );
  }

  void text(int x, int y, String value, [int scale = 1, Color? color]) {
    drawPixels(
      canvas,
      value,
      Offset(x.toDouble(), y.toDouble()),
      scale.toDouble(),
      color ?? ink,
    );
  }

  String number(Metric key, [int digits = 0]) =>
      sample[key]?.toStringAsFixed(digits) ?? '--';

  void status() {
    box(10, 7, 4, 7, red);
    box(9, 8, 6, 5, red);
    box(11, 14, 2, 2, red);
    box(11, 9, 2, 2, paper);
    final town = sample.location;
    final location = town == null || town.isEmpty ? '--' : town;
    text(19, 9, location);
    final battery = sample[Metric.battery];
    final low = battery != null && battery < 20;
    final color = low ? red : ink;
    final percent = battery == null ? '--' : '~$battery%';
    final volts = '${number(Metric.voltage, 2)}V';
    final interval = '${sample.intervalMinutes}m';
    final pctX = 168 - percent.length * 6, end = 19 + location.length * 6;
    final width = 13 + interval.length * 6;
    final inline = pctX - 5 - volts.length * 6;
    final stack = inline - end < width + 8;
    final vx = stack ? 168 - volts.length * 6 : inline;
    final x = (end + vx - width) ~/ 2;
    for (int i = 0; i < 9; i++) {
      final d = const [3, 1, 1, 0, 0, 0, 1, 1, 3][i];
      box(x + d, 8 + i, i == 0 || i == 8 ? 3 : 1, 1);
      box(x + 8 - d, 8 + i, 1, 1);
    }
    box(x + 6, 9, 4, 4, paper);
    box(x + 5, 10, 4, 1);
    box(x + 8, 7, 1, 4);
    text(x + 13, 9, interval);
    text(vx, stack ? 3 : 9, volts);
    text(pctX, stack ? 14 : 9, percent, 1, color);
    box(172, 8, 17, 9, color);
    box(173, 9, 15, 7, paper);
    box(190, 11, 2, 3, color);
    if (battery != null && battery > 0) {
      box(
        174,
        10,
        (battery * 13 / 100).round().clamp(1, 13),
        5,
        low ? red : yellow,
      );
    }
    box(8, 23, 184, 1);
  }

  void acute(int x, int y, [Color? color]) {
    box(x + 2, y - 2, 1, 1, color);
    box(x + 3, y - 3, 1, 1, color);
  }

  void temperature(int y, bool indoor) {
    final width = indoor ? 44 : 38;
    box(9, y, width - 2, 14, yellow);
    box(8, y + 1, width, 12, yellow);
    text(12, y + 4, indoor ? 'VNUTRI' : 'VONKU', 1, Colors.black);
    if (indoor) acute(24, y + 4, Colors.black);
    text(87, y + 4, '°C');
    final value = sample[indoor ? Metric.temperature : Metric.outdoor];
    if (value == null || value.abs() > 99.9) {
      text(36, y + 20, '--', 3);
      if (indoor) text(14, y + 42, 'CHYBA SNIMACA', 1, red);
      return;
    }
    final parts = value.abs().toStringAsFixed(1).split('.');
    final sign = value <= -0.05 ? 16 : 0;
    final x = 54 - (sign + parts.first.length * 24 + 28) ~/ 2, top = y + 19;
    if (sign > 0) box(x, top + 12, 12, 4);
    final dot = x + sign + parts.first.length * 24;
    text(x + sign, top, parts.first, 4);
    box(dot, top + 24, 4, 4);
    text(dot + 8, top, parts.last, 4);
  }

  void forecast() {
    if (sample[Metric.outdoor] == null) {
      text(8, 150, (sample.location ?? '') == '' ? 'NASTAV WI-FI' : 'BEZ DAT');
      return;
    }
    final day = sample.isDay;
    // Index order follows the image order in firmware/meteo-core/assets/icons.bin.
    final icon = switch (sample.weatherCode) {
      0 || 1 => day == false ? 1 : 0,
      2 => day == false ? 3 : 2,
      3 => 4,
      45 || 48 => 5,
      51 || 53 || 55 => 7,
      56 || 57 || 66 || 67 => 15,
      61 || 63 => 8,
      65 || 82 => 9,
      68 || 69 || 83 || 84 => 13,
      71 || 73 || 75 || 77 || 85 || 86 => 12,
      80 || 81 => day == true ? 10 : 8,
      95 || 97 => 11,
      96 || 99 => 14,
      _ => -1,
    };
    if (icon < 0) {
      text(17, 147, '?', 2);
    } else {
      final colors = [paper, ink, yellow, red];
      for (int i = 0; i < 784; i++) {
        final index =
            (bits.icons[icon * 196 + i ~/ 4] >> (6 - 2 * (i % 4))) & 3;
        if (index != 0) box(8 + i % 28, 140 + i ~/ 28, 1, 1, colors[index]);
      }
    }
    text(40, 144, 'ZRAZKY');
    acute(52, 144);
    final probability = '${number(Metric.probability)}%';
    text(102 - probability.length * 6, 144, probability);
    text(40, 156, '${number(Metric.precipitation, 1)} mm');
    for (final high in [false, true]) {
      final x = high ? 56 : 8, color = high ? red : ink;
      box(x + 3, 171, 1, 8, color);
      for (int i = 0; i < 7; i++) {
        final d = (3 - i).abs();
        box(x + i, high ? 171 + d : 178 - d, 1, 1, color);
      }
      text(
        x + 9,
        171,
        '${number(high ? Metric.high : Metric.low, 1)}°',
        1,
        color,
      );
    }
    if (readingsOnly) return;
    final age = sample.forecastAge;
    final label = forecastAgeLabel(sample);
    text(8, 187, 'pred $label', 1, (age ?? 0) >= 60 ? red : ink);
    text(114, 187, 'Open-Meteo');
  }

  void reading(int y, String label, String value, String unit, {int x = 114}) {
    box(114, y - 1, 3, 9, yellow);
    text(121, y, label);
    final size = x + value.length * 12 + 2 + unit.length * 6 <= 192 ? 2 : 1;
    text(x, y + 13, value, size);
    if (value != '--') {
      text(x + value.length * 6 * size + 2, y + (size == 2 ? 19 : 13), unit);
    }
  }

  @override
  void paint(Canvas target, Size size) {
    canvas = target;
    canvas.save();
    final area = readingsOnly ? readings : const Rect.fromLTWH(0, 0, 200, 200);
    canvas.scale(size.width / area.width, size.height / area.height);
    canvas.translate(-area.left, -area.top);
    canvas.clipRect(area);
    box(0, 0, 200, 200, paper);
    if (!readingsOnly) status();
    box(106, 29, 1, 151);
    box(8, 81, 92, 1);
    temperature(29, true);
    temperature(85, false);
    forecast();
    reading(32, 'VLHKOST', number(Metric.humidity), '%');
    for (int i = 0; i < 5; i++) {
      box(157 + i, 31 - (2 - i).abs(), 1, 1);
    }
    reading(72, 'ROSNY BOD', number(Metric.dew, 1), '°C');
    acute(145, 72);
    reading(112, 'TLAK', number(Metric.pressure), 'hPa');
    final change = sample[Metric.trend];
    final arrow = change != null && change != 0;
    if (arrow) {
      final up = change > 0, tip = up ? 167 : 174;
      for (int i = 0; i < 8; i++) {
        box(114 + i, up ? 173 - i : 167 + i, 1, 2, red);
      }
      box(117, tip, 5, 1, red);
      box(121, up ? tip : tip - 4, 1, 5, red);
    }
    reading(
      151,
      'TREND',
      change?.abs().toStringAsFixed(1) ?? '--',
      'hPa',
      x: arrow ? 126 : 114,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(DisplayPainter oldDelegate) =>
      oldDelegate.readingsOnly != readingsOnly ||
      oldDelegate.sample != sample ||
      oldDelegate.dark != dark;
}
