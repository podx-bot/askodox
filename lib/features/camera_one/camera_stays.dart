import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';

/// How to put a camera that stays, so that nobody covers, turns or takes it unseen (owner 2026-12-28,
/// docs/designs/four-videos/camera_stays.md). One picture drawn here, five numbers, five short lines.
List<String> askodoxCameraStaysLines(bool te) => [
      askodoxWords(te, 'కెమెరా చేతికి అందనంత ఎత్తులో పెట్టండి.', 'Put the camera higher than a hand can reach.'),
      askodoxWords(te, 'రెండు కెమెరాలు ఒకదాన్ని ఒకటి చూసేలా పెట్టండి.', 'Let two cameras see each other.'),
      askodoxWords(te, 'వైర్ పైపులో వేయండి, బయటికి కనిపించకూడదు.', 'Run the wire inside a pipe, never in the open.'),
      askodoxWords(te, 'రికార్డర్ (DVR) తాళం వేసిన చోట పెట్టండి, కౌంటర్ మీద వద్దు.', 'Keep the recorder (DVR) in a locked place, not on the counter.'),
      askodoxWords(te, 'కరెంట్ పోయినా ఆగకుండా రికార్డర్‌కి, Wi-Fi కి బ్యాటరీ (UPS) పెట్టండి.', 'Put a battery (UPS) on the recorder and the Wi-Fi for power cuts.'),
    ];

class AskodoxCameraStays extends StatelessWidget {
  const AskodoxCameraStays({super.key, required this.te});
  final bool te;

  @override
  Widget build(BuildContext context) {
    final lines = askodoxCameraStaysLines(te);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(askodoxWords(te, 'కెమెరా ఎలా పెట్టాలి?', 'How should the camera be put?'),
          style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
      const SizedBox(height: 10),
      ExcludeSemantics(
        child: AspectRatio(
          aspectRatio: 1.7,
          child: CustomPaint(
              painter: _ShopWithCameras(
                  wall: AskodoxLook.raised,
                  line: AskodoxLook.muted,
                  thing: AskodoxLook.accentText,
                  mark: AskodoxLook.accent,
                  onMark: AskodoxLook.onAccent,
                  letters: DefaultTextStyle.of(context).style)),
        ),
      ),
      for (final (i, l) in lines.indexed)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CircleAvatar(
                radius: 13,
                backgroundColor: AskodoxLook.accent,
                child: Text('${i + 1}',
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: AskodoxLook.onAccent))),
            const SizedBox(width: 10),
            Expanded(child: Text(l, style: TextStyle(fontSize: 16, height: 1.4, color: AskodoxLook.text))),
          ]),
        ),
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Text(
            askodoxWords(te, 'కెమెరాకి ఏదైనా అడ్డం వచ్చినా, ఎవరైనా తిప్పినా, చూస్తున్న ఫోన్ మీకు చెప్తుంది. కొద్దిగా తిప్పితే తెలియదు.',
                'If something covers a camera or somebody turns it, the phone that watches tells you. A small turn is not noticed.'),
            style: TextStyle(fontSize: 16, height: 1.4, color: AskodoxLook.text)),
      ),
    ]);
  }
}

/// A shop from the front: two cameras high in the corners looking at each other, the pipe, the cupboard with the recorder, its battery.
class _ShopWithCameras extends CustomPainter {
  const _ShopWithCameras(
      {required this.wall, required this.line, required this.thing, required this.mark, required this.onMark, required this.letters});
  final Color wall, line, thing, mark, onMark;
  final TextStyle letters;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 340, size.height / 200);
    final fill = Paint()..color = wall;
    final edge = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final solid = Paint()..color = thing;
    canvas.drawRRect(RRect.fromLTRBR(4, 4, 336, 196, const Radius.circular(14)), fill);
    canvas.drawLine(const Offset(4, 172), const Offset(336, 172), edge);

    // what each camera sees: to the other one
    final sees = Paint()..color = thing.withValues(alpha: .13);
    canvas.drawPath(Path()..addPolygon(const [Offset(52, 44), Offset(300, 22), Offset(300, 120)], true), sees);
    canvas.drawPath(Path()..addPolygon(const [Offset(288, 44), Offset(40, 22), Offset(40, 120)], true), sees);

    // a person, for the height
    canvas.drawCircle(const Offset(120, 104), 10, edge);
    canvas.drawLine(const Offset(120, 114), const Offset(120, 148), edge);
    canvas.drawLine(const Offset(120, 148), const Offset(110, 172), edge);
    canvas.drawLine(const Offset(120, 148), const Offset(130, 172), edge);
    canvas.drawLine(const Offset(120, 122), const Offset(106, 138), edge);
    canvas.drawLine(const Offset(120, 122), const Offset(134, 138), edge);

    // the pipe with the wire: along the ceiling, down into the cupboard
    final pipe = Paint()
      ..color = line
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(Path()..addPolygon(const [Offset(36, 34), Offset(36, 16), Offset(304, 16), Offset(304, 34)], false), pipe);
    canvas.drawPath(Path()..addPolygon(const [Offset(236, 16), Offset(236, 122)], false), pipe);

    for (final (x, tilt) in const [(36.0, .22), (304.0, math.pi - .22)]) {
      canvas.save();
      canvas.translate(x, 42);
      canvas.rotate(tilt);
      canvas.drawRRect(RRect.fromLTRBR(-14, -8, 12, 8, const Radius.circular(4)), solid);
      canvas.drawRect(const Rect.fromLTWH(12, -5, 6, 10), solid);
      canvas.restore();
    }

    // the cupboard with its lock: the recorder above, the battery below
    canvas.drawRRect(RRect.fromLTRBR(200, 122, 276, 172, const Radius.circular(4)), edge);
    canvas.drawRRect(RRect.fromLTRBR(207, 128, 255, 143, const Radius.circular(3)), solid);
    canvas.drawRRect(RRect.fromLTRBR(207, 150, 247, 167, const Radius.circular(3)), solid);
    canvas.drawRect(const Rect.fromLTWH(247, 155, 4, 7), solid);
    canvas.drawCircle(const Offset(267, 147), 4, solid);

    _number(canvas, '1', const Offset(62, 66));
    _number(canvas, '2', const Offset(170, 62));
    _number(canvas, '3', const Offset(236, 96));
    _number(canvas, '4', const Offset(290, 132));
    _number(canvas, '5', const Offset(190, 159));
  }

  void _number(Canvas canvas, String n, Offset at) {
    canvas.drawCircle(at, 11, Paint()..color = mark);
    final text = TextPainter(
        text: TextSpan(text: n, style: TextStyle(fontFamily: letters.fontFamily, fontSize: 14, fontWeight: FontWeight.w900, color: onMark)),
        textDirection: TextDirection.ltr)
      ..layout();
    text.paint(canvas, at - Offset(text.width / 2, text.height / 2));
    text.dispose();
  }

  @override
  bool shouldRepaint(_ShopWithCameras old) => old.wall != wall || old.thing != thing || old.mark != mark;
}
