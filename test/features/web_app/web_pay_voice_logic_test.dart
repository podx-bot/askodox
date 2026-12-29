import 'package:podx/features/web_app/web_bridge.dart';
import 'package:podx/features/web_app/web_pay_voice_logic.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _e(String id, {int paise = 25000}) => {
      'id': id,
      'amount_paise': paise,
      'announcement': {'te': 'ASKODOX లో $id', 'en': 'ASKODOX $id'},
    };

void main() {
  test('payments from before Voice on are never spoken; new ones are, oldest first', () {
    final t = AskodoxWebPayVoiceTracker();
    expect(t.fresh([_e('b'), _e('a')]), isEmpty);
    expect(t.primed, isTrue);
    final now = t.fresh([_e('d'), _e('c'), _e('b'), _e('a')]);
    expect(now.map((e) => e['id']), ['c', 'd']);
    expect(t.fresh([_e('d'), _e('c'), _e('b')]), isEmpty, reason: 'each payment is spoken once');
  });

  test('a burst speaks the newest three only', () {
    final t = AskodoxWebPayVoiceTracker()..fresh(const []);
    final now = t.fresh([for (final id in ['f', 'e', 'd', 'c', 'b']) _e(id)]);
    expect(now.map((e) => e['id']), ['d', 'e', 'f']);
  });

  test('reset starts listening again without speaking old payments', () {
    final t = AskodoxWebPayVoiceTracker()..fresh(const []);
    t.fresh([_e('a')]);
    t.reset();
    expect(t.fresh([_e('b'), _e('a')]), isEmpty);
  });

  test('the server sentence in the screen language, then Telugu, then English', () {
    expect(askodoxWebPayVoiceText(_e('x'), 'en'), 'ASKODOX x');
    expect(askodoxWebPayVoiceText(_e('x'), 'hi'), 'ASKODOX లో x');
    expect(askodoxWebPayVoiceText({'id': 'y'}, 'te'), '');
  });

  test('amount as people say it', () {
    expect(askodoxWebPayVoiceAmount(_e('x', paise: 25000)), '₹250');
    expect(askodoxWebPayVoiceAmount(_e('x', paise: 25050)), '₹250.50');
    expect(askodoxWebPayVoiceAmount({'id': 'z'}), '');
  });

  test('outside a browser the web pieces do nothing', () async {
    expect(askodoxWebIsIos(), isFalse);
    expect(askodoxWebIsStandalone(), isFalse);
    expect(await askodoxWebKeepScreenOn(), isFalse);
    expect(await askodoxWebUnlockSound(), isFalse);
  });
}
