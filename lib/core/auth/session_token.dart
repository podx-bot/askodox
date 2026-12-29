/// The sign-in of the person on this phone, for the few services that speak to the server without a provider (voice,
/// a chip put into another language). ONE place (full audit 2026-12-28): these calls went out without it, so the server
/// could neither count them for the person nor tell a signed-in shop from a stranger. main() fills it.
String Function()? askodoxSessionTokenOf;

/// '' = nobody is signed in (or only a demo / an old placeholder): then nothing is sent, as before.
String askodoxSessionToken() {
  final token = (askodoxSessionTokenOf?.call() ?? '').trim();
  return token == 'OTP_VERIFIED' || token == 'DEMO_ONLY' ? '' : token;
}

/// For an `http` request: `headers: {'Content-Type': ..., ...askodoxTokenHeader()}`. These doors are open to a guest too, so
/// a sign-in that is over changes nothing in the answer.
Map<String, String> askodoxTokenHeader() {
  final token = askodoxSessionToken();
  return token.isEmpty ? const {} : {'Authorization': 'Bearer $token'};
}
