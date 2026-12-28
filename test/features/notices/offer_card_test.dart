import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/money_home/money_home_store.dart';
import 'package:podx/features/notices/notice_repository.dart';
import 'package:podx/features/notices/notice_screens.dart';
import 'package:podx/features/notices/offer_home_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _ready = {
  'title': 'Chicken: 10% off',
  'body': 'Ravi Stores: ₹200 → ₹180 / kg',
  'ref': 'p1',
  'auto': true,
  'audience': 'both',
  'radius_km': 3,
  'people': 240,
  'cost_paise': 2400,
  'rate_paise': 10,
  'per_day': 3,
  'sent_today': 0,
  'quiet_now': false,
  'charging': false,
};

class _Repo implements AskodoxNoticeRepository {
  _Repo({this.draftData = _ready, this.opened = const {}});
  final Map<String, Object?> draftData;
  final Map<String, Object?> opened;
  final sent = <Map<String, Object?>>[];
  final answers = <String>[];

  @override
  Future<AskodoxNoticeAnswer> draft(String shopId, {String say = '', String again = '', String lang = 'te'}) async =>
      AskodoxNoticeAnswer(data: draftData);

  @override
  Future<AskodoxNoticeAnswer> send(
      {required String title,
      required String body,
      required String audience,
      required String clientTxnId,
      String shopId = '',
      double km = 3,
      double? lat,
      double? lon,
      List<int>? image,
      String imageMime = '',
      String ref = '',
      bool auto = false,
      String lang = ''}) async {
    sent.add({'title': title, 'audience': audience, 'km': km, 'ref': ref, 'auto': auto, 'shop': shopId});
    return const AskodoxNoticeAnswer(data: {'people': 240, 'cost_paise': 0});
  }

  @override
  Future<void> answerHome(String shopId, String card, String ref, String answer) async => answers.add('$card:$answer');
  @override
  Future<List<Map<String, Object?>>> mine() async => const [];
  @override
  Future<AskodoxNoticeAnswer> open(String id) async => AskodoxNoticeAnswer(data: opened);
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('$invocation');
}

Future<void> _pump(WidgetTester tester, _Repo repo, Widget home, {Map<String, Object?> card = const {}, double width = 390, double scale = 1}) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final router = GoRouter(routes: [
    GoRoute(path: '/', builder: (_, __) => Scaffold(body: SingleChildScrollView(child: home))),
    GoRoute(path: '/page', builder: (_, __) => home),
    GoRoute(path: '/notices/new', builder: (_, s) => Text('offer page ${s.uri.query}')),
    GoRoute(path: '/order-desk', builder: (_, s) => Text('order ${s.uri.queryParameters['code']}')),
  ], initialLocation: home is AskodoxOfferHomeCard ? '/' : '/page');
  addTearDown(router.dispose);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      askodoxNoticeRepositoryProvider.overrideWithValue(repo),
      askodoxOfferHomeProvider.overrideWith((ref) async => card),
      askodoxMyShopsProvider.overrideWith((ref) async => [
            {'id': 'b1', 'name': 'Ravi Stores', 'role': 'owner'},
          ]),
    ],
    child: MaterialApp.router(
      routerConfig: router,
      builder: (context, child) =>
          MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    askodoxOfferCardOn = true;
  });
  tearDown(() => askodoxOfferCardOn = false);

  const offer = {'card': 'offer', 'ref': 'p1', 'shop': 'b1', 'title': 'Chicken: 10% off', 'people': 240, 'cost_paise': 2400, 'charging': true};

  testWidgets('offer card: people and price before the yes; yes opens the ready offer', (tester) async {
    final repo = _Repo();
    await _pump(tester, repo, const AskodoxOfferHomeCard(), card: offer, width: 320, scale: 1.3);
    expect(find.textContaining('240'), findsOneWidget);
    expect(find.textContaining('₹24.00'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('askodoxOfferCardYes')));
    await tester.pumpAndSettle();
    expect(find.text('offer page shop=b1'), findsOneWidget);
    expect(repo.answers, ['offer:yes']);
  });

  testWidgets('no = gone at once', (tester) async {
    final repo = _Repo();
    await _pump(tester, repo, const AskodoxOfferHomeCard(), card: offer);
    await tester.tap(find.byKey(const Key('askodoxOfferCardNo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxOfferCard-offer')), findsNothing);
    expect(repo.answers, ['offer:no']);
  });

  testWidgets('result card shows three numbers and asks again only from tomorrow', (tester) async {
    const result = {'card': 'result', 'ref': 'n1', 'shop': 'b1', 'title': 'x', 'reached': 231, 'opened': 64, 'orders': 9};
    await _pump(tester, _Repo(), const AskodoxOfferHomeCard(), card: {...result, 'can_again': false});
    for (final n in ['231', '64', '9']) {
      expect(find.text(n), findsOneWidget);
    }
    expect(find.byKey(const Key('askodoxOfferAgainYes')), findsNothing);
  });

  testWidgets('the ready offer: one tap sends it as ASKODOX made it', (tester) async {
    final repo = _Repo();
    await _pump(tester, repo, const AskodoxNoticeCreateScreen(shopId: 'b1'), width: 320, scale: 1.3);
    expect(find.byKey(const Key('askodoxOfferPreview')), findsOneWidget);
    expect(find.text('Chicken: 10% off'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byKey(const Key('askodoxOfferSend')));
    await tester.tap(find.byKey(const Key('askodoxOfferSend')));
    await tester.pumpAndSettle();
    expect(repo.sent.single, {'title': 'Chicken: 10% off', 'audience': 'both', 'km': 3.0, 'ref': 'p1', 'auto': true, 'shop': 'b1'});
    expect(find.byKey(const Key('askodoxOfferSent')), findsOneWidget);
  });

  testWidgets('change opens the boxes already filled; at night it says why it waits', (tester) async {
    await _pump(tester, _Repo(draftData: {..._ready, 'quiet_now': true}), const AskodoxNoticeCreateScreen(shopId: 'b1'));
    expect(find.byKey(const Key('askodoxOfferStop')), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('askodoxOfferSend'))).onPressed, isNull);
    await tester.ensureVisible(find.byKey(const Key('askodoxOfferEdit')));
    await tester.tap(find.byKey(const Key('askodoxOfferEdit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxNoticeHeading')), findsOneWidget);
    expect(find.text('Chicken: 10% off'), findsOneWidget);
  });

  testWidgets('the receiver orders right there; the sender sees the numbers', (tester) async {
    const got = {'title': 'Chicken', 'body': 'b', 'from_shop': 'Ravi', 'business_id': 'b1', 'mine': false,
        'order_code': 'ASKODOX-ORDER:b1', 'phone': '9000000001', 'lat': 16.3, 'lon': 80.8};
    await _pump(tester, _Repo(opened: got), const AskodoxNoticeViewScreen(id: 'n1'), width: 320, scale: 1.3);
    expect(find.byKey(const Key('askodoxNoticeCall')), findsOneWidget);
    expect(find.byKey(const Key('askodoxNoticeWay')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('askodoxNoticeOrder')));
    await tester.pumpAndSettle();
    expect(find.text('order ASKODOX-ORDER:b1'), findsOneWidget);
  });
}
