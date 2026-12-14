import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../../shared/widgets/askodox_app_bar.dart';
import 'box_walk.dart' show askodoxWalkGold;
import 'eye_bar.dart' show askodoxEyeOnProvider;
import 'guide_help.dart';
import 'in_app_guide.dart' show AskodoxGuideList;
import 'screen_help.dart' show askodoxEyeHelpFor;

/// Owner 2026-12-14: "ఒక ON / OFF బటన్ ... టోటల్ టూర్, యాప్ ఎక్స్‌ప్లనేషన్, ఏం రాయాలి, ఈ పేజీ గురించి చెప్పనా" — ONE switch for all
/// guide help (the eye on the bottom bar is the same switch), what kinds of help, pages where it was stopped, the
/// app tour again, and the picture guides for steps outside ASKODOX. Route /me/guide-help (Profile → గైడ్ సహాయం).
class AskodoxGuideHelpScreen extends ConsumerWidget {
  const AskodoxGuideHelpScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = Localizations.localeOf(context).languageCode != 'en';
    final on = ref.watch(askodoxEyeOnProvider);
    final help = ref.watch(askodoxGuideHelpProvider);
    final notifier = ref.read(askodoxGuideHelpProvider.notifier);

    Widget kind(AskodoxGuideKind k, String en, String tel, String subEn, String subTe) => SwitchListTile(
          key: Key('askodoxGuideHelpKind-${k.name}'),
          value: on && help.kindOn(k),
          onChanged: on ? (v) => notifier.setKind(k, v) : null,
          title: Text(te ? tel : en),
          subtitle: Text(te ? subTe : subEn),
        );

    String pageName(String p) {
      final h = askodoxEyeHelpFor(p);
      return h == null ? p : (te ? h.titleTe : h.titleEn);
    }

    return Scaffold(
      backgroundColor: AskodoxLook.bg,
      appBar: AskodoxAppBar(title: Text(te ? 'గైడ్ సహాయం' : 'Guide help')),
      body: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 32), children: [
        Card(
          key: const Key('askodoxGuideHelpMaster'),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18), side: BorderSide(color: on ? askodoxWalkGold : AskodoxLook.line, width: 2)),
          child: SwitchListTile(
            key: const Key('askodoxGuideHelpSwitch'),
            value: on,
            onChanged: (v) async {
              await ref.read(askodoxEyeOnProvider.notifier).set(v);
              await notifier.answered();
            },
            secondary: Icon(on ? Icons.visibility_rounded : Icons.visibility_off_rounded, size: 32, color: on ? AskodoxLook.good : AskodoxLook.muted),
            title: Text(te ? (on ? 'గైడ్ ఆన్' : 'గైడ్ ఆఫ్') : (on ? 'Guide on' : 'Guide off'),
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            subtitle: Text(askodoxGuideSwitchLine(on, te)),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 12),
          child: Text(
            te
                ? 'కింద బార్‌లో కన్ను బటన్ కూడా ఇదే స్విచ్. కన్ను నొక్కి పట్టుకుంటే "ఈ పేజీ ఒక్కసారి చెప్పు" వస్తుంది.'
                : 'The eye button on the bottom bar is this same switch. Press and hold the eye for "explain this page once".',
            style: const TextStyle(color: AskodoxLook.muted),
          ),
        ),
        Card(
          child: Column(children: [
            kind(AskodoxGuideKind.page, 'Explain each page', 'పేజీ వివరణ', 'Offers "shall I tell you about this page?" the first time',
                'మొదటిసారి "ఈ పేజీ గురించి చెప్పనా?" అడుగుతుంది'),
            kind(AskodoxGuideKind.boxes, 'Box guide', 'బాక్స్ గైడ్', 'Lights up each box and says what to write',
                'ఒక్కో బాక్స్ వెలిగించి ఏం రాయాలో చెప్తుంది'),
            kind(AskodoxGuideKind.mistakes, 'Mistake warnings', 'పొరపాటు హెచ్చరిక', 'Says what went wrong and how to fix it',
                'ఏం తప్పు అయిందో, ఎలా సరిచేయాలో చెప్తుంది'),
          ]),
        ),
        if (help.offPages.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 14, 8, 4),
            child: Text(te ? 'గైడ్ ఆపిన పేజీలు' : 'Pages where the guide is stopped',
                style: const TextStyle(fontWeight: FontWeight.w700, color: AskodoxLook.text)),
          ),
          Card(
            child: Column(children: [
              for (final p in help.offPages)
                ListTile(
                  key: Key('askodoxGuideHelpOff-$p'),
                  title: Text(pageName(p)),
                  trailing: TextButton(onPressed: () => notifier.setPageOff(p, false), child: Text(te ? 'మళ్లీ ఆన్' : 'Turn on')),
                ),
              ListTile(
                key: const Key('askodoxGuideHelpAllPagesOn'),
                leading: const Icon(Icons.restart_alt_rounded),
                title: Text(te ? 'అన్ని పేజీల్లో మళ్లీ ఆన్ చేయి' : 'Turn on for all pages again'),
                onTap: notifier.allPagesOn,
              ),
            ]),
          ),
        ],
        const SizedBox(height: 14),
        Card(
          child: Column(children: [
            ListTile(
              key: const Key('askodoxGuideHelpTour'),
              leading: const Icon(Icons.assistant_navigation),
              title: Text(te ? 'యాప్ టూర్ మళ్లీ చూపించు' : 'Show the app tour again'),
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
            ListTile(
              key: const Key('askodoxGuideHelpPhonePictures'),
              leading: const Icon(Icons.phone_android_rounded),
              title: Text(te ? 'ఫోన్ సెట్టింగ్స్ బొమ్మలతో' : 'Phone settings in pictures'),
              subtitle: Text(te ? 'పేమెంట్ వాయిస్ కోసం నోటిఫికేషన్ యాక్సెస్ ఆన్ చేయడం' : 'Turning on notification access for the payment voice'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.push('/me/guide/phone-settings'),
            ),
            ListTile(
              key: const Key('askodoxGuideHelpGmailPictures'),
              leading: const Icon(Icons.mail_outline_rounded),
              title: Text(te ? 'Gmail ఫార్వర్డింగ్ బొమ్మలతో' : 'Gmail forwarding in pictures'),
              subtitle: Text(te ? 'బ్యాంక్ మెయిల్స్ మాత్రమే ASKODOX కి పంపడం' : 'Sending only bank mails to ASKODOX'),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => context.push('/me/guide/gmail-forward'),
            ),
          ]),
        ),
      ]),
    );
  }
}
