import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:podx/shared/maps/askodox_map.dart';

import '../../../services/place_name_service.dart';
import '../application/location_controller.dart';
import '../domain/geo_models.dart';
import '../../growth/data/growth_repository.dart';
import '../../../shared/widgets/icon_tips.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../../config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';

/// Names a map point; injectable so tests never touch the network.
typedef AskodoxPointNamer = Future<String?> Function(double latitude, double longitude);

/// Real map pin selection for any "where" (current place, pickup, drop).
///
/// * The pin always stands in the middle (owner 2026-12-27: "the pin mark does not come"): the map is moved under it, or
///   a tap brings that place under the pin. It is our own drawing, so it is there whatever the map does.
/// * The point is named by the phone / backend ("Benz Circle, Vijayawada, AP"), otherwise shown as coordinates.
/// * Search an address/place (Places, India region) to jump there.
/// * "Use this location" returns an [AskodoxPlace] with real coordinates.
class AskodoxMapPinPicker extends ConsumerStatefulWidget {
  const AskodoxMapPinPicker({
    super.key,
    required this.title,
    this.initial,
    this.center,
    this.here = false,
    this.namer,
    this.showTiles = true,
    this.deviceSearch,
    this.junctionLookup,
  });

  /// Nearest named junction for the pin (injectable for tests).
  final AskodoxJunctionLookup? junctionLookup;

  /// The phone's geocoder (injectable for tests).
  final Future<List<({double latitude, double longitude, String label})>> Function(String query)? deviceSearch;

  final String title;
  final AskodoxPlace? initial;

  /// Where the map opens when nothing is marked yet (the shop, the phone): only a view, never an answer.
  final (double, double)? center;

  /// The place asked for is most likely where the person stands (their shop, their door, "from where"): the phone's own
  /// place is taken by itself (owner 2026-12-27) and they only say yes. Never for a place they go or send to.
  final bool here;
  final AskodoxPointNamer? namer;

  /// Tests disable network map tiles; the pin/search/confirm logic is the same.
  final bool showTiles;

  /// Over the whole screen, also from Home: inside the tab its + and three lines stayed live and changed the chat under the map.
  static Future<AskodoxPlace?> open(BuildContext context, {required String title, AskodoxPlace? initial, (double, double)? center, bool here = false}) =>
      Navigator.of(context, rootNavigator: true).push<AskodoxPlace>(MaterialPageRoute(
        builder: (_) => AskodoxMapPinPicker(title: title, initial: initial, center: center, here: here),
      ));

  @override
  ConsumerState<AskodoxMapPinPicker> createState() => _AskodoxMapPinPickerState();
}

class _AskodoxMapPinPickerState extends ConsumerState<AskodoxMapPinPicker> {
  // No point known yet: show the whole country (no city is assumed) until
  // the user searches or taps a place; nothing is confirmed until pinned.
  static const _fallback = LatLng(22.5, 79.0);
  final _map = AskodoxMapController();

  /// The view the map opens with; afterwards it is only moved.
  late final LatLng _start = _pin;
  double get _zoom => widget.initial != null ? 16 : (widget.center != null ? 14 : 4.5);
  final _search = TextEditingController();
  late LatLng _pin = widget.initial == null
      ? (widget.center == null ? _fallback : LatLng(widget.center!.$1, widget.center!.$2))
      : LatLng(widget.initial!.latitude, widget.initial!.longitude);
  String? _label;
  bool _pinned = false;
  bool _naming = false;
  bool _leaving = false;
  bool _searching = false;
  String? _searchMessage;
  List<AskodoxPlace> _results = const [];
  AskodoxJunction? _junction;

  /// A finger is moving the map: what stands under the pin is not known yet.
  bool _moving = false;

  /// They moved the map while it showed whole districts: nobody can point at a shop there.
  bool _far = false;
  LatLng? _askedAt;

  /// The phone is being asked where it is / the pin stands where the phone is.
  bool _finding = false, _standing = false;
  static const _near = 12.9;

  @override
  void initState() {
    super.initState();
    if (widget.initial != null) {
      _pinned = true;
      _label = widget.initial!.label;
    } else if (widget.here) {
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_findMe()));
    }
  }

  /// They are in the phone's settings, switching location on: when they come back it is looked at once more.
  AppLifecycleListener? _back;

  void _whenBack() => _back ??= AppLifecycleListener(onResume: () {
        _back?.dispose();
        _back = null;
        if (mounted && !_pinned) unawaited(_findMe());
      });

  @override
  void dispose() {
    _back?.dispose();
    _search.dispose();
    super.dispose();
  }

  /// [byHand] = the map was moved under the pin: they may still be moving it, so names are asked a little later.
  Future<void> _dropPin(LatLng point, {String? label, bool byHand = false, bool standing = false}) async {
    final landmark = _junction;
    // A few steps further: the same landmark, only its distance is new (each lookup costs money).
    final same = byHand && landmark != null && _askedAt != null && _metres(point, _askedAt!) < 80;
    setState(() {
      _pin = point;
      _pinned = true;
      _moving = _far = _finding = false;
      _standing = standing;
      _label = label;
      _naming = label == null;
      _searchMessage = null; // answered
      _results = const [];
      _junction = same
          ? AskodoxJunction(name: landmark.name, latitude: landmark.latitude, longitude: landmark.longitude, distanceM: _metres(point, LatLng(landmark.latitude, landmark.longitude)).round())
          : null;
    });
    if (!same) unawaited(_findJunction(point, byHand: byHand));
    if (label != null) return;
    if (byHand) await Future<void>.delayed(const Duration(milliseconds: 400));
    if (!mounted || _pin != point) return;
    final namer = widget.namer ?? const PlaceNameService().resolve;
    String? name;
    try {
      name = await namer(point.latitude, point.longitude);
    } catch (_) {
      name = null;
    }
    if (!mounted || _pin != point) return;
    setState(() {
      _label = name;
      _naming = false;
    });
  }

  static double _metres(LatLng a, LatLng b) => const Distance().as(LengthUnit.Meter, a, b);

  /// A tap: that place comes under the pin, close enough to see the street. Far away it only comes closer.
  void _tapped(LatLng point) {
    final zoom = _map.zoom ?? _zoom;
    if (zoom < _near) {
      _map.move(point, zoom + 4);
      if (zoom >= 12) return unawaited(_dropPin(point));
      setState(() {
        _pin = point;
        _pinned = _naming = _moving = _finding = _standing = false;
        _far = zoom + 4 < _near;
        _label = _junction = null;
      });
      return;
    }
    unawaited(_dropPin(point));
    _map.move(point, zoom < 17 ? 17 : zoom);
  }

  /// The map stands still again after a finger moved it: what is under the pin is the place.
  void _rested(LatLng middle, double zoom) {
    if (_pinned && _metres(middle, _pin) < (zoom < _near ? 150 : 1)) return setState(() => _moving = false);
    if (zoom >= _near) return unawaited(_dropPin(middle, byHand: true));
    setState(() {
      _pin = middle;
      _pinned = _naming = _moving = _finding = _standing = false;
      _far = true;
      _label = _junction = null;
    });
  }

  Future<void> _findJunction(LatLng point, {bool byHand = false}) async {
    if (byHand) await Future<void>.delayed(const Duration(milliseconds: 1500));
    if (!mounted || _pin != point) return;
    _askedAt = point;
    final AskodoxJunctionLookup lookup = widget.junctionLookup ?? ref.read(askodoxJunctionLookupProvider);
    final AskodoxJunction? junction = await lookup(point.latitude, point.longitude);
    if (!mounted || _pin != point) return;
    setState(() => _junction = junction);
  }

  /// Moves the pin onto the junction itself (a clear meeting point).
  void _useJunction() {
    final j = _junction;
    if (j == null) return;
    final point = LatLng(j.latitude, j.longitude);
    setState(() {
      _pin = point;
      _pinned = true;
      _label = j.name;
      _naming = _moving = _standing = _finding = _far = false;
    });
    if (widget.showTiles) _map.move(point, 17);
  }

  /// Search text -> geocode (backend: the typed town first, then nearby
  /// places; phone geocoder when the backend has nothing) -> the map and
  /// pin move to the best result at once; other results stay listed.
  Future<void> _runSearch() async {
    final query = _search.text.trim();
    if (query.length < 2 || _searching) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _searching = true;
      _searchMessage = null;
    });
    var results = await ref.read(growthRepositoryProvider).searchPlaces(
          query,
          latitude: _pinned || widget.center != null ? _pin.latitude : null,
          longitude: _pinned || widget.center != null ? _pin.longitude : null,
        );
    if (results.isEmpty) {
      final onDevice = await (widget.deviceSearch ?? const PlaceNameService().searchOnDevice)(query);
      results = [
        for (final p in onDevice)
          AskodoxPlace(latitude: p.latitude, longitude: p.longitude, label: p.label.isEmpty ? query : p.label, kind: 'area'),
      ];
    }
    if (!mounted) return;
    setState(() {
      _searching = false;
      _results = results.length > 1 ? results.skip(1).toList() : const [];
      _searchMessage = results.isEmpty ? _te ? '"$query" దొరకలేదు. వేరేగా రాయండి లేదా మ్యాప్ మీద నొక్కండి.' : askodoxFill('No place found for "{0}". Check the spelling or tap the map.', [query]) : null;
    });
    if (results.isNotEmpty) _choose(results.first, keepAlternatives: true);
  }

  /// By itself when the page opens: first where the phone was a moment ago (only a view), then where it is. Whatever they
  /// do meanwhile is theirs and stays; a phone that says nothing is no error, the map is there.
  Future<void> _findMe() async {
    if (!mounted || _finding) return;
    final before = (_pin, _pinned);
    bool mine() => mounted && before == (_pin, _pinned) && !_moving && !_searching && _search.text.isEmpty;
    setState(() {
      _finding = true;
      _searchMessage = null;
    });
    LatLng? at;
    var rough = false, off = false;
    try {
      final gate = ref.read(deviceLocationGatewayProvider);
      final allowed = await gate.ensurePermission();
      off = allowed == LocationPermissionStatus.servicesDisabled;
      if (allowed == LocationPermissionStatus.granted) {
        final last = await gate.getLastKnownPosition();
        if (last != null && mine() && widget.showTiles) _map.move(LatLng(last.latitude, last.longitude), 16);
        final p = await gate.getCurrentPosition();
        if (p != null) at = LatLng(p.latitude, p.longitude);
        rough = p != null && ((p.accuracyM ?? 0) > 100 || await gate.isApproximate());
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _finding = false;
      if (off && mine()) _searchMessage = _offWords;
    });
    if (at != null && mine()) _stand(at, rough);
  }

  String get _offWords => askodoxWords(_te, 'ఫోన్‌లో లొకేషన్ ఆఫ్‌లో ఉంది. "నేను ఇప్పుడు ఉన్న చోటు" నొక్కి ఆన్ చేయండి.', 'Location is off on this phone. Press "Where I am now" and switch it on.');

  void _stand(LatLng at, bool rough) {
    if (rough) {
      setState(() {
        _pin = at; // what was marked before is no longer under the pin
        _pinned = _naming = _standing = _finding = _far = false;
        _label = _junction = null;
        _searchMessage = askodoxWords(_te, 'ఫోన్ సుమారు చోటు మాత్రమే చెప్తోంది. మ్యాప్‌ను జరిపి పిన్‌ను సరిగ్గా పెట్టండి.', 'The phone tells only a rough place. Move the map until the pin is right.');
      });
      if (widget.showTiles) _map.move(at, 16);
      return;
    }
    unawaited(_dropPin(at, standing: true));
    if (widget.showTiles) _map.move(at, 17);
  }

  /// "Where I am now": where the phone stands, read once; the app's own location is not changed.
  Future<void> _standHere() async {
    if (_searching) return;
    setState(() {
      _searching = true;
      _searchMessage = null;
    });
    final before = (_pin, _pinned);
    LatLng? at;
    var rough = false;
    try {
      final gate = ref.read(deviceLocationGatewayProvider);
      final allowed = await gate.ensurePermission();
      final off = allowed == LocationPermissionStatus.servicesDisabled;
      if (off || allowed == LocationPermissionStatus.deniedPermanently) {
        _whenBack();
        off ? await gate.openLocationSettings() : await gate.openAppSettings();
        if (!mounted) return;
        return setState(() {
          _searching = false;
          _searchMessage = off
              ? askodoxWords(_te, 'ఫోన్‌లో లొకేషన్ ఆన్ చేసి ఇక్కడికి రండి, లేదా మ్యాప్‌ను జరపండి.', 'Switch location on and come back here, or move the map.')
              : askodoxWords(_te, 'లొకేషన్ చూడటానికి అనుమతి లేదు. సెట్టింగ్స్‌లో ఇచ్చి ఇక్కడికి రండి, లేదా మ్యాప్‌ను జరపండి.', 'ASKODOX may not see the location. Allow it in the settings and come back here, or move the map.');
        });
      }
      if (allowed == LocationPermissionStatus.granted) {
        final p = await gate.getCurrentPosition();
        if (p != null) at = LatLng(p.latitude, p.longitude);
        rough = p != null && ((p.accuracyM ?? 0) > 100 || await gate.isApproximate());
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _searching = false;
      if (at == null) _searchMessage = askodoxWords(_te, 'ఫోన్ లొకేషన్ దొరకలేదు. లొకేషన్ ఆన్ చేయండి, లేదా మ్యాప్ మీద నొక్కండి.', 'The phone gave no location. Switch location on, or tap the map.');
    });
    if (at == null || before != (_pin, _pinned) || _moving) return; // they showed a place meanwhile: theirs stays
    _stand(at, rough);
  }

  void _choose(AskodoxPlace place, {bool keepAlternatives = false}) {
    final point = LatLng(place.latitude, place.longitude);
    final alternatives = keepAlternatives ? _results : const <AskodoxPlace>[];
    unawaited(_dropPin(point, label: place.label).then((_) {
      if (mounted && keepAlternatives) setState(() => _results = alternatives);
    }));
    if (widget.showTiles) _map.move(point, place.kind == 'area' ? 13 : 16);
  }

  /// "Use this location". On a slow net the place's name may still be coming: it is waited for a moment, or the
  /// address would have no words.
  Future<void> _use() async {
    final page = ModalRoute.of(context), nav = Navigator.of(context);
    setState(() => _leaving = true);
    for (var i = 0; i < 30 && mounted && _naming && page?.isCurrent != false; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (!mounted || page?.isCurrent == false) return; // Back was pressed meanwhile: the page under the map stays
    nav.pop(AskodoxPlace(latitude: _pin.latitude, longitude: _pin.longitude, label: askodoxLabelNearJunction(_pinText, _junction)));
  }

  /// Looking closer marks nothing (the opening view is never an answer) -- only after they moved a map that was too far away.
  void _look(double by) => _map.closer(by, tells: _far);

  Widget _zoomButton(String key, String sign, String says, double by) => Semantics(
        label: says,
        button: true,
        excludeSemantics: true,
        onTap: () => _look(by),
        child: Material(
          color: AskodoxLook.sheet,
          elevation: 3,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            key: Key(key),
            borderRadius: BorderRadius.circular(12),
            onTap: () => _look(by),
            child: SizedBox.square(
                dimension: 48, child: Center(child: Text(sign, style: TextStyle(color: AskodoxLook.text, fontSize: 28, height: 1, fontWeight: FontWeight.w700)))),
          ),
        ),
      );

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  String get _pinText => _label?.trim().isNotEmpty == true
      ? _label!
      : '${_pin.latitude.toStringAsFixed(5)}, ${_pin.longitude.toStringAsFixed(5)}';

  String get _line {
    if (_moving) return askodoxWords(_te, 'పిన్‌ను ఆ చోటు మీద పెట్టి వేలు తీయండి', 'Put the pin on the place, then lift the finger');
    if (_pinned) return _naming ? askodoxWords(_te, 'చోటు పేరు చూస్తున్నాను…', 'Finding the place name…') : _pinText;
    if (_finding) return askodoxWords(_te, 'మీరు ఉన్న చోటు చూస్తున్నాను…', 'Looking where you are…');
    if (_far) return askodoxWords(_te, 'ఇంకా దగ్గరగా చూపించండి: + నొక్కండి', 'Come closer: press +');
    return askodoxWords(_te, 'మ్యాప్‌ను జరిపి ఎర్ర పిన్‌ను ఆ చోటు మీదకి తెండి', 'Move the map until the red pin stands on the place');
  }

  @override
  Widget build(BuildContext context) {
    // Small phone: with the keyboard up only the search box, the map and the button have room.
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0;
    // Small phone or big letters: the map needs the room more than the landmark.
    final tight = MediaQuery.sizeOf(context).height / MediaQuery.textScalerOf(context).scale(1) < 600;
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(widget.title)),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: TextField(
            key: const Key('askodoxPlaceSearch'),
            controller: _search,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _runSearch(),
            decoration: InputDecoration(
              hintText: askodoxWords(_te, 'ఊరు, వీధి, గుర్తు వెతకండి', 'Search address, area or landmark'),
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _searching
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  : IconButton(tooltip: askodoxIconTip(Icons.arrow_forward_rounded), 
                      key: const Key('askodoxPlaceSearchGo'),
                      icon: const Icon(Icons.arrow_forward_rounded),
                      onPressed: _runSearch,
                    ),
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
        ),
        if (!typing) Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            key: const Key('askodoxPinHere'),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48), padding: const EdgeInsets.symmetric(horizontal: 14)),
            onPressed: _searching ? null : () => unawaited(_standHere()),
            child: Text(askodoxWords(_te, 'నేను ఇప్పుడు ఉన్న చోటు', 'Where I am now'), style: const TextStyle(fontWeight: FontWeight.w800)),
          ),
        ),
        if (_searchMessage != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(_searchMessage!, key: const Key('askodoxPlaceSearchMessage'),
                style: const TextStyle(color: Color(0xFFCF3117))),
          ),
        if (_results.isNotEmpty && !typing)
          SizedBox(
            height: 132,
            child: ListView(children: [
              for (final place in _results)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.place_outlined),
                  title: Text(place.label, maxLines: 2, overflow: TextOverflow.ellipsis),
                  onTap: () => _choose(place),
                ),
            ]),
          ),
        Expanded(
          child: Stack(children: [
            Positioned.fill(
              child: widget.showTiles
                  ? AskodoxMap(
                      controller: _map,
                      center: _start,
                      zoom: _zoom,
                      moves: true,
                      onTap: _tapped,
                      onMoving: () => setState(() => _moving = true),
                      onRest: _rested,
                    )
                  : GestureDetector(
                      key: const Key('askodoxMapSurface'),
                      onTap: () => _dropPin(_pin),
                      child: const SizedBox.expand(child: ColoredBox(color: Color(0xFFFFF6E8))),
                    ),
            ),
            Positioned.fill(child: IgnorePointer(child: ClipRect(child: _CentrePin(lifted: _moving)))),
            if (widget.showTiles)
              PositionedDirectional(
                end: 10,
                bottom: 10,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  _zoomButton('askodoxMapCloser', '+', askodoxWords(_te, 'దగ్గరగా చూపించు', 'Closer'), 1.5),
                  const SizedBox(height: 8),
                  _zoomButton('askodoxMapFarther', '−', askodoxWords(_te, 'దూరంగా చూపించు', 'Farther'), -1.5),
                ]),
              ),
          ]),
        ),
        if (_pinned && _junction != null && !typing && !tight)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
            child: Row(children: [
              const Icon(Icons.signpost_outlined, size: 18),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _te ? '${_junction!.name} దగ్గర${_junction!.distanceM == null ? '' : ' · ${_junction!.distanceM} m'}' : askodoxFill('Near {0}{1}', [_junction!.name, _junction!.distanceM == null ? '' : ' · ${_junction!.distanceM} m']),
                  key: const Key('askodoxNearestJunction'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (_pinText != _junction!.name)
                TextButton(
                  key: const Key('askodoxUseJunction'),
                  onPressed: _useJunction,
                  child: Text(askodoxWords(_te, 'ఇక్కడ పెట్టు', 'Put the pin here')),
                ),
            ]),
          ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: Row(children: [
              Expanded(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_line, key: const Key('askodoxPinLabel'), maxLines: 2, overflow: TextOverflow.ellipsis),
                  if (_standing && _pinned && !_moving && !typing)
                    Text(askodoxWords(_te, 'మీరు ఇప్పుడు ఉన్న చోటు ఇది. వేరే చోటైతే మ్యాప్‌ను జరపండి.', 'This is where you are now. Another place? Move the map.'),
                        key: const Key('askodoxPinStanding'), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: AskodoxLook.muted, fontSize: 14)),
                ]),
              ),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.55), // big letters: two lines, never cut
                child: FilledButton(
                  key: const Key('askodoxUsePin'),
                  onPressed: !_pinned || _moving || _leaving ? null : () => unawaited(_use()),
                  child: Text(askodoxWords(_te, 'ఇదే చోటు', 'Use this location'), textAlign: TextAlign.center),
                ),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}


/// The pin in the middle of the map: its tip stands on the place. Lifted while the map moves under it.
class _CentrePin extends StatelessWidget {
  const _CentrePin({required this.lifted});
  final bool lifted;
  static const _size = 52.0;

  /// Its own height whatever little room the map has: the tip never leaves the middle.
  @override
  Widget build(BuildContext context) => OverflowBox(
        minHeight: 2 * _size,
        maxHeight: 2 * _size,
        minWidth: _size,
        maxWidth: _size,
        child: Stack(key: const Key('askodoxCentrePin'), alignment: Alignment.center, children: [
          DecoratedBox(
              // The map is light in every theme: a fixed dark point with a white ring.
              decoration: BoxDecoration(color: AskodoxLook.inkOnLight, shape: BoxShape.circle, border: Border.all(color: AskodoxLook.paperWhite, width: 1.5)),
              child: const SizedBox.square(dimension: 9)),
          AnimatedPositioned(
            duration: const Duration(milliseconds: 120),
            // The tip of the drawn pin is 2/24 above the bottom of its square.
            top: _size * 2 / 24 - (lifted ? 10 : 0),
            child: const Icon(Icons.location_on_rounded, size: _size, color: Color(0xFFCF2E17)),
          ),
        ]),
      );
}
