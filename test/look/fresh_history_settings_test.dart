import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/config/theme/app_theme.dart';
import 'package:podx/config/theme/askodox_look.dart';
import 'package:podx/config/theme/askodox_theme_choice.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/auth/auth_controller.dart';
import 'package:podx/core/auth/auth_models.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/agents/agent_picker.dart';
import 'package:podx/features/history/history_data.dart';
import 'package:podx/features/history/history_screen.dart';
import 'package:podx/features/home/application/conversation_archive.dart';
import 'package:podx/features/home/domain/shopping_mode.dart';
import 'package:podx/features/money_home/money_home_pages.dart' show AskodoxLaunchPage;
import 'package:podx/features/pos/data/pos_payment_alerts.dart' show AskodoxPaymentAlertsBridge, askodoxPaymentAlertsBridgeProvider;
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/settings/one_settings_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// New look, part 2 (owner 2026-12-28 "అవును, మార్చు"): history, settings, modes.
class _NoApi implements ApiClient {
  const _NoApi();
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Auth extends AuthController {
  _Auth(super.manager) {
    state = AuthSession(
      user: const AuthUser(id: 'phone-919876500001', role: UserRole.buyer, displayName: 'Ravi'),
      status: AuthStatus.loggedIn,
      tokenPlaceholder: 'test-token',
      expiresAt: DateTime.now().add(const Duration(days: 1)),
    );
  }
}

class _Bridge extends AskodoxPaymentAlertsBridge {
  @override
  Future<List<Map<String, Object?>>> localEvents() async => const [];
}

class _Repo extends AskodoxPosRepository {
  _Repo({this.role = 'owner', this.ordersFail, this.more = false}) : super(const _NoApi(), authToken: 't');
  final String role;
  final AskodoxPosException? ordersFail;
  final bool more;
  final bills = <(String, String, String)>[];
  final older = <(String, int)>[]; // asked for the bills before this one; how many the page has

  @override
  Future<List<AskodoxJson>> myBills() async => const [
        {'token': 'mine', 'shop': 'Kirana', 'number': '7', 'issued_at': '2026-12-28T09:00:00', 'total_paise': 3300, 'status': 'issued'}
      ];
  @override
  Future<List<AskodoxJson>> deskMine() async => const [];
  @override
  Future<AskodoxJson> business(String id) async => {'id': id, 'role': role, 'permissions': const ['view']};
  @override
  Future<AskodoxJson> hub(String biz) async => {
        'date': '2026-12-28',
        'sales': {'paise': 842000, 'bills': 12}
      };
  @override
  Future<AskodoxJson> hubMonth(String biz) async => {
        'days': [
          {'date': '2026-12-27', 'paise': 778000},
          {'date': '2026-12-28', 'paise': 100},
        ]
      };
  @override
  Future<AskodoxJson> billHistory(String biz,
      {String from = '', String to = '', bool due = false, String q = '', String customer = '', bool sums = false}) async {
    bills.add((from, to, q));
    return {
      'more': more,
      'bills': [
        {
          'id': 'i48', 'number': '48', 'issued_at': '2026-12-28T18:12:00', 'status': 'issued', 'total_paise': 45000,
          'due_paise': 10000, 'customer_name': 'సుబ్బారావు', 'modes': const ['upi'],
        },
        {'id': 'i40', 'number': '40', 'issued_at': '2026-12-27T11:05:00', 'status': 'cancelled', 'total_paise': 9000, 'due_paise': 0},
        if (q.isNotEmpty) {'id': 'i3', 'number': '3', 'issued_at': '2026-10-02T09:00:00', 'status': 'issued', 'total_paise': 500, 'due_paise': 0},
      ],
    };
  }

  @override
  Future<AskodoxJson> olderBills(String biz,
      {required int skip, String before = '', String from = '', String to = '', bool due = false, String q = '', bool sums = false}) async {
    older.add((before, skip));
    return {
      'more': false,
      'before': before,
      'bills': [
        {'id': 'i40', 'number': '40', 'issued_at': '2026-12-27T11:05:00', 'status': 'issued', 'total_paise': 9000, 'due_paise': 0},
        {'id': 'i39', 'number': '39', 'issued_at': '2026-12-26T11:05:00', 'status': 'issued', 'total_paise': 7000, 'due_paise': 0},
      ],
    };
  }

  @override
  Future<AskodoxJson> paymentEvents(String id, {String status = '', String q = '', String since = '', int limit = 100}) async => {
        'events': [
          {'id': 'e1', 'amount_paise': 35000, 'source_label': 'PhonePe', 'detected_at': '2026-12-28T17:40:00', 'status': 'reported'},
          {'id': 'e2', 'amount_paise': 100, 'source_label': 'Test', 'detected_at': '2026-12-28T17:41:00', 'test': true},
        ],
      };
  @override
  Future<AskodoxJson> deskOrders(String biz, {String lane = 'active'}) async {
    if (ordersFail != null) throw ordersFail!;
    // A delivered order stands in both lists of the server.
    return {
      'orders': [
        {
          'id': 'o1', 'stage': 'delivered', 'kind': 'delivery', 'placed_at': '2026-12-28T13:20:00', 'customer_name': 'లక్ష్మి',
          'bill_paise': 60000, 'invoice': {'id': 'i9', 'total_paise': 57000},
        },
      ],
    };
  }
}

List<AskodoxLaunchPage> _pages(List<String> ids) =>
    [for (final id in ids) AskodoxLaunchPage(id, id, id, Icons.receipt_long_rounded, AskodoxLook.tileTeal)];

Future<ProviderContainer> _pump(WidgetTester tester, _Repo repo, Widget page,
    {double width = 390, double height = 844, double scale = 1, bool seller = true, List<String>? opened,
    List<String> sees = const ['s.history', 's.voice', 's.orders'], AsyncValue<AskodoxSidePages>? side}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(overrides: [
    authSessionProvider.overrideWith((ref) => _Auth(ref.watch(sessionManagerProvider))),
    askodoxPosRepositoryProvider.overrideWithValue(repo),
    askodoxPaymentAlertsBridgeProvider.overrideWithValue(_Bridge()),
    if (seller) askodoxSidePagesProvider.overrideWith((ref) => side ?? AsyncValue.data(AskodoxSidePages(_pages(sees), shop: 'S1'))),
  ]);
  addTearDown(container.dispose);
  container.read(askodoxSellerModeProvider.notifier).state = seller;
  Widget seen(BuildContext context, GoRouterState s) {
    opened?.add(s.uri.toString());
    return Scaffold(appBar: AppBar(), body: Text('at ${s.uri}'));
  }

  final router = GoRouter(initialLocation: '/page', routes: [
    GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('home'))),
    GoRoute(path: '/page', builder: (_, __) => page),
    GoRoute(path: '/pos/:id/invoice/:iid', builder: seen),
    GoRoute(path: '/me/payment-alerts/:id/:view', builder: seen),
  ]);
  addTearDown(router.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp.router(
      theme: AppTheme.light,
      routerConfig: router,
      builder: (context, child) =>
          MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
    ),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return container;
}

final _now = DateTime(2026, 12, 28, 19);
AskodoxHistoryScreen _history() => AskodoxHistoryScreen(clock: () => _now);

Future<void> _chat(WidgetTester tester, ProviderContainer box, String id, String title, DateTime at) => tester.runAsync(() => box
    .read(askodoxConversationArchiveProvider.notifier)
    .save(AskodoxConversationSnapshot(id: id, title: title, updatedAt: at, status: AskodoxConversationStatus.active, data: const {})));

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AskodoxLook.setFresh(true);
    askodoxOneSetupOn = true;
  });
  tearDown(() {
    AskodoxLook.setFresh(false);
    AskodoxLook.setDark(false);
    askodoxOneSetupOn = false;
  });

  group('history: words', () {
    test('the clock and the day', () {
      expect(askodoxHistoryClock(DateTime(2026, 1, 1, 18, 12), true), 'సాయంత్రం 6:12');
      expect(askodoxHistoryClock(DateTime(2026, 1, 1, 0, 5), true), 'రాత్రి 12:05');
      expect(askodoxHistoryClock(DateTime(2026, 1, 1, 12), true), 'మధ్యాహ్నం 12:00');
      expect(askodoxHistoryClock(DateTime(2026, 1, 1, 9, 3), false), '9:03 AM');
      expect(askodoxHistoryDay(DateTime(2026, 12, 28, 1), _now, true), 'ఈ రోజు');
      expect(askodoxHistoryDay(DateTime(2026, 12, 27, 23), _now, true), 'నిన్న');
      expect(askodoxHistoryDay(DateTime(2026, 12, 25), _now, true), '25 డిసెంబర్');
      expect(askodoxHistoryDay(DateTime(2025, 3, 2), _now, false), '2 March 2025');
    });

    test('sales: today is what Home says, a day nobody knows is left out', () {
      expect(
          askodoxHistorySales({
            'date': '2026-12-28',
            'sales': {'paise': 842000}
          }, {
            'days': [
              {'date': '2026-12-28', 'paise': 1},
              {'date': '2026-12-27', 'paise': 0},
            ]
          }),
          {'2026-12-28': 842000, '2026-12-27': 0});
      expect(askodoxHistorySales(null, null), isEmpty);
    });

    test('orders: once each, tests never, each opens its own place', () {
      const o = {'id': 'a', 'stage': 'placed', 'placed_at': '2026-12-28T10:00:00', 'business_name': 'Tea Stall'};
      final mine = askodoxHistoryOrders([o, o, {...o, 'id': 'b', 'is_test': true}], false);
      expect(mine.single.open, '/order-desk/track/a');
      expect(mine.single.title, 'Tea Stall');
      expect(mine.single.amount, isEmpty, reason: 'no price, no ₹0');
      expect(askodoxHistoryOrders(const [o], false, shop: 'S1').single.open, '/desk/S1');
    });

    test('a bill paid out by this person is a minus, a bill still due says how much', () {
      final bill = askodoxHistoryMyBills(const [
        {'token': 't', 'shop': 'Kirana', 'number': '7', 'issued_at': '2026-12-28T10:00:00', 'total_paise': 5000, 'due_paise': 2000, 'status': 'due'}
      ], false).single;
      expect(bill.sub, 'Bill 7, 10:00 AM, Due ₹20');
      expect(bill.open, '/me/bills');
    });
  });

  group('history: page', () {
    testWidgets('everything by day; a kind at a time; a tap opens it', (tester) async {
      final opened = <String>[];
      final repo = _Repo();
      final box = await _pump(tester, repo, _history(), opened: opened);
      await _chat(tester, box, 'c1', 'ఆదివారం ఆఫర్', DateTime(2026, 12, 28, 15, 5));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Sales ₹8,420'), findsOneWidget);
      expect(find.text('Sales ₹7,780'), findsOneWidget);
      expect(find.text('+₹350'), findsOneWidget);
      expect(find.byKey(const ValueKey('askodoxHistoryRow-shopalert:e2')), findsNothing, reason: 'a test is never money');
      expect(find.byKey(const ValueKey('askodoxHistoryRow-order:o1')), findsOneWidget);
      expect(find.text('₹570'), findsOneWidget, reason: 'what its bill says, not the estimate');
      expect(find.text('Bill 48, 6:12 PM, Due ₹100'), findsOneWidget);
      double y(String id) => tester.getTopLeft(find.byKey(ValueKey('askodoxHistoryRow-$id'))).dy;
      expect(y('bill:i48'), lessThan(y('shopalert:e1')));
      expect(y('shopalert:e1'), lessThan(y('c1')));
      expect(y('c1'), lessThan(y('order:o1')));
      expect(y('order:o1'), lessThan(y('bill:i40')));
      expect(repo.bills.first, ('2026-12-22', '2026-12-28', ''));

      await tester.ensureVisible(find.byKey(const ValueKey('askodoxHistoryKind-payment')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('askodoxHistoryKind-payment')));
      await tester.pump();
      expect(find.byKey(const ValueKey('askodoxHistoryRow-c1')), findsNothing);
      expect(find.byKey(const ValueKey('askodoxHistoryRow-shopalert:e1')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('askodoxHistoryKind-all')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('askodoxHistoryKind-all')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('askodoxHistoryRow-bill:i48')));
      await tester.pumpAndSettle();
      expect(opened, contains('/pos/S1/invoice/i48'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Me and My Business in one list, each row says which; one tap leaves one side (owner 2026-12-30)', (tester) async {
      final box = await _pump(tester, _Repo(), _history(), height: 1700);
      await tester.runAsync(() => box.read(askodoxConversationArchiveProvider.notifier).save(AskodoxConversationSnapshot(
          id: 'shopchat', title: 'dues', updatedAt: DateTime(2026, 12, 28, 18), status: AskodoxConversationStatus.active, side: 'seller', data: const {})));
      await _chat(tester, box, 'before', 'an old one', DateTime(2026, 12, 28, 17));
      await tester.pump(const Duration(milliseconds: 300));
      Finder row(String id) => find.byKey(ValueKey('askodoxHistoryRow-$id'), skipOffstage: false);
      expect(row('bill:i48'), findsOneWidget);
      expect(row('bill:mine'), findsOneWidget);
      expect(find.descendant(of: row('shopchat'), matching: find.text('My Business')), findsOneWidget);
      expect(find.descendant(of: row('before'), matching: find.text('My Business')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('askodoxHistorySide-me')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 100));
      expect(row('bill:mine'), findsOneWidget);
      expect(row('bill:i48'), findsNothing);
      expect(row('shopchat'), findsNothing);
      expect(row('before'), findsOneWidget, reason: 'nobody knows its side: it is never lost');
      await tester.tap(find.byKey(const ValueKey('askodoxHistorySide-shop')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 100));
      expect(row('bill:i48'), findsOneWidget);
      expect(row('bill:mine'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('chats: every chat, a star brings it to the top, a tap brings it back', (tester) async {
      final box = await _pump(tester, _Repo(), _history());
      await _chat(tester, box, 'new', 'new chat', DateTime(2026, 12, 28, 10));
      await _chat(tester, box, 'old', 'very old chat', DateTime(2026, 6, 1, 10));
      await tester.pump();
      expect(find.byKey(const ValueKey('askodoxHistoryRow-old')), findsNothing, reason: 'not in the last 7 days');
      await tester.tap(find.byKey(const ValueKey('askodoxHistoryKind-chat')));
      await tester.pump();
      double y(String id) => tester.getTopLeft(find.byKey(ValueKey('askodoxHistoryRow-$id'))).dy;
      expect(y('new'), lessThan(y('old')));
      await tester.tap(find.byKey(const ValueKey('askodoxHistoryStar-old')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(y('old'), lessThan(y('new')));
      await tester.tap(find.byKey(const ValueKey('askodoxHistoryRow-old')));
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('more bills than one answer holds: a tap brings the ones before the last one here, none twice', (tester) async {
      final repo = _Repo(more: true);
      await _pump(tester, repo, _history());
      expect(find.byKey(const ValueKey('askodoxHistoryRow-bill:i39')), findsNothing);
      await tester.ensureVisible(find.byKey(const Key('askodoxHistoryMoreBills')));
      await tester.tap(find.byKey(const Key('askodoxHistoryMoreBills')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(repo.older, [('i40', 2)]);
      expect(find.byKey(const ValueKey('askodoxHistoryRow-bill:i39'), skipOffstage: false), findsOneWidget);
      expect(find.byKey(const ValueKey('askodoxHistoryRow-bill:i40'), skipOffstage: false), findsOneWidget);
      expect(find.byKey(const Key('askodoxHistoryMoreBills')), findsNothing, reason: 'that was all');
    });

    testWidgets('a word is asked of the server too, older days on one tap', (tester) async {
      final repo = _Repo(more: true);
      await _pump(tester, repo, _history(), height: 1700);
      expect(find.textContaining('There are many bills'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('askodoxHistoryOlder')));
      await tester.tap(find.byKey(const Key('askodoxHistoryOlder')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(repo.bills.last.$1, '2026-11-29');
      await tester.tap(find.byKey(const Key('askodoxHistoryFindButton')));
      await tester.pump();
      await tester.enterText(find.byKey(const Key('askodoxHistoryFind')), '450');
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 100));
      expect(repo.bills.last, ('', '', '450'));
      expect(find.byKey(const ValueKey('askodoxHistoryRow-bill:i48')), findsOneWidget, reason: 'its amount, which the server does not look at');
      expect(find.byKey(const ValueKey('askodoxHistoryRow-bill:i3')), findsOneWidget);
      await tester.tap(find.byKey(const Key('askodoxHistoryFindButton')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('askodoxHistoryRow-bill:i3')), findsNothing);
    });

    testWidgets('what did not come is said; what one may not see is just not there; no sales without the tick', (tester) async {
      await _pump(tester, _Repo(ordersFail: const AskodoxPosException('network')), _history());
      expect(find.byKey(const ValueKey('askodoxHistoryLate-orders')), findsOneWidget);
      expect(find.byKey(const ValueKey('askodoxHistoryRow-bill:i48')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await _pump(tester, _Repo(role: 'cashier', ordersFail: const AskodoxPosException('permission')), _history());
      expect(find.byKey(const ValueKey('askodoxHistoryLate-orders')), findsNothing);
      expect(find.textContaining('Sales'), findsNothing);
    });

    testWidgets('a part the owner did not tick is not even asked for', (tester) async {
      final repo = _Repo(role: 'cashier');
      await _pump(tester, repo, _history(), sees: const ['s.voice']);
      expect(repo.bills, isEmpty);
      expect(find.byKey(const ValueKey('askodoxHistoryRow-shopalert:e1')), findsOneWidget);
      expect(find.byKey(const ValueKey('askodoxHistoryRow-order:o1')), findsNothing);
    });

    testWidgets('no net for the shop itself: said, with try again, never "nothing here"', (tester) async {
      await _pump(tester, _Repo(), _history(), side: AsyncValue.error(StateError('no net'), StackTrace.empty));
      expect(find.byKey(const ValueKey('askodoxHistoryLate-shop')), findsOneWidget);
      expect(find.byKey(const Key('askodoxHistoryEmpty')), findsNothing);
    });

    testWidgets('fits a small phone with big letters', (tester) async {
      await _pump(tester, _Repo(), _history(), width: 320, height: 600, scale: 1.3);
      expect(tester.takeException(), isNull);
    });
  });

  group('settings', () {
    testWidgets('the person on top, three cards, the look chosen by its picture', (tester) async {
      await _pump(tester, _Repo(), const AskodoxOneSettingsScreen(), height: 1400);
      addTearDown(() => askodoxThemeChoice.value = AskodoxThemeChoice.light);
      expect(find.byType(AskodoxSetupCard), findsNWidgets(3));
      expect(find.byKey(const Key('askodoxBarLogo')), findsNothing, reason: 'the title stands alone');
      for (final id in ['me', 'notifications', 'language', 'location', 'credits', 'help', 'account', 'signout']) {
        expect(find.byKey(ValueKey('askodoxSetup-$id')), findsOneWidget, reason: id);
      }
      await tester.tap(find.byKey(const ValueKey('askodoxMenuTheme-dark')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(askodoxThemeChoice.value, AskodoxThemeChoice.dark);
      expect(tester.takeException(), isNull);
    });

    testWidgets('fits 320 with big letters; the old look keeps its lines on the page', (tester) async {
      await _pump(tester, _Repo(), const AskodoxOneSettingsScreen(), width: 320, height: 640, scale: 1.3);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      AskodoxLook.setFresh(false);
      await _pump(tester, _Repo(), const AskodoxOneSettingsScreen(), height: 1400);
      expect(find.byType(AskodoxSetupCard), findsNothing);
      expect(find.byKey(const ValueKey('askodoxSetup-me')), findsOneWidget);
    });
  });

  testWidgets('modes: Auto wide, the rest two in a row, a tap picks, fits 320 with big letters', (tester) async {
    final box = await _pump(tester, _Repo(), const Scaffold(body: Center(child: AskodoxAgentPill(te: true))),
        width: 320, height: 640, scale: 1.3, seller: false);
    await tester.tap(find.byKey(const Key('askodoxAgentPill')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    Rect at(String id) => tester.getRect(find.byKey(ValueKey('askodoxAgent-$id')));
    expect(at('auto').width, greaterThan(at('me').width * 1.8));
    expect(at('me').top, at('money').top);
    expect(find.byKey(const Key('askodoxMenuSide-buy')), findsOneWidget);
    expect(find.byKey(const Key('askodoxMenuSide-sell')), findsOneWidget);
    expect(at('me').height, at('money').height);
    await tester.ensureVisible(find.byKey(const ValueKey('askodoxAgent-money')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('askodoxAgent-money')));
    await tester.pumpAndSettle();
    expect(box.read(askodoxAgentProvider), 'money');
    expect(find.byKey(const Key('askodoxAgentsBack')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxAgentsBack')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxAgentsClose')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxAgentsSheet')), findsNothing);
  });

  testWidgets('a side chosen by hand stays and the button says it; Auto lets go (owner 2026-12-30)', (tester) async {
    final box = await _pump(tester, _Repo(), const Scaffold(body: Center(child: AskodoxAgentPill(te: true))), seller: false);
    await tester.tap(find.byKey(const Key('askodoxAgentPill')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxMenuSide-buy')));
    await tester.pumpAndSettle();
    expect(box.read(askodoxSideFixedProvider), isTrue);
    expect(box.read(askodoxSellerModeProvider), isFalse);
    await tester.tap(find.byKey(const Key('askodoxAgentsClose')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const Key('askodoxAgentPill')), matching: find.text('నేను')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxAgentPill')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('askodoxAgent-auto')));
    await tester.pumpAndSettle();
    expect(box.read(askodoxSideFixedProvider), isFalse);
    expect(find.descendant(of: find.byKey(const Key('askodoxAgentPill')), matching: find.text('ఆటో')), findsOneWidget);
  });

  test('letters on the chosen card and pill can be read, light and dark', () {
    for (final dark in [false, true]) {
      AskodoxLook.setDark(dark);
      expect(AskodoxLook.contrast(AskodoxLook.onAccent, AskodoxLook.accent), greaterThan(4.5));
      expect(AskodoxLook.contrast(AskodoxLook.muted, AskodoxLook.sheet), greaterThan(4.5));
      expect(AskodoxLook.contrast(AskodoxLook.accentText, AskodoxLook.sheet), greaterThan(4.5));
      expect(AskodoxLook.contrast(AskodoxLook.accentText, AskodoxLook.saidTint), greaterThan(4.5));
    }
  });
}
