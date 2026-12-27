import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as g;
import 'package:podx/features/location/presentation/map_pin_picker.dart';

/// Emulator check (map-pin-e2e.yml): the real map page with REAL Android touches. Never part of the app.
void say(String line) => debugPrint('MAP_E2E $line');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(ProviderScope(
    child: MaterialApp(
      home: Column(children: [
        SizedBox(
          height: 180,
          child: g.GoogleMap(
            initialCameraPosition: const g.CameraPosition(target: g.LatLng(16.36, 80.84), zoom: 14),
            onTap: (p) => say('raw onTap $p'),
            onCameraIdle: () => say('raw idle'),
            onMapCreated: (c) async {
              say('raw created');
              try {
                say('raw getLatLng ${await c.getLatLng(const g.ScreenCoordinate(x: 100, y: 100))}');
              } catch (e) {
                say('raw getLatLng FAILED $e');
              }
            },
          ),
        ),
        Expanded(
          child: Listener(
            onPointerDown: (e) => say('down ${e.localPosition} ${e.timeStamp.inMilliseconds}'),
            onPointerUp: (e) => say('up ${e.localPosition} ${e.timeStamp.inMilliseconds}'),
            onPointerCancel: (e) => say('cancel ${e.timeStamp.inMilliseconds}'),
            child: AskodoxMapPinPicker(
              title: 'E2E',
              center: (16.36, 80.84),
              namer: (lat, lng) async => 'NAMED PLACE',
              junctionLookup: (lat, lng) async {
                say('PIN $lat $lng');
                return null;
              },
            ),
          ),
        ),
      ]),
    ),
  ));
}
