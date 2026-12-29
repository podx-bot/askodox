import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/api/api_models.dart';
import 'package:podx/core/auth/auth_controller.dart';
import 'package:podx/core/auth/auth_models.dart';
import 'package:podx/core/providers/backend_providers.dart';
import 'package:podx/features/memberships/memberships_screens.dart';
import 'package:podx/features/mobility/data/mobility_repository.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/pos/presentation/delivery_jobs_screens.dart';
import 'package:podx/features/pos/presentation/money_screens.dart';
import 'package:podx/features/steps/presentation/bulk_price_steps_screen.dart';
import 'package:podx/features/steps/presentation/glance_steps_screens.dart';
import 'package:podx/features/steps/presentation/report_steps_screens.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The second reading of the full audit (2026-12-28), the shop's pages: what was still open. Made-up data only.
typedef _Ask = ({String method, String path, Map<String, Object?> query, Map<String, Object?> body});

/// [lost] = the server did it but the phone never heard; [code] = refused (409) with this code and these words.
class _Say {
  const _Say(this.data, {this.wait = Duration.zero, this.lost = false, this.code = '', this.words = ''});
  final Object? data;
  final Duration wait;
  final bool lost;
  final String code, words;
}

class _Server implements ApiClient {
  _Server(this.reply);
  Object? Function(_Ask ask) reply;
  final asked = <_Ask>[];

  List<_Ask> of(String method, String end) => [for (final a in asked) if (a.method == method && a.path.endsWith(end)) a];
  List<Object?> ids(String end) => [for (final a in of('POST', end)) a.body['client_txn_id']];

  Future<ApiResult<T>> _go<T>(String method, String path, Object? body, ApiRequestOptions options) async {
    final _Ask ask = (method: method, path: path, query: options.query, body: body is Map ? Map<String, Object?>.from(body) : const {});
    asked.add(ask);
    final out = reply(ask);
    final said = out is _Say ? out : _Say(out ?? <String, Object?>{});
    if (said.wait > Duration.zero) await Future<void>.delayed(said.wait);
    if (said.lost) return ApiError<T>(const ApiFailure(ApiFailureType.network, message: 'no net'));
    if (said.code.isNotEmpty) {
      return ApiError<T>(ApiFailure(ApiFailureType.duplicate,
          message: said.words, statusCode: 409, cause: jsonEncode({'detail': {'code': said.code, 'message': said.words}})));
    }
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
  Future<ApiResult<T>> delete<T>(String path, {ApiRequestOptions options = const ApiRequestOptions()}) => _go('DELETE', path, null, options);
  @override
  Future<ApiResult<Uri>> upload(String path,
          {required List<int> bytes, required String fileName, ApiRequestOptions options = const ApiRequestOptions()}) =>
      throw UnimplementedError();
}

AskodoxPosRepository _repo(_Server server) => AskodoxPosRepository(server, authToken: 't');

class _SignedIn extends AuthController {
  _SignedIn(super.manager) {
    state = AuthSession(
      user: const AuthUser(id: 'phone-919600000001', role: UserRole.seller, displayName: 'Ravi'),
      status: AuthStatus.loggedIn,
      tokenPlaceholder: 't',
      expiresAt: DateTime.now().add(const Duration(days: 1)),
    );
  }
}

Future<void> _open(WidgetTester tester, _Server server, Widget page) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(1080, 4500); // 360 wide; tall, so what a tap needs is in view
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    key: UniqueKey(),
    overrides: [
      askodoxPosRepositoryProvider.overrideWithValue(_repo(server)),
      authSessionProvider.overrideWith((ref) => _SignedIn(ref.watch(sessionManagerProvider))),
    ],
    child: MaterialApp.router(routerConfig: GoRouter(routes: [GoRoute(path: '/', builder: (_, __) => page)])),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Finder _key(String k) => find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value == k);

Future<void> _tap(WidgetTester tester, String k) async {
  await tester.ensureVisible(_key(k));
  await tester.pump();
  await tester.tap(_key(k));
  await tester.pump();
}

void main() {
  test('all prices, a token, an enquiry, a reminder, a complaint, a parcel: tapped again after a lost answer goes with the same id', () async {
    var lose = true;
    final server = _Server((a) => _Say(<String, Object?>{'ok': true}, lost: lose));
    final repo = _repo(server);
    final saves = <String, Future<Object?> Function()>{
      '/prices/bulk': () => repo.bulkPrice('b1', {'mode': 'up_percent', 'value': 10}, apply: true, shown: [{'id': 'p1', 'old_paise': 10000}]),
      '/op/tokens': () => repo.opDeskToken('b1', {'doctor_id': 'd1', 'name': 'Ravi'}),
      '/op/token': () => repo.opMyToken('b1', {'doctor_id': 'd1', 'name': 'Ravi'}),
      '/leads': () => repo.crmAddLead('b1', {'name': 'Lakshmi', 'need': 'cake'}),
      '/followups': () => repo.crmAddFollowup('b1', {'due_at': '2027-01-02T10:00', 'note': 'call'}),
      '/complaints': () => repo.crmAddComplaint('b1', {'subject': 'late'}),
      '/dispatch/request': () => repo.dispatchRequest(kind: 'parcel', pickup: {'label': 'Bazar'}, drop: {'label': 'Station'}, te: false),
    };
    for (final MapEntry(key: end, value: save) in saves.entries) {
      lose = true;
      await expectLater(save(), throwsA(isA<AskodoxPosException>()), reason: end);
      lose = false;
      await save();
      final ids = server.ids(end);
      expect(ids, hasLength(2), reason: end);
      expect(ids.first, isNotNull, reason: end);
      expect(ids[1], ids[0], reason: '$end is saved once');
      await save();
      expect(server.ids(end)[2], isNot(ids[0]), reason: '$end: after an answer it is a new one');
    }
    expect(server.of('POST', '/prices/bulk').last.body['shown'], {'p1': 10000});
    await repo.bulkPrice('b1', {'mode': 'up_percent', 'value': 10});
    expect(server.of('POST', '/prices/bulk').last.body.containsKey('client_txn_id'), isFalse, reason: 'only a look');
    expect(server.of('POST', '/dispatch/request').last.query['te'], 'false');
  });

  test('the rides page: asked again after a lost answer is the same request', () async {
    var lose = true;
    final server = _Server((a) => _Say(<String, Object?>{'id': 'dj_1', 'kind': 'parcel', 'status': 'REQUESTED'}, lost: lose));
    final repo = ApiMobilityRepository(server, authToken: 't');
    Future<MobilityResult<MobilityJob>> ask() => repo.request(kind: 'parcel', pickup: {'label': 'Bazar'}, drop: {'label': 'Station'});
    expect((await ask()).ok, isFalse);
    lose = false;
    expect((await ask()).ok, isTrue);
    final ids = server.ids('/jobs');
    expect(ids, hasLength(2));
    expect(ids[0], isNotNull);
    expect(ids[1], ids[0]);
    await ask();
    expect(server.ids('/jobs')[2], isNot(ids[0]));
  });

  testWidgets('all prices: another price by now changes nothing, the new list is shown and asked again', (tester) async {
    var price = 10000;
    const words = 'Some prices have changed since you saw this list.';
    final server = _Server((a) {
      if (a.path.endsWith('/products')) return {'products': [{'id': 'p1', 'name': 'Tea', 'price_paise': price, 'active': true}]};
      if (!a.path.endsWith('/prices/bulk')) return null;
      final row = {'id': 'p1', 'name': 'Tea', 'group': '', 'old_paise': price, 'new_paise': price + 1000, 'changes': true};
      if (a.body['apply'] != true) return {'items': [row], 'changing': 1, 'not_changed': <String, Object?>{}};
      if ((a.body['shown']! as Map)['p1'] != price) return const _Say(null, code: 'prices_changed', words: words);
      return {'changed': 1, 'items': [row], 'product_ids': ['p1']};
    });
    await _open(tester, server, const AskodoxBulkPriceStepsScreen(businessId: 'b1'));
    await tester.pumpAndSettle();
    await _tap(tester, 'askodoxBulkPriceNext1');
    await tester.pumpAndSettle();
    for (final k in ['1', '0']) {
      await tester.tap(find.widgetWithText(InkWell, k).last);
      await tester.pump();
    }
    await _tap(tester, 'askodoxBulkPriceNext2');
    await tester.pumpAndSettle();
    price = 12000; // changed on another phone meanwhile
    await _tap(tester, 'askodoxBulkPriceApply');
    await tester.pumpAndSettle();
    expect(find.textContaining(words), findsWidgets);
    expect(_key('askodoxBulkPriceDone'), findsNothing);
    expect(find.textContaining('120', findRichText: true), findsWidgets, reason: 'the list with the price as it is now');
    await tester.pump(const Duration(seconds: 8)); // the line at the bottom goes
    await tester.pumpAndSettle();
    await _tap(tester, 'askodoxBulkPriceApply');
    await tester.pumpAndSettle();
    expect(_key('askodoxBulkPriceDone'), findsOneWidget);
    expect((server.of('POST', '/prices/bulk').last.body['shown']! as Map)['p1'], 12000);
  });

  group('bills', () {
    Map<String, Object?> bill(int n) => {
          'id': 'i$n', 'number': 'A/$n', 'local_date': '2026-12-28', 'issued_at': '2026-12-28T10:00:00', 'status': 'issued', 'total_paise': 1000,
          'grand_total_paise': 1000, 'due_paise': 0, 'modes': ['cash'], 'customer_name': '',
        };

    testWidgets('history: the older ones start after the last one shown, the sum is of all of them', (tester) async {
      final all = [for (var n = 5; n > 0; n--) bill(n)];
      final server = _Server((a) {
        if (!a.path.endsWith('/bills')) return null;
        final before = '${a.query['before'] ?? ''}';
        final from = before.isEmpty ? 0 : all.indexWhere((b) => b['id'] == before) + 1;
        final part = all.skip(from).take(3).toList();
        return {
          'bills': part,
          'totals': {'cash': part.length * 1000, 'due': 0},
          'more': from + 3 < all.length,
          'skipped': 0,
          if (before.isNotEmpty) 'before': before,
          'sums': {
            'totals': {'cash': all.length * 1000, 'due': 0},
            'kinds': {'all': {'count': all.length, 'total_paise': all.length * 1000}},
          },
        };
      });
      await _open(tester, server, const AskodoxBillHistoryStepsScreen(businessId: 'b1'));
      await tester.pumpAndSettle();
      expect(find.text('5 bills'), findsOneWidget, reason: 'the sum is of all five, three of them are listed');
      all.insert(0, bill(6)); // made at the counter while the page is open
      await _tap(tester, 'askodoxBillHistoryStepsOlder');
      await tester.pumpAndSettle();
      expect(server.of('GET', '/bills').last.query['before'], 'i3');
      expect(_key('askodoxBillHistoryStepsOlder'), findsNothing);
      expect(find.text('₹60', skipOffstage: false), findsWidgets, reason: 'six bills, none twice');
    });

    testWidgets('the bills page says how many there are, and goes on from the last one', (tester) async {
      final all = [for (var n = 250; n > 0; n--) bill(n)];
      final server = _Server((a) {
        if (!a.path.endsWith('/invoices')) return null;
        final before = '${a.query['before'] ?? ''}';
        final from = before.isEmpty ? 0 : all.indexWhere((b) => b['id'] == before) + 1;
        return {'invoices': all.skip(from).take(200).toList(), 'more': from + 200 < all.length, 'count': 250, if (before.isNotEmpty) 'before': before};
      });
      await _open(tester, server, const AskodoxInvoicesStepsScreen(businessId: 'b1'));
      await tester.pumpAndSettle();
      expect(find.text('The last 200 of 250 bills'), findsOneWidget);
      await tester.scrollUntilVisible(_key('askodoxInvoicesStepsOlder'), 3000, maxScrolls: 200, scrollable: find.descendant(of: find.byType(ListView).last, matching: find.byType(Scrollable)).first);
      await _tap(tester, 'askodoxInvoicesStepsOlder');
      await tester.pumpAndSettle();
      expect(server.of('GET', '/invoices').last.query['before'], 'i51');
      expect(_key('askodoxInvoicesStepsOlder'), findsNothing);
    });

    testWidgets('the money page: the sales and the dues of ALL bills, not of the newest ones the phone has', (tester) async {
      const phone = MethodChannel('com.askodox.app/payment_alerts');
      final messages = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messages.setMockMethodCallHandler(phone, (_) async => null);
      addTearDown(() => messages.setMockMethodCallHandler(phone, null));
      final now = DateTime.now().toIso8601String();
      var sumsLost = true;
      final server = _Server((a) {
        if (a.path.endsWith('/payment-events') || a.path.endsWith('/events')) return {'events': const <Object?>[]};
        if (a.path.endsWith('/businesses')) return {'businesses': [{'id': 'b1', 'name': 'Tea shop'}]};
        if (!a.path.endsWith('/bills')) return null;
        final due = a.query['due'] == 'true';
        if (a.query['sums'] != null && sumsLost) return const _Say(null, lost: true);
        return {
          'bills': [for (var n = 3; n > 0; n--) {...bill(n), 'issued_at': now, if (n == 1) 'due_paise': 400}],
          'more': true,
          'skipped': 0,
          if (a.query['sums'] != null)
            'sums': {
              'kinds': due
                  ? {'due': {'count': 7, 'total_paise': 210000}, 'all': {'count': 7, 'total_paise': 900000}}
                  : {'all': {'count': 1240, 'total_paise': 5000000}, 'cancelled': {'count': 40, 'total_paise': 1}},
            },
        };
      });
      await _open(tester, server, const AskodoxMoneyScreen(owner: 'b1', lockOwner: true));
      await tester.pump(const Duration(seconds: 2)); // a lost answer is asked for once more
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('The last 3 bills'), findsOneWidget, reason: 'the sum of all did not come: the page says what it has');
      expect(find.text('₹4.00'), findsOneWidget, reason: 'of a bill of 10 with 6 paid, 4 are still to come');
      sumsLost = false;
      await _tap(tester, 'askodoxMoneyPeriod-today');
      await tester.pumpAndSettle();
      expect(find.text('₹50,000.00'), findsOneWidget);
      expect(find.text('1200 bills'), findsOneWidget, reason: 'the cancelled ones are no sale');
      final today = server.of('GET', '/bills').last.query;
      expect(today['date_from'], today['date_to'], reason: 'the server adds up this one day');
      await tester.tap(find.byType(RefreshIndicator), warnIfMissed: false);
      await tester.drag(find.byType(RefreshIndicator), const Offset(0, 400));
      await tester.pumpAndSettle();
      expect(find.text('₹2,100.00'), findsOneWidget, reason: 'what seven customers owe, not only the one among the newest');
      expect(find.text('7 bills'), findsOneWidget);
    });
  });

  testWidgets('a delivery that is asked about is looked at alone, today\'s other rows stay', (tester) async {
    Map<String, Object?> job(String id, String status) => {
          'id': id, 'label': '#$id', 'order_no': 1, 'from': 'Shop', 'to': 'Market', 'item': '', 'fee_paise': 0, 'collect_paise': 0,
          'status': status, 'assignee_label': status == 'given' ? 'Suresh' : '', 'asks': <Object?>[],
        };
    final server = _Server((a) {
      if (a.path.endsWith('/people')) return {'people': [{'id': 'u1', 'label': 'Suresh', 'role': 'delivery', 'colour': 'free'}]};
      if (a.method == 'POST') return job('new', 'asking');
      if (a.query['id'] == 'new') return {'jobs': [job('new', 'given')]};
      return {'jobs': [job('old', 'done')]};
    });
    await _open(tester, server, const AskodoxDeliveryJobsScreen(businessId: 'b1'));
    await tester.enterText(_key('askodoxDeliveryTo'), 'Market');
    await _tap(tester, 'askodoxDeliveryNext');
    await tester.pump(const Duration(milliseconds: 50));
    await _tap(tester, 'askodoxDeliverySend');
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 50));
    expect(server.of('GET', '/delivery-jobs').map((a) => a.query['id']), [null, 'new'], reason: 'one row is asked, not sixty');
    expect(_key('askodoxDeliveryGiven'), findsOneWidget);
    await _tap(tester, 'askodoxDeliveryNew');
    await tester.pump(const Duration(milliseconds: 50));
    expect(_key('askodoxDeliveryToday-old'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  group('members who came', () {
    late Map<String, bool> came;
    late _Server server;
    var refuse = '', wait = const Duration(seconds: 1), listLost = false;

    setUp(() {
      came = {'m1': false, 'm2': false, 'm3': true};
      refuse = '';
      listLost = false;
      server = _Server((a) {
        final m = RegExp(r'memberships/(m\d)/').firstMatch(a.path)?.group(1);
        if (m != null) {
          if (m == refuse) return _Say(null, wait: wait, code: 'gone', words: 'Not possible today.');
          came[m] = a.body['came'] != false;
          return _Say(<String, Object?>{'ok': true}, wait: wait);
        }
        if (listLost && server.asked.length > 1) return const _Say(null, lost: true);
        return {
          'code': '1234',
          'came': [for (final e in came.entries) if (e.value) {'member_id': e.key, 'name': 'Member ${e.key}'}],
          'came_count': came.values.where((v) => v).length,
          'waiting': [for (final e in came.entries) if (!e.value) {'id': e.key, 'name': 'Member ${e.key}'}],
          'absent': [if (!came['m1']!) {'id': 'm1', 'name': 'Member m1', 'days': 9}],
        };
      });
    });

    testWidgets('a tap is seen at once, also two after each other; the list comes once behind', (tester) async {
      await _open(tester, server, const AskodoxMembersAttendanceScreen(businessId: 'b1'));
      await tester.pumpAndSettle();
      expect(_key('askodoxCame-m1'), findsNothing);
      await _tap(tester, 'askodoxWaiting-m1');
      expect(_key('askodoxCame-m1'), findsOneWidget, reason: 'before the server has answered');
      expect(_key('askodoxWaiting-m1'), findsNothing);
      expect(_key('askodoxAbsent-m1'), findsNothing);
      await _tap(tester, 'askodoxWaiting-m2');
      expect(find.text('3'), findsOneWidget, reason: 'the number above goes with it');
      await tester.pump(const Duration(milliseconds: 1100));
      expect(_key('askodoxCame-m1'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(came, {'m1': true, 'm2': true, 'm3': true});
      expect(server.of('GET', '/attendance'), hasLength(2), reason: 'the page once at the start and once behind both taps');
      expect(_key('askodoxCame-m2'), findsOneWidget);
    });

    testWidgets('refused: back with a word', (tester) async {
      refuse = 'm2';
      await _open(tester, server, const AskodoxMembersAttendanceScreen(businessId: 'b1'));
      await tester.pumpAndSettle();
      await _tap(tester, 'askodoxWaiting-m2');
      expect(_key('askodoxCame-m2'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(_key('askodoxCame-m2'), findsNothing);
      expect(_key('askodoxWaiting-m2'), findsOneWidget);
      expect(find.textContaining('Not possible today'), findsOneWidget);
    });

    testWidgets('saved, but the list did not come again: the mark stays, no error page', (tester) async {
      listLost = true;
      await _open(tester, server, const AskodoxMembersAttendanceScreen(businessId: 'b1'));
      await tester.pumpAndSettle();
      await _tap(tester, 'askodoxWaiting-m1');
      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pump(const Duration(seconds: 2)); // a lost answer is asked for once more
      await tester.pumpAndSettle();
      expect(_key('askodoxCame-m1'), findsOneWidget);
      expect(_key('askodoxAttendance'), findsOneWidget);
    });
  });
}
