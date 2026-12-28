import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/config/theme/app_theme.dart';
import 'package:podx/config/theme/askodox_look.dart';
import 'package:podx/core/api/api_client.dart';
import 'package:podx/features/pos/data/pos_repository.dart';
import 'package:podx/features/today_board/today_board_logic.dart';
import 'package:podx/features/today_board/today_board_screen.dart';
import 'package:podx/features/today_board/today_board_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner 2026-12-19 ("అన్నీ ఇప్పుడే పెట్టు"): the today board. Made-up shop data only.
class _NoApi implements ApiClient {
  const _NoApi();
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _Repo extends AskodoxPosRepository {
  _Repo({this.role = 'owner'}) : super(const _NoApi(), authToken: 't');
  final String role;
  final calls = <String>[];
  Future<void>? hold;

  @override
  Future<AskodoxJson> hub(String biz) async {
    calls.add('hub');
    await hold;
    return {
      'role': role,
      'sales': {'paise': 425000, 'bills': 23},
      'split': {'cash_paise': 180000, 'online_paise': 245000},
      'menu': {'low_stock': 3},
    };
  }

  @override
  Future<AskodoxJson> hubMonth(String biz) async {
    calls.add('month');
    return {'month': '2026-12', 'paise': 6200000, 'last_month_paise': 9000000, 'days': []};
  }

  @override
  Future<AskodoxJson> attendanceToday(String biz) async => {
        'settings': {'start_time': '09:00', 'end_time': '21:00'},
        'people': [
          {'ref': '0001', 'name': 'Sujatha', 'today': {'status': 'P', 'late_min': 0}},
        ],
      };

  @override
  Future<AskodoxJson> attendanceMonth(String biz, {String ref = '', String month = ''}) async => {
        'days': [
          {'date': '2026-12-17', 'att': {'status': 'P', 'late_min': 0}},
          {'date': '2026-12-18', 'att': {'status': 'P', 'late_min': 12}},
          {'date': '2026-12-16', 'att': {'status': 'A'}},
        ],
      };
}

Future<_Repo> _pump(WidgetTester tester, {String role = 'owner', bool dark = false}) async {
  SharedPreferences.setMockInitialValues({});
  AskodoxLook.setDark(dark);
  addTearDown(() => AskodoxLook.setDark(false));
  tester.view.physicalSize = const Size(1080, 4200);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  final repo = _Repo(role: role);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      askodoxPosRepositoryProvider.overrideWithValue(repo),
      askodoxTodayBoardClockProvider.overrideWithValue(() => DateTime(2026, 12, 19, 12, 13)),
    ],
    child: MaterialApp(
      theme: AppTheme.light,
      locale: const Locale('te'),
      supportedLocales: const [Locale('te'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: const AskodoxTodayBoardScreen(businessId: 'b1'),
    ),
  ));
  await tester.pumpAndSettle();
  return repo;
}

void main() {
  test('shop hours, words, rupees and the offered target follow the rules', () {
    final h = AskodoxShopHours.from('09:00', '21:00');
    expect(h.phase(DateTime(2026, 12, 19, 7)), AskodoxShopPhase.beforeOpen);
    expect(h.phase(DateTime(2026, 12, 19, 10)), AskodoxShopPhase.morning);
    expect(h.phase(DateTime(2026, 12, 19, 13)), AskodoxShopPhase.afternoon);
    expect(h.phase(DateTime(2026, 12, 19, 18)), AskodoxShopPhase.evening);
    expect(h.phase(DateTime(2026, 12, 19, 23)), AskodoxShopPhase.closed);
    expect(h.done(DateTime(2026, 12, 19, 15)), .5);
    // A shop open past midnight.
    final late = AskodoxShopHours.from('18:00', '02:00');
    expect(late.sinceOpen(DateTime(2026, 12, 19, 1)), 7 * 60);
    expect(askodoxBoardSkyWords(h, DateTime(2026, 12, 19, 12, 13), te: true).$2, 'మూసేందుకు 8 గం 47 ని');
    expect(askodoxBoardRupees(1234567800), '₹1,23,45,678');
    expect(askodoxBoardRupees(425000), '₹4,250');
    expect(askodoxBoardTargetSuggestion(9000000), 9900000);
    expect(askodoxBoardTargetSuggestion(0), 0);
    expect(askodoxBoardDailySave(1200000, 840000, DateTime(2026, 12, 19)), 28000); // ₹3,600 over 13 days -> ₹280
    expect(askodoxBoardBloom({'status': 'P', 'late_min': 0}), AskodoxBloom.flower);
    expect(askodoxBoardBloom({'status': 'P', 'late_min': 5}), AskodoxBloom.bud);
    expect(askodoxBoardBloom({'status': 'A'}), AskodoxBloom.grass);
    expect(askodoxBoardBloom(null), AskodoxBloom.none);
    expect(askodoxBoardWeek(DateTime(2027, 1, 2)).first, '2026-12-27');
    expect(askodoxBoardWeekMonths(DateTime(2027, 1, 2)), ['2026-12', '2027-01']);
  });

  testWidgets('the owner sees all five cards filled from the shop; yes sets the target and the jar fills', (tester) async {
    await _pump(tester);
    for (final k in ['askodoxBoardSky', 'askodoxBoardNumbers', 'askodoxBoardTarget', 'askodoxBoardJar', 'askodoxBoardGarden']) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: k);
    }
    expect(find.text('₹4,250'), findsOneWidget);
    expect(find.text('₹1,800'), findsOneWidget);
    expect(find.text('₹2,450'), findsOneWidget);
    expect(find.text('మూసేందుకు 8 గం 47 ని'), findsOneWidget);
    // Target: last month ₹90,000 -> ₹99,000 offered; yes draws the mountain.
    expect(find.byKey(const Key('askodoxBoardTargetOffer')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBoardTarget-yes')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxBoardMountain')), findsOneWidget);
    expect(find.text('₹62,000 / ₹99,000  ·  62%'), findsOneWidget);
    // Jar: rent ₹12,000 -> today's amount asked, yes adds it.
    await tester.tap(find.byKey(const Key('askodoxBoardJarGoal-rent')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxBoardRupeesBox')), '12000');
    await tester.tap(find.byKey(const Key('askodoxBoardRupeesSave')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxBoardJarAsk')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxBoardJar-yes')));
    await tester.pumpAndSettle();
    expect(find.text('₹930 / ₹12,000'), findsOneWidget); // ₹12,000 over 13 days = ₹923.08 -> ₹930
    expect(find.byKey(const Key('askodoxBoardJarAsk')), findsNothing, reason: 'asked once a day');
    // Garden: one row for Sujatha.
    expect(find.byKey(const Key('askodoxBoardGardenRow-0001')), findsOneWidget);
    expect(find.text('ఈ వారం 2 రోజులు టైమ్‌కి'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // Owner 2026-12-20: the three answers are అవును / సరిచెయ్యి / కాదు (no ఆపు); సరిచెయ్యి = another amount.
  testWidgets('the jar\'s సరిచెయ్యి saves the amount really put aside; no ఆపు button', (tester) async {
    await _pump(tester);
    expect(find.byKey(const Key('askodoxBoardTarget-edit')), findsOneWidget);
    expect(find.byKey(const Key('askodoxBoardTarget-stop')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxBoardJarGoal-rent')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxBoardRupeesBox')), '12000');
    await tester.tap(find.byKey(const Key('askodoxBoardRupeesSave')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('askodoxBoardJar-edit')));
    await tester.tap(find.byKey(const Key('askodoxBoardJar-edit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxBoardRupeesBox')), '500');
    await tester.tap(find.byKey(const Key('askodoxBoardRupeesSave')));
    await tester.pumpAndSettle();
    expect(find.text('₹500 / ₹12,000'), findsOneWidget);
    expect(find.byKey(const Key('askodoxBoardJarAsk')), findsNothing, reason: 'answered for today');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a cashier never reads the month\'s money and has no target card', (tester) async {
    final repo = await _pump(tester, role: 'cashier');
    expect(repo.calls, isNot(contains('month')));
    expect(find.byKey(const Key('askodoxBoardTarget')), findsNothing);
    expect(find.byKey(const Key('askodoxBoardNumbers')), findsOneWidget);
  });

  testWidgets('the board draws in the dark look too', (tester) async {
    await _pump(tester, dark: true);
    expect(find.byKey(const Key('askodoxBoardSky')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the board seen before stands there with its line while the new one comes', (tester) async {
    final repo = _Repo();
    Widget page(Key key, {int day = 19}) => ProviderScope(
        key: key,
        overrides: [
          askodoxPosRepositoryProvider.overrideWithValue(repo),
          askodoxTodayBoardClockProvider.overrideWithValue(() => DateTime(2026, 12, day, 12, 13)),
        ],
        child: const MaterialApp(home: AskodoxTodayBoardScreen(businessId: 'b1')));
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(page(const ValueKey(1)));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const Key('askodoxTodayBoard')), findsOneWidget);
    expect(find.byKey(const Key('askodoxSeenBefore')), findsNothing);

    final net = Completer<void>();
    repo.hold = net.future;
    await tester.pumpWidget(page(const ValueKey(2)));
    await tester.pump();
    expect(find.byKey(const Key('askodoxTodayBoard')), findsOneWidget);
    expect(find.byKey(const Key('askodoxSeenBefore')), findsOneWidget);

    await tester.pumpWidget(page(const ValueKey(3), day: 20));
    await tester.pump();
    expect(find.byKey(const Key('askodoxTodayBoard')), findsNothing, reason: "yesterday's numbers are not today's");

    net.complete();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byKey(const Key('askodoxTodayBoard')), findsOneWidget);
    expect(find.byKey(const Key('askodoxSeenBefore')), findsNothing);
  });
}
