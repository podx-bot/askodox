import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../shared/widgets/askodox_field_guide.dart';
import '../../../shared/widgets/icon_tips.dart';
import '../../pos/data/pos_repository.dart';
import '../../pos/domain/pos_money.dart';
import '../../pos/domain/pos_pricing.dart';
import '../../pos/domain/shop_forms.dart';
import '../../pos/presentation/pos_common.dart';
import '../../pos/presentation/pos_tiles.dart' show AskodoxPosRatesCard;
import '../../selling/data/catalogue_repository.dart';
import '../../shop_ready/no_price.dart';
import 'step_kit.dart';
import 'package:podx/config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// Pieces the stock book says are in the shop for [product]: only for tracked whole-piece stock (null otherwise).
int? askodoxShelfExpect(Map<String, Object?>? product) {
  final raw = product?['stock_milli'];
  if (raw == null) return null;
  final milli = raw is num ? raw.toInt() : int.tryParse('$raw');
  if (milli == null || milli < 0 || milli % 1000 != 0) return null;
  return milli ~/ 1000;
}

/// Owner 2026-11-25 (3-step design, batch 36): one item's details `/pos/:id/item/:pid`.
/// Top = ONE number (required details still missing), middle = ONE list of the details this kind of shop asks for
/// (tap = a sheet with the choices or a box, the guide text and an example), bottom = ONE big Save.
/// What the item's own name already says fills EMPTY details by itself (marked "check"); "fill from my words" is in ⋮.
/// Tester advice 25 (owner 2026-12-11, no old page): rows above the details open one sheet each -- stock + / −
/// (purchase / wastage / counted, with the reason), units (box = N pieces, `setPack`), the online price, the offer, where
/// it is sold, and the photo + rates by quantity (`AskodoxPosRatesCard`). A price customers see changes only after a
/// yes / no / stop. Each row shows only to a person the server lets do it (stock / products / price_override).
class AskodoxItemDetailsStepsScreen extends ConsumerStatefulWidget {
  const AskodoxItemDetailsStepsScreen({super.key, required this.businessId, required this.productId, this.photo = false});

  /// Straight to the photo and the page buyers see (`?photo=1`, one tap from the Items list).
  final bool photo;
  final String businessId;
  final String productId;

  @override
  ConsumerState<AskodoxItemDetailsStepsScreen> createState() => _ItemDetailsStepsState();
}

class _ItemDetailsStepsState extends ConsumerState<AskodoxItemDetailsStepsScreen> {
  AskodoxJson? _product;
  AskodoxJson? _online;
  List<AskodoxJson> _specs = const [];
  final _values = <String, String>{};
  final _prefilled = <String>{};
  List<String> _missing = const [];
  String? _templateKey;
  Object? _error;
  bool _busy = false;
  final _box = TextEditingController();
  final _words = TextEditingController();

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);
  final _once = AskodoxSaveOnce();

  @override
  void initState() {
    super.initState();
    unawaited(_load().then((_) {
      if (widget.photo && mounted && _product != null) unawaited(_rates());
    }));
  }

  @override
  void dispose() {
    _box.dispose();
    _words.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final product = await _repo.product(widget.businessId, widget.productId);
      final catalogue = await _repo.catalogue(widget.businessId);
      if (!mounted) return;
      setState(() {
        _product = product;
        _specs = askodoxPosList(catalogue['attributes']);
        final saved = askodoxPosMap(product['attributes']);
        _values
          ..clear()
          ..addAll({for (final e in saved.entries) e.key: '${e.value ?? ''}'});
        _templateKey = catalogue['template_key'] == null ? null : '${catalogue['template_key']}';
        _missing = _computeMissing();
        _error = null;
      });
      unawaited(_loadOnline());
      await _smartFill('${product['name']} ${product['name_te'] ?? ''}', quiet: true);
    } catch (e) {
      if (mounted && _product == null) setState(() => _error = e);
    }
  }

  Future<void> _loadOnline() async {
    try {
      final s = await _repo.onlineStatus(widget.businessId);
      if (mounted) setState(() => _online = s);
    } catch (_) {
      // Older server / offline: the "where it is sold" row stays hidden.
    }
  }

  /// The item again after a change on one of its rows; the details typed but not saved yet stay as they are.
  Future<void> _refreshProduct() async {
    try {
      final p = await _repo.product(widget.businessId, widget.productId);
      if (mounted) setState(() => _product = p);
    } catch (_) {
      // The change is saved; the row shows the new value on the next open.
    }
  }

  // ------------------------------------------------------------------ the item's own rows (tester advice 25)

  /// Prices customers see change only on a yes (owner rule: అవును / సరిచెయ్యి / కాదు; owner 2026-12-20: no ఆపు).
  /// 'edit' = keep changing, 'no' = the old one stays (the old ...Stop key is on కాదు too).
  Future<String?> _askPriceChange(String title, String what) {
    final te = _te;
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(title, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: askodoxStepInk)),
              const SizedBox(height: 4),
              Text(askodoxWords(te, 'కస్టమర్లు ఈ ధర చూస్తారు.', 'Customers will see this price.'), style: TextStyle(color: askodoxStepMuted)),
              const SizedBox(height: 8),
              Text(what,
                  key: const Key('askodoxItemDetailsStepsPriceWhat'),
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: askodoxStepInk)),
              const SizedBox(height: 14),
              SizedBox(
                height: 54,
                child: FilledButton(
                  key: const Key('askodoxItemDetailsStepsPriceYes'),
                  style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen)),
                  onPressed: () => Navigator.of(sheet).pop('yes'),
                  child: Text(askodoxWords(te, 'అవును, మార్చు', 'Yes, change it'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                ),
              ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: OutlinedButton(
                    key: const Key('askodoxItemDetailsStepsPriceEdit'),
                    onPressed: () => Navigator.of(sheet).pop('edit'),
                    child: Text(askodoxWords(te, 'సరిచెయ్యి, ఇంకా మారుస్తా', 'Change, keep changing')),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: KeyedSubtree(
                    key: const Key('askodoxItemDetailsStepsPriceStop'),
                    child: OutlinedButton(
                      key: const Key('askodoxItemDetailsStepsPriceNo'),
                      onPressed: () => Navigator.of(sheet).pop('no'),
                      child: Text(askodoxWords(te, 'కాదు, పాతదే ఉంచు', 'No, keep the old one')),
                    ),
                  ),
                ),
              ]),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _sheetTitle(String text) => Text(text, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: askodoxStepInk));

  Widget _problemLine(String? problem) => problem == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(problem, style: TextStyle(color: askodoxStepBad, fontWeight: FontWeight.w700)),
        );

  InputDecoration _boxLook(String label, {String? hint}) =>
      InputDecoration(labelText: label, hintText: hint, border: const OutlineInputBorder(), isDense: true);

  /// Stock in or out: a purchase (+), wastage (−, with the reason) or the stock counted on the shelf.
  Future<void> _stock() async {
    final te = _te;
    final p = _product;
    if (p == null) return;
    final unit = askodoxUnitWord('${p['unit'] ?? ''}', te);
    var kind = 'purchase';
    var qty = '';
    var reason = '';
    String? problem;
    final go = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setInner) => Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(sheet).bottom),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _sheetTitle(askodoxWords(te, 'స్టాక్ మార్చు', 'Change the stock')),
              Text('${askodoxWords(te, 'ఇప్పుడు', 'Now')}: ${p['stock_milli'] == null ? '—' : askodoxQty(askodoxPosInt(p['stock_milli']), unit)}',
                  style: TextStyle(color: askodoxStepMuted)),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final (value, en, tel) in const [
                  ('purchase', 'Purchase (+)', 'కొనుగోలు (+)'),
                  ('wastage', 'Wastage (−)', 'పాడైనది (−)'),
                  ('count', 'Counted stock', 'లెక్కించిన స్టాక్'),
                ])
                  ChoiceChip(
                    key: ValueKey('askodoxItemDetailsStepsStockKind-$value'),
                    label: Text(te ? tel : askodoxInWords(en), style: const TextStyle(fontSize: 15)),
                    selected: kind == value,
                    onSelected: (_) => setInner(() => kind = value),
                  ),
              ]),
              const SizedBox(height: 12),
              TextFormField(
                key: const Key('askodoxItemDetailsStepsStockQty'),
                initialValue: qty,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                style: const TextStyle(fontSize: 20),
                decoration: _boxLook(
                    kind == 'count' ? (te ? 'షెల్ఫ్‌లో ఉన్నది ($unit)' : askodoxFill('On the shelf now ({0})', [unit])) : '${askodoxWords(te, 'పరిమాణం', 'Quantity')} ($unit)'),
                onChanged: (v) => qty = v,
              ),
              const SizedBox(height: 10),
              TextFormField(
                key: const Key('askodoxItemDetailsStepsStockReason'),
                initialValue: reason,
                decoration: _boxLook(askodoxWords(te, 'కారణం', 'Reason'),
                    hint: askodoxWords(te, 'ఉదా: కుళ్ళిపోయింది / సప్లయర్ నుంచి వచ్చింది', 'e.g. went bad / came from the supplier')),
                onChanged: (v) => reason = v,
              ),
              _problemLine(problem),
              const SizedBox(height: 12),
              FilledButton(
                key: const Key('askodoxItemDetailsStepsStockSave'),
                style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen), minimumSize: const Size.fromHeight(54)),
                onPressed: () {
                  final milli = askodoxParseMilli(qty);
                  if (milli == null || (kind != 'count' && milli <= 0)) {
                    setInner(() => problem = askodoxWords(te, 'ఎంతో సంఖ్యలో రాయండి.', 'Type how much, as a number.'));
                    return;
                  }
                  if (kind == 'wastage' && reason.trim().isEmpty) {
                    setInner(() => problem = askodoxWords(te, 'ఎందుకు పాడైందో రాయండి.', 'Say why it was wasted.'));
                    return;
                  }
                  Navigator.of(sheet).pop(true);
                },
                child: Text(askodoxWords(te, 'సేవ్', 'Save'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              ),
            ]),
          ),
        ),
      ),
    );
    if (go != true || !mounted) return;
    try {
      final move = {'product_id': p['id'], 'kind': kind, 'qty_milli': askodoxParseMilli(qty), 'reason': reason.trim()};
      await _once.save(move, (id) => _repo.stock(widget.businessId, {...move, 'client_txn_id': id}));
      if (!mounted) return;
      askodoxPosSnack(context, askodoxWords(te, '✓ స్టాక్ మారింది.', '✓ Stock changed.'));
      await _refreshProduct();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  /// Selling / buying units of the item: e.g. 1 box = 12 pcs at its own price and barcode.
  Future<void> _units() async {
    final te = _te;
    final p = _product;
    if (p == null) return;
    final unit = askodoxUnitWord('${p['unit'] ?? ''}', te);
    final packs = askodoxPosList(p['packs']);
    final base = '${p['unit'] ?? ''}';
    final business = ref.read(askodoxPosBusinessProvider(widget.businessId)).valueOrNull;
    final have = {for (final k in packs) '${k['name']}'};
    final ready = [for (final r in AskodoxShopForms.of(business)?.packs(base) ?? const <({String name, String te, int milli})>[]) if (!have.contains(r.name)) r];
    final itemPrice = askodoxPosInt(p['price_paise']);
    var own = ready.isEmpty; // an own pack is typed only when the ready ones do not fit
    var name = '';
    var factor = '';
    var price = '';
    var barcode = '';
    String? problem;
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setInner) => Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(sheet).bottom),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _sheetTitle(askodoxWords(te, 'ఏ ప్యాక్‌లలో కూడా అమ్ముతారు?', 'In which packs do you also sell it?')),
              Text(te ? 'ధర 1 $unitకి ${askodoxPaise(itemPrice)}' : askodoxFill('Price for 1 {0}: {1}', [unit, askodoxPaise(itemPrice)]),
                  style: TextStyle(color: askodoxStepMuted)),
              for (final k in packs)
                Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(_packWords(k, base, business, te),
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: askodoxStepInk)),
                      Text(
                          k['price_paise'] == null ? askodoxPaise(askodoxRoundDiv(itemPrice * askodoxPosInt(k['factor_milli']), 1000)) : askodoxPaise(askodoxPosInt(k['price_paise'])),
                          style: TextStyle(color: askodoxStepMuted)),
                    ]),
                  ),
                  IconButton(
                    key: ValueKey('askodoxItemDetailsStepsPackRemove-${k['name']}'),
                    tooltip: askodoxIconTip(Icons.delete_outline),
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => Navigator.of(sheet).pop('remove:${k['name']}'),
                  ),
                ]),
              const Divider(height: 24),
              // Owner 2026-12-29: the packs this kind of shop uses are ready, one tap each, with the price worked out.
              if (ready.isNotEmpty) ...[
                Text(askodoxWords(te, 'నొక్కితే చేరుతుంది', 'Tap to add'), style: const TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final r in ready)
                    ActionChip(
                      key: ValueKey('askodoxItemDetailsStepsPackReady-${r.name}'),
                      label: Text('${te ? r.te : r.name} · ${askodoxPaise(askodoxRoundDiv(itemPrice * r.milli, 1000))}', style: const TextStyle(fontSize: 16)),
                      onPressed: () => Navigator.of(sheet).pop('ready:${r.name}'),
                    ),
                  ChoiceChip(
                    key: const Key('askodoxItemDetailsStepsPackOwn'),
                    label: Text(askodoxWords(te, 'వేరేది', 'Another'), style: const TextStyle(fontSize: 16)),
                    selected: own,
                    onSelected: (v) => setInner(() => own = v),
                  ),
                ]),
              ],
              if (own) ...[
              if (ready.isNotEmpty) const SizedBox(height: 12),
              Text(askodoxWords(te, 'మీ సొంత ప్యాక్', 'Your own pack'), style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              TextFormField(
                key: const Key('askodoxItemDetailsStepsPackName'),
                initialValue: name,
                maxLength: 20,
                decoration: _boxLook(askodoxWords(te, 'పేరు, ఇంగ్లీష్ అక్షరాల్లో (box, bag)', 'Name (box, bag, case)')),
                onChanged: (v) => name = v,
              ),
              TextFormField(
                key: const Key('askodoxItemDetailsStepsPackFactor'),
                initialValue: factor,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: _boxLook(te ? 'ఒక్కదానిలో ఎన్ని $unit' : askodoxFill('How many {0} in one', [unit])),
                onChanged: (v) => factor = v,
              ),
              const SizedBox(height: 10),
              TextFormField(
                key: const Key('askodoxItemDetailsStepsPackPrice'),
                initialValue: price,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: _boxLook(askodoxWords(te, 'దాని ధర ₹ (ఖాళీ = లెక్క)', 'Its price ₹ (empty = worked out)')),
                onChanged: (v) => price = v,
              ),
              const SizedBox(height: 10),
              TextFormField(
                key: const Key('askodoxItemDetailsStepsPackBarcode'),
                initialValue: barcode,
                maxLength: 64,
                decoration: _boxLook(askodoxWords(te, 'దాని బార్‌కోడ్ (కావాలంటే)', 'Its barcode (optional)')),
                onChanged: (v) => barcode = v,
              ),
              _problemLine(problem),
              const SizedBox(height: 8),
              FilledButton(
                key: const Key('askodoxPosSavePack'),
                style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen), minimumSize: const Size.fromHeight(54)),
                onPressed: () {
                  final f = askodoxParseMilli(factor);
                  if (name.trim().isEmpty || f == null || f <= 0) {
                    setInner(() => problem = askodoxWords(te, 'పేరు, సంఖ్య నమోదు చేయండి.', 'Enter the name and how many.'));
                    return;
                  }
                  Navigator.of(sheet).pop('add');
                },
                child: Text(askodoxWords(te, 'సేవ్', 'Save'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              ),
              ],
            ]),
          ),
        ),
      ),
    );
    if (action == null || !mounted) return;
    try {
      if (action.startsWith('remove:')) {
        await _repo.setPack(widget.businessId, widget.productId, {'name': action.substring(7), 'remove': true});
      } else if (action.startsWith('ready:')) {
        final r = ready.firstWhere((r) => r.name == action.substring(6));
        await _repo.setPack(widget.businessId, widget.productId, {'name': r.name, 'factor_milli': r.milli});
      } else {
        await _repo.setPack(widget.businessId, widget.productId, {
          'name': name.trim().toLowerCase(),
          'factor_milli': askodoxParseMilli(factor),
          if (askodoxParsePaise(price) != null) 'price_paise': askodoxParsePaise(price),
          'barcode': barcode.trim(),
        });
      }
      if (!mounted) return;
      askodoxPosSnack(context, askodoxWords(te, '✓ సేవ్ అయింది.', '✓ Saved.'));
      await _refreshProduct();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  /// "డజన్ = 12 పీస్": a ready pack in the reader's words, an own one as it was named.
  String _packWords(AskodoxJson k, String unit, AskodoxJson? business, bool te) {
    final name = '${k['name']}';
    final ready = [for (final r in AskodoxShopForms.of(business)?.packs(unit) ?? const <({String name, String te, int milli})>[]) if (r.name == name) r];
    return '${te && ready.isNotEmpty ? ready.first.te : name} = ${askodoxQtyWord(askodoxPosInt(k['factor_milli']), unit, te)}';
  }

  /// Owner 2026-12-29: "kilos or packs? ask." One tap picks; the price and the stock are read back in the new way and
  /// nothing changes before the yes (an item saved as "pcs" by mistake is put right here).
  Future<void> _soldBy() async {
    final te = _te;
    final p = _product;
    final forms = AskodoxShopForms.of(ref.read(askodoxPosBusinessProvider(widget.businessId)).valueOrNull);
    if (p == null || forms == null) return;
    final now = '${p['unit'] ?? ''}';
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _sheetTitle(askodoxWords(te, 'ఎలా అమ్ముతారు?', 'How is it sold?')),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final u in {now, ...forms.units})
                  ChoiceChip(
                    key: ValueKey('askodoxItemDetailsStepsSoldBy-$u'),
                    label: Text(askodoxSoldBy(u, te), style: const TextStyle(fontSize: 16)),
                    selected: u == now,
                    onSelected: (_) => Navigator.of(sheet).pop(u),
                  ),
              ]),
            ]),
          ),
        ),
      ),
    );
    if (picked == null || picked == now || !mounted) return;
    final stock = p['stock_milli'];
    final price = askodoxPaise(askodoxPosInt(p['price_paise']));
    final answer = await _askPriceChange(
        askodoxWords(te, 'ఇలా మార్చనా?', 'Change it like this?'),
        [
          te ? 'ధర: 1 ${askodoxForWord(askodoxUnitWord(picked, te))} $price' : askodoxFill('Price: {1} for 1 {0}', [askodoxUnitWord(picked, te), price]),
          if (p['track_stock'] == true && stock != null)
            '${askodoxWords(te, 'స్టాక్', 'Stock')}: ${askodoxQtyWord(askodoxPosInt(stock), picked, te)}',
          if (askodoxPosList(p['packs']).isNotEmpty || askodoxPosList(p['tiers']).isNotEmpty)
            askodoxWords(te, 'ప్యాక్‌లు, పరిమాణం బట్టి ధరలు కూడా ఒకసారి చూడండి.', 'Check the packs and the rates by quantity too.'),
        ].join('\n'));
    if (!mounted) return;
    if (answer == 'edit') return _soldBy();
    if (answer != 'yes') return;
    try {
      await _repo.updateProduct(widget.businessId, widget.productId, {'unit': picked});
      if (!mounted) return;
      askodoxPosSnack(context, askodoxWords(te, '✓ మార్చాను.', '✓ Changed.'));
      await _refreshProduct();
      if (mounted) setState(() => _missing = _computeMissing());
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  String _onlineWords(int? online, AskodoxJson p, bool te) {
    final unit = askodoxUnitWord('${p['unit'] ?? ''}', te);
    if (online == null && askodoxPosInt(p['price_paise']) <= 0) return askodoxItemRate(p, te);
    final shop = askodoxPaise(askodoxPosInt(p['price_paise']));
    return online == null ? (te ? 'షాప్ ధరే ($shop / $unit)' : askodoxFill('same as the shop ({0} / {1})', [shop, unit])) : '${askodoxPaise(online)} / $unit';
  }

  /// The price customers see in ASKODOX: the shop price, or its own (e.g. to cover delivery). Saved on a yes only.
  Future<void> _onlinePrice() async {
    final te = _te;
    final p = _product;
    if (p == null) return;
    final current = p['online_price_paise'] == null ? null : askodoxPosInt(p['online_price_paise']);
    var same = current == null;
    var typed = current == null ? '' : askodoxPaise(current, symbol: false).replaceAll(',', '');
    while (true) {
      if (!mounted) return;
      String? problem;
      final ok = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (sheet) => StatefulBuilder(
          builder: (sheet, setInner) => Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(sheet).bottom),
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _sheetTitle(askodoxWords(te, 'ఆన్‌లైన్ ధర', 'Online price')),
                Text(
                    askodoxWords(te, 'ASKODOX లో కస్టమర్లు చూసే ధర. షాప్ ధరకే ఉంచొచ్చు, లేదా వేరేది పెట్టొచ్చు (ఉదా: డెలివరీ ఖర్చు కోసం).', 'The price customers see in ASKODOX. Keep your shop price, or set another one (for example to cover delivery).'),
                    style: TextStyle(color: askodoxStepMuted)),
                SwitchListTile(
                  key: const Key('askodoxPosSamePrice'),
                  contentPadding: EdgeInsets.zero,
                  value: same,
                  onChanged: (v) => setInner(() => same = v),
                  title: Text(te
                      ? 'షాప్ ధరే ఆన్‌లైన్‌లో కూడా (${askodoxItemRate(p, te)})'
                      : askodoxFill('Same as the shop price ({0})', [askodoxItemRate(p, te)])),
                ),
                if (!same)
                  TextFormField(
                    key: const Key('askodoxPosOnlinePrice'),
                    initialValue: typed,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    style: const TextStyle(fontSize: 20),
                    decoration: _boxLook(te ? 'ఆన్‌లైన్ ధర (₹) / ${askodoxUnitWord('${p['unit']}', te)}' : askodoxFill('Online price (₹) / {0}', [askodoxUnitWord('${p['unit']}', te)])),
                    onChanged: (v) => typed = v,
                  ),
                _problemLine(problem),
                const SizedBox(height: 12),
                FilledButton(
                  key: const Key('askodoxItemDetailsStepsOnlinePriceOk'),
                  style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen), minimumSize: const Size.fromHeight(54)),
                  onPressed: () {
                    final v = askodoxParsePaise(typed);
                    if (!same && (v == null || v <= 0)) {
                      setInner(() => problem = askodoxWords(te, 'ఆన్‌లైన్ ధర రాయండి.', 'Type the online price.'));
                      return;
                    }
                    Navigator.of(sheet).pop(true);
                  },
                  child: Text(askodoxWords(te, 'సరే', 'OK'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                ),
              ]),
            ),
          ),
        ),
      );
      if (ok != true || !mounted) return;
      final next = same ? null : askodoxParsePaise(typed);
      if (next == current) return;
      final answer = await _askPriceChange(
          askodoxWords(te, 'ఆన్‌లైన్ ధర మార్చాలా?', 'Change the online price?'),
          te
              ? 'ఇప్పుడు: ${_onlineWords(current, p, te)}\nకొత్తది: ${_onlineWords(next, p, te)}'
              : askodoxFill('Now: {0}\nNew: {1}', [_onlineWords(current, p, te), _onlineWords(next, p, te)]));
      if (!mounted) return;
      if (answer == 'edit') continue;
      if (answer != 'yes') return;
      try {
        await _repo.setOnlinePrice(widget.businessId, widget.productId, next);
        if (!mounted) return;
        askodoxPosSnack(context, askodoxWords(te, '✓ ఆన్‌లైన్ ధర సేవ్ అయింది.', '✓ Online price saved.'));
        await _refreshProduct();
      } on AskodoxPosException catch (e) {
        if (mounted) askodoxPosSnack(context, e.message(te));
      }
      return;
    }
  }

  /// Counter offer on the item: 1 + 1, 2 + 1 … or a percentage off; the bill takes it off by itself. Saved on a yes only.
  Future<void> _offer() async {
    final te = _te;
    final p = _product;
    if (p == null) return;
    final current = p['offer'] is Map ? p['offer'] as Map : const {};
    var kind = '${current['kind'] ?? 'none'}';
    var buy = '${current['buy'] ?? 1}';
    var free = '${current['free'] ?? 1}';
    var percent = current['bp'] is num ? '${(current['bp'] as num) / 100}' : '10';
    while (true) {
      if (!mounted) return;
      String? problem;
      final ok = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (sheet) => StatefulBuilder(
          builder: (sheet, setInner) => Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(sheet).bottom),
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _sheetTitle(askodoxWords(te, 'ఆఫర్', 'Offer')),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final (value, en, tel) in const [
                    ('none', 'No offer', 'ఆఫర్ లేదు'),
                    ('bxgy', 'Buy + free', 'కొంటే ఉచితం'),
                    ('percent', '% off', '% తగ్గింపు'),
                  ])
                    ChoiceChip(
                      key: ValueKey('askodoxPosOfferKind-$value'),
                      label: Text(te ? tel : askodoxInWords(en), style: const TextStyle(fontSize: 15)),
                      selected: kind == value,
                      onSelected: (_) => setInner(() => kind = value),
                    ),
                ]),
                const SizedBox(height: 12),
                if (kind == 'bxgy')
                  Row(children: [
                    Expanded(
                      child: TextFormField(
                        key: const Key('askodoxPosOfferBuy'),
                        initialValue: buy,
                        keyboardType: TextInputType.number,
                        decoration: _boxLook(askodoxWords(te, 'ఎన్ని కొంటే', 'How many to buy')),
                        onChanged: (v) => buy = v,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextFormField(
                        key: const Key('askodoxPosOfferFree'),
                        initialValue: free,
                        keyboardType: TextInputType.number,
                        decoration: _boxLook(askodoxWords(te, 'ఎన్ని ఉచితం', 'How many free')),
                        onChanged: (v) => free = v,
                      ),
                    ),
                  ]),
                if (kind == 'percent')
                  TextFormField(
                    key: const Key('askodoxPosOfferPercent'),
                    initialValue: percent,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: _boxLook(askodoxWords(te, 'తగ్గింపు %', 'Discount %')),
                    onChanged: (v) => percent = v,
                  ),
                const SizedBox(height: 8),
                Text(
                    askodoxWords(te, 'కౌంటర్ బిల్లులో ఈ ఐటమ్ వేసినప్పుడు తగ్గింపు దానంతట అదే పడుతుంది.', 'On a counter bill the discount is applied to this item by itself.'),
                    style: TextStyle(fontSize: 12.5, color: askodoxStepMuted)),
                _problemLine(problem),
                const SizedBox(height: 12),
                FilledButton(
                  key: const Key('askodoxPosOfferSave'),
                  style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen), minimumSize: const Size.fromHeight(54)),
                  onPressed: () {
                    final bp = ((double.tryParse(percent.trim()) ?? 0) * 100).round();
                    if (kind == 'bxgy' && ((int.tryParse(buy.trim()) ?? 0) < 1 || (int.tryParse(free.trim()) ?? 0) < 1)) {
                      setInner(() => problem = askodoxWords(te, 'ఎన్ని కొంటే, ఎన్ని ఉచితం రాయండి.', 'Type how many to buy and how many free.'));
                      return;
                    }
                    if (kind == 'percent' && (bp <= 0 || bp > 10000)) {
                      setInner(() => problem = askodoxWords(te, '1 నుంచి 100 మధ్య % రాయండి.', 'Type a % between 1 and 100.'));
                      return;
                    }
                    Navigator.of(sheet).pop(true);
                  },
                  child: Text(askodoxWords(te, 'సరే', 'OK'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                ),
              ]),
            ),
          ),
        ),
      );
      if (ok != true || !mounted) return;
      final Map<String, Object?> offer = switch (kind) {
        'bxgy' => {'kind': 'bxgy', 'buy': int.tryParse(buy.trim()) ?? 0, 'free': int.tryParse(free.trim()) ?? 0},
        'percent' => {'kind': 'percent', 'bp': ((double.tryParse(percent.trim()) ?? 0) * 100).round()},
        _ => <String, Object?>{},
      };
      final none = askodoxWords(te, 'ఆఫర్ లేదు', 'No offer');
      final before = askodoxOfferLabel(p, te);
      final after = askodoxOfferLabel({'offer': offer.isEmpty ? null : offer}, te);
      if (before == after) return;
      final answer = await _askPriceChange(
          askodoxWords(te, 'ఆఫర్ మార్చాలా?', 'Change the offer?'),
          te
              ? 'ఇప్పుడు: ${before.isEmpty ? none : before}\nకొత్తది: ${after.isEmpty ? none : after}'
              : askodoxFill('Now: {0}\nNew: {1}', [before.isEmpty ? none : before, after.isEmpty ? none : after]));
      if (!mounted) return;
      if (answer == 'edit') continue;
      if (answer != 'yes') return;
      try {
        await _repo.updateProduct(widget.businessId, widget.productId, {'offer': offer});
        if (!mounted) return;
        askodoxPosSnack(context, askodoxWords(te, '✓ ఆఫర్ సేవ్ అయింది.', '✓ Offer saved.'));
        await _refreshProduct();
      } on AskodoxPosException catch (e) {
        if (mounted) askodoxPosSnack(context, e.message(te));
      }
      return;
    }
  }

  AskodoxJson? _onlineItem() {
    for (final i in askodoxPosList(_online?['items'])) {
      if ('${i['product_id']}' == widget.productId) return i;
    }
    return null;
  }

  String _stateText(String state, bool te) => switch (state) {
        'live' => askodoxWords(te, 'ASKODOX లో కనిపిస్తోంది', 'Showing in ASKODOX'),
        'needs_review' => askodoxWords(te, 'స్టాఫ్ పరిశీలన తర్వాత కనిపిస్తుంది', 'Shows after staff review'),
        'blocked' => askodoxWords(te, 'ఆన్‌లైన్‌లో పెట్టలేం', 'Cannot be listed online'),
        'hidden' => askodoxWords(te, 'ఆన్‌లైన్‌లో దాచాం', 'Hidden online'),
        _ => askodoxWords(te, 'ఆన్‌లైన్‌లో లేదు', 'Not online'),
      };

  /// Where this one item is offered: the shop default / POS only / Online only / Both.
  Future<void> _channel() async {
    final te = _te;
    final p = _product;
    final online = _online;
    if (p == null || online == null) return;
    final info = _onlineItem();
    final current = '${p['channel'] ?? 'default'}';
    final shopDefault = '${online['default'] ?? 'pos'}';
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _sheetTitle(askodoxWords(te, 'ఎక్కడ అమ్మాలి?', 'Where is it sold?')),
              if (info != null)
                Text([_stateText('${info['state']}', te), ...askodoxPosList(info['reasons']).map((r) => '$r')].join(' · '),
                    key: const Key('askodoxPosChannelState'), style: TextStyle(color: askodoxStepMuted)),
              const SizedBox(height: 10),
              for (final value in const ['default', 'pos', 'online', 'both'])
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: AskodoxStepChoice(
                    key: ValueKey('askodoxPosChannelPick-$value'),
                    icon: (value == 'default' ? shopDefault : value) == 'pos' ? Icons.storefront_outlined : Icons.public,
                    color: askodoxStepGreen,
                    title: value == 'default' ? (askodoxWords(te, 'షాప్ డిఫాల్ట్', 'Shop default')) : askodoxPosChannelLabel(value, te),
                    sub: value == 'default' ? askodoxPosChannelLabel(shopDefault, te) : '',
                    selected: value == current,
                    onTap: () => Navigator.of(sheet).pop(value),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
    if (picked == null || picked == current || !mounted) return;
    try {
      final s = await _repo.setOnlineChannel(widget.businessId, widget.productId, picked == 'default' ? null : picked);
      if (mounted) setState(() => _online = s);
      await _refreshProduct();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  String _ratesWords(AskodoxJson p, List<AskodoxJson> tiers, int? minimum, bool te) {
    final unit = askodoxUnitWord('${p['unit'] ?? ''}', te);
    return [
      if (tiers.isEmpty)
        '${askodoxWords(te, 'ఒకే ధర', 'One rate')}: ${askodoxPaise(askodoxPosInt(p['price_paise']))} / $unit'
      else
        for (final t in tiers)
          te
              ? '${askodoxQty(askodoxPosInt(t['min_qty_milli']), unit)} నుండి: ${askodoxPaise(askodoxPosInt(t['price_paise']))} / $unit'
              : askodoxFill('From {0}: {1} / {2}', [askodoxQty(askodoxPosInt(t['min_qty_milli']), unit), askodoxPaise(askodoxPosInt(t['price_paise'])), unit]),
      if (minimum != null) '${askodoxWords(te, 'కనీసం', 'Least')}: ${askodoxQty(minimum, unit)}',
    ].join('\n');
  }

  /// The item's photo (take / gallery / AI studio) and its rates by quantity: the same card the counter uses.
  Future<void> _rates() async {
    final te = _te;
    final p = _product;
    if (p == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => Padding(
        padding: EdgeInsets.fromLTRB(12, 0, 12, 12 + MediaQuery.viewInsetsOf(sheet).bottom),
        child: SingleChildScrollView(
          child: AskodoxPosRatesCard(
            businessId: widget.businessId,
            product: p,
            onSaved: () => Navigator.of(sheet).pop(),
            confirmSave: (tiers, minimum) async {
              final answer = await _askPriceChange(askodoxWords(te, 'ధరలు మార్చాలా?', 'Change the rates?'), _ratesWords(p, tiers, minimum, te));
              if (answer == 'no' && sheet.mounted) Navigator.of(sheet).pop();
              return answer == 'yes';
            },
          ),
        ),
      ),
    );
    if (mounted) await _refreshProduct();
  }

  List<Widget> _itemRows(AskodoxJson p, AskodoxJson? business, bool te) {
    bool can(String permission) => business != null && askodoxPosCan(business, permission);
    final unit = askodoxUnitWord('${p['unit'] ?? ''}', te);
    final packs = askodoxPosList(p['packs']);
    final tiers = askodoxPosList(p['tiers']);
    final online = p['online_price_paise'] == null ? null : askodoxPosInt(p['online_price_paise']);
    final offer = askodoxOfferLabel(p, te);
    final info = _onlineItem();
    final rows = <Widget>[
      if (can('stock') && p['track_stock'] == true && p['track_serials'] != true)
        AskodoxStepPersonRow(
          key: const Key('askodoxItemDetailsStepsStock'),
          name: askodoxWords(te, 'స్టాక్', 'Stock'),
          sub: [
            if (p['stock_milli'] != null) askodoxQty(askodoxPosInt(p['stock_milli']), unit),
            if (p['low_stock'] == true) (askodoxWords(te, 'తక్కువ', 'LOW')),
            askodoxWords(te, 'కొనుగోలు + / పాడైనది − / లెక్క', 'purchase + / wastage − / count'),
          ].join(' · '),
          amount: '±',
          amountColor: p['low_stock'] == true ? askodoxStepBad : askodoxStepInk,
          onTap: _stock,
        ),
      if (can('products') && (AskodoxShopForms.of(business)?.units.length ?? 0) > 1)
        AskodoxStepPersonRow(
          key: const Key('askodoxItemDetailsStepsSoldBy'),
          name: askodoxWords(te, 'ఎలా అమ్ముతారు?', 'How is it sold?'),
          sub: askodoxSoldBy('${p['unit'] ?? ''}', te),
          amount: '›',
          amountColor: askodoxStepInk,
          onTap: _soldBy,
        ),
      // A hair cut has no box: work is asked for packs only where some are kept already.
      if (can('products') && (packs.isNotEmpty || !const {'service', 'hour'}.contains(p['unit'])))
        AskodoxStepPersonRow(
          key: const Key('askodoxPosItemUnits'),
          name: askodoxWords(te, 'ప్యాక్‌లు, బాక్సులు', 'Packs and boxes'),
          sub: packs.isEmpty
              ? askodoxWords(te, 'ఇంకా ఏవీ లేవు', 'None yet')
              : [for (final k in packs) _packWords(k, '${p['unit'] ?? ''}', business, te)].join(' · '),
          amount: packs.isEmpty ? '+' : '${packs.length}',
          amountColor: askodoxStepInk,
          onTap: _units,
        ),
      if (can('price_override'))
        AskodoxStepPersonRow(
          key: const Key('askodoxItemDetailsStepsOnlinePrice'),
          name: askodoxWords(te, 'ఆన్‌లైన్ ధర', 'Online price'),
          sub: _onlineWords(online, p, te),
          amount: '›',
          amountColor: askodoxStepInk,
          onTap: _onlinePrice,
        ),
      if (can('products'))
        AskodoxStepPersonRow(
          key: const Key('askodoxItemDetailsStepsOffer'),
          name: askodoxWords(te, 'ఆఫర్', 'Offer'),
          sub: offer.isEmpty ? (askodoxWords(te, 'ఆఫర్ లేదు', 'No offer')) : '🏷 $offer',
          amount: '›',
          amountColor: offer.isEmpty ? askodoxStepInk : askodoxStepDone,
          onTap: _offer,
        ),
      if (can('products') && _online != null)
        AskodoxStepPersonRow(
          key: const Key('askodoxItemDetailsStepsChannel'),
          name: askodoxWords(te, 'ఎక్కడ అమ్మాలి', 'Where it is sold'),
          sub: [
            askodoxPosChannelLabel(askodoxPosChannel(p, _online?['default']), te),
            if (info != null) _stateText('${info['state']}', te),
          ].join(' · '),
          amount: '›',
          amountColor: askodoxStepInk,
          onTap: _channel,
        ),
      if (can('products') || can('price_override'))
        AskodoxStepPersonRow(
          key: const Key('askodoxItemDetailsStepsRates'),
          name: askodoxWords(te, 'ఫోటో, తిప్పి చూసే వీడియో, పరిమాణం బట్టి ధర', 'Photo, turning video, rates by quantity'),
          sub: [
            tiers.isEmpty ? (askodoxWords(te, 'ఒకే ధర', 'One rate')) : (te ? '${tiers.length} రేట్లు' : askodoxFill('{0} rates', [tiers.length])),
            if (p['min_qty_milli'] != null && askodoxPosInt(p['min_qty_milli']) > 0)
              '${te ? 'కనీసం' : askodoxWordsFor('minimum')} ${askodoxQty(askodoxPosInt(p['min_qty_milli']), unit)}',
          ].join(' · '),
          amount: '›',
          amountColor: askodoxStepInk,
          onTap: _rates,
        ),
    ];
    if (rows.isEmpty) return const [];
    return [
      const SizedBox(height: 10),
      Text(askodoxWords(te, 'ఈ సరుకు', 'This item'), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: askodoxStepInk)),
      const SizedBox(height: 6),
      ...rows,
      const SizedBox(height: 6),
      Text(askodoxWords(te, 'వివరాలు', 'Details'), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: askodoxStepInk)),
      const SizedBox(height: 6),
    ];
  }

  bool _visible(AskodoxJson spec) {
    // The cut is asked of a kilo of chicken, never of an egg (owner 2026-12-29).
    final units = spec['units'];
    if (units is List && _product != null && !units.contains('${_product!['unit']}')) return false;
    final dep = spec['depends_on'];
    if (dep is! Map) return true;
    final current = _values['${dep['key']}'] ?? '';
    return (dep['values'] as List? ?? const []).map((e) => '$e').contains(current);
  }

  List<String> _computeMissing() => [
        for (final s in _specs)
          if (s['required'] == true && _visible(s) && (_values['${s['key']}'] ?? '').trim().isEmpty) '${s['key']}',
      ];

  /// Fills only EMPTY details from the seller's own words; nothing is guessed (the server reads only the words).
  Future<void> _smartFill(String text, {bool quiet = false}) async {
    final key = _templateKey;
    if (key == null || text.trim().isEmpty) return;
    final te = _te;
    try {
      final out = await ref.read(askodoxCatalogueRepositoryProvider).smartFill(key, text);
      if (!mounted || out == null) return;
      var filled = 0;
      setState(() {
        for (final s in _specs) {
          final k = '${s['key']}';
          final v = out.values[k];
          if (v == null || v.isEmpty || (_values[k] ?? '').trim().isNotEmpty) continue;
          _values[k] = v;
          _prefilled.add(k);
          filled++;
        }
        _missing = _computeMissing();
      });
      if (!quiet) {
        askodoxPosSnack(
            context,
            filled == 0
                ? (askodoxWords(te, 'కొత్తగా నింపేది ఏదీ దొరకలేదు.', 'Nothing new to fill from that.'))
                : (te ? '$filled వివరాలు నింపాం — సరిచూసి సేవ్ చేయండి.' : askodoxFill('Filled {0} detail(s) — check and save.', [filled])));
      }
    } catch (_) {
      // a convenience only: the seller can always type
    }
  }

  String _label(AskodoxJson spec) {
    final label = askodoxPosMap(spec['label']);
    final key = '${spec['key']}';
    return '${_te ? label['te'] ?? label['en'] ?? key : askodoxInWords('${label['en'] ?? key}')}${spec['unit'] == null ? '' : ' (${askodoxUnitWord('${spec['unit']}', _te)})'}';
  }

  Future<void> _edit(AskodoxJson spec) async {
    final te = _te;
    final key = '${spec['key']}';
    final guide = askodoxAttributeGuide(spec);
    final isChoice = '${spec['kind']}' == 'choice';
    final multi = spec['multi'] == true;
    final options = [for (final o in (spec['options'] as List? ?? const [])) '$o'];
    final chosen = (_values[key] ?? '').split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toSet();
    // A text with ready answers: a tap picks one, the box keeps the person's own words.
    final ownWords = !isChoice && options.isNotEmpty;
    _box.text = ownWords ? chosen.where((c) => !options.contains(c)).join(', ') : _values[key] ?? '';
    if (ownWords) chosen.retainAll(options);
    final out = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(ctx).bottom),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(_label(spec), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
              Text(te ? guide.te : askodoxInWords(guide.en), style: TextStyle(color: askodoxStepMuted)),
              const SizedBox(height: 12),
              if (options.isNotEmpty)
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final o in options)
                    FilterChip(
                      key: ValueKey('askodoxItemDetailsStepsOption-$key-$o'),
                      label: Text(askodoxOptionWord(spec, o, te), style: const TextStyle(fontSize: 16)),
                      selected: chosen.contains(o),
                      onSelected: (on) => setSheet(() {
                        if (!multi) chosen.clear();
                        on ? chosen.add(o) : chosen.remove(o);
                      }),
                    ),
                ]),
              if (ownWords) const SizedBox(height: 12),
              if (!isChoice)
                TextField(
                  key: ValueKey('askodoxItemDetailsStepsBox-$key'),
                  controller: _box,
                  autofocus: !ownWords,
                  keyboardType: '${spec['kind']}' == 'number' ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
                  style: const TextStyle(fontSize: 20),
                  decoration: InputDecoration(border: const OutlineInputBorder(), hintText: ownWords ? askodoxWords(te, 'వేరేది ఉంటే రాయండి', 'Something else? Write it') : te ? guide.exampleTe : askodoxInWords(guide.exampleEn)),
                ),
              const SizedBox(height: 12),
              FilledButton(
                key: ValueKey('askodoxItemDetailsStepsOk-$key'),
                style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen), minimumSize: const Size.fromHeight(54)),
                onPressed: () => Navigator.pop(
                    ctx, [if (options.isNotEmpty) ...chosen, if (!isChoice && _box.text.trim().isNotEmpty) _box.text.trim()].join(', ')),
                child: Text(askodoxWords(te, 'సరే', 'OK')),
              ),
            ]),
          ),
        ),
      ),
    );
    if (out == null || !mounted) return;
    setState(() {
      _values[key] = out;
      _prefilled.remove(key);
      _missing = _computeMissing();
    });
  }

  Future<void> _fillFromWords() async {
    final te = _te;
    _words.clear();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(askodoxWords(te, 'మీ మాటల్లో చెప్పండి', 'Say it in your words')),
        content: TextField(
            key: const Key('askodoxItemDetailsStepsWords'),
            controller: _words,
            minLines: 2,
            maxLines: 4,
            decoration: InputDecoration(
                border: const OutlineInputBorder(), hintText: askodoxWords(te, 'ఉదా: కాటన్ షర్ట్, నీలం, M సైజు', 'e.g. cotton shirt, blue, size M'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: Text(askodoxWords(te, 'నింపు', 'Fill'))),
        ],
      ),
    );
    if (ok == true && mounted) await _smartFill(_words.text);
  }

  Future<void> _save() async {
    final te = _te;
    final values = <String, Object?>{};
    for (final s in _specs) {
      final key = '${s['key']}';
      if (!_visible(s)) continue;
      final v = (_values[key] ?? '').trim();
      if (v.isNotEmpty) values[key] = v;
    }
    setState(() => _busy = true);
    try {
      final out = await _repo.setAttributes(widget.businessId, widget.productId, values);
      if (!mounted) return;
      setState(() {
        _missing = [for (final m in askodoxPosList(out['missing'])) '$m'];
        _prefilled.clear();
      });
      askodoxPosSnack(
          context,
          _missing.isEmpty
              ? (askodoxWords(te, '✓ సేవ్ అయింది.', '✓ Saved.'))
              : (te
                  ? 'సేవ్ అయింది — ఇంకా ${_missing.length} తప్పనిసరి వివరాలు కావాలి.'
                  : askodoxFill('Saved — required details still missing: {0}', [_missing.length])));
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final p = _product;
    final title = askodoxWords(te, 'సరుకు వివరాలు', 'Item details');
    final more = [
      AskodoxStepMore('askodoxItemDetailsStepsFill', askodoxWords(te, 'నా మాటలతో నింపు', 'Fill from my words'), Icons.auto_fix_high_rounded, _fillFromWords),
      // Owner 2026-12-01: count the shelf / rack by one photo and compare with the stock book (whole pieces only).
      if (askodoxShelfExpect(_product) != null)
        AskodoxStepMore('askodoxItemDetailsStepsShelfCount', askodoxWords(te, 'షెల్ఫ్ ఫోటోతో లెక్క', 'Count the shelf by photo'), Icons.filter_9_plus_rounded,
            () {
          final p = _product!;
          context.push(Uri(path: '/tools/count', queryParameters: {
            'what': '${te && '${p['name_te'] ?? ''}'.isNotEmpty ? p['name_te'] : p['name']}',
            'expect': '${askodoxShelfExpect(p)}',
            'photo': 'camera',
          }).toString());
        }),
    ];
    if (_error != null) return AskodoxStepScaffold(title: title, more: more, body: AskodoxPosError(error: _error!, onRetry: _load));
    if (p == null) return AskodoxStepScaffold(title: title, more: more, body: const AskodoxPageLoading());
    final visible = _specs.where(_visible).toList();
    final business = ref.watch(askodoxPosBusinessProvider(widget.businessId)).valueOrNull;
    final name = '${te && '${p['name_te'] ?? ''}'.isNotEmpty ? p['name_te'] : p['name']}';
    return AskodoxStepScaffold(
      key: const Key('askodoxItemDetailsSteps'),
      title: title,
      // a bought item with no selling price (owner 2026-11-26): never "₹0"
      sub: p['buy_only'] == true
          ? name
          : '$name · ${askodoxItemRate(p, te)}${askodoxPosInt(p['price_paise']) > 0 ? ' / ${askodoxUnitWord('${p['unit'] ?? ''}', te)}' : ''}',
      more: more,
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
        // Nothing missing = nothing said (a big 0 only puzzled people).
        if (_missing.isNotEmpty)
          AskodoxStepBigNumber('${_missing.length}',
              key: const Key('askodoxItemDetailsStepsMissing'),
              label: askodoxWords(te, 'తప్పనిసరి వివరాలు కావాలి', 'Required details missing'),
              color: askodoxStepWarn),
        ..._itemRows(p, business, te),
        if (visible.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(askodoxWords(te, 'ఈ రకం షాప్‌కి అదనపు వివరాలు లేవు.', 'This kind of shop asks no extra details.'), textAlign: TextAlign.center),
          ),
        for (final s in visible)
          AskodoxStepPersonRow(
            key: ValueKey('askodoxItemDetailsStepsRow-${s['key']}'),
            name: _label(s),
            sub: (_values['${s['key']}'] ?? '').isEmpty
                ? (s['required'] == true ? (askodoxWords(te, 'కావాలి', 'Needed')) : (askodoxWords(te, 'ఖాళీ', 'Empty')))
                : '${askodoxValueWords(s, _values['${s['key']}'] ?? '', te)}${_prefilled.contains('${s['key']}') ? (askodoxWords(te, ' · ఆటోగా నింపాం, సరిచూడండి', ' · filled for you, check')) : ''}',
            amount: _missing.contains('${s['key']}') ? '!' : ((_values['${s['key']}'] ?? '').isEmpty ? '+' : '✓'),
            amountColor: _missing.contains('${s['key']}') ? askodoxStepWarn : askodoxStepDone,
            onTap: () => _edit(s),
          ),
      ]),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxItemDetailsStepsSave'),
        label: askodoxWords(te, 'సేవ్', 'Save'),
        icon: Icons.check_rounded,
        busy: _busy,
        onPressed: _busy ? null : _save,
      ),
    );
  }
}
