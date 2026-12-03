import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/services/domain/service_logic.dart';
import 'package:podx/features/services/presentation/service_card.dart';
import 'package:podx/features/services/presentation/service_shop_card.dart';

Map<String, Object?> _verifyCard({required bool ok}) => {
      'id': 'svr_1',
      'state': 'created',
      'step': 'verify',
      'service_label': 'మొబైల్ రీఛార్జ్',
      'number': '9876543210',
      'read_back': '98765 43210',
      'operator_label': 'జియో',
      'amount': '₹299',
      'amount_paise': 29900,
      'can_send': ok,
      'verify': {
        'ok': ok,
        'checks': [
          {'key': 'number', 'ok': true, 'say': 'నంబర్ 98765 43210'},
          {'key': 'plan', 'ok': ok, 'say': ok ? 'ప్లాన్ ₹299 ఈ రోజు ఉంది' : 'ఈ ధరకి ఈ రోజు ప్లాన్ దొరకలేదు'},
        ],
      },
    };

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child)));

void main() {
  test('recharge words are caught; ordinary talk is not', () {
    expect(askodoxLooksLikeService('రీఛార్జ్ చేయి'), isTrue);
    expect(askodoxLooksLikeService('recharge cheyi 299'), isTrue);
    expect(askodoxLooksLikeService('current bill kattali'), isTrue);
    expect(askodoxLooksLikeService('ఈ రోజు వాతావరణం'), isFalse);
    expect(askodoxReadBack('9876543210'), '98765 43210');
    expect(askodoxServiceClock(-65), '-1:05');
  });

  testWidgets('verify card: a failed check = no send / pay button, and it says what is wrong', (tester) async {
    await tester.pumpWidget(_wrap(AskodoxServiceCard(
      card: _verifyCard(ok: false),
      te: true,
      onAction: (a, d) async => null,
    )));
    expect(find.byKey(const Key('askodoxServiceSend')), findsNothing);
    expect(find.byKey(const Key('askodoxServicePay')), findsNothing);
    expect(find.byKey(const Key('askodoxServiceVerifyFailed')), findsOneWidget);
    expect(find.text('ఈ ధరకి ఈ రోజు ప్లాన్ దొరకలేదు'), findsOneWidget);
  });

  testWidgets('verify card: all checks pass -> send; the shop accepted -> pay with the money line', (tester) async {
    final sent = <String>[];
    await tester.pumpWidget(_wrap(AskodoxServiceCard(
      card: _verifyCard(ok: true),
      te: true,
      onAction: (a, d) async {
        sent.add(a);
        return {
          'card': {
            'id': 'svr_1',
            'state': 'accepted',
            'step': 'status',
            'amount': '₹299',
            'amount_paise': 29900,
            'shop': {'name': 'Vignesh Utility Services', 'completed': 120},
            'pay': {'upi': 'upi://pay?pa=shop@okhdfc&am=299.00', 'line': 'డబ్బు నేరుగా షాప్‌కి వెళ్తుంది, ASKODOX కి కాదు'},
          },
        };
      },
    )));
    expect(find.byKey(const Key('askodoxServicePay')), findsNothing, reason: 'no pay before the shop accepts');
    await tester.tap(find.byKey(const Key('askodoxServiceSend')));
    await tester.pumpAndSettle();
    expect(sent, ['send']);
    expect(find.byKey(const Key('askodoxServicePay')), findsOneWidget);
    expect(find.text('డబ్బు నేరుగా షాప్‌కి వెళ్తుంది, ASKODOX కి కాదు'), findsOneWidget);
    expect(find.text('120 ✓'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('shop card: masked number + Accept only until accepted', (tester) async {
    final actions = <String>[];
    await tester.pumpWidget(_wrap(AskodoxServiceShopCard(
      te: true,
      request: const {
        'id': 'svr_1',
        'state': 'offered',
        'number': '••••••3210',
        'number_masked': '••••••3210',
        'operator_label': 'జియో',
        'amount': '₹299',
        'amount_paise': 29900,
        'accept_left_s': 95,
      },
      onAction: (a, d) async => actions.add(a),
    )));
    expect(find.text('••••••3210'), findsOneWidget);
    expect(find.byKey(const Key('askodoxServiceCopyNumber')), findsNothing);
    expect(find.byKey(const Key('askodoxServiceDone')), findsNothing);
    expect(find.text('1:35'), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxServiceAccept')));
    await tester.pump();
    expect(actions, ['accept']);
  });

  testWidgets('shop card after accept: full number, copy, money line, done needs the money', (tester) async {
    final actions = <String>[];
    Future<void> act(String a, Map<String, Object?> d) async => actions.add(a);
    await tester.pumpWidget(_wrap(AskodoxServiceShopCard(
      te: true,
      request: const {
        'id': 'svr_1',
        'state': 'accepted',
        'number': '9876543210',
        'operator_label': 'జియో',
        'amount': '₹299',
        'amount_paise': 29900,
        'complete_left_s': 492,
        'recharge_app': {'key': 'biznext', 'label': 'Biznext retailer', 'package': 'com.biznext.retailer'},
      },
      onAction: act,
    )));
    expect(find.text('98765 43210'), findsOneWidget);
    expect(find.byKey(const Key('askodoxServiceCopyNumber')), findsOneWidget);
    expect(find.text('కస్టమర్ ఇంకా పే చేయలేదు'), findsOneWidget);
    expect(find.text('8:12'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('askodoxServiceDone'))).onPressed, isNull);
    await tester.pumpWidget(_wrap(AskodoxServiceShopCard(
      te: true,
      request: const {
        'id': 'svr_1',
        'state': 'paid',
        'money_seen': true,
        'number': '9876543210',
        'operator_label': 'జియో',
        'amount': '₹299',
        'amount_paise': 29900,
      },
      onAction: act,
    )));
    expect(find.text('₹299 మీ UPI కి వచ్చింది ✓'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxServiceDone')));
    await tester.tap(find.byKey(const Key('askodoxServiceDone')));
    await tester.pump();
    expect(actions, ['done']);
  });
}
