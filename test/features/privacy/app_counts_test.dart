import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/features/privacy/domain/app_counts.dart';
import 'package:podx/features/shops/domain/shop_link_install.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Town and way of installing, counted with nobody in them (owner 2026-12-29).
class _Api implements ApiClient {
  final posts = <Object?>[];
  final tokens = <String?>[];
  Object? on = true;
  bool offline = false;
  int asked = 0;

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async {
    asked++;
    tokens.add(options.authToken);
    if (offline) return ApiError<T>(const ApiFailure(ApiFailureType.network));
    return ApiSuccess({
      'on': on,
      'towns': ['vuyyuru', 'guntur', 'ఉయ్యూరు'],
      'states': ['andhra pradesh', 'telangana'],
    } as T);
  }

  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async {
    expect(path, '/api/app-counts');
    tokens.add(options.authToken);
    posts.add(body);
    return ApiSuccess({'ok': true} as T);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const device = MethodChannel('com.askodox.app/device');
  void referrer(String? text) => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(device, (call) async {
        if (text == null) throw PlatformException(code: 'none');
        return text;
      });
  Map<String, Object> placed(String address) => {
        'askodox.selected_location.v1': jsonEncode({'address': address, 'name': 'Current location', 'latitude': 16.36, 'longitude': 80.84}),
      };
  final january = DateTime(2027, 1, 5);
  setUp(askodoxCountsNewStart);

  test('one known name is found in a place, never the words around it', () {
    const towns = {'vuyyuru', 'guntur', 'ఉయ్యూరు'}, states = {'andhra pradesh', 'telangana'};
    expect(askodoxKnownPlace('Vuyyuru, Andhra Pradesh', towns, states), 'vuyyuru');
    expect(askodoxKnownPlace('D.No 5-3, Guntur Road, Vuyyuru 521165, Andhra Pradesh', towns, states), 'vuyyuru');
    expect(askodoxKnownPlace('ఉయ్యూరు, ఆంధ్రప్రదేశ్', towns, states), 'ఉయ్యూరు');
    expect(askodoxKnownPlace('Some Village, Telangana', towns, states), 'telangana');
    expect(askodoxKnownPlace('My house, back lane', towns, states), 'other');
  });

  test('the way of installing is one word', () {
    expect(askodoxInstallWay('utm_source=google-play&utm_medium=organic'), 'play');
    expect(askodoxInstallWay('utm_source=google-play&gclid=abc'), 'ad');
    expect(askodoxInstallWay('utm_source=insta&utm_medium=cpc'), 'ad');
    expect(askodoxInstallWay('utm_source=shop_link&utm_campaign=sita-sweets'), 'shop_link');
    expect(askodoxInstallWay('utm_source=product_page'), 'product_page');
    expect(askodoxInstallWay('utm_source=partner_invite&utm_campaign=join'), 'partner_invite');
    expect(askodoxInstallWay('utm_source=whatsapp'), 'other');
    expect(askodoxInstallWay(''), 'unknown');
    expect(askodoxInstallWay('utm_source=(not%20set)&utm_medium=(not%20set)'), 'unknown');
    expect(askodoxInstallWay('gclid=abc'), 'ad');
  });

  test('a new install tells its town once a month and its way once, without a sign-in', () async {
    SharedPreferences.setMockInitialValues(placed('Vuyyuru, Andhra Pradesh'));
    final prefs = await SharedPreferences.getInstance();
    final api = _Api();
    referrer('utm_source=google-play&utm_medium=organic');
    await askodoxTellAppCounts(api, prefs, now: january, installed: january);
    expect(api.posts, [
      {'town': 'vuyyuru'},
      {'way': 'play'},
    ]);
    expect(api.tokens, everyElement(isNull));
    api.posts.clear();
    api.asked = 0;
    await askodoxTellAppCounts(api, prefs, now: DateTime(2027, 1, 31), installed: january);
    expect(api.posts, isEmpty);
    expect(api.asked, 0);
    await askodoxTellAppCounts(api, prefs, now: DateTime(2027, 2), installed: january);
    expect(api.posts, [
      {'town': 'vuyyuru'},
    ]);
  });

  test('a phone that had the app before the counting tells its town, never a way', () async {
    SharedPreferences.setMockInitialValues(placed('Guntur, Andhra Pradesh'));
    final prefs = await SharedPreferences.getInstance();
    final api = _Api();
    referrer('utm_source=shop_link&utm_campaign=sita-sweets');
    await askodoxTellAppCounts(api, prefs, now: january, installed: DateTime(2026, 12, 20));
    expect(api.posts, [
      {'town': 'guntur'},
    ]);
    expect(prefs.getBool(askodoxCountsBeforeKey), isTrue);
  });

  test("the first start without the patch set the shop link's mark: Android's install time still says it is new", () async {
    SharedPreferences.setMockInitialValues({askodoxShopLinkInstallAskedKey: true});
    final prefs = await SharedPreferences.getInstance();
    expect(await askodoxHereBeforeCounts(prefs, installed: january), isFalse);
  });

  test('no place, a server that does not count, or no net: nothing goes and nothing is marked as told', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final api = _Api();
    referrer(null); // no install referrer on this phone
    await askodoxTellAppCounts(api, prefs, now: january, installed: january);
    expect(api.posts, isEmpty);

    SharedPreferences.setMockInitialValues(placed('Vuyyuru, Andhra Pradesh'));
    final here = await SharedPreferences.getInstance();
    referrer('utm_source=google-play');
    api.on = null;
    await askodoxTellAppCounts(api, here, now: january, installed: january);
    api
      ..on = true
      ..offline = true;
    await askodoxTellAppCounts(api, here, now: january, installed: january);
    expect(api.posts, isEmpty);
    expect((here.getString(askodoxCountsTownKey), here.getBool(askodoxCountsWayKey)), (null, null));
  });

  test('Play without an answer is asked at three starts, then told as unknown', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final api = _Api();
    referrer('');
    for (var start = 0; start < 2; start++) {
      askodoxCountsNewStart();
      await askodoxTellAppCounts(api, prefs, now: january, installed: january);
      await askodoxTellAppCounts(api, prefs, now: january, installed: january); // a new place in the same start
    }
    expect(api.posts, isEmpty);
    askodoxCountsNewStart();
    await askodoxTellAppCounts(api, prefs, now: january, installed: january);
    expect(api.posts, [
      {'way': 'unknown'},
    ]);
  });
}
