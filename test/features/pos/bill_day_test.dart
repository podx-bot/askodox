import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/pos/domain/pos_money.dart';

void main() {
  test('the day on a bill is the day of this phone, not of world time', () {
    // Said from two sides of the date line: on every phone one of the two has another day in its text than here.
    for (final said in ['2026-12-28T01:15:00+14:00', '2026-12-28T23:15:00-12:00', '2026-12-27T19:45:00+00:00']) {
      final here = DateTime.parse(said).toLocal();
      expect(askodoxLocalDay(said), DateTime(here.year, here.month, here.day).toString().substring(0, 10), reason: said);
    }
    expect(askodoxLocalDay('2026-12-28'), '2026-12-28');
    expect(askodoxLocalDay(null), '');
  });
}
