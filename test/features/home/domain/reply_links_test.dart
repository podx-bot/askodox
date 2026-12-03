import 'package:podx/features/home/domain/reply_links.dart';
import 'package:podx/features/matching/data/universal_match_repository.dart';
import 'package:flutter_test/flutter_test.dart';

const _flipkart = UniversalMatch(
    id: 'f1', title: 'Ray-Ban Meta Smart Glasses Online in India', source: 'online',
    destinationUrl: 'https://www.flipkart.com/ray-ban-meta/p/itm1');
const _flipkart2 = UniversalMatch(
    id: 'f2', title: 'Ray-Ban Meta Wayfarer', source: 'online', destinationUrl: 'https://www.flipkart.com/x/p/itm2');
const _amazon = UniversalMatch(
    id: 'a1', title: 'Smart glasses deals', source: 'online', destinationUrl: 'https://www.amazon.in/dp/B0X');
const _shop = UniversalMatch(id: 's1', title: 'Sri Lakshmi Opticals', source: 'local');

void main() {
  test('store names come from the link', () {
    expect(askodoxReplyLinkLabel(_flipkart), 'Flipkart');
    expect(askodoxReplyLinkLabel(_amazon), 'Amazon');
    expect(askodoxReplyLinkLabel(const UniversalMatch(
        id: 'x', title: 't', destinationUrl: 'https://shop.example.co.in/a')), 'Example');
  });

  test('a reply that names a shown store gets one chip per store', () {
    const reply = 'Ray-Ban Meta Smart Glasses ( Flipkart లిస్టింగ్ ) గురించి సమాచారం ఇక్కడ ఉంది';
    final links = askodoxReplyLinks(reply, const [_flipkart, _flipkart2, _amazon, _shop]);
    expect(links.map((m) => m.id), ['f1']);
  });

  test('the product name alone is enough, and nothing named = no chip', () {
    expect(askodoxReplyLinks('Ray Ban Meta Wayfarer బాగుంటుంది', const [_amazon, _flipkart2]).map((m) => m.id), ['f2']);
    expect(askodoxReplyLinks('బడ్జెట్ ఎంత?', const [_flipkart, _amazon]), isEmpty);
  });

  test('a row with nothing to open never becomes a chip', () {
    expect(askodoxReplyLinks('Sri Lakshmi Opticals దగ్గర ఉంది', const [_shop]), isEmpty);
  });

  test('at most three chips', () {
    final many = [
      for (final s in ['flipkart.com', 'amazon.in', 'meesho.com', 'croma.com'])
        UniversalMatch(id: s, title: 'glasses', destinationUrl: 'https://www.$s/p'),
    ];
    expect(askodoxReplyLinks('Flipkart, Amazon, Meesho, Croma అన్నిట్లో ఉంది', many), hasLength(3));
  });
}
