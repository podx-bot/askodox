import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import '../../config/theme/askodox_look.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as g;
import 'package:latlong2/latlong.dart';

import '../../core/flags/askodox_remote_flags.dart';

/// Every map picture in ASKODOX (owner 2026-12-27): Google's own map where this build carries his Android key,
/// OpenStreetMap everywhere else. A page only says WHAT is on the map, never whose map it is.

const _device = MethodChannel('com.askodox.app/device');

/// Does this app carry the key? Asked from the phone itself: an older release answers "no such method" = no.
final askodoxGoogleMapInBuildProvider = FutureProvider<bool>((ref) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
  try {
    return await _device.invokeMethod<bool>('googleMapReady') ?? false;
  } catch (_) {
    return false;
  }
});

/// A picture on the map: a pin whose tip (or middle) stands on the point, or a plain dot when [icon] is null.
@immutable
class AskodoxMapMark {
  const AskodoxMapMark(this.at, this.colour, {this.icon, this.size = 30, this.tip = false, this.glides = false});
  final LatLng at;
  final Color colour;
  final IconData? icon;
  final double size;

  /// The point is at the bottom of the picture (a pin), not in its middle.
  final bool tip;

  /// Moves smoothly to a new place (the person on the way).
  final bool glides;

  @override
  bool operator ==(Object other) =>
      other is AskodoxMapMark && other.at == at && other.colour == colour && other.icon == icon && other.size == size && other.tip == tip && other.glides == glides;

  @override
  int get hashCode => Object.hash(at, colour, icon, size, tip, glides);
}

class AskodoxMapController {
  void Function(LatLng, double)? _go;
  void Function(double, bool)? _closer;

  /// How close the map stands now; null before the first move.
  double? zoom;

  /// Nothing happens while no map is shown.
  void move(LatLng to, double zoom) => _go?.call(to, zoom);

  /// + / - buttons: the middle stays. [tells] = [AskodoxMap.onRest] hears of it like of a finger's move.
  void closer(double by, {bool tells = false}) => _closer?.call(by, tells);
}

/// Where the camera stands so that all [points] are seen in a map of this size (web mercator, 256-point tiles).
(LatLng, double) askodoxMapFit(List<LatLng> points, Size size, {double padding = 28, double maxZoom = 16}) {
  double y(double lat) {
    final s = math.sin(lat.clamp(-85.0, 85.0) * math.pi / 180);
    return 0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi);
  }

  final xs = [for (final p in points) p.longitude / 360 + 0.5], ys = [for (final p in points) y(p.latitude)];
  final left = xs.reduce(math.min), right = xs.reduce(math.max), top = ys.reduce(math.min), bottom = ys.reduce(math.max);
  final w = math.max(size.width - 2 * padding, 32), h = math.max(size.height - 2 * padding, 32);
  double zoomFor(double share, num room) => share <= 1e-12 ? maxZoom : math.log(room / (256 * share)) / math.ln2;
  final zoom = [zoomFor(right - left, w), zoomFor(bottom - top, h), maxZoom].reduce(math.min).clamp(1.0, maxZoom);
  final n = math.pi * (1 - (top + bottom));
  return (LatLng(math.atan((math.exp(n) - math.exp(-n)) / 2) * 180 / math.pi, ((left + right) / 2 - 0.5) * 360), zoom.toDouble());
}

class AskodoxMap extends ConsumerStatefulWidget {
  const AskodoxMap({
    super.key,
    this.marks = const [],
    this.line = const [],
    this.lineColour,
    this.area,
    this.center,
    this.zoom = 13,
    this.padding = 28,
    this.moves = false,
    this.onTap,
    this.onMoving,
    this.onRest,
    this.controller,
    this.tiles = true,
  });

  final List<AskodoxMapMark> marks;
  final List<LatLng> line;
  final Color? lineColour;

  /// A coloured round area: middle, metres, colour.
  final (LatLng, double, Color)? area;

  /// Where it opens; null = so that every mark is seen.
  final LatLng? center;
  final double zoom;
  final double padding;

  /// The person may drag and zoom.
  final bool moves;
  final ValueChanged<LatLng>? onTap;

  /// A finger began to move the map, and where its middle is once it stands still again (never after our own [AskodoxMapController.move]).
  final VoidCallback? onMoving;
  final void Function(LatLng middle, double zoom)? onRest;
  final AskodoxMapController? controller;

  /// Tests draw no picture from the net.
  final bool tiles;

  @override
  ConsumerState<AskodoxMap> createState() => _AskodoxMapState();
}

class _AskodoxMapState extends ConsumerState<AskodoxMap> {
  final _osm = MapController();
  g.GoogleMapController? _google;
  static final _pictures = <String, Future<g.BitmapDescriptor>>{};
  Map<AskodoxMapMark, g.BitmapDescriptor> _ready = const {};
  double _dpr = 1;
  int _turn = 0;
  Offset? _down;
  Duration _downAt = Duration.zero;
  bool _many = false;
  Timer? _tap, _still;
  int _fingers = 0;
  bool _byHand = false, _moving = false;

  /// The map moved under this press, or the press stopped a gliding map: it is no tap.
  bool _slid = false;
  LatLng? _middle;
  double _zoom = 0;

  /// Where the camera should stand: a map that is only being made (or Google's taking the open map's place) goes there first.
  (LatLng, double)? _wanted;

  @override
  void initState() {
    super.initState();
    _bind();
  }

  void _bind() {
    widget.controller?._go = _go;
    widget.controller?._closer = _closer;
  }

  @override
  void didUpdateWidget(AskodoxMap old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) old.controller?.._go = null.._closer = null;
    _bind();
    if (_google != null || _ready.isNotEmpty) unawaited(_draw());
  }

  @override
  void dispose() {
    widget.controller?.._go = null.._closer = null;
    _tap?.cancel();
    _still?.cancel();
    _osm.dispose();
    super.dispose();
  }

  /// Every step of a move. A finger's move ends when nothing moved for a moment and no finger is left on the map.
  void _camera(LatLng middle, double zoom) {
    _middle = middle;
    _zoom = zoom;
    _slid = true;
    if (_byHand) _wanted = (middle, zoom);
    widget.controller?.zoom = zoom;
    if (!_byHand || widget.onRest == null) return;
    if (!_moving) {
      _moving = true;
      widget.onMoving?.call();
    }
    _still?.cancel();
    _still = Timer(const Duration(milliseconds: 300), _stands);
  }

  void _stands() {
    if (!mounted) return;
    if (_fingers > 0) {
      _still = Timer(const Duration(milliseconds: 300), _stands);
      return;
    }
    _moving = _byHand = false;
    if (_middle case final at?) widget.onRest?.call(at, _zoom);
  }

  void _closer(double by, bool tells) {
    if (tells) _byHand = true;
    if (_google case final map?) {
      unawaited(map.animateCamera(g.CameraUpdate.zoomBy(by)).catchError((Object _) {}));
    } else {
      try {
        _osm.move(_osm.camera.center, _osm.camera.zoom + by);
      } catch (_) {}
    }
  }

  void _go(LatLng to, double zoom) {
    _byHand = _fingers > 0; // a finger on the map: what it does next is still theirs
    _moving = false;
    _still?.cancel();
    _wanted = (to, zoom);
    if (_google case final map?) {
      unawaited(map.animateCamera(g.CameraUpdate.newLatLngZoom(g.LatLng(to.latitude, to.longitude), zoom)).catchError((Object _) {}));
    } else {
      try {
        _osm.move(to, zoom);
      } catch (_) {} // the map is not drawn yet: [_wanted] brings it there
    }
  }

  Future<void> _draw() async {
    final turn = ++_turn, made = <AskodoxMapMark, g.BitmapDescriptor>{};
    for (final m in widget.marks) {
      made[m] = await _pictures.putIfAbsent('${m.icon?.codePoint}:${m.colour.toARGB32()}:${m.size}:$_dpr', () => _picture(m, _dpr));
    }
    if (mounted && turn == _turn) setState(() => _ready = made);
  }

  static Future<g.BitmapDescriptor> _picture(AskodoxMapMark m, double dpr) async {
    final recorder = ui.PictureRecorder(), side = m.size * dpr;
    final canvas = Canvas(recorder);
    if (m.icon case final icon?) {
      final text = TextPainter(
          textDirection: TextDirection.ltr,
          text: TextSpan(text: String.fromCharCode(icon.codePoint), style: TextStyle(fontSize: side, height: 1, fontFamily: icon.fontFamily, package: icon.fontPackage, color: m.colour)))
        ..layout();
      text.paint(canvas, Offset.zero);
    } else {
      canvas.drawCircle(Offset(side / 2, side / 2), side / 2, Paint()..color = m.colour);
    }
    final image = await recorder.endRecording().toImage(side.ceil(), side.ceil());
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return g.BitmapDescriptor.bytes(data!.buffer.asUint8List(), imagePixelRatio: dpr);
  }

  /// Google gives no tap on a shop's own name: the finger is read here, so a tap on any place is heard. A slow press counts
  /// as well (Google's own app marks a place with one), and so does a finger that slips a little.
  Future<void> _tapped(Offset at) async {
    final map = _google;
    if (map == null) return debugPrint('ASKODOX MAP tap: no map yet');
    try {
      final p = await map.getLatLng(g.ScreenCoordinate(x: (at.dx * _dpr).round(), y: (at.dy * _dpr).round()));
      if (mounted) widget.onTap?.call(LatLng(p.latitude, p.longitude));
    } catch (e) {
      debugPrint('ASKODOX MAP tap: $e');
    }
  }

  Widget _googleMap(LatLng at, double zoom) {
    g.LatLng ll(LatLng p) => g.LatLng(p.latitude, p.longitude);
    final map = g.GoogleMap(
      initialCameraPosition: g.CameraPosition(target: ll(at), zoom: zoom),
      onMapCreated: (c) {
        _google = c;
        if (_wanted case (final to, final near)?) unawaited(c.moveCamera(g.CameraUpdate.newLatLngZoom(ll(to), near)).catchError((Object _) {}));
        unawaited(_draw());
      },
      onCameraMove: widget.onRest == null && widget.controller == null ? null : (c) => _camera(LatLng(c.target.latitude, c.target.longitude), c.zoom),
      liteModeEnabled: !widget.moves, // a still picture: light on small phones
      zoomControlsEnabled: false,
      mapToolbarEnabled: false,
      myLocationButtonEnabled: false,
      compassEnabled: false,
      tiltGesturesEnabled: false,
      rotateGesturesEnabled: false,
      scrollGesturesEnabled: widget.moves,
      zoomGesturesEnabled: widget.moves,
      gestureRecognizers: {if (widget.moves) Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new)},
      markers: {
        for (final (i, m) in widget.marks.indexed)
          if (_ready[m] case final picture?)
            g.Marker(markerId: g.MarkerId('$i'), position: ll(m.at), icon: picture, anchor: Offset(0.5, m.tip ? 1 : 0.5), consumeTapEvents: true),
      },
      polylines: {
        if (widget.line.length > 1)
          g.Polyline(polylineId: const g.PolylineId('way'), points: widget.line.map(ll).toList(), width: 4, color: widget.lineColour ?? AskodoxLook.mockInk),
      },
      circles: {
        if (widget.area case (final middle, final metres, final colour)?)
          g.Circle(circleId: const g.CircleId('area'), center: ll(middle), radius: metres, fillColor: colour, strokeWidth: 0),
      },
    );
    if (widget.onTap == null) return map;
    return Listener(
      onPointerDown: (e) {
        _many = _tap?.isActive ?? false; // the second tap of a zoom
        _tap?.cancel();
        if (_down != null) _many = true; // two fingers
        _slid = _moving;
        _down = e.localPosition;
        _downAt = e.timeStamp;
      },
      onPointerCancel: (_) => _down = null,
      onPointerUp: (e) {
        final began = _down;
        _down = null;
        if (began == null || _many || _slid || (e.localPosition - began).distance > kTouchSlop || e.timeStamp - _downAt > const Duration(seconds: 2)) return;
        _tap = Timer(const Duration(milliseconds: 280), () {
          if (!_slid) unawaited(_tapped(e.localPosition)); // the phone tells a move a little later than the finger
        });
      },
      child: map,
    );
  }

  Marker _osmMark(AskodoxMapMark m, [LatLng? at]) => Marker(
      point: at ?? m.at,
      width: m.size,
      height: m.size,
      alignment: m.tip ? Alignment.topCenter : Alignment.center,
      child: m.icon == null
          ? DecoratedBox(decoration: BoxDecoration(color: m.colour, shape: BoxShape.circle))
          : Icon(m.icon, size: m.size, color: m.colour));

  Widget _osmMap(LatLng at, double zoom) => FlutterMap(
        mapController: _osm,
        options: MapOptions(
          initialCenter: at,
          initialZoom: zoom,
          onTap: widget.onTap == null ? null : (_, point) => widget.onTap!(point),
          onPositionChanged: (camera, _) => _camera(camera.center, camera.zoom),
          onMapReady: () {
            if (_wanted case (final to, final near)?) _osm.move(to, near);
          },
          interactionOptions: InteractionOptions(
              flags: !widget.moves ? InteractiveFlag.none : widget.onTap == null ? InteractiveFlag.pinchZoom | InteractiveFlag.drag : InteractiveFlag.all),
        ),
        children: [
          if (widget.tiles) TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'com.askodox.askodox'),
          if (widget.area case (final middle, final metres, final colour)?)
            CircleLayer(circles: [CircleMarker(point: middle, radius: metres, useRadiusInMeter: true, color: colour)]),
          if (widget.line.length > 1) PolylineLayer(polylines: [Polyline(points: widget.line, strokeWidth: 4, color: widget.lineColour ?? AskodoxLook.mockInk)]),
          MarkerLayer(markers: [for (final m in widget.marks) if (!m.glides) _osmMark(m)]),
          for (final m in widget.marks)
            if (m.glides)
              TweenAnimationBuilder<Offset>(
                tween: Tween(end: Offset(m.at.latitude, m.at.longitude)),
                duration: const Duration(seconds: 2),
                builder: (_, at, __) => MarkerLayer(markers: [_osmMark(m, LatLng(at.dx, at.dy))]),
              ),
          // The newer flutter_map marks this deprecated; deps float (no pubspec.lock), so keep it until we pin.
          // ignore: deprecated_member_use
          if (widget.tiles) const RichAttributionWidget(attributions: [TextSourceAttribution('OpenStreetMap contributors')]),
        ],
      );

  @override
  Widget build(BuildContext context) {
    _dpr = MediaQuery.devicePixelRatioOf(context);
    final google = widget.tiles && ref.watch(askodoxFlagProvider('maps.google')) && (ref.watch(askodoxGoogleMapInBuildProvider).valueOrNull ?? false);
    return LayoutBuilder(builder: (context, box) {
      final (at, zoom) = widget.center != null || widget.marks.isEmpty
          ? (widget.center ?? const LatLng(22.5, 79), widget.zoom)
          : askodoxMapFit([for (final m in widget.marks) m.at], box.biggest, padding: widget.padding);
      final map = google ? _googleMap(at, zoom) : _osmMap(at, zoom);
      if (widget.onRest == null) return map;
      return Listener(
        onPointerDown: (_) {
          _fingers++;
          _byHand = true;
        },
        onPointerUp: (_) => _fingers--,
        onPointerCancel: (_) => _fingers--,
        child: map,
      );
    });
  }
}
