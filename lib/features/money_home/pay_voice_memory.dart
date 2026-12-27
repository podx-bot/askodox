import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../pos/data/pos_payment_alerts.dart' show AskodoxMyPhoneAlerts;
import 'pay_voice_first_logic.dart';

/// What the phone remembers about the payment voice setup, for the account that is signed in (sign_out.dart puts it away).

/// Until when the strip on Home stays hidden (ms).
const askodoxPayAlertSnoozeKey = 'askodox.payalert.banner.snooze.v1';

AskodoxPayVoiceMemory askodoxPayVoiceRemembered(SharedPreferences prefs) {
  try {
    return AskodoxPayVoiceMemory.fromJson(jsonDecode(prefs.getString(askodoxPayVoiceFirstKey) ?? '{}'));
  } catch (_) {
    return AskodoxPayVoiceMemory();
  }
}

Future<void> askodoxPayVoiceKeep(SharedPreferences prefs, AskodoxPayVoiceMemory memory) =>
    prefs.setString(askodoxPayVoiceFirstKey, jsonEncode(memory.toJson()));

/// కాదు in the setup and X on the Home strip are ONE no (owner 2026-12-27 round): said in one place, the other does not ask
/// the same thing again. [strip] = how long the strip stays away; else a day, a week after three no's in a row.
Future<void> askodoxPayVoiceSaidNo(SharedPreferences prefs, DateTime now, {Duration? strip}) async {
  final memory = askodoxPayVoiceRemembered(prefs);
  memory
    ..stoppedAt = now.millisecondsSinceEpoch
    ..stops = memory.stops + 1
    ..askedDay = askodoxPayVoiceDay(now)
    ..awayAt = 0;
  await askodoxPayVoiceKeep(prefs, memory);
  final until = now.add(strip ?? Duration(days: memory.stops >= 3 ? 7 : 1)).millisecondsSinceEpoch;
  // The later of the two: a second no never brings the strip back earlier.
  if (until > (prefs.getInt(askodoxPayAlertSnoozeKey) ?? 0)) await prefs.setInt(askodoxPayAlertSnoozeKey, until);
}

/// The person switched the voice OFF with their own hand: OFF means OFF (owner 2026-12-14), never asked by itself again.
/// Before 2026-12-28 the app did not write that down; a setup that was FINISHED and whose switch is off now can only have
/// been switched off by hand. A page that was merely opened (`setupDone`) proves nothing: that phone is still asked.
bool askodoxPayVoiceOffByHand(AskodoxMyPhoneAlerts mine, AskodoxPayVoiceMemory memory, Map<String, Object?> status) =>
    !mine.enabled && (mine.offByHand || (memory.doneAt > 0 && mine.setupDone && status['enabled'] != true));
