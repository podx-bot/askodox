import 'package:flutter/material.dart';

import '../../../config/theme/askodox_look.dart';
import '../data/pos_payment_alerts.dart' show askodoxRupees;

/// Owner 2026-12-16 ("just add it, no API, no forwarding"): bank mails = ONE switch. The phone reads the notification
/// its own mail app shows when a bank mail comes; nothing is typed, connected or forwarded.

const askodoxGmailPackage = 'com.google.android.gm';

/// A payment row that a bank mail's notification made or joined.
bool askodoxRowFromMail(Map<String, Object?> e) {
  if (e['test'] == true || (e['direction'] != 'in' && e['direction'] != 'out')) return false;
  final merged = e['merged_kinds'];
  return e['kind'] == 'email' || (merged is List && merged.contains('email'));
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
  });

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
                Text(_w('బ్యాంక్ మెయిల్స్ వినిపించు', 'बैंक मेल सुनाओ', 'Say bank mails'),
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                Text(on ? _w('ఆన్ లో ఉంది', 'चालू है', 'On') : _w('ఆఫ్ లో ఉంది', 'बंद है', 'Off'),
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
                    'सिर्फ़ इस फ़ोन के $app में आए बैंक मेल। दूसरे मेल नहीं पढ़ता।',
                    'Only bank mails that reach $app on this phone. Other mails are not read.'),
                style: const TextStyle(fontSize: 14)),
            if (row != null) ...[
              const SizedBox(height: 10),
              Text(
                '${_w('చివరి బ్యాంక్ మెయిల్', 'पिछला बैंक मेल', 'Last bank mail')}: $lastTime\n'
                '${row['amount_paise'] is num ? askodoxRupees(row['amount_paise']) : ''} '
                '${row['direction'] == 'out' ? _w('పోయింది', 'गया', 'went out') : _w('వచ్చింది', 'आया', 'came in')}',
                key: const Key('askodoxMineMailLast'),
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AskodoxLook.good),
              ),
            ],
            if (state == AskodoxBankMailState.noAccess) ...[
              const SizedBox(height: 10),
              Text(
                  _w('ముందు ఫోన్‌లో ASKODOX కి నోటిఫికేషన్ అనుమతి ఇవ్వాలి.', 'पहले फ़ोन में ASKODOX को नोटिफ़िकेशन की अनुमति दें।',
                      'First let ASKODOX read notifications on this phone.'),
                  key: const Key('askodoxMineMailNoAccess'),
                  style: const TextStyle(fontSize: 14, color: AskodoxLook.warnText)),
            ],
            if (state == AskodoxBankMailState.waiting) ...[
              const SizedBox(height: 10),
              Text(
                  _w('$app నోటిఫికేషన్లు వస్తున్నాయి. బ్యాంక్ మెయిల్ ఇంకా రాలేదు.',
                      '$app के नोटिफ़िकेशन आ रहे हैं। बैंक मेल अभी नहीं आया।',
                      '$app notifications are reaching ASKODOX. No bank mail yet.'),
                  key: const Key('askodoxMineMailWaiting'),
                  style: const TextStyle(fontSize: 14, color: AskodoxLook.muted)),
            ],
            if (state == AskodoxBankMailState.quiet && askQuiet) ...[
              const SizedBox(height: 10),
              Text(
                  _w('$app నుంచి ఈ మధ్య నోటిఫికేషన్ రాలేదు. రాకపోతే బ్యాంక్ మెయిల్ వినిపించదు. $app నోటిఫికేషన్ సెట్టింగ్ తెరవనా?',
                      '$app से हाल में कोई नोटिफ़िकेशन नहीं आया। उसके बिना बैंक मेल नहीं सुनाई देगा। $app की नोटिफ़िकेशन सेटिंग खोलूँ?',
                      'No $app notification came lately. Without it a bank mail cannot be said. Open the $app notification setting?'),
                  key: const Key('askodoxMineMailQuiet'),
                  style: const TextStyle(fontSize: 15)),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                    child: FilledButton(
                        key: const Key('askodoxMineMailNotifyYes'),
                        onPressed: onNotifications,
                        child: Text(_w('అవును', 'हाँ', 'Yes')))),
                const SizedBox(width: 8),
                Expanded(
                    child: OutlinedButton(
                        key: const Key('askodoxMineMailNotifyNo'),
                        onPressed: onNotNow,
                        child: Text(_w('కాదు', 'नहीं', 'No')))),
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
                          ? _w('Gmail లో "All" ఎలా పెట్టాలి? బొమ్మలు', 'Gmail में "All" कैसे चुनें? चित्र', 'How to set "All" in Gmail: pictures')
                          : _w('మెయిల్ నోటిఫికేషన్ ఎలా ఆన్ చేయాలి?', 'मेल नोटिफ़िकेशन कैसे चालू करें?', 'How to switch mail notifications on'),
                      textAlign: TextAlign.center)),
            if (onAddAnother != null) ...[
              const SizedBox(height: 6),
              OutlinedButton(
                  key: const Key('askodoxMineMailAnother'),
                  style: big,
                  onPressed: onAddAnother,
                  child: Text(_w('ఇంకో Gmail కలుపు', 'दूसरा Gmail जोड़ें', 'Add another Gmail'), textAlign: TextAlign.center)),
            ],
          ],
          if (onForwarding != null)
            TextButton(
                key: const Key('askodoxMineMailAskodox'),
                onPressed: onForwarding,
                child: Text(
                    _w('మీరు ముందు పెట్టిన forwarding: చూడు / ఆపు', 'आपका पहले का forwarding: देखें / रोकें',
                        'The forwarding you set up earlier: see / stop'),
                    textAlign: TextAlign.center)),
        ]),
      ),
    );
  }
}
