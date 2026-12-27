import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/auth/auth_controller.dart';
import 'package:podx/core/auth/auth_models.dart';
import 'package:podx/core/auth/sign_out.dart';
import 'package:podx/core/providers/app_settings_provider.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/location/application/location_controller.dart';
import 'package:podx/features/location/domain/device_location_gateway.dart';
import 'package:podx/features/location/domain/geo_models.dart';
import 'package:podx/features/notifications/application/askodox_notifications.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/shops/application/shop_place_taker.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner 2026-12-27: the shop's place is learned from where its bills are made (docs/designs/shop-place-auto/ V2).
class _Phone extends DeviceLocationGateway {
  GeoPoint? at;
  LocationPermissionStatus allowed = LocationPermissionStatus.granted;
  bool rough = false;
  int asked = 0, looked = 0;

  @override
  Future<LocationPermissionStatus> checkPermission() async => allowed;
  @override
  Future<LocationPermissionStatus> ensurePermission() async {
    asked++;
    return allowed;
  }

  @override
  Future<bool> isApproximate() async => rough;
  @override
  Future<GeoPoint?> getQuietPosition() async {
    looked++;
    return at;
  }

  @override
  Future<GeoPoint?> getCurrentPosition() => throw StateError('may open a window of the phone over the bill');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Notes implements AskodoxDeviceNotifications {
  bool? on = true;
  final said = <(String, String, String)>[];
  @override
  Future<bool?> enabledInSystem() async => on;
  @override
  Future<bool> show({required int id, required String title, required String body, String? route}) async {
    said.add((title, body, '$route'));
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Api implements ApiClient {
  Map<String, Object?> state = {'is_owner': true, 'has_pin': false, 'take_place': 'save', 'name': 'Test Chicken'};
  Map<String, Object?> saved = {'has_pin': true, 'taken': true};
  bool down = false;
  final calls = <String>[];
  final bodies = <Object?>[];

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    calls.add('$method $path');
    if (body != null) bodies.add(body);
    if (down) return ApiError<T>(const ApiFailure(ApiFailureType.network));
    final Object out = path.endsWith('/pin') ? saved : path.startsWith('/api/shops/') ? state : <String, Object?>{};
    return ApiSuccess<T>(out as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('GET', path, null);
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _go('POST', path, body);
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _go('PUT', path, body);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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

const _shop = GeoPoint(16.3612, 80.8412, accuracyM: 12);

void main() {
  late _Phone phone;
  late _Notes notes;
  late _Api api;
  late DateTime now;
  late List<String> changed;

  setUp(() {
    WidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    askodoxTakeShopPlace = true;
    phone = _Phone()..at = _shop;
    notes = _Notes();
    api = _Api();
    now = DateTime.utc(2026, 12, 27, 5); // half past ten in India
    changed = [];
  });
  tearDown(() => askodoxTakeShopPlace = false);

  AskodoxShopPlaceTaker taker({bool te = false, String name = 'Vuyyuru, near Temple'}) => AskodoxShopPlaceTaker(
      repo: () => AskodoxPosRepository(api, authToken: 't'),
      gate: () => phone,
      phone: () => notes,
      nameOf: (_, __) async => name,
      te: () => te,
      changed: changed.add,
      clock: () => now);
  Future<Map<String, Object?>> kept() async =>
      Map<String, Object?>.from(jsonDecode((await SharedPreferences.getInstance()).getString(askodoxShopSpotsKey) ?? '{}') as Map);
  List<String> pins() => [for (final c in api.calls) if (c.startsWith('PUT')) c];

  test('two days of bills at one spot = the shop: put on the map, told once, never asked for again', () async {
    final t = taker();
    await t.worked('b1');
    expect(pins(), isEmpty);
    expect((await kept())['b1'], containsPair('acc', 12));
    phone.at = const GeoPoint(16.36125, 80.84122, accuracyM: 30); // some metres away, less sure: the better fix stands
    now = now.add(const Duration(days: 1));
    await t.worked('b1');
    expect(pins(), ['PUT /api/shops/b1/pin']);
    expect(api.bodies.last, {'lat': 16.3612, 'lng': 80.8412, 'address': 'Vuyyuru, near Temple', 'by': 'work'});
    expect(notes.said, hasLength(1));
    expect(notes.said.single.$1, 'Test Chicken: put on the map');
    expect(notes.said.single.$2, allOf(contains('Vuyyuru, near Temple'), contains('Customers see this place')));
    expect(notes.said.single.$3, '/me/business/b1/profile');
    expect(changed, ['b1']);
    expect(await kept(), isEmpty);
    now = now.add(const Duration(days: 1));
    await t.worked('b1');
    expect(phone.looked, 2);
    expect(phone.asked, 0, reason: 'a bill never asks for a permission');
  });

  test('the same day, or a day apart by the clock only, is not two days', () async {
    final t = taker();
    now = DateTime.utc(2026, 12, 27, 17); // half past ten at night in India
    await t.worked('b1');
    for (final later in [const Duration(minutes: 30), const Duration(hours: 3)]) {
      now = DateTime.utc(2026, 12, 27, 17).add(later); // the second is after midnight, four hours after the first
      await t.worked('b1');
    }
    expect(pins(), isEmpty);
    expect(phone.looked, 1, reason: 'no look at the phone for nothing');
    now = DateTime.utc(2026, 12, 28, 5);
    await t.worked('b1');
    expect(pins(), hasLength(1));
  });

  test('another place starts over; a poor, faked or rough place never counts', () async {
    final t = taker();
    await t.worked('b1');
    now = now.add(const Duration(days: 1));
    phone.at = const GeoPoint(16.3712, 80.8412, accuracyM: 10); // a kilometre away
    await t.worked('b1');
    expect(pins(), isEmpty);
    expect((await kept())['b1'], containsPair('lat', 16.3712));
    for (final poor in [const GeoPoint(16.3712, 80.8412, accuracyM: 90), const GeoPoint(16.3712, 80.8412, accuracyM: 5, mocked: true), const GeoPoint(16.3712, 80.8412), null]) {
      now = now.add(const Duration(days: 1));
      phone.at = poor;
      await t.worked('b1');
    }
    phone
      ..at = const GeoPoint(16.3712, 80.8412, accuracyM: 5)
      ..rough = true;
    now = now.add(const Duration(days: 1));
    await t.worked('b1');
    phone
      ..rough = false
      ..allowed = LocationPermissionStatus.denied;
    await t.worked('b1');
    expect(pins(), isEmpty);
    phone.allowed = LocationPermissionStatus.granted;
    await t.worked('b1');
    expect(pins(), hasLength(1));
  });

  test('a phone that finds nothing is looked at three times a day at most, twenty minutes apart', () async {
    final t = taker();
    phone.at = null;
    for (var i = 0; i < 40; i++) {
      await t.worked('b1');
      now = now.add(const Duration(minutes: 5));
    }
    expect(phone.looked, 3);
    now = now.add(const Duration(days: 1));
    await t.worked('b1');
    expect(phone.looked, 4);
  });

  test('a shop that may be a home, or a phone that cannot tell him: found, kept on the phone, his yes is asked', () async {
    for (final (say, on) in [('ask', true), ('save', false), ('save', null)]) {
      SharedPreferences.setMockInitialValues({});
      api = _Api()..state['take_place'] = say;
      notes = _Notes()..on = on;
      now = DateTime.utc(2026, 12, 27, 5);
      final t = taker(te: true);
      await t.worked('b1');
      now = now.add(const Duration(days: 1));
      await t.worked('b1');
      expect(pins(), isEmpty, reason: '$say $on: nothing leaves the phone');
      expect((await kept())['b1'], allOf(containsPair('found', true), containsPair('words', 'Vuyyuru, near Temple')));
      expect(notes.said.single.$1, 'Test Chicken: చోటు గుర్తించాను');
      expect(notes.said.single.$2, contains('ఇప్పుడు ఎవరికీ కనిపించడం లేదు'));
      now = now.add(const Duration(days: 1));
      await t.worked('b1');
      expect(notes.said, hasLength(1), reason: 'said once; the card waits');
    }
  });

  test('the server may still say "ask him" (another shop of his stands there): the place waits for his yes', () async {
    api.saved = {'has_pin': false, 'taken': false};
    final t = taker();
    await t.worked('b1');
    now = now.add(const Duration(days: 1));
    await t.worked('b1');
    expect((await kept())['b1'], containsPair('found', true));
    expect(notes.said.single.$1, contains('I found its place'));
  });

  test('the answer of the save was lost on the way: he is still told, once', () async {
    // The request went twice: the second found the place there already.
    api.saved = {'has_pin': true, 'taken': false, 'place_by': 'work'};
    var t = taker();
    await t.worked('b1');
    now = now.add(const Duration(days: 1));
    await t.worked('b1');
    expect(notes.said.single.$1, 'Test Chicken: put on the map');
    expect(await kept(), isEmpty);
    // Nothing came back at all, and the app was closed: the next bill finds it there.
    SharedPreferences.setMockInitialValues({askodoxShopSpotsKey: '{"b1":{"lat":16.3612,"lng":80.8412,"acc":12,"at":1}}'});
    notes.said.clear();
    api.state = {'is_owner': true, 'has_pin': true, 'take_place': '', 'place_by': 'work', 'place_words': 'Vuyyuru, near Temple', 'name': 'Test Chicken'};
    t = taker();
    await t.worked('b1');
    await t.worked('b1');
    expect(notes.said.single.$2, contains('Vuyyuru, near Temple'));
    expect(await kept(), isEmpty);
  });

  test('his answer on a page, in the same app run, is heard: no second question', () async {
    for (final answer in [
      <String, Object?>{'is_owner': true, 'has_pin': false, 'take_place': '', 'place_off': true}, // he said no
      <String, Object?>{'is_owner': true, 'has_pin': true, 'take_place': '', 'place_by': ''}, // he marked it himself
    ]) {
      SharedPreferences.setMockInitialValues({});
      api = _Api()..state['take_place'] = 'ask';
      notes = _Notes();
      final t = taker();
      await t.worked('b1');
      api.state = answer;
      for (var i = 0; i < 3; i++) {
        now = now.add(const Duration(days: 1));
        await t.worked('b1');
      }
      expect(notes.said, isEmpty);
      expect(await kept(), isEmpty);
    }
  });

  test('nothing is looked for: a place there, taken off, staff, an older server, the week after his no', () async {
    for (final state in [
      <String, Object?>{'is_owner': true, 'has_pin': true, 'take_place': ''},
      <String, Object?>{'is_owner': true, 'has_pin': false, 'take_place': ''},
      <String, Object?>{'is_owner': false, 'has_pin': false},
      <String, Object?>{'is_owner': true, 'has_pin': false},
    ]) {
      api = _Api()..state = state;
      final t = taker();
      await t.worked('b1');
      await t.worked('b1');
      expect(api.calls, ['GET /api/shops/b1'], reason: 'asked once in a run');
    }
    expect(phone.looked, 0);
    SharedPreferences.setMockInitialValues({askodoxShopPlaceQuietKey('b1'): now.add(const Duration(days: 3)).millisecondsSinceEpoch});
    api = _Api();
    await taker().worked('b1');
    await taker().worked('');
    askodoxTakeShopPlace = false;
    await taker().worked('b2');
    expect(api.calls, isEmpty);
  });

  test('no net: the bill never hears of it, the next bill looks again', () async {
    api.down = true;
    final t = taker();
    await t.worked('b1');
    expect(await kept(), isEmpty);
    api.down = false;
    await t.worked('b1');
    expect(await kept(), isNotEmpty);
  });

  test('what was found is part of the account: it goes with sign-out', () {
    expect(askodoxAccountScopedKeys, contains(askodoxShopSpotsKey));
  });

  group('which bills count', () {
    late List<String> work;
    late AskodoxPosRepository repo;
    setUp(() {
      work = [];
      repo = AskodoxPosRepository(api, authToken: 't', onWork: work.add);
    });

    test('a bill made here, now; never one sent later, nor one refused', () async {
      await repo.createInvoice('b1', {'lines': []});
      await repo.quickBill('b2', {});
      await repo.deskFast('b3', {});
      await repo.billOrder('b4', 'o1', {});
      await repo.selfShopBill('b5', 's1', const []);
      expect(work, ['b1', 'b2', 'b3', 'b4', 'b5']);
      work.clear();
      await repo.createInvoice('b1', {'lines': [], 'offline': true});
      await repo.createInvoice('b1', {'lines': []}, here: false);
      await repo.deskFast('b1', {}, here: false);
      api.down = true;
      await expectLater(repo.createInvoice('b1', {'lines': []}), throwsA(isA<AskodoxPosException>()));
      expect(work, isEmpty);
    });

    test('the queue of bills made with no net is sent without a word about where', () async {
      SharedPreferences.setMockInitialValues({});
      final queue = AskodoxPosOfflineQueue(repo);
      await queue.add('b1', {'client_txn_id': 'x', 'lines': []});
      await queue.sync();
      expect(api.calls, ['POST /api/pos/businesses/b1/invoices']);
      expect(work, isEmpty);
    });
  });

  test("the app's own wiring: a bill through the real providers reaches the phone's place", () async {
    final box = ProviderContainer(overrides: [
      apiClientProvider.overrideWithValue(api),
      authSessionProvider.overrideWith((ref) => _Auth(ref.watch(sessionManagerProvider))),
      deviceLocationGatewayProvider.overrideWithValue(phone),
      askodoxDeviceNotificationsProvider.overrideWithValue(notes),
    ]);
    addTearDown(box.dispose);
    box.read(appSettingsProvider);
    await box.read(askodoxPosRepositoryProvider).createInvoice('b1', {'lines': []});
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(api.calls, ['POST /api/pos/businesses/b1/invoices', 'GET /api/shops/b1']);
    expect((await kept())['b1'], containsPair('lat', 16.3612));
  });
}
