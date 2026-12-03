import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/home/domain/make_intent.dart';
import 'package:podx/features/home/presentation/chat_calc_card.dart';

/// Owner phone test 2026-12-03 21:57: a poster ask with prices became a ₹6,88,400 saved bill + a shop menu card.
void main() {
  final cases = ((jsonDecode(File('test/fixtures/make_intent_cases.json').readAsStringSync()) as Map)['cases'] as List)
      .cast<Map<String, dynamic>>();

  test('same answers as the backend twin (make_intent.py) for every fixture case', () {
    expect(cases.length, greaterThanOrEqualTo(15));
    for (final c in cases) {
      final text = c['text'] as String;
      expect(askodoxAsksVisual(text), c['visual'], reason: text);
      expect(askodoxWantsCreation(text), c['creation'], reason: text);
    }
  });

  test('(1) poster / photo / design words never go to the quick bill, even with a bill waiting', () {
    const poster =
        'Murali Manohar Mutton Chicken Shop కి ఈ రోజు ధరల పోస్టర్ తయారు చేయి: చికెన్ ₹220 kg, మటన్ ₹800 kg';
    expect(askodoxLooksLikeCalc(poster), isFalse);
    expect(askodoxLooksLikeCalc(poster, pending: true), isFalse);
    expect(askodoxLooksLikeCalc('make a poster: chicken 220, mutton 800'), isFalse);
    expect(askodoxLooksLikeCalc('चिकन ₹220 किलो, मटन ₹800 किलो का पोस्टर बनाओ'), isFalse);
    expect(askodoxLooksLikeCalc('బిల్లు తయారు చేయి: చికెన్ 2 కేజీ 440'), isTrue, reason: 'a bill asked with తయారు');
  });

  test('(3) yes / no to "save చేయనా?" goes back to the waiting bill only', () {
    for (final w in ['సరే', 'సేవ్', 'yes', 'ok', 'వద్దు', 'no', 'हाँ']) {
      expect(askodoxLooksLikeCalc(w, pending: true), isTrue, reason: w);
      expect(askodoxLooksLikeCalc(w), isFalse, reason: w);
    }
    expect(askodoxLooksLikeCalc('సరే, రేపు మాట్లాడదాం', pending: true), isFalse);
  });
}
