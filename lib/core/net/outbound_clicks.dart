import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/api_client.dart';
import '../flags/askodox_remote_flags.dart';
import '../providers/backend_providers.dart';

/// Owner 2026-12-11: count every tap that sends a person from ASKODOX to Amazon, Flipkart, an insurance site or any
/// other site, so the Command Center shows taps per site / category / search / day and staff can show partners real
/// traffic (backend/app/services/outbound_clicks.py, design docs/designs/outbound-clicks).
///
/// The count is fire-and-forget: it never waits, never blocks and never stops the site from opening. Only the link,
/// where in the app it was tapped, the item's category, the search words, the deal's place and the app's anonymous
/// install id go to ASKODOX's own server (the server keeps only the site's name, hashes the install id and drops
/// searches with numbers, ids or health / money-trouble words). Nothing is sent to the store.

/// Where in the app the tap happened (the server keeps only these names).
abstract final class AskodoxOutSource {
  static const resultCard = 'result_card';
  static const replyChip = 'reply_chip';
  static const chatLink = 'chat_link';
  static const answerCard = 'answer_card';
  static const shopLink = 'shop_link';
  static const trip = 'trip';
  static const service = 'service';
  static const news = 'news';
  static const video = 'video';
  static const ride = 'ride';
  static const money = 'money';
  static const other = 'other';
}

const _notASite = {
  'tel', 'upi', 'sms', 'smsto', 'mailto', 'geo', 'whatsapp', 'market', 'file', 'content', 'data', 'javascript',
  'about', 'phonepe', 'paytmmp', 'tez', 'gpay', 'bhim', 'credpay', 'askodox',
};
const _notASiteHosts = {'wa.me', 'api.whatsapp.com', 'chat.whatsapp.com', 'play.google.com', 'localhost'};

/// True when opening [uri] takes the person to another site or shopping app (not a call, payment, WhatsApp, map
/// pin or one of ASKODOX's own pages).
bool askodoxIsOutsideSite(Uri? uri) {
  if (uri == null) return false;
  final scheme = uri.scheme.toLowerCase();
  if (scheme.isEmpty || _notASite.contains(scheme)) return false;
  if (scheme == 'http' || scheme == 'https') {
    var host = uri.host.toLowerCase();
    if (host.startsWith('www.')) host = host.substring(4);
    if (host.isEmpty || !host.contains('.') || _notASiteHosts.contains(host)) return false;
    // Directions / map pins are not a visit to another business's site.
    if (host == 'maps.google.com' || host == 'maps.app.goo.gl' || (host == 'goo.gl' && uri.path.startsWith('/maps'))) {
      return false;
    }
    if ((host == 'google.com' || host == 'google.co.in') && uri.path.startsWith('/maps')) return false;
    if (host == 'askodox.com' || host.endsWith('.askodox.com') || host == 'askodox.in' || host.endsWith('.railway.app')) {
      return false;
    }
    return true;
  }
  return true; // intent:// and app links (amazon://, flipkart://) -- the server names the site or drops it
}

/// The first real web address among [candidates] (skips ASKODOX's tracked `/go/` redirects), else the first one.
Uri? askodoxRealDestination(List<String?> candidates) {
  final links = candidates.map((u) => u?.trim() ?? '').where((u) => u.isNotEmpty).toList();
  if (links.isEmpty) return null;
  final real = links.firstWhere((u) => !u.contains('/go/'), orElse: () => links.first);
  return Uri.tryParse(real);
}

/// The body sent to POST /api/out/click (kept short; the server trims again).
Map<String, Object?> askodoxOutsideTapBody(
  Uri uri, {
  required String source,
  String category = '',
  String search = '',
  String place = '',
  bool partner = false,
  String installId = '',
}) {
  String cut(String text, int max) {
    final t = text.trim();
    return t.length > max ? t.substring(0, max) : t;
  }

  return {
    'url': cut(uri.toString(), 4000),
    'source': source,
    'category': cut(category, 60),
    'search': cut(search, 200),
    'place': cut(place, 160),
    'partner': partner,
    'install_id': installId,
  };
}

/// Counts one tap on a link to another site. [uri] is the real destination (for a tracked `/go/` redirect pass the
/// partner's own address and `partner: true`). Safe to call with a null context or a link that is not a site.
void askodoxCountOutside(
  BuildContext? context,
  Uri? uri, {
  required String source,
  String category = '',
  String search = '',
  String place = '',
  bool partner = false,
}) {
  if (context == null || !askodoxIsOutsideSite(uri)) return;
  final ProviderContainer container;
  try {
    container = ProviderScope.containerOf(context, listen: false);
  } catch (_) {
    return;
  }
  askodoxCountOutsideWith(container.read, uri!,
      source: source, category: category, search: search, place: place, partner: partner);
}

/// Same as [askodoxCountOutside] for code that holds a `ref.read` instead of a BuildContext.
void askodoxCountOutsideWith(
  T Function<T>(ProviderListenable<T>) read,
  Uri uri, {
  required String source,
  String category = '',
  String search = '',
  String place = '',
  bool partner = false,
}) {
  if (!askodoxIsOutsideSite(uri)) return;
  final ApiClient api;
  final AskodoxFlagsRepository flags;
  try {
    api = read(askodoxSignedApiProvider);
    flags = read(askodoxFlagsRepositoryProvider);
  } catch (_) {
    return;
  }
  unawaited(() async {
    try {
      final install = await flags.installId();
      await api.post<Map<String, Object?>>(
        '/api/out/click',
        body: askodoxOutsideTapBody(uri,
            source: source, category: category, search: search, place: place, partner: partner, installId: install),
        options: const ApiRequestOptions(timeout: Duration(seconds: 6)),
      );
    } catch (_) {}
  }());
}

/// Counts the tap, then opens [uri] outside the app. Returns what `launchUrl` returned (false when it threw).
Future<bool> askodoxOpenOutside(
  BuildContext? context,
  Uri uri, {
  required String source,
  Uri? countUri,
  String category = '',
  String search = '',
  String place = '',
  bool partner = false,
  LaunchMode mode = LaunchMode.externalApplication,
}) async {
  askodoxCountOutside(context, countUri ?? uri,
      source: source, category: category, search: search, place: place, partner: partner);
  try {
    return await askodoxLaunchOut(uri, mode: mode);
  } catch (_) {
    return false;
  }
}

/// A `https://wa.me/` link as WhatsApp's own `whatsapp://send`, else null. The https link belongs to ONE app only: on a
/// phone with an unused WhatsApp Business it ends in "Can't open link with WhatsApp Business" (owner 2026-12-24). The
/// app link goes to every WhatsApp on the phone: one = it opens, two = Android asks which, once or always.
Uri? askodoxWhatsAppAppLink(Uri uri) {
  if (uri.scheme != 'https' && uri.scheme != 'http') return null;
  if (uri.host.toLowerCase() != 'wa.me') return null;
  final to = uri.path.replaceAll('/', '');
  if (to.isNotEmpty && !RegExp(r'^\d{8,15}$').hasMatch(to)) return null; // wa.me/message/.. and the like stay links
  final parts = [if (to.isNotEmpty) 'phone=$to', if (uri.query.isNotEmpty) uri.query];
  return parts.isEmpty ? null : Uri.parse('whatsapp://send?${parts.join('&')}');
}

/// `launchUrl`, with a WhatsApp link opened in the person's own WhatsApp (Android). Use it for every WhatsApp link.
Future<bool> askodoxLaunchOut(Uri uri, {LaunchMode mode = LaunchMode.externalApplication}) async {
  final app = !kIsWeb && defaultTargetPlatform == TargetPlatform.android ? askodoxWhatsAppAppLink(uri) : null;
  if (app != null) {
    try {
      if (await launchUrl(app, mode: LaunchMode.externalApplication)) return true;
    } catch (_) {
      // no WhatsApp took it: the web link below
    }
  }
  return launchUrl(uri, mode: mode);
}
