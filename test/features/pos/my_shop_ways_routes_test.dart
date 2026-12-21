import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/pos/domain/shop_page_names.dart';

void main() {
  test('job cards, bookings and monthly members open from the chat (/my-shop/<tool>)', () {
    expect(askodoxShopPagePlace('/my-shop/jobs').page, '/biz/<id>/jobs');
    expect(askodoxShopPagePlace('/my-shop/bookings').page, '/biz/<id>/bookings');
    expect(askodoxShopPagePlace('/my-shop/monthly').page, '/biz/<id>/monthly');
  });
}
