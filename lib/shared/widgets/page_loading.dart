import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';

/// A page that waits for the net shows its SHAPE, never an empty screen with a turning wheel (full audit 2026-12-28: 234 bare
/// wheels in 161 files): the large box at the top, then rows, in the look's own colours. It fills the room it gets; inside a
/// list it is three rows high. It stands still: nothing is drawn again and again while an old phone is busy reading the answer.
///
/// For a page or a list that loads. A button that saves, a camera or a video that opens keeps its small wheel.
class AskodoxPageLoading extends StatelessWidget {
  const AskodoxPageLoading({super.key});

  @override
  Widget build(BuildContext context) {
    final te = Localizations.maybeLocaleOf(context)?.languageCode == 'te';
    return Semantics(
      label: askodoxWords(te, 'వస్తోంది', 'Loading'),
      liveRegion: true,
      child: RepaintBoundary(child: _Shape(box: AskodoxLook.cardA, edge: AskodoxLook.line, bar: AskodoxLook.line)),
    );
  }
}

class _Shape extends LeafRenderObjectWidget {
  const _Shape({required this.box, required this.edge, required this.bar});
  final Color box, edge, bar;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderShape(box, edge, bar);

  @override
  void updateRenderObject(BuildContext context, covariant RenderObject renderObject) => (renderObject as _RenderShape)
    ..box = box
    ..edge = edge
    ..bar = bar
    ..markNeedsPaint();
}

/// Drawn by hand: it needs no measuring of children, so it stands in any place the wheel stood (a list, a sheet, a dialog).
class _RenderShape extends RenderBox {
  _RenderShape(this.box, this.edge, this.bar);
  Color box, edge, bar;

  static const _inList = 204.0, _side = 16.0, _row = 68.0, _top = 104.0;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.constrain(Size(
      constraints.hasBoundedWidth ? constraints.maxWidth : 240, constraints.hasBoundedHeight ? constraints.maxHeight : _inList));

  @override
  void performLayout() => size = computeDryLayout(constraints);

  @override
  double computeMinIntrinsicWidth(double height) => 0;
  @override
  double computeMaxIntrinsicWidth(double height) => 240;
  @override
  double computeMinIntrinsicHeight(double width) => _row;
  @override
  double computeMaxIntrinsicHeight(double width) => _inList;

  @override
  void paint(PaintingContext context, Offset offset) {
    final canvas = context.canvas;
    final inside = math.min(_side, size.width / 12);
    final wide = size.width - 2 * inside;
    if (wide <= 0 || size.height <= 0) return;
    final grey = Paint()..color = bar.withValues(alpha: bar.a * 0.7);
    final card = Paint()..color = box;
    final line = Paint()
      ..color = edge
      ..style = PaintingStyle.stroke;
    void bars(double x, double y, double w, double h) => canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(offset.dx + x, offset.dy + y, math.max(0, w), h), Radius.circular(h / 2)), grey);
    void sheet(double y, double h) {
      final r = RRect.fromRectAndRadius(Rect.fromLTWH(offset.dx + inside, offset.dy + y, wide, h), const Radius.circular(16));
      canvas
        ..drawRRect(r, card)
        ..drawRRect(r, line);
    }

    canvas
      ..save()
      ..clipRect(offset & size);
    var y = 1.0; // the edge line is whole
    if (size.height >= 360) {
      // The page's large number.
      y = _side;
      sheet(y, _top);
      bars(inside + 18, y + 22, wide * 0.34, 12);
      bars(inside + 18, y + 52, wide * 0.52, 26);
      y += _top + 12;
    }
    // Only whole rows: half a row at the edge looks broken.
    for (var i = 0; i < 8 && (i == 0 || y + _row <= size.height); i++, y += _row) {
      sheet(y, _row - 8);
      canvas.drawCircle(offset + Offset(inside + 32, y + (_row - 8) / 2), 16, grey);
      bars(inside + 62, y + 17, (wide - 80) * (i.isEven ? 0.62 : 0.48), 11);
      bars(inside + 62, y + 36, (wide - 80) * (i.isEven ? 0.34 : 0.42), 9);
    }
    canvas.restore();
  }
}
