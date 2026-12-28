import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import 'eyes_plan.dart';
import 'eyes_widgets.dart';

// THE VIEW TALK (owner 2026-12-25, docs/designs/camera-teamwork): a phone just stood somewhere says what it sees from
// there, what it can and cannot catch, asks what the owner wants to know, says whether this place does it, shows in a
// drawing where to stand it, and looks again by itself until the place is right.

/// How often the page may look again by itself while one phone is being stood.
const askodoxEyesViewLooks = 12;

/// What the camera sees from where it stands (the server's look).
class AskodoxEyesView {
  const AskodoxEyesView(
      {this.sees = const [], this.can = const [], this.cannot = const [], this.fits, this.found = false, this.moves = const [], this.stand = 'high'});

  /// (Telugu, English) words.
  final List<(String, String)> sees, can, cannot;

  /// null = no work chosen yet.
  final bool? fits;
  final bool found;

  /// closer | left | right | up | down, the first one first.
  final List<String> moves;

  /// above | near | high: which drawing is shown.
  final String stand;

  /// null = the look gave nothing (the app never says a general word instead).
  static AskodoxEyesView? from(Map<String, Object?> raw) {
    if (raw['read'] != true) return null;
    List<(String, String)> pairs(Object? v) => [
          if (v is List)
            for (final p in v)
              if (p is Map && '${p['te'] ?? ''}'.isNotEmpty) ('${p['te']}', '${p['en'] ?? p['te']}')
        ];
    final stand = '${raw['stand'] ?? ''}';
    return AskodoxEyesView(
      sees: pairs(raw['sees']),
      can: pairs(raw['can']),
      cannot: pairs(raw['cannot']),
      fits: raw['fits'] is bool ? raw['fits'] as bool : null,
      found: raw['found'] == true,
      moves: [if (raw['moves'] is List) for (final m in raw['moves'] as List) '$m'],
      stand: stand.isEmpty ? 'high' : stand,
    );
  }

  String words(List<(String, String)> of, bool te) => [for (final p in of) te ? p.$1 : askodoxInWords(p.$2)].join(', ');
}

double _changed(List<int> a, List<int> b) {
  if (a.isEmpty || a.length != b.length) return 1;
  var n = 0;
  for (var i = 0; i < a.length; i++) {
    if ((a[i] - b[i]).abs() >= 24) n++;
  }
  return n / a.length;
}

/// Says when to look again: the picture is another one than the one looked at (the phone was moved, not a person walking
/// by) and it stands still now.
class AskodoxEyesViewWatch {
  List<int>? _looked, _before;
  DateTime? _at;
  int looks = 0;

  void looked(List<int>? grid, DateTime now) {
    _looked = grid;
    _at = now;
    looks++;
  }

  bool due(List<int> grid, DateTime now) {
    final before = _before, looked = _looked, at = _at;
    _before = grid;
    if (before == null || looked == null || at == null || looks >= askodoxEyesViewLooks) return false;
    return now.difference(at) >= const Duration(seconds: 4) && _changed(before, grid) < 0.08 && _changed(looked, grid) >= 0.3;
  }
}

/// Which way to move the phone, one short spoken line.
String askodoxEyesViewMove(AskodoxEyesView v, bool te) {
  if (v.fits == true) return askodoxWords(te, 'సరిపోయింది. ఇలాగే ఉంచండి.', 'That is right. Keep it like this.');
  if (!v.found) {
    return switch (v.stand) {
      'above' => askodoxWords(te, 'కౌంటర్ కనిపించడం లేదు. ఫోన్‌ని కౌంటర్ పైన, కిందికి చూసేలా పెట్టండి.', 'I cannot see the counter. Put the phone above it, looking down.'),
      'near' => askodoxWords(te, 'కాటా అంకెలు కనిపించడం లేదు. ఫోన్‌ని అంకెల ఎదురుగా పెట్టండి.', 'I cannot see the scale digits. Put the phone facing them.'),
      _ => askodoxWords(te, 'ఆ చోటు కనిపించడం లేదు. ఫోన్‌ని ఎత్తుగా పెట్టి, ఆ చోటు వైపు తిప్పండి.', 'I cannot see that place. Put the phone high and turn it towards it.'),
    };
  }
  final above = v.stand == 'above'; // looking down: up / down in the picture is along the counter, closer is lower
  final ways = [
    for (final m in v.moves)
      switch (m) {
        'closer' when above => askodoxWords(te, 'కొంచెం కిందికి', 'a little lower'),
        'up' when above => askodoxWords(te, 'కొంచెం ముందుకి', 'a little forward'),
        'down' when above => askodoxWords(te, 'కొంచెం వెనక్కి', 'a little back'),
        'closer' => askodoxWords(te, 'కొంచెం దగ్గరగా', 'a little closer'),
        'left' => askodoxWords(te, 'కొంచెం ఎడమకి', 'a little to the left'),
        'right' => askodoxWords(te, 'కొంచెం కుడికి', 'a little to the right'),
        'up' => askodoxWords(te, 'కొంచెం పైకి', 'a little up'),
        'down' => askodoxWords(te, 'కొంచెం కిందికి', 'a little down'),
        _ => '',
      }
  ].where((w) => w.isNotEmpty).join(', ');
  if (ways.isEmpty) {
    return askodoxWords(te, 'కనిపిస్తోంది కానీ స్పష్టంగా లేదు. అడ్డు లేకుండా, వెలుతురు ఉండేలా పెట్టండి.', 'I see it, but not clearly. Keep it uncovered and in good light.');
  }
  return te ? '$ways జరపండి.' : askodoxFill('Move the phone {0}.', [ways]);
}

/// What is said aloud after a look.
String askodoxEyesViewSay(AskodoxEyesView v, bool te, {String job = ''}) {
  if (v.fits == null) {
    final sees = v.words(v.sees, te);
    return te
        ? 'ఇక్కడి నుంచి నాకు కనిపించేవి: $sees. దీని నుంచి మీరు ఏం తెలుసుకోవాలి?'
        : askodoxFill('From here I see: {0}. What do you want to know from this?', [sees]);
  }
  if (v.fits == true) return askodoxEyesViewMove(v, te);
  return te ? 'ఈ చోటు నుంచి "$job" సరిగ్గా కుదరదు. ${askodoxEyesViewMove(v, te)}' : askodoxFill('"{0}" cannot be done well from here. {1}', [job, askodoxEyesViewMove(v, te)]);
}

/// The question card of the view talk. [preview] = what the camera shows now.
class AskodoxEyesViewCard extends StatelessWidget {
  const AskodoxEyesViewCard({
    super.key,
    required this.view,
    required this.te,
    required this.jobs,
    required this.onJob,
    required this.onKeep,
    required this.onShow,
    required this.onOther,
    required this.onAgain,
    required this.onBack,
    this.job,
    this.showing = false,
    this.looking = false,
    this.note = '',
    this.preview,
  });

  /// null = the look gave nothing, or is on its way ([looking]).
  final AskodoxEyesView? view;
  final bool te, showing, looking;
  final AskodoxEyesPlanOption? job;
  final List<AskodoxEyesPlanOption> jobs;
  final ValueChanged<AskodoxEyesPlanOption> onJob;

  /// Go on with the phone where it is / show where to stand it / choose another work / look again / stand it again.
  final VoidCallback onKeep, onShow, onOther, onAgain, onBack;
  final String note;
  final Widget? preview;

  @override
  Widget build(BuildContext context) {
    const id = ValueKey('askodoxEyesView');
    final v = view, name = job == null ? '' : (te ? job!.te : askodoxInWords(job!.en));
    // an old answer is never passed off as the new one
    final state = [
      if (looking) const LinearProgressIndicator(key: ValueKey('askodoxEyesViewLooking')),
      if (!looking && note.isNotEmpty) Text(note, key: const ValueKey('askodoxEyesViewNote'), style: TextStyle(color: AskodoxLook.warnStrong, fontWeight: FontWeight.w700)),
    ];
    final again = ActionChip(
        key: const ValueKey('askodoxEyesViewAgain'),
        label: Text(askodoxWords(te, 'మళ్ళీ చూడు', 'Look again')),
        onPressed: looking ? null : onAgain);
    Widget column(List<Widget> parts) =>
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final p in parts) Padding(padding: const EdgeInsets.only(bottom: 8), child: p)]);
    if (v == null) {
      return AskodoxEyesAsk(
        key: id,
        te: te,
        title: askodoxWords(te, 'ఇక్కడి నుంచి ఏం కనిపిస్తుందో చూస్తున్నాను', 'Looking at what I see from here'),
        line: looking
            ? askodoxWords(te, 'ముఖాలు ఈ ఫోన్‌లోనే మసక చేసి, ఒక్క ఫోటో చూస్తాను. ఫోటో దాచను.', 'Faces are blurred on this phone first. I look at one picture and do not keep it.')
            : (note.isEmpty ? askodoxWords(te, 'చూడలేకపోయాను. ఇలాగే ముందుకు వెళ్ళనా?', 'I could not look. Shall I go on like this?') : note),
        // a slow net never holds the setup: these two stand while it still looks, in words that say what they do
        yesLabel: askodoxWords(te, 'ఇలాగే ముందుకు', 'Go on like this'),
        noLabel: askodoxWords(te, 'వెనక్కి', 'Back'),
        yes: onKeep,
        no: onBack,
        chips: [again],
        child: column([if (looking) const LinearProgressIndicator(), if (preview != null) preview!]),
      );
    }
    if (v.fits == null) {
      return AskodoxEyesAsk(
        key: id,
        te: te,
        title: askodoxWords(te, 'ఇక్కడి నుంచి నాకు కనిపించేవి', 'What I see from here'),
        line: v.words(v.sees, te),
        yesLabel: askodoxWords(te, 'పని ASKODOX ఎంచుకోవాలి', 'Let ASKODOX choose'),
        noLabel: askodoxWords(te, 'వెనక్కి', 'Back'),
        yes: onKeep,
        no: onBack,
        chips: [
          for (final o in jobs)
            ActionChip(key: ValueKey('askodoxEyesViewJob-${o.key}'), label: Text(te ? o.te : askodoxInWords(o.en)), onPressed: () => onJob(o)),
          again,
        ],
        child: column([
          ...state,
          if (preview != null) preview!,
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: _Box(key: const ValueKey('askodoxEyesViewCan'), title: askodoxWords(te, 'ఇవి చూడగలను', 'What I can spot'), lines: v.can, te: te, good: true)),
            const SizedBox(width: 8),
            Expanded(child: _Box(key: const ValueKey('askodoxEyesViewCannot'), title: askodoxWords(te, 'ఇవి చూడలేను', 'I cannot see'), lines: v.cannot, te: te, good: false)),
          ]),
          Text(
              askodoxWords(te, 'దీని నుంచి మీరు ఏం తెలుసుకోవాలి? కింద మైక్‌లో చెప్పండి, లేదా ఒకటి నొక్కండి.',
                  'What do you want to know from this? Say it on the mic below, or tap one.'),
              key: const ValueKey('askodoxEyesViewAsk'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        ]),
      );
    }
    final fits = v.fits == true;
    return AskodoxEyesAsk(
      key: id,
      te: te,
      title: name,
      line: fits
          ? askodoxWords(te, 'ఈ చోటు సరిపోతుంది. ఇలాగే ఉంచి మొదలుపెట్టనా?', 'This place is right. Shall I start from here?')
          : showing
              ? askodoxEyesViewMove(v, te)
              : askodoxWords(te, 'ఈ చోటు నుంచి ఇది సరిగ్గా కుదరదు. ఎక్కడ పెట్టాలో చూపించనా?', 'This cannot be done well from here. Shall I show where to put the phone?'),
      yesLabel: fits
          ? askodoxWords(te, 'మొదలుపెట్టు', 'Start')
          : showing
              ? askodoxWords(te, 'ఇలాగే ఉంచు', 'Keep it here')
              : askodoxWords(te, 'చూపించు', 'Show me'),
      editLabel: askodoxWords(te, 'వేరే పని', 'Another job'),
      noLabel: fits || showing ? askodoxWords(te, 'వెనక్కి', 'Back') : askodoxWords(te, 'ఇలాగే ఉంచు', 'Keep it here'),
      yes: fits || showing ? onKeep : onShow,
      edit: onOther,
      no: fits || showing ? onBack : onKeep,
      chips: [again],
      child: column([
        ...state,
        if (showing && !fits) AskodoxEyesStandPicture(stand: v.stand, te: te),
        if (preview != null)
          Container(
              key: ValueKey(fits ? 'askodoxEyesViewRight' : 'askodoxEyesViewWrong'),
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16), border: Border.all(color: fits ? AskodoxLook.good : AskodoxLook.bad, width: 4)),
              child: preview),
        if (showing && !fits)
          Text(askodoxWords(te, 'ఫోన్ జరపండి. ఆగగానే నేనే మళ్ళీ చూస్తాను.', 'Move the phone. When it is still, I will look again by myself.'),
              style: TextStyle(color: AskodoxLook.muted)),
      ]),
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({super.key, required this.title, required this.lines, required this.te, required this.good});
  final String title;
  final List<(String, String)> lines;
  final bool te, good;

  @override
  Widget build(BuildContext context) {
    final c = good ? AskodoxLook.good : AskodoxLook.bad;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: c, width: 2)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: TextStyle(color: c, fontWeight: FontWeight.w800)),
        for (final l in lines) Padding(padding: const EdgeInsets.only(top: 4), child: Text(te ? l.$1 : askodoxInWords(l.$2))),
      ]),
    );
  }
}

/// The drawing of where the phone goes: above the counter, close to the scale digits, or high on the wall.
class AskodoxEyesStandPicture extends StatelessWidget {
  const AskodoxEyesStandPicture({super.key, required this.stand, required this.te});
  final String stand;
  final bool te;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        AspectRatio(aspectRatio: 2.1, child: CustomPaint(key: ValueKey('askodoxEyesStandPicture-$stand'), painter: _StandPainter(stand))),
        const SizedBox(height: 6),
        Text(
            switch (stand) {
              'above' => askodoxWords(te, 'ఫోన్ కౌంటర్ పైన, సుమారు 2 అడుగుల ఎత్తులో, కిందికి చూడాలి.', 'The phone above the counter, about 2 feet up, looking down.'),
              'near' => askodoxWords(te, 'ఫోన్ కాటా అంకెల ఎదురుగా, సుమారు ఒక అడుగు దూరంలో ఉండాలి.', 'The phone facing the scale digits, about one foot away.'),
              _ => askodoxWords(te, 'ఫోన్ తల పైన ఎత్తులో, గోడకి, ఆ చోటు మొత్తం కనిపించేలా ఉండాలి.', 'The phone on the wall above head height, with the whole place in view.'),
            },
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w700)),
      ]);
}

class _StandPainter extends CustomPainter {
  _StandPainter(this.stand);
  final String stand;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 420, size.height / 200);
    Paint fill(Color c) => Paint()..color = c;
    final stroke = Paint()
      ..color = AskodoxLook.muted
      ..strokeWidth = 6
      ..style = PaintingStyle.stroke;
    void box(double l, double t, double w, double h, Color c, [double r = 4]) =>
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(l, t, w, h), Radius.circular(r)), fill(c));
    void person(double x, Color c) {
      canvas.drawCircle(Offset(x, 78), 17, fill(AskodoxLook.warnStrong));
      box(x - 26, 98, 52, 52, c, 20);
    }

    void light(Offset from, Offset a, Offset b) => canvas.drawPath(
        Path()
          ..moveTo(from.dx, from.dy)
          ..lineTo(a.dx, a.dy)
          ..lineTo(b.dx, b.dy)
          ..close(),
        fill(AskodoxLook.accent.withValues(alpha: 0.35)));
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(0, 0, 420, 200), const Radius.circular(16)), fill(AskodoxLook.raised));
    if (stand != 'high') {
      person(60, AskodoxLook.accentText);
      person(360, AskodoxLook.muted);
      box(20, 150, 380, 14, AskodoxLook.accentInk);
      box(34, 164, 352, 36, AskodoxLook.line, 0);
    }
    switch (stand) {
      case 'above':
        canvas.drawPath(
            Path()
              ..moveTo(312, 150)
              ..lineTo(312, 30)
              ..lineTo(240, 30),
            stroke);
        light(const Offset(210, 42), const Offset(140, 150), const Offset(280, 150));
        box(172, 24, 76, 15, AskodoxLook.headerBar, 5);
        box(158, 143, 44, 7, AskodoxLook.good, 2);
        box(218, 143, 44, 7, AskodoxLook.bad, 2);
      case 'near':
        light(const Offset(270, 108), const Offset(176, 108), const Offset(176, 140));
        canvas.drawLine(const Offset(280, 150), const Offset(280, 120), stroke);
        box(270, 78, 18, 52, AskodoxLook.headerBar, 5);
        box(118, 96, 68, 8, AskodoxLook.muted, 3);
        box(126, 104, 52, 46, AskodoxLook.text);
        box(134, 112, 36, 18, AskodoxLook.good, 2);
      default:
        box(0, 172, 420, 28, AskodoxLook.line, 0);
        canvas.drawLine(const Offset(14, 14), const Offset(14, 172), stroke);
        light(const Offset(40, 34), const Offset(110, 172), const Offset(400, 172));
        canvas.save();
        canvas.translate(32, 30);
        canvas.rotate(math.pi / 5);
        box(-9, -24, 18, 48, AskodoxLook.headerBar, 5);
        canvas.restore();
        for (final (x, c) in [(180.0, AskodoxLook.accentText), (260.0, AskodoxLook.muted), (330.0, AskodoxLook.accentText)]) {
          canvas.save();
          canvas.translate(0, 22);
          person(x, c);
          canvas.restore();
        }
    }
  }

  @override
  bool shouldRepaint(_StandPainter old) => true; // the light / dark look may have changed
}
