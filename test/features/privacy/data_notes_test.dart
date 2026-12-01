import 'package:podx/features/privacy/domain/data_notes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every data note has a short English and Telugu line', () {
    expect(askodoxDataNotes.keys, containsAll(['phone', 'location', 'voice', 'chats', 'payments', 'photos']));
    for (final id in askodoxDataNotes.keys) {
      expect(askodoxDataNoteText(id, telugu: false), isNotEmpty);
      expect(askodoxDataNoteText(id, telugu: true), isNotEmpty);
      expect(askodoxDataNoteText(id, telugu: false).length, lessThanOrEqualTo(90));
    }
    expect(askodoxDataNoteText('nope', telugu: true), isEmpty);
  });

  testWidgets('the note shows one line and a Details link', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: AskodoxDataNote('phone', telugu: true))));
    expect(find.byKey(const Key('askodoxDataNote-phone')), findsOneWidget);
    expect(find.text('వివరాలు'), findsOneWidget);
    expect(find.byKey(const Key('askodoxDataNoteMore-phone')), findsOneWidget);
  });
}
