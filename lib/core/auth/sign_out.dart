import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../flags/early_access.dart';

import '../../features/camera_eyes/eyes_session.dart' show AskodoxEyesSession;
import '../../features/home/application/history_files.dart';
import '../../features/pos/data/payment_history_keep.dart';
import '../../features/pos/data/pos_payment_alerts.dart';
import '../../features/shop_cameras/cam_sign_in.dart' show askodoxCamAuthKey;
import '../../services/push_registration.dart';
import '../../services/reply_speech_service.dart' show AskodoxKeptLines;
import '../../shared/widgets/net_picture.dart' show AskodoxPictures;
import '../api/api_client.dart';
import '../api/api_models.dart';
import '../navigation/said_words.dart' show askodoxMessageKeyPref;
import '../providers/backend_providers.dart';
import '../share/own_copies.dart';
import 'app_restart.dart';
import 'forget_account.dart' show askodoxBringRecordingsBack, askodoxDropLoosePhotos, askodoxLayRecordingsAside;
import 'pending_code.dart';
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
  'askodox.liked.items.v1', // items liked on a shop's item pages (item_page/liked_items.dart)
  'askodox.earlyaccess.full.v1', // Early Access: staff view + pages the interview opened (owner 2026-12-09)
  'askodox.earlyaccess.unlocked.v1',
  'askodox.staff.mark.v1', // the staff doors and a running Test Mode, as the server said last (after_start.dart)
  'askodox.testmode.last.v1',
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
  'askodox.wrongpay.v1', // complaints about money that went wrong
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
  'askodox.place.name.v1',
  'askodox.flow.hidden_day.v1', // the asks this person put away for today
  'askodox.pagequestion.off.v1', // the pages whose advice question this person does not want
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
  // Full audit 2026-12-28: these stayed for the next number on this phone (cameras' passwords, what the person was asked,
  // what they opened last).
  'askodox.eyes.onvif.v1',
  'askodox.eyes.rtsp.v1',
  'askodox.eyes.eventAi.v1',
  askodoxCamAuthKey,
  'askodox.camera.nolook.v1',
  'askodox.services.sms_ok.v1',
  'askodox.aboutyou.v1',
  'askodox.profile.recent.v1',
  'askodox.mode.seller.v1',
  'askodox.mode.at.v1', // the side the app opens on, and the lines made for this person (owner 2027-01-02)
  'askodox.mode.ownshop.v1',
  'askodox.home.you.v1',
  'askodox.home.you.no.v1',
  'askodox.mode.fixed.v1', // the side kept by hand instead of Auto (owner 2026-12-30)
  'askodox.payments.source.v1',
  'askodox.pos.payalert.setup.confirmed.v1',
  'askodox.mine.payalert.setup.v1',
  'askodox.fiam.opt_in.v1',
  'askodox.screen_guide.consent',
  'askodox.terms.accepted.v1',
];

/// The same for keys that end with a shop, a side or a day.
const askodoxAccountScopedPrefixes = <String>[
  'askodox.clipRecords.v1.',
  'askodox.desk.pin.v1.',
  'askodox.meeting.no.v1.',
  'askodox.shopplace.quiet.v1.',
  'askodox.pos.payalert.phoneonly.',
  'askodox.sidenow.off.v1.',
];

/// Settings of the PHONE, whoever is signed in: they stay at a sign-out and also when an account is deleted. EVERY new
/// `askodox.` key belongs in one of these lists (guard `test/audit/audit_private_test.dart`); one that holds anything a
/// person said, chose about themselves or owns belongs above. A line that ends with a dot stands for all keys that begin so.
const askodoxPhoneSettingKeys = <String>[
  'askodox.counts.', // this phone told its town this month, and how the app was installed (nobody in it)
  'askodox.livecheck.others.front.v1', // which camera of this phone takes a helper's face check
  'askodox.web.iphone.setup.v1', // this iPhone's browser finished / closed the Home Screen setup strip
  'askodox.opening.v1', // this phone has seen the first pages and its terms were accepted
  'askodox.locale',
  'askodox.locale.said',
  'askodox.local.language',
  'askodox.local.theme',
  'askodox.theme.choice.v1',
  'askodox.voice.preference',
  'askodox.voice_mode.v1',
  'askodox.voice_mode.v2',
  'askodox.conversation.language.v1',
  'askodox.conversation.language.lock.v1',
  'askodox.companion.v2',
  'askodox.companion.float.v1',
  'askodox.bubble.enabled',
  'askodox.eye.on.v1',
  'askodox.eye.seen.v1',
  'askodox.guide.on.v1',
  'askodox.guide.done.v1',
  'askodox.guide.intro_seen.v1',
  'askodox.glasses.on.v1',
  'askodox.heyasko.on.v1',
  'askodox.live.voice.v1',
  'askodox.livecamera.on.v1',
  askodoxMessageKeyPref,
  'askodox.location.asked_on_start.v1',
  'askodox.flags.install_id',
  'askodox.flags.v1',
  'askodox.integrity.last.v1',
  'askodox.patch.asked.v1',
  'askodox.patch.seen.v1',
  'askodox.appwords.v1.',
  'askodox.appwords.mark.',
  'askodox.payshapes.fetched.v1',
  'askodox.pos.payalert.device.v1',
  'askodox.eyes.batteryAsk.v1',
  'askodox.eyes.crowdAsk.v1',
  'askodox.eyes.peopleAsk.v1',
  'askodox.eyes.tooManyAsk.v1',
  'askodox.fiam.last_trigger.v1',
  'askodox.print.downloads.v1',
  'askodox.print.paper.v1.',
  'askodox.shoplink.install.v1',
  'askodox.testguide.run.v1',
  'askodox.testguide.scripts.v1',
  'askodox.tools.sound_offset.v1',
];

/// On this phone whoever is signed in, but about a person: they stay at a sign-out and go with a deleted account.
const askodoxPhonePersonalKeys = <String>[
  'askodox.selected_location.v1',
  'askodox.location.picked_at.v1',
  'askodox.location.away.no.v1',
  'askodox.local.searchRadius',
  AskodoxPendingCode.key,
  askodoxPayAlertOwnerKey,
  askodoxPayAlertAwayKey,
  askodoxAccountGoingKey,
  // an old phone that is a shop's camera goes on being one when somebody signs out on it
  'askodox.eyes.helper.v1',
  'askodox.shoplink.open.v1',
];

/// The account whose deletion was asked for on this phone, from the question to the server until everything of it is gone
/// (forget_account.dart). An app that was closed in between finds a session that is over at its next start: without this mark
/// it laid everything aside for a return, instead of forgetting it.
const askodoxAccountGoingKey = 'askodox.account.going.v1';

bool askodoxAccountIsGoing(SharedPreferences prefs, String? account) {
  final id = (account ?? '').trim();
  return id.isNotEmpty && prefs.getString(askodoxAccountGoingKey) == id;
}

bool _in(String key, List<String> list) => list.any((k) => k.endsWith('.') ? key.startsWith(k) : key == k);

/// Does [key] belong to the account that is signed in?
bool askodoxIsAccountKey(String key) => _in(key, askodoxAccountScopedKeys) || _in(key, askodoxAccountScopedPrefixes);

/// Is [key] a setting of the phone itself, nobody's own?
bool askodoxIsPhoneSetting(String key) => _in(key, askodoxPhoneSettingKeys);

/// Keys that only make sense for the session itself (never stashed).
const _sessionOnlyKeys = {'askodox.auth.token', 'askodox.onboarding.complete', 'askodox.local.session'};

/// The numbers whose things are laid aside on this phone (at most [_maxStashedAccounts]).
const askodoxStashAccountsKey = 'askodox.stash.accounts';
const _maxStashedAccounts = 3;

String _stashKey(String account, String key) => 'askodox.stash.$account.$key';

/// Moves this account's phone-side data out of the way (kept on this phone
/// for at most [_maxStashedAccounts] accounts) and clears it.
Future<void> askodoxStashAccountData(SharedPreferences prefs, String? account) async {
  final id = (account ?? '').trim();
  // The shop's camera phone stops first: at its end it writes its cameras down once more, with their passwords. Stopped
  // after this, it left them for the next number.
  try {
    await AskodoxEyesSession.instance.stop();
  } catch (_) {}
  if (id.isNotEmpty) {
    for (final key in prefs.getKeys().where(askodoxIsAccountKey).toList()) {
      if (_sessionOnlyKeys.contains(key)) continue;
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
    final accounts = [...(prefs.getStringList(askodoxStashAccountsKey) ?? const <String>[])]..remove(id);
    accounts.add(id);
    while (accounts.length > _maxStashedAccounts) {
      final dropped = accounts.removeAt(0);
      for (final key in prefs.getKeys().where((k) => k.startsWith('askodox.stash.$dropped.')).toList()) {
        await prefs.remove(key);
      }
    }
    await prefs.setStringList(askodoxStashAccountsKey, accounts);
  }
  // The chats are files (history_files.dart): laid aside for this number, or deleted when there is no number.
  await AskodoxHistoryFiles.instance.putAway(id, keep: prefs.getStringList(askodoxStashAccountsKey) ?? const []);
  if (id.isNotEmpty) await askodoxLayRecordingsAside(id, keep: prefs.getStringList(askodoxStashAccountsKey) ?? const []);
  askodoxForgetKept();
  for (final key in prefs.getKeys().where(askodoxIsAccountKey).toList()) {
    await prefs.remove(key);
  }
  await askodoxDropLoosePhotos(prefs, olderThan: Duration.zero); // the papers of a number that is not kept here any more
  AskodoxStartupHint.onboardingComplete = false;
  AskodoxStartupHint.checkPayVoice = false;
}

/// Pictures and spoken lines that were kept to save the net: some show or name this person. They come again when needed.
void askodoxForgetKept() {
  unawaited(AskodoxPictures.forget());
  unawaited(AskodoxKeptLines.forget());
}

/// Brings back what [askodoxStashAccountData] put away for this account.
/// Returns true when something was restored. Never overwrites a value the
/// new session already wrote.
Future<bool> askodoxRestoreAccountData(SharedPreferences prefs, String? account) async {
  final id = (account ?? '').trim();
  if (id.isEmpty) return false;
  final prefix = 'askodox.stash.$id.';
  final chats = await AskodoxHistoryFiles.instance.bringBack(id);
  await askodoxBringRecordingsBack(id);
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
  await prefs.setStringList(askodoxStashAccountsKey, [...(prefs.getStringList(askodoxStashAccountsKey) ?? const <String>[])]..remove(id));
  return keys.isNotEmpty || chats;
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
  // Taken now: the page this was asked on may be gone by the time everything is put away.
  final restart = restartFrom == null ? null : AskodoxAppRestart.of(restartFrom);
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
  // Photos, bills and videos on their way through this phone are this person's too.
  unawaited(askodoxCleanPassingCopies(olderThan: Duration.zero));
  restart?.call();
  return server;
}

/// Startup check: is the stored session still valid on the server?
/// Valid / invalid (401: expired, signed out elsewhere, revoked) / unknown
/// (offline, server error -- the phone keeps the session and retries later).
enum AskodoxSessionCheck { valid, invalid, unknown }

Future<AskodoxSessionCheck> askodoxCheckSession(ApiClient client, String token) async =>
    (await askodoxReadSession(client, token)).check;

/// The same one question, with the day the session was made ([issuedAt], seconds), so the renewal of an old session does
/// not ask it again.
Future<({AskodoxSessionCheck check, int? issuedAt})> askodoxReadSession(ApiClient client, String token) async {
  final result = await client.get<Map<String, Object?>>('/api/me/session', options: ApiRequestOptions(authToken: token));
  if (result is ApiSuccess<Map<String, Object?>>) {
    final issued = result.data['issued_at'];
    return (check: AskodoxSessionCheck.valid, issuedAt: issued is num ? issued.toInt() : null);
  }
  final over = result is ApiError<Map<String, Object?>> && result.failure.statusCode == 401;
  return (check: over ? AskodoxSessionCheck.invalid : AskodoxSessionCheck.unknown, issuedAt: null);
}
