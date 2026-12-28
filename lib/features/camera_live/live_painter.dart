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

  static (Color, double) look(AskodoxLiveKind k) => switch (k) {
        AskodoxLiveKind.person => (AskodoxLook.camMint, 2.5),
        AskodoxLiveKind.thing => (AskodoxLook.camText, 1.8),
        AskodoxLiveKind.move => (AskodoxLook.camMuted, 1.5),
        AskodoxLiveKind.place => (AskodoxLook.camSoft, 2.5),
        AskodoxLiveKind.asked => (AskodoxLook.accent, 4),
        AskodoxLiveKind.confirmed => (AskodoxLook.brandLight, 3.5),
      };

  @override
  void paint(Canvas canvas, Size size) {
    for (final b in boxes.value) {
      final (color, width) = look(b.kind);
      final rect = Rect.fromLTRB(b.box.l * size.width, b.box.t * size.height, b.box.r * size.width, b.box.b * size.height);
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..color = color;
      final round = RRect.fromRectAndRadius(rect, Radius.circular(b.kind == AskodoxLiveKind.move ? 24 : 8));
      if (b.kind == AskodoxLiveKind.asked) canvas.drawRRect(round, Paint()..color = color.withValues(alpha: 0.18));
      canvas.drawRRect(round, paint);
      if (b.name.isEmpty) continue;
      final big = b.kind == AskodoxLiveKind.asked || b.kind == AskodoxLiveKind.confirmed;
      final text = TextPainter(
          text: TextSpan(
              text: b.name, style: TextStyle(color: AskodoxLook.inkOn(color), fontSize: big ? 17 : 13.5, fontWeight: FontWeight.w800)),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…')
        ..layout(maxWidth: size.width - 16);
      final w = text.width + 12, h = text.height + 4;
      final x = rect.left.clamp(0.0, (size.width - w).clamp(0.0, size.width));
      final y = rect.top - h >= 0 ? rect.top - h : rect.top; // above the box, inside it at the top edge
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), const Radius.circular(6)), Paint()..color = color);
      text.paint(canvas, Offset(x + 6, y + 2));
      text.dispose();
    }
  }

  @override
  bool shouldRepaint(AskodoxLivePainter old) => !identical(old.boxes, boxes);
}
