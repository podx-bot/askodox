import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/cash_count/note_check_logic.dart';

void main() {
  test('every step and check has words in both languages', () {
    for (final kind in askodoxNoteCheckKinds) {
      expect(askodoxNoteStepText(kind, true), isNotEmpty);
      expect(askodoxNoteStepText(kind, false), isNotEmpty);
    }
    for (final id in ['thread_window', 'numeral_shift', 'thread_shift', 'watermark', 'thread_line', 'see_through', 'uv_glow']) {
      expect(askodoxNoteCheckName(id, true), isNot(id));
      expect(askodoxNoteCheckName(id, false), isNot(id));
    }
  });

  test('marks and verdicts never call a note genuine or fake', () {
    expect(askodoxNoteStateMark('pass'), '✓');
    expect(askodoxNoteStateMark('fail'), '✗');
    expect(askodoxNoteStateMark('unclear'), '?');
    for (final v in ['looks_ok', 'doubt', 'unclear']) {
      final en = askodoxNoteVerdictText(v, false).toLowerCase();
      expect(en, isNot(contains('genuine')));
      expect(en, isNot(contains('is fake')));
      expect(askodoxNoteVerdictText(v, true), isNotEmpty);
    }
    expect(askodoxNoteVerdictText('looks_ok', false), contains('cannot confirm'));
  });
}
