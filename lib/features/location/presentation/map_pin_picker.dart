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
import '../../../core/i18n/app_words.dart';

/// Names a map point; injectable so tests never touch the network.
typedef AskodoxPointNamer = Future<String?> Function(double latitude, double longitude);

/// Real map pin selection for any "where" (current place, pickup, drop).
///
/// * Tap the map to drop the pin; the point is named by the backend's
///   reverse geocoding when it can be ("Benz Circle, Vijayawada, AP"),
///   otherwise shown honestly as coordinates.
/// * Search an address/place (Places, India region) to jump there.
/// * "Use this location" returns an [AskodoxPlace] with real coordinates.
class AskodoxMapPinPicker extends ConsumerStatefulWidget {
  const AskodoxMapPinPicker({
    super.key,
    required this.title,
    this.initial,
    this.center,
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
  final AskodoxPointNamer? namer;

  /// Tests disable network map tiles; the pin/search/confirm logic is the same.
  final bool showTiles;

  /// Over the whole screen, also from Home: inside the tab its + and three lines stayed live and changed the chat under the map.
  static Future<AskodoxPlace?> open(BuildContext context, {required String title, AskodoxPlace? initial, (double, double)? center}) =>
      Navigator.of(context, rootNavigator: true).push<AskodoxPlace>(MaterialPageRoute(
        builder: (_) => AskodoxMapPinPicker(title: title, initial: initial, center: center),
      ));

  @override
  ConsumerState<AskodoxMapPinPicker> createState() => _AskodoxMapPinPickerState();
}

class _AskodoxMapPinPickerState extends ConsumerState<AskodoxMapPinPicker> {
  // No point known yet: show the whole country (no city is assumed) until
  // the user searches or taps a place; nothing is confirmed until pinned.
  static const _fallback = LatLng(22.5, 79.0);
  final _map = AskodoxMapController();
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

  @override
  void initState() {
    super.initState();
    if (widget.initial != null) {
      _pinned = true;
      _label = widget.initial!.label;
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _dropPin(LatLng point, {String? label}) async {
    setState(() {
      _pin = point;
      _pinned = true;
      _label = label;
      _naming = label == null;
      _results = const [];
      _junction = null;
    });
    unawaited(_findJunction(point));
    if (label != null) return;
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

  Future<void> _findJunction(LatLng point) async {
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
      _label = j.name;
      _naming = false;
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
      _searchMessage = results.isEmpty ? _te ? '"$query" దొరకలేదు. వేరేగా రాయండి లేదా మ్యాప్ మీద నొక్కండి.' : 'No place found for "$query". Check the spelling or tap the map.' : null;
    });
    if (results.isNotEmpty) _choose(results.first, keepAlternatives: true);
  }

  /// Where the phone stands now, read once; the app's own location is not changed.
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
      if (await gate.ensurePermission() == LocationPermissionStatus.granted) {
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
    if (at == null || before != (_pin, _pinned)) return; // they showed a place meanwhile: theirs stays
    if (rough) {
      setState(() => _searchMessage = askodoxWords(_te, 'ఫోన్ సుమారు చోటు మాత్రమే చెప్తోంది. సరిగ్గా ఎక్కడో మ్యాప్ మీద నొక్కండి.', 'The phone tells only a rough place. Tap your exact spot on the map.'));
      if (widget.showTiles) _map.move(at, 14);
      return;
    }
    unawaited(_dropPin(at));
    if (widget.showTiles) _map.move(at, 17);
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

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  String get _pinText => _label?.trim().isNotEmpty == true
      ? _label!
      : '${_pin.latitude.toStringAsFixed(5)}, ${_pin.longitude.toStringAsFixed(5)}';

  @override
  Widget build(BuildContext context) {
    // Small phone: with the keyboard up only the search box, the map and the button have room.
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0;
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
          child: widget.showTiles
              ? AskodoxMap(
                  controller: _map,
                  center: _pin,
                  zoom: widget.initial != null ? 16 : (widget.center != null ? 14 : 4.5),
                  moves: true,
                  onTap: _dropPin,
                  marks: [if (_pinned) AskodoxMapMark(_pin, const Color(0xFFCF2E17), icon: Icons.location_on_rounded, size: 44, tip: true)],
                )
              : GestureDetector(
                  key: const Key('askodoxMapSurface'),
                  onTap: () => _dropPin(_pin),
                  child: const SizedBox.expand(child: ColoredBox(color: Color(0xFFFFF6E8))),
                ),
        ),
        if (_pinned && _junction != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
            child: Row(children: [
              const Icon(Icons.signpost_outlined, size: 18),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _te ? '${_junction!.name} దగ్గర${_junction!.distanceM == null ? '' : ' · ${_junction!.distanceM} m'}' : 'Near ${_junction!.name}${_junction!.distanceM == null ? '' : ' · ${_junction!.distanceM} m'}',
                  key: const Key('askodoxNearestJunction'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (_pinText != _junction!.name)
                TextButton(
                  key: const Key('askodoxUseJunction'),
                  onPressed: _useJunction,
                  child: Text(askodoxWords(_te, 'ఇక్కడ పెట్టు', 'Pin here')),
                ),
            ]),
          ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: Row(children: [
              Expanded(
                child: Text(
                  !_pinned
                      ? (askodoxWords(_te, 'మ్యాప్‌లో ఆ చోటు మీద నొక్కండి, లేదా పైన పేరు వెతకండి', 'Tap the map to drop a pin'))
                      : (_naming ? (askodoxWords(_te, 'చోటు పేరు చూస్తున్నాను…', 'Finding the place name…')) : _pinText),
                  key: const Key('askodoxPinLabel'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const Key('askodoxUsePin'),
                onPressed: !_pinned || _leaving ? null : () => unawaited(_use()),
                child: Text(askodoxWords(_te, 'ఇదే చోటు', 'Use this location')),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}
