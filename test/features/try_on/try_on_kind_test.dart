import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/try_on/try_on_kind.dart';

/// Tester 2026-12-11: the try-on hanger showed on every result card with a photo (even "Paracip-650 Tablet").
void main() {
  test('things a person wears get "on me"', () {
    for (final t in [
      'Kanjivaram silk saree with blouse',
      'Men cotton shirt',
      'Nike running shoes',
      'Leather belt for men',
      'Titan analog watch',
      'Gold plated jhumka earrings',
      'Ray-Ban sunglasses',
      'Ladies handbag',
      'పట్టు చీర',
      'లెదర్ చెప్పులు',
      'బంగారు గాజులు',
      'सूती कुर्ता',
      'चमड़े के जूते',
    ]) {
      expect(askodoxTryOnMode(t), 'on_me', reason: t);
    }
  });

  test('things for a home get "in my home"', () {
    for (final t in ['3 seater fabric sofa', 'Blackout curtains 7 ft', 'Teak wood dining set', 'Queen size mattress',
        '55 inch smart TV', 'చెక్క బీరువా', 'लकड़ी की कुर्सी']) {
      expect(askodoxTryOnMode(t), 'in_home', reason: t);
    }
  });

  test('medicines, food, services and other things get no try-on', () {
    for (final t in [
      'Buy Paracip-650 Tablet online | Uses',
      'Dolo 650 mg strip',
      'Medicine for fever near me',
      'Chicken biryani family pack',
      'AC repair service',
      'iPhone 15 128 GB',
      'Rice 25 kg bag of Sona Masuri', // a bag of rice is food, not a handbag
      'Delivery driver job in Vijayawada',
      'జ్వరం మాత్రలు',
      'ఈ వీడియో తెరవండి',
      '',
    ]) {
      expect(askodoxTryOnMode(t), '', reason: t);
    }
  });
}
