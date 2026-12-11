import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/pos/presentation/pos_common.dart';

// The items page and one item's page (where it is sold) are tested in test/features/steps/ (tester advice 25).
void main() {
  test('an item follows the shop default unless it has its own choice', () {
    expect(askodoxPosChannel({'channel': null}, 'both'), 'both');
    expect(askodoxPosChannel({'channel': 'pos'}, 'both'), 'pos');
    expect(askodoxPosChannel({}, null), 'pos');
    expect(askodoxPosChannel({'channel': 'odd'}, 'odd'), 'pos');
  });
}
