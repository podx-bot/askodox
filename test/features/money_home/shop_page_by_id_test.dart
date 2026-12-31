import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/flags/early_access.dart';
import 'package:podx/features/money_home/money_home_pages.dart';
import 'package:podx/features/pos/presentation/pos_shop_tool_screen.dart';
import 'package:podx/services/in_app_assistant_service.dart' show AskodoxAppAction;

/// Owner 2026-12-31, his phone: "item page ki taruvu" got the taps to the page. The chat opens every page of the shop by its id.
void main() {
  test('every page of the shop side opens by its id, in this shop', () {
    for (final id in askodoxSellerPageIds) {
      expect(AskodoxAppAction.fromJson({'key': 'open', 'route': '/my-shop/$id', 'label': id})?.route, '/my-shop/$id',
          reason: 'the app must take the address the server sends');
      final route = askodoxShopToolRoute(id, 'A1');
      expect(route, contains('A1'), reason: id);
      expect(route, isNot(contains('<id>')), reason: id);
      expect(route, isNot('/pos/A1'), reason: '$id has no page of its own');
      expect(askodoxEarlyAccessSoon('/my-shop/$id'), isFalse, reason: 'the page itself is asked, not the way to it');
    }
    expect(askodoxShopToolRoute('s.menu', 'A1'), '/biz/A1/menu', reason: 'what the Items list button opens');
    expect(askodoxShopToolRoute('dues', 'A1'), '/pos/A1/dues');
    expect(askodoxShopToolRoute('s.nothing', 'A1'), '/pos/A1');
  });
}
