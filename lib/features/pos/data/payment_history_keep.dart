import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../money_home/pay_voice_first_logic.dart' show askodoxPayVoiceFirstKey;
import '../../money_home/pay_voice_memory.dart' show askodoxPayAlertSnoozeKey;
import 'pos_payment_alerts.dart';

/// Payment history over a sign-out (owner 2026-12-16: "I signed out and the whole old history is gone -- it must not go").
///
/// The rows live only on this phone, so wiping them at sign-out lost them for ever. Now:
///  * sign-out: the phone stops reading and speaking, the rows stay where they are and are hidden until sign-in;
///  * the SAME number signs in again: rows, app / account choices and the voice come back as they were;
///  * ANOTHER number signs in: the first person's rows are put away under their own account (never shown to the new
///    person) and come back when they sign in on this phone again;
///  * the account is deleted: everything on the phone goes.

/// Account whose rows the native side holds (a phone-level key, never account-scoped).
const askodoxPayAlertOwnerKey = 'askodox.payalert.owner.v1';

/// What was asked and answered about the payment voice on this phone belongs to the ACCOUNT (owner 2026-12-27 round): put
/// away at sign-out, removed with a deleted account; the next person on this phone is asked anew.
const askodoxPayVoiceAccountKeys = [
  askodoxPayVoiceFirstKey,
  askodoxPayAlertSnoozeKey,
  askodoxPayAlertHearOnlyKey,
  askodoxPayAlertJoinedKey,
];

/// True between sign-out and the next sign-in: nothing is read, spoken or shown.
const askodoxPayAlertAwayKey = 'askodox.payalert.away.v1';

String _stashed(String account, String key) => 'askodox.stash.$account.$key';

List<AskodoxJsonRow> _rows(String? raw) {
  try {
    final list = jsonDecode(raw ?? '[]');
    return list is List ? [for (final e in list) if (e is Map) Map<String, Object?>.from(e)] : [];
  } catch (_) {
    return [];
  }
}

typedef AskodoxJsonRow = Map<String, Object?>;

/// Sign-out: stop reading and speaking; keep the rows. With no known account nothing can be given back later -> wiped.
Future<void> askodoxPayAlertsSignedOut(SharedPreferences prefs, String? account, {AskodoxPaymentAlertsBridge? bridge}) async {
  final phone = bridge ?? AskodoxPaymentAlertsBridge();
  final id = (account ?? '').trim();
  if (id.isEmpty) {
    unawaited(phone.clear());
    return;
  }
  await prefs.setString(askodoxPayAlertOwnerKey, id);
  await prefs.setBool(askodoxPayAlertAwayKey, true);
  // Never waited for: a sign-out must not hang on the phone side (calls reach it in this order anyway).
  // Not through configure(): that one also remembers the shop settings, and these are only the "off" ones.
  unawaited(phone.configureOnce({'enabled': false, 'speaks_remote': false}));
  unawaited(phone.configurePersonal({'enabled': false, 'business_id': ''}));
}

/// The session ended on the server: the voice goes on (a shop must not fall silent), only the owner is noted.
Future<void> askodoxPayAlertsSessionOver(SharedPreferences prefs, String? account) async {
  final id = (account ?? '').trim();
  if (id.isNotEmpty) await prefs.setString(askodoxPayAlertOwnerKey, id);
}

/// Sign-in of [account], AFTER its own phone-side data was restored and before any page reads the history.
Future<void> askodoxPayAlertsSignedIn(SharedPreferences prefs, String account,
    {required String baseUrl, required String token, AskodoxPaymentAlertsBridge? bridge}) async {
  final phone = bridge ?? AskodoxPaymentAlertsBridge();
  final id = account.trim();
  if (id.isEmpty) return;
  final owner = prefs.getString(askodoxPayAlertOwnerKey) ?? '';
  final away = prefs.getBool(askodoxPayAlertAwayKey) == true;
  final other = owner.isNotEmpty && owner != id;
  if (other) {
    // Someone else's rows: kept under their own account (only while the phone still keeps that account), then removed.
    final accounts = prefs.getStringList('askodox.stash.accounts') ?? const <String>[];
    if (accounts.contains(owner)) {
      final key = _stashed(owner, askodoxPayRowsKey);
      final merged = askodoxMergePayRows(await phone.phoneRows(), _rows(prefs.getString(key)));
      if (merged.isNotEmpty) await prefs.setString(key, jsonEncode(merged));
    }
    unawaited(phone.clear());
  }
  await prefs.setString(askodoxPayAlertOwnerKey, id);
  await prefs.remove(askodoxPayAlertAwayKey);
  if (!other && !away) return; // nothing was stopped
  // The shop settings this phone had (with the NEW sign-in); none = only the "off" settings are taken away.
  Map<String, Object?> shop = {};
  try {
    final saved = jsonDecode(prefs.getString(askodoxPayShopConfigKey) ?? '{}');
    if (saved is Map) shop = Map<String, Object?>.from(saved);
  } catch (_) {}
  // Sign-in never waits for the phone side: the calls reach it in this order.
  unawaited(phone.configureOnce(shop.isEmpty ? {} : {...shop, 'token': token, 'base_url': baseUrl}));
  final mine = await AskodoxMyPhoneAlerts.load();
  if (mine.enabled) unawaited(_voiceBack(phone, mine, baseUrl, token));
}

Future<void> _voiceBack(AskodoxPaymentAlertsBridge phone, AskodoxMyPhoneAlerts mine, String baseUrl, String token) async {
  await phone.configurePersonal(
      mine.nativeConfig(baseUrl: baseUrl, token: token, autoDues: await mine.autoBillDues(phone)));
}

/// Delete account: no payment row or setting of this person stays on the phone.
Future<void> askodoxPayAlertsForget(SharedPreferences prefs, {AskodoxPaymentAlertsBridge? bridge}) async {
  unawaited((bridge ?? AskodoxPaymentAlertsBridge()).clear());
  for (final key in const [
    askodoxPayRowsKey,
    askodoxPayShopConfigKey,
    askodoxMyPhoneAlertsKey,
    askodoxPayAlertOwnerKey,
    askodoxPayAlertAwayKey,
    ...askodoxPayVoiceAccountKeys,
  ]) {
    await prefs.remove(key);
  }
}
