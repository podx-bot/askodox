import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/product_check/product_check.dart';

void main() {
  test('product check words never claim genuine / fake (owner 2026-12-05)', () {
    for (final v in ['looks_ok', 'doubt', 'unclear']) {
      for (final te in [true, false]) {
        final w = askodoxProductCheckVerdict(v, te).toLowerCase();
        expect(w.contains('genuine') || w.contains('fake') || w.contains('నకిలీ'), isFalse);
      }
    }
    expect(askodoxProductCheckKinds, ['front', 'back', 'barcode']);
    expect(askodoxProductCheckName('seal', false), 'Seal intact');
  });
}
