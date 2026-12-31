import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../core/flags/early_access.dart' show askodoxEarlyAccessFull;
import '../../../core/providers/backend_providers.dart';
import '../../../shared/widgets/video_viewer.dart' show askodoxOpenVideo;
import '../../../shared/widgets/chat_pins.dart' show askodoxLiveOrdersProvider;
import '../../pos/data/pos_repository.dart';
import '../../pos/domain/marketplace_view.dart';
import '../../pos/domain/pos_item_icons.dart';
import '../../pos/presentation/pos_common.dart';
import '../../pos/presentation/shop_rating_screens.dart' show askodoxRatingLine;
import '../../pos/domain/shop_forms.dart';
import '../../bargain/bargain.dart';
import '../../bargain/group_buy.dart';
import 'marketplace_widgets.dart';
import '../../change_money/change_money.dart';
import '../../turn_view/turn_view.dart' show askodoxOpenTurn;
import '../../item_page/item_math.dart';
import '../../item_page/item_page.dart';
import '../../item_page/liked_items.dart';
import 'step_kit.dart';
import '../../../core/i18n/app_words.dart';
import '../../../shared/maps/filled_address_ask.dart';
import '../../../shared/maps/place_row.dart';
import '../../../shared/widgets/net_picture.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../../core/i18n/how_many.dart';

/// Owner 2026-11-25 (3-step design, batch 38): the customer's menu & order page `/order-desk`.
/// 1 what would you like (ONE list of the shop's menu: tap = one more, hold = less / note; the mic is the same
/// receptionist) -> 2 how do you want it (eat here / takeaway / delivery; delivery asks the address or a map pin) ->
/// 3 ONE big total + the chosen items, ONE big Send order. You pay the shop directly. The old page's own parts (visit
/// count + your usual, the shop's stars, menu group chips, item stars) moved here and the old page was removed
/// 2026-12-11 (stage 2 of tester advice 25).
class AskodoxOrderDeskStepsScreen extends ConsumerStatefulWidget {
  const AskodoxOrderDeskStepsScreen({super.key, required this.code, this.kind = '', this.cart = ''});
  final String code;

  /// From the chat's menu card: the way chosen there and the cart ("productId:qty,productId:qty").
  final String kind;
  final String cart;

  @override
  ConsumerState<AskodoxOrderDeskStepsScreen> createState() => _OrderDeskStepsState();
}

class _OrderDeskStepsState extends ConsumerState<AskodoxOrderDeskStepsScreen> {
  AskodoxJson? _data;
  Object? _error;
  final _qty = <String, double>{};
  final _itemNote = <String, String>{};
  /// Prices agreed with this shop (pos_bargain.py): product id -> the deal, used on this order.
  final _deal = <String, AskodoxJson>{};
  final _search = TextEditingController();
  final _note = TextEditingController();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();
  final _landmark = TextEditingController();
  final _notes = TextEditingController();
  int _step = 1;
  String _kind = 'takeaway';
  String _reply = '';
  bool _vegOnly = false;
  /// The menu group chosen on the chips ('' = all); search words look in every group.
  String _group = '';
  static const _likedOnly = '♥';
  LatLng? _at;
  // The last delivery's place as this page filled it: other words, or a place far from it, take its parts away again.
  String _filledAddress = '';
  String _filledLandmark = '';
  bool _lastPlaceLooked = false;
  bool _busy = false;
  String _txn = askodoxNewTxnId();

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _address.addListener(_addressWords);
    unawaited(_load());
  }

  @override
  void dispose() {
    for (final c in [_search, _note, _name, _phone, _address, _landmark, _notes]) {
      c.dispose();
    }
    super.dispose();
  }

  /// "Try it" (owner 2026-11-26): how this shop's items can be shown -- from its Business Kit: on_me / in_home / '' (none).
  String get _tryOn => '${_data?['try_on'] ?? ''}';

  /// The item's own photo (public, like the shop page photos); '' when it has none.
  String _photoUrl(AskodoxJson m) {
    if (m['has_photo'] != true) return '';
    final shop = '${(_data?['business'] as Map?)?['id'] ?? ''}';
    if (shop.isEmpty) return '';
    final base = ref.read(appConfigProvider).apiBaseUrl;
    final at = '${m['photo_at'] ?? ''}'; // a new photo has a new address, so the one kept on the phone is not shown for it
    final path = '/api/pos/shops/$shop/photo/product/${m['id']}${at.isEmpty ? '' : '?v=${Uri.encodeQueryComponent(at)}'}';
    return base == null ? path : base.resolve(path).toString();
  }

  /// The item's own short reel from the shop video (owner 2026-12-04), played in the app.
  Widget? _clipButton(AskodoxJson m, bool te) {
    if (m['has_clip'] != true) return null;
    final shop = '${(_data?['business'] as Map?)?['id'] ?? ''}';
    final base = ref.read(appConfigProvider).apiBaseUrl;
    if (shop.isEmpty || base == null) return null;
    final uri = base.resolve('/api/pos/shops/$shop/clip/${m['id']}');
    return IconButton(
      key: Key('askodoxOrderDeskStepsClip-${m['id']}'),
      tooltip: askodoxWords(te, 'వీడియో చూడు', 'Watch'),
      icon: const Icon(Icons.play_circle_outline_rounded, size: 24),
      onPressed: () => askodoxOpenVideo(context, uri, title: _itemName(m)),
    );
  }

  /// The item turned by the finger and zoomed (owner 2026-12-31).
  Widget? _turnButton(AskodoxJson m, bool te) {
    final turn = '${m['turn'] ?? ''}';
    if (turn.isEmpty) return null;
    return TextButton.icon(
      key: Key('askodoxOrderDeskStepsTurn-${m['id']}'),
      style: TextButton.styleFrom(minimumSize: const Size(48, 44), padding: const EdgeInsets.symmetric(horizontal: 8)),
      icon: const Icon(Icons.view_in_ar_outlined, size: 20),
      label: Text(askodoxWords(te, 'తిప్పి చూడు', 'Turn and see')),
      onPressed: () => askodoxOpenTurn(context, turn, _itemName(m)),
    );
  }

  /// In the old look a row has one place for a button: turning says the most about a thing.
  Widget? _rowButton(AskodoxJson m, bool te, {bool ask = false}) {
    if ('${m['turn'] ?? ''}'.isEmpty) return ask ? _clipButton(m, te) : _tryButton(m, te);
    return IconButton(
      key: Key('askodoxOrderDeskStepsTurn-${m['id']}'),
      tooltip: askodoxWords(te, 'తిప్పి చూడు', 'Turn and see'),
      icon: const Icon(Icons.view_in_ar_outlined, size: 24),
      onPressed: () => askodoxOpenTurn(context, '${m['turn']}', _itemName(m)),
    );
  }

  /// The small "Try it" button on an item with a photo, only in a shop whose kit offers it.
  Widget? _tryButton(AskodoxJson m, bool te) {
    final url = _photoUrl(m);
    if (_tryOn.isEmpty || !url.startsWith('https://')) return _clipButton(m, te);
    return IconButton(
      key: Key('askodoxOrderDeskStepsTry-${m['id']}'),
      tooltip: askodoxWords(te, 'ట్రై చేసి చూడు', 'Try it'),
      icon: const Icon(Icons.checkroom_rounded, size: 22),
      onPressed: () => context.push(Uri(path: '/try-on', queryParameters: {
        'image': url,
        'name': _itemName(m),
        'mode': _tryOn,
      }).toString()),
    );
  }

  List<String> get _modes => ((_data?['modes'] as List?) ?? const []).map((e) => '$e').toList();
  List<AskodoxJson> get _menu => askodoxPosList(_data?['menu']);
  List<String> get _groups => [for (final g in {for (final m in _menu) '${m['menu_group'] ?? ''}'.trim()}) g];
  bool get _hasFoodMarks => _menu.any((m) => '${m['food_type'] ?? ''}'.isNotEmpty);

  Future<void> _load() async {
    try {
      final data = await _repo.deskResolve(widget.code);
      if (!mounted) return;
      setState(() {
        _data = data;
        _error = null;
        final modes = _modes;
        _kind = modes.contains('dine_in') ? 'dine_in' : (modes.contains('takeaway') || modes.isEmpty ? 'takeaway' : modes.first);
        if (modes.contains(widget.kind)) _kind = widget.kind;
        if (_qty.isEmpty) {
          for (final part in widget.cart.split(',')) {
            final at = part.lastIndexOf(':');
            if (at <= 0) continue;
            final id = part.substring(0, at);
            final qty = double.tryParse(part.substring(at + 1)) ?? 0;
            final item = _item(id);
            if (item != null && item['available'] == true && item['ask_price'] != true && qty > 0 && qty <= 50) _qty[id] = qty;
          }
          // The chat's menu card already chose the items: go on to the next question.
          if (_qty.isNotEmpty) _step = modes.contains(widget.kind) && widget.kind != 'delivery' ? 3 : 2;
        }
      });
      unawaited(_loadDeals());
      if (_step == 2 && _kind == 'delivery') unawaited(_fillLastPlace());
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  String get _shopId => '${(_data?['business'] as Map?)?['id'] ?? ''}';

  /// Prices this shop already agreed to (an owner's later yes arrives here too).
  Future<void> _loadDeals() async {
    if (_shopId.isEmpty) return;
    try {
      final out = await _repo.myBargains(_shopId);
      if (!mounted) return;
      setState(() {
        for (final b in askodoxPosList(out['bargains'])) {
          if ('${b['status']}' == 'accepted') _deal['${b['product_id']}'] = b;
        }
      });
    } catch (_) {}
  }

  Future<void> _askPrice(String id, AskodoxJson item, {double? qty}) async {
    if (_shopId.isEmpty) return;
    final have = qty ?? _qty[id] ?? 1;
    final deal = await askodoxAskPrice(context, ref, businessId: _shopId, item: item, qty: have <= 0 ? 1 : have, te: _te);
    if (deal != null && mounted) {
      setState(() {
        _deal[id] = deal;
        _txn = askodoxNewTxnId();
      });
      askodoxPosSnack(context, askodoxWords(_te, '🤝 ఒప్పుకున్నారు: ఈ ఆర్డర్‌లో ఆ ధర వస్తుంది.', '🤝 Agreed: that price comes in this order.'));
    }
  }

  /// The menu's row of a line: a line is an item, or one way of it (`id~size.full,extra.egg`, item_math.dart).
  AskodoxJson? _item(String key) {
    final id = askodoxKeyItem(key);
    for (final m in _menu) {
      if ('${m['id']}' == id) return m;
    }
    return null;
  }

  AskodoxJson? _dealOf(String key) => _deal[askodoxKeyItem(key)];

  /// The lines of one item, in the order they were chosen.
  List<String> _waysOf(String id) => [for (final k in _qty.keys) if (askodoxKeyItem(k) == id) k];

  int _linePaise(String key, double q) {
    final item = _item(key);
    return item == null ? 0 : askodoxLinePaise(item, askodoxKeyPicks(key), q, agreedPaise: askodoxDealPrice(_dealOf(key), q));
  }

  /// What was chosen for a line and its note, in words ("ఫుల్ ప్లేట్, ఎగ్ · తక్కువ కారం").
  String _wayWords(String key) => [
        askodoxPickedWords(_item(key), askodoxKeyPicks(key), Localizations.localeOf(context).languageCode),
        _itemNote[key] ?? '',
      ].where((t) => t.isNotEmpty).join(' · ');

  /// THE ITEM'S OWN PAGE (owner 2026-12-31): big photo, choices, extras. [line] = the line to change; without it the one line
  /// this item has, else a new one. A second way of the same item is a second line.
  Future<void> _openItem(String id, {String? line, bool another = false}) async {
    final item = _item(id);
    if (item == null || item['available'] != true || item['ask_price'] == true) return;
    final ways = _waysOf(id);
    final key = line ?? (!another && ways.length == 1 ? ways.first : null);
    final te = _te;
    final liked = ref.read(askodoxLikedItemsProvider);
    final mark = '$_shopId:$id';
    final way = await AskodoxItemPage.open(
        context,
        AskodoxItemPage(
          item: item,
          photos: _photosOf(item),
          pattern: '/order-desk',
          shop: '${askodoxPosMap(_data?['business'])['name'] ?? ''}',
          link: '${askodoxPosMap(_data?['business'])['link'] ?? ''}',
          boxes: _boxes(te),
          doors: _doors(id, item, te),
          agreed: (q) => askodoxDealPrice(_deal[id], q),
          liked: liked.contains(mark),
          onLike: (on) => ref.read(askodoxLikedItemsProvider.notifier).set(mark, on),
          start: key == null ? null : (picks: askodoxKeyPicks(key), qty: _qty[key] ?? 1, note: _itemNote[key] ?? ''),
        ));
    if (way == null || !mounted) return;
    setState(() {
      if (key != null) {
        _qty.remove(key);
        _itemNote.remove(key);
      }
      if (way.qty > 0) {
        final to = askodoxItemKey(id, way.picks);
        final sum = (_qty[to] ?? 0) + way.qty;
        _qty[to] = sum > 50 ? 50 : sum;
        if (way.note.isNotEmpty) _itemNote[to] = way.note;
      }
      _txn = askodoxNewTxnId();
    });
  }

  List<String> _photosOf(AskodoxJson m) {
    final first = _photoUrl(m);
    final base = ref.read(appConfigProvider).apiBaseUrl;
    return [
      if (first.isNotEmpty) first,
      if (_shopId.isNotEmpty)
        for (final p in (m['photos'] as List?) ?? const [])
          base == null ? '/api/pos/shops/$_shopId/photo/more/$p' : base.resolve('/api/pos/shops/$_shopId/photo/more/$p').toString(),
    ];
  }

  /// When it comes, what the bringing costs, whose it is: each only when it is known.
  List<AskodoxItemBox> _boxes(bool te) {
    final brings = askodoxPosMap(_data?['brings']);
    final way = _modes.contains('dine_in') ? '' : (_kind == 'delivery' || _modes.contains('delivery') ? 'delivery' : 'takeaway');
    final comes = askodoxPosMap(brings[way]);
    final minutes = askodoxPosInt(comes['minutes']);
    final said = '${comes[te ? 'te' : 'en'] ?? ''}'.trim();
    final fee = brings['fee_paise'];
    return [
      if (minutes > 0 || said.isNotEmpty)
        (
          icon: Icons.schedule_rounded,
          label: way == 'delivery' ? askodoxWords(te, 'ఇంటికి', 'At your door') : askodoxWords(te, 'రెడీ', 'Ready'),
          value: minutes > 0 ? (te ? '$minutes నిమిషాలు' : askodoxFill('{0} minutes', [minutes])) : said,
        ),
      if (way == 'delivery' && fee is num)
        (
          icon: Icons.delivery_dining_rounded,
          label: askodoxWords(te, 'డెలివరీ', 'Delivery'),
          value: fee > 0 ? askodoxStepPaise(fee.round()) : askodoxWords(te, 'ఉచితం', 'Free'),
        ),
      (
        icon: Icons.storefront_rounded,
        label: askodoxWords(te, 'షాపు', 'Shop'),
        value: '${askodoxPosMap(_data?['business'])['name'] ?? ''}',
      ),
    ];
  }

  List<AskodoxItemDoor> _doors(String id, AskodoxJson m, bool te) {
    final base = ref.read(appConfigProvider).apiBaseUrl;
    final turn = '${m['turn'] ?? ''}', photo = _photoUrl(m);
    return [
      if (m['has_clip'] == true && base != null && _shopId.isNotEmpty)
        AskodoxItemDoor('video', Icons.play_circle_outline_rounded, askodoxWords(te, 'వీడియో', 'Video'),
            (c, _) async => askodoxOpenVideo(c, base.resolve('/api/pos/shops/$_shopId/clip/$id'), title: _itemName(m))),
      if (turn.isNotEmpty)
        AskodoxItemDoor('turn', Icons.view_in_ar_outlined, askodoxWords(te, 'తిప్పి చూడు', 'Turn and see'),
            (c, _) async => askodoxOpenTurn(c, turn, _itemName(m))),
      if (_tryOn.isNotEmpty && photo.startsWith('https://'))
        AskodoxItemDoor(
            'try',
            Icons.checkroom_rounded,
            _tryOn == 'in_home' ? askodoxWords(te, 'మా ఇంట్లో చూడు', 'See it at home') : askodoxWords(te, 'నాకు ఎలా ఉంటుంది', 'See it on me'),
            (c, _) async => c.push(Uri(path: '/try-on', queryParameters: {'image': photo, 'name': _itemName(m), 'mode': _tryOn}).toString())),
      AskodoxItemDoor('bargain', Icons.handshake_rounded, askodoxWords(te, 'ధర తగ్గిస్తారా?', 'A better price?'),
          (_, qty) => _askPrice(id, m, qty: qty)),
    ];
  }

  /// `+` on the row: one more of what is already chosen; an item that asks "which size?" opens its page the first time.
  void _plus(String id) {
    final ways = _waysOf(id);
    if (AskodoxLook.fresh && ways.isEmpty && askodoxAsksOne(_item(id))) {
      unawaited(_openItem(id));
      return;
    }
    final item = _item(id);
    _change(ways.isEmpty ? id : ways.last, item == null || ways.isEmpty ? 1 : askodoxQtyStep(item));
  }

  void _minus(String id) {
    final ways = _waysOf(id), item = _item(id);
    if (ways.isNotEmpty) _change(ways.last, item == null ? -1 : -askodoxQtyStep(item));
  }

  String _itemName(AskodoxJson item) =>
      _te && '${item['name_te'] ?? ''}'.isNotEmpty ? '${item['name_te']}' : '${item['name'] ?? ''}';

  String _kindLabel(String kind, bool te) => switch (kind) {
        'dine_in' => askodoxWords(te, 'ఇక్కడ తింటాను', 'Dine in'),
        'delivery' => askodoxWords(te, 'డెలివరీ', 'Delivery'),
        _ => askodoxWords(te, 'పార్సిల్', 'Takeaway'),
      };

  /// What the customer will hand over in cash (owner 2026-12-25); 0 = not said, never needed to send the order.
  int _cashNote = 0;

  int get _total {
    var sum = 0;
    _qty.forEach((key, q) => sum += _linePaise(key, q));
    return sum;
  }

  int get _count => _qty.entries.fold(0, (n, e) => n + askodoxLineCount(_item(e.key), e.value));

  void _change(String id, double by) {
    setState(() {
      final next = (_qty[id] ?? 0) + by;
      if (next <= 0) {
        _qty.remove(id);
        _itemNote.remove(id);
      } else {
        _qty[id] = next > 50 ? 50 : next;
      }
      _txn = askodoxNewTxnId();
    });
  }

  bool _shows(AskodoxJson m) {
    if (_vegOnly && m['food_type'] != 'veg') return false;
    final q = _search.text.trim().toLowerCase();
    if (q.isEmpty && _group == _likedOnly) return ref.read(askodoxLikedItemsProvider).contains('$_shopId:${m['id']}');
    if (q.isEmpty) return _group.isEmpty || '${m['menu_group'] ?? ''}'.trim() == _group;
    return '${m['name'] ?? ''}'.toLowerCase().contains(q) ||
        '${m['name_te'] ?? ''}'.contains(q) ||
        '${m['item_no'] ?? ''}' == q ||
        '${m['menu_group'] ?? ''}'.toLowerCase().contains(q);
  }

  List<AskodoxJson> _cartJson() => [
        for (final e in _qty.entries)
          {'product_id': askodoxKeyItem(e.key), 'qty': e.value < 1 ? 1 : e.value.round(), 'price_paise': askodoxPosInt(_item(e.key)?['price_paise'])}
      ];

  /// The receptionist: the same call as the old page. It fills the list; only "that's all" sends the order.
  Future<void> _ask(String text) async {
    final te = _te;
    final said = text.trim();
    if (said.isEmpty) return;
    try {
      final out = await _repo.deskAssist(widget.code, said, _cartJson(), te: te);
      if (!mounted) return;
      setState(() {
        _reply = '${out['reply'] ?? ''}';
        if (out['clear'] == true) _qty.clear();
        for (final id in (out['remove'] as List? ?? const [])) {
          _waysOf('$id').forEach(_qty.remove);
        }
        for (final line in askodoxPosList(out['add'])) {
          final id = '${line['product_id']}';
          if (_item(id) == null) continue;
          // "one more biryani": more of the way already chosen; a new one starts at its own price, its page tells the rest.
          final ways = _waysOf(id);
          final key = ways.isEmpty ? askodoxItemKey(id, AskodoxLook.fresh ? askodoxFirstPicks(_item(id)!) : const []) : ways.last;
          _qty[key] = (_qty[key] ?? 0) + askodoxPosInt(line['qty']).toDouble();
        }
        final who = '${out['name'] ?? ''}';
        if (who.isNotEmpty && _name.text.trim().isEmpty) _name.text = who;
        _txn = askodoxNewTxnId();
      });
      if (out['confirm'] == true) await _place();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  /// The person's own last delivery place, put in the boxes only while they are on the screen: never sent unseen.
  Future<void> _fillLastPlace() async {
    if (_lastPlaceLooked) return;
    _lastPlaceLooked = true;
    try {
      final mine = await _repo.deskMine();
      if (!mounted || _address.text.trim().isNotEmpty || _at != null) return;
      if (_step != 2 || _kind != 'delivery') {
        _lastPlaceLooked = false;
        return;
      }
      for (final o in mine) {
        final address = '${o['address'] ?? ''}'.trim();
        if (o['kind'] != 'delivery' || address.length < 6) continue;
        final lat = o['lat'], lng = o['lng'];
        setState(() {
          _filledAddress = _address.text = address;
          _filledLandmark = '${o['landmark'] ?? ''}'.trim();
          if (_landmark.text.trim().isEmpty) _landmark.text = _filledLandmark;
          _at = lat is num && lng is num && (lat != 0 || lng != 0) ? LatLng(lat.toDouble(), lng.toDouble()) : null;
        });
        return;
      }
    } catch (_) {} // signed out / no net: the place is simply asked
  }

  void _dropFilledLandmark() {
    if (_filledLandmark.isNotEmpty && askodoxWordsKeepPin(_filledLandmark, _landmark.text)) _landmark.clear();
    _filledLandmark = '';
  }

  void _addressWords() {
    if (_filledAddress.isEmpty || askodoxWordsKeepPin(_filledAddress, _address.text)) return;
    _filledAddress = '';
    _dropFilledLandmark();
  }

  Future<void> _pointed(LatLng? at) async {
    if (at != null && askodoxMaybeOtherPlace(filled: _filledAddress, words: _address.text, before: _at, at: at)) {
      final got = await askodoxAskFilledAddress(context, words: _address.text, at: at, te: _te, title: _mapTitle);
      if (got == null || !mounted) return;
      setState(() {
        _address.text = got.$1; // other words take the old landmark away too
        _at = got.$2;
      });
      return;
    }
    setState(() => _at = at);
  }

  String get _mapTitle => askodoxWords(_te, 'డెలివరీ చోటు', 'Delivery spot');

  /// Owner 2026-12-11: put the chosen items (or one) in the ONE cart that spans shops, then open it.
  Future<void> _toCart({String? only}) async {
    if (_shopId.isEmpty) return;
    final picks = {for (final e in _qty.entries) if (only == null || e.key == only) e.key: e.value};
    // The cart of many shops knows an item's own price only: what was chosen for more money is ordered here.
    if (picks.keys.any((k) => askodoxPickedAnswers(_item(k), askodoxKeyPicks(k)).any((a) => askodoxPosInt(a.$2['add_paise']) > 0))) {
      askodoxPosSnack(context,
          askodoxWords(_te, 'మీరు ఎంచుకున్న సైజు / ఎక్స్‌ట్రాలు ఇక్కడే ఆర్డర్ చేయాలి.', 'The size / extras you chose are ordered here.'));
      return;
    }
    if (only != null && (picks[only] ?? 0) <= 0) picks[only] = 1;
    if (picks.isEmpty) {
      askodoxPosSnack(context, askodoxBoth(_te, 'ముందు ఐటమ్స్ ఎంచుకోండి', 'Choose items first'));
      return;
    }
    try {
      for (final e in picks.entries) {
        await _repo.cartSet(_shopId, askodoxKeyItem(e.key), e.value, note: _wayWords(e.key));
      }
      if (mounted) unawaited(context.push('/cart'));
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    }
  }

  Future<void> _place({bool payFirstOk = false}) async {
    final te = _te;
    if (_qty.isEmpty) {
      askodoxPosSnack(context, askodoxWords(te, 'ముందు ఐటమ్స్ ఎంచుకోండి.', 'Choose items first.'));
      return;
    }
    setState(() => _busy = true);
    try {
      final order = await _repo.deskPlace({
        'code': widget.code,
        'items': [
          for (final e in _qty.entries)
            {
              'product_id': askodoxKeyItem(e.key),
              'qty': e.value,
              if (askodoxKeyPicks(e.key).isNotEmpty) 'choices': askodoxKeyPicks(e.key),
              if ((_itemNote[e.key] ?? '').isNotEmpty) 'note': _itemNote[e.key],
              if (askodoxDealPrice(_dealOf(e.key), e.value) != null) 'deal_id': _dealOf(e.key)!['id'],
            },
        ],
        'kind': _kind,
        'name': _name.text.trim(),
        'phone': _phone.text.trim(),
        // Only a delivery tells where the person lives.
        'address': _kind == 'delivery' ? _address.text.trim() : '',
        'landmark': _kind == 'delivery' ? _landmark.text.trim() : '',
        'lat': _kind == 'delivery' ? _at?.latitude : null,
        'lng': _kind == 'delivery' ? _at?.longitude : null,
        'notes': _notes.text.trim(),
        'client_txn_id': _txn,
        'pay_first_ask': true,
        if (payFirstOk) 'pay_first_ok': true,
        if (_kind == 'delivery' && _cashNote != 0 && _cashNote != askodoxCashUpi) 'cash_note_paise': _cashNote,
      });
      if (_kind == 'delivery' && _cashNote == askodoxCashUpi) {
        try {
          await _repo.deskPayChoice('${order['id']}', 'online');
        } catch (_) {}
      }
      if (mounted) await ref.read(askodoxLiveOrdersProvider.notifier).refresh();
      if (mounted) context.pushReplacement('/order-desk/track/${order['id']}');
    } on AskodoxPosException catch (e) {
      if (!mounted) return;
      if (e.code == 'pay_first') {
        // Owner 2026-12-22: this shop asks for the money first. It is said before anything is sent; nothing is forced.
        final answer = await askodoxAskYesNoStop(context, keyPrefix: 'askodoxOrderDeskPayFirst', text: askodoxPayFirstAsk(e, te));
        if (!mounted) return;
        if (answer == 'yes') {
          await _place(payFirstOk: true);
        } else if (answer == 'edit') {
          setState(() => _step = 2);
          askodoxPosSnack(context, askodoxWords(te, 'పార్సిల్ / డెలివరీ ఇక్కడ మార్చండి.', 'Change takeaway / delivery here.'));
        } else if (answer == 'no') {
          askodoxPosSnack(context, askodoxWords(te, 'ఆర్డర్ పంపలేదు.', 'The order was not sent.'));
        }
        return;
      }
      final short = askodoxShortFrom(e);
      if (short != null && short.productId.isNotEmpty) {
        final answer = await askodoxAskYesNoStop(context, keyPrefix: 'askodoxOrderDeskShort', text: short.question());
        if (!mounted) return;
        if (answer == 'yes') {
          setState(() {
            final ways = _waysOf(short.productId);
            ways.skip(short.left <= 0 ? 0 : 1).forEach(_qty.remove);
            if (short.left > 0) _qty[ways.isEmpty ? short.productId : ways.first] = short.left;
            _txn = askodoxNewTxnId();
          });
          await _place();
        } else if (answer == 'edit') {
          // సరిచెయ్యి (owner 2026-12-20: no ఆపు): back to the items to change the count or pick another one.
          setState(() => _step = 1);
          askodoxPosSnack(context, askodoxWords(te, 'ఇక్కడ ఎన్ని కావాలో మార్చండి.', 'Change how many here.'));
        } else if (answer == 'no') {
          if (context.canPop()) context.pop();
        }
        return;
      }
      if (e.code == 'choice') {
        // The shop changed what one can choose: its page is read again, and a line that is no longer possible goes.
        askodoxPosSnack(context, e.message(te));
        await _load();
        if (!mounted) return;
        setState(() {
          _qty.removeWhere((k, _) => askodoxPickedAnswers(_item(k), askodoxKeyPicks(k)).length != askodoxKeyPicks(k).length);
          _step = 1;
        });
      } else if (e.code == 'address') {
        setState(() => _step = 2);
        askodoxPosSnack(context, askodoxWords(te, 'డెలివరీకి అడ్రస్ రాయండి (లేదా మ్యాప్‌లో పిన్ పెట్టండి).', 'Delivery needs an address (or a map pin).'));
      } else {
        askodoxPosSnack(context, e.message(te));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// One chosen item: one less / one more and a note for the kitchen (a common one or your own).
  void _itemSheet(String id) {
    final te = _te;
    final item = _item(id);
    if (item == null) return;
    _note.text = _itemNote[id] ?? '';
    final quick = te
        ? ['తక్కువ కారం', 'ఎక్కువ కారం', 'ఉల్లిపాయ వద్దు', 'తక్కువ నూనె', 'ముందు ఇవ్వండి']
        : ['Less spicy', 'More spicy', 'No onion', 'Less oil', 'Serve first'];
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.viewInsetsOf(ctx).bottom),
          child: StatefulBuilder(
            builder: (ctx, setSheet) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_itemName(item), style: TextStyle(fontSize: 20, fontWeight: AskodoxLook.fresh ? FontWeight.w700 : FontWeight.w900)),
              Text('${askodoxStepPaise(askodoxPosInt(item['price_paise']))} / ${askodoxUnitWord('${item['unit'] ?? ''}', te)} · ×${askodoxHowMuch(_qty[id] ?? 0)}',
                  key: const Key('askodoxOrderDeskStepsSheetQty'), style: const TextStyle(fontSize: 15)),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: Key('askodoxOrderDeskStepsLess-$id'),
                    onPressed: () {
                      _change(id, -1);
                      if ((_qty[id] ?? 0) <= 0) {
                        Navigator.pop(ctx);
                      } else {
                        setSheet(() {});
                      }
                    },
                    icon: const Icon(Icons.remove_rounded),
                    label: Text(askodoxWords(te, 'ఒకటి తగ్గించు', 'One less')),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    key: Key('askodoxOrderDeskStepsMore-$id'),
                    onPressed: () {
                      _change(id, 1);
                      setSheet(() {});
                    },
                    icon: const Icon(Icons.add_rounded),
                    label: Text(askodoxWords(te, 'ఒకటి పెంచు', 'One more')),
                  ),
                ),
              ]),
              const SizedBox(height: 8),
              if (askodoxDealPrice(_dealOf(id), _qty[id] ?? 0) != null)
                Text('🤝 ${askodoxWords(te, 'ఒప్పుకున్న ధర', 'Agreed price')} ${askodoxStepPaise(askodoxDealPrice(_dealOf(id), _qty[id] ?? 0)!)}',
                    style: const TextStyle(fontWeight: FontWeight.w800))
              else
                TextButton.icon(
                  key: Key('askodoxOrderDeskStepsBargain-$id'),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _askPrice(askodoxKeyItem(id), item, qty: _qty[id]);
                  },
                  icon: const Icon(Icons.handshake_rounded),
                  label: Text(askodoxWords(te, 'ధర తగ్గించగలరా? అడుగు', 'Ask for a better price')),
                ),
              TextButton.icon(
                key: Key('askodoxOrderDeskStepsCart-$id'),
                onPressed: () {
                  Navigator.pop(ctx);
                  unawaited(_toCart(only: id));
                },
                icon: const Icon(Icons.add_shopping_cart),
                label: Text(askodoxBoth(te, 'కార్ట్‌లో పెట్టు', 'Add to cart')),
              ),
              TextButton.icon(
                key: Key('askodoxOrderDeskStepsGroup-$id'),
                onPressed: () {
                  Navigator.pop(ctx);
                  if (_shopId.isNotEmpty) askodoxStartGroupBuy(context, ref, businessId: _shopId, item: item, te: te);
                },
                icon: const Icon(Icons.groups_rounded),
                label: Text(askodoxWords(te, 'పక్కవాళ్లతో కలిసి కొను (బల్క్ ధర)', 'Buy together with neighbours (bulk price)')),
              ),
              const SizedBox(height: 4),
              Wrap(spacing: 6, runSpacing: 4, children: [
                for (final q in quick) ActionChip(label: Text(q), onPressed: () => _note.text = q),
              ]),
              const SizedBox(height: 8),
              TextField(
                key: const Key('askodoxOrderDeskStepsNoteBox'),
                controller: _note,
                maxLength: 120,
                decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(te, 'వంటగదికి నోట్', 'Note for the kitchen')),
              ),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const Key('askodoxOrderDeskStepsNoteOk'),
                  onPressed: () {
                    final text = _note.text.trim();
                    setState(() {
                      if (text.isEmpty || !_qty.containsKey(id)) {
                        _itemNote.remove(id);
                      } else {
                        _itemNote[id] = text;
                      }
                      _txn = askodoxNewTxnId();
                    });
                    Navigator.pop(ctx);
                  },
                  child: Text(askodoxWords(te, 'సరే', 'Done')),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  /// Optional: who it is for and one line for the kitchen.
  void _whoSheet() {
    final te = _te;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.viewInsetsOf(ctx).bottom),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                key: const Key('askodoxOrderDeskStepsName'),
                controller: _name,
                decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(te, 'మీ పేరు (ఇష్టమైతే)', 'Your name (optional)'))),
            const SizedBox(height: 8),
            TextField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(te, 'ఫోన్ (ఇష్టమైతే)', 'Phone (optional)'))),
            const SizedBox(height: 8),
            TextField(
                controller: _notes,
                decoration:
                    InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(te, 'షాప్‌కి నోట్ (కారం తక్కువ…)', 'Note for the kitchen'))),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                  onPressed: () {
                    Navigator.pop(ctx);
                    setState(() {});
                  },
                  child: Text(askodoxWords(te, 'సరే', 'Done'))),
            ),
          ]),
        ),
      ),
    );
  }

  void _repeatLast() {
    final last = askodoxPosList(_data?['last_items']);
    setState(() {
      for (final l in last) {
        final id = '${l['product_id']}';
        final item = _item(id);
        if (item == null) continue;
        _waysOf(id).forEach(_qty.remove);
        _qty[askodoxItemKey(id, AskodoxLook.fresh ? askodoxFirstPicks(item) : const [])] = (l['qty'] as num).toDouble();
      }
      _txn = askodoxNewTxnId();
    });
  }

  void _next() {
    final te = _te;
    if (_step == 1) {
      if (_qty.isEmpty) {
        askodoxPosSnack(context, askodoxWords(te, 'ముందు ఐటమ్స్ ఎంచుకోండి.', 'Choose items first.'));
        return;
      }
      // One way only and it is not delivery: nothing to ask.
      final modes = _modes;
      setState(() => _step = modes.length <= 1 && _kind != 'delivery' ? 3 : 2);
      if (_step == 2 && _kind == 'delivery') unawaited(_fillLastPlace());
    } else if (_step == 2) {
      if (_kind == 'delivery' && _address.text.trim().isEmpty && _at == null) {
        askodoxPosSnack(context, askodoxWords(te, 'డెలివరీకి అడ్రస్ రాయండి (లేదా మ్యాప్‌లో పిన్ పెట్టండి).', 'Delivery needs an address (or a map pin).'));
        return;
      }
      setState(() => _step = 3);
    }
  }

  void _back() {
    if (_step == 3) {
      setState(() => _step = _modes.length <= 1 && _kind != 'delivery' ? 1 : 2);
    } else {
      setState(() => _step = 1);
    }
  }

  /// The new look's menu row: picture, name, price, and "− 2 +" where the thumb is. The whole row still adds one; a note
  /// has its own word (nobody finds "press and hold").
  Widget _calmRow(AskodoxJson m, bool te) {
    final id = '${m['id']}';
    final ways = _waysOf(id);
    final q = ways.fold<double>(0, (sum, k) => sum + _qty[k]!);
    final available = m['available'] == true;
    final ask = m['ask_price'] == true;
    final liked = ref.watch(askodoxLikedItemsProvider).contains('$_shopId:$id');
    final mark = '${m['food_type'] ?? ''}';
    final photo = _photoUrl(m);
    final icon = Text(askodoxItemIcon('${m['name'] ?? ''}', nameTe: '${m['name_te'] ?? ''}'), style: const TextStyle(fontSize: 26));
    final said = ways.map(_wayWords).where((w) => w.isNotEmpty).join(' | ');
    void askShop() => askodoxPosSnack(
        context, askodoxWords(te, 'ఈ ఐటమ్ ధర షాప్‌ని అడగండి (కాల్ / చాట్).', 'Ask the shop for this item\'s price (call / chat).'));
    final under = !available
        ? askodoxWords(te, 'ఈ రోజు అయిపోయింది', 'Finished for today')
        : ask
            ? askodoxWords(te, 'ధర షాప్‌ని అడగండి', 'Ask the shop for the price')
            : [
                '${askodoxStepPaise(askodoxPosInt(m['price_paise']))} / ${askodoxUnitWord('${m['unit']}', te)}',
                if (mark.isNotEmpty) mark == 'veg' ? askodoxWords(te, 'వెజ్', 'veg') : askodoxWords(te, 'నాన్-వెజ్', 'non-veg'),
                if (m['today_only'] == true) askodoxWords(te, 'ఈ రోజు మాత్రమే', 'today only'),
              ].join(' · ') + _stars(m['rating']);
    // An item with its page keeps these there; only one without a price has them here.
    final extra = ask ? _clipButton(m, te) : null, turn = ask ? _turnButton(m, te) : null;
    return AskodoxStepCard(
      key: Key('askodoxOrderDeskStepsItem-$id'),
      padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 8, 10),
      strong: q > 0,
      onTap: !available ? null : (ask ? askShop : () => unawaited(_openItem(id))),
      child: Opacity(
        opacity: available ? 1 : 0.55,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            SizedBox(
              width: 72,
              height: 72,
              child: photo.isEmpty
                  ? Center(child: icon)
                  : ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: AskodoxNetPicture(photo, width: 72, height: 72, fallback: Center(child: icon), waiting: Center(child: icon))),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${liked ? '♥ ' : ''}${m['item_no'] != null ? '#${m['item_no']} ' : ''}${_itemName(m)}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 17, height: 1.45, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
                Text(under, style: TextStyle(fontSize: 15, height: 1.35, color: AskodoxLook.muted)),
              ]),
            ),
            if (available && !ask) ...[
              const SizedBox(width: 6),
              AskodoxStepCount(
                count: q > 0 ? askodoxHowMuch(q) : '',
                lessKey: Key('askodoxOrderDeskStepsMinus-$id'),
                moreKey: Key('askodoxOrderDeskStepsPlus-$id'),
                onLess: () => _minus(id),
                onMore: () => _plus(id),
              ),
            ],
          ]),
          if (turn != null || extra != null || (q > 0 && !ask))
            Padding(
                padding: const EdgeInsetsDirectional.only(start: 76),
                child: Wrap(spacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              if (turn != null) turn,
              if (extra != null) extra,
              if (q > 0 && !ask && ways.length == 1)
                TextButton(
                  style: TextButton.styleFrom(
                      minimumSize: const Size(48, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                  key: Key('askodoxOrderDeskStepsNote-$id'),
                  onPressed: () => _itemSheet(ways.first),
                  child: Text(said.isEmpty ? askodoxWords(te, 'నోట్, బేరం, కార్ట్', 'Note, bargain, cart') : '✏️ $said'),
                ),
              if (ways.length > 1) Text(said, style: TextStyle(fontSize: 15, height: 1.35, color: AskodoxLook.muted)),
              if (q > 0 && !ask && askodoxItemGroups(m).isNotEmpty)
                TextButton(
                  style: TextButton.styleFrom(minimumSize: const Size(48, 44), padding: const EdgeInsets.symmetric(horizontal: 8)),
                  key: Key('askodoxOrderDeskStepsAnother-$id'),
                  onPressed: () => unawaited(_openItem(id, another: true)),
                  child: Text(askodoxWords(te, 'ఇంకో రకంగా కూడా', 'One more, another way')),
                ),
            ])),
        ]),
      ),
    );
  }

  Widget _menuRow(AskodoxJson m, bool te) {
    if (AskodoxLook.fresh) return _calmRow(m, te);
    final id = '${m['id']}';
    final q = (_qty[id] ?? 0).round();
    final available = m['available'] == true;
    // Owner 2026-12-04: an item the shop sells with no fixed price (shop video "CALL NOW") is shown, never put in a cart.
    final askPrice = m['ask_price'] == true;
    final mark = '${m['food_type'] ?? ''}';
    if (askPrice && available) {
      return AskodoxStepPersonRow(
        key: Key('askodoxOrderDeskStepsItem-$id'),
        photoUrl: _photoUrl(m),
        action: _rowButton(m, te, ask: true),
        name: '${askodoxItemIcon('${m['name'] ?? ''}', nameTe: '${m['name_te'] ?? ''}')} '
            '${m['item_no'] != null ? '#${m['item_no']} ' : ''}${_itemName(m)}',
        sub: askodoxWords(te, 'ధర షాప్‌ని అడగండి', 'Ask the shop for the price'),
        amount: askodoxWords(te, 'ధర?', 'Price?'),
        amountColor: askodoxStepMuted,
        onTap: () => askodoxPosSnack(context, askodoxWords(te, 'ఈ ఐటమ్ ధర షాప్‌ని అడగండి (కాల్ / చాట్).', 'Ask the shop for this item\'s price (call / chat).')),
      );
    }
    return Opacity(
      opacity: available ? 1 : 0.5,
      child: GestureDetector(
        onLongPress: available && q > 0 ? () => _itemSheet(id) : null,
        child: AskodoxStepPersonRow(
          key: Key('askodoxOrderDeskStepsItem-$id'),
          photoUrl: _photoUrl(m),
          action: _rowButton(m, te),
          name: '${askodoxItemIcon('${m['name'] ?? ''}', nameTe: '${m['name_te'] ?? ''}')} '
              '${m['item_no'] != null ? '#${m['item_no']} ' : ''}${_itemName(m)}',
          sub: available
              ? '${askodoxStepPaise(askodoxPosInt(m['price_paise']))} / ${askodoxUnitWord('${m['unit']}', te)}'
                  '${mark.isEmpty ? '' : (mark == 'veg' ? (askodoxWords(te, ' · వెజ్', ' · veg')) : (askodoxWords(te, ' · నాన్-వెజ్', ' · non-veg')))}'
                  '${m['today_only'] == true ? (askodoxWords(te, ' · ⭐ ఈ రోజు', ' · ⭐ today')) : ''}'
                  '${_stars(m['rating'])}'
              : (askodoxWords(te, 'ఈ రోజు అయిపోయింది', 'Finished for today')),
          amount: q > 0 ? '×$q' : '+',
          amountColor: q > 0 ? askodoxStepGreen : askodoxStepMuted,
          onTap: available ? () => _change(id, 1) : () {},
        ),
      ),
    );
  }

  /// " · ★ 4.5 (12)" for an item people rated; nothing when nobody did.
  static String _stars(Object? rating) {
    final r = rating is Map ? rating : const {};
    final avg = r['average'];
    final n = r['count'];
    if (avg is! num || n is! num || n == 0) return '';
    return ' · ★ ${avg.toStringAsFixed(1)} ($n)';
  }

  /// The menu item named as this person's usual, when the shop still has it.
  AskodoxJson? _usualItem(String name) {
    final want = name.trim().toLowerCase();
    if (want.isEmpty) return null;
    for (final m in _menu) {
      if (m['available'] == true && m['ask_price'] != true &&
          ('${m['name'] ?? ''}'.trim().toLowerCase() == want || '${m['name_te'] ?? ''}'.trim() == name.trim())) {
        return m;
      }
    }
    return null;
  }

  /// Old page parts (owner 2026-11-17, moved 2026-12-11): "Visit N this month · Your usual" (tap = one of the usual),
  /// the shop's stars (tap = shop page), and the menu group chips.
  List<Widget> _stepOneTop(AskodoxJson d, bool te, List<String> groups) {
    final welcome = askodoxPosMap(d['welcome']);
    final biz = askodoxPosMap(d['business']);
    final visits = askodoxPosInt(welcome['visits_this_month']);
    final usual = '${welcome['favourite'] ?? ''}'.trim();
    final usualItem = _usualItem(usual);
    final usualName = AskodoxLook.fresh && usualItem != null ? _itemName(usualItem) : usual; // the menu's own words
    final rating = biz['rating'] is Map ? biz['rating'] as Map : const {};
    final named = [for (final g in groups) if (g.isNotEmpty) g];
    final liked = ref.watch(askodoxLikedItemsProvider);
    final likes = AskodoxLook.fresh && _menu.any((m) => liked.contains('$_shopId:${m['id']}'));
    return [
      if (visits > 1 || usual.isNotEmpty)
        InkWell(
          key: const Key('askodoxOrderWelcome'),
          borderRadius: BorderRadius.circular(12),
          onTap: usualItem == null ? null : () => _plus('${usualItem['id']}'),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
            child: Text(
              [
                if (visits > 1) te ? 'ఈ నెల $visitsవ సారి' : askodoxFill('Visit {0} this month', [visits]),
                if (usual.isNotEmpty)
                  te
                      ? 'మీ ఇష్టం: $usualName${usualItem == null ? '' : ' (నొక్కితే ఒకటి)'}'
                      : askodoxFill('Your usual: {0}{1}', [usualName, usualItem == null ? '' : askodoxWordsFor(' (tap to add)')]),
              ].join(' · '),
              style: AskodoxLook.fresh
                  ? TextStyle(fontSize: 16, height: 1.4, color: AskodoxLook.text)
                  : TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: askodoxStepInk),
            ),
          ),
        ),
      if ('${biz['id'] ?? ''}'.isNotEmpty && rating['count'] is num && (rating['count'] as num) > 0)
        InkWell(
          key: const Key('askodoxOrderDeskStepsShopRow'),
          borderRadius: BorderRadius.circular(12),
          onTap: () => context.push('/shops/${biz['id']}'),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
            child: Row(children: [
              Text(askodoxWords(te, 'షాప్ పేజీ', 'Shop page'), style: TextStyle(fontWeight: FontWeight.w700, color: askodoxStepInfo)),
              const SizedBox(width: 8),
              askodoxRatingLine(biz['rating']),
            ]),
          ),
        ),
      if (named.length > 1 || likes)
        SingleChildScrollView(
          key: const Key('askodoxOrderMenuTabs'),
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.only(top: 6),
          child: Row(children: [
            for (final g in ['', if (likes) _likedOnly, ...named])
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: ChoiceChip(
                  key: Key('askodoxOrderDeskStepsGroup-${g.isEmpty ? 'all' : g}'),
                  label: Text(g.isEmpty ? (askodoxWords(te, 'అన్నీ', 'All')) : (g == _likedOnly ? askodoxWords(te, '♥ నచ్చినవి', '♥ Liked') : g)),
                  selected: _group == g,
                  onSelected: (_) => setState(() => _group = g),
                ),
              ),
          ]),
        ),
    ];
  }

  Widget _stepOne(AskodoxJson d, bool te) {
    final last = askodoxPosList(d['last_items']);
    final table = d['table'] as Map?;
    final groups = _groups;
    return ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
      AskodoxStepSearch(
        fieldKey: const Key('askodoxOrderDeskStepsSearch'),
        controller: _search,
        hint: askodoxWords(te, 'ఐటమ్ పేరు / నంబర్', 'Item name / number'),
        onChanged: (_) => setState(() {}),
      ),
      if (table != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: AskodoxStepPill(te ? 'టేబుల్ ${table['name']}' : askodoxFill('Table {0}', [table['name']])),
        ),
      if (askodoxEarlyAccessFull && _search.text.trim().isEmpty)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
            key: const Key('askodoxOrderDeskStepsSeller'),
            onPressed: () => context.push('/shopkeeper-talk?code=${Uri.encodeQueryComponent(widget.code)}'),
            child: Text(askodoxWords(te, 'షాపుతో మాట్లాడుతూ కొనండి', 'Talk to the shop and buy')),
          ),
        ),
      if (_search.text.trim().isEmpty) ..._stepOneTop(d, te, groups),
      if (_reply.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(_reply, key: const Key('askodoxOrderDeskStepsReply'),
              style: TextStyle(fontSize: AskodoxLook.fresh ? 16 : 15, fontWeight: AskodoxLook.fresh ? FontWeight.w400 : FontWeight.w700)),
        ),
      const SizedBox(height: 8),
      if (last.isNotEmpty && _search.text.trim().isEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: AskodoxStepChoice(
            key: const Key('askodoxOrderDeskStepsRepeat'),
            icon: Icons.history_rounded,
            color: askodoxStepInfo,
            title: askodoxWords(te, 'మునుపటిలాగే', 'Same as last time'),
            sub: askodoxWords(te, 'గత ఆర్డర్‌లోని ఐటమ్స్ లిస్ట్‌లో చేరతాయి', 'The items of your last order join the list'),
            onTap: _repeatLast,
          ),
        ),
      for (final g in groups)
        if (_menu.any((m) => '${m['menu_group'] ?? ''}'.trim() == g && _shows(m))) ...[
          if (g.isNotEmpty && groups.length > 1)
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 2),
              child: AskodoxStepHeading(g),
            ),
          for (final m in _menu)
            if ('${m['menu_group'] ?? ''}'.trim() == g && _shows(m)) _menuRow(m, te),
        ],
    ]);
  }

  Widget _stepTwo(bool te) {
    final modes = _modes.isEmpty ? const ['takeaway'] : _modes;
    return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
      for (final m in modes)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: AskodoxStepChoice(
            key: Key('askodoxOrderDeskStepsKind-$m'),
            icon: m == 'dine_in' ? Icons.restaurant_rounded : (m == 'delivery' ? Icons.delivery_dining_rounded : Icons.shopping_bag_rounded),
            color: m == 'dine_in' ? askodoxStepGreen : (m == 'delivery' ? askodoxStepInfo : askodoxStepWarn),
            title: _kindLabel(m, te),
            sub: m == 'dine_in'
                ? (askodoxWords(te, 'టేబుల్ దగ్గరికి తెస్తారు', 'Served at the table'))
                : (m == 'delivery' ? (askodoxWords(te, 'మీ అడ్రస్‌కి తెస్తారు', 'Brought to your address')) : (askodoxWords(te, 'సిద్ధమైతే వచ్చి తీసుకోండి', 'Collect it when it is ready'))),
            selected: _kind == m,
            onTap: () {
              setState(() => _kind = m);
              if (m == 'delivery') unawaited(_fillLastPlace());
            },
          ),
        ),
      if (_kind == 'delivery') ...[
        AskodoxPlaceRow(
          boxKey: const Key('askodoxOrderDeskStepsAddress'),
          mapKey: const Key('askodoxOrderDeskStepsPin'),
          controller: _address,
          point: _at,
          onPoint: (at) => unawaited(_pointed(at)),
          te: te,
          label: askodoxWords(te, 'డెలివరీ అడ్రస్', 'Delivery address'),
          title: _mapTitle,
        ),
        const SizedBox(height: 14),
        TextField(
            controller: _landmark,
            decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(te, 'ల్యాండ్‌మార్క్', 'Landmark'))),
      ],
    ]);
  }

  Widget _stepThree(AskodoxJson d, bool te) {
    final gst = (d['business'] as Map?)?['gst'] == true;
    final who = [_name.text.trim(), _phone.text.trim(), _notes.text.trim()].where((t) => t.isNotEmpty).join(' · ');
    return ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
      AskodoxStepBigNumber(askodoxStepPaise(_total),
          key: const Key('askodoxOrderDeskStepsTotal'), label: '${te ? askodoxHowMany(_count, 'ఐటమ్', 'ఐటమ్స్') : askodoxFill('{0} items', [_count])} · ${_kindLabel(_kind, te)}'),
      const SizedBox(height: 8),
      for (final e in _qty.entries)
        if (_item(e.key) != null)
          AskodoxStepPersonRow(
            key: Key('askodoxOrderDeskStepsLine-${e.key}'),
            photoUrl: _photoUrl(_item(e.key)!),
            action: _tryButton(_item(e.key)!, te),
            name: '${_itemName(_item(e.key)!)} ×${askodoxHowMuch(e.value)}',
            sub: _wayWords(e.key).isEmpty ? (askodoxWords(te, 'నొక్కితే: తగ్గించు / పెంచు / నోట్', 'Tap: less / more / note')) : '✏️ ${_wayWords(e.key)}',
            amount: askodoxStepPaise(_linePaise(e.key, e.value)),
            amountColor: askodoxStepInk,
            onTap: () => AskodoxLook.fresh ? unawaited(_openItem(askodoxKeyItem(e.key), line: e.key)) : _itemSheet(e.key),
          ),
      if (_kind == 'delivery') ...[
        AskodoxStepPersonRow(
          key: const Key('askodoxOrderDeskStepsTo'),
          name: askodoxWords(te, 'ఎక్కడికి', 'Where to'),
          sub: _address.text.trim().isEmpty ? askodoxWords(te, 'మ్యాప్‌లో చూపిన చోటు', 'The place shown on the map') : _address.text.trim(),
          amount: '›',
          amountColor: askodoxStepMuted,
          onTap: () => setState(() => _step = 2),
        ),
        const SizedBox(height: 14),
        Text(askodoxWords(te, 'క్యాష్ అయితే ఎంత ఇస్తారు?', 'If you pay cash, how much will you give?'),
            key: const Key('askodoxOrderDeskStepsCashAsk'),
            style: TextStyle(fontSize: 17, fontWeight: AskodoxLook.fresh ? FontWeight.w700 : FontWeight.w800)),
        const SizedBox(height: 8),
        AskodoxCashNoteChips(
            notes: askodoxCashNotes(_total),
            value: _cashNote,
            te: te,
            upi: true,
            onPick: (v) => setState(() => _cashNote = _cashNote == v ? 0 : v)),
        const SizedBox(height: 6),
        Text(askodoxWords(te, 'ముందే చెబితే డెలివరీ మనిషి చిల్లర తెస్తారు.', 'Say it now and the delivery person brings the change.'),
            style: TextStyle(fontSize: AskodoxLook.fresh ? 15 : 13, color: askodoxStepMuted)),
      ],
      const SizedBox(height: 8),
      AskodoxStepPersonRow(
        key: const Key('askodoxOrderDeskStepsWho'),
        name: askodoxWords(te, 'పేరు / ఫోన్ / నోట్', 'Name / phone / note'),
        sub: who.isEmpty ? (askodoxWords(te, 'ఇష్టమైతే', 'Optional')) : who,
        amount: '›',
        amountColor: askodoxStepMuted,
        onTap: _whoSheet,
      ),
      Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Text(
            gst
                ? (askodoxWords(te, 'GST బిల్లులో చూపిస్తారు. డబ్బు నేరుగా షాప్ UPI కి.', 'GST is shown on the bill. You pay the shop directly.'))
                : (askodoxWords(te, 'ఈ షాప్‌కి GST లేదు. డబ్బు నేరుగా షాప్ UPI కి.', 'This shop has no GST. You pay the shop directly.')),
            style: TextStyle(fontSize: AskodoxLook.fresh ? 15 : 13, height: AskodoxLook.fresh ? 1.4 : null, color: askodoxStepMuted)),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final d = _data;
    final biz = askodoxPosMap(d?['business']);
    final title = '${biz['name'] ?? (askodoxWords(te, 'ఆర్డర్', 'Order'))}';

    if (_error != null || d == null || d['open'] != true) {
      return AskodoxStepScaffold(
        key: const Key('askodoxOrderDeskSteps'),
        title: title,
        more: const [],
        body: _error != null
            ? AskodoxPosError(error: _error!, onRetry: _load)
            : d == null
                ? const AskodoxPageLoading()
                : Center(
                    child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text('${d['message']}',
                            key: const Key('askodoxOrderDeskStepsClosed'),
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)))),
      );
    }

    final welcome = '${askodoxPosMap(d['welcome'])['text'] ?? ''}';
    return AskodoxStepScaffold(
      key: const Key('askodoxOrderDeskSteps'),
      title: title,
      step: _step,
      onBack: _step > 1 ? _back : null,
      question: _step == 1
          ? (askodoxWords(te, 'ఏం కావాలి?', 'What would you like?'))
          : _step == 2
              ? (askodoxWords(te, 'ఎలా కావాలి?', 'How do you want it?'))
              : null,
      hint: _step == 1
          ? (welcome.isNotEmpty
              ? welcome
              : AskodoxLook.fresh
                  ? null
                  : (askodoxWords(te, 'నొక్కితే ఒకటి · నొక్కి పట్టుకుంటే తగ్గించు / నోట్ · మైక్‌తో చెప్పొచ్చు', 'Tap = one more · hold = less / note · or say it')))
          : null,
      // The new look: on "how" and "send" only that question stands (back brings the menu and its buttons).
      more: AskodoxLook.fresh && _step > 1 ? const [] : [
        if (_step == 1 && _hasFoodMarks)
          AskodoxStepMore('askodoxOrderDeskStepsVeg', _vegOnly ? (askodoxWords(te, 'అన్నీ చూపించు', 'Show everything')) : (askodoxWords(te, 'వెజ్ మాత్రమే', 'Veg only')),
              Icons.eco_rounded, () => setState(() => _vegOnly = !_vegOnly)),
        if ('${biz['id'] ?? ''}'.isNotEmpty)
          AskodoxStepMore('askodoxOrderDeskStepsShop', askodoxWords(te, 'షాప్ పేజీ', 'Shop page'), Icons.storefront_outlined,
              () => context.push('/shops/${biz['id']}')),
        if (_qty.isNotEmpty)
          AskodoxStepMore('askodoxOrderDeskStepsToCart', askodoxBoth(te, 'ఇవి కార్ట్‌లో పెట్టు', 'Add to cart'), Icons.add_shopping_cart,
              () => unawaited(_toCart())),
        AskodoxStepMore('askodoxOrderDeskStepsMyCart', askodoxBoth(te, 'నా కార్ట్', 'My cart'), Icons.shopping_basket_outlined,
            () => context.push('/cart')),
      ],
      body: _step == 1 ? _stepOne(d, te) : (_step == 2 ? _stepTwo(te) : _stepThree(d, te)),
      bottom: _step == 3
          ? AskodoxStepBottom(
              buttonKey: const Key('askodoxOrderDeskStepsSend'),
              label: askodoxWords(te, 'ఆర్డర్ పంపు', 'Send order'),
              icon: Icons.send_rounded,
              busy: _busy,
              onPressed: _busy ? null : _place,
            )
          : AskodoxStepBottom(
              buttonKey: const Key('askodoxOrderDeskStepsNext'),
              label: _step == 1
                  ? (_count == 0 ? (askodoxWords(te, 'ఐటమ్స్ ఎంచుకోండి', 'Choose items')) : '${te ? askodoxHowMany(_count, 'ఐటమ్', 'ఐటమ్స్') : askodoxFill('{0} items', [_count])} · ${askodoxStepPaise(_total)}')
                  : (askodoxWords(te, 'తర్వాత', 'Next')),
              icon: Icons.arrow_forward_rounded,
              onSpoken: _step == 1 ? (text) => unawaited(_ask(text)) : null,
              onPressed: _next,
            ),
    );
  }
}
