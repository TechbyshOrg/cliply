import 'package:flutter/material.dart';

/// The Cliply mark, drawn from `lib/assets/app_logo.svg` so the app does not
/// need an SVG library for one icon.
class CliplyLogo extends StatelessWidget {
  const CliplyLogo({super.key, this.height = 28});

  final double height;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ExcludeSemantics(
      child: CustomPaint(
        size: Size(height * _LogoPainter.width / _LogoPainter.height, height),
        painter: _LogoPainter(dark),
      ),
    );
  }
}

class _LogoPainter extends CustomPainter {
  const _LogoPainter(this.dark);

  final bool dark;

  static const double width = 424.16;
  static const double height = 530.21;
  static const Color _ink = Color(0xFF323232);

  static final Path _body = Path()
    ..fillType = PathFillType.evenOdd
    ..moveTo(424.16, 130.81)
    ..lineTo(424.16, 399.4)
    ..cubicTo(424.16, 422.9, 424.16, 443.15, 421.98, 459.37)
    ..cubicTo(419.64, 476.75, 414.37, 493.41, 400.86, 506.92)
    ..cubicTo(387.35, 520.43, 370.69, 525.7, 353.31, 528.04)
    ..cubicTo(337.09, 530.22, 316.85, 530.22, 293.34, 530.22)
    ..lineTo(130.79, 530.22)
    ..cubicTo(107.29, 530.22, 87.04, 530.22, 70.82, 528.04)
    ..cubicTo(53.44, 525.7, 36.78, 520.43, 23.27, 506.92)
    ..cubicTo(9.76, 493.41, 4.49, 476.75, 2.15, 459.37)
    ..cubicTo(0, 443.15, 0, 422.9, 0, 399.4)
    ..lineTo(0, 130.81)
    ..cubicTo(0, 107.31, 0, 87.06, 2.18, 70.84)
    ..cubicTo(4.52, 53.46, 9.79, 36.8, 23.3, 23.29)
    ..cubicTo(36.81, 9.78, 53.46, 4.51, 70.84, 2.18)
    ..cubicTo(87.06, 0, 107.31, 0, 130.81, 0)
    ..lineTo(291.62, 0)
    ..cubicTo(292.2, 0, 292.78, 0, 293.36, 0)
    ..cubicTo(316.86, 0, 337.11, 0, 353.33, 2.18)
    ..cubicTo(370.71, 4.52, 387.37, 9.79, 400.88, 23.3)
    ..cubicTo(414.39, 36.81, 419.66, 53.47, 422, 70.85)
    ..cubicTo(424.18, 87.07, 424.18, 107.31, 424.18, 130.82)
    ..close()
    ..moveTo(132.55, 53.02)
    ..cubicTo(147.19, 53.02, 159.06, 64.89, 159.06, 79.53)
    ..lineTo(159.06, 106.04)
    ..cubicTo(159.06, 120.68, 170.93, 132.55, 185.57, 132.55)
    ..lineTo(238.59, 132.55)
    ..cubicTo(253.23, 132.55, 265.1, 120.68, 265.1, 106.04)
    ..lineTo(265.1, 79.53)
    ..cubicTo(265.1, 64.89, 276.97, 53.02, 291.61, 53.02)
    ..cubicTo(306.25, 53.02, 318.12, 64.89, 318.12, 79.53)
    ..lineTo(318.12, 106.04)
    ..cubicTo(318.12, 149.96, 282.51, 185.57, 238.59, 185.57)
    ..lineTo(185.57, 185.57)
    ..cubicTo(141.65, 185.57, 106.04, 149.96, 106.04, 106.04)
    ..lineTo(106.04, 79.53)
    ..cubicTo(106.04, 64.89, 117.91, 53.02, 132.55, 53.02)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / width, size.height / height);
    final body = Paint()..color = dark ? Colors.white : _ink;
    final lines = Paint()..color = dark ? _ink : Colors.white;
    canvas.drawRect(const Rect.fromLTWH(71.14, 53.02, 281.88, 149.08), lines);
    canvas.drawPath(_body, body);
    for (final (top, length) in const [
      (249.1, 281.88),
      (297.81, 228.35),
      (346.51, 197.64),
      (395.22, 281.88),
    ]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(71.14, top, length, 28.59),
          const Radius.circular(12),
        ),
        lines,
      );
    }
  }

  @override
  bool shouldRepaint(_LogoPainter oldDelegate) => oldDelegate.dark != dark;
}
