import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../core/net/outbound_clicks.dart';
import '../../growth/data/partner_tracking.dart';
import '../../matching/data/universal_match_repository.dart';
import '../domain/reply_links.dart';
import '../../../core/i18n/app_words.dart';

/// Tiny link chips at the start of a reply that names shown results (see
/// reply_links.dart). A tap opens the result the same way its card does:
/// app deep link first, then the tracked / web link, click counted.
class AskodoxReplyLinkChips extends ConsumerWidget {
  const AskodoxReplyLinkChips({super.key, required this.turn, required this.matches, required this.te});

  final int turn;
  final List<UniversalMatch> matches;
  final bool te;

  Future<void> _open(BuildContext context, WidgetRef ref, UniversalMatch match) async {
    final tracker = ref.read(askodoxPartnerTrackerProvider);
    final deepLink = match.deepLink?.trim();
    final primary = deepLink != null && deepLink.isNotEmpty ? deepLink : tracker.openUri(match)?.toString();
    final fallback = match.webFallbackUrl?.trim() ?? match.destinationUrl?.trim();
    if (primary == null || primary.isEmpty) return;
    tracker.track(match, 'click');
    ref.read(universalMatchRepositoryProvider).recordExternalClick(match: match, destinationUrl: primary);
    askodoxCountOutsideWith(ref.read,
        askodoxRealDestination([match.destinationUrl, match.webFallbackUrl, primary]) ?? Uri(),
        source: AskodoxOutSource.replyChip,
        category: match.segment ?? '',
        place: match.locationLabel ?? '',
        partner: match.redirectPath?.trim().startsWith('/go/') == true || match.affiliate);
    var opened = false;
    for (final link in [primary, if (fallback != null && fallback.isNotEmpty && fallback != primary) fallback]) {
      try {
        final uri = Uri.tryParse(link);
        opened = uri != null && await launchUrl(uri, mode: LaunchMode.externalApplication);
      } catch (_) {
        opened = false;
      }
      if (opened) break;
    }
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(askodoxWords(te, 'లింక్ తెరవడం సాధ్యం కాలేదు.', 'This link could not be opened.'))));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (matches.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: ValueKey('askodoxReplyLinks-$turn'),
      padding: const EdgeInsets.only(bottom: 6),
      child: Wrap(spacing: 6, runSpacing: 6, children: [
        for (var i = 0; i < matches.length; i++)
          Semantics(
            button: true,
            label: '${askodoxWords(te, 'తెరవండి', 'Open')} ${askodoxReplyLinkLabel(matches[i])}',
            child: InkWell(
              key: ValueKey('askodoxReplyLink-$turn-$i'),
              borderRadius: BorderRadius.circular(14),
              onTap: () => _open(context, ref, matches[i]),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: AskodoxLook.raised,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AskodoxLook.line),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.open_in_new_rounded, size: 13, color: AskodoxLook.accentText),
                  const SizedBox(width: 4),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 140),
                    child: Text(askodoxReplyLinkLabel(matches[i]),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w700, color: AskodoxLook.text, height: 1.1)),
                  ),
                ]),
              ),
            ),
          ),
      ]),
    );
  }
}
