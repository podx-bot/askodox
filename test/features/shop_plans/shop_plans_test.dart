import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/shop_plans/shop_plan_data.dart';
import 'package:podx/features/shop_plans/shop_plan_limit.dart';
import 'package:podx/features/shop_plans/shop_plans_screen.dart';

/// Owner 2026-12-16: Silver / Gold / Platinum / Diamond. Made-up shop data only.
class _Repo extends AskodoxPosRepository {
  _Repo(this.view) : super(const _NoApi(), authToken: 't');
  AskodoxJson view;
  final calls = <String>[];

  @override
  Future<AskodoxJson> shopPlan(String id) async => view;

  @override
  Future<AskodoxJson> shopPlanUsed(String id, String kind, String ref) async {
    calls.add('used $kind $ref');
    return {};
  }

  @override
  Future<AskodoxJson> shopPlanGoOn(String id, bool on) async {
    calls.add('go_on $on');
    view = {...view, 'go_on': on};
    return {};
  }
}

class _NoApi implements ApiClient {
  const _NoApi();
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

AskodoxJson _view({bool on = true, bool show = true, bool voice = true}) => {
      'on': on,
      'show': show,
      'owner': true,
      'go_on': false,
      'can': {'voice': voice, 'photo': true},
      'taste': [
        {'kind': 'voice', 'label': 'By voice', 'label_te': 'గొంతుతో', 'limit': 20, 'left': 7},
      ],
      'terms': <Object?>[],
      'plans': [
        for (final (code, name, price, credits, soon) in const [
          ('shop_silver', 'Silver', 29900, 10000, false),
          ('shop_gold', 'Gold', 59900, 30000, false),
          ('shop_platinum', 'Platinum', 99900, 60000, true),
          ('shop_diamond', 'Diamond', 199900, 150000, true),
        ])
          {
            'code': code,
            'name': name,
            'shops': 1,
            'soon': soon,
            'limits': {'voice': 1000, 'photo': 300},
            'credits_paise': credits,
            'full_price_paise': price,
            'price_paise': code == 'shop_gold' ? 50000 : price,
            'can_buy': !soon,
            'why_not': soon ? 'PLAN_SOON' : null,
          },
      ],
      'trials': [
        {'code': 'trial_gold', 'plan': 'shop_gold', 'taken': false, 'can_buy': true, 'full_price_paise': 9900},
      ],
    };

Future<_Repo> _pump(WidgetTester tester, Widget page, AskodoxJson view, {double width = 360}) async {
  tester.view.physicalSize = Size(width, 4200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repo = _Repo(view);
  await tester.pumpWidget(ProviderScope(
      overrides: [askodoxPosRepositoryProvider.overrideWithValue(repo)], child: MaterialApp(home: page)));
  await tester.pumpAndSettle();
  return repo;
}

void main() {
  setUp(() => askodoxShopPlansOn = true);
  tearDown(() => askodoxShopPlansOn = false);

  testWidgets('the page: our advice first, big credits, soon plans cannot be taken, 320 px fits', (tester) async {
    await _pump(tester, const AskodoxShopPlansScreen(businessId: 'b1'), _view(), width: 320);
    expect(tester.takeException(), isNull);
    final gold = tester.getTopLeft(find.byKey(const ValueKey('askodoxPlan-shop_gold'))).dy;
    expect(gold, lessThan(tester.getTopLeft(find.byKey(const ValueKey('askodoxPlan-shop_silver'))).dy));
    expect(find.text('3,000'), findsOneWidget);
    expect(find.textContaining('₹599'), findsWidgets);
    expect(find.textContaining('₹500'), findsOneWidget, reason: 'the trial money came off');
    FilledButton button(String code) => tester.widget(find.byKey(ValueKey('askodoxPlanBuy-$code')));
    expect(button('shop_gold').onPressed, isNotNull);
    expect(button('shop_platinum').onPressed, isNull);
    expect(find.byKey(const ValueKey('askodoxTrialBuy-shop_gold')), findsOneWidget);
    expect(find.textContaining('7 of 20 left'), findsOneWidget);
  });

  testWidgets('online plans: orders used, GST apart from the price, the camera needs its plan', (tester) async {
    final view = _view();
    view['online'] = {
      'on': true, 'ok': false, 'why': 'owed', 'this_month': 101, 'te': 'x', 'en': 'Online orders wait.', //
      'term': {'name': 'Online 100', 'orders': 100, 'used': 101, 'ends_at': '2027-01-20T00:00:00+00:00'},
    };
    view['plans'] = [
      ...view['plans']! as List,
      {'code': 'online_300', 'family': 'online', 'name': 'Online 300', 'orders': 300, 'over_paise': 3000, 'limits': {'camera': -1}, 'a_day': {'camera': 600},
        'credits_paise': 70000, 'full_price_paise': 799900, 'price_paise': 799900, 'gst_paise': 143982, 'total_paise': 943882, 'can_buy': true},
      {'code': 'camera_addon', 'family': 'camera', 'name': 'Camera add-on', 'limits': {'camera': -1}, 'credits_paise': 0, 'full_price_paise': 49900, 'can_buy': false, 'why_not': 'ADDON_NEEDS_PLAN'},
    ];
    await _pump(tester, const AskodoxShopPlansScreen(businessId: 'b1'), view, width: 320);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('101 of 100 used'), findsOneWidget);
    expect(find.text('Online orders wait.'), findsOneWidget);
    expect(find.text('Plan ₹7,999 + GST ₹1,439.82 = ₹9,438.82 in all'), findsOneWidget);
    expect(find.textContaining('10 hours a day'), findsOneWidget);
    expect(find.text('Get the Online 100 plan first'), findsOneWidget);
  });

  testWidgets('before the switch an ordinary shop only reads that everything is free', (tester) async {
    await _pump(tester, const AskodoxShopPlansScreen(businessId: 'b1'), _view(on: false, show: false));
    expect(find.byKey(const Key('askodoxPlansSoon')), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxPlan-shop_gold')), findsNothing);
  });

  testWidgets('a feature no plan on sale holds: credits or typing, never a way to plans without it', (tester) async {
    late BuildContext at;
    late WidgetRef ref;
    final view = _view(voice: false);
    view['plans'] = [
      {'code': 'online_100', 'family': 'online', 'name': 'Online 100', 'limits': <String, Object?>{}},
    ];
    await _pump(
        tester,
        Consumer(builder: (context, r, _) {
          at = context;
          ref = r;
          return const Scaffold();
        }),
        view);
    await ref.read(askodoxShopPlanDeskProvider).read('b1');
    askodoxPlanAllows(at, ref, 'b1', 'voice');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxPlanLimitPlans')), findsNothing);
    expect(find.byKey(const Key('askodoxPlanLimitGoOn')), findsOneWidget);
    expect(find.byKey(const Key('askodoxPlanLimitType')), findsOneWidget);
  });

  testWidgets('at the limit: the plans, credits on his word, or typing for free', (tester) async {
    late BuildContext at;
    late WidgetRef ref;
    final repo = await _pump(
        tester,
        Consumer(builder: (context, r, _) {
          at = context;
          ref = r;
          return const Scaffold();
        }),
        _view(voice: false));
    expect(await askodoxPlanAllows(at, ref, 'b1', 'voice'), isTrue, reason: 'not read yet: never a "no"');
    await ref.read(askodoxShopPlanDeskProvider).read('b1');
    askodoxPlanAllows(at, ref, 'b1', 'voice');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxPlanLimitPlans')), findsOneWidget);
    expect(find.byKey(const Key('askodoxPlanLimitType')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxPlanLimitGoOn')));
    await tester.pumpAndSettle();
    expect(repo.calls, ['go_on true']);
    expect(await askodoxPlanAllows(at, ref, 'b1', 'voice'), isTrue);
  });

  test('a voice bill is counted by its own id, and not at all while the plans are off', () async {
    final repo = _Repo(_view());
    final desk = AskodoxShopPlanDesk(() => repo);
    await desk.read('b1');
    await desk.usedVoice('b1', 'pos-abc-123');
    expect(repo.calls, ['used voice pos-abc-123']);
    repo.view = _view(on: false);
    await desk.read('b1', now: true);
    await desk.usedVoice('b1', 'pos-abc-124');
    expect(repo.calls.length, 1);
  });
}
