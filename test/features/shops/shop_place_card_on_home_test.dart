import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/auth/auth_controller.dart';
import 'package:podx/core/auth/auth_models.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/home/domain/shopping_mode.dart';
import 'package:podx/features/notices/offer_home_card.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/shared/widgets/chat_pins.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api implements ApiClient {
  Future<ApiResult<T>> _go<T>(String path) async {
    final p = path.split('?').first;
    if (p == '/api/pos/businesses') {
      return ApiSuccess(<String, Object?>{'businesses': [{'id': 'b1', 'name': 'Test Kirana', 'role': 'owner'}]} as T);
    }
    if (p == '/api/shops/b1') {
      await Future<void>.delayed(const Duration(milliseconds: 900)); // an ordinary phone net
      return ApiSuccess(<String, Object?>{'is_owner': true, 'has_pin': false} as T);
    }
    return ApiSuccess(<String, Object?>{} as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go(path);
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _go(path);
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _go(path);
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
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

void main() {
  testWidgets('one question on Home: the offer never stands where the shop place question comes (owner 2026-12-27)', (tester) async {
    SharedPreferences.setMockInitialValues({});
    askodoxOneSetupOn = true;
    askodoxOfferCardOn = true;
    addTearDown(() {
      askodoxOneSetupOn = false;
      askodoxOfferCardOn = false;
    });
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _Api();
    final box = ProviderContainer(overrides: [
      askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
      askodoxSignedApiProvider.overrideWithValue(SignedApiClient(api, 't')),
      authSessionProvider.overrideWith((ref) => _Auth(ref.watch(sessionManagerProvider))),
      askodoxOfferHomeProvider.overrideWith((ref) async => const {'card': 'offer', 'ref': 'r1', 'people': 40, 'title': 'Rice 5 kg', 'shop': 'b1'}),
    ]);
    addTearDown(box.dispose);
    box.read(askodoxSellerModeProvider.notifier).state = true;
    final router = GoRouter(initialLocation: '/', routes: [
      GoRoute(
          path: '/',
          // As Home does it: the strip goes while a keyboard is up.
          builder: (_, __) => Builder(
              builder: (context) => Scaffold(
                  resizeToAvoidBottomInset: false,
                  body: MediaQuery.viewInsetsOf(context).bottom > 0 ? const SizedBox() : const AskodoxChatPinStrip()))),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: box,
        child: MaterialApp.router(
            routerConfig: router,
            supportedLocales: const [Locale('en'), Locale('te')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates)));
    final seen = <String>[];
    Future<void> look(String when, int ms) async {
      for (var t = 0; t < ms; t += 100) {
        await tester.pump(const Duration(milliseconds: 100));
        final s = '$when ${find.byKey(const Key('askodoxOfferCard-offer')).evaluate().isNotEmpty ? 'OFFER' : ''}'
            '${find.byKey(const Key('askodoxShopPlaceCard')).evaluate().isNotEmpty ? 'PLACE' : ''}';
        if (seen.isEmpty || !seen.last.startsWith(s)) seen.add('$s from ${t + 100} ms');
      }
    }

    await look('open:', 2000);
    for (var i = 0; i < 2; i++) {
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await look('keyboard:', 500);
      tester.view.viewInsets = FakeViewPadding.zero;
      await look('closed ${i + 1}:', 2000);
    }
    expect(seen.where((s) => s.contains('OFFER')), isEmpty, reason: seen.join(', '));
    expect(seen.last, startsWith('closed 2: PLACE'));
  });
}
