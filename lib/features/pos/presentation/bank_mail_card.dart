import 'package:flutter/material.dart';

import '../../../config/theme/askodox_look.dart';
import '../data/pos_payment_alerts.dart' show askodoxRupees;
import '../../../core/i18n/app_words.dart';

/// Owner 2026-12-16 ("just add it, no API, no forwarding"): bank mails = ONE switch. The phone reads the notification
/// its own mail app shows when a bank mail comes; nothing is typed, connected or forwarded.

const askodoxGmailPackage = 'com.google.android.gm';

/// A payment row that a bank mail's notification made or joined.
bool askodoxRowFromMail(Map<String, Object?> e) {
  if (e['test'] == true || (e['direction'] != 'in' && e['direction'] != 'out')) return false;
  final merged = e['merged_kinds'];
  return e['kind'] == 'email' || (merged is List && merged.contains('email'));
}

/// A bank mail that reached this phone but was not taken as a payment (app builds that tell: `mailLast`), or null.
/// [since] = the newest payment row a mail made; an older miss is not shown again.
Map<String, Object?>? askodoxMissedMail(Object? mailLast, DateTime? since) {
  if (mailLast is! Map) return null;
  final m = mailLast.map((k, v) => MapEntry('$k', v));
  if (!const {'ignored', 'unknown', 'account_off'}.contains(m['result'])) return null;
  final at = m['at'] is num ? DateTime.fromMillisecondsSinceEpoch((m['at']! as num).toInt()) : null;
  // Once this phone has read a bank mail, a mail without a payment (a statement, an advert) is no news.
  if (since != null && m['result'] == 'ignored') return null;
  if (at == null || (since != null && !at.isAfter(since))) return null;
  return m;
}

/// What the card says under the switch.
enum AskodoxBankMailState {
  /// Switched off.
  off,

  /// The phone has not let ASKODOX read notifications yet (the setup card asks for it).
  noAccess,

  /// No notification of the mail app was seen in the last week: ask about its notification setting. Android does not
  /// tell one app whether another app's notifications are off, so this is never said as a fact.
  quiet,

  /// Notifications come, no bank mail yet.
  waiting,

  /// A bank mail was read.
  heard,
}

AskodoxBankMailState askodoxBankMailState({
  required bool on,
  required bool access,
  required bool heard,
  required int lastSeenMs,
  required DateTime now,
}) {
  if (!on) return AskodoxBankMailState.off;
  if (!access) return AskodoxBankMailState.noAccess;
  final quiet = lastSeenMs <= 0 || now.millisecondsSinceEpoch - lastSeenMs > const Duration(days: 7).inMilliseconds;
  if (quiet) return AskodoxBankMailState.quiet;
  return heard ? AskodoxBankMailState.heard : AskodoxBankMailState.waiting;
}

class AskodoxBankMailCard extends StatelessWidget {
  const AskodoxBankMailCard({
    super.key,
    required this.state,
    required this.app,
    required this.gmail,
    required this.lang,
    required this.onSwitch,
    required this.onNotifications,
    required this.onNotNow,
    required this.askQuiet,
    this.onHow,
    this.onAddAnother,
    this.last,
    this.lastTime = '',
    this.onForwarding,
    this.missed,
    this.missedTime = '',
  });

  /// A bank mail that came but was not read as a payment: said honestly, with the words that reached the phone.
  final Map<String, Object?>? missed;
  final String missedTime;

  final AskodoxBankMailState state;

  /// The mail app's own name (Gmail, Outlook ...).
  final String app;
  final bool gmail;
  final String lang;
  final ValueChanged<bool> onSwitch;

  /// Opens the phone's notification page of the mail app.
  final VoidCallback onNotifications;
  final VoidCallback onNotNow;

  /// False after the person said no to the notification question.
  final bool askQuiet;

  /// "All" inside the mail app, shown in pictures (Gmail) or words.
  final VoidCallback? onHow;
  final VoidCallback? onAddAnother;
  final Map<String, Object?>? last;
  final String lastTime;

  /// Only for a person who already set up forwarding: their page (to see or stop it). New people never see it.
  final VoidCallback? onForwarding;

  String _w(String te, String hi, String en) => lang == 'te' ? te : lang == 'hi' ? hi : en;

  @override
  Widget build(BuildContext context) {
    final on = state != AskodoxBankMailState.off;
    final row = last;
    final big = OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48));
    return Card(
      key: const Key('askodoxMineMailCard'),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Icon(Icons.mark_email_read_outlined),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_w('బ్యాంక్ మెయిల్స్ వినిపించు', 'बैंक मेल सुनाएँ', askodoxWordsFor('Speak bank mails aloud')),
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                Text(on ? _w('ఆన్‌లో ఉంది', 'चालू है', askodoxWordsFor('On')) : _w('ఆఫ్‌లో ఉంది', 'बंद है', askodoxWordsFor('Off')),
                    key: const Key('askodoxMineMailState'),
                    style: TextStyle(fontSize: 14, color: on ? AskodoxLook.good : AskodoxLook.muted)),
              ]),
            ),
            Switch(key: const Key('askodoxMineMailSwitch'), value: on, onChanged: onSwitch),
          ]),
          if (on) ...[
            const SizedBox(height: 8),
            Text(
                _w('ఈ ఫోన్ $app కి వచ్చే బ్యాంక్ మెయిల్స్ మాత్రమే. వేరే మెయిల్స్ చదవదు.',
                    'सिर्फ़ इस फ़ोन के $app में आए बैंक मेल। दूसरे मेल नहीं पढ़े जाते।',
                    askodoxFill('Only bank mails that reach {0} on this phone. Other mails are not read.', [app])),
                style: const TextStyle(fontSize: 14)),
            if (row != null) ...[
              const SizedBox(height: 10),
              Text(
                '${_w('చివరి బ్యాంక్ మెయిల్', 'पिछला बैंक मेल', 'Last bank mail')}: $lastTime\n'
                '${row['amount_paise'] is num ? askodoxRupees(row['amount_paise']) : ''} '
                '${row['direction'] == 'out' ? _w('పోయింది', 'गया', 'went out') : _w('వచ్చింది', 'आया', 'came in')}',
                key: const Key('askodoxMineMailLast'),
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AskodoxLook.good),
              ),
            ],
            if (state == AskodoxBankMailState.noAccess) ...[
              const SizedBox(height: 10),
              Text(
                  _w('ముందు ఫోన్‌లో ASKODOX కి నోటిఫికేషన్ అనుమతి ఇవ్వాలి.', 'पहले फ़ोन में ASKODOX को नोटिफ़िकेशन की अनुमति दें।',
                      askodoxWordsFor('First let ASKODOX read notifications on this phone.')),
                  key: const Key('askodoxMineMailNoAccess'),
                  style: TextStyle(fontSize: 14, color: AskodoxLook.warnText)),
            ],
            if (missed != null) ...[
              const SizedBox(height: 10),
              Text(
                  missed!['result'] == 'account_off'
                      ? _w('$missedTime కి బ్యాంక్ మెయిల్ వచ్చింది. కానీ ఆ ఖాతా "ఖాతాలు" లో ఆఫ్‌లో ఉంది.',
                          '$missedTime पर बैंक मेल आया। पर वह खाता "खाते" में बंद है।',
                          askodoxFill('A bank mail came at {0}, but that account is off under Accounts.', [missedTime]))
                      : _w('$missedTime కి బ్యాంక్ మెయిల్ వచ్చింది. కానీ అందులో పేమెంట్ అర్థం కాలేదు. ఫోన్‌కి చేరిన మాటలు:',
                          '$missedTime पर बैंक मेल आया, पर उसमें पेमेंट समझ नहीं आया। फ़ोन तक पहुँचे शब्द:',
                          askodoxFill('A bank mail came at {0}, but no payment could be read in it. The words that reached the phone:', [missedTime])),
                  key: const Key('askodoxMineMailMissed'),
                  style: TextStyle(fontSize: 14, color: AskodoxLook.warnText)),
              if (missed!['result'] != 'account_off')
                Text('${missed!['title'] ?? ''}: ${missed!['text'] ?? ''}',
                    maxLines: 6, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
            ],
            if (state == AskodoxBankMailState.waiting && missed == null) ...[
              const SizedBox(height: 10),
              Text(
                  _w('$app నోటిఫికేషన్లు వస్తున్నాయి. బ్యాంక్ మెయిల్ ఇంకా రాలేదు.',
                      '$app के नोटिफ़िकेशन आ रहे हैं। बैंक मेल अभी नहीं आया।',
                      askodoxFill('{0} notifications are reaching ASKODOX. No bank mail yet.', [app])),
                  key: const Key('askodoxMineMailWaiting'),
                  style: TextStyle(fontSize: 14, color: AskodoxLook.muted)),
            ],
            if (state == AskodoxBankMailState.quiet && askQuiet) ...[
              const SizedBox(height: 10),
              Text(
                  _w('$app నుంచి ఈ మధ్య నోటిఫికేషన్ రాలేదు. రాకపోతే బ్యాంక్ మెయిల్ వినిపించదు. $app నోటిఫికేషన్ సెట్టింగ్ తెరవనా?',
                      '$app से हाल में कोई नोटिफ़िकेशन नहीं आया। उसके बिना बैंक मेल नहीं सुनाई देगा। $app की नोटिफ़िकेशन सेटिंग खोलूँ?',
                      askodoxFill('No {0} notification came lately. Without it a bank mail cannot be spoken. Open the {1} notification setting?', [app, app])),
                  key: const Key('askodoxMineMailQuiet'),
                  style: const TextStyle(fontSize: 15)),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                    child: FilledButton(
                        key: const Key('askodoxMineMailNotifyYes'),
                        onPressed: onNotifications,
                        child: Text(_w('అవును', 'हाँ', askodoxWordsFor('Yes'))))),
                const SizedBox(width: 8),
                Expanded(
                    child: OutlinedButton(
                        key: const Key('askodoxMineMailNotifyNo'),
                        onPressed: onNotNow,
                        child: Text(_w('కాదు', 'नहीं', askodoxWordsFor('No'))))),
              ]),
            ],
            const SizedBox(height: 10),
            if (onHow != null)
              OutlinedButton(
                  key: const Key('askodoxMineMailHow'),
                  style: big,
                  onPressed: onHow,
                  child: Text(
                      gmail
                          ? _w('Gmail లో "All" ఎలా పెట్టాలి? బొమ్మలు', 'Gmail में "All" कैसे चुनें? तस्वीरें', askodoxWordsFor('How to set "All" in Gmail: pictures'))
                          : _w('మెయిల్ నోటిఫికేషన్ ఎలా ఆన్ చేయాలి?', 'मेल नोटिफ़िकेशन कैसे चालू करें?', askodoxWordsFor('How to switch mail notifications on')),
                      textAlign: TextAlign.center)),
            if (onAddAnother != null) ...[
              const SizedBox(height: 6),
              OutlinedButton(
                  key: const Key('askodoxMineMailAnother'),
                  style: big,
                  onPressed: onAddAnother,
                  child: Text(_w('ఇంకో Gmail కలుపు', 'दूसरा Gmail जोड़ें', askodoxWordsFor('Add another Gmail')), textAlign: TextAlign.center)),
            ],
          ],
          if (onForwarding != null)
            TextButton(
                key: const Key('askodoxMineMailAskodox'),
                onPressed: onForwarding,
                child: Text(
                    _w('మీరు ముందు పెట్టిన ఫార్వర్డింగ్: చూడు / తీసేయి', 'आपका पहले का forwarding: देखें / हटाएँ', // owner 2026-12-20: no ఆపు
                        'The forwarding you set up earlier: see / remove'),
                    textAlign: TextAlign.center)),
        ]),
      ),
    );
  }
}
