import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';

/// The new look's own line marks (owner 2026-12-27: "the icon next to the logo like this everywhere"). Drawn, because a
/// Shorebird patch cannot add an icon to the release's icon font (test/config/release_icon_guard_test.dart).
enum AskodoxMark { menu, newChat }

class AskodoxMarkIcon extends StatelessWidget {
  const AskodoxMarkIcon(this.mark, {super.key, this.size = 25, this.color});
  final AskodoxMark mark;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => CustomPaint(
      size: Size.square(size), painter: _MarkPainter(mark, color ?? AskodoxLook.text));
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.mark, this.color);
  final AskodoxMark mark;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    final path = Path();
    switch (mark) {
      case AskodoxMark.menu:
        path
          ..moveTo(4, 8)
          ..lineTo(20, 8)
          ..moveTo(4, 15)
          ..lineTo(14, 15);
      case AskodoxMark.newChat:
        path
          ..moveTo(20, 12)
          ..lineTo(20, 19)
          ..lineTo(5, 19)
          ..lineTo(5, 5)
          ..lineTo(12, 5)
          ..addPolygon(const [Offset(10, 14), Offset(11, 10.5), Offset(18.5, 3), Offset(21, 5.5), Offset(13.5, 13)], true);
    }
    canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.9
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round);
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.mark != mark || old.color != color;
}

/// A 48 x 48 header button of the new look: the mark alone on the page, no box around it.
class AskodoxMarkButton extends StatelessWidget {
  const AskodoxMarkButton({super.key, required this.mark, required this.label, required this.onPressed, this.color});
  final AskodoxMark mark;
  final String label;
  final VoidCallback onPressed;

  /// Null = the page's letters.
  final Color? color;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        child: InkResponse(
          radius: 26,
          onTap: onPressed,
          child: SizedBox(width: 48, height: 48, child: Center(child: AskodoxMarkIcon(mark, color: color))),
        ),
      );
}
