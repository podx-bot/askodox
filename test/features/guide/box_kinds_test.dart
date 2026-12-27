import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/guide/ask_everywhere.dart' show askodoxPrefillPage;
import 'package:podx/features/guide/box_kinds.dart';

/// Owner 2026-12-08 (hire page): a place box must offer the map and the current place, a "when" box day choices --
/// one plain line for every box was wrong. ONE rule for every page and inner page, by the box's own label words.
void main() {
  test('each box gets its kind from its label words (te / hi / en) or its keyboard', () {
    expect(askodoxBoxKind('Pickup location', TextInputType.text), AskodoxBoxKind.place);
    expect(askodoxBoxKind('పని ఎక్కడ?', TextInputType.text), AskodoxBoxKind.place);
    expect(askodoxBoxKind('पता', TextInputType.text), AskodoxBoxKind.place);
    expect(askodoxBoxKind('Anything', TextInputType.streetAddress), AskodoxBoxKind.place);
    expect(askodoxBoxKind('ఎప్పుడు కావాలి?', TextInputType.text), AskodoxBoxKind.time);
    expect(askodoxBoxKind('Date', TextInputType.text), AskodoxBoxKind.time);
    expect(askodoxBoxKind('Customer', TextInputType.phone), AskodoxBoxKind.phone);
    expect(askodoxBoxKind('ధర', TextInputType.number), AskodoxBoxKind.money);
    expect(askodoxBoxKind('How many', TextInputType.number), AskodoxBoxKind.count);
    expect(askodoxBoxKind('Search items', TextInputType.text), AskodoxBoxKind.search,
        reason: 'a search box is the person\'s own question: never filled');
    expect(askodoxBoxKind('ఊరు, వీధి, గుర్తు వెతకండి', TextInputType.text), AskodoxBoxKind.search,
        reason: 'the map\'s own search box: a second map was offered over the map (2026-12-27)');
    expect(askodoxBoxKind('Item name', TextInputType.text), AskodoxBoxKind.text);
  });

  test('time choices carry the real day in words and drop a slot already past', () {
    final morning = DateTime(2026, 12, 8, 10, 15);
    final te = askodoxTimeChoices(morning, true);
    expect(te.first, startsWith('ఇప్పుడే'));
    expect(te, contains('ఈ రోజు 8 డిసెంబర్, సాయంత్రం 6:00'));
    expect(te, contains('రేపు 9 డిసెంబర్, ఉదయం 9:00'));
    final night = askodoxTimeChoices(DateTime(2026, 12, 31, 20), false);
    expect(night.any((c) => c.startsWith('Today')), isFalse);
    expect(night, contains('Tomorrow 1 Jan, 9:00 AM'), reason: 'the year turns over too');
  });

  test('a picked day and time is written as plain words', () {
    expect(askodoxTimeWords(DateTime(2026, 12, 12, 10, 30), true), '12 డిసెంబర్, ఉదయం 10:30');
    expect(askodoxTimeWords(DateTime(2026, 12, 12, 0, 5), false), '12 Dec, 12:05 AM');
    expect(askodoxTimeWords(DateTime(2026, 12, 12, 21), true), '12 డిసెంబర్, రాత్రి 9:00');
  });

  test("boxes are put in from the person's records only on their own business / profile pages", () {
    expect(askodoxPrefillPage('/pos/:id/link'), isTrue);
    expect(askodoxPrefillPage('/me/business/:id/profile'), isTrue);
    expect(askodoxPrefillPage('/order-desk'), isFalse, reason: 'a buyer page that finds a shop (owner phone 2026-12-09)');
    expect(askodoxPrefillPage('/hire'), isFalse);
    expect(askodoxPrefillPage('/posts'), isFalse);
  });
}
