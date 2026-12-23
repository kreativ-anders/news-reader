import 'package:flutter/widgets.dart';

// INFO: the logo of the web app (.nr-mark in app/index.html, colours in app/theme.css) drawn directly, so no SVG
//       package is needed: orange square (--brand), headline bar in the text colour (--logo), two grey lines (--logo-2)
const _rects = [(5.0, 8.0, 12.0, 12.0, 3.0, 0), (23.0, 8.0, 36.0, 12.0, 3.0, 1), (5.0, 30.0, 54.0, 9.0, 2.0, 2), (5.0, 47.0, 38.0, 9.0, 2.0, 2)];

class NewsMark extends StatelessWidget {
  const NewsMark({super.key, this.size = 32, required this.ink});

  final double size;
  /// colour of the headline bar – black in light, white in dark appearance
  final Color ink;

  @override
  Widget build(BuildContext context) => SizedBox.square(dimension: size, child: CustomPaint(painter: _MarkPainter(ink)));
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.ink);

  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 64;
    final colors = [const Color(0xFFFFA500), ink, const Color(0xFF858585)];
    for (final (x, y, w, h, r, c) in _rects) {
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x * k, y * k, w * k, h * k), Radius.circular(r * k)), Paint()..color = colors[c]);
    }
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.ink != ink;
}
