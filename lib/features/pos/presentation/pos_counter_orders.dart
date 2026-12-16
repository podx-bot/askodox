import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../config/theme/askodox_look.dart';
import '../../fast_bill/fast_bill_widgets.dart' show AskodoxBillPad;
import '../../growth/data/growth_repository.dart' show AskodoxPlace;
import '../../location/presentation/map_pin_picker.dart';
import '../../native_video/video_commerce.dart' show askodoxShareTextProvider;
import '../../trips/presentation/trip_card.dart' show askodoxOpenOutsideApp;
import '../data/pos_repository.dart';
import '../domain/pos_money.dart';
import 'pos_common.dart';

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
                            style: const TextStyle(fontSize: 14, height: 1.3, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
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

/// Who / where for a table or a delivery; returns the desk payload extras (null = cancelled). A parcel asks nothing:
/// its token says whose it is (owner 2026-12-16).
Future<AskodoxJson?> askodoxCounterOrderDetails(BuildContext context, WidgetRef ref, String businessId, String kind,
    {int totalPaise = 0}) async {
  if (kind == 'takeaway') return {'kind': kind};
  return showModalBottomSheet<AskodoxJson>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: kind == 'dine_in'
          ? AskodoxCounterTables(businessId: businessId)
          : AskodoxCounterDelivery(businessId: businessId, totalPaise: totalPaise),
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
                ? (te ? 'మీ షాప్‌లో మొత్తం ఎన్ని టేబుల్స్?' : 'How many tables are there?')
                : (te ? 'ఏ టేబుల్? నొక్కితే ఆర్డర్ వెళ్తుంది' : 'Which table? A tap sends the order'),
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
                    '${t['name'] ?? t['id']}${t['order'] == null ? '' : (te ? ' · ఉన్నారు' : ' · in use')}',
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                onPressed: () => Navigator.pop(context, <String, Object?>{'kind': 'dine_in', 'table_id': '${t['id']}'}),
              ),
          ]),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: const Key('askodoxCounterTablesMore'),
              onPressed: () => setState(() => _adding = true),
              child: Text(te ? 'ఇంకా టేబుల్స్ ఉన్నాయి' : 'There are more tables'),
            ),
          ),
        ],
      ]),
    );
  }
}

/// Who takes a counter delivery: '' = later, 'auto' = ASKODOX asks the nearest free person one by one, else a person id.
const askodoxCounterRiderAuto = 'auto';

/// A delivery in one sheet (owner 2026-12-16: "choosing Delivery must let me pick the partner, use the map"): the number
/// finds an earlier customer, the map pin is the address, one tap says who takes it and whether the money is paid.
/// Pops {kind, name, phone, address, landmark, lat, lng, rider, rider_label, paid, to}.
class AskodoxCounterDelivery extends ConsumerStatefulWidget {
  const AskodoxCounterDelivery({super.key, required this.businessId, this.totalPaise = 0});
  final String businessId;
  final int totalPaise;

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
  String _rider = '';
  String _riderLabel = '';
  bool _riderPicked = false;
  bool _paid = false;
  int _ask = 0;

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_find());
    unawaited(_loadPeople());
  }

  @override
  void dispose() {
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
      if (_phone.length == 10 && _known.length == 1 && _address.text.isEmpty && _lat == null) _take(_known.first);
    } catch (_) {
      // an older server or no net: the number and address are typed
    }
  }

  Future<void> _loadPeople() async {
    try {
      final people = [for (final p in await _repo.deliveryPeople(widget.businessId)) if (p['role'] == 'delivery') p];
      if (!mounted) return;
      setState(() {
        _people = people;
        // Somebody is free: ASKODOX asks them unless the person says otherwise.
        if (!_riderPicked && people.any((p) => p['colour'] == 'free')) _rider = askodoxCounterRiderAuto;
      });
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
    final start = _lat != null && _lng != null ? (_lat!, _lng!) : _shop;
    final place = await AskodoxMapPinPicker.open(context,
        title: te ? 'ఎక్కడికి డెలివరీ?' : 'Deliver where?',
        initial: start == null ? null : AskodoxPlace(latitude: start.$1, longitude: start.$2, label: _address.text));
    if (place == null || !mounted) return;
    setState(() {
      _lat = place.latitude;
      _lng = place.longitude;
      if (_address.text.trim().isEmpty) _address.text = place.label;
    });
  }

  bool get _placeOk => _lat != null || _address.text.trim().length >= 6;

  void _pickRider(String id, String label) => setState(() {
        _rider = id;
        _riderLabel = label;
        _riderPicked = true;
      });

  void _done() {
    final name = _name.text.trim();
    final address = _address.text.trim();
    Navigator.pop(context, <String, Object?>{
      'kind': 'delivery',
      'name': name,
      'phone': _phone,
      'address': address.length > 240 ? address.substring(0, 240) : address,
      if (_lat != null) 'lat': _lat,
      if (_lng != null) 'lng': _lng,
      'rider': _rider,
      'rider_label': _riderLabel,
      'paid': _paid,
    });
  }

  static String _colourWord(String colour, bool te) => switch (colour) {
        'free' => te ? 'ఖాళీ' : 'free',
        'busy' => te ? 'పనిలో' : 'on a job',
        'off' => te ? 'ఆఫ్' : 'off',
        _ => '', // never said: only the name
      };

  Widget _head(String text) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 6),
      child: Text(text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: AskodoxLook.text)));

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final full = _phone.length == 10;
    final free = _people.where((p) => p['colour'] == 'free').length;
    final money = askodoxPaise(widget.totalPaise).replaceFirst(RegExp(r'\.00$'), '');
    Widget choice(String key, String label, bool on, VoidCallback onTap) => ChoiceChip(
          key: Key(key),
          label: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
          selected: on,
          onSelected: (_) => onTap(),
        );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(te ? 'ఎవరికి డెలివరీ?' : 'Deliver to whom?', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
              const SizedBox(height: 8),
              if (!full) ...[
                Text(_phone.isEmpty ? (te ? 'ఫోన్ నంబర్ నొక్కండి' : 'Tap the phone number') : _phone,
                    key: const Key('askodoxCounterPhone'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: _phone.isEmpty ? 18 : 28,
                        fontWeight: FontWeight.w900,
                        color: _phone.isEmpty ? AskodoxLook.muted : AskodoxLook.text)),
                const SizedBox(height: 6),
                AskodoxBillPad(onKey: _key, keyHeight: 44),
                if (_known.isNotEmpty) ...[
                  _head(te ? 'ముందు తీసుకున్నవాళ్ళు' : 'Earlier customers'),
                  for (final r in _known.take(6))
                    ListTile(
                      key: Key('askodoxCounterKnown-${r['phone']}'),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      leading: const Icon(Icons.person_outline, color: AskodoxLook.accentText),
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
                  const Icon(Icons.person_outline, color: AskodoxLook.accentText),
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
                    child: Text(te ? 'మార్చు' : 'Change'),
                  ),
                ]),
                const SizedBox(height: 10),
                TextField(
                    key: const Key('askodoxCounterName'),
                    controller: _name,
                    maxLength: 40,
                    decoration: InputDecoration(
                        isDense: true, counterText: '', labelText: te ? 'పేరు (కావాలంటే)' : 'Name (optional)', border: const OutlineInputBorder())),
                _head(te ? 'ఎక్కడికి?' : 'Where to?'),
                OutlinedButton.icon(
                  key: const Key('askodoxCounterMap'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                  onPressed: _map,
                  icon: Icon(_lat == null ? Icons.map_outlined : Icons.check_circle, color: _lat == null ? null : AskodoxLook.good),
                  label: Text(
                      _lat == null ? (te ? 'మ్యాప్‌లో చూపించండి' : 'Show it on the map') : (te ? 'మ్యాప్‌లో పెట్టారు · మార్చు' : 'Set on the map · change'),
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
                        labelText: _lat == null ? (te ? 'లేదా చిరునామా రాయండి' : 'Or write the address') : (te ? 'ఇంటి నంబర్, గుర్తు' : 'House number, landmark'),
                        border: const OutlineInputBorder())),
                _head(te ? 'ఎవరు తీసుకెళ్తారు?' : 'Who takes it?'),
                Wrap(spacing: 8, runSpacing: 6, children: [
                  if (free > 0)
                    choice('askodoxCounterRider-auto', te ? 'ఖాళీగా ఉన్నవాళ్ళని ASKODOX అడుగుతుంది ($free)' : 'ASKODOX asks who is free ($free)',
                        _rider == askodoxCounterRiderAuto, () => _pickRider(askodoxCounterRiderAuto, '')),
                  for (final p in _people)
                    choice(
                        'askodoxCounterRider-${p['id']}',
                        [p['label'], _colourWord('${p['colour']}', te)].where((w) => '$w'.isNotEmpty).join(' · '),
                        _rider == '${p['id']}',
                        () => _pickRider('${p['id']}', '${p['label']}')),
                  choice('askodoxCounterRider-later', te ? 'తర్వాత చెప్తాను' : 'I will say later', _rider.isEmpty, () => _pickRider('', '')),
                ]),
                if (_people.isEmpty)
                  Text(
                      te
                          ? 'మీ డెలివరీ వాళ్ళని స్టాఫ్ పేజీలో చేర్చితే ఇక్కడ కనబడతారు. ఆర్డర్ పెట్టాక Porter / Rapido కూడా తెరవొచ్చు.'
                          : 'Add your delivery people on the Staff page and they show here. After the order you can also open Porter / Rapido.',
                      style: const TextStyle(fontSize: 13, color: AskodoxLook.muted)),
                _head(te ? 'డబ్బు' : 'Money'),
                Wrap(spacing: 8, children: [
                  choice('askodoxCounterPaid-no', te ? 'అక్కడ తీసుకోవాలి $money' : 'Collect there $money', !_paid, () => setState(() => _paid = false)),
                  choice('askodoxCounterPaid-yes', te ? 'ముందే కట్టారు' : 'Already paid', _paid, () => setState(() => _paid = true)),
                ]),
              ],
            ]),
          ),
        ),
        if (full)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
            child: FilledButton(
              key: const Key('askodoxCounterSend'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
              onPressed: _placeOk ? _done : null,
              child: Text(
                  _placeOk ? (te ? 'ఆర్డర్ పంపు' : 'Send the order') : (te ? 'ముందు చోటు చూపించండి' : 'First show the place'),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
            ),
          ),
      ]),
    );
  }
}

/// After a delivery order is placed: the rider is asked, then the tracking link and the outside apps are one tap away.
/// Nothing goes to the customer or to an outside app by itself.
class AskodoxCounterDeliverySent extends ConsumerStatefulWidget {
  const AskodoxCounterDeliverySent({super.key, required this.businessId, required this.order, required this.details, required this.totalPaise});
  final String businessId;
  final AskodoxJson order;
  final AskodoxJson details;
  final int totalPaise;

  @override
  ConsumerState<AskodoxCounterDeliverySent> createState() => _AskodoxCounterDeliverySentState();
}

class _AskodoxCounterDeliverySentState extends ConsumerState<AskodoxCounterDeliverySent> {
  AskodoxJson? _job;
  String _problem = '';
  bool _busy = false;

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    if ('${widget.details['rider'] ?? ''}'.isNotEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => _askRider());
  }

  Future<void> _askRider() async {
    if (!mounted) return;
    final te = askodoxPosTe(context);
    final d = widget.details;
    final rider = '${d['rider']}';
    setState(() => _busy = true);
    try {
      final id = '${widget.order['id']}';
      if (rider != askodoxCounterRiderAuto) {
        // The chosen person is on the order at once, also when they never opened the app (then by name only).
        try {
          await _repo.deskAssign(widget.businessId, id, '${d['rider_label']}', userId: rider);
        } on AskodoxPosException {
          await _repo.deskAssign(widget.businessId, id, '${d['rider_label']}');
        }
      }
      final to = ['${d['address'] ?? ''}', '${d['name'] ?? ''}'].firstWhere((v) => v.trim().isNotEmpty, orElse: () => '${d['phone']}');
      final job = await _repo.deliveryCreate(widget.businessId, {
        'to': to.length > 80 ? to.substring(0, 80) : to,
        'item': te ? 'ఆర్డర్' : 'Order',
        'collect_paise': d['paid'] == true ? 0 : widget.totalPaise,
        'ask': rider == askodoxCounterRiderAuto ? 'auto' : [rider],
        'auto_first': true,
        'desk_order_id': id,
      });
      if (mounted) setState(() => _job = job);
    } on AskodoxPosException catch (e) {
      if (mounted) {
        setState(() => _problem = e.code == 'nobody'
            ? (te ? 'ఇప్పుడు ఎవరూ ఖాళీగా లేరు. లైవ్ ఆర్డర్స్‌లో ఎవరినైనా ఎంచుకోండి.' : 'Nobody is free now. Choose a person in Live orders.')
            : e.message(te));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _share() async {
    final job = _job!;
    await ref.read(askodoxShareTextProvider)('${job['share_text']}', subject: 'ASKODOX ${job['label'] ?? ''}');
    try {
      await _repo.deliveryShared(widget.businessId, '${job['id']}');
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final job = _job;
    final rider = '${widget.details['rider'] ?? ''}';
    final km = job?['km'];
    final line = _problem.isNotEmpty
        ? _problem
        : rider.isEmpty
            ? (te ? 'ఎవరు తీసుకెళ్తారో లైవ్ ఆర్డర్స్‌లో ఎంచుకోండి.' : 'Choose who takes it in Live orders.')
            : _busy || job == null
                ? (te ? 'డెలివరీ వ్యక్తిని అడుగుతున్నాను…' : 'Asking the delivery person…')
                : rider == askodoxCounterRiderAuto
                    ? (te ? 'ఖాళీగా ఉన్నవాళ్ళని ఒక్కొక్కరిగా అడుగుతున్నాను.' : 'Asking the free people one by one.')
                    : (te ? '${widget.details['rider_label']} కి చెప్పాను.' : 'Told ${widget.details['rider_label']}.');
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Icon(Icons.check_circle, color: AskodoxLook.good, size: 30),
            const SizedBox(width: 8),
            Expanded(
                child: Text(te ? 'ఆర్డర్ వెళ్ళింది' : 'The order is sent',
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900))),
          ]),
          const SizedBox(height: 6),
          Text(line, key: const Key('askodoxCounterDeliveryLine'), style: const TextStyle(fontSize: 16)),
          if (km is num) Text(te ? 'దూరం $km km · ${job?['minutes'] ?? '-'} నిమిషాలు' : '$km km · ${job?['minutes'] ?? '-'} min'),
          const SizedBox(height: 12),
          if ('${job?['share_text'] ?? ''}'.isNotEmpty)
            FilledButton.icon(
              key: const Key('askodoxCounterTrackShare'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
              onPressed: _share,
              icon: const Icon(Icons.share_outlined),
              label: Text(te ? 'కస్టమర్‌కి ట్రాకింగ్ లింక్ పంపు' : 'Send the customer the tracking link'),
            ),
          if (rider.isEmpty || _problem.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(te ? 'మీ వాళ్ళు లేకపోతే బయట యాప్‌లో బుక్ చేయండి:' : 'Nobody of your own? Book in an outside app:'),
            Wrap(spacing: 8, children: [
              for (final (id, name, package) in const [
                ('porter', 'Porter', 'com.theporter.android.customerapp'),
                ('rapido', 'Rapido', 'com.rapido.passenger'),
              ])
                OutlinedButton(
                  key: Key('askodoxCounterOutside-$id'),
                  onPressed: () => askodoxOpenOutsideApp(
                      ref,
                      {'id': id, 'package': package, 'store': 'https://play.google.com/store/apps/details?id=$package'},
                      kind: 'parcel'),
                  child: Text(name),
                ),
            ]),
          ],
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                key: const Key('askodoxCounterLiveOrders'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                onPressed: () {
                  final router = GoRouter.of(context);
                  Navigator.pop(context);
                  router.push('/desk/${widget.businessId}');
                },
                child: Text(te ? 'లైవ్ ఆర్డర్స్' : 'Live orders'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton(
                key: const Key('askodoxCounterNext'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                onPressed: () => Navigator.pop(context),
                child: Text(te ? 'తర్వాతి బిల్లు' : 'Next bill'),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}
