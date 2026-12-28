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
        child: RepaintBoundary(child: CustomPaint(painter: AskodoxLivePainter(boxes, DefaultTextStyle.of(context).style), size: Size.infinite)),
      );
}

class AskodoxLivePainter extends CustomPainter {
  AskodoxLivePainter(this.boxes, [this.letters = const TextStyle()]) : super(repaint: boxes);
  final ValueListenable<List<AskodoxLiveBox>> boxes;

  /// The page's own letters (their family only).
  final TextStyle letters;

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
    final used = <Rect>[]; // names lie beside each other, never on each other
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
    }
    // every name over every box
    for (final b in boxes.value) {
      final color = look(b.kind).$1;
      final rect = Rect.fromLTRB(b.box.l * size.width, b.box.t * size.height, b.box.r * size.width, b.box.b * size.height);
      if (b.n > 0) {
        _number(canvas, size, b, rect, color, used);
      } else if (b.name.isNotEmpty) {
        _label(canvas, size, b.name, rect.left, rect.top, color, AskodoxLook.inkOn(color), 13.5);
      }
    }
  }

  TextPainter _text(String s, Color ink, double size, double room) => TextPainter(
      text: TextSpan(
          text: s,
          style: TextStyle(
              color: ink, fontSize: size, height: 1.2, fontWeight: FontWeight.w900, fontFamily: letters.fontFamily, fontFamilyFallback: letters.fontFamilyFallback)),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…')
    ..layout(maxWidth: room < 20 ? 20 : room);

  /// The number in its own red circle with the name behind it on the corner of the box; what is read there big under the box.
  void _number(Canvas canvas, Size size, AskodoxLiveBox b, Rect rect, Color color, List<Rect> used) {
    const r = 15.0, tall = 2 * r + 4;
    final name = b.name.isEmpty ? null : _text(b.name, AskodoxLook.camText, 17, size.width - 80);
    final wide = tall + (name == null ? 0 : name.width + 10);
    final x = (rect.left - r).clamp(0.0, (size.width - wide).clamp(0.0, size.width));
    var y = (rect.top - r - 2).clamp(0.0, (size.height - tall).clamp(0.0, size.height));
    for (var i = 0; i < 4 && used.any((u) => u.overlaps(Rect.fromLTWH(x, y, wide, tall))) && y + 2 * tall <= size.height; i++) {
      y += tall;
    }
    used.add(Rect.fromLTWH(x, y, wide, tall));
    final c = Offset(x + r + 2, y + r + 2);
    if (name != null) {
      final h = name.height + 4;
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(c.dx, c.dy - h / 2, wide - r - 2, h), const Radius.circular(6)), Paint()..color = color);
      name
        ..paint(canvas, Offset(c.dx + r + 5, c.dy - name.height / 2))
        ..dispose();
    }
    canvas.drawCircle(c, r + 2, Paint()..color = AskodoxLook.camText);
    canvas.drawCircle(c, r, Paint()..color = color);
    final n = _text('${b.n}', AskodoxLook.inkOn(color), 17, 30);
    n.paint(canvas, c - Offset(n.width / 2, n.height / 2));
    n.dispose();
    if (b.value.isEmpty) return;
    // under the box when there is room, else under the name: the display itself stays in sight
    const high = 40.0;
    _label(canvas, size, b.value, rect.left + 4, rect.bottom + high + 2 <= size.height ? rect.bottom + high + 2 : y + tall + high, color, AskodoxLook.camText, 30,
        ground: AskodoxLook.camScrim);
  }

  /// Letters on their own ground, ending at [bottom], never off the picture.
  void _label(Canvas canvas, Size size, String s, double left, double bottom, Color color, Color ink, double font, {Color? ground}) {
    final text = _text(s, ink, font, size.width - 60);
    final w = text.width + 14, h = text.height + 4;
    final x = left.clamp(0.0, (size.width - w).clamp(0.0, size.width)), y = (bottom - h).clamp(0.0, (size.height - h).clamp(0.0, size.height));
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), const Radius.circular(6)), Paint()..color = ground ?? color);
    text.paint(canvas, Offset(x + 7, y + 2));
    text.dispose();
  }

  @override
  bool shouldRepaint(AskodoxLivePainter old) => !identical(old.boxes, boxes) || old.letters != letters;
}
