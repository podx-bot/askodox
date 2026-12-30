import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:podx/core/ui/ui_switches.dart';
import 'package:podx/features/pos/data/pos_payment_alerts.dart';
import 'package:podx/features/pos/presentation/my_phone_payments_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.askodox.app/payment_alerts');
  late List<Map<String, Object?>> events;
  late List<MethodCall> calls;
  late Map<String, Object?> lastConfig;
  late Map<String, Object?> status;
  late List<Map<String, Object?>> installed;
  String? lastScope;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    calls = [];
    lastConfig = {};
    lastScope = null;
    status = {'listenerAllowed': true};
    installed = [
      {'package': 'com.example.bank', 'label': 'Example Bank'},
      {'package': 'com.phonepe.app', 'label': 'PhonePe'},
      {'package': 'com.google.android.apps.messaging', 'label': 'Messages'},
      {'package': 'com.example.game', 'label': 'Fun Game'},
    ];
    events = [
      {'local_id': 'a1', 'direction': 'in', 'amount_paise': 15000, 'party': 'Ravi', 'source_label': 'PhonePe', 'account': '1234',
       'detected_at': '2026-11-15T10:00:00Z', 'spoken': 'announced'},
      {'local_id': 'a2', 'direction': 'out', 'amount_paise': 2000, 'party': 'Chai Shop', 'source_label': 'Messages',
       'detected_at': '2026-11-15T11:00:00Z', 'spoken': 'seen'},
    ];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'configure':
          lastConfig = jsonDecode('${(call.arguments as Map)['config']}') as Map<String, Object?>;
          lastScope = (call.arguments as Map)['scope'] as String?;
          return status;
        case 'status':
          return status;
        case 'paymentApps':
          return [
            for (final p in ((call.arguments as Map)['packages'] as List))
              {'package': p, 'installed': installed.any((a) => a['package'] == p), 'batteryUnrestricted': false, 'lastSeenAt': 0}
          ];
        case 'events':
          return jsonEncode(events);
        case 'deleteEvents':
          final ids = (call.arguments as Map)['localIds'] as List?;
          events.removeWhere((e) => ids == null || ids.contains(e['local_id']));
          return 1;
        case 'installedApps':
          return installed;
        case 'correctEvent':
          final a = call.arguments as Map;
          final row = events.firstWhere((e) => e['local_id'] == a['localId']);
          if (a['choice'] == 'none') {
            row['excluded'] = true;
            row['doubt'] = 'not_payment';
          } else {
            row['direction'] = a['choice'];
            row.remove('excluded');
            row.remove('doubt');
          }
          return {'ok': true, 'learned': true};
      }
      return null;
    });
  });
  tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

  Widget app() => ProviderScope(
        overrides: [askodoxPaymentAlertsBridgeProvider.overrideWithValue(AskodoxPaymentAlertsBridge(channel))],
        child: const MaterialApp(home: AskodoxMyPhonePaymentsScreen()),
      );

  testWidgets('personal mode: no shop id, credits and debits listed, any row can be deleted', (tester) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(lastConfig['business_id'], '', reason: 'no shop = personal mode on the phone');
    expect(lastScope, 'personal', reason: 'My phone keeps its own settings, apart from the shop');
    final apps = lastConfig['apps'] as Map;
    expect(apps.containsKey('com.google.android.apps.messaging'), isTrue, reason: 'the SMS app on this phone is read');
    expect(apps.containsKey('com.example.bank'), isTrue, reason: 'a bank app found on the phone is chosen by itself');
    expect(apps.containsKey('com.phonepe.app'), isTrue);
    expect(apps.containsKey('com.example.game'), isFalse, reason: 'never a non-money app');
    expect(apps.containsKey('net.one97.paytm'), isFalse, reason: 'an app not on this phone is not listed');
    expect((lastConfig['kinds'] as Map)['com.google.android.apps.messaging'], 'sms');
    expect((lastConfig['kinds'] as Map)['com.example.bank'], 'bank');
    expect(find.byKey(const ValueKey('askodoxMineEvent-a1')), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxMineEvent-a2')), findsOneWidget);
    expect(find.textContaining('+₹150'), findsOneWidget);
    expect(find.textContaining('−₹20'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('askodoxMineEventDelete-a2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('askodoxMineEvent-a2')), findsNothing);
    expect(events.length, 1);
  });

  testWidgets('bank mails switched off (owner 2026-12-20): Gmail on the phone is never read, listed or offered',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    expect(askodoxBankMailOn, isFalse, reason: 'the default is OFF until the owner brings bank mails back');
    installed = [
      ...installed,
      {'package': 'com.google.android.gm', 'label': 'Gmail'},
      {'package': 'com.microsoft.office.outlook', 'label': 'Outlook'},
    ];
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect((lastConfig['apps'] as Map).containsKey('com.google.android.gm'), isFalse);
    expect((lastConfig['apps'] as Map).containsKey('com.microsoft.office.outlook'), isFalse);
    expect((lastConfig['apps'] as Map).containsKey('com.phonepe.app'), isTrue, reason: 'other apps are read as before');
    expect((lastConfig['kinds'] as Map).values, isNot(contains('email')));
    expect(find.byKey(const Key('askodoxMineMailCard')), findsNothing);
    expect(find.byKey(const Key('askodoxMineMailSwitch')), findsNothing);
    expect(find.byKey(const Key('askodoxMineFound-com.google.android.gm')), findsNothing);
    expect(find.byKey(const Key('askodoxMineAppGroup-email')), findsNothing);
  });

  testWidgets('Gmail on the phone: added with the rest on first open, as kind email', (tester) async {
    // Owner 2026-12-09: "one ON and everything is on" -- no separate Gmail step (earlier rule 2026-11-26 dropped).
    // Owner 2026-12-20: hidden for now; this is how it works when bank mails are switched back on.
    askodoxBankMailOn = true;
    addTearDown(() => askodoxBankMailOn = false);
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    installed = [...installed, {'package': 'com.google.android.gm', 'label': 'Gmail'}];
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect((lastConfig['apps'] as Map).containsKey('com.google.android.gm'), isTrue);
    expect((lastConfig['kinds'] as Map)['com.google.android.gm'], 'email');
    // Owner 2026-12-16: one switch, no forwarding shown to a new person.
    expect(find.byKey(const Key('askodoxMineMailSwitch')), findsOneWidget);
    expect(find.byKey(const Key('askodoxMineMailAskodox')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxMineMailSwitch')));
    await tester.pumpAndSettle();
    expect((lastConfig['apps'] as Map).containsKey('com.google.android.gm'), isFalse, reason: 'OFF = not read at all');
    expect(find.byKey(const Key('askodoxMineMailHow')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxMineMailSwitch')));
    await tester.pumpAndSettle();
    expect((lastConfig['apps'] as Map).containsKey('com.google.android.gm'), isTrue);
  });

  testWidgets('no mail app on the phone: no mail card', (tester) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxMineMailCard')), findsNothing);
  });

  testWidgets('setup never asks "done" per app: app checks wait under one folded line', (tester) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    status = {'listenerAllowed': true, 'batteryUnrestricted': true, 'enabled': true};
    SharedPreferences.setMockInitialValues({
      'askodox.mine.payalert.v1': jsonEncode({'enabled': true, 'apps': {'com.phonepe.app': 'PhonePe'}, 'setup_done': true})
    });
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('askodoxMineStepDone-app_notifications:com.phonepe.app')), findsNothing);
    expect(find.byKey(const ValueKey('askodoxMineStep-app_notifications:com.phonepe.app')), findsNothing,
        reason: 'per-app rows are folded, not part of what is left');
    expect(find.byKey(const Key('askodoxMineSetupAppHelp')), findsOneWidget);
  });

  testWidgets('"Was a payment not said aloud?" (owner 2026-12-27): only what is always true, and the way to change it', (tester) async {
    askodoxOneSetupOn = true; // the page as the real app shows it
    addTearDown(() => askodoxOneSetupOn = false);
    status = {
      'listenerAllowed': true, 'batteryUnrestricted': true, 'personalEnabled': true, 'autostartPage': false,
      'connectedAt': 100, 'disconnectedAt': 200, // Android closed the listener after it had started
    };
    SharedPreferences.setMockInitialValues({
      askodoxMyPhoneAlertsKey: jsonEncode({'enabled': true, 'setup_done': true, 'apps': {'com.phonepe.app': 'PhonePe'}}),
    });
    await tester.binding.setSurfaceSize(const Size(420, 3200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxMinePart-check')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxMineWhy')), findsOneWidget);
    expect(find.textContaining('The phone that gets the bank SMS'), findsOneWidget);
    expect(find.textContaining('the owner adds that number'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxMineWhyAgain')));
    expect(calls.map((c) => c.method), contains('openListenerSettings')); // the battery limit is already off here
    await tester.tap(find.byKey(const Key('askodoxMineWhySent')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxMineWhy')), findsNothing); // "What to say" is open now
    expect(tester.takeException(), isNull);
  });

  testWidgets('a row shows the message it was read from; "wrong" fixes it; set-aside rows never count', (tester) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final today = DateTime.now().toUtc().toIso8601String();
    events
      ..clear()
      ..addAll([
        // Owner 2026-11-21: the bank SMS said +3,000; the PhonePe row read it as minus -> set aside with ❓.
        {'local_id': 'b1', 'direction': 'in', 'amount_paise': 300000, 'party': 'KOTA SRINIVAS', 'source_label': 'Messages',
         'bank_confirmed': true, 'detected_at': today, 'spoken': 'announced', 'raw_title': 'AX-ICICIT-S',
         'raw_text': 'ICICI Bank Acct XX321 credited with Rs 3,000.00 from KOTA SRINIVAS'},
        {'local_id': 'b2', 'direction': 'out', 'amount_paise': 300000, 'source_label': 'PhonePe', 'detected_at': today,
         'spoken': 'skipped_bank', 'excluded': true, 'doubt': 'bank_opposite', 'raw_text': 'Sent ₹3,000 to your ICICI account'},
        // A bill message is explained (never money): ℹ️ + why it came.
        {'local_id': 'b3', 'direction': 'info', 'info': 'bill', 'excluded': true, 'amount_paise': 308100, 'party': 'AIRTEL',
         'source_label': 'Messages', 'detected_at': today, 'spoken': 'none', 'raw_text': 'Your Airtel bill of Rs 3081 has been generated'},
      ]);
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.textContaining('❓'), findsWidgets, reason: 'the set-aside row is marked');
    expect(find.textContaining('పోయింది ₹0').evaluate().isNotEmpty || find.textContaining('out ₹0').evaluate().isNotEmpty, isTrue,
        reason: 'a set-aside debit never counts in the totals');
    expect(find.textContaining('ℹ️'), findsWidgets, reason: 'the bill message is shown as a notice');
    expect(find.textContaining('బిల్ వచ్చింది').evaluate().isNotEmpty || find.textContaining('Bill generated').evaluate().isNotEmpty, isTrue);
    expect(find.textContaining('వచ్చింది ₹3,000').evaluate().isNotEmpty || find.textContaining('in ₹3,000').evaluate().isNotEmpty, isTrue,
        reason: 'only the bank-confirmed +3,000 counts; the bill and the set-aside row do not');
    await tester.tap(find.byKey(const ValueKey('askodoxMineEvent-b2')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Sent ₹3,000 to your ICICI account'), findsOneWidget, reason: 'the message the row was read from');
    await tester.tap(find.byKey(const Key('askodoxMineRowCorrect-in')));
    await tester.pumpAndSettle();
    final call = calls.lastWhere((c) => c.method == 'correctEvent');
    expect((call.arguments as Map)['localId'], 'b2');
    expect((call.arguments as Map)['choice'], 'in');
    expect(events.firstWhere((e) => e['local_id'] == 'b2')['direction'], 'in');
  });

  // owner 2026-12-20: no ఆపు -- the row's third answer reads 'ఇక గుర్తు చేయొద్దు' (No more reminders)
  testWidgets('owner 2026-12-13: a bill row asks already paid? and no-more-reminders quiets that company on the phone', (tester) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final today = DateTime.now().toUtc().toIso8601String();
    events
      ..clear()
      ..addAll([
        {'local_id': 'k1', 'direction': 'info', 'info': 'bill', 'excluded': true, 'amount_paise': 308100, 'party': 'AIRTEL',
         'due_date': '2099-01-05', 'source_label': 'Messages', 'detected_at': today, 'spoken': 'announced'},
        {'local_id': 'k2', 'direction': 'info', 'info': 'bill', 'excluded': true, 'amount_paise': 96200, 'party': 'APCPDC',
         'due_date': '2099-01-09', 'source_label': 'Messages', 'detected_at': today, 'spoken': 'announced'},
      ]);
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('askodoxBillAsk-k1')), findsOneWidget, reason: 'asks already paid? on the row');
    await tester.ensureVisible(find.byKey(const ValueKey('askodoxBillYes-k1')));
    await tester.tap(find.byKey(const ValueKey('askodoxBillYes-k1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('askodoxBillAsk-k1')), findsNothing);
    expect(find.byKey(const ValueKey('askodoxBillAnswer-k1')), findsOneWidget, reason: 'the answer shows on the row');
    expect(find.descendant(of: find.byKey(const ValueKey('askodoxBillStop-k2')), matching: find.text('No more reminders')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('askodoxBillStop-k2')));
    await tester.tap(find.byKey(const ValueKey('askodoxBillStop-k2')));
    await tester.pumpAndSettle();
    expect(lastConfig['bill_stop'], contains('apcpdc'), reason: 'the phone keeps that company quiet');
    expect(lastConfig['bill_stop'], isNot(contains('airtel')), reason: 'a paid bill never stops its company');
  });

  testWidgets('apps can be removed and added; accounts can be named and deleted; debits switch is saved', (tester) async {
    tester.view.physicalSize = const Size(1080, 7000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    // The apps / accounts / language settings live under "More settings" (collapsed by default).
    await tester.ensureVisible(find.byKey(const Key('askodoxMineMore')));
    await tester.tap(find.byKey(const Key('askodoxMineMore')));
    await tester.pumpAndSettle();
    // remove an app (owner 2026-12-18: remove sits in view under the app)
    await tester.ensureVisible(find.byKey(const ValueKey('askodoxMineAppMenu-com.example.bank')));
    await tester.ensureVisible(find.byKey(const ValueKey('askodoxMineAppDelete-com.example.bank')));
    await tester.tap(find.byKey(const ValueKey('askodoxMineAppDelete-com.example.bank')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxMineConfirmYes')));
    await tester.pumpAndSettle();
    expect((lastConfig['apps'] as Map).containsKey('com.example.bank'), isFalse);
    // ... it is offered again under "found on this phone", never re-added by itself
    expect(find.byKey(const ValueKey('askodoxMineFound-com.example.bank')), findsOneWidget);
    // add an installed app
    await tester.ensureVisible(find.byKey(const Key('askodoxMineAppAdd')));
    await tester.tap(find.byKey(const Key('askodoxMineAppAdd')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('askodoxMinePick-com.example.bank')).last);
    await tester.pumpAndSettle();
    expect((lastConfig['apps'] as Map)['com.example.bank'], 'Example Bank');
    // name an account (bank, last digits + name), then delete it
    await tester.ensureVisible(find.byKey(const Key('askodoxMineAccountAdd')));
    await tester.tap(find.byKey(const Key('askodoxMineAccountAdd')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('askodoxPlaceTail')), '1234');
    await tester.enterText(find.byKey(const Key('askodoxPlaceName')), 'Savings');
    await tester.ensureVisible(find.byKey(const Key('askodoxPlaceSave')));
    await tester.tap(find.byKey(const Key('askodoxPlaceSave')));
    await tester.pumpAndSettle();
    expect(find.text('Savings'), findsWidgets);
    expect(find.textContaining('Savings'), findsWidgets, reason: 'the history shows the account name');
    expect((lastConfig['account_names'] as Map)['1234'], 'Savings', reason: 'the voice can say the account name');
    await tester.ensureVisible(find.byKey(const ValueKey('askodoxMineAccountDelete-bank:1234')));
    await tester.tap(find.byKey(const ValueKey('askodoxMineAccountDelete-bank:1234')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxMineConfirmYes')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('askodoxMineAccount-bank:1234')), findsNothing);
    // debits are spoken only after the switch
    expect(lastConfig['announce_debits'], false);
    await tester.ensureVisible(find.byKey(const Key('askodoxMineDebits')));
    await tester.tap(find.byKey(const Key('askodoxMineDebits')));
    await tester.pumpAndSettle();
    expect(lastConfig['announce_debits'], true);
  });

  testWidgets('setup checklist opens each Android page; per-app shop / my phone choice when a shop listens too',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 9000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    status = {
      'listenerAllowed': false,
      'batteryUnrestricted': false,
      'enabled': true, // this phone also listens for a shop
      'autostartPage': true,
      'smsApp': 'com.google.android.apps.messaging',
      'maker': 'xiaomi',
    };
    installed = [
      ...installed,
      {'package': 'com.phonepe.app.business', 'label': 'PhonePe Business'},
    ];
    SharedPreferences.setMockInitialValues({'askodox.mine.payalert.v1': jsonEncode({'enabled': true, 'apps': {}, 'setup_done': true})});
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxMineSetup')), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxMineStep-access')), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxMineStep-autostart')), findsOneWidget);
    expect(find.textContaining('No restrictions'), findsWidgets, reason: 'Xiaomi wording for the battery page');
    await tester.tap(find.byKey(const ValueKey('askodoxMineStepGo-access')));
    await tester.pumpAndSettle();
    expect(calls.any((c) => c.method == 'openListenerSettings'), isTrue);
    await tester.tap(find.byKey(const ValueKey('askodoxMineStepGo-autostart')));
    await tester.pumpAndSettle();
    expect(calls.any((c) => c.method == 'openAutostartSettings'), isTrue);
    // Owner 2026-12-09: the SMS app joins the list by itself -- no SMS step to open.
    expect((lastConfig['apps'] as Map).containsKey('com.google.android.apps.messaging'), isTrue);
    expect(find.byKey(const ValueKey('askodoxMineStepGo-sms')), findsNothing);
    // found apps: add all
    // The apps / accounts / language settings live under "More settings" (collapsed by default).
    await tester.ensureVisible(find.byKey(const Key('askodoxMineMore')));
    await tester.tap(find.byKey(const Key('askodoxMineMore')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('askodoxMineFoundAll')));
    await tester.tap(find.byKey(const Key('askodoxMineFoundAll')));
    await tester.pumpAndSettle();
    final apps = lastConfig['apps'] as Map;
    expect(apps.containsKey('com.phonepe.app.business'), isTrue);
    expect(apps.containsKey('com.example.bank'), isTrue);
    // business app -> shop by default; the person can move PhonePe to the shop too (choice inside the row's ⋮)
    await tester.ensureVisible(find.byKey(const ValueKey('askodoxMineAppMenu-com.phonepe.app.business')));
    expect(find.descendant(of: find.byKey(const ValueKey('askodoxMineDest-shop-com.phonepe.app.business')), matching: find.textContaining('✓')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('askodoxMineAppMenu-com.phonepe.app')));
    expect(find.descendant(of: find.byKey(const ValueKey('askodoxMineDest-mine-com.phonepe.app')), matching: find.textContaining('✓')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('askodoxMineDest-shop-com.phonepe.app')));
    await tester.tap(find.byKey(const ValueKey('askodoxMineDest-shop-com.phonepe.app')));
    await tester.pumpAndSettle();
    expect((lastConfig['destinations'] as Map)['com.phonepe.app'], 'shop');
  });

  test('a bill that came with a last date says the date; without one it says "bill generated"', () {
    final dated = askodoxNoticeNote({'info': 'bill', 'due_date': '2026-12-05'})!;
    expect(dated.$1, contains('05-12-2026'));
    expect(dated.$2, contains('05-12-2026'));
    expect(askodoxNoticeNote({'info': 'bill'})!.$1, contains('Bill generated'));
    expect(askodoxNoticeNote({'info': 'bill', 'due_date': 'soon'})!.$1, contains('Bill generated'));
  });

  test('owner 2026-12-30: a registered sender\'s KYC or balance message is not suspicious; a real fake still is', () {
    String info(String from, String text) => '${askodoxNotSuspect({'info': 'suspect', 'raw_title': from, 'raw_text': text})['info']}';
    const kyc = 'Hi, we have received your updated KYC details for Airtel Payments Bank A/c from CERSAI. We will download & update our records accordingly. Thank you.';
    expect(info('AX-AIRBNK-S', kyc), 'ordinary');
    expect(info('AD-CERSAI-G', kyc), 'ordinary');
    expect(info('+919876543210', kyc), 'suspect');
    expect(info('AX-AIRBNK-S', 'Balance in your Airtel Payments Bank A/c XX1234 is Rs 512.40. Click airtel.in/bank to update KYC.'), 'balance');
    expect(info('JK-ABCDEF-S', 'Rs 5000 received, KYC blocked, open bit.ly/x1'), 'suspect');
    expect(info('JK-ABCDEF-S', 'DEPOSIT SUCCESS A/c: XX12 Amount: Rs.8,551,00 KYC'), 'suspect');
    expect(info('JK-ABCDEF-S', 'You won Rs 25,000 cashback prize'), 'suspect');
    expect(askodoxNoticeNote({'info': 'ordinary'})!.$2, contains('మామూలు'));
  });

  test('owner 2026-12-30: a bill due on 1 January that came in December is not past', () {
    Object? day(String due, String came, [String text = 'Your bill of Rs 499 is due on 1 Jan']) =>
        askodoxRightYear({'due_date': due, 'detected_at': came, 'raw_text': text})['due_date'];
    expect(day('2026-01-01', '2026-12-30T09:20:00Z'), '2027-01-01');
    expect(day('2026-01-01', '2026-12-30T09:20:00Z', ''), '2027-01-01');
    expect(day('2027-12-29', '2027-01-02T09:20:00Z', 'due on 29 Dec'), '2026-12-29');
    expect(day('2026-12-28', '2026-12-30T09:20:00Z', 'due on 28 Dec'), '2026-12-28');
    expect(day('2026-01-01', '2026-12-30T09:20:00Z', 'overdue since 01-01-2026'), '2026-01-01');
    expect(day('2026-01-01', '2026-12-30T09:20:00Z', 'overdue since 01-Jan-26'), '2026-01-01');
    expect(askodoxRightYear({'direction': 'in', 'detected_at': '2026-12-30T09:20:00Z'})['due_date'], isNull);
  });

  test('owner 2026-12-14: an app switched OFF is never read -- not for me, not for the shop', () async {
    SharedPreferences.setMockInitialValues({});
    final m = AskodoxMyPhoneAlerts(true, {'com.phonepe.app': 'PhonePe', 'com.google.android.apps.messaging': 'Messages'}, 'te',
        true, false, {});
    m.appsOff = {'com.phonepe.app'};
    final cfg = m.nativeConfig();
    expect((cfg['apps'] as Map).keys, ['com.google.android.apps.messaging']);
    expect((cfg['kinds'] as Map).containsKey('com.phonepe.app'), isFalse);
    expect(cfg['apps_off'], ['com.phonepe.app'], reason: 'the phone drops it for the shop side too');
    await m.save();
    expect(await askodoxPhoneAppsOff(), {'com.phonepe.app'});
    final back = await AskodoxMyPhoneAlerts.load();
    expect(back.apps.containsKey('com.phonepe.app'), isTrue, reason: 'OFF keeps it in the list');
    expect(back.readApps.containsKey('com.phonepe.app'), isFalse);
  });
}
