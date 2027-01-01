import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/app.dart';
import 'package:podx/config/router/app_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/auth/auth_models.dart';
import 'package:podx/core/auth/phone_auth.dart';
import 'package:podx/core/auth/sms_code_listener.dart';
import 'package:podx/core/config/environment.dart';
import 'package:podx/core/flags/early_access.dart';
import 'package:podx/core/navigation/link_door.dart';
import 'package:podx/core/navigation/top_route.dart';
import 'package:podx/core/net/net_quality.dart';
import 'package:podx/core/persistence/local_store.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/core/startup/startup_hint.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/home/domain/shopping_mode.dart';
import 'package:podx/features/link_open/link_open_screen.dart';
import 'package:podx/features/steps/presentation/order_desk_steps_screen.dart';
import 'package:podx/main.dart' show AskodoxAppRoot;
import 'package:shared_preferences/shared_preferences.dart';

import '../auth/auth_fakes.dart';

/// Owner 2027-01-01, on his own phone: "I tapped the shop's link. Coming as a customer it must change to the menu by itself; the My
/// Business page stayed as it was." Made-up shop only.
const _link = 'https://askodox.com/s/ravi-tiffins';

class _PhoneDisk extends MemoryLocalStore {
  _PhoneDisk() {
    unawaited(super.write(
        LocalKeys.session,
        AuthSession(
          user: const AuthUser(id: 'phone-919876543210', role: UserRole.buyer, displayName: 'Asha K'),
          status: AuthStatus.loggedIn,
          expiresAt: DateTime.now().add(const Duration(days: 20)),
        ).toJson()));
  }
}

/// The server with two made-up shops; every other link is unknown ({}).
class _Server extends FakeAuthApi {
  final asked = <Object?>[];
  _Server() {
    on('GET /api/me/interview', (_) => const ApiSuccess<Object?>({'status': 'done', 'turns': <Object?>[]}));
    on('GET /api/pos/businesses', (_) => const ApiSuccess<Object?>({'businesses': <Object?>[]}));
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async {
    if (path != '/api/pos/shop-links/open') return super.get<T>(path, options: options);
    final slug = options.query['slug'];
    asked.add(slug);
    return ApiSuccess<T>(switch (slug) {
      'ravi-tiffins' => <String, Object?>{'business_id': 'biz_ravi01', 'slug': slug, 'name': 'Ravi Tiffins', 'menu': true},
      'no-menu' => <String, Object?>{'business_id': 'biz_ravi02', 'slug': slug, 'name': 'B', 'menu': false},
      _ => <String, Object?>{},
    } as T);
  }
}

Future<void> _frames(WidgetTester tester, int n) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _open(WidgetTester tester, _Server api, {String start = '/', bool business = true}) async {
  askodoxApplyOwnerUi();
  SharedPreferences.setMockInitialValues({
    'askodox.locale': 'en',
    'askodox.onboarding.complete': true,
    'askodox.profile.mobile': '919876543210',
    'askodox.profile.name': 'Asha K',
    'askodox.auth.token': 'tok-old',
    askodoxSellerModePrefsKey: business,
  });
  AskodoxLinkDoor.waiting.value = null;
  AskodoxLinkDoor.cameAsCustomer = false;
  AskodoxLinkDoor.startRead = false;
  AskodoxStartupHint.onboardingComplete = false;
  final early = askodoxEarlyAccessOn;
  askodoxEarlyAccessOn = true; // an ordinary customer, no staff number
  tester.platformDispatcher.defaultRouteNameTestValue = start;
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  final onError = FlutterError.onError; // the test font is wide
  FlutterError.onError = (d) => '${d.exception}'.contains('overflowed') ? null : onError?.call(d);
  AskodoxOurPage.standIn = (url) => Text('PAGE $url');
  addTearDown(() {
    FlutterError.onError = onError;
    AskodoxOurPage.standIn = null;
    askodoxEarlyAccessOn = early;
    AskodoxStartupHint.onboardingComplete = false;
    AskodoxLinkDoor.waiting.value = null;
    AskodoxLinkDoor.cameAsCustomer = false;
    AskodoxLinkDoor.startRead = false;
    tester.platformDispatcher.clearDefaultRouteNameTestValue();
    tester.view.reset();
  });
  for (final name in const ['com.askodox.app/payment_alerts', 'com.askodox.app/device']) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
  }
  await tester.pumpWidget(ProviderScope(key: UniqueKey(), overrides: [
    appConfigProvider.overrideWithValue(AppConfig.fromEnvironment(const {'API_BASE_URL': 'https://example.invalid', 'BACKEND_PROVIDER': 'rest'})),
    apiClientProvider.overrideWithValue(api),
    localStoreProvider.overrideWithValue(_PhoneDisk()),
    askodoxPhoneAuthProvider.overrideWithValue(FakePhoneAuth(available: false)),
    askodoxSmsCodeSourceProvider.overrideWithValue(FakeSmsSource()),
  ], child: const AskodoxAppRoot()));
  await _frames(tester, 50);
}

Future<void> _tap(WidgetTester tester, String link) async {
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage('flutter/navigation',
      const JSONMethodCodec().encodeMethodCall(MethodCall('pushRouteInformation', {'location': link, 'state': null})), (_) {});
  await _frames(tester, 30);
}

ProviderContainer _container(WidgetTester tester) => ProviderScope.containerOf(tester.element(find.byType(PodxApp)));
String _top(WidgetTester tester) => askodoxTopRoute(_container(tester).read(appRouterProvider)).$2;

Future<void> _close(WidgetTester tester) async {
  AskodoxNetQuality.instance.stop();
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(minutes: 1));
}

void main() {
  test('what a link of ours asks for, and what is refused', () {
    String? to(String link) => askodoxLinkTarget(Uri.parse(link));
    for (final shop in [_link, '$_link/', 'https://askodox.com/s/Ravi-Tiffins?x=1', '$_link/go/app', '$_link/order?via=app', '/s/ravi-tiffins']) {
      expect(to(shop), '/from-link?shop=ravi-tiffins', reason: shop);
    }
    expect(to('$_link/print'), '/order-desk/print?slug=ravi-tiffins');
    expect(Uri.parse(to('$_link/o/abcDEF_123-xyz')!).queryParameters, {'page': '/s/ravi-tiffins/o/abcDEF_123-xyz'});
    expect(Uri.parse(to('https://askodox.com/p/42/buy')!).queryParameters, {'page': '/p/42'});
    expect(Uri.parse(to('https://askodox.com/v/vid_12')!).queryParameters, {'page': '/v/vid_12'});
    for (final no in [
      'https://askodox.com/s/../my-shop/sale?say=2%20tea%20cash', 'https://other.example/s/ravi-tiffins', 'http://askodox.com/s/ravi-tiffins', //
      'https://askodox.com/', 'https://askodox.com/my-shop/sale', '/my-shop/sale', 'https://askodox.com/p/abc', 'https://askodox.com/s/sitemap.xml',
    ]) {
      expect(to(no), isNull, reason: no);
    }
  });

  test('our own pages stay here; calls, payments, files and other sites open where they always do', () {
    bool here(String u) => askodoxStaysHere(Uri.parse(u));
    expect([for (final u in ['https://askodox.com/s/a-b/o/tok', 'https://askodox.com/t/care/abc', 'https://askodox.com/s/a-b/go/map']) here(u)], everyElement(isTrue));
    for (final out in ['tel:+919000000000', 'upi://pay?pa=x@y', 'https://wa.me/91', 'https://askodox.com/t/care/abc/copy.pdf', 'http://askodox.com/s/a']) {
      expect(here(out), isFalse, reason: out);
    }
  });

  testWidgets('a shop link tapped while My Business is open: its menu, on the Me side; Back leads Home', (tester) async {
    final api = _Server();
    await _open(tester, api);
    expect(_container(tester).read(askodoxSellerModeProvider), isTrue);
    await _tap(tester, _link);
    expect(find.byType(AskodoxOrderDeskStepsScreen), findsOneWidget);
    expect(_top(tester), '/order-desk');
    expect(_container(tester).read(askodoxSellerModeProvider), isFalse);
    expect((await SharedPreferences.getInstance()).getBool(askodoxSellerModePrefsKey), isTrue); // the next start has their own side again
    _container(tester).read(appRouterProvider).pop();
    await _frames(tester, 10);
    expect(_top(tester), '/');
    await _tap(tester, _link); // the same link once more
    expect(_top(tester), '/order-desk');
    await _close(tester);
  });

  testWidgets('the app is started by the link: the menu comes once, the side is the customer\'s', (tester) async {
    final api = _Server();
    await _open(tester, api, start: _link);
    expect(_top(tester), '/order-desk');
    expect(_container(tester).read(askodoxSellerModeProvider), isFalse);
    expect(api.asked, ['ravi-tiffins']);
    _container(tester).read(appRouterProvider).pop();
    await _frames(tester, 10);
    _container(tester).invalidate(appRouterProvider); // the pages are built again (another sign-in): the old link is not read again
    await _frames(tester, 30);
    expect(_top(tester), '/');
    await _close(tester);
  });

  testWidgets('no menu on the link, an order, a link that is gone', (tester) async {
    await _open(tester, _Server(), business: false);
    await _tap(tester, 'https://askodox.com/s/no-menu');
    expect(find.text('PAGE https://askodox.com/s/no-menu'), findsOneWidget);
    await _tap(tester, '$_link/o/abcDEF_123-xyz');
    expect(find.text('PAGE $_link/o/abcDEF_123-xyz'), findsOneWidget);
    await _tap(tester, 'https://askodox.com/s/gone-shop');
    expect(find.byKey(const Key('askodoxLinkGone')), findsOneWidget);
    await _close(tester);
  });

  testWidgets('a page that is not ours is never shown', (tester) async {
    AskodoxOurPage.standIn = (url) => Text('PAGE $url');
    addTearDown(() => AskodoxOurPage.standIn = null);
    await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: AskodoxLinkOpenScreen(page: '/../evil'))));
    await tester.pump();
    expect(find.textContaining('PAGE'), findsNothing);
    expect(find.byKey(const Key('askodoxLinkGone')), findsOneWidget);
  });
}
