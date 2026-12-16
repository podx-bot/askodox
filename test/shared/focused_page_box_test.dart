import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/shared/widgets/focused_page_box.dart';

/// Owner phone 2026-12-16: words said on the bar's mic come where the cursor is.
void main() {
  test('words go in at the cursor, with a space only where needed', () {
    const menu = TextEditingValue(text: '\nbiscuit 5', selection: TextSelection.collapsed(offset: 0));
    expect(askodoxWordsAtCursor(menu, 'టీ 10').text, 'టీ 10\nbiscuit 5');
    const end = TextEditingValue(text: 'Main road', selection: TextSelection.collapsed(offset: 9));
    expect(askodoxWordsAtCursor(end, 'Uyyuru').text, 'Main road Uyyuru');
    expect(askodoxWordsAtCursor(TextEditingValue.empty, ' tea ').text, 'tea');
  });

  test('a number box takes one spoken number', () {
    expect(askodoxSpokenNumber('10 రూపాయలు'), '10');
    expect(askodoxSpokenNumber('1,250.50'), '1250.50');
    expect(askodoxSpokenNumber('ten'), '');
    expect(askodoxSpokenNumber('2 tea 20'), '');
    expect(askodoxSpokenNumber('90000 00001', phone: true), '9000000001');
  });

  testWidgets('the focused page box gets the words; password and read-only boxes never do', (tester) async {
    final name = TextEditingController();
    final price = TextEditingController();
    final changed = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(children: [
          TextField(key: const Key('name'), controller: name, onChanged: changed.add),
          TextField(
              key: const Key('price'),
              controller: price,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly]),
          const TextField(key: Key('pin'), obscureText: true),
          const TextField(key: Key('fixed'), readOnly: true),
        ]),
      ),
    ));
    expect(AskodoxFocusedPageBox.now(), isNull);
    await tester.tap(find.byKey(const Key('name')));
    await tester.pump();
    expect(AskodoxFocusedPageBox.now()!.put('Tea'), isTrue);
    expect(name.text, 'Tea');
    expect(changed, ['Tea'], reason: 'pages that keep the value from onChanged see it too');
    await tester.tap(find.byKey(const Key('price')));
    await tester.pump();
    final box = AskodoxFocusedPageBox.now()!;
    expect(box.put('no idea'), isFalse);
    expect(box.put('10 rupees'), isTrue);
    expect(price.text, '10');
    await tester.tap(find.byKey(const Key('pin')));
    await tester.pump();
    expect(AskodoxFocusedPageBox.now(), isNull);
    await tester.tap(find.byKey(const Key('fixed')));
    await tester.pump();
    expect(AskodoxFocusedPageBox.now(), isNull);
    await tester.pumpWidget(const SizedBox());
    expect(box.put('20'), isFalse, reason: 'the page is gone');
  });
}
