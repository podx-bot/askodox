import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../plans/data/plans_repository.dart' show askodoxPayLauncherProvider;
import '../../pos/data/pos_repository.dart';
import '../../pos/domain/marketplace_view.dart';
import '../../pos/domain/pos_money.dart';
import '../../pos/presentation/pos_common.dart';
import 'marketplace_widgets.dart';
import 'step_kit.dart';

/// Owner 2026-12-11: ONE cart from many shops `/cart`. Top = the total, middle = each shop's lines with its promise
/// line, bottom = one button that asks the server for the preview (its own `reply` text) and then only
/// అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు). అవును checks out with the preview's totals_hash; a changed
/// cart shows the new preview again; సరిచెయ్యి stays on the cart to change it; కాదు leaves.
/// Safe pay (escrow) in TEST mode shows the TEST sheet with the escrow `reply` and the same three answers. With the
/// payment partner (flag payments.escrow, OFF by default) అవును opens the server's hosted Razorpay page (`pay_url`),
/// then "స్థితి చూడు (Check)" asks the server; only the server's signature check marks money as held.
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
  String _payWay = 'direct';
  final _address = TextEditingController();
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
      if (mounted) askodoxPosSnack(context, e.message(true));
    }
  }

  AskodoxJson _body({String totalsHash = '', String txn = ''}) => {
        'kind': _kind,
        'pay_way': _payWay,
        if (_kind == 'delivery') 'address': _address.text.trim(),
        'phone': _phone.text.trim(),
        'name': _name.text.trim(),
        if (totalsHash.isNotEmpty) 'totals_hash': totalsHash,
        if (txn.isNotEmpty) 'client_txn_id': txn,
      };

  /// Preview -> అవును / సరిచెయ్యి / కాదు; a changed cart shows the new preview again (at most a few times).
  Future<void> _checkout() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      var preview = await _repo.cartPreview(_body());
      for (var round = 0; round < 4; round++) {
        if (!mounted) return;
        final answer = await askodoxAskYesNoStop(context,
            keyPrefix: 'askodoxCartPreview',
            title: 'ఇలా ఆర్డర్ చేయనా? (Order like this?)',
            text: '${preview['reply'] ?? ''}');
        if (!mounted) return;
        if (answer == 'no') {
          if (context.canPop()) context.pop();
          return;
        }
        if (answer == 'edit') {
          // సరిచెయ్యి: the cart stays open -- counts, lines, delivery / address are changed right here.
          askodoxPosSnack(context, 'ఇక్కడే మార్చండి, తర్వాత మళ్ళీ ఆర్డర్ నొక్కండి (Change it here, then order again)');
          return;
        }
        if (answer != 'yes') return;
        try {
          final basket = await _repo.cartCheckout(
              _body(totalsHash: '${preview['totals_hash'] ?? ''}', txn: askodoxNewTxnId()));
          if (mounted) await _after(basket);
          return;
        } on AskodoxPosException catch (e) {
          final fresh = askodoxChangedPreview(e);
          if (fresh == null || e.code == 'nothing') rethrow;
          preview = fresh;
          if (mounted) askodoxPosSnack(context, 'కార్ట్ మారింది, కొత్తది చూడండి (The cart changed)');
        }
      }
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(true));
    } finally {
      if (mounted) setState(() => _busy = false);
      unawaited(_load());
    }
  }

  /// After the one yes: a safe-pay basket in TEST mode asks pay అవును / సరిచెయ్యి / కాదు on the TEST sheet.
  /// సరిచెయ్యి sends nothing: the orders stay unpaid and their page opens to change or pay there.
  Future<void> _after(AskodoxJson basket) async {
    final basketId = '${basket['id'] ?? ''}';
    if ('${basket['pay_way']}' == 'escrow' && basketId.isNotEmpty) {
      var escrow = askodoxPosMap(basket['escrow']);
      if (escrow.isEmpty) escrow = await _repo.escrowView(basketId);
      if (!mounted) return;
      if (askodoxEscrowIsTest(escrow)) {
        final answer = await askodoxAskYesNoStop(context,
            keyPrefix: 'askodoxCartEscrow', title: 'సేఫ్ పే (Safe pay)', text: '${escrow['reply'] ?? ''}', test: true);
        if (answer == 'edit' && mounted) {
          askodoxPosSnack(context, _notPaidYet);
        } else if (answer != null && mounted) {
          final out = await _repo.escrowPay(basketId, answer);
          if (mounted) askodoxPosSnack(context, '${out['reply'] ?? ''}');
        }
      } else {
        await _partnerPay(basketId, escrow, '${basket['reply'] ?? ''}');
      }
    } else {
      askodoxPosSnack(context, '${basket['reply'] ?? ''}');
    }
    if (!mounted) return;
    final orders = askodoxPosList(basket['orders']);
    if (orders.length == 1) {
      context.pushReplacement('/order-desk/track/${orders.first['order_id']}');
    } else if (context.canPop()) {
      context.pop();
    }
  }

  static const _notPaidYet = 'డబ్బు ఇంకా కట్టలేదు. ఆర్డర్ పేజీలో మార్చండి లేదా కట్టండి (Not paid yet: change or pay on the order page)';

  /// Safe pay through the partner: అవును opens the hosted checkout page, కాదు cancels the unpaid orders,
  /// సరిచెయ్యి sends nothing (the order page opens to change or pay there).
  Future<void> _partnerPay(String basketId, AskodoxJson escrow, String fallback) async {
    final url = Uri.tryParse('${escrow['pay_url'] ?? ''}');
    if ('${escrow['status']}' != 'CREATED' || url == null || !url.hasScheme) {
      askodoxPosSnack(context, '${escrow['reply'] ?? fallback}');
      return;
    }
    final answer = await askodoxAskYesNoStop(context,
        keyPrefix: 'askodoxCartEscrowLive', title: 'సేఫ్ పే (Safe pay)', text: '${escrow['reply'] ?? ''}');
    if (!mounted || answer == null) return;
    if (answer == 'edit') {
      askodoxPosSnack(context, _notPaidYet);
      return;
    }
    try {
      if (answer != 'yes') {
        final out = await _repo.escrowPay(basketId, answer);
        if (mounted) askodoxPosSnack(context, '${out['reply'] ?? ''}');
        return;
      }
      await ref.read(askodoxPayLauncherProvider)(url);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('సేఫ్ పే (Safe pay)'),
          content: const Text('Razorpay పేజీలో కట్టాక ఇక్కడ "స్థితి చూడు" నొక్కండి. (After paying, tap Check.)'),
          actions: [
            TextButton(
              key: const Key('askodoxCartEscrowLater'),
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('తర్వాత (Later)'),
            ),
            FilledButton(
              key: const Key('askodoxCartEscrowCheck'),
              onPressed: () async {
                final now = await _repo.escrowView(basketId);
                if (ctx.mounted) Navigator.of(ctx).pop();
                if (mounted) askodoxPosSnack(context, '${now['reply'] ?? now['status'] ?? ''}');
              },
              child: const Text('స్థితి చూడు (Check)'),
            ),
          ],
        ),
      );
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(true));
    }
  }

  Widget _shop(AskodoxJson s) {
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
            Text(askodoxPaise(askodoxPosInt(s['total_paise'])), style: const TextStyle(fontWeight: FontWeight.w800)),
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
              Text(askodoxPaise(askodoxPosInt(l['line_paise'] ?? l['price_paise']))),
              TextButton(
                key: Key('askodoxCartRemove_${l['product_id']}'),
                onPressed: () => _remove(bid, '${l['product_id']}'),
                child: const Text('తీసేయి (Remove)'),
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
    final shops = cart == null ? const <AskodoxJson>[] : askodoxCartShops(cart);
    final escrowOk = cart?['escrow_possible'] == true;
    return AskodoxStepScaffold(
      title: 'నా కార్ట్ (My cart)',
      step: 1,
      total: 1,
      question: shops.isEmpty ? null : askodoxPaise(askodoxPosInt(cart?['total_paise'])),
      hint: shops.isEmpty ? null : '${shops.length} షాపులు (shops)',
      body: _error != null && cart == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : cart == null
              ? const Center(child: CircularProgressIndicator())
              : shops.isEmpty
                  ? const Center(child: Text('కార్ట్ ఖాళీ (The cart is empty)', key: Key('askodoxCartEmpty')))
                  : ListView(padding: const EdgeInsets.all(12), children: [
                      for (final s in shops) _shop(s),
                      const SizedBox(height: 8),
                      Wrap(spacing: 8, children: [
                        for (final k in const ['takeaway', 'delivery'])
                          ChoiceChip(
                            key: Key('askodoxCartKind_$k'),
                            label: Text(k == 'delivery' ? 'డెలివరీ (Delivery)' : 'పార్సిల్ (Takeaway)'),
                            selected: _kind == k,
                            onSelected: (_) => setState(() => _kind = k),
                          ),
                        if (escrowOk)
                          for (final w in const ['direct', 'escrow'])
                            ChoiceChip(
                              key: Key('askodoxCartPay_$w'),
                              label: Text(w == 'escrow' ? 'సేఫ్ పే (Safe pay)' : 'షాప్‌కి నేరుగా (Direct)'),
                              selected: _payWay == w,
                              onSelected: (_) => setState(() => _payWay = w),
                            ),
                      ]),
                      if (_kind == 'delivery')
                        TextField(
                          key: const Key('askodoxCartAddress'),
                          controller: _address,
                          decoration: const InputDecoration(labelText: 'అడ్రస్ (Address)'),
                        ),
                      TextField(
                        key: const Key('askodoxCartPhone'),
                        controller: _phone,
                        keyboardType: TextInputType.phone,
                        decoration: const InputDecoration(labelText: 'ఫోన్ (Phone)'),
                      ),
                    ]),
      bottom: shops.isEmpty
          ? null
          : AskodoxStepBottom(
              buttonKey: const Key('askodoxCartCheckout'),
              label: 'ఆర్డర్ చూడు (Check the order)',
              icon: Icons.shopping_bag_outlined,
              busy: _busy,
              onPressed: _checkout,
            ),
    );
  }
}
