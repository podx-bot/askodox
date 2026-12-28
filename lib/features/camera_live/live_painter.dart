import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import 'live_boxes.dart';

/// The boxes with their names over the live picture (or over the still a question is about). Drawn from the list alone:
/// the page is not built again when a box moves.
class AskodoxLiveBoxes extends StatelessWidget {
  const AskodoxLiveBoxes(this.boxes, {super.key});
  final ValueListenable<List<AskodoxLiveBox>> boxes;

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: RepaintBoundary(child: CustomPaint(painter: AskodoxLivePainter(boxes), size: Size.infinite)),
      );
}

class AskodoxLivePainter extends CustomPainter {
  AskodoxLivePainter(this.boxes) : super(repaint: boxes);
  final ValueListenable<List<AskodoxLiveBox>> boxes;

  /// Red = what he asked for (owner 2026-12-28: "mark it in red, number one, number two").
  static const red = AskodoxLook.camRecButton;

  static (Color, double) look(AskodoxLiveKind k) => switch (k) {
        AskodoxLiveKind.person => (AskodoxLook.camMint, 2.5),
        AskodoxLiveKind.thing => (AskodoxLook.camText, 1.8),
        AskodoxLiveKind.move => (AskodoxLook.camMuted, 1.5),
        AskodoxLiveKind.mark => (red, 3.5),
        AskodoxLiveKind.picked => (AskodoxLook.accent, 5),
      };

  @override
  void paint(Canvas canvas, Size size) {
    for (final b in boxes.value) {
      final (color, width) = look(b.kind);
      final rect = Rect.fromLTRB(b.box.l * size.width, b.box.t * size.height, b.box.r * size.width, b.box.b * size.height);
      final round = RRect.fromRectAndRadius(rect, Radius.circular(b.kind == AskodoxLiveKind.move ? 24 : 8));
      if (b.kind == AskodoxLiveKind.picked) canvas.drawRRect(round, Paint()..color = color.withValues(alpha: 0.18));
      canvas.drawRRect(
          round,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = width
            ..color = color);
      if (b.n > 0) {
        _number(canvas, size, b, rect, color);
      } else if (b.name.isNotEmpty) {
        _label(canvas, size, b.name, rect.left, rect.top, color, AskodoxLook.inkOn(color), 13.5);
      }
    }
  }

  static TextPainter _text(String s, Color ink, double size, double room) => TextPainter(
      text: TextSpan(text: s, style: TextStyle(color: ink, fontSize: size, height: 1.2, fontWeight: FontWeight.w900)),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…')
    ..layout(maxWidth: room < 20 ? 20 : room);

  /// The number in its own red circle on the corner, the name beside it, what is read there under it, big.
  static void _number(Canvas canvas, Size size, AskodoxLiveBox b, Rect rect, Color color) {
    const r = 15.0;
    final c = Offset((rect.left + 4).clamp(r + 2, size.width - r - 2), (rect.top - 2).clamp(r + 2, size.height - r - 2));
    if (b.name.isNotEmpty) _label(canvas, size, b.name, c.dx + r - 2, c.dy + 13, color, AskodoxLook.camText, 17);
    canvas.drawCircle(c, r + 2, Paint()..color = AskodoxLook.camText);
    canvas.drawCircle(c, r, Paint()..color = color);
    final n = _text('${b.n}', AskodoxLook.inkOn(color), 17, 30);
    n.paint(canvas, c - Offset(n.width / 2, n.height / 2));
    n.dispose();
    if (b.value.isNotEmpty) _label(canvas, size, b.value, rect.left + 6, rect.bottom, color, AskodoxLook.camText, 30, ground: AskodoxLook.camScrim);
  }

  /// Letters on their own ground, ending at [bottom], never off the picture.
  static void _label(Canvas canvas, Size size, String s, double left, double bottom, Color color, Color ink, double font, {Color? ground}) {
    final text = _text(s, ink, font, size.width - 60);
    final w = text.width + 14, h = text.height + 4;
    final x = left.clamp(0.0, (size.width - w).clamp(0.0, size.width)), y = (bottom - h).clamp(0.0, (size.height - h).clamp(0.0, size.height));
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), const Radius.circular(6)), Paint()..color = ground ?? color);
    text.paint(canvas, Offset(x + 7, y + 2));
    text.dispose();
  }

  @override
  bool shouldRepaint(AskodoxLivePainter old) => !identical(old.boxes, boxes);
}
