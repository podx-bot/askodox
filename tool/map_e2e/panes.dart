import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as g;
import 'package:google_maps_flutter_android/google_maps_flutter_android.dart';
import 'package:google_maps_flutter_platform_interface/google_maps_flutter_platform_interface.dart' show GoogleMapsFlutterPlatform;
import 'package:latlong2/latlong.dart';
import 'package:podx/shared/maps/askodox_map.dart';

/// Which way of showing Google's map hears a finger? One pane each, all the same size.
void say(String line) => debugPrint('PANE $line');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final android = GoogleMapsFlutterPlatform.instance as GoogleMapsFlutterAndroid;
  const at = g.CameraPosition(target: g.LatLng(16.36, 80.84), zoom: 14);
  Widget raw(String name, {bool eager = false, bool listener = false, bool surface = false}) => Builder(builder: (_) {
        android.useAndroidViewSurface = surface;
        final map = g.GoogleMap(
          initialCameraPosition: at,
          zoomControlsEnabled: false,
          gestureRecognizers: {if (eager) Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new)},
          onTap: (_) => say('$name TAP'),
          onCameraMove: (_) => say('$name MOVE'),
          onMapCreated: (_) => say('$name made'),
        );
        final built = LayoutBuilder(builder: (_, __) {
          android.useAndroidViewSurface = surface;
          return map;
        });
        return listener ? Listener(onPointerDown: (_) {}, child: built) : built;
      });
  runApp(ProviderScope(
    child: MaterialApp(
      home: Column(children: [
        Expanded(child: raw('plain')),
        Expanded(child: raw('eager', eager: true)),
        Expanded(child: raw('listener', eager: true, listener: true)),
        Expanded(child: raw('surface', eager: true, surface: true)),
        Expanded(
          child: AskodoxMap(
            center: const LatLng(16.36, 80.84),
            zoom: 14,
            moves: true,
            onTap: (_) => say('ours TAP'),
            onMoving: () => say('ours MOVE'),
            onRest: (_, __) => say('ours REST'),
          ),
        ),
      ]),
    ),
  ));
}
