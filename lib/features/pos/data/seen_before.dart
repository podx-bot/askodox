import 'package:flutter/material.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';
import 'pos_repository.dart';

/// WHAT WAS SEEN LAST TIME STANDS THERE AT ONCE (full audit 2026-12-28, APPSPEED-8): a shop owner opens Bills, Dues and Orders
/// twenty times a day and each time looked at an empty page, though he saw the same list a minute ago. The page starts with
/// it, says so in one line ([AskodoxSeenBefore]), and the new answer takes its place.
///
/// ```dart
/// await askodoxSeenBefore<List<AskodoxJson>>(_repo, shop, 'bills', () => _repo.invoices(shop),
///     empty: _list == null, show: (l, {required old}) => setState(() { _list = l; _old = old; }));
/// ```
/// - [empty] = the page shows nothing yet. Only then an older list is shown: it never goes over what is on the page.
/// - Money is never taken on an old figure: a page that takes money waits for the new answer first.
/// - Kept in memory for this sign-in only ([AskodoxKeptLists]).
/// Returns true when the page shows the shop's books as they are now.
Future<bool> askodoxSeenBefore<T extends Object>(AskodoxPosRepository repo, String shop, String what, Future<T> Function() ask,
    {required bool empty, required void Function(T answer, {required bool old}) show}) async {
  T? had;
  final now = await AskodoxKeptLists.of(repo).read<T>(shop, what, ask, again: Duration.zero, meanwhile: (kept) {
    had = kept;
    if (empty) show(kept, old: true);
  });
  if (identical(now, had)) return false; // no answer came: what stands there stays, with its line
  show(now, old: false);
  return true;
}

/// What a page says when something is tapped that needs the books as they are now (money, a step of an order).
String askodoxNotNowYet(bool te) => askodoxWords(te, 'కొత్తవి ఇంకా రాలేదు. మళ్ళీ అడుగుతున్నాం, ఒక్క క్షణం.', 'The new ones are not here yet. Asking again, one moment.');

/// The line over a page that still shows the list of the last time.
class AskodoxSeenBefore extends StatelessWidget {
  const AskodoxSeenBefore({super.key, required this.old, required this.child});
  final bool old;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final te = Localizations.maybeLocaleOf(context)?.languageCode == 'te';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (old)
        Container(
          key: const Key('askodoxSeenBefore'),
          color: AskodoxLook.warnBg,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Text(askodoxWords(te, 'ఇంతకు ముందు చూసినవి ఇవి. కొత్తవి ఇంకా రాలేదు.', 'Seen earlier. The new ones are not here yet.'),
              style: TextStyle(fontSize: 13, color: AskodoxLook.warnText)),
        ),
      Expanded(child: child),
    ]);
  }
}
