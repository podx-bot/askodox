import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../services/media_picker.dart' show askodoxMediaPickerProvider;
import '../../../shared/widgets/qr_poster.dart';
import '../../devices/data/device_repository.dart';
import '../../guide/in_app_guide.dart' show askodoxGuideSpeakerProvider;
import '../../home/presentation/question_mic.dart';
import '../../shop_plans/shop_plan_limit.dart' show askodoxShowPlanLimit;
import '../../steps/domain/step_logic.dart';
import '../data/pos_hardware.dart';
import '../data/pos_printer.dart';
import '../data/pos_raster.dart';
import '../data/pos_repository.dart';
import '../domain/escpos.dart';
import '../../fast_bill/bill_pad_logic.dart';
import '../../fast_bill/counter_ask.dart';
import '../../fast_bill/delivery_live.dart';
import '../../fast_bill/delivery_live_logic.dart' show askodoxSplitBillPlace;
import '../../fast_bill/fast_bill_desk.dart';
import '../../fast_bill/fast_bill_logic.dart';
import '../../fast_bill/fast_bill_widgets.dart';
import '../../fast_bill/money_said.dart';
import '../../guide/eye_bar.dart' show AskodoxEyeBarWords;
import '../domain/pos_commands.dart';
import '../domain/pos_item_icons.dart';
import '../domain/pos_money.dart';
import '../domain/pos_pricing.dart';
import '../domain/pos_scale.dart';
import '../domain/pos_tax.dart';
import 'ask_price_sheet.dart';
import 'pos_common.dart';
import 'pos_counter_orders.dart';
import 'pos_dues_screen.dart' show askodoxDueDateChoices, askodoxIsoDay;
import 'pos_restaurant_screens.dart' show AskodoxPosDraftsScreen;
import 'pos_home_screen.dart' show askodoxPosHasTables;
import 'pos_order_review.dart';
import 'pos_tiles.dart';
import '../../../shared/widgets/icon_tips.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../../core/i18n/app_words.dart';
import '../../../core/i18n/how_many.dart';

class AskodoxCartLine {
  AskodoxCartLine({required this.product, required this.qtyMilli, required this.pricePaise, this.override = false,
      this.discountPaise = 0, this.grossMilli, this.tareMilli, this.fromScale = false, this.pack, this.serials = const []});
  final AskodoxJson product;

  /// A selling unit other than the base unit (e.g. 'box'); [qtyMilli] and [pricePaise] are per pack.
  final String? pack;

  /// Serial / IMEI numbers of the pieces sold (one per piece).
  final List<String> serials;
  int qtyMilli;
  int pricePaise;
  bool override;
  int discountPaise;

  /// The discount on this line came from the item's own offer (it follows the quantity; a typed discount does not).
  bool offerApplied = false;
  int? grossMilli;
  int? tareMilli;

  /// The weight came from a Bluetooth scale (still unverified for trade use).
  bool fromScale;

  String get unit => pack ?? '${product['unit']}';

  AskodoxLineInput get taxInput => AskodoxLineInput(
        qtyMilli: qtyMilli,
        unitPricePaise: pricePaise,
        discountPaise: discountPaise,
        rateBp: askodoxPosInt(product['rate_bp']),
        cessBp: askodoxPosInt(product['cess_bp']),
        priceIncludesTax: product['price_includes_tax'] == true,
        category: '${product['category'] ?? 'taxable'}',
      );

  AskodoxJson toRequest() => {
        'product_id': product['id'],
        if (grossMilli != null || fromScale)
          'weight': {'gross_milli': grossMilli ?? qtyMilli, 'tare_milli': tareMilli ?? 0, 'source': fromScale ? 'scale' : 'typed'}
        else
          'qty_milli': qtyMilli,
        if (override) 'unit_price_paise': pricePaise,
        if (discountPaise > 0) 'discount_paise': discountPaise,
        if (pack != null) 'pack': pack,
        if (serials.isNotEmpty) 'serials': serials,
      };
}

/// Price of one [pack] of [product]: the pack's own price, else base price x factor.
int askodoxPackPrice(AskodoxJson product, AskodoxJson pack) => pack['price_paise'] != null
    ? askodoxPosInt(pack['price_paise'])
    : askodoxRoundDiv(askodoxPosInt(product['price_paise']) * askodoxPosInt(pack['factor_milli']), 1000);

const _weighed = {'kg', 'g', 'l', 'ml'};

/// The counter: find items (name / barcode / Telugu name / typed command),
/// build the bill, take payment, issue. The bill number and final amounts come
/// from the server; without internet the sale is kept on this phone with this
/// device's own bill number and sent later.
class AskodoxPosSaleScreen extends ConsumerStatefulWidget {
  const AskodoxPosSaleScreen(
      {super.key, required this.businessId, this.leadId, this.customerId, this.say, this.ask});
  final String businessId;

  /// Counter camera: the push's "బిల్లు వేయనా?" ask, shown first on the card.
  final String? ask;

  /// Words said in the chat ("chicken biryani 2, cash bill"): put in the order box and shown for review once loaded.
  final String? say;

  /// Opened from a Business CRM lead: a quotation made here is linked to that lead.
  final String? leadId;

  /// Opened for a known customer (CRM): the bill / quotation starts with them picked.
  final String? customerId;

  @override
  ConsumerState<AskodoxPosSaleScreen> createState() => _AskodoxPosSaleScreenState();
}

class _AskodoxPosSaleScreenState extends ConsumerState<AskodoxPosSaleScreen> {
  final _search = TextEditingController();
  final _command = TextEditingController();
  List<AskodoxJson> _products = const [];
  List<AskodoxJson> _combos = const []; // the shop's combo offers (applied as line discounts)
  final List<AskodoxCartLine> _cart = [];
  AskodoxJson? _customer;
  Map<String, int> _customerPrices = const {};
  bool _loading = true;
  bool _issuing = false;

  /// Owner 2026-11-24: now (bill at once) / dine_in / takeaway / delivery (sent to the kitchen via the front desk).
  String _kind = 'now';

  /// A delivery the server refused (or a number that was said): filled again for THIS bill only, never the next one's.
  AskodoxJson? _delivery;

  /// The cart as whole desk lines; null = something does not fit an order (said on the screen).
  List<AskodoxFastLine>? _orderLines() {
    if (_cart.any((l) => l.qtyMilli > 50000)) {
      askodoxPosSnack(context, askodoxPosTe(context) ? 'ఆర్డర్‌లో ఒక ఐటమ్ 50 వరకే. ఎక్కువైతే మామూలు బిల్లు వేయండి.' : 'An order takes up to 50 of one item. Make a plain bill for more.');
      return null;
    }
    if (_cart.any((l) => l.pack != null)) {
      askodoxPosSnack(context, askodoxPosTe(context) ? 'బాక్స్ లెక్కన అమ్మే ఐటమ్‌కి మామూలు బిల్లు వేయండి.' : 'An item sold by the box needs a plain bill.');
      return null;
    }
    return [
      for (final l in _cart)
        if ('${l.product['id'] ?? ''}'.isNotEmpty && l.qtyMilli > 0)
          AskodoxFastLine(id: '${l.product['id']}', name: '${l.product['name']}', qtyMilli: l.qtyMilli, pricePaise: l.pricePaise),
    ];
  }

  String get _said => [for (final l in _cart) '${askodoxQty(l.qtyMilli, l.unit)} ${_nameOf(l.product)}'].join(', ');

  /// A parcel / table order in one tap (owner 2026-12-16: "parcel is slow"): the page is free at once, the green card
  /// gives the token; it is kept on the phone until the server has it.
  void _makeOrder(AskodoxJson order) {
    final lines = _orderLines();
    if (lines == null || lines.isEmpty) return;
    HapticFeedback.mediumImpact();
    ref.read(askodoxFastBillDeskProvider(widget.businessId)).make(AskodoxFastBill(
          lines: lines,
          summary: _said,
          showPaise: _totalNow,
          order: {
            if (_customer != null) ...{'name': '${_customer!['name'] ?? ''}', 'phone': '${_customer!['phone'] ?? ''}'},
            ...order,
          },
        ));
    setState(() {
      _newCart();
      _customer = null;
      _customerPrices = const {};
      _kind = 'now';
    });
  }

  void _parcel(String pay) {
    if (_issuing || _tooLittle()) return;
    _makeOrder({'kind': 'takeaway', if (pay.isNotEmpty) 'pay': pay});
  }

  /// The parcel is paid by UPI: the shop's QR first, then it goes.
  Future<void> _parcelUpi() async {
    if (_issuing || _tooLittle()) return;
    final total = _totalNow;
    final result = await _paySheet(total, 'upi');
    if (result == null || !mounted) return;
    String? customerId = _customer == null ? null : '${_customer!['id']}';
    if (customerId == null && result.newDuePerson) {
      customerId = await _dueCustomer(result.dueName, result.duePhone);
      if (customerId == null || !mounted) return;
    }
    _makeOrder({'kind': 'takeaway', 'payments': result.payments, if (customerId != null) 'customer_id': customerId});
  }

  /// Delivery in two taps (owner 2026-12-17: no number, no map, no page in between): how it is paid sends it. The place is
  /// said if the cashier likes, before or after; the live card asks the shop's own people and says the rest.
  void _deliver(String pay) {
    if (_issuing || _tooLittle()) return;
    _makeOrder({
      'kind': 'delivery',
      for (final e in (_delivery ?? const <String, Object?>{}).entries)
        if (e.key != 'rider_label' && e.key != 'kind' && (e.key == 'rider' || (e.value != null && '${e.value}'.isNotEmpty))) e.key: e.value,
      'pay': pay,
    });
  }

  /// "Near the bus stand, cash" on the delivery row: the place is kept, a way of paying sends it.
  void _deliverySaid(String words) {
    final heard = askodoxHearBill(words, const []);
    final said = askodoxHearDeliverySaid(heard.order);
    final pay = switch (heard.pay) { 'cash' => 'cash', 'online' => 'upi', _ => null };
    if (said.place.isEmpty && said.phone.isEmpty && pay == null) {
      askodoxPosSnack(context, askodoxPosTe(context) ? 'వినబడలేదు. మళ్ళీ చెప్పండి, లేదా అలాగే పంపండి.' : 'Not heard. Say it again, or just send.');
      return;
    }
    // Another number is another person: the first one's name, home and pin never go along.
    final had = '${_delivery?['phone'] ?? ''}';
    final another = said.phone.isNotEmpty && had.isNotEmpty && had != said.phone;
    setState(() {
      _kind = 'delivery';
      _delivery = {
        for (final e in (_delivery ?? const <String, Object?>{}).entries)
          if (!another || !const {'name', 'address', 'lat', 'lng'}.contains(e.key)) e.key: e.value,
        if (said.place.isNotEmpty) ...{'address': said.place, 'lat': null, 'lng': null},
        if (said.phone.isNotEmpty) 'phone': said.phone,
      };
    });
    if (pay != null) _deliver(pay);
  }

  /// Parcel / Delivery = how it is paid is the last tap; Table opens its one question at once.
  Future<void> _pickKind(String kind) async {
    if (_issuing) return;
    setState(() {
      _kind = kind;
      if (kind == 'delivery') _delivery ??= _customerPlace();
    });
    if (kind == 'dine_in') await _sendToKitchen();
  }

  /// The table, or a delivery filled in full (an earlier customer, the map, a chosen person).
  Future<void> _sendToKitchen() async {
    if (_issuing) return;
    final kind = _kind;
    final total = _totalNow;
    final lines = _tooLittle() ? null : _orderLines();
    final extra = lines == null || lines.isEmpty
        ? null
        : await askodoxCounterOrderDetails(context, ref, widget.businessId, kind,
            totalPaise: total, before: kind == 'delivery' ? _delivery ?? _customerPlace() : null);
    if (!mounted) return;
    if (extra == null) {
      if (kind == 'dine_in') setState(() => _kind = 'now');
      return;
    }
    if (kind == 'dine_in') return _makeOrder(extra);
    _delivery = extra;
    _deliver('${extra['pay'] ?? ''}');
  }
  AskodoxJson? _customerPlace() {
    final phone = askodoxTenDigits('${_customer?['phone'] ?? ''}');
    return phone.length == 10 ? {'phone': phone, 'name': '${_customer!['name'] ?? ''}', 'address': '${_customer!['address'] ?? ''}'} : null;
  }

  // ---- the page's own number pad + camera (owner 2026-12-16: the same fast way on the page he really bills on)

  /// The item the numbers are for; null = the numbers are a count said before the item, or only an amount.
  String? _sel;

  /// Typed for [_sel].
  String _padText = '';

  /// Typed with no item chosen.
  String _typed = '';
  bool _seeing = false;

  /// The type / search boxes are open (a phone starts without them: no keyboard comes up by itself).
  bool _find = false;

  /// A big counter screen keeps the cart and the boxes open.
  bool get _tall => MediaQuery.sizeOf(context).height >= 1100;

  int get _totalNow {
    final business = ref.read(askodoxPosBusinessProvider(widget.businessId)).valueOrNull;
    return (business == null ? null : _preview(business))?.totalPaise ?? 0;
  }

  /// How long this bill took the person (owner 2026-12-18: measure first, then the camera): from the first tap, key, word
  /// or photo of an empty bill to the bill. A held bill opened again is not timed (its start is not known).
  DateTime? _billStart;
  String? _billWay;

  void _started(String way) {
    if (_cart.isNotEmpty && _billStart == null) return; // a held bill opened again
    // The next customer's first tap: the last bill's card (already saved) goes by itself (owner 2026-12-18).
    if (_billStart == null) ref.read(askodoxFastBillDeskProvider(widget.businessId)).clearDone();
    _billStart ??= DateTime.now();
    _billWay ??= way;
  }

  /// The way and the milliseconds sent with the bill, or nothing when it was not timed.
  Map<String, Object> _billTiming() {
    final start = _billStart;
    final way = _billWay;
    if (start == null || way == null) return const {};
    final ms = DateTime.now().difference(start).inMilliseconds;
    if (ms <= 0 || ms > 15 * 60 * 1000) return const {};
    return {'way': way, 'took_ms': ms};
  }

  void _newCart() {
    _billStart = null;
    _billWay = null;
    _cart.clear();
    _delivery = null;
    _sel = null;
    _padText = '';
    _typed = '';
  }

  AskodoxJson? _product(String? id) => id == null ? null : _products.where((p) => '${p['id']}' == id).firstOrNull;

  /// The plain line of an item: what taps and the pad count (a weighed / boxed / numbered piece is its own line).
  AskodoxCartLine? _plain(String? id) => _cart
      .where((l) => '${l.product['id']}' == id && l.pack == null && l.grossMilli == null && !l.fromScale && l.serials.isEmpty)
      .firstOrNull;

  void _setQty(AskodoxJson p, int milli) {
    final line = _plain('${p['id']}');
    if (milli <= 0) {
      if (line != null) {
        setState(() => _cart.remove(line));
        if (_cart.isEmpty) _billStart = _billWay = null;
      }
    } else if (line != null) {
      setState(() {
        line.qtyMilli = milli;
        _repriceLines();
      });
    } else if (askodoxAsksPrice(p)) {
      _addLine(p, milli); // this sale's price is asked first
    } else {
      setState(() {
        _cart.add(AskodoxCartLine(product: p, qtyMilli: milli, pricePaise: _priceFor(p)));
        _repriceLines();
      });
    }
  }

  /// A tap = one more (a number typed before the item = that many). Boxes and numbered pieces keep their own picker.
  void _tapTile(AskodoxJson p) {
    final id = '${p['id']}';
    final unit = '${p['unit']}';
    if (p['track_serials'] == true || (askodoxPosList(p['packs']).isNotEmpty && !_weighed.contains(unit))) {
      setState(() {
        _sel = null;
        _padText = '';
        _typed = '';
      });
      unawaited(_choose(p));
      return;
    }
    HapticFeedback.selectionClick();
    _started('tap');
    var next = (_sel == null ? askodoxPadCountFirst(_typed, unit) : null) ?? askodoxBillTapQty(_plain(id)?.qtyMilli ?? 0, unit);
    final least = askodoxMinQty(p);
    if (least != null && next < least) next = least;
    setState(() {
      _sel = id;
      _padText = '';
      _typed = '';
    });
    _setQty(p, next);
  }

  void _padKey(String k) {
    if (k != 'C' && k != 'del') _started('pad');
    final p = _product(_sel);
    if (p == null) {
      setState(() {
        _sel = null;
        _typed = k == 'C' ? '' : askodoxKeypadPress(_typed, k);
      });
      return;
    }
    final unit = '${p['unit']}';
    if (k == 'del' && _padText.isEmpty) {
      _setQty(p, (_plain(_sel)?.qtyMilli ?? 0) - 1000); // counted by taps: one less
      return;
    }
    setState(() => _padText = askodoxPadPress(_padText, k, unit));
    _setQty(p, askodoxPadMilli(_padText, unit));
  }

  /// The least quantity of an item is checked when the bill is made (the first digit of "12" must not be refused).
  bool _tooLittle() {
    final te = askodoxPosTe(context);
    for (final l in _cart) {
      final least = l.pack == null ? askodoxMinQty(l.product) : null;
      if (least == null) continue;
      final all = _cart.where((x) => x.product['id'] == l.product['id'] && x.pack == null).fold<int>(0, (sum, x) => sum + x.qtyMilli);
      if (all >= least) continue;
      final amount = askodoxQty(least, '${l.product['unit']}');
      askodoxPosSnack(context, te ? '${l.product['name']}: కనీసం $amount అమ్ముతారు.' : askodoxFill('{0}: the least you sell is {1}.', [l.product['name'], amount]));
      return true;
    }
    return false;
  }

  /// "Show": one photo of what the customer is taking -> the counts are filled, what is not sure is asked, nothing is
  /// billed until a way of paying is tapped.
  Future<void> _show() async {
    if (_issuing || _seeing) return;
    final te = askodoxPosTe(context);
    final picked = await ref.read(askodoxMediaPickerProvider).pick('camera');
    final photos = picked.where((a) => a.isImage).take(1).toList();
    if (!mounted || photos.isEmpty) return;
    _started('photo');
    if (photos.first.bytes.length > 4400000) {
      askodoxPosSnack(context, askodoxWords(te, 'ఫోటో చాలా పెద్దది. ఇంకొకటి తీయండి.', 'The photo is too large. Take another.'));
      return;
    }
    setState(() => _seeing = true);
    AskodoxJson? out;
    try {
      out = await ref.read(askodoxPosRepositoryProvider).cameraWorkGoods(widget.businessId, [
        {'data': base64Encode(photos.first.bytes), 'mime': photos.first.mimeType},
      ]);
    } on AskodoxPosException catch (e) {
      if (mounted && e.code == 'PLAN_LIMIT') {
        unawaited(askodoxShowPlanLimit(context, widget.businessId, 'photo'));
      } else if (mounted) {
        askodoxPosSnack(context, e.message(te));
      }
    } finally {
      if (mounted) setState(() => _seeing = false);
    }
    if (out != null && mounted) await _seen(out);
  }

  Future<void> _seen(AskodoxJson out) async {
    final te = askodoxPosTe(context);
    String? ask; // seen, but how much is for the person to say
    for (final m in askodoxPosList(out['items'])) {
      final p = _product('${m['product_id']}');
      if (p == null) continue;
      final n = askodoxPosInt(m['count']);
      if (n > 0 && p['track_serials'] != true) {
        _setQty(p, n * 1000);
      } else {
        ask ??= '${p['id']}';
      }
    }
    for (final a in askodoxPosList(out['asks'])) {
      final options = [for (final id in (a['product_ids'] as List? ?? const [])) if (_product('$id') != null) _product('$id')!];
      if (options.isEmpty || !mounted) continue;
      final n = askodoxPosInt(a['count']);
      final chosen = await showModalBottomSheet<AskodoxJson>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(te ? '${n > 0 ? '$n ' : ''}"${a['name'] ?? ''}" ఏది?' : askodoxFill('Which one is {0}"{1}"?', [n > 0 ? '$n ' : '', a['name'] ?? '']),
                  style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final p in options)
                  ActionChip(
                    key: Key('askodoxPosSeen-${p['id']}'),
                    label: Text(_nameOf(p), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                    onPressed: () => Navigator.pop(ctx, p),
                  ),
                ActionChip(label: Text(askodoxWords(te, 'ఏదీ కాదు', 'None of these')), onPressed: () => Navigator.pop(ctx)),
              ]),
            ]),
          ),
        ),
      );
      if (chosen == null || !mounted) continue;
      if (n > 0) {
        _setQty(chosen, (_plain('${chosen['id']}')?.qtyMilli ?? 0) + n * 1000);
      } else {
        ask ??= '${chosen['id']}';
      }
    }
    if (!mounted) return;
    setState(() {
      _typed = '';
      _padText = '';
      _sel = ask;
    });
    final others = [for (final o in (out['others'] as List? ?? const [])) '$o'].join(', ');
    if (out['read'] != true && others.isEmpty) {
      askodoxPosSnack(context, askodoxWords(te, 'ఐటమ్స్ కనిపించలేదు. దగ్గరగా, వెలుతురులో ఇంకోసారి చూపించండి.', 'No items seen. Show them closer, in good light.'));
    } else if (others.isNotEmpty) {
      askodoxPosSnack(context, te ? 'మెనూలో లేవు: $others' : askodoxFill('Not on your menu: {0}', [others]));
    } else if (ask != null) {
      final name = _nameOf(_product(ask)!);
      askodoxPosSnack(context, te ? '$name ఎంత? కింద నంబర్లు నొక్కండి.' : askodoxFill('How much {0}? Tap the numbers below.', [name]));
    }
  }

  String _nameOf(AskodoxJson p) =>
      askodoxPosTe(context) && '${p['name_te'] ?? ''}'.isNotEmpty ? '${p['name_te']}' : '${p['name']}';

  /// Cash in one tap. A plain walk-in bill is made right here (5 seconds to change it); anything with a customer, an
  /// offer, a special price, a box or a numbered piece is issued as before.
  Future<void> _cash(AskodoxJson? business, AskodoxInvoicePreview? preview) async {
    if (_issuing || business == null) return;
    if (_cart.isEmpty) return _amountOnly(business, 'cash');
    if (preview == null || _tooLittle()) return;
    final gst = '${business['registration_type'] ?? 'unregistered'}' != 'unregistered';
    final ids = <String>{};
    final plain = _customer == null &&
        widget.leadId == null &&
        preview.totalPaise <= askodoxFastMaxPaise &&
        _cart.every((l) =>
            ids.add('${l.product['id']}') &&
            l.pack == null && l.serials.isEmpty && l.grossMilli == null && !l.fromScale && !l.override && l.discountPaise == 0 &&
            l.pricePaise == askodoxPosInt(l.product['price_paise']) && l.pricePaise > 0 &&
            askodoxFastPlainItem(l.product) &&
            !(gst && l.product['price_includes_tax'] == false && askodoxPosInt(l.product['rate_bp']) > 0));
    if (!plain) {
      await _issue(business, preview, [
        {'method': 'cash', 'amount_paise': preview.totalPaise, 'reference': ''},
      ]);
      return;
    }
    HapticFeedback.mediumImpact();
    final timing = _billTiming();
    ref.read(askodoxFastBillDeskProvider(widget.businessId)).make(AskodoxFastBill(
          lines: [
            for (final l in _cart)
              AskodoxFastLine(id: '${l.product['id']}', name: '${l.product['name']}', qtyMilli: l.qtyMilli, pricePaise: l.pricePaise),
          ],
          summary: [for (final l in _cart) '${askodoxQty(l.qtyMilli, l.unit)} ${_nameOf(l.product)}'].join(', '),
          way: timing['way'] as String?,
          tookMs: timing['took_ms'] as int?,
        ));
    setState(_newCart);
  }

  /// Only an amount on the pad and no item: the bill is that amount (a GST shop needs the item, its tax rate is there).
  Future<void> _amountOnly(AskodoxJson? business, String method) async {
    if (business == null || _issuing) return;
    final te = askodoxPosTe(context);
    final paise = askodoxKeypadPaise(_typed);
    if (paise <= 0) return;
    if ('${business['registration_type'] ?? 'unregistered'}' != 'unregistered') {
      askodoxPosSnack(context, askodoxWords(te, 'GST షాప్‌లో ముందు ఐటమ్ నొక్కండి.', 'A GST shop needs the item: tap it first.'));
      return;
    }
    setState(() => _issuing = true);
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).quickBill(widget.businessId, {
        'lines': [
          {'name': '', 'amount_paise': paise},
        ],
        'advance_paise': paise,
        'method': method,
        'name': '',
        'phone': '',
        'rate_bp': 0,
        'client_txn_id': askodoxNewTxnId(),
        ..._billTiming(),
      });
      if (!mounted) return;
      setState(_newCart);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(te ? '✓ బిల్లు అయింది · ${askodoxPaise(paise)}' : askodoxFill('✓ Bill made · {0}', [askodoxPaise(paise)])),
        action: SnackBarAction(
            label: askodoxWords(te, 'చూడు', 'Open'), onPressed: () => context.push('/pos/${widget.businessId}/invoice/${out['id']}')),
      ));
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    } finally {
      if (mounted) setState(() => _issuing = false);
    }
  }

  /// null = the size of the screen decides: folded on a phone (the tiles already show the counts).
  bool? _cartFold;
  bool get _cartOpen => _cartFold ?? _tall;
  String? _error;

  @override
  void initState() {
    super.initState();
    AskodoxEyeBarWords.takeQuick(_barPattern, _fromBar);
    _load();
    unawaited(_loadHeld());
    ref.read(askodoxPosQueueProvider).ensureSeries(widget.businessId).catchError((_) => <String, Object?>{});
  }

  @override
  void dispose() {
    AskodoxEyeBarWords.releaseQuick(_barPattern, _fromBar);
    _search.dispose();
    _command.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final list = await ref.read(askodoxPosRepositoryProvider).sellableProducts(widget.businessId);
      Object? shopDefault;
      try {
        shopDefault = (await ref.read(askodoxPosRepositoryProvider).business(widget.businessId))['online_default'];
      } catch (_) {}
      // "Online only" items are offered in ASKODOX, not at the counter.
      final counter = [for (final p in list) if (askodoxPosChannel(p, shopDefault) != 'online') p];
      if (mounted) setState(() => _products = counter);
      final said = widget.say?.trim() ?? '';
      if (said.isNotEmpty && counter.isNotEmpty && _command.text.isEmpty) {
        _command.text = said;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_runCommand());
        });
      }
      try {
        final combos = await ref.read(askodoxPosRepositoryProvider).combos(widget.businessId);
        if (mounted) {
          setState(() {
            _combos = combos;
            _combosRead = true;
          });
        }
      } catch (_) {
        // no combos (or an older server): items sell at their own prices
      }
      final customerId = widget.customerId;
      if (customerId != null && customerId.isNotEmpty) {
        final full = await ref.read(askodoxPosRepositoryProvider).customer(widget.businessId, customerId);
        if (mounted) {
          setState(() {
            _customer = full;
            _customerPrices = {for (final e in askodoxPosMap(full['prices']).entries) e.key: askodoxPosInt(e.value)};
          });
        }
      }
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _error = e.message(askodoxPosTe(context)));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  int _priceFor(AskodoxJson p) => _customerPrices['${p['id']}'] ?? askodoxPosInt(p['price_paise']);

  List<AskodoxJson> get _visible {
    final q = _search.text.trim().toLowerCase();
    if (q.isEmpty) return _products;
    // Owner 2026-11-20: the item's menu number ("20", "#20") finds it, and that item comes first.
    final number = int.tryParse(q.replaceFirst('#', '').trim());
    final byNumber = number == null ? const <AskodoxJson>[] : _products.where((p) => askodoxPosInt(p['item_no']) == number).toList();
    return [
      ...byNumber,
      ..._products.where((p) =>
          !byNumber.contains(p) &&
          ('${p['name']}'.toLowerCase().contains(q) || '${p['name_te']}'.contains(q) || '${p['barcode']}' == q ||
              '${p['sku']}'.toLowerCase() == q)),
    ];
  }

  /// The item's own counter offer (1 + 1, 2 + 1, % off) becomes that line's discount and follows the quantity. A
  /// discount the cashier typed or spoke is never replaced.
  void _applyOffers() {
    bool open(AskodoxCartLine l) => l.pack == null && !(l.discountPaise > 0 && !l.offerApplied);
    // Combos first (one entry per product: the summed quantity at the first line's price), then the item's own offer.
    final totals = <String, ({String id, int qtyMilli, int pricePaise})>{};
    for (final l in _cart.where(open)) {
      final id = '${l.product['id']}';
      final seen = totals[id];
      totals[id] = (id: id, qtyMilli: (seen?.qtyMilli ?? 0) + l.qtyMilli, pricePaise: seen?.pricePaise ?? l.pricePaise);
    }
    final combo = _combos.isEmpty ? const <String, int>{} : askodoxComboShares(_combos, totals.values.toList());
    final placed = <String>{};
    for (final l in _cart) {
      if (!open(l)) continue;
      final id = '${l.product['id']}';
      var saving = 0;
      if (combo.containsKey(id)) {
        // the product's whole combo share sits on its first line (never more than that line is worth)
        if (placed.add(id)) saving = combo[id]!.clamp(0, l.qtyMilli * l.pricePaise ~/ 1000);
      } else {
        saving = askodoxOfferDiscount(l.product, l.qtyMilli, l.pricePaise);
      }
      l.discountPaise = saving;
      l.offerApplied = saving > 0;
    }
  }

  /// Lines priced by the item (no typed price, no pack, no customer rate) follow the shop's rate by quantity.
  void _repriceLines() {
    for (final l in _cart) {
      if (l.override || l.pack != null) continue;
      final id = '${l.product['id']}';
      l.pricePaise = _customerPrices[id] ?? askodoxTierPrice(l.product, l.qtyMilli) ?? askodoxPosInt(l.product['price_paise']);
    }
  }

  void _addLine(AskodoxJson product, int qtyMilli,
      {int? price, int? gross, int? tare, bool fromScale = false, AskodoxJson? pack, List<String> serials = const []}) {
    if (price == null && askodoxAsksPrice(product)) {
      // No fixed price ("ask the price"): ask this sale's price first, never bill it at Rs 0.
      unawaited(askodoxAskItemPrice(context, '${product['name']}').then((typed) {
        if (typed != null && mounted) {
          _addLine(product, qtyMilli, price: typed, gross: gross, tare: tare, fromScale: fromScale, pack: pack, serials: serials);
        }
      }));
      return;
    }
    final minimum = pack == null ? askodoxMinQty(product) : null;
    if (minimum != null) {
      final already = _cart
          .where((l) => l.product['id'] == product['id'] && l.pack == null)
          .fold<int>(0, (sum, l) => sum + l.qtyMilli);
      if (already + qtyMilli < minimum) {
        final te = askodoxPosTe(context);
        askodoxPosSnack(
            context,
            te
                ? '${product['name']}: కనీసం ${askodoxQty(minimum, '${product['unit']}')} అమ్ముతారు.'
                : askodoxFill('{0}: the least you sell is {1}.', [product['name'], askodoxQty(minimum, '${product['unit']}')]));
        return;
      }
    }
    setState(() {
      final listed = pack != null ? askodoxPackPrice(product, pack) : _priceFor(product);
      final packName = pack == null ? null : '${pack['name']}';
      final existing = _cart.where((l) => l.product['id'] == product['id'] && l.grossMilli == null && gross == null &&
          !l.fromScale && !fromScale && l.pack == packName && l.serials.isEmpty && serials.isEmpty &&
          (price == null || price == l.pricePaise));
      if (existing.isNotEmpty) {
        existing.first.qtyMilli += qtyMilli;
      } else {
        _cart.add(AskodoxCartLine(product: product, qtyMilli: qtyMilli, pricePaise: price ?? listed,
            override: price != null && price != listed, grossMilli: gross, tareMilli: tare, fromScale: fromScale,
            pack: packName, serials: serials));
      }
      _repriceLines();
    });
  }

  /// Opens the right picker: serial items -> choose serials; items with packs -> unit + qty; else qty / weight.
  Future<void> _choose(AskodoxJson product) async {
    if (product['track_serials'] == true) return _pickSerials(product);
    final packs = askodoxPosList(product['packs']);
    if (packs.isNotEmpty && !_weighed.contains(product['unit'])) return _pickUnit(product, packs);
    return _pickQty(product);
  }

  Future<void> _pickUnit(AskodoxJson product, List<AskodoxJson> packs, {String? initial}) async {
    final te = askodoxPosTe(context);
    final qty = TextEditingController(text: '1');
    String chosen = initial ?? '${product['unit']}';
    final result = await showDialog<(int, String)>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text('${product['name']}'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Wrap(spacing: 6, children: [
              ChoiceChip(
                  label: Text('${product['unit']} · ${askodoxPaise(_priceFor(product))}'),
                  selected: chosen == product['unit'],
                  onSelected: (_) => setLocal(() => chosen = '${product['unit']}')),
              for (final p in packs)
                ChoiceChip(
                  key: ValueKey('askodoxPosPack-${p['name']}'),
                  label: Text('${p['name']} (${askodoxQty(askodoxPosInt(p['factor_milli']), '${product['unit']}')}) · ${askodoxPaise(askodoxPackPrice(product, p))}'),
                  selected: chosen == p['name'],
                  onSelected: (_) => setLocal(() => chosen = '${p['name']}'),
                ),
            ]),
            AskodoxPosField(controller: qty, number: true, label: askodoxWords(te, 'సంఖ్య', 'Quantity')),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(askodoxWords(te, 'రద్దు', 'Cancel'))),
            FilledButton(
              key: const Key('askodoxPosUnitOk'),
              onPressed: () {
                final q = askodoxParseMilli(qty.text);
                if (q == null || q <= 0) return;
                Navigator.pop(ctx, (q, chosen));
              },
              child: Text(askodoxWords(te, 'జోడించు', 'Add')),
            ),
          ],
        ),
      ),
    );
    if (result == null) return;
    final pack = packs.where((p) => p['name'] == result.$2).firstOrNull;
    _addLine(product, result.$1, pack: pack);
  }

  /// Serial / IMEI items: pick the exact pieces sold (from stock, or typed / scanned).
  Future<void> _pickSerials(AskodoxJson product) async {
    final te = askodoxPosTe(context);
    List<String> inStock;
    try {
      inStock = await ref.read(askodoxPosRepositoryProvider).serialsInStock(widget.businessId, '${product['id']}');
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
      return;
    }
    if (!mounted) return;
    final taken = {for (final l in _cart) ...l.serials};
    final available = inStock.where((s) => !taken.contains(s)).toList();
    final chosen = <String>{};
    final typed = TextEditingController();
    final result = await showDialog<List<String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text('${product['name']} · ${product['serial_kind'] == 'imei' ? 'IMEI' : (te ? 'సీరియల్' : 'serial')}'),
          content: SizedBox(
            width: 360,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Expanded(child: AskodoxPosField(controller: typed, label: askodoxWords(te, 'టైప్ / స్కాన్', 'Type / scan'))),
                IconButton(tooltip: askodoxIconTip(Icons.add), 
                  onPressed: () {
                    final v = typed.text.trim().toUpperCase();
                    if (v.isEmpty) return;
                    setLocal(() {
                      if (available.contains(v)) chosen.add(v);
                      typed.clear();
                    });
                  },
                  icon: const Icon(Icons.add),
                ),
              ]),
              if (available.isEmpty) Text(askodoxWords(te, 'స్టాక్‌లో సీరియల్స్ లేవు (కొనుగోలు బిల్లుతో నమోదు చేయండి).', 'No serials in stock (record them on a purchase bill).')),
              Flexible(
                child: ListView(shrinkWrap: true, children: [
                  for (final s in available)
                    CheckboxListTile(
                      key: ValueKey('askodoxPosSerial-$s'),
                      dense: true,
                      value: chosen.contains(s),
                      title: Text(s),
                      onChanged: (v) => setLocal(() => v == true ? chosen.add(s) : chosen.remove(s)),
                    ),
                ]),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(askodoxWords(te, 'రద్దు', 'Cancel'))),
            FilledButton(
              key: const Key('askodoxPosSerialsOk'),
              onPressed: chosen.isEmpty ? null : () => Navigator.pop(ctx, chosen.toList()),
              child: Text(te ? '${chosen.length} జోడించు' : askodoxFill('Add {0}', [chosen.length])),
            ),
          ],
        ),
      ),
    );
    if (result == null || result.isEmpty) return;
    _addLine(product, result.length * 1000, serials: result);
  }

  Future<void> _pickQty(AskodoxJson product) async {
    final te = askodoxPosTe(context);
    final unit = '${product['unit']}';
    final weighed = _weighed.contains(unit);
    final scaleable = unit == 'kg' || unit == 'g';
    final qty = TextEditingController(text: weighed ? '' : '1');
    final tare = TextEditingController();
    var fromScale = false;
    var reading = false;
    String? scaleNote;
    final result = await showDialog<(int, int?, int?, bool)>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text('${product['name']}'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            AskodoxPosField(
                controller: qty,
                number: true,
                onChanged: (_) => setLocal(() => fromScale = false),
                label: weighed ? (te ? 'బరువు ($unit)' : askodoxFill('Weight ({0})', [unit])) : (askodoxWords(te, 'సంఖ్య', 'Quantity'))),
            if (weighed)
              AskodoxPosField(controller: tare, number: true, label: askodoxWords(te, 'ట్రే / డబ్బా బరువు (తీసేస్తాం)', 'Tare — container weight (subtracted)')),
            if (scaleable)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('askodoxPosReadScale'),
                  onPressed: reading
                      ? null
                      : () async {
                          setLocal(() {
                            reading = true;
                            scaleNote = null;
                          });
                          final outcome = await _readScale(unit);
                          if (!ctx.mounted) return;
                          setLocal(() {
                            reading = false;
                            if (outcome.$1 != null) {
                              qty.text = askodoxQty(outcome.$1!, '');
                              fromScale = true;
                            }
                            scaleNote = outcome.$2;
                          });
                        },
                  icon: const Icon(Icons.scale_outlined),
                  label: Text(reading ? (askodoxWords(te, 'చదువుతోంది…', 'Reading…')) : (askodoxWords(te, 'తూకం యంత్రం నుండి', 'Read from scale'))),
                ),
              ),
            if (scaleNote != null) Text(scaleNote!, key: const Key('askodoxPosScaleNote'), style: const TextStyle(fontSize: 11.5)),
            if (weighed)
              Text(
                  askodoxWords(te, 'కెమెరా బరువు కొలవదు. తూకం యంత్రం చూపిన సంఖ్య సరిచూసుకోండి.', 'The camera never measures weight. Check the number against the scale display.'),
                  style: const TextStyle(fontSize: 11.5)),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(askodoxWords(te, 'రద్దు', 'Cancel'))),
            FilledButton(
              key: const Key('askodoxPosQtyOk'),
              onPressed: () {
                final q = askodoxParseMilli(qty.text);
                final t = tare.text.trim().isEmpty ? 0 : askodoxParseMilli(tare.text);
                if (q == null || q <= 0 || t == null || t >= q) return;
                Navigator.pop(ctx, (q - t, weighed && t > 0 ? q : null, weighed && t > 0 ? t : null, fromScale));
              },
              child: Text(askodoxWords(te, 'జోడించు', 'Add')),
            ),
          ],
        ),
      ),
    );
    if (result == null) return;
    // The first tap put one on the bill: the weighed amount takes its place.
    final tapped = weighed && _sel == '${product['id']}' ? _plain(_sel) : null;
    setState(() {
      if (tapped != null) _cart.remove(tapped);
      _sel = null;
      _padText = '';
    });
    _addLine(product, result.$1, gross: result.$2, tare: result.$3, fromScale: result.$4);
  }

  /// One settled weight from the first paired standard BLE scale: (milli in the item's unit, note).
  Future<(int?, String?)> _readScale(String itemUnit) async {
    final te = askodoxPosTe(context);
    List<AskodoxSavedDevice> devices;
    try {
      devices = await ref.read(askodoxDeviceRepositoryProvider).list();
    } on AskodoxDeviceException catch (e) {
      return (null, e.message(te));
    } catch (e) {
      debugPrint('askodox.pos.scale device list failed: $e');
      return (null, askodoxWords(te, 'పరికరాల జాబితా రాలేదు.', 'Could not load your devices.'));
    }
    final scale = devices.where((d) => d.capabilities.contains('read_weight') && d.localId != null).firstOrNull;
    if (scale == null) {
      return (null, askodoxWords(te, 'ముందు పరికరాల పేజీలో బ్లూటూత్ తూకం యంత్రం జోడించండి (ఈ ఫోన్‌లో).', 'Add a Bluetooth scale in Devices first (on this phone).'));
    }
    try {
      final milli = await ref.read(askodoxScaleReaderProvider).readItemMilli(scale.localId!, itemUnit);
      return (milli, te ? '${scale.name} నుండి — తూకం యంత్రంతో సరిచూడండి.' : askodoxFill('From {0} — check it against the scale.', [scale.name]));
    } on AskodoxScaleException catch (e) {
      return (null, e.message(te));
    } catch (e) {
      debugPrint('askodox.pos.scale read failed: $e');
      return (null, askodoxWords(te, 'తూకం యంత్రం చదవలేకపోయాను. బరువు టైప్ చేయండి.', 'Could not read the scale. Type the weight.'));
    }
  }

  Future<void> _scanBarcode() async {
    final te = askodoxPosTe(context);
    String? code;
    try {
      code = await ref.read(askodoxBarcodeScannerProvider).scan(context);
    } on AskodoxScanException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
      return;
    }
    if (code == null || !mounted) return;
    await _handleBarcode(code);
  }

  /// A barcode from the camera, or typed by a keyboard-style scanner (ends with Enter).
  Future<void> _handleBarcode(String code) async {
    final te = askodoxPosTe(context);
    final clean = askodoxCleanBarcode(code);
    for (final p in _products) {
      for (final pack in askodoxPosList(p['packs'])) {
        if (askodoxCleanBarcode('${pack['barcode'] ?? ''}') == clean && clean.isNotEmpty) {
          _addLine(p, 1000, pack: pack);
          askodoxPosSnack(context, te ? '${p['name']} (${pack['name']}) జోడించాం.' : askodoxFill('Added {0} ({1}).', [p['name'], pack['name']]));
          return;
        }
      }
    }
    final found = askodoxProductsByBarcode(code, _products);
    if (found.length == 1) {
      final p = found.single;
      if (_weighed.contains(p['unit']) || p['track_serials'] == true || askodoxPosList(p['packs']).isNotEmpty) {
        await _choose(p);
      } else {
        _addLine(p, 1000);
        askodoxPosSnack(context, te ? '${p['name']} జోడించాం.' : askodoxFill('Added {0}.', [p['name']]));
      }
      return;
    }
    _search.text = askodoxCleanBarcode(code);
    setState(() {});
    askodoxPosSnack(
        context,
        found.isEmpty
            ? (te ? 'బార్‌కోడ్ $code ఉన్న సరుకు లేదు. సరుకుల పేజీలో జోడించండి.' : askodoxFill('No item has barcode {0}. Add it in Items.', [code]))
            : (te ? 'ఒకే బార్‌కోడ్‌తో ${askodoxHowMany(found.length, 'సరుకు', 'సరుకులు')} — ఒకటి ఎంచుకోండి.' : askodoxFill('{0} items share this barcode — pick one.', [found.length])));
  }

  static const _barPattern = '/pos/:id/sale';

  final _counterKey = GlobalKey<AskodoxCounterAskState>();

  /// Counter camera's కాదు (or an item to look at, or బాకీ): the camera's lines go on the bill to fix by hand.
  void _fromCounter(List<AskodoxJson> lines) {
    final byId = {for (final p in _products) '${p['id']}': p};
    for (final l in lines) {
      final p = byId['${l['product_id']}'];
      final qty = askodoxPosInt(l['qty_milli']);
      if (p == null || qty <= 0) continue;
      if (p['track_serials'] == true || askodoxPosList(p['packs']).isNotEmpty) {
        unawaited(_choose(p));
      } else {
        _setQty(p, (_plain('${p['id']}')?.qtyMilli ?? 0) + qty);
      }
    }
  }

  /// The shop's combo offers were read (a bill is made by itself only when none of them can apply).
  bool _combosRead = false;

  /// The bottom bar's words (owner 2026-12-16: the bar only talked, nothing came on the bill): an order is put on the
  /// bill here; a question goes on to the page help.
  bool _fromBar(String words) {
    // counter camera: అవును / సరిచెయ్యి / కాదు answer the card first (binding 15; owner 2026-12-20: no ఆపు)
    if (_counterKey.currentState?.hear(words) ?? false) return true;
    if (_products.isEmpty || _issuing || askodoxFastIsQuestion(words)) return false;
    if (askodoxFastIsCancel(words) && ref.read(askodoxFastBillDeskProvider(widget.businessId)).takeBack() != null) return true;
    if (_fastWay(words)) return true;
    if (!askodoxHearBill(words, _itemRefs()).looksLikeOrder) return false;
    _command.text = words;
    unawaited(_runCommand());
    return true;
  }

  List<AskodoxPosItemRef> _itemRefs() => [
        for (final p in _products)
          AskodoxPosItemRef.fromJson(p, itemNo: askodoxPosInt(p['item_no'])),
      ];

  /// "One coffee, two tea, cash" on an empty walk-in counter = the cash bill itself, 5 seconds to change it. Anything
  /// with a customer, a table / parcel, an offer, a special rate or a doubt goes through the cart as before.
  bool _fastCash(String words) {
    final business = ref.read(askodoxPosBusinessProvider(widget.businessId)).valueOrNull;
    if (business == null || _cart.isNotEmpty || _customer != null || widget.leadId != null || _kind != 'now' || !_combosRead || _combos.isNotEmpty) {
      return false;
    }
    final heard = askodoxHearBill(words, _itemRefs());
    if (!heard.ready) return false;
    final byId = {for (final p in _products) '${p['id']}': p};
    final gst = '${business['registration_type'] ?? 'unregistered'}' != 'unregistered';
    final te = askodoxPosTe(context);
    final lines = <AskodoxFastLine>[];
    for (final l in heard.lines) {
      final p = byId[l.item.id]!;
      final price = askodoxPosInt(p['price_paise']);
      if (!askodoxFastPlainItem(p) || price <= 0 || (gst && p['price_includes_tax'] == false && askodoxPosInt(p['rate_bp']) > 0)) return false;
      lines.add(AskodoxFastLine(id: l.item.id, name: '${p['name']}', qtyMilli: l.qtyMilli, pricePaise: price));
    }
    final timing = _billTiming();
    final bill = AskodoxFastBill(
      byVoice: true,
      way: timing['way'] as String?,
      tookMs: timing['took_ms'] as int?,
      lines: lines,
      summary: [
        for (final l in heard.lines)
          '${askodoxQty(l.qtyMilli, l.item.unit)} ${te && l.item.nameTe.isNotEmpty ? l.item.nameTe : l.item.name}',
      ].join(', '),
    );
    if (bill.totalPaise > askodoxFastMaxPaise) return false;
    final desk = ref.read(askodoxFastBillDeskProvider(widget.businessId));
    final before = desk.current;
    if (before != null && before.stage == AskodoxFastStage.holding && askodoxFastLooksAgain(before.qty, bill.qty)) return false;
    HapticFeedback.mediumImpact();
    desk.make(bill);
    _billStart = _billWay = null;
    return true;
  }

  /// "2 tea parcel cash" = the parcel itself; "2 tea delivery 98480 22338" = the delivery with the number filled, one tap
  /// on how it is paid. With items already on the bill, "parcel" / "delivery 98..." alone is enough.
  bool _fastWay(String words) {
    final refs = _itemRefs();
    final way = askodoxHearOrderWay(words, refs);
    final delivery = way.kind == 'delivery' || (way.kind.isEmpty && _kind == 'delivery' && _cart.isNotEmpty);
    if ((way.kind.isEmpty && !delivery) || _issuing) return false;
    if (delivery) return _fastDelivery(way, refs);
    final heard = askodoxHearBill(way.rest, refs);
    if (_cart.isEmpty) {
      if (!heard.clear || heard.lines.any((l) => askodoxAsksPrice(_product(l.item.id)!))) return false;
      for (final l in heard.lines) {
        _setQty(_product(l.item.id)!, l.qtyMilli);
      }
    } else if (heard.understood) {
      return false; // more items for a bill already started: the cart's own reader shows them
    }
    _command.clear();
    if (heard.pay == 'cash' || (heard.lines.isEmpty && askodoxSpokenPayMethod(way.rest) == 'cash')) {
      _parcel('cash');
    } else {
      setState(() => _kind = 'takeaway'); // how it is paid is one tap
    }
    return true;
  }

  /// "2 tea, bus stand, delivery, cash" = the delivery itself; with items already on the bill the place and the way alone.
  bool _fastDelivery(AskodoxOrderWay way, List<AskodoxPosItemRef> refs) {
    final split = askodoxSplitBillPlace(way.rest, refs);
    var said = way.rest;
    if (_cart.isEmpty) {
      if (split == null || split.bill.lines.any((l) => askodoxAsksPrice(_product(l.item.id)!))) return false;
      for (final l in split.bill.lines) {
        _setQty(_product(l.item.id)!, l.qtyMilli);
      }
      said = '${split.place} ${switch (split.bill.pay) { 'cash' => 'cash', 'online' => 'upi', _ => '' }}';
    } else if (split != null) {
      return false; // more items for a bill already started: the cart's own reader shows them
    }
    _command.clear();
    unawaited(_pickKind('delivery'));
    if ('$said ${way.phone}'.trim().isNotEmpty) _deliverySaid('$said ${way.phone}');
    return true;
  }

  void _fastBack(AskodoxFastBill bill) {
    if (bill.kind == 'delivery') {
      setState(() {
        _kind = 'delivery';
        _delivery = {...bill.order!}..removeWhere((k, _) => k == 'kind' || k == 'pay');
      });
    }
    if (bill.kind == 'takeaway') setState(() => _kind = 'takeaway');
    final byId = {for (final p in _products) '${p['id']}': p};
    for (final l in bill.lines) {
      final p = byId[l.id];
      if (p != null) _addLine(p, l.qtyMilli);
    }
  }

  Future<void> _runCommand() async {
    final te = askodoxPosTe(context);
    if (_command.text.trim().isNotEmpty) _started('voice');
    if (_fastWay(_command.text)) return;
    if (_fastCash(_command.text)) {
      _command.clear();
      return;
    }
    final items = _itemRefs();
    // "... cash" said with items: the way of paying is not an item.
    final heard = askodoxHearBill(_command.text, items);
    if (heard.pay != null && heard.lines.isNotEmpty) _command.text = heard.order;
    final order = askodoxParsePosOrder(_command.text, items);
    if (order.length > 1) {
      await _reviewOrder(order);
      return;
    }
    final cmd = askodoxParsePosCommand(_command.text, items);
    // Owner 2026-12-20 ("2 ఛాయ్" = Tea): an item the phone could not place is asked on the review sheet (the shop's
    // AI, "ఇదేనా?", the shop's items to pick) and the pick teaches the shop -- never a "not understood" snack.
    if (order.length == 1 && cmd.item == null && cmd.query.trim().isNotEmpty &&
        (cmd.kind == AskodoxPosCommandKind.add || cmd.kind == AskodoxPosCommandKind.unknown)) {
      await _reviewOrder(order);
      return;
    }
    if (cmd.kind == AskodoxPosCommandKind.unknown || cmd.needsChoice || (cmd.item == null && cmd.kind != AskodoxPosCommandKind.clear &&
        cmd.kind != AskodoxPosCommandKind.checkout && cmd.kind != AskodoxPosCommandKind.discount)) {
      final names = cmd.candidates.map((c) => c.name).join(', ');
      askodoxPosSnack(context, cmd.needsChoice
          ? (cmd.candidates.length == 1
              ? (te ? '"${cmd.query}" దొరకలేదు. $names అనాలా?' : askodoxFill('"{0}" not found. Did you mean {1}?', [cmd.query, names]))
              : (te ? 'ఒకటి కంటే ఎక్కువ సరుకులు సరిపోయాయి: $names' : askodoxFill('More than one item matches: {0}', [names])))
          : (askodoxWords(te, 'అర్థం కాలేదు. ఉదా: "2 kg chicken" / "అర కిలో చికెన్"', 'Not understood. Try "2 kg chicken" or "remove chicken".')));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('askodoxPosConfirmCommand'),
        content: Text(cmd.describe(te)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(askodoxWords(te, 'వద్దు', 'No'))),
          FilledButton(key: const Key('askodoxPosConfirmYes'), onPressed: () => Navigator.pop(ctx, true), child: Text(askodoxWords(te, 'అవును', 'Yes'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    _command.clear();
    switch (cmd.kind) {
      case AskodoxPosCommandKind.add:
        final product = _products.firstWhere((p) => p['id'] == cmd.item!.id);
        _addLine(product, cmd.qtyMilli ?? 1000, price: cmd.pricePaise);
      case AskodoxPosCommandKind.remove:
        setState(() => _cart.removeWhere((l) => l.product['id'] == cmd.item!.id));
      case AskodoxPosCommandKind.clear:
        setState(_newCart);
      case AskodoxPosCommandKind.discount:
        _applyDiscount(cmd);
      case AskodoxPosCommandKind.checkout:
        await _pay();
      case AskodoxPosCommandKind.unknown:
        break;
    }
  }

  /// Several items in one sentence: review every line (rates by quantity applied), read back, then add.
  Future<void> _reviewOrder(List<({String phrase, AskodoxPosCommand command})> order) async {
    final result = await showModalBottomSheet<AskodoxPosOrderResult>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => AskodoxPosOrderReviewSheet(
        order: order,
        products: _products,
        customerPrices: _customerPrices,
        speak: ref.read(askodoxGuideSpeakerProvider),
        meaning: (said) async {
          final out = await ref.read(askodoxPosRepositoryProvider).itemNameMeaning(widget.businessId, said.take(6).toList());
          return {
            for (final row in askodoxPosList(out['phrases']))
              '${row['said']}': [for (final id in (row['ids'] as List? ?? const [])) '$id'],
          };
        },
        learn: (said, item) {
          final p = _products.where((x) => '${x['id']}' == item.id).firstOrNull;
          if (p != null) {
            try {
              p['aliases'] = item.withAlias(said).aliases;
            } catch (_) {}
          }
          unawaited(ref.read(askodoxPosRepositoryProvider).itemNameLearn(widget.businessId, said, item.id).then((_) {}, onError: (_) {}));
        },
      ),
    );
    if (result == null || result.lines.isEmpty || !mounted) return;
    _command.clear();
    for (final line in result.lines) {
      _addLine(line.product, line.qtyMilli, price: line.pricePaise);
    }
    if (result.pay && mounted) await _pay();
  }

  void _applyDiscount(AskodoxPosCommand cmd) {
    if (_cart.isEmpty) return;
    setState(() {
      if (cmd.discountBp != null) {
        for (final l in _cart) {
          final gross = askodoxRoundDiv(l.qtyMilli * l.pricePaise, 1000);
          l.discountPaise = askodoxRoundDiv(gross * cmd.discountBp!, 10000);
          l.offerApplied = false;
        }
      } else {
        // a rupee discount goes on the last line (never more than that line's value)
        final l = _cart.last;
        final gross = askodoxRoundDiv(l.qtyMilli * l.pricePaise, 1000);
        l.discountPaise = (cmd.discountPaise ?? 0).clamp(0, gross);
        l.offerApplied = false;
      }
    });
  }

  AskodoxInvoicePreview? _preview(AskodoxJson business) {
    if (_cart.isEmpty) return null;
    try {
      return askodoxInvoicePreview([for (final l in _cart) l.taxInput],
          registrationType: '${business['registration_type']}', businessState: '${business['state_code']}');
    } on AskodoxTaxException {
      return null;
    }
  }

  Future<void> _chooseCustomer() async {
    final te = askodoxPosTe(context);
    final repo = ref.read(askodoxPosRepositoryProvider);
    List<AskodoxJson> list;
    try {
      list = await repo.customers(widget.businessId);
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
      return;
    }
    if (!mounted) return;
    final picked = await showModalBottomSheet<AskodoxJson?>(
      context: context,
      builder: (ctx) => ListView(children: [
        ListTile(title: Text(askodoxWords(te, 'వాక్-ఇన్ కస్టమర్', 'Walk-in customer')), onTap: () => Navigator.pop(ctx, <String, Object?>{})),
        for (final c in list)
          ListTile(
            title: Text('${c['name']}'),
            subtitle: Text('${c['gstin'] ?? ''} ${te ? 'బాకీ' : askodoxWordsFor('due')} ${askodoxPaise(askodoxPosInt(c['balance_paise']))}'),
            onTap: () => Navigator.pop(ctx, c),
          ),
      ]),
    );
    if (picked == null) return;
    if (picked.isEmpty) {
      setState(() {
        _customer = null;
        _customerPrices = const {};
        _repriceLines();
      });
      return;
    }
    try {
      final full = await repo.customer(widget.businessId, '${picked['id']}');
      if (!mounted) return;
      setState(() {
        _customer = full;
        _customerPrices = {for (final e in askodoxPosMap(full['prices']).entries) e.key: askodoxPosInt(e.value)};
        _repriceLines();
      });
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  /// Bills put aside: shown on the page itself (owner 2026-12-17: "I held the bill and there is no way to open it").
  List<AskodoxJson> _held = const [];

  Future<void> _loadHeld() async {
    try {
      final list = await ref.read(askodoxPosRepositoryProvider).drafts(widget.businessId, kind: 'hold');
      if (mounted) setState(() => _held = [for (final d in list) if ('${d['kind']}' == 'hold') d]);
    } catch (_) {
      // no net or no right to see them: the clock button still says why
    }
  }

  /// One tap on a held bill. A bill being made now is put aside first, so nothing is lost.
  Future<void> _openHeld(AskodoxJson draft) async {
    if (_issuing) return;
    if (_cart.isNotEmpty && !await _saveDraft('hold')) return;
    if (mounted) await _restore(draft);
  }

  AskodoxJson _cartPayload() => {
        'customer_id': _customer?['id'],
        if (widget.leadId != null) 'lead_id': widget.leadId,
        'lines': [
          for (final l in _cart)
            {
              'product_id': l.product['id'],
              'qty_milli': l.qtyMilli,
              'price_paise': l.pricePaise,
              'override': l.override,
              'discount_paise': l.discountPaise,
              'gross_milli': l.grossMilli,
              'tare_milli': l.tareMilli,
              'from_scale': l.fromScale,
              'pack': l.pack,
              'serials': l.serials,
            },
        ],
      };

  /// Hold = park this cart to finish later; quotation = the same, plus a text the
  /// customer can receive. Neither is an invoice (no number, no stock, no tax record).
  Future<bool> _saveDraft(String kind) async {
    final te = askodoxPosTe(context);
    final business = ref.read(askodoxPosBusinessProvider(widget.businessId)).valueOrNull;
    final preview = business == null ? null : _preview(business);
    final total = preview == null ? '' : ' · ${askodoxPaise(preview.totalPaise).replaceFirst(RegExp(r'\.00$'), '')}';
    // A held bill is found again by what is on it.
    final title = kind == 'hold'
        ? '${_customer == null ? '' : '${_customer!['name']} · '}${_said.length > 60 ? '${_said.substring(0, 60)}…' : _said}$total'
        : '${_customer?['name'] ?? (askodoxWords(te, 'వాక్-ఇన్', 'Walk-in'))} · ${te ? askodoxHowMany(_cart.length, 'ఐటమ్', 'ఐటమ్స్') : askodoxFill('{0} items', [_cart.length])}'
        '${preview == null ? '' : ' · ${askodoxPaise(preview.totalPaise)}'}';
    try {
      await ref.read(askodoxPosRepositoryProvider).saveDraft(widget.businessId, {
        'kind': kind,
        'title': title,
        // The estimate only feeds the CRM pipeline; the bill at purchase is final.
        'payload': {..._cartPayload(), if (kind == 'quotation' && preview != null) 'estimate_paise': preview.totalPaise},
      });
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
      return false;
    }
    if (!mounted) return false;
    if (kind == 'hold') {
      setState(() {
        _newCart();
        _customer = null;
        _customerPrices = const {};
      });
      askodoxPosSnack(context, askodoxWords(te, 'బిల్లు పక్కన పెట్టాం. కింద "పక్కన పెట్టిన బిల్లు" నొక్కితే మళ్ళీ వస్తుంది.', 'Bill held. Tap "Held" below to open it again.'));
      await _loadHeld();
      return true;
    }
    if (widget.leadId != null && mounted) {
      askodoxPosSnack(context, askodoxWords(te, 'కొటేషన్ లీడ్‌కి లింక్ అయింది.', 'Quotation linked to the lead.'));
    }
    if (preview == null || business == null) return true;
    // What goes out to the customer is written the same in every look.
    String paper(int paise) => '₹${askodoxPaise(paise, symbol: false)}';
    final text = [
      '${business['name']}',
      'QUOTATION (not a tax invoice) · ${askodoxPosToday()}',
      for (var i = 0; i < _cart.length; i++)
        '${_cart[i].product['name']}  ${askodoxQty(_cart[i].qtyMilli, _cart[i].unit)} x ${paper(_cart[i].pricePaise)} = ${paper(preview.lines[i].totalPaise)}',
      if (preview.taxPaise > 0) 'GST ${paper(preview.taxPaise)}',
      'Total ${paper(preview.totalPaise)}',
      'Prices may change; the bill at purchase is final.',
    ].join('\n');
    try {
      await const MethodChannel('com.askodox.app/device').invokeMethod<bool>('shareText', <String, Object?>{'text': text, 'title': 'Quotation'});
    } catch (_) {}
    return true;
  }

  Future<void> _resume() async {
    final draft = await Navigator.of(context).push<AskodoxJson>(
        MaterialPageRoute(builder: (_) => AskodoxPosDraftsScreen(businessId: widget.businessId)));
    if (!mounted) return;
    if (draft == null) {
      await _loadHeld(); // one may have been deleted there
      return;
    }
    await _openHeld(draft);
  }

  Future<void> _restore(AskodoxJson draft) async {
    final payload = askodoxPosMap(draft['payload']);
    final byId = {for (final p in _products) '${p['id']}': p};
    final restored = <AskodoxCartLine>[];
    var missing = 0;
    for (final l in askodoxPosList(payload['lines'])) {
      final product = byId['${l['product_id']}'];
      if (product == null) {
        missing += 1;
        continue;
      }
      // Today's price unless a manager had changed it on purpose (the server re-checks the role).
      final override = l['override'] == true;
      restored.add(AskodoxCartLine(
        product: product,
        qtyMilli: askodoxPosInt(l['qty_milli']),
        pricePaise: override ? askodoxPosInt(l['price_paise']) : askodoxPosInt(product['price_paise']),
        override: override,
        discountPaise: askodoxPosInt(l['discount_paise']),
        grossMilli: l['gross_milli'] == null ? null : askodoxPosInt(l['gross_milli']),
        tareMilli: l['tare_milli'] == null ? null : askodoxPosInt(l['tare_milli']),
        fromScale: l['from_scale'] == true,
        pack: l['pack'] == null ? null : '${l['pack']}',
        serials: [for (final s in (l['serials'] as List? ?? const [])) '$s'],
      ));
    }
    setState(() {
      _newCart();
      _cart.addAll(restored);
      _held = [for (final d in _held) if (d['id'] != draft['id']) d];
    });
    final who = '${payload['customer_id'] ?? ''}';
    if (who.isNotEmpty) {
      try {
        final full = await ref.read(askodoxPosRepositoryProvider).customer(widget.businessId, who);
        if (mounted) {
          setState(() {
            _customer = full;
            _customerPrices = {for (final e in askodoxPosMap(full['prices']).entries) e.key: askodoxPosInt(e.value)};
          });
        }
      } catch (_) {}
    }
    if (draft['kind'] == 'hold') {
      try {
        await ref.read(askodoxPosRepositoryProvider).deleteDraft(widget.businessId, '${draft['id']}');
      } catch (_) {}
    }
    if (missing > 0 && mounted) {
      askodoxPosSnack(context, askodoxPosTe(context) ? '${askodoxHowMany(missing, 'ఐటమ్', 'ఐటమ్స్')} ఇప్పుడు మెనూలో లేవు.' : '$missing items are no longer active.');
    }
  }

  Future<void> _pay([String start = 'cash']) async {
    if (_issuing || _tooLittle()) return;
    final business = ref.read(askodoxPosBusinessProvider(widget.businessId)).valueOrNull;
    if (business == null) return;
    final preview = _preview(business);
    if (preview == null) return;
    final result = await _paySheet(preview.totalPaise, start);
    if (result == null || !mounted) return;
    String? customerId;
    if (_customer == null && result.newDuePerson) {
      customerId = await _dueCustomer(result.dueName, result.duePhone);
      if (customerId == null || !mounted) return;
    }
    await _issue(business, preview, result.payments, customerId: customerId, dueDate: result.dueDate);
  }

  Future<AskodoxPosPayResult?> _paySheet(int total, String start) => showModalBottomSheet<AskodoxPosPayResult>(
        context: context,
        isScrollControlled: true,
        builder: (ctx) => AskodoxPosPaymentSheet(
          total: total,
          allowCredit: _customer != null,
          te: askodoxPosTe(context),
          start: start,
          // Owner 2026-11-24: UPI at the counter shows the shop's own QR right there (fetched only when UPI is chosen).
          shopUpi: () => ref.read(askodoxPosRepositoryProvider).myPaymentMethods().then(askodoxDefaultUpi, onError: (_) => null),
        ),
      );

  /// Owner 2026-11-24: "కొంతమంది క్యాష్ కడతారు, సగం అప్పు పెడతారు" -- a due needs a person. The one typed in the pay sheet:
  /// the shop's customer with that number, else a new customer. The bill's prices stay as they were (walk-in).
  Future<String?> _dueCustomer(String name, String phone) async {
    final te = askodoxPosTe(context);
    final repo = ref.read(askodoxPosRepositoryProvider);
    try {
      if (phone.isNotEmpty) {
        final found = await repo.customers(widget.businessId, q: phone);
        for (final c in found) {
          if (askodoxTenDigits('${c['phone'] ?? ''}') == phone) return '${c['id']}';
        }
      }
      final made = await repo.addCustomer(widget.businessId, {'name': name.isEmpty ? phone : name, 'phone': phone});
      return '${made['id']}';
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _error = e.message(te));
      return null;
    }
  }

  void _sayMoney(List<AskodoxJson> payments) {
    if (!mounted) return;
    final (cash, online) = askodoxMoneyParts(payments);
    ref.read(askodoxMoneySaidProvider)(cash: cash, online: online);
  }

  Future<void> _issue(AskodoxJson business, AskodoxInvoicePreview preview, List<AskodoxJson> payments,
      {String? customerId, String dueDate = ''}) async {
    final te = askodoxPosTe(context);
    final repo = ref.read(askodoxPosRepositoryProvider);
    final queue = ref.read(askodoxPosQueueProvider);
    final body = <String, Object?>{
      'client_txn_id': askodoxNewTxnId(),
      'lines': [for (final l in _cart) l.toRequest()],
      if (customerId != null || _customer != null) 'customer_id': customerId ?? _customer!['id'],
      'payments': payments,
      ..._billTiming(),
    };
    setState(() {
      _issuing = true;
      _error = null;
    });
    try {
      final invoice = await repo.createInvoice(widget.businessId, body);
      _sayMoney(payments);
      if (dueDate.isNotEmpty) {
        // The pay-by day for the baaki reminders (best effort; the bill is already made).
        unawaited(repo.setDueDate(widget.businessId, '${invoice['id']}', dueDate).then((_) => null, onError: (_) => null));
      }
      if (!mounted) return;
      setState(_newCart);
      context.push('/pos/${widget.businessId}/invoice/${invoice['id']}?fresh=1');
    } on AskodoxPosException catch (e) {
      if (!e.retryable) {
        if (mounted) setState(() => _error = e.message(te));
        return;
      }
      final now = DateTime.now();
      final number = await queue.takeNumber(widget.businessId, askodoxFinancialYear(now));
      if (number == null) {
        if (mounted) {
          setState(() => _error = askodoxWords(te, 'ఇంటర్నెట్ లేదు, ఈ ఫోన్‌కి బిల్లు నంబర్ సిరీస్ ఇంకా లేదు. ఒకసారి ఇంటర్నెట్‌తో ఈ స్క్రీన్ తెరవండి.', 'No internet, and this phone has no bill-number series yet. Open this screen once while online.'));
        }
        return;
      }
      final offset = now.timeZoneOffset;
      final sign = offset.isNegative ? '-' : '+';
      final hh = offset.inHours.abs().toString().padLeft(2, '0');
      final mm = (offset.inMinutes.abs() % 60).toString().padLeft(2, '0');
      await queue.add(widget.businessId, {
        ...body,
        'offline': true,
        'issued_at': '${now.toIso8601String().split('.').first}$sign$hh:$mm',
        'device_id': await queue.deviceId(),
        'invoice_number': number,
      });
      _sayMoney(payments);
      if (!mounted) return;
      final local = _localInvoice(business, preview, number, payments);
      setState(_newCart);
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const Key('askodoxPosOfflineIssued'),
          title: Text(te ? 'ఆఫ్‌లైన్ బిల్లు $number' : askodoxFill('Offline bill {0}', [number])),
          content: Text(askodoxWords(te, 'ఈ ఫోన్‌లో దాచాం; ఇంటర్నెట్ వచ్చాక సర్వర్‌కి పంపుతాం. UPI/కార్డ్ మొత్తాలు మీరు నమోదు చేసినవి — ఖాతాలో పడిందో బ్యాంక్ యాప్‌లో చూసుకోండి.', 'Kept on this phone and sent when the internet is back. UPI / card amounts are what you entered — check your bank app for the money.')),
          actions: [
            TextButton(onPressed: () => askodoxPrintInvoice(ctx, ref, local), child: Text(askodoxWords(te, 'ప్రింట్', 'Print'))),
            FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK')),
          ],
        ),
      );
    } finally {
      if (mounted) setState(() => _issuing = false);
    }
  }

  AskodoxJson _localInvoice(AskodoxJson business, AskodoxInvoicePreview preview, String number, List<AskodoxJson> payments) => {
        'number': number,
        'local_date': askodoxPosToday(),
        'title': switch (preview.documentType) {
          'tax_invoice' => 'Tax Invoice',
          'bill_of_supply' => 'Bill of Supply',
          _ => 'Bill',
        },
        'business_snapshot': {'name': business['name'], 'address': business['address'], 'gstin': business['gstin']},
        'customer_snapshot': {'name': _customer?['name'] ?? 'Walk-in customer', 'gstin': _customer?['gstin']},
        'lines': [
          for (var i = 0; i < _cart.length; i++)
            {
              'name': _cart[i].product['name'],
              'unit': _cart[i].unit,
              'qty_milli': _cart[i].qtyMilli,
              'unit_price_paise': _cart[i].pricePaise,
              'total_paise': preview.lines[i].totalPaise,
              'hsn_sac': _cart[i].product['hsn_sac'],
            },
        ],
        'totals': {
          'taxable_paise': preview.taxablePaise,
          'cgst_paise': preview.cgstPaise,
          'sgst_paise': preview.sgstPaise,
          'igst_paise': preview.igstPaise,
          'cess_paise': preview.cessPaise,
          'grand_total_paise': preview.totalPaise,
          'state_tax_label': preview.stateTaxLabel,
        },
        'payments': payments,
        'balance_paise': preview.totalPaise - payments.fold<int>(0, (a, p) => a + askodoxPosInt(p['amount_paise'])),
      };

  Widget _flatTile(AskodoxJson p, int inCart) {
    final te = askodoxPosTe(context);
    final id = '${p['id']}';
    final on = _sel == id;
    final no = askodoxPosInt(p['item_no']);
    final price = askodoxAsksPrice(p) ? (askodoxWords(te, 'ధర అడగండి', 'Ask the price')) : '${askodoxStepRupees(_priceFor(p))}/${p['unit']}';
    return Material(
      color: AskodoxLook.sheet,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        key: ValueKey('askodoxPosProduct-$id'),
        borderRadius: BorderRadius.circular(14),
        onTap: () => _tapTile(p),
        onLongPress: () => _choose(p),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
                color: on ? AskodoxLook.accent : (inCart > 0 ? AskodoxLook.good : AskodoxLook.line), width: on || inCart > 0 ? (AskodoxLook.fresh ? 2 : 2.5) : (AskodoxLook.fresh ? 1 : 1.5)),
          ),
          child: Row(children: [
            Text(askodoxItemIcon('${p['name'] ?? ''}', nameTe: '${p['name_te'] ?? ''}', category: '${p['category'] ?? ''}'),
                style: const TextStyle(fontSize: 21)),
            const SizedBox(width: 7),
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Flexible(
                  child: Text(_nameOf(p),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, height: 1.15, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
                ),
                Text('${no > 0 ? '#$no · ' : ''}$price',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
              ]),
            ),
            if (inCart > 0)
              Container(
                key: ValueKey('askodoxPosTileQty-$id'),
                constraints: const BoxConstraints(minWidth: 30),
                height: 30,
                margin: const EdgeInsets.only(left: 4),
                padding: const EdgeInsets.symmetric(horizontal: 6),
                alignment: Alignment.center,
                decoration: BoxDecoration(color: AskodoxLook.good, borderRadius: BorderRadius.circular(15)),
                child: Text(askodoxQty(inCart, ''),
                    style: TextStyle(color: AskodoxLook.sheet, fontSize: 16, fontWeight: FontWeight.w900)),
              ),
          ]),
        ),
      ),
    );
  }

  /// What the numbers are for + total, "Show" (camera), search; the number pad; how the order goes; how it is paid.
  Widget _padPart(bool te, AskodoxJson? business, AskodoxInvoicePreview? preview) {
    final p = _product(_sel);
    final unit = '${p?['unit'] ?? ''}';
    final qty = _plain(_sel)?.qtyMilli ?? 0;
    final total = preview?.totalPaise ?? 0;
    final line = _seeing
        ? (askodoxWords(te, 'చూస్తున్నాను...', 'Looking...'))
        : p != null
            ? (qty > 0 ? '${_nameOf(p)} · ${askodoxQty(qty, unit)}' : (te ? '${_nameOf(p)} — ఎంత?' : askodoxFill('{0} — how much?', [_nameOf(p)])))
            : _typed.isNotEmpty
                ? (te ? '$_typed · ఐటమ్ నొక్కండి' : askodoxFill('{0} · tap an item', [_typed]))
                : _cart.isNotEmpty
                    ? (te ? askodoxHowMany(_cart.length, 'ఐటమ్', 'ఐటమ్స్') : askodoxFill('{0} items', [_cart.length]))
                    : (askodoxWords(te, 'ఏం ఇచ్చారు?', 'What did they take?'));
    final size = MediaQuery.sizeOf(context);
    final pad = _products.isNotEmpty && MediaQuery.viewInsetsOf(context).bottom < 80 && size.height >= 560;
    final can = !_issuing && business != null;
    final cart = can && _cart.isNotEmpty;
    final shown = total > 0 ? total : askodoxKeypadPaise(_typed);
    final place = [_delivery?['address'], _delivery?['phone']].map((v) => '${v ?? ''}').where((v) => v.isNotEmpty).join(' · ');
    Widget way(String key, String label, int flex, Color color, VoidCallback? onTap) => Expanded(
          flex: flex,
          child: FilledButton(
            key: Key(key),
            style: FilledButton.styleFrom(
                minimumSize: const Size(0, 52),
                padding: const EdgeInsets.symmetric(horizontal: 4),
                // The new look: cash is the one gold button, the others are calm beside it.
                backgroundColor: AskodoxLook.fresh && color != AskodoxLook.accent ? AskodoxLook.saidTint : color,
                foregroundColor: AskodoxLook.fresh && color != AskodoxLook.accent ? AskodoxLook.text : AskodoxLook.inkOn(color)),
            onPressed: onTap,
            child: FittedBox(child: Text(label, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900))),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(line,
                  key: const Key('askodoxPosPadLine'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AskodoxLook.muted)),
              Text(total > 0 || shown == 0 ? askodoxPaise(total) : askodoxPaise(shown),
                  key: const Key('askodoxPosTotal'), style: const TextStyle(fontSize: 22, height: 1.1, fontWeight: FontWeight.w900)),
              if (preview != null && preview.taxPaise > 0)
                Text('${askodoxWords(te, 'పన్ను', 'Tax')} ${askodoxPaise(preview.taxPaise)} · ${askodoxWords(te, 'ఇది అంచనా, సర్వర్ బిల్లే ఫైనల్', 'preview; the server bill is final')}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
            ]),
          ),
          if (p != null && (unit == 'kg' || unit == 'g'))
            IconButton(
              key: const Key('askodoxPosWeigh'),
              tooltip: askodoxWords(te, 'తూకం యంత్రం / ట్రే బరువు', 'Scale / tare weight'),
              onPressed: () => _pickQty(p),
              icon: const Icon(Icons.scale_outlined),
            ),
          TextButton.icon(
            key: const Key('askodoxPosShow'),
            onPressed: _issuing || _seeing || _products.isEmpty ? null : _show,
            icon: const Icon(Icons.photo_camera_outlined, size: 22),
            label: Text(askodoxWords(te, 'చూపించు', 'Show'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          ),
          if (!_tall)
            IconButton(
              key: const Key('askodoxPosFind'),
              tooltip: askodoxWords(te, 'పేరు / బార్‌కోడ్‌తో వెతుకు', 'Find by name / barcode'),
              onPressed: () => setState(() {
                _find = !_find;
                if (!_find) _search.clear();
              }),
              icon: Icon(_find ? Icons.close : Icons.search),
            ),
        ]),
        if (_seeing) const LinearProgressIndicator(minHeight: 3),
        if (pad) ...[
          const SizedBox(height: 4),
          AskodoxBillPad(dot: p != null && askodoxPadDot(unit), keyHeight: size.height < 720 ? 38 : 44, onKey: _padKey),
        ],
        if (_cart.isNotEmpty) ...[
          const SizedBox(height: 6),
          AskodoxCounterKindChips(
              kind: _kind, food: business == null || askodoxPosHasTables(business), onKind: _pickKind),
        ],
        const SizedBox(height: 6),
        if (_kind == 'now')
          Row(children: [
            way('askodoxPosCash', _issuing ? (askodoxWords(te, 'బిల్లు…', 'Billing…')) : (askodoxWords(te, 'క్యాష్', 'Cash')), 3, AskodoxLook.accent,
                cart || (can && _typed.isNotEmpty) ? () => _cash(business, preview) : null),
            const SizedBox(width: 6),
            way('askodoxPosUpi', 'UPI', 2, AskodoxLook.accentText,
                cart ? () => _pay('upi') : (can && _typed.isNotEmpty ? () => _amountOnly(business, 'online') : null)),
            const SizedBox(width: 6),
            way('askodoxPosDue', askodoxWords(te, 'బాకీ', 'Due'), 2, AskodoxLook.warnStrong, cart ? () => _pay('due') : null),
            const SizedBox(width: 2),
            TextButton(
              key: const Key('askodoxPosPay'),
              style: TextButton.styleFrom(minimumSize: const Size(52, 52), padding: const EdgeInsets.symmetric(horizontal: 6)),
              onPressed: cart ? _pay : null,
              child: Text(askodoxWords(te, 'వేరే', 'Other'), style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
          ])
        else if (_kind == 'takeaway')
          Row(children: [
            way('askodoxPosParcelCash', askodoxWords(te, 'పార్సిల్ · క్యాష్', 'Parcel · cash'), 4, AskodoxLook.accent,
                cart ? () => _parcel('cash') : null),
            const SizedBox(width: 6),
            way('askodoxPosParcelUpi', 'UPI', 2, AskodoxLook.accentText, cart ? _parcelUpi : null),
            const SizedBox(width: 6),
            way('askodoxPosParcelLater', askodoxWords(te, 'డబ్బు తర్వాత', 'Pay later'), 3, AskodoxLook.warnStrong,
                cart ? () => _parcel('') : null),
          ])
        else if (_kind == 'delivery') ...[
          Row(children: [
            AskodoxQuestionMic(
                key: const Key('askodoxPosDeliverySay'), lang: te ? 'te' : 'en', followCentre: false, always: true, onText: _deliverySaid),
            Expanded(
              child: Text(
                  place.isNotEmpty
                      ? place
                      : (askodoxWords(te, 'చోటు చెప్పండి (కావాలంటే): "బస్టాండ్ దగ్గరికి, క్యాష్"', 'Say the place (if you like): "near the bus stand, cash"')),
                  key: const Key('askodoxPosDeliveryPlace'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
            ),
            TextButton(
              key: const Key('askodoxPosDeliveryMore'),
              onPressed: cart ? () => unawaited(_sendToKitchen()) : null,
              child: Text(askodoxWords(te, 'నంబర్ / మ్యాప్', 'Number / map'), style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
          ]),
          Row(children: [
            way('askodoxPosDeliveryCash', askodoxWords(te, 'క్యాష్', 'Cash'), 3, AskodoxLook.accent, cart ? () => _deliver('cash') : null),
            const SizedBox(width: 6),
            way('askodoxPosDeliveryUpi', 'UPI', 2, AskodoxLook.accentText, cart ? () => _deliver('upi') : null),
            const SizedBox(width: 6),
            way('askodoxPosDeliveryThere', askodoxWords(te, 'అక్కడ తీసుకోవాలి', 'Collect there'), 4, AskodoxLook.warnStrong, cart ? () => _deliver('') : null),
          ]),
        ] else
          const SizedBox(height: 52),
      ]),
    );
  }

  /// The spoken-order example from THIS shop's own items ("2 Apollo Chicken, 1 Apollo Fish"), never another trade's.
  String _sayExample(bool te) {
    final names = [
      for (final p in _products)
        if ('${p['name'] ?? ''}'.trim().isNotEmpty && '${p['name']}'.length <= 22) '${p['name']}'.trim()
    ].take(2).toList();
    if (names.isEmpty) return askodoxWords(te, '"2 కిలో చికెన్, 1 కూల్ డ్రింక్"', '"2 kg chicken, 1 cool drink"');
    return names.length == 1 ? '"2 ${names[0]}"' : '"2 ${names[0]}, 1 ${names[1]}"';
  }

  @override
  Widget build(BuildContext context) {
    _applyOffers(); // idempotent: the offer discount follows the quantity on every rebuild
    final te = askodoxPosTe(context);
    final business = ref.watch(askodoxPosBusinessProvider(widget.businessId)).valueOrNull;
    final preview = business == null ? null : _preview(business);
    final live = ref.watch(askodoxDeliveryLiveProvider(widget.businessId));
    return Scaffold(
      appBar: AskodoxAppBar(
        title: live.out == 0
            ? Text(askodoxWords(te, 'కౌంటర్ బిల్లు', 'Counter bill'))
            : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(askodoxWords(te, 'కౌంటర్ బిల్లు', 'Counter bill'), maxLines: 1, overflow: TextOverflow.ellipsis),
                Text(te ? 'దారిలో ${live.out}' : askodoxFill('{0} on the way', [live.out]),
                    key: const Key('askodoxPosOnTheWay'),
                    maxLines: 1,
                    style: const TextStyle(fontSize: 13, height: 1.2, fontWeight: FontWeight.w900)),
              ]),
        actions: [
          // The new look keeps only what can be pressed now, so the page's name has its room
          // (the bills put aside have their own row lower down).
          if (!AskodoxLook.fresh || _cart.isNotEmpty) IconButton(
            key: const Key('askodoxPosHold'),
            tooltip: _cart.isEmpty && _held.isNotEmpty ? (askodoxWords(te, 'పక్కన పెట్టిన బిల్లు తెరువు', 'Open the held bill')) : (askodoxWords(te, 'బిల్లు పక్కన పెట్టు', 'Hold bill')),
            // Nothing on the bill and one put aside: the same button brings it back.
            onPressed: _cart.isNotEmpty
                ? () => unawaited(_saveDraft('hold'))
                : _held.isEmpty
                    ? null
                    : () => unawaited(_held.length == 1 ? _openHeld(_held.first) : _resume()),
            icon: const Icon(Icons.pause_circle_outline),
          ),
          if (!AskodoxLook.fresh || _cart.isNotEmpty) IconButton(
            key: const Key('askodoxPosQuote'),
            tooltip: askodoxWords(te, 'కొటేషన్', 'Quotation'),
            onPressed: _cart.isEmpty ? null : () => unawaited(_saveDraft('quotation')),
            icon: const Icon(Icons.request_quote_outlined),
          ),
          if (!AskodoxLook.fresh || _cart.isEmpty) IconButton(
            key: const Key('askodoxPosHeld'),
            tooltip: askodoxWords(te, 'పక్కన పెట్టిన బిల్లులు', 'Held bills'),
            onPressed: _resume,
            icon: const Icon(Icons.history),
          ),
          TextButton.icon(
            key: const Key('askodoxPosCustomer'),
            onPressed: _chooseCustomer,
            icon: const Icon(Icons.person_outline),
            label: Text(_customer == null ? (askodoxWords(te, 'వాక్-ఇన్', 'Walk-in')) : '${_customer!['name']}'),
          ),
        ],
      ),
      // Owner 2026-11-23 (drew an arrow from the two boxes down to the total): the tiles fill the screen, the speak /
      // type boxes sit at the bottom right above Total + Pay -- where the thumb is, like the chat.
      body: Column(children: [
        AskodoxCounterAsk(
            key: _counterKey, businessId: widget.businessId, askId: widget.ask, onOpenBill: _fromCounter),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _products.isEmpty
                  ? Center(
                      child: TextButton(
                        onPressed: () => context.push('/pos/${widget.businessId}/items'),
                        child: Text(askodoxWords(te, 'ముందు సరుకులు జోడించండి', 'Add your items first')),
                      ),
                    )
                  : LayoutBuilder(builder: (context, box) {
                      // Picture tiles, like a counter POS: wider screens get more columns.
                      final columns = (box.maxWidth / 112).floor().clamp(3, 8);
                      final visible = _visible;
                      final inCart = <Object?, int>{};
                      for (final l in _cart) {
                        inCart[l.product['id']] = (inCart[l.product['id']] ?? 0) + l.qtyMilli;
                      }
                      final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.5).toDouble();
                      return GridView.builder(
                        key: const Key('askodoxPosProducts'),
                        padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
                        // A phone: flat tiles, so many items stay in sight above the number pad.
                        gridDelegate: _tall
                            ? SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: columns, mainAxisSpacing: 8, crossAxisSpacing: 8, childAspectRatio: 0.78)
                            : SliverGridDelegateWithMaxCrossAxisExtent(
                                maxCrossAxisExtent: 240, mainAxisSpacing: 7, crossAxisSpacing: 7, mainAxisExtent: 56 * scale),
                        itemCount: visible.length,
                        itemBuilder: (context, i) {
                          final p = visible[i];
                          if (!_tall) return _flatTile(p, inCart[p['id']] ?? 0);
                          return AskodoxPosProductTile(
                            key: ValueKey('askodoxPosProduct-${p['id']}'),
                            businessId: widget.businessId,
                            product: p,
                            priceText: '${askodoxPaise(_priceFor(p))}/${p['unit']}${askodoxPosList(p['tiers']).isEmpty ? '' : ' ▾'}',
                            inCartMilli: inCart[p['id']] ?? 0,
                            onTap: () => _tapTile(p),
                            onLongPress: () => _choose(p),
                          );
                        },
                      );
                    }),
        ),
        // Owner 2026-11-23: an EMPTY cart took half the screen and cut the item tiles. The cart shows only when it
        // has items -- a strip (how many) that folds; the list under it is bounded so the tiles stay big.
        if (_cart.isNotEmpty) ...[
          const Divider(height: 1),
          InkWell(
            key: const Key('askodoxPosCartStrip'),
            onTap: () => setState(() => _cartFold = !_cartOpen),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
              child: Row(children: [
                const Icon(Icons.shopping_basket_outlined, size: 20),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(te ? '${askodoxHowMany(_cart.length, 'ఐటమ్', 'ఐటమ్స్')} బిల్లులో' : askodoxFill('{0} in the bill', [_cart.length]),
                        style: const TextStyle(fontWeight: FontWeight.w800))),
                Icon(_cartOpen ? Icons.expand_more : Icons.expand_less),
              ]),
            ),
          ),
          if (_cartOpen)
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.28),
              child: ListView(key: const Key('askodoxPosCart'), shrinkWrap: true, children: [
                for (var i = 0; i < _cart.length; i++)
                  ListTile(
                    key: ValueKey('askodoxPosCartLine-$i'),
                    dense: true,
                    title: Text('${_cart[i].product['name']}'),
                    subtitle: Text([
                      '${askodoxQty(_cart[i].qtyMilli, _cart[i].unit)} × ${askodoxPaise(_cart[i].pricePaise)}',
                      if (_cart[i].grossMilli != null)
                        '(${askodoxQty(_cart[i].grossMilli!, '')} − ${askodoxQty(_cart[i].tareMilli ?? 0, '')} ${te ? 'ట్రే' : askodoxWordsFor('tare')})',
                      if (_cart[i].discountPaise > 0) '− ${askodoxPaise(_cart[i].discountPaise)}',
                      if (_cart[i].override) (askodoxWords(te, 'ధర మార్పు (మేనేజర్)', 'price changed (manager)')),
                      if (_cart[i].fromScale) (askodoxWords(te, '· తూకం యంత్రం', '· from scale')),
                      if (_cart[i].serials.isNotEmpty) '· ${_cart[i].serials.join(', ')}',
                    ].join(' ')),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      if (preview != null && i < preview.lines.length) Text(askodoxPaise(preview.lines[i].totalPaise)),
                      IconButton(tooltip: askodoxIconTip(Icons.close), 
                        key: ValueKey('askodoxPosRemove-$i'),
                        onPressed: () => setState(() => _cart.removeAt(i)),
                        icon: const Icon(Icons.close, size: 18),
                      ),
                    ]),
                  ),
              ]),
            ),
        ],
        if (_held.isNotEmpty)
          SizedBox(
            height: 52,
            child: ListView(
              key: const Key('askodoxPosHeldRow'),
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                for (final d in _held)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ActionChip(
                      key: ValueKey('askodoxPosHeldChip-${d['id']}'),
                      backgroundColor: AskodoxLook.warnBg,
                      label: Text('${askodoxWords(te, 'పక్కన పెట్టిన బిల్లు', 'Held')}: ${d['title'] ?? ''}',
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AskodoxLook.warnText)),
                      onPressed: _loading ? null : () => unawaited(_openHeld(d)),
                    ),
                  ),
              ],
            ),
          ),
        AskodoxDeliveryLiveCards(businessId: widget.businessId, roomy: _cart.isEmpty),
        AskodoxFastBillCard(businessId: widget.businessId, onChange: _fastBack, live: live.has),
        if (_find || _tall) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
          child: Row(children: [
            Expanded(
              child: TextField(
                key: const Key('askodoxPosCommand'),
                controller: _command,
                onSubmitted: (_) => _runCommand(),
                decoration: InputDecoration(
                  isDense: true,
                  border: const OutlineInputBorder(),
                  prefixIcon: AskodoxQuestionMic(
                    lang: te ? 'te' : 'en',
                    onText: (text) {
                      _command.text = text;
                      _runCommand();
                    },
                  ),
                  hintText: _sayExample(te),
                ),
              ),
            ),
            IconButton(tooltip: askodoxIconTip(Icons.send), key: const Key('askodoxPosCommandGo'), onPressed: _runCommand, icon: const Icon(Icons.send)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
          child: TextField(
            key: const Key('askodoxPosSearch'),
            controller: _search,
            onChanged: (_) => setState(() {}),
            onSubmitted: (text) {
              final code = askodoxCleanBarcode(text);
              final packHit = code.isNotEmpty &&
                  _products.any((p) => askodoxPosList(p['packs']).any((k) => askodoxCleanBarcode('${k['barcode'] ?? ''}') == code));
              if (packHit || askodoxProductsByBarcode(text, _products).length == 1) {
                _search.clear();
                _handleBarcode(text);
                return;
              }
              // A typed menu number + Enter adds that item at once (the keyboard's tick = one tap).
              final number = int.tryParse(text.replaceFirst('#', '').trim());
              final hits = number == null ? const <AskodoxJson>[] : _products.where((p) => askodoxPosInt(p['item_no']) == number).toList();
              if (hits.length == 1) {
                _search.clear();
                setState(() {});
                _choose(hits.first);
              }
            },
            decoration: InputDecoration(
                isDense: true,
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(
                  key: const Key('askodoxPosScan'),
                  tooltip: askodoxWords(te, 'బార్‌కోడ్ స్కాన్', 'Scan barcode'),
                  onPressed: _scanBarcode,
                  icon: const Icon(Icons.qr_code_scanner),
                ),
                hintText: askodoxWords(te, 'నంబర్ / పేరు / బార్‌కోడ్', 'Number / name / barcode')),
          ),
        ),
        ],
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(_error!, key: const Key('askodoxPosSaleError'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        SafeArea(top: false, child: _padPart(te, business, preview)),
      ]),
    );
  }
}

/// What the pay sheet decided: the payments, and for a due (బాకీ) whose it is (when no customer was chosen) and the
/// day they will pay (for the baaki reminders).
class AskodoxPosPayResult {
  const AskodoxPosPayResult(this.payments, {this.dueName = '', this.duePhone = '', this.dueDate = ''});
  final List<AskodoxJson> payments;
  final String dueName, duePhone, dueDate;

  bool get newDuePerson => dueName.isNotEmpty || duePhone.isNotEmpty;
}

/// The default UPI (id, payee) among the person's own ways to be paid; null when there is none.
(String, String)? askodoxDefaultUpi(List<AskodoxJson> methods) {
  final upis = [for (final m in methods) if (m['kind'] != 'bank' && '${m['upi_id'] ?? ''}'.isNotEmpty) m];
  if (upis.isEmpty) return null;
  final m = upis.firstWhere((u) => u['is_default'] == true, orElse: () => upis.first);
  return ('${m['upi_id']}', '${m['payee_name'] ?? ''}');
}

class AskodoxPosPaymentSheet extends StatefulWidget {
  const AskodoxPosPaymentSheet(
      {super.key, required this.total, required this.allowCredit, required this.te, this.shopUpi, this.allowDue = true, this.start = 'cash'});
  final int total;

  /// The way chosen first (the counter's own Cash / UPI / Due buttons).
  final String start;
  final bool allowCredit;

  /// The బాకీ / Due way (off where a bill cannot carry a customer, e.g. self-shopping checkout).
  final bool allowDue;
  final bool te;

  /// The shop's own UPI (id, payee) for the QR shown when UPI is chosen; null = no QR.
  final Future<(String, String)?> Function()? shopUpi;

  @override
  State<AskodoxPosPaymentSheet> createState() => AskodoxPosPaymentSheetState();
}

class AskodoxPosPaymentSheetState extends State<AskodoxPosPaymentSheet> {
  final List<AskodoxJson> _payments = [];
  final _amount = TextEditingController();
  final _reference = TextEditingController();
  String _method = 'cash';
  Future<(String, String)?>? _upi;
  final _dueName = TextEditingController();
  final _duePhone = TextEditingController();
  final _dueChoices = askodoxDueDateChoices(DateTime.now());
  late (String, String, DateTime) _dueWhen = _dueChoices[2];

  /// A due needs a person: the chosen customer, or a name / 10-digit number typed here.
  bool get _dueOk =>
      widget.allowCredit || _dueName.text.trim().isNotEmpty || askodoxTenDigits(_duePhone.text).isNotEmpty;

  int get _paid => _payments.fold(0, (a, p) => a + askodoxPosInt(p['amount_paise']));
  int get _left => widget.total - _paid;

  @override
  void initState() {
    super.initState();
    _amount.text = askodoxPaise(widget.total, symbol: false).replaceAll(',', '');
    _method = widget.start;
    if (_method == 'upi') _upi = widget.shopUpi?.call();
  }

  @override
  void dispose() {
    _amount.dispose();
    _reference.dispose();
    _dueName.dispose();
    _duePhone.dispose();
    super.dispose();
  }

  /// The amount in the box as a payment, when it can be one.
  AskodoxJson? get _typed {
    if (_method == 'due') return null;
    final paise = askodoxParsePaise(_amount.text);
    if (paise == null || paise <= 0 || paise > _left) return null;
    return {'method': _method, 'amount_paise': paise, 'reference': _reference.text.trim()};
  }

  /// Owner 2026-11-23: one payment needs no "Add payment" tap -- with nothing added yet, Issue takes the amount in the
  /// box with the chosen way (the button says which). "All as due" stays its own button.
  List<AskodoxJson>? get _issuePayments {
    if (_method == 'due') return _dueOk ? List.of(_payments) : null;
    if (_payments.isNotEmpty) return _left == 0 || widget.allowCredit ? _payments : null;
    final typed = _typed;
    if (typed == null) return widget.allowCredit ? const [] : null;
    final left = _left - askodoxPosInt(typed['amount_paise']);
    return left == 0 || widget.allowCredit ? [typed] : null;
  }

  /// Owner 2026-11-24 ("UPI select అవ్వట్లేదు"): the bill was already paid in full by ONE added payment (Cash, the
  /// default), so picking UPI changed nothing. Picking a way now moves that one payment to it; UPI also shows the QR.
  void _choose(String method) {
    setState(() {
      _method = method;
      if (_payments.length == 1 && _left == 0) {
        // Due on a bill already paid in one go = the whole bill is a due.
        if (method == 'due') {
          _payments.clear();
        } else {
          _payments[0] = {..._payments[0], 'method': method};
        }
      }
      _amount.text = askodoxPaise(_left, symbol: false).replaceAll(',', '');
      if (method == 'upi') _upi ??= widget.shopUpi?.call();
    });
  }

  AskodoxPosPayResult get _result => AskodoxPosPayResult(
        _issuePayments ?? const [],
        dueName: _method == 'due' && !widget.allowCredit ? _dueName.text.trim() : '',
        duePhone: _method == 'due' && !widget.allowCredit ? askodoxTenDigits(_duePhone.text) : '',
        dueDate: _method == 'due' && _left > 0 ? askodoxIsoDay(_dueWhen.$3) : '',
      );

  /// An added payment can be taken off again (a wrong tap is never stuck in the bill).
  void _remove(int index) {
    setState(() {
      _payments.removeAt(index);
      _amount.text = askodoxPaise(_left, symbol: false).replaceAll(',', '');
    });
  }

  /// The amount the QR asks for: the box when it holds a valid amount, else what is left.
  int get _qrPaise {
    final typed = askodoxParsePaise(_amount.text);
    if (typed != null && typed > 0 && typed <= _left) return typed;
    if (_left > 0) return _left;
    final upi = _payments.where((p) => p['method'] == 'upi');
    return upi.isEmpty ? widget.total : askodoxPosInt(upi.last['amount_paise']);
  }

  void _add() {
    final paise = askodoxParsePaise(_amount.text);
    if (paise == null || paise <= 0 || paise > _left) return;
    setState(() {
      _payments.add({'method': _method, 'amount_paise': paise, 'reference': _reference.text.trim()});
      _amount.text = askodoxPaise(_left, symbol: false).replaceAll(',', '');
      _reference.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    final labels = {
      'cash': askodoxWords(te, 'క్యాష్', 'Cash'),
      'upi': 'UPI',
      'card': askodoxWords(te, 'కార్డ్', 'Card'),
      'bank_transfer': askodoxWords(te, 'బ్యాంక్', 'Bank'),
      'cheque': askodoxWords(te, 'చెక్', 'Cheque'),
      if (widget.allowDue) 'due': askodoxWords(te, 'బాకీ', 'Due'),
    };
    // Scrolls when the QR makes it taller than a small phone.
    return SingleChildScrollView(
        child: Padding(
      padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${askodoxWords(te, 'మొత్తం', 'Total')} ${askodoxPaise(widget.total)} · ${te ? 'మిగిలింది' : askodoxWordsFor('left')} ${askodoxPaise(_left)}',
            key: const Key('askodoxPosLeft'), style: const TextStyle(fontWeight: FontWeight.w800)),
        Wrap(spacing: 6, children: [
          for (final e in labels.entries)
            ChoiceChip(
                key: ValueKey('askodoxPosPayWay-${e.key}'),
                label: Text(e.value),
                selected: _method == e.key,
                onSelected: (_) => _choose(e.key)),
        ]),
        if (_method == 'due') ...[
          const SizedBox(height: 8),
          Text(te ? '${askodoxPaise(_left)} బాకీగా ఉంటుంది' : askodoxFill('{0} stays as a due', [askodoxPaise(_left)]),
              key: const Key('askodoxPosDueLeft'), style: TextStyle(fontWeight: FontWeight.w800, color: AskodoxLook.adapt(const Color(0xFFCF4417)))),
          if (!widget.allowCredit) ...[
            AskodoxPosField(
                key: const Key('askodoxPosDueName'),
                controller: _dueName,
                label: askodoxWords(te, 'బాకీ ఎవరిది? పేరు', 'Whose due? Name'),
                onChanged: (_) => setState(() {})),
            AskodoxPosField(
                key: const Key('askodoxPosDuePhone'),
                controller: _duePhone,
                number: true,
                decimal: false,
                label: askodoxWords(te, 'ఫోన్ నంబర్ (గుర్తు పంపడానికి)', 'Phone (for reminders)'),
                onChanged: (_) => setState(() {})),
          ],
          Text(askodoxWords(te, 'ఎప్పుడు కడతారు?', 'When will they pay?'), style: const TextStyle(fontWeight: FontWeight.w700)),
          Wrap(spacing: 6, children: [
            for (final c in _dueChoices)
              ChoiceChip(
                key: ValueKey('askodoxPosDueWhen-${c.$1}'),
                label: Text(te ? c.$2 : askodoxInWords(c.$1)),
                selected: _dueWhen == c,
                onSelected: (_) => setState(() => _dueWhen = c),
              ),
          ]),
        ] else ...[
          AskodoxPosField(
              controller: _amount, number: true, label: askodoxWords(te, 'మొత్తం (₹)', 'Amount (₹)'), onChanged: (_) => setState(() {})),
          if (_method != 'cash') AskodoxPosField(controller: _reference, label: askodoxWords(te, 'రిఫరెన్స్ (UTR మొదలైనవి)', 'Reference (UTR etc.)')),
        ],
        if (_method == 'upi' && _upi != null)
          FutureBuilder<(String, String)?>(
            future: _upi,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator()));
              }
              final upi = snap.data;
              if (upi == null) {
                return TextButton(
                  key: const Key('askodoxPosPayAddUpi'),
                  onPressed: () => context.push('/me/payment-methods'),
                  child: Text(askodoxWords(te, 'QR చూపడానికి మీ UPI జోడించండి', 'Add your UPI to show a QR')),
                );
              }
              return Center(
                child: AskodoxQrPoster(
                  qrKey: const Key('askodoxPosPayQr'),
                  data: 'upi://pay?pa=${Uri.encodeComponent(upi.$1)}${upi.$2.isEmpty ? '' : '&pn=${Uri.encodeComponent(upi.$2)}'}'
                      '&am=${(_qrPaise / 100).toStringAsFixed(2)}&cu=INR',
                  te: te,
                  title: upi.$2.isEmpty ? upi.$1 : upi.$2,
                  size: 160,
                  actions: false,
                  fileName: 'askodox-counter-qr',
                  footnoteEn: "Shop's own UPI · ASKODOX never holds your money",
                  footnoteTe: 'షాప్ సొంత UPI · ASKODOX మీ డబ్బు ఉంచుకోదు',
                ),
              );
            },
          ),
        if (_method == 'upi' || _method == 'card')
          Text(
            askodoxWords(te, 'QR చూపించడం = డబ్బు అందినట్టు కాదు. మీ ఫోన్ / బ్యాంక్‌లో వచ్చిందని చూసి మాత్రమే జోడించండి.', 'Showing a QR is not payment. Add this only after you see the money arrive in your bank / UPI app.'),
            style: TextStyle(fontSize: 11.5, color: AskodoxLook.adapt(const Color(0xFFC15315))),
          ),
        Row(children: [
          OutlinedButton(
              key: const Key('askodoxPosAddPayment'),
              onPressed: _method == 'due' ? null : _add,
              child: Text(askodoxWords(te, 'చెల్లింపు జోడించు', 'Add payment'))),
          const Spacer(),
          for (var i = 0; i < _payments.length; i++)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: InputChip(
                key: ValueKey('askodoxPosPayment-$i'),
                label: Text('${labels[_payments[i]['method']]} ${askodoxPaise(askodoxPosInt(_payments[i]['amount_paise']))}'),
                onDeleted: () => _remove(i),
                deleteButtonTooltipMessage: askodoxWords(te, 'తీసేయి', 'Remove'),
              ),
            ),
        ]),
        if (_left > 0 && widget.allowCredit && _method != 'due')
          Text(askodoxWords(te, 'మిగిలినది కస్టమర్ ఖాతాలో బాకీగా ఉంటుంది.', 'The rest goes on the customer\'s credit account.'), style: const TextStyle(fontSize: 12)),
        if (_left > 0 && !widget.allowCredit && _method != 'due')
          Text(
              widget.allowDue
                  ? (askodoxWords(te, 'మిగిలినది బాకీ పెట్టాలంటే "బాకీ" నొక్కండి.', 'To leave the rest as a due, tap Due.'))
                  : (askodoxWords(te, 'మొత్తం కట్టాలి.', 'The whole bill must be paid.')),
              style: const TextStyle(fontSize: 12)),
        if (_method == 'due' && !_dueOk)
          Text(askodoxWords(te, 'బాకీకి పేరు లేదా ఫోన్ నంబర్ రాయండి.', 'Give a name or phone number for the due.'),
              style: TextStyle(fontSize: 12, color: AskodoxLook.adapt(const Color(0xFFC15315)))),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            key: const Key('askodoxPosIssue'),
            onPressed: _issuePayments == null ? null : () => Navigator.pop(context, _result),
            child: Text(_method == 'due' && _left > 0
                ? (te ? 'బిల్లు ఇవ్వు — ${askodoxPaise(_left)} బాకీ' : askodoxFill('Make the bill — {0} due', [askodoxPaise(_left)]))
                : _payments.isEmpty && _typed != null
                ? (te
                    ? '${labels[_method]} ${askodoxPaise(askodoxPosInt(_typed!['amount_paise']))} — బిల్లు ఇవ్వు'
                    : askodoxFill('Make the bill — {0} {1}', [labels[_method], askodoxPaise(askodoxPosInt(_typed!['amount_paise']))]))
                : (askodoxWords(te, 'బిల్లు ఇవ్వు', 'Make the bill'))),
          ),
        ),
        if (_payments.isEmpty && widget.allowCredit)
          Center(
            child: TextButton(
              key: const Key('askodoxPosAllDue'),
              onPressed: () => Navigator.pop(context, const AskodoxPosPayResult([])),
              child: Text(askodoxWords(te, 'మొత్తం బాకీగా ఇవ్వు', 'Make all bills as due')),
            ),
          ),
      ]),
    ));
  }
}

/// Prints [invoice] on the saved printer (plain-text ESC/POS). Hardware result is
/// reported exactly as the printer link answered. Returns true only when the printer took the bytes; with
/// [businessId] the server also records the print, so bill history stops showing "print pending".
Future<bool> askodoxPrintInvoice(BuildContext context, WidgetRef ref, AskodoxJson invoice, {String? businessId}) async {
  final te = askodoxPosTe(context);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final printer = await AskodoxSavedPrinter.load();
  if (printer == null) {
    messenger?.showSnackBar(SnackBar(content: Text(askodoxWords(te, 'ముందు ప్రింటర్ ఎంచుకోండి.', 'Choose a printer first (Printer).'))));
    return false;
  }
  try {
    final bytes = askodoxInvoiceNeedsRaster(invoice)
        ? await askodoxRasterReceipt(
            askodoxReceiptLines(invoice, columns: askodoxReceiptColumns(printer.paperMm), asciiOnly: false),
            paperMm: printer.paperMm)
        : askodoxReceiptBytes(invoice, paperMm: printer.paperMm);
    await ref.read(askodoxPrinterTransportProvider).write(printer.id, bytes);
    messenger?.showSnackBar(SnackBar(content: Text(askodoxWords(te, 'ప్రింటర్‌కి పంపాం.', 'Sent to the printer.'))));
    final id = '${invoice['id'] ?? ''}';
    if (businessId != null && businessId.isNotEmpty && id.isNotEmpty) {
      // Best effort: a lost network only leaves the "print pending" mark in history.
      unawaited(ref.read(askodoxPosRepositoryProvider).billPrinted(businessId, id).then((_) {}, onError: (_) {}));
    }
    return true;
  } on AskodoxPrinterException catch (e) {
    messenger?.showSnackBar(SnackBar(content: Text(e.message(te))));
    return false;
  }
}
