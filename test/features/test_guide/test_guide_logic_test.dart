import 'package:podx/features/test_guide/test_guide_logic.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _scripts() => {
      'version': 't',
      'batches': [
        {
          'id': '1',
          'title_te': 'Batch 1',
          'title_en': 'Batch 1',
          'tests': [
            {
              'no': 1,
              'title_te': 'ఒకటి',
              'title_en': 'One',
              'why_te': 'ఎందుకు',
              'why_en': 'why',
              'steps': [
                {'te': 'స్టెప్ 1', 'en': 'step 1', 'target': 'askodoxHeaderMenu'},
                {'te': 'స్టెప్ 2', 'en': 'step 2'},
              ],
              'expect_te': ['రావాలి'],
              'expect_en': ['should'],
            },
            {
              'no': 2,
              'title_te': 'రెండు',
              'title_en': 'Two',
              'why_te': '',
              'why_en': '',
              'steps': [],
              'expect_te': ['x'],
              'expect_en': ['x'],
            },
          ],
        },
      ],
    };

void main() {
  final batch = AskodoxTestBatch.listFromJson(_scripts()).single;
  AskodoxTestRun fresh() => AskodoxTestRun(
      runId: 'run-1', batch: batch, testerName: 'Sujatha', phoneModel: 'Redmi', android: '14', network: 'Jio');

  test('scripts parse into tests with steps, targets and expected lines', () {
    expect(batch.tests.map((t) => t.no), [1, 2]);
    expect(batch.tests.first.steps.first.target, 'askodoxHeaderMenu');
    expect(batch.tests.first.steps.last.say(true), 'స్టెప్ 2');
    expect(AskodoxTestBatch.listFromJson({'batches': 'bad'}), isEmpty);
  });

  test('intro -> steps -> verdict -> next test, with seconds and notes kept per test', () {
    final start = DateTime(2026, 12, 5, 16);
    var run = AskodoxTestMoves.begin(fresh(), start);
    expect(run.phase, AskodoxTestPhase.steps);
    expect(run.currentStep?.target, 'askodoxHeaderMenu');
    run = AskodoxTestMoves.note(run, '  జవాబు రాలేదు  ', screen: '/', now: start);
    run = AskodoxTestMoves.next(run);
    expect(run.step, 1);
    run = AskodoxTestMoves.next(run);
    expect(run.phase, AskodoxTestPhase.verdict);
    run = AskodoxTestMoves.back(run);
    expect((run.phase, run.step), (AskodoxTestPhase.steps, 1));
    run = AskodoxTestMoves.next(run);
    run = AskodoxTestMoves.verdict(run, 'fail', start.add(const Duration(seconds: 95)));
    final kept = run.results.single;
    expect((kept.no, kept.result, kept.seconds), (1, 'fail', 95));
    expect(kept.notes.single.text, 'జవాబు రాలేదు');
    expect(kept.notes.single.step, 1);
    expect(run.notes, isEmpty);
    expect((run.index, run.phase), (1, AskodoxTestPhase.intro));
  });

  test('a test without steps goes straight to the verdict; the run finishes after the last test', () {
    var run = fresh().copyWith(index: 1);
    run = AskodoxTestMoves.begin(run, DateTime(2026));
    expect(run.phase, AskodoxTestPhase.verdict);
    run = AskodoxTestMoves.verdict(run, 'pass', DateTime(2026));
    expect(run.finished, isTrue);
    expect(run.test, isNull);
    expect(AskodoxTestMoves.verdict(run, 'pass', DateTime(2026)), same(run));
  });

  test('only unknown results are refused; a redone test replaces its old result; sent ones are marked', () {
    var run = AskodoxTestMoves.begin(fresh(), DateTime(2026));
    expect(AskodoxTestMoves.verdict(run, 'maybe', DateTime(2026)), same(run));
    run = AskodoxTestMoves.verdict(run, 'fail', DateTime(2026));
    run = run.copyWith(index: 0);
    run = AskodoxTestMoves.verdict(AskodoxTestMoves.begin(run, DateTime(2026)), 'pass', DateTime(2026, 1, 2));
    expect(run.results.single.result, 'pass');
    expect(run.unsent, hasLength(1));
    run = AskodoxTestMoves.markSent(run, run.unsent);
    expect(run.unsent, isEmpty);
  });

  test('a run survives a save / restore (the sign-in test signs the tester out)', () {
    var run = AskodoxTestMoves.begin(fresh(), DateTime(2026, 12, 5));
    run = AskodoxTestMoves.note(run, 'OTP రాలేదు', screen: '/onboarding', now: DateTime(2026, 12, 5));
    final back = AskodoxTestRun.fromJson(run.toJson(_scripts()))!;
    expect((back.runId, back.phase, back.step, back.testerName), ('run-1', AskodoxTestPhase.steps, 0, 'Sujatha'));
    expect(back.notes.single.screen, '/onboarding');
  });

  test('Android names', () {
    expect(askodoxAndroidName(34), '14');
    expect(askodoxAndroidName(35), '15');
    expect(askodoxAndroidName(null), '');
  });
}
