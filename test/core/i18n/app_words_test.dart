import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/i18n/app_words.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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

  test('A line with holes is filled in the order the language needs', () {
    askodoxSetWordsForTest('hi', const {'{0} of {1} left': '{1} में से {0} बाकी'});
    expect(askodoxFill('{0} of {1} left', [2, 5]), '5 में से 2 बाकी');
    expect(askodoxFill('Bill {0}', ['A-7']), 'Bill A-7');
    askodoxSetWordsForTest('en', const {});
    expect(askodoxFill('{0} of {1} left', [2, 5]), '2 of 5 left');
  });

  test('The chat answers in its own language, whatever the screen is in', () {
    askodoxSetWordsForTest('hi', const {'Close': 'बंद करें'});
    expect(askodoxSaid('Close'), 'बंद करें');
    askodoxChatWordsIn('en');
    expect(askodoxSaid('Close'), 'Close');
    expect(askodoxWordsFor('Close'), 'बंद करें');
  });

  test('A line put right on the server reaches a phone that already has as many lines', () async {
    SharedPreferences.setMockInitialValues({});
    askodoxAppWordsOn = true;
    addTearDown(() => askodoxAppWordsOn = false);
    askodoxSetWordsForTest('', const {});
    final asked = <String>[];
    var body = <String, Object?>{'words': {'Yes': 'हां'}, 'mark': 'a', 'done': 1, 'total': 1};
    Future<Map<String, Object?>?> fetch(String path) async {
      asked.add(path);
      return body;
    }

    await askodoxLoadAppWords('hi', fetch);
    expect(askodoxWordsFor('Yes'), 'हां');
    body = {'words': {'Yes': 'हाँ'}, 'mark': 'b', 'done': 1, 'total': 1};
    await askodoxLoadAppWords('hi', fetch);
    expect(asked.last, '/api/app-words/hi?have=1&mark=a');
    expect(askodoxWordsFor('Yes'), 'हाँ');
  });
}
