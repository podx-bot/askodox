import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/services/domain/service_logic.dart';
import 'package:podx/features/services/presentation/service_card.dart';
import 'package:podx/features/services/presentation/proof_picker.dart';
import 'package:podx/features/services/presentation/service_shop_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  setUp(() => SharedPreferences.setMockInitialValues({}));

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

  test('operator SMS proves only THIS request: same operator + amount, after accept', () {
    final card = <String, Object?>{'operator': 'jio', 'amount_paise': 29900, 'accepted_at': '2026-12-04T06:00:00+00:00'};
    final at = DateTime.utc(2026, 12, 4, 6, 5).millisecondsSinceEpoch;
    final old = DateTime.utc(2026, 12, 3, 6).millisecondsSinceEpoch;
    expect(askodoxRechargeSmsFor(card, [
      {'operator': 'jio', 'amount_paise': 29900, 'at': at},
    ]), isNotNull);
    expect(askodoxRechargeSmsFor(card, [
      {'operator': 'airtel', 'amount_paise': 29900, 'at': at},
      {'operator': 'jio', 'amount_paise': 23900, 'at': at},
      {'operator': 'jio', 'amount_paise': 29900, 'at': old},
    ]), isNull);
    expect(askodoxCurrentPlanSms('jio', [
      {'operator': 'jio', 'amount_paise': 23900, 'at': old},
      {'operator': 'jio', 'amount_paise': 29900, 'at': at},
    ])?['amount_paise'], 29900);
  });

  testWidgets('with the yes, a matching operator SMS confirms the recharge by itself', (tester) async {
    SharedPreferences.setMockInitialValues({askodoxServiceSmsOkKey: true});
    final actions = <String>[];
    await tester.pumpWidget(_wrap(AskodoxServiceCard(
      te: true,
      card: const {
        'id': 'svr_1',
        'state': 'done',
        'step': 'status',
        'own_line': true,
        'operator': 'jio',
        'amount': '₹299',
        'amount_paise': 29900,
        'accepted_at': '2026-12-04T06:00:00+00:00',
      },
      readOperatorSms: () async => [
        {'operator': 'jio', 'amount_paise': 29900, 'at': DateTime.utc(2026, 12, 4, 6, 4).millisecondsSinceEpoch},
      ],
      onAction: (a, d) async {
        actions.add('$a:${d['sms']}');
        return null;
      },
    )));
    await tester.pumpAndSettle();
    expect(actions, contains('got_it:true'));
    expect(find.byKey(const Key('askodoxServiceSmsYes')), findsNothing, reason: 'already answered');
  });

  testWidgets('no answer yet: the card asks once, nothing is read', (tester) async {
    var reads = 0;
    await tester.pumpWidget(_wrap(AskodoxServiceCard(
      te: true,
      card: const {'id': 'svr_1', 'state': 'done', 'step': 'status', 'own_line': true, 'operator': 'jio',
        'amount': '₹299', 'amount_paise': 29900},
      readOperatorSms: () async {
        reads++;
        return const [];
      },
      onAction: (a, d) async => null,
    )));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxServiceSmsYes')), findsOneWidget);
    expect(reads, 0);
  });

  testWidgets('our own team: pay at once while staff pick it up', (tester) async {
    await tester.pumpWidget(_wrap(AskodoxServiceCard(
      te: true,
      card: const {
        'id': 'svr_2',
        'state': 'offered',
        'step': 'status',
        'team': true,
        'amount': '₹299',
        'amount_paise': 29900,
        'shop': {'name': 'Vignesh Utility Services', 'completed': 3},
        'pay': {'upi': 'upi://pay?pa=vignesh@okhdfc&am=299.00', 'line': 'డబ్బు నేరుగా షాప్‌కి వెళ్తుంది, ASKODOX కి కాదు'},
      },
      onAction: (a, d) async => null,
    )));
    expect(find.byKey(const Key('askodoxServicePay')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a team request already paid but not taken: staff see Accept, number hidden', (tester) async {
    await tester.pumpWidget(_wrap(AskodoxServiceShopCard(
      te: true,
      request: const {
        'id': 'svr_2',
        'state': 'paid',
        'team': true,
        'accepted': false,
        'worker': {'id': 'w1', 'name': 'Ravi', 'me': true},
        'number': '••••••3210',
        'number_masked': '••••••3210',
        'operator_label': 'జియో',
        'amount': '₹299',
        'amount_paise': 29900,
        'accept_left_s': 60,
      },
      onAction: (a, d) async {},
    )));
    expect(find.byKey(const Key('askodoxServiceAccept')), findsOneWidget);
    expect(find.byKey(const Key('askodoxServiceCopyNumber')), findsNothing);
  });

  testWidgets('proof: the shop sends a screenshot after the money; the user only in a dispute', (tester) async {
    final sent = <String, Object?>{};
    Future<void> act(String a, Map<String, Object?> d) async => sent[a] = d['image'];
    Future<String?> pick() async => 'AAAA';
    await tester.pumpWidget(_wrap(AskodoxServiceShopCard(
      te: true,
      request: const {'id': 'svr_1', 'state': 'accepted', 'number': '9876543210', 'amount': '₹299'},
      onAction: act,
      pickProof: pick,
    )));
    expect(find.byKey(const Key('askodoxServiceShopProof')), findsNothing, reason: 'no proof before the money');
    await tester.pumpWidget(_wrap(AskodoxServiceShopCard(
      te: true,
      request: const {
        'id': 'svr_1',
        'state': 'done',
        'number': '9876543210',
        'amount': '₹299',
        'proofs': [
          {'id': 'svp_1', 'side': 'user'},
        ],
      },
      onAction: act,
      pickProof: pick,
    )));
    expect(find.text('కస్టమర్ స్క్రీన్‌షాట్ పంపారు (స్టాఫ్ చూస్తారు)'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxServiceShopProof')));
    await tester.tap(find.byKey(const Key('askodoxServiceShopProof')));
    await tester.pump();
    expect(sent['proof'], 'AAAA');

    final userActs = <String>[];
    Map<String, Object?> card(String state) => {
          'id': 'svr_1', 'state': state, 'step': 'status', 'service_label': 'మొబైల్ రీఛార్జ్',
          'number': '9876543210', 'operator_label': 'జియో', 'amount': '₹299', 'amount_paise': 29900,
        };
    await tester.pumpWidget(_wrap(AskodoxServiceCard(
      key: const ValueKey('done'),
      te: true,
      card: card('done'),
      onAction: (a, d) async {
        userActs.add(a);
        return null;
      },
      pickProof: pick,
      readOperatorSms: () async => const [],
    )));
    await tester.pump();
    expect(find.byKey(const Key('askodoxServiceUserProof')), findsNothing, reason: 'never asked without a dispute');
    await tester.pumpWidget(_wrap(AskodoxServiceCard(
      key: const ValueKey('disputed'),
      te: true,
      card: card('disputed'),
      onAction: (a, d) async {
        userActs.add(a);
        return null;
      },
      pickProof: pick,
      readOperatorSms: () async => const [],
    )));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('askodoxServiceUserProof')));
    await tester.tap(find.byKey(const Key('askodoxServiceUserProof')));
    await tester.pump();
    expect(userActs, contains('proof'));
    expect(askodoxProofCount([
      {'side': 'user'},
      {'side': 'shop'},
      {'side': 'user'},
    ], 'user'), 2);
    await tester.pumpWidget(const SizedBox());
  });
}
