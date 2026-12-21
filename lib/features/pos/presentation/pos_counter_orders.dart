import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../config/theme/askodox_look.dart';
import '../../fast_bill/delivery_apps.dart';
import '../../fast_bill/fast_bill_widgets.dart' show AskodoxBillPad;
import '../../../core/net/outbound_clicks.dart';
import '../../growth/data/growth_repository.dart' show AskodoxPlace;
import '../../home/presentation/question_mic.dart' show AskodoxQuestionMic;
import '../../location/application/location_controller.dart' show locationControllerProvider;
import '../../location/presentation/map_pin_picker.dart';
import '../../native_video/video_commerce.dart' show askodoxShareTextProvider;
import '../../trips/presentation/trip_card.dart' show askodoxOpenOutsideApp;
import '../data/pos_repository.dart';
import '../domain/pos_money.dart';
import 'pos_common.dart';
import '../../../core/i18n/app_words.dart';

/// Counter bill as the cashier's counter for EVERY order (owner 2026-11-24): "now" bills at once; a table, parcel or
/// delivery order goes to the kitchen through the front desk (`POST .../desk/orders`, source counter) -- the KOT, the
/// delivery person and the bill (split or together) then run from Live orders like any app order.
const askodoxCounterOrderKinds = <(String, String, String, IconData)>[
  ('now', 'Bill now', 'ఇప్పుడే బిల్', Icons.point_of_sale_rounded),
  ('dine_in', 'Table', 'టేబుల్', Icons.table_restaurant_rounded),
  ('takeaway', 'Parcel', 'పార్సిల్', Icons.takeout_dining_rounded),
  ('delivery', 'Delivery', 'డెలివరీ', Icons.delivery_dining_rounded),
];

/// The desk lines from the counter cart: whole pieces (the desk counts in pieces, max 50 each).
List<AskodoxJson> askodoxCounterDeskLines(List<({String productId, int qtyMilli})> cart) => [
      for (final line in cart)
        if (line.productId.isNotEmpty && line.qtyMilli > 0)
          {'product_id': line.productId, 'qty': (line.qtyMilli / 1000).clamp(0.001, 50).toDouble()},
    ];

/// Side-by-side order-type chips above the total.
class AskodoxCounterKindChips extends StatelessWidget {
  const AskodoxCounterKindChips({super.key, required this.kind, required this.onKind, this.food = true});
  final String kind;
  final ValueChanged<String> onKind;

  /// Tables only for shops that serve food.
  final bool food;

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final shown = [for (final k in askodoxCounterOrderKinds) if (food || k.$1 != 'dine_in') k];
    // All of them side by side: on his phone Delivery was cut off at the edge.
    return Row(children: [
      for (final (i, (id, en, tel, icon)) in shown.indexed) ...[
        if (i > 0) const SizedBox(width: 6),
        Expanded(
          child: Material(
            color: kind == id ? AskodoxLook.raised : AskodoxLook.sheet,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: kind == id ? AskodoxLook.accent : AskodoxLook.line, width: kind == id ? 2.5 : 1.5)),
            child: InkWell(
              key: Key('askodoxCounterKind-$id'),
              borderRadius: BorderRadius.circular(14),
              onTap: () => onKind(id),
              child: Semantics(
                button: true,
                selected: kind == id,
                child: SizedBox(
                  height: 48,
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Icon(icon, size: 18, color: kind == id ? AskodoxLook.text : AskodoxLook.muted),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: FittedBox(
                        child: Text(te ? tel : en,
                            style: TextStyle(fontSize: 14, height: 1.3, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ],
    ]);
  }
}

/// Who / where for a table or a delivery; returns the order's extras (null = cancelled). A parcel asks nothing: its
/// token says whose it is (owner 2026-12-16).
/// [before] = a delivery filled a moment ago that did not go (no net), or the number that was said.
Future<AskodoxJson?> askodoxCounterOrderDetails(BuildContext context, WidgetRef ref, String businessId, String kind,
    {int totalPaise = 0, AskodoxJson? before}) async {
  return showModalBottomSheet<AskodoxJson>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: kind == 'dine_in'
          ? AskodoxCounterTables(businessId: businessId)
          : AskodoxCounterDelivery(businessId: businessId, totalPaise: totalPaise, before: before),
    ),
  );
}

/// "T1", "T2" ... for [count] new tables, leaving out names already there.
List<String> askodoxNewTableNames(int count, Iterable<String> have) {
  final taken = {for (final h in have) h.trim().toLowerCase()};
  return [for (var i = 1; i <= count; i++) if (!taken.contains('t$i')) 'T$i'];
}

/// One tap on the table sends the order. No tables yet: say how many there are, right here (no other page).
class AskodoxCounterTables extends ConsumerStatefulWidget {
  const AskodoxCounterTables({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxCounterTables> createState() => _AskodoxCounterTablesState();
}

class _AskodoxCounterTablesState extends ConsumerState<AskodoxCounterTables> {
  List<AskodoxJson>? _tables;
  bool _making = false;
  bool _adding = false;

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    List<AskodoxJson> tables = const [];
    try {
      tables = await _repo.tables(widget.businessId);
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(askodoxPosTe(context)));
    } catch (_) {}
    if (mounted) setState(() => _tables = tables);
  }

  Future<void> _make(int count) async {
    setState(() => _making = true);
    try {
      for (final name in askodoxNewTableNames(count, [for (final t in _tables ?? const <AskodoxJson>[]) '${t['name'] ?? ''}'])) {
        await _repo.addTable(widget.businessId, name);
      }
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(askodoxPosTe(context)));
    }
    await _load();
    if (mounted) {
      setState(() {
        _making = false;
        _adding = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final tables = _tables;
    final ask = tables != null && (tables.isEmpty || _adding);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
            ask
                ? (askodoxWords(te, 'మీ షాప్‌లో మొత్తం ఎన్ని టేబుల్స్?', 'How many tables are there?'))
                : (askodoxWords(te, 'ఏ టేబుల్? నొక్కితే ఆర్డర్ వెళ్తుంది', 'Which table? A tap sends the order')),
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
        const SizedBox(height: 10),
        if (tables == null || _making)
          const Center(child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator()))
        else if (ask)
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final n in const [2, 3, 4, 5, 6, 8, 10, 12, 15, 20, 25, 30])
              ActionChip(
                key: Key('askodoxCounterTablesMake-$n'),
                label: Text('$n', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                onPressed: () => _make(n),
              ),
          ])
        else ...[
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final t in tables)
              ActionChip(
                key: Key('askodoxCounterTable-${t['id']}'),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                backgroundColor: t['order'] == null ? AskodoxLook.sheet : AskodoxLook.warnBg,
                label: Text(
                    '${t['name'] ?? t['id']}${t['order'] == null ? '' : (askodoxWords(te, ' · ఉన్నారు', ' · in use'))}',
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                onPressed: () => Navigator.pop(context, <String, Object?>{'kind': 'dine_in', 'table_id': '${t['id']}'}),
              ),
          ]),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: const Key('askodoxCounterTablesMore'),
              onPressed: () => setState(() => _adding = true),
              child: Text(askodoxWords(te, 'ఇంకా టేబుల్స్ ఉన్నాయి', 'There are more tables')),
            ),
          ),
        ],
      ]),
    );
  }
}

/// The number and the place in what the cashier SAID ("98480 22338 Gandhi nagar 3rd line", "గాంధీ నగర్ మూడో లైన్").
/// A number said in groups is one number; delivery / phone / address words are not the place.
({String phone, String place}) askodoxHearDeliverySaid(String said) {
  var text = said;
  var phone = '';
  final number = RegExp(r'(?<!\d)(?:\+?91[\s-]?)?([6-9](?:[\s-]?\d){9})(?!\d)').firstMatch(text);
  if (number != null) {
    phone = number.group(1)!.replaceAll(RegExp(r'\D'), '');
    text = text.replaceRange(number.start, number.end, ' ');
  }
  const skip = {
    'delivery', 'deliver', 'phone', 'number', 'no', 'address', 'place', 'to',
    'డెలివరీ', 'డెలివరి', 'ఫోన్', 'నంబర్', 'నెంబర్', 'అడ్రస్', 'చిరునామా', 'చోటు', 'కి',
  };
  final words = [
    for (final w in text.split(RegExp(r'\s+')))
      if (w.trim().isNotEmpty && !skip.contains(w.toLowerCase().replaceAll(RegExp('[,;!?.।:"“”]'), ''))) w,
  ];
  final place = words.join(' ').replaceAll(RegExp(r'^[\s,.;:-]+|[\s,.;:-]+$'), '');
  return (phone: phone, place: place.length > 240 ? place.substring(0, 240) : place);
}

/// A delivery in one sheet (owner 2026-12-16 18:51: "only Cash is fast, delivery is slow"): ONE tap on how it is paid
/// sends it. Owner 2026-12-17 ("the process stopped right there"): the phone number is NOT needed -- the money buttons
/// are there from the start; a number, a known customer or the place SAID on the mic only add to it. The place may be
/// unknown (the customer marks it on the link, or the delivery person calls the shop) and ASKODOX asks the shop's own
/// people by itself; all of it can be changed, none of it has to be.
/// Pops {kind, name, phone, address, lat, lng, rider, rider_label, pay}.
class AskodoxCounterDelivery extends ConsumerStatefulWidget {
  const AskodoxCounterDelivery({super.key, required this.businessId, this.totalPaise = 0, this.before});
  final String businessId;
  final int totalPaise;
  final AskodoxJson? before;

  @override
  ConsumerState<AskodoxCounterDelivery> createState() => _AskodoxCounterDeliveryState();
}

class _AskodoxCounterDeliveryState extends ConsumerState<AskodoxCounterDelivery> {
  final _name = TextEditingController();
  final _address = TextEditingController();
  String _phone = '';
  double? _lat, _lng;
  List<AskodoxJson> _known = const [];
  List<AskodoxJson> _people = const [];
  (double, double)? _shop;

  /// null = ASKODOX asks the shop's own people; '' = nobody now; else a person.
  String? _rider;
  String _riderLabel = '';
  bool _placeOpen = false;
  bool _riderOpen = false;
  int _ask = 0;

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    final b = widget.before;
    if (b != null) {
      _phone = '${b['phone'] ?? ''}';
      _name.text = '${b['name'] ?? ''}';
      _address.text = '${b['address'] ?? ''}';
      _lat = b['lat'] is num ? (b['lat'] as num).toDouble() : null;
      _lng = b['lng'] is num ? (b['lng'] as num).toDouble() : null;
      _rider = b['rider'] as String?;
      _riderLabel = '${b['rider_label'] ?? ''}';
    }
    _armSoon();
    unawaited(_find());
    unawaited(_loadPeople());
  }

  /// The money buttons wake a moment after the sheet opens: the tap that opened it (Delivery) must not send the order.
  bool _armed = false;
  Timer? _arm;

  void _armSoon() {
    if (_armed || (_arm?.isActive ?? false)) return;
    _arm = Timer(const Duration(milliseconds: 450), () {
      if (mounted) setState(() => _armed = true);
    });
  }

  /// What was said on the mic: the number (if any) and the place.
  void _heard(String said) {
    final heard = askodoxHearDeliverySaid(said);
    setState(() {
      if (heard.phone.length == 10) _phone = heard.phone;
      if (heard.place.isNotEmpty) _address.text = heard.place;
    });
    if (heard.phone.length == 10) unawaited(_find());
    if (heard.phone.isEmpty && heard.place.isEmpty && mounted) {
      askodoxPosSnack(context, askodoxPosTe(context) ? 'వినబడలేదు. మళ్ళీ చెప్పండి, లేదా అలాగే పంపండి.' : 'Not heard. Say it again, or just send.');
    }
  }

  @override
  void dispose() {
    _arm?.cancel();
    _name.dispose();
    _address.dispose();
    super.dispose();
  }

  /// Earlier customers whose number starts with what is typed.
  Future<void> _find() async {
    final mine = ++_ask;
    try {
      final out = await _repo.deskReceivers(widget.businessId, phone: _phone);
      if (!mounted || mine != _ask) return;
      final pin = out['shop_pin'];
      setState(() {
        _known = askodoxPosList(out['receivers']);
        if (pin is Map && pin['lat'] is num && pin['lng'] is num) {
          _shop = ((pin['lat'] as num).toDouble(), (pin['lng'] as num).toDouble());
        }
      });
      if (_phone.length == 10 && _known.length == 1 && '${_known.first['phone']}' == _phone && _address.text.isEmpty && _lat == null) _take(_known.first);
    } catch (_) {
      // an older server or no net: the number and address are typed
    }
  }

  Future<void> _loadPeople() async {
    try {
      final people = [for (final p in await _repo.deliveryPeople(widget.businessId)) if (p['role'] == 'delivery') p];
      if (!mounted) return;
      setState(() => _people = people);
    } catch (_) {}
  }

  void _take(AskodoxJson r) => setState(() {
        _phone = '${r['phone'] ?? ''}';
        if ('${r['name'] ?? ''}'.isNotEmpty) _name.text = '${r['name']}';
        _address.text = [r['address'], r['landmark']].map((v) => '${v ?? ''}'.trim()).where((v) => v.isNotEmpty).join(', ');
        _lat = r['lat'] is num ? (r['lat'] as num).toDouble() : null;
        _lng = r['lng'] is num ? (r['lng'] as num).toDouble() : null;
      });

  void _key(String k) {
    final next = k == 'C' ? '' : (k == 'del' ? (_phone.isEmpty ? '' : _phone.substring(0, _phone.length - 1)) : '$_phone$k');
    if (next.length > 10) return;
    setState(() => _phone = next);
    if (next.isEmpty || next.length == 10 || next.length >= 3) unawaited(_find());
  }

  Future<void> _map() async {
    final te = askodoxPosTe(context);
    final here = ref.read(locationControllerProvider);
    // The map opens at the shop (or this phone); only a tap there is the customer's place.
    final view = _shop ?? (here.hasPlace ? (here.centre.latitude, here.centre.longitude) : null);
    final place = await AskodoxMapPinPicker.open(context,
        title: askodoxWords(te, 'ఎక్కడికి డెలివరీ?', 'Deliver where?'),
        center: view,
        initial: _lat == null || _lng == null ? null : AskodoxPlace(latitude: _lat!, longitude: _lng!, label: _address.text));
    if (place == null || !mounted) return;
    setState(() {
      _lat = place.latitude;
      _lng = place.longitude;
      if (_address.text.trim().isEmpty) _address.text = place.label;
    });
  }

  void _pickRider(String? id, String label) => setState(() {
        _rider = id;
        _riderLabel = label;
        _riderOpen = false;
      });

  /// [pay]: '' = the money is taken at the door.
  void _done(String pay) {
    final name = _name.text.trim();
    final address = _address.text.trim();
    Navigator.pop(context, <String, Object?>{
      'kind': 'delivery',
      'name': name,
      'phone': _phone,
      'address': address.length > 240 ? address.substring(0, 240) : address,
      if (_lat != null) 'lat': _lat,
      if (_lng != null) 'lng': _lng,
      if (_rider != null) 'rider': _rider,
      if (_riderLabel.isNotEmpty) 'rider_label': _riderLabel,
      'pay': pay,
    });
  }

  static String _colourWord(String colour, bool te) => switch (colour) {
        'free' => te ? 'ఖాళీ' : 'free',
        'busy' => askodoxWords(te, 'పనిలో', 'on a job'),
        'off' => te ? 'ఆఫ్' : 'off',
        _ => '', // never said: only the name
      };

  Widget _head(String text) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 6),
      child: Text(text, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: AskodoxLook.text)));

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final full = _phone.length == 10;
    final free = _people.where((p) => p['colour'] == 'free').length;
    final own = [for (final p in _people) if (p['colour'] != 'off') '${p['label']}'];
    final who = _rider == ''
        ? (askodoxWords(te, 'తర్వాత చెప్తాను', 'I will say later'))
        : _rider != null
            ? _riderLabel
            : free > 0
                ? (te ? 'ఖాళీగా ఉన్న $free మందిని ASKODOX అడుగుతుంది' : 'ASKODOX asks the $free free people')
                : own.isNotEmpty
                    ? (te ? 'ASKODOX అడుగుతుంది: ${own.take(3).join(', ')}' : 'ASKODOX asks: ${own.take(3).join(', ')}')
                    : (askodoxWords(te, 'మీ వాళ్ళు లేరు. పంపాక Porter / Rapido వస్తాయి', 'Nobody of your own. Porter / Rapido show after sending'));
    final money = askodoxPaise(widget.totalPaise).replaceFirst(RegExp(r'\.00$'), '');
    final address = _address.text.trim();
    final placeLine = address.isNotEmpty
        ? [if (_name.text.trim().isNotEmpty) _name.text.trim(), address].join(' · ')
        : _lat != null
            ? (askodoxWords(te, 'మ్యాప్‌లో పెట్టారు', 'Marked on the map'))
            : full
                ? (askodoxWords(te, 'చోటు తెలియదు: పంపాక లింక్‌లో కస్టమరే పెడతారు', 'Place not known: the customer marks it on the link'))
                : (askodoxWords(te, 'చోటు చెప్పలేదు: కావాలంటే మైక్ నొక్కి చెప్పండి', 'No place said: tap the mic and say it, if you like'));
    Widget choice(String key, String label, bool on, VoidCallback onTap) => ChoiceChip(
          key: Key(key),
          label: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
          selected: on,
          onSelected: (_) => onTap(),
        );
    // Already decided, one line each; "Change" opens it.
    Widget decided(String key, IconData icon, String text, bool open, VoidCallback onTap) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(children: [
            Icon(icon, color: AskodoxLook.accentText),
            const SizedBox(width: 8),
            Expanded(child: Text(text, maxLines: 3, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
            TextButton(key: Key(key), onPressed: onTap, child: Text(open ? (askodoxWords(te, 'మూసేయి', 'Close')) : (askodoxWords(te, 'మార్చు', 'Change')))),
          ]),
        );
    Widget pay(String key, String label, Color color, String way) => FilledButton(
          key: Key(key),
          style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(54),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              backgroundColor: color,
              foregroundColor: AskodoxLook.inkOn(color)),
          onPressed: _armed ? () => _done(way) : null,
          child: FittedBox(child: Text(label, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900))),
        );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(
                    child: Text(askodoxWords(te, 'ఎవరికి డెలివరీ?', 'Deliver to whom?'), style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900))),
                // కాదు = not a delivery, nothing kept (owner 2026-12-20: no ఆపు; the key stays)
                TextButton(
                  key: const Key('askodoxCounterDeliveryStop'),
                  onPressed: () => Navigator.pop(context),
                  child: Text(askodoxWords(te, 'కాదు', 'No'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                ),
              ]),
              // Say it: "98480 22338, Gandhi nagar 3rd line" fills the number and the place (owner 2026-12-17).
              Material(
                color: AskodoxLook.sheet,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: AskodoxLook.line, width: 1.5)),
                child: Row(children: [
                  AskodoxQuestionMic(key: const Key('askodoxCounterSayPlace'), lang: te ? 'te' : 'en', followCentre: false, always: true, onText: _heard),
                  Expanded(
                    child: Text(askodoxWords(te, 'చోటు / ఫోన్ నోటితో చెప్పండి (కావాలంటే)', 'Say the place / phone (if you like)'),
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                  ),
                ]),
              ),
              const SizedBox(height: 8),
              if (!full) ...[
                Text(_phone.isEmpty ? (askodoxWords(te, 'ఫోన్ నంబర్ (కావాలంటే) నొక్కండి', 'Phone number (if you like)')) : _phone,
                    key: const Key('askodoxCounterPhone'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: _phone.isEmpty ? 18 : 28,
                        fontWeight: FontWeight.w900,
                        color: _phone.isEmpty ? AskodoxLook.muted : AskodoxLook.text)),
                const SizedBox(height: 6),
                AskodoxBillPad(onKey: _key, keyHeight: 44),
                if (_known.isNotEmpty) ...[
                  _head(askodoxWords(te, 'ముందు తీసుకున్నవాళ్ళు', 'Earlier customers')),
                  for (final r in _known.take(6))
                    ListTile(
                      key: Key('askodoxCounterKnown-${r['phone']}'),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      leading: Icon(Icons.person_outline, color: AskodoxLook.accentText),
                      title: Text('${r['name']}'.isEmpty ? '${r['phone']}' : '${r['name']} · ${r['phone']}',
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                      subtitle: Text([
                        if ('${r['address'] ?? ''}'.isNotEmpty) '${r['address']}',
                        if (r['km'] is num) '${r['km']} km',
                      ].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis),
                      onTap: () => _take(r),
                    ),
                ],
              ] else ...[
                Row(children: [
                  Icon(Icons.person_outline, color: AskodoxLook.accentText),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(_phone, key: const Key('askodoxCounterPhone'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
                  ),
                  TextButton(
                    key: const Key('askodoxCounterPhoneChange'),
                    onPressed: () {
                      setState(() {
                        _phone = '';
                        _name.clear();
                        _address.clear();
                        _lat = null;
                        _lng = null;
                      });
                      unawaited(_find());
                    },
                    child: Text(askodoxWords(te, 'మార్చు', 'Change')),
                  ),
                ]),
              ],
              decided('askodoxCounterPlace', Icons.place_outlined, placeLine, _placeOpen, () => setState(() => _placeOpen = !_placeOpen)),
              if (_placeOpen) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('askodoxCounterMap'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                onPressed: _map,
                icon: Icon(_lat == null ? Icons.map_outlined : Icons.check_circle, color: _lat == null ? null : AskodoxLook.good),
                label: Text(
                    _lat == null ? (askodoxWords(te, 'మ్యాప్‌లో చూపించండి', 'Show it on the map')) : (askodoxWords(te, 'మ్యాప్‌లో పెట్టారు · మార్చు', 'Set on the map · change')),
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(height: 8),
              TextField(
                  key: const Key('askodoxCounterAddress'),
                  controller: _address,
                  minLines: 1,
                  maxLines: 3,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                      isDense: true,
                      labelText: _lat == null ? (askodoxWords(te, 'లేదా చిరునామా రాయండి', 'Or write the address')) : (askodoxWords(te, 'ఇంటి నంబర్, గుర్తు', 'House number, landmark')),
                      border: const OutlineInputBorder())),
              const SizedBox(height: 10),
              TextField(
                  key: const Key('askodoxCounterName'),
                  controller: _name,
                  maxLength: 40,
                  decoration: InputDecoration(
                      isDense: true, counterText: '', labelText: askodoxWords(te, 'పేరు (కావాలంటే)', 'Name (optional)'), border: const OutlineInputBorder())),
              ],
              decided('askodoxCounterRider', Icons.delivery_dining_rounded, who, _riderOpen, () => setState(() => _riderOpen = !_riderOpen)),
              if (_riderOpen) Wrap(spacing: 8, runSpacing: 6, children: [
                if (_people.isNotEmpty)
                  choice('askodoxCounterRider-auto', askodoxWords(te, 'ASKODOX అడుగుతుంది', 'ASKODOX asks'), _rider == null, () => _pickRider(null, '')),
                for (final p in _people)
                  choice(
                      'askodoxCounterRider-${p['id']}',
                      [p['label'], _colourWord('${p['colour']}', te)].where((w) => '$w'.isNotEmpty).join(' · '),
                      _rider == '${p['id']}',
                      () => _pickRider('${p['id']}', '${p['label']}')),
                choice('askodoxCounterRider-later', askodoxWords(te, 'తర్వాత చెప్తాను', 'I will say later'), _rider == '', () => _pickRider('', '')),
              ]),
              if (_riderOpen && _people.isEmpty)
                Text(askodoxWords(te, 'మీ డెలివరీ వాళ్ళని స్టాఫ్ పేజీలో చేర్చితే ఇక్కడ కనబడతారు.', 'Add your delivery people on the Staff page and they show here.'),
                    style: TextStyle(fontSize: 14, color: AskodoxLook.muted)),
            ]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(askodoxWords(te, 'డబ్బు ఎలా? నొక్కగానే ఆర్డర్ వెళ్తుంది', 'How is it paid? One tap sends the order'),
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            pay('askodoxCounterSend', te ? 'అక్కడ తీసుకోవాలి $money' : 'Collect there $money', AskodoxLook.accent, ''),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(child: pay('askodoxCounterPaid-cash', askodoxWords(te, 'ముందే క్యాష్', 'Paid cash'), AskodoxLook.good, 'cash')),
              const SizedBox(width: 8),
              Expanded(child: pay('askodoxCounterPaid-upi', askodoxWords(te, 'ముందే UPI', 'Paid UPI'), AskodoxLook.accentText, 'upi')),
            ]),
          ]),
        ),
      ]),
    );
  }
}

/// Opens WhatsApp on this customer's chat with the text ready (the person taps Send); false = WhatsApp did not open.
final askodoxCounterWhatsAppProvider = Provider<Future<bool> Function(String phone, String text)>((ref) => (phone, text) =>
    askodoxOpenOutside(null, Uri.parse('https://wa.me/91$phone?text=${Uri.encodeComponent(text)}'), source: AskodoxOutSource.other));

/// The tracking link to the customer: their WhatsApp chat when the number is known, else the phone's share list.
Future<void> askodoxShareDelivery(WidgetRef ref, String businessId,
    {required String text, required String phone, required String jobId, String label = ''}) async {
  final digits = phone.replaceAll(RegExp(r'\D'), '');
  final repo = ref.read(askodoxPosRepositoryProvider);
  final share = ref.read(askodoxShareTextProvider);
  var opened = false;
  if (digits.length >= 10) {
    try {
      opened = await ref.read(askodoxCounterWhatsAppProvider)(digits.substring(digits.length - 10), text);
    } catch (_) {}
  }
  if (!opened) await share(text, subject: 'ASKODOX $label');
  try {
    await repo.deliveryShared(businessId, jobId);
  } catch (_) {}
}

/// Porter / Rapido opened with the place and phone copied; the person books it there (no way for us to book it).
Future<void> askodoxDeliveryOutside(BuildContext context, WidgetRef ref, String id, String package, List<Object?> where) async {
  final text = where.map((v) => '${v ?? ''}'.trim()).where((v) => v.isNotEmpty).join(', ');
  if (text.isNotEmpty) {
    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    askodoxPosSnack(context, askodoxPosTe(context) ? 'కాపీ అయింది: $text. ఆ యాప్‌లో పేస్ట్ చేయండి.' : 'Copied: $text. Paste it in that app.');
  }
  await askodoxOpenOutsideApp(
      ref, {'id': id, 'package': package, 'store': 'https://play.google.com/store/apps/details?id=$package'},
      kind: 'parcel');
}

/// Minutes a shop says most.
const askodoxReadyMinutes = [5, 10, 15, 20, 30];

/// After a delivery order is placed: who is asked, when it is ready, the customer's link and the outside apps, one tap
/// each. [result] = the server's answer ({order, job, riders, place_known, problems}). Nothing goes to the customer or to
/// an outside app by itself.
class AskodoxCounterDeliverySent extends ConsumerStatefulWidget {
  const AskodoxCounterDeliverySent({super.key, required this.businessId, required this.result, this.fromOrders = false, this.ready = 0});
  final String businessId;
  final AskodoxJson result;

  /// The minutes already said for this order (0 = not yet).
  final int ready;

  /// Opened from Live orders: no way there again.
  final bool fromOrders;

  @override
  ConsumerState<AskodoxCounterDeliverySent> createState() => _AskodoxCounterDeliverySentState();
}

class _AskodoxCounterDeliverySentState extends ConsumerState<AskodoxCounterDeliverySent> {
  late int _ready = widget.ready;
  bool _busy = false;
  bool _sent = false;

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);
  AskodoxJson get _order => askodoxPosMap(widget.result['order']);
  AskodoxJson get _job => askodoxPosMap(widget.result['job']);

  Future<void> _readyIn(int minutes) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _repo.deskNotReady(widget.businessId, '${_order['id']}', minutes: minutes);
      if (mounted) setState(() => _ready = minutes);
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(askodoxPosTe(context)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _share() async {
    await askodoxShareDelivery(ref, widget.businessId,
        text: '${_job['share_text']}', phone: '${_order['customer_phone'] ?? ''}', jobId: '${_job['id']}', label: '${_job['label'] ?? ''}');
    if (mounted) setState(() => _sent = true);
  }

  Future<void> _outside(String id, String package) =>
      askodoxDeliveryOutside(context, ref, id, package, [_order['address'], _order['customer_phone']]);

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final riders = '${widget.result['riders'] ?? ''}';
    final place = widget.result['place_known'] == true;
    // A counter delivery may go with no number (owner 2026-12-17): then the link goes by the phone's share list.
    final hasPhone = '${_order['customer_phone'] ?? ''}'.replaceAll(RegExp(r'\D'), '').length >= 10;
    final going = '${_order['assignee'] ?? ''}';
    final asked = [for (final a in askodoxPosList(_job['asks'])) '${a['label'] ?? ''}'].where((l) => l.isNotEmpty).take(3).join(', ');
    final nobody = riders == 'none';
    final line = going.isNotEmpty
        ? (te ? '$going కి చెప్పాను.' : 'Told $going.')
        : nobody
            ? (askodoxWords(te, 'మీ డెలివరీ వాళ్ళు ఇప్పుడు లేరు. బయట యాప్‌కి ఇవ్వనా?', 'None of your delivery people now. Give it to an outside app?'))
            : (te ? 'మీ డెలివరీ వాళ్ళని అడిగాను${asked.isEmpty ? '' : ': $asked'}.' : 'Asked your delivery people${asked.isEmpty ? '' : ': $asked'}.');
    final km = _job['km'];
    final apps = ref.watch(askodoxDeliveryAppsProvider);
    final unbilled = askodoxPosList(widget.result['problems']).any((p) => p['step'] == 'bill' || p['step'] == 'accept');
    final outside = Row(children: [
      for (final (i, (id, name, package)) in [
        for (final a in apps.none ? askodoxDeliveryAppsKnown.take(1) : apps.open.take(3)) (a.id, a.name, a.package),
      ].indexed) ...[
        if (i > 0) const SizedBox(width: 8),
        Expanded(
          child: OutlinedButton(
            key: Key('askodoxCounterOutside-$id'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 50)),
            onPressed: () => _outside(id, package),
            child: Text(name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          ),
        ),
      ],
    ]);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(Icons.check_circle, color: AskodoxLook.good, size: 30),
            const SizedBox(width: 8),
            Expanded(
                child: Text(widget.fromOrders ? (askodoxWords(te, 'డెలివరీ', 'Delivery')) : (askodoxWords(te, 'ఆర్డర్ వెళ్ళింది', 'The order is sent')),
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900))),
          ]),
          const SizedBox(height: 6),
          Text(line, key: const Key('askodoxCounterDeliveryLine'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          if (km is num) Text(te ? 'దూరం $km km · ${_job['minutes'] ?? '-'} నిమిషాలు' : '$km km · ${_job['minutes'] ?? '-'} min'),
          if (unbilled)
            Text(askodoxWords(te, 'బిల్లు అవ్వలేదు. వచ్చిన ఆర్డర్లలో క్యాష్ / UPI నొక్కండి.', 'Not billed. Tap Cash / UPI in Live orders.'),
                style: TextStyle(color: AskodoxLook.warnText, fontWeight: FontWeight.w800)),
          if (nobody) ...[const SizedBox(height: 8), outside],
          if ('${_job['share_text'] ?? ''}'.isNotEmpty) ...[
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const Key('askodoxCounterTrackShare'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
              onPressed: _share,
              icon: Icon(_sent ? Icons.check_circle : Icons.share_outlined),
              label: FittedBox(
                child: Text(
                    !hasPhone
                        ? (askodoxWords(te, 'కస్టమర్‌కి లింక్ పంపు', 'Send the customer the link'))
                        : place
                        ? (askodoxWords(te, 'కస్టమర్‌కి WhatsApp: ఎక్కడ ఉందో లింక్', 'WhatsApp the customer the tracking link'))
                        : (askodoxWords(te, 'కస్టమర్‌కి WhatsApp: మీ చోటు పెట్టండి', 'WhatsApp the customer: mark your place')),
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
              ),
            ),
          ],
          const SizedBox(height: 14),
          Text(
              _ready > 0
                  ? (te ? '$_ready నిమిషాల్లో రెడీ అని పెట్టాను ✓' : 'Set: ready in $_ready minutes ✓')
                  : (askodoxWords(te, 'ఎన్ని నిమిషాల్లో రెడీ?', 'Ready in how many minutes?')),
              key: const Key('askodoxCounterReadyLine'),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
          const SizedBox(height: 6),
          AskodoxReadyChips(prefix: 'askodoxCounterReady', chosen: _ready, onTap: _busy ? null : _readyIn),
          if (!nobody) ...[
            const SizedBox(height: 12),
            Text(askodoxWords(te, 'మీ వాళ్ళు రాకపోతే బయట యాప్:', 'If none of them can come, an outside app:'), style: const TextStyle(fontSize: 14)),
            const SizedBox(height: 4),
            outside,
          ],
          const SizedBox(height: 12),
          Row(children: [
            if (!widget.fromOrders) ...[
              Expanded(
                child: OutlinedButton(
                  key: const Key('askodoxCounterLiveOrders'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 50)),
                  onPressed: () {
                    Navigator.pop(context);
                    context.push('/desk/${widget.businessId}');
                  },
                  child: FittedBox(child: Text(askodoxWords(te, 'వచ్చిన ఆర్డర్లు', 'Live orders'))),
                ),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: OutlinedButton(
                key: const Key('askodoxCounterNext'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 50)),
                onPressed: () => Navigator.pop(context),
                child: FittedBox(
                    child: Text(widget.fromOrders ? (askodoxWords(te, 'అయింది', 'Done')) : (askodoxWords(te, 'తర్వాతి బిల్లు', 'Next bill')),
                        style: const TextStyle(fontWeight: FontWeight.w900))),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}

/// "5 10 15 20 30": one tap says when it is ready.
class AskodoxReadyChips extends StatelessWidget {
  const AskodoxReadyChips({super.key, required this.prefix, required this.onTap, this.chosen = 0});
  final String prefix;
  final int chosen;
  final ValueChanged<int>? onTap;

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    return Row(children: [
      for (final (i, m) in askodoxReadyMinutes.indexed) ...[
        if (i > 0) const SizedBox(width: 6),
        Expanded(
          child: OutlinedButton(
            key: Key('$prefix-$m'),
            style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 50),
                padding: const EdgeInsets.symmetric(horizontal: 2),
                backgroundColor: chosen == m ? AskodoxLook.raised : AskodoxLook.sheet,
                side: BorderSide(color: chosen == m ? AskodoxLook.accent : AskodoxLook.line, width: chosen == m ? 2.5 : 1.5)),
            onPressed: onTap == null ? null : () => onTap!(m),
            child: FittedBox(child: Text(te ? '$m ని.' : '$m min', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900))),
          ),
        ),
      ],
    ]);
  }
}
