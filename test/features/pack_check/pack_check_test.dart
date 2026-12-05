import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/pack_check/pack_check.dart';

void main() {
  test('packing photo button only on takeaway / delivery orders being packed (owner 2026-12-05)', () {
    expect(askodoxPackPhotoFits({'kind': 'delivery', 'stage': 'packed'}), isTrue);
    expect(askodoxPackPhotoFits({'kind': 'takeaway', 'stage': 'ready'}), isTrue);
    expect(askodoxPackPhotoFits({'kind': 'dine_in', 'stage': 'ready'}), isFalse);
    expect(askodoxPackPhotoFits({'kind': 'delivery', 'stage': 'out_for_delivery'}), isFalse);
    expect(askodoxPackPhotoFits({'kind': 'delivery', 'stage': 'placed'}), isFalse);
  });

  test('AI words only describe, never decide', () {
    expect(askodoxPackWord('issue', true), contains('చూడండి'));
    expect(askodoxPackWord('looks_ok', false), contains('fine'));
    expect(askodoxPackWord('', false), contains('Photo from the shop'));
  });
}
