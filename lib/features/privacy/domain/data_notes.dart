import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';

/// Owner 2026-12-01 (DPDP Rules 2025 rule 3): where the app asks for a piece of data it shows ONE short line;
/// the full details (why, how long, who else sees it, your rights) live in the Privacy Center (`/privacy`)
/// and the privacy policy. Copy of backend `data_notices.ITEMS` ids + short lines -- keep the two lists equal
/// (`tests/test_data_notices.py` compares them).
const Map<String, (String, String)> askodoxDataNotes = {
  'phone': (
    'Your number is only for sign-in. We never show it to others without your OK.',
    'మీ నంబర్ సైన్-ఇన్ కోసం మాత్రమే. మీ అనుమతి లేకుండా ఎవరికీ చూపించం.',
  ),
  'location': (
    'Location finds shops near you. Your exact spot is never shown, except your shop’s place.',
    'దగ్గర షాపులు చూపడానికే లొకేషన్. మీ షాప్ చోటు తప్ప, మీ ఖచ్చితమైన చోటు ఎవరికీ చూపించం.',
  ),
  'voice': (
    'Your voice is only turned into text. ASKODOX does not keep the audio.',
    'మీ మాటను టెక్స్ట్‌గా మార్చడానికి మాత్రమే. ఆడియోను ASKODOX దాచదు.',
  ),
  'chats': (
    'Your chats help answer you. You can download or delete them any time.',
    'మీ చాట్‌లు మీకు జవాబు ఇవ్వడానికే. ఎప్పుడైనా డౌన్‌లోడ్ లేదా తొలగించవచ్చు.',
  ),
  'payments': (
    'Payment messages are read on your phone. Only the details needed for speaking and shop counts leave it.',
    'పేమెంట్ మెసేజ్‌లు ఫోన్‌లోనే చదువుతాం. పలకడానికి, షాప్ లెక్కకి కావాల్సిన వివరాలే బయటకి వెళ్తాయి.',
  ),
  'photos': (
    'Photos are read only for the job you asked. Bills & warranty papers stay on your phone.',
    'మీరు అడిగిన పనికే ఫోటో చదువుతాం. బిల్లులు, వారంటీ పేపర్లు మీ ఫోన్‌లోనే.',
  ),
  'print_files': (
    'Only for the shop to print. Gone 2 hours after you get it, or in 24 hours.',
    'ఫైల్ షాప్ ప్రింట్ కోసమే. ASKODOX లో: ఇచ్చేసిన 2 గంటల్లో, లేదా 24 గంటల్లో తీసేస్తాం. AI చదవదు, ఎవరికీ ఇవ్వం. షాప్ తన ఫోన్ / కంప్యూటర్‌లో సేవ్ చేసిన కాపీ షాప్ బాధ్యత.',
  ),
};

/// The one line for [id] in the person's language ('' for an unknown id).
String askodoxDataNoteText(String id, {required bool telugu}) {
  final note = askodoxDataNotes[id];
  if (note == null) return '';
  return telugu ? note.$2 : askodoxInWords(note.$1);
}

/// A small lock line + "Details" link to the Privacy Center. Never more than one line of its own.
class AskodoxDataNote extends StatelessWidget {
  const AskodoxDataNote(this.id, {super.key, this.telugu});

  final String id;

  /// Leave null to follow the app language.
  final bool? telugu;

  @override
  Widget build(BuildContext context) {
    final te = telugu ?? Localizations.localeOf(context).languageCode == 'te';
    final text = askodoxDataNoteText(id, telugu: te);
    if (text.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: Key('askodoxDataNote-$id'),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.lock_outline_rounded, size: 14, color: AskodoxLook.muted),
        const SizedBox(width: 6),
        Expanded(
          child: Text(text, style: TextStyle(fontSize: 12, color: AskodoxLook.muted, height: 1.3)),
        ),
        TextButton(
          key: Key('askodoxDataNoteMore-$id'),
          onPressed: () => GoRouter.maybeOf(context)?.push('/privacy?item=$id'),
          // Screen Auditor 2026-12-05: the link was 17 px tall; a finger needs 48.
          style: TextButton.styleFrom(
              minimumSize: const Size(48, 48), padding: const EdgeInsets.symmetric(horizontal: 8)),
          child: Text(askodoxWords(te, 'వివరాలు', 'Details'),
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AskodoxLook.accentText)),
        ),
      ]),
    );
  }
}
