import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../../shared/widgets/big_tile.dart';
import '../trips/presentation/join_partner_screen.dart' show askodoxMyPartnerProvider;
import 'shop_setup_card.dart';

/// Ways to earn that need no shop: (kind on `/me/join-partner?as=`, icon, te, en).
const askodoxPartnerKinds = <(String, IconData, String, String)>[
  ('delivery', Icons.delivery_dining_rounded, 'డెలివరీ', 'Delivery'),
  ('driver', Icons.directions_car, 'డ్రైవర్', 'Driver'),
  ('home', Icons.home_repair_service_rounded, 'రిపేర్, ఇంటి పనులు', 'Repairs, home jobs'),
];

List<AskodoxBigTile> askodoxPartnerTiles(bool te, void Function(String kind) onPick) => [
      for (final (id, icon, tel, en) in askodoxPartnerKinds)
        AskodoxBigTile(
            key: ValueKey('askodoxEarn-$id'), icon: icon, label: te ? tel : askodoxInWords(en), onTap: () => onPick(id)),
    ];

/// My Business with no shop yet (owner 2026-12-29: "who earns registers in Business, who spends is Me; each work has its
/// own registration"): ONE question, what do you do? A shop opens the shop's setup, the rest their own short form.
/// A person needs no shop to earn. The same number stays the same person on both sides.
class AskodoxEarnStart extends ConsumerStatefulWidget {
  const AskodoxEarnStart({super.key, required this.onCreated});
  final Future<void> Function(String businessId) onCreated;

  @override
  ConsumerState<AskodoxEarnStart> createState() => _AskodoxEarnStartState();
}

class _AskodoxEarnStartState extends ConsumerState<AskodoxEarnStart> {
  bool _shop = false;

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    if (_shop) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const Key('askodoxEarnBack'),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => setState(() => _shop = false),
            icon: const Icon(Icons.arrow_back),
            label: Text(askodoxWords(te, 'వేరే పని', 'Another work')),
          ),
        ),
        Expanded(child: AskodoxShopSetupCard(onCreated: widget.onCreated)),
      ]);
    }
    final applied = ref.watch(askodoxMyPartnerProvider).valueOrNull;
    return ListView(key: const Key('askodoxEarnStart'), padding: const EdgeInsets.all(16), children: [
      Text(askodoxWords(te, 'మీరు ఏం చేస్తారు?', 'What work do you do?'),
          style: TextStyle(fontSize: 24, height: 1.4, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
      const SizedBox(height: 12),
      AskodoxBigTiles(tiles: [
        AskodoxBigTile(
            key: const ValueKey('askodoxEarn-shop'),
            wide: true,
            icon: Icons.storefront_rounded,
            label: askodoxWords(te, 'షాప్ / బిజినెస్', 'Shop / business'),
            onTap: () => setState(() => _shop = true)),
        // Applied already = one door to where it stands, not the same form three times.
        if (applied == null)
          ...askodoxPartnerTiles(te, (kind) => unawaited(context.push('/me/join-partner?as=$kind')))
        else ...[
          AskodoxBigTile(
              key: const ValueKey('askodoxEarn-applied'),
              icon: Icons.delivery_dining_rounded,
              label: askodoxWords(te, 'నా పార్ట్‌నర్ దరఖాస్తు', 'My partner application'),
              onTap: () => unawaited(context.push('/me/join-partner'))),
          AskodoxBigTile(
              key: const ValueKey('askodoxEarn-deliveries'),
              icon: Icons.local_shipping_rounded,
              label: askodoxWords(te, 'నా డెలివరీ పని', 'My delivery work'),
              onTap: () => unawaited(context.push('/me/deliveries'))),
        ],
        AskodoxBigTile(
            key: const ValueKey('askodoxEarn-work'),
            icon: Icons.engineering_rounded,
            label: askodoxWords(te, 'వేరే వాళ్ళ దగ్గర పని', 'Work for others'),
            onTap: () => unawaited(context.push('/me/work'))),
      ]),
    ]);
  }
}
