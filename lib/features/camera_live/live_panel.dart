import 'package:flutter/material.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../camera_eyes/eyes_widgets.dart' show AskodoxEyesAsk;
import 'live_look.dart';
import 'live_painter.dart';

/// Over the picture: the boxes; while a question is open the STILL it is about (he moves the phone while he reads, so a box
/// on the live picture would already lie on something else).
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
    final still = live.question == null ? null : live.still;
    return LayoutBuilder(
      builder: (context, size) => Stack(fit: StackFit.expand, children: [
        if (still != null) ...[
          GestureDetector(
            key: const Key('askodoxLiveStill'),
            onTapUp: (d) => live.put(d.localPosition.dx / size.maxWidth, d.localPosition.dy / size.maxHeight),
            child: Image.memory(still,
                fit: BoxFit.fill, gaplessPlayback: true, errorBuilder: (_, __, ___) => const ColoredBox(color: AskodoxLook.camBg)),
          ),
          Positioned(left: 12, top: 12, child: _tag(askodoxWords(te, 'ఈ ఫోటోలో అడుగుతున్నాను', 'I ask about this picture'))),
        ],
        AskodoxLiveBoxes(live.boxes, key: const Key('askodoxLiveBoxes')),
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

/// Under the picture: ONE question or ONE thing to do, then what happens, in writing.
class AskodoxLivePanel extends StatefulWidget {
  const AskodoxLivePanel(
      {super.key, required this.live, required this.te, required this.onAllow, required this.onOther, this.noMic = false, this.noAi = false, this.onMic, required this.onAgain});
  final AskodoxLiveLook live;
  final bool te, noMic, noAi;

  /// 'yes' (for good) | 'once' | 'no'.
  final ValueChanged<String> onAllow;

  /// A question is open (the page then keeps its other words away).
  static bool asks(AskodoxLiveLook live) => live.question != null || live.talk.offer != null || live.consent.isEmpty;

  /// He wants to give the microphone after all.
  final VoidCallback? onMic;
  final VoidCallback onAgain;

  /// Another phone / the CCTV there: 'oldPhone' | 'dvr'.
  final ValueChanged<String> onOther;

  @override
  State<AskodoxLivePanel> createState() => AskodoxLivePanelState();
}

class AskodoxLivePanelState extends State<AskodoxLivePanel> {
  bool _change = false; // సరిచెయ్యి of the consent / of the other-phone question

  static const _big = TextStyle(fontSize: 18, fontWeight: FontWeight.w900);

  /// The words of the one-time question (said aloud by the page too).
  static String consentLine(bool te) => askodoxWords(
      te,
      'ఇక్కడి వస్తువులు గుర్తుపట్టడానికి ఒక్కో ఫోటో, ముఖాలు ఈ ఫోన్‌లోనే మసక చేసి, AI కి చూపిస్తాను. ఫోటో దాచను. సరేనా?',
      'To know the things here I show the AI one picture at a time, faces blurred on this phone. I keep no picture. Is that fine?');

  void openChange() => setState(() => _change = true);

  void _done(VoidCallback act) {
    setState(() => _change = false);
    act();
  }

  Widget? _card(bool te) {
    final live = widget.live, q = live.question, offer = live.talk.offer;
    if (q != null) {
      final names = {for (final p in live.talk.places) p.key: p.name(te)};
      return AskodoxEyesAsk(
        key: const ValueKey('askodoxLiveAsk'),
        te: te,
        big: true,
        title: live.fixing
            ? (te ? 'ఇది ${names[live.fixKey] ?? q.te}. ఇక్కడేనా?' : 'This is the ${names[live.fixKey] ?? q.en}. Is it here?')
            : (te ? q.ask.$1 : q.ask.$2),
        line: live.fixing
            ? askodoxWords(te, 'సరైన చోట ఫోటో మీద ఒక్కసారి తాకండి. పేరు తప్పైతే కింద నొక్కండి. సరిపోతే అవును అనండి.',
                'Tap the right place on the picture once. If the name is wrong, tap the right one below. Then say yes.')
            : askodoxWords(te, 'పసుపు బాక్స్ చూడండి.', 'Look at the yellow box.'),
        yes: live.yes,
        edit: live.fixing ? null : live.edit,
        no: live.no,
        chips: [
          if (live.fixing) ...[
            ActionChip(
                key: const Key('askodoxLiveBigger'),
                label: Text(askodoxWords(te, 'పెద్దది', 'Bigger')),
                onPressed: () => live.size(1.3)),
            ActionChip(
                key: const Key('askodoxLiveSmaller'),
                label: Text(askodoxWords(te, 'చిన్నది', 'Smaller')),
                onPressed: () => live.size(0.77)),
            for (final e in names.entries)
              ChoiceChip(
                  key: ValueKey('askodoxLiveName-${e.key}'),
                  showCheckmark: false,
                  label: Text(e.value),
                  selected: live.fixKey == e.key,
                  onSelected: (_) => live.rename(e.key)),
          ],
        ],
      );
    }
    if (offer != null) {
      void other(String how) => _done(() {
            live.offerDone();
            widget.onOther(how);
          });
      return AskodoxEyesAsk(
        key: const ValueKey('askodoxLiveOffer'),
        te: te,
        big: true,
        title: askodoxWords(te, 'అక్కడ ఇంకో కెమెరా పెడదామా?', 'Another camera there?'),
        line: live.offerLine(te),
        yes: _change ? null : () => other('oldPhone'),
        edit: _change ? null : openChange,
        no: () => _done(live.offerDone),
        chips: [
          if (_change) ...[
            ActionChip(
                key: const Key('askodoxLiveOther-oldPhone'),
                label: Text(askodoxWords(te, 'ఇంకో ఫోన్', 'Another phone')),
                onPressed: () => other('oldPhone')),
            ActionChip(
                key: const Key('askodoxLiveOther-dvr'),
                label: Text(askodoxWords(te, 'షాప్ CCTV', 'The shop CCTV')),
                onPressed: () => other('dvr')),
          ],
        ],
      );
    }
    if (live.consent.isEmpty) {
      return AskodoxEyesAsk(
        key: const ValueKey('askodoxLiveConsent'),
        te: te,
        big: true,
        title: askodoxWords(te, 'వస్తువుల పేర్లు కూడా చెప్పనా?', 'Shall I name the things too?'),
        line: consentLine(te),
        yes: _change ? null : () => widget.onAllow('yes'),
        edit: _change ? null : openChange,
        no: () => _done(() => widget.onAllow('no')),
        chips: [
          if (_change) ...[
            ActionChip(
                key: const Key('askodoxLiveAllow-once'),
                label: Text(askodoxWords(te, 'ఈ ఒక్కసారికి మాత్రమే', 'Only this time')),
                onPressed: () => _done(() => widget.onAllow('once'))),
            ActionChip(
                key: const Key('askodoxLiveAllow-yes'),
                label: Text(askodoxWords(te, 'ఎప్పుడూ చూడు', 'Always')),
                onPressed: () => _done(() => widget.onAllow('yes'))),
          ],
        ],
      );
    }
    return null;
  }

  String _quiet(AskodoxLiveQuiet q, bool te) => switch (q) {
        AskodoxLiveQuiet.none => '',
        AskodoxLiveQuiet.usedUp => askodoxWords(te, 'చాలా సార్లు చూశాను. ఇంకా చూపించాలంటే "మళ్ళీ చూడు" నొక్కండి.', 'I looked many times. To show me more, tap "Look again".'),
        AskodoxLiveQuiet.dayCap => askodoxWords(te, 'ఈ రోజుకి AI చూపులు అయిపోయాయి. మనుషుల బాక్సులు మాత్రం వస్తాయి.', 'Today\'s AI looks are used up. The boxes round people still come.'),
        AskodoxLiveQuiet.notHere => askodoxWords(te, 'మీ వ్యాపారంలో లేదా మీ పాత్రకి కెమెరా ఫోటోలు AI కి పంపము. బాక్సులు ఈ ఫోన్‌లోనే వస్తాయి.', 'In this business, or for your role, no camera picture goes to an AI. The boxes are made on this phone.'),
        AskodoxLiveQuiet.noNet => askodoxWords(te, 'నెట్ అందలేదు, వస్తువుల పేర్లు రాలేదు. మళ్ళీ నేనే ప్రయత్నిస్తాను.', 'No net, so no names yet. I try again by myself.'),
        AskodoxLiveQuiet.noAnswer => askodoxWords(te, 'ఇప్పుడు చూడలేకపోయాను. మళ్ళీ నేనే ప్రయత్నిస్తాను.', 'I could not look just now. I try again by myself.'),
        AskodoxLiveQuiet.nothing => askodoxWords(te, 'ఇందులో నాకు తెలిసిన వస్తువు కనిపించలేదు. వేరే వైపు చూపించండి.', 'I found nothing I know in this. Show me another side.'),
        AskodoxLiveQuiet.noBlur => askodoxWords(te, 'ముఖాలు మసక చేయలేకపోయాను, అందుకే ఫోటో పంపలేదు. మళ్ళీ ప్రయత్నిస్తాను.', 'The faces could not be blurred, so no picture was sent. I try again.'),
      };

  @override
  Widget build(BuildContext context) {
    final live = widget.live, te = widget.te, talk = live.talk, advice = talk.advice;
    final muted = TextStyle(color: AskodoxLook.muted, fontSize: 15);
    final allowed = live.consent == 'yes' || live.consent == 'once';
    final busy = live.question != null || talk.offer != null;
    final mine = [for (final p in talk.places) if (talk.confirmed(p.key)) '${p.name(te)} ✓'].join(', ');
    final out = [for (final p in talk.out) p.name(te)].join(', ');
    final failing = live.gaveUp && (live.quiet == AskodoxLiveQuiet.noNet || live.quiet == AskodoxLiveQuiet.noAnswer || live.quiet == AskodoxLiveQuiet.noBlur);
    final quiet = !allowed
        ? ''
        : failing
            ? askodoxWords(te, 'చాలా సార్లు ప్రయత్నించాను, పేర్లు రాలేదు. కాసేపు ఆగి "మళ్ళీ చూడు" నొక్కండి.', 'I tried many times, no names came. Wait a little, then tap "Look again".')
            : _quiet(live.quiet, te);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (live.motion.sideways)
        Text(askodoxWords(te, 'ఫోన్ నిలువుగా పట్టుకోండి.', 'Hold the phone upright.'),
            key: const Key('askodoxLiveSideways'), style: _big.copyWith(color: AskodoxLook.warnText)),
      if (_card(te) case final w?) w,
      if (!busy && advice != null)
        Text(te ? advice.say.$1 : advice.say.$2, key: const Key('askodoxLiveAdvice'), style: _big.copyWith(color: AskodoxLook.warnText)),
      if (!busy && allowed && !live.motion.sideways && (live.tapped || (talk.places.isEmpty && advice == null && live.quiet == AskodoxLiveQuiet.none)))
        Text(
            live.looking
                ? askodoxWords(te, 'చూస్తున్నాను…', 'Looking…')
                : askodoxWords(te, 'ఫోన్ కదలకుండా పట్టుకోండి, చూసి చెప్తాను.', 'Hold the phone still, I look and tell you.'),
            key: const Key('askodoxLiveWait'),
            style: _big),
      if (quiet.isNotEmpty && !live.tapped) Text(quiet, key: const Key('askodoxLiveQuiet'), style: TextStyle(color: AskodoxLook.warnText, fontSize: 16)),
      for (final (i, e) in live.events.rows.indexed)
        Text(e.line(te), key: ValueKey('askodoxLiveNow-$i'), style: i == 0 ? _big : muted),
      if (live.scale.unread)
        Text(askodoxWords(te, 'కాటా అంకెలు ఇంకా సరిగ్గా చదవలేకపోతున్నాను.', 'I cannot read the scale digits well yet.'),
            key: const Key('askodoxLiveUnread'), style: muted),
      if (mine.isNotEmpty) Text(te ? 'గుర్తుపట్టినవి: $mine' : 'I know: $mine', key: const Key('askodoxLiveMine'), style: TextStyle(color: AskodoxLook.good, fontSize: 16, fontWeight: FontWeight.w800)),
      if (!busy && out.isNotEmpty && talk.places.any((p) => p.box != null))
        Text(te ? 'ఇక్కడి నుంచి కనిపించనివి: $out' : 'Not seen from here: $out', key: const Key('askodoxLiveOut'), style: muted),
      if (widget.noMic)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
              key: const Key('askodoxLiveMic'),
              onPressed: widget.onMic,
              child: Text(askodoxWords(te, 'మైక్ అనుమతి లేదు, వీడియోలో శబ్దం రాదు. ఇవ్వడానికి నొక్కండి.', 'The mic is not allowed: a video has no sound. Tap to allow it.'))),
        ),
      if (widget.noAi)
        Text(askodoxWords(te, 'ఈ ఫోన్‌లో మనుషుల చుట్టూ బాక్సులు రావు; కదలిక చూపిస్తాను.', 'This phone cannot box people; I show movement.'),
            key: const Key('askodoxLiveNoAi'), style: muted),
      if (!busy && live.consent.isNotEmpty && live.quiet != AskodoxLiveQuiet.notHere)
        Wrap(spacing: 8, children: [
          TextButton(
              key: const Key('askodoxLiveAgain'),
              onPressed: allowed ? widget.onAgain : () => widget.onAllow(''),
              child: Text(allowed ? askodoxWords(te, 'మళ్ళీ చూడు', 'Look again') : askodoxWords(te, 'వస్తువుల పేర్లు కూడా చెప్పు', 'Name the things too'))),
          if (allowed)
            TextButton(
                key: const Key('askodoxLiveNoMore'),
                style: TextButton.styleFrom(foregroundColor: AskodoxLook.muted),
                onPressed: () => widget.onAllow('no'),
                child: Text(askodoxWords(te, 'ఫోటోలు AI కి వద్దు', 'No pictures to the AI'))),
        ]),
    ]);
  }
}
