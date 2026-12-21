import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/net/shop_changes_watch.dart';
import '../../core/providers/backend_providers.dart' show askodoxSignedApiProvider;
import '../home/presentation/question_mic.dart' show AskodoxQuestionMic;
import '../pos/data/pos_repository.dart';
import '../pos/domain/pos_money.dart';
import '../pos/presentation/pos_common.dart';
import '../pos/presentation/pos_counter_orders.dart' show askodoxDeliveryOutside, askodoxHearDeliverySaid, askodoxShareDelivery;
import 'delivery_apps.dart';
import 'delivery_live_logic.dart';
import 'fast_bill_desk.dart';
import 'money_said.dart';
import '../../core/i18n/app_words.dart';

/// The deliveries of one shop going on now (owner 2026-12-17: the cashier sends it with two taps and goes on billing; the
/// card and the voice say the rest). Asks the server every few seconds only while a delivery is open.
class AskodoxDeliveryLive extends ChangeNotifier {
  AskodoxDeliveryLive(this._repo, this.businessId, {this.say, this.apps, AskodoxShopWatch Function(Future<void> Function() onChange)? watch}) {
    _watch = watch?.call(load)?..start();
    unawaited(load());
  }

  final AskodoxPosRepository Function() _repo;
  final String businessId;
  final AskodoxCounterSay? say;

  /// The outside apps on this phone, for the question when nobody is free.
  final AskodoxDeliveryApps Function()? apps;
  AskodoxShopWatch? _watch;

  List<AskodoxJson> _all = const [];
  final _closed = <String>{};

  /// State + person of each delivery the last time we looked; null = never looked.
  Map<String, String>? _was;
  Timer? _next;
  bool _loading = false, _again = false, _gone = false, _off = false;

  List<AskodoxJson> get rows => [for (final r in _all) if (!_closed.contains('${r['order_id']}')) r];

  /// How many are with a delivery person now.
  int get out => _all.where((r) => r['state'] == 'given' || r['state'] == 'picked').length;

  bool has(String orderId) => _all.any((r) => '${r['order_id']}' == orderId);

  void close(String orderId) {
    _closed.add(orderId);
    notifyListeners();
  }

  Future<void> load() async {
    if (_gone || _off) return;
    if (_loading) {
      _again = true;
      return;
    }
    _loading = true;
    _next?.cancel();
    try {
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.paused) {
        final rows = askodoxPosList((await _repo().deskDeliveries(businessId))['deliveries']);
        if (_gone) return;
        _told(rows);
        _all = rows;
        _closed.retainWhere((id) => rows.any((r) => '${r['order_id']}' == id));
        notifyListeners();
      }
    } on AskodoxPosException catch (e) {
      if (!e.retryable && e.kind != 'sign_in') _off = true; // an older server, or not for this person
    } catch (_) {
    } finally {
      _loading = false;
    }
    if (_gone || _off) return;
    if (_again) {
      _again = false;
      return load();
    }
    if (_all.isNotEmpty) {
      _next = Timer(Duration(seconds: _all.any((r) => r['state'] == 'asking') ? 4 : 8), () => unawaited(load()));
    }
  }

  void _told(List<AskodoxJson> rows) {
    final before = _was;
    _was = {for (final r in rows) '${r['order_id']}': askodoxDeliveryMark(r)};
    if (before == null) return; // the page was just opened: what happened earlier is seen, not said
    final news = [for (final r in rows) if (before['${r['order_id']}'] != askodoxDeliveryMark(r)) (before['${r['order_id']}'], r)];
    if (!news.any((n) => askodoxDeliverySaid(n.$1, n.$2, 'en') != null)) return; // nothing to say never cuts another voice
    final outside = apps?.call(), ask = outside?.ask();
    say?.call((language) => [
          for (final (was, r) in news)
            if (askodoxDeliverySaid(was, r, language, outside: ask?.name ?? '', install: outside?.none ?? false) case final String line) line,
        ].join('. '));
  }

  @override
  void dispose() {
    _gone = true;
    _next?.cancel();
    _watch?.stop();
    super.dispose();
  }
}

final askodoxDeliveryLiveProvider = ChangeNotifierProvider.autoDispose.family<AskodoxDeliveryLive, String>((ref, businessId) {
  ref.listen(askodoxDeliveryAppsProvider, (_, __) {}); // known before the question is asked
  final live = AskodoxDeliveryLive(() => ref.read(askodoxPosRepositoryProvider), businessId,
      say: ref.read(askodoxCounterSayProvider),
      apps: () => ref.read(askodoxDeliveryAppsProvider),
      watch: AskodoxShopWatch.live
          ? (onChange) => AskodoxShopWatch(businessId: businessId, ask: askodoxShopAsk(ref.read(askodoxSignedApiProvider)), onChange: onChange)
          : null);
  final seen = <String>{};
  ref.listen<AskodoxFastBillDesk>(askodoxFastBillDeskProvider(businessId), (_, desk) {
    final bill = desk.current;
    if (bill?.kind == 'delivery' && bill?.stage == AskodoxFastStage.saved && seen.add(bill!.txn)) unawaited(live.load());
  });
  return live;
});

/// The live cards on the counter page. One is open (the newest, or the one that needs an answer); the rest are one line.
class AskodoxDeliveryLiveCards extends ConsumerStatefulWidget {
  const AskodoxDeliveryLiveCards({super.key, required this.businessId, this.roomy = true});
  final String businessId;

  /// The bill is empty: the open card may show its map and buttons. A bill being made keeps the tiles.
  final bool roomy;

  @override
  ConsumerState<AskodoxDeliveryLiveCards> createState() => _AskodoxDeliveryLiveCardsState();
}

class _AskodoxDeliveryLiveCardsState extends ConsumerState<AskodoxDeliveryLiveCards> with WidgetsBindingObserver {
  /// null = chosen by itself; '' = all folded.
  String? _open;
  bool _busy = false;

  /// The outside app opened for an order: "is it booked there?".
  final _outside = <String, AskodoxDeliveryApp>{};

  /// The apps the person said no to, per order.
  final _refused = <String, Set<String>>{};

  /// కాదు to "shall I install X?" on this many orders in a row: the 3rd one stops that question for good (it was the
  /// old Stop button; owner 2026-12-20: no ఆపు, the three answers are అవును / సరిచెయ్యి / కాదు).
  int _installNos = 0;

  /// The order whose app was just opened: asked aloud once, when the person is back.
  String? _left;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !mounted) return;
    unawaited(ref.read(askodoxDeliveryAppsProvider.notifier).look());
    final app = _outside[_left];
    _left = null;
    if (app != null) ref.read(askodoxCounterSayProvider)((language) => askodoxOutsideBooked(app.name, language));
  }

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  Future<void> _do(Future<Object?> Function() work) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await work();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(askodoxPosTe(context)));
    } catch (_) {
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (mounted) await ref.read(askodoxDeliveryLiveProvider(widget.businessId)).load();
  }

  void _placeSaid(AskodoxJson r, String said) {
    final heard = askodoxHearDeliverySaid(said);
    if (heard.place.length < 2 && heard.phone.isEmpty) {
      askodoxPosSnack(context, askodoxPosTe(context) ? 'వినబడలేదు. మళ్ళీ చెప్పండి.' : 'Not heard. Say it again.');
      return;
    }
    unawaited(_do(() => _repo.deskSayPlace(widget.businessId, '${r['order_id']}', heard.place, phone: heard.phone)));
  }

  Future<void> _openApp(AskodoxJson r, AskodoxDeliveryApp app, {bool install = false}) async {
    final id = '${r['order_id']}';
    if (!install) {
      setState(() => _outside[id] = app);
      _left = id;
    }
    await askodoxDeliveryOutside(context, ref, app.id, app.package, install ? const [] : [r['place'], r['customer_phone']]);
  }

  void _no(String id, String app) => setState(() {
        _outside.remove(id);
        (_refused[id] ??= {}).add(app);
      });

  /// సరిచెయ్యి to "shall I install X?": ask about the next known delivery app instead (round again after the last).
  void _otherInstall(String id, String app) => setState(() {
        final refused = _refused[id] ??= {};
        refused.add(app);
        if (askodoxDeliveryAppsKnown.every((a) => refused.contains(a.id))) {
          refused.removeAll([for (final a in askodoxDeliveryAppsKnown) a.id]);
        }
      });

  /// కాదు to the install question: not for this order; the 3rd such కాదు stops asking it.
  void _noInstall(String id) {
    _no(id, 'install');
    if (++_installNos >= 3) ref.read(askodoxDeliveryAppsProvider.notifier).stopInstall();
  }

  @override
  Widget build(BuildContext context) {
    final live = ref.watch(askodoxDeliveryLiveProvider(widget.businessId));
    final rows = live.rows;
    if (rows.isEmpty) return const SizedBox.shrink();
    final nobody = rows.where((r) => r['state'] == 'nobody').firstOrNull;
    final chosen = rows.any((r) => '${r['order_id']}' == _open) || _open == '' ? _open : null;
    final open = chosen ?? (nobody != null ? '${nobody['order_id']}' : (widget.roomy ? '${rows.first['order_id']}' : ''));
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * (widget.roomy || nobody != null ? 0.32 : 0.16)),
      child: SingleChildScrollView(
        key: const Key('askodoxDeliveryLive'),
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final r in rows) _card(live, r, open == '${r['order_id']}'),
        ]),
      ),
    );
  }

  Widget _card(AskodoxDeliveryLive live, AskodoxJson r, bool open) {
    final te = askodoxPosTe(context);
    final id = '${r['order_id']}';
    final state = '${r['state']}';
    final done = state == 'done', nobody = state == 'nobody';
    final back = nobody ? AskodoxLook.warnBg : (done ? AskodoxLook.good : AskodoxLook.accentText);
    final ink = nobody ? AskodoxLook.warnText : AskodoxLook.sheet;
    final token = askodoxPosInt(r['token']);
    final phone = '${r['rider_phone'] ?? ''}';
    final place = '${r['place'] ?? ''}';
    final left = askodoxPosInt(r['seconds_left']);
    final gone = _outside[id];
    final apps = ref.watch(askodoxDeliveryAppsProvider);
    final refused = _refused[id] ?? const <String>{};
    final first = nobody && gone == null ? apps.ask(refused) : null;
    // the install question goes round the known apps (సరిచెయ్యి = another app)
    final ask = first != null && apps.none ? askodoxDeliveryAppsKnown.where((a) => !refused.contains(a.id)).firstOrNull ?? first : first;
    final others = nobody && !apps.none ? [for (final a in apps.open) if (a.id != ask?.id && a.id != gone?.id) a] : const <AskodoxDeliveryApp>[];
    final question = gone != null ? askodoxOutsideBooked(gone.name, te ? 'te' : 'en') : (ask == null ? '' : askodoxOutsideAsk(ask.name, te ? 'te' : 'en', install: apps.none));
    Widget act(String key, String label, VoidCallback onTap, {IconData? icon, bool main = false}) => Padding(
          padding: const EdgeInsets.only(right: 8, top: 6),
          child: FilledButton(
            key: Key('$key-$id'),
            style: FilledButton.styleFrom(
                minimumSize: const Size(0, 46),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                backgroundColor: main ? AskodoxLook.accent : AskodoxLook.sheet,
                foregroundColor: main ? AskodoxLook.onAccent : AskodoxLook.text),
            onPressed: _busy ? null : onTap,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (icon != null) ...[Icon(icon, size: 19), const SizedBox(width: 6)],
              Text(label, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
            ]),
          ),
        );
    return Container(
      key: Key('askodoxDeliveryCard-$id'),
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(color: back, borderRadius: BorderRadius.circular(18)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: InkWell(
              key: Key('askodoxDeliveryOpen-$id'),
              onTap: () => setState(() => _open = open ? '' : id),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 9, 4, 9),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(askodoxDeliveryLine(r, te),
                      key: Key('askodoxDeliveryLine-$id'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 17, height: 1.3, fontWeight: FontWeight.w900, color: ink)),
                  Text(
                      [
                        if (token > 0) te ? 'టోకెన్ $token' : 'Token $token',
                        askodoxPaise(askodoxPosInt(r['total_paise'])).replaceFirst(RegExp(r'\.00$'), ''),
                        askodoxDeliveryMoney(r, te),
                        if (place.isNotEmpty) place,
                      ].join(' · '),
                      maxLines: open ? 3 : 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, height: 1.3, fontWeight: FontWeight.w700, color: ink)),
                ]),
              ),
            ),
          ),
          if (phone.isNotEmpty)
            IconButton(
              key: Key('askodoxDeliveryCall-$id'),
              tooltip: askodoxWords(te, 'కాల్', 'Call'),
              onPressed: () => unawaited(launchUrl(Uri.parse('tel:$phone'))),
              icon: Icon(Icons.call, color: ink),
            ),
          if (done || nobody)
            IconButton(
              key: Key('askodoxDeliveryClose-$id'),
              tooltip: askodoxWords(te, 'మూసేయి', 'Close'),
              onPressed: () => live.close(id),
              icon: Icon(Icons.close, color: ink),
            ),
        ]),
        if (state == 'asking' && left > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
            child: TweenAnimationBuilder<double>(
              key: ValueKey('askodoxDeliveryAsk-$id-${askodoxDeliveryMark(r)}'),
              tween: Tween(begin: (left / 20).clamp(0.0, 1.0), end: 0),
              duration: Duration(seconds: left),
              builder: (_, v, __) => LinearProgressIndicator(
                  value: v, minHeight: 5, color: AskodoxLook.sheet, backgroundColor: AskodoxLook.sheet54, borderRadius: BorderRadius.circular(3)),
            ),
          ),
        if (open && !done)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 6, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (widget.roomy && (state == 'given' || state == 'picked') && (r['drop'] is Map || r['rider_at'] is Map))
                Padding(padding: const EdgeInsets.only(right: 8, bottom: 2), child: AskodoxDeliveryMap(row: r)),
              if (nobody && question.isNotEmpty)
                Text(question,
                    key: Key('askodoxDeliveryQuestion-$id'),
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: ink)),
              Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
                if (nobody && gone != null) ...[
                  act('askodoxDeliveryYes', askodoxWords(te, 'అవును', 'Yes'), () {
                    ref.read(askodoxDeliveryAppsProvider.notifier).booked(gone.id);
                    unawaited(_do(() => _repo.deskAdvance(widget.businessId, id, 'out_for_delivery', assignee: gone.name)));
                  }, main: true),
                  act('askodoxDeliveryNo', askodoxWords(te, 'కాదు', 'No'), () => _no(id, gone.id)),
                ],
                if (ask != null) ...[
                  act('askodoxDeliveryYes', askodoxWords(te, 'అవును', 'Yes'), () => unawaited(_openApp(r, ask, install: apps.none)), main: true),
                  // install question: అవును / సరిచెయ్యి (another app) / కాదు (not now; the 3rd no = never asked again)
                  if (apps.none) act('askodoxDeliveryEdit', askodoxWords(te, 'సరిచెయ్యి', 'Change'), () => _otherInstall(id, ask.id)),
                  act('askodoxDeliveryNo', askodoxWords(te, 'కాదు', 'No'), () {
                    if (apps.none) {
                      _noInstall(id);
                    } else {
                      _no(id, ask.id);
                    }
                  }),
                ],
                if (nobody)
                  act('askodoxDeliveryAskAgain', askodoxWords(te, 'మళ్ళీ అడుగు', 'Ask again'), () {
                    _refused.remove(id);
                    _outside.remove(id);
                    unawaited(_do(() => _repo.deskRide(widget.businessId, id)));
                  }, main: ask == null && gone == null),
              ]),
              if (others.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(apps.found == null ? (askodoxWords(te, 'వేరే యాప్', 'Another app')) : (askodoxWords(te, 'మీ ఫోన్‌లో ఇవి కూడా ఉన్నాయి', 'Also on your phone')),
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: ink)),
                ),
                Wrap(children: [for (final a in others) act('askodoxDeliveryApp-${a.id}', a.name, () => unawaited(_openApp(r, a)))]),
              ],
              Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
                if (state == 'picked' && phone.isEmpty) // an outside app took it: nobody there taps "delivered"
                  act('askodoxDeliveryGot', askodoxWords(te, 'అందింది', 'Delivered'), () => _do(() => _repo.deskAdvance(widget.businessId, id, 'delivered')), main: true),
                Padding(
                  padding: const EdgeInsets.only(right: 8, top: 6),
                  child: Material(
                    color: place.isEmpty && !nobody ? AskodoxLook.accent : AskodoxLook.sheet,
                    borderRadius: BorderRadius.circular(24),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      AskodoxQuestionMic(
                          key: Key('askodoxDeliverySay-$id'), lang: te ? 'te' : 'en', followCentre: false, always: true, onText: (t) => _placeSaid(r, t)),
                      Padding(
                        padding: const EdgeInsets.only(right: 14),
                        child: Text(place.isEmpty ? (askodoxWords(te, 'చోటు చెప్పు', 'Say the place')) : (askodoxWords(te, 'చోటు మార్చు', 'Change the place')),
                            style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: place.isEmpty && !nobody ? AskodoxLook.onAccent : AskodoxLook.text)),
                      ),
                    ]),
                  ),
                ),
                if ('${r['share_text'] ?? ''}'.isNotEmpty)
                  act('askodoxDeliveryShare', askodoxWords(te, 'కస్టమర్‌కి లింక్', 'Link to customer'),
                      () => _do(() => askodoxShareDelivery(ref, widget.businessId,
                          text: '${r['share_text']}', phone: '${r['customer_phone'] ?? ''}', jobId: '${r['job_id']}', label: '#${r['order_no']}')),
                      icon: Icons.share_outlined),
              ]),
            ]),
          ),
      ]),
    );
  }
}

/// Shop, the customer's place and the delivery person moving between them (their own phone's point, only on this trip).
class AskodoxDeliveryMap extends StatelessWidget {
  const AskodoxDeliveryMap({super.key, required this.row});
  final AskodoxJson row;

  static LatLng? _at(Object? p) =>
      p is Map && p['lat'] is num && p['lng'] is num ? LatLng((p['lat'] as num).toDouble(), (p['lng'] as num).toDouble()) : null;

  @override
  Widget build(BuildContext context) {
    final shop = _at(row['shop']), drop = _at(row['drop']), rider = _at(row['rider_at']);
    final points = [if (shop != null) shop, if (drop != null) drop, if (rider != null) rider];
    if (points.isEmpty) return const SizedBox.shrink();
    Marker mark(LatLng p, IconData icon, Color colour) => Marker(point: p, width: 34, height: 34, child: Icon(icon, color: colour, size: 30));
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        height: 112,
        child: FlutterMap(
          key: ValueKey('askodoxDeliveryMap-${row['order_id']}-${shop != null}-$drop-${rider != null}'),
          options: MapOptions(
            initialCameraFit: CameraFit.bounds(
                bounds: LatLngBounds.fromPoints(points.length == 1 ? [points.first, points.first] : points),
                padding: const EdgeInsets.all(22),
                maxZoom: 16),
            interactionOptions: const InteractionOptions(flags: InteractiveFlag.pinchZoom | InteractiveFlag.drag),
          ),
          children: [
            TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.askodox.askodox'),
            if (shop != null && drop != null)
              PolylineLayer(polylines: [
                Polyline(points: [shop, drop], strokeWidth: 4, color: AskodoxLook.accent),
              ]),
            MarkerLayer(markers: [
              if (shop != null) mark(shop, Icons.trip_origin, AskodoxLook.accentText),
              if (drop != null) mark(drop, Icons.location_on, AskodoxLook.accent),
            ]),
            if (rider != null)
              TweenAnimationBuilder<Offset>(
                tween: Tween(end: Offset(rider.latitude, rider.longitude)),
                duration: const Duration(seconds: 2),
                builder: (_, at, __) => MarkerLayer(markers: [mark(LatLng(at.dx, at.dy), Icons.two_wheeler, AskodoxLook.text)]),
              ),
            // The newer flutter_map marks this deprecated; deps float (no pubspec.lock), so keep it until we pin.
            // ignore: deprecated_member_use
            const RichAttributionWidget(attributions: [TextSourceAttribution('OpenStreetMap contributors')]),
          ],
        ),
      ),
    );
  }
}
