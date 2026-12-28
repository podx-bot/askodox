import 'package:flutter_test/flutter_test.dart';
import 'package:podx/config/theme/askodox_letter_size.dart';
import 'package:podx/config/theme/askodox_look.dart';
import 'package:podx/features/history/calm_words.dart';
import 'package:podx/features/pos/domain/pos_money.dart';
import 'package:flutter/widgets.dart';

void main() {
  final now = DateTime(2026, 12, 28, 19);
  String te(String s, {bool bills = true}) => askodoxCalmWords(s, true, now: now, bills: bills);

  test('dates and months are said in words', () {
    expect(te('2026-12-28'), 'ఈ రోజు');
    expect(te('2026-12-27 09:24'), 'నిన్న ఉదయం 9:24');
    expect(te('Ravi · 2025-03-05'), 'Ravi · 5 మార్చి 2025');
    expect(te('2026-12'), 'డిసెంబర్ 2026');
    expect(askodoxCalmWords('2026-12-28 09:24', false, now: now), 'Today 9:24 AM');
    // A time with a zone is the phone's own time, whatever the zone.
    final at = DateTime.parse('2026-12-28T03:54:00Z').toLocal();
    expect(askodoxCalmWords('2026-12-28T03:54:00Z', false, now: at), contains('Today'));
  });

  test('bill numbers are short; the bill page keeps the full one', () {
    expect(te('INV/2627/000010 · బాకీ ₹25'), 'బిల్లు 10 · బాకీ ₹25');
    expect(te('INV/2627/000010', bills: false), 'INV/2627/000010');
    expect(te('received (cash)'), 'డబ్బు వచ్చింది · క్యాష్');
    expect(te('bill INV/2627/000007 (upi)'), 'బిల్లు 7 డబ్బు వచ్చింది · UPI');
  });

  test('what is no date stays: phone numbers, amounts, codes, wrong months', () {
    for (final s in ['9876543210', '₹1,250.50', '2026-13-40', '2026-19', 'GST 22-AAAA', 'చికెన్ 2 కిలోలు', '1234-12-345678']) {
      expect(te(s), s);
    }
  });

  test('little pictures leave a line, its words and ticks stay', () {
    expect(askodoxNoPictures('బిల్లు 7 · 🖨 ప్రింట్ కాలేదు'), 'బిల్లు 7 · ప్రింట్ కాలేదు');
    expect(askodoxNoPictures('⚠️ తక్కువ ✓ ✎ ₹120'), 'తక్కువ ✓ ✎ ₹120');
    expect(askodoxNoPictures('పేరు లేదు'), 'పేరు లేదు');
    expect(askodoxNoPictures('★ 4.5 · ⭐ 12'), '★ 4.5 · ⭐ 12', reason: 'rating stars say something');
    expect(askodoxNoPictures('👨‍👩‍👧 ఇల్లు'), 'ఇల్లు');
    expect(askodoxNoPictures('క్‌ష'), 'క్‌ష');
  });

  test('a time span is never read as a time zone', () {
    final now = DateTime(2026, 12, 28, 12);
    expect(askodoxCalmWords('2026-12-28 09:24-10:30', true, now: now), 'ఈ రోజు 09:24-10:30');
  });

  test('small letters are lifted, big ones and tiny marks stay, and the phone\'s own size still counts', () {
    const plain = AskodoxLetterScaler(TextScaler.noScaling);
    expect(plain.scale(12), greaterThanOrEqualTo(14));
    expect(plain.scale(13), greaterThan(plain.scale(12)));
    expect(plain.scale(16), 16);
    expect(plain.scale(26), 26);
    expect(plain.scale(8), 8);
    expect(const AskodoxLetterScaler(TextScaler.linear(1.3)).scale(20), closeTo(26, .01));
    for (var s = 9.0; s < 20; s += .5) {
      expect(plain.scale(s + .5), greaterThanOrEqualTo(plain.scale(s)), reason: 'a bigger letter is never drawn smaller');
    }
  });

  test('a whole rupee loses its ".00" in the new look only, and never on a paper', () {
    addTearDown(() => AskodoxLook.setFresh(false));
    AskodoxLook.setFresh(false);
    expect(askodoxPaise(12000), '₹120.00');
    AskodoxLook.setFresh(true);
    expect(askodoxPaise(12000), '₹120');
    expect(askodoxPaise(12050), '₹120.50');
    expect(askodoxPaise(12000, symbol: false), '120.00');
  });
}
