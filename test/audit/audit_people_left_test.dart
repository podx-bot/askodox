import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/config/environment.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/auth/auth_controller.dart';
import 'package:podx/core/auth/auth_models.dart';
import 'package:podx/core/auth/forget_account.dart';
import 'package:podx/core/auth/sign_out.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/core/storage/own_files.dart';
import 'package:podx/features/notifications/application/askodox_notifications.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/privacy/presentation/privacy_center_screen.dart';
import 'package:podx/features/steps/presentation/agent_team_screens.dart';
import 'package:podx/features/steps/presentation/order_steps_screens.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What the readers of the full audit still found open (2026-12-28). Made-up numbers and names only.
class _Auth extends AuthController {
  _Auth(super.manager, {bool signedIn = true}) {
    if (signedIn) come();
  }
  void come() => state = AuthSession(
      user: const AuthUser(id: 'app-phone-9000000001', role: UserRole.buyer, displayName: 'T'),
      status: AuthStatus.loggedIn,
      tokenPlaceholder: 't1',
      expiresAt: DateTime.now().add(const Duration(days: 1)));
}

/// The server: `null` = no answer for that address.
class _Server extends MockApiClient {
  _Server(this.reply);
  Object? Function(String method, String path, Object? body) reply;
  final sent = <(String, Object?)>[];

  ApiResult<T> _go<T>(String method, String path, Object? body) {
    if (method != 'GET') sent.add((path, body));
    final said = reply(method, path.split('?').first, body);
    return said == null ? ApiError<T>(const ApiFailure(ApiFailureType.network)) : ApiSuccess<T>(said as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async => _go<T>('GET', path, null);
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) async =>
      _go<T>('POST', path, body);
}

/// A server that answers every question with one refusal.
class _Refusing extends MockApiClient {
  _Refusing(this.type);
  final ApiFailureType type;
  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) async => ApiError<T>(ApiFailure(type));
}

class _Device extends AskodoxDeviceNotifications {
  final shown = <String>[];
  @override
  Future<bool> show({required int id, required String title, required String body, String? route}) async {
    shown.add(title);
    return true;
  }
}

Future<void> _pump(WidgetTester tester, _Server server, Widget child) async {
  tester.view.physicalSize = const Size(1080, 2340); // 360 x 780 dp
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [askodoxPosRepositoryProvider.overrideWithValue(AskodoxPosRepository(server, authToken: 't'))],
    child: MaterialApp(home: child),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('old updates never come as a burst', () {
    late _Device device;
    late _Auth auth;

    ProviderContainer start(_Server server, {bool signedIn = true}) {
      device = _Device();
      final box = ProviderContainer(overrides: [
        appConfigProvider.overrideWithValue(AppConfig.fromEnvironment({'BACKEND_PROVIDER': 'rest', 'API_BASE_URL': 'https://api.test'})),
        apiClientProvider.overrideWithValue(server),
        authSessionProvider.overrideWith((ref) => auth = _Auth(ref.watch(sessionManagerProvider), signedIn: signedIn)),
        askodoxDeviceNotificationsProvider.overrideWithValue(device),
      ]);
      addTearDown(box.dispose);
      box.read(authSessionProvider);
      return box;
    }

    Map<String, Object?> notices(List<String> ids) => {
          'items': [
            for (final id in ids) {'key': 'n:$id', 'kind': 'notice', 'title': id, 'status': 'new', 'route': '/updates'}
          ]
        };

    test('a first look without net is no start: what was there before is written down silently, a new one is shown', () async {
      var net = false;
      var ids = ['old1', 'old2', 'old3'];
      final box = start(_Server((m, path, _) => !net ? null : (path == '/api/me/inbox' ? notices(ids) : <String, Object?>{})));
      final feed = box.read(askodoxUpdateNotifierProvider);
      expect(await feed.check(), 0);
      net = true;
      expect(await feed.check(), 0);
      expect(device.shown, isEmpty, reason: 'three old ones came as a burst');
      ids = ['new1', ...ids];
      expect(await feed.check(), 1);
      expect(device.shown, ['new1']);
    });

    test('one list that did not answer does not spoil the others, and is not taken as empty', () async {
      var inbox = false;
      var leads = <String>['r0'];
      final box = start(_Server((m, path, _) => switch (path) {
            '/api/me/inbox' => inbox ? notices(['old1', 'old2']) : null,
            '/deals/leads' => {
                'leads': [for (final id in leads) {'request_id': id, 'lead_message': id}]
              },
            _ => <String, Object?>{},
          }));
      final feed = box.read(askodoxUpdateNotifierProvider);
      expect(await feed.check(), 0);
      inbox = true;
      expect(await feed.check(), 0);
      expect(device.shown, isEmpty);
      final kept = jsonDecode((await SharedPreferences.getInstance()).getString('askodox.updates.seen.v1')!) as Map;
      expect(kept.keys, containsAll(['n:old1', 'n:old2', 'lead:r0']));
    });

    test('before the sign-in nothing is asked, so nothing is the start', () async {
      final box = start(_Server((m, path, _) => path == '/api/me/inbox' ? notices(['old1']) : <String, Object?>{}), signedIn: false);
      final feed = box.read(askodoxUpdateNotifierProvider);
      expect(await feed.check(), 0);
      auth.come();
      expect(await feed.check(), 0);
      expect(device.shown, isEmpty);
    });

    test('a phone that already knew its updates goes on telling new ones', () async {
      SharedPreferences.setMockInitialValues({'askodox.updates.seen.v1': jsonEncode({'n:old1': 'new'})});
      final box = start(_Server((m, path, _) => path == '/api/me/inbox' ? notices(['old1', 'new1']) : <String, Object?>{}));
      expect(await box.read(askodoxUpdateNotifierProvider).check(), 1);
      expect(device.shown, ['new1']);
    });
  });

  group('photos of bills and warranty papers', () {
    Future<Directory> disk() async {
      final root = await Directory.systemTemp.createTemp('askodox_people');
      askodoxFilesForTest = root;
      addTearDown(() async {
        askodoxFilesForTest = null;
        if (await root.exists()) await root.delete(recursive: true);
      });
      return root;
    }

    Future<File> photo(Directory root, String name) async {
      final f = File('${root.path}/askodox_vault/$name');
      await f.create(recursive: true);
      return f.writeAsString('x');
    }

    test('of a fourth number that signed out go with its settings; the three kept ones find theirs again', () async {
      final root = await disk();
      final prefs = await SharedPreferences.getInstance();
      final papers = <File>[];
      for (var i = 1; i <= 4; i++) {
        papers.add(await photo(root, 'v$i.jpg'));
        await prefs.setString('askodox.vault.v1', '[{"id":"v$i","photo":"v$i.jpg"}]');
        if (i == 1) {
          papers.add(await photo(root, 'stock-b1-7-2026-12-01.jpg'));
          await prefs.setString('askodox.yield.v1', '{"b1":{"days":[{"photo":"stock-b1-7-2026-12-01.jpg"}]}}');
        }
        await askodoxStashAccountData(prefs, 'phone-91900000000$i');
      }
      expect([for (final f in papers) if (f.existsSync()) f.uri.pathSegments.last], ['v2.jpg', 'v3.jpg', 'v4.jpg']);
      await askodoxRestoreAccountData(prefs, 'phone-919000000002');
      expect(prefs.getString('askodox.vault.v1'), contains('v2.jpg'));
      expect(papers[2].existsSync(), isTrue);
    });

    test('left from before go with the tidying: only those nobody points at, never one being saved now', () async {
      final root = await disk();
      SharedPreferences.setMockInitialValues({
        'askodox.vault.v1': '[{"photo":"mine.jpg"}]',
        'askodox.stash.phone-919000000002.askodox.vault.v1': '[{"photo":"theirs.jpg"}]',
      });
      final mine = await photo(root, 'mine.jpg'), theirs = await photo(root, 'theirs.jpg');
      final loose = await photo(root, 'loose.jpg'), now = await photo(root, 'now.jpg');
      final old = DateTime.now().subtract(const Duration(days: 3));
      for (final f in [mine, theirs, loose]) {
        await f.setLastModified(old);
      }
      expect(await askodoxDropLoosePhotos(await SharedPreferences.getInstance()), 1);
      expect([mine, theirs, now].every((f) => f.existsSync()), isTrue);
      expect(loose.existsSync(), isFalse);
    });
  });

  testWidgets('why the team did not finish something is in the history, in the language of the screen', (tester) async {
    final server = _Server((m, path, _) => path.endsWith('/agent-settings')
        ? {'agents': <Object?>[], 'approvers': 'owner_manager', 'is_owner': true, 'agents_off': <Object?>[]}
        : {
            'actions': [
              {
                'id': 'a1', 'agent': 'finance', 'summary': 'Record Rs 400', 'status': 'FAILED', 'risk': 'sensitive', //
                'error': 'This was not finished.', 'reason': 'This was not finished.', 'reason_te': 'ఇది మధ్యలో ఆగిపోయింది.',
              },
              {'id': 'a2', 'agent': 'finance', 'summary': 'Done one', 'status': 'DONE', 'risk': 'safe', 'reason': '', 'reason_te': ''},
            ]
          });
    await _pump(tester, server, const AskodoxAgentLogScreen(businessId: 'b1'));
    expect(find.byKey(const ValueKey('askodoxAgentLogReason-a1')), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxAgentLogReason-a2')), findsNothing);
    expect(find.text('This was not finished.'), findsOneWidget);
    expect(askodoxAgentReason({'error': 'X', 'reason': 'X', 'reason_te': 'కాలేదు'}, true), 'కాలేదు');
    expect(askodoxAgentReason({'error': 'Old server'}, true), 'Old server', reason: 'an older server gives only error');
    expect(tester.takeException(), isNull);
  });

  testWidgets('"Download my data" too many times today says so, not "could not"', (tester) async {
    tester.view.physicalSize = const Size(1080, 6000);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    for (final (type, words) in const [
      (ApiFailureType.rateLimit, 'try again tomorrow'),
      (ApiFailureType.network, 'Could not download'),
    ]) {
      await tester.pumpWidget(ProviderScope(
        key: ValueKey(type),
        overrides: [
          apiClientProvider.overrideWithValue(_Refusing(type)),
          authSessionProvider.overrideWith((ref) => _Auth(ref.watch(sessionManagerProvider))),
        ],
        child: const MaterialApp(home: PrivacyCenterScreen()),
      ));
      await tester.pump();
      final button = find.byKey(const Key('askodoxDownloadMyData'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining(words), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox());
  });

  group('many link orders of new numbers: are they real?', () {
    late _Server server;
    late bool ask;
    late int many;

    Map<String, Object?> row(int i) =>
        {'id': 'o$i', 'name': 'Name $i', 'phone': '…000$i', 'kind': 'takeaway', 'at': '2026-12-28T10:0$i:00+05:30', 'count': 1, 'total_paise': 4000};

    Future<void> open(WidgetTester tester, {bool waiting = true}) async {
      ask = waiting;
      many = 5;
      server = _Server((m, path, body) {
        if (path.endsWith('/desk/link-orders')) {
          ask = false;
          return {'refused': ((body! as Map)['refuse'] as List).length, 'left': 0, 'link_ask': null};
        }
        if (m == 'GET' && path.endsWith('/desk/orders')) {
          return {
            'counts': {'new': 0},
            'orders': <Object?>[],
            if (ask) 'link_ask': {'count': many, 'orders': [for (var i = 1; i <= many; i++) row(i)]},
          };
        }
        return <String, Object?>{};
      });
      await _pump(tester, server, const AskodoxOrdersStepsScreen(businessId: 'b1'));
    }

    Iterable<Object?> sent() => [for (final (path, body) in server.sent) if (path == '/api/pos/businesses/b1/desk/link-orders') body];

    Future<void> tap(WidgetTester tester, String key) async {
      await tester.ensureVisible(find.byKey(ValueKey(key)));
      await tester.pump();
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('no question, no card', (tester) async {
      await open(tester, waiting: false);
      expect(find.byKey(const Key('askodoxLinkOrdersAsk')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('yes = they stay, and the card goes', (tester) async {
      await open(tester);
      expect(find.byKey(const Key('askodoxLinkOrdersAsk')), findsOneWidget);
      await tap(tester, 'askodoxLinkOrdersYes');
      expect(sent().single, {'refuse': <String>[], 'keep': ['o1', 'o2', 'o3', 'o4', 'o5']});
      expect(find.byKey(const Key('askodoxLinkOrdersAsk')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('no = asked once more, then all of them in one go', (tester) async {
      await open(tester);
      await tap(tester, 'askodoxLinkOrdersNo');
      expect(sent(), isEmpty, reason: 'nothing is turned down before the yes');
      await tap(tester, 'askodoxLinkOrdersSureNo');
      expect(sent(), isEmpty);
      await tap(tester, 'askodoxLinkOrdersNo');
      await tap(tester, 'askodoxLinkOrdersSureYes');
      expect(sent().single, {'refuse': ['o1', 'o2', 'o3', 'o4', 'o5'], 'keep': <String>[]});
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('an order that comes while the last question stands there is not turned down with the others', (tester) async {
      await open(tester);
      await tap(tester, 'askodoxLinkOrdersNo');
      many = 6;
      await tester.state<RefreshIndicatorState>(find.byType(RefreshIndicator)).widget.onRefresh();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('6 orders from your shop link'), findsOneWidget);
      expect(find.textContaining('Turn down these 5 orders'), findsOneWidget);
      await tap(tester, 'askodoxLinkOrdersSureYes');
      expect(sent().single, {'refuse': ['o1', 'o2', 'o3', 'o4', 'o5'], 'keep': <String>[]});
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('change = tick the wrong ones, the rest stays', (tester) async {
      await open(tester);
      await tap(tester, 'askodoxLinkOrdersEdit');
      await tap(tester, 'askodoxLinkOrdersPick-o2');
      await tap(tester, 'askodoxLinkOrdersPick-o4');
      await tap(tester, 'askodoxLinkOrdersPicked');
      expect(sent().single, {'refuse': ['o2', 'o4'], 'keep': ['o1', 'o3', 'o5']});
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
