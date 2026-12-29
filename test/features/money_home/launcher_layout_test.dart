import 'package:flutter_test/flutter_test.dart';
import 'package:podx/core/flags/askodox_release_phase.dart';
import 'package:podx/features/money_home/launcher_layout.dart';
import 'package:podx/features/money_home/money_home_pages.dart';
import 'package:podx/features/money_home/payment_voice_sheet.dart';

List<String> ids(AskodoxLaunchLayout l) => [for (final e in l.entries) e.id];

void main() {
  const base = AskodoxLaunchLayout([
    AskodoxLaunchEntry.page('a'),
    AskodoxLaunchEntry.page('b'),
    AskodoxLaunchEntry.folder('f1', 'Mine', ['c', 'd']),
    AskodoxLaunchEntry.page('e'),
  ]);

  group('the person\'s own screen (phone style)', () {
    test('drop a page on a page = a new folder where the target was; on a folder = into it', () {
      final made = base.combine('e', 'a', newFolderId: 'n1', name: 'New');
      expect(ids(made), ['f:n1', 'b', 'f:f1']);
      expect(made.entry('f:n1')!.children, ['a', 'e']);
      final into = base.combine('b', 'f:f1', newFolderId: 'x', name: 'x');
      expect(into.entry('f:f1')!.children, ['c', 'd', 'b']);
      expect(ids(into), ['a', 'f:f1', 'e']);
    });

    test('owner 2026-11-23: a page dropped on a page takes THAT place, the rest shift -- never a group', () {
      // From behind to the front: it sits where the target stood, the target moves one on.
      expect(ids(base.placeAt('e', 'b')), ['a', 'e', 'b', 'f:f1']);
      // From the front to further on: it still lands exactly in the target's place.
      expect(ids(base.placeAt('a', 'e')), ['b', 'f:f1', 'e', 'a']);
      expect(ids(base.placeAt('a', 'b')), ['b', 'a', 'f:f1', 'e']);
      // A folder moves the same way; nothing is ever grouped and nothing is lost.
      final l = base.placeAt('f:f1', 'a');
      expect(ids(l), ['f:f1', 'a', 'b', 'e']);
      for (final x in [base.placeAt('e', 'a'), base.placeAt('a', 'e'), l]) {
        expect(x.entries.where((e) => e.isFolder).length, 1);
        expect(x.placed.toSet(), base.placed.toSet());
      }
      expect(ids(base.placeAt('a', 'a')), ids(base));
      expect(ids(base.placeAt('zz', 'a')), ids(base));
      expect(ids(base.placeAt('a', 'zz')), ids(base));
    });

    test('a folder is never put inside a folder (it moves next to it)', () {
      final l = base.combine('f:f1', 'a', newFolderId: 'x', name: 'x');
      expect(ids(l), ['f:f1', 'a', 'b', 'e']);
      expect(l.entries.where((e) => e.isFolder).length, 1);
    });

    test('move, take out (a one-page folder dissolves), add to folder, new folder, rename', () {
      expect(ids(base.move('e', 0)), ['e', 'a', 'b', 'f:f1']);
      final out = base.takeOut('c');
      expect(out.entry('f:f1'), isNull, reason: 'one page left = no folder');
      expect(ids(out), ['a', 'b', 'd', 'c', 'e']);
      final added = base.addToFolder('f1', 'a');
      expect(added.entry('f:f1')!.children, ['c', 'd', 'a']);
      expect(ids(added), ['b', 'f:f1', 'e']);
      final grouped = base.newFolder(['b', 'e'], folderId: 'g', name: 'Two');
      expect(ids(grouped), ['a', 'f:g', 'f:f1']);
      expect(grouped.rename('g', '  Shop  ').entry('f:g')!.name, 'Shop');
      expect(grouped.rename('g', '   ').entry('f:g')!.name, 'Two', reason: 'an empty name keeps the old one');
    });

    test('ungroup, a new place inside a folder, a page from the screen into a folder, retired app folders', () {
      expect(ids(base.ungroup('f1')), ['a', 'b', 'c', 'd', 'e']);
      expect(base.moveInFolder('f1', 'd', 0).entry('f:f1')!.children, ['d', 'c']);
      final into = base.moveInFolder('f1', 'a', 1);
      expect(into.entry('f:f1')!.children, ['c', 'a', 'd']);
      expect(ids(into), ['b', 'f:f1', 'e']);
      expect(ids(base.withoutFolders({'f1', 'nope'})), ['a', 'b', 'c', 'd', 'e']);
      expect(base.withoutFolders({'other'}).entry('f:f1'), isNotNull, reason: "the person's own folders stay");
    });

    test('hide never deletes: hidden pages come back; reset = the shipped screen', () {
      final hid = base.hide('d');
      expect(hid.hidden, {'d'});
      expect(hid.placed.contains('d'), isFalse);
      expect(hid.entry('f:f1'), isNull, reason: 'c is left alone, so the folder becomes c');
      final back = hid.restore('d');
      expect(back.hidden, isEmpty);
      expect(back.placed, containsAll(['a', 'b', 'c', 'd', 'e']));
    });

    test('fitTo: unknown pages skipped, new pages added at the end, hidden stay hidden, each page once', () {
      const messy = AskodoxLaunchLayout([
        AskodoxLaunchEntry.page('a'),
        AskodoxLaunchEntry.page('gone'),
        AskodoxLaunchEntry.folder('f', 'F', ['b', 'gone2', 'a']),
      ], hidden: {'c', 'gone3'});
      final fit = messy.fitTo(['a', 'b', 'c', 'new']);
      expect(ids(fit), ['a', 'b', 'new'], reason: 'folder f lost a duplicate and an unknown page -> one page -> dissolved');
      expect(fit.hidden, {'c'});
    });

    test('fitTo: a new page goes right after the page shipped before it, not at the end', () {
      const saved = AskodoxLaunchLayout([
        AskodoxLaunchEntry.page('a'),
        AskodoxLaunchEntry.folder('f', 'F', ['b', 'c']),
        AskodoxLaunchEntry.page('d'),
        AskodoxLaunchEntry.page('e'),
      ]);
      final fit = saved.fitTo(['new0', 'a', 'b', 'c', 'cart', 'd', 'e', 'last']);
      expect(ids(fit), ['new0', 'a', 'f:f', 'cart', 'd', 'e', 'last']);
    });

    test('saved and read back the same; a broken saved text is ignored', () {
      final l = base.hide('e').rename('f1', 'Bills');
      final again = AskodoxLaunchLayout.decode(l.encode())!;
      expect(ids(again), ids(l));
      expect(again.hidden, l.hidden);
      expect(again.entry('f:f1')!.name, 'Bills');
      expect(AskodoxLaunchLayout.decode('not json'), isNull);
      expect(AskodoxLaunchLayout.decode(null), isNull);
    });

    test('screens: the first holds fewer (the card), the rest the full grid, never an empty screen', () {
      final entries = [for (var i = 0; i < 23; i++) AskodoxLaunchEntry.page('p$i')];
      final screens = askodoxLaunchScreens(entries, 8, 12);
      expect([for (final s in screens) s.length], [8, 12, 3]);
      expect(askodoxLaunchScreenStart(2, 8, 12), 20);
      expect(askodoxLaunchScreens(const [], 8, 12).length, 1);
    });
  });

  group('the shipped screens', () {
    test('Buyer: every shipped page exists, ids unique, keys kept for the registry', () {
      final known = {for (final p in askodoxBuyerPages) p.id};
      expect(known.length, askodoxBuyerPages.length);
      expect(askodoxBuyerShippedLayout().placed, known, reason: 'every Buyer page is on the shipped screen');
      expect(askodoxBuyerPages.map((p) => p.keyName), containsAll(['askodoxShoppingOrderCode', 'askodoxShoppingFollowing']));
      // Buyer pages never open a shop's tools.
      expect(askodoxBuyerPages.where((p) => (p.route ?? '').contains('/biz/') || (p.route ?? '').startsWith('/pos/')), isEmpty);
    });

    test('Seller: a hotel gets tables + kitchen, a kirana does not; staff see only what their role allows', () {
      final hotel = askodoxSellerPages('h1', {'role': 'owner', 'template': 'restaurant'}).map((p) => p.id).toSet();
      final kirana = askodoxSellerPages('k1', {'role': 'owner', 'template': 'kirana'}).map((p) => p.id).toSet();
      expect(hotel, containsAll(['s.tables', 's.kitchen', 's.voice', 's.bill']));
      expect(kirana.contains('s.tables'), isFalse);
      expect(kirana.contains('s.kitchen'), isFalse);
      final staff = askodoxSellerPages('k1', {'my_role': 'cashier', 'template': 'kirana', 'permissions': ['sell']})
          .map((p) => p.id)
          .toSet();
      expect(staff, contains('s.bill'));
      expect(staff.contains('s.reports'), isFalse);
      expect(staff.contains('s.details'), isFalse);
      // Every Seller page opens THIS shop's own screen.
      for (final p in askodoxSellerPages('k1', {'role': 'owner', 'template': 'kirana'})) {
        // owner 2026-11-23: the shop's accounts page is the accounts card for THIS shop (?shop=k1)
        if (p.route != null && (p.route!.contains('/k1') || p.route!.contains('shop=k1'))) continue;
        expect(p.route == null || p.route == '/me/payment-methods' || p.route!.startsWith('/me/business/k1'), isTrue,
            reason: '${p.id} -> ${p.route}');
      }
      final shipped = askodoxSellerShippedLayout().placed;
      final all = askodoxSellerPages('h1', {'role': 'owner', 'template': 'restaurant'}).map((p) => p.id).toSet();
      expect(all.difference(shipped), isEmpty, reason: 'every Seller page has a place on the shipped screen');
    });
  });

  group('Items = one tile (owner 2026-11-26)', () {
    test('Add an item + Stock & barcodes live inside Items; a person without the Items list keeps theirs', () {
      final owner = askodoxSellerPages('k1', {'role': 'owner', 'template': 'kirana'}).map((p) => p.id).toSet();
      expect(owner, contains('s.menu'));
      expect(owner.contains('s.additem'), isFalse);
      expect(owner.contains('s.stock'), isFalse);
      final stockOnly = askodoxSellerPages('k1', {'my_role': 'cashier', 'template': 'kirana', 'tools': ['stock']})
          .map((p) => p.id)
          .toSet();
      expect(stockOnly, contains('s.stock'));
      expect(stockOnly.contains('s.menu'), isFalse);
    });
  });

  group('owner AND employee (owner 2026-11-22)', () {
    test('owner 2026-12-22: the side page is the seven agents + manager; the Money tab stays page by page', () {
      final seller = askodoxSellerShippedLayout();
      final buyer = askodoxBuyerShippedLayout();
      for (final l in [seller, buyer]) {
        for (final e in l.entries) {
          expect(e.isFolder, isTrue, reason: '${e.id}: no page stands alone, every page is a skill of an agent');
          expect(e.folder, startsWith('step.a.'));
          expect(askodoxLaunchFolderNames.containsKey(e.folder), isTrue, reason: '${e.folder} has a name in both languages');
        }
        final all = [for (final e in l.entries) ...e.pages];
        expect(all.toSet().length, all.length, reason: 'every page sits in ONE agent only');
      }
      expect(seller.entries.length, 7);
      expect(buyer.entries.length, 7);
      expect(seller.entry('f:step.a.shop')!.children.take(3), ['s.bill', 's.counter', 's.history'],
          reason: 'owner 2026-12-16: bill, counter bill, bill history first');
      expect(seller.placed.intersection({'s.agents', 's.orderalerts'}), isEmpty);
      for (final seller in [false, true]) {
        expect(askodoxShippedLayout(seller: seller, side: false).entries.where((e) => e.isFolder), isEmpty,
            reason: 'the Money tab is short and money-only');
      }
      expect(seller.entry('f:step.a.camera')!.children, ['s.camera'],
          reason: 'owner 2026-12-25: one camera page, never seven camera buttons');
    });

    test('owner 2026-12-29: no way to ASKODOX\'s own plans until the server shows them; a shop\'s monthly plans stay', () {
      Set<String> ids() => {for (final p in askodoxSellerPages('k1', {'role': 'owner', 'template': 'kirana'})) p.id};
      expect(askodoxPlansShown, isFalse, reason: 'hidden is the start');
      expect(ids().contains('s.plans'), isFalse);
      for (final route in ['/pos/k1/plans', '/my-shop/plans', '/pos/k1/plans?from=push']) {
        expect(askodoxRouteShownNow(route), isFalse, reason: route);
      }
      expect(askodoxRouteShownNow('/pos/k1/monthly'), isTrue);
      askodoxPlansShown = true;
      addTearDown(() => askodoxPlansShown = false);
      expect(ids().contains('s.plans'), isTrue);
      expect(askodoxRouteShownNow('/pos/k1/plans'), isTrue);
    });

    test('owner 2026-12-18: pages that only opened from inside other pages have a tile now, gated like the server', () {
      askodoxPlansShown = true; // as from April
      addTearDown(() => askodoxPlansShown = false);
      final owner = {for (final p in askodoxSellerPages('k1', {'role': 'owner', 'template': 'kirana'})) p.id: p};
      for (final (id, route) in [
        ('s.collect', '/pos/k1/collect'),
        ('s.history', '/biz/k1/money/history'),
        ('s.prices', '/pos/k1/prices'),
        ('s.expiry', '/pos/k1/stock-report'),
        ('s.purchaseorders', '/pos/k1/purchase-orders'),
        ('s.camera', '/pos/k1/camera'),
        ('s.split', '/biz/k1/staff/split'),
        ('s.brief', '/pos/k1/brief'),
        ('s.noticed', '/pos/k1/automations'),
        ('s.advance', '/pos/k1/advance'),
        ('s.plans', '/pos/k1/plans'),
      ]) {
        expect(owner[id]?.route, route, reason: id);
      }
      // A cashier with only "sell" sees none of the owner's pages; the owner's ticks bring each one.
      final cashier = {
        for (final p in askodoxSellerPages('k1', {'my_role': 'cashier', 'template': 'kirana', 'permissions': ['sell']})) p.id
      };
      expect(cashier.intersection({'s.prices', 's.brief', 's.noticed', 's.plans', 's.advance'}),
          isEmpty);
      final ticked = {
        for (final p in askodoxSellerPages('k1', {
          'my_role': 'cashier',
          'template': 'kirana',
          'tools': ['collect', 'camerawork', 'bills']
        }))
          p.id
      };
      expect(ticked, containsAll(['s.collect', 's.camera', 's.history']));
      expect(ticked.contains('s.prices'), isFalse);
      // Owner 2026-12-26: "Bills" and "Bill history" opened the same card. Everyone who had "Bills" (the `bills` tick, or a
      // role that may return / cancel) has "Bill history", and there is one button.
      for (final shop in [
        {'role': 'owner'},
        {'my_role': 'waiter', 'tools': ['bills']},
        {'my_role': 'manager', 'permissions': ['return']},
        {'my_role': 'manager', 'permissions': ['cancel']},
      ]) {
        final seen = [for (final p in askodoxSellerPages('k1', {...shop, 'template': 'kirana'})) p.id];
        expect(seen.where((id) => id == 's.history'), hasLength(1), reason: '$shop');
        expect(seen, isNot(contains('s.bills')), reason: '$shop');
      }
      // Two pages never share one id (the hospital entrance tab and the shop-phone attendance used to).
      final ids = [for (final p in askodoxSellerPages('h1', {'role': 'owner', 'template': 'hospital'})) p.id];
      expect(ids.toSet().length, ids.length);
    });

    test('owner 2026-12-22: a screen saved before the agents takes them once; own folders and hidden pages stay', () {
      const old = AskodoxLaunchLayout([
        AskodoxLaunchEntry.page('s.day'),
        AskodoxLaunchEntry.page('s.bill'),
        AskodoxLaunchEntry.folder('u1', 'Mine', ['s.dues', 's.link']),
        AskodoxLaunchEntry.folder('step.sell', '', ['s.collect', 's.gst']),
        AskodoxLaunchEntry.page('s.mystery'),
      ], hidden: {'s.qr'}, version: 2);
      final shipped = askodoxSellerShippedLayout();
      final got = old.adoptSteps(shipped).fitTo(
          ['s.bill', 's.day', 's.dues', 's.link', 's.collect', 's.gst', 's.qr', 's.voice', 's.mystery'],
          shipped: shipped);
      expect(ids(got), ['f:u1', 's.bill', 'f:step.a.money', 's.mystery']);
      expect(got.entry('f:u1')!.children, ['s.dues', 's.link'], reason: "the person's own folder stays as made");
      expect(got.entry('f:step.a.money')!.children, ['s.voice', 's.collect', 's.day', 's.gst']);
      expect(got.hidden, {'s.qr'});
      // Saved again it is version 3, and is never regrouped after the person's own moves.
      final again = AskodoxLaunchLayout.decode(got.takeOut('s.day').encode())!;
      expect(again.version, 3);
      expect(ids(again.adoptSteps(shipped)), ids(again), reason: 'no regroup after the person moved things');
      expect(AskodoxLaunchLayout.decode('{"entries": []}')!.version, 1);
    });

    test('a new page joins its agent; a lone page of an agent is regrouped with it', () {
      final shipped = askodoxSellerShippedLayout();
      const saved = AskodoxLaunchLayout([
        AskodoxLaunchEntry.folder('step.a.shop', '', ['s.bill', 's.menu', 's.stock']),
        AskodoxLaunchEntry.page('s.collect'),
      ]);
      final got = saved.fitTo(['s.bill', 's.menu', 's.prices', 's.stock', 's.collect', 's.dues'], shipped: shipped);
      expect(got.entry('f:step.a.shop')!.children, ['s.bill', 's.menu', 's.prices', 's.stock']);
      expect(got.entry('f:step.a.money')!.children, ['s.collect', 's.dues']);
      expect(got.placed.length, 6);
      expect(saved.fitTo(['s.bill', 's.menu', 's.stock', 's.collect', 's.dues']).entry('f:step.a.money'), isNull);
    });

    test('owner 2026-12-16: bill, counter bill and bill history stand first on the business page, and in Money', () {
      final all = askodoxSellerPages('k1', {'role': 'owner', 'template': 'kirana'});
      for (final section in ['side', 'money']) {
        final ids = [for (final p in askodoxPagesFor(all, section)) p.id];
        expect(ids.take(3), ['s.bill', 's.counter', 's.history'], reason: section);
        expect(ids.toSet().length, ids.length);
      }
    });

    test('the owner runs everything; a staff member sees what the owner gave + their OWN check in / month', () {
      final owner = {for (final p in askodoxSellerPages('k1', {'role': 'owner', 'template': 'kirana'})) p.id: p};
      expect(owner.keys, containsAll(['s.people', 's.salary', 's.kiosk', 's.checkin', 's.voice', 's.qr', 's.details']));
      expect(owner.containsKey('s.mymonth'), isFalse, reason: 'an owner is not paid a salary');
      expect(owner['s.attendance']!.en, "Today's attendance");

      final cashier = {
        for (final p in askodoxSellerPages(
            'k1', {'my_role': 'cashier', 'template': 'kirana', 'tools': ['payalerts', 'sale'], 'permissions': ['view', 'sell']}))
          p.id: p
      };
      expect(cashier.keys, containsAll(['s.bill', 's.counter', 's.voice', 's.checkin', 's.tasks', 's.mymonth']));
      for (final hidden in ['s.reports', 's.people', 's.salary', 's.details', 's.qr', 's.menu', 's.customers', 's.post']) {
        expect(cashier.containsKey(hidden), isFalse, reason: hidden);
      }
      expect(cashier.containsKey('s.attendance'), isFalse, reason: 'their own attendance has one page, not two (owner 2026-12-28)');
      final marks = {
        for (final p in askodoxSellerPages('k1', {'my_role': 'manager', 'template': 'kirana', 'permissions': ['view', 'members']})) p.id: p
      };
      expect(marks['s.attendance']!.en, "Today's attendance");
      expect(cashier['s.mymonth']!.route, '/biz/k1/staff/person/me');

      final noSound = askodoxSellerPages('k1', {'my_role': 'waiter', 'template': 'restaurant', 'tools': ['tables']}).map((p) => p.id);
      expect(noSound, containsAll(['s.tables', 's.checkin']));
      expect(noSound, isNot(contains('s.voice')), reason: 'the owner did not give "Payment sound"');
    });

    test('every page can be a Home chat shortcut (a route to open)', () {
      final voice = askodoxBuyerPages.firstWhere((p) => p.id == 'b.voice');
      expect(voice.pinRoute(null), '/payment-voice');
      expect(askodoxBuyerPages.firstWhere((p) => p.id == 'b.dues').pinRoute(null), '/me/dues');
      final shopVoice = askodoxSellerPages('k1', {'role': 'owner', 'template': 'kirana'}).firstWhere((p) => p.id == 's.voice');
      expect(shopVoice.pinRoute('k1'), '/payment-voice?shop=k1');
      for (final p in [...askodoxBuyerPages, ...askodoxSellerPages('k1', {'role': 'owner', 'template': 'restaurant'})]) {
        expect(p.pinRoute('k1').startsWith('/'), isTrue, reason: p.id);
      }
    });
  });

  group('Payment voice kinds', () {
    test('defaults: all on except money sent (follows the older switch); fake warning always on', () {
      final d = askodoxVoiceKindsWithDefaults(const {}, askodoxPersonalVoiceKinds);
      expect(d['out'], isFalse);
      expect(d['bill'], isTrue);
      expect(d['fake'], isTrue);
      expect(askodoxVoiceKindsWithDefaults(const {}, askodoxPersonalVoiceKinds, announceDebits: true)['out'], isTrue);
      final saved = askodoxVoiceKindsWithDefaults(const {'bill': false, 'fake': false}, askodoxPersonalVoiceKinds);
      expect(saved['bill'], isFalse);
      expect(saved['fake'], isTrue, reason: 'never switched off');
      expect(askodoxPersonalVoiceKinds.length, 12);
      expect(askodoxShopVoiceKinds.map((k) => k.id), ['in', 'refund', 'request', 'fake']);
    });

    test('words for money that did NOT come never say "received"', () {
      for (final k in askodoxPersonalVoiceKinds.where((k) => k.id != 'in')) {
        expect(k.sampleTe.contains('అందింది'), isFalse, reason: k.id);
        expect(k.sampleEn.toLowerCase().contains('received'), isFalse, reason: k.id);
      }
    });
  });
}
