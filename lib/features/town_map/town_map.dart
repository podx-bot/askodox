import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../../core/net/net_quality.dart';
import '../../core/net/outbound_clicks.dart' show askodoxOpenOutside;
import '../../core/net/while_in_front.dart';
import '../../core/providers/backend_providers.dart';
import '../../shared/widgets/askodox_app_bar.dart';
import '../fast_bill/delivery_live.dart';
import '../guide/eye_bar.dart' show AskodoxEyeBarAway;
import '../pos/data/pos_repository.dart';

/// The delivery on the REAL town, drawn like a toy (owner 2027-01-02, docs/designs/toy-town-map): real roads, water and houses;
/// heights, colours and trees are ours. The page (`/api/town-map`) draws, finds the way and counts the minutes on the phone itself:
/// no paid service, and never Google's way or minutes on it (their rules). Whatever stops it -> the map that was there before.

/// Draws the town. [say] = what the page is told (again whenever it changes), [seen] = is it looked at now (else it rests).
typedef AskodoxTownCanvas = Widget Function(Map<String, Object?> say, bool seen, void Function(String event, Map<String, Object?> more) onEvent);

final askodoxTownCanvasProvider = Provider<AskodoxTownCanvas>((ref) {
  final base = ref.watch(appConfigProvider).apiBaseUrl ?? Uri.parse('https://admin.askodox.com');
  return (say, seen, onEvent) => _TownWeb(url: base.resolve('/api/town-map'), say: say, seen: seen, onEvent: onEvent);
});

/// Can this phone draw it? Asked of the phone BEFORE a web view is made: one that runs out of memory takes the app with it.
final askodoxTownFitsProvider = FutureProvider.autoDispose<bool>((ref) async {
  if (kIsWeb || AskodoxNetQuality.instance.lite) return false;
  try {
    final phone = await const MethodChannel('com.askodox.app/device').invokeMethod<Map<Object?, Object?>>('deviceHealth');
    return ((phone?['deviceTotalMb'] as num?) ?? 0) >= 2700 && phone?['lowMemory'] != true;
  } catch (_) {
    return false;
  }
});

/// What the page needs for this [live] part of an order; null = it cannot show that (then today's map does).
Map<String, Object?>? askodoxTownSay(AskodoxJson live, {required bool te, required bool big, double scale = 1}) {
  final shop = askodoxLatLngOf(live['shop']), drop = askodoxLatLngOf(live['drop']), rider = askodoxLatLngOf(live['rider_at']), picked = live['state'] == 'picked';
  if (picked ? drop == null || (shop ?? rider) == null : shop == null || rider == null) return null;
  Map<String, Object?>? at(LatLng? p) => p == null ? null : {'lat': p.latitude, 'lng': p.longitude};
  return {
    'state': picked ? 'picked' : 'given',
    'shop': at(shop),
    'drop': at(drop),
    'rider': rider == null ? null : {...at(rider)!, 'at': '${live['seen_at'] ?? ''}'},
    'busy': live['more_stops'] == true,
    'big': big,
    'scale': scale,
    'words': {'shop': askodoxWords(te, 'షాపు', 'Shop'), 'home': askodoxWords(te, 'మీ చోటు', 'Your place')},
  };
}

/// Where the order is now, in words. [minutes] = the page's own count; 0 = not known.
String askodoxTownLine(AskodoxJson live, bool te, int minutes, {DateTime? now}) {
  final picked = live['state'] == 'picked', seen = DateTime.tryParse('${live['seen_at'] ?? ''}');
  final old = seen == null ? 0 : (now ?? DateTime.now()).difference(seen).inSeconds;
  return [
    picked ? askodoxWords(te, 'మీ దగ్గరికి తెస్తున్నారు', 'On the way to you') : askodoxWords(te, 'మీ ఆర్డర్ తీసుకోవడానికి షాపుకి వెళ్తున్నారు', 'Going to the shop to pick up your order'),
    if (picked && minutes > 0) minutes == 1 ? askodoxWords(te, '1 నిమిషంలో వస్తారు', 'there in 1 minute') : (te ? 'సుమారు $minutes నిమిషాల్లో వస్తారు' : askodoxFill('there in about {0} min', [minutes])),
    if (picked && live['more_stops'] == true)
      askodoxWords(te, 'ఇంకో ఆర్డర్ కూడా ఇవ్వాలి, కొంచెం ఎక్కువ సమయం పట్టొచ్చు', 'there is another order to hand over too, it may take a little longer'),
    if (askodoxLatLngOf(live['rider_at']) == null)
      askodoxWords(te, 'ఇప్పుడు ఎక్కడ ఉన్నారో కనబడటం లేదు', 'where they are is not known right now')
    else if (old > 90)
      te ? '${(old / 60).round()} నిమిషాల క్రితం ఇక్కడ ఉన్నారు' : askodoxFill('last seen here {0} min ago', [(old / 60).round()]),
  ].join(' · ');
}

/// The card on the buyer's own order: the town, and where the goods are in words. [again] asks the server once more (for the
/// whole screen, which lies over this page while this page's own clock stands still); null from it = nothing more to show.
class AskodoxTownCard extends ConsumerStatefulWidget {
  const AskodoxTownCard({super.key, required this.orderId, required this.live, required this.te, required this.again, this.shopPhone = ''});
  final String orderId;
  final AskodoxJson live;
  final bool te;
  final Future<AskodoxJson?> Function() again;
  final String shopPhone;

  @override
  ConsumerState<AskodoxTownCard> createState() => _TownCardState();
}

class _TownCardState extends ConsumerState<AskodoxTownCard> with AutomaticKeepAliveClientMixin {
  bool _ready = false, _failed = false, _big = false;
  int _minutes = 0;
  Timer? _wait;

  @override
  bool get wantKeepAlive => true; // scrolled away it only rests: the town is not fetched and drawn anew

  @override
  void dispose() {
    _wait?.cancel();
    super.dispose();
  }

  void _said(String event, Map<String, Object?> more) {
    if (!mounted) return;
    setState(() {
      if (event == 'ready') {
        _ready = true;
        _wait?.cancel();
      }
      if (event == 'failed') _failed = true;
      if (event == 'minutes') _minutes = (more['n'] as num?)?.toInt() ?? 0;
    });
  }

  Future<void> _open() async {
    setState(() => _big = true); // one town at a time: this one goes while the big one is open
    await Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(
        builder: (_) => AskodoxTownScreen(live: widget.live, te: widget.te, minutes: _minutes, again: widget.again, shopPhone: widget.shopPhone)));
    if (mounted) {
      setState(() {
        _big = _ready = false;
        _wait = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final te = widget.te, fits = ref.watch(askodoxTownFitsProvider).value, letters = MediaQuery.textScalerOf(context).scale(1);
    final say = askodoxTownSay(widget.live, te: te, big: false, scale: letters);
    if (_failed || fits == false || say == null) return AskodoxComingMap(orderId: widget.orderId, live: widget.live, te: te);
    if (fits == true && !_ready) _wait ??= Timer(const Duration(seconds: 14), () => _said('failed', const {})); // a page that died says nothing
    final screen = MediaQuery.sizeOf(context).height, high = (screen * (letters > 1.3 ? .3 : .38)).clamp(190.0, 360.0);
    final line = askodoxTownLine(widget.live, te, _minutes);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(line, key: Key('askodoxComingLine-${widget.orderId}'), style: TextStyle(fontSize: 17, height: 1.4, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: SizedBox(
            height: high,
            child: Stack(fit: StackFit.expand, children: [
              const ColoredBox(color: AskodoxLook.townSand),
              if (fits == true && !_big) ExcludeSemantics(child: IgnorePointer(child: ref.watch(askodoxTownCanvasProvider)(say, TickerMode.valuesOf(context).enabled, _said))),
              if (!_ready)
                Center(
                    child: Text(askodoxWords(te, 'మీ ఊరు గీస్తున్నాం…', 'Drawing your town…'),
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AskodoxLook.townInk))),
              Positioned.fill(child: GestureDetector(behavior: HitTestBehavior.opaque, excludeFromSemantics: true, onTap: _open)),
              Positioned(
                right: 10,
                top: 10,
                child: FilledButton(
                  key: const Key('askodoxTownBig'),
                  style: FilledButton.styleFrom(
                      minimumSize: const Size(48, 48), backgroundColor: AskodoxLook.townInk, foregroundColor: AskodoxLook.townPaper, textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  onPressed: _open,
                  child: Text(askodoxWords(te, 'పెద్దగా చూడు', 'See it big')),
                ),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// The town over the whole screen: turned by a finger, closer with two. It asks the server itself and goes when nothing is left to show.
class AskodoxTownScreen extends ConsumerStatefulWidget {
  const AskodoxTownScreen({super.key, required this.live, required this.te, required this.again, this.minutes = 0, this.shopPhone = ''});
  final AskodoxJson live;
  final bool te;
  final int minutes;
  final Future<AskodoxJson?> Function() again;
  final String shopPhone;

  @override
  ConsumerState<AskodoxTownScreen> createState() => _TownScreenState();
}

class _TownScreenState extends ConsumerState<AskodoxTownScreen> {
  late AskodoxJson _live = widget.live;
  late int _minutes = widget.minutes;
  bool _ready = false, _plain = false, _could = false; // _could: it was drawn here once
  Timer? _wait;
  late final _clock = AskodoxWhileInFront(const Duration(seconds: 8), _ask, page: this);

  @override
  void initState() {
    super.initState();
    AskodoxEyeBarAway.away(this, '/order-desk/track/:oid');
    _clock.start();
    _draws();
  }

  /// A page that died says nothing: after 14 seconds the ordinary map comes.
  void _draws() {
    _wait?.cancel();
    _wait = Timer(const Duration(seconds: 14), () => _said('failed', const {}));
  }

  @override
  void dispose() {
    _wait?.cancel();
    _clock.stop();
    AskodoxEyeBarAway.back(this);
    super.dispose();
  }

  Future<void> _ask() async {
    final AskodoxJson? live;
    try {
      live = await widget.again();
    } catch (_) {
      return; // no net for a moment: what is seen stays
    }
    if (!mounted) return;
    if (live == null) {
      Navigator.of(context).pop(); // delivered: the order's own page says so
      return;
    }
    setState(() => _live = live!);
  }

  void _said(String event, Map<String, Object?> more) {
    if (!mounted) return;
    setState(() {
      if (event == 'ready') {
        _ready = true;
        _wait?.cancel();
      }
      if (event == 'failed') _plain = !(_could = false);
      if (event == 'minutes') _minutes = (more['n'] as num?)?.toInt() ?? 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te, say = askodoxTownSay(_live, te: te, big: true, scale: MediaQuery.textScalerOf(context).scale(1)), plain = _plain || say == null;
    final button = OutlinedButton.styleFrom(minimumSize: const Size(0, 52), textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700));
    return Scaffold(
      key: const Key('askodoxTownScreen'),
      backgroundColor: AskodoxLook.page,
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'డెలివరీ ఎక్కడ ఉంది?', 'Where is my delivery?'))),
      body: SafeArea(
        child: LayoutBuilder(builder: (context, room) => Column(children: [
          Expanded(
            child: Stack(fit: StackFit.expand, children: [
              const ColoredBox(color: AskodoxLook.townSand),
              if (plain)
                AskodoxDeliveryMap(key: const Key('askodoxTownPlain'), row: {..._live, 'order_id': 'big'}, height: null)
              else
                Semantics(
                    label: askodoxWords(te, 'మ్యాప్: షాపు నుంచి మీ దగ్గరికి దారి', 'Map: the way from the shop to you'),
                    child: ref.watch(askodoxTownCanvasProvider)(say, TickerMode.valuesOf(context).enabled, _said)),
              if (!plain && !_ready)
                Center(
                    child: Text(askodoxWords(te, 'మీ ఊరు గీస్తున్నాం…', 'Drawing your town…'),
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AskodoxLook.townInk))),
            ]),
          ),
          Container(
            width: double.infinity,
            color: AskodoxLook.sheet,
            constraints: BoxConstraints(maxHeight: room.maxHeight * .55), // big letters on a small phone: the words scroll, the town stays
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(askodoxTownLine(_live, te, _minutes),
                  key: const Key('askodoxTownLine'), style: TextStyle(fontSize: 20, height: 1.4, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
              if (!plain && room.maxHeight > 420 * MediaQuery.textScalerOf(context).scale(1))
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(askodoxWords(te, 'రోడ్లు నిజమైనవి. ఇళ్ల రంగులు, చెట్లు మనం గీసినవి. వేలితో తిప్పి చూడండి.', 'The roads are real; the colours of the houses and the trees are drawn. Turn it with a finger.'),
                      style: TextStyle(fontSize: 15, height: 1.4, color: AskodoxLook.muted)),
                ),
              const SizedBox(height: 10),
              Wrap(spacing: 10, runSpacing: 8, children: [
                if (!_plain || _could)
                  OutlinedButton(
                      key: const Key('askodoxTownSwap'),
                      style: button,
                      onPressed: () => setState(() {
                            _plain = !_plain;
                            _plain ? _wait?.cancel() : _draws();
                            _could = true;
                            _ready = false;
                          }),
                      child: Text(_plain ? askodoxWords(te, 'బొమ్మ ఊరు', 'Drawn town') : askodoxWords(te, 'మామూలు మ్యాప్', 'Ordinary map'))),
                if (widget.shopPhone.isNotEmpty)
                  OutlinedButton(
                      key: const Key('askodoxTownCall'),
                      style: button,
                      onPressed: () => unawaited(launchUrl(Uri.parse('tel:${widget.shopPhone}')).then((_) {}, onError: (_) {})),
                      child: Text(askodoxWords(te, 'షాప్‌కి కాల్', 'Call the shop'))),
                if (!plain)
                  TextButton(
                      key: const Key('askodoxTownCredit'),
                      onPressed: () => unawaited(askodoxOpenOutside(context, Uri.parse('https://www.openstreetmap.org/copyright'), source: 'order')),
                      child: const Text('© OpenStreetMap', style: TextStyle(fontSize: 13))),
              ]),
            ])),
          ),
        ])),
      ),
    );
  }
}

/// The page in the phone's own web view. Places go in by JavaScript, never in an address.
class _TownWeb extends StatefulWidget {
  const _TownWeb({required this.url, required this.say, required this.seen, required this.onEvent});
  final Uri url;
  final Map<String, Object?> say;
  final bool seen;
  final void Function(String event, Map<String, Object?> more) onEvent;

  @override
  State<_TownWeb> createState() => _TownWebState();
}

class _TownWebState extends State<_TownWeb> {
  late final WebViewController _web;
  bool _here = false;
  String _told = '';

  @override
  void initState() {
    super.initState();
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(AskodoxLook.townSand)
      ..addJavaScriptChannel('AskodoxTown', onMessageReceived: (m) {
        if (!mounted) return;
        try {
          final said = Map<String, Object?>.from(jsonDecode(m.message) as Map), event = '${said['event']}';
          if (event == 'here') {
            _here = true;
            _tell();
          } else {
            widget.onEvent(event, said);
          }
        } catch (_) {}
      })
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (r) => Uri.tryParse(r.url)?.path == widget.url.path ? NavigationDecision.navigate : NavigationDecision.prevent,
        onHttpError: (e) {
          if (mounted && (e.request?.uri.path ?? widget.url.path) == widget.url.path) widget.onEvent('failed', const {});
        },
        onWebResourceError: (e) {
          if (mounted && e.isForMainFrame != false) widget.onEvent('failed', const {});
        },
      ))
      ..loadRequest(widget.url);
  }

  void _tell() {
    if (!_here) return;
    final say = jsonEncode(widget.say);
    if (say != _told) unawaited(_web.runJavaScript('askodoxTown($say)').then((_) {}, onError: (_) {}));
    _told = say;
    unawaited(_web.runJavaScript('askodoxTownRest(${!widget.seen})').then((_) {}, onError: (_) {}));
  }

  @override
  void didUpdateWidget(_TownWeb old) {
    super.didUpdateWidget(old);
    _tell();
  }

  @override
  Widget build(BuildContext context) => WebViewWidget(controller: _web);
}
