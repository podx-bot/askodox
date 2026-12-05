import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/returns/returns_screens.dart';

void main() {
  test('return status words for both sides (owner 2026-12-05)', () {
    expect(askodoxReturnStatus('asked', true), 'షాపు నిర్ణయం కోసం');
    expect(askodoxReturnStatus('refunded', false), 'Refunded');
    expect(askodoxReturnStatus('pickup', false), 'Pickup on the way');
    expect(askodoxReturnStatus('odd', false), 'odd');
  });

  test('photo look words: a doubt only asks the owner to check, never a no', () {
    expect(askodoxReturnPhotoWord('matches', false), contains('shows'));
    expect(askodoxReturnPhotoWord('not_seen', true), contains('మీరు చూడండి'));
    expect(askodoxReturnPhotoWord('', true), '');
    expect(askodoxReturnPhotoMax, 3);
  });
}
