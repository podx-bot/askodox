import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/async/shown_at_once.dart';
import 'package:podx/core/config/environment.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/business/presentation/biz_hub.dart';
import 'package:podx/features/business/presentation/biz_staff.dart';
import 'package:podx/features/fast_bill/fast_bill_desk.dart';
import 'package:podx/features/history/history_data.dart';
import 'package:podx/features/home/domain/home_tile_answers.dart';
import 'package:podx/features/home/presentation/skill_cards.dart';
import 'package:podx/features/money_home/one_touch.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/pos/presentation/pos_sale_screen.dart';
import 'package:podx/features/pos/presentation/pos_tiles.dart';
import 'package:podx/features/shops/presentation/shop_follow_screens.dart';
import 'package:podx/features/steps/presentation/bill_steps_screen.dart';
import 'package:podx/features/steps/presentation/desk_settings_steps_screens.dart';
import 'package:podx/features/steps/presentation/dues_steps_screen.dart';
import 'package:podx/features/steps/presentation/family_list_screen.dart';
import 'package:podx/features/steps/presentation/glance_steps_screens.dart';
import 'package:podx/features/steps/presentation/item_details_steps_screen.dart';
import 'package:podx/features/steps/presentation/order_steps_screens.dart';
import 'package:podx/features/steps/presentation/order_track_steps_screen.dart';
import 'package:podx/features/steps/presentation/people_steps_screens.dart';
import 'package:podx/features/steps/presentation/report_steps_screens.dart';
import 'package:podx/features/steps/presentation/staff_steps_screens.dart';
import 'package:podx/features/steps/presentation/table_order_steps_screen.dart';
import 'package:podx/features/trips/domain/trip_logic.dart';
import 'package:podx/features/trips/presentation/trip_card.dart';
import 'package:podx/shared/widgets/net_picture.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Full audit 2026-12-28, the shop's pages: one yes is saved once, a tap is seen at once, an older answer never lies over a newer
/// one, lists are kept and nothing is asked again when nothing can change. Made-up data only.

/// One question the pages asked.
typedef _Ask = ({String method, String path, Map<String, Object?> query, Map<String, Object?> body});

/// The answer: after [wait]; [lost] = the server did it but the phone never heard; [refused] = a 409 with these words.
class _Say {
  const _Say(this.data, {this.wait = Duration.zero, this.lost = false, this.refused = ''});
  final Object? data;
  final Duration wait;
  final bool lost;
  final String refused;
}

class _Server implements ApiClient {
  _Server(this.reply);
  Object? Function(_Ask ask) reply;
  final asked = <_Ask>[];

  List<_Ask> of(String method, String end) => [for (final a in asked) if (a.method == method && a.path.endsWith(end)) a];
  List<Object?> ids(String end) => [for (final a in of('POST', end)) a.body['client_txn_id']];

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body, ApiRequestOptions options) async {
    final _Ask ask = (
      method: method,
      path: path.split('?').first,
      query: {...options.query, ...Uri.parse(path).queryParameters},
      body: body is Map ? Map<String, Object?>.from(body) : const {},
    );
    asked.add(ask);
    final out = reply(ask);
    final said = out is _Say ? out : _Say(out ?? <String, Object?>{});
    if (said.wait > Duration.zero) await Future<void>.delayed(said.wait);
    if (said.lost) return ApiError<T>(const ApiFailure(ApiFailureType.network, message: 'no net'));
    if (said.refused.isNotEmpty) return ApiError<T>(ApiFailure(ApiFailureType.duplicate, message: said.refused, statusCode: 409));
    return ApiSuccess(said.data as T);
  }

  @override
  Future<ApiResult<T>> get<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('GET', path, null, options);
  @override
  Future<ApiResult<T>> post<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('POST', path, body, options);
  @override
  Future<ApiResult<T>> put<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('PUT', path, body, options);
  @override
  Future<ApiResult<T>> patch<T>(String path, {Object? body, ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('PATCH', path, body, options);
  @override
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) =>
      _go('DELETE', path, null, options);
  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) =>
      throw UnimplementedError();
}

AskodoxPosRepository _repo(_Server server) => AskodoxPosRepository(server, authToken: 't');

Future<AskodoxPosRepository> _open(WidgetTester tester, _Server server, Widget page, {AskodoxPosRepository? repo}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1080, 2340); // 360 x 780
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final mine = repo ?? _repo(server);
  await tester.pumpWidget(ProviderScope(
    key: UniqueKey(),
    overrides: [askodoxPosRepositoryProvider.overrideWithValue(mine)],
    child: MaterialApp.router(
      routerConfig: GoRouter(routes: [
        GoRoute(path: '/', builder: (_, __) => page),
        GoRoute(path: '/pos/:id/invoice/:iid', builder: (_, s) => Scaffold(appBar: AppBar(), body: Text('INVOICE ${s.pathParameters['iid']}'))),
      ]),
    ),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  return mine;
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await tester.pump();
}

String _month(DateTime d) => '${d.year}-${'${d.month}'.padLeft(2, '0')}';

Finder _key(String k) => find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value == k);

void main() {
  group('one yes is saved once', () {
    test('the same words keep their id until an answer came; other words, a refusal and an answer make a new one', () async {
      var now = DateTime(2026, 12, 28, 10);
      final once = AskodoxSaveOnce(now: () => now);
      final sent = <String>[];
      Future<void> send(Object what, {Object? fails}) async {
        try {
          await once.save(what, (id) async {
            sent.add(id);
            if (fails != null) throw fails;
            return 1;
          });
        } on AskodoxPosException catch (_) {}
      }

      await send(['fee', 500], fails: const AskodoxPosException('network'));
      await send(['fee', 500], fails: const AskodoxPosException('failed')); // the server fell over: maybe saved
      await send(['fee', 500]);
      expect(sent.toSet(), hasLength(1), reason: 'lost, lost, answered = one fee');
      await send(['fee', 500]);
      expect(sent[3], isNot(sent[0]), reason: 'the next fee is a new one');
      await send(['fee', 700], fails: const AskodoxPosException('conflict'));
      await send(['fee', 700], fails: const AskodoxPosException('network'));
      expect(sent[5], isNot(sent[4]), reason: 'refused = not saved: a new try');
      now = now.add(const Duration(minutes: 11));
      await send(['fee', 700]);
      expect(sent[6], isNot(sent[5]), reason: 'long after, the same words mean another fee');
    });

    test('salary advance, bonus, monthly fee, renewal, customer, part payment, item, supplier, delivery: tapped again after a lost answer goes with the same id', () async {
      var lose = true;
      final server = _Server((a) => _Say(<String, Object?>{'ok': true}, lost: lose));
      final repo = _repo(server);
      final saves = <String, Future<Object?> Function()>{
        '/advance': () => repo.staffAdvance('b1', 'w1', 50000),
        '/bonus': () => repo.staffBonus('b1', 'w1', 20000),
        '/pay': () => repo.payMonthly('b1', 'm1', {'month': '2026-12', 'amount_paise': 40000}),
        '/renew': () => repo.renewTermMember('b1', 'm1', {'months': 1, 'fee_paise': 100000}),
        '/customers': () => repo.addCustomer('b1', {'name': 'Ravi', 'phone': '9000000001'}),
        '/orders/o1/bill': () => repo.deskBill('b1', 'o1', [{'method': 'cash', 'amount_paise': 10000}]),
        '/stock': () => repo.stock('b1', {'product_id': 'p1', 'kind': 'purchase', 'qty_milli': 10000}),
        '/products': () => repo.addProduct('b1', {'name': 'Tea', 'price_paise': 1000, 'opening_stock_milli': 10000}),
        '/suppliers': () => repo.addSupplier('b1', {'name': 'Milk dairy'}),
        '/delivery-jobs': () => repo.deliveryCreate('b1', {'to': 'Market', 'ask': 'auto'}),
      };
      for (final MapEntry(key: end, value: save) in saves.entries) {
        lose = true;
        await expectLater(save(), throwsA(isA<AskodoxPosException>()));
        lose = false;
        await save();
        final ids = server.ids(end);
        expect(ids, hasLength(2), reason: end);
        expect(ids.first, isNotNull, reason: end);
        expect(ids[1], ids[0], reason: '$end is saved once');
        await save();
        expect(server.ids(end)[2], isNot(ids[0]), reason: '$end: after an answer it is a new one');
      }
    });

    testWidgets('counter: an amount on the pad tapped again after a lost answer is the same bill', (tester) async {
      AskodoxFastBillDesk.resetForTests();
      var lose = true;
      final server = _Server((a) => switch (a.path.split('/').last) {
            'b1' => {'id': 'b1', 'name': 'Tea shop', 'registration_type': 'unregistered', 'state_code': '37', 'permissions': ['sell', 'collect']},
            'products' => {'products': [{'id': 'p1', 'name': 'Tea', 'unit': 'pcs', 'price_paise': 1000}]},
            'quick-bill' => _Say(const {'id': 'inv1', 'number': 'A1'}, lost: lose),
            _ => null,
          });
      await _open(tester, server, const AskodoxPosSaleScreen(businessId: 'b1'));
      await tester.pump(const Duration(seconds: 1));
      Future<void> cash() async {
        await _tap(tester, _key('askodoxPosCash'));
        await tester.pump(const Duration(seconds: 1));
      }

      for (final k in ['5', '0']) {
        await _tap(tester, _key('askodoxPadKey-$k'));
      }
      await cash();
      lose = false;
      await tester.pump(const Duration(seconds: 5)); // the words over the buttons are gone
      await tester.pumpAndSettle();
      await cash();
      final ids = server.ids('/quick-bill');
      expect(ids, hasLength(2));
      expect(ids[1], ids[0]);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('item: stock added again after a lost answer is added once', (tester) async {
      var lose = true;
      final server = _Server((a) {
        if (a.path.endsWith('/businesses/b1')) return {'id': 'b1', 'my_role': 'owner', 'permissions': ['view', 'sell', 'products', 'stock']};
        if (a.path.endsWith('/products/p1')) {
          return {'id': 'p1', 'name': 'Rice', 'unit': 'kg', 'price_paise': 5000, 'track_stock': true, 'stock_milli': 4000};
        }
        if (a.path.endsWith('/stock')) return _Say(const {'move_id': 'm1'}, lost: lose);
        return null;
      });
      await _open(tester, server, const AskodoxItemDetailsStepsScreen(businessId: 'b1', productId: 'p1'));
      await tester.pumpAndSettle();
      Future<void> add() async {
        await _tap(tester, _key('askodoxItemDetailsStepsStock'));
        await tester.pumpAndSettle();
        await tester.enterText(_key('askodoxItemDetailsStepsStockQty'), '10');
        await _tap(tester, _key('askodoxItemDetailsStepsStockSave'));
        await tester.pumpAndSettle();
      }

      await add();
      lose = false;
      await add();
      final ids = server.ids('/stock');
      expect(ids, hasLength(2));
      expect(ids[1], ids[0]);
    });

    group('stock that came, said in the chat', () {
      late int stock;
      late Set<String> seen;
      late bool lose;
      late _Server server;
      setUp(() {
        stock = 0;
        seen = {};
        lose = true;
        server = _Server((a) {
          if (a.path.endsWith('/desk/menu')) return {'items': [{'id': 'p1', 'name': 'Milk', 'unit': 'pcs', 'price_paise': 3000}]};
          if (a.path.endsWith('/stock')) {
            if (seen.add('${a.body['client_txn_id']}')) stock += a.body['qty_milli']! as int;
            return _Say(const {'ok': true}, lost: lose);
          }
          return null;
        });
      });

      testWidgets('the count is changed after a lost answer: only the difference goes in', (tester) async {
        await _open(tester, server, const Scaffold(body: SingleChildScrollView(child: AskodoxStockInSkillCard(businessId: 'b1', said: 'milk 10'))));
        await tester.pumpAndSettle();
        await _tap(tester, _key('askodoxSkillStockYes'));
        await tester.pumpAndSettle();
        expect(stock, 10000);
        lose = false;
        await _tap(tester, _key('askodoxSkillStockEdit'));
        await tester.pumpAndSettle();
        await _tap(tester, _key('askodoxSkillStockMore-p1'));
        await _tap(tester, _key('askodoxSkillStockMore-p1'));
        await _tap(tester, _key('askodoxSkillStockYes'));
        await tester.pumpAndSettle();
        expect(stock, 12000, reason: '10 are in already: 2 more, not 12 more');
        expect(_key('askodoxSkillStockDone'), findsOneWidget);
      });

      testWidgets('done and scrolled away: it does not ask for the same stock again', (tester) async {
        lose = false;
        final scroll = ScrollController();
        addTearDown(scroll.dispose);
        const spec = AskodoxSkillCardSpec(
            key: 'shop_stock_in', said: 'milk 10', business: {'id': 'b1', 'name': 'Tea shop', 'role': 'owner', 'permissions': ['stock', 'products']});
        await _open(
            tester,
            server,
            Scaffold(
                body: ListView.builder(
                    controller: scroll,
                    itemCount: 30,
                    itemBuilder: (_, i) => i == 0 ? askodoxSkillCard(spec, te: false) : SizedBox(height: 300, child: Text('$i')))));
        await tester.pumpAndSettle();
        await _tap(tester, _key('askodoxSkillStockYes'));
        await tester.pumpAndSettle();
        expect(stock, 10000);
        scroll.jumpTo(6000);
        await tester.pumpAndSettle();
        scroll.jumpTo(0);
        await tester.pumpAndSettle();
        expect(_key('askodoxSkillStockYes'), findsNothing);
        expect(_key('askodoxSkillStockDone'), findsOneWidget);
        expect(stock, 10000);
      });
    });

    testWidgets('table order: the kitchen gets one line, and nobody is asked to tap again when it did arrive', (tester) async {
      final items = <Map<String, Object?>>[];
      final server = _Server((a) {
        if (a.path.endsWith('/products')) {
          return {
            'products': [
              {'id': 'p1', 'name': 'Tea', 'unit': 'pcs', 'price_paise': 1000},
            ]
          };
        }
        if (a.path.endsWith('/items')) {
          items.add({'id': 'i${items.length}', 'product_id': 'p1', 'name': 'Tea', 'qty_milli': 1000, 'unit': 'pcs', 'price_paise': 1000});
          return const _Say(null, lost: true);
        }
        if (a.path.endsWith('/orders/o1')) return {'id': 'o1', 'status': 'open', 'table_name': 'T1', 'items': items};
        if (a.path.endsWith('/businesses/b1')) return {'id': 'b1', 'permissions': ['sell']};
        return null;
      });
      await _open(tester, server, const AskodoxTableOrderStepsScreen(businessId: 'b1', orderId: 'o1'));
      await tester.pumpAndSettle();
      final add = _key('askodoxTableOrderStepsAdd');
      if (add.evaluate().isNotEmpty) {
        await _tap(tester, add);
        await tester.pumpAndSettle();
      }
      await _tap(tester, find.text('Tea').last);
      await tester.pumpAndSettle();
      final ok = _key('askodoxTableOrderStepsAddOk');
      if (ok.evaluate().isNotEmpty) {
        await _tap(tester, ok);
        await tester.pumpAndSettle();
      }
      expect(items, hasLength(1));
      expect(find.textContaining('tap again'), findsNothing);
    });

    group('dues: one payment over two bills', () {
      late Map<String, int> due;
      late Set<String> lost, fails, seen;
      Map<String, Object?> dues() {
        final bills = [
          for (final (id, day) in const [('i1', '2026-11-10'), ('i2', '2026-11-15')])
            if (due[id]! > 0) {'id': id, 'number': id, 'local_date': day, 'due_paise': due[id], 'total_paise': due[id]},
        ];
        final sum = due.values.fold(0, (a, b) => a + b);
        return {
          'total_paise': sum,
          'people': [if (sum > 0) {'name': 'Ramesh', 'last4': '4321', 'due_paise': sum, 'oldest': '2026-11-10', 'bills': bills}],
        };
      }

      late _Server server;
      setUp(() {
        due = {'i1': 50000, 'i2': 100000};
        lost = {};
        fails = {};
        seen = {};
        server = _Server((a) {
          if (a.path.endsWith('/dues')) return dues();
          if (a.path.endsWith('/settle')) {
            final id = a.path.split('/').reversed.elementAt(1);
            if (fails.contains(id)) return const _Say(null, lost: true);
            if (seen.add('${a.body['client_txn_id']}')) {
              final paise = a.body['amount_paise'] as int? ?? due[id]!;
              if (paise > due[id]!) return const _Say(null, refused: 'Amount must be between and the balance.');
              due[id] = due[id]! - paise;
            }
            return _Say({'due_paise': due[id]}, lost: lost.contains(id));
          }
          return null;
        });
      });

      Future<void> all(WidgetTester tester) async {
        await _open(tester, server, const AskodoxDuesStepsScreen(businessId: 'b1'));
        await _tap(tester, _key('askodoxDuesStepsPerson-Ramesh-4321'));
        await tester.pumpAndSettle();
        await _tap(tester, _key('askodoxDuesStepsGot'));
        await tester.pumpAndSettle();
      }

      testWidgets('the last answer was lost but it is written: received in full, nothing typed again', (tester) async {
        lost = {'i2'};
        await all(tester);
        expect(_key('askodoxDuesSteps3'), findsOneWidget);
        expect(find.text('₹1,500 received'), findsOneWidget);
        expect(due.values, everyElement(0));
      });

      testWidgets('the second bill was not written: only what is left is asked, and the first is never paid twice', (tester) async {
        fails = {'i2'};
        await all(tester);
        expect(_key('askodoxDuesSteps2'), findsOneWidget);
        expect(find.textContaining('Saved ₹500'), findsOneWidget);
        expect(find.text('₹1,000'), findsWidgets, reason: 'the pad holds the rest');
        fails = {};
        await tester.pump(const Duration(seconds: 5)); // the words over the button are gone
        await tester.pumpAndSettle();
        await _tap(tester, _key('askodoxDuesStepsGot'));
        await tester.pumpAndSettle();
        expect(_key('askodoxDuesSteps3'), findsOneWidget);
        expect(due.values, everyElement(0));
        expect(server.of('POST', '/i1/settle'), hasLength(1));
        expect(server.ids('/i2/settle').toSet(), hasLength(1), reason: 'the same part keeps its id');
        expect(find.text('₹1,500 received'), findsOneWidget, reason: 'the receipt says what the person gave, not the last part');
      });

      testWidgets('the same in the chat card: the rest is asked by itself, and written', (tester) async {
        fails = {'i2'};
        await _open(tester, server, const Scaffold(body: SingleChildScrollView(child: AskodoxDuesSkillCard(businessId: 'b1', said: 'ramesh 1500'))));
        await tester.pumpAndSettle();
        await _tap(tester, _key('askodoxSkillDuesYes'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Saved ₹500'), findsOneWidget);
        expect(find.descendant(of: _key('askodoxSkillDues'), matching: find.text('₹1,000')), findsOneWidget);
        fails = {};
        await _tap(tester, _key('askodoxSkillDuesYes'));
        await tester.pumpAndSettle();
        expect(_key('askodoxSkillDuesDone'), findsOneWidget);
        expect(due.values, everyElement(0), reason: 'said to be received = in the books');
        expect(find.textContaining('Got ₹1,500'), findsOneWidget);
      });
    });
  });

  group('a tap is seen at once', () {
    test('the list that comes back with the first tick does not take the second one off; a refused one goes back', () async {
      var draws = 0;
      final now = AskodoxShownAtOnce<String>(() => draws++);
      final sent = <String>[];
      final gates = {for (final i in 'abc'.split('')) i: Completer<void>()};
      final refused = <Object>[];
      for (final i in 'abc'.split('')) {
        unawaited(now.tap(i, 'done', () async {
          sent.add(i);
          await gates[i]!.future;
        }, refused: refused.add));
      }
      expect([for (final i in 'abc'.split('')) now.of(i)], ['done', 'done', 'done']);
      await Future<void>.delayed(Duration.zero);
      expect(sent, ['a'], reason: 'one after the other');
      gates['a']!.complete();
      await Future<void>.delayed(Duration.zero);
      expect((now.of('a'), now.of('b')), (null, 'done'));
      gates['b']!.completeError('no');
      gates['c']!.complete();
      await Future<void>.delayed(Duration.zero);
      expect(sent, ['a', 'b', 'c']);
      expect(refused, ['no']);
      expect(now.quiet, isTrue);
      expect(draws, greaterThan(3));
    });

    testWidgets('family list: three quick ticks all count; one that is refused goes back with a word', (tester) async {
      final state = {'Sugar': 'open', 'Milk': 'open', 'Rice': 'open'};
      Map<String, Object?> list() => {
            'id': 'f1', 'name': 'Home', 'open': state.values.where((s) => s == 'open').length, 'members': <Object?>[],
            'items': [for (final e in state.entries) {'id': e.key, 'text': e.key, 'state': e.value}],
          };
      final server = _Server((a) {
        if (a.path.contains('/items/')) {
          final item = a.path.split('/').last;
          if (item == 'Rice') return const _Say(null, wait: Duration(milliseconds: 1200), refused: 'Not now');
          state[item] = '${a.body['state']}';
          return _Say(list(), wait: const Duration(milliseconds: 1200));
        }
        if (a.path.endsWith('/family-lists')) return {'lists': [list()]};
        return list();
      });
      await _open(tester, server, const AskodoxFamilyListScreen());
      await tester.pumpAndSettle();
      bool ticked(String i) =>
          tester.widget<Checkbox>(find.descendant(of: _key('askodoxFamilyItem-$i'), matching: find.byType(Checkbox))).value == true;
      for (final i in state.keys.toList()) {
        await tester.tap(find.descendant(of: _key('askodoxFamilyItem-$i'), matching: find.byType(Checkbox)));
        await tester.pump(const Duration(milliseconds: 250));
        expect(ticked(i), isTrue, reason: '$i, a moment after the tap');
      }
      await tester.pump(const Duration(milliseconds: 1000)); // the first answer: milk and rice are open in it
      expect([ticked('Sugar'), ticked('Milk'), ticked('Rice')], [true, true, true]);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect([ticked('Sugar'), ticked('Milk'), ticked('Rice')], [true, true, false]);
      expect(find.textContaining('Not now'), findsWidgets);
      expect(server.asked.where((a) => a.path.contains('/items/')), hasLength(3));
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('attendance: two people marked one after the other are seen at once', (tester) async {
      final marks = <String, String>{};
      final server = _Server((a) {
        if (a.path.endsWith('/attendance/mark')) {
          return _Say(() {
            marks['${a.body['ref']}'] = '${a.body['status']}';
            return <String, Object?>{};
          }(), wait: const Duration(seconds: 1));
        }
        if (a.path.endsWith('/attendance/today')) {
          return {
            'counts': {'present': marks.length, 'absent': 2 - marks.length},
            'people': [
              for (final r in ['w1', 'w2']) {'ref': r, 'name': 'Worker $r', 'today': marks[r] == null ? null : {'status': marks[r]}},
            ],
          };
        }
        return null;
      });
      await _open(tester, server, const AskodoxAttendanceStepsScreen(businessId: 'b1'));
      await tester.pumpAndSettle();
      expect(find.text('0 / 2'), findsOneWidget);
      for (final r in ['w1', 'w2']) {
        await _tap(tester, _key('askodoxAttendanceStepsRow-$r'));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(_key('askodoxAttStepsMark-$r-P'));
        await tester.pump(const Duration(milliseconds: 400));
      }
      expect(find.text('2 / 2'), findsOneWidget, reason: 'before the second answer is here');
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('2 / 2'), findsOneWidget);
      expect(marks, {'w1': 'P', 'w2': 'P'});
    });

    testWidgets("orders: while one is being saved the other's buttons stay open", (tester) async {
      final stage = {'o1': 'preparing', 'o2': 'preparing'};
      final server = _Server((a) {
        if (a.path.endsWith('/advance')) {
          final id = a.path.split('/').reversed.elementAt(1);
          return _Say(() {
            stage[id] = '${a.body['stage']}';
            return <String, Object?>{};
          }(), wait: const Duration(seconds: 2));
        }
        if (a.path.endsWith('/desk/orders')) {
          return {
            'orders': [
              for (final (n, id) in const [(1, 'o1'), (2, 'o2')])
                {'id': id, 'order_no': n, 'kind': 'takeaway', 'stage': stage[id], 'items': [{'name': 'Tea', 'qty': 1, 'unit': 'pcs'}], 'total_paise': 1000},
            ],
            'counts': {'active': 2},
          };
        }
        if (a.path.endsWith('/businesses/b1')) return {'id': 'b1', 'my_role': 'owner', 'permissions': ['sell', 'collect', 'products']};
        return null;
      });
      await _open(tester, server, const AskodoxOrdersStepsScreen(businessId: 'b1'));
      await tester.pump(const Duration(seconds: 1));
      await _tap(tester, _key('askodoxOrdersQuickReady-o1'));
      await tester.pump(const Duration(milliseconds: 100));
      await _tap(tester, _key('askodoxOrdersQuickReady-o2'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(server.of('POST', '/advance'), hasLength(2), reason: 'both taps were taken');
      expect(_key('askodoxOrdersQuickReady-o1'), findsNothing, reason: 'the first one stands as ready already');
      await tester.pump(const Duration(seconds: 5));
      expect(stage, {'o1': 'ready', 'o2': 'ready'});
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a task ticked and a shop followed: at once, and back with a word when it was not saved', (tester) async {
      final server = _Server((a) {
        if (a.method == 'POST' && a.path.contains('/tasks/')) return const _Say(null, wait: Duration(seconds: 1), refused: 'Not now');
        if (a.path.endsWith('/tasks')) {
          return {
            'tasks': [
              {'id': 't1', 'title': 'Sweep', 'status': 'open', 'assignee': '12', 'assignee_name': 'Ravi'},
            ]
          };
        }
        if (a.path.endsWith('/follow')) return const _Say(null, wait: Duration(seconds: 1), lost: true);
        if (a.path.contains('/api/shops/')) return {'id': 'b1', 'name': 'Tea shop', 'following': false, 'followers': 7};
        return null;
      });
      await _open(tester, server, const AskodoxBizTasksScreen(businessId: 'b1'));
      await tester.pumpAndSettle();
      bool done() => tester.widget<CheckboxListTile>(_key('askodoxTask-t1')).value == true;
      await _tap(tester, _key('askodoxTask-t1'));
      expect(done(), isTrue);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(done(), isFalse);
      expect(find.textContaining('Not now'), findsOneWidget);

      await _open(tester, server, const AskodoxShopFollowScreen(businessId: 'b1'));
      await tester.pump();
      await _tap(tester, find.text('Follow'));
      expect(find.text('Unfollow'), findsOneWidget);
      expect(find.text('8 followers'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.text('7 followers'), findsOneWidget);
      expect(find.text('Follow'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });
  });

  testWidgets('who hears each step: two quick ticks are both saved, a refused one goes back', (tester) async {
    final saved = <String>['u0'];
    final server = _Server((a) {
      Map<String, Object?> now() => {
            'people': [for (final (i, n) in const ['Ravi', 'Sita', 'Gopi'].indexed) {'id': 'u$i', 'label': n, 'role': 'cashier'}],
            'routing': {'new': [...saved]},
          };
      if (a.method == 'PUT' && a.path.endsWith('/desk/settings')) {
        final wanted = [for (final x in (a.body['routing'] as Map)['new'] as List) '$x'];
        if (wanted.length > 2) return const _Say(null, wait: Duration(milliseconds: 600), refused: 'Not now');
        saved
          ..clear()
          ..addAll(wanted);
        return _Say(now(), wait: const Duration(milliseconds: 600));
      }
      return a.path.endsWith('/desk/settings') ? now() : null;
    });
    await _open(tester, server, const AskodoxDeskSettingsStepsScreen(businessId: 'b1'));
    await tester.pumpAndSettle();
    await _tap(tester, _key('askodoxDeskStepsPick-new'));
    await tester.pumpAndSettle();
    bool on(int i) => tester.widget<CheckboxListTile>(_key('askodoxDeskStepsRoute-new-u$i')).value == true;
    await tester.tap(_key('askodoxDeskStepsRoute-new-u0'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(_key('askodoxDeskStepsRoute-new-u1'));
    await tester.pump(const Duration(milliseconds: 100));
    expect([on(0), on(1)], [false, true]);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump();
    expect(saved, ['u1']);
    expect([on(0), on(1), on(2)], [false, true, false]);
    await tester.pump(const Duration(seconds: 5));
  });

  group('photos of the items', () {
    testWidgets('a tile asks for its photo by the shared address; a new photo is a new address', (tester) async {
      final server = _Server((_) => null);
      final base = Uri.parse('https://shop.example');
      Future<String> tile(String at) async {
        await tester.pumpWidget(ProviderScope(
          key: UniqueKey(),
          overrides: [
            askodoxPosRepositoryProvider.overrideWithValue(_repo(server)),
            appConfigProvider.overrideWithValue(AppConfig(
                environment: AppEnvironment.development,
                backendProvider: BackendProvider.mock,
                apiBaseUrl: base,
                storageUrl: null,
                authSettings: const {'otpEnabled': 'false'},
                mapsProvider: 'mock',
                loggingLevel: LoggingLevel.none)),
          ],
          child: MaterialApp(
            home: Center(
              child: SizedBox(
                width: 110,
                height: 130,
                child: AskodoxPosProductTile(
                    businessId: 'b1', product: {'id': 'p1', 'name': 'Tea', 'photo_at': at}, priceText: '₹10', onTap: () {}),
              ),
            ),
          ),
        ));
        final photo = find.byType(AskodoxNetPicture);
        return photo.evaluate().isEmpty ? '' : tester.widget<AskodoxNetPicture>(photo).url;
      }

      expect(await tile('2026-12-28T10:00:00+00:00'),
          'https://shop.example/api/pos/shops/b1/photo/product/p1?v=2026-12-28T10%3A00%3A00%2B00%3A00');
      expect(await tile('2026-12-28T11:00:00+00:00'), contains('v=2026-12-28T11'));
      expect(await tile(''), isEmpty);
      expect(server.asked, isEmpty, reason: 'no second way: it counted with the bills');
    });

    testWidgets("the studio's photo goes out small enough to be saved", (tester) async {
      await tester.runAsync(() async {
        final grain = Random(7);
        final photo = img.Image(width: 1024, height: 1024);
        for (final p in photo) {
          p.setRgb(110 + grain.nextInt(40), 90 + grain.nextInt(40), 70 + grain.nextInt(40));
        }
        final png = img.encodePng(photo);
        expect(png.length, greaterThan(1000 * 1000));
        final out = base64Decode((await askodoxPosShrinkPhoto(png, side: 640))!);
        expect(out.sublist(0, 3), [0xFF, 0xD8, 0xFF]);
        expect(out.length, lessThanOrEqualTo(290 * 1024));
        expect(img.decodeJpg(out)!.width, 640);
      });
    });
  });

  group('an older answer never lies over a newer one', () {
    testWidgets('cashbook: October stays October when November answers late; a month that cannot be read says so', (tester) async {
      var down = false;
      final server = _Server((a) {
        if (!a.path.endsWith('/cashbook')) return null;
        final month = '${a.query['month']}';
        if (down) return const _Say(null, lost: true);
        final now = DateTime.now();
        final late = month == _month(DateTime(now.year, now.month - 1));
        return _Say({
          'month': month, 'income_paise': 0, 'expense_paise': 0,
          'entries': [{'id': 'e1', 'kind': 'income', 'category': 'ROW $month', 'amount_paise': 1000, 'date': '$month-01'}],
        }, wait: Duration(milliseconds: late ? 3000 : 300));
      });
      await _open(tester, server, const AskodoxCashbookStepsScreen(businessId: 'b1'));
      await tester.pump(const Duration(seconds: 1));
      Future<void> before() async {
        await tester.tap(_key('askodoxCashbookStepsPrev'));
        await tester.pump(const Duration(milliseconds: 400));
      }

      final now = DateTime.now();
      final wanted = _month(DateTime(now.year, now.month - 2));
      await before();
      await before();
      await tester.pump(const Duration(seconds: 5));
      expect(server.of('GET', '/cashbook').last.query['month'], wanted);
      expect(find.textContaining('ROW $wanted'), findsWidgets);
      down = true;
      await before();
      await tester.pump(const Duration(seconds: 3));
      expect(find.textContaining('ROW $wanted'), findsNothing, reason: 'no older month under the new name');
    });
  });

  group('lists are kept', () {
    Map<String, Object?> item(String name) => {'id': 'p1', 'name': name, 'unit': 'pcs', 'price_paise': 1000, 'available': true};

    testWidgets('the bill page opened again shows its tiles at once and does not bring the lists down twice', (tester) async {
      final server = _Server((a) => switch (a.path.split('/').last) {
            'menu' => _Say({'items': [item('Tea')]}, wait: const Duration(seconds: 2)),
            'products' => _Say({'products': [item('Tea')]}, wait: const Duration(seconds: 2)),
            'combos' => {'combos': <Object?>[]},
            _ => null,
          });
      final repo = await _open(tester, server, const AskodoxBillStepsScreen(businessId: 'b1'));
      expect(find.text('Tea'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('Tea'), findsOneWidget);
      await _open(tester, server, const AskodoxBillStepsScreen(businessId: 'b1'), repo: repo);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Tea'), findsOneWidget, reason: 'no wait the second time');
      await tester.pump(const Duration(seconds: 3));
      expect(server.of('GET', '/desk/menu'), hasLength(1));
      expect(server.of('GET', '/products'), hasLength(1));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    });

    test('old: shown at once and read again behind; a saved item drops them, a bill does not; no net = the kept ones', () async {
      var now = DateTime(2026, 12, 28, 10);
      var name = 'Tea';
      var down = false;
      final server = _Server((a) => down
          ? const _Say(null, lost: true)
          : a.path.endsWith('/products') && a.method == 'GET'
              ? {'products': [item(name)]}
              : a.path.endsWith('/customers')
                  ? {'customers': <Object?>[]}
                  : null);
      final repo = _repo(server);
      final lists = AskodoxKeptLists(now: () => now);
      Future<List<Object?>> read({List<Object?>? seen}) async => [
            for (final p in await lists.read<List<AskodoxJson>>('b1', 'products', () => repo.products('b1'),
                meanwhile: (l) => seen?.add(l.first['name'])))
              p['name']
          ];
      expect(await read(), ['Tea']);
      name = 'Green tea';
      expect(await read(), ['Tea'], reason: 'a moment ago');
      now = now.add(const Duration(minutes: 2));
      final seen = <Object?>[];
      expect(await read(seen: seen), ['Green tea']);
      expect(seen, ['Tea']);
      down = true;
      now = now.add(const Duration(minutes: 2));
      expect(await read(), ['Green tea'], reason: 'no net: the shop goes on with what it has');
      down = false;

      Future<int> asks() async {
        await repo.keptProducts('b1');
        await repo.keptCustomers('b1');
        return server.of('GET', '/products').length * 100 + server.of('GET', '/customers').length;
      }

      final first = await asks();
      expect(await asks(), first);
      await repo.deviceSeries('b1', 'd1');
      expect(await asks(), first, reason: 'the bill page sends this each time it is opened');
      await repo.quickBill('b1', {'lines': <Object?>[]});
      expect(await asks(), first + 1, reason: 'a bill can bring a new customer, no new item');
      await repo.updateProduct('b1', 'p1', {'price_paise': 1200});
      expect(await asks(), first + 1 + 101);
    });

    test('after the shop talk in the chat they are read anew; after any other answer they stay', () async {
      final server = _Server((a) => {'items': <Object?>[]});
      final repo = _repo(server);
      await repo.keptMenu('b1');
      askodoxListsAfterTalk(repo, 'chat');
      await repo.keptMenu('b1');
      expect(server.of('GET', '/desk/menu'), hasLength(1));
      askodoxListsAfterTalk(repo, 'shop_talk');
      await repo.keptMenu('b1');
      expect(server.of('GET', '/desk/menu'), hasLength(2));
    });

    test('an answer from before a save is not kept', () async {
      final gate = Completer<List<int>>();
      final lists = AskodoxKeptLists();
      final early = lists.read<List<int>>('b1', 'x', () => gate.future);
      await Future<void>.delayed(Duration.zero);
      lists.changed('b1');
      gate.complete([1]);
      expect(await early, [1]);
      expect(await lists.read<List<int>>('b1', 'x', () async => [2]), [2]);
    });
  });

  group('nothing is cut without a word', () {
    testWidgets('customers: a name that is not in the cut list is asked from the server', (tester) async {
      final server = _Server((a) => a.path.endsWith('/customers')
          ? {
              'customers': [
                if ('${a.query['q'] ?? ''}'.isEmpty) {'id': 'c1', 'name': 'Anil', 'phone': '9000000001'} else {'id': 'c9', 'name': 'Venkatesh', 'phone': '9000000009'},
              ],
              'more': '${a.query['q'] ?? ''}'.isEmpty,
            }
          : null);
      await _open(tester, server, const AskodoxCustomersStepsScreen(businessId: 'b1'));
      await tester.pumpAndSettle();
      expect(find.text('Anil'), findsOneWidget);
      await tester.enterText(_key('askodoxCustomersStepsSearch'), 'venk');
      await tester.pump();
      expect(find.text('Anil'), findsNothing);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(find.text('Venkatesh'), findsOneWidget);
      expect(server.of('GET', '/customers').last.query['q'], 'venk');
    });

    testWidgets('customers: somebody of that name in the cut list does not hide the other one', (tester) async {
      final server = _Server((a) => a.path.endsWith('/customers')
          ? {
              'customers': [
                {'id': 'c1', 'name': 'A Ramesh', 'phone': '9000000001'},
                if ('${a.query['q'] ?? ''}'.isNotEmpty) {'id': 'c9', 'name': 'Ramesh K', 'phone': '9000000009'},
              ],
              'more': '${a.query['q'] ?? ''}'.isEmpty,
            }
          : null);
      await _open(tester, server, const AskodoxCustomersStepsScreen(businessId: 'b1'));
      await tester.pumpAndSettle();
      await tester.enterText(_key('askodoxCustomersStepsSearch'), 'ramesh');
      await tester.pump();
      expect(find.text('A Ramesh'), findsOneWidget, reason: 'what the phone has is there at once');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(find.text('Ramesh K'), findsOneWidget);
      expect(find.text('A Ramesh'), findsOneWidget, reason: 'once, not twice');
      await tester.enterText(_key('askodoxCustomersStepsSearch'), '+91 90000 00009');
      await tester.pump(const Duration(milliseconds: 500));
      expect(server.of('GET', '/customers').last.query['q'], '9000000009');
    });

    testWidgets('bill history: "the last 300", and a tap adds the older ones to the list and to the sums', (tester) async {
      Map<String, Object?> bill(int n) => {'id': 'i$n', 'number': 'A/$n', 'local_date': '2026-12-28', 'status': 'issued', 'total_paise': 1000, 'due_paise': 0, 'modes': ['cash'], 'customer_name': ''};
      final server = _Server((a) {
        if (!a.path.endsWith('/bills')) return null;
        final skip = int.parse('${a.query['skip'] ?? 0}');
        return {
          'bills': [for (var n = 5 - skip; n > 5 - skip - 3 && n > 0; n--) bill(n)],
          'totals': {'cash': skip == 0 ? 3000 : 2000, 'due': 0},
          'more': skip == 0,
          'skipped': skip,
        };
      });
      await _open(tester, server, const AskodoxBillHistoryStepsScreen(businessId: 'b1'));
      await tester.pumpAndSettle();
      expect(find.text('the last 3 bills'), findsOneWidget);
      await _tap(tester, _key('askodoxBillHistoryStepsOlder'));
      await tester.pumpAndSettle();
      expect(server.of('GET', '/bills').last.query['skip'], 3);
      expect(_key('askodoxBillHistoryStepsOlder'), findsNothing);
      expect(find.text('5 bills', skipOffstage: false), findsOneWidget);
      expect(find.text('₹50', skipOffstage: false), findsWidgets);
    });
  });

  group('money the owner did not allow is left out, never shown as nothing', () {
    Map<String, Object?> hub(List<String>? hidden) => {
          'date': '2026-12-28',
          'sales': {'paise': hidden == null ? 250000 : 0, 'bills': hidden == null ? 12 : 0},
          'split': {'cash_paise': hidden == null ? 100000 : 0, 'online_paise': hidden == null ? 150000 : 0},
          'dues': {'paise': 0, 'people': 0},
          'orders': {'new': 3},
          'menu': {'low_stock': 2},
          'sounds': 0,
          if (hidden != null) 'money_hidden': hidden,
        };

    test('an older server names nothing: everything is shown as before', () {
      expect(askodoxHubShows(hub(null), 'sales'), isTrue);
      expect(askodoxHubShows(null, 'sales'), isTrue);
      expect(askodoxHubShows(hub(['sales', 'split']), 'sales'), isFalse);
      expect(askodoxHubShows(hub(['sales', 'split']), 'dues'), isTrue);
    });

    test('words, voice and history', () {
      final mine = hub(['sales', 'split', 'dues']);
      for (final tile in ['sales', 'payments', 'dues']) {
        expect(askodoxShopTileAnswer(tile, mine, te: false), 'The owner has to allow you to see this.');
      }
      expect(askodoxShopTileAnswer('dues', hub(['sales', 'split']), te: false), 'Nobody owes you money.');
      expect(askodoxTodaySpoken(mine, false), '3 new orders.');
      expect(askodoxHistorySales(mine, null), isEmpty);
      expect(askodoxHistorySales(hub(null), null), {'2026-12-28': 250000});
    });

    testWidgets('the shop page and the bills & money page', (tester) async {
      for (final (hidden, seen) in [(null, true), (const ['sales', 'split', 'dues'], false)]) {
        final server = _Server((a) => a.path.endsWith('/hub')
            ? hub(hidden)
            : a.path.endsWith('/businesses/b1')
                ? {'id': 'b1', 'name': 'Tea shop', 'my_role': 'waiter', 'template': 'restaurant', 'permissions': ['view', 'sell']}
                : null);
        await _open(tester, server, const Scaffold(body: SingleChildScrollView(child: AskodoxBizHubBody(businessId: 'b1'))));
        await tester.pumpAndSettle();
        expect(find.text("Today's sales"), seen ? findsOneWidget : findsNothing);
        expect(find.text('Dues'), seen ? findsOneWidget : findsNothing);
        expect(find.textContaining('₹'), seen ? findsWidgets : findsNothing);
        await _open(tester, server, const AskodoxBizGroupScreen(businessId: 'b1', groupId: 'money'));
        await tester.pumpAndSettle();
        expect(find.text('Cash'), seen ? findsOneWidget : findsNothing);
        expect(find.textContaining('₹'), seen ? findsWidgets : findsNothing);
      }
    });
  });

  group('nothing is asked when nothing can change', () {
    testWidgets('an order that is over is not asked again', (tester) async {
      var stage = 'ready';
      final server = _Server((a) => a.path.contains('/mine/o1')
          ? {'id': 'o1', 'stage': stage, 'kind': 'takeaway', 'shop': 'Tea shop', 'items': <Object?>[], 'total_paise': 1000}
          : null);
      await _open(tester, server, const AskodoxOrderTrackStepsScreen(orderId: 'o1'));
      int asked() => server.asked.where((a) => a.path.endsWith('/mine/o1')).length;
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(seconds: 8));
        await tester.pump();
      }
      expect(asked(), 4);
      stage = 'done';
      await tester.pump(const Duration(seconds: 8));
      await tester.pump();
      final last = asked();
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(seconds: 8));
      }
      expect(asked(), last);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('a ride that was delivered is asked once a minute, not every 4 seconds', (tester) async {
      final card = <String, Object?>{'job_id': 'j1', 'status': 'DELIVERED', 'kind': 'ride'};
      final server = _Server((a) => a.path.contains('/trips/') || a.path.contains('/dispatch/') ? card : null);
      await _open(tester, server, Scaffold(body: SingleChildScrollView(child: AskodoxTripCard(card: card, te: false))));
      final before = server.asked.length;
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(seconds: 4));
      }
      expect(server.asked.length - before, lessThanOrEqualTo(2));
      await tester.pumpWidget(const SizedBox());
    });

    test('Home asks for rides when the server says so', () {
      expect(askodoxTripAgain(300), const Duration(minutes: 5));
      expect(askodoxTripAgain(null), askodoxTripPollIdle, reason: 'an older server says nothing');
      expect(askodoxTripAgain(1), askodoxTripPollIdle, reason: 'never faster than it was');
    });
  });
}
