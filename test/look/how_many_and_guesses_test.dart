import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:podx/config/theme/askodox_look.dart';
import 'package:podx/core/i18n/how_many.dart';
import 'package:podx/features/developer/presentation/sync_status_screen.dart';
import 'package:podx/features/smart_tools/domain/smart_tool_catalog.dart';
import 'package:podx/shared/widgets/guess_chips.dart';

/// Owner 2026-12-28 ("grammar, way of talking, pages"): counts said right, no English line on a Telugu page, and a box
/// only the person can fill opens with ready answers.
Future<TextEditingController> _pump(WidgetTester tester, {List<String>? fill, ValueChanged<String>? onPick}) async {
  final box = TextEditingController();
  addTearDown(box.dispose);
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: Column(children: [
        TextField(controller: box),
        AskodoxGuessChips(box: box, te: true, fill: fill, onPick: onPick, guesses: const [('20 లక్షలు', '20 lakh'), ('బేరం లేదు', 'no bargaining')]),
      ]),
    ),
  ));
  return box;
}

void main() {
  test('one bill is one bill', () {
    expect(askodoxHowMany(1, 'బిల్లు', 'బిల్లులు'), '1 బిల్లు');
    expect(askodoxHowMany('1', 'బిల్లు', 'బిల్లులు'), '1 బిల్లు');
    expect(askodoxHowMany(0, 'బిల్లు', 'బిల్లులు'), '0 బిల్లులు');
    expect(askodoxHowMany(12, 'బిల్లు', 'బిల్లులు'), '12 బిల్లులు');
  });

  test('every safety line of a tool has its Telugu words', () {
    for (final t in askodoxSmartTools) {
      final note = t.safetyNote;
      if (note == null) continue;
      expect(askodoxToolNote(note, false), note);
      expect(askodoxToolNote(note, true), matches(RegExp('[\u0C00-\u0C7F]')), reason: t.id);
    }
  });

  test('the net and the time are said in words', () {
    expect(askodoxNetWord('online', true), 'ఉంది');
    expect(askodoxNetWord('reconnecting', true), 'సరిగ్గా లేదు');
    expect(askodoxNetWord(null, false), 'not known');
    expect(askodoxSyncTime(null), isNull);
    expect(askodoxSyncTime(DateTime(2026, 12, 28, 9, 5)), '28/12, 09:05');
  });

  testWidgets('new look: a tap fills the box and the answers go away', (tester) async {
    AskodoxLook.setFresh(true);
    addTearDown(() => AskodoxLook.setFresh(false));
    String? picked;
    final box = await _pump(tester, onPick: (w) => picked = w);
    await tester.tap(find.text('బేరం లేదు'));
    await tester.pump();
    expect(box.text, 'బేరం లేదు');
    expect(picked, 'బేరం లేదు');
    expect(find.byType(ActionChip), findsNothing);
    box.clear();
    await tester.pump();
    expect(find.byType(ActionChip), findsNWidgets(2));
  });

  testWidgets('new look: a number box gets the number', (tester) async {
    AskodoxLook.setFresh(true);
    addTearDown(() => AskodoxLook.setFresh(false));
    final box = await _pump(tester, fill: const ['2000000', '0']);
    await tester.tap(find.text('20 లక్షలు'));
    await tester.pump();
    expect(box.text, '2000000');
  });

  testWidgets('the old look stays as it was', (tester) async {
    await _pump(tester);
    expect(find.byType(ActionChip), findsNothing);
  });
}
