import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/yield/yield_guide.dart';
import 'package:podx/features/yield/yield_math.dart';
import 'package:podx/features/yield/yield_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A 2 kg bird -> about 1.5 kg with skin, 1.3 kg without, 100 g up or down a bird.
void main() {
  testWidgets('one question at a time: kilos, rate, birds -> the estimate -> saved, the card steps aside', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const ProviderScope(
        child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: AskodoxYieldGuideCard(businessId: 'b1', item: 'chicken'))))));
    await tester.pumpAndSettle();
    expect(find.textContaining('Only an estimate'), findsOneWidget);
    expect(find.textContaining('chicken shop'), findsNothing, reason: 'never another shop\'s numbers');
    await tester.tap(find.byKey(const Key('askodoxYieldTipYes')));
    await tester.pumpAndSettle();
    Future<void> say(String digits) async {
      for (final d in digits.split('')) {
        await tester.tap(find.byKey(Key('askodoxPadKey-$d')));
        await tester.pump();
      }
      await tester.tap(find.byKey(const Key('askodoxYieldAnswer')));
      await tester.pumpAndSettle();
    }

    expect(find.text('How many kilos in all?'), findsOneWidget);
    await say('100');
    expect(find.text('What did a kilo cost?'), findsOneWidget);
    await say('120');
    expect(find.text('How many birds?'), findsOneWidget);
    await say('50');
    expect(find.byKey(const Key('askodoxYieldGuideSkin')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('askodoxYieldGuideSave')));
    await tester.tap(find.byKey(const Key('askodoxYieldGuideSave')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxYieldQuestion')), findsNothing, reason: 'today\'s lot is in');
    expect(tester.takeException(), isNull);
  });

  // owner 2026-12-20: అవును / సరిచెయ్యి / కాదు -- సరిచెయ్యి changes the share with − / +, కాదు = not now
  testWidgets('the estimate: సరిచెయ్యి changes the share before the yes; కాదు puts it away for now', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const ProviderScope(
        child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: AskodoxYieldGuideCard(businessId: 'b1', item: 'chicken'))))));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxYieldTipStop')), findsNothing);
    await tester.tap(find.byKey(const Key('askodoxYieldTipEdit')));
    await tester.pump();
    expect(tester.widget<Text>(find.byKey(const Key('askodoxYieldTipEditValue'))).data, '75%');
    await tester.tap(find.byKey(const Key('askodoxYieldTipMore')));
    await tester.pump();
    expect(tester.widget<Text>(find.byKey(const Key('askodoxYieldTipEditValue'))).data, '76%');
    await tester.tap(find.byKey(const Key('askodoxYieldTipYes')));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(tester.element(find.byType(AskodoxYieldGuideCard)));
    final guide = container.read(askodoxYieldProvider).book('b1').guides['chicken']!;
    expect(guide.withSkinBp, 7600);
    expect(guide.skinlessBp, askodoxYieldRoundDiv(7600 * 6500, 7500), reason: 'without skin keeps the same gap');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the estimate: కాదు = not now, nothing saved', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const ProviderScope(
        child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: AskodoxYieldGuideCard(businessId: 'b1', item: 'chicken'))))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('askodoxYieldTipNo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('askodoxYieldTip')), findsNothing);
    final container = ProviderScope.containerOf(tester.element(find.byType(AskodoxYieldGuideCard)));
    expect(container.read(askodoxYieldProvider).book('b1').guides, isEmpty);
  });

  test('a lone number answers the question on the screen; a full sentence fills everything', () {
    const none = AskodoxYieldGuideCard.empty;
    expect(askodoxLotAnswer(none, 0, '100').liveGrams, 100000);
    expect(askodoxLotAnswer(none, 1, 'రేటు 120').ratePaise, 12000);
    expect(askodoxLotAnswer(none, 1, '120').ratePaise, 12000);
    expect(askodoxLotAnswer(none, 2, '50').count, 50);
    final all = askodoxLotAnswer(none, 0, '50 కోళ్ళు, 100 కిలో, రేటు 120');
    expect((all.count, all.liveGrams, all.ratePaise), (50, 100000, 12000));
    expect(askodoxLotAnswer(none, 0, 'రేటు 120').liveGrams, 0, reason: 'the rate said first is the rate, the kilos are asked');
  });

  const tip = AskodoxYieldGuide(withSkinBp: 7500, skinlessBp: 6500, spreadGrams: 100);

  test('the chicken estimate is only a start', () {
    expect(askodoxYieldTips['chicken']!.withSkinBp, 7500);
    expect(askodoxYieldTips['chicken']!.skinlessBp, 6500);
    expect(askodoxYieldTips.containsKey('mutton'), isFalse, reason: 'no numbers from the owner yet: never a made-up tip');
  });

  test('a 2 kg bird gives 1.5 kg with skin and 1.3 kg without, 100 g up or down', () {
    final skin = askodoxGuideRange(2000, 1, tip.withSkinBp, tip.spreadGrams);
    expect((skin.mid, skin.low, skin.high), (1500, 1400, 1600));
    final skinless = askodoxGuideRange(2000, 1, tip.skinlessBp, tip.spreadGrams);
    expect(skinless.mid, 1300);
    final lot = askodoxGuideRange(100000, 50, tip.withSkinBp, tip.spreadGrams);
    expect((lot.mid, lot.low, lot.high), (75000, 70000, 80000));
  });

  test('the lot is read from spoken words in Telugu or English', () {
    final te = askodoxParseLotWords('50 కోళ్ళు, 100 కిలో, రేటు 120');
    expect((te.count, te.liveGrams, te.ratePaise), (50, 100000, 12000));
    final en = askodoxParseLotWords('40 birds 82.5 kg rate 118.50');
    expect((en.count, en.liveGrams, en.ratePaise), (40, 82500, 11850));
  });

  test('the evening check says low when sold + left is under what the lots should give', () {
    const lot = AskodoxYieldBatch(id: 'a', item: 'chicken', day: '2026-12-09', liveGrams: 100000, ratePaise: 12000, count: 50);
    AskodoxYieldBook book(int sold, int left) => AskodoxYieldBook(batches: const [lot], days: [
          AskodoxYieldDay(item: 'chicken', day: '2026-12-09', soldGrams: sold, actualGrams: left),
        ]);
    expect(askodoxGuideCheck(tip, book(60000, 5000), 'chicken', '2026-12-09'), 'low');
    expect(askodoxGuideCheck(tip, book(70000, 4000), 'chicken', '2026-12-09'), 'ok');
    expect(askodoxGuideCheck(tip, const AskodoxYieldBook(), 'chicken', '2026-12-09'), isNull);
  });

  test('the shop\'s own weighed lots are offered once they differ by 2% or more', () {
    List<AskodoxYieldBatch> lots(int out) => [
          for (var i = 0; i < 5; i++)
            AskodoxYieldBatch(id: 'l$i', item: 'chicken', day: '2026-12-0${i + 1}', liveGrams: 100000, ratePaise: 12000, outGrams: out),
        ];
    expect(askodoxLearnedYield(AskodoxYieldBook(batches: lots(72000)), 'chicken', tip), 7200);
    expect(askodoxLearnedYield(AskodoxYieldBook(batches: lots(74500)), 'chicken', tip), isNull);
    expect(askodoxLearnedYield(AskodoxYieldBook(batches: lots(72000).take(4).toList()), 'chicken', tip), isNull);
  });

  test('the guide and the stop are kept in the book', () {
    const book = AskodoxYieldBook(guides: {'chicken': tip}, guideOff: {'fish'});
    final back = AskodoxYieldBook.from(book.toJson());
    expect(back.guides['chicken']!.skinlessBp, 6500);
    expect(back.guideOff, {'fish'});
  });
}
