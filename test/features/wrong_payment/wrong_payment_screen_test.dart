import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/guide/in_app_guide.dart';
import 'package:podx/features/pos/data/pos_payment_alerts.dart';
import 'package:podx/features/wrong_payment/wrong_payment_logic.dart';
import 'package:podx/features/wrong_payment/wrong_payment_screen.dart';
import 'package:podx/features/wrong_payment/wrong_payment_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Bridge extends AskodoxPaymentAlertsBridge {
  _Bridge(this.rows);
  final List<Map<String, Object?>> rows;
  @override
  Future<List<Map<String, Object?>>> localEvents() async => rows;
}

final _now = DateTime(2026, 11, 16, 9);
Map<String, Object?> _row(String id, {String direction = 'out'}) => {
      'local_id': id,
      'direction': direction,
      'amount_paise': 50000,
      'at_ms': DateTime(2026, 11, 15, 14, 3).millisecondsSinceEpoch,
      'party': 'RAMESH',
      'raw_text': 'Sent Rs.500.00 To RAMESH On 15/11/26 Ref 532012345678',
      'bank_sms_from': 'VM-HDFCBK-S',
      'source_app': 'com.google.android.apps.messaging',
    };

Future<List<MethodCall>> _pump(WidgetTester tester, {List<Map<String, Object?>> rows = const [], String at = '/me/wrong-payment', DateTime? now, String lang = 'te'}) async {
  tester.view.physicalSize = const Size(360, 780);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final calls = <MethodCall>[];
  for (final name in ['com.askodox.app/device', 'plugins.flutter.io/url_launcher']) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(name), (c) async {
      calls.add(c);
      return true;
    });
  }
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
    calls.add(c);
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  final router = GoRouter(initialLocation: at, routes: [
    GoRoute(path: '/', builder: (c, s) => Scaffold(body: Column(children: [AskodoxWrongPayHomeLine(te: lang == 'te')]))),
    GoRoute(
        path: '/me/wrong-payment',
        builder: (c, s) => AskodoxWrongPaymentScreen(rowId: s.uri.queryParameters['id'] ?? '', caseId: s.uri.queryParameters['case'] ?? '')),
  ]);
  await tester.pumpWidget(ProviderScope(
    key: UniqueKey(),
    overrides: [
      askodoxPaymentAlertsBridgeProvider.overrideWithValue(_Bridge(rows)),
      askodoxWrongPayClockProvider.overrideWithValue(() => now ?? _now),
      askodoxGuideSpeakerProvider.overrideWithValue((text, l) async => calls.add(MethodCall('say', text))),
    ],
    child: MaterialApp.router(
      routerConfig: router,
      locale: Locale(lang),
      supportedLocales: const [Locale('te'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
    ),
  ));
  await tester.pumpAndSettle();
  return calls;
}

Future<Finder> _see(WidgetTester tester, String key) async {
  final f = find.byKey(Key(key));
  await tester.scrollUntilVisible(f, 150, scrollable: find.byType(Scrollable).first);
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  return f;
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.tap(await _see(tester, key));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('a slip from its row: the app first, the letter, nothing kept until they say so, then one neutral line at Home', (tester) async {
    final calls = await _pump(tester, rows: [_row('a')], at: '/me/wrong-payment?id=a');
    await _tap(tester, 'askodoxWrongPayWhat-slip');
    expect(find.textContaining('1930'), findsNothing);
    expect(find.byKey(const Key('askodoxWrongPayTruth')), findsOneWidget);
    await _tap(tester, 'askodoxWrongPayDo-openUpi');
    expect(calls.map((c) => c.method), contains('openUpiApps'));
    expect(calls.map((c) => c.method), isNot(contains('openPackage')), reason: 'the SMS app is never opened as the UPI app');
    await _tap(tester, 'askodoxWrongPayHear');
    final said = calls.lastWhere((c) => c.method == 'say').arguments as String;
    expect(said, isNot(anyOf(contains('RAMESH'), contains('500'), contains('5320'))), reason: 'no detail goes out for the voice');
    await _tap(tester, 'askodoxWrongPayToLetter');
    await _tap(tester, 'askodoxWrongPayCopy');
    final copied = (calls.lastWhere((c) => c.method == 'Clipboard.setData').arguments as Map)['text'] as String;
    expect(copied, allOf(contains('532012345678'), contains('RAMESH'), contains('HDFC Bank'), contains('15 Nov 2026')));
    await _tap(tester, 'askodoxWrongPayToNext');
    expect((await SharedPreferences.getInstance()).getString(askodoxWrongPayPrefsKey), isNull);
    await _tap(tester, 'askodoxWrongPayRemind');
    expect((await SharedPreferences.getInstance()).getString(askodoxWrongPayPrefsKey), contains('RAMESH'));

    await _pump(tester, at: '/', now: DateTime(2026, 11, 18, 23));
    expect(find.byKey(const Key('askodoxWrongPayHome')), findsNothing);
    await _pump(tester, at: '/', now: DateTime(2026, 11, 19, 8)); // the payment row itself is gone by now
    expect(find.byKey(const Key('askodoxWrongPayHome')), findsOneWidget);
    expect(find.textContaining(RegExp('500|RAMESH|₹')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxWrongPayHomeOpen')));
    await tester.pumpAndSettle();
    await _tap(tester, 'askodoxWrongPay-refused');
    expect(tester.getTopLeft(find.byKey(const Key('askodoxWrongPayStep-rbi'))).dy, lessThan(tester.getTopLeft(find.byKey(const Key('askodoxWrongPayStep-bank'))).dy));
    await tester.tap(find.byKey(const Key('askodoxStepBack')));
    await tester.pumpAndSettle();
    await _tap(tester, 'askodoxWrongPay-back');
    expect((await SharedPreferences.getInstance()).getString(askodoxWrongPayPrefsKey), isNull);
  });

  testWidgets('cheated: 1930 is the first and only big thing, before any form', (tester) async {
    await _pump(tester, rows: [_row('a'), _row('b', direction: 'in')]);
    expect(find.byKey(const Key('askodoxWrongPayRow-b')), findsNothing);
    await _tap(tester, 'askodoxWrongPayRow-a');
    await _tap(tester, 'askodoxWrongPayWhat-cheat');
    expect(find.byKey(const Key('askodoxWrongPayDo-call1930')), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final lang in ['te', 'en']) {
    testWidgets('a phone with no payment rows ($lang): written by hand, every answer walks to the end', (tester) async {
      for (final w in AskodoxWrongPay.values) {
        await _pump(tester, lang: lang);
        await _tap(tester, 'askodoxWrongPayTyped');
        expect(find.byKey(const Key('askodoxWrongPayBox-amount')), findsOneWidget, reason: 'no amount = stays');
        await tester.enterText(find.byKey(const Key('askodoxWrongPayBox-amount')), '1250');
        await _tap(tester, 'askodoxWrongPayTyped');
        await _tap(tester, 'askodoxWrongPayWhat-${w.name}');
        await _tap(tester, 'askodoxWrongPayToLetter');
        await _see(tester, 'askodoxWrongPayNoRef');
        await _tap(tester, 'askodoxWrongPayEdit');
        await tester.enterText(find.byKey(const Key('askodoxWrongPayBox-ref')), '532012345678');
        await _tap(tester, 'askodoxWrongPayTyped');
        expect(find.byKey(const Key('askodoxWrongPayNoRef')), findsNothing);
        await _tap(tester, 'askodoxWrongPayToNext');
        expect(find.byKey(const Key('askodoxWrongPayStep-bank')), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });
  }

  test('the button stands only on money they sent, and only where the page is open', () {
    expect(askodoxWrongPayOffered(_row('a')), isTrue);
    expect(askodoxWrongPayOffered(_row('a', direction: 'in')), isFalse);
    expect(askodoxWrongPayOffered({..._row('a'), 'excluded': true}), isFalse);
    askodoxEarlyAccessOn = true;
    addTearDown(() => askodoxEarlyAccessOn = false);
    expect(askodoxWrongPayOffered(_row('a')), isFalse);
    expect(askodoxGuideIsPrivate('/me/wrong-payment?id=1'), isTrue, reason: 'no ask bar: its boxes are never read');
  });
}
