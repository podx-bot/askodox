import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/home/presentation/chat_calc_card.dart';

void main() {
  test('spoken sums go to the server; one number only while a rate is asked (owner 2026-11-30)', () {
    expect(askodoxLooksLikeCalc('310, 410, 513 ఎంత?'), isTrue);
    expect(askodoxLooksLikeCalc('రాము కి: చికెన్ 2 కేజీ, మటన్ 1 కేజీ 800'), isTrue);
    expect(askodoxLooksLikeCalc('240'), isFalse);
    expect(askodoxLooksLikeCalc('240', pending: true), isTrue);
    expect(askodoxLooksLikeCalc('ఈ రోజు బిల్లులు'), isTrue);
    expect(askodoxLooksLikeCalc('hello'), isFalse);
    expect(askodoxLooksLikeCalc('బిర్యానీ 3 ప్లేట్లకి కొలతలు?'), isTrue);
  });

  test('one amount is no sum; the chat\'s own question is seen (owner 2026-12-29)', () {
    expect(askodoxLooksLikeCalc('₹10,000 పైన'), isFalse);
    expect(askodoxLooksLikeCalc('₹1,50,000'), isFalse);
    expect(askodoxLooksLikeCalc('10,000 + 500'), isTrue);
    expect(askodoxAsksBack('మీ బడ్జెట్ ఎంత?'), isTrue);
    expect(askodoxAsksBack('బడ్జెట్ ఎంత? (ఉదా: 10,000)'), isTrue);
    expect(askodoxAsksBack('బిల్లు వేశాను.'), isFalse);
  });

  testWidgets('the ready bill: lines, total, WhatsApp and QR (no UPI yet -> add it)', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: AskodoxCalcBillCard(te: true, card: {
            'kind': 'calc_bill',
            'id': 'x1',
            'customer': 'రాము',
            'lines': [
              {'name': 'చికెన్', 'qty': 2.0, 'unit': 'kg', 'amount_paise': 48000},
              {'name': 'మటన్', 'qty': 1.0, 'unit': 'kg', 'amount_paise': 80000},
            ],
            'total_paise': 128000,
            'share_text': 'రాము గారికి బిల్లు',
            'pay': <Object?>[],
          }),
        ),
      ),
    ));
    expect(find.text('రాము'), findsOneWidget);
    expect(find.text('₹1280'), findsOneWidget);
    expect(find.byKey(const Key('askodoxCalcWhatsApp')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxCalcQr')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCalcAddUpi')), findsOneWidget);
  });

  testWidgets('a UPI id shows its QR', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: AskodoxCalcBillCard(te: false, card: {
            'kind': 'calc_bill',
            'id': 'x2',
            'lines': [
              {'name': 'Item 1', 'qty': 1, 'amount_paise': 31000},
            ],
            'total_paise': 31000,
            'pay': [
              {'upi_link': 'upi://pay?pa=shop@upi&am=310'}
            ],
          }),
        ),
      ),
    ));
    await tester.tap(find.byKey(const Key('askodoxCalcQr')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxCalcQrCode')), findsOneWidget);
  });

  testWidgets('(3) an unsaved bill shows Save / Don\'t save, never WhatsApp or QR (owner 2026-12-03)', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: AskodoxCalcBillCard(te: true, card: {
            'kind': 'calc_bill',
            'id': 'x9',
            'saved': false,
            'lines': [
              {'name': 'చికెన్', 'qty': 2.0, 'unit': 'kg', 'amount_paise': 44000},
            ],
            'total_paise': 44000,
            'share_text': 'బిల్లు',
          }),
        ),
      ),
    ));
    expect(find.text('₹440'), findsWidgets);
    expect(find.byKey(const Key('askodoxCalcSave')), findsOneWidget);
    expect(find.byKey(const Key('askodoxCalcDontSave')), findsOneWidget);
    expect(find.byKey(const Key('askodoxCalcWhatsApp')), findsNothing);
    expect(find.byKey(const Key('askodoxCalcQr')), findsNothing);
  });

  testWidgets('standard measures card: scaled lines + steps', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: AskodoxCalcBillCard(te: true, card: {
            'kind': 'sop',
            'name': 'బిర్యానీ',
            'batch': 3,
            'batch_unit': 'ప్లేట్లకి',
            'version': 2,
            'lines': [
              {'name': 'చికెన్', 'qty': 0.45, 'unit': 'kg'},
            ],
            'steps': 'మారినేట్ 2 గంటలు',
          }),
        ),
      ),
    ));
    expect(find.byKey(const Key('askodoxSopTitle')), findsOneWidget);
    expect(find.text('0.45 kg'), findsOneWidget);
    expect(find.text('మారినేట్ 2 గంటలు'), findsOneWidget);
  });
}
