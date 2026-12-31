import 'package:flutter/material.dart';

/// The DoUrStuff logo: a D that is also a box being ticked. The same colours
/// in every theme and accent, like the icon on the taskbar and home screen,
/// which `tool/render_logo.dart` draws with [LogoPainter].
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, this.size = 28});
  final double size;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: const LogoPainter());
}

/// Draws the logo on a square of any size, in units of a hundredth of it.
class LogoPainter extends CustomPainter {
  const LogoPainter({this.markScale = 1});

  /// Enlarges the mark on its tile, for icons of a few pixels.
  final double markScale;

  static const top = Color(0xff6b7bff), bottom = Color(0xff3b32b3);
  static const letter = Color(0xffffffff), tick = Color(0xff7df2c4);
  static const stroke = 10.5;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 100);
    const tile = Rect.fromLTWH(0, 0, 100, 100);
    canvas.drawRRect(
      RRect.fromRectAndRadius(tile, const Radius.circular(23)),
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [top, bottom],
        ).createShader(tile),
    );
    canvas.translate(50, 50);
    canvas.scale(markScale);
    canvas.translate(-52, -50);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    // The Android drawables repeat these two paths: change them together.
    canvas.drawPath(
      Path()
        ..moveTo(62, 27)
        ..cubicTo(57.5, 25, 53, 24, 48, 24)
        ..lineTo(27, 24)
        ..lineTo(27, 76)
        ..lineTo(48, 76)
        ..cubicTo(64, 76, 75, 65, 75, 50),
      line..color = letter,
    );
    canvas.drawPath(
      Path()
        ..moveTo(43, 47)
        ..lineTo(53, 57)
        ..lineTo(80, 28),
      line..color = tick,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(LogoPainter old) => old.markScale != markScale;
}
