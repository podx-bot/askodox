import 'dart:async';

import 'pos_repository.dart';

/// THE SHOP'S LISTS, KEPT WHILE THE APP IS OPEN (full audit 2026-12-28, DT-07): a counter opens the bill page all day, and each
/// time the same 500 items came down twice before a tile was seen. Now the list of a moment ago stands there at once and
/// is read again behind it.
///
/// ```dart
/// final items = await _repo.keptItems(shop, meanwhile: _show);   // _show(old list) at once, the return value = as it is now
/// ```
///
/// - Younger than [again] = taken as it is, no question. The price on the bill is worked out by the server in any case.
/// - Whatever is saved for the shop on this phone (an item, a price, stock, a customer) drops its lists: [AskodoxPosRepository]
///   tells it (`changed`). A bill drops only the customers (it can bring a new one, and dues move).
/// - No answer came = the kept list stays in use. A refusal (signed out, no permission) is passed on.
/// - Only in memory and only for this sign-in: another person's app never sees them.
class AskodoxKeptLists {
  AskodoxKeptLists({DateTime Function()? now}) : _now = now ?? DateTime.now;

  static final _of = Expando<AskodoxKeptLists>();
  static AskodoxKeptLists of(AskodoxPosRepository repo) => _of[repo] ??= AskodoxKeptLists();

  static const again = Duration(minutes: 1);

  final DateTime Function() _now;
  final Map<String, ({Object? answer, DateTime at})> _kept = {};
  final Map<String, Future<Object?>> _asking = {};

  /// [what] = the list's name, [ask] = the question itself. [again] zero = always asked (a page where the list is worked on).
  Future<T> read<T extends Object>(String shop, String what, Future<T> Function() ask,
      {void Function(T kept)? meanwhile, Duration again = AskodoxKeptLists.again}) async {
    final key = '$shop|$what';
    final had = _kept[key];
    if (had != null) {
      if (_now().difference(had.at) < again) return had.answer as T;
      meanwhile?.call(had.answer as T);
    }
    try {
      return await (_asking[key] ??= _ask(key, ask)) as T;
    } on AskodoxSaveFailure catch (e) {
      final still = _kept[key];
      if (e.retryable && still != null) return still.answer as T;
      if (!e.retryable) _kept.remove(key); // refused (no right to it any more): it does not stand there the next time either
      rethrow;
    }
  }

  Future<Object?> _ask(String key, Future<Object?> Function() ask) {
    late final Future<Object?> mine;
    return mine = () async {
      await null; // [mine] is known from here on
      try {
        final answer = await ask();
        // Something was saved while this answer was on its way: it may be from before, so it is not kept.
        if (identical(_asking[key], mine)) _kept[key] = (answer: answer, at: _now());
        return answer;
      } finally {
        if (identical(_asking[key], mine)) _asking.remove(key);
      }
    }();
  }

  /// Something of this shop was saved on this phone. [what] '' = every list of it. A question that was already on its way is
  /// from before the save, whatever list it is for: who asks now asks anew (an order that was just moved on, a due that was
  /// just paid, stood there as before until the next look).
  void changed(String shop, {String what = ''}) {
    _kept.removeWhere((key, _) => what.isEmpty ? key.startsWith('$shop|') : key == '$shop|$what');
    _asking.removeWhere((key, _) => key.startsWith('$shop|'));
  }

  void forget() {
    _kept.clear();
    _asking.clear();
  }
}

/// The shop talk in the chat writes items, prices, stock and customers on the server by itself, and does not say which: after its answer
/// every kept list is read anew. (An item added by talk was not on the bill page opened right after it.)
void askodoxListsAfterTalk(AskodoxPosRepository repo, String? action) {
  if (action == 'shop_talk') AskodoxKeptLists.of(repo).forget();
}

/// The lists a counter needs again and again.
extension AskodoxShopLists on AskodoxPosRepository {
  Future<List<AskodoxJson>> _list(String shop, String what, Future<List<AskodoxJson>> Function() ask,
          void Function(List<AskodoxJson>)? meanwhile, Duration again) async =>
      // Everybody gets his own list: one page sorts it, another one takes a row out.
      [
        ...await AskodoxKeptLists.of(this).read<List<AskodoxJson>>(shop, what, ask,
            meanwhile: meanwhile == null ? null : (l) => meanwhile([...l]), again: again),
      ];

  /// The customer menu's rows (`desk/menu`): other names, sold out today, offers.
  Future<List<AskodoxJson>> keptMenu(String shop,
          {void Function(List<AskodoxJson> kept)? meanwhile, Duration again = AskodoxKeptLists.again}) =>
      _list(shop, 'menu', () async => askodoxPosList((await deskMenu(shop))['items']), meanwhile, again);

  /// Every item of the shop, also the ones it only buys.
  Future<List<AskodoxJson>> keptProducts(String shop,
          {void Function(List<AskodoxJson> kept)? meanwhile, Duration again = AskodoxKeptLists.again}) =>
      _list(shop, 'products', () => products(shop), meanwhile, again);

  /// The items that can go on a bill (never one the shop only buys).
  Future<List<AskodoxJson>> keptItems(String shop,
          {void Function(List<AskodoxJson> kept)? meanwhile, Duration again = AskodoxKeptLists.again}) async =>
      _sellable(await keptProducts(shop, meanwhile: meanwhile == null ? null : (l) => meanwhile(_sellable(l)), again: again));

  static List<AskodoxJson> _sellable(List<AskodoxJson> all) => [for (final p in all) if (p['buy_only'] != true) p];

  Future<List<AskodoxJson>> keptCombos(String shop, {Duration again = AskodoxKeptLists.again}) =>
      _list(shop, 'combos', () => combos(shop), null, again);

  Future<List<AskodoxJson>> keptCustomers(String shop,
          {void Function(List<AskodoxJson> kept)? meanwhile, Duration again = AskodoxKeptLists.again}) =>
      _list(shop, 'customers', () => customers(shop), meanwhile, again);

  /// The shop itself (name, GST, where it sells).
  Future<AskodoxJson> keptBusiness(String shop, {Duration again = AskodoxKeptLists.again}) =>
      AskodoxKeptLists.of(this).read<AskodoxJson>(shop, 'shop', () => business(shop), again: again);
}

/// What a save on this phone does to the kept lists. What a page or a camera sends by itself changes no list (opening the bill page
/// sends `device-series`: it threw its own lists away). Bills and orders are made all day and change no item: they drop
/// only the customers. Everything else that is saved for a shop drops all of them (unknown = drop, never the other way round).
void askodoxListsAfterSave(AskodoxPosRepository repo, String method, String path) {
  if (method == 'GET') return;
  final hit = _shopPath.firstMatch(path);
  if (hit == null || _quietPath.hasMatch(hit[2]!)) return;
  AskodoxKeptLists.of(repo).changed(hit[1]!, what: _billPath.hasMatch(hit[2]!) ? 'customers' : '');
}

final _shopPath = RegExp(r'^/api/pos/businesses/([^/?]+)/?([^?]*)');
final _quietPath = RegExp(r'^(device-series|camera-(eyes|trial|jobs|study)|cameras|counter-camera|payment-|print|shop-plan|unpaid|names/meaning|'
    r'ask$|staff|attendance|tasks|delivery-jobs|closing-time|cashbook)');
final _billPath = RegExp(r'^(invoices|quick-bill|bills|orders|kitchen|desk/(orders|fast-order|assist|requests|table-)|collect|drafts|dues)');
