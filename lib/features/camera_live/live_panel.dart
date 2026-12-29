import 'dart:io';

import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../fast_bill/fast_bill_widgets.dart' show AskodoxHoldMic;
import '../steps/presentation/marketplace_widgets.dart' show AskodoxYesNoStop;
import 'live_look.dart';
import 'live_painter.dart';

/// Over the picture: the numbered marks in red. While he reads the names and turns the phone away, the PICTURE they belong to
/// stays: a mark on the live picture would already lie on something else.
class AskodoxLiveOverlay extends StatelessWidget {
  const AskodoxLiveOverlay({super.key, required this.live, required this.te, required this.voice, required this.onVoice, this.rest = '', this.onWake});
  final AskodoxLiveLook live;
  final bool te, voice;
  final VoidCallback onVoice;

  /// Why the live look rests ('' = it does not): a tap wakes it.
  final String rest;
  final VoidCallback? onWake;

  @override
  Widget build(BuildContext context) {
    final still = live.showStill ? live.still : null;
    return LayoutBuilder(
      builder: (context, size) => Stack(fit: StackFit.expand, children: [
        GestureDetector(
          key: const Key('askodoxLiveTouch'),
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => live.touch(d.localPosition.dx / size.maxWidth, d.localPosition.dy / size.maxHeight),
          child: still == null
              ? const SizedBox.expand()
              : Image.memory(still,
                  key: const Key('askodoxLiveStill'),
                  fit: BoxFit.fill, gaplessPlayback: true, errorBuilder: (_, __, ___) => const ColoredBox(color: AskodoxLook.camBg)),
        ),
        AskodoxLiveBoxes(live.boxes, key: const Key('askodoxLiveBoxes')),
        if (still != null) Positioned(left: 12, bottom: 12, child: _tag(askodoxWords(te, 'ఇది నేను తీసిన ఫోటో', 'This is the picture I took'))),
        if (rest.isNotEmpty)
          Material(
            color: AskodoxLook.camScrim,
            child: InkWell(
              key: const Key('askodoxLiveRest'),
              onTap: onWake,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(rest,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AskodoxLook.camText, fontSize: 19, fontWeight: FontWeight.w800)),
                ),
              ),
            ),
          ),
        AskodoxLiveVoice(te: te, on: voice, onTap: onVoice),
      ]),
    );
  }

  Widget _tag(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(color: AskodoxLook.camScrim, borderRadius: BorderRadius.circular(10)),
        child: Text(text, style: const TextStyle(color: AskodoxLook.camText, fontWeight: FontWeight.w800)),
      );
}

/// The page's own voice, on / off: on the picture in every state of the page that may speak.
class AskodoxLiveVoice extends StatelessWidget {
  const AskodoxLiveVoice({super.key, required this.te, required this.on, required this.onTap});
  final bool te, on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Positioned(
        right: 8,
        top: 8,
        child: IconButton.filled(
          key: const Key('askodoxLiveVoice'),
          style: IconButton.styleFrom(backgroundColor: AskodoxLook.camScrim, foregroundColor: AskodoxLook.camText, minimumSize: const Size(48, 48)),
          tooltip: on ? askodoxWords(te, 'ఈ పేజీ మాటలు వద్దు', 'No voice on this page') : askodoxWords(te, 'మాటతో చెప్పు', 'Say it aloud'),
          onPressed: onTap,
          icon: Icon(on ? Icons.volume_up_rounded : Icons.volume_off_rounded),
        ),
      );
}

/// What small pictures are for, said truthfully before his one tap (also under the button of the camera page).
String askodoxLiveConsentLine(bool te) => askodoxWords(
    te,
    'మీరు చెప్పింది చూడటానికి చిన్న ఫోటోలు, ముఖాలు ఈ ఫోన్‌లోనే మసక చేసి, AI కి పంపుతాను; అక్కడ దాచను. జరిగినవాటి ఫోటోలు ఈ ఫోన్‌లోనే 7 రోజులు ఉంటాయి.',
    'To watch what you tell me I send small pictures, faces blurred on this phone first, to the AI; none is kept there. Pictures of what happened stay on this phone only, for 7 days.');

/// Under the picture: ONE thing at a time. What it sees -> right? -> what shall I watch? -> it watches, live. The answers and the
/// talk button never scroll away.
class AskodoxLivePanel extends StatefulWidget {
  const AskodoxLivePanel(
      {super.key,
      required this.live,
      required this.te,
      required this.scroll,
      required this.onAllow,
      required this.onChat,
      required this.picture,
      required this.onOver,
      this.top = const [],
      this.story = const [],
      this.noMic = false,
      this.noAi = false,
      this.recording = false,
      this.onMic});
  final AskodoxLiveLook live;
  final bool te, noMic, noAi, recording;
  final ScrollController scroll;

  /// 'yes' | 'no'.
  final ValueChanged<String> onAllow;

  /// These words are not for the camera: to the chat with them.
  final ValueChanged<String> onChat;
  final Future<File?> Function(AskodoxLiveMoment) picture;

  /// A box of this page lies over it (its own context), and is gone again (null): the camera stays open under it.
  final ValueChanged<BuildContext?> onOver;

  /// Lines of the page itself above everything, and the last video's story under the moments.
  final List<Widget> top, story;

  /// He wants to give the microphone after all.
  final VoidCallback? onMic;

  @override
  State<AskodoxLivePanel> createState() => _AskodoxLivePanelState();
}

class _AskodoxLivePanelState extends State<AskodoxLivePanel> {
  /// One talk button for all stages: a card that changes above it never breaks what he is saying.
  final _hold = GlobalKey();
  bool _more = false;

  AskodoxLiveLook get live => widget.live;
  bool get te => widget.te;
  TextStyle get _big => TextStyle(fontSize: 20, height: 1.3, fontWeight: FontWeight.w900, color: AskodoxLook.text);
  TextStyle get _line => TextStyle(fontSize: 16.5, height: 1.35, fontWeight: FontWeight.w700, color: AskodoxLook.text);
  TextStyle get _muted => TextStyle(fontSize: 15, height: 1.35, color: AskodoxLook.muted);
  TextStyle get _warn => _line.copyWith(color: AskodoxLook.warnText);

  Widget _gap([double h = 8]) => SizedBox(height: h);

  // ------------------------------------------------------------------------------------------------ what scrolls

  /// Why no names come, in one line.
  (String, bool)? get _quietLine => switch (live.quiet) {
        AskodoxLiveQuiet.none => null,
        AskodoxLiveQuiet.dark => (te ? live.darkLine.$1 : askodoxInWords(live.darkLine.$2), true),
        AskodoxLiveQuiet.dayCap => (askodoxWords(te, 'ఈ రోజుకి AI చూడగలిగినన్ని చూసింది. కాటా అంకెలు మాత్రం ఈ ఫోన్ చదువుతుంది. రేపు మళ్ళీ చూస్తాను.', 'The AI has looked as many times as it can today. This phone still reads the scale. I will look again tomorrow.'), true),
        AskodoxLiveQuiet.namesCap => (askodoxWords(te, 'ఈ రోజుకి కొత్త వస్తువుల పేర్లు ఇక చెప్పలేను. మీరు చెప్పిన పని మాత్రం చూస్తాను. రేపు మళ్ళీ చెప్తాను.', 'I cannot name any more new things today. I still do the work you gave me. I can name more tomorrow.'), true),
        AskodoxLiveQuiet.notHere => (askodoxWords(te, 'ఇలాంటి షాపులో (ప్రైవేట్ గదులు, పిల్లలు, రోగులు) లేదా స్టాఫ్ ఫోన్ నుంచి ఏ ఫోటో AI కి వెళ్ళదు. ఈ ఫోన్ మనుషుల చుట్టూ బాక్సులు వేస్తుంది, వీడియో తీస్తుంది.', 'From a shop like this (private rooms, children, patients) or from a staff phone, no picture goes to the AI. This phone draws boxes around people and takes videos.'), false),
        AskodoxLiveQuiet.noNet => (askodoxWords(te, 'నెట్ అందలేదు. నెట్ రాగానే నేనే మళ్ళీ చూస్తాను.', 'No internet. I will look again by myself as soon as it is back.'), true),
        AskodoxLiveQuiet.noBlur => (askodoxWords(te, 'ముఖాలు మసక చేయలేకపోయాను, అందుకే ఏ ఫోటో పంపలేదు. మళ్ళీ ప్రయత్నిస్తున్నాను.', 'The faces could not be blurred, so no picture was sent. I will try again.'), true),
        AskodoxLiveQuiet.noAnswer => (askodoxWords(te, 'AI ఇప్పుడు జవాబు ఇవ్వలేదు. మళ్ళీ చూస్తున్నాను.', 'The AI did not answer just now. I will look again.'), true),
        AskodoxLiveQuiet.nothing => (askodoxWords(te, 'ఏమీ గుర్తుపట్టలేకపోయాను. ఫోన్ కొంచెం తిప్పండి, లేదా ఏం చూడాలో చెప్పండి.', 'I could not tell what is here. Turn the phone a little, or say what to look at.'), true),
      };

  List<Widget> _content() {
    final off = live.stage == AskodoxLiveStage.off, q = _quietLine;
    return [
      ...widget.top,
      if (widget.noMic && !widget.recording)
        TextButton(
            key: const Key('askodoxLiveMic'),
            style: TextButton.styleFrom(alignment: AlignmentDirectional.centerStart),
            onPressed: widget.onMic,
            child: Text(askodoxWords(te, 'మైక్ అనుమతి లేదు. ఇవ్వడానికి నొక్కండి.', 'The mic is not allowed. Tap to allow it.'))),
      if (off) ..._off(),
      if (!off && live.motion.sideways) Text(askodoxWords(te, 'ఫోన్ నిలువుగా పట్టుకోండి.', 'Hold the phone upright.'), key: const Key('askodoxLiveSideways'), style: _warn),
      if (live.turnFirst)
        Text(AskodoxLiveLook.turnLine(te), key: const Key('askodoxLiveTurn'), style: _big)
      else if (live.stage == AskodoxLiveStage.looking && live.waitsForLook)
        Text(askodoxWords(te, 'ఒక్క క్షణం, ముందు చూస్తాను…', 'One moment, first I look…'), style: _big)
      else if (live.stage == AskodoxLiveStage.looking && (q == null || live.tapped))
        Text(askodoxWords(te, 'చూస్తున్నాను, ఏం కనిపిస్తుందో చెప్తాను…', 'I am looking, I will tell you what I see…'), key: const Key('askodoxLiveLooking'), style: _big),
      if (live.fixing) ..._fix() else if (live.stage == AskodoxLiveStage.names) ..._names(),
      if (!live.fixing && live.recall != null) Text(live.recallLine(te), key: const Key('askodoxLiveRecall'), style: _big),
      if (q != null && !live.fixing) Text(q.$1, key: Key('askodoxLiveQuiet-${live.quiet.name}'), style: q.$2 ? _warn : _muted),
      // it watches by itself while he says nothing: what it watches comes first, the question after it
      if (live.watching && !live.ordered && !live.answered) ..._watching(),
      ..._heard(),
      if (live.watching && !live.ordered && live.answered) ..._watching(), // he asked: the answer first
      if (!live.fixing && live.recall == null && live.asksWhat) ..._what(),
      if (live.watching && live.ordered) ..._watching(),
      if (widget.noAi && off)
        Text(askodoxWords(te, 'ఈ ఫోన్‌లో మనుషుల చుట్టూ బాక్సులు రావు; కదలిక చూపిస్తాను.', 'This phone cannot draw boxes around people; I will show movement instead.'), key: const Key('askodoxLiveNoFinder'), style: _muted),
      if (!live.fixing && live.stage != AskodoxLiveStage.names) ..._moments(),
      ...widget.story,
      if (!off && !live.fixing && !live.listening && live.stage != AskodoxLiveStage.names)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
              key: const Key('askodoxLiveNoMore'),
              style: TextButton.styleFrom(foregroundColor: AskodoxLook.muted),
              onPressed: () => widget.onAllow('no'),
              child: Text(askodoxWords(te, 'ఫోటోలు AI కి పంపొద్దు', 'Send no pictures to the AI'))),
        ),
    ];
  }

  /// His no: the phone's own boxes, and the way back.
  List<Widget> _off() => live.quiet == AskodoxLiveQuiet.notHere
      ? const []
      : [
          Text(askodoxWords(te, 'కెమెరా ఆన్‌లో ఉంది. ఏం కనిపిస్తుందో చెప్పనా?', 'The camera is on. Shall I tell you what I see?'), style: _big),
          _gap(4),
          Text(askodoxLiveConsentLine(te), key: const Key('askodoxLiveConsent'), style: _muted),
        ];

  Widget _chip(AskodoxLiveMark m) => ActionChip(
        key: ValueKey('askodoxLiveMark-${m.n}'),
        backgroundColor: live.picked == m.n ? AskodoxLook.accent : AskodoxLook.raised,
        side: BorderSide(color: AskodoxLivePainter.red, width: 1.5),
        avatar: CircleAvatar(
            backgroundColor: AskodoxLivePainter.red,
            child: Text('${m.n}', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: AskodoxLook.inkOn(AskodoxLivePainter.red)))),
        label: Text(m.te.isEmpty ? '?' : '${m.name(te)}${m.sure ? '' : '?'}',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: live.picked == m.n ? AskodoxLook.onAccent : AskodoxLook.text)),
        onPressed: () => live.pick(m.n),
      );

  /// "1 scale, 2 cash box, 3 people": what it sees, before anything else.
  List<Widget> _names() => [
        Text(askodoxWords(te, 'నాకు ఇవి కనిపిస్తున్నాయి. కరెక్టేనా?', 'This is what I see. Right?'), key: const Key('askodoxLiveNames'), style: _big),
        _gap(6),
        Wrap(spacing: 8, runSpacing: 2, children: [for (final m in live.marks.rows) _chip(m)]),
        _small('askodoxLiveAgain', askodoxWords(te, 'ఇంకో వైపు చూపిస్తాను', 'I will show you another side'), () => live.again(side: true)),
      ];

  List<Widget> _fix() {
    final n = live.picked, m = n == null ? null : live.marks.at(n);
    if (m == null) {
      return [
        Text(askodoxWords(te, 'ఏది తప్పు? ఫోటోలో దాన్ని తాకండి.', 'Which one is wrong? Touch it on the picture.'), key: const Key('askodoxLiveFix'), style: _big),
        _gap(6),
        Wrap(spacing: 8, runSpacing: 2, children: [for (final m in live.marks.rows) _chip(m)]),
      ];
    }
    return [
      Text(te ? '$n నంబర్ ఏంటి? నొక్కండి, లేదా పేరు చెప్పండి.' : askodoxFill('What is number {0}? Tap it, or say its name.', [n]), key: const Key('askodoxLiveFixName'), style: _big),
      _gap(6),
      Wrap(spacing: 8, runSpacing: 2, children: [
        for (final p in live.choices)
          if (p.key != m.key)
            ActionChip(key: ValueKey('askodoxLiveName-${p.key}'), label: Text(p.name(te), style: const TextStyle(fontSize: 16)), onPressed: () => live.name(p.te, p.en, key: p.key)),
      ]),
      _typeLink(askodoxWords(te, 'లేదా పేరు రాయండి', 'or type its name')),
    ];
  }

  /// What was heard, and the answer to it.
  List<Widget> _heard() => [
        if (live.heard.isNotEmpty) Text(te ? 'మీరు చెప్పింది: ${live.heard}' : askodoxFill('You said: {0}', [live.heard]), key: const Key('askodoxLiveHeard'), style: _muted),
        if (live.thinking) Text(askodoxWords(te, 'అర్థం చేసుకుంటున్నాను…', 'Understanding what you mean…'), key: const Key('askodoxLiveThinking'), style: _line),
        if (live.answer.$1.isNotEmpty) Text(te ? live.answer.$1 : askodoxInWords(live.answer.$2), key: const Key('askodoxLiveAnswer'), style: _line.copyWith(color: AskodoxLook.accentText)),
        if (live.answerChips.isNotEmpty || live.answerOpens != null)
          Wrap(spacing: 8, children: [
            if (live.answerOpens case final open?)
              FilledButton(key: const Key('askodoxLiveOpens'), onPressed: open, child: Text(askodoxWords(te, 'ఆ పేజీ తెరువు', 'Open that page'))),
            for (final (i, c) in live.answerChips.take(4).indexed) ActionChip(key: ValueKey('askodoxLiveChip-$i'), label: Text(c), onPressed: () => live.hear(c)),
          ]),
        if (live.notCamera)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
                key: const Key('askodoxLiveToChat'), onPressed: () => widget.onChat(live.heard), child: Text(askodoxWords(te, 'చాట్‌లో అడుగు', 'Ask it in the chat'))),
          ),
        if (live.unsent.isNotEmpty) ...[
          Text(
              live.cutOff
                  ? askodoxWords(te, 'మాట మధ్యలో ఆగింది. ఇదే పంపనా?', 'Your words were cut off. Shall I send this?')
                  : askodoxWords(te, 'నెట్ అందలేదు. నెట్ రాగానే నేనే పంపుతాను.', 'No internet. I will send it by myself when it is back.'),
              key: const Key('askodoxLiveUnsent'), style: _warn),
          Wrap(spacing: 8, children: [
            TextButton(key: const Key('askodoxLiveSendAgain'), onPressed: () => live.hear(live.unsent), child: Text(askodoxWords(te, 'ఇప్పుడే పంపు', 'Send it now'))),
            TextButton(key: const Key('askodoxLiveForget'), onPressed: live.forgetWords, child: Text(askodoxWords(te, 'వద్దు', 'Leave it'))),
          ]),
        ],
        if (live.heard.isNotEmpty || live.answer.$1.isNotEmpty) _gap(6),
      ];

  List<Widget> _examples() => [
        for (final (i, c) in live.can.indexed)
          ActionChip(key: ValueKey('askodoxLiveCan-$i'), label: Text(te ? c.$1 : askodoxInWords(c.$2), style: const TextStyle(fontSize: 16)), onPressed: () => live.hear(te ? c.$1 : askodoxInWords(c.$2))),
      ];

  List<Widget> _what() => [
        Text(AskodoxLiveLook.whatLine(te), key: const Key('askodoxLiveWhat'), style: live.watching ? _line : _big),
        if (live.can.isNotEmpty) ...[
          if (!live.watching) Text(askodoxWords(te, 'బటన్ పట్టుకుని మీ మాటల్లో చెప్పండి. ఇలా:', 'Hold the button and say it your way. For example:'), style: _muted),
          _gap(4),
          // it watches by itself meanwhile: one row, so that what it watches stays in sight
          if (live.watching)
            SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [for (final c in _examples()) Padding(padding: const EdgeInsetsDirectional.only(end: 8), child: c)]))
          else
            Wrap(spacing: 8, runSpacing: 2, children: _examples()),
        ] else
          Text(askodoxWords(te, 'బటన్ పట్టుకుని మీ మాటల్లో చెప్పండి.', 'Hold the button and say it your way.'), style: _muted),
        _gap(),
      ];

  // ------------------------------------------------------------------------------------------------ it watches

  static String clock(DateTime d) => '${d.hour % 12 == 0 ? 12 : d.hour % 12}:${d.minute.toString().padLeft(2, '0')}';

  static String _shownSum(AskodoxLiveOrder o, double sum) => (o.weighs.rows.lastWhere((r) => r.calc != null).calc!).shown(sum);

  Widget _order(AskodoxLiveOrder o) {
    final away = live.away(o);
    final m = o.marks.map(live.marks.at).whereType<AskodoxLiveMark>().firstOrNull;
    final value = o.number ? o.digits.shown(m?.key == 'scale') : '';
    final got = o.number && value.isEmpty ? null : o.result(value), result = got == null ? '' : o.calc!.shown(got), sum = o.calc == null || o.calc!.each ? o.weighs.sum : null;
    final last = o.weighs.rows.reversed.take(_more ? 40 : 3).toList(), read = o.readings.reversed.take(_more ? 40 : 3).toList();
    final changing = live.changing == o.id;
    return Container(
      key: ValueKey('askodoxLiveOrder-${o.id}'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 6),
      decoration: BoxDecoration(
          color: AskodoxLook.tealTint, borderRadius: BorderRadius.circular(12), border: changing ? Border.all(color: AskodoxLook.accent, width: 2) : null),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('👁 ${o.line(te)}', style: _line.copyWith(fontSize: 17)),
        // how it understood him: one look tells him whether it is right
        if (o.calc case final c?) Text(c.plain(te, scale: m?.key == 'scale'), key: ValueKey('askodoxLiveHow-${o.id}'), style: _line),
        if (away != null)
          Text(te ? 'ఫోన్‌ని ${away.te} వైపు తిప్పండి.' : askodoxFill('Turn the phone to the {0}.', [away.en]), key: ValueKey('askodoxLiveAway-${o.id}'), style: _warn)
        else if (live.noDisplay(o))
          Text(askodoxWords(te, 'అంకెలు కనిపించేలా ఫోన్ పెట్టండి.', 'Put the phone so that I can see the digits.'), key: ValueKey('askodoxLiveAway-${o.id}'), style: _warn)
        else if (value.isEmpty && live.noReads(o))
          Text(askodoxWords(te, 'ఈ అంకెలు ఈ రోజుకి ఇక చదవలేను. రేపు మళ్ళీ చదువుతాను.', "I have reached today's limit for reading these digits. I can read them again tomorrow."), key: ValueKey('askodoxLiveNoReads-${o.id}'), style: _warn)
        else if (o.number && value.isEmpty && (o.digits.unread || o.digits.told))
          Text(AskodoxLiveLook.unreadLine(te), key: ValueKey('askodoxLiveUnread-${o.id}'), style: _warn)
        else if (m != null && m.say.$1.isNotEmpty)
          Text(te ? m.say.$1 : askodoxInWords(m.say.$2), style: _warn),
        Row(children: [
          Expanded(
            child: value.isNotEmpty
                ? FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: Row(children: [
                      Text(value, key: ValueKey('askodoxLiveValue-${o.id}'), style: TextStyle(fontSize: result.isEmpty ? 34 : 24, height: 1.15, fontWeight: FontWeight.w900, color: AskodoxLook.text)),
                      // what he asked for is the biggest
                      if (result.isNotEmpty)
                        Text('  $result',
                            key: ValueKey('askodoxLiveResult-${o.id}'), style: TextStyle(fontSize: 38, height: 1.15, fontWeight: FontWeight.w900, color: AskodoxLook.accentText)),
                    ]))
                : !o.number && o.count > 0
                    ? Text('${te ? 'చూసినవి: ${o.count}' : askodoxFill('Seen: {0}', [o.count])}${result.isEmpty ? '' : ' · $result'}',
                        key: ValueKey('askodoxLiveCount-${o.id}'), style: TextStyle(fontSize: 24, height: 1.2, fontWeight: FontWeight.w900, color: AskodoxLook.text))
                    : const SizedBox.shrink(),
          ),
          if (!o.auto) ...[
            _small('askodoxLiveOrderEdit-${o.id}', askodoxWords(te, 'సరిచెయ్యి', 'Change'), () => live.change(o.id)),
            _small('askodoxLiveOrderNo-${o.id}', askodoxWords(te, 'ఇది ముగించు', 'End this'), () => live.end(o.id)),
          ],
        ]),
        if (o.last case final at? when !o.number)
          Text('${clock(at)}  ${te ? o.told.$1 : askodoxInWords(o.told.$2)}', key: ValueKey('askodoxLiveTold-${o.id}'), style: _line),
        if (o.weighs.rows.isNotEmpty) ...[
          Text(
              te
                  ? '${o.weighs.rows.length} ${o.weighs.rows.length == 1 ? 'బరువు' : 'బరువులు'} · మొత్తం ${askodoxLiveKg(o.weighs.total)} కిలో${sum == null ? '' : ' · ${_shownSum(o, sum)}'}'
                  : '${askodoxFill(o.weighs.rows.length == 1 ? '{0} weighing · {1} kg in all' : '{0} weighings · {1} kg in all', [o.weighs.rows.length, askodoxLiveKg(o.weighs.total)])}${sum == null ? '' : ' · ${_shownSum(o, sum)}'}',
              key: ValueKey('askodoxLiveSum-${o.id}'),
              style: _line),
          Text(last.map((r) => '${clock(r.at)}  ${askodoxLiveKg(r.grams)}${o.weighs.result(r) == null ? '' : ' = ${r.calc!.shown(o.weighs.result(r)!)}'}').join('   '), style: _muted),
        ],
        if (o.readings.isNotEmpty) Text(read.map((r) => '${clock(r.at)}  ${r.value}').join('   '), key: ValueKey('askodoxLiveReads-${o.id}'), style: _muted),
        if (changing) Text(askodoxWords(te, 'ఎలా మార్చాలో బటన్ పట్టుకుని చెప్పండి.', 'Hold the button and say how to change it.'), style: _line),
        if (o.weighs.rows.length > 3 || o.readings.length > 3)
          _small('askodoxLiveOrderMore-${o.id}', _more ? askodoxWords(te, 'తక్కువ చూపించు', 'Show fewer') : askodoxWords(te, 'అన్నీ చూపించు', 'Show all'), () => setState(() => _more = !_more)),
      ]),
    );
  }

  Widget _small(String key, String label, VoidCallback tap) => TextButton(
      key: ValueKey(key),
      style: TextButton.styleFrom(minimumSize: const Size(48, 44), padding: const EdgeInsets.symmetric(horizontal: 10), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
      onPressed: tap,
      child: Text(label));

  List<Widget> _watching() => [
        KeyedSubtree(key: const Key('askodoxLiveOrders'), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final o in live.orders) _order(o)])),
        if (live.queued.isNotEmpty) Text(live.fullLine(te), key: const Key('askodoxLiveQueued'), style: _warn),
        if (live.missedLine.isNotEmpty) Text(live.missedLine, key: const Key('askodoxLiveMissed'), style: _warn),
        if (live.now.$1.isNotEmpty) Text(te ? 'ఇప్పుడు: ${live.now.$1}' : askodoxFill('Now: {0}', [live.now.$2]), key: const Key('askodoxLiveNow'), style: _line),
        _gap(6),
      ];

  /// Today's only: the older ones, with their day, stand on the camera page. A weighing that its order still lists is not said twice.
  List<Widget> _moments() {
    final rows = live.today.take(_more ? 60 : 8).toList();
    if (rows.isEmpty) return const [];
    return [
      Text(askodoxWords(te, 'జరిగినవి', 'What happened'), key: const Key('askodoxLiveMoments'), style: _big.copyWith(fontSize: 18)),
      for (final (i, m) in rows.indexed)
        AskodoxLiveMomentRow(key: ValueKey('askodoxLiveMoment-$i'), moment: m, te: te, picture: widget.picture, onOver: widget.onOver, onNotSo: m.grams > 0 ? null : () => live.notSo(m)),
      _gap(6),
    ];
  }

  // ------------------------------------------------------------------------------------------------ what stays in reach

  Widget _wide(String key, String label, VoidCallback tap, {bool main = false}) => main
      ? FilledButton(
          key: Key(key),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 52), backgroundColor: AskodoxLook.accent, foregroundColor: AskodoxLook.onAccent),
          onPressed: tap,
          child: FittedBox(fit: BoxFit.scaleDown, child: Text(label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900))))
      : OutlinedButton(
          key: Key(key),
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
          onPressed: tap,
          child: FittedBox(fit: BoxFit.scaleDown, child: Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800))));

  List<Widget> _answers() {
    if (live.stage == AskodoxLiveStage.off) {
      return [if (live.quiet != AskodoxLiveQuiet.notHere) _wide('askodoxLiveOn', askodoxWords(te, 'అవును, చూసి చెప్పు', 'Yes, look and tell me'), () => widget.onAllow('yes'), main: true)];
    }
    if (live.fixing) {
      final n = live.picked;
      return [
        _beside(Row(children: [
          Expanded(
              child: n != null
                  ? _wide('askodoxLiveRemove', askodoxWords(te, 'ఇది వద్దు', 'Not needed'), () => live.remove(n))
                  : _wide('askodoxLiveAllWrong', askodoxWords(te, 'అన్నీ తప్పు', 'All wrong'), () => live.again(wrong: true))),
          const SizedBox(width: 8),
          Expanded(child: _wide('askodoxLiveFixed', askodoxWords(te, 'అయింది', 'Done'), live.fixed, main: true)),
        ])),
      ];
    }
    if (live.stage == AskodoxLiveStage.names) {
      return [
        _beside(AskodoxYesNoStop(
            keyPrefix: 'askodoxLiveNames',
            yesLabel: askodoxWords(te, 'అవును', 'Yes'),
            noLabel: askodoxWords(te, 'పేరు మారుస్తా', 'Fix a name'),
            noEdit: true,
            onYes: live.yes,
            onEdit: null,
            onNo: live.fix))
      ];
    }
    if (live.recall != null) {
      return [
        _beside(AskodoxYesNoStop(
            keyPrefix: 'askodoxLiveRecall',
            yesLabel: askodoxWords(te, 'అవును, అలాగే', 'Yes, the same'),
            noLabel: askodoxWords(te, 'వేరేది', 'Something else'),
            noEdit: true,
            onYes: live.yes,
            onEdit: null,
            onNo: live.fix))
      ];
    }
    if (live.stage == AskodoxLiveStage.looking && (live.gaveUp || live.quiet == AskodoxLiveQuiet.nothing)) {
      return [_wide('askodoxLiveAgain', askodoxWords(te, 'మళ్ళీ చూడు', 'Look again'), live.again)];
    }
    return const [];
  }

  /// The answers of a question with the talk button beside them: said or tapped, both at once in reach. The three answers are read
  /// from a counter: on a small phone they keep the full size of their letters (less room at their sides).
  Widget _beside(Widget answers) {
    final t = Theme.of(context);
    const tight = WidgetStatePropertyAll<EdgeInsetsGeometry>(EdgeInsets.symmetric(horizontal: 4));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(live.listening ? askodoxWords(te, 'వింటున్నాను…', 'I am listening…') : askodoxWords(te, 'నొక్కండి, లేదా మైక్ పట్టుకుని చెప్పండి', 'Tap, or hold the mic and say it'),
          key: const Key('askodoxLiveHold'), maxLines: 1, overflow: TextOverflow.ellipsis, style: live.listening ? _line : _muted.copyWith(fontSize: 14)),
      Row(children: [
        _micButton(),
        const SizedBox(width: 8),
        Expanded(
            child: Theme(
                data: t.copyWith(
                  filledButtonTheme: FilledButtonThemeData(style: (t.filledButtonTheme.style ?? const ButtonStyle()).copyWith(padding: tight)),
                  outlinedButtonTheme: OutlinedButtonThemeData(style: (t.outlinedButtonTheme.style ?? const ButtonStyle()).copyWith(padding: tight)),
                  textButtonTheme: TextButtonThemeData(style: (t.textButtonTheme.style ?? const ButtonStyle()).copyWith(padding: tight)),
                ),
                child: answers)),
      ]),
    ]);
  }

  bool get _besideNow => live.fixing || live.stage == AskodoxLiveStage.names || live.recall != null;

  Widget _typeLink(String label) => InkWell(
        key: const Key('askodoxLiveType'),
        onTap: _type,
        child: Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text(label, style: _muted.copyWith(decoration: TextDecoration.underline))),
      );

  Future<void> _type() async {
    live.listen(true);
    final box = TextEditingController();
    final words = await showDialog<String>(
      context: context,
      builder: (context) {
        widget.onOver(context);
        return AlertDialog(
        title: Text(askodoxWords(te, 'కెమెరా ఏం చేయాలి?', 'What should the camera do?')),
        content: TextField(
            key: const Key('askodoxLiveTypeBox'),
            controller: box,
            autofocus: true,
            minLines: 1,
            maxLines: 3,
            maxLength: 300,
            decoration: InputDecoration(hintText: askodoxWords(te, 'ఉదా: కాటా మీద ప్రతి బరువు రాయి', 'e.g. write every weight on the scale')),
            onSubmitted: (v) => Navigator.pop(context, v)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(askodoxWords(te, 'వద్దు', 'Leave it'))),
          FilledButton(key: const Key('askodoxLiveTypeSend'), onPressed: () => Navigator.pop(context, box.text), child: Text(askodoxWords(te, 'పంపు', 'Send'))),
        ],
      );
      },
    );
    live.listen(false);
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.onOver(null));
    if (words != null) await live.hear(words);
  }

  Widget _micButton() => SizedBox.square(
        dimension: 68, // its hidden bar fills what it is given
        child: AskodoxHoldMic(
          key: _hold,
          size: 64,
          label: askodoxWords(te, 'పట్టుకుని కెమెరాకి చెప్పండి', 'Hold and tell the camera'),
          onListening: live.listen,
          onLetGo: live.letGo,
          onWords: (words, complete) => complete ? live.hear(words) : live.heardOnly(words),
        ),
      );

  Widget _talk() => Row(children: [
        _micButton(),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(live.listening ? askodoxWords(te, 'వింటున్నాను…', 'I am listening…') : askodoxWords(te, 'పట్టుకుని చెప్పండి', 'Hold and speak'),
                  key: const Key('askodoxLiveHold'), maxLines: 1, style: _line.copyWith(fontSize: 18)),
            ),
            if (!live.listening && !widget.recording)
              _typeLink(askodoxWords(te, 'లేదా రాసి చెప్పండి', 'or type it'))
            else if (widget.recording)
              Text(askodoxWords(te, 'మాట వినిపించకపోతే వీడియో ముగించి చెప్పండి', 'If I do not hear you, end the video first'), key: const Key('askodoxLiveHoldVideo'), style: _muted.copyWith(fontSize: 13)),
          ]),
        ),
        if (live.watching) ...[const SizedBox(width: 10), _wide('askodoxLiveEnd', askodoxWords(te, 'ముగించు', 'Finish'), live.endAll)],
      ]);

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: ListView(key: const Key('askodoxClipPanel'), controller: widget.scroll, padding: const EdgeInsets.fromLTRB(12, 8, 12, 8), children: _content()),
        ),
        DecoratedBox(
          decoration: BoxDecoration(color: AskodoxLook.sheet, border: Border(top: BorderSide(color: AskodoxLook.line))),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              ..._answers(),
              if (live.stage != AskodoxLiveStage.off && !_besideNow) _talk(),
            ]),
          ),
        ),
      ]);
}

/// "ఉదయం 7:05": a time a person reads without doubt.
String askodoxLiveWhen(DateTime d, bool te) {
  final h = d.hour, t = _AskodoxLivePanelState.clock(d);
  if (!te) return '$t ${h < 12 ? 'AM' : 'PM'}';
  return '${h < 4 || h >= 20 ? 'రాత్రి' : h < 12 ? 'ఉదయం' : h < 16 ? 'మధ్యాహ్నం' : 'సాయంత్రం'} $t';
}

/// One thing that happened: its small picture, the time, the line. A tap makes the picture big.
class AskodoxLiveMomentRow extends StatefulWidget {
  const AskodoxLiveMomentRow({super.key, required this.moment, required this.te, required this.picture, this.day = false, this.onOver, this.onNotSo});

  /// "This was not so" stands under the big picture.
  final VoidCallback? onNotSo;
  final ValueChanged<BuildContext?>? onOver;
  final AskodoxLiveMoment moment;
  final bool te, day;
  final Future<File?> Function(AskodoxLiveMoment) picture;

  @override
  State<AskodoxLiveMomentRow> createState() => _AskodoxLiveMomentRowState();
}

class _AskodoxLiveMomentRowState extends State<AskodoxLiveMomentRow> {
  late Future<File?> _file = widget.picture(widget.moment);

  @override
  void didUpdateWidget(AskodoxLiveMomentRow old) {
    super.didUpdateWidget(old);
    if (old.moment.picture != widget.moment.picture || old.moment.at != widget.moment.at) _file = widget.picture(widget.moment);
  }

  Future<void> _show(File? picture) async {
    final over = widget.onOver, not = widget.onNotSo, te = widget.te;
    await showDialog<void>(
        context: context,
        builder: (box) {
          over?.call(box);
          return Dialog(
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (picture != null) InteractiveViewer(child: Image.file(picture)),
                if (not != null) ...[
                  Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 4), child: Text(widget.moment.line(te), style: TextStyle(fontSize: 17, height: 1.35, fontWeight: FontWeight.w700, color: AskodoxLook.text))),
                  TextButton(
                      key: const Key('askodoxLiveNotSo'),
                      style: TextButton.styleFrom(minimumSize: const Size(0, 52)),
                      onPressed: () {
                        Navigator.pop(box);
                        not();
                      },
                      child: Text(askodoxWords(te, 'ఇది జరగలేదు, తీసేయి', 'This did not happen, remove it'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
                ],
              ]),
            ),
          );
        });
    WidgetsBinding.instance.addPostFrameCallback((_) => over?.call(null));
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.moment, te = widget.te;
    return FutureBuilder<File?>(
      future: _file,
      builder: (context, s) => InkWell(
        onTap: s.data == null && widget.onNotSo == null ? null : () => _show(s.data),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 54,
                height: 54,
                child: s.data == null
                    ? ColoredBox(color: AskodoxLook.raised)
                    : Image.file(s.data!, fit: BoxFit.cover, cacheWidth: 160, errorBuilder: (_, __, ___) => ColoredBox(color: AskodoxLook.raised)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text('${widget.day ? '${m.at.day}/${m.at.month} ' : ''}${askodoxLiveWhen(m.at, te)}  ${m.line(te)}',
                  style: TextStyle(fontSize: 16, height: 1.3, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
            ),
          ]),
        ),
      ),
    );
  }
}
