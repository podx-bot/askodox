/// PAYMENT VOICE FIRST (owner 2026-12-13, design docs/designs/payment-voice-first/): right after sign-in, BEFORE the
/// "నేను / నా బిజినెస్" introduction, ASKODOX walks the person through the payment voice setup one step at a time --
/// each step spoken, the taps written with the exact button words, three answers only: అవును / సరిచెయ్యి / కాదు
/// (owner 2026-12-20: no ఆపు; సరిచెయ్యి = the step's other way, కాదు = stop for now, nothing lost). Closed testing needs
/// every tester to use the app for 14 days; a phone that speaks every payment does that by itself.
///
/// Pure (no Flutter): the phone's status (`AskodoxPaymentAlertsBridge.status`) + what the person confirmed go in; the
/// steps, the taps and "should Home open it now?" come out.
library;

import '../../core/i18n/app_words.dart';

/// ON in the real app (main.dart): after sign-in the setup opens first; Home re-opens it when it is not done or broke.
/// Widget tests keep it OFF (like the interview flag).
bool askodoxPayVoiceFirstOn = false;

/// ON in the real app (main.dart): every step is SPOKEN ("నాకు చదవడం రాదు" -- owner 2026-12-06). Tests keep it OFF.
bool askodoxPayVoiceFirstSpeaks = false;

/// What this phone remembers about the setup (kept on the phone only).
const askodoxPayVoiceFirstKey = 'askodox.payvoice.first.v1';

/// The steps the phone cannot check, confirmed by the person -- the SAME list the My phone checklist uses
/// (`/me/payments/phone`), so a step done in one place is done in the other.
const askodoxPayVoiceConfirmedKey = 'askodox.mine.payalert.setup.v1';

/// The route of the guided setup (under `/me/payments`, already open in Early Access).
const askodoxPayVoiceFirstRoute = '/me/payments/voice-start';

String askodoxPayVoiceFirstLocation(String next) => '$askodoxPayVoiceFirstRoute?next=${Uri.encodeComponent(next)}';

class AskodoxPayVoiceMemory {
  AskodoxPayVoiceMemory({this.doneAt = 0, this.stoppedAt = 0, this.stops = 0, this.askedDay = '', this.awayAt = 0});

  /// When every main step was done (ms). 0 = never finished.
  int doneAt;

  /// When the person last pressed కాదు (stop for now; ms) and how many times in a row (reset when the setup finishes).
  /// The JSON keys stay `stopped_at` / `stops` so phones keep what they remembered.
  int stoppedAt;
  int stops;

  /// The day ('2026-12-13') Home last opened the setup by itself: at most once a day.
  String askedDay;

  /// When the setup opened one of Android's own pages (ms; 0 = back again). A small phone may close ASKODOX behind it: the
  /// next start then goes on with the setup although it was asked today.
  int awayAt;

  factory AskodoxPayVoiceMemory.fromJson(Object? raw) {
    if (raw is! Map) return AskodoxPayVoiceMemory();
    int n(Object? x) => x is num ? x.toInt() : int.tryParse('$x') ?? 0;
    return AskodoxPayVoiceMemory(
        doneAt: n(raw['done_at']), stoppedAt: n(raw['stopped_at']), stops: n(raw['stops']), askedDay: '${raw['asked_day'] ?? ''}',
        awayAt: n(raw['away_at']));
  }

  Map<String, Object?> toJson() =>
      {'done_at': doneAt, 'stopped_at': stoppedAt, 'stops': stops, 'asked_day': askedDay, if (awayAt > 0) 'away_at': awayAt};
}

String askodoxPayVoiceDay(DateTime t) =>
    '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

class AskodoxPayVoiceStep {
  const AskodoxPayVoiceStep(this.id, {required this.done});

  /// `on` | `access` | `battery` | `autostart` | `sound`
  final String id;
  final bool done;
}

/// The main steps: without them no payment is ever spoken. A finished setup whose main step broke is asked again.
const askodoxPayVoiceMainSteps = {'on', 'access', 'battery'};

/// Not an Android phone with the payment-alert listener (web, iPhone, a test): nothing to set up.
bool askodoxPayVoiceUnavailable(Map<String, Object?> status) => status['unavailable'] == true;

/// The steps THIS phone needs, in order. Steps the phone can check come from [status]; `autostart` and `sound` are
/// done once the person did them ([confirmed]).
List<AskodoxPayVoiceStep> askodoxPayVoiceSteps(Map<String, Object?> status, {Set<String> confirmed = const {}}) {
  if (askodoxPayVoiceUnavailable(status)) return const [];
  return [
    // The phone already speaks payments -- its own (My phone) or a shop's (owner / staff phone).
    AskodoxPayVoiceStep('on', done: status['personalEnabled'] == true || status['enabled'] == true),
    // A build without the listener (never on Play) cannot be asked for it.
    if (status['listenerDeclared'] != false) AskodoxPayVoiceStep('access', done: status['listenerAllowed'] == true),
    // An older app that does not answer this key never blocks the person.
    AskodoxPayVoiceStep('battery', done: status['batteryUnrestricted'] != false),
    // Only makers that have their own Autostart page (Xiaomi, Vivo, Oppo, Realme ...).
    if (status['autostartPage'] == true) AskodoxPayVoiceStep('autostart', done: confirmed.contains('autostart')),
    AskodoxPayVoiceStep('sound', done: confirmed.contains('sound')),
  ];
}

/// The step to show now: the first unfinished one the person did not put off (సరిచెయ్యి: "this one later") in this
/// visit.
AskodoxPayVoiceStep? askodoxPayVoiceNext(List<AskodoxPayVoiceStep> steps, Set<String> putOff) {
  for (final s in steps) {
    if (!s.done && !putOff.contains(s.id)) return s;
  }
  return null;
}

bool askodoxPayVoiceMainDone(List<AskodoxPayVoiceStep> steps) =>
    steps.where((s) => askodoxPayVoiceMainSteps.contains(s.id)).every((s) => s.done);

/// Why Home should open the setup now: `first` (never finished), `broken` (finished once, a main step is off again),
/// or null (leave the person alone).
///
/// - at most once a day ([AskodoxPayVoiceMemory.askedDay]);
/// - కాదు = not again that day; కాదు 3 times in a row = once a week (never nagging);
/// - finished and healthy = never (a missing sound test or Autostart alone does not re-open it);
/// - switched OFF by the person ([offByHand], or the one sound switch) = never: OFF means OFF (owner 2026-12-14);
/// - [ordinaryStart] (the app was opened; nobody signed in just now): only when a MAIN step is missing, and never on a
///   phone that only HEARS a shop ([hearsShopOnly]): it needs no setup at all (owner 2026-11-18, 2026-11-20).
String? askodoxPayVoiceShouldOpen(Map<String, Object?> status, AskodoxPayVoiceMemory memory, DateTime now,
    {Set<String> confirmed = const {}, bool ordinaryStart = false, bool hearsShopOnly = false, bool offByHand = false}) {
  final steps = askodoxPayVoiceSteps(status, confirmed: confirmed);
  if (steps.isEmpty) return null;
  if (status['error'] != null) return null; // the phone did not answer: never guess
  if (offByHand || status['soundOn'] == false) return null;
  if (ordinaryStart && hearsShopOnly && status['personalEnabled'] != true) return null;
  final mainDone = askodoxPayVoiceMainDone(steps);
  final String reason;
  if (memory.doneAt > 0) {
    if (mainDone) return null;
    reason = 'broken';
  } else {
    if (ordinaryStart ? mainDone : steps.every((s) => s.done)) return null;
    reason = 'first';
  }
  final away = now.difference(DateTime.fromMillisecondsSinceEpoch(memory.awayAt));
  final goesOn = memory.awayAt > 0 && !away.isNegative && away < const Duration(minutes: 30);
  if (memory.askedDay == askodoxPayVoiceDay(now) && !goesOn) return null;
  if (memory.stoppedAt > 0) {
    final since = now.difference(DateTime.fromMillisecondsSinceEpoch(memory.stoppedAt));
    if (memory.stops >= 3 && since < const Duration(days: 7)) return null;
    if (since < const Duration(hours: 12)) return null;
  }
  return reason;
}

/// The phone maker's family -- the settings pages differ on every brand.
String askodoxPayVoiceMaker(String maker) {
  final m = maker.toLowerCase();
  if (m.contains('samsung')) return 'samsung';
  if (m.contains('xiaomi') || m.contains('redmi') || m.contains('poco')) return 'xiaomi';
  if (m.contains('vivo') || m.contains('iqoo')) return 'vivo';
  if (m.contains('oppo') || m.contains('realme') || m.contains('oneplus')) return 'oppo';
  return 'other'; // Motorola, Pixel, Nokia, Lava, Infinix, Tecno, Nothing ... (Android's own pages)
}

/// The question at the top of a step.
String askodoxPayVoiceTitle(String step, {required bool te, String reason = 'first'}) => switch (step) {
      'on' => reason == 'broken'
          ? (askodoxWords(te, 'పేమెంట్ వాయిస్ ఆగిపోయింది. మళ్లీ ఆన్ చేద్దామా?', 'Payment voice stopped. Switch it on again?'))
          : (askodoxWords(te, 'డబ్బు వచ్చిన వెంటనే ఫోన్ గట్టిగా చెప్పాలా?', 'Should the phone say it aloud the moment money comes?')),
      'access' => askodoxWords(te, 'పేమెంట్ మెసేజ్ చదివే అనుమతి ఇద్దాం', 'Let ASKODOX read payment messages'),
      'battery' => askodoxWords(te, 'ఫోన్ ASKODOX ను నిద్రపుచ్చకుండా చేద్దాం', 'Stop the phone from putting ASKODOX to sleep'),
      'autostart' => askodoxWords(te, 'ఫోన్ ఆన్ అవగానే ASKODOX కూడా మొదలవ్వాలి', 'ASKODOX must start when the phone starts'),
      'grey' => askodoxWords(te, 'ASKODOX స్విచ్ నొక్కలేకపోతున్నారా?', 'Can\'t switch ASKODOX on?'),
      _ => askodoxWords(te, 'ఒక టెస్ట్ పేమెంట్ విందాం', 'Let\'s hear a test payment'),
    };

/// Why it matters, in one line.
String askodoxPayVoiceWhy(String step, {required bool te}) => switch (step) {
      'on' => askodoxWords(te, 'మీ ఫోన్‌లో ఉన్న PhonePe, Google Pay, Paytm, బ్యాంక్ యాప్‌లు, SMS అన్నీ ASKODOX చేర్చుకుంటుంది. ఏ బ్యాంక్ అయినా సరే.', 'ASKODOX adds every PhonePe, Google Pay, Paytm, bank app and SMS on this phone. Any bank works.'),
      'access' => askodoxWords(te, 'పేమెంట్ యాప్, బ్యాంక్ SMS నోటిఫికేషన్‌లో డబ్బు, పేరు మాత్రమే చదువుతుంది. మీ మెసేజ్‌లు ఎవరికీ వెళ్లవు.', 'Only the amount and name in payment app / bank SMS notifications are read. Your messages go nowhere.'),
      'battery' => askodoxWords(te, 'లేకపోతే కొంతసేపటికి ఫోన్ ASKODOX ను నిద్రపుచ్చుతుంది, పేమెంట్ చెప్పదు.', 'Otherwise the phone puts ASKODOX to sleep after a while and payments are not spoken.'),
      'autostart' => askodoxWords(te, 'మీ ఫోన్ కంపెనీ (Xiaomi, Vivo, Oppo లాంటివి) దీన్ని వేరుగా అడుగుతుంది.', 'Your phone\'s maker (Xiaomi, Vivo, Oppo ...) asks for this separately.'),
      'grey' => askodoxWords(te, 'కొన్ని Android 13+ ఫోన్లలో స్విచ్ బూడిద రంగులో ఉండి నొక్కనివ్వదు. ఇలా తెరవచ్చు.', 'On some Android 13+ phones the switch is grey and will not turn on. This opens it.'),
      _ => askodoxWords(te, 'వాల్యూమ్ సరిగ్గా ఉందో చూద్దాం.', 'Let\'s check the volume is right.'),
    };

/// The taps, ONE per line, with the exact words the phone shows (owner 2026-12-12: "each tap its own numbered step with
/// the exact button name"). The first tap is always ASKODOX's own అవును, which opens the right page.
/// [direct] = this phone opens ASKODOX's own page with ONE switch (Android 11+), not the list of every app.
List<String> askodoxPayVoiceTaps(String step, {required String maker, required bool te, bool direct = false}) {
  final family = askodoxPayVoiceMaker(maker);
  final yes = askodoxWords(te, 'కింద "అవును" నొక్కండి', 'Tap "Yes" below');
  final back = askodoxWords(te, 'ఫోన్ "Back" (←) నొక్కి ASKODOX కి రండి', 'Press the phone\'s "Back" (←) to come back to ASKODOX');
  switch (step) {
    case 'on':
      return [askodoxWords(te, 'కింద "అవును" నొక్కండి. మిగతాది ASKODOX చేస్తుంది.', 'Tap "Yes" below. ASKODOX does the rest.')];
    case 'access':
      if (direct) {
        return [
          te ? '$yes (ASKODOX స్విచ్ ఉన్న పేజీ నేరుగా తెరుచుకుంటుంది)' : askodoxFill("{0} (the page with ASKODOX's own switch opens)", [yes]),
          askodoxWords(te, '"Allow notification access" స్విచ్ ఆన్ చేయండి', 'Switch "Allow notification access" on'),
          askodoxWords(te, 'ఒక బాక్స్ వస్తుంది. "Allow" లేదా "OK" నొక్కండి', 'A box comes up. Tap "Allow" or "OK"'),
          askodoxWords(te, 'ASKODOX దానంతట అదే తిరిగి వస్తుంది. రాకపోతే ఫోన్ "Back" (←) నొక్కండి', 'ASKODOX comes back by itself. If not, press the phone\'s "Back" (←)'),
        ];
      }
      // Xiaomi / Vivo / Oppo families show a switch beside each app; Samsung and Android's own page open the app first.
      final listWithSwitch = family == 'xiaomi' || family == 'vivo' || family == 'oppo';
      return [
        te ? '$yes ("Notification access" పేజీ తెరుచుకుంటుంది)' : askodoxFill('{0} (the "Notification access" page opens)', [yes]),
        if (listWithSwitch) ...[
          askodoxWords(te, 'లిస్ట్‌లో "ASKODOX" పక్కన ఉన్న స్విచ్ నొక్కండి', 'Tap the switch beside "ASKODOX" in the list'),
          if (family == 'xiaomi')
            askodoxWords(te, 'హెచ్చరిక వస్తే కొన్ని సెకన్లు ఆగి "OK" నొక్కండి', 'If a warning comes, wait a few seconds and tap "OK"')
          else
            askodoxWords(te, '"Allow" నొక్కండి', 'Tap "Allow"'),
        ] else ...[
          askodoxWords(te, 'లిస్ట్‌లో "ASKODOX" నొక్కండి', 'Tap "ASKODOX" in the list'),
          askodoxWords(te, '"Allow notification access" స్విచ్ ఆన్ చేయండి', 'Switch "Allow notification access" on'),
          askodoxWords(te, '"Allow" నొక్కండి', 'Tap "Allow"'),
        ],
        back,
      ];
    case 'battery':
      final page = switch (family) {
        'samsung' => askodoxWords(te, '"Battery" → "Unrestricted" ఎంచుకోండి', 'Choose "Battery" → "Unrestricted"'),
        'xiaomi' => askodoxWords(te, '"Battery saver" → "No restrictions" ఎంచుకోండి', 'Choose "Battery saver" → "No restrictions"'),
        'vivo' => askodoxWords(te, '"Battery" → "Allow high background power consumption" ఆన్ చేయండి', 'Switch on "Battery" → "Allow high background power consumption"'),
        'oppo' => askodoxWords(te, '"Battery usage" → "Allow background activity" ఆన్ చేయండి', 'Switch on "Battery usage" → "Allow background activity"'),
        _ => askodoxWords(te, '"ASKODOX" → "Unrestricted" / "Don\'t optimise" ఎంచుకోండి', 'Choose "ASKODOX" → "Unrestricted" / "Don\'t optimise"'),
      };
      return [
        yes,
        askodoxWords(te, 'చిన్న బాక్స్ వస్తే "Allow" నొక్కండి. అంతే.', 'If a small box comes, tap "Allow". That is all.'),
        te ? 'బాక్స్ కాకుండా పేజీ వస్తే: $page' : askodoxFill('If a page opens instead: {0}', [page]),
        back,
      ];
    case 'autostart':
      return [
        yes,
        askodoxWords(te, 'లిస్ట్‌లో "ASKODOX" స్విచ్ ఆన్ చేయండి', 'Switch "ASKODOX" on in the list'),
        askodoxWords(te, 'PhonePe, Google Pay, Paytm, మీ బ్యాంక్ యాప్, Messages స్విచ్‌లు కూడా ఆన్ చేయండి', 'Also switch on PhonePe, Google Pay, Paytm, your bank app and Messages'),
        back,
      ];
    case 'grey':
      return [
        yes,
        askodoxWords(te, 'పైన కుడివైపు "⋮" నొక్కండి', 'Tap "⋮" at the top right'),
        askodoxWords(te, '"Allow restricted settings" నొక్కండి', 'Tap "Allow restricted settings"'),
        back,
        askodoxWords(te, 'తర్వాత మళ్ళీ అనుమతి స్టెప్‌లో "అవును" నొక్కండి', 'Then tap "Yes" again on the permission step'),
      ];
    default:
      return [
        te ? '$yes. "100 రూపాయలు అందాయి" అని వినిపిస్తుంది.' : askodoxFill('{0}. You will hear "100 rupees received".', [yes]),
        askodoxWords(te, 'వినిపించిందా? "అవును" నొక్కండి. వినిపించకపోతే "సరిచెయ్యి"', 'Did you hear it? Tap "Yes". If not, tap "Change"'),
      ];
  }
}

/// What a person can do when the test voice was not heard (shown and spoken after సరిచెయ్యి).
List<String> askodoxPayVoiceNotHeardTaps({required bool te}) => [
      askodoxWords(te, 'ఫోన్ పక్కన ఉన్న వాల్యూమ్ "+" బటన్ నొక్కి "Media" వాల్యూమ్ పెంచండి', 'Press the volume "+" button to raise the "Media" volume'),
      askodoxWords(te, 'బ్లూటూత్ స్పీకర్ / ఇయర్‌ఫోన్ కలిపి ఉంటే అక్కడ వస్తుంది — తీసేయండి', 'The sound goes to the connected Bluetooth speaker / earphone — disconnect it'),
      askodoxWords(te, 'మళ్లీ "అవును" నొక్కండి', 'Tap "Yes" again'),
    ];

/// సరిచెయ్యి on a step = the step's other way: pick the apps by hand (My phone page), the grey-switch way for the
/// permission (or back to the usual page), the battery setting in App info, raise the volume first, or (Autostart, which
/// the phone cannot check) "this one later".
String askodoxPayVoiceEditLabel(String step, {required bool te, bool grey = false}) => switch (step) {
      'on' => askodoxWords(te, 'సరిచెయ్యి: యాప్‌లు నేనే ఎంచుకుంటా', 'Change: I pick the apps'),
      'access' => grey
          ? (askodoxWords(te, 'సరిచెయ్యి: మామూలు అనుమతి పేజీ', 'Change: the usual permission page'))
          : (askodoxWords(te, 'సరిచెయ్యి: స్విచ్ నొక్కలేకపోతున్నా', 'Change: the switch will not turn on')),
      'battery' => askodoxWords(te, 'సరిచెయ్యి: App info లో చేస్తా', 'Change: do it in App info'),
      'sound' => askodoxWords(te, 'సరిచెయ్యి: ముందు వాల్యూమ్ పెంచుతా', 'Change: raise the volume first'),
      _ => askodoxWords(te, 'సరిచెయ్యి: ఇది తర్వాత', 'Change: this one later'),
    };

/// The one line ASKODOX says for a step: the question, why, then the taps.
String askodoxPayVoiceSpoken(String step, {required String maker, required bool te, String reason = 'first', bool direct = false}) {
  final taps = askodoxPayVoiceTaps(step, maker: maker, te: te, direct: direct);
  final numbered = [for (var i = 0; i < taps.length; i++) '${i + 1}. ${taps[i]}.'];
  return [askodoxPayVoiceTitle(step, te: te, reason: reason), askodoxPayVoiceWhy(step, te: te), ...numbered].join(' ');
}
