import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/theme/askodox_look.dart';
import '../pos/data/pos_repository.dart';
import '../pos/domain/pos_commands.dart';
import 'call_shop_button.dart';
import '../../shared/widgets/icon_tips.dart';

/// Owner 2026-12-02: an ASKODOX call to a shop is ALSO the order. While ASKODOX Answer talks, the caller's screen
/// follows the talk in steps -- what (menu) -> parcel or delivery -> UPI or cash -> send -> placed + pay -- and the
/// caller can speak or tap at every step. Spoken words are matched to the shop's OWN menu on the phone
/// ([askodoxParsePosOrder]: no AI, no cost); anything else goes on to ASKODOX Answer. The order is an ordinary
/// front-desk order (the same rules, auto-accept and owner push as a QR order); UPI goes straight to the owner.
enum AskodoxCallOrderStep { loading, closed, what, way, pay, confirm, placed }

/// Words a caller uses for each choice (any of te / en / Tenglish / hi).
const _parcelWords = ['parcel', 'takeaway', 'take away', 'పార్సెల్', 'పార్శిల్', 'పార్సిల్', 'पार्सल'];
const _deliveryWords = ['delivery', 'deliver', 'ఇంటికి', 'డెలివరీ', 'డెలివరి', 'डिलीवरी', 'घर'];
const _upiWords = ['upi', 'phonepe', 'phone pe', 'gpay', 'google pay', 'paytm', 'online', 'యూపీఐ', 'ఆన్‌లైన్', 'ఫోన్ పే'];
const _cashWords = ['cash', 'క్యాష్', 'నగదు', 'డబ్బులు', 'नकद', 'कैश'];
const _yesWords = ['yes', 'ok', 'send', 'order', 'confirm', 'అవును', 'సరే', 'పంపు', 'పంపండి', 'ఆర్డర్', 'हाँ', 'हां'];

bool _says(String words, List<String> list) {
  final w = words.toLowerCase();
  return list.any(w.contains);
}

class AskodoxCallOrderController extends ChangeNotifier {
  AskodoxCallOrderController(this._repo, this.businessId, {required this.te, required this.speak});

  final AskodoxPosRepository _repo;
  final String businessId;
  final bool te;

  /// Speaks a line in the app voice (the call screen's speaker).
  final void Function(String line) speak;

  AskodoxCallOrderStep step = AskodoxCallOrderStep.loading;
  List<AskodoxJson> menu = const [];
  final Map<String, int> qty = {}; // product id -> pieces
  String way = ''; // takeaway | delivery
  String pay = ''; // online | cash
  String address = '';
  String error = '';
  AskodoxJson? order;
  Timer? _poll;

  String _t(String teText, String enText) => te ? teText : enText;

  List<AskodoxJson> get available => [for (final m in menu) if (m['available'] != false) m];

  int get totalPaise {
    var sum = 0;
    for (final m in menu) {
      final n = qty['${m['id']}'] ?? 0;
      if (n > 0) sum += askodoxPosInt(m['price_paise']) * n;
    }
    return sum;
  }

  String rupees(int paise) => '₹${paise ~/ 100}';

  Future<void> load() async {
    try {
      final shop = await _repo.deskResolve(businessId);
      menu = askodoxPosList(shop['menu']);
      step = shop['open'] == true && available.isNotEmpty ? AskodoxCallOrderStep.what : AskodoxCallOrderStep.closed;
    } catch (_) {
      step = AskodoxCallOrderStep.closed;
    }
    notifyListeners();
  }

  void add(String id, int by) {
    final n = (qty[id] ?? 0) + by;
    if (n <= 0) {
      qty.remove(id);
    } else {
      qty[id] = n > 50 ? 50 : n;
    }
    notifyListeners();
  }

  void next() {
    if (step == AskodoxCallOrderStep.what && qty.isNotEmpty) {
      step = AskodoxCallOrderStep.way;
      speak(_t('${qty.length} ఐటమ్స్, ${rupees(totalPaise)}. పార్సెల్ ఆ, డెలివరీ ఆ?',
          '${qty.length} items, ${rupees(totalPaise)}. Parcel or delivery?'));
    }
    notifyListeners();
  }

  void chooseWay(String value) {
    way = value;
    step = AskodoxCallOrderStep.pay;
    speak(_t('UPI ఆ, క్యాష్ ఆ?', 'UPI or cash?'));
    notifyListeners();
  }

  void choosePay(String value) {
    pay = value;
    step = AskodoxCallOrderStep.confirm;
    speak(_t('మొత్తం ${rupees(totalPaise)}. ఆర్డర్ పంపమంటారా?', 'Total ${rupees(totalPaise)}. Shall I send the order?'));
    notifyListeners();
  }

  /// The caller's spoken words: handled here when they are about the order (true), else they go to ASKODOX Answer.
  bool hear(String words) {
    switch (step) {
      case AskodoxCallOrderStep.what:
        final refs = [
          for (final m in available)
            AskodoxPosItemRef(
                id: '${m['id']}',
                name: '${m['name']}',
                nameTe: '${m['name_te'] ?? ''}',
                unit: '${m['unit'] ?? 'pcs'}',
                itemNo: askodoxPosInt(m['item_no'])),
        ];
        var added = 0;
        for (final p in askodoxParsePosOrder(words, refs)) {
          final item = p.command.item;
          if (item == null) continue;
          if (p.command.kind == AskodoxPosCommandKind.add) {
            final pieces = ((p.command.qtyMilli ?? 1000) / 1000).ceil();
            qty[item.id] = pieces < 1 ? 1 : (pieces > 50 ? 50 : pieces);
            added++;
          } else if (p.command.kind == AskodoxPosCommandKind.remove) {
            qty.remove(item.id);
            added++;
          }
        }
        if (added > 0) {
          notifyListeners();
          next();
          return true;
        }
        return false;
      case AskodoxCallOrderStep.way:
        if (_says(words, _deliveryWords)) {
          chooseWay('delivery');
          return true;
        }
        if (_says(words, _parcelWords)) {
          chooseWay('takeaway');
          return true;
        }
        return false;
      case AskodoxCallOrderStep.pay:
        if (_says(words, _upiWords)) {
          choosePay('online');
          return true;
        }
        if (_says(words, _cashWords)) {
          choosePay('cash');
          return true;
        }
        return false;
      case AskodoxCallOrderStep.confirm:
        if (_says(words, _yesWords)) {
          unawaited(place());
          return true;
        }
        return false;
      default:
        return false;
    }
  }

  Future<void> place() async {
    if (way == 'delivery' && address.trim().length < 6) {
      error = _t('డెలివరీ అడ్రస్ రాయండి.', 'Write the delivery address.');
      speak(error);
      notifyListeners();
      return;
    }
    error = '';
    try {
      final placed = await _repo.deskPlace({
        'code': businessId,
        'kind': way,
        'items': [for (final e in qty.entries) {'product_id': e.key, 'qty': e.value}],
        if (way == 'delivery') 'address': address.trim(),
        'notes': _t('ASKODOX కాల్ నుంచి', 'From an ASKODOX call'),
        'client_txn_id': 'call-${DateTime.now().microsecondsSinceEpoch}',
      });
      order = placed;
      step = AskodoxCallOrderStep.placed;
      final id = '${placed['id'] ?? ''}';
      if (id.isNotEmpty && pay.isNotEmpty) {
        try {
          order = await _repo.deskPayChoice(id, pay);
        } catch (_) {}
      }
      speak(_t('ఆర్డర్ షాపుకి వెళ్ళింది.', 'Your order has gone to the shop.'));
      _poll = Timer.periodic(const Duration(seconds: 6), (_) => unawaited(_refresh()));
    } on AskodoxPosException catch (e) {
      error = e.message(te);
      speak(error);
    } catch (_) {
      error = _t('ఆర్డర్ పంపలేకపోయాను. మళ్ళీ నొక్కండి.', 'Could not send the order. Tap again.');
    }
    notifyListeners();
  }

  Future<void> _refresh() async {
    final id = '${order?['id'] ?? ''}';
    if (id.isEmpty) return;
    try {
      order = await _repo.deskMineOne(id);
      notifyListeners();
      final stage = '${order?['stage'] ?? ''}';
      if (const ['done', 'rejected', 'cancelled'].contains(stage) || upiLink.isNotEmpty) _poll?.cancel();
    } catch (_) {}
  }

  /// The owner's own UPI link with the bill amount (only once the shop billed the order).
  String get upiLink {
    for (final p in askodoxPosList(order?['pay'])) {
      final link = '${p['upi_link'] ?? ''}';
      if (link.isNotEmpty) return link;
    }
    return '';
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }
}

class AskodoxCallOrderPanel extends StatelessWidget {
  const AskodoxCallOrderPanel({super.key, required this.order, required this.te});

  final AskodoxCallOrderController order;
  final bool te;

  String _t(String teText, String enText) => te ? teText : enText;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: order,
        builder: (context, _) {
          final o = order;
          if (o.step == AskodoxCallOrderStep.loading || o.step == AskodoxCallOrderStep.closed) {
            return const SizedBox.shrink();
          }
          return Container(
            key: const Key('askodoxCallOrderPanel'),
            margin: const EdgeInsets.only(top: 8, bottom: 6),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
                color: AskodoxLook.sheet,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AskodoxLook.line)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (o.step == AskodoxCallOrderStep.what) ...[
                Text(_t('ఏం కావాలి? నొక్కండి లేదా చెప్పండి', 'What would you like? Tap or say it'),
                    style: const TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final m in o.available.take(12))
                    ActionChip(
                      key: ValueKey('askodoxCallOrderItem-${m['id']}'),
                      label: Text('${te && '${m['name_te'] ?? ''}'.isNotEmpty ? m['name_te'] : m['name']}'
                          ' ${o.rupees(askodoxPosInt(m['price_paise']))}'),
                      onPressed: () => o.add('${m['id']}', 1),
                    ),
                ]),
              ],
              if (o.qty.isNotEmpty && o.step != AskodoxCallOrderStep.placed) ...[
                const SizedBox(height: 8),
                for (final m in o.menu)
                  if ((o.qty['${m['id']}'] ?? 0) > 0)
                    Row(children: [
                      Expanded(child: Text('${te && '${m['name_te'] ?? ''}'.isNotEmpty ? m['name_te'] : m['name']}')),
                      if (o.step == AskodoxCallOrderStep.what)
                        IconButton(tooltip: askodoxIconTip(Icons.remove_circle_outline), 
                            onPressed: () => o.add('${m['id']}', -1), icon: const Icon(Icons.remove_circle_outline)),
                      Text('× ${o.qty['${m['id']}']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                      if (o.step == AskodoxCallOrderStep.what)
                        IconButton(tooltip: askodoxIconTip(Icons.add_circle_outline), onPressed: () => o.add('${m['id']}', 1), icon: const Icon(Icons.add_circle_outline)),
                    ]),
                Text('${_t('మొత్తం', 'Total')} ${o.rupees(o.totalPaise)}',
                    textAlign: TextAlign.end, style: const TextStyle(fontWeight: FontWeight.w900)),
              ],
              if (o.step == AskodoxCallOrderStep.what && o.qty.isNotEmpty)
                FilledButton(
                    key: const Key('askodoxCallOrderNext'),
                    onPressed: o.next,
                    child: Text(_t('తర్వాత', 'Next'))),
              if (o.step == AskodoxCallOrderStep.way)
                Wrap(spacing: 8, children: [
                  ChoiceChip(
                      key: const Key('askodoxCallOrderWay-takeaway'),
                      selected: false,
                      label: Text(_t('పార్సెల్', 'Parcel')),
                      onSelected: (_) => o.chooseWay('takeaway')),
                  ChoiceChip(
                      key: const Key('askodoxCallOrderWay-delivery'),
                      selected: false,
                      label: Text(_t('డెలివరీ', 'Delivery')),
                      onSelected: (_) => o.chooseWay('delivery')),
                ]),
              if (o.step == AskodoxCallOrderStep.pay)
                Wrap(spacing: 8, children: [
                  ChoiceChip(
                      key: const Key('askodoxCallOrderPay-online'),
                      selected: false,
                      label: const Text('UPI'),
                      onSelected: (_) => o.choosePay('online')),
                  ChoiceChip(
                      key: const Key('askodoxCallOrderPay-cash'),
                      selected: false,
                      label: Text(_t('క్యాష్', 'Cash')),
                      onSelected: (_) => o.choosePay('cash')),
                ]),
              if (o.step == AskodoxCallOrderStep.confirm) ...[
                if (o.way == 'delivery')
                  TextField(
                    key: const Key('askodoxCallOrderAddress'),
                    decoration: InputDecoration(labelText: _t('డెలివరీ అడ్రస్', 'Delivery address')),
                    onChanged: (v) => o.address = v,
                  ),
                const SizedBox(height: 6),
                FilledButton(
                    key: const Key('askodoxCallOrderSend'),
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                    onPressed: () => unawaited(o.place()),
                    child: Text('${_t('ఆర్డర్ పంపు', 'Send order')} · ${o.rupees(o.totalPaise)}')),
              ],
              if (o.error.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(o.error, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ),
              if (o.step == AskodoxCallOrderStep.placed) ...[
                Text('✓ ${_t('ఆర్డర్ షాపుకి వెళ్ళింది', 'Order sent to the shop')}',
                    key: const Key('askodoxCallOrderPlaced'), style: const TextStyle(fontWeight: FontWeight.w900)),
                if ('${o.order?['stage'] ?? ''}'.isNotEmpty) Text('${o.order?['stage_label'] ?? o.order?['stage']}'),
                if (o.pay == 'online' && o.upiLink.isNotEmpty)
                  FilledButton.icon(
                    key: const Key('askodoxCallOrderUpi'),
                    onPressed: () =>
                        unawaited(launchUrl(Uri.parse(o.upiLink), mode: LaunchMode.externalApplication)),
                    icon: const Icon(Icons.payments_outlined),
                    label: Text(_t('UPI లో కట్టు (నేరుగా షాపుకి)', 'Pay by UPI (straight to the shop)')),
                  )
                else if (o.pay == 'online')
                  Text(_t('షాపు బిల్లు వేయగానే UPI లింక్ ఇక్కడ వస్తుంది.', 'The UPI link comes here once the shop bills it.'),
                      style: const TextStyle(color: AskodoxLook.muted)),
                // Owner 2026-12-02: the delivery person is one tap away once the shop gives the order to someone.
                if ('${o.order?['assignee_user'] ?? ''}'.isNotEmpty)
                  OutlinedButton.icon(
                    key: const Key('askodoxCallOrderRider'),
                    onPressed: () =>
                        unawaited(context.push(askodoxCallOrderRoute('${o.order?['id']}', who: 'delivery'))),
                    icon: const Icon(Icons.delivery_dining_rounded),
                    label: Text('${_t('డెలివరీ', 'Delivery')} ${o.order?['assignee'] ?? ''} · ${_t('కాల్', 'call')}'),
                  ),
              ],
            ]),
          );
        },
      );
}
