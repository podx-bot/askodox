import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:podx/features/growth/data/growth_repository.dart';
import 'package:podx/shared/maps/askodox_map.dart';
import 'package:podx/shared/maps/place_row.dart';

void main() {
  final box = TextEditingController();
  LatLng? point;
  late StateSetter redraw;

  Future<void> open(WidgetTester tester, {String words = '', LatLng? at}) async {
    box.text = words;
    point = at;
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(builder: (context, set) {
            redraw = set;
            return AskodoxPlaceRow(
                controller: box, point: point, onPoint: (p) => set(() => point = p), te: false, label: 'Address', boxKey: const Key('box'), mapKey: const Key('map'));
          }),
        ),
      ),
    ));
  }

  const here = LatLng(16.36, 80.84);

  testWidgets('no place marked = no map, and the button asks for it', (tester) async {
    await open(tester);
    expect(find.byType(AskodoxMap), findsNothing);
    expect(find.text('Show it on the map'), findsOneWidget);
  });

  testWidgets('a house number keeps the pin, another address drops it and says so', (tester) async {
    await open(tester, words: 'Temple Street, Vuyyuru', at: here);
    expect(find.byType(AskodoxMap), findsOneWidget);
    await tester.enterText(find.byKey(const Key('box')), '4-12, Temple Street, Vuyyuru, blue gate');
    await tester.pump();
    expect(point, here);
    await tester.enterText(find.byKey(const Key('box')), 'Main Road, Gudivada');
    await tester.pump();
    await tester.pump();
    expect(point, isNull);
    expect(find.byType(AskodoxMap), findsNothing);
    expect(find.textContaining('The address changed'), findsOneWidget);
  });

  testWidgets('a page that opens with a place: the very first edit to another address drops the pin', (tester) async {
    await open(tester, words: 'Temple Street, Vuyyuru', at: here);
    await tester.enterText(find.byKey(const Key('box')), 'Main Road, Gudivada');
    await tester.pump();
    await tester.pump();
    expect(point, isNull);
  });

  testWidgets('a place with no name never puts its exact numbers into the words', (tester) async {
    await open(tester);
    AskodoxPickedPlaces.keep(box, const AskodoxPlace(latitude: 16.36, longitude: 80.84, label: '16.36000, 80.84000'));
    box.text = '16.36000, 80.84000';
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(point, here);
    expect(box.text, 'The place shown on the map');
    // The real address written over our stand-in is the same place; after that, other words are another place.
    await tester.enterText(find.byKey(const Key('box')), '4-12, Temple Street');
    await tester.pump();
    await tester.pump();
    expect(point, here);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.enterText(find.byKey(const Key('box')), 'Main Road, Gudivada');
    await tester.pump();
    await tester.pump();
    expect(point, isNull);
  });

  testWidgets('the page may set new words and a new place together', (tester) async {
    await open(tester, words: 'Temple Street', at: here);
    redraw(() {
      box.text = 'Main Road, Gudivada';
      point = const LatLng(16.43, 80.99);
    });
    await tester.pump();
    await tester.pump();
    expect(point, const LatLng(16.43, 80.99));
  });

  testWidgets('a place picked from the bottom bar gives the page its point, only while the words stand', (tester) async {
    await open(tester);
    AskodoxPickedPlaces.keep(box, const AskodoxPlace(latitude: 16.36, longitude: 80.84, label: 'Bus stand, Vuyyuru'));
    box.text = 'Bus stand, Vuyyuru';
    await tester.pump();
    await tester.pump();
    expect(point, here);
    box.text = 'Somewhere else';
    expect(AskodoxPickedPlaces.of(box), isNull);
  });

  /// The person marks a place on the row's own big map.
  Future<void> mark(WidgetTester tester, AskodoxPlace place) async {
    await tester.tap(find.byKey(const Key('map')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    tester.state<NavigatorState>(find.byType(Navigator).first).pop(place);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  const busStand = AskodoxPlace(latitude: 16.36, longitude: 80.84, label: 'Bus stand, Vuyyuru');
  const market = AskodoxPlace(latitude: 16.43, longitude: 80.99, label: 'Market, Gudivada');
  const there = LatLng(16.43, 80.99);

  testWidgets('the row\'s own map wins over an earlier place from the bar, also after a tap in the box', (tester) async {
    await open(tester);
    AskodoxPickedPlaces.keep(box, busStand);
    box.text = busStand.label;
    await tester.pump();
    await tester.pump();
    await mark(tester, market);
    expect((point, box.text), (there, 'Market, Gudivada'));
    await tester.tap(find.byKey(const Key('box')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('box')), '4-12, Market, Gudivada');
    await tester.pump();
    await tester.pump();
    expect(point, there);
  });

  testWidgets('a far new place never keeps the old place\'s words, also after the step was left', (tester) async {
    await open(tester);
    await mark(tester, busStand);
    await tester.pumpWidget(const SizedBox());
    await open(tester, words: '4-12, Bus stand, Vuyyuru', at: here);
    await mark(tester, market);
    expect((point, box.text), (there, 'Market, Gudivada'));
  });

  testWidgets('the address the person wrote stays when the pin is put right', (tester) async {
    await open(tester);
    await tester.enterText(find.byKey(const Key('box')), '4-12, Temple Street');
    await mark(tester, busStand);
    await mark(tester, market);
    expect((point, box.text), (there, '4-12, Temple Street'));
  });

  testWidgets('a place with no name, filled by the page: the next other address drops the pin', (tester) async {
    await open(tester);
    await mark(tester, const AskodoxPlace(latitude: 16.36, longitude: 80.84, label: '16.36000, 80.84000'));
    box.text = '4-12, Temple Street, Vuyyuru';
    await tester.pump();
    await tester.pump();
    expect(point, here);
    box.text = 'Main Road, Gudivada';
    await tester.pump();
    await tester.pump();
    expect(point, isNull);
  });

  test('another number is another house', () {
    expect(askodoxWordsKeepPin('Gandhi Nagar, Road 1', 'Gandhi Nagar, Road 12'), isFalse);
    expect(askodoxWordsKeepPin('2-14 Temple Street', '12-14 Temple Street'), isFalse);
    expect(askodoxWordsKeepPin('Temple Street 4-1', 'Temple Street 4-12'), isFalse);
    expect(askodoxWordsKeepPin('Temple Street', '4Temple Street'), isTrue); // while the number is being typed
    expect(askodoxWordsKeepPin('Temple Street, Vuyyuru', '4-12 temple street vuyyuru, blue gate'), isTrue);
  });

  testWidgets('a still map: a round area is seen whole, 0,0 is no place, a tap is ours', (tester) async {
    var taps = 0;
    Widget page(LatLng? at) => ProviderScope(
        child: MaterialApp(home: Scaffold(body: AskodoxStillMap(key: const Key('still'), at: at, metres: 200, onTap: () => taps++))));
    await tester.pumpWidget(page(here));
    final map = tester.widget<AskodoxMap>(find.byType(AskodoxMap));
    expect(map.moves, isFalse);
    expect(map.zoom, inInclusiveRange(12, 17));
    await tester.tap(find.byKey(const Key('still')));
    expect(taps, 1);
    await tester.pumpWidget(page(const LatLng(0, 0)));
    expect(find.byType(AskodoxMap), findsNothing);
  });

  test('numbers leave the words, a door number stays', () {
    expect(askodoxWithoutNumbers('16.36123, 80.84211, near Temple', false), 'The place shown on the map, near Temple');
    expect(askodoxWithoutNumbers('4-12, Temple Street 521165', false), '4-12, Temple Street 521165');
  });

  test('the way there: the pin, else the words, else nothing', () {
    expect(askodoxWayUri(lat: 16.36, lng: 80.84, words: 'x').toString(), contains('destination=16.36%2C80.84'));
    expect(askodoxWayUri(lat: 0, lng: 0, words: 'A & B street').toString(), contains('A+%26+B+street'));
    expect(askodoxWayUri(), isNull);
  });
}
