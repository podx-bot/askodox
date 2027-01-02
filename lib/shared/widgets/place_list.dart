import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../../core/providers/backend_providers.dart';
import '../../features/business/presentation/biz_hub.dart' show askodoxBizAllowed, askodoxBizHubProvider;
import '../../features/home/application/my_place.dart';
import '../../features/money_home/money_home_store.dart' show askodoxMyShopsProvider;
import '../../features/pos/data/pos_repository.dart';
import '../../features/pos/domain/pos_money.dart' show askodoxShortPaise;

/// WHERE I CAN STAND (owner 2027-01-02, docs/designs/one-name-on-top/): Me, every business of mine by its own name, and a new
/// one. The same list opens from the name on top and stands open on the three lines: there is nowhere else to choose.
class AskodoxPlaceList extends ConsumerWidget {
  const AskodoxPlaceList({super.key, required this.te, required this.onDone});
  final bool te;

  /// A place was chosen: the sheet / drawer closes.
  final VoidCallback onDone;

  String _kind(AskodoxJson shop) {
    final names = askodoxPosMap(shop['kit'])['names'];
    final kind = names is List && names.isNotEmpty ? askodoxPosMap(names.first) : const <String, Object?>{};
    return [
      if ('${kind['te'] ?? ''}'.isNotEmpty) askodoxWords(te, '${kind['te']}', '${kind['en'] ?? ''}'),
      if ('${shop['role']}' != 'owner') askodoxWords(te, 'నేను ఇక్కడ సిబ్బంది', 'I work here'),
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final now = ref.watch(askodoxPlaceProvider);
    final signedIn = ref.watch(authSessionProvider).user != null;
    final all = signedIn ? ref.watch(askodoxMyShopsProvider) : const AsyncValue<List<AskodoxJson>>.data([]);
    final shops = askodoxLivingShops(all.valueOrNull ?? const []);
    // What still waits in the business in view (the day's sales stand big on Home). Money only with the owner's tick.
    String waits() {
      if (!now.seller || now.shop.isEmpty) return '';
      final pair = ref.watch(askodoxBizHubProvider(now.shop)).valueOrNull;
      if (pair == null) return '';
      final hub = pair.$2;
      return [
        if (askodoxBizAllowed('reports', pair.$1) && askodoxHubShows(hub, 'dues'))
          '${askodoxWords(te, 'బాకీ', 'Dues')} ${askodoxShortPaise(askodoxPosInt(askodoxPosMap(hub['dues'])['paise']))}',
        '${askodoxWords(te, 'కొత్త ఆర్డర్లు', 'New orders')} ${askodoxPosInt(askodoxPosMap(hub['orders'])['new'])}',
      ].join(' · ');
    }

    void go(AskodoxMyPlace place) {
      final here = place.isAt(now);
      onDone();
      if (here) return;
      askodoxGoToPlace(ref, context, place);
    }

    Widget row({required Key key, required IconData icon, required String name, String line = '', String more = '', bool on = false, required VoidCallback onTap}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Semantics(
            button: true,
            selected: on,
            child: Material(
              color: on ? AskodoxLook.raised : AskodoxLook.sheet,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                  side: BorderSide(color: on ? AskodoxLook.accent : AskodoxLook.line, width: on ? 2 : 1.2)),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: key,
                onTap: onTap,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 58),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                    child: Row(children: [
                      Icon(icon, size: 26, color: AskodoxLook.accentText),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                          Text(name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 18, height: 1.3, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
                          if (line.isNotEmpty)
                            Text(line,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 14.5, height: 1.35, color: AskodoxLook.muted)),
                          if (more.isNotEmpty)
                            Text(more,
                                key: const Key('askodoxMenuShopToday'),
                                style: TextStyle(fontSize: 14.5, height: 1.35, fontWeight: FontWeight.w600, color: AskodoxLook.accentText)),
                        ]),
                      ),
                      if (on) Icon(Icons.check_circle_rounded, size: 24, color: AskodoxLook.accentInk),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        );

    return Column(key: const Key('askodoxPlaceList'), crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      row(
          key: const ValueKey('askodoxPlace-me'),
          icon: Icons.person_rounded,
          name: const AskodoxMyPlace.me().label(te),
          line: askodoxWords(te, 'కొనేవి, ఇంటి పనులు', 'Buying, home things'),
          on: !now.seller,
          onTap: () => go(const AskodoxMyPlace.me())),
      for (final s in shops)
        row(
            key: ValueKey('askodoxPlace-${s['id']}'),
            icon: Icons.storefront_outlined,
            name: '${s['name'] ?? ''}',
            line: _kind(s),
            more: now.seller && now.shop == '${s['id']}' ? waits() : '',
            on: now.seller && now.shop == '${s['id']}',
            onTap: () => go(AskodoxMyPlace.business('${s['id']}', name: '${s['name'] ?? ''}'.trim()))),
      if (all.hasError && shops.isEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
          child: Row(children: [
            Expanded(
                child: Text(askodoxWords(te, 'మీ షాప్ వివరాలు ఇప్పుడు రాలేదు.', 'Your shop details did not come just now.'),
                    style: TextStyle(fontSize: 14.5, color: AskodoxLook.muted))),
            TextButton(
                key: const Key('askodoxPlaceRetry'),
                onPressed: () => ref.invalidate(askodoxMyShopsProvider),
                child: Text(askodoxWords(te, 'మళ్లీ ప్రయత్నించండి', 'Try again'))),
          ]),
        )
      else if (!all.isLoading || shops.isNotEmpty)
        row(
            key: const ValueKey('askodoxPlace-new'),
            icon: Icons.add_rounded,
            name: shops.isEmpty ? askodoxWords(te, 'కొత్త షాప్ / పని', 'A new shop or work') : askodoxWords(te, 'కొత్త షాప్', 'Add a shop'),
            line: shops.isEmpty ? askodoxWords(te, 'మీ షాప్, మీ పని ఇక్కడ పెట్టండి', 'Put your shop or your work here') : '',
            on: now.seller && shops.isEmpty,
            onTap: () {
              // The first one: "what do you do?" stands on that side's Home. Another shop: its own form.
              if (shops.isEmpty) return go(const AskodoxMyPlace.business(''));
              final router = GoRouter.of(context);
              onDone();
              unawaited(router.push('/me/auto-setup'));
            }),
    ]);
  }
}

/// The list from the name on top.
Future<void> askodoxShowPlaces(BuildContext context, {required bool te}) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AskodoxLook.bgTop,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (sheet) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheet).height * .78),
          child: SingleChildScrollView(
            key: const Key('askodoxPlaces'),
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 0, 6, 12),
                child: Text(askodoxWords(te, 'ఎవరి పని?', 'Whose work is it?'),
                    style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
              ),
              AskodoxPlaceList(te: te, onDone: () => Navigator.of(sheet).pop()),
            ]),
          ),
        ),
      ),
    );
