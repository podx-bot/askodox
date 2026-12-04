import 'package:podx/features/home/domain/chat_result_policy.dart';
import 'package:podx/features/home/domain/own_money_records.dart';
import 'package:flutter_test/flutter_test.dart';

// Owner 2026-12-04 (app audit): with the AI down, the Home "Payments" tile showed the whole English instruction
// block meant for the AI as the answer. Only the facts of ONE result option may ever be quoted to the person.
void main() {
  test('an option context gives only its facts line, never the rules after it', () {
    const ctx = 'Option the user is asking about: Sri Lakshmi Kirana, 1.2 km, ₹40\n'
        'Answer ONLY from these facts. Never invent a price.';
    expect(askodoxOptionFactsOf(ctx), 'Sri Lakshmi Kirana, 1.2 km, ₹40');
    final reply = askodoxOptionReply(askodoxOptionFactsOf(ctx)!, telugu: false);
    expect(reply, isNot(contains('Never invent')));
    expect(reply, isNot(contains('Answer ONLY')));
  });

  test('a compare context gives only the selected option', () {
    const ctx = 'Compare for the user. Selected: Rice 5 kg, ₹320\nOther options shown:\n- Rice 10 kg';
    expect(askodoxOptionFactsOf(ctx), 'Rice 5 kg, ₹320');
  });

  test('AI guidance (money facts, photo, care, sign-off) is never quoted', () {
    expect(askodoxOptionFactsOf(askodoxMoneyFactsGuidance(const [])), isNull);
    expect(askodoxOptionFactsOf('The person attached a photo. Describe it.'), isNull);
    expect(askodoxOptionFactsOf(null), isNull);
  });
}
