import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/money_home/launcher_layout.dart';
import 'package:podx/features/money_home/money_home_pages.dart';

// Owner 2026-12-18: pages that only opened from another page's menu now stand on the home grid, in their step group.
void main() {
  test('buyer: my measurements, my posts and shop advances have tiles in their step groups', () {
    final homes = askodoxStepHomes(askodoxBuyerShippedLayout());
    final ids = {for (final p in askodoxBuyerPages) p.id: p.route};
    expect(ids['b.measures'], '/me/measurements');
    expect(ids['b.myposts'], '/posts/mine');
    expect(ids['b.advances'], '/me/shop-advances');
    expect(homes['b.measures'], 'step.a.me');
    expect(homes['b.myposts'], 'step.a.marketing');
    expect(homes['b.advances'], 'step.a.money');
  });

  test('a saved layout from before gets the new tiles inside their groups', () {
    final shipped = askodoxBuyerShippedLayout();
    const old = AskodoxLaunchLayout([
      AskodoxLaunchEntry.folder('step.a.money', '', ['b.bills', 'b.dues']),
      AskodoxLaunchEntry.folder('step.a.marketing', '', ['b.reels']),
    ]);
    final fitted = old.fitTo(['b.bills', 'b.dues', 'b.reels', 'b.advances', 'b.myposts'], shipped: shipped);
    final groups = {for (final e in fitted.entries) if (e.isFolder) e.folder!: e.children};
    expect(groups['step.a.money'], contains('b.advances'));
    expect(groups['step.a.marketing'], contains('b.myposts'));
  });

  test('seller: the order alerts page is a tile in shop settings, for the owner only', () {
    final homes = askodoxStepHomes(askodoxSellerShippedLayout());
    expect(homes['s.alerts'], 'step.a.orders');
    final owner = askodoxSellerPages('7', {'id': '7', 'my_role': 'owner'});
    final staff = askodoxSellerPages('7', {'id': '7', 'my_role': 'cashier', 'tools': ['sale', 'desk']});
    expect(owner.firstWhere((p) => p.id == 's.alerts').route, '/desk/7/settings');
    expect(staff.any((p) => p.id == 's.alerts'), isFalse);
  });
}
