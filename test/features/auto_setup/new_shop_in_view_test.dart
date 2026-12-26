import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/auth/auth_controller.dart';
import 'package:podx/core/auth/auth_models.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/auto_setup/auto_setup_screen.dart';
import 'package:podx/features/home/domain/shopping_mode.dart';
import 'package:podx/features/money_home/money_home_store.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/signup_interview/interview_logic.dart';
import 'package:podx/features/signup_interview/interview_screen.dart';
import 'package:podx/shared/widgets/one_menu.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api implements ApiClient {
  _Api(this.reply);
  final Object? Function(String method, String path) reply;
  final bodies = <String, Object?>{};

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body) async {
    bodies['$method $path'] = body;
    return ApiSuccess(reply(method, path) as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('GET', path.split('?').first, null);
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('POST', path, body);
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

class _Auth extends AuthController {
  _Auth(super.manager) {
    state = AuthSession(
      user: const AuthUser(id: 'phone-919876500001', role: UserRole.buyer, displayName: 'Test'),
      status: AuthStatus.loggedIn,
      tokenPlaceholder: 'test-token',
      expiresAt: DateTime.now().add(const Duration(days: 1)),
    );
  }
}

/// Owner audit 2026-12-26: after the talk or the automatic setup nobody switched to My Business, so a new seller
/// landed on the Me side, where there is no shop.
void main() {
  Future<(ProviderContainer, GoRouter)> pump(WidgetTester tester, _Api api, Widget page) async {
    SharedPreferences.setMockInitialValues({askodoxMoneyShopKey: 'old'});
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final box = ProviderContainer(overrides: [
      askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(api, authToken: 't')),
      askodoxSignedApiProvider.overrideWithValue(SignedApiClient(api, 't')),
      authSessionProvider.overrideWith((ref) => _Auth(ref.watch(sessionManagerProvider))),
    ]);
    addTearDown(box.dispose);
    final router = GoRouter(initialLocation: '/page', routes: [
      GoRoute(path: '/page', builder: (_, __) => page),
      GoRoute(path: '/', builder: (_, __) => const Text('home')),
      GoRoute(path: '/desk/:id/menu', builder: (_, s) => Text('items ${s.pathParameters['id']}')),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(container: box, child: MaterialApp.router(routerConfig: router)));
    await tester.pump();
    return (box, router);
  }

  testWidgets('automatic setup by someone who has a shop: its State is filled, the NEW shop is in view, items next',
      (tester) async {
    final api = _Api((m, path) => switch ('$m $path') {
          'POST /api/pos/auto-setup/guess' => <String, Object?>{'name': 'Test Tiffins', 'description_en': 'Tiffins'},
          'GET /api/pos/meta' => <String, Object?>{
              'states': {'36': 'Telangana', '37': 'Andhra Pradesh'}
            },
          'GET /api/pos/businesses' => <String, Object?>{
              'businesses': [
                {'id': 'old', 'name': 'Old shop', 'role': 'owner', 'state_code': '37'}
              ]
            },
          'POST /api/pos/auto-setup/create' => <String, Object?>{'id': 'new', 'name': 'Test Tiffins'},
          _ => <String, Object?>{},
        });
    final (box, _) = await pump(tester, api, const AskodoxAutoSetupScreen());
    await tester.tap(find.byKey(const Key('askodoxAutoSetupType')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxAutoSetupNameBox')), 'Test Tiffins');
    await tester.tap(find.text('OK'));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.byKey(const Key('askodoxAutoSetupState')), findsOneWidget);
    expect(find.text('Andhra Pradesh'), findsOneWidget);
    expect(box.read(askodoxSellerModeProvider), isFalse, reason: 'nothing changes before the yes');
    await tester.tap(find.byKey(const Key('askodoxAutoSetupYes')));
    await tester.pumpAndSettle();
    expect('${(api.bodies['POST /api/pos/auto-setup/create'] as Map)['state_code']}', '37');
    expect(box.read(askodoxSellerModeProvider), isTrue);
    expect(box.read(askodoxMoneyShopProvider), 'new');
    await tester.ensureVisible(find.byKey(const Key('askodoxAutoSetupOpen')));
    await tester.tap(find.byKey(const Key('askodoxAutoSetupOpen')));
    await tester.pumpAndSettle();
    expect(find.text('items new'), findsOneWidget);
  });

  _Api interview(List<Map<String, Object?>> shops) => _Api((m, path) => switch ('$m $path') {
        'GET /api/me/interview' => <String, Object?>{'status': 'review', 'preview': <String, Object?>{}},
        'POST /api/me/interview/confirm' => <String, Object?>{
            'status': 'done',
            'result': {'shops': shops}
          },
        _ => <String, Object?>{},
      });

  testWidgets('the talk made a shop: My Business opens with it', (tester) async {
    final (box, _) = await pump(tester, interview([
      {'id': 'old', 'name': 'Old', 'existing': true},
      {'id': 'new', 'name': 'New', 'existing': false},
    ]), const AskodoxSignupInterviewScreen());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxInterviewYes')));
    await tester.pumpAndSettle();
    expect(box.read(askodoxSellerModeProvider), isTrue);
    expect(box.read(askodoxMoneyShopProvider), 'new');
  });

  testWidgets('the talk made no shop: the person stays on the Me side', (tester) async {
    final (box, _) = await pump(tester, interview(const []), const AskodoxSignupInterviewScreen());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxInterviewYes')));
    await tester.pumpAndSettle();
    expect(box.read(askodoxSellerModeProvider), isFalse);
  });

  testWidgets('"Add a shop" in the menu opens the automatic setup, also for someone who has a shop', (tester) async {
    final api = _Api((m, path) => path == '/api/pos/businesses'
        ? <String, Object?>{
            'businesses': [
              {'id': 'old', 'name': 'Old shop', 'role': 'owner'}
            ]
          }
        : <String, Object?>{});
    final picked = <String>[];
    final (box, _) = await pump(tester, api, Scaffold(body: AskodoxOneMenu(te: false, docked: true, pick: picked.add)));
    box.read(askodoxSellerModeProvider.notifier).state = true;
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('askodoxMenu-shop')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('askodoxMenu-mybusiness')));
    expect(picked, ['/me/auto-setup']);
  });

  test('a shop that was there before is not a new shop', () {
    expect(AskodoxInterview.fromJson({
      'status': 'done',
      'result': {
        'shops': [
          {'id': 'a', 'name': 'A', 'existing': true}
        ]
      }
    }).newShopId, '');
  });
}
