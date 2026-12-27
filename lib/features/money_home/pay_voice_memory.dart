import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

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
  final quiet = strip ?? Duration(days: memory.stops >= 3 ? 7 : 1);
  await prefs.setInt(askodoxPayAlertSnoozeKey, now.add(quiet).millisecondsSinceEpoch);
}
