import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/trips/domain/trip_logic.dart';
import 'package:podx/features/trips/presentation/join_card.dart';
import 'package:podx/features/trips/presentation/trip_card.dart';

void main() {
  test('chat words: trip needs, join asks and shop order rules are caught; ordinary talk is not', () {
    expect(askodoxLooksLikeTripNeed('Vijayawada ki auto kavali'), isTrue);
    expect(askodoxLooksLikeTripNeed('parcel pampali Gudivada ki'), isTrue);
    expect(askodoxLooksLikeTripNeed('auto ante enti'), isFalse);
    expect(askodoxLooksLikeJoinAsk('నేను డ్రైవర్ / డెలివరీ పార్ట్‌నర్‌గా చేరాలి'), isTrue);
    expect(askodoxLooksLikeJoinAsk('I want to join as a driver / delivery partner'), isTrue);
    expect(askodoxLooksLikeJoinAsk('my driver is late'), isFalse);
    expect(askodoxLooksLikeOrderRule('రాత్రి 10 తర్వాత ఆర్డర్లు వద్దు'), isTrue);
    expect(askodoxLooksLikeOrderRule('auto accept off'), isTrue);
    expect(askodoxLooksLikeOrderRule('how was the day'), isFalse);
  });

  test('step bar, pill, default quote, quote limits and the countdown', () {
    expect(askodoxTripStep({'step': 7}), 4);
    expect(askodoxTripPill({'live': true, 'pill': '3 min'}), '3 min');
    expect(askodoxTripPill({'live': false, 'pill': '3 min'}), '');
    final card = {
      'dispatch': {
        'quotes': [
          {'id': 'a', 'amount': 150, 'default': false},
          {'id': 'b', 'amount': 120, 'default': true},
        ],
      },
    };
    expect(askodoxDefaultQuote(card)?['id'], 'b');
    final prices = {'minimum': 40, 'max': 200};
    expect(askodoxQuoteProblem(30, prices, te: false), 'At least ₹40');
    expect(askodoxQuoteProblem(250, prices, te: false), 'Not more than ₹200');
    expect(askodoxQuoteProblem(120, prices, te: false), isNull);
    final t0 = DateTime(2026, 12, 1, 9);
    expect(askodoxSecondsLeft(20, t0, t0.add(const Duration(seconds: 7))), 13);
    expect(askodoxSecondsLeft(5, t0, t0.add(const Duration(seconds: 9))), 0);
    expect(askodoxVehicleKind['tata_ace'], 'goods_mini_truck');
  });

  testWidgets('nobody found: the honest line, outside apps and the join link on the card', (tester) async {
    await tester.pumpWidget(const ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AskodoxTripCard(te: false, card: {
              'job_id': 'dj_1',
              'nobody': true,
              'honest': 'Nobody free nearby on ASKODOX right now.',
              'trip_kind': 'ride_taxi',
              'outside': [
                {'id': 'uber', 'name': 'Uber', 'url': 'https://m.uber.com/ul/?action=setPickup', 'route_filled': true},
                {'id': 'ola', 'name': 'Ola', 'url': '', 'package': 'com.olacabs.customer'},
              ],
              'invite': {'ask_line': 'Send this link to your own auto / bike driver.', 'share_text': 'Join ASKODOX'},
            }),
          ),
        ),
      ),
    ));
    expect(find.byKey(const Key('askodoxTripNobody')), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxOutsideApp-uber')), findsOneWidget);
    expect(find.text('Uber (route filled)'), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxOutsideApp-ola')), findsOneWidget);
    expect(find.byKey(const Key('askodoxTripInviteShare')), findsOneWidget);
    expect(find.byKey(const Key('askodoxTripMap')), findsNothing);
  });

  testWidgets('quotes: the lowest is pre-selected and the customer may pick another', (tester) async {
    await tester.pumpWidget(const ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AskodoxTripCard(te: false, card: {
              'job_id': 'dj_2',
              'step': 0,
              'steps': ['Finding', 'Coming', 'Arrived', 'On the way', 'Done'],
              'pickup': {'label': 'A'},
              'drop': {'label': 'B'},
              'dispatch': {
                'quotes': [
                  {'id': 'p1', 'label': 'Ravi', 'amount': 120, 'rating': 4.9, 'default': true},
                  {'id': 'p2', 'label': 'Suresh', 'amount': 150, 'rating': 5.0, 'default': false},
                ],
              },
            }),
          ),
        ),
      ),
    ));
    expect(find.byKey(const Key('askodoxTripSteps')), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxTripQuote-p1')), findsOneWidget);
    expect(find.byKey(const Key('askodoxTripBook')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('askodoxTripQuote-p2')));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('join card: the location agreement is required before sending', (tester) async {
    await tester.pumpWidget(const ProviderScope(
      child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: AskodoxJoinCard(te: false)))),
    ));
    await tester.tap(find.byKey(const Key('askodoxJoinStart')));
    await tester.pump();
    expect(find.byKey(const Key('askodoxJoinConsent')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('askodoxJoinName')), 'Ravi');
    await tester.ensureVisible(find.byKey(const Key('askodoxJoinApply')));
    await tester.tap(find.byKey(const Key('askodoxJoinApply')));
    await tester.pump();
    expect(find.text('Name, work and the location agreement are needed.'), findsOneWidget);
    expect(find.byKey(const ValueKey('askodoxJoinVehicle-any')), findsOneWidget);
  });
}
