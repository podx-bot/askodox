import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import 'eyes_logic.dart';
import 'eyes_spots.dart';
import '../../core/i18n/app_words.dart';

/// One question card that ends in at most three answers: అవును / సరిచెయ్యి / కాదు (owner's rule 2026-12-04, made
/// three on 2026-12-20: no ఆపు -- కాదు already means stop, nothing lost). [chips] sit between the line and the
/// buttons (the next guesses); a null [yes] / [edit] / [no] hides that answer. [edit] must make a real change
/// (another guess, the editable count, the setting it would use), never a dead button.
class AskodoxEyesAsk extends StatelessWidget {
  const AskodoxEyesAsk({
    super.key,
    required this.title,
    required this.line,
    required this.te,
    this.yes,
    this.edit,
    this.no,
    this.chips = const [],
    this.child,
    this.yesLabel,
    this.editLabel,
    this.noLabel,
    this.busy = false,
    this.big = false,
  });

  final String title, line;
  final bool te, busy;

  /// The question itself in big letters (the live camera: read from an arm's length).
  final bool big;
  final VoidCallback? yes, no;

  /// "సరిచెయ్యి": change what yes would do (owner 2026-12-20: the three answers are అవును / సరిచెయ్యి / కాదు).
  final VoidCallback? edit;
  final List<Widget> chips;
  final Widget? child;
  final String? yesLabel, editLabel;

  /// A question of fact or a choice says its own answers (owner 2026-12-28); అవును / సరిచెయ్యి / కాదు = something to approve.
  final String? noLabel;

  @override
  Widget build(BuildContext context) => Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title,
                style: big ? const TextStyle(fontSize: 21, height: 1.25, fontWeight: FontWeight.w900) : Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(line, style: const TextStyle(fontSize: 16)),
            if (child != null) ...[const SizedBox(height: 10), child!],
            if (chips.isNotEmpty) ...[const SizedBox(height: 8), Wrap(spacing: 8, runSpacing: 6, children: chips)],
            const SizedBox(height: 10),
            if (busy)
              const LinearProgressIndicator()
            else
              Row(children: [
                if (yes != null)
                  Expanded(
                    child: SizedBox(
                      height: 50,
                      child: FilledButton(
                          key: ValueKey('${key is ValueKey ? (key as ValueKey).value : title}-yes'),
                          onPressed: yes,
                          child: FittedBox(child: Text(yesLabel ?? (askodoxWords(te, 'అవును', 'Yes'))))),
                    ),
                  ),
                if (edit != null) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: SizedBox(
                      height: 50,
                      child: OutlinedButton(
                          key: ValueKey('${key is ValueKey ? (key as ValueKey).value : title}-edit'),
                          onPressed: edit,
                          child: FittedBox(child: Text(editLabel ?? askodoxWords(te, 'సరిచెయ్యి', 'Change')))),
                    ),
                  ),
                ],
                if (no != null) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: SizedBox(
                      height: 50,
                      child: OutlinedButton(
                          key: ValueKey('${key is ValueKey ? (key as ValueKey).value : title}-no'),
                          onPressed: no,
                          child: FittedBox(child: Text(noLabel ?? (askodoxWords(te, 'కాదు', 'No'))))),
                    ),
                  ),
                ],
              ]),
          ]),
        ),
      );
}

/// The camera's own picture (it never leaves this phone) with the drawn line, the zone and the display box.
/// A tap sets the line's next end (two taps = a new line).
class AskodoxEyesPicture extends StatefulWidget {
  const AskodoxEyesPicture(
      {super.key,
      required this.jpeg,
      this.line,
      this.zone,
      this.display,
      this.onLine,
      this.spots = const [],
      this.onBox});
  final List<int> jpeg;
  final AskodoxEyesLine? line;
  final AskodoxEyesBox? zone, display;
  final ValueChanged<AskodoxEyesLine>? onLine;

  /// Phase 2 spots drawn on the picture (each with its number); the first [selected] one is drawn thicker.
  final List<AskodoxEyesSpot> spots;

  /// Two taps on the picture = the two corners of a box (a spot, or a scale's digits).
  final ValueChanged<AskodoxEyesBox>? onBox;

  @override
  State<AskodoxEyesPicture> createState() => _AskodoxEyesPictureState();
}

class _AskodoxEyesPictureState extends State<AskodoxEyesPicture> {
  Offset? _first;

  @override
  Widget build(BuildContext context) => AspectRatio(
        aspectRatio: 16 / 9,
        child: LayoutBuilder(
          builder: (context, box) => GestureDetector(
            onTapUp: widget.onLine == null && widget.onBox == null
                ? null
                : (d) {
                    final p = Offset(d.localPosition.dx / box.maxWidth, d.localPosition.dy / box.maxHeight);
                    if (_first == null) {
                      setState(() => _first = p);
                      return;
                    }
                    final a = _first!;
                    setState(() => _first = null);
                    if (widget.onBox != null) {
                      final b = AskodoxEyesBox.from(
                          [math.min(a.dx, p.dx), math.min(a.dy, p.dy), math.max(a.dx, p.dx), math.max(a.dy, p.dy)]);
                      if (b != null) widget.onBox!(b);
                      return;
                    }
                    final l = AskodoxEyesLine(a.dx, a.dy, p.dx, p.dy, inside: widget.line?.inside ?? 'a');
                    if (l.length >= 0.1) widget.onLine!(l);
                  },
            child: Stack(fit: StackFit.expand, children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.memory(Uint8List.fromList(widget.jpeg), fit: BoxFit.fill, gaplessPlayback: true),
              ),
              CustomPaint(painter: _Marks(widget.line, widget.zone, widget.display, _first, widget.spots)),
            ]),
          ),
        ),
      );
}

class _Marks extends CustomPainter {
  _Marks(this.line, this.zone, this.display, this.first, this.spots);
  final AskodoxEyesLine? line;
  final AskodoxEyesBox? zone, display;
  final Offset? first;
  final List<AskodoxEyesSpot> spots;

  @override
  void paint(Canvas canvas, Size size) {
    Offset at(double x, double y) => Offset(x * size.width, y * size.height);
    final l = line;
    if (l != null) {
      canvas.drawLine(at(l.x1, l.y1), at(l.x2, l.y2), Paint()
        ..color = AskodoxLook.accent
        ..strokeWidth = 4);
      // the inside side: a small dot a little off the line's middle
      final mx = (l.x1 + l.x2) / 2, my = (l.y1 + l.y2) / 2;
      final len = l.length;
      final nx = (l.y2 - l.y1) / len, ny = -(l.x2 - l.x1) / len; // left of p1->p2 on screen
      final s = l.inside == 'a' ? 1 : -1;
      canvas.drawCircle(at(mx + s * nx * 0.06, my + s * ny * 0.06), 7, Paint()..color = AskodoxLook.good);
    }
    for (final (b, c) in [(zone, AskodoxLook.brandViolet), (display, AskodoxLook.good)]) {
      if (b == null) continue;
      canvas.drawRect(
          Rect.fromPoints(at(b.l, b.t), at(b.r, b.b)),
          Paint()
            ..color = c
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3);
    }
    for (final (i, s) in spots.indexed) {
      final c = s.ref == null && s.dwell ? AskodoxLook.warnStrong : AskodoxLook.brandViolet;
      canvas.drawRect(
          Rect.fromPoints(at(s.box.l, s.box.t), at(s.box.r, s.box.b)),
          Paint()
            ..color = c
            ..style = PaintingStyle.stroke
            ..strokeWidth = i == spots.length - 1 ? 4 : 2);
      final d = s.digits;
      if (d != null && d != s.box) {
        canvas.drawRect(
            Rect.fromPoints(at(d.l, d.t), at(d.r, d.b)),
            Paint()
              ..color = AskodoxLook.good
              ..style = PaintingStyle.stroke
              ..strokeWidth = 3);
      }
      final tp = TextPainter(
          text: TextSpan(
              text: '${i + 1}',
              style: TextStyle(color: AskodoxLook.camText, backgroundColor: c, fontSize: 14, fontWeight: FontWeight.w700)),
          textDirection: TextDirection.ltr)
        ..layout();
      tp.paint(canvas, at(s.box.l, s.box.t) + const Offset(3, 2));
    }
    if (first != null) canvas.drawCircle(at(first!.dx, first!.dy), 8, Paint()..color = AskodoxLook.accent);
  }

  @override
  bool shouldRepaint(_Marks old) =>
      old.line != line || old.zone != zone || old.display != display || old.first != first || old.spots != spots;
}
