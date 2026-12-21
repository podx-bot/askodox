import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/pos/data/pos_payment_alerts.dart';
import 'package:podx/features/pos/domain/money_ledger.dart';
import 'package:podx/features/pos/presentation/payment_notice_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner 2026-12-16: a tapped payment notification opens THAT notification (made-up data only).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.askodox.app/payment_alerts');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'events') return null;
      return jsonEncode([
        {'local_id': 'b1', 'direction': 'info', 'info': 'bill', 'amount_paise': 99900, 'party': 'Example Power',
         'due_date': '2026-12-20', 'raw_title': 'EX-POWER', 'raw_text': 'Your bill of Rs 999 is due on 20-12-2026'},
      ]);
    });
  });
  tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

  test('the id says what the notification is about', () {
    expect(askodoxNoticeOf('due_said:d7:2026-12-16:0'), (due: 'd7', day: '2026-12-16', row: ''));
    expect(askodoxNoticeOf('due_said:bill-b1:2026-12-20:2').row, 'b1');
    expect(askodoxNoticeOf('bill|b1').row, 'b1');
    expect(askodoxNoticeOf('ask|x|y').row, 'x|y');
    expect(askodoxNoticeOf('b1').row, 'b1');
  });

  Future<void> pump(WidgetTester tester, String id) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(home: AskodoxPaymentNoticeScreen(id: id, title: 'Payment due', text: 'Pay this today')),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('a bill: amount, its message, and yes = no more reminders', (tester) async {
    await pump(tester, 'bill|b1');
    expect(find.text('Pay this today'), findsOneWidget);
    expect(find.byKey(const Key('askodoxPaymentNoticeAmount')), findsOneWidget);
    expect(find.byKey(const Key('askodoxPaymentNoticeMessage')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxPaymentNoticeYes')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxPaymentNoticeAnswer')), findsOneWidget);
    final mine = await AskodoxMyPhoneAlerts.load();
    expect(mine.dismissed, contains(askodoxBillPaidKey(99900, '2026-12-20')));
  });

  testWidgets('a reminder the person made: yes marks that date paid', (tester) async {
    final mine = await AskodoxMyPhoneAlerts.load();
    mine.dues = [AskodoxDue(id: 'd7', name: 'Example EMI', amountPaise: 500000, date: DateTime(2026, 12, 16))];
    await mine.save();
    await pump(tester, 'due_said:d7:2026-12-16:0');
    expect(find.text('Example EMI'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxPaymentNoticeYes')));
    await tester.pumpAndSettle();
    expect((await AskodoxMyPhoneAlerts.load()).dues.single.paidDates, ['2026-12-16']);
  });

  testWidgets('a notification whose row is gone still shows its own words', (tester) async {
    await pump(tester, 'night_said:20800');
    expect(find.text('Pay this today'), findsOneWidget);
    expect(find.byKey(const Key('askodoxPaymentNoticeYes')), findsNothing);
  });
}
