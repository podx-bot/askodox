import 'package:podx/features/money_home/shop_setup_card.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every kind gets the three free shop tools; only a hotel adds tables & kitchen', () {
    for (final (kind, _, _, _) in askodoxShopKinds) {
      final ids = [for (final i in askodoxShopKitItems(kind)) i.$1];
      expect(ids.take(3), ['bill', 'dues', 'sound'], reason: kind);
      expect(ids.contains('tables'), kind == 'restaurant', reason: kind);
    }
  });
}
