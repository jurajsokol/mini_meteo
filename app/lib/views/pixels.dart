import 'package:material_ui/material_ui.dart';

import '../bitmaps.dart' as bits;

const paperWhite = Color(0xfffffaf1);

// The station uses a 5 by 8 bitmap in a six-column character cell.
void drawPixels(
  Canvas canvas,
  String text,
  Offset origin,
  double pixel,
  Color color,
) {
  final paint = Paint()
    ..color = color
    ..isAntiAlias = false;
  canvas.save();
  canvas.translate(origin.dx, origin.dy);
  canvas.scale(pixel);
  void dot(int x, int y) =>
      canvas.drawRect(Rect.fromLTWH(x.toDouble(), y.toDouble(), 1, 1), paint);
  for (final code in text.codeUnits) {
    final glyph = code == 176
        ? 248
        : code < 256
        ? code
        : 63;
    for (int x = 0; x < 5; x++) {
      final column = bits.font[glyph * 5 + x];
      for (int y = 0; y < 8; y++) {
        if (column & (1 << y) != 0) dot(x, y);
      }
    }
    canvas.translate(6, 0);
  }
  canvas.restore();
}

class PixelText extends StatelessWidget {
  const PixelText(this.value, this.pixel, this.ink, {super.key});
  final String value;
  final double pixel;
  final Color ink;
  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: value,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: CustomPaint(
          size: Size(value.length * 6 * pixel, 10 * pixel),
          painter: _Glyphs(value, pixel, ink),
        ),
      ),
    );
  }
}

class _Glyphs extends CustomPainter {
  _Glyphs(this.value, this.pixel, this.ink);
  final String value;
  final double pixel;
  final Color ink;
  @override
  void paint(Canvas canvas, Size size) =>
      drawPixels(canvas, value, Offset(0, 1.5 * pixel), pixel, ink);
  @override
  bool shouldRepaint(_Glyphs old) =>
      old.value != value || old.pixel != pixel || old.ink != ink;
}
