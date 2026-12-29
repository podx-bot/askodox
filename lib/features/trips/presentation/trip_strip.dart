import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:podx/shared/maps/askodox_map.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../core/net/while_in_front.dart';
import '../../../services/media_picker.dart';
import '../../location/application/location_controller.dart';
import '../../pos/data/pos_repository.dart';
import '../domain/trip_logic.dart';
import '../../change_money/change_money.dart';
import 'ride_safety.dart';
import 'trip_card.dart';
import '../../../core/i18n/app_words.dart';
import '../../steps/presentation/marketplace_widgets.dart';

/// Top of Home (owner 2026-12-01, chat-only): the "3 min" pill of MY live trip (tap = the live card), the offers
/// waiting for MY answer as a driver / delivery person (20 s, both engines) and the trip I am driving (steps, OTP,
/// photo, directions). The phone sends its location ONLY while the server says the trip is on (share_location), every
/// 12 s, and stops by itself at the end. Nothing shows when there is nothing.
class AskodoxTripStrip extends ConsumerStatefulWidget {
  const AskodoxTripStrip({super.key, required this.te});

  final bool te;

  @override
  ConsumerState<AskodoxTripStrip> createState() => _TripStripState();
}

class _TripStripState extends ConsumerState<AskodoxTripStrip> {
  Map<String, Object?> _me = const {};
  DateTime _at = DateTime.now();
  Timer? _tick, _gps;
  bool? _seen;
  late final _again = AskodoxWhileInFront(askodoxTripPollIdle, _load, page: this);
  bool _stopped = false, _busy = false, _asked = false;
  final Map<String, TextEditingController> _rates = {};
  final Map<String, TextEditingController> _otps = {};

  bool get te => widget.te;

  @override
  void initState() {
    super.initState();
    _again.start(now: true);
    askodoxTripBegan.addListener(_again.now);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final seen = TickerMode.valuesOf(context).enabled;
    // Home is in front again: a ride may have been booked on the page that lay over it.
    if (seen && _seen == false) _again.now();
    _seen = seen;
  }

  @override
  void dispose() {
    askodoxTripBegan.removeListener(_again.now);
    _again.stop();
    _tick?.cancel();
    _gps?.cancel();
    for (final c in [..._rates.values, ..._otps.values]) {
      c.dispose();
    }
    super.dispose();
  }

  List<Map<String, Object?>> _list(String key) =>
      [for (final e in (_me[key] as List? ?? const [])) if (e is Map) Map<String, Object?>.from(e)];

  Future<void> _load() async {
    if (_stopped) return;
    try {
      final me = await ref.read(askodoxPosRepositoryProvider).dispatchMe(te: te);
      if (!mounted) return;
      setState(() {
        _me = me;
        _at = DateTime.now();
      });
    } on AskodoxPosException catch (e) {
      if (e.kind == 'sign_in' || e.kind == 'not_found') _stopped = true;
    } catch (_) {}
    _plan();
  }

  void _plan() {
    if (_stopped) _again.stop();
    if (_stopped || !mounted) return;
    final live = _list('offers').isNotEmpty || _list('driving').isNotEmpty ||
        ((_me['trip'] as Map?)?['live'] == true) || ((_me['trip'] as Map?)?['step'] == 0 && _me['trip'] != null);
    _again.every = live ? askodoxTripPollLive : askodoxTripAgain(_me['again_s']);
    _tick?.cancel();
    if (_list('offers').isNotEmpty) {
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    }
    final sharing = _list('driving').where((d) => d['share_location'] == true).toList();
    if (sharing.isEmpty) {
      _gps?.cancel();
      _gps = null;
    } else if (_gps == null) {
      unawaited(_sendLocation());
      _gps = Timer.periodic(askodoxTripLocationEvery, (_) {
        unawaited(_sendLocation());
        // The driver looks at the map of another app: the sharing must still end the moment the trip does.
        if (!_again.inFront) unawaited(_load());
      });
    }
  }

  Future<void> _sendLocation() async {
    final sharing = _list('driving').where((d) => d['share_location'] == true).toList();
    if (sharing.isEmpty) return;
    final gps = ref.read(deviceLocationGatewayProvider);
    if (!_asked) {
      _asked = true; // the trip itself is the reason: ask the phone's permission once, at the trip's start
      await gps.ensurePermission();
    }
    final point = await gps.getCurrentPosition();
    if (!mounted || point == null || !point.isValid) return;
    final repo = ref.read(askodoxPosRepositoryProvider);
    for (final d in sharing) {
      try {
        await repo
            .dispatchLocation('${d['engine']}', '${d['job_id']}', point.latitude, point.longitude, mocked: point.mocked);
      } catch (_) {}
    }
  }

  Future<void> _act(Future<Map<String, Object?>> Function() call) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await call();
    } on AskodoxPosException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message(te))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final trip = _me['trip'] is Map ? Map<String, Object?>.from(_me['trip'] as Map) : null;
    final offers = _list('offers');
    final driving = _list('driving');
    final owed = _list('fees_owed');
    final toRate = _list('rate_customers');
    final consent = (_me['consent'] as Map?) ?? const {};
    final needConsent = consent['agreed'] != true && (offers.isNotEmpty || _me['partner'] != null);
    if (trip == null && offers.isEmpty && driving.isEmpty && owed.isEmpty && toRate.isEmpty && !needConsent) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (trip != null) _pill(trip),
        if (needConsent) _consent(consent),
        for (final o in offers) _offer(o),
        for (final d in driving) _driving(d),
        for (final f in owed) _feeOwed(f),
        for (final r in toRate.take(1)) _rateCustomer(r),
      ]),
    );
  }

  Widget _pill(Map<String, Object?> trip) {
    final pill = askodoxTripPill(trip);
    final steps = [for (final s in (trip['steps'] as List? ?? const [])) '$s'];
    final step = askodoxTripStep(trip);
    final word = askodoxTripEndAsk(trip).isNotEmpty
        ? askodoxWords(te, 'మీరు దిగారా?', 'Did you get down?')
        : trip['nobody'] == true
        ? (askodoxWords(te, 'ఎవరూ దొరకలేదు', 'Nobody found'))
        : steps.length == 5
            ? steps[step]
            : '${trip['stage'] ?? ''}';
    return Align(
      alignment: Alignment.center,
      child: ActionChip(
        key: const Key('askodoxTripPill'),
        backgroundColor: AskodoxLook.accentText,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        avatar: Icon(Icons.directions_car, color: AskodoxLook.sheet, size: 18),
        label: Text([if (pill.isNotEmpty) pill, word].join(' · '),
            style: TextStyle(color: AskodoxLook.sheet, fontWeight: FontWeight.w800)),
        onPressed: () => showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          backgroundColor: AskodoxLook.bg,
          shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
          builder: (_) => SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: AskodoxTripCard(card: trip, te: te),
            ),
          ),
        ),
      ),
    );
  }

  Widget _box({required Key key, required List<Widget> children}) => Card(
        key: key,
        color: AskodoxLook.sheet,
        margin: const EdgeInsets.only(top: 6),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: AskodoxLook.line)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
        ),
      );

  Widget _consent(Map consent) {
    final text = (consent['text'] as Map?) ?? const {};
    return _box(key: const Key('askodoxTripConsent'), children: [
      Text(askodoxWords(te, 'ట్రిప్ సమయంలో లొకేషన్ షేర్', 'Location shared during trips'),
          style: const TextStyle(fontWeight: FontWeight.w800)),
      const SizedBox(height: 4),
      Text('${text[te ? 'te' : 'en'] ?? ''}', style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
      const SizedBox(height: 6),
      FilledButton(
        key: const Key('askodoxTripConsentAgree'),
        style: FilledButton.styleFrom(backgroundColor: AskodoxLook.accent, foregroundColor: AskodoxLook.onAccent),
        onPressed: _busy ? null : () => _act(() => ref.read(askodoxPosRepositoryProvider).dispatchConsent()),
        child: Text(askodoxWords(te, 'సరే, ఒప్పుకుంటున్నా', 'I agree')),
      ),
    ]);
  }

  Widget _offer(Map<String, Object?> o) {
    final engine = '${o['engine']}', id = '${o['job_id']}';
    final key = '$engine:$id';
    final left = askodoxSecondsLeft((o['seconds_left'] as num?)?.toInt() ?? 0, _at, DateTime.now());
    final prices = o['prices'] is Map ? Map<String, Object?>.from(o['prices'] as Map) : null;
    final repo = ref.read(askodoxPosRepositoryProvider);
    final reasons = [for (final r in (o['reasons'] as List? ?? const [])) if (r is Map) r];
    final rate = _rates.putIfAbsent(key, TextEditingController.new);
    // Owner 2026-12-22: numbers only (no "fair / medium / high" words); the server's advised one is outlined.
    final pick = (prices?['pick'] as num?)?.toInt() ?? 0;
    final hint = '${o['hint'] ?? ''}';
    final heat = '${o['heat'] ?? 'calm'}';
    Widget priceChip(int i, Object? value) => Padding(
          padding: const EdgeInsets.only(right: 6),
          child: ActionChip(
            key: ValueKey('askodoxOfferPrice-$i-$id'),
            side: i == pick ? BorderSide(color: AskodoxLook.accent, width: 2) : null,
            label: Text('₹$value', style: const TextStyle(fontWeight: FontWeight.w800)),
            onPressed: _busy || left == 0
                ? null
                : () => _act(() => repo.dispatchAnswer(engine, id, i == 0 ? 'accept' : 'quote',
                    amount: (value as num?)?.toDouble(), te: te)),
          ),
        );
    return _box(key: ValueKey('askodoxTripOffer-$id'), children: [
      Row(children: [
        Expanded(
          child: Text(
              [
                if ('${o['shop'] ?? ''}'.isNotEmpty) '${o['shop']} ${o['label'] ?? ''}',
                '${o['from'] ?? ''} → ${o['to'] ?? ''}',
                if (o['km'] != null) '${o['km']} km',
              ].join(' · '),
              style: const TextStyle(fontWeight: FontWeight.w800)),
        ),
        CircleAvatar(
          key: ValueKey('askodoxOfferTimer-$id'),
          radius: 16,
          backgroundColor: left > 5 ? AskodoxLook.accent : AskodoxLook.line,
          child: Text('$left', style: TextStyle(fontWeight: FontWeight.w800, color: AskodoxLook.text)),
        ),
      ]),
      if (o['fee_paise'] is num && (o['fee_paise'] as num) > 0)
        Text(te ? 'మీకు ₹${(o['fee_paise'] as num) ~/ 100}' : askodoxFill('You get ₹{0}', [(o['fee_paise'] as num) ~/ 100])),
      const SizedBox(height: 6),
      if (engine == 'network' && prices != null) ...[
        if (o['pickup'] is Map && (o['pickup'] as Map)['latitude'] is num)
          askodoxOfferHeatMap(id, Map<String, Object?>.from(o['pickup'] as Map), heat),
        if (hint.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(hint,
                key: ValueKey('askodoxOfferHint-$id'),
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
          ),
        const SizedBox(height: 4),
        Wrap(children: [
          priceChip(0, prices['p1'] ?? prices['fair']),
          priceChip(1, prices['p2'] ?? prices['medium']),
          priceChip(2, prices['p3'] ?? prices['high']),
        ]),
        Text(te ? '₹${prices['minimum']} నుంచి ₹${prices['max']} వరకు ఏదైనా పెట్టుకోవచ్చు (అంచనా)'
                : askodoxFill('Any rate from ₹{0} to ₹{1} (estimate)', [prices['minimum'], prices['max']]),
            style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
        Row(children: [
          Expanded(
            child: TextField(
              key: ValueKey('askodoxOfferRate-$id'),
              controller: rate,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                  isDense: true,
                  prefixText: '₹ ',
                  hintText: te ? 'నా రేటు (కనీసం ₹${prices['minimum']})' : askodoxFill('My rate (min ₹{0})', [prices['minimum']])),
            ),
          ),
          TextButton(
            key: ValueKey('askodoxOfferQuote-$id'),
            onPressed: _busy || left == 0
                ? null
                : () {
                    final amount = double.tryParse(rate.text.trim());
                    final problem = askodoxQuoteProblem(amount, prices, te: te);
                    if (problem != null) {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(problem)));
                      return;
                    }
                    _act(() => repo.dispatchAnswer(engine, id, 'quote', amount: amount, te: te));
                  },
            child: Text(askodoxWords(te, 'పంపు', 'Send')),
          ),
        ]),
      ] else if (engine == 'network')
        FilledButton(
          key: ValueKey('askodoxOfferAccept-$id'),
          onPressed: _busy || left == 0 ? null : () => _act(() => repo.dispatchAnswer(engine, id, 'accept', te: te)),
          child: Text(askodoxWords(te, 'తీసుకుంటా', 'Take it')),
        )
      else
        Wrap(spacing: 6, children: [
          for (final a in const ['accept', '10', '20', '30'])
            ActionChip(
              key: ValueKey('askodoxOfferShop-$a-$id'),
              label: Text(a == 'accept' ? (askodoxWords(te, 'ఇప్పుడే', 'Now')) : (te ? '$a ని.' : askodoxFill('{0} min', [a])),
                  style: const TextStyle(fontWeight: FontWeight.w800)),
              onPressed: _busy || left == 0 ? null : () => _act(() => repo.dispatchAnswer(engine, id, a, te: te)),
            ),
        ]),
      if (engine == 'network') _payWhen(repo),
      const SizedBox(height: 4),
      Wrap(spacing: 6, children: [
        for (final r in reasons)
          ActionChip(
            key: ValueKey('askodoxOfferDecline-${r['id']}-$id'),
            avatar: const Icon(Icons.close, size: 16),
            label: Text('${r['label']}'),
            onPressed: _busy || left == 0
                ? null
                : () => _act(() => repo.dispatchAnswer(engine, id, 'decline', reason: '${r['id']}', te: te)),
          ),
      ]),
    ]);
  }

  /// Owner 2026-12-22: the driver decides when the fare is paid; the customer sees it with the quote. For the next trips.
  Widget _payWhen(AskodoxPosRepository repo) {
    final now = '${(_me['partner'] as Map?)?['pay_when'] ?? 'after'}';
    return Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Text(askodoxWords(te, 'డబ్బు ఎప్పుడు?', 'When is the money paid?'), style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
      for (final w in const ['after', 'before'])
        ChoiceChip(
          key: Key('askodoxTripPayWhen-$w'),
          label: Text(w == 'before' ? askodoxWords(te, 'మొదట్లోనే', 'At the start') : askodoxWords(te, 'చివర్లో', 'At the end')),
          selected: now == w,
          onSelected: _busy ? null : (_) => _act(() => repo.dispatchPayWhen(w)),
        ),
    ]);
  }

  /// After a trip: the partner's stars for the customer (seen by the next partner only after accepting).
  Widget _rateCustomer(Map<String, Object?> r) {
    final repo = ref.read(askodoxPosRepositoryProvider);
    final id = '${r['job_id']}';
    return _box(key: ValueKey('askodoxRateCustomer-$id'), children: [
      Text(te ? 'కస్టమర్ ఎలా ఉన్నారు? (${r['to'] ?? ''})' : askodoxFill('How was the customer? ({0})', [r['to'] ?? '']),
          style: const TextStyle(fontWeight: FontWeight.w800)),
      Row(children: [
        for (var s = 1; s <= 5; s++)
          IconButton(
            tooltip: '$s',
            key: ValueKey('askodoxRateCustomerStar-$s-$id'),
            icon: Icon(Icons.star_border, color: AskodoxLook.accentInk),
            onPressed: _busy ? null : () => _act(() => repo.dispatchRateCustomer(id, s)),
          ),
      ]),
    ]);
  }

  /// A customer cancelled late / did not come: did they give the small fee? (ASKODOX never holds it.)
  Widget _feeOwed(Map<String, Object?> f) {
    final repo = ref.read(askodoxPosRepositoryProvider);
    final id = '${f['id']}';
    return _box(key: ValueKey('askodoxTripFeeOwed-$id'), children: [
      Text(te ? 'రద్దు ఫీజు ₹${f['amount']} కస్టమర్ ఇచ్చారా?' : askodoxFill('Did the customer give the ₹{0} cancel fee?', [f['amount']]),
          style: const TextStyle(fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      AskodoxYesNoStop(
        keyPrefix: 'askodoxTripFee-$id',
        yesLabel: askodoxWords(te, 'ఇచ్చారు', 'Paid'),
        editLabel: askodoxWords(te, 'ఫీజు వదిలేస్తా', 'Let it go'),
        noLabel: askodoxWords(te, 'ఇంకా లేదు', 'Not yet'),
        busy: _busy,
        onYes: () => _act(() => repo.dispatchSettleFee(id, 'paid')),
        onEdit: () => _act(() => repo.dispatchSettleFee(id, 'waived')),
        onNo: () => setState(() => (_me['fees_owed'] as List?)?.removeWhere((x) => x is Map && '${x['id']}' == id)),
      ),
    ]);
  }

  Widget _driving(Map<String, Object?> d) {
    final engine = '${d['engine']}', id = '${d['job_id']}';
    final repo = ref.read(askodoxPosRepositoryProvider);
    final next = '${d['next'] ?? ''}';
    final needs = '${d['needs_proof'] ?? ''}';
    final otp = _otps.putIfAbsent('$engine:$id', TextEditingController.new);
    final steps = [for (final s in (d['steps'] as List? ?? const [])) '$s'];
    final step = askodoxTripStep(d);
    const nextWords = {
      'EN_ROUTE_PICKUP': ('బయలుదేరా', 'On my way'),
      'ARRIVED_PICKUP': ('పికప్ దగ్గర ఉన్నా', 'At pickup'),
      'PICKED_UP': ('తీసుకున్నా', 'Picked up'),
      'IN_TRANSIT': ('దారిలో ఉన్నా', 'On the way'),
      'ARRIVED_DROP': ('చేరుకున్నా', 'Arrived'),
      'DELIVERED': ('అయింది', 'Done'),
      'picked': ('తీసుకున్నా', 'Picked up'),
      'done': ('అయింది', 'Done'),
    };
    final word = nextWords[next];
    return _box(key: ValueKey('askodoxTripDriving-$id'), children: [
      Text('${d['from'] ?? ''} → ${d['to'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w800)),
      if ('${d['pay_text'] ?? ''}'.isNotEmpty)
        Text('${d['pay_text']}', style: const TextStyle(fontWeight: FontWeight.w700)),
      if (d['customer_rating'] is num)
        Text(te ? 'కస్టమర్ ★${d['customer_rating']}' : askodoxFill('Customer ★{0}', [d['customer_rating']]),
            style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
      if (steps.length == 5)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text('${steps[step]} · ${askodoxWords(te, 'లొకేషన్ షేర్ అవుతోంది', 'location shared')}',
              style: TextStyle(color: AskodoxLook.accentText, fontWeight: FontWeight.w700)),
        ),
      Wrap(children: [
        if ('${d['maps_url'] ?? ''}'.isNotEmpty)
          TextButton.icon(
            key: ValueKey('askodoxTripDirections-$id'),
            icon: Icon(Icons.navigation, color: AskodoxLook.accentText),
            // An older server's way always leads to the drop.
            label: Text(switch (d['engine'] == 'shop' && d['way_url'] == null ? '' : '${d['heading_to'] ?? ''}') {
              'pickup' => askodoxWords(te, 'తీసుకునే చోటికి దారి', 'Way to the pickup'),
              'drop' => askodoxWords(te, 'ఇవ్వాల్సిన చోటికి దారి', 'Way to the drop'),
              _ => askodoxWords(te, 'దారి', 'Directions'),
            }),
            onPressed: () => launchUrl(Uri.parse('${d['way_url'] ?? d['maps_url']}'), mode: LaunchMode.externalApplication),
          ),
        if ('${d['customer_phone'] ?? ''}'.isNotEmpty)
          TextButton.icon(
            key: ValueKey('askodoxTripCallCustomer-$id'),
            icon: Icon(Icons.call, color: AskodoxLook.accentText),
            label: Text(askodoxWords(te, 'కాల్', 'Call')),
            onPressed: () => launchUrl(Uri.parse('tel:${d['customer_phone']}')),
          ),
      ]),
      if (needs.isNotEmpty) ...[
        Row(children: [
          Expanded(
            child: TextField(
              key: ValueKey('askodoxTripOtpField-$id'),
              controller: otp,
              keyboardType: TextInputType.number,
              maxLength: 4,
              decoration: InputDecoration(
                  isDense: true, counterText: '', hintText: needs == 'pickup' ? (askodoxWords(te, 'పికప్ OTP', 'Pickup OTP')) : (askodoxWords(te, 'డెలివరీ OTP', 'Delivery OTP'))),
            ),
          ),
          TextButton(
            key: ValueKey('askodoxTripOtpSend-$id'),
            onPressed: _busy ? null : () => _act(() => repo.dispatchProof(id, needs, otp: otp.text.trim(), te: te)),
            child: const Text('OK'),
          ),
          IconButton(
            key: ValueKey('askodoxTripPhoto-$id'),
            tooltip: askodoxWords(te, 'ఫోటో', 'Photo'),
            icon: Icon(Icons.photo_camera, color: AskodoxLook.accentText),
            onPressed: _busy ? null : () => _photo(id, needs),
          ),
        ]),
      ],
      if (engine == 'network' && d['sos'] == true)
        Padding(padding: const EdgeInsets.only(top: 6), child: askodoxSosButton(context, repo, id, te)),
      if (engine == 'network' && (d['can_release'] == true || d['can_no_show'] == true))
        Wrap(spacing: 6, children: [
          if (d['can_no_show'] == true)
            TextButton(
              key: ValueKey('askodoxTripNoShow-$id'),
              onPressed: _busy ? null : () => _act(() => repo.dispatchNoShow(id)),
              child: Text(askodoxWords(te, 'కస్టమర్ రాలేదు', 'Customer did not come')),
            ),
          if (d['can_release'] == true)
            TextButton(
              key: ValueKey('askodoxTripRelease-$id'),
              onPressed: _busy ? null : () => _act(() => repo.dispatchRelease(id, te: te)),
              child: Text(askodoxWords(te, 'నేను రాలేను', 'I cannot come')),
            ),
        ]),
      if (word != null && needs.isEmpty)
        SizedBox(
          height: 56,
          child: FilledButton(
            key: ValueKey('askodoxTripNext-$id'),
            style: FilledButton.styleFrom(
                backgroundColor: AskodoxLook.accent,
                foregroundColor: AskodoxLook.onAccent,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            onPressed: _busy ? null : () => _step(engine, id, next, d),
            child: Text(te ? word.$1 : askodoxInWords(word.$2), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          ),
        ),
    ]);
  }

  Future<void> _step(String engine, String id, String next, Map<String, Object?> d) async {
    var money = '';
    var code = '';
    if (engine == 'shop' && next == 'done' && d['code_needed'] == true) {
      // #687: the shop sent the customer a 4-digit delivery code -- "done" needs it from the customer at the door.
      final field = TextEditingController();
      code = await showDialog<String>(
            context: context,
            builder: (c) => AlertDialog(
              title: Text(askodoxWords(te, 'కస్టమర్ డెలివరీ కోడ్', "Customer's delivery code")),
              content: TextField(
                  key: const Key('askodoxTripShopCode'),
                  controller: field,
                  keyboardType: TextInputType.number,
                  maxLength: 4),
              actions: [TextButton(onPressed: () => Navigator.pop(c, field.text.trim()), child: const Text('OK'))],
            ),
          ) ??
          '';
      if (code.isEmpty || !mounted) return;
    }
    if (engine == 'shop' && next == 'done' && d['collect_paise'] is num && (d['collect_paise'] as num) > 0) {
      money = await showModalBottomSheet<String>(
            context: context,
            builder: (c) => SafeArea(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (final m in const [('cash', 'క్యాష్', 'Cash'), ('upi', 'UPI', 'UPI')])
                  ListTile(
                      key: ValueKey('askodoxTripMoney-${m.$1}'),
                      title: Text(te ? m.$2 : askodoxInWords(m.$3)),
                      onTap: () => Navigator.pop(c, m.$1)),
              ]),
            ),
          ) ??
          '';
      if (money.isEmpty || !mounted) return;
      final change = d['change'];
      if (money == 'cash' && change is Map) {
        final go = await askodoxCashAtDoor(context, jobId: id, change: Map<String, dynamic>.from(change), te: te);
        if (!go || !mounted) return;
      }
    }
    await _act(() => ref.read(askodoxPosRepositoryProvider).dispatchStep(engine, id, next, money: money, code: code, te: te));
  }

  Future<void> _photo(String id, String step) async {
    final picked = (await ref.read(askodoxMediaPickerProvider).pick('camera')).where((a) => a.isImage).toList();
    if (picked.isEmpty || !mounted) return;
    if (picked.first.bytes.length > 1500000) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(askodoxWords(te, 'ఫోటో చాలా పెద్దది. మళ్ళీ తీయండి.', 'Photo too large. Please take it again.'))));
      return;
    }
    await _act(() => ref.read(askodoxPosRepositoryProvider)
        .dispatchProof(id, step, photoB64: base64Encode(picked.first.bytes), te: te));
  }
}


/// The pickup on a small map with the rush around it (owner 2026-12-22): no colour when calm, amber when busy, red
/// when very busy. The colour comes from the server's real counts, never from the app.
Widget askodoxOfferHeatMap(String id, Map<String, Object?> pickup, String heat) {
  final at = LatLng((pickup['latitude'] as num).toDouble(), (pickup['longitude'] as num).toDouble());
  final ring = switch (heat) {
    'heavy' => AskodoxLook.bad.withValues(alpha: 0.3),
    'busy' => AskodoxLook.warnStrong.withValues(alpha: 0.3),
    _ => AskodoxLook.bad.withValues(alpha: 0),
  };
  return Padding(
    key: ValueKey('askodoxOfferMap-$id'),
    padding: const EdgeInsets.only(top: 6),
    child: ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        height: 110,
        child: AskodoxMap(
          center: at,
          zoom: 13.5,
          area: (at, 1500, ring),
          marks: [AskodoxMapMark(at, AskodoxLook.accentText, size: 14)],
        ),
      ),
    ),
  );
}
