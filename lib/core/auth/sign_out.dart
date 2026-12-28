import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../flags/early_access.dart';

import '../../features/pos/data/payment_history_keep.dart';
import '../../features/pos/data/pos_payment_alerts.dart';
import '../../services/push_registration.dart';
import '../api/api_client.dart';
import '../api/api_models.dart';
import '../providers/backend_providers.dart';
import 'app_restart.dart';
import 'phone_auth.dart';
import '../startup/startup_hint.dart';
import '../../config/theme/askodox_look.dart';
import '../../config/theme/askodox_new_look.dart' show askodoxResetNewLook;
import '../../core/i18n/app_words.dart';

/// Sign-out: ONE flow for Profile -> Settings & Privacy and the side menu.
///
/// 1. the server revokes THIS session and unlinks this phone's push token
///    (POST /api/me/logout) -- nothing on the server is deleted;
/// 2. this phone deletes its FCM token and signs out of Firebase;
/// 3. everything stored on the phone for this account is put away (see
///    [askodoxAccountScopedKeys]) so the next person who signs in sees none
///    of it -- and it comes back when the same account signs in again;
/// 4. the app restarts with fresh state on the welcome / sign-in screen, so
///    Back cannot reopen an authenticated screen.

/// Phone-side data that belongs to the signed-in account. Device settings
/// (language, voice, companion, location in use, flags) stay.
const askodoxAccountScopedKeys = <String>[
  'askodox.auth.token',
  'askodox.earlyaccess.full.v1', // Early Access: staff view + pages the interview opened (owner 2026-12-09)
  'askodox.earlyaccess.unlocked.v1',
  'askodox.newlook.may.v1', // the new look: may this account have it, and its own choice (owner 2026-12-27)
  'askodox.newlook.old.v1',
  'askodox.newlook.asks.v1', // Home's asks answered కాదు today
  'askodox.earlyaccess.card.stop.v1',
  'askodox.clip.ai.v1', // "look at my videos": his own yes, never the next account's
  'askodox.live.ai.v1', // live camera: may pictures go to the AI, and which things this shop has (owner 2026-12-27)
  'askodox.live.places.v1',
  'askodox.live.ai.v2', // one screen (owner 2026-12-28): his yes for the pictures, what happened, what he told the camera last
  'askodox.live.moments.v1',
  'askodox.live.orders.v1',
  'askodox.todayboard.v1', // today board: month target said yes to, savings jar (owner 2026-12-19)
  'askodox.ondc.address.v1', // ONDC order: the delivery address typed once (owner 2026-12-19)
  'askodox.buddy.v1', // the talking friend: animal, name, belly, last payment cheer, hello (owner 2026-12-12)
  'askodox.guide.help.v1', // guide help kinds, pages stopped, the new-account question (owner 2026-12-14)
  'askodox.onboarding.complete',
  'askodox.profile.mobile',
  'askodox.profile.name',
  'askodox.local.session',
  'askodox.local.buyerPreferences',
  'askodox.local.savedLocations',
  'askodox.local.watchlist',
  'askodox.local.alertPreferences',
  'askodox.local.recentSearches',
  'askodox.local.sellerDrafts',
  'askodox.saved_options.v1',
  'askodox.devices.local.v1',
  'askodox.pos.queue.v1',
  'askodox.pos.series.v1',
  'askodox.pos.device.v1',
  'askodox.pos.printer.v1',
  'askodox.delivery.apps.v1', // the outside delivery app used last (owner 2026-12-17)
  'askodox.fastbill.held.v1', // bills made, not yet with the server
  'askodox.fastbill.usual.v1', // the bills made most often, per shop (owner 2026-12-16)
  'askodox.roles.v1',
  'askodox.chat.pins.v1',
  'askodox.chat.pins.folded.v1',
  'askodox.pageuse.v1',
  'askodox.chatstars.v1',
  'askodox.layout.v1',
  'askodox.notifications.v1',
  'askodox.updates.seen.v1',
  'askodox.conversation_current.v1',
  'askodox.conversation_archive.v1',
  'askodox.active_universal_deal.v1',
  'askodox.active_conversation_turns.v1',
  'askodox.greeting.seen_before',
  'askodox.work_mode.v1',
  'askodox.workout.v1',
  'askodox.yield.v1',
  'askodox.livestock.v1',
  'askodox.shopplace.seen.v1', // where this person's bills were made, until the shop has its place (owner 2026-12-27)
  'askodox.stocksetup.v1',
  'askodox.vault.v1',
  'askodox.closing.v1',
  'askodox.kitchen.v1',
  'askodox.cashcount.v1',
  'askodox.shopcam.v1',
  // camera eyes (owner 2026-12-10): pairing key, camera-phone setup, the owner's book
  'askodox.eyes.key.v1',
  'askodox.eyes.phone.v1',
  'askodox.eyes.book.v1',
  // front + back camera (owner 2026-12-11): the lens ids and sizes, when both-at-once last failed
  'askodox.eyes.dual.v1',
  'askodox.bizstory.v1',
  'askodox.contactpref.v1',
  // Owner 2026-11-23 (Lite step 3): questions kept while there was no net.
  'askodox.offline_questions.v1',
  // Owner 2026-11-22: the person's own Money screens (folders, order, hidden pages) and the shop in view.
  'askodox.money.layout.v1.buyer',
  'askodox.money.layout.v1.seller',
  'askodox.money.layout.v1.buyer.side',
  'askodox.money.layout.v1.seller.side',
  'askodox.money.shop.v1',
  'askodox.teach.v1', // the explaining cards this person has read or taken away (owner 2026-12-29)
  'askodox.talk.rules.v1',
  'askodox.greeting.last_text',
  'askodox.greeting.last_at',
  'askodox.recent_locations.v1',
  // Payments (owner 2026-12-16: history must survive a sign-out): own app / account choices, put-away rows, shop settings
  askodoxMyPhoneAlertsKey,
  askodoxPayRowsKey,
  askodoxPayShopConfigKey,
  // Owner 2026-12-27 round: another number on this phone was treated as already asked about the payment voice.
  ...askodoxPayVoiceAccountKeys,
];

/// Keys that only make sense for the session itself (never stashed).
const _sessionOnlyKeys = {'askodox.auth.token', 'askodox.onboarding.complete', 'askodox.local.session'};

const _stashIndex = 'askodox.stash.accounts';
const _maxStashedAccounts = 3;

String _stashKey(String account, String key) => 'askodox.stash.$account.$key';

/// Moves this account's phone-side data out of the way (kept on this phone
/// for at most [_maxStashedAccounts] accounts) and clears it.
Future<void> askodoxStashAccountData(SharedPreferences prefs, String? account) async {
  final id = (account ?? '').trim();
  if (id.isNotEmpty) {
    for (final key in askodoxAccountScopedKeys) {
      if (_sessionOnlyKeys.contains(key) || !prefs.containsKey(key)) continue;
      final value = prefs.get(key);
      final target = _stashKey(id, key);
      if (value is String) {
        await prefs.setString(target, value);
      } else if (value is bool) {
        await prefs.setBool(target, value);
      } else if (value is int) {
        await prefs.setInt(target, value);
      } else if (value is double) {
        await prefs.setDouble(target, value);
      } else if (value is List) {
        await prefs.setStringList(target, value.map((e) => '$e').toList());
      }
    }
    final accounts = [...(prefs.getStringList(_stashIndex) ?? const <String>[])]..remove(id);
    accounts.add(id);
    while (accounts.length > _maxStashedAccounts) {
      final dropped = accounts.removeAt(0);
      for (final key in prefs.getKeys().where((k) => k.startsWith('askodox.stash.$dropped.')).toList()) {
        await prefs.remove(key);
      }
    }
    await prefs.setStringList(_stashIndex, accounts);
  }
  for (final key in askodoxAccountScopedKeys) {
    await prefs.remove(key);
  }
  AskodoxStartupHint.onboardingComplete = false;
  AskodoxStartupHint.checkPayVoice = false;
}

/// Brings back what [askodoxStashAccountData] put away for this account.
/// Returns true when something was restored. Never overwrites a value the
/// new session already wrote.
Future<bool> askodoxRestoreAccountData(SharedPreferences prefs, String? account) async {
  final id = (account ?? '').trim();
  if (id.isEmpty) return false;
  final prefix = 'askodox.stash.$id.';
  final keys = prefs.getKeys().where((k) => k.startsWith(prefix)).toList();
  for (final stashed in keys) {
    final key = stashed.substring(prefix.length);
    final value = prefs.get(stashed);
    if (!prefs.containsKey(key)) {
      if (value is String) {
        await prefs.setString(key, value);
      } else if (value is bool) {
        await prefs.setBool(key, value);
      } else if (value is int) {
        await prefs.setInt(key, value);
      } else if (value is double) {
        await prefs.setDouble(key, value);
      } else if (value is List) {
        await prefs.setStringList(key, value.map((e) => '$e').toList());
      }
    }
    await prefs.remove(stashed);
  }
  await prefs.setStringList(_stashIndex, [...(prefs.getStringList(_stashIndex) ?? const <String>[])]..remove(id));
  return keys.isNotEmpty;
}

/// "Sign out?" -- explains that nothing is deleted.
Future<bool> askodoxConfirmSignOut(BuildContext context, {required bool te}) async {
  String t(String en, String tel) => te ? tel : askodoxInWords(en);
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      key: const Key('askodoxSignOutDialog'),
      title: Text(t('Sign out?', 'సైన్ అవుట్ చేయాలా?')),
      content: Text(t(
          'You will be signed out on this phone. Your profile, listings, orders and business details stay saved '
              'and come back when you sign in again.',
          'ఈ ఫోన్‌లో సైన్ అవుట్ అవుతారు. మీ ప్రొఫైల్, లిస్టింగ్‌లు, ఆర్డర్లు, వ్యాపార వివరాలు సేవ్ అయి ఉంటాయి; '
              'మళ్లీ సైన్ ఇన్ చేసినప్పుడు తిరిగి వస్తాయి.')),
      actions: [
        TextButton(
            key: const Key('askodoxSignOutCancel'),
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(t('Cancel', 'రద్దు'))),
        FilledButton(style: askodoxDangerStyle(),
            key: const Key('askodoxSignOutConfirm'),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(t('Sign out', 'సైన్ అవుట్'))),
      ],
    ),
  );
  return ok == true;
}

/// What the server said (the phone is signed out either way).
enum AskodoxSignOutServer { revoked, alreadyInvalid, unreachable }

/// The secure sign-out. The caller confirms first ([askodoxConfirmSignOut]).
Future<AskodoxSignOutServer> askodoxSignOut(WidgetRef ref, {BuildContext? restartFrom}) async {
  final session = ref.read(authSessionProvider);
  final token = (session.tokenPlaceholder ?? '').trim();
  final account = session.user?.id;
  final push = ref.read(askodoxPushRegistrationProvider);
  String? pushToken;
  try {
    pushToken = await push.currentToken();
  } catch (_) {}
  var server = AskodoxSignOutServer.unreachable;
  if (token.isNotEmpty && token != 'OTP_VERIFIED' && token != 'DEMO_ONLY') {
    final result = await ref.read(apiClientProvider).post<Map<String, Object?>>(
          '/api/me/logout',
          body: {if (pushToken != null) 'push_token': pushToken},
          options: ApiRequestOptions(authToken: token),
        );
    if (result is ApiSuccess<Map<String, Object?>>) {
      server = result.data['server_session'] == 'revoked'
          ? AskodoxSignOutServer.revoked
          : AskodoxSignOutServer.alreadyInvalid;
    }
  } else {
    server = AskodoxSignOutServer.alreadyInvalid;
  }
  try {
    await push.signOutDevice();
  } catch (_) {}
  try {
    await ref.read(askodoxPhoneAuthProvider).signOut();
  } catch (_) {}
  final prefs = await SharedPreferences.getInstance();
  // Payment voice: the phone stops reading / speaking for this account; its history stays for the next sign-in.
  try {
    await askodoxPayAlertsSignedOut(prefs, account);
  } catch (_) {}
  await askodoxStashAccountData(prefs, account);
  askodoxResetNewLook(); // the next account opens in the old look until the server says otherwise
  askodoxResetEarlyAccess(); // the next account starts with no staff view and nothing opened
  await ref.read(authSessionProvider.notifier).logout();
  final context = restartFrom;
  if (context != null && context.mounted) AskodoxAppRestart.restart(context);
  return server;
}

/// Startup check: is the stored session still valid on the server?
/// Valid / invalid (401: expired, signed out elsewhere, revoked) / unknown
/// (offline, server error -- the phone keeps the session and retries later).
enum AskodoxSessionCheck { valid, invalid, unknown }

Future<AskodoxSessionCheck> askodoxCheckSession(ApiClient client, String token) async {
  final result = await client.get<Map<String, Object?>>('/api/me/session', options: ApiRequestOptions(authToken: token));
  if (result is ApiSuccess<Map<String, Object?>>) return AskodoxSessionCheck.valid;
  if (result is ApiError<Map<String, Object?>> && result.failure.statusCode == 401) return AskodoxSessionCheck.invalid;
  return AskodoxSessionCheck.unknown;
}
