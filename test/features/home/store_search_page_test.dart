import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/home/presentation/askodox_primary_home_screen.dart';

void main() {
  test('a store search page is told apart from one product page', () {
    expect(askodoxIsStoreSearchPage('https://www.amazon.in/Second-Hand-Cctv-Camera/s?k=Second+Hand+Cctv+Camera'), isTrue);
    expect(askodoxIsStoreSearchPage('https://www.flipkart.com/search?q=cctv'), isTrue);
    expect(askodoxIsStoreSearchPage('https://www.amazon.in/CP-PLUS-Camera/dp/B0ABCDE123'), isFalse);
    expect(askodoxIsStoreSearchPage('https://www.flipkart.com/cp-plus-camera/p/itm123'), isFalse);
    expect(askodoxIsStoreSearchPage(''), isFalse);
  });
}
