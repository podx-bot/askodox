import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/providers/backend_providers.dart';
import '../matching/data/universal_match_repository.dart';
import '../pos/data/pos_repository.dart';
import '../steps/presentation/marketplace_widgets.dart';
import '../../core/i18n/app_words.dart';
import '../../core/i18n/how_many.dart';

/// ONDC order sheet (owner 2026-12-19 "ONDC పని మొదలుపెట్టు"; design docs/designs/ondc-buyer/ section 8).
///
/// The card's "కార్ట్" (or a typed "yes, order it") opens this. ASKODOX asks the shop for its REAL price at once
/// (nothing about the buyer is sent), shows every line, the delivery time and "pay when it comes", takes the address
/// once, and the ONE yes covers the total seen + the name / phone / address going to that one shop. A different
/// total from the shop is said plainly and asked again -- never sent silently.
const askodoxOndcAddressKey = 'askodox.ondc.address.v1';

Future<void> askodoxOpenOndcSheet(BuildContext context, UniversalMatch match, {required bool te}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: AskodoxLook.sheet,
    builder: (_) => AskodoxOndcOrderSheet(match: match, te: te),
  );
}

String askodoxRupees(Object? paise) {
  final p = askodoxPosInt(paise);
  final r = p / 100;
  return p % 100 == 0 ? '₹${r.toStringAsFixed(0)}' : '₹${r.toStringAsFixed(2)}';
}

/// Plain words for an order's state (server `ondc/buyer.py` states + the seller's delivery step).
String askodoxOndcStateWords(String state, String sellerState, bool te) {
  final step = switch (sellerState) {
    'Pending' => askodoxWords(te, 'షాప్ సిద్ధం చేస్తోంది', 'The shop is getting it ready'),
    'Packed' => askodoxWords(te, 'ప్యాక్ అయ్యింది', 'Packed'),
    'Agent-assigned' => askodoxWords(te, 'డెలివరీ మనిషిని పెట్టారు', 'A delivery person is assigned'),
    'Order-picked-up' => askodoxWords(te, 'షాప్ నుంచి బయలుదేరింది', 'Picked up from the shop'),
    'Out-for-delivery' => askodoxWords(te, 'దారిలో ఉంది', 'On the way'),
    'Order-delivered' => askodoxWords(te, 'అందింది', 'Delivered'),
    _ => '',
  };
  if (step.isNotEmpty && state != 'cancelled' && state != 'not_placed') return step;
  return switch (state) {
    'checking' => askodoxWords(te, 'షాప్ జవాబు కోసం చూస్తున్నాం', 'Waiting for the shop to confirm'),
    'created' => askodoxWords(te, 'ఆర్డర్ షాప్‌కి చేరింది', 'The shop has the order'),
    'accepted' => askodoxWords(te, 'షాప్ ఒప్పుకుంది', 'The shop accepted'),
    'in_progress' => askodoxWords(te, 'సిద్ధం అవుతోంది', 'Being prepared'),
    'completed' => askodoxWords(te, 'అందింది', 'Delivered'),
    'cancelled' => askodoxWords(te, 'రద్దు అయ్యింది', 'Cancelled'),
    'cancel_asked' => askodoxWords(te, 'రద్దు అడిగాం', 'Cancel asked'),
    'not_placed' => askodoxWords(te, 'ఆర్డర్ వెళ్లలేదు, డబ్బు ఏమీ పోలేదు', 'Not placed, no money was taken'),
    _ => state,
  };
}

class AskodoxOndcOrderSheet extends ConsumerStatefulWidget {
  const AskodoxOndcOrderSheet({super.key, required this.match, required this.te});
  final UniversalMatch match;
  final bool te;

  @override
  ConsumerState<AskodoxOndcOrderSheet> createState() => _AskodoxOndcOrderSheetState();
}

class _AskodoxOndcOrderSheetState extends ConsumerState<AskodoxOndcOrderSheet> {
  int _qty = 1;
  bool _busy = false;
  String _error = '';
  String _changed = '';
  AskodoxJson _order = const {};
  AskodoxJson _placed = const {};
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _building = TextEditingController();
  final _locality = TextEditingController();
  final _city = TextEditingController();
  final _state = TextEditingController();
  final _pin = TextEditingController();
  bool _editAddress = true;
  String _txn = '';

  bool get te => widget.te;
  Map<String, Object?> get _ondc => widget.match.ondc ?? const {};
  int get _max => askodoxPosInt(_ondc['max_qty']).clamp(1, 99);

  @override
  void initState() {
    super.initState();
    _loadAddress();
    _quote();
  }

  @override
  void dispose() {
    for (final c in [_name, _phone, _building, _locality, _city, _state, _pin]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadAddress() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(askodoxOndcAddressKey);
    final user = ref.read(authSessionProvider).user;
    if (saved != null) {
      try {
        final a = askodoxPosMap(jsonDecode(saved));
        _name.text = '${a['name'] ?? ''}';
        _phone.text = '${a['phone'] ?? ''}';
        _building.text = '${a['building'] ?? ''}';
        _locality.text = '${a['locality'] ?? ''}';
        _city.text = '${a['city'] ?? ''}';
        _state.text = '${a['state'] ?? ''}';
        _pin.text = '${a['area_code'] ?? ''}';
      } catch (_) {}
    }
    if (_name.text.isEmpty) _name.text = user?.displayName ?? '';
    if (_phone.text.isEmpty) {
      final digits = (user?.id ?? '').replaceAll(RegExp(r'\D'), '');
      if (digits.length >= 10) _phone.text = digits.substring(digits.length - 10);
    }
    if (mounted) setState(() => _editAddress = !_addressReady);
  }

  bool get _addressReady =>
      _name.text.trim().isNotEmpty &&
      _phone.text.replaceAll(RegExp(r'\D'), '').length == 10 &&
      _building.text.trim().isNotEmpty &&
      _locality.text.trim().isNotEmpty &&
      _city.text.trim().isNotEmpty &&
      _state.text.trim().isNotEmpty &&
      _pin.text.replaceAll(RegExp(r'\D'), '').length == 6;

  AskodoxJson get _address => {
        'name': _name.text.trim(),
        'phone': _phone.text.replaceAll(RegExp(r'\D'), ''),
        'building': _building.text.trim(),
        'locality': _locality.text.trim(),
        'city': _city.text.trim(),
        'state': _state.text.trim(),
        'area_code': _pin.text.replaceAll(RegExp(r'\D'), ''),
      };

  String _words(AskodoxPosException e) {
    if (e.kind == 'sign_in') return askodoxWords(te, 'ముందు సైన్ ఇన్ చేయండి.', 'Sign in first.');
    if (e.kind == 'network') return e.message(te);
    return switch (e.code) {
      'gone' => askodoxWords(te, 'ఈ షాప్ లిస్ట్ పాతబడింది. మళ్ళీ వెతకండి.', 'This list is old. Please search again.'),
      'busy' => askodoxWords(te, 'ఇప్పుడు చాలా మంది అడుగుతున్నారు. కాసేపాగి నొక్కండి.', 'Busy right now. Try again in a moment.'),
      'no_answer' => askodoxWords(te, 'షాప్ జవాబు ఇవ్వలేదు. కాసేపాగి మళ్ళీ ప్రయత్నించండి.', 'The shop did not answer. Try again soon.'),
      'seller_said_no' => askodoxWords(te, 'ఈ షాప్ ఇప్పుడు ఇవ్వలేనంది.', 'The shop cannot take this now.'),
      'qty' => askodoxWords(te, 'ఇన్ని ఇవ్వలేరు. తక్కువ పెట్టండి.', 'The shop cannot give that many.'),
      'address' => askodoxWords(te, 'అడ్రస్ పూర్తిగా రాయండి (పిన్ కోడ్ 6 అంకెలు, ఫోన్ 10 అంకెలు).', 'Please fill the full address.'),
      'off' => askodoxWords(te, 'ఇది ఇప్పుడు దొరకడం లేదు.', 'Not available right now.'),
      _ => askodoxWords(te, 'కుదరలేదు. మళ్ళీ ప్రయత్నించండి.', 'That did not work. Please try again.'),
    };
  }

  Future<void> _quote() async {
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final order = await ref.read(askodoxPosRepositoryProvider).ondcQuote({
        'search_id': _ondc['search_id'],
        'bpp_id': _ondc['bpp_id'],
        'provider_id': _ondc['provider_id'],
        'location_id': _ondc['location_id'],
        'lines': [
          {'item_id': _ondc['item_id'], 'qty': _qty}
        ],
      });
      if (!mounted) return;
      setState(() {
        _order = order;
        _changed = '';
        _txn = '';
      });
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _error = _words(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _yes() async {
    if (!_addressReady) {
      setState(() {
        _editAddress = true;
        _error = askodoxWords(te, 'అడ్రస్ పూర్తిగా రాయండి.', 'Please fill the address.');
      });
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(askodoxOndcAddressKey, jsonEncode(_address));
    _txn = _txn.isEmpty ? askodoxNewTxnId() : _txn;
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final placed = await ref.read(askodoxPosRepositoryProvider).ondcConfirm('${_order['id']}', {
        'quote_hash': _order['quote_hash'],
        'client_txn_id': _txn,
        'address': _address,
      });
      if (mounted) setState(() => _placed = placed);
    } on AskodoxPosException catch (e) {
      if (!mounted) return;
      final fresh = askodoxPosMap(e.extra['order']);
      if (e.code == 'changed' && fresh.isNotEmpty) {
        // The shop's price moved: say the new total, ask again (the next yes is a new one).
        setState(() {
          _changed = te
              ? 'షాప్ ధర మారింది: ఇప్పుడు ${askodoxRupees(askodoxPosMap(fresh['quote'])['total_paise'])}. ఈ ధరకు అవును అంటారా?'
              : askodoxFill('The shop changed the price: now {0}. Yes at this price?', [askodoxRupees(askodoxPosMap(fresh['quote'])['total_paise'])]);
          _order = fresh;
          _txn = '';
        });
      } else if (e.code == 'expired') {
        await _quote();
      } else {
        setState(() => _error = _words(e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _setQty(int qty) {
    if (qty < 1 || qty > _max || _busy) return;
    setState(() => _qty = qty);
    _quote();
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      key: const Key('askodoxOndcSheet'),
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + bottom),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          _head(),
          const SizedBox(height: 10),
          if (_placed.isNotEmpty) _done() else ..._ordering(),
        ]),
      ),
    );
  }

  Widget _head() {
    final shop = '${_ondc['provider_name'] ?? widget.match.subtitle ?? ''}';
    final test = _ondc['test'] == true;
    return Row(children: [
      Icon(Icons.storefront_rounded, color: AskodoxLook.accentText),
      const SizedBox(width: 8),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(shop, style: TextStyle(color: AskodoxLook.text, fontWeight: FontWeight.w800, fontSize: 16)),
          Text(
              te ? 'ప్రభుత్వ ONDC నెట్‌వర్క్ షాప్${test ? ' · టెస్ట్ మాత్రమే' : ''}' : askodoxFill('Shop on the government ONDC network{0}', [test ? askodoxWordsFor(' · test only') : '']),
              style: TextStyle(color: AskodoxLook.muted, fontSize: 12)),
        ]),
      ),
    ]);
  }

  List<Widget> _ordering() {
    final quote = askodoxPosMap(_order['quote']);
    final lines = askodoxPosList(quote['lines']);
    return [
      Row(children: [
        Expanded(
            child: Text(widget.match.title,
                style: TextStyle(color: AskodoxLook.text, fontWeight: FontWeight.w700, fontSize: 15))),
        IconButton(
            key: const Key('askodoxOndcLess'),
            tooltip: askodoxWords(te, 'ఒకటి తగ్గించు', 'One less'),
            onPressed: _busy || _qty <= 1 ? null : () => _setQty(_qty - 1),
            icon: const Icon(Icons.remove)),
        Text('$_qty', style: TextStyle(color: AskodoxLook.text, fontWeight: FontWeight.w800, fontSize: 16)),
        IconButton(
            key: const Key('askodoxOndcMore'),
            tooltip: askodoxWords(te, 'ఒకటి పెంచు', 'One more'),
            onPressed: _busy || _qty >= _max ? null : () => _setQty(_qty + 1),
            icon: const Icon(Icons.add)),
      ]),
      if (_busy && _order.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Text(askodoxWords(te, 'షాప్‌ని అసలు ధర అడుగుతున్నాను...', 'Asking the shop for its real price...'),
              style: TextStyle(color: AskodoxLook.muted)),
        ),
      if (lines.isNotEmpty) ...[
        const SizedBox(height: 4),
        for (final l in lines)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(children: [
              Expanded(
                  child: Text(_lineTitle(l), style: TextStyle(color: AskodoxLook.text, fontSize: 13))),
              Text(askodoxRupees(l['paise']), style: TextStyle(color: AskodoxLook.text, fontSize: 13)),
            ]),
          ),
        Divider(color: AskodoxLook.line),
        Row(children: [
          Expanded(
              child: Text(askodoxWords(te, 'మొత్తం', 'Total'),
                  style: TextStyle(color: AskodoxLook.text, fontWeight: FontWeight.w800, fontSize: 16))),
          Text(askodoxRupees(quote['total_paise']),
              key: const Key('askodoxOndcTotal'),
              style: TextStyle(color: AskodoxLook.text, fontWeight: FontWeight.w900, fontSize: 18)),
        ]),
        const SizedBox(height: 8),
        _fact(Icons.payments_outlined,
            askodoxWords(te, 'డబ్బు ఇప్పుడు కాదు, సరుకు వచ్చాక (క్యాష్ / UPI)', 'Pay when it comes (cash / UPI), not now')),
        if ('${quote['delivery_time']}'.isNotEmpty)
          _fact(Icons.local_shipping_outlined, _when('${quote['delivery_time']}')),
        _fact(Icons.info_outline_rounded, _terms()),
        const SizedBox(height: 10),
        _addressBox(),
        const SizedBox(height: 10),
        Text(
            askodoxWords(te, 'అవును అంటే: మీ పేరు, ఫోన్, అడ్రస్ ఈ ఒక్క షాప్‌కి వెళ్తాయి, ఆర్డర్ పడుతుంది.', 'Yes = your name, phone and address go to this one shop and the order is placed.'),
            style: TextStyle(color: AskodoxLook.muted, fontSize: 12)),
        if (_changed.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_changed,
                key: const Key('askodoxOndcChanged'),
                style: TextStyle(color: AskodoxLook.warnStrong, fontWeight: FontWeight.w800)),
          ),
        const SizedBox(height: 10),
        AskodoxYesNoStop(
          keyPrefix: 'askodoxOndc',
          busy: _busy,
          onYes: _yes,
          // సరిచెయ్యి: open the name / phone / address boxes (the count has its own - / + above).
          onEdit: () => setState(() => _editAddress = true),
          onNo: () => Navigator.of(context).maybePop(),
        ),
      ],
      if (_error.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Row(children: [
            Expanded(
                child: Text(_error,
                    key: const Key('askodoxOndcError'), style: TextStyle(color: AskodoxLook.bad))),
            if (_order.isEmpty)
              TextButton.icon(
                  onPressed: _busy ? null : _quote,
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(askodoxWords(te, 'మళ్ళీ', 'Retry'))),
          ]),
        ),
    ];
  }

  String _lineTitle(AskodoxJson l) {
    final qty = askodoxPosInt(l['qty']);
    final type = '${l['type'] ?? ''}';
    final title = switch (type) {
      'delivery' => askodoxWords(te, 'డెలివరీ', 'Delivery'),
      'packing' => askodoxWords(te, 'ప్యాకింగ్', 'Packing'),
      'tax' => askodoxWords(te, 'పన్ను', 'Tax'),
      'discount' => askodoxWords(te, 'తగ్గింపు', 'Discount'),
      _ => '${l['title'] ?? ''}',
    };
    return qty > 1 && type == 'item' ? '$title × $qty' : title;
  }

  String _when(String iso) {
    final m = RegExp(r'^P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?)?').firstMatch(iso);
    final days = int.tryParse(m?.group(1) ?? '') ?? 0;
    final hours = int.tryParse(m?.group(2) ?? '') ?? 0;
    final minutes = int.tryParse(m?.group(3) ?? '') ?? 0;
    final total = days * 1440 + hours * 60 + minutes;
    if (total <= 0) return askodoxWords(te, 'డెలివరీ సమయం షాప్ చెబుతుంది', 'The shop will tell you the delivery time');
    final text = total < 120
        ? (te ? '$total నిమిషాలు' : askodoxFill('{0} minutes', [total]))
        : total < 2880
            ? (te ? '${(total / 60).round()} గంటలు' : askodoxFill('{0} hours', [(total / 60).round()]))
            : (te ? askodoxHowMany((total / 1440).round(), 'రోజు', 'రోజులు') : askodoxFill('{0} days', [(total / 1440).round()]));
    return te ? 'సుమారు $text లో వస్తుంది' : askodoxFill('Arrives in about {0}', [text]);
  }

  String _terms() {
    final returnable = _ondc['returnable'] == true;
    final cancellable = _ondc['cancellable'] == true;
    if (te) {
      return '${cancellable ? 'షాప్ పంపకముందు రద్దు చేయొచ్చు' : 'రద్దు చేయలేరు'} · ${returnable ? 'తిరిగి ఇవ్వొచ్చు' : 'తిరిగి ఇవ్వలేరు'} (షాప్ నియమాలు)';
    }
    return '${cancellable ? 'Can cancel before it is sent' : 'Cannot cancel'} · ${returnable ? 'Can return' : 'No returns'} (shop rules)';
  }

  Widget _fact(IconData icon, String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Icon(icon, size: 18, color: AskodoxLook.accentText),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: TextStyle(color: AskodoxLook.text, fontSize: 13))),
        ]),
      );

  Widget _addressBox() {
    if (!_editAddress && _addressReady) {
      return Row(children: [
        Expanded(
          child: Text(
              '${_name.text}, ${_building.text}, ${_locality.text}, ${_city.text} ${_pin.text}',
              style: TextStyle(color: AskodoxLook.text, fontSize: 13)),
        ),
        TextButton(
            key: const Key('askodoxOndcEditAddress'),
            onPressed: () => setState(() => _editAddress = true),
            child: Text(askodoxWords(te, 'మార్చు', 'Change'))),
      ]);
    }
    Widget field(TextEditingController c, String te1, String en, {TextInputType? type}) => Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: TextField(
            controller: c,
            keyboardType: type,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(isDense: true, labelText: te ? te1 : askodoxInWords(en), border: const OutlineInputBorder()),
          ),
        );
    return Column(key: const Key('askodoxOndcAddress'), children: [
      field(_name, 'పేరు', 'Name'),
      field(_phone, 'ఫోన్ (10 అంకెలు)', 'Phone (10 digits)', type: TextInputType.phone),
      field(_building, 'ఇంటి నంబర్ / భవనం', 'House no. / building'),
      field(_locality, 'వీధి / ఏరియా', 'Street / area'),
      field(_city, 'ఊరు', 'Town / city'),
      field(_state, 'రాష్ట్రం', 'State'),
      field(_pin, 'పిన్ కోడ్ (6 అంకెలు)', 'PIN code (6 digits)', type: TextInputType.number),
    ]);
  }

  Widget _done() {
    final state = '${_placed['state'] ?? ''}';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Icon(Icons.check_circle_outline_rounded, color: AskodoxLook.good),
        const SizedBox(width: 8),
        Expanded(
            child: Text(askodoxOndcStateWords(state, '${_placed['seller_state'] ?? ''}', te),
                key: const Key('askodoxOndcPlaced'),
                style: TextStyle(color: AskodoxLook.text, fontWeight: FontWeight.w800, fontSize: 16))),
      ]),
      const SizedBox(height: 6),
      Text(
          te
              ? '${askodoxRupees(askodoxPosMap(_placed['quote'])['total_paise'])} సరుకు వచ్చినప్పుడు షాప్‌కి కట్టండి.'
              : askodoxFill('Pay {0} to the shop when it comes.', [askodoxRupees(askodoxPosMap(_placed['quote'])['total_paise'])]),
          style: TextStyle(color: AskodoxLook.text)),
      const SizedBox(height: 12),
      FilledButton.icon(
        key: const Key('askodoxOndcSeeOrders'),
        onPressed: () {
          final router = GoRouter.of(context);
          Navigator.of(context).maybePop();
          router.push('/me/ondc-orders');
        },
        icon: const Icon(Icons.receipt_long_outlined),
        label: Text(askodoxWords(te, 'నా ONDC ఆర్డర్లు', 'My ONDC orders')),
      ),
    ]);
  }
}
