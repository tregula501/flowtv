import 'package:flutter/material.dart';

import '../../../core/themes/flow_colors.dart';

/// The logo: an F of three blades with a play arrow in it.
///
/// The same shapes as in design/flowtv-mark.svg, on a grid of 108 by 108.
class FlowLogo extends StatelessWidget {
  const FlowLogo({super.key, this.size = 24, this.color});

  final double size;

  /// [FlowColors.accent] if there is none.
  final Color? color;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size.square(size),
        painter: _LogoPainter(color ?? FlowColors.of(context).accent),
      );
}

/// The logo as it is on the home screen of a phone and in the taskbar.
class FlowAppIcon extends StatelessWidget {
  const FlowAppIcon({super.key, this.size = 56});

  static const _indigo = Color(0xFF4F46E5);

  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: _indigo,
          borderRadius: BorderRadius.circular(size * 0.22),
        ),
        child: FlowLogo(size: size * 0.62, color: Colors.white),
      );
}

class _LogoPainter extends CustomPainter {
  const _LogoPainter(this.color);

  final Color color;

  static final Path _shapes = Path()
    ..moveTo(0, 48)
    ..cubicTo(0.5, 21, 20, 0, 48, 0)
    ..lineTo(100, 0)
    ..cubicTo(100, 16, 87, 28, 70, 28)
    ..lineTo(33, 28)
    ..cubicTo(17, 28, 7, 35.5, 0, 48)
    ..close()
    ..moveTo(27, 35)
    ..lineTo(27, 81)
    ..cubicTo(27, 96, 15.5, 108, 0, 108)
    ..lineTo(0, 62)
    ..cubicTo(0, 47, 11.5, 37, 27, 35)
    ..close()
    ..moveTo(35, 88)
    ..cubicTo(35, 72.5, 47.5, 61, 63, 61)
    ..lineTo(91, 61)
    ..cubicTo(91, 77, 79, 88, 63, 88)
    ..close()
    ..moveTo(35.5, 35.5)
    ..lineTo(63, 50.5)
    ..lineTo(35.5, 66.5)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(size.width / 108, size.height / 108)
      ..translate(4, 0)
      ..drawPath(_shapes, Paint()..color = color)
      ..restore();
  }

  @override
  bool shouldRepaint(_LogoPainter oldDelegate) => color != oldDelegate.color;
}
