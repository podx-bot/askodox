import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../core/providers/backend_providers.dart';
import '../../money_home/pay_voice_first_logic.dart' show AskodoxPayVoiceMemory;
import '../../money_home/pay_voice_memory.dart';
import '../data/pos_payment_alerts.dart';
import '../data/pos_repository.dart';
import '../../../core/i18n/app_words.dart';
import '../../../shared/widgets/card_away.dart';

/// Why this phone would stay silent for a payment (owner 2026-11-16: the app must SAY it, not stay quiet).
enum AskodoxAlertHealth { unknown, ok, off, needsAccess, noListener, noApps, noVoice }

/// Pure decision (unit tested): [status] is the native status map, [mineEnabled] / [mineApps] the "My phone" switch
/// and its app list. A phone that listens for a shop (status `enabled`) counts as on.
AskodoxAlertHealth askodoxAlertHealthOf(Map<String, Object?> status, {required bool mineEnabled, required int mineApps}) {
  if (status['unavailable'] == true || status['error'] != null) return AskodoxAlertHealth.unknown; // not a phone
  final shopOn = status['enabled'] == true;
  if (!mineEnabled && !shopOn) return AskodoxAlertHealth.off;
  if (status['listenerDeclared'] != true) return AskodoxAlertHealth.noListener;
  if (status['listenerAllowed'] != true) return AskodoxAlertHealth.needsAccess;
  if (mineEnabled && !shopOn && mineApps == 0) return AskodoxAlertHealth.noApps;
  if (status['ttsReady'] == false || status['ttsLanguageOk'] == false) return AskodoxAlertHealth.noVoice;
  return AskodoxAlertHealth.ok;
}

/// Owner 2026-11-18: a phone that only HEARS the shop's payments (waiter, kitchen ...) needs no notification access
/// or payment-app choice; only its voice / switch matter (`askodoxPayAlertHearOnlyKey`, saved by the shop alert page).
/// [joined] = the phone joined its shop's voice by itself (`askodoxPayAlertJoinedKey`): it speaks the shop's payments
/// although nothing is switched on here, so it is never told that its sound is off.
AskodoxAlertHealth askodoxHearOnlyHealth(AskodoxAlertHealth h,
    {required bool hearOnly, required bool mineEnabled, bool joined = false}) {
  if (mineEnabled || !(hearOnly || joined)) return h;
  return switch (h) {
    AskodoxAlertHealth.needsAccess || AskodoxAlertHealth.noApps || AskodoxAlertHealth.noListener => AskodoxAlertHealth.ok,
    AskodoxAlertHealth.off when joined => AskodoxAlertHealth.ok,
    _ => h,
  };
}

/// What the server is told. A staff phone that joined its shop by itself DOES speak although nothing is switched on in it:
/// it used to be reported 'off', and the owner's page said that its payment sound is off.
AskodoxAlertHealth askodoxAlertHealthToTell(AskodoxAlertHealth raw, Map<String, Object?> status,
    {required bool joined, required bool mineEnabled}) {
  if (raw != AskodoxAlertHealth.off || !joined || mineEnabled || status['soundOn'] == false) return raw;
  return status['ttsReady'] == false || status['ttsLanguageOk'] == false ? AskodoxAlertHealth.noVoice : AskodoxAlertHealth.ok;
}

/// The server's word for a health state (`pos_payment_alerts.HEALTH_STATES`).
String askodoxAlertHealthWire(AskodoxAlertHealth h) => switch (h) {
      AskodoxAlertHealth.ok => 'ok',
      AskodoxAlertHealth.off => 'off',
      AskodoxAlertHealth.needsAccess => 'needs_access',
      AskodoxAlertHealth.noListener => 'no_listener',
      AskodoxAlertHealth.noApps => 'no_apps',
      AskodoxAlertHealth.noVoice => 'no_voice',
      AskodoxAlertHealth.unknown => 'unknown',
    };

/// How long a dismissed warning stays hidden: the "never turned on" nudge is quiet for a week, a broken setup
/// (switched on but one part missing) comes back after a day.
Duration askodoxAlertSnooze(AskodoxAlertHealth h) => h == AskodoxAlertHealth.off ? const Duration(days: 7) : const Duration(days: 1);

String askodoxAlertHealthText(AskodoxAlertHealth h, bool te) => switch (h) {
      AskodoxAlertHealth.off => askodoxWords(te, 'ఈ ఫోన్‌లో పేమెంట్ సౌండ్ ఆఫ్‌లో ఉంది. ఒక్క నొక్కుతో ఆన్ చేయండి.', 'Payment voice is off on this phone. Turn it on in one tap.'),
      AskodoxAlertHealth.needsAccess => askodoxWords(te, 'పేమెంట్ సౌండ్ రావడానికి నోటిఫికేషన్ యాక్సెస్ ఇవ్వాలి. ఇప్పుడు ఇవ్వండి.', 'Payment voice needs notification access. Allow it now.'),
      AskodoxAlertHealth.noListener => askodoxWords(te, 'ఈ యాప్ వెర్షన్ నోటిఫికేషన్లు చదవలేదు. Play Store నుంచి అప్‌డేట్ చేయండి.', 'This app version cannot read payment notifications. Update it from Play Store.'),
      AskodoxAlertHealth.noApps => askodoxWords(te, 'చదవడానికి ఏ పేమెంట్ / SMS యాప్ ఎంచుకోలేదు. ఎంచుకోండి.', 'No payment / SMS app is chosen to listen to. Choose them.'),
      AskodoxAlertHealth.noVoice => askodoxWords(te, 'ఈ ఫోన్‌లో మాట్లాడే వాయిస్ (Text-to-speech) సిద్ధంగా లేదు. సరిచేయండి.', 'The phone voice (text-to-speech) is not ready. Fix it.'),
      _ => '',
    };

/// What the phone says about its own payment alerts. Also hands the native listener the CURRENT settings (token,
/// server address) at every app start, so a phone that set "My phone" up once keeps working without opening the page.
final askodoxPaymentAlertHealthProvider = FutureProvider.autoDispose<AskodoxAlertHealth>((ref) async {
  final bridge = ref.read(askodoxPaymentAlertsBridgeProvider);
  final (signedIn, token) = ref.watch(authSessionProvider.select((s) => (s.user != null, s.tokenPlaceholder ?? '')));
  // At an ordinary start the saved person is back before the token is: read again the moment it comes. Without it the
  // listener would be handed an empty sign-in, and nobody could tell a shop's staff phone from one that is off.
  if (signedIn && token.isEmpty) return AskodoxAlertHealth.unknown;
  await askodoxStaffVoicesJoining?.timeout(const Duration(seconds: 4), onTimeout: () => 0);
  final mine = await AskodoxMyPhoneAlerts.load();
  if (mine.setupDone) {
    try {
      var base = '';
      try {
        base = ref.read(appConfigProvider).apiBaseUrl?.toString() ?? '';
      } catch (_) {}
      await bridge.configurePersonal(
          mine.nativeConfig(baseUrl: base, token: signedIn ? token : '', autoDues: await mine.autoBillDues(bridge)));
    } catch (_) {}
  }
  final status = await bridge.status();
  final raw = askodoxAlertHealthOf(status, mineEnabled: mine.enabled, mineApps: mine.readApps.length);
  var hearOnly = false;
  var joined = false;
  var memory = AskodoxPayVoiceMemory();
  try {
    final prefs = await SharedPreferences.getInstance();
    memory = askodoxPayVoiceRemembered(prefs);
    hearOnly = prefs.getBool(askodoxPayAlertHearOnlyKey) ?? false;
    joined = prefs.getBool(askodoxPayAlertJoinedKey) ?? false;
  } catch (_) {}
  var health = askodoxHearOnlyHealth(raw, hearOnly: hearOnly, joined: joined, mineEnabled: mine.enabled);
  // OFF means OFF: never nagged.
  if (health == AskodoxAlertHealth.off && askodoxPayVoiceOffByHand(mine, memory, status)) health = AskodoxAlertHealth.ok;
  // Tell the shop how this phone is (owner's phone status); best effort, never blocks Home.
  if (health != AskodoxAlertHealth.unknown) {
    try {
      final key = await askodoxPaymentAlertInstallKey();
      final sound = status['soundOn'];
      await ref
          .read(askodoxPosRepositoryProvider)
          .paymentAlertHeartbeat(key,
              askodoxAlertHealthWire(askodoxAlertHealthToTell(raw, status, joined: joined, mineEnabled: mine.enabled)),
              sound: sound is bool ? sound : null);
    } catch (_) {}
  }
  return health;
});

/// One red / amber strip at the top of Home: says what is missing and opens the ONE page that fixes it.
class AskodoxPaymentAlertBanner extends ConsumerStatefulWidget {
  const AskodoxPaymentAlertBanner({super.key});

  @override
  ConsumerState<AskodoxPaymentAlertBanner> createState() => _AskodoxPaymentAlertBannerState();
}

class _AskodoxPaymentAlertBannerState extends ConsumerState<AskodoxPaymentAlertBanner> {
  bool _hidden = false;
  bool _checked = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final until = prefs.getInt(askodoxPayAlertSnoozeKey) ?? 0;
      if (mounted) setState(() => _hidden = DateTime.now().millisecondsSinceEpoch < until);
    } catch (_) {}
    if (mounted) setState(() => _checked = true);
  }

  Future<void> _dismiss(AskodoxAlertHealth h) async {
    setState(() => _hidden = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime.now();
      if (h == AskodoxAlertHealth.off || h == AskodoxAlertHealth.needsAccess) {
        await askodoxPayVoiceSaidNo(prefs, now, strip: askodoxAlertSnooze(h)); // the setup asks the same thing: one no
      } else {
        await prefs.setInt(askodoxPayAlertSnoozeKey, now.add(askodoxAlertSnooze(h)).millisecondsSinceEpoch);
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = ref.watch(authSessionProvider).user != null;
    if (!signedIn) return const SizedBox.shrink();
    // Read also while the strip is put away: it hands the listener the fresh sign-in and tells the server how this phone is.
    final health = ref.watch(askodoxPaymentAlertHealthProvider).valueOrNull ?? AskodoxAlertHealth.unknown;
    if (!_checked || _hidden) return const SizedBox.shrink();
    if (health == AskodoxAlertHealth.ok || health == AskodoxAlertHealth.unknown) return const SizedBox.shrink();
    final te = Localizations.localeOf(context).languageCode == 'te';
    final broken = health != AskodoxAlertHealth.off;
    if (broken) return _strip(health, te);
    // Only "never turned on" can be taken away for good; a broken alert is a live fault and always says so.
    return AskodoxCardAway(
        id: 'payment-voice-off', te: te, onAway: () => unawaited(_dismiss(health)), builder: (context, away) => _strip(health, te, away: away));
  }

  Widget _strip(AskodoxAlertHealth health, bool te, {Widget? away}) {
    final broken = health != AskodoxAlertHealth.off;
    return Material(
      key: const Key('askodoxPaymentAlertBanner'),
      color: broken ? AskodoxLook.adapt(const Color(0xFFEADEDE)) : AskodoxLook.adapt(const Color(0xFFF9F3DB)),
      child: InkWell(
        onTap: () => context.push('/me/payments/phone'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          child: Row(children: [
            Icon(broken ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                color: broken ? AskodoxLook.adapt(const Color(0xFFCF2C17)) : AskodoxLook.adapt(const Color(0xFFC15315)), size: 20),
            const SizedBox(width: 8),
            Expanded(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(askodoxAlertHealthText(health, te),
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AskodoxLook.adapt(const Color(0xFF2B1A0B)))),
              if (away != null) away,
            ])),
            TextButton(
                key: const Key('askodoxPaymentAlertBannerFix'),
                onPressed: () => context.push('/me/payments/phone'),
                child: Text(askodoxWords(te, 'సరిచేయి', 'Fix'))),
            IconButton(
                key: const Key('askodoxPaymentAlertBannerClose'),
                tooltip: askodoxWords(te, 'తర్వాత', 'Later'),
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: () => _dismiss(health)),
          ]),
        ),
      ),
    );
  }
}
