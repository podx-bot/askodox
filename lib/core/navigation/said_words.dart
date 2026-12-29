import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'notification_target.dart' show askodoxMessageRoute;

/// WORDS THAT COME WITH A PAGE'S ADDRESS (`?say=2 tea cash`): some pages act on them at once (the bill page makes the bill).
/// Only words the person said or typed in this app count. An address can also come from outside -- a link in WhatsApp, a
/// notification, another app on the phone -- and a stranger's words must never do anything (full audit 2026-12-28).
///
/// So: whoever builds such an address inside the app hands it over with [askodoxSaidRoute]; every page takes the words with
/// [askodoxSaidHere], which is empty for an address nobody here made. Kept in memory only.
const askodoxSaidParams = <String>{'say', 'site', 'ask'};

final List<String> _said = [];

/// [route] with the person's own words in it, made by this app: its page may act on them.
String askodoxSaidRoute(String route) {
  final q = Uri.tryParse(route)?.queryParameters ?? const <String, String>{};
  for (final name in askodoxSaidParams) {
    final words = (q[name] ?? '').trim();
    if (words.isEmpty) continue;
    _said
      ..remove(words)
      ..add(words);
  }
  while (_said.length > 20) {
    _said.removeAt(0);
  }
  return route;
}

/// The words in [uri] when the person said them in this app, else ''.
String askodoxSaidHere(Uri uri, [String name = 'say']) {
  final words = uri.queryParameters[name] ?? '';
  return _said.contains(words.trim()) ? words : '';
}

/// [route] without any words to act on: what comes from outside opens the page, never does its work.
String askodoxWithoutSaid(String route) {
  final uri = Uri.tryParse(route);
  if (uri == null || !uri.queryParameters.containsKey('say')) return route;
  final rest = {...uri.queryParameters}..remove('say');
  return Uri(path: uri.path, queryParameters: rest.isEmpty ? null : rest).toString();
}

/// A NOTIFICATION'S OWN WORDS (`/message?title=&body=`): shown only when this phone's app made that address. One that waits
/// in the notification shade outlives the app, so it carries a mark no other app can make.
const askodoxMessageKeyPref = 'askodox.message.key.v1';

final List<String> _messages = [];

String _wordsOf(Uri uri) => '${uri.queryParameters['title'] ?? ''}\n${uri.queryParameters['body'] ?? ''}';

/// This app made [route] just now.
void askodoxOwnMessage(String route) {
  final uri = Uri.tryParse(route);
  if (uri?.path != askodoxMessageRoute) return;
  _messages.add(_wordsOf(uri!));
  while (_messages.length > 20) {
    _messages.removeAt(0);
  }
}

bool askodoxIsOwnMessage(Uri uri) => _messages.contains(_wordsOf(uri));

Future<String> _mark(Uri uri) async {
  final prefs = await SharedPreferences.getInstance();
  var key = prefs.getString(askodoxMessageKeyPref) ?? '';
  if (key.isEmpty) {
    final random = Random.secure();
    key = base64UrlEncode([for (var i = 0; i < 24; i++) random.nextInt(256)]);
    await prefs.setString(askodoxMessageKeyPref, key);
  }
  return Hmac(sha256, utf8.encode(key)).convert(utf8.encode(_wordsOf(uri))).toString().substring(0, 32);
}

/// The address a shown notification keeps: with the mark when it is a message's own words.
Future<String?> askodoxMarkedMessage(String? route) async {
  final uri = Uri.tryParse(route ?? '');
  if (uri == null || uri.path != askodoxMessageRoute) return route;
  return uri.replace(queryParameters: {...uri.queryParameters, 'k': await _mark(uri)}).toString();
}

/// An address the phone handed over at a tap: a message's words count only with this phone's own mark.
Future<void> askodoxTakeMarkedMessage(String? route) async {
  final uri = Uri.tryParse(route ?? '');
  if (uri == null || uri.path != askodoxMessageRoute) return;
  if ((uri.queryParameters['k'] ?? '').isNotEmpty && uri.queryParameters['k'] == await _mark(uri)) askodoxOwnMessage(route!);
}
