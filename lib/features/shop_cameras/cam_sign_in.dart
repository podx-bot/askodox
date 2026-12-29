import 'package:shared_preferences/shared_preferences.dart';

/// How a camera / recorder asked for its password (full audit 2026-12-28). A recorder that once asked the safe way (Digest: the
/// password itself never leaves the phone) is remembered; when its address later answers without that question, somebody
/// else stands there, and the phone used to send the real name and password openly (Basic). Now nothing is sent until the
/// password is typed again. Kept per account (`askodoxAccountScopedKeys`), addresses only.
const askodoxCamAuthKey = 'askodox.camauth.v1';

Future<Set<String>> _safeOnes() async {
  try {
    return ((await SharedPreferences.getInstance()).getStringList(askodoxCamAuthKey) ?? const []).toSet();
  } catch (_) {
    return {};
  }
}

/// This address asked the safe way.
Future<void> askodoxCamAskedSafely(Uri uri) async {
  final known = await _safeOnes();
  if (!known.add(uri.authority)) return;
  try {
    await (await SharedPreferences.getInstance()).setStringList(askodoxCamAuthKey, known.toList());
  } catch (_) {}
}

/// May the password go openly to this address? Only when it never asked the safe way.
Future<bool> askodoxCamMayAskOpenly(Uri uri) async => !(await _safeOnes()).contains(uri.authority);

/// The person typed the password for this address again (a new recorder may stand there): it is looked at anew.
Future<void> askodoxCamForgetWay(Uri? uri) async {
  if (uri == null) return;
  final known = await _safeOnes();
  if (!known.remove(uri.authority)) return;
  try {
    await (await SharedPreferences.getInstance()).setStringList(askodoxCamAuthKey, known.toList());
  } catch (_) {}
}
