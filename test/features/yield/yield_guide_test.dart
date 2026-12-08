import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/yield/yield_guide.dart';
import 'package:podx/features/yield/yield_math.dart';

/// Owner 2026-12-09 (his own chicken shop): 2 kg bird -> about 1.5 kg with skin, 1.3 kg without, 100 g up or down a bird.
void main() {
  const tip = AskodoxYieldGuide(withSkinBp: 7500, skinlessBp: 6500, spreadGrams: 100);

  test('the chicken tip is the owner\'s numbers and only a tip', () {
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
