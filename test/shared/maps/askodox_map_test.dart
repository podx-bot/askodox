import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as g;
import 'package:latlong2/latlong.dart';
import 'package:podx/shared/maps/askodox_map.dart';

const _a = LatLng(16.506, 80.648), _b = LatLng(16.44, 80.62);

Widget _page({bool google = false, ValueChanged<LatLng>? onTap}) => ProviderScope(
      overrides: [askodoxGoogleMapInBuildProvider.overrideWith((ref) async => google)],
      child: MaterialApp(
        home: SizedBox(
          width: 320,
          height: 170,
          child: AskodoxMap(tiles: google, moves: true, onTap: onTap, marks: const [AskodoxMapMark(_a, Colors.red), AskodoxMapMark(_b, Colors.blue, icon: Icons.location_on)], line: const [_a, _b]),
        ),
      ),
    );

void main() {
  test('every point is inside the picture, a single point is not zoomed to the end', () {
    const size = Size(320, 170);
    final (at, zoom) = askodoxMapFit([_a, _b], size, padding: 28);
    double y(double lat) => math.log(math.tan(math.pi / 4 + lat * math.pi / 360)) / (2 * math.pi);
    final world = 256 * math.pow(2, zoom);
    for (final p in [_a, _b]) {
      expect(((p.longitude - at.longitude) / 360 * world).abs(), lessThanOrEqualTo(160 - 27));
      expect(((y(p.latitude) - y(at.latitude)) * world).abs(), lessThanOrEqualTo(85 - 27));
    }
    final (one, close) = askodoxMapFit([_a], size);
    expect(close, 16);
    expect(one.latitude, closeTo(_a.latitude, 1e-6));
  });

  testWidgets('no key in the build = the open map, and a tap is a place', (tester) async {
    LatLng? tapped;
    await tester.pumpWidget(_page(onTap: (p) => tapped = p));
    await tester.pump();
    expect(find.byType(FlutterMap), findsOneWidget);
    expect(find.byType(g.GoogleMap), findsNothing);
    await tester.tap(find.byType(AskodoxMap));
    await tester.pump(const Duration(seconds: 1));
    expect(tapped, isNotNull);
  });

  testWidgets('with the key Google draws it, with our marks and way', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform_views, (_) async => 1);
    await tester.pumpWidget(_page(google: true));
    await tester.pump();
    await tester.pump();
    final map = tester.widget<g.GoogleMap>(find.byType(g.GoogleMap));
    expect(map.polylines.single.points, hasLength(2));
    expect(map.liteModeEnabled, isFalse);
  });

  test('no page draws a map of its own: one place decides whose map it is', () {
    final own = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart') && !f.path.endsWith('askodox_map.dart'))
        .where((f) => RegExp(r'flutter_map/flutter_map|google_maps_flutter/|tile\.openstreetmap').hasMatch(f.readAsStringSync()));
    expect(own.map((f) => f.path), isEmpty);
  });
}
