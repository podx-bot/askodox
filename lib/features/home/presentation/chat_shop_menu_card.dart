import '../../../config/theme/askodox_look.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../shared/widgets/chat_pins.dart' show askodoxLiveOrdersProvider;
import '../../fast_bill/fast_bill_logic.dart' show askodoxFastIsQuestion;
import '../../growth/data/growth_repository.dart' show AskodoxPlace;
import '../../location/application/location_controller.dart';
import '../../location/presentation/map_pin_picker.dart';
import '../../pos/data/pos_repository.dart';
import '../../pos/domain/marketplace_view.dart' show askodoxPayFirstAsk;
import '../../pos/domain/pos_item_icons.dart';
import '../../pos/domain/pos_pricing.dart';
import '../../pos/presentation/pos_reservation_sheets.dart';
import '../../pos/presentation/shop_rating_screens.dart' show askodoxRatingLine;
import '../../../core/flags/early_access.dart' show askodoxEarlyAccessFull;
import '../../../core/net/outbound_clicks.dart';
import '../../steps/presentation/marketplace_widgets.dart' show askodoxAskYesNoStop;
import '../../steps/presentation/step_kit.dart' show AskodoxStepCount;
import '../application/chat_shop_cart.dart';
import 'chat_confirm_row.dart';
import 'chat_order_live_card.dart';
import '../../../core/i18n/app_words.dart';
import '../../../shared/maps/place_row.dart' show askodoxWithoutNumbers;
import '../../../core/i18n/how_many.dart';

/// A shop's menu INSIDE the chat (owner 2026-11-16): tap + / − (or arrive with the order already prepared from the
/// person's own words), choose parcel / delivery / eat here, and send. Nothing is ordered until the person taps Send.
/// Every way is finished right here; for a delivery the card asks where (said, typed, or a map pin; the last delivery's
/// place is filled in and shown before the yes).
class AskodoxChatShopMenuCard extends ConsumerStatefulWidget {
  const AskodoxChatShopMenuCard({super.key, required this.card, required this.te});

  /// Backend `shop_menu`: {business_id, name, code, open, message, modes, items, more, last_items, prepared}.
  final Map<String, Object?> card;
  final bool te;

  @override
  ConsumerState<AskodoxChatShopMenuCard> createState() => _AskodoxChatShopMenuCardState();
}

class _AskodoxChatShopMenuCardState extends ConsumerState<AskodoxChatShopMenuCard> with AutomaticKeepAliveClientMixin {
  final _qty = <String, int>{};
  final _cardKey = GlobalKey();
  late String _kind;
  bool _busy = false;
  /// Owner 2026-12-11: "అంతే" was heard -- "send it?" waits for yes / no / stop.
  bool _askSend = false;
  String? _orderId;
  AskodoxJson _placed = const {}; // the server's first answer to the order (the live part shows it at once)

  /// A sent order stays on this card: scrolled away and back it must not turn into an empty menu that could send again.
  @override
  bool get wantKeepAlive => _orderId != null;
  String _txn = askodoxNewTxnId();
  String _group = '';
  String _food = ''; // '' all, 'veg', 'nonveg'
  bool _all = false;
  AskodoxJson? _reservation; // a table reserved from this card: the order may go on it before arriving
  bool _focusOn = true; // asked for one thing -> only those items until "whole menu"
  // Where a delivery goes (owner 2026-12-24: the order finishes in the chat, never on another page).
  final _address = TextEditingController();
  final _phone = TextEditingController();
  String _landmark = '';
  double? _lat, _lng;
  bool _askWhere = false; // "where to?" waits: the next words that are not about the menu are the place
  bool _askPhone = false; // the shop needs a number (the sign-in has none)
  bool _lastPlaceLooked = false;
  StateController<AskodoxChatShopCart?>? _cartSlot;
  AskodoxJson? _shop; // follow state + the shop's own links (best effort)
  bool _followBusy = false;

  List<AskodoxJson> get _items => askodoxPosList(widget.card['items']);
  List<String> get _modes => [for (final m in (widget.card['modes'] as List? ?? const [])) '$m'];
  String get _code => '${widget.card['code'] ?? ''}';

  @override
  void initState() {
    super.initState();
    _kind = _modes.contains('dine_in') ? 'dine_in' : 'takeaway';
    _fill(askodoxPosList(widget.card['prepared']));
    _cartSlot = ref.read(askodoxChatShopCartProvider.notifier);
    WidgetsBinding.instance.addPostFrameCallback((_) => _publish());
    _loadShop();
  }

  Future<void> _loadShop() async {
    final id = '${widget.card['business_id'] ?? ''}';
    if (id.isEmpty) return;
    try {
      final shop = await ref.read(askodoxPosRepositoryProvider).shopState(id);
      if (mounted) setState(() => _shop = shop);
    } catch (_) {}
  }

  Future<void> _toggleFollow() async {
    final shop = _shop;
    if (shop == null || _followBusy) return;
    final id = '${widget.card['business_id']}';
    final repo = ref.read(askodoxPosRepositoryProvider);
    setState(() => _followBusy = true);
    try {
      final updated = shop['following'] == true ? await repo.unfollowShop(id) : await repo.followShop(id);
      if (mounted) setState(() => _shop = updated);
    } on AskodoxPosException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message(widget.te))));
    } finally {
      if (mounted) setState(() => _followBusy = false);
    }
  }

  /// Follow on ASKODOX + the shop's own Instagram / Facebook / YouTube links (following THERE is the person's own tap).
  Widget _followRow(bool te) {
    final shop = _shop;
    final fields = askodoxPosMap(askodoxPosMap(shop?['profile'])['fields']);
    final links = [
      for (final s in const [('instagram', 'Instagram'), ('facebook', 'Facebook'), ('youtube', 'YouTube')])
        if ('${fields[s.$1] ?? ''}'.trim().isNotEmpty) (s.$1, s.$2, '${fields[s.$1]}'.trim()),
    ];
    final following = shop?['following'] == true;
    return Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
      if (shop != null && shop['is_owner'] != true)
        FilledButton.tonalIcon(
          key: const Key('askodoxChatShopFollow'),
          style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
          onPressed: _followBusy ? null : _toggleFollow,
          icon: Icon(following ? Icons.check : Icons.add, size: 16),
          label: Text(following ? (askodoxWords(te, 'ఫాలో అవుతున్నారు', 'Following')) : (askodoxWords(te, 'ఫాలో', 'Follow'))),
        ),
      TextButton(
        key: const Key('askodoxChatShopPage'),
        style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
        onPressed: () => context.push('/shops/${widget.card['business_id']}'),
        child: Text(askodoxWords(te, 'షాప్ పేజీ ›', 'Shop page ›')),
      ),
      for (final l in links)
        ActionChip(
          key: Key('askodoxChatShopSocial-${l.$1}'),
          visualDensity: VisualDensity.compact,
          label: Text('${l.$2} ↗', style: const TextStyle(fontSize: 12)),
          onPressed: () {
            final uri = Uri.tryParse(l.$3.startsWith('http') ? l.$3 : 'https://${l.$3}');
            if (uri != null) askodoxOpenOutside(context, uri, source: AskodoxOutSource.shopLink);
          },
        ),
    ]);
  }

  @override
  void dispose() {
    _address.dispose();
    _phone.dispose();
    final slot = _cartSlot;
    if (slot != null && slot.state?.owner == this) {
      Future.microtask(() {
        if (slot.state?.owner == this) slot.state = null;
      });
    }
    super.dispose();
  }

  /// The bar above the message box follows this card's cart (until it is sent).
  void _publish() {
    if (!mounted) return;
    final slot = _cartSlot!;
    if (widget.card['open'] != true || _orderId != null) {
      if (slot.state?.owner == this) slot.state = null;
      return;
    }
    slot.state = AskodoxChatShopCart(
      owner: this,
      shopName: '${widget.card['name'] ?? ''}',
      count: _qty.values.fold<int>(0, (a, b) => a + b),
      totalPaise: _total,
      kindLabel: _kindLabel(_kind),
      send: _send,
      hear: _hear,
      confirmOpen: _askSend,
      answer: _answerSend,
      show: () {
        final ctx = _cardKey.currentContext;
        if (ctx != null) Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 250));
      },
    );
  }

  bool get _placeKnown => _address.text.trim().length >= 6 || _lat != null;

  String _whereQuestion() => askodoxWords(widget.te, 'ఎక్కడికి తేవాలి? ఇంటి నంబర్, వీధి, ఊరు చెప్పండి.',
      'Where should it come? Say the house number, street and town.');

  void _choose(String kind) {
    setState(() => _kind = kind);
    _publish();
    if (kind == 'delivery') _fillLastPlace();
  }

  /// The person's own last delivery place: shown in the box and said in "send it?", so a changed home is seen first.
  Future<void> _fillLastPlace() async {
    if (_lastPlaceLooked) return;
    _lastPlaceLooked = true;
    try {
      final mine = await ref.read(askodoxPosRepositoryProvider).deskMine();
      if (!mounted || _placeKnown) return;
      for (final o in mine) {
        final address = '${o['address'] ?? ''}'.trim();
        if (o['kind'] != 'delivery' || address.length < 6) continue;
        setState(() {
          _address.text = address;
          _landmark = '${o['landmark'] ?? ''}'.trim();
          final lat = o['lat'], lng = o['lng'];
          final pinned = lat is num && lng is num && (lat != 0 || lng != 0);
          _lat = pinned ? lat.toDouble() : null;
          _lng = pinned ? lng.toDouble() : null;
        });
        return;
      }
    } catch (_) {} // signed out / no net: the place is simply asked
  }

  /// Words for the place replace the old pin: a pin of another house would send the rider there.
  void _placeWords(String words, {bool typed = false}) {
    setState(() {
      if (!typed) _address.text = words.trim();
      _landmark = '';
      _lat = _lng = null;
      _askWhere = false;
      _txn = askodoxNewTxnId();
    });
  }

  Future<void> _pin() async {
    final here = ref.read(locationControllerProvider);
    final lat = _lat, lng = _lng;
    final place = await AskodoxMapPinPicker.open(context,
        title: askodoxWords(widget.te, 'డెలివరీ చోటు', 'Delivery spot'),
        initial: lat == null || lng == null ? null : AskodoxPlace(latitude: lat, longitude: lng, label: _address.text),
        center: here.hasPlace ? (here.centre.latitude, here.centre.longitude) : null, here: true);
    if (place == null || !mounted) return;
    setState(() {
      _lat = place.latitude;
      _lng = place.longitude;
      _landmark = '';
      _address.text = askodoxWithoutNumbers(place.label, widget.te);
      _askWhere = false;
      _txn = askodoxNewTxnId();
    });
  }

  Widget _whereBox(bool te) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            key: const Key('askodoxChatShopMenuAddress'),
            controller: _address,
            minLines: 1,
            maxLines: 3,
            onChanged: (w) => _placeWords(w, typed: true),
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              labelText: askodoxWords(te, 'ఎక్కడికి తేవాలి?', 'Where to?'),
              errorText: _askWhere ? _whereQuestion() : null,
              errorMaxLines: 3,
            ),
          ),
          TextButton(
            key: const Key('askodoxChatShopMenuPin'),
            onPressed: _busy ? null : _pin,
            child: Text(_lat == null
                ? askodoxWords(te, 'మ్యాప్‌లో చూపించు', 'Show on the map')
                : askodoxWords(te, 'మ్యాప్‌లో చోటు ఉంది ✓ మార్చు', 'Spot set on the map ✓ change')),
          ),
          if (_askPhone)
            TextField(
              key: const Key('askodoxChatShopMenuPhone'),
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                labelText: askodoxWords(te, 'డెలివరీ వారు కాల్ చేయడానికి ఫోన్ నంబర్', 'Phone number for the delivery person'),
              ),
            ),
        ]),
      );

  /// A typed / spoken line from the chat box: the shop's receptionist reads it against THIS menu.
  Future<String?> _hear(String text) async {
    if (_orderId != null || widget.card['open'] != true) return null;
    try {
      final heard = await ref.read(askodoxPosRepositoryProvider).deskAssist(
          _code,
          text,
          [
            for (final e in _qty.entries)
              {'product_id': e.key, 'qty': e.value, 'price_paise': _priceOf(e.key)},
          ],
          te: widget.te);
      if (!mounted) return null;
      if (!askodoxHeardIsAboutMenu(heard)) {
        // Not about the menu while "where to?" waits: it is the place, unless the person asks something.
        if (_kind != 'delivery' || !_askWhere || text.trim().length < 6 || askodoxFastIsQuestion(text)) return null;
        _placeWords(text);
        setState(() => _askSend = _qty.isNotEmpty);
        _publish();
        return _askSend ? _sendQuestion() : null;
      }
      final confirm = heard['confirm'] == true;
      setState(() {
        final next = askodoxApplyHeard(_qty, heard);
        _qty
          ..clear()
          ..addAll(next);
        _txn = askodoxNewTxnId();
        // Owner 2026-12-11: "అంతే" asks "send it?" (yes / no / stop) -- the order goes only on the yes.
        _askWhere = confirm && _qty.isNotEmpty && _kind == 'delivery' && !_placeKnown;
        _askSend = confirm && _qty.isNotEmpty && !_askWhere;
      });
      _publish();
      if (_askWhere) return _whereQuestion();
      if (_askSend) return _sendQuestion();
      return '${heard['reply'] ?? ''}'.trim().isEmpty ? null : '${heard['reply']}';
    } catch (_) {
      return null;
    }
  }

  /// The cart's "send it?" question, with the total and the shop.
  String _sendQuestion() {
    final shop = '${widget.card['name'] ?? ''}'.trim();
    final to = _kind == 'delivery' ? _address.text.trim() : '';
    return widget.te
        ? 'మొత్తం ${_rupees(_total)}${shop.isEmpty ? '' : ' -- $shop'}.${to.isEmpty ? '' : ' డెలివరీ: $to.'} పంపాలా?'
        : 'Total ${_rupees(_total)}${shop.isEmpty ? '' : ' at $shop'}.${to.isEmpty ? '' : ' Deliver to: $to.'} Send it?';
  }

  /// The person's yes / change / no to "send it?" (a tap on the row or a bare word in the chat box). ONLY a yes sends.
  Future<String> _answerSend(AskodoxConfirmAnswer answer) async {
    final te = widget.te;
    if (mounted) setState(() => _askSend = false);
    _publish();
    if (answer != AskodoxConfirmAnswer.yes) {
      return switch (answer) {
        AskodoxConfirmAnswer.edit => askodoxWords(te, 'ఇక్కడే మార్చి మళ్ళీ పంపండి.', 'Change it here and send again.'),
        AskodoxConfirmAnswer.stop => askodoxWords(te, 'సరే, పంపలేదు. మీ లిస్ట్ అలాగే ఉంది.', 'Okay, stopped. Your list is kept.'),
        _ => askodoxWords(te, 'సరే. ఇంకా ఏం కావాలి?', 'Okay. Anything else?'),
      };
    }
    await _send();
    if (_askWhere) return _whereQuestion();
    if (_askPhone && _orderId == null) {
      return askodoxWords(te, 'పైన ఫోన్ నంబర్ రాసి మళ్ళీ పంపండి.', 'Write the phone number above and send again.');
    }
    return _orderId != null
        ? (askodoxWords(te, 'ఆర్డర్ పంపాను.', 'Order sent.'))
        : (askodoxWords(te, 'ఆర్డర్ పంపలేకపోయాను.', 'Could not send the order.'));
  }

  Future<void> _tapSend(AskodoxConfirmAnswer answer) async {
    final messenger = ScaffoldMessenger.of(context);
    final said = await _answerSend(answer);
    if (answer != AskodoxConfirmAnswer.yes) messenger.showSnackBar(SnackBar(content: Text(said)));
  }

  int _priceOf(String id) {
    for (final m in _items) {
      if ('${m['id']}' == id) return askodoxPosInt(m['price_paise']);
    }
    return 0;
  }

  void _fill(List<AskodoxJson> lines) {
    final live = {for (final m in _items) if (m['available'] == true) '${m['id']}'};
    for (final line in lines) {
      final id = '${line['product_id']}';
      final qty = (line['qty'] is num) ? (line['qty'] as num).round() : 1;
      if (live.contains(id) && qty > 0) _qty[id] = qty;
    }
  }

  int get _total {
    var sum = 0;
    for (final m in _items) {
      final count = _qty['${m['id']}'] ?? 0;
      final price = askodoxPosInt(m['price_paise']);
      // the item's own offer comes off (the same rule the shop's bill uses)
      sum += price * count - askodoxOfferDiscount(m, count * 1000, price);
    }
    return sum;
  }

  String _rupees(int paise) => paise % 100 == 0 ? '₹${paise ~/ 100}' : '₹${(paise / 100).toStringAsFixed(2)}';

  String _kindLabel(String kind) => switch (kind) {
        'dine_in' => widget.te ? 'ఇక్కడ తింటాను' : 'Eat here',
        'delivery' => widget.te ? 'డెలివరీ' : 'Delivery',
        _ => widget.te ? 'పార్సిల్' : 'Parcel',
      };

  void _change(String id, int by) {
    setState(() {
      final next = (_qty[id] ?? 0) + by;
      if (next <= 0) {
        _qty.remove(id);
      } else if (next <= 50) {
        _qty[id] = next;
      }
      _txn = askodoxNewTxnId();
    });
    _publish();
  }

  Future<void> _send({bool payFirstOk = false}) async {
    final te = widget.te;
    final messenger = ScaffoldMessenger.of(context);
    if (_qty.isEmpty) return;
    if (_kind == 'delivery' && !_placeKnown) {
      setState(() => _askWhere = true);
      return;
    }
    setState(() => _busy = true);
    try {
      final order = await ref.read(askodoxPosRepositoryProvider).deskPlace({
        'code': _code,
        'items': [for (final e in _qty.entries) {'product_id': e.key, 'qty': e.value}],
        'kind': _kind,
        if (_kind == 'dine_in' && _reservation != null) 'reservation_id': _reservation!['id'],
        if (_kind == 'delivery') ...{
          'address': _address.text.trim(),
          'landmark': _landmark,
          'lat': _lat,
          'lng': _lng,
          if (_phone.text.trim().isNotEmpty) 'phone': _phone.text.trim(),
        },
        'client_txn_id': _txn,
        'pay_first_ask': true,
        if (payFirstOk) 'pay_first_ok': true,
      });
      if (mounted) {
        setState(() {
          _orderId = '${order['id']}';
          _placed = order;
        });
        updateKeepAlive();
      }
      _publish();
      if (mounted) await ref.read(askodoxLiveOrdersProvider.notifier).refresh(); // the shortcut appears above the chat
    } on AskodoxPosException catch (e) {
      if (e.code == 'pay_first' && mounted) {
        final answer = await askodoxAskYesNoStop(context, keyPrefix: 'askodoxChatMenuPayFirst', text: askodoxPayFirstAsk(e, te));
        if (answer == 'yes' && mounted) {
          await _send(payFirstOk: true);
        } else if (answer != null) {
          // సరిచెయ్యి = the items / way stay on this card to change; కాదు = nothing was sent.
          messenger.showSnackBar(SnackBar(
              content: Text(answer == 'edit'
                  ? askodoxWords(te, 'ఇక్కడే మార్చి మళ్ళీ పంపండి.', 'Change it here and send again.')
                  : askodoxWords(te, 'ఆర్డర్ పంపలేదు.', 'The order was not sent.'))));
        }
        return;
      }
      if (mounted && (e.code == 'address' || e.code == 'phone')) {
        setState(() => e.code == 'address' ? _askWhere = true : _askPhone = true);
      }
      messenger.showSnackBar(SnackBar(
          content: Text(e.kind == 'sign_in'
              ? (askodoxWords(te, 'ఆర్డర్ పెట్టడానికి సైన్ ఇన్ చేయండి.', 'Sign in to place an order.'))
              : e.message(te))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Owner 2026-12-13 (marketplace gaps): put these items into the ONE cart from many shops (`/cart`) instead of
  /// ordering this shop alone, so one yes orders from several shops.
  Future<void> _toCart() async {
    final te = widget.te;
    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.of(context);
    final businessId = '${widget.card['business_id'] ?? ''}';
    if (_qty.isEmpty || businessId.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final repo = ref.read(askodoxPosRepositoryProvider);
      for (final e in _qty.entries.toList()) {
        await repo.cartSet(businessId, e.key, e.value.toDouble());
      }
      if (mounted) setState(_qty.clear);
      _publish();
      messenger.showSnackBar(SnackBar(
        key: const Key('askodoxChatShopMenuInCart'),
        content: Text(askodoxWords(te, 'కార్ట్‌లో పెట్టాను. ఇంకో షాప్ నుంచి కూడా వేసి ఒకేసారి ఆర్డర్ చేయొచ్చు.', 'Added to your cart. Add from other shops too and order once.')),
        action: SnackBarAction(label: askodoxWords(te, 'కార్ట్ చూడు', 'See cart'), onPressed: () => router.push('/cart')),
      ));
    } on AskodoxPosException catch (e) {
      messenger.showSnackBar(SnackBar(
          content: Text(e.kind == 'sign_in'
              ? (askodoxWords(te, 'కార్ట్‌లో పెట్టడానికి సైన్ ఇన్ చేయండి.', 'Sign in to use the cart.'))
              : e.message(te))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The shop's own menu sections, in menu order (none set -> no tabs).
  List<String> get _groups => [
        for (final g in {for (final m in _items) '${m['menu_group'] ?? ''}'.trim()}) if (g.isNotEmpty) g,
      ];

  bool get _hasFoodMarks => _items.any((m) => '${m['food_type'] ?? ''}'.isNotEmpty);

  /// Items under the chosen section and veg / non-veg (egg counts as non-veg), what the person asked for first.
  Set<String> get _focus => {for (final id in (widget.card['focus'] as List? ?? const [])) '$id'};

  List<AskodoxJson> get _shown => [
        for (final m in _items)
          if ((!_focusOn || _focus.isEmpty || _focus.contains('${m['id']}') || (_qty['${m['id']}'] ?? 0) > 0) &&
              (_group.isEmpty || '${m['menu_group'] ?? ''}'.trim() == _group) &&
              (_food.isEmpty || (_food == 'veg' ? m['food_type'] == 'veg' : const ['nonveg', 'egg'].contains(m['food_type']))))
            m,
      ]..sort((a, b) => ((_qty['${b['id']}'] ?? 0) > 0 ? 1 : 0).compareTo((_qty['${a['id']}'] ?? 0) > 0 ? 1 : 0));

  Widget _foodDot(String type) {
    final color = type == 'veg' ? AskodoxLook.adapt(const Color(0xFF2B8251)) : (type == 'egg' ? AskodoxLook.adapt(const Color(0xFFC15315)) : AskodoxLook.adapt(const Color(0xFFCF2C17)));
    return Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(border: Border.all(color: color, width: 1.5), borderRadius: BorderRadius.circular(3)),
      alignment: Alignment.center,
      child: Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
    );
  }

  Widget _foodChip(String type, String label, Color color) => FilterChip(
        key: Key('askodoxChatShopMenuFood-$type'),
        avatar: _foodDot(type),
        label: Text(label),
        selected: _food == type,
        selectedColor: color.withValues(alpha: 0.12),
        onSelected: (on) => setState(() {
          _food = on ? type : '';
          _all = false;
        }),
      );

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final te = widget.te;
    final open = widget.card['open'] == true;
    final last = askodoxPosList(widget.card['last_items']);
    final more = askodoxPosInt(widget.card['more']);
    final count = _qty.values.fold<int>(0, (a, b) => a + b);
    return Card(
      key: _cardKey,
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(key: ValueKey('askodoxChatShopMenu-${widget.card['business_id']}'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${widget.card['name'] ?? ''}',
                    style: TextStyle(fontSize: AskodoxLook.fresh ? 18 : 15, fontWeight: AskodoxLook.fresh ? FontWeight.w700 : FontWeight.w800)),
                if (AskodoxLook.fresh)
                  Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    Text(open ? askodoxWords(te, 'ఇప్పుడు తెరిచి ఉంది', 'Open now') : askodoxWords(te, 'ఇప్పుడు మూసి ఉంది', 'Closed now'),
                        style: TextStyle(fontSize: 15, color: open ? AskodoxLook.good : AskodoxLook.warnStrong)),
                    askodoxRatingLine(widget.card['rating'], size: 14),
                  ])
                else Row(children: [
                  Text(open ? (askodoxWords(te, 'ఇప్పుడు తెరిచి ఉంది · ASKODOX లో', 'Open now · on ASKODOX')) : (askodoxWords(te, 'ఇప్పుడు మూసి ఉంది', 'Closed now')),
                      style: TextStyle(fontSize: 12, color: open ? AskodoxLook.adapt(const Color(0xFF2B824C)) : AskodoxLook.adapt(const Color(0xFFC15315)))),
                  const SizedBox(width: 6),
                  askodoxRatingLine(widget.card['rating'], size: 12),
                ]),
              ]),
            ),
            if (open && last.isNotEmpty && _orderId == null)
              OutlinedButton(
                key: const Key('askodoxChatShopMenuAgain'),
                onPressed: () => setState(() {
                  _qty.clear();
                  _fill(last);
                  _txn = askodoxNewTxnId();
                  WidgetsBinding.instance.addPostFrameCallback((_) => _publish());
                }),
                child: Text(askodoxWords(te, 'మళ్ళీ అదే', 'Same again')),
              ),
          ]),
          _followRow(te),
          if (_orderId != null) ...[
            // Owner 2026-12-24: where it is, the bill, paying and "I got it" stay here in the chat.
            AskodoxChatOrderLive(
              key: ValueKey('askodoxChatOrder-$_orderId'),
              orderId: _orderId!,
              te: te,
              first: _placed,
              onChange: () {
                setState(() {
                  _orderId = null;
                  _placed = const {};
                  _txn = askodoxNewTxnId();
                });
                updateKeepAlive();
                _publish();
              },
            ),
          ] else if (open) ...[
            const SizedBox(height: 8),
            // Owner 2026-11-19: the three ways are always in sight; one the shop does not offer is greyed out.
            Wrap(spacing: 6, children: [
              for (final m in const ['takeaway', 'dine_in', 'delivery'])
                ChoiceChip(
                  key: Key('askodoxChatShopMenuKind-$m'),
                  label: Text(_kindLabel(m)),
                  selected: _kind == m,
                  onSelected: !_modes.contains(m)
                      ? null
                      : (_) => _choose(m),
                ),
            ]),
            if (_kind == 'delivery') _whereBox(te),
            if (_modes.contains('dine_in'))
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('askodoxChatShopMenuReserve'),
                  onPressed: () async {
                    final booked = await askodoxReserveTable(
                        context, ref, '${widget.card['business_id']}', '${widget.card['name'] ?? ''}');
                    if (booked == null || !mounted) return;
                    // The food can be ordered right away on that table (the shop sees when they will come).
                    setState(() {
                      _reservation = booked;
                      _kind = 'dine_in';
                    });
                    _publish();
                    await ref.read(askodoxLiveOrdersProvider.notifier).refresh();
                  },
                  icon: const Icon(Icons.event_seat_outlined, size: 18),
                  label: Text(_reservation != null
                      ? (te
                          ? '${_reservation!['table_name']} రిజర్వ్ అయింది ✓ ఇప్పుడే ఐటమ్స్ ఆర్డర్ పెట్టవచ్చు'
                          : askodoxFill('{0} reserved ✓ you can order the food now', [_reservation!['table_name']]))
                      : (askodoxWords(te, 'తర్వాత వస్తారా? టేబుల్ ముందే రిజర్వ్ చేయండి', 'Coming later? Reserve a table now'))),
                ),
              ),
            if (_kind == 'dine_in')
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('askodoxChatShopMenuTableScan'),
                  onPressed: () => context.push('/order-desk/enter'),
                  icon: const Icon(Icons.qr_code_scanner, size: 18),
                  label: Text(askodoxWords(te, 'టేబుల్ మీద QR స్కాన్ చేయండి (టేబుల్ నంబర్ దానంతట అదే)', 'Scan the QR on the table (fills the table number)')),
                ),
              ),
            if (_groups.length > 1 || _hasFoodMarks) ...[
              const SizedBox(height: 6),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  if (_hasFoodMarks) ...[
                    _foodChip('veg', askodoxWords(te, 'వెజ్', 'Veg'), AskodoxLook.adapt(const Color(0xFF2B8251))),
                    const SizedBox(width: 6),
                    _foodChip('nonveg', askodoxWords(te, 'నాన్-వెజ్', 'Non-veg'), AskodoxLook.adapt(const Color(0xFFCF2C17))),
                    const SizedBox(width: 10),
                  ],
                  if (_groups.length > 1)
                    for (final g in ['', ..._groups])
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          key: Key('askodoxChatShopMenuGroup-${g.isEmpty ? 'all' : g}'),
                          label: Text(g.isEmpty ? (askodoxWords(te, 'అన్నీ', 'All')) : g),
                          selected: _group == g,
                          onSelected: (_) => setState(() {
                            _group = g;
                            _all = false;
                          }),
                        ),
                      ),
                ]),
              ),
            ],
            for (final m in _shown.take(_all ? 500 : 8))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(children: [
                  Text(askodoxItemIcon('${m['name'] ?? ''}', nameTe: '${m['name_te'] ?? ''}'), style: const TextStyle(fontSize: 20)),
                  const SizedBox(width: 6),
                  if ('${m['food_type'] ?? ''}'.isNotEmpty) ...[
                    _foodDot('${m['food_type']}'),
                    const SizedBox(width: 6),
                  ],
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(
                          '${m['item_no'] != null ? '#${m['item_no']} ' : ''}${te && '${m['name_te'] ?? ''}'.isNotEmpty ? m['name_te'] : m['name']}',
                          style: TextStyle(
                              fontSize: AskodoxLook.fresh ? 16 : null,
                              fontWeight: FontWeight.w700, color: m['available'] == true ? null : AskodoxLook.adapt(const Color(0xFF54402D)))),
                      if (AskodoxLook.fresh)
                        Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                          Text(
                              m['available'] == true
                                  ? _rupees(askodoxPosInt(m['price_paise']))
                                  : askodoxWords(te, 'ఈరోజు అయిపోయింది', 'finished today'),
                              style: TextStyle(fontSize: 15, color: AskodoxLook.muted)),
                          FittedBox(fit: BoxFit.scaleDown, child: askodoxRatingLine(m['rating'], size: 13)),
                          if (askodoxOfferLabel(m, te).isNotEmpty)
                            Text('🏷 ${askodoxOfferLabel(m, te)}', style: TextStyle(fontSize: 14.5, color: AskodoxLook.good)),
                        ])
                      else Row(children: [
                        Text(
                            m['available'] == true
                                ? _rupees(askodoxPosInt(m['price_paise']))
                                : (askodoxWords(te, 'ఈరోజు అయిపోయింది', 'finished today')),
                            style: TextStyle(fontSize: 12.5, color: AskodoxLook.adapt(const Color(0xFF54402D)))),
                        const SizedBox(width: 8),
                        askodoxRatingLine(m['rating'], size: 11),
                        if (askodoxOfferLabel(m, te).isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text('🏷 ${askodoxOfferLabel(m, te)}',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, color: AskodoxLook.adapt(const Color(0xFF2B8251)), fontWeight: FontWeight.w700)),
                          ),
                        ],
                      ]),
                    ]),
                  ),
                  if (m['available'] == true && AskodoxLook.fresh)
                    AskodoxStepCount(
                      count: (_qty['${m['id']}'] ?? 0) == 0 ? '' : '${_qty['${m['id']}']}',
                      lessKey: Key('askodoxChatShopMenuLess-${m['id']}'),
                      moreKey: Key('askodoxChatShopMenu${(_qty['${m['id']}'] ?? 0) == 0 ? 'Add' : 'More'}-${m['id']}'),
                      onLess: () => _change('${m['id']}', -1),
                      onMore: () => _change('${m['id']}', 1),
                    )
                  else if (m['available'] == true)
                    Container(
                      decoration: BoxDecoration(
                          border: Border.all(color: AskodoxLook.line), borderRadius: BorderRadius.circular(18)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        InkWell(
                          key: Key('askodoxChatShopMenuLess-${m['id']}'),
                          customBorder: const CircleBorder(),
                          onTap: (_qty['${m['id']}'] ?? 0) == 0 ? null : () => _change('${m['id']}', -1),
                          child: Padding(
                            padding: const EdgeInsets.all(7),
                            child: Icon(Icons.remove,
                                size: 18,
                                color: (_qty['${m['id']}'] ?? 0) == 0 ? AskodoxLook.adapt(const Color(0xFF7B5E42)) : AskodoxLook.adapt(const Color(0xFF2B1A0B))),
                          ),
                        ),
                        SizedBox(
                          width: 22,
                          child: Text('${_qty['${m['id']}'] ?? 0}',
                              textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800)),
                        ),
                        InkWell(
                          key: Key('askodoxChatShopMenu${(_qty['${m['id']}'] ?? 0) == 0 ? 'Add' : 'More'}-${m['id']}'),
                          customBorder: const CircleBorder(),
                          onTap: () => _change('${m['id']}', 1),
                          child: Padding(
                            padding: EdgeInsets.all(7),
                            child: Icon(Icons.add, size: 18, color: AskodoxLook.adapt(const Color(0xFF0F5E63))),
                          ),
                        ),
                      ]),
                    ),
                ]),
              ),
            if (_focusOn && _focus.isNotEmpty)
              TextButton(
                key: const Key('askodoxChatShopMenuUnfocus'),
                onPressed: () => setState(() => _focusOn = false),
                child: Text(askodoxWords(te, 'మొత్తం మెనూ చూడండి ▾', 'See the whole menu ▾')),
              )
            else
            if (!_all && _shown.length > 8)
              TextButton(
                key: const Key('askodoxChatShopMenuAll'),
                onPressed: () => setState(() => _all = true),
                child: Text(te ? 'ఇంకా ${askodoxHowMany(_shown.length - 8, 'ఐటమ్', 'ఐటమ్స్')} ▾' : askodoxFill('{0} more items ▾', [_shown.length - 8])),
              )
            else if (more > 0)
              TextButton(
                key: const Key('askodoxChatShopMenuWhole'),
                onPressed: () => context.push('/order-desk?code=${Uri.encodeQueryComponent(_code)}'),
                child: Text(te ? 'మొత్తం మెనూ (+$more)' : askodoxFill('Whole menu (+{0})', [more])),
              ),
            if (askodoxEarlyAccessFull && _code.isNotEmpty)
              TextButton(
                key: const Key('askodoxChatShopMenuSeller'),
                onPressed: () => context.push('/shopkeeper-talk?code=${Uri.encodeQueryComponent(_code)}'),
                child: Text(askodoxWords(te, 'షాపుతో మాట్లాడుతూ కొనండి', 'Talk to the shop and buy')),
              ),
            const SizedBox(height: 4),
            if (_askSend && count > 0)
              AskodoxChatConfirmRow(
                kind: 'cart',
                lang: te ? 'te' : 'en',
                enabled: !_busy,
                onAnswer: _tapSend,
                onEdit: () => _tapSend(AskodoxConfirmAnswer.edit),
              ),
            FilledButton(
              key: const Key('askodoxChatShopMenuSend'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AskodoxLook.fresh ? 28 : 16))),
              onPressed: count == 0 || _busy ? null : _send,
              child: Text(count == 0
                  ? (askodoxWords(te, 'ఐటమ్స్ చేర్చండి, లేదా కింద చెప్పండి', 'Add items, or say them below'))
                  : '${te ? askodoxHowMany(count, 'ఐటమ్', 'ఐటమ్స్') : askodoxFill('{0} items', [count])} · ${_rupees(_total)} · ${_kindLabel(_kind)}${AskodoxLook.fresh ? ' · ' : ' — '}${askodoxWords(te, 'ఆర్డర్ పెట్టు', 'Place order')}',
                  textAlign: AskodoxLook.fresh ? TextAlign.center : null),
            ),
            if (count > 0 && _kind != 'dine_in' && _orderId == null)
              TextButton(
                key: const Key('askodoxChatShopMenuToCart'),
                onPressed: _busy ? null : _toCart,
                child: Text(askodoxWords(te, 'కార్ట్‌లో పెట్టు (ఇంకో షాప్ కూడా కలిపి ఒకేసారి కట్టొచ్చు)', 'Put in cart (add other shops, pay once)')),
              ),
          ] else
            Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('${widget.card['message'] ?? ''}', style: TextStyle(fontSize: AskodoxLook.fresh ? 16 : 13))),
        ]),
      ),
    );
  }
}
