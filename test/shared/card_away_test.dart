import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/cash_count/cash_count_screen.dart';
import 'package:podx/features/flow_asks/flow_ask_card.dart';
import 'package:podx/shared/widgets/card_away.dart';
import 'package:podx/shared/widgets/teach_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Owner 2026-12-29: a card that comes back after "later" can also be taken away for good.
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AskodoxTeachBook.instance.reset();
  });

  /// The app closed and opened again on the same phone.
  Future<void> again(WidgetTester tester) async {
    AskodoxTeachBook.instance.reset();
    await tester.pumpWidget(const SizedBox());
  }

  group('the shop setup checklist', () {
    const card = Key('askodoxFlowChecklist');
    setUp(() => askodoxFlowChecklist.value = [
          {
            'flow': 'shop',
            'subject': 's1',
            'steps': [
              {'step': 'a', 'done': true, 'name': 'Name', 'route': '/a'},
              {'step': 'b', 'done': false, 'name': 'Items', 'route': '/b'},
            ],
          },
        ]);
    tearDown(() => askodoxFlowChecklist.value = const []);
    Future<void> open(WidgetTester tester) async {
      await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: Scaffold(body: AskodoxFlowChecklistCard()))));
      expect(find.byKey(card), findsNothing, reason: 'never drawn before the phone has said what was put away');
      await tester.pumpAndSettle();
    }

    testWidgets('later = not again today, also when the app is opened again; tomorrow it is back', (tester) async {
      await open(tester);
      await tester.tap(find.byKey(const Key('askodoxFlowChecklistHide')));
      await tester.pumpAndSettle();
      expect(find.byKey(card), findsNothing);
      await again(tester);
      await open(tester);
      expect(find.byKey(card), findsNothing);
      await (await SharedPreferences.getInstance()).setString(askodoxFlowHiddenDayKey, '2026-1-1');
      await again(tester);
      await open(tester);
      expect(find.byKey(card), findsOneWidget);
    });

    testWidgets('take this card away = for good, this shop only', (tester) async {
      await open(tester);
      await tester.tap(find.text('Take this card away'));
      await tester.pumpAndSettle();
      expect(find.byKey(card), findsNothing);
      await again(tester);
      await open(tester);
      expect(find.byKey(card), findsNothing);
      askodoxFlowChecklist.value = [
        {...askodoxFlowChecklist.value.first, 'subject': 's2'},
      ];
      await tester.pumpAndSettle();
      expect(find.byKey(card), findsOneWidget);
    });
  });

  testWidgets('a card that was the only door leaves its door', (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: AskodoxCardAway(
                id: 'x', te: true, gone: const Text('door'), builder: (_, away) => Column(children: [const Text('card'), away])))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ఈ కార్డ్ తీసేయి'));
    await tester.pumpAndSettle();
    expect(find.text('card'), findsNothing);
    expect(find.text('door'), findsOneWidget);
  });

  testWidgets('cash photo: how-to does not open by itself again, the camera and the gallery do, one line shows it', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: AskodoxCashCountScreen())));
    await tester.pumpAndSettle();
    Future<void> photo() async {
      await tester.tap(find.byKey(const Key('askodoxCashModePhoto')));
      await tester.pumpAndSettle();
    }

    await photo();
    expect(find.text('Fan them like playing cards'), findsOneWidget);
    await tester.ensureVisible(find.text('Take this card away'));
    await tester.tap(find.text('Take this card away'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byKey(const Key('askodoxCashGuideCamera')))).pop();
    await tester.pumpAndSettle();
    await photo();
    expect(find.text('Fan them like playing cards'), findsNothing);
    expect(find.byKey(const Key('askodoxCashGuideCamera')), findsOneWidget);
    expect(find.byKey(const Key('askodoxCashGuideGallery')), findsOneWidget);
    await tester.tap(find.byKey(const Key('askodoxCashPhotoHow')));
    await tester.pumpAndSettle();
    expect(find.text('Fan them like playing cards'), findsOneWidget);
  });
}
