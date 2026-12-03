import '../../matching/data/universal_match_repository.dart';

/// Owner 2026-12-03: when the talk goes on about shown results, the result
/// cards scroll far up and the customer may not go back (fewer sales); pinning
/// the whole board on top confused people and repeating the cards every turn
/// irritates. So a reply that NAMES a shown result (its store "Flipkart", its
/// shop or the product's own name) carries a tiny link chip at its start:
/// one tap opens that result. Any category, any store -- the names come from
/// the result rows themselves, never from a list.

/// The short name a chip shows: the store from the link ("www.flipkart.com" ->
/// "Flipkart"), else the source name, else the first words of the title.
String askodoxReplyLinkLabel(UniversalMatch match) {
  final host = askodoxReplyLinkHost(match);
  if (host != null) {
    final parts = host.split('.');
    final name = parts.length >= 2 ? parts[parts.length - (parts.length >= 3 && parts[parts.length - 2].length <= 3 ? 3 : 2)] : host;
    if (name.length >= 2) return name[0].toUpperCase() + name.substring(1);
  }
  final source = match.sourceName?.trim() ?? '';
  if (source.isNotEmpty) return source.length > 18 ? '${source.substring(0, 18)}…' : source;
  final words = match.title.trim().split(RegExp(r'\s+'));
  final short = words.take(3).join(' ');
  return short.length > 22 ? '${short.substring(0, 22)}…' : short;
}

/// The link's host without "www." (null when the row has no web link).
String? askodoxReplyLinkHost(UniversalMatch match) {
  for (final raw in [match.destinationUrl, match.webFallbackUrl]) {
    final uri = Uri.tryParse(raw?.trim() ?? '');
    if (uri != null && uri.host.isNotEmpty && (uri.scheme == 'http' || uri.scheme == 'https')) {
      return uri.host.toLowerCase().replaceFirst(RegExp(r'^(www|m)\.'), '');
    }
  }
  return null;
}

bool _openable(UniversalMatch match) =>
    (match.destinationUrl?.trim().isNotEmpty ?? false) ||
    (match.deepLink?.trim().isNotEmpty ?? false) ||
    (match.redirectPath?.trim().isNotEmpty ?? false);

String _fold(String text) => text.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ');

/// The shown results a reply talks about, in the order shown, one per store,
/// at most [max]. Empty when the reply names none of them.
List<UniversalMatch> askodoxReplyLinks(String reply, Iterable<UniversalMatch> shown, {int max = 3}) {
  final said = ' ${_fold(reply)} ';
  if (said.trim().isEmpty) return const [];
  final out = <UniversalMatch>[];
  final seen = <String>{};
  for (final match in shown) {
    if (out.length >= max) break;
    if (!_openable(match)) continue;
    final key = askodoxReplyLinkHost(match) ?? match.id;
    if (seen.contains(key)) continue;
    final names = <String>{
      _fold(askodoxReplyLinkLabel(match)).trim(),
      _fold(match.sourceName ?? '').trim(),
      // The product's own name: its first two words ("ray ban meta"), never one common word.
      _fold(match.title).trim().split(' ').take(3).join(' '),
    }..removeWhere((name) => name.length < 4);
    if (names.any((name) => said.contains(' $name '))) {
      out.add(match);
      seen.add(key);
    }
  }
  return out;
}
