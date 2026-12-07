import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/reel_machine/reel_logic.dart';

void main() {
  const ready = <String, Object?>{
    'id': 'r1',
    'kind': 'scheduled',
    'state': 'ready',
    'version': 1,
    'topic': 'నాటు కోడి',
    'redo_left': 3,
    'has_video': true,
    'caption': 'Sri Lakshmi askodox.com/s/sri',
    'yes_label': {'te': 'అవును (ఉచితం, ఈ నెల 3 మిగిలాయి)', 'en': 'Yes (free, 3 left this month)'},
    'say': {'te': 'ఈరోజు రీల్ రెడీ.', 'en': 'Today\'s reel is ready.'},
    'chips': ['వేరే వస్తువు', 'మాటలు తక్కువ'],
  };

  test('routes and API: a shop (owner) or the person', () {
    expect(askodoxReelBase('B1'), '/api/pos/businesses/B1/reels');
    expect(askodoxReelBase(null), '/api/me/reels');
    expect(askodoxReelRoute('B1'), '/pos/B1/reels');
    expect(askodoxReelRoute(''), '/me/reels');
  });

  test('every state shows only its own answers', () {
    final card = AskodoxReelCard.from(ready)!;
    expect(askodoxReelButtons(card), ['yes', 'no', 'stop']);
    expect(askodoxReelButtons(AskodoxReelCard.from({...ready, 'redo_left': 0})!), ['yes', 'stop'],
        reason: 'no more changes today: keep it or stop');
    expect(askodoxReelButtons(AskodoxReelCard.from({...ready, 'state': 'making'})!), isEmpty);
    expect(askodoxReelButtons(AskodoxReelCard.from({...ready, 'state': 'approved'})!), ['share']);
    expect(askodoxReelButtons(AskodoxReelCard.from({...ready, 'state': 'failed'})!), ['retry', 'stop']);
    expect(AskodoxReelCard.from({...ready, 'kind': 'festival'})!.extra, isTrue);
    expect(AskodoxReelCard.from(const {'state': 'ready'}), isNull, reason: 'a card without an id is not shown');
  });

  test('the server words follow the screen language, English when missing', () {
    final card = AskodoxReelCard.from(ready)!;
    expect(askodoxReelPick(card.yesLabel, 'te'), 'అవును (ఉచితం, ఈ నెల 3 మిగిలాయి)');
    expect(askodoxReelPick(card.yesLabel, 'ta'), 'Yes (free, 3 left this month)');
    expect(askodoxReelPick('plain', 'te'), 'plain');
    expect(askodoxReelPick(null, 'te'), '');
  });

  test('setup goes back to the server exactly as shown', () {
    final setup = AskodoxReelSetup.from({
      'often': 'weekly',
      'hour': 8,
      'language': 'en',
      'voice': false,
      'festivals': false,
      'topics': ['Fresh chicken', ''],
      'cost': {'line': 'Free right now.'},
      'needs_photo': true,
    }, 'en')!;
    expect(setup.cost, 'Free right now.');
    expect(setup.needsPhoto, isTrue);
    expect(setup.body(), {
      'often': 'weekly',
      'hour': 8,
      'language': 'en',
      'voice': false,
      'festivals': false,
      'triggers': true,
      'topics': ['Fresh chicken'],
    });
    expect(askodoxReelScheduleLine('daily', 7, 'te', true, true), 'రోజూ ఉదయం 7 కి · తెలుగు · మాటతో');
    expect(askodoxReelScheduleLine('weekly', 8, 'hi', false, false), 'Every Monday at 8 am · Hindi · no voice');
  });

  test('yes / no / stop words on the bottom bar', () {
    expect(askodoxReelChoiceOf('అవును'), 'yes');
    expect(askodoxReelChoiceOf(' OK. '), 'yes');
    expect(askodoxReelChoiceOf('కాదు'), 'no');
    expect(askodoxReelChoiceOf('ఆపు'), 'stop');
    expect(askodoxReelChoiceOf('వేరే product చూపించు'), '', reason: 'other words = what to change');
  });

  test('problems in plain words', () {
    expect(askodoxReelProblem(402, '', true), contains('recharge'));
    expect(askodoxReelProblem(409, 'redo_limit', false), contains('three times'));
    expect(askodoxReelProblem(403, '', false), contains('owner'));
    expect(askodoxReelShareTargets.map((t) => t.$1), ['whatsapp', 'instagram', 'youtube']);
  });
}
