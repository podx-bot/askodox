import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/i18n/app_words.dart';

void main() {
  tearDown(() => askodoxSetWordsForTest('', const {}));

  test('Telugu gets the Telugu side, English the English side, as before', () {
    askodoxSetWordsForTest('te', const {'Yes': 'हाँ'});
    expect(askodoxWords(true, 'అవును', 'Yes'), 'అవును');
    askodoxSetWordsForTest('en', const {'Yes': 'हाँ'});
    expect(askodoxWords(false, 'అవును', 'Yes'), 'Yes');
  });

  test('Hindi gets its own words once they are here, English until then', () {
    askodoxSetWordsForTest('hi', const {'Yes': 'हाँ'});
    expect(askodoxWords(false, 'అవును', 'Yes'), 'हाँ');
    expect(askodoxWords(false, 'కాదు', 'No'), 'No');
  });
}
