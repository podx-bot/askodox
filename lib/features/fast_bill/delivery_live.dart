import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:podx/shared/maps/askodox_map.dart';
import 'package:podx/shared/maps/place_row.dart' show askodoxWithoutNumbers;
import 'package:url_launcher/url_launcher.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/net/shop_changes_watch.dart';
import '../../core/providers/backend_providers.dart' show askodoxSignedApiProvider;
import '../growth/data/growth_repository.dart' show AskodoxPlace;
import '../home/presentation/question_mic.dart' show AskodoxQuestionMic;
import '../location/application/location_controller.dart';
import '../location/presentation/map_pin_picker.dart';
import '../pos/data/pos_repository.dart';
import '../pos/domain/pos_money.dart';
import '../pos/presentation/pos_common.dart';
import '../pos/presentation/pos_counter_orders.dart' show askodoxDeliveryOutside, askodoxHearDeliverySaid, askodoxShareDelivery;
import '../shops/domain/shop_pin.dart' show askodoxPinOf;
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

  /// The shop's own pin: a delivery nobody has taken yet carries no map of its own.
  LatLng? shopPin;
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
        final out = await _repo().deskDeliveries(businessId);
        final rows = askodoxPosList(out['deliveries']);
        if (_gone) return;
        shopPin = askodoxLatLngOf(out['shop_pin']) ?? shopPin;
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

  /// "Not now" to "shall I install X?" on this many orders in a row: the 3rd one stops that question for good (it was the
  /// old Stop button).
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

  /// The place shown on the map instead of said; never a needed step.
  Future<void> _placeShown(AskodoxDeliveryLive live, AskodoxJson r) async {
    final te = askodoxPosTe(context), words = '${r['place'] ?? ''}'.trim();
    final drop = askodoxLatLngOf(r['drop']), shop = askodoxLatLngOf(r['shop']) ?? live.shopPin;
    final here = ref.read(locationControllerProvider);
    final place = await AskodoxMapPinPicker.open(context,
        title: askodoxWords(te, 'డెలివరీ ఎక్కడికి?', 'Where does it go?'),
        initial: drop == null ? null : AskodoxPlace(latitude: drop.latitude, longitude: drop.longitude, label: words),
        center: shop != null ? (shop.latitude, shop.longitude) : (here.hasPlace ? (here.centre.latitude, here.centre.longitude) : null));
    if (place == null || !mounted) return;
    unawaited(_do(() => _repo.deskSayPlace(widget.businessId, '${r['order_id']}', words.isEmpty ? askodoxWithoutNumbers(place.label, te) : '',
        lat: place.latitude, lng: place.longitude)));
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

  /// "Another app" to "shall I install X?": ask about the next known delivery app instead (round again after the last).
  void _otherInstall(String id, String app) => setState(() {
        final refused = _refused[id] ??= {};
        refused.add(app);
        if (askodoxDeliveryAppsKnown.every((a) => refused.contains(a.id))) {
          refused.removeAll([for (final a in askodoxDeliveryAppsKnown) a.id]);
        }
      });

  /// "Not now" to the install question: not for this order; the 3rd one stops asking it.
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
    // The new look: a calm card (teal for "on the way", amber only when nobody took it), never a loud green or teal block.
    final calm = AskodoxLook.fresh && !nobody;
    final back = nobody ? AskodoxLook.warnBg : (calm ? AskodoxLook.saidTint : (done ? AskodoxLook.good : AskodoxLook.accentText));
    final ink = nobody ? AskodoxLook.warnText : (calm ? AskodoxLook.text : AskodoxLook.sheet);
    final token = askodoxPosInt(r['token']);
    final phone = '${r['rider_phone'] ?? ''}';
    final place = '${r['place'] ?? ''}';
    final left = askodoxPosInt(r['seconds_left']);
    final gone = _outside[id];
    final apps = ref.watch(askodoxDeliveryAppsProvider);
    final refused = _refused[id] ?? const <String>{};
    final first = nobody && gone == null ? apps.ask(refused) : null;
    // the install question goes round the known apps ("Another app")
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
                        if (token > 0) te ? 'టోకెన్ $token' : askodoxFill('Token {0}', [token]),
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
                  value: v, minHeight: 5, color: calm ? AskodoxLook.accent : AskodoxLook.sheet, backgroundColor: calm ? AskodoxLook.line : AskodoxLook.sheet54, borderRadius: BorderRadius.circular(3)),
            ),
          ),
        if (open && !done)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 6, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (widget.roomy && (state == 'given' || state == 'picked') && (r['drop'] is Map || r['rider_at'] is Map))
                Padding(padding: const EdgeInsets.only(right: 8, bottom: 2), child: AskodoxDeliveryMap(row: r)),
              if (r['drop_guess'] == true)
                Text(askodoxWords(te, 'చోటు సుమారుగా ఇక్కడ. సరిగ్గా తెలిస్తే మ్యాప్‌లో చూపించండి.', 'The place is about here. Show it on the map if you know it.'),
                    key: Key('askodoxDeliveryAbout-$id'), style: TextStyle(fontSize: 14, height: 1.3, fontWeight: FontWeight.w700, color: ink)),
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
                  // install question: yes / another app / not now (the 3rd one = never asked again)
                  if (apps.none) act('askodoxDeliveryEdit', askodoxWords(te, 'వేరే యాప్', 'Another app'), () => _otherInstall(id, ask.id)),
                  act('askodoxDeliveryNo', apps.none ? askodoxWords(te, 'ఇప్పుడు వద్దు', 'Not now') : askodoxWords(te, 'కాదు', 'No'), () {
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
                act('askodoxDeliveryPin', askodoxWords(te, 'మ్యాప్‌లో చూపించు', 'Show on the map'), () => unawaited(_placeShown(live, r)),
                    icon: Icons.map_outlined),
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

/// A {lat, lng} of the server as a place, or null.
LatLng? askodoxLatLngOf(Object? p) => p is Map ? askodoxPinOf(p['lat'], p['lng']) : null;

/// Shop, the customer's place and the delivery person moving between them (their own phone's point, only on this trip).
class AskodoxDeliveryMap extends StatelessWidget {
  const AskodoxDeliveryMap({super.key, required this.row, this.height = 112});
  final AskodoxJson row;

  /// null = as high as the place it is given.
  final double? height;

  @override
  Widget build(BuildContext context) {
    final shop = askodoxLatLngOf(row['shop']), drop = askodoxLatLngOf(row['drop']), rider = askodoxLatLngOf(row['rider_at']);
    final points = [if (shop != null) shop, if (drop != null) drop, if (rider != null) rider];
    if (points.isEmpty) return const SizedBox.shrink();
    return ClipRRect(
      borderRadius: BorderRadius.circular(height == null ? 0 : 14),
      child: SizedBox(
        height: height,
        child: AskodoxMap(
          key: ValueKey('askodoxDeliveryMap-${row['order_id']}-${shop != null}-$drop-${rider != null}'),
          moves: true,
          padding: 22,
          line: [if (shop != null && drop != null) ...[shop, drop]],
          lineColour: AskodoxLook.accent,
          marks: [
            if (shop != null) AskodoxMapMark(shop, AskodoxLook.accentText, icon: Icons.trip_origin),
            if (drop != null) AskodoxMapMark(drop, AskodoxLook.accent, icon: Icons.location_on),
            if (rider != null) AskodoxMapMark(rider, AskodoxLook.text, icon: Icons.two_wheeler, glides: true),
          ],
        ),
      ),
    );
  }
}

/// The buyer's own delivery on the map (owner 2026-12-27): [live] is there only while a person has the goods or goes for
/// them. No recent point = no mark of the person, and the line says so.
class AskodoxComingMap extends StatelessWidget {
  const AskodoxComingMap({super.key, required this.orderId, required this.live, required this.te});
  final String orderId;
  final AskodoxJson live;
  final bool te;

  static bool shows(AskodoxJson live) =>
      const ['given', 'picked'].contains('${live['state']}') && (askodoxLatLngOf(live['drop']) ?? askodoxLatLngOf(live['rider_at'])) != null;

  @override
  Widget build(BuildContext context) {
    final minutes = askodoxPosInt(live['minutes']);
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(
          [
            live['state'] == 'picked'
                ? askodoxWords(te, 'మీ దగ్గరికి తెస్తున్నారు', 'On the way to you')
                : askodoxWords(te, 'మీ ఆర్డర్ తీసుకోవడానికి వెళ్తున్నారు', 'Going to pick up your order'),
            if (minutes > 0) te ? 'సుమారు $minutes నిమిషాలు' : askodoxFill('about {0} min', [minutes]),
            if (askodoxLatLngOf(live['rider_at']) == null)
              askodoxWords(te, 'వాళ్ళు ఎక్కడ ఉన్నారో ఇప్పుడు కనబడటం లేదు', 'where they are is not known right now'),
          ].join(' · '),
          key: Key('askodoxComingLine-$orderId'),
          style: TextStyle(fontSize: 15, height: 1.35, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
      const SizedBox(height: 6),
      AskodoxDeliveryMap(row: {...live, 'order_id': orderId}),
    ]);
  }
}

/// The shop's place on the buyer's order ({address, lat, lng}); null when there is neither a pin nor an address. The way is
/// asked only while the goods still wait at the shop, and never of somebody who ordered from its own table.
({LatLng? pin, String words})? askodoxShopToGo(AskodoxJson order) {
  if (order['kind'] == 'delivery' || order['source'] == 'table_qr') return null;
  if (const ['', 'handed', 'served', 'delivered', 'done', 'rejected', 'cancelled'].contains('${order['stage'] ?? ''}')) return null;
  final shop = askodoxPosMap(order['shop_place']);
  final pin = askodoxPinOf(shop['lat'], shop['lng']), address = '${shop['address'] ?? ''}'.trim();
  if (pin == null && address.isEmpty) return null;
  return (pin: pin, words: ['${order['business_name'] ?? ''}'.trim(), address].where((w) => w.isNotEmpty).join(', '));
}
