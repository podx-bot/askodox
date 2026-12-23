import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../pos/domain/amount_words.dart';

/// ASKODOX Desk (owner 2026-12-04): the shop's own phone / tablet on the entrance desk reads the menu to the customer,
/// listens, takes the order, confirms it, shows the OWNER's UPI QR and gives a token. Pure rules only (tested).

/// The four screens of the desk, in order.
enum AskodoxDeskStage { welcome, order, pay, done }

/// A screen left untouched this long goes back to the welcome screen and forgets the last customer.
const askodoxDeskIdle = Duration(seconds: 45);

/// While the customer is paying by QR, the desk waits longer before giving up.
const askodoxDeskPayIdle = Duration(minutes: 3);

/// The done screen goes back to welcome by itself after this.
const askodoxDeskDoneShow = Duration(seconds: 20);

/// How long the screen may stay untouched on [stage] before the desk starts again ([Duration.zero] = never).
Duration askodoxDeskIdleFor(AskodoxDeskStage stage) => switch (stage) {
      AskodoxDeskStage.welcome => Duration.zero,
      AskodoxDeskStage.order => askodoxDeskIdle,
      AskodoxDeskStage.pay => askodoxDeskPayIdle,
      AskodoxDeskStage.done => askodoxDeskDoneShow,
    };

/// The customer's cart: product id -> quantity (up to 50; half / quarter kilos for weighed items). Never negative,
/// never empty lines.
class AskodoxDeskCart {
  final Map<String, num> _qty = {};

  Map<String, num> get lines => Map.unmodifiable(_qty);
  bool get isEmpty => _qty.isEmpty;
  num get count => _qty.values.fold<num>(0, (a, b) => a + b);
  num qtyOf(String id) => _qty[id] ?? 0;

  void add(String id, [num by = 1]) {
    final next = askodoxCleanQty((_qty[id] ?? 0) + by);
    if (next <= 0) {
      _qty.remove(id);
    } else {
      _qty[id] = next > 50 ? 50 : next;
    }
  }

  void remove(String id) => _qty.remove(id);
  void clear() => _qty.clear();

  /// Total in paise from each item's price ([priceOf] returns 0 for an item no longer on the menu).
  int total(int Function(String id) priceOf) {
    var sum = 0;
    _qty.forEach((id, q) => sum += askodoxAmountPaise(priceOf(id), q));
    return sum;
  }

  /// The receptionist's answer (`/desk/assist`): clear / remove / add lines.
  /// [parts] = the item is sold by the kilo / litre / metre, so "half" stays half (owner 2026-12-24).
  void apply(Map<String, Object?> heard, bool Function(String id) onMenu, {bool Function(String id)? parts}) {
    if (heard['clear'] == true) _qty.clear();
    final remove = heard['remove'];
    if (remove is List) {
      for (final id in remove) {
        _qty.remove('$id');
      }
    }
    final add = heard['add'];
    if (add is List) {
      for (final line in add) {
        if (line is! Map) continue;
        final id = '${line['product_id']}';
        final q = line['qty'];
        final n = q is num ? q : num.tryParse('$q') ?? 1;
        if (onMenu(id) && n > 0) this.add(id, askodoxCartQty(n, parts: parts?.call(id) ?? false));
      }
    }
  }

  /// The order lines for `POST /desk/orders`.
  List<Map<String, Object?>> toItems() => [
        for (final e in _qty.entries) {'product_id': e.key, 'qty': e.value},
      ];

  /// The cart the receptionist reads back (`cart` of `/desk/assist`).
  List<Map<String, Object?>> toAssist(int Function(String id) priceOf) => [
        for (final e in _qty.entries) {'product_id': e.key, 'qty': e.value, 'price_paise': priceOf(e.key)},
      ];
}

/// Money seen: the payment notice matched (`matched`) or the owner confirmed it (`confirmed`).
bool askodoxDeskPaid(String status) => status == 'matched' || status == 'confirmed';

/// The owner's desk PIN is kept on THIS phone only, as a salted hash (never the digits).
String askodoxDeskPinHash(String pin, String salt) => sha256.convert(utf8.encode('askodox-desk:$salt:$pin')).toString();

/// A PIN is 4 to 6 digits.
bool askodoxDeskPinValid(String pin) => RegExp(r'^\d{4,6}$').hasMatch(pin);

/// The spoken read-back of a cart: "2 Idli, 1 Masala Dosa" (names from [nameOf]).
String askodoxDeskReadBack(AskodoxDeskCart cart, String Function(String id) nameOf) =>
    [for (final e in cart.lines.entries) '${e.value} ${nameOf(e.key)}'].join(', ');

/// The way the customer takes it. The desk never asks for an address (they are standing at the shop).
enum AskodoxDeskWay { eatHere, parcel }

/// What the order says to the kitchen for [way]: both are a takeaway order; "eat here" is told in the note.
({String kind, String note}) askodoxDeskWayOrder(AskodoxDeskWay way) => switch (way) {
      AskodoxDeskWay.eatHere => (kind: 'takeaway', note: 'Eat here · ఇక్కడే తింటారు'),
      AskodoxDeskWay.parcel => (kind: 'takeaway', note: 'Parcel · పార్సెల్'),
    };
