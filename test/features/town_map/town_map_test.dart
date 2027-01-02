import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/config/theme/askodox_look.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/fast_bill/delivery_live.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/steps/presentation/order_track_steps_screen.dart';
import 'package:podx/features/town_map/town_map.dart';

/// Owner 2027-01-02 (docs/designs/toy-town-map): the delivery on the real town (made-up places only).
class _Api implements ApiClient {
  _Api(this.order);
  Map<String, Object?> order;
  int asked = 0;

  Future<ApiResult<T>> _go<T>() async {
    asked++;
    return ApiSuccess(order as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go();
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _go();
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _go();
  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _go();
  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go();
  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) =>
      throw UnimplementedError();
}

const _shop = {'lat': 16.3646, 'lng': 80.8425}, _home = {'lat': 16.3702, 'lng': 80.8510}, _rider = {'lat': 16.3660, 'lng': 80.8440};

Map<String, Object?> _order({Map<String, Object?>? live, String stage = 'out_for_delivery'}) => {
      'id': 'o1',
      'business_name': 'Test Hotel',
      'business_phone': '9000000001',
      'kind': 'delivery',
      'stage': stage,
      'stage_text': {'te': 'దారిలో ఉంది', 'en': 'On the way'},
      'items': [
        {'name': 'Tea', 'qty': 2, 'price_paise': 1000}
      ],
      'estimate_paise': 2000,
      'live': live ?? {'state': 'picked', 'shop': _shop, 'drop': _home, 'rider_at': _rider, 'seen_at': DateTime.now().toUtc().toIso8601String(), 'minutes': 9},
    };

/// What the made-up page was told, and the way to answer for it.
final _told = <Map<String, Object?>>[];
late void Function(String, Map<String, Object?>) _say;

Future<void> _pump(WidgetTester tester, _Api api, {bool fits = true, Size size = const Size(360, 780), double letters = 1}) async {
  AskodoxLook.setFresh(true);
  addTearDown(() => AskodoxLook.setFresh(false));
  _told.clear();
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
      askodoxTownFitsProvider.overrideWith((ref) async => fits),
      askodoxTownCanvasProvider.overrideWithValue((say, seen, onEvent) {
        _told.add({...say, 'seen': seen});
        _say = onEvent;
        return const ColoredBox(key: Key('town'), color: Color(0xFF88AA66));
      }),
    ],
    child: MaterialApp(
        locale: const Locale('te'),
        supportedLocales: const [Locale('te'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(letters)), child: child!),
        home: const AskodoxOrderTrackStepsScreen(orderId: 'o1')),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  testWidgets('the town stands above the steps, its own minutes in the line, a tap makes it big and the big one asks by itself', (tester) async {
    final api = _Api(_order());
    await _pump(tester, api);
    expect(find.byKey(const Key('town')), findsOneWidget);
    expect(find.byType(AskodoxDeliveryMap), findsNothing);
    expect(_told.last, containsPair('big', false));
    expect((_told.last['rider'] as Map)['at'], isNotEmpty);
    expect(tester.getTopLeft(find.byKey(const Key('askodoxOrderTrackStepsMap'))).dy, lessThan(tester.getTopLeft(find.byKey(const Key('askodoxOrderTrackStepsTotal')).first).dy));
    _say('ready', const {});
    _say('minutes', const {'n': 7});
    await tester.pump();
    expect(find.textContaining('7'), findsWidgets);
    expect(find.textContaining('9 ని'), findsNothing, reason: "the server's straight-line minutes are not said beside the town's own");

    await tester.tap(find.byKey(const Key('askodoxTownBig')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxTownScreen')), findsOneWidget);
    expect(find.byKey(const Key('town')), findsOneWidget, reason: 'one town at a time');
    expect(_told.last, containsPair('big', true));
    _say('ready', const {});
    final before = api.asked;
    await tester.pump(const Duration(seconds: 9));
    await tester.pump();
    expect(api.asked, greaterThan(before), reason: 'the page under it stands still, so the big one asks');

    await tester.tap(find.byKey(const Key('askodoxTownSwap')));
    await tester.pump();
    expect(find.byKey(const Key('askodoxTownPlain')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxTownSwap')));
    await tester.pump();
    _say('ready', const {});

    api.order = {..._order(stage: 'delivered'), 'live': null};
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxTownScreen')), findsNothing, reason: 'it has come: back to the order');
  });

  testWidgets('a phone that cannot draw it, a page that fails or says nothing: the map of before', (tester) async {
    await _pump(tester, _Api(_order()), fits: false);
    expect(find.byType(AskodoxDeliveryMap), findsOneWidget);
    await tester.pumpWidget(const SizedBox());

    await _pump(tester, _Api(_order()));
    _say('failed', const {'why': 'far'});
    await tester.pump();
    expect(find.byType(AskodoxDeliveryMap), findsOneWidget);
    await tester.pumpWidget(const SizedBox());

    await _pump(tester, _Api(_order()));
    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    expect(find.byType(AskodoxDeliveryMap), findsOneWidget);
  });

  testWidgets('small phone with big letters: nothing runs over, the button can be pressed', (tester) async {
    await _pump(tester, _Api(_order()), size: const Size(320, 568), letters: 1.6);
    expect(tester.takeException(), isNull, reason: 'the order page itself');
    await tester.scrollUntilVisible(find.byKey(const Key('askodoxTownBig')), 60, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.byKey(const Key('askodoxTownBig')));
    await tester.pump();
    expect(tester.takeException(), isNull, reason: 'the order page, further down');
    await tester.tap(find.byKey(const Key('askodoxTownBig')));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(const Key('town'))).height, greaterThan(150), reason: 'the words never push the town out');
    await tester.ensureVisible(find.byKey(const Key('askodoxTownCall')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxTownCall')).hitTestable(), findsOneWidget);
  });

  test('what the page is told, and when today\'s map is the better one', () {
    Map<String, Object?>? say(Map<String, Object?> live) => askodoxTownSay(live, te: true, big: false);
    expect(say({'state': 'picked', 'shop': _shop, 'drop': _home}), isNotNull, reason: 'his phone is silent: the way alone');
    expect(say({'state': 'picked', 'shop': _shop, 'rider_at': _rider}), isNull);
    expect(say({'state': 'given', 'shop': _shop, 'drop': _home}), isNull);
    expect(say({'state': 'given', 'shop': _shop, 'drop': _home, 'rider_at': _rider})!['state'], 'given');
    expect(say({'state': 'picked', 'shop': _shop, 'drop': _home, 'rider_at': _rider, 'more_stops': true})!['busy'], true);
  });

  test('the line says what is known and no more', () {
    final now = DateTime.utc(2027, 1, 2, 10);
    String line(Map<String, Object?> live, int n) => askodoxTownLine(live, true, n, now: now);
    final live = {'state': 'picked', 'shop': _shop, 'drop': _home, 'rider_at': _rider, 'seen_at': '2027-01-02T09:59:50+00:00'};
    expect(line(live, 6), 'మీ దగ్గరికి తెస్తున్నారు · సుమారు 6 నిమిషాల్లో వస్తారు');
    expect(line(live, 1), contains('1 నిమిషంలో'));
    expect(line({...live, 'seen_at': '2027-01-02T09:56:00+00:00'}, 0), contains('4 నిమిషాల క్రితం'));
    expect(line({...live, 'state': 'given'}, 6), isNot(contains('6')));
    expect(line({...live, 'more_stops': true}, 0), contains('ఇంకో ఆర్డర్'));
  });
}
