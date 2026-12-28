import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../config/theme/askodox_look.dart';
import '../domain/live_face.dart';

/// A small drawn face that DOES the move that is asked (owner 2026-12-28: "no animation shows how to turn the head or
/// blink"): the head goes to both sides, up and down, or the eyes close and open, again and again. [move] null = it looks
/// straight. Drawn here, so there is no picture to download.
class AskodoxMoveFace extends StatefulWidget {
  const AskodoxMoveFace({super.key, required this.move, this.size = 96, this.at});
  final AskodoxLiveMove? move;
  final double size;

  /// Fixed moment 0..1 (tests and pictures); null = it moves.
  final double? at;

  @override
  State<AskodoxMoveFace> createState() => _AskodoxMoveFaceState();
}

class _AskodoxMoveFaceState extends State<AskodoxMoveFace> with SingleTickerProviderStateMixin {
  late final AnimationController _clock = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600));

  @override
  void initState() {
    super.initState();
    if (widget.at == null) _clock.repeat();
  }

  @override
  void didUpdateWidget(AskodoxMoveFace old) {
    super.didUpdateWidget(old);
    // A new move starts from the straight look.
    if (old.move != widget.move && widget.at == null) {
      _clock
        ..reset()
        ..repeat();
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: SizedBox.square(
          dimension: widget.size,
          child: AnimatedBuilder(
            animation: _clock,
            builder: (_, __) => CustomPaint(painter: _FacePainter(widget.move, widget.at ?? _clock.value)),
          ),
        ),
      );
}

/// -1..1 over one round: rests straight, goes one way, rests, goes the other way.
double askodoxMoveSwing(double t) {
  double hump(double from, double to) {
    if (t <= from || t >= to) return 0;
    final x = (t - from) / (to - from);
    // out, a short stay, back
    if (x < .3) return Curves.easeInOut.transform(x / .3);
    if (x > .7) return Curves.easeInOut.transform((1 - x) / .3);
    return 1;
  }

  return hump(.05, .48) - hump(.52, .95);
}

class _FacePainter extends CustomPainter {
  _FacePainter(this.move, this.t);
  final AskodoxLiveMove? move;
  final double t;

  // Only the skin has a colour of its own; the rest comes from the app's look.
  static const _skin = Color(0xFFE8B98A), _ear = Color(0xFFD49F6E), _ink = AskodoxLook.onAccent, _hair = _ink;
  static const _shirt = AskodoxLook.tileTeal, _ring = AskodoxLook.tileSea;
  static Color get _gold => AskodoxLook.accent;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.width / 2;
    canvas.translate(r, r);
    canvas.scale(r / 50); // the drawing below lives in a circle of 50
    canvas.drawCircle(Offset.zero, 50, Paint()..color = _ring);
    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: 50)));
    final swing = askodoxMoveSwing(t);
    final yaw = move == AskodoxLiveMove.turn ? swing : 0.0;
    final nod = move == AskodoxLiveMove.nod ? -swing : 0.0; // first up, then down
    final shut = move == AskodoxLiveMove.blink ? swing.abs() : 0.0;

    // neck and shirt stay; only the head moves
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTRB(-8, 16, 8, 40), const Radius.circular(6)), Paint()..color = _ear);
    canvas.drawOval(const Rect.fromLTRB(-34, 32, 34, 78), Paint()..color = _shirt);

    canvas.translate(yaw * 3, nod * 4);
    // ears: the one on the far side goes behind the head
    canvas.drawCircle(Offset(-23 + yaw * 7, nod * -3), 5, Paint()..color = _ear);
    canvas.drawCircle(Offset(23 + yaw * 7, nod * -3), 5, Paint()..color = _ear);
    canvas.drawOval(const Rect.fromLTRB(-23, -30, 23, 27), Paint()..color = _skin);
    // hair: more of it shows when the head goes down
    final brow = -14.0 + nod * 9;
    canvas.save();
    canvas.clipPath(Path()..addOval(const Rect.fromLTRB(-24.5, -32, 24.5, 28)));
    canvas.drawPath(
        Path()
          ..moveTo(-30, -40)
          ..lineTo(30, -40)
          ..lineTo(30, brow + 2)
          ..quadraticBezierTo(yaw * 14, brow - 9, -30, brow + 2)
          ..close(),
        Paint()..color = _hair);
    // the face itself slides on the round head
    canvas.translate(yaw * 13, nod * 10);
    final ink = Paint()
      ..color = _ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    for (final x in const [-9.0, 9.0]) {
      if (shut > .5) {
        canvas.drawArc(Rect.fromCenter(center: Offset(x, -3), width: 9, height: 6), 0, math.pi, false, ink);
      } else {
        canvas.drawOval(Rect.fromCenter(center: Offset(x, -2), width: 8.5, height: 8.5 * (1 - shut)), Paint()..color = AskodoxBoardArt.white);
        canvas.drawCircle(Offset(x + yaw * 1.5, -2 + nod * 1.5), 2.6 * (1 - shut * .6), Paint()..color = _ink);
      }
      canvas.drawLine(Offset(x - 4.5, -10), Offset(x + 4.5, -10), ink);
    }
    canvas.drawLine(Offset(yaw * 2, 1), Offset(yaw * 4, 7), ink..strokeWidth = 2);
    canvas.drawArc(const Rect.fromLTRB(-7, 8, 7, 17), .25, math.pi - .5, false, ink..strokeWidth = 2.2);
    canvas.restore();
    canvas.restore();
    if (swing != 0 && move != AskodoxLiveMove.blink && move != null) _arrow(canvas, Offset(yaw, nod));
  }

  /// A gold arrow at the edge: which way.
  void _arrow(Canvas canvas, Offset way) {
    final p = Offset(way.dx.sign * 40, way.dy.sign * 40);
    canvas.save();
    canvas.translate(p.dx, p.dy);
    canvas.rotate(math.atan2(way.dy, way.dx));
    canvas.drawPath(
        Path()
          ..moveTo(7, 0)
          ..lineTo(-4, -8)
          ..lineTo(-4, 8)
          ..close(),
        Paint()..color = _gold.withValues(alpha: math.max(way.dx.abs(), way.dy.abs()).clamp(0.0, 1.0)));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_FacePainter old) => old.t != t || old.move != move;
}
