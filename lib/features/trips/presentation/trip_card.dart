import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/net/outbound_clicks.dart';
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
  Timer? _poll;
  bool _busy = false;
  String? _pick;
  int _stars = 0;
  bool _reasonSent = false;

  bool get te => widget.te;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(covariant AskodoxTripCard old) {
    super.didUpdateWidget(old);
    if (old.card != widget.card) _card = widget.card;
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  bool get _finished =>
      _card['nobody'] == true || _card['cancelled'] == true || const {'CONFIRMED'}.contains(_card['status']);

  void _schedule() {
    _poll?.cancel();
    if (_finished) return;
    _poll = Timer.periodic(askodoxTripPollLive, (_) => _refresh());
  }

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
    setState(() => _card = fresh);
    widget.onChanged?.call(fresh);
    if (_finished) _poll?.cancel();
  }

  Future<void> _shareRide(AskodoxPosRepository repo, String id) async {
    try {
      final got = await repo.dispatchShare(id);
      await askodoxShareText('${(te ? got['text_te'] : got['text_en']) ?? ''}');
      _set(await repo.dispatchTrip(id, te: te));
    } on AskodoxPosException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message(te))));
    }
  }

  /// Cancel: the server says first when the driver already started (a small fee to the driver); the person decides.
  Future<void> _cancel(String id) async {
    final repo = ref.read(askodoxPosRepositoryProvider);
    if (_busy) return;
    setState(() => _busy = true);
    try {
      _set(await repo.dispatchCancel(id, te: te));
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
          title: te ? 'రద్దు చేయాలా?' : 'Cancel the trip?',
          text: te
              ? '$said\n\nఅవును = రద్దు చేసి ₹$amount డ్రైవర్‌కి ఇస్తా.\nసరిచెయ్యి = రద్దు వద్దు, డ్రైవర్ కోసం ఆగుతా.\nకాదు = అలాగే ఉంచు.'
              : '$said\n\nYes = cancel and give ₹$amount to the driver.\nChange = keep it, I will wait for the driver.\nNo = leave it as it is.');
      if (answer == 'yes' && mounted) await _act(() => repo.dispatchCancel(id, te: te, acceptFee: true));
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
    final bounds = LatLngBounds.fromPoints(points.length == 1 ? [points.first, points.first] : points);
    Marker mark(LatLng p, IconData icon, Color colour) => Marker(
        point: p, width: 34, height: 34, child: Icon(icon, color: colour, size: 30));
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        height: 170,
        child: FlutterMap(
          key: const Key('askodoxTripMap'),
          options: MapOptions(
            initialCameraFit: CameraFit.bounds(bounds: bounds, padding: const EdgeInsets.all(28), maxZoom: 16),
            interactionOptions: const InteractionOptions(flags: InteractiveFlag.pinchZoom | InteractiveFlag.drag),
          ),
          children: [
            TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.askodox.askodox'),
            if (pickup != null && drop != null)
              PolylineLayer(polylines: [
                Polyline(points: [if (driver != null) driver, pickup, drop], strokeWidth: 4, color: AskodoxLook.accentText),
              ]),
            MarkerLayer(markers: [
              if (pickup != null) mark(pickup, Icons.trip_origin, AskodoxLook.accentText),
              if (drop != null) mark(drop, Icons.location_on, AskodoxLook.accent),
              if (driver != null) mark(driver, Icons.two_wheeler, AskodoxLook.text),
            ]),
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
                  ? 'దగ్గర్లో ఖాళీగా ఉన్నవాళ్ళని ఒక్కొక్కరిగా అడుగుతున్నాం${(d['seconds_left'] ?? 0) is num && (d['seconds_left'] as num) > 0 ? ' · ${d['seconds_left']} సె.' : ''}'
                  : 'Asking free people nearby one by one${(d['seconds_left'] ?? 0) is num && (d['seconds_left'] as num) > 0 ? ' · ${d['seconds_left']} s' : ''}')
              : (askodoxWords(te, 'రేట్లు వచ్చాయి — తక్కువది ఎంచుకున్నాం, మీరు మార్చవచ్చు', 'Quotes in — the lowest is picked, you may change')),
          style: const TextStyle(fontWeight: FontWeight.w700)));
      if (prices != null && quotes.isEmpty) {
        out.add(Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(te ? 'అంచనా ₹${prices['fair']} (కనీసం ₹${prices['minimum']})' : 'Estimate ₹${prices['fair']} (minimum ₹${prices['minimum']})',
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
        out.add(_bigButton(askodoxWords(te, 'ఈయనతో బుక్ చేయి', 'Book with this person'),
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
    if (card['sos'] == true) {
      final check = card['check'] is Map ? Map<String, Object?>.from(card['check'] as Map) : null;
      if (check != null) {
        // Owner 2026-12-22: the ride looked odd (off the line / stopped / no signal). అవును = fine; సరిచెయ్యి = send the
        // ride to family; కాదు = the SOS count.
        out.add(Container(
          key: const Key('askodoxRideCheck'),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: AskodoxLook.warnBg, borderRadius: BorderRadius.circular(14)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(askodoxWords(te, 'అంతా బాగుందా?', 'Is everything okay?'),
                style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17, color: AskodoxLook.warnText)),
            Text(askodoxWords(te, 'సరిచెయ్యి = ఇంట్లో వాళ్ళకి రైడ్ పంపు · కాదు = SOS', 'Change = send the ride to family · No = SOS'),
                style: TextStyle(fontSize: 12, color: AskodoxLook.warnText)),
            const SizedBox(height: 8),
            AskodoxYesNoStop(
              keyPrefix: 'askodoxRideCheck',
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
          const SizedBox(width: 8),
          Expanded(
            child: SizedBox(
              height: 48,
              child: OutlinedButton.icon(
                key: const Key('askodoxRideShare'),
                icon: const Icon(Icons.share),
                label: Text(card['sharing'] == true
                    ? askodoxWords(te, 'మళ్ళీ పంపు', 'Send again')
                    : askodoxWords(te, 'ఇంట్లో వాళ్ళకి పంపు', 'Send to family')),
                onPressed: () => _shareRide(repo, id),
              ),
            ),
          ),
        ]),
      ));
    }
    if (card['rate'] == true && _stars == 0) {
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
            label: Text(te ? r.$2 : r.$3),
            onPressed: () async {
              setState(() => _reasonSent = true);
              try {
                await repo.dispatchRate(id, _stars, reason: r.$1);
              } catch (_) {}
            },
          ),
      ]));
    } else if (_stars > 0) {
      out.add(Text(te ? 'ధన్యవాదాలు ★$_stars' : 'Thank you ★$_stars'));
    }
    if (card['cancellable'] == true) {
      final fee = (card['cancel_fee'] as num?)?.toInt() ?? 0;
      out.add(Align(
        alignment: Alignment.centerRight,
        child: TextButton(
          key: const Key('askodoxTripCancel'),
          onPressed: _busy ? null : () => _cancel(id),
          child: Text(fee > 0
              ? (te ? 'రద్దు చేయి (డ్రైవర్‌కి ₹$fee)' : 'Cancel (₹$fee to the driver)')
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
              : 'You still owe ₹${owed['amount']} to the driver of an earlier cancelled trip.',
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
