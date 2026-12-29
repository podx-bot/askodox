import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';
import '../../../shared/maps/place_row.dart';
import '../../pos/data/pos_repository.dart';
import '../../pos/domain/marketplace_view.dart';
import '../../pos/presentation/pos_common.dart';
import 'marketplace_widgets.dart';
import 'step_kit.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../../core/i18n/how_many.dart';

/// Owner 2026-12-11: ONE cart from many shops `/cart`. Top = the total, middle = each shop's lines with its promise
/// line, bottom = one button that asks the server for the preview (its own `reply` text) and then only
/// అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు). అవును checks out with the preview's totals_hash; a changed
/// cart shows the new preview again; సరిచెయ్యి stays on the cart to change it; కాదు leaves.
/// Owner 2026-12-22: Safe Pay is gone. Each shop is paid directly, on arrival or first when that shop asks (its line and the
/// preview say so before the yes).
class AskodoxCartStepsScreen extends ConsumerStatefulWidget {
  const AskodoxCartStepsScreen({super.key});

  @override
  ConsumerState<AskodoxCartStepsScreen> createState() => _CartStepsState();
}

class _CartStepsState extends ConsumerState<AskodoxCartStepsScreen> {
  AskodoxJson? _cart;
  Object? _error;
  bool _busy = false;
  String _kind = 'takeaway';
  final _address = TextEditingController();
  LatLng? _at;
  final _phone = TextEditingController();
  final _name = TextEditingController();

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    for (final c in [_address, _phone, _name]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final c = await _repo.cartView();
      if (mounted) {
        setState(() {
          _cart = c;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _remove(String businessId, String productId) async {
    try {
      final c = await _repo.cartSet(businessId, productId, 0);
      if (mounted) setState(() => _cart = c);
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(!AskodoxLook.fresh || askodoxPosTe(context)));
    }
  }

  /// Ordered once, also when the answer was lost and he orders again.
  final _once = AskodoxSaveOnce();

  AskodoxJson _body({String totalsHash = ''}) => {
        'kind': _kind,
        if (_kind == 'delivery') 'address': _address.text.trim(),
        if (_kind == 'delivery' && _at != null) ...{'lat': _at!.latitude, 'lng': _at!.longitude},
        'phone': _phone.text.trim(),
        'name': _name.text.trim(),
        if (totalsHash.isNotEmpty) 'totals_hash': totalsHash,
      };

  /// Preview -> అవును / సరిచెయ్యి / కాదు; a changed cart shows the new preview again (at most a few times).
  Future<void> _checkout() async {
    if (_busy) return;
    final te = askodoxPosTe(context);
    setState(() => _busy = true);
    try {
      var preview = await _repo.cartPreview(_body());
      for (var round = 0; round < 4; round++) {
        if (!mounted) return;
        final answer = await askodoxAskYesNoStop(context,
            keyPrefix: 'askodoxCartPreview',
            title: askodoxBoth(te, 'ఇలా ఆర్డర్ చేయనా?', 'Order like this?'),
            text: '${preview['reply'] ?? ''}');
        if (!mounted) return;
        if (answer == 'no') {
          if (context.canPop()) context.pop();
          return;
        }
        if (answer == 'edit') {
          // సరిచెయ్యి: the cart stays open -- counts, lines, delivery / address are changed right here.
          askodoxPosSnack(context, askodoxBoth(te, 'ఇక్కడే మార్చండి, తర్వాత మళ్ళీ ఆర్డర్ నొక్కండి', 'Change it here, then order again'));
          return;
        }
        if (answer != 'yes') return;
        try {
          final said = _body(totalsHash: '${preview['totals_hash'] ?? ''}');
          final basket = await _once.save(said, (id) => _repo.cartCheckout({...said, 'client_txn_id': id}));
          if (mounted) await _after(basket);
          return;
        } on AskodoxPosException catch (e) {
          final fresh = askodoxChangedPreview(e);
          if (fresh == null || e.code == 'nothing') rethrow;
          preview = fresh;
          if (mounted) askodoxPosSnack(context, askodoxBoth(te, 'కార్ట్ మారింది, కొత్తది చూడండి', 'The cart changed'));
        }
      }
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(!AskodoxLook.fresh || askodoxPosTe(context)));
    } finally {
      if (mounted) setState(() => _busy = false);
      unawaited(_load());
    }
  }

  /// After the one yes: one order -> its own page; several -> back, each order stands in the live orders.
  Future<void> _after(AskodoxJson basket) async {
    askodoxPosSnack(context, '${basket['reply'] ?? ''}');
    final orders = askodoxPosList(basket['orders']);
    if (orders.length == 1) {
      context.pushReplacement('/order-desk/track/${orders.first['order_id']}');
    } else if (context.canPop()) {
      context.pop();
    }
  }

  /// One less / one more, on the line itself (the new look). The line's note stays with it.
  Future<void> _count(String businessId, AskodoxJson line, double qty) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final c = await _repo.cartSet(businessId, '${line['product_id']}', qty, note: '${line['note'] ?? ''}');
      if (mounted) setState(() => _cart = c);
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(askodoxPosTe(context)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The new look: the shop, its promise, then one line for each thing with "− 2 +".
  Widget _calmShop(AskodoxJson s) {
    final te = askodoxPosTe(context);
    final bid = '${s['business_id']}';
    final said = askodoxPosMap(s['promise_text']);
    final promise = !te && '${said['en'] ?? ''}'.isNotEmpty ? '${said['en']}' : askodoxCartPromiseTe(s);
    TextStyle words(Color c, [FontWeight w = FontWeight.w400]) => TextStyle(fontSize: 16, height: 1.35, fontWeight: w, color: c);
    return AskodoxStepCard(
      key: Key('askodoxCartShop_$bid'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Text('${s['name'] ?? ''}', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AskodoxLook.text))),
          const SizedBox(width: 8),
          Text(askodoxStepPaise(askodoxPosInt(s['total_paise'])),
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AskodoxLook.text, fontFeatures: AskodoxLook.figures)),
        ]),
        if (promise.isNotEmpty) Text(promise, key: Key('askodoxCartPromise_$bid'), style: words(AskodoxLook.accentText)),
        for (final l in askodoxPosList(s['lines']))
          Builder(builder: (context) {
            final qty = (l['qty'] as num?)?.toDouble() ?? 0;
            final fine = l['ok'] != false;
            final why = '${l['why'] ?? ''}';
            // More than the shop has: the count stays, so one tap less puts it right.
            final short = !fine && why == 'short';
            final left = (l['only_left'] as num?)?.toDouble();
            final most = left == null || left > 50 ? 50.0 : left;
            final name = te && '${l['name_te'] ?? ''}'.isNotEmpty ? '${l['name_te']}' : '${l['name'] ?? ''}';
            final reason = switch (why) {
              'short' => te ? '${askodoxQtyText(left ?? 0)} మాత్రమే ఉంది' : askodoxFill('Only {0} left', [askodoxQtyText(left ?? 0)]),
              'ask_price' => askodoxWords(te, 'ధర షాప్‌ని అడగండి', 'Ask the shop for the price'),
              'not_on_menu' => askodoxWords(te, 'ఈ రోజు మెనూలో లేదు', 'Not on the menu today'),
              _ => askodoxWords(te, 'ఈ రోజు అయిపోయింది', 'Finished for today'),
            };
            return Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(name.isEmpty ? askodoxWords(te, 'ఒక ఐటమ్', 'An item') : name, style: words(AskodoxLook.text)),
                    Text(fine ? askodoxStepPaise(askodoxPosInt(l['line_paise'] ?? l['price_paise'])) : reason,
                        style: TextStyle(fontSize: 15, color: fine ? AskodoxLook.muted : AskodoxLook.bad)),
                  ]),
                ),
                if ((fine || short) && qty == qty.roundToDouble())
                  AskodoxStepCount(
                    count: askodoxQtyText(qty),
                    lessKey: Key('askodoxCartRemove_${l['product_id']}'),
                    moreKey: Key('askodoxCartMore_${l['product_id']}'),
                    onLess: _busy ? null : () => unawaited(_count(bid, l, qty - 1)),
                    onMore: _busy || qty + 1 > most ? null : () => unawaited(_count(bid, l, qty + 1)),
                  )
                else ...[
                  Text('× ${askodoxQtyText(qty)}', style: words(AskodoxLook.text)),
                  TextButton(
                    key: Key('askodoxCartRemove_${l['product_id']}'),
                    onPressed: () => _remove(bid, '${l['product_id']}'),
                    child: Text(askodoxWords(te, 'తీసేయి', 'Remove')),
                  ),
                ],
              ]),
            );
          }),
        // What is wrong with a line stands on that line; here only what is about the whole shop (closed, no delivery).
        for (final p in askodoxPosList(s['problems']))
          if ('${p['product_id'] ?? ''}'.isEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(askodoxOneTongue('${p['text'] ?? ''}', te), style: words(AskodoxLook.warnStrong))),
      ]),
    );
  }

  Widget _shop(AskodoxJson s) {
    if (AskodoxLook.fresh) return _calmShop(s);
    final bid = '${s['business_id']}';
    final promise = askodoxCartPromiseTe(s);
    return Card(
      key: Key('askodoxCartShop_$bid'),
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
                child: Text('${s['name'] ?? ''}',
                    style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: askodoxStepInk))),
            Text(askodoxStepPaise(askodoxPosInt(s['total_paise'])), style: const TextStyle(fontWeight: FontWeight.w800)),
          ]),
          if (promise.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(promise, key: Key('askodoxCartPromise_$bid'), style: TextStyle(color: askodoxStepInfo)),
            ),
          for (final l in askodoxPosList(s['lines']))
            Row(children: [
              Expanded(
                child: Text(
                  '${'${l['name_te'] ?? ''}'.isNotEmpty ? l['name_te'] : l['name']} × '
                  '${askodoxQtyText((l['qty'] as num?)?.toDouble() ?? 0)}'
                  '${l['ok'] == false ? '  — ${l['why'] ?? ''}' : ''}',
                  style: TextStyle(color: l['ok'] == false ? askodoxStepBad : askodoxStepInk),
                ),
              ),
              Text(askodoxStepPaise(askodoxPosInt(l['line_paise'] ?? l['price_paise']))),
              TextButton(
                key: Key('askodoxCartRemove_${l['product_id']}'),
                onPressed: () => _remove(bid, '${l['product_id']}'),
                child: Text(askodoxBoth(askodoxPosTe(context), 'తీసేయి', 'Remove')),
              ),
            ]),
          for (final p in askodoxPosList(s['problems']))
            Text('${p['text'] ?? ''}', style: TextStyle(color: askodoxStepWarn)),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cart = _cart;
    final te = askodoxPosTe(context);
    final shops = cart == null ? const <AskodoxJson>[] : askodoxCartShops(cart);
    return AskodoxStepScaffold(
      title: askodoxBoth(te, 'నా కార్ట్', 'My cart'),
      step: 1,
      total: 1,
      question: shops.isEmpty ? null : askodoxStepPaise(askodoxPosInt(cart?['total_paise'])),
      hint: shops.isEmpty ? null : (AskodoxLook.fresh && shops.length == 1 ? askodoxWords(te, 'ఒక షాపు నుంచి', 'From one shop') : askodoxBoth(te, askodoxHowMany(shops.length, 'షాపు', 'షాపులు'), AskodoxLook.fresh ? '${shops.length} shops' : 'shops')),
      body: _error != null && cart == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : cart == null
              ? const AskodoxPageLoading()
              : shops.isEmpty
                  ? AskodoxLook.fresh
                      ? AskodoxStepEmpty(
                          title: askodoxWords(te, 'కార్ట్ ఖాళీగా ఉంది', 'Your cart is empty'),
                          titleKey: const Key('askodoxCartEmpty'),
                          why: askodoxWords(te, 'షాప్ మెనూలో నచ్చినవి కార్ట్‌లో పెడితే, ఇక్కడ అన్నీ ఒకేసారి ఆర్డర్ చేయవచ్చు.',
                              'Put what you like from a shop menu in the cart, then order it all from here at once.'),
                          actionLabel: askodoxWords(te, 'షాప్ వెతకనా?', 'Find a shop'),
                          actionKey: const Key('askodoxCartFindShop'),
                          onAction: () => context.push('/order-desk/enter'))
                      : const Center(child: Text('కార్ట్ ఖాళీ (The cart is empty)', key: Key('askodoxCartEmpty')))
                  : ListView(padding: const EdgeInsets.all(12), children: [
                      for (final s in shops) _shop(s),
                      const SizedBox(height: 8),
                      Wrap(spacing: 8, children: [
                        for (final k in const ['takeaway', 'delivery'])
                          ChoiceChip(
                            key: Key('askodoxCartKind_$k'),
                            label: Text(k == 'delivery' ? askodoxBoth(te, 'డెలివరీ', 'Delivery') : askodoxBoth(te, 'పార్సిల్', 'Takeaway')),
                            selected: _kind == k,
                            onSelected: (_) => setState(() => _kind = k),
                          ),
                      ]),
                      if (_kind == 'delivery') ...[
                        const SizedBox(height: 8),
                        AskodoxPlaceRow(
                          boxKey: const Key('askodoxCartAddress'),
                          mapKey: const Key('askodoxCartMap'),
                          controller: _address,
                          point: _at,
                          onPoint: (at) => setState(() => _at = at),
                          te: te,
                          label: askodoxWords(te, 'డెలివరీ అడ్రస్', 'Delivery address'),
                          title: askodoxWords(te, 'డెలివరీ చోటు', 'Delivery spot'),
                        ),
                        const SizedBox(height: 8),
                      ],
                      TextField(
                        key: const Key('askodoxCartPhone'),
                        controller: _phone,
                        keyboardType: TextInputType.phone,
                        decoration: InputDecoration(labelText: askodoxBoth(te, 'ఫోన్', 'Phone')),
                      ),
                    ]),
      bottom: shops.isEmpty
          ? null
          : AskodoxStepBottom(
              buttonKey: const Key('askodoxCartCheckout'),
              label: askodoxBoth(te, 'ఆర్డర్ చూడు', 'Check the order'),
              icon: Icons.shopping_bag_outlined,
              busy: _busy,
              onPressed: _checkout,
            ),
    );
  }
}
