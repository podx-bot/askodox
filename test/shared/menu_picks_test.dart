import 'package:flutter_test/flutter_test.dart';
import 'package:podx/shared/widgets/menu_picks.dart';

// Owner 2026-12-04 (☰ redesign): ASKODOX itself puts the places the person needs on top -- most opened first, then
// the time of day -- and the person's own pins always stay in front (nothing is pinned by the app).
void main() {
  const home = AskodoxMenuPlace('askodoxMenu-home', 'Home chat', '/');
  const work = AskodoxMenuPlace('askodoxMenu-livework', 'Live Work', '/work');
  const money = AskodoxMenuPlace('askodoxMenu-money', 'Money', '/money-home');
  const side = AskodoxMenuPlace('askodoxMenu-side', 'My Business', '/mode');
  const all = [home, work, money, side];

  test('most opened place comes first', () {
    final r = askodoxRankMenuPlaces(all, uses: {'menu:/work': 5, 'menu:/money-home': 2}, hour: 10, seller: false);
    expect(r.map((p) => p.value), ['/work', '/money-home', '/', '/mode']);
  });

  test('time of day decides when nothing was opened yet', () {
    expect(askodoxRankMenuPlaces(all, uses: const {}, hour: 9, seller: true).first.value, '/mode',
        reason: 'business pages lead in the morning');
    expect(askodoxRankMenuPlaces(all, uses: const {}, hour: 20, seller: true).first.value, '/money-home',
        reason: 'money / day close leads in the evening');
    expect(askodoxRankMenuPlaces(all, uses: const {}, hour: 9, seller: false).first.value, '/');
  });

  test('pinned places are left out (the pins sit in front)', () {
    final r = askodoxRankMenuPlaces(all, uses: const {}, hour: 9, seller: false, pinned: {'/'});
    expect(r.map((p) => p.value), isNot(contains('/')));
    expect(r.length, 3);
  });

  test('the reason line is short and never an instruction', () {
    expect(askodoxMenuPickWhy(work, uses: {'menu:/work': 3}, hour: 9, te: true), 'మీరు ఎక్కువ వాడేది');
    expect(askodoxMenuPickWhy(money, uses: const {}, hour: 20, te: false), "Time for the day's total");
    expect(askodoxMenuPickWhy(side, uses: const {}, hour: 9, te: false), '');
  });
}
