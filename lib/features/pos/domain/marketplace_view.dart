import '../data/pos_repository.dart';

/// Small pure helpers for the marketplace screens (owner 2026-12-11): one cart from many shops, safe pay,
/// the short-stock question and due reminders. Kept out of the widgets so they are tested on their own.

/// A 409 `short` from placing an order: which item and how much is left (in the item's own unit).
class AskodoxShort {
  const AskodoxShort(this.productId, this.left, this.name);
  final String productId;
  final double left;
  final String name;

  /// "N మాత్రమే ఉంది, N తీసుకోనా?" -- the one question, answered అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు).
  String question() {
    final n = askodoxQtyText(left);
    final who = name.isEmpty ? '' : '$name: ';
    return '$who$n మాత్రమే ఉంది, $n తీసుకోనా? (Only $n left, take $n?)';
  }
}

AskodoxShort? askodoxShortFrom(AskodoxPosException e) {
  if (e.code != 'short') return null;
  final milli = askodoxPosInt(e.extra['left_milli']);
  return AskodoxShort('${e.extra['product_id'] ?? ''}', milli / 1000, '${e.extra['name'] ?? ''}');
}

/// 2.0 -> "2", 1.5 -> "1.5".
String askodoxQtyText(double q) => q == q.roundToDouble() ? '${q.round()}' : '${double.parse(q.toStringAsFixed(3))}';

/// The new preview a 409 `changed` / `nothing` from checkout carries, or null.
AskodoxJson? askodoxChangedPreview(AskodoxPosException e) {
  if (e.code != 'changed' && e.code != 'nothing') return null;
  final p = askodoxPosMap(e.extra['preview']);
  return p.isEmpty ? null : p;
}

/// The cart's shops that still have lines, and the Telugu promise line of each.
List<AskodoxJson> askodoxCartShops(AskodoxJson cart) =>
    [for (final s in askodoxPosList(cart['shops'])) if (askodoxPosList(s['lines']).isNotEmpty) s];

String askodoxCartPromiseTe(AskodoxJson shop) {
  final p = shop['promise_text'];
  if (p is Map) return '${p['te'] ?? p['en'] ?? ''}'.trim();
  if (p is String) return p.trim();
  return '';
}

/// A basket paid through safe pay that is still in TEST mode shows the TEST sheet.
/// Owner 2026-12-22: the server's own words when a shop asks for the money first (409 `pay_first`), before the order goes.
String askodoxPayFirstAsk(AskodoxPosException e, bool te) => '${e.extra[te ? 'te' : 'en'] ?? e.extra['te'] ?? e.message(te)}';

/// The fields of a read due card that are kept (and sent back to save).
const askodoxDueFields = ['kind', 'title', 'last4', 'due_on', 'amount_paise', 'every', 'marks'];

AskodoxJson askodoxDueToSave(AskodoxJson read) => {
      for (final k in askodoxDueFields)
        if (read[k] != null && '${read[k]}'.isNotEmpty) k: read[k],
    };

/// The listing draft fields that go back to save.
const askodoxListingFields = ['name', 'name_te', 'unit', 'price_paise', 'mrp_paise', 'brand', 'about', 'details', 'photo_b64'];

AskodoxJson askodoxListingToSave(AskodoxJson draft) => {
      for (final k in askodoxListingFields)
        if (draft[k] != null) k: draft[k],
    };
