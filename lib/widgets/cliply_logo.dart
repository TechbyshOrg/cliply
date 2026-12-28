import 'package:flutter/material.dart';

/// The Cliply mark without its launcher tile: violet on light surfaces, white
/// on dark ones. The paths are those of `branding/Cliply-Purple.svg` and
/// `Cliply-White.svg`, drawn directly so no SVG library is needed.
class CliplyLogo extends StatelessWidget {
  const CliplyLogo({super.key, this.height = 28});

  final double height;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ExcludeSemantics(
      child: CustomPaint(
        size: Size(height * _MarkPainter.aspect, height),
        painter: _MarkPainter(dark),
      ),
    );
  }
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.dark);

  final bool dark;

  /// The mark's own bounds inside the 1024-unit artwork.
  static const Rect _bounds = Rect.fromLTRB(252, 210, 772, 811);
  static final double aspect = _bounds.width / _bounds.height;

  static const Radius _slot = Radius.circular(29);

  static final Path _body = Path()
    ..fillType = PathFillType.evenOdd
    // Clipboard, with the lower right corner cut for the fold.
    ..moveTo(370, 210)
    ..lineTo(654, 210)
    ..cubicTo(733, 210, 772, 264, 772, 328)
    ..lineTo(772, 642)
    ..quadraticBezierTo(772, 657, 761, 668)
    ..lineTo(629, 800)
    ..quadraticBezierTo(618, 811, 603, 811)
    ..lineTo(370, 811)
    ..cubicTo(304, 811, 252, 759, 252, 693)
    ..lineTo(252, 328)
    ..cubicTo(252, 262, 304, 210, 370, 210)
    ..close()
    // Clip cutout.
    ..moveTo(395, 288)
    ..arcToPoint(const Offset(453, 288), radius: _slot)
    ..lineTo(453, 303)
    ..quadraticBezierTo(453, 333, 483, 333)
    ..lineTo(541, 333)
    ..quadraticBezierTo(571, 333, 571, 303)
    ..lineTo(571, 288)
    ..arcToPoint(const Offset(629, 288), radius: _slot)
    ..lineTo(629, 303)
    ..cubicTo(629, 352, 590, 391, 541, 391)
    ..lineTo(483, 391)
    ..cubicTo(434, 391, 395, 352, 395, 303)
    ..close()
    // Two lines of text.
    ..addRRect(RRect.fromLTRBR(327, 480, 697, 526, const Radius.circular(23)))
    ..addRRect(RRect.fromLTRBR(327, 573, 550, 619, const Radius.circular(23)));

  static final Path _fold = Path()
    ..moveTo(596, 811)
    ..lineTo(596, 722)
    ..cubicTo(596, 676, 630, 642, 676, 642)
    ..lineTo(772, 642)
    ..quadraticBezierTo(772, 657, 761, 668)
    ..lineTo(629, 800)
    ..quadraticBezierTo(618, 811, 603, 811)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..scale(size.height / _bounds.height)
      ..translate(-_bounds.left, -_bounds.top)
      ..drawPath(
        _body,
        Paint()..color = dark ? Colors.white : const Color(0xFF604CF6),
      )
      ..drawPath(
        _fold,
        Paint()
          ..color = dark ? const Color(0xFFCAC5FF) : const Color(0xFFA397FF),
      );
  }

  @override
  bool shouldRepaint(_MarkPainter oldDelegate) => oldDelegate.dark != dark;
}
