import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// The code step's Firebase session, kept on THIS phone for a few minutes (owner 2026-12-07: verify must always use
/// the SAME session as the last send). Small phones often end the app while the person reads the SMS in another
/// app; without this the code step came back empty and the typed code had no session. The verification id alone
/// signs nobody in (it needs the SMS code too) and it is deleted on success, on "Change number" and after
/// [maxAge]. Never kept on the web: there the session is a browser object that a reload loses anyway.
class AskodoxPendingCode {
  const AskodoxPendingCode({
    required this.e164,
    required this.verificationId,
    required this.sentAt,
    this.resendToken,
  });

  static const key = 'askodox.signin.pending.v1';
  static const maxAge = Duration(minutes: 10);

  final String e164;
  final String verificationId;
  final int? resendToken;
  final DateTime sentAt;

  String encode() => jsonEncode({
        'e164': e164,
        'vid': verificationId,
        if (resendToken != null) 'rt': resendToken,
        'at': sentAt.millisecondsSinceEpoch,
      });

  /// The kept session, or null when missing, broken or older than [maxAge] (or from the future).
  static AskodoxPendingCode? decode(String? raw, DateTime now) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final data = jsonDecode(raw);
      if (data is! Map) return null;
      final e164 = '${data['e164'] ?? ''}'.trim();
      final vid = '${data['vid'] ?? ''}'.trim();
      final at = data['at'];
      if (e164.isEmpty || vid.isEmpty || at is! int) return null;
      final sentAt = DateTime.fromMillisecondsSinceEpoch(at);
      final age = now.difference(sentAt);
      if (age.isNegative || age > maxAge) return null;
      final rt = data['rt'];
      return AskodoxPendingCode(e164: e164, verificationId: vid, sentAt: sentAt, resendToken: rt is int ? rt : null);
    } catch (_) {
      return null;
    }
  }

  /// Seconds left before "Resend OTP" opens again, counted from the original send.
  int resendWaitLeft(int resendSeconds, DateTime now) {
    final left = resendSeconds - now.difference(sentAt).inSeconds;
    return left < 0 ? 0 : left;
  }

  static AskodoxPendingCode? read(SharedPreferences prefs, {DateTime? now}) =>
      decode(prefs.getString(key), now ?? DateTime.now());

  Future<void> save(SharedPreferences prefs) => prefs.setString(key, encode());

  static Future<void> clear(SharedPreferences prefs) => prefs.remove(key);
}
