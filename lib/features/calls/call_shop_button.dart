import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

/// "ASKODOX call" to a shop from the place the customer is looking at (owner 2026-12-02): the shop page, an item,
/// an order, a delivery, a bill / baaki. The call carries that place, so ASKODOX Answer answers from it.
String askodoxCallShopRoute(String business, {String about = 'shop', String ref = ''}) =>
    '/call/new?business=${Uri.encodeQueryComponent(business)}&about=$about'
    '${ref.isEmpty ? '' : '&ref=${Uri.encodeQueryComponent(ref)}'}';

/// A call from an order (owner 2026-12-02): `who` = shop / delivery (customer side) or customer (shop side).
String askodoxCallOrderRoute(String order, {String who = 'shop'}) =>
    '/call/new?order=${Uri.encodeQueryComponent(order)}&who=$who';

class AskodoxCallShopButton extends StatelessWidget {
  const AskodoxCallShopButton({super.key, required this.business, this.about = 'shop', this.ref = ''});

  final String business;
  final String about;
  final String ref;

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    return OutlinedButton.icon(
      key: Key('askodoxCallShop-$about'),
      onPressed: business.isEmpty ? null : () => context.push(askodoxCallShopRoute(business, about: about, ref: ref)),
      icon: const Icon(Icons.call_rounded),
      label: Text(te ? 'ASKODOX కాల్' : 'ASKODOX call'),
    );
  }
}
