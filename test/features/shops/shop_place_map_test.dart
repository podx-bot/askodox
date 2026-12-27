import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/auth/auth_controller.dart';
import 'package:podx/core/auth/auth_models.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/auto_setup/auto_setup_screen.dart';
import 'package:podx/features/growth/data/growth_repository.dart';
import 'package:podx/features/home/domain/shopping_mode.dart';
import 'package:podx/features/location/application/location_controller.dart';
import 'package:podx/features/location/domain/geo_models.dart';
import 'package:podx/features/location/presentation/map_pin_picker.dart';
import 'package:podx/features/agents/agent_picker.dart' show askodoxSidePagesProvider;
import 'package:podx/features/money_home/shop_place_card.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/pos/presentation/shop_rating_screens.dart';
import 'package:podx/features/seats/seats_screens.dart';
import 'package:podx/features/shops/application/shop_place_taker.dart';
import 'package:podx/features/settings/one_settings_screen.dart';
import 'package:podx/features/shops/domain/shop_pin.dart';
import 'package:podx/features/shops/presentation/my_business_screens.dart';
import 'package:podx/features/signup_interview/interview_screen.dart';
import 'package:podx/features/steps/presentation/shop_link_steps_screen.dart';
import 'package:podx/shared/maps/askodox_map.dart';
import 'package:podx/shared/maps/place_row.dart';
import 'package:podx/shared/widgets/chat_pins.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner 2026-12-27: "put this map wherever a place is needed" -- where the SHOP stands: its details page, the two
/// setups, the one card for a shop nobody can find yet, the shop's page and the ticket. Made-up places only.
class _Api implements ApiClient {
  _Api(this.reply);
  final Object? Function(String call) reply;
  final bodies = <String, Map<Object?, Object?>>{};
  final calls = <String>[];

  /// Answers that take their time, and calls the net loses.
  final slow = <String, Future<void>>{};
  final down = <String>{};

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    final call = '$method ${path.split('?').first}';
    calls.add(call);
    if (body is Map) bodies[call] = body;
    await slow[call];
    final answer = down.contains(call) ? null : reply(call);
    if (answer == null) return const ApiError(ApiFailure(ApiFailureType.server, statusCode: 500));
    return ApiSuccess(answer as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('GET', path, null);
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('POST', path, body);
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('PUT', path, body);
  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('DELETE', path, null);
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

class _Auth extends AuthController {
  _Auth(super.manager) {
    state = AuthSession(
      user: const AuthUser(id: 'phone-919876500001', role: UserRole.seller, displayName: 'Test'),
      status: AuthStatus.loggedIn,
      tokenPlaceholder: 'test-token',
      expiresAt: DateTime.now().add(const Duration(days: 1)),
    );
  }
}

const _picked = AskodoxPlace(latitude: 16.36, longitude: 80.84, label: 'Bus stand, Vuyyuru');

/// "Use this location" tapped while the map was still looking for the name (slow net).
const _nameless = AskodoxPlace(latitude: 16.36123, longitude: 80.84211, label: '16.36123, 80.84211');

void main() {
  final outside = <String>[];

  setUp(() {
    outside.clear();
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/url_launcher'), (call) async {
      if (call.method == 'launch') outside.add('${(call.arguments as Map)['url']}');
      return true;
    });
  });

  Future<ProviderContainer> pump(WidgetTester tester, _Api api, Widget page,
      {bool seller = false, bool te = false, Size size = const Size(360, 1800), double keyboard = 0}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
    addTearDown(tester.view.reset);
    final box = ProviderContainer(overrides: [
      askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
      askodoxSignedApiProvider.overrideWithValue(SignedApiClient(api, 't')),
      authSessionProvider.overrideWith((ref) => _Auth(ref.watch(sessionManagerProvider))),
    ]);
    addTearDown(box.dispose);
    box.read(askodoxSellerModeProvider.notifier).state = seller;
    final router = GoRouter(initialLocation: '/page', routes: [
      GoRoute(path: '/page', builder: (_, __) => page),
      GoRoute(path: '/me/business/:id/profile', builder: (_, s) => Text('details ${s.pathParameters['id']}')),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(container: box, child: MaterialApp.router(
            routerConfig: router,
            locale: te ? const Locale('te') : null,
            supportedLocales: const [Locale('en'), Locale('te')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates)));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    return box;
  }

  /// The big map opened: the person marks a place there (null = went back).
  Future<AskodoxMapPinPicker> mark(WidgetTester tester, [AskodoxPlace? place = _picked]) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    final at = find.byType(AskodoxMapPinPicker);
    final picker = tester.widget<AskodoxMapPinPicker>(at);
    Navigator.of(tester.element(at)).pop(place);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    return picker;
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.pump();
    await tester.tap(find.byKey(Key(key)));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  test('a half place, 0,0 and numbers outside the world are no place', () {
    expect(askodoxPinOf('16.36', 80.84), const LatLng(16.36, 80.84));
    for (final (lat, lng) in [('16.36', ''), (null, null), (0, 0), ('91', '80'), ('16', '181'), ('NaN', '80')]) {
      expect(askodoxPinOf(lat, lng), isNull, reason: '$lat,$lng');
    }
  });

  test("a shop's address is words for customers, never the map's numbers or our words for no name", () {
    const none = 'The place shown on the map';
    for (final (label, words) in [
      ('Bus stand, Vuyyuru', 'Bus stand, Vuyyuru'),
      ('16.36123, 80.84211', ''),
      ('16.36123, 80.84211, near RTC bus stand', 'Near RTC bus stand'),
      (none, ''),
      ('మ్యాప్‌లో చూపించిన చోటు', ''),
      ('$none, 4-12 Temple street', '4-12 Temple street'),
      ('near the temple', 'near the temple'),
      ('', ''),
    ]) {
      expect(askodoxShopAddress(label), words, reason: label);
    }
  });

  group('business details', () {
    _Api shop(Map<String, Object?> fields) => _Api((call) => switch (call) {
          'GET /api/shops/b1' => <String, Object?>{'name': 'Test Kirana', 'profile': {'fields': fields}},
          _ => <String, Object?>{},
        });
    const saved = 'PUT /api/shops/b1/profile';
    const page = AskodoxBusinessProfileScreen(businessId: 'b1');

    testWidgets('the owner sees where customers are sent; a house number keeps that place', (tester) async {
      final api = shop({'address': 'Temple street', 'lat': '16.36', 'lng': '80.84'});
      await pump(tester, api, page);
      expect(tester.widget<AskodoxStillMap>(find.byType(AskodoxStillMap)).at, const LatLng(16.36, 80.84));
      await tester.enterText(find.byKey(const Key('askodoxBusinessField-address')), '4-12, Temple street');
      await tap(tester, 'askodoxBusinessProfileSave');
      expect(api.bodies[saved], containsPair('address', '4-12, Temple street'));
      expect(api.bodies[saved], containsPair('lat', '16.360000'));
    });

    testWidgets('other words: one question at Save -- no answer saves nothing, yes keeps the place', (tester) async {
      final api = shop({'address': 'Temple street', 'lat': '16.36', 'lng': '80.84'});
      await pump(tester, api, page);
      await tester.enterText(find.byKey(const Key('askodoxBusinessField-address')), 'Main road');
      await tap(tester, 'askodoxBusinessProfileSave');
      expect(find.text('Is the place on the map still right?'), findsOneWidget);
      expect(api.bodies.containsKey(saved), isFalse);
      Navigator.of(tester.element(find.text('Is the place on the map still right?'))).pop();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(api.bodies.containsKey(saved), isFalse);
      await tap(tester, 'askodoxBusinessProfileSave');
      await tap(tester, 'askodoxBusinessPlaceYes');
      expect(api.bodies[saved], allOf(containsPair('address', 'Main road'), containsPair('lat', '16.360000')));
      await tester.pump(const Duration(seconds: 1));
      api.bodies.clear();
      await tap(tester, 'askodoxBusinessProfileSave');
      expect(find.byKey(const Key('askodoxBusinessPlaceYes')), findsNothing, reason: 'answered: never asked again for the same words');
      expect(api.bodies.containsKey(saved), isTrue);
    });

    testWidgets('no = the place goes, change = another place, the typed words stay', (tester) async {
      final api = shop({'address': 'Temple street', 'lat': '16.1', 'lng': '80.1'});
      await pump(tester, api, page);
      await tester.enterText(find.byKey(const Key('askodoxBusinessField-address')), 'Main road');
      await tap(tester, 'askodoxBusinessProfileSave');
      await tap(tester, 'askodoxBusinessPlaceEdit');
      await mark(tester);
      expect(api.bodies[saved], allOf(containsPair('address', 'Main road'), containsPair('lat', '16.360000')));
      await tester.enterText(find.byKey(const Key('askodoxBusinessField-address')), 'Canal road');
      await tap(tester, 'askodoxBusinessProfileSave');
      await tap(tester, 'askodoxBusinessPlaceNo');
      expect(api.bodies[saved], allOf(containsPair('address', 'Canal road'), containsPair('lat', ''), containsPair('lng', '')));
      expect(api.calls, contains('DELETE /api/shops/b1/pin'), reason: 'no = off the map for good, whoever put it there');
      expect(find.byType(AskodoxStillMap), findsNothing);
    });

    testWidgets('no place yet: the map button gives the place and the empty address its words', (tester) async {
      final api = shop({});
      await pump(tester, api, page);
      expect(find.byType(AskodoxStillMap), findsNothing);
      await tap(tester, 'askodoxBusinessMapPick');
      await mark(tester);
      await tap(tester, 'askodoxBusinessProfileSave');
      expect(api.bodies[saved], allOf(containsPair('address', 'Bus stand, Vuyyuru'), containsPair('lng', '80.840000')));
    });

    testWidgets('a place the map has no name for: the street is asked for, our own words are never saved as the address', (tester) async {
      final api = shop({});
      await pump(tester, api, page, size: const Size(360, 3200));
      await tap(tester, 'askodoxBusinessMapPick');
      await mark(tester, _nameless);
      expect(find.byKey(const Key('askodoxBusinessAddressHint')), findsOneWidget);
      await tap(tester, 'askodoxBusinessProfileSave');
      expect(api.bodies[saved], allOf(containsPair('address', ''), containsPair('lat', '16.361230')));
      await tester.enterText(find.byKey(const Key('askodoxBusinessField-address')), 'Temple street');
      await tester.pump();
      expect(find.byKey(const Key('askodoxBusinessAddressHint')), findsNothing);
      await tap(tester, 'askodoxBusinessProfileSave');
      expect(find.byKey(const Key('askodoxBusinessPlaceYes')), findsNothing, reason: 'the street only names the marked place');
      expect(api.bodies[saved], allOf(containsPair('address', 'Temple street'), containsPair('lat', '16.361230')));
    });
  });

  group('automatic setup', () {
    Future<_Api> preview(WidgetTester tester) async {
      final api = _Api((call) => switch (call) {
            'POST /api/pos/auto-setup/guess' => <String, Object?>{'name': 'Test Tiffins', 'place': 'Vuyyuru', 'state_code': '37'},
            'POST /api/pos/auto-setup/create' => <String, Object?>{'id': 'new'},
            'GET /api/pos/meta' => <String, Object?>{
                'states': {'36': 'Telangana', '37': 'Andhra Pradesh'}
              },
            _ => <String, Object?>{},
          });
      final box = await pump(tester, api, const AskodoxAutoSetupScreen());
      box.read(locationControllerProvider.notifier).moveMap(const GeoPoint(16.1, 80.1));
      await tap(tester, 'askodoxAutoSetupType');
      await tester.enterText(find.byKey(const Key('askodoxAutoSetupNameBox')), 'Test Tiffins');
      await tester.tap(find.text('OK'));
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      return api;
    }

    const create = 'POST /api/pos/auto-setup/create';

    testWidgets("the phone's place is shown and asked; change on the map is what is saved", (tester) async {
      final api = await preview(tester);
      expect(find.byKey(const Key('askodoxAutoSetupPlace')), findsOneWidget);
      expect(find.text('Is your shop here?'), findsOneWidget);
      await tap(tester, 'askodoxAutoSetupPlaceEdit');
      await mark(tester);
      expect(find.text('Is your shop here?'), findsNothing);
      await tap(tester, 'askodoxAutoSetupYes');
      expect(api.bodies[create], allOf(containsPair('lat', '16.360000'), containsPair('place', 'Bus stand, Vuyyuru')));
    });

    testWidgets('"no" = not here: the phone\'s words go with its place, the State is shown to check', (tester) async {
      final api = await preview(tester);
      expect(find.byKey(const Key('askodoxAutoSetupState')), findsNothing);
      await tap(tester, 'askodoxAutoSetupPlaceNo');
      expect(find.byType(AskodoxStillMap), findsNothing);
      expect(find.byKey(const Key('askodoxAutoSetupPlaceMap')), findsOneWidget);
      expect(find.byKey(const Key('askodoxAutoSetupPlaceHint')), findsOneWidget);
      expect(find.byKey(const Key('askodoxAutoSetupState')), findsOneWidget);
      await tap(tester, 'askodoxAutoSetupYes');
      expect(api.bodies[create], allOf(containsPair('lat', ''), containsPair('lng', ''), containsPair('place', ''), containsPair('state_code', '37')));
      expect(api.bodies[create], containsPair('not_here', true), reason: 'this place is never shown by itself later');
      expect(find.byKey(const Key('askodoxAutoSetupDone')), findsOneWidget);
      expect(find.byKey(const Key('askodoxAutoSetupUndo-address')), findsNothing, reason: 'nothing was filled there');
    });

    testWidgets('the big yes never saves an unanswered guess: it asks first', (tester) async {
      final api = await preview(tester);
      await tap(tester, 'askodoxAutoSetupYes');
      expect(find.byKey(const Key('askodoxAutoSetupHereYes')), findsOneWidget);
      Navigator.of(tester.element(find.byKey(const Key('askodoxAutoSetupHereYes')))).pop();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(api.bodies.containsKey(create), isFalse, reason: 'no answer: nothing is made');

      await tap(tester, 'askodoxAutoSetupYes');
      await tap(tester, 'askodoxAutoSetupHereNo');
      await tester.pump(const Duration(seconds: 1));
      expect(api.bodies.containsKey(create), isFalse);
      expect(find.byKey(const Key('askodoxAutoSetupPlaceHint')), findsOneWidget);
      await tap(tester, 'askodoxAutoSetupYes');
      expect(api.bodies[create], allOf(containsPair('lat', ''), containsPair('place', '')));
    });

    testWidgets('"yes" there makes the shop at once with that place', (tester) async {
      final api = await preview(tester);
      await tap(tester, 'askodoxAutoSetupYes');
      await tap(tester, 'askodoxAutoSetupHereYes');
      expect(api.bodies[create], allOf(containsPair('lat', '16.100000'), containsPair('place', 'Vuyyuru')));
      // Taken back there: off the map, and never put there again by itself.
      await tap(tester, 'askodoxAutoSetupUndo-address');
      expect(api.bodies['PUT /api/shops/new/profile']!.containsKey('lat'), isFalse);
      expect(api.calls.last, 'DELETE /api/shops/new/pin');
    });

    testWidgets('change there: the new place is looked at first, and its State goes with it', (tester) async {
      final api = await preview(tester);
      await tap(tester, 'askodoxAutoSetupYes');
      await tap(tester, 'askodoxAutoSetupHereEdit');
      await mark(tester, const AskodoxPlace(latitude: 17.24, longitude: 80.15, label: 'Wyra Road, Khammam, Telangana, near Clock tower'));
      expect(api.bodies.containsKey(create), isFalse);
      await tap(tester, 'askodoxAutoSetupYes');
      expect(api.bodies[create], allOf(containsPair('lat', '17.240000'), containsPair('state_code', '36')));
    });

    testWidgets('a place the map has no name for: no numbers in the address, the street is asked for', (tester) async {
      final api = await preview(tester);
      await tap(tester, 'askodoxAutoSetupPlaceEdit');
      await mark(tester, _nameless);
      expect(find.byKey(const Key('askodoxAutoSetupPlaceHint')), findsOneWidget);
      await tap(tester, 'askodoxAutoSetupYes');
      expect(api.bodies[create], allOf(containsPair('lat', '16.361230'), containsPair('place', '')));
    });
  });

  testWidgets('interview: somebody at home shows the shop on the map', (tester) async {
    final api = _Api((call) => <String, Object?>{
          'status': 'open',
          'turns': [
            {'who': 'askodox', 'text': 'Where is the shop?'}
          ],
          'asking': {'item': 'location', 'ref': 'b1'},
        });
    await pump(tester, api, const AskodoxSignupInterviewScreen());
    expect(find.byKey(const Key('askodoxInterviewPin')), findsOneWidget);
    await tap(tester, 'askodoxInterviewPinMap');
    await mark(tester);
    expect(api.bodies['POST /api/me/interview/pin'],
        {'lat': 16.36, 'lng': 80.84, 'label': 'Bus stand, Vuyyuru', 'ref': 'b1', 'by': 'map'});
    await tap(tester, 'askodoxInterviewPinMap');
    await mark(tester, _nameless);
    expect(api.bodies['POST /api/me/interview/pin'], containsPair('label', ''));
  });

  testWidgets('interview on small phones: the box stays above the keyboard while somebody types the place', (tester) async {
    final api = _Api((call) => <String, Object?>{
          'status': 'open',
          'turns': [
            for (var i = 0; i < 5; i++) {'who': i.isEven ? 'askodox' : 'person', 'text': 'మీ షాప్ ఎక్కడ ఉంది?'}
          ],
          'asking': {'item': 'location', 'ref': 'b1'},
        });
    for (final (size, keyboard) in [(const Size(360, 640), 260.0), (const Size(320, 640), 250.0)]) {
      await pump(tester, api, const AskodoxSignupInterviewScreen(), te: true, size: size, keyboard: keyboard);
      expect(tester.takeException(), isNull, reason: '$size');
      expect(find.byKey(const Key('askodoxInterviewPin')), findsNothing);
      expect(find.byKey(const Key('askodoxInterviewPinMap')), findsNothing);
      expect(tester.getBottomLeft(find.byKey(const Key('askodoxInterviewInput'))).dy, lessThanOrEqualTo(size.height - keyboard));
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pump();
      expect(find.byKey(const Key('askodoxInterviewPinMap')), findsOneWidget, reason: 'the keyboard went: both are back');
      expect(tester.takeException(), isNull, reason: '$size');
      await tester.pumpWidget(const SizedBox());
    }
  });

  group('the one card for a shop with no place', () {
    _Api shop(Object? state, {String role = 'owner'}) => _Api((call) => switch (call) {
          'GET /api/pos/businesses' => <String, Object?>{
              'businesses': [
                {'id': 'b1', 'name': 'Test Kirana', 'role': role}
              ]
            },
          'GET /api/shops/b1' => state,
          _ => <String, Object?>{},
        });
    const card = Key('askodoxShopPlaceCard');
    const page = Scaffold(body: AskodoxShopPlaceCard(shopId: 'b1'));
    final bare = <String, Object?>{'is_owner': true, 'has_pin': false};

    testWidgets('only its owner, only when the server says there is none', (tester) async {
      for (final (state, role, shown) in [
        (bare, 'owner', true),
        (<String, Object?>{'is_owner': true, 'has_pin': true}, 'owner', false),
        (<String, Object?>{'is_owner': true}, 'owner', false), // an older server says nothing
        (null, 'owner', false), // the read failed
        (<String, Object?>{'is_owner': false, 'has_pin': false}, 'manager', false),
      ]) {
        await pump(tester, shop(state, role: role), page, seller: true);
        expect(find.byKey(card), shown ? findsOneWidget : findsNothing, reason: '$state $role');
        await tester.pumpWidget(const SizedBox());
      }
      await pump(tester, shop(bare), page, seller: true, te: true, size: const Size(320, 640));
      expect(find.text('మీ షాప్ ఎక్కడ ఉంది? మ్యాప్‌లో చూపిస్తారా?'), findsOneWidget);
    });

    testWidgets('yes = the map, saved alone; the card goes', (tester) async {
      Map<String, Object?> state = bare;
      final api = _Api((call) {
        if (call == 'PUT /api/shops/b1/pin') return state = {'is_owner': true, 'has_pin': true};
        return shop(state).reply(call);
      });
      await pump(tester, api, page, seller: true);
      await tap(tester, 'askodoxShopPlaceYes');
      await mark(tester, null);
      expect(find.byKey(card), findsOneWidget, reason: 'came back without a place: nothing is saved');
      expect(api.bodies, isEmpty);
      await tap(tester, 'askodoxShopPlaceYes');
      await mark(tester);
      expect(api.bodies['PUT /api/shops/b1/pin'], {'lat': 16.36, 'lng': 80.84, 'address': 'Bus stand, Vuyyuru'});
      expect(find.byKey(card), findsNothing);
    });

    testWidgets('a place with no name: no numbers in the address, one tap to write the street', (tester) async {
      final api = _Api((call) => call == 'PUT /api/shops/b1/pin'
          ? <String, Object?>{'is_owner': true, 'has_pin': true, 'address': ''}
          : shop(bare).reply(call));
      await pump(tester, api, page, seller: true, size: const Size(320, 640));
      await tap(tester, 'askodoxShopPlaceYes');
      await mark(tester, _nameless);
      expect(api.bodies['PUT /api/shops/b1/pin'], {'lat': 16.36123, 'lng': 80.84211, 'address': ''});
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Write it'));
      await tester.pumpAndSettle();
      expect(find.text('details b1'), findsOneWidget);
    });

    testWidgets('no = quiet for a week on this phone; change = the details page', (tester) async {
      await pump(tester, shop(bare), page, seller: true);
      await tap(tester, 'askodoxShopPlaceEdit');
      expect(find.text('details b1'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await pump(tester, shop(bare), page, seller: true);
      await tap(tester, 'askodoxShopPlaceNo');
      expect(find.byKey(card), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      final till = prefs.getInt(askodoxShopPlaceQuietKey('b1'))! - DateTime.now().millisecondsSinceEpoch;
      expect(till, closeTo(const Duration(days: 7).inMilliseconds, 60000));
      await prefs.setInt(askodoxShopPlaceQuietKey('b1'), DateTime.now().millisecondsSinceEpoch - 1);
      await tester.pumpWidget(const SizedBox());
      await pump(tester, shop(bare), page, seller: true);
      expect(find.byKey(card), findsOneWidget, reason: 'the week is over');
    });

    testWidgets('the page may go while the map is open: the place he marks is still saved', (tester) async {
      final api = _Api((call) => call == 'PUT /api/shops/b1/pin'
          ? <String, Object?>{'is_owner': true, 'has_pin': true, 'address': 'Bus stand'}
          : shop(bare).reply(call));
      await pump(
          tester, api, Builder(builder: (context) => Scaffold(body: MediaQuery.viewInsetsOf(context).bottom > 0 ? const SizedBox() : const AskodoxShopPlaceCard(shopId: 'b1'))));
      await tap(tester, 'askodoxShopPlaceYes');
      await tester.pump(const Duration(seconds: 1));
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      await tester.pump();
      expect(find.byType(AskodoxShopPlaceCard, skipOffstage: false), findsNothing);
      await mark(tester);
      expect(api.bodies['PUT /api/shops/b1/pin'], {'lat': 16.36, 'lng': 80.84, 'address': 'Bus stand, Vuyyuru'});
    });

    testWidgets('it stands on the shop link page, about THAT shop', (tester) async {
      final api = _Api((call) => call == 'GET /api/pos/businesses/b2/link'
          ? <String, Object?>{'can_change': true, 'shop': {'name': 'Second shop'}, 'link': <String, Object?>{}, 'suggested_slug': 'second'}
          : call == 'GET /api/shops/b2'
              ? bare
              : shop(<String, Object?>{'is_owner': true, 'has_pin': true}).reply(call));
      await pump(tester, api, const AskodoxShopLinkStepsScreen(businessId: 'b2'), size: const Size(360, 2400));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(card), findsOneWidget);
    });
  });

  group('the place the phone found by itself (owner 2026-12-27)', () {
    const card = Key('askodoxShopPlaceFoundCard');
    const spot = '{"b1":{"lat":16.36,"lng":80.84,"acc":12,"at":1,"words":"Vuyyuru, near Temple","found":true}}';
    const waits = <String, Object?>{'is_owner': true, 'has_pin': false, 'take_place': 'ask', 'name': 'Test Tailor', 'address': 'Canal road'};
    const shown = <String, Object?>{
      'is_owner': true, 'has_pin': true, 'take_place': '', 'place_by': 'work', 'place_words': 'Vuyyuru, near Temple', 'name': 'Test Chicken', //
      'profile': {'fields': {'lat': '16.36', 'lng': '80.84'}}
    };
    _Api api(Map<String, Object?> state, {String role = 'owner'}) {
      var now = state;
      return _Api((call) => switch (call) {
            'GET /api/pos/businesses' => <String, Object?>{
                'businesses': [
                  {'id': 'b1', 'name': 'Test shop', 'role': role}
                ]
              },
            'GET /api/pos/businesses/b1' => <String, Object?>{'id': 'b1', 'name': 'Test shop', 'role': role},
            'GET /api/shops/b1' => now,
            'PUT /api/shops/b1/pin' => now = {'is_owner': true, 'has_pin': true, 'take_place': '', 'place_by': ''},
            'DELETE /api/shops/b1/pin' => now = {'is_owner': true, 'has_pin': false, 'take_place': '', 'place_by': '', 'place_off': true},
            _ => <String, Object?>{},
          });
    }

    setUp(() => SharedPreferences.setMockInitialValues({askodoxShopSpotsKey: spot}));

    testWidgets('never above the Home chat: neither the question nor what was found', (tester) async {
      askodoxOneSetupOn = true;
      addTearDown(() => askodoxOneSetupOn = false);
      for (final state in [waits, shown, const <String, Object?>{'is_owner': true, 'has_pin': false, 'take_place': 'save'}]) {
        await pump(tester, api(state), const Scaffold(body: AskodoxChatPinStrip()), seller: true, te: true);
        expect(find.byKey(card), findsNothing);
        expect(find.byKey(const Key('askodoxShopPlaceCard')), findsNothing);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('on My shop setup, small phone too, for its owner only; the row in Settings says so', (tester) async {
      for (final (state, role, there) in [(waits, 'owner', true), (shown, 'owner', true), ({...waits, 'is_owner': false}, 'manager', false)]) {
        final box = await pump(tester, api(state, role: role), const AskodoxSetupShopScreen(), seller: true, te: true, size: const Size(320, 640));
        await tester.pump(const Duration(seconds: 1));
        expect(box.read(askodoxSidePagesProvider).valueOrNull?.shop, 'b1');
        expect(find.byKey(card), there ? findsOneWidget : findsNothing, reason: role);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
      await pump(tester, api(waits), const AskodoxOneSettingsScreen(), seller: true, size: const Size(360, 1600));
      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining("I found your shop's place"), findsOneWidget);
    });

    testWidgets('on the shop link page it takes the place of the question', (tester) async {
      await pump(tester, api(waits), const Scaffold(body: SingleChildScrollView(child: AskodoxShopPlaceCard(shopId: 'b1'))));
      expect(find.byKey(card), findsOneWidget);
      expect(find.byKey(const Key('askodoxShopPlaceCard')), findsNothing);
      await tap(tester, 'askodoxShopPlaceFoundNo');
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(card), findsNothing);
      expect(find.byKey(const Key('askodoxShopPlaceCard')), findsNothing, reason: 'he has answered: the same is not asked again');
    });

    testWidgets('waiting: it says nobody sees it, shows both places; yes shows it to customers', (tester) async {
      final a = api(waits);
      await pump(tester, a, const Scaffold(body: SingleChildScrollView(child: AskodoxShopPlaceFoundCard(shopId: 'b1'))));
      expect(find.textContaining('Shall I show it to customers'), findsOneWidget);
      expect(find.textContaining('Nobody sees it now'), findsOneWidget);
      expect(find.text('The address you wrote: Canal road'), findsOneWidget);
      expect(find.text('Vuyyuru, near Temple'), findsOneWidget);
      expect(a.bodies, isEmpty, reason: 'nothing left the phone');
      await tap(tester, 'askodoxShopPlaceFoundYes');
      expect(a.bodies['PUT /api/shops/b1/pin'], {'lat': 16.36, 'lng': 80.84, 'address': 'Vuyyuru, near Temple'});
      expect(find.byKey(card), findsNothing);
      expect((await SharedPreferences.getInstance()).getString(askodoxShopSpotsKey), '{}');
    });

    testWidgets('already on the map: it says customers see it; no takes it off, change is his own place', (tester) async {
      final a = api(shown);
      const page = Scaffold(body: SingleChildScrollView(child: AskodoxShopPlaceFoundCard(shopId: 'b1')));
      await pump(tester, a, page);
      expect(find.textContaining('Customers see this place now'), findsOneWidget);
      await tap(tester, 'askodoxShopPlaceFoundNo');
      expect(a.calls, contains('DELETE /api/shops/b1/pin'));
      expect(find.byKey(card), findsNothing);
      expect(find.textContaining('nobody sees it'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      final b = api(shown);
      await pump(tester, b, page);
      await tap(tester, 'askodoxShopPlaceFoundEdit');
      await mark(tester, null);
      expect(b.bodies, isEmpty);
      await tap(tester, 'askodoxShopPlaceFoundEdit');
      await mark(tester, const AskodoxPlace(latitude: 16.37, longitude: 80.85, label: 'Main road'));
      expect(b.bodies['PUT /api/shops/b1/pin'], {'lat': 16.37, 'lng': 80.85, 'address': 'Main road'});
    });

    testWidgets('business details: after No, its own Save never puts the place back; after Yes it keeps the words', (tester) async {
      final a = api(shown);
      await pump(tester, a, const AskodoxBusinessProfileScreen(businessId: 'b1'), size: const Size(360, 3200));
      expect(find.byKey(card), findsOneWidget);
      expect(find.byType(AskodoxStillMap), findsOneWidget, reason: 'one map on a page');
      await tap(tester, 'askodoxShopPlaceFoundNo');
      expect(find.byType(AskodoxStillMap), findsNothing);
      await tap(tester, 'askodoxBusinessProfileSave');
      expect(a.bodies['PUT /api/shops/b1/profile'], allOf(containsPair('lat', ''), containsPair('address', '')));
      await tester.pumpWidget(const SizedBox());
      final b = api(shown);
      await pump(tester, b, const AskodoxBusinessProfileScreen(businessId: 'b1'), size: const Size(360, 3200));
      await tap(tester, 'askodoxShopPlaceFoundYes');
      await tap(tester, 'askodoxBusinessProfileSave');
      expect(b.bodies['PUT /api/shops/b1/profile'], allOf(containsPair('lat', '16.360000'), containsPair('address', 'Vuyyuru, near Temple')));
    });

    testWidgets('business details: his own place marked there is the answer; the old one is never saved over it', (tester) async {
      final a = api(shown);
      await pump(tester, a, const AskodoxBusinessProfileScreen(businessId: 'b1'), size: const Size(360, 3200));
      expect(find.byType(AskodoxStillMap), findsOneWidget);
      expect(find.descendant(of: find.byKey(card), matching: find.byType(AskodoxStillMap)), findsOneWidget, reason: 'the map stands where it asks');
      await tap(tester, 'askodoxBusinessMapPick');
      await mark(tester, const AskodoxPlace(latitude: 16.37, longitude: 80.85, label: 'Main road'));
      expect(find.byKey(card), findsNothing);
      expect(find.byType(AskodoxStillMap), findsOneWidget);
      await tap(tester, 'askodoxBusinessProfileSave');
      expect(a.bodies['PUT /api/shops/b1/profile'], containsPair('lat', '16.370000'));
      expect(find.byKey(card), findsNothing);
    });

    testWidgets('business details on a small phone, slow net: scrolled away while No goes, Save still sends no place', (tester) async {
      final wait = Completer<void>();
      final a = api(shown)..slow['DELETE /api/shops/b1/pin'] = wait.future;
      await pump(tester, a, const AskodoxBusinessProfileScreen(businessId: 'b1'), size: const Size(360, 640));
      await tap(tester, 'askodoxShopPlaceFoundNo');
      final save = find.byKey(const Key('askodoxBusinessProfileSave'));
      await tester.scrollUntilVisible(save, 500, scrollable: find.byType(Scrollable).first);
      expect(find.byKey(card), findsNothing);
      await tap(tester, 'askodoxBusinessProfileSave');
      expect(a.bodies, isEmpty, reason: 'Save waits for the answer: it would put the place back');
      wait.complete();
      await tester.pump(const Duration(milliseconds: 300));
      await tap(tester, 'askodoxBusinessProfileSave');
      expect(a.bodies['PUT /api/shops/b1/profile'], containsPair('lat', ''));
    });

    testWidgets('no net: taking it off says so in front of him, the place stays', (tester) async {
      final a = api(const {'is_owner': true, 'has_pin': true, 'profile': {'fields': {'lat': '16.36', 'lng': '80.84'}}})..down.add('DELETE /api/shops/b1/pin');
      await pump(tester, a, const AskodoxBusinessProfileScreen(businessId: 'b1'), size: const Size(360, 3200));
      await tap(tester, 'askodoxBusinessPlaceOff');
      await tap(tester, 'askodoxBusinessPlaceOffYes');
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.byType(AskodoxStillMap), findsOneWidget);
    });

    testWidgets('any place leaves the map in one step, at once; the written address stays', (tester) async {
      final a = api(const {'is_owner': true, 'has_pin': true, 'name': 'Test', 'profile': {'fields': {'lat': '16.36', 'lng': '80.84', 'address': 'Canal road'}}});
      await pump(tester, a, const AskodoxBusinessProfileScreen(businessId: 'b1'), size: const Size(360, 3200));
      await tap(tester, 'askodoxBusinessPlaceOff');
      await tap(tester, 'askodoxBusinessPlaceOffNo');
      await tester.pump(const Duration(seconds: 1));
      expect(a.calls, isNot(contains('DELETE /api/shops/b1/pin')));
      await tap(tester, 'askodoxBusinessPlaceOff');
      await tap(tester, 'askodoxBusinessPlaceOffYes');
      await tester.pump(const Duration(seconds: 1));
      expect(a.calls, contains('DELETE /api/shops/b1/pin'));
      expect(find.byType(AskodoxStillMap), findsNothing);
      await tap(tester, 'askodoxBusinessProfileSave');
      expect(a.bodies['PUT /api/shops/b1/profile'], allOf(containsPair('lat', ''), containsPair('address', 'Canal road')));
    });
  });

  group('the places a customer goes to', () {
    Future<void> shopPage(WidgetTester tester, Map<String, Object?> business, Map<String, Object?> profile) => pump(
        tester,
        _Api((call) => call == 'GET /api/pos/shops/b1/page'
            ? <String, Object?>{'business': {'id': 'b1', 'name': 'Test Kirana', ...business}, 'profile': profile, 'rating': <String, Object?>{}}
            : <String, Object?>{}),
        const AskodoxShopPageScreen(businessId: 'b1'));

    testWidgets('the shop page shows the place; the way uses the pin, else the words, else there is no way button', (tester) async {
      await shopPage(tester, {'address': 'Temple street'}, {'lat': '16.36', 'lng': '80.84'});
      expect(find.byType(AskodoxMap), findsOneWidget);
      await tap(tester, 'askodoxShopMap');
      await tap(tester, 'askodoxShopDirections');
      expect(outside, hasLength(2));
      expect(outside, everyElement(contains('16.36%2C80.84')));
      await tester.pumpWidget(const SizedBox());

      await shopPage(tester, {'address': 'Temple street'}, {'lat': '', 'lng': ''});
      expect(find.byType(AskodoxMap), findsNothing);
      await tap(tester, 'askodoxShopDirections');
      expect(outside.last, contains('Temple'));
      await tester.pumpWidget(const SizedBox());

      await shopPage(tester, const {}, const {});
      expect(find.byKey(const Key('askodoxShopDirections')), findsNothing);
    });

    Future<void> ticket(WidgetTester tester, Map<String, Object?> more) async {
      await pump(
          tester,
          _Api((call) => <String, Object?>{
                'tickets': [
                  {'id': 't1', 'title': 'TEST Movie', 'seats': ['A1'], 'amount_paise': 10000, 'status': 'booked', 'when': '28 Dec 06:00 PM', 'qr': 'ASKODOX-TICKET:x', ...more}
                ]
              }),
          const AskodoxMyTicketsScreen());
      await tester.tap(find.byKey(const ValueKey('askodoxTicketQr-t1')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('askodoxTicketQrDialog')), findsOneWidget);
      expect(find.byType(AskodoxMap), findsNothing, reason: 'the QR stays big and bright');
    }

    testWidgets('the opened ticket names the hall and the way there', (tester) async {
      await ticket(tester, {'venue': 'TEST Raja Theatre', 'address': 'Station road', 'lat': 16.36, 'lng': 80.84});
      expect(find.text('TEST Raja Theatre · Station road'), findsOneWidget);
      await tap(tester, 'askodoxTicketWay');
      expect(outside.single, contains('16.36%2C80.84'));
    });

    testWidgets('an older server names no place: the ticket is as before', (tester) async {
      await ticket(tester, const {});
      expect(find.byKey(const Key('askodoxTicketWay')), findsNothing);
      expect(find.byKey(const Key('askodoxTicketVenue')), findsNothing);
    });
  });
}
