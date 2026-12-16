import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/location/application/location_controller.dart';
import 'package:podx/features/location/domain/geo_models.dart';
import 'package:podx/features/location/presentation/away_place_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/fake_device_location_gateway.dart';

class _Phone extends FakeDeviceLocationGateway {
  _Phone(this.fix) : super(alreadyAllowed: LocationPermissionStatus.granted);
  GeoPoint? fix, recent;
  @override
  Future<GeoPoint?> getCurrentPosition() async => fix;
  @override
  Future<GeoPoint?> getLastKnownPosition() async => recent;
}

/// Owner 2026-12-16: the app kept the shops of a place picked long ago.
void main() {
  const old = GeoPoint(16.47, 80.71), now = GeoPoint(16.36, 80.84);
  Future<String?> namer(double lat, double lon) async => 'Town B, State';

  void savedPick({int hoursAgo = 48}) => SharedPreferences.setMockInitialValues({
        'askodox.selected_location.v1': jsonEncode({
          'id': 'place-1',
          'name': 'Town A',
          'address': 'Town A, State',
          'latitude': old.latitude,
          'longitude': old.longitude,
          'type': 'custom',
        }),
        'askodox.location.picked_at.v1':
            DateTime.now().subtract(Duration(hours: hoursAgo)).millisecondsSinceEpoch,
      });

  Future<LocationController> open(_Phone phone) async {
    final c = LocationController(null, phone, placeNamer: namer);
    await c.restoreAndRefresh();
    return c;
  }

  test('far from a place picked earlier: asked, never changed by itself; yes follows the phone', () async {
    savedPick();
    final phone = _Phone(now);
    final c = await open(phone);
    expect(c.state.headerLocation, 'Town A');
    expect(c.state.away?.address, 'Town B, State');
    expect(phone.prompts, 0, reason: 'never a permission dialog');
    await c.acceptAway();
    expect(c.state.headerLocation, 'Town B');
    expect(c.state.followsDevice, isTrue);
    expect(c.state.away, isNull);
    expect(phone.watchers, 1);
    c.dispose();
  });

  test('no = not asked again there, asked again somewhere else; stop = never', () async {
    savedPick();
    final phone = _Phone(now);
    final c = await open(phone);
    await c.declineAway();
    await c.onResume();
    expect(c.state.away, isNull);
    phone.fix = const GeoPoint(17.0, 81.8);
    await c.onResume();
    expect(c.state.away, isNotNull);
    await c.declineAway(stop: true);
    phone.fix = const GeoPoint(18.0, 83.0);
    await c.onResume();
    expect(c.state.away, isNull);
    expect(c.state.headerLocation, 'Town A');
    c.dispose();
  });

  test('picked a little while ago, or close to the phone: nothing asked', () async {
    savedPick(hoursAgo: 1);
    final recent = await open(_Phone(now));
    expect(recent.state.away, isNull);
    recent.dispose();
    savedPick();
    final near = await open(_Phone(const GeoPoint(16.471, 80.711)));
    expect(near.state.away, isNull);
    near.dispose();
  });

  test('following: no fix indoors uses the recent one on resume, and keeps listening from the start', () async {
    SharedPreferences.setMockInitialValues({});
    final phone = _Phone(null);
    final c = await open(phone);
    expect(phone.watchers, 1, reason: 'the place names itself as soon as the phone knows it');
    phone.recent = now;
    await c.onResume();
    expect(c.state.headerLocation, 'Town B');
    c.dispose();
  });

  testWidgets('the card asks with yes / no / stop and goes after the answer', (tester) async {
    savedPick();
    final c = (await tester.runAsync(() => open(_Phone(now))))!;
    await tester.pumpWidget(ProviderScope(
      overrides: [locationControllerProvider.overrideWith((ref) => c)],
      child: const MaterialApp(home: Scaffold(body: AskodoxAwayPlaceCard())),
    ));
    expect(find.textContaining('Town B'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('askodoxChatConfirm-place-no')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxAwayPlace')), findsNothing);
  });

  test('every language names both places', () {
    for (final lang in ['te', 'hi', 'en']) {
      final words = askodoxAwayPlaceWords(lang, here: 'Town B', picked: 'Town A');
      expect(words, allOf(contains('Town A'), contains('Town B')));
    }
  });
}
