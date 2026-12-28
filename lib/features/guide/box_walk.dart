import 'dart:async';

import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import '../../shared/widgets/askodox_fill_bar.dart' show AskodoxFillField;
import '../../shared/widgets/page_boxes.dart';
import 'box_check.dart';
import 'guide_watch.dart' show AskodoxFieldGuideInfo;
import '../../core/i18n/app_words.dart';

/// Owner 2026-12-14 (design canvas RJMwMCayFXpPgzVdhMn31W, board "బాక్స్ గైడ్"): the guide lights up ONE box of the
/// page at a time -- the rest of the page goes dim, the box gets a gold ring -- and says "ఇక్కడ ఇది రాయండి, ఇలా
/// రాయొచ్చు" with 2-3 examples. A tap on an example fills the box and goes on to the next box. At the end ASKODOX reads
/// back what was written: అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు; సరిచెయ్యి = back to the first box to
/// change it). The walk itself ends with ముగించు. Nothing is saved by the guide: Save stays the person's own tap.

/// Gold of the ring (the app's gold, option E).
const askodoxWalkGold = AskodoxLook.guideGold;

/// The most boxes one walk goes through (a long form gets its first boxes; the rest the person sees by themselves).
const askodoxWalkMaxBoxes = 8;

/// One box the walk lights up.
class AskodoxWalkBox {
  AskodoxWalkBox({required this.field, required this.element, this.info});
  final AskodoxFillField field;
  final Element element;
  final AskodoxFieldGuideInfo? info;

  String get label => field.label;
  TextEditingController? get controller => field.controller;

  bool get alive => element.mounted && element.renderObject is RenderBox && (element.renderObject as RenderBox).attached;

  /// What is wrong with what is written in it now (a 9-digit phone), or null. Checked on the phone only.
  AskodoxBoxMistake? get mistake {
    final keyboard = switch (field.kind) {
      'phone' => TextInputType.phone,
      'number' => TextInputType.number,
      _ => TextInputType.text,
    };
    final kind = askodoxCheckKind(field.label, keyboard);
    return kind == null ? null : askodoxBoxMistake(kind, controller?.text ?? '');
  }

  /// Where the box is on the screen (null = it went away).
  Rect? get globalRect {
    if (!alive) return null;
    final box = element.renderObject as RenderBox;
    if (!box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }
}

/// The boxes of the page in front that the walk can light up: typing boxes with a name, never search boxes, never
/// hidden / read-only ones (passwords, OTP: the person types those), the person's order on the screen.
List<AskodoxWalkBox> askodoxWalkBoxes([Element? root]) {
  final found = askodoxFindScreenBoxElements(root ?? WidgetsBinding.instance.rootElement);
  return [
    for (final (field, element) in found)
      if (field.kind != 'search' && field.controller != null)
        AskodoxWalkBox(field: field, element: element, info: element.findAncestorWidgetOfExactType<AskodoxFieldGuideInfo>()),
  ].take(askodoxWalkMaxBoxes).toList();
}

/// The words for one box: what to write, and up to 3 examples.
class AskodoxWalkWords {
  const AskodoxWalkWords(this.line, [this.examples = const []]);
  final String line;
  final List<String> examples;
}

/// What the walk says on a box, from the box's own guide when it has one, else from its name.
AskodoxWalkWords askodoxWalkLine(AskodoxWalkBox box, bool te) {
  final info = box.info;
  final name = info == null ? box.label.trim() : (te ? info.titleTe : askodoxInWords(info.titleEn)).trim();
  final why = info == null ? '' : (te ? info.te : askodoxInWords(info.en)).trim();
  final eg = info == null ? '' : ((te ? info.exampleTe : askodoxInWords(info.exampleEn)) ?? '').trim();
  final buf = StringBuffer();
  if (te) {
    buf.write(name.isEmpty ? 'ఇక్కడ అడిగిన వివరం రాయండి.' : 'ఇక్కడ "$name" రాయండి.');
  } else {
    buf.write(name.isEmpty ? 'Write what is asked here.' : 'Write the "$name" here.');
  }
  if (why.isNotEmpty) buf.write(' $why');
  return AskodoxWalkWords(buf.toString(), [if (eg.isNotEmpty) eg]);
}

/// The read-back at the end: "Product name: Chicken, Price: 240".
String askodoxWalkReadBack(List<AskodoxWalkBox> boxes, bool te) {
  final parts = [
    for (final b in boxes)
      if ((b.controller?.text.trim() ?? '').isNotEmpty) '${b.label}: ${b.controller!.text.trim()}',
  ];
  if (parts.isEmpty) {
    return askodoxWords(te, 'ఇంకా ఏ బాక్స్‌లోనూ రాయలేదు. మళ్లీ మొదటి బాక్స్ చూపించనా?', 'Nothing is written yet. Show the first box again?');
  }
  for (final b in boxes) {
    final wrong = b.mistake;
    if (wrong != null) return '${b.label}: ${wrong.line(te)} ${askodoxWords(te, 'అలాగే ఉంచనా?', 'Keep it like that?')}';
  }
  return te
      ? 'మీరు రాసింది: ${parts.join(', ')}. సరిగ్గా ఉందా?'
      : askodoxFill('You wrote: {0}. Is that right?', [parts.join(', ')]);
}

/// The walk over the page: dims everything except the lit box, and shows the words box beside it. Touches on the dim
/// part reach the page (the person can tap the lit box and type). [words] may bring better words / examples later
/// (the server's hint for that box); [speak] says a line aloud.
class AskodoxBoxWalkLayer extends StatefulWidget {
  const AskodoxBoxWalkLayer({
    super.key,
    required this.boxes,
    required this.te,
    required this.onEnd,
    this.intro = '',
    this.words,
    this.speak,
    this.hear,
  });

  final List<AskodoxWalkBox> boxes;
  final bool te;

  /// What the page is for, written above the first box's words.
  final String intro;

  /// [confirmed] = the person said అవును to the read-back.
  final void Function(bool confirmed) onEnd;
  final Future<AskodoxWalkWords?> Function(AskodoxWalkBox box)? words;
  final void Function(String line)? speak;

  /// The speaker button: says the line even when the help's voice is off (the person asked).
  final void Function(String line)? hear;

  @override
  State<AskodoxBoxWalkLayer> createState() => _AskodoxBoxWalkLayerState();
}

class _AskodoxBoxWalkLayerState extends State<AskodoxBoxWalkLayer> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))..repeat(reverse: true);
  int _i = 0;
  bool _readBack = false;
  final Map<int, AskodoxWalkWords> _better = {};
  int _turn = 0;

  /// The lit box holds something wrong: said once on "Next"; the same value again goes on (it never blocks).
  AskodoxBoxMistake? _wrong;
  final Map<int, String> _told = {};

  bool get _te => widget.te;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _show(0));
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  AskodoxWalkWords _wordsFor(int i) => _better[i] ?? askodoxWalkLine(widget.boxes[i], _te);

  Future<void> _show(int i) async {
    if (!mounted) return;
    if (i >= widget.boxes.length) {
      setState(() => _readBack = true);
      widget.speak?.call(askodoxWalkReadBack(widget.boxes, _te));
      return;
    }
    final turn = ++_turn;
    setState(() {
      _i = i;
      _readBack = false;
      _wrong = null;
    });
    final box = widget.boxes[i];
    if (box.alive) {
      try {
        await Scrollable.ensureVisible(box.element, duration: const Duration(milliseconds: 250), alignment: 0.3);
      } catch (_) {}
    }
    if (!mounted || turn != _turn) return;
    final w = _wordsFor(i);
    widget.speak?.call(w.line + (w.examples.isEmpty ? '' : (askodoxWords(_te, ' ఉదాహరణ: ', ' Example: ')) + w.examples.first));
    final more = widget.words == null ? null : await widget.words!(box);
    if (!mounted || more == null || (more.line.isEmpty && more.examples.isEmpty)) return;
    final base = askodoxWalkLine(box, _te);
    setState(() => _better[i] = AskodoxWalkWords(
        more.line.isEmpty ? base.line : more.line, {...base.examples, ...more.examples}.take(3).toList()));
  }

  void _next() {
    final box = widget.boxes[_i];
    final value = box.controller?.text.trim() ?? '';
    final wrong = box.mistake;
    if (wrong != null && _told[_i] != value) {
      _told[_i] = value;
      setState(() => _wrong = wrong);
      widget.speak?.call(wrong.say(_te));
      return;
    }
    unawaited(_show(_i + 1));
  }

  void _pick(String value) {
    final box = widget.boxes[_i];
    final c = box.controller;
    if (c != null) {
      c.value = TextEditingValue(text: value, selection: TextSelection.collapsed(offset: value.length));
      try {
        box.field.apply?.call(value);
      } catch (_) {}
    }
    unawaited(_show(_i + 1));
  }

  Widget _button(String key, String label, VoidCallback onTap, {IconData? icon, bool main = false}) => main
      ? FilledButton.icon(
          key: Key(key),
          style: FilledButton.styleFrom(
              backgroundColor: AskodoxLook.accentText, foregroundColor: AskodoxLook.mockPage, minimumSize: const Size(48, 48)),
          onPressed: onTap,
          icon: Icon(icon ?? Icons.arrow_forward_rounded, size: 18),
          label: Text(label))
      : OutlinedButton.icon(
          key: Key(key),
          style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: onTap,
          icon: Icon(icon ?? Icons.arrow_back_rounded, size: 18),
          label: Text(label));

  Widget _card(Widget child) => Material(
        color: AskodoxLook.sheet,
        elevation: 8,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18), border: Border.all(color: askodoxWalkGold, width: 2)),
          child: child,
        ),
      );

  Widget _boxCard() {
    final n = widget.boxes.length;
    final w = _wordsFor(_i);
    return _card(Column(key: const Key('askodoxBoxWalkCard'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(
          child: Text(_te ? 'బాక్స్ ${_i + 1} / $n' : askodoxFill('Box {0} of {1}', [_i + 1, n]),
              key: const Key('askodoxBoxWalkCount'),
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AskodoxLook.warnStrong)),
        ),
        if (widget.hear != null)
          askodoxLayerIcon('askodoxBoxWalkHear', Icons.volume_up_rounded, askodoxWords(_te, 'వినిపించు', 'Hear it'),
              () => widget.hear!(_wrong?.say(_te) ?? w.line)),
      ]),
      if (_i == 0 && widget.intro.trim().isNotEmpty) ...[
        const SizedBox(height: 4),
        Text(widget.intro.trim(),
            key: const Key('askodoxBoxWalkIntro'),
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13.5, height: 1.3, color: AskodoxLook.muted)),
      ],
      const SizedBox(height: 4),
      Text(w.line, key: const Key('askodoxBoxWalkLine'), style: TextStyle(fontSize: 15.5, height: 1.35, color: AskodoxLook.text)),
      if (_wrong != null) ...[
        const SizedBox(height: 6),
        Text('${askodoxWords(_te, 'ఇలా కాదు. ', 'Not like this. ')}${_wrong!.line(_te)}',
            key: const Key('askodoxBoxWalkWrong'),
            style: const TextStyle(fontSize: 15, height: 1.35, fontWeight: FontWeight.w700, color: AskodoxLook.camRec)),
      ],
      if (w.examples.isNotEmpty) ...[
        const SizedBox(height: 6),
        Text(askodoxWords(_te, 'ఉదాహరణలు — నొక్కితే నింపుతా:', 'Examples — tap one to fill it:'),
            style: TextStyle(fontSize: 12.5, color: AskodoxLook.muted)),
        const SizedBox(height: 4),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final (k, e) in w.examples.indexed)
            ActionChip(key: Key('askodoxBoxWalkExample-$k'), label: Text(e), onPressed: () => _pick(e)),
        ]),
      ],
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 6, children: [
        if (_i > 0)
          _button('askodoxBoxWalkBack', askodoxWords(_te, 'వెనక్కి', 'Back'), () => unawaited(_show(_i - 1))),
        _button('askodoxBoxWalkNext', askodoxWords(_te, 'తర్వాత', 'Next'), _next, main: true),
        _button('askodoxBoxWalkStop', askodoxWords(_te, 'ముగించు', 'Finish'), () => widget.onEnd(false), icon: Icons.stop_rounded),
      ]),
    ]));
  }

  Widget _readBackCard() => _card(Column(key: const Key('askodoxBoxWalkReadBack'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(askodoxWalkReadBack(widget.boxes, _te), style: TextStyle(fontSize: 15.5, height: 1.35, color: AskodoxLook.text)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 6, children: [
          _button('askodoxBoxWalkYes', askodoxWords(_te, 'అవును', 'Yes'), () {
            widget.speak?.call(askodoxWords(_te, 'సరే. ఇప్పుడు పేజీలో సేవ్ / పంపు బటన్ నొక్కండి.', 'Good. Now tap the page\'s Save / Send button.'));
            widget.onEnd(true);
          }, icon: Icons.check_rounded, main: true),
          _button('askodoxBoxWalkEdit', askodoxWords(_te, 'సరిచెయ్యి', 'Change'), () => unawaited(_show(0)), icon: Icons.edit_rounded),
          _button('askodoxBoxWalkEnd', askodoxWords(_te, 'కాదు', 'No'), () => widget.onEnd(false), icon: Icons.close_rounded),
        ]),
      ]));

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, size) {
      return AnimatedBuilder(
        animation: _pulse,
        builder: (context, _) {
          Rect? hole;
          if (!_readBack && _i < widget.boxes.length) {
            final g = widget.boxes[_i].globalRect;
            final me = context.findRenderObject();
            if (g != null && me is RenderBox && me.attached) {
              final tl = me.globalToLocal(g.topLeft);
              hole = tl & g.size;
            }
          }
          final card = _readBack ? _readBackCard() : _boxCard();
          // The words box goes under the lit box when there is room, else above it; the read-back sits at the bottom.
          final below = hole == null || hole.bottom + 230 < size.maxHeight;
          return Stack(key: const Key('askodoxBoxWalk'), children: [
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(painter: _WalkPainter(hole, _pulse.value)),
              ),
            ),
            Positioned(
              left: 12,
              right: 12,
              top: hole != null && below ? (hole.bottom + 14).clamp(0, size.maxHeight - 120) : null,
              bottom: hole != null && below ? null : (hole == null ? 96 : (size.maxHeight - hole.top + 14).clamp(8, size.maxHeight)),
              child: SafeArea(top: false, bottom: false, child: card),
            ),
          ]);
        },
      );
    });
  }
}

class _WalkPainter extends CustomPainter {
  _WalkPainter(this.hole, this.t);
  final Rect? hole;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final dim = Paint()..color = AskodoxLook.guideDim;
    if (hole == null) {
      canvas.drawRect(Offset.zero & size, dim);
      return;
    }
    final r = RRect.fromRectAndRadius(hole!.inflate(6), const Radius.circular(12));
    canvas.drawPath(
        Path()
          ..addRect(Offset.zero & size)
          ..addRRect(r)
          ..fillType = PathFillType.evenOdd,
        dim);
    canvas.drawRRect(
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = askodoxWalkGold);
    canvas.drawRRect(
        r.inflate(3 + 5 * t),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = askodoxWalkGold.withValues(alpha: 0.55 * (1 - t)));
  }

  @override
  bool shouldRepaint(_WalkPainter old) => old.hole != hole || old.t != t;
}
