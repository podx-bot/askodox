import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';
import '../../money_home/money_home_store.dart' show askodoxMyShopsProvider;
import '../../pos/data/pos_repository.dart' show AskodoxJson;
import '../application/my_place.dart';

/// "అమరావతి గ్రాండ్‌కి మారాను · తిరిగి నేను" (owner 2027-01-02, docs/designs/one-name-on-top/): the words went to another place and
/// the app went along. The way back stands there as long as the person is where the line says.
class AskodoxMovedLine extends ConsumerWidget {
  const AskodoxMovedLine({super.key, required this.from, required this.to, required this.te, required this.onBack});
  final AskodoxMyPlace from, to;
  final bool te;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // A name that was not on the phone yet when the talk moved comes with the list.
    String name(AskodoxMyPlace place) {
      if (place.name.isNotEmpty || place.shop.isEmpty) return place.label(te);
      for (final s in ref.watch(askodoxMyShopsProvider).valueOrNull ?? const <AskodoxJson>[]) {
        if ('${s['id']}' == place.shop) return '${s['name'] ?? ''}';
      }
      return place.label(te);
    }

    final here = ref.watch(askodoxPlaceProvider).isAt(to);
    final words = !to.seller
        ? askodoxWords(te, 'మీ సొంత పనికి మారాను', 'Now in your own side')
        : te ? '${name(to)} కి మారాను' : askodoxFill('Now in {0}', [name(to)]);
    final back = te ? 'తిరిగి ${name(from)}' : askodoxFill('Back to {0}', [name(from)]);
    return Center(
      child: Container(
        key: ValueKey('askodoxSideLine-${to.seller ? 'seller' : 'buyer'}'),
        margin: const EdgeInsets.symmetric(vertical: 10),
        padding: EdgeInsets.fromLTRB(16, 2, here ? 4 : 16, 2),
        decoration: BoxDecoration(color: AskodoxLook.raised, borderRadius: BorderRadius.circular(22)),
        child: Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(words,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AskodoxLook.accentInk)),
          ),
          if (here)
            TextButton(
              key: const Key('askodoxMovedBack'),
              style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  foregroundColor: AskodoxLook.accentText),
              onPressed: onBack,
              child: Text(back,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, decoration: TextDecoration.underline)),
            ),
        ]),
      ),
    );
  }
}
