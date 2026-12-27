import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';

/// The ONE in-app ASKODOX logo (brain circuit + arrow "D"). Same artwork as
/// the launcher icon (android/app/src/main/res/mipmap-*). [boxed] draws the
/// dark rounded app-icon tile; otherwise the bare mark (for dark surfaces).
///
/// New look (owner 2026-12-27): the same shape in his chosen colours (teal tile, cream brain, gold arrow), DRAWN here so
/// it reaches phones in a patch: a patch cannot carry a new picture file.
class AskodoxLogo extends StatelessWidget {
  const AskodoxLogo({super.key, this.size = 28, this.boxed = true});

  final double size;
  final bool boxed;

  @override
  Widget build(BuildContext context) {
    if (AskodoxLook.fresh) {
      return Semantics(
        key: const Key('askodoxLogo'),
        image: true,
        label: 'ASKODOX',
        child: CustomPaint(size: Size.square(size), painter: AskodoxLogoPainter(boxed: boxed)),
      );
    }
    return Image.asset(
      boxed ? 'assets/brand/askodox_icon.png' : 'assets/brand/askodox_mark.png',
      key: const Key('askodoxLogo'),
      width: size,
      height: size,
      filterQuality: FilterQuality.medium,
      semanticLabel: 'ASKODOX',
      errorBuilder: (_, __, ___) => SizedBox(width: size, height: size),
    );
  }
}

/// The logo's own lines (`assets/brand/askodox_logo_source.svg`, 108 x 108): the shape is never changed, only its colours.
class AskodoxLogoPainter extends CustomPainter {
  const AskodoxLogoPainter({this.boxed = true});
  final bool boxed;

  static Path _brain() => Path()
    ..moveTo(52, 26.5)
    ..cubicTo(48.5, 23.5, 42.5, 23, 39, 26.5)
    ..cubicTo(33.5, 24.5, 27.5, 28, 27, 33.5)
    ..cubicTo(21.5, 35, 19, 40.5, 21, 45.5)
    ..cubicTo(17, 49.5, 17, 56.5, 21, 60)
    ..cubicTo(18.5, 65.5, 21.5, 71.5, 27.5, 72.5)
    ..cubicTo(29, 78.5, 35, 82, 41, 80)
    ..cubicTo(44.5, 82.5, 49.5, 82.5, 52, 80)
    ..moveTo(52, 26.5)
    ..lineTo(52, 80);

  static const _traces = <List<Offset>>[
    [Offset(52, 34), Offset(44, 34), Offset(40, 30.5)],
    [Offset(52, 42), Offset(38, 42), Offset(33, 37)],
    [Offset(52, 50), Offset(42, 50)],
    [Offset(52, 57), Offset(36, 57), Offset(31, 52)],
    [Offset(52, 65), Offset(45, 65), Offset(40, 70)],
    [Offset(52, 73.5), Offset(47, 73.5)],
  ];

  static const _nodes = <Offset>[
    Offset(38.6, 29.2), Offset(31.4, 35.4), Offset(39.6, 50), Offset(29.4, 50.4), Offset(38.4, 71.6), Offset(44.7, 73.5),
  ];

  static Path _arrow() => Path()
    ..fillType = PathFillType.evenOdd
    ..moveTo(57.5, 26.5)
    ..lineTo(66, 26.5)
    ..quadraticBezierTo(69, 26.5, 70.8, 29)
    ..lineTo(86, 51)
    ..quadraticBezierTo(88, 54, 86, 57)
    ..lineTo(70.8, 79)
    ..quadraticBezierTo(69, 81.5, 66, 81.5)
    ..lineTo(57.5, 81.5)
    ..close()
    ..moveTo(64, 36.5)
    ..lineTo(64, 71.5)
    ..lineTo(76.5, 54)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 108, size.height / 108);
    if (boxed) {
      canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(0, 0, 108, 108), const Radius.circular(26)),
          Paint()..color = AskodoxLook.logoTile);
    }
    Paint line(double width) => Paint()
      ..color = AskodoxLook.logoBrain
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(_brain(), line(3.4));
    final traces = Path();
    for (final t in _traces) {
      traces.addPolygon(t, false);
    }
    canvas.drawPath(traces, line(2.4));
    final hole = Paint()..color = AskodoxLook.logoTile;
    for (final n in _nodes) {
      canvas.drawCircle(n, 2.3, hole);
      canvas.drawCircle(n, 2.3, line(1.8));
    }
    canvas.drawPath(_arrow(), Paint()..color = AskodoxLook.logoArrow);
    canvas.restore();
  }

  @override
  bool shouldRepaint(AskodoxLogoPainter old) => old.boxed != boxed;
}
