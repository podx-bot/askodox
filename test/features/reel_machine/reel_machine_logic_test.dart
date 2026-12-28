import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/reel_machine/reel_machine_logic.dart';

void main() {
  // owner 2026-12-20: no ఆపు -- the three answers are అవును / సరిచెయ్యి / కాదు
  test('yes / edit / no come from the first word in Telugu, English and Hindi', () {
    expect(askodoxReelChoiceOf('అవును పంపు'), 'yes');
    expect(askodoxReelChoiceOf('OK'), 'yes');
    expect(askodoxReelChoiceOf('కాదు'), 'no');
    expect(askodoxReelChoiceOf('ఆపు'), 'no'); // heard-word: still heard, it means కాదు
    expect(askodoxReelChoiceOf('stop'), 'no');
    expect(askodoxReelChoiceOf('సరిచెయ్యి'), 'edit');
    expect(askodoxReelChoiceOf('మార్చు రైతా ముందు పెట్టు'), 'edit');
    expect(askodoxReelChoiceOf('Change it'), 'edit');
    expect(askodoxReelChoiceOf('बदलें'), 'edit');
    expect(askodoxReelChoiceOf('नहीं'), 'no');
    expect(askodoxReelChoiceOf('ప్రతి సోమవారం రీల్ చేయి'), '');
    expect(askodoxReelChoiceOf(''), '');
  });

  test('the plan card reads the server answer and saves what the person agreed to', () {
    final card = AskodoxReelCard.from({
      'kind': 'offers',
      'side': 'shop',
      'schedule': {'every': 'weekly', 'time': '18:00', 'day': 0},
      'lang': 'te',
      'words': 'ప్రతి సోమవారం 6 కి ఆఫర్ రీల్',
      'card': {'what': 'ఆఫర్లు ఉన్నవి తో చిన్న రీల్', 'when': 'ప్రతి సోమవారం 18:00 కి', 'how': 'రెడీ.', 'wish': ''},
    })!;
    final save = card.toSave(businessId: 'b1');
    expect(save['kind'], 'offers');
    expect(save['business_id'], 'b1');
    expect(save['make_now'], true);
    expect(card.speech(te: true), contains('అవును'));
    expect(AskodoxReelCard.from({'card': {}}), isNull);
  });

  test('the card carries "now" and the concept: first items with photo and price (tester 2026-12-11)', () {
    final card = AskodoxReelCard.from({
      'kind': 'all_items',
      'side': 'shop',
      'schedule': {'every': 'once', 'date': '2026-12-11', 'time': '09:54'},
      'lang': 'te',
      'now': true,
      'card': {'what': 'మా items అన్నీ (ప్రతిసారి వేరే items) తో చిన్న రీల్', 'when': 'ఇప్పుడే: 2-3 నిమిషాల్లో ఇక్కడే చూడొచ్చు',
          'how': 'ముందు మీరు చూస్తారు.', 'wish': ''},
      'preview': {
        'items': [
          {'id': 'p1', 'line': 'Chicken Biryani — ₹250', 'photo': '/api/pos/shops/b1/photo/product/p1'},
          {'id': 'p2', 'line': 'Raita — ₹30', 'photo': ''},
        ],
        'reason': '',
        'flow': 'సుమారు 30 సెకన్లు: ఒక్కో item ఫోటో, దాని ధర.',
      },
    })!;
    expect(card.now, isTrue);
    expect(card.preview.map((p) => p.line), ['Chicken Biryani — ₹250', 'Raita — ₹30']);
    expect(card.preview.first.photo, '/api/pos/shops/b1/photo/product/p1');
    expect(card.speech(te: true), allOf(contains('Chicken Biryani'), contains('ఇప్పుడే చేస్తాను')));
    final empty = AskodoxReelCard.from({'kind': 'offers', 'preview': {'items': [], 'reason': 'no_offers'}})!;
    expect(empty.preview, isEmpty);
    expect(empty.previewReason, 'no_offers');
  });

  test('a reel that could not be made always says the way out', () {
    for (final reason in ['no_photos', 'no_offers', 'no_sales', 'no_my_photos', 'no_credits', 'paused_quiet', 'odd']) {
      final d = AskodoxReelDraft.from({'id': 'r1', 'status': 'empty', 'reason': reason})!;
      final (line, _) = askodoxReelWayOut(d, te: true, shopId: 'b1');
      expect(line, isNotEmpty);
    }
    final (_, route) = askodoxReelWayOut(AskodoxReelDraft.from({'id': 'r', 'reason': 'no_photos'})!, te: false, shopId: 'b1');
    expect(route, '/desk/b1/menu');
  });

  test('only a ready reel with a video can be answered', () {
    expect(AskodoxReelDraft.from({'id': 'r', 'status': 'ready', 'video_path': '/api/x'})!.ready, isTrue);
    expect(AskodoxReelDraft.from({'id': 'r', 'status': 'ready', 'video_path': ''})!.ready, isFalse);
    expect(askodoxReelIntro(te: true, hasShop: true), contains('అవును'));
  });

  test('a refused yes because a price changed is told apart from other refusals', () {
    expect(askodoxReelPriceChanged(409, "Since this reel was made: Raita price is now Rs 35. Say 'make again' for a reel with today's prices."), isTrue);
    expect(askodoxReelPriceChanged(409, 'This reel is not ready.'), isFalse);
    expect(askodoxReelPriceChanged(410, "today's prices"), isFalse);
  });

  test('ONE on / off switch: ON unless the server says off; the line says what OFF means', () {
    expect(askodoxReelMachineOn(null), isTrue);
    expect(askodoxReelMachineOn(const {'on': true}), isTrue);
    expect(askodoxReelMachineOn(const {'plans': []}), isTrue, reason: 'an older server = ON');
    expect(askodoxReelMachineOn(const {'on': false}), isFalse);
    expect(askodoxReelSwitchLine(on: false, te: false), contains('No reels are made'));
    expect(askodoxReelSwitchLine(on: false, te: true), contains('ప్లాన్‌లు అలాగే ఉంటాయి'));
    expect(askodoxReelSwitchLine(on: true, te: false), contains('your yes'));
  });
}
