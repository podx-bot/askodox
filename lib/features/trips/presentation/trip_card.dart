import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:podx/shared/maps/askodox_map.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/net/outbound_clicks.dart';
import '../../../core/net/while_in_front.dart';
import '../../../config/theme/askodox_look.dart';
import '../../pos/data/pos_repository.dart';
import '../domain/trip_logic.dart';
import '../../../shared/widgets/icon_tips.dart';
import '../../../core/i18n/app_words.dart';
import '../../steps/presentation/marketplace_widgets.dart';
import 'ride_safety.dart';

const _device = MethodChannel('com.askodox.app/device');

/// Open an outside app (owner 2026-12-01: no API, never scraping). Uber gets its official route link; the others
/// only OPEN (their launcher), else their Play Store page. Every tap is counted for the Command Center.
Future<void> askodoxOpenOutsideApp(WidgetRef ref, Map<String, Object?> app, {String kind = '', String area = ''}) async {
  unawaited(ref.read(askodoxPosRepositoryProvider).dispatchOutsideTap('${app['id']}', kind: kind, area: area)
      .then((_) {}, onError: (_) {}));
  final url = '${app['url'] ?? ''}';
  final package = '${app['package'] ?? ''}';
  askodoxCountOutsideWith(
      ref.read, Uri.parse(url.isNotEmpty ? url : (package.isNotEmpty ? 'intent://open#Intent;package=$package;end' : '')),
      source: AskodoxOutSource.trip, category: kind, place: area);
  if (url.isNotEmpty && await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication)) return;
  var opened = false;
  try {
    opened = await _device.invokeMethod<bool>('openPackage', {'package': '${app['package'] ?? ''}'}) ?? false;
  } catch (_) {
    opened = false;
  }
  if (!opened) await launchUrl(Uri.parse('${app['store'] ?? ''}'), mode: LaunchMode.externalApplication);
}

Future<void> askodoxShareText(String text) async {
  try {
    await _device.invokeMethod<bool>('shareText', <String, Object?>{'text': text, 'title': 'Share'});
  } catch (_) {}
}

/// THE live trip card inside the chat (cream + teal look): map with pickup / drop / the person, ETA, the 5-step bar,
/// the person with call / message, the OTP, the quotes (lowest pre-selected) while finding; nobody -> the honest line,
/// outside apps and the join invite. No separate page: everything happens on this card.
class AskodoxTripCard extends ConsumerStatefulWidget {
  const AskodoxTripCard({super.key, required this.card, required this.te, this.onChanged});

  final Map<String, Object?> card;
  final bool te;
  final ValueChanged<Map<String, Object?>>? onChanged;

  @override
  ConsumerState<AskodoxTripCard> createState() => _TripCardState();
}

class _TripCardState extends ConsumerState<AskodoxTripCard> {
  late Map<String, Object?> _card = widget.card;
  bool _busy = false;
  String? _pick;
  int _stars = 0;
  bool _reasonSent = false;

  bool get te => widget.te;

  @override
  void initState() {
    super.initState();
    if (_finished) return;
    _pace();
    _again.start();
    _battery.start();
    unawaited(_readBattery());
    askodoxTripBegan.value++;
  }

  @override
  void didUpdateWidget(covariant AskodoxTripCard old) {
    super.didUpdateWidget(old);
    if (old.card == widget.card) return;
    _card = widget.card;
    _pace();
    if (!_finished) {
      _again.start(); // already running = nothing changes
      _battery.start();
    }
  }

  @override
  void dispose() {
    _again.stop();
    _battery.stop();
    super.dispose();
  }

  bool get _finished =>
      askodoxTripEndAsk(_card).isEmpty && (_card['nobody'] == true || _card['cancelled'] == true || const {'CONFIRMED'}.contains(_card['status']));

  int? _runsOut;
  late final _battery = AskodoxWhileInFront(const Duration(minutes: 1), _readBattery, page: this);

  /// Only while the ride may still be offered to family: is this phone about to stop? No answer = nothing is said.
  Future<void> _readBattery() async {
    if (!const {'night', 'battery'}.contains(_card['share_offer'])) return;
    int? left;
    try {
      left = askodoxPhoneRunsOut(await _device.invokeMethod<Map<Object?, Object?>>('deviceHealth') ?? const {});
    } catch (_) {}
    if (mounted && left != _runsOut) setState(() => _runsOut = left);
  }

  late final _again = AskodoxWhileInFront(askodoxTripPollLive, _refresh, page: this);

  /// The ride is over and only my "yes, it came" is missing: once a minute is enough (it asked every 4 seconds for as long as the
  /// card stood in the chat, audit 2026-12-28).
  void _pace() => _again.every = askodoxTripPace(_card);

  Future<void> _refresh() async {
    final id = '${_card['job_id'] ?? ''}';
    if (id.isEmpty) return;
    try {
      final fresh = await ref.read(askodoxPosRepositoryProvider).dispatchTrip(id, te: te);
      if (!mounted) return;
      _set(fresh);
    } catch (_) {}
  }

  void _set(Map<String, Object?> fresh) {
    if (!mounted) return; // the sheet was closed while the server answered
    setState(() => _card = fresh);
    widget.onChanged?.call(fresh);
    _pace();
    if (_finished) {
      _again.stop();
      _battery.stop();
    }
  }

  bool _sending = false;

  Future<void> _shareRide(AskodoxPosRepository repo, String id) async {
    if (_sending) return;
    _sending = true;
    try {
      final got = await repo.dispatchShare(id);
      await askodoxShareText('${(te ? got['text_te'] : askodoxInWords(got['text_en'])) ?? ''}');
      _set(await repo.dispatchTrip(id, te: te));
    } on AskodoxPosException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message(te))));
    } finally {
      _sending = false;
    }
  }

  /// Cancel: the server says first when the driver already started (a small fee to the driver); the person decides.
  Future<void> _cancel(String id) async {
    final repo = ref.read(askodoxPosRepositoryProvider);
    if (_busy) return;
    var why = '';
    var known = 0; // the fee they saw before they tapped
    if (_card['ask_why'] == true) {
      final fee = (_card['cancel_fee'] as num?)?.toInt() ?? 0;
      final said = await showModalBottomSheet<String>(
          context: context,
          showDragHandle: true,
          isScrollControlled: true,
          builder: (_) => _WhyCancel(te: te, fee: fee));
      if (said == null || said == 'keep' || !mounted) return;
      why = said;
      if (said != 'driver_asked') known = fee;
    }
    setState(() => _busy = true);
    try {
      _set(await repo.dispatchCancel(id, te: te, why: why, acceptFee: known > 0));
    } on AskodoxPosException catch (e) {
      if (!mounted) return;
      if (e.code != 'fee') {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message(te))));
        return;
      }
      setState(() => _busy = false);
      final amount = e.extra['amount'];
      final said = '${(te ? e.extra['message_te'] : e.extra['message']) ?? ''}';
      final answer = await askodoxAskYesNoStop(context,
          keyPrefix: 'askodoxTripCancelFee',
          title: askodoxWords(te, 'రద్దు చేయాలా?', 'Cancel the trip?'),
          text: said, // the server's own line: the driver started, and how much is theirs
          yesLabel: te ? 'రద్దు చేయి, ₹$amount ఇస్తా' : askodoxFill('Cancel, I pay ₹{0}', [amount]),
          noLabel: askodoxWords(te, 'వద్దు, వెయిట్ చేస్తా', 'No, I will wait'),
          noEdit: true);
      if (answer == 'yes' && mounted) await _act(() => repo.dispatchCancel(id, te: te, acceptFee: true, why: why));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _act(Future<Map<String, Object?>> Function() call) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      _set(await call());
    } on AskodoxPosException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message(te))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final card = _card;
    final step = askodoxTripStep(card);
    final steps = [for (final s in (card['steps'] as List? ?? const [])) '$s'];
    return Card(
      key: const Key('askodoxTripCard'),
      color: AskodoxLook.sheet,
      margin: const EdgeInsets.only(top: 8, bottom: 4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: BorderSide(color: AskodoxLook.line)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _head(card),
          if (card['nobody'] != true && card['cancelled'] != true) ...[
            const SizedBox(height: 10),
            _map(card),
            const SizedBox(height: 10),
            if (steps.length == 5) _bar(steps, step),
          ],
          const SizedBox(height: 10),
          ..._body(card, step),
        ]),
      ),
    );
  }

  Widget _head(Map<String, Object?> card) {
    final pickup = '${(card['pickup'] as Map?)?['label'] ?? ''}';
    final drop = '${(card['drop'] as Map?)?['label'] ?? ''}';
    final pill = askodoxTripPill(card);
    return Row(children: [
      Expanded(
        child: Text([if (pickup.isNotEmpty && drop.isNotEmpty) '$pickup → $drop', if (card['km'] != null) '${card['km']} km']
            .join(' · '), style: TextStyle(fontWeight: FontWeight.w800, color: AskodoxLook.text)),
      ),
      if (pill.isNotEmpty)
        Container(
          key: const Key('askodoxTripEta'),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(color: AskodoxLook.accentText, borderRadius: BorderRadius.circular(14)),
          child: Text(pill, style: TextStyle(color: AskodoxLook.sheet, fontWeight: FontWeight.w800)),
        ),
    ]);
  }

  LatLng? _ll(Object? m, {String lat = 'latitude', String lng = 'longitude'}) {
    if (m is! Map) return null;
    final a = m[lat], b = m[lng];
    return a is num && b is num ? LatLng(a.toDouble(), b.toDouble()) : null;
  }

  Widget _map(Map<String, Object?> card) {
    final pickup = _ll(card['pickup']);
    final drop = _ll(card['drop']);
    final driver = _ll(card['driver'], lat: 'lat', lng: 'lng');
    final points = [if (pickup != null) pickup, if (drop != null) drop, if (driver != null) driver];
    if (points.isEmpty) return const SizedBox.shrink();
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        height: 170,
        child: AskodoxMap(
          key: const Key('askodoxTripMap'),
          moves: true,
          line: [if (pickup != null && drop != null) ...[if (driver != null) driver, pickup, drop]],
          lineColour: AskodoxLook.accentText,
          marks: [
            if (pickup != null) AskodoxMapMark(pickup, AskodoxLook.accentText, icon: Icons.trip_origin),
            if (drop != null) AskodoxMapMark(drop, AskodoxLook.accent, icon: Icons.location_on),
            if (driver != null) AskodoxMapMark(driver, AskodoxLook.text, icon: Icons.two_wheeler),
          ],
        ),
      ),
    );
  }

  Widget _bar(List<String> steps, int step) => Row(
        key: const Key('askodoxTripSteps'),
        children: [
          for (var i = 0; i < steps.length; i++)
            Expanded(
              child: Column(children: [
                Container(
                  height: 6,
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  decoration: BoxDecoration(
                      color: i <= step ? AskodoxLook.accent : AskodoxLook.line, borderRadius: BorderRadius.circular(3)),
                ),
                const SizedBox(height: 4),
                Text(steps[i],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: i == step ? FontWeight.w800 : FontWeight.w500,
                        color: i == step ? AskodoxLook.text : AskodoxLook.muted)),
              ]),
            ),
        ],
      );

  List<Widget> _body(Map<String, Object?> card, int step) {
    final id = '${card['job_id'] ?? ''}';
    final repo = ref.read(askodoxPosRepositoryProvider);
    if (card['cancelled'] == true) {
      return [Text(askodoxWords(te, 'ట్రిప్ రద్దు చేశారు.', 'Trip cancelled.'), style: const TextStyle(fontWeight: FontWeight.w700))];
    }
    if (card['nobody'] == true) return _nobody(card);
    final out = <Widget>[];
    if (step == 0) {
      final d = (card['dispatch'] as Map?) ?? const {};
      final quotes = [for (final q in (d['quotes'] as List? ?? const [])) if (q is Map) Map<String, Object?>.from(q)];
      final prices = card['prices'] as Map?;
      out.add(Text(
          quotes.isEmpty
              ? (te
                  ? 'దగ్గర్లో ఖాళీగా ఉన్నవాళ్ళని ఒక్కొక్కరిగా అడుగుతున్నాం${askodoxPosInt(d['seconds_left']) > 0 ? ' · ${d['seconds_left']} సె.' : ''}'
                  : askodoxFill('Asking free people nearby one by one{0}', [askodoxPosInt(d['seconds_left']) > 0 ? ' · ${d['seconds_left']} s' : '']))
              : (askodoxWords(te, 'రేట్లు వచ్చాయి — తక్కువది ఎంచుకున్నాం, మీరు మార్చవచ్చు', 'Quotes received — the lowest is picked, you can change it')),
          style: const TextStyle(fontWeight: FontWeight.w700)));
      if (prices != null && quotes.isEmpty) {
        out.add(Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(te ? 'అంచనా ₹${prices['fair']} (కనీసం ₹${prices['minimum']})' : askodoxFill('Estimate ₹{0} (minimum ₹{1})', [prices['fair'], prices['minimum']]),
              style: TextStyle(color: AskodoxLook.muted)),
        ));
      }
      if (quotes.isNotEmpty) {
        final chosen = _pick ?? '${askodoxDefaultQuote(card)?['id'] ?? ''}';
        out.add(RadioGroup<String>(
          groupValue: chosen,
          onChanged: (v) => setState(() => _pick = v),
          child: Column(children: [
            for (final q in quotes)
              RadioListTile<String>(
                key: ValueKey('askodoxTripQuote-${q['id']}'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: '${q['id']}',
                title: Text('₹${q['amount']} · ${q['label'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text([
                  if (q['rating'] != null) '★ ${q['rating']}',
                  if (q['km'] != null) '${q['km']} km',
                  if (q['default'] == true) (te ? 'తక్కువ ధర' : 'lowest'),
                  if (q['pay_when'] == 'before') askodoxWords(te, 'డబ్బు ముందే', 'paid at the start'),
                  if (q['pay_when'] == 'after') askodoxWords(te, 'డబ్బు చివర్లో', 'paid at the end'),
                ].join(' · ')),
              ),
          ]),
        ));
        out.add(_bigButton(askodoxWords(te, 'వీళ్ళతో బుక్ చేయి', 'Book with this person'),
            () => _act(() => repo.dispatchChoose(id, chosen, te: te)), key: 'askodoxTripBook'));
      }
    }
    final person = card['person'] as Map?;
    if (person != null) {
      out.add(ListTile(
        key: const Key('askodoxTripPerson'),
        contentPadding: EdgeInsets.zero,
        leading: CircleAvatar(backgroundColor: AskodoxLook.line, child: Icon(Icons.person, color: AskodoxLook.text)),
        title: Text('${person['name'] ?? ''}${person['rating'] != null ? ' · ★ ${person['rating']}' : ''}',
            style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text([person['vehicle_number'], if (card['agreed_fare'] != null) '₹${card['agreed_fare']}']
            .where((v) => v != null && '$v'.isNotEmpty)
            .join(' · ')),
        trailing: Wrap(children: [
          if ('${person['phone'] ?? ''}'.isNotEmpty) ...[
            IconButton(tooltip: askodoxIconTip(Icons.call), 
                key: const Key('askodoxTripCall'),
                icon: Icon(Icons.call, color: AskodoxLook.accentText),
                onPressed: () => launchUrl(Uri.parse('tel:${person['phone']}'))),
            IconButton(tooltip: askodoxIconTip(Icons.message), 
                key: const Key('askodoxTripMessage'),
                icon: Icon(Icons.message, color: AskodoxLook.accentText),
                onPressed: () => launchUrl(Uri.parse('sms:${person['phone']}'))),
          ],
        ]),
      ));
    }
    // Owner 2026-12-22: the driver decides when the fare is paid; it goes straight to the driver (cash or the driver's UPI).
    if ('${card['pay_text'] ?? ''}'.isNotEmpty) {
      out.add(Text('${card['pay_text']}',
          key: const Key('askodoxTripPayWhen'), style: const TextStyle(fontWeight: FontWeight.w800)));
      final link = '${(card['pay'] as Map?)?['upi_link'] ?? ''}';
      if (link.isNotEmpty) {
        out.add(OutlinedButton(
          key: const Key('askodoxTripPayDriver'),
          onPressed: () => launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication),
          child: Text(askodoxWords(te, 'డ్రైవర్‌కి UPI తో కట్టండి', 'Pay the driver by UPI')),
        ));
      }
    }
    final otp = (card['otp'] as Map?) ?? const {};
    if (otp.isNotEmpty) {
      out.add(Container(
        key: const Key('askodoxTripOtp'),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: AskodoxLook.bg, borderRadius: BorderRadius.circular(14)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final e in otp.entries)
            Text(
                '${e.key == 'pickup' ? (askodoxWords(te, 'పికప్ OTP', 'Pickup OTP')) : (askodoxWords(te, 'డెలివరీ OTP (అందుకునే వాళ్ళకి చెప్పండి)', 'Delivery OTP (tell the receiver)'))}: ${e.value}',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, letterSpacing: 1.2)),
        ]),
      ));
    }
    out.addAll(_endAsk(card, id, repo));
    if (card['sos'] == true) {
      out.addAll(_offerHome(card, id, repo));
      final check = card['check'] is Map ? Map<String, Object?>.from(card['check'] as Map) : null;
      if (check != null) {
        // Owner 2026-12-22: the ride looked odd (off the line / stopped / no signal). Fine / send the ride to
        // family / the SOS count: each button says its own.
        out.add(Container(
          key: const Key('askodoxRideCheck'),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: AskodoxLook.warnBg, borderRadius: BorderRadius.circular(14)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(askodoxWords(te, 'అంతా బాగుందా?', 'Is everything okay?'),
                style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17, color: AskodoxLook.warnText)),
            const SizedBox(height: 8),
            AskodoxYesNoStop(
              keyPrefix: 'askodoxRideCheck',
              yesLabel: askodoxWords(te, 'బాగుంది', 'All fine'),
              editLabel: askodoxWords(te, 'ఇంట్లో వాళ్ళకి పంపు', 'Send to family'),
              noLabel: 'SOS (112)',
              busy: _busy,
              onYes: () => _act(() async {
                await repo.dispatchCheck(id, 'yes');
                return repo.dispatchTrip(id, te: te);
              }),
              onEdit: () async {
                try {
                  await repo.dispatchCheck(id, 'edit');
                  await _shareRide(repo, id);
                } catch (_) {}
              },
              onNo: () async {
                try {
                  await repo.dispatchCheck(id, 'no');
                } catch (_) {}
                if (mounted) await askodoxStartSos(context, repo, id, te);
              },
            ),
          ]),
        ));
      }
      out.add(Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Row(children: [
          Expanded(child: askodoxSosButton(context, repo, id, te)),
          // The offer above says the same: one way to send it at a time.
          if (askodoxShareOffer(card, _runsOut).isEmpty) ...[
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                key: const Key('askodoxRideShare'),
                style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(48), padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4)),
                icon: const Icon(Icons.share),
                label: Text(card['sharing'] == true
                    ? askodoxWords(te, 'మళ్ళీ పంపు', 'Send again')
                    : askodoxWords(te, 'ఇంట్లో వాళ్ళకి పంపు', 'Send to family')),
                onPressed: () => _shareRide(repo, id),
              ),
            ),
          ],
        ]),
      ));
    }
    if (card['rate'] == true && _stars == 0 && askodoxTripEndAsk(card).isEmpty) {
      out.add(Text(askodoxWords(te, 'ఎలా జరిగింది?', 'How was it?'), style: const TextStyle(fontWeight: FontWeight.w700)));
      out.add(Row(children: [
        for (var s = 1; s <= 5; s++)
          IconButton(tooltip: askodoxIconTip(Icons.star_border), 
            key: ValueKey('askodoxTripStar-$s'),
            icon: Icon(Icons.star_border, color: AskodoxLook.accentInk),
            onPressed: () async {
              setState(() => _stars = s);
              try {
                await repo.dispatchRate(id, s);
              } catch (_) {}
            },
          ),
      ]));
    } else if (_stars > 0 && _stars <= 3 && !_reasonSent) {
      // One question after a low star: what went wrong (one tap).
      out.add(Text(askodoxWords(te, 'ఏం జరిగింది?', 'What went wrong?'), style: const TextStyle(fontWeight: FontWeight.w700)));
      out.add(Wrap(spacing: 6, children: [
        for (final r in const [
          ('late', 'ఆలస్యం', 'Late'),
          ('rude', 'మర్యాద లేదు', 'Rude'),
          ('unsafe', 'ప్రమాదంగా నడిపారు', 'Unsafe driving'),
          ('wrong_road', 'వేరే దారి', 'Wrong road'),
          ('more_money', 'ఎక్కువ డబ్బు అడిగారు', 'Asked more money'),
          ('other', 'వేరే', 'Other'),
        ])
          ActionChip(
            key: ValueKey('askodoxTripStarWhy-${r.$1}'),
            label: Text(te ? r.$2 : askodoxInWords(r.$3)),
            onPressed: () async {
              setState(() => _reasonSent = true);
              try {
                await repo.dispatchRate(id, _stars, reason: r.$1);
              } catch (_) {}
            },
          ),
      ]));
    } else if (_stars > 0) {
      out.add(Text(te ? 'ధన్యవాదాలు ★$_stars' : askodoxFill('Thank you ★{0}', [_stars])));
    }
    if (card['cancellable'] == true) {
      final fee = (card['cancel_fee'] as num?)?.toInt() ?? 0;
      out.add(Align(
        alignment: Alignment.centerRight,
        child: TextButton(
          key: const Key('askodoxTripCancel'),
          onPressed: _busy ? null : () => _cancel(id),
          child: Text(fee > 0
              ? (te ? 'రద్దు చేయి (డ్రైవర్‌కి ₹$fee)' : askodoxFill('Cancel (₹{0} to the driver)', [fee]))
              : askodoxWords(te, 'రద్దు చేయి', 'Cancel')),
        ),
      ));
    }
    final owed = card['unpaid_fee'] is Map ? Map<String, Object?>.from(card['unpaid_fee'] as Map) : null;
    if (owed != null) {
      final link = '${(owed['pay'] as Map?)?['upi_link'] ?? ''}';
      out.add(Text(
          te
              ? 'ముందటి ట్రిప్ రద్దు ఫీజు ₹${owed['amount']} ఆ డ్రైవర్‌కి ఇవ్వాలి.'
              : askodoxFill('You still owe ₹{0} to the driver of an earlier cancelled trip.', [owed['amount']]),
          key: const Key('askodoxTripUnpaidFee')));
      if (link.isNotEmpty) {
        out.add(TextButton(
          key: const Key('askodoxTripPayFee'),
          onPressed: () => launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication),
          child: Text(askodoxWords(te, 'UPI లో ఇవ్వు', 'Pay by UPI')),
        ));
      }
    }
    return out;
  }

  Widget _warnBox(Key key, List<Widget> children) => Container(
        key: key,
        margin: const EdgeInsets.only(top: 6),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: AskodoxLook.warnBg, borderRadius: BorderRadius.circular(14)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );

  /// The driver ended the ride, but not where it was going (or nobody can tell): the passenger's word counts.
  List<Widget> _endAsk(Map<String, Object?> card, String id, AskodoxPosRepository repo) {
    final ask = askodoxTripEndAsk(card);
    if (ask.isEmpty) return const [];
    final inside = ask == 'in';
    final big = TextStyle(fontWeight: FontWeight.w900, fontSize: 17, color: AskodoxLook.warnText);
    return [
      _warnBox(const Key('askodoxRideEnd'), [
        Text(inside ? askodoxWords(te, 'మీరు ఇంకా బండిలోనే ఉన్నారు', 'You are still in the vehicle')
            : askodoxWords(te, 'మీరు దిగారా?', 'Did you get down?'), style: big),
        const SizedBox(height: 4),
        Text(
            inside
                ? askodoxWords(te, 'ప్రమాదం అనిపిస్తే ఇప్పుడే కింద SOS నొక్కి 112 కి కాల్ చేయండి. ASKODOX కి కూడా తెలుస్తుంది, కానీ మేము 24 గంటలూ చూడలేం.',
                    'If you feel in danger press SOS below now and call 112. ASKODOX is told too, but we do not watch 24 hours.')
                : askodoxWords(te, 'డ్రైవర్ రైడ్ ముగించారు.', 'The driver ended the ride.'),
            style: TextStyle(color: AskodoxLook.warnText)),
        const SizedBox(height: 8),
        FilledButton(
          key: const Key('askodoxRideEndOut'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: _busy ? null : () => _act(() => repo.dispatchEnded(id, 'out', te: te)),
          child: Text(askodoxWords(te, 'దిగాను', 'I got down')),
        ),
        if (!inside)
          TextButton(
            key: const Key('askodoxRideEndIn'),
            style: TextButton.styleFrom(minimumSize: const Size.fromHeight(52), foregroundColor: AskodoxLook.bad),
            onPressed: _busy ? null : () => _act(() => repo.dispatchEnded(id, 'in', te: te)),
            child: Text(askodoxWords(te, 'ఇంకా బండిలోనే ఉన్నాను', 'I am still in the vehicle')),
          ),
      ]),
    ];
  }

  /// At night, or when this phone is about to stop: offered once, never sent by itself.
  List<Widget> _offerHome(Map<String, Object?> card, String id, AskodoxPosRepository repo) {
    final left = _runsOut;
    final offer = askodoxShareOffer(card, left);
    if (offer.isEmpty) return const [];
    return [
      _warnBox(const Key('askodoxRideOffer'), [
        Text(
            offer == 'battery'
                ? (te ? 'మీ ఫోన్ ఛార్జ్ $left% ఉంది. ఈ రైడ్ ఇంట్లో వాళ్ళకి పంపమంటారా?'
                    : askodoxFill('Your phone has {0}% left. Send this ride to your family?', [left]))
                : askodoxWords(te, 'రాత్రి ప్రయాణం. ఈ రైడ్ ఇంట్లో వాళ్ళకి పంపమంటారా?', 'A ride at night. Send it to your family?'),
            style: TextStyle(fontWeight: FontWeight.w900, color: AskodoxLook.warnText)),
        if (offer == 'battery') ...[
          const SizedBox(height: 4),
          Text(
              askodoxWords(te, 'మీ ఫోన్ ఆగినా, డ్రైవర్ ఫోన్ నుంచి వచ్చిన చివరి చోటు వాళ్ళకి కనిపిస్తుంది.',
                  'Even if your phone stops, they see the last place that came from the driver\'s phone.'),
              style: TextStyle(color: AskodoxLook.warnText)),
        ],
        const SizedBox(height: 8),
        AskodoxYesNoStop(
          keyPrefix: 'askodoxRideOffer',
          yesLabel: askodoxWords(te, 'పంపు', 'Send'),
          noLabel: askodoxWords(te, 'అవసరం లేదు', 'Not needed'),
          noEdit: true,
          busy: _busy,
          onEdit: null,
          onYes: () => _shareRide(repo, id),
          onNo: () => _act(() => repo.dispatchNoShare(id, te: te)),
        ),
      ]),
    ];
  }

  List<Widget> _nobody(Map<String, Object?> card) {
    final apps = [for (final a in (card['outside'] as List? ?? const [])) if (a is Map) Map<String, Object?>.from(a)];
    final invite = (card['invite'] as Map?) ?? const {};
    return [
      Text('${card['honest'] ?? ''}', key: const Key('askodoxTripNobody'), style: const TextStyle(fontWeight: FontWeight.w700)),
      if (apps.isNotEmpty) ...[
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final a in apps)
            OutlinedButton(
              key: ValueKey('askodoxOutsideApp-${a['id']}'),
              onPressed: () => askodoxOpenOutsideApp(ref, a, kind: '${card['trip_kind'] ?? ''}', area: '${card['area'] ?? ''}'),
              child: Text('${a['name']}${a['route_filled'] == true ? (askodoxWords(te, ' (దారి నింపి)', ' (route filled)')) : ''}'),
            ),
        ]),
      ],
      if (invite.isNotEmpty) ...[
        const SizedBox(height: 10),
        Text('${invite['ask_line'] ?? ''}', style: TextStyle(color: AskodoxLook.muted)),
        TextButton.icon(
          key: const Key('askodoxTripInviteShare'),
          icon: Icon(Icons.share, color: AskodoxLook.accentText),
          label: Text(askodoxWords(te, 'జాయిన్ లింక్ పంపండి', 'Send the join link')),
          onPressed: () {
            unawaited(ref.read(askodoxPosRepositoryProvider).dispatchOutsideTap('invite',
                kind: '${card['trip_kind'] ?? ''}', area: '${card['area'] ?? ''}').then((_) {}, onError: (_) {}));
            askodoxShareText('${invite['share_text'] ?? ''}');
          },
        ),
      ],
    ];
  }

  Widget _bigButton(String label, VoidCallback onTap, {required String key}) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: SizedBox(
          height: 56,
          child: FilledButton(
            key: Key(key),
            style: FilledButton.styleFrom(
                backgroundColor: AskodoxLook.accent,
                foregroundColor: AskodoxLook.onAccent,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            onPressed: _busy ? null : onTap,
            child: Text(label, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          ),
        ),
      );
}

/// Why the ride is cancelled, once a driver has accepted: one sheet, the fee said on it. "The driver asked me to" gets one plain warning first
/// (the same vehicle without the ride = nobody at home sees it). Returns not_needed | late | driver_asked | keep.
class _WhyCancel extends StatefulWidget {
  const _WhyCancel({required this.te, required this.fee});
  final bool te;
  final int fee;

  @override
  State<_WhyCancel> createState() => _WhyCancelState();
}

class _WhyCancelState extends State<_WhyCancel> {
  bool _driver = false;

  Widget _choice(String key, String label, VoidCallback onTap, {bool main = false}) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: main
            ? FilledButton(
                key: Key('askodoxTripWhy-$key'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                onPressed: onTap,
                child: Text(label, textAlign: TextAlign.center))
            : OutlinedButton(
                key: Key('askodoxTripWhy-$key'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                onPressed: onTap,
                child: Text(label, textAlign: TextAlign.center)),
      );

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    void end(String why) => Navigator.pop(context, why);
    final keep = askodoxWords(te, 'వద్దు, రైడ్ ఉంచు', 'No, keep the ride');
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(_driver ? askodoxWords(te, 'రద్దు చేశాక ఈ బండి ఎక్కకండి', 'After cancelling, do not get into this vehicle')
              : askodoxWords(te, 'ఎందుకు రద్దు చేస్తున్నారు?', 'Why are you cancelling?'),
              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18)),
          if (_driver) ...[
            const SizedBox(height: 6),
            Text(askodoxWords(te, 'రద్దు చేస్తే ఆ ప్రయాణం ఇంట్లో వాళ్ళకి కనిపించదు. ప్రమాదం అనిపిస్తే 112 కి ఎప్పుడైనా కాల్ చేయండి.',
                'Once cancelled, your family cannot see that journey. If you feel in danger call 112 at any time.')),
            _choice('keep', askodoxWords(te, 'రైడ్ ఉంచు', 'Keep the ride'), () => end('keep'), main: true),
            _choice('driverYes', askodoxWords(te, 'రద్దు చేయి', 'Cancel'), () => end('driver_asked')),
          ] else ...[
            if (widget.fee > 0) ...[
              const SizedBox(height: 6),
              Text(te ? 'డ్రైవర్ బయలుదేరారు. మీ అంతట మీరు రద్దు చేస్తే ₹${widget.fee} డ్రైవర్‌కి ఇవ్వాలి.'
                  : askodoxFill('The driver has already started. If you cancel yourself, ₹{0} goes to the driver.', [widget.fee]),
                  key: const Key('askodoxTripWhyFee')),
            ],
            _choice('not_needed', askodoxWords(te, 'ఇక అవసరం లేదు', 'Not needed any more'), () => end('not_needed')),
            _choice('late', askodoxWords(te, 'ఆలస్యం అవుతోంది', 'It is taking too long'), () => end('late')),
            _choice('driver_asked', askodoxWords(te, 'డ్రైవర్ రద్దు చేయమన్నారు', 'The driver asked me to cancel'),
                () => setState(() => _driver = true)),
            _choice('keep', keep, () => end('keep'), main: true),
          ],
        ]),
      ),
    );
  }
}
