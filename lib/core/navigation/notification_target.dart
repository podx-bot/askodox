import '../flags/askodox_release_phase.dart';
import '../flags/early_access.dart';
import 'said_words.dart';

/// The page that shows a message's own words when it has no page of its own to open.
const askodoxMessageRoute = '/message';

/// What a tapped notification opens (owner 2026-12-22: "I tap it and nothing opens, I cannot see what it was").
/// Its own page when that page is open in this build for this person; otherwise the message itself, never a silent Home
/// or a 🚧 page. Null = nothing to show at all.
String? askodoxNotificationTarget({String? route, String title = '', String body = ''}) {
  final r = (route ?? '').trim();
  final inApp = r.startsWith('/') && !r.startsWith('//');
  final uri = inApp ? Uri.tryParse(r) : null;
  final open = uri != null &&
      (uri.path != '/' || uri.hasQuery) &&
      askodoxRouteShownNow(uri.path) &&
      !askodoxEarlyAccessSoon(uri.path);
  // Its words to act on never come this way (no push of ours has any): the page opens, it does nothing by itself.
  if (open) return askodoxWithoutSaid(r);
  if (title.trim().isEmpty && body.trim().isEmpty) return uri == null ? null : r;
  final own = Uri(path: askodoxMessageRoute, queryParameters: {'title': title.trim(), 'body': body.trim()}).toString();
  askodoxOwnMessage(own);
  return own;
}
