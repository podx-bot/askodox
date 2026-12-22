import 'package:flutter_test/flutter_test.dart';
import 'package:podx/features/agents/agent_pages.dart';
import 'package:podx/features/money_home/money_home_pages.dart';

/// Owner 2026-12-22: one setup, never two places for one page, and no page lost.
void main() {
  List<String> homes(bool seller) => [
        for (final a in askodoxAgentsFor(seller: seller))
          for (final s in askodoxAgentSections(a.id, seller: seller)) ...s.pages,
        ...(seller ? askodoxSellerSetupIds : askodoxBuyerSetupIds),
      ];

  test('every Me page has exactly one home', () {
    final got = homes(false);
    expect(got.toSet().length, got.length, reason: 'a page has two homes: $got');
    expect(got.toSet(), {for (final p in askodoxBuyerPages) p.id, for (final p in askodoxAgentExtraPages()) p.id});
  });

  test('every My Business page has exactly one home', () {
    final got = homes(true);
    expect(got.toSet().length, got.length, reason: 'a page has two homes: $got');
    expect(got.toSet(), {
      ...askodoxSellerPageIds,
      's.voice', // added after the list: it opens a sheet, not a page
      for (final p in askodoxAgentExtraPages(shop: 'x', rechargeWork: true)) p.id,
    });
  });

  test('an agent shows only what this person has, and no empty heading', () {
    final have = [for (final p in askodoxBuyerPages) if (p.id == 'b.bills') p];
    final view = askodoxAgentView('money', have, seller: false);
    expect(view.length, 1);
    expect([for (final p in view.single.$2) p.id], ['b.bills']);
    expect(askodoxAgentView('orders', have, seller: false), isEmpty);
    expect(askodoxAgentById('shop', seller: false).id, askodoxAutoAgent, reason: 'an agent the side does not have = Auto');
  });
}
