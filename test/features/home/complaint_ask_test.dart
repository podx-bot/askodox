import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/home/domain/complaint_ask.dart';

void main() {
  test('the wrong-answer button asks the chat to fix the same question at once', () {
    final te = askodoxComplaintAsk('  టమాటా   ధర ఎంత? ', 'తప్పు సమాచారం', '', te: true);
    expect(te, contains('నేను అడిగింది: "టమాటా ధర ఎంత?"'));
    expect(te, contains('సరైన జవాబు చెప్పండి'));
    final en = askodoxComplaintAsk('', 'Did not answer my question', 'Rs 30', te: false);
    expect(en, 'Your answer was not right (Did not answer my question). The right one: Rs 30. Please answer it correctly.');
    final long = askodoxComplaintAsk('x' * 400, 'wrong', '', te: false);
    expect(long.length, lessThan(300), reason: 'a long question is cut');
  });
}
