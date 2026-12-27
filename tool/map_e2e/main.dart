import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as g;
import 'package:latlong2/latlong.dart';
import 'package:podx/features/location/application/location_controller.dart';
import 'package:podx/features/location/data/geolocator_location_gateway.dart';
import 'package:podx/features/location/domain/geo_models.dart';
import 'package:podx/features/location/presentation/map_pin_picker.dart';
import 'package:podx/shared/maps/askodox_map.dart';

/// Emulator check (map-pin-e2e.yml): the real map page with REAL Android touches. Never part of the app.
void say(String line) => debugPrint('MAP_E2E $line');

/// The phone's place without asking Android: what the map does with it is what is checked here.
class _Phone extends GeolocatorLocationGateway {
  const _Phone();
  @override
  Future<LocationPermissionStatus> ensurePermission() async => LocationPermissionStatus.granted;
  @override
  Future<GeoPoint?> getLastKnownPosition() async => null;
  @override
  Future<GeoPoint?> getCurrentPosition() async => const GeoPoint(16.4000, 80.9000, accuracyM: 10);
  @override
  Future<bool> isApproximate() async => false;
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  Timer.periodic(const Duration(seconds: 3), (_) {
    void look(Element e) {
      if (e.widget is g.GoogleMap && (e.widget as g.GoogleMap).onCameraMove != null && !(e.widget as g.GoogleMap).compassEnabled) say('GOOGLE draws it');
      if (e.widget is AskodoxMap && (e.widget as AskodoxMap).moves) {
        final box = e.renderObject! as RenderBox, dpr = View.of(e).devicePixelRatio, at = box.localToGlobal(Offset.zero) * dpr, size = box.size * dpr;
        say('RECT ${at.dx.round()} ${at.dy.round()} ${size.width.round()} ${size.height.round()}');
      }
      final key = e.widget.key;
      if (key == const Key('askodoxMapCloser')) {
        final box = e.renderObject! as RenderBox, at = box.localToGlobal(box.size.center(Offset.zero)) * View.of(e).devicePixelRatio;
        say('PLUS ${at.dx.round()} ${at.dy.round()}');
      }
      if (key == const Key('askodoxPinLabel')) say('LINE ${(e.widget as Text).data}');
      e.visitChildren(look);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(look);
  });
  runApp(ProviderScope(
    overrides: [deviceLocationGatewayProvider.overrideWithValue(const _Phone())],
    child: MaterialApp(
      home: Column(children: [
        SizedBox(
          height: 130,
          child: Row(children: [
            Expanded(
              child: g.GoogleMap(
                initialCameraPosition: const g.CameraPosition(target: g.LatLng(16.36, 80.84), zoom: 14),
                markers: {const g.Marker(markerId: g.MarkerId('google'), position: g.LatLng(16.36, 80.84))},
                zoomControlsEnabled: false,
                onMapCreated: (_) => say('RAW created'),
                onCameraMove: (_) => say('RAW moved'),
              ),
            ),
            const SizedBox(width: 4),
            const Expanded(
              child: AskodoxMap(line: [
                LatLng(16.36, 80.84),
                LatLng(16.37, 80.86)
              ], marks: [
                AskodoxMapMark(LatLng(16.36, 80.84), Color(0xFF00796B), icon: Icons.trip_origin, size: 24),
                AskodoxMapMark(LatLng(16.37, 80.86), Color(0xFFCF2E17), icon: Icons.location_on, size: 34, tip: true),
              ]),
            ),
          ]),
        ),
        Expanded(
          child: AskodoxMapPinPicker(
            title: 'E2E',
            center: const (16.36, 80.84),
            here: true,
            namer: (lat, lng) async {
              say('NAMED ${lat.toStringAsFixed(6)} ${lng.toStringAsFixed(6)}');
              return 'NAMED PLACE';
            },
            junctionLookup: (lat, lng) async {
              say('LANDMARK asked');
              return null;
            },
          ),
        ),
      ]),
    ),
  ));
}
