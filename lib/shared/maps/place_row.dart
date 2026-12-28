import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../../core/net/outbound_clicks.dart';
import '../../features/growth/data/growth_repository.dart';
import '../../features/location/application/location_controller.dart';
import '../../features/location/presentation/map_pin_picker.dart';
import 'askodox_map.dart';

/// ONE way to ask for a place and to show one (owner 2026-12-27: "put this map wherever a place is needed").
///
/// Limits: at most ONE map on an open screen, never in the rows of a list (each one costs money and memory).

/// A place picked on the map from OUTSIDE the page (the bottom bar): the page's box gets the words, this keeps the
/// point, only while the box still says the same.
abstract final class AskodoxPickedPlaces {
  static final _kept = <(WeakReference<TextEditingController>, AskodoxPlace)>[];

  static void keep(TextEditingController box, AskodoxPlace place) {
    _kept.removeWhere((k) => k.$1.target == null || identical(k.$1.target, box));
    _kept.add((WeakReference(box), place));
    if (_kept.length > 20) _kept.removeAt(0);
  }

  /// The page's own map was used: what the bar picked before it is over.
  static void forget(TextEditingController box) => _kept.removeWhere((k) => k.$1.target == null || identical(k.$1.target, box));

  static AskodoxPlace? of(TextEditingController box) {
    for (final (ref, place) in _kept) {
      if (identical(ref.target, box)) return box.text.trim() == place.label.trim() ? place : null;
    }
    return null;
  }
}

/// What a box remembers while the page leaves the step and comes back: the words the map gave it, and whether the
/// person wrote the rest.
class _BoxMemory {
  String mapWords = '';
  bool typed = false;
}

final _memory = Expando<_BoxMemory>();

String _plain(String s) => s.toLowerCase().replaceAll(RegExp(r'[\s,.;:]+'), ' ').trim();

/// Do the words still tell the marked place? Something added (a house number, a gate) keeps the pin; other words do
/// not, or somebody would be sent to the wrong house. "Road 1" is not told by "Road 12", nor "2-14" by "12-14".
bool askodoxWordsKeepPin(String pinned, String now) {
  final old = _plain(pinned), text = _plain(now);
  if (old.isEmpty) return true;
  final number = RegExp(r'[\d/\-]');
  bool goesOn(String a, String b) => number.hasMatch(a) && number.hasMatch(b);
  for (var at = text.indexOf(old); at >= 0; at = text.indexOf(old, at + 1)) {
    final end = at + old.length;
    if (at > 0 && goesOn(text[at - 1], old[0])) continue;
    if (end < text.length && goesOn(old[old.length - 1], text[end])) continue;
    return true;
  }
  return false;
}

final _numbers = RegExp(r'^\s*-?\d{1,3}\.\d{3,}\s*,\s*-?\d{1,3}\.\d{3,}');

/// "16.36123, 80.84211, near the temple": what the map says when it knows no name. The exact numbers never go into
/// the words of an address, which more people read than the pin.
String askodoxWithoutNumbers(String words, bool te) =>
    words.replaceFirst(_numbers, _noName(te)).trim();

String _noName(bool te) => askodoxWords(te, 'మ్యాప్‌లో చూపించిన చోటు', 'The place shown on the map');

/// The words a pin holds on to. Our own stand-in for a place with no name is none: the real address written over it
/// is the same place.
String _hold(String words) => words.contains(_noName(true)) || words.contains(_noName(false)) ? '' : words;

/// The way there in the phone's own map app: the pin, else the words.
Uri? askodoxWayUri({double? lat, double? lng, String words = ''}) {
  final pin = lat != null && lng != null && (lat != 0 || lng != 0);
  if (!pin && words.trim().isEmpty) return null;
  return Uri.https('www.google.com', '/maps/dir/', {'api': '1', 'destination': pin ? '$lat,$lng' : words.trim()});
}

Future<bool> askodoxOpenWay(BuildContext context, {double? lat, double? lng, String words = ''}) async {
  final uri = askodoxWayUri(lat: lat, lng: lng, words: words);
  return uri != null && await askodoxOpenOutside(context, uri, source: 'way');
}

/// A map that does not move: one point, maybe a second one, maybe a round area. No point = nothing at all.
class AskodoxStillMap extends StatelessWidget {
  const AskodoxStillMap({super.key, required this.at, this.other, this.metres, this.height = 120, this.icon = Icons.location_on, this.onTap, this.semantics});

  final LatLng? at;

  /// A second place (the shop beside the home, where I stand beside the shop).
  final LatLng? other;

  /// A round area about [at].
  final double? metres;
  final double height;
  final IconData icon;
  final VoidCallback? onTap;
  final String? semantics;

  /// The four ends of the round area: the camera must see all of it.
  static List<LatLng> _round(LatLng c, double metres) {
    final up = metres / 111320, side = up / math.max(math.cos(c.latitude * math.pi / 180), 0.1);
    return [LatLng(c.latitude + up, c.longitude), LatLng(c.latitude - up, c.longitude), LatLng(c.latitude, c.longitude + side), LatLng(c.latitude, c.longitude - side)];
  }

  @override
  Widget build(BuildContext context) {
    final p = at, q = other, m = metres;
    if (p == null || (p.latitude == 0 && p.longitude == 0)) return const SizedBox.shrink();
    return Semantics(
      label: semantics,
      button: onTap != null,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: Stack(children: [
            Positioned.fill(
              child: IgnorePointer(
                child: LayoutBuilder(builder: (context, box) {
                  final fit = m == null ? null : askodoxMapFit([p, ..._round(p, m), if (q != null) q], box.biggest, padding: 14, maxZoom: 18);
                  return AskodoxMap(
                    // The camera is set once, when the map is made: another place is another map.
                    key: ValueKey('still-$p-$q-$m'),
                    center: fit?.$1,
                    zoom: fit?.$2 ?? 16,
                    padding: 30,
                    area: m == null ? null : (p, m, AskodoxLook.accentText.withValues(alpha: 0.18)),
                    marks: [
                      if (q != null) AskodoxMapMark(q, AskodoxLook.accentText, icon: Icons.trip_origin, size: 24),
                      AskodoxMapMark(p, AskodoxLook.camRec, icon: icon, tip: icon == Icons.location_on, size: 34),
                    ],
                  );
                }),
              ),
            ),
            if (onTap != null) Positioned.fill(child: Material(type: MaterialType.transparency, child: InkWell(onTap: onTap))),
          ]),
        ),
      ),
    );
  }
}

/// The address box of a page + "show it on the map" + a small still map once a place is marked.
class AskodoxPlaceRow extends ConsumerStatefulWidget {
  const AskodoxPlaceRow({
    super.key,
    required this.controller,
    required this.point,
    required this.onPoint,
    required this.te,
    required this.label,
    this.boxKey,
    this.mapKey,
    this.title,
    this.centre,
    this.own = true,
    this.hint,
    this.error,
    this.maxLines = 2,
    this.onWords,
    this.enabled = true,
    this.showMap = true,
  });

  final TextEditingController controller;
  final LatLng? point;

  /// The marked place, or null when the words no longer tell it.
  final ValueChanged<LatLng?> onPoint;
  final bool te;
  final String label;
  final Key? boxKey;
  final Key? mapKey;

  /// Over the big map; the label when it is not given.
  final String? title;

  /// Where the big map opens before anything is marked (the shop); the person's own place when it is not given.
  final LatLng? centre;

  /// The person's own door or shop: the map stands on the phone's own place by itself. False = somebody else's place.
  final bool own;
  final String? hint;
  final String? error;
  final int maxLines;
  final ValueChanged<String>? onWords;
  final bool enabled;
  final bool showMap;

  @override
  ConsumerState<AskodoxPlaceRow> createState() => _AskodoxPlaceRowState();
}

class _AskodoxPlaceRowState extends ConsumerState<AskodoxPlaceRow> {
  /// What the box said when the place was marked.
  String _pinned = '';
  String _text = '';
  bool _focused = false;
  _BoxMemory get _box => _memory[widget.controller] ??= _BoxMemory();
  bool _dropped = false;

  @override
  void initState() {
    super.initState();
    _pinned = _hold(_text = widget.controller.text);
    widget.controller.addListener(_words);
  }

  @override
  void didUpdateWidget(AskodoxPlaceRow old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_words);
      widget.controller.addListener(_words);
      _text = widget.controller.text;
    }
    if (old.point != widget.point && widget.point != null) {
      _pinned = _hold(widget.controller.text);
      _dropped = false;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_words);
    super.dispose();
  }

  /// The words changed, by typing, by the mic or by the bar. The page may set words and place together, so this waits
  /// for the end of the frame before it looks.
  void _words() {
    if (widget.controller.text == _text) return; // only the cursor moved
    _text = widget.controller.text;
    if (_focused) _box.typed = true;
    if (_text.trim().isEmpty) _box.typed = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final now = widget.controller.text;
      final picked = AskodoxPickedPlaces.of(widget.controller);
      if (picked != null) {
        AskodoxPickedPlaces.forget(widget.controller);
        final at = LatLng(picked.latitude, picked.longitude), words = askodoxWithoutNumbers(now, widget.te);
        _box
          ..mapWords = words
          ..typed = false;
        if (words != now) widget.controller.text = _text = words;
        _pinned = _hold(words);
        if (at != widget.point) widget.onPoint(at);
      } else if (widget.point != null && !askodoxWordsKeepPin(_pinned, now)) {
        setState(() => _dropped = now.trim().isNotEmpty);
        widget.onPoint(null);
      } else if (_pinned.isEmpty && !_focused) {
        _pinned = _hold(now); // written by the bar or the page: nobody will leave the box
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  Future<void> _pick() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final p = widget.point, here = ref.read(locationControllerProvider);
    final centre = widget.centre;
    final place = await AskodoxMapPinPicker.open(context,
        title: widget.title ?? widget.label,
        here: widget.own && widget.controller.text.trim().isEmpty, // words of another place in the box: never the phone's place under them
        initial: p == null ? null : AskodoxPlace(latitude: p.latitude, longitude: p.longitude, label: widget.controller.text),
        center: centre != null ? (centre.latitude, centre.longitude) : (here.hasPlace ? (here.centre.latitude, here.centre.longitude) : null));
    if (place == null || !mounted) return;
    final box = widget.controller, at = LatLng(place.latitude, place.longitude), old = _box.mapWords;
    AskodoxPickedPlaces.forget(box);
    final words = box.text.trim(), far = p != null && const Distance().as(LengthUnit.Meter, p, at) > 300;
    final fromMap = old.isNotEmpty && words.contains(old);
    // Words the person wrote stay under the new pin. Words of the old place go: the map's own words, or an address
    // the page filled in, once the pin is moved to another street.
    if (words.isEmpty || words == old || (far && (fromMap || !_box.typed))) {
      _box
        ..mapWords = askodoxWithoutNumbers(place.label, widget.te)
        ..typed = false;
      box.text = _text = _box.mapWords;
    }
    _pinned = _hold(box.text);
    setState(() => _dropped = false);
    widget.onPoint(at);
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te, set = widget.point != null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Focus(
        canRequestFocus: false,
        skipTraversal: true,
        // The real address is written: from now on other words are another place.
        onFocusChange: (on) {
          _focused = on;
          if (!on && _pinned.isEmpty) _pinned = _hold(widget.controller.text);
        },
        child: TextField(
        key: widget.boxKey,
        controller: widget.controller,
        enabled: widget.enabled,
        minLines: 1,
        maxLines: widget.maxLines,
        onChanged: widget.onWords,
        decoration: InputDecoration(border: const OutlineInputBorder(), labelText: widget.label, hintText: widget.hint, errorText: widget.error, errorMaxLines: 3),
      )),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        key: widget.mapKey,
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        onPressed: widget.enabled ? () => unawaited(_pick()) : null,
        icon: const Icon(Icons.map_outlined, size: 20),
        label: Text(set ? askodoxWords(te, 'మ్యాప్‌లో చోటు మార్చు', 'Change it on the map') : askodoxWords(te, 'మ్యాప్‌లో చూపించు', 'Show it on the map')),
      ),
      if (_dropped && !set)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(askodoxWords(te, 'అడ్రస్ మారింది. మ్యాప్‌లో చోటు మళ్ళీ చూపించండి.', 'The address changed. Please show the place on the map again.'),
              style: TextStyle(fontSize: 14, color: AskodoxLook.muted)),
        ),
      if (set && widget.showMap) ...[
        const SizedBox(height: 8),
        AskodoxStillMap(at: widget.point, onTap: widget.enabled ? () => unawaited(_pick()) : null, semantics: askodoxWords(te, 'మ్యాప్‌లో చోటు', 'The place on the map')),
      ],
    ]);
  }
}
