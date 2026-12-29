import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/backend_providers.dart' show authSessionProvider;
import '../money_home/money_home_pages.dart';
import '../money_home/money_home_store.dart';
import '../pos/data/pos_repository.dart' show AskodoxJson, askodoxPosRepositoryProvider;
import '../pos/domain/shop_page_names.dart';
import '../pos/presentation/pos_shop_tool_screen.dart' show askodoxShopTools, askodoxShopToolRoute;

/// Owner phone 2026-12-16: "I said open the bill page on the bar and it did not; it only talked". The bar on every page
/// now hands the pages this person really has to the guide's AI; the AI picks one by meaning and the app opens it.
class AskodoxGuidePage {
  const AskodoxGuidePage(this.key, this.en, this.te, this.route);
  final String key, en, te, route;
}

/// One question's pages: what was [offered] and the one the AI picked ([key], "" = none; [open] = open it at once,
/// else show an Open button).
class AskodoxGuidePagePick {
  List<AskodoxGuidePage> offered = const [];
  String key = '';
  bool open = false;

  /// The shop whose page is in front ("" = none): its own items answer "what does X cost" (owner 2026-12-18: the
  /// help said a market price on a shop's page).
  String shop = '';

  void start(List<AskodoxGuidePage> pages, {String shop = ''}) {
    offered = pages;
    key = '';
    open = false;
    this.shop = shop;
  }

  AskodoxGuidePage? get picked {
    for (final p in offered) {
      if (p.key == key) return p;
    }
    return null;
  }
}

final askodoxGuidePagePickProvider = Provider<AskodoxGuidePagePick>((ref) => AskodoxGuidePagePick());

/// The shop whose page is in front (`/pos/A/..`, `/biz/A`, `/desk/A`, `/me/business/A/..`); "" on any other page.
String askodoxShopOfPath(String path) {
  final m = RegExp(r'^/(?:pos|biz|desk|me/business)/([^/?]+)').firstMatch(path);
  final id = m?.group(1) ?? '';
  return const {'new', 'me'}.contains(id) ? '' : id;
}

typedef AskodoxGuidePages = Future<List<AskodoxGuidePage>> Function(String path);

/// Every page this person can open now: the tools of the shop in view (its own page, else the shop chosen on the
/// business page) and the person's own pages. Each page once.
final askodoxGuidePagesProvider = Provider<AskodoxGuidePages>((ref) => (path) async {
      final out = <AskodoxGuidePage>[];
      final seen = <String>{};
      void add(String key, String en, String te, String? route) {
        if (route == null || route.isEmpty || !seen.add(route)) return;
        out.add(AskodoxGuidePage(key, en, te, route));
      }

      try {
        // The business page's own list when it is there; else asked once (signed-in people only).
        final kept = ref.exists(askodoxMyShopsProvider) ? ref.read(askodoxMyShopsProvider).valueOrNull : null;
        final shops = kept ??
            (ref.read(authSessionProvider).user == null
                ? const <AskodoxJson>[]
                : await ref.read(askodoxPosRepositoryProvider).businesses().timeout(const Duration(seconds: 4)));
        final here = askodoxShopOfPath(path);
        final shop = askodoxPickShop(shops, here.isEmpty ? ref.read(askodoxMoneyShopProvider) : here);
        if (shop != null) {
          final id = '${shop['id']}';
          final pages = askodoxSellerPages(id, shop);
          for (final p in pages) {
            add(p.id, p.en, p.te, p.route);
          }
          // Shop tools with no tile of their own (returns, price asks, camera pages): the owner's.
          if ('${shop['my_role'] ?? shop['role']}' == 'owner') {
            for (final e in askodoxShopTools.entries) {
              add('t.${e.key}', e.value.$2, e.value.$3, askodoxShopToolRoute(e.key, id));
            }
          }
        }
      } catch (_) {} // no net / signed out: the person's own pages still open
      for (final p in [...askodoxBuyerPages, ...askodoxEarnPages]) {
        add(p.id, p.en, p.te, p.route);
      }
      return out;
    });

/// The page in front already is [route].
bool askodoxAlreadyOn(String path, String route) => askodoxSamePage(path.split('?').first, route.split('?').first);
