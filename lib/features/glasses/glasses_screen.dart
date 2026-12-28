import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/theme/askodox_look.dart';
import '../../shared/widgets/more_note.dart';
import 'glasses_mode.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';
import '../../shared/widgets/teach_card.dart';

/// Glasses Mode page: ONE switch + a press test + how a press works. Any Bluetooth glasses / earbuds / neckband with
/// a play / pause button or touch area (owner 2026-12-03: "every phone, every device").
class AskodoxGlassesScreen extends ConsumerStatefulWidget {
  const AskodoxGlassesScreen({super.key});

  @override
  ConsumerState<AskodoxGlassesScreen> createState() => _AskodoxGlassesScreenState();
}

class _AskodoxGlassesScreenState extends ConsumerState<AskodoxGlassesScreen> {
  late final AskodoxGlassesMode _mode;

  @override
  void initState() {
    super.initState();
    _mode = ref.read(askodoxGlassesProvider.notifier);
    // While this page is open a press only shows the tick here.
    WidgetsBinding.instance.addPostFrameCallback((_) => _mode.testing(true));
  }

  @override
  void dispose() {
    // After this page has gone (changing the state while it is still listening would rebuild a dead page).
    final mode = _mode;
    Future.microtask(() => mode.testing(false));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    final state = ref.watch(askodoxGlassesProvider);
    final steps = te
        ? const [
            'గ్లాసెస్ / ఇయర్‌బడ్స్‌ని Bluetooth తో కనెక్ట్ చేయండి — పాట శబ్దం వాటిలోనే రావాలి.',
            'కింది స్విచ్ ఆన్ చేయండి.',
            'Play / Pause బటన్ లేదా టచ్ ఏరియా నొక్కండి (కొన్ని గ్లాసెస్‌కి కొంచెం నొక్కి పట్టుకోవాలి).',
          ]
        : [
            askodoxWordsFor('Connect the glasses / earbuds by Bluetooth — music should play in them.'),
            askodoxWordsFor('Turn on the switch below.'),
            askodoxWordsFor('Press the play / pause button or touch area (some glasses need a short hold).'),
          ];
    final presses = te
        ? const [
            ('ఒక్కసారి', 'ASKODOX వింటుంది — తెలుగు / ఏ భాషలోనైనా చెప్పండి'),
            ('వింటుండగా', 'అయిపోయింది — వెంటనే జవాబు'),
            ('మాట్లాడుతుండగా', 'ఆపి మళ్ళీ వింటుంది'),
          ]
        : [
            (askodoxWordsFor('Once'), askodoxWordsFor('ASKODOX listens — speak in any language')),
            (askodoxWordsFor('While listening'), askodoxWordsFor("I'm done — answer now")),
            (askodoxWordsFor('While it speaks'), askodoxWordsFor('Stops and listens again')),
          ];
    return Scaffold(
      backgroundColor: AskodoxLook.bg,
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'గ్లాసెస్ మోడ్', 'Glasses Mode'))),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
        Text(
          askodoxWords(te, 'ఫోన్ చేత్తో పట్టుకోకుండా ASKODOX తో మాట్లాడండి. Bluetooth గ్లాసెస్, ఇయర్‌బడ్స్, నెక్‌బ్యాండ్ — Play / Pause బటన్ ఉంటే చాలు.', 'Talk to ASKODOX without holding the phone. Bluetooth glasses, earbuds, neckband — a play / pause button is enough.'),
          style: TextStyle(color: AskodoxLook.text, fontSize: 15, height: 1.4),
        ),
        const SizedBox(height: 14),
        AskodoxTeach(
          id: 'glasses',
          te: te,
          child: _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (var i = 0; i < steps.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  CircleAvatar(
                    radius: 12,
                    backgroundColor: AskodoxLook.accentText,
                    child: Text('${i + 1}', style: const TextStyle(color: AskodoxLook.paperWhite, fontSize: 12)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Text(steps[i], style: TextStyle(color: AskodoxLook.text, height: 1.35))),
                ]),
              ),
          ])),
        ),
        const SizedBox(height: 12),
        _card(SwitchListTile(
          key: const Key('askodoxGlassesSwitch'),
          contentPadding: EdgeInsets.zero,
          value: state.on,
          activeThumbColor: AskodoxLook.good,
          title: Text(askodoxWords(te, 'గ్లాసెస్ మోడ్', 'Glasses Mode'),
              style: TextStyle(color: AskodoxLook.text, fontWeight: FontWeight.w700)),
          subtitle: Text(
            state.on ? (askodoxWords(te, 'ఆన్', 'On')) : (askodoxWords(te, 'ఆఫ్', 'Off')),
            style: TextStyle(color: AskodoxLook.muted),
          ),
          onChanged: (on) => _mode.set(on),
        )),
        if (!state.onPhone) ...[
          const SizedBox(height: 8),
          Text(askodoxWords(te, 'ఇది Android ఫోన్ యాప్‌లో మాత్రమే పని చేస్తుంది.', 'This works only in the Android phone app.'),
              style: TextStyle(color: AskodoxLook.muted)),
        ],
        if (state.on) ...[
          const SizedBox(height: 12),
          _card(Row(key: const Key('askodoxGlassesTest'), children: [
            Icon(state.testPresses > 0 ? Icons.check_circle_rounded : Icons.touch_app_rounded,
                color: state.testPresses > 0 ? AskodoxLook.good : AskodoxLook.accentText, size: 30),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                state.testPresses > 0
                    ? (te ? 'బటన్ అందింది ✓ (${state.testPresses})' : askodoxFill('Button received ✓ ({0})', [state.testPresses]))
                    : (askodoxWords(te, 'టెస్ట్: ఇప్పుడు గ్లాసెస్ బటన్ నొక్కండి', 'Test: press the glasses button now')),
                style: TextStyle(color: AskodoxLook.text, fontWeight: FontWeight.w600),
              ),
            ),
          ])),
        ],
        AskodoxTeach(
          id: 'glasses',
          te: te,
          ask: false,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const SizedBox(height: 16),
            Text(askodoxWords(te, 'బటన్ నొక్కితే', 'A press'),
                style: TextStyle(color: AskodoxLook.text, fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 6),
            _card(Column(children: [
              for (final (moment, what) in presses)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    SizedBox(
                        width: 110,
                        child: Text(moment,
                            style: TextStyle(color: AskodoxLook.accentText, fontWeight: FontWeight.w700))),
                    Expanded(child: Text(what, style: TextStyle(color: AskodoxLook.text))),
                  ]),
                ),
            ])),
          ]),
        ),
        const SizedBox(height: 14),
        AskodoxMoreNote(te: te, lines: te
            ? const [
                '• ASKODOX స్క్రీన్ మీద తెరిచి ఉన్నప్పుడే పని చేస్తుంది. బయటకు వెళ్తే అదే బటన్ మళ్ళీ పాటలకు పని చేస్తుంది.',
                '• గ్లాసెస్ సొంత AI బటన్ (ఉదా. "Hey Milo") వాటి యాప్‌దే; Play / Pause లేదా టచ్ ఏరియా వాడండి.',
                '• గ్లాసెస్‌తో తీసిన ఫోటో: వాటి యాప్‌లో ఫోన్‌కి తెచ్చి, చాట్‌లో + నొక్కి పంపండి.',
              ]
            : const [
                '• Works while ASKODOX is open on screen. Leave it and the same button plays music again.',
                '• The glasses\' own AI button (e.g. "Hey Milo") stays with their app; use play / pause or the touch area.',
                '• Photos from the glasses: bring them to the phone in their app, then send with + in the chat.',
              ]),
      ]),
    );
  }

  // A Material card (not a coloured box), so the switch row's ink shows on it.
  Widget _card(Widget child) => Material(
        color: AskodoxLook.cardA,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: AskodoxLook.line),
        ),
        child: Padding(padding: const EdgeInsets.all(14), child: child),
      );
}
