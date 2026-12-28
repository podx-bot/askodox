import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/app.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/auth/auth_controller.dart';
import 'package:podx/core/auth/auth_models.dart';
import 'package:podx/core/persistence/local_store.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/core/startup/startup_hint.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/core/update/patch_status.dart';
import 'package:podx/features/home/domain/shopping_mode.dart';
import 'package:podx/features/location/presentation/map_pin_picker.dart';
import 'package:podx/features/shops/application/shop_place_taker.dart' show askodoxShopSpotsKey;
import 'package:podx/shared/maps/askodox_map.dart';
import 'package:podx/shared/widgets/chat_pins.dart' show AskodoxChatPinStrip;
import 'package:shared_preferences/shared_preferences.dart';

/// An owner whose shop's place was found by his phone and waits for his yes; everything else is empty.
class _Api implements ApiClient {
  Future<ApiResult<T>> _go<T>(String path) async {
    final Object out = switch (path.split('?').first) {
      '/api/pos/businesses' => <String, Object?>{
          'businesses': [
            {'id': 'b1', 'name': 'Test Kirana', 'role': 'owner'}
          ]
        },
      '/api/shops/b1' => <String, Object?>{'is_owner': true, 'has_pin': false, 'take_place': 'ask'},
      _ => <String, Object?>{},
    };
    return out is T ? ApiSuccess<T>(out as T) : ApiError<T>(const ApiFailure(ApiFailureType.network, message: 'test: no server'));
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go(path);
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _go(path);
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _go(path);
  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) => _go(path);
  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go(path);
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
  testWidgets('the WHOLE app, as the owner has it: the map opens over the Home chat and over My shop setup, Back comes back (2026-12-27)', (tester) async {
    SharedPreferences.setMockInitialValues({
      'askodox.onboarding.complete': true, 'askodox.locale': 'te', //
      askodoxShopSpotsKey: '{"b1":{"lat":16.36,"lng":80.84,"acc":10,"at":1,"found":true}}',
    });
    askodoxApplyOwnerUi();
    AskodoxStartupHint.onboardingComplete = true;
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final onError = FlutterError.onError; // the test font is wide: overflow stripes are not what is asked here
    FlutterError.onError = (d) => '${d.exception}'.contains('overflowed') ? null : onError?.call(d);
    final api = _Api();
    await tester.pumpWidget(ProviderScope(overrides: [
      apiClientProvider.overrideWithValue(api),
      askodoxSignedApiProvider.overrideWithValue(SignedApiClient(api, 't')),
      localStoreProvider.overrideWithValue(MemoryLocalStore()),
      authSessionProvider.overrideWith((ref) => _Auth(ref.watch(sessionManagerProvider))),
    ], child: const PodxApp()));
    Future<void> frames(int n) async {
      for (var i = 0; i < n; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await frames(20);
    ProviderScope.containerOf(tester.element(find.byType(PodxApp))).read(askodoxSellerModeProvider.notifier).state = true;
    await frames(30);
    expect(find.byKey(const Key('askodoxShopPlaceFoundCard')), findsNothing, reason: 'never above the Home chat');
    expect(find.byKey(const Key('askodoxShopPlaceCard')), findsNothing);
    // As a card of the Home chat opens it (from inside the tab: that hung the whole app).
    unawaited(AskodoxMapPinPicker.open(tester.element(find.byType(AskodoxChatPinStrip)), title: 'మీ షాప్ ఎక్కడ ఉంది?'));
    await frames(10);
    expect(find.byType(AskodoxMapPinPicker), findsOneWidget);
    expect(find.byType(AskodoxMap), findsOneWidget);
    expect(find.text('మీ షాప్ ఎక్కడ ఉంది?'), findsOneWidget);
    // Over the whole screen: a live + above the map closed the chat under it.
    expect(find.byKey(const Key('askodoxHeaderNewChat')), findsNothing);
    expect(find.byType(BackButtonIcon), findsOneWidget);
    // A new patch says so on top while the map is open: the map stays.
    AskodoxPatchWatcher.instance.view.value = const AskodoxPatchView(AskodoxPatchStage.ready, patch: 5);
    addTearDown(AskodoxPatchWatcher.instance.hide);
    await frames(3);
    expect(find.byKey(const ValueKey('askodoxPatchBanner')), findsOneWidget);
    expect(find.byType(AskodoxMapPinPicker), findsOneWidget);
    AskodoxPatchWatcher.instance.hide();
    await frames(3);
    await tester.binding.handlePopRoute(); // the phone's own Back
    await frames(10);
    expect(find.byType(AskodoxMapPinPicker), findsNothing);
    expect(find.byType(AskodoxChatPinStrip), findsOneWidget);
    // The same from the page where the found place is asked about.
    unawaited(GoRouter.of(tester.element(find.byType(AskodoxChatPinStrip))).push('/me/setup/shop'));
    await frames(20);
    await tester.tap(find.byKey(const Key('askodoxShopPlaceFoundEdit')));
    await frames(10);
    expect(find.byType(AskodoxMapPinPicker), findsOneWidget);
    await tester.binding.handlePopRoute();
    await frames(10);
    expect(find.byType(AskodoxMapPinPicker), findsNothing);
    expect(find.byKey(const Key('askodoxShopPlaceFoundEdit')), findsOneWidget);
    FlutterError.onError = onError;
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });
}
