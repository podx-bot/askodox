import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/buddy/brownie_face.dart';
import 'package:podx/features/buddy/buddy_logic.dart';

void main() {
  test('every animal has 6 poses, 3 or more foods and a name in te / en / hi', () {
    for (final animal in askodoxBuddyAnimals) {
      expect(askodoxBuddyFoods[animal]!.length, greaterThanOrEqualTo(3));
      for (final lang in ['te', 'en', 'hi']) {
        expect(askodoxBuddyDefaultName(animal, lang), isNotEmpty);
      }
      for (final pose in askodoxBuddyPoses) {
        expect(askodoxBuddyPicture(animal, pose), 'buddy-$animal-$pose-${animal == askodoxBrownie ? 'v2' : 'v1'}.webp');
      }
    }
  });

  test('Brownie: one loop per pose, the better talking loop is asked first, every food has its video', () {
    expect(askodoxBrownieLoop('talk'), 'talk');
    expect(askodoxBrownieLoop('laugh'), 'laugh');
    expect(askodoxBrownieLoop('sleepy'), 'idle');
    expect(askodoxBrownieFiles('talk'), ['pet-brownie-talk-v2.mp4', 'pet-brownie-talk-v1.mp4']);
    expect(askodoxBrownieFiles('idle'), ['pet-brownie-idle-v1.mp4']);
    expect(askodoxBuddyFoods[askodoxBrownie]!.every((food) => food.clip.isNotEmpty), isTrue);
  });

  test('other languages hear and read English', () {
    expect(askodoxBuddyLang('ta'), 'en');
    expect(askodoxBuddyLine('yum', 'kn'), askodoxBuddyLines['yum']!['en']);
    expect(askodoxBuddyLine('yum', 'te'), 'ఆహా, చాలా రుచిగా ఉంది!');
  });

  test('belly goes down 4 an hour, never below 20, and never nags', () {
    final at = DateTime(2026, 12, 12, 8);
    expect(askodoxBuddyBellyNow(60, at, at.add(const Duration(minutes: 59))), 60);
    expect(askodoxBuddyBellyNow(60, at, at.add(const Duration(hours: 3))), 48);
    expect(askodoxBuddyBellyNow(60, at, at.add(const Duration(days: 3))), 20);
    expect(askodoxBuddyBellyNow(10, at, at.add(const Duration(days: 3))), 10);
  });

  test('feeding fills up, then it is full until the belly is under 80', () {
    var out = askodoxBuddyFeed(60, false);
    expect((out.belly, out.full, out.ate), (85, false, true));
    out = askodoxBuddyFeed(out.belly, out.full);
    expect((out.belly, out.full, out.ate), (100, true, true));
    out = askodoxBuddyFeed(90, true);
    expect(out.ate, isFalse);
    out = askodoxBuddyFeed(79, true);
    expect(out.ate, isTrue);
  });

  test('tickles laugh more, the sixth asks for a rest of 5 s', () {
    final tickle = AskodoxBuddyTickle();
    final t0 = DateTime(2026, 12, 12, 10);
    final lines = [for (var i = 0; i < 6; i++) tickle.tap(t0.add(Duration(milliseconds: 500 * i)))];
    expect(lines, ['giggle1', 'giggle1', 'giggle2', 'giggle2', 'giggle3', 'enough']);
    expect(tickle.tap(t0.add(const Duration(seconds: 4))), isNull);
    expect(tickle.tap(t0.add(const Duration(seconds: 9))), 'giggle1');
    // A pause longer than 2 s starts over.
    expect(tickle.tap(t0.add(const Duration(seconds: 12))), 'giggle1');
  });

  test('mouth level follows the playback position', () {
    expect(askodoxBuddyLevelAt([0.1, 0.9, 0.4], 70), 0.9);
    expect(askodoxBuddyLevelAt([0.1], 500), 0);
    expect(askodoxBuddyStretch(1), closeTo(1.04, 1e-9));
  });

  test('names: no digits or links, 16 letters as the eye counts them', () {
    expect(askodoxBuddyCleanName('Golu 98765'), 'Golu');
    expect(askodoxBuddyCleanName('www.x.com'), '');
    expect(askodoxBuddyCleanName('abcdefghijklmnopqrstu'), 'abcdefghijklmnop');
    // Telugu letters with their vowel signs count as one each: 'కృష్ణ' is 3 letters, never cut inside a letter.
    final long = List.filled(10, 'కృష్ణ').join();
    final cut = askodoxBuddyCleanName(long);
    expect(cut.endsWith('ష్ణ') || cut.endsWith('కృ'), isTrue);
    expect(cut.length < long.length, isTrue);
  });

  test('cheers only for money that really came in, once, in the last 5 minutes', () {
    const now = 1000000000;
    Map<String, Object?> e(int at, {String dir = 'in', int paise = 50000, Map<String, Object?> extra = const {}}) =>
        {'direction': dir, 'amount_paise': paise, 'at_ms': at, ...extra};
    expect(askodoxBuddyCheerFrom([e(now - 1000)], now - 5000, now)!.amountPaise, 50000);
    expect(askodoxBuddyCheerFrom([e(now - 1000)], now - 500, now), isNull, reason: 'already cheered');
    expect(askodoxBuddyCheerFrom([e(now - 6 * 60000)], 0 + 1, now), isNull, reason: 'too old');
    expect(askodoxBuddyCheerFrom([e(now - 1000, dir: 'out')], 1, now), isNull);
    for (final flag in [
      {'excluded': true},
      {'test': true},
      {'from_summary': true},
      {'moved_to_shop': true},
      {'kind': 'info'},
      {'doubt': 'out_in'},
    ]) {
      expect(askodoxBuddyCheerFrom([e(now - 1000, extra: flag)], 1, now), isNull, reason: '$flag');
    }
    expect(askodoxBuddyCheerFrom([e(now - 3000, paise: 100), e(now - 1000, paise: 900)], 1, now)!.amountPaise, 900);
    expect(askodoxBuddyNewestIn([e(5), e(9, dir: 'out'), e(7)]), 7);
  });

  test('cheer words in Indian rupees', () {
    expect(askodoxBuddyCheerWords(50000, 'te'), '₹500 వచ్చాయి!');
    expect(askodoxBuddyCheerWords(12500000, 'en'), '₹1,25,000 came in!');
    expect(askodoxBuddyRupees(99), '₹1');
  });

  test('morning hello: once a day from 5 am, never after stop', () {
    final morning = DateTime(2026, 12, 12, 6);
    expect(askodoxBuddyHelloDue(morning, picked: true, off: false, lastDay: '2026-12-11'), isTrue);
    expect(askodoxBuddyHelloDue(morning, picked: true, off: false, lastDay: '2026-12-12'), isFalse);
    expect(askodoxBuddyHelloDue(DateTime(2026, 12, 12, 4), picked: true, off: false, lastDay: ''), isFalse);
    expect(askodoxBuddyHelloDue(morning, picked: true, off: true, lastDay: ''), isFalse);
    expect(askodoxBuddyHelloDue(morning, picked: false, off: false, lastDay: ''), isFalse);
  });
}
