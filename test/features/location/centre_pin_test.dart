import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/growth/data/growth_repository.dart';
import 'package:podx/features/location/application/location_controller.dart';
import 'package:podx/features/location/domain/geo_models.dart';
import 'package:podx/features/location/presentation/map_pin_picker.dart';
import 'package:podx/shared/maps/askodox_map.dart';

import 'fakes/fake_device_location_gateway.dart';

class _Growth implements GrowthRepository {
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError();
}

const _town = (16.36, 80.84);

/// A phone whose GPS needs its time, or whose location is off until it is switched on in the settings.
class _SlowPhone extends FakeDeviceLocationGateway {
  final fix = Completer<GeoPoint?>();
  LocationPermissionStatus now = LocationPermissionStatus.granted;
  @override
  Future<LocationPermissionStatus> ensurePermission() async => now;
  @override
  Future<GeoPoint?> getCurrentPosition() => fix.future;
}

/// Owner's phone 2026-12-27: "the pin mark does not come". The pin is always there and the map moves under it.
void main() {
  AskodoxPlace? picked;
  var landmarks = 0, names = 0;

  Future<void> open(WidgetTester tester, {(double, double)? center = _town, Size size = const Size(360, 780), double letters = 1, FakeDeviceLocationGateway? phone, bool here = true, AskodoxPlace? initial, AskodoxJunction? landmark}) async {
    picked = null;
    landmarks = names = 0;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [growthRepositoryProvider.overrideWithValue(_Growth()), askodoxGoogleMapInBuildProvider.overrideWith((ref) async => false), if (phone != null) deviceLocationGatewayProvider.overrideWithValue(phone)],
      child: MaterialApp(
        builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(letters)), child: child!),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => picked = await Navigator.of(context).push<AskodoxPlace>(MaterialPageRoute(
              builder: (_) => AskodoxMapPinPicker(
                title: 'Shop',
                center: center,
                here: phone != null && here,
                initial: initial,
                namer: (lat, lng) async {
                  names++;
                  return 'Temple Street';
                },
                junctionLookup: (lat, lng) async {
                  landmarks++;
                  return landmark;
                },
              ),
            )),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  FilledButton use(WidgetTester tester) => tester.widget(find.byKey(const Key('askodoxUsePin')));
  String line(WidgetTester tester) => tester.widget<Text>(find.byKey(const Key('askodoxPinLabel'))).data!;
  double pixels(double degrees, double zoom) => degrees / 360 * 256 * math.pow(2, zoom);

  testWidgets('the pin is there before anything is touched, its tip in the middle of the map', (tester) async {
    await open(tester);
    expect(tester.getCenter(find.byKey(const Key('askodoxCentrePin'))), tester.getCenter(find.byType(AskodoxMap)));
    expect(use(tester).onPressed, isNull, reason: 'the town is only a view, never an answer');
    expect(line(tester), contains('red pin'));
  });

  testWidgets('moving the map under the pin marks the place; it is asked its name once it stands still', (tester) async {
    await open(tester);
    final hand = await tester.startGesture(tester.getCenter(find.byType(AskodoxMap)));
    for (var i = 0; i < 12; i++) {
      await hand.moveBy(const Offset(-10, 0));
      await tester.pump(const Duration(milliseconds: 40));
    }
    expect(line(tester), contains('lift the finger'));
    await tester.pump(const Duration(seconds: 1));
    expect(use(tester).onPressed, isNull, reason: 'the finger still holds the map');
    expect(names, 0);
    await hand.up();
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(line(tester), 'Temple Street');
    expect(names, 1);
    expect(landmarks, 1);
    await tester.tap(find.byKey(const Key('askodoxUsePin')));
    await tester.pump(const Duration(seconds: 1));
    expect(picked!.label, 'Temple Street');
    expect(picked!.latitude, closeTo(_town.$1, 1e-4));
    expect(pixels(picked!.longitude - _town.$2, 14), greaterThan(80), reason: 'the map went left = the place is to the east');
  });

  testWidgets('a tap brings that place under the pin and comes closer', (tester) async {
    await open(tester);
    await tester.tapAt(tester.getCenter(find.byType(AskodoxMap)) + const Offset(60, 0));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(line(tester), 'Temple Street');
    await tester.tap(find.byKey(const Key('askodoxUsePin')));
    await tester.pump(const Duration(seconds: 1));
    expect(pixels(picked!.longitude - _town.$2, 14), closeTo(60, 1));
  });

  testWidgets('a map of the whole country is no place for a pin: + brings it closer first', (tester) async {
    await open(tester, center: null);
    await tester.drag(find.byType(AskodoxMap), const Offset(-60, 0));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(use(tester).onPressed, isNull);
    expect(line(tester), contains('+'));
    for (var i = 0; i < 6; i++) {
      await tester.tap(find.byKey(const Key('askodoxMapCloser')));
      await tester.pump(const Duration(milliseconds: 400));
    }
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(use(tester).onPressed, isNotNull);
  });

  testWidgets('small phone, big letters: pin, + and - and the button all have room', (tester) async {
    await open(tester, size: const Size(320, 568), letters: 1.4);
    expect(tester.takeException(), isNull);
    final map = tester.getRect(find.byType(AskodoxMap));
    for (final key in ['askodoxCentrePin', 'askodoxMapCloser', 'askodoxMapFarther']) {
      final at = tester.getRect(find.byKey(Key(key)));
      expect(map.contains(at.topLeft) && map.contains(at.bottomRight), isTrue, reason: '$key $at in $map');
    }
  });

  testWidgets('their own place is taken by itself when the map opens: only Yes is left to say', (tester) async {
    await open(tester, phone: FakeDeviceLocationGateway(position: const GeoPoint(16.3712, 80.8456, accuracyM: 12)));
    expect(line(tester), 'Temple Street');
    expect(find.byKey(const Key('askodoxPinStanding')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxUsePin')));
    await tester.pump(const Duration(seconds: 1));
    expect([picked!.latitude, picked!.longitude], [16.3712, 80.8456]);
  });

  testWidgets('they are elsewhere now: the map is moved, and it no longer says "where you are now"', (tester) async {
    await open(tester, phone: FakeDeviceLocationGateway(position: const GeoPoint(16.3712, 80.8456, accuracyM: 12)));
    await tester.drag(find.byType(AskodoxMap), const Offset(-120, 0));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(const Key('askodoxPinStanding')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxUsePin')));
    await tester.pump(const Duration(seconds: 1));
    expect(picked!.longitude, greaterThan(80.8456), reason: 'it was moved from where the phone is, not from the town');
    expect(pixels(picked!.longitude - 80.8456, 17), closeTo(110, 40));
  });

  testWidgets('a rough place is shown but never taken', (tester) async {
    await open(tester, phone: FakeDeviceLocationGateway(position: const GeoPoint(16.3712, 80.8456, accuracyM: 900)));
    expect(use(tester).onPressed, isNull);
    expect(find.textContaining('rough place'), findsOneWidget);
  });

  testWidgets('a phone that may not say where it is: no error, the map and the pin are there', (tester) async {
    await open(tester, phone: FakeDeviceLocationGateway(permissionResult: LocationPermissionStatus.denied));
    expect(use(tester).onPressed, isNull);
    expect(find.byKey(const Key('askodoxPlaceSearchMessage')), findsNothing);
    expect(line(tester), contains('red pin'));
  });

  testWidgets('a place was marked and the phone knows only roughly: the old place is not given for the new view', (tester) async {
    await open(tester,
        initial: const AskodoxPlace(latitude: 16.36, longitude: 80.84, label: 'Old place'),
        phone: FakeDeviceLocationGateway(position: const GeoPoint(16.5, 80.64, accuracyM: 900)));
    expect(line(tester), 'Old place');
    await tester.tap(find.byKey(const Key('askodoxPinHere')));
    await tester.pump(const Duration(seconds: 1));
    expect(use(tester).onPressed, isNull, reason: 'the pin stands on another town now');
    expect(line(tester), contains('red pin'));
  });

  testWidgets('"Put the pin here" on the landmark while the map still glides: the pin is there, the button works', (tester) async {
    await open(tester,
        phone: FakeDeviceLocationGateway(position: const GeoPoint(16.3712, 80.8456, accuracyM: 12)),
        landmark: const AskodoxJunction(name: 'Clock Tower', latitude: 16.372, longitude: 80.846, distanceM: 90));
    await tester.drag(find.byType(AskodoxMap), const Offset(-30, 0));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.byKey(const Key('askodoxUseJunction')));
    await tester.pump(const Duration(seconds: 1));
    expect(line(tester), 'Clock Tower');
    expect(find.byKey(const Key('askodoxPinStanding')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxUsePin')));
    await tester.pump(const Duration(seconds: 1));
    expect([picked!.latitude, picked!.longitude], [16.372, 80.846]);
  });

  testWidgets('taps on a far map come closer until the place is taken by itself', (tester) async {
    await open(tester, center: null);
    for (var i = 0; i < 3; i++) {
      expect(use(tester).onPressed, isNull);
      await tester.tapAt(tester.getCenter(find.byType(AskodoxMap)) + const Offset(20, 20));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect(use(tester).onPressed, isNotNull);
  });

  testWidgets('+ only looks closer: it marks nothing, and the phone\'s own place still comes', (tester) async {
    final phone = _SlowPhone();
    await open(tester, phone: phone);
    expect(line(tester), contains('Looking where you are'));
    await tester.tap(find.byKey(const Key('askodoxMapCloser')));
    await tester.pump(const Duration(seconds: 1));
    expect(use(tester).onPressed, isNull, reason: 'the middle of the town is only a view');
    phone.fix.complete(const GeoPoint(16.3712, 80.8456, accuracyM: 12));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byKey(const Key('askodoxUsePin')));
    await tester.pump(const Duration(seconds: 1));
    expect([picked!.latitude, picked!.longitude], [16.3712, 80.8456]);
  });

  testWidgets('location was off: switched on in the settings, the place is taken when they come back', (tester) async {
    final phone = _SlowPhone()..now = LocationPermissionStatus.servicesDisabled;
    await open(tester, phone: phone);
    expect(find.byKey(const Key('askodoxPlaceSearchMessage')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxPinHere')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(phone.locationSettingsOpened, 1);
    phone
      ..now = LocationPermissionStatus.granted
      ..fix.complete(const GeoPoint(16.3712, 80.8456, accuracyM: 12));
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused, AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('askodoxPlaceSearchMessage')), findsNothing);
    expect(line(tester), 'Temple Street');
    expect(use(tester).onPressed, isNotNull);
  });

  testWidgets('the smallest phone with everything on the page: the tip still stands in the middle of the map', (tester) async {
    await open(tester,
        size: const Size(320, 500),
        letters: 1.4,
        phone: FakeDeviceLocationGateway(position: const GeoPoint(16.3712, 80.8456, accuracyM: 12)),
        landmark: const AskodoxJunction(name: 'Clock Tower', latitude: 16.372, longitude: 80.846, distanceM: 90));
    expect(tester.takeException(), isNull);
    final map = tester.getRect(find.byType(AskodoxMap)), pin = tester.getRect(find.byKey(const Key('askodoxCentrePin')));
    expect(pin.center.dy, closeTo(map.center.dy, 0.6));
    expect(pin.height, 104, reason: 'never squeezed');
    expect(map.height, greaterThan(90));
  });
}
