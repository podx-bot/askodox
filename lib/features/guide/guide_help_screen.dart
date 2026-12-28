import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/ui/ui_switches.dart' show askodoxEyeShown;
import '../../config/theme/askodox_look.dart';
import '../../shared/widgets/askodox_app_bar.dart';
import '../pos/data/pos_payment_alerts.dart' show askodoxBankMailOn;
import 'box_walk.dart' show askodoxWalkGold;
import 'eye_bar.dart' show askodoxEyeOnProvider;
import 'guide_help.dart';
import 'in_app_guide.dart' show AskodoxGuideList, askodoxHushGuide;
import 'page_help_sheet.dart' show askodoxOpenPageHelp;
import 'page_questions.dart' show askodoxQuestionsFor;
import 'screen_help.dart' show askodoxEyeHelpFor;
import '../../core/i18n/app_words.dart';

/// Owner 2026-12-16 (approved canvas 3uFJWvNsv8Fj5KLUPBeFvz, design docs/designs/help-modes): the help as MODES with On / Off
/// switches (show, mistakes, voice), practice on a pretend shop, ready questions. Under "ఇంకా": the one switch for all guide
/// help (the eye on the bottom bar is the same switch, owner 2026-12-14), page explanation, stopped pages, the app tour
/// and the picture guides. Route /me/guide-help (Profile → సహాయ మోడ్స్).
class AskodoxGuideHelpScreen extends ConsumerWidget {
  const AskodoxGuideHelpScreen({super.key, this.from = ''});

  /// The page (route pattern) the person came from: "ask about this page" means that one.
  final String from;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    final on = ref.watch(askodoxEyeOnProvider);
    final help = ref.watch(askodoxGuideHelpProvider);
    final notifier = ref.read(askodoxGuideHelpProvider.notifier);

    Widget kind(AskodoxGuideKind k, String en, String tel, String subEn, String subTe, {IconData? icon, bool opensEye = false}) =>
        SwitchListTile(
          key: Key('askodoxGuideHelpKind-${k.name}'),
          value: on && help.kindOn(k),
          onChanged: on
              ? (v) => notifier.setKind(k, v)
              : opensEye
                  ? (v) async {
                      // Help was off: only the mode the person tapped starts.
                      await notifier.onlyKind(k);
                      await ref.read(askodoxEyeOnProvider.notifier).set(true);
                    }
                  : null,
          secondary: icon == null ? null : Icon(icon, color: AskodoxLook.accentText),
          title: Text(te ? tel : askodoxInWords(en), style: icon == null ? null : const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          subtitle: Text(te ? subTe : askodoxInWords(subEn)),
        );

    String pageName(String p) {
      final h = askodoxEyeHelpFor(p);
      return h == null ? p : (te ? h.titleTe : askodoxInWords(h.titleEn));
    }

    final asks = from.isNotEmpty && askodoxQuestionsFor(from).isNotEmpty ? from : '/me/guide-help';

    return Scaffold(
      backgroundColor: AskodoxLook.bg,
      appBar: AskodoxAppBar(title: Text(askodoxEyeShown ? askodoxWords(te, 'సహాయ మోడ్స్', 'Help modes') : askodoxWords(te, 'నేర్చుకోండి', 'Learn ASKODOX'))),
      body: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 32), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
          child: Text(
            !askodoxEyeShown
                ? askodoxWords(te, 'ఏ పేజీలోనైనా కింద రాయండి లేదా చెప్పండి, వెంటనే జవాబు వస్తుంది.', 'On any page, type or say it at the bottom: the answer comes at once.')
                : askodoxWords(te, 'కావాలంటే ఆన్, అలవాటయ్యాక ఆఫ్. ఎప్పుడైనా మార్చుకోవచ్చు.', 'Keep it on while you need it, turn it off when you know it. Change it any time.'),
            style: TextStyle(fontSize: 15.5, height: 1.4, color: AskodoxLook.muted),
          ),
        ),
        Card(
          key: const Key('askodoxGuideHelpMaster'),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18), side: BorderSide(color: on ? askodoxWalkGold : AskodoxLook.line, width: 2)),
          child: Column(children: [
            if (askodoxEyeShown) SwitchListTile(
              key: const Key('askodoxGuideHelpSwitch'),
              value: on,
              onChanged: (v) async {
                await ref.read(askodoxEyeOnProvider.notifier).set(v);
                await notifier.answered();
              },
              secondary: Icon(on ? Icons.visibility_rounded : Icons.visibility_off_rounded, size: 28, color: on ? AskodoxLook.good : AskodoxLook.muted),
              title: Text(te ? (on ? 'సహాయం మొత్తం ఆన్' : 'సహాయం మొత్తం ఆఫ్') : (on ? 'All help is on' : 'All help is off'),
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              subtitle: Text(askodoxWords(te, 'కింద బార్‌లో కన్ను కూడా ఇదే స్విచ్. కన్ను నొక్కి పట్టుకుంటే ఆ పేజీ సహాయం వస్తుంది.', 'The eye on the bottom bar is this same switch. Press and hold the eye for help on that page.')),
            ),
            if (askodoxEyeShown) const Divider(height: 1),
            ListTile(
              key: const Key('askodoxGuideHelpTour'),
              leading: const Icon(Icons.assistant_navigation),
              title: Text(askodoxWords(te, 'యాప్ టూర్ చూపించు', 'Show the app tour')),
              subtitle: Text(askodoxWords(te, 'మధ్యలో ఎప్పుడైనా "టూర్ వదిలేయి" నొక్కి ముగించొచ్చు', 'Tap "Skip the tour" any time to end it')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => showModalBottomSheet<void>(
                context: context,
                showDragHandle: true,
                builder: (sheet) => SafeArea(
                  child: SingleChildScrollView(
                    child: AskodoxGuideList(te: te, onStarted: () => Navigator.of(sheet).maybePop()),
                  ),
                ),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        Card(
          key: const Key('askodoxHelpModes'),
          child: Column(children: [
            if (askodoxEyeShown) ...[
            kind(AskodoxGuideKind.boxes, 'Show mode', 'చూపించే మోడ్', 'Lights up each box and says what to write',
                'ఒక్కో బాక్స్ వెలిగించి, ఏం రాయాలో చెప్తా',
                icon: Icons.touch_app_rounded, opensEye: true),
            const Divider(height: 1),
            kind(AskodoxGuideKind.mistakes, 'Mistake mode', 'తప్పు చెప్పే మోడ్', 'Tells you at once, like "one digit short"',
                'తప్పు రాస్తే వెంటనే చెప్తా. ఉదా: "ఒక అంకె తక్కువ"',
                icon: Icons.warning_amber_rounded, opensEye: true),
            const Divider(height: 1),
            kind(AskodoxGuideKind.page, 'Explain each page', 'పేజీ వివరణ', 'Offers "shall I tell you about this page?" the first time',
                'మొదటిసారి "ఈ పేజీ గురించి చెప్పనా?" అడుగుతుంది',
                icon: Icons.help_outline_rounded),
            const Divider(height: 1),
            ],
            SwitchListTile(
              key: const Key('askodoxHelpVoice'),
              value: help.voice,
              onChanged: (v) {
                if (!v) askodoxHushGuide();
                notifier.setVoice(v);
              },
              secondary: Icon(Icons.volume_up_rounded, color: AskodoxLook.accentText),
              title: Text(askodoxWords(te, 'వాయిస్', 'Voice'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              subtitle: Text(askodoxWords(te, 'ఆఫ్ చేస్తే రాసి చూపిస్తా, మాట్లాడను. పేమెంట్ వాయిస్ మారదు', 'Off = I write the answer but do not speak. The payment voice stays as it is')),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        Card(
          child: Column(children: [
            ListTile(
              key: const Key('askodoxHelpPractice'),
              leading: Icon(Icons.play_circle_outline_rounded, color: AskodoxLook.accentText),
              title: Text(askodoxWords(te, 'ప్రాక్టీస్ మోడ్', 'Practice mode'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              subtitle: Text(askodoxWords(te, 'ఉత్తుత్తి బిల్లుతో నేర్చుకోండి. ఏదీ సేవ్ కాదు', 'Learn with a pretend bill. Nothing is saved')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.push('/me/practice'),
            ),
            const Divider(height: 1),
            ListTile(
              key: const Key('askodoxHelpAskPage'),
              leading: Icon(Icons.help_outline_rounded, color: AskodoxLook.accentText),
              title: Text(
                  asks == from
                      ? (te ? '"${pageName(from)}" గురించి అడగండి' : askodoxFill('Ask about "{0}"', [pageName(from)]))
                      : (askodoxWords(te, 'ప్రశ్నలు అడగండి', 'Ask a question')),
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              subtitle: Text(askodoxWords(te, 'తయారుగా ఉన్న ప్రశ్నలు, వెంటనే జవాబు', 'Ready questions, answered at once')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => askodoxOpenPageHelp(context,
                  pattern: asks, lang: Localizations.localeOf(context).languageCode, here: false),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 18, 8, 6),
          child: Text(askodoxWords(te, 'ఇంకా', 'More'),
              style: TextStyle(fontWeight: FontWeight.w700, color: AskodoxLook.text)),
        ),
        if (askodoxEyeShown && help.offPages.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 14, 8, 4),
            child: Text(askodoxWords(te, 'సహాయం ఆఫ్ చేసిన పేజీలు', 'Pages where help is stopped'),
                style: TextStyle(fontWeight: FontWeight.w700, color: AskodoxLook.text)),
          ),
          Card(
            child: Column(children: [
              for (final p in help.offPages)
                ListTile(
                  key: Key('askodoxGuideHelpOff-$p'),
                  title: Text(pageName(p)),
                  trailing: TextButton(onPressed: () => notifier.setPageOff(p, false), child: Text(askodoxWords(te, 'మళ్లీ ఆన్', 'Turn on'))),
                ),
              ListTile(
                key: const Key('askodoxGuideHelpAllPagesOn'),
                leading: const Icon(Icons.restart_alt_rounded),
                title: Text(askodoxWords(te, 'అన్ని పేజీల్లో మళ్లీ ఆన్ చేయి', 'Turn on for all pages again')),
                onTap: notifier.allPagesOn,
              ),
            ]),
          ),
        ],
        const SizedBox(height: 14),
        Card(
          child: Column(children: [
            ListTile(
              key: const Key('askodoxGuideHelpPhonePictures'),
              leading: const Icon(Icons.phone_android_rounded),
              title: Text(askodoxWords(te, 'ఫోన్ సెట్టింగ్స్ బొమ్మలతో', 'Phone settings in pictures')),
              subtitle: Text(askodoxWords(te, 'పేమెంట్ వాయిస్ కోసం నోటిఫికేషన్ యాక్సెస్ ఆన్ చేయడం', 'Turning on notification access for the payment voice')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.push('/me/guide/phone-settings'),
            ),
            // Owner 2026-12-20: bank mails hidden (askodoxBankMailOn): no Gmail picture guide until they come back.
            if (askodoxBankMailOn)
            ListTile(
              key: const Key('askodoxGuideHelpGmailPictures'),
              leading: const Icon(Icons.mail_outline_rounded),
              title: Text(askodoxWords(te, 'Gmail నోటిఫికేషన్ బొమ్మలతో', 'Gmail notifications in pictures')),
              subtitle: Text(askodoxWords(te, 'బ్యాంక్ మెయిల్ రాగానే వినిపించడానికి', 'So a bank email is spoken as soon as it comes')),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.push('/me/guide/gmail-app'),
            ),
          ]),
        ),
      ]),
    );
  }
}
