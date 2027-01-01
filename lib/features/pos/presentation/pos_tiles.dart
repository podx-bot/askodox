import '../../../config/theme/askodox_look.dart';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/backend_providers.dart' show appConfigProvider, authSessionProvider;
import '../../../core/share/small_photo.dart';
import '../../../services/image_studio_service.dart' show imageStudioServiceProvider;
import '../../../services/media_picker.dart';
import '../data/pos_repository.dart';
import '../domain/pos_item_icons.dart';
import '../domain/pos_money.dart';
import '../domain/shop_forms.dart';
import 'pos_common.dart';
import '../../../shared/widgets/icon_tips.dart';
import '../../../shared/widgets/net_picture.dart';
import '../../../core/i18n/app_words.dart';
import '../../item_page/item_page_seller.dart' show AskodoxItemPageRow;
import '../../item_page/neat_photo.dart';
import '../../shop_ready/no_price.dart';
import '../../turn_view/turn_view.dart' show AskodoxTurnRow;

/// An item's own photo: the public address of the shop page, the same as on the customer's menu, so it is kept on the phone and
/// comes small (net_picture.dart). It was a JSON answer with the picture as text, asked again after every start of the app and
/// counted with the shop's bills; one failed try left the item without a photo until the app was closed. A new photo has a
/// new address. '' = no photo.
String askodoxPosPhotoUrl(WidgetRef ref, String businessId, AskodoxJson product) {
  final at = '${product['photo_at'] ?? ''}';
  final base = ref.watch(appConfigProvider).apiBaseUrl;
  if (at.isEmpty || base == null) return '';
  return base
      .resolve('/api/pos/shops/$businessId/photo/product/${product['id']}?v=${Uri.encodeQueryComponent(at)}')
      .toString();
}

/// One picture tile on the bill screen (the item's photo, else its first letter).
class AskodoxPosProductTile extends ConsumerWidget {
  const AskodoxPosProductTile({
    super.key,
    required this.businessId,
    required this.product,
    required this.priceText,
    required this.onTap,
    this.onLongPress,
    this.inCartMilli = 0,
  });

  final String businessId;
  final AskodoxJson product;
  final String priceText;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final int inCartMilli;

  static List<Color> get _colors => [
    AskodoxLook.adapt(const Color(0xFFEBD9BF)), AskodoxLook.adapt(const Color(0xFFDCF6E8)), AskodoxLook.adapt(const Color(0xFFF9F3DB)), AskodoxLook.adapt(const Color(0xFFEFDFE9)),
    AskodoxLook.adapt(const Color(0xFFEBD9BF)), AskodoxLook.adapt(const Color(0xFFDBF9F5)), AskodoxLook.adapt(const Color(0xFFF8EDDA)), AskodoxLook.adapt(const Color(0xFFEBD9BF)),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = askodoxPosTe(context);
    final name = te && '${product['name_te'] ?? ''}'.isNotEmpty ? '${product['name_te']}' : '${product['name']}';
    final photo = askodoxPosPhotoUrl(ref, businessId, product);
    final color = _colors[name.hashCode.abs() % _colors.length];
    final stock = product['stock_milli'];
    final low = product['low_stock'] == true;
    final icon = Container(
      // Owner 2026-11-20: a picture that fits the name (free emoji), never a bare letter.
      key: const Key('askodoxPosTileIcon'),
      color: color,
      alignment: Alignment.center,
      child: Text(
          askodoxItemIcon('${product['name'] ?? ''}',
              nameTe: '${product['name_te'] ?? ''}', category: '${product['category'] ?? ''}'),
          style: const TextStyle(fontSize: 34)),
    );
    return Material(
      color: AskodoxLook.sheet,
      elevation: 1,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: Stack(fit: StackFit.expand, children: [
              photo.isEmpty ? icon : AskodoxNetPicture(photo, width: 120, height: 100, fallback: icon, waiting: icon),
              if (askodoxPosInt(product['item_no']) > 0)
                Positioned(
                  top: 4,
                  left: 4,
                  child: Container(
                    key: const Key('askodoxPosTileNumber'),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(color: const Color(0xE62B1A0B), borderRadius: BorderRadius.circular(8)),
                    child: Text('${askodoxPosInt(product['item_no'])}',
                        style: TextStyle(color: AskodoxLook.sheet, fontSize: 11.5, fontWeight: FontWeight.w800)),
                  ),
                ),
              if (inCartMilli > 0)
                Positioned(
                  top: 4,
                  right: 4,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(color: AskodoxLook.adapt(const Color(0xFF2B823E)), borderRadius: BorderRadius.circular(10)),
                    child: Text(askodoxQty(inCartMilli, ''),
                        style: TextStyle(color: AskodoxLook.sheet, fontSize: 12, fontWeight: FontWeight.w800)),
                  ),
                ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 4, 6, 5),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
              Text(priceText, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5)),
              if (stock != null)
                Text('${askodoxWords(te, 'స్టాక్', 'Stock')} ${askodoxQty(askodoxPosInt(stock), askodoxUnitWord('${product['unit']}', te))}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.5, color: low ? AskodoxLook.adapt(const Color(0xFFCF2C17)) : AskodoxLook.adapt(const Color(0xFF5A4530)))),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Picks one photo and gives it small enough for an item tile, as base64 (null when cancelled).
Future<String?> askodoxPosPickPhoto(WidgetRef ref, String source) async {
  final picked = await ref.read(askodoxMediaPickerProvider).pick(source);
  final photo = picked.where((p) => p.isImage).firstOrNull;
  if (photo == null) return null;
  return askodoxPosShrinkPhoto(photo.bytes);
}

/// A JPEG of at most [side] points (it was a PNG, 6 to 8 times bigger: the studio's photo went over the server's limit and was
/// lost after the free picture was used).
/// 1000 points: the item's own page shows it across the whole phone (owner 2026-12-31); lists ask the server for a small copy.
Future<String?> askodoxPosShrinkPhoto(Uint8List bytes, {int side = 1000}) async {
  final small = await askodoxSmallPhoto(bytes, side: side, quality: 82, most: 290 * 1024);
  return small == null ? null : base64Encode(small);
}

/// Photo + "rate by quantity" + least quantity for one item (item details page).
class AskodoxPosRatesCard extends ConsumerStatefulWidget {
  const AskodoxPosRatesCard(
      {super.key, required this.businessId, required this.product, required this.onSaved, this.confirmSave});
  final String businessId;
  final AskodoxJson product;
  final VoidCallback onSaved;

  /// Asked with the new rates (per base unit) and the least quantity before they are saved (prices customers see:
  /// yes / no / stop); false = nothing saved. Null = saved at once.
  final Future<bool> Function(List<AskodoxJson> tiers, int? minQtyMilli)? confirmSave;

  @override
  ConsumerState<AskodoxPosRatesCard> createState() => _AskodoxPosRatesCardState();
}

class _TierRow {
  _TierRow(String qty, String total)
      : qty = TextEditingController(text: qty),
        total = TextEditingController(text: total);
  final TextEditingController qty;
  final TextEditingController total;
}

class _AskodoxPosRatesCardState extends ConsumerState<AskodoxPosRatesCard> {
  late bool _sameRate;
  final _rows = <_TierRow>[];
  final _minimum = TextEditingController();
  bool _busy = false;

  String get _unitKey => '${widget.product['unit'] ?? ''}';
  String get _unit => askodoxUnitWord(_unitKey, askodoxPosTe(context));

  /// Quantities people buy of this kind of item (Business Kit), one tap each instead of typing 0.25.
  List<int> get _steps {
    final forms = AskodoxShopForms.of(ref.read(askodoxPosBusinessProvider(widget.businessId)).valueOrNull);
    final own = forms?.steps(_unitKey) ?? const <int>[];
    if (own.isNotEmpty) return own;
    return _unitKey == 'kg' || _unitKey == 'l' ? const [250, 500, 1000, 5000, 10000] : const [2000, 5000, 10000];
  }

  void _addStep(int milli) {
    final price = askodoxPosInt(widget.product['price_paise']);
    final text = _plain(milli);
    if (_rows.any((r) => r.qty.text.trim() == text)) return;
    setState(() {
      _rows.removeWhere((r) => r.qty.text.trim().isEmpty && r.total.text.trim().isEmpty);
      // Starts at the ordinary price for that quantity; the owner types his own over it.
      _rows.add(_TierRow(text, askodoxPaise(askodoxRoundDiv(price * milli, 1000), symbol: false).replaceAll(',', '')));
    });
  }

  @override
  void initState() {
    super.initState();
    final tiers = askodoxPosList(widget.product['tiers']);
    _sameRate = tiers.isEmpty;
    for (final t in tiers) {
      final qty = askodoxPosInt(t['min_qty_milli']);
      final total = askodoxRoundDiv(askodoxPosInt(t['price_paise']) * qty, 1000);
      _rows.add(_TierRow(_plain(qty), askodoxPaise(total, symbol: false).replaceAll(',', '')));
    }
    final min = widget.product['min_qty_milli'];
    _minimum.text = min == null || askodoxPosInt(min) <= 0 ? '' : _plain(askodoxPosInt(min));
  }

  bool get _byWeight => const {'kg', 'l', 'm'}.contains(_unitKey);

  String _stepWords(bool te) => [for (final s in _steps.take(3)) askodoxQtyWord(s, _unitKey, te)].join(', ');

  static String _plain(int milli) {
    final v = milli / 1000;
    return v == v.roundToDouble() ? '${v.round()}' : '$v';
  }

  @override
  void dispose() {
    for (final r in _rows) {
      r.qty.dispose();
      r.total.dispose();
    }
    _minimum.dispose();
    super.dispose();
  }

  void _addRow() {
    // A useful first row: a quarter of a kilo / litre, else empty.
    final first = _rows.isEmpty && (_unitKey == 'kg' || _unitKey == 'l');
    _rows.add(_TierRow(first ? '0.25' : '', ''));
  }

  Future<void> _save() async {
    final te = askodoxPosTe(context);
    final tiers = <AskodoxJson>[];
    if (!_sameRate) {
      for (final r in _rows) {
        if (r.qty.text.trim().isEmpty && r.total.text.trim().isEmpty) continue;
        final qty = askodoxParseMilli(r.qty.text);
        final total = askodoxParsePaise(r.total.text);
        if (qty == null || qty <= 0 || total == null || total <= 0) {
          askodoxPosSnack(context, askodoxWords(te, 'ప్రతి వరుసలో పరిమాణం, ఆ పరిమాణానికి మొత్తం ధర రాయండి.', 'Each row needs a quantity and the price for that quantity.'));
          return;
        }
        tiers.add({'min_qty_milli': qty, 'price_paise': askodoxRoundDiv(total * 1000, qty)});
      }
    }
    final minText = _minimum.text.trim();
    final minimum = minText.isEmpty ? null : askodoxParseMilli(minText);
    if (minText.isNotEmpty && (minimum == null || minimum <= 0)) {
      askodoxPosSnack(context, askodoxWords(te, 'కనీస పరిమాణం సరిగ్గా రాయండి.', 'Type the minimum quantity as a number.'));
      return;
    }
    final confirm = widget.confirmSave;
    if (confirm != null && !await confirm(tiers, minimum)) return;
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(askodoxPosRepositoryProvider).setPricing(widget.businessId, '${widget.product['id']}', tiers, minimum);
      if (!mounted) return;
      askodoxPosSnack(context, askodoxWords(te, 'ధరలు సేవ్ అయ్యాయి.', 'Rates saved.'));
      widget.onSaved();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _photo(String source) async {
    final te = askodoxPosTe(context);
    final data = await askodoxPosPickPhoto(ref, source);
    if (data == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final repo = ref.read(askodoxPosRepositoryProvider);
      await repo.setPhoto(widget.businessId, '${widget.product['id']}', data);
      if (!mounted) return;
      askodoxPosSnack(context, askodoxWords(te, 'ఫోటో సేవ్ అయింది.', 'Photo saved.'));
      final neat = await askodoxNeatPhoto(context, repo, businessId: widget.businessId, productId: '${widget.product['id']}', photo: data);
      if (neat != null) await repo.setPhoto(widget.businessId, '${widget.product['id']}', neat);
      if (!mounted) return;
      widget.onSaved();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Owner 2026-11-19 (clothes shop model photo, with a cost note): the owner's own photo of the item -> an AI studio
  /// photo. Clothes / sarees / footwear: worn by a model; everything else: a clean shop photo on a plain background.
  /// The cost is told BEFORE it is made; the new photo is saved only when the owner taps "Use this photo".
  Future<void> _studio() async {
    final te = askodoxPosTe(context);
    final business = ref.read(askodoxPosBusinessProvider(widget.businessId)).valueOrNull ?? const <String, Object?>{};
    final wear = const {'clothing', 'footwear'}.contains('${business['template'] ?? ''}');
    final go = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(askodoxWords(te, 'AI స్టూడియో ఫోటో', 'AI studio photo')),
        content: Text(te
            ? '${wear ? 'మీ బట్ట ఫోటో నుంచి మోడల్ వేసుకున్నట్టు ఫోటో' : 'మీ ఐటమ్ ఫోటో నుంచి షాప్-స్టైల్ శుభ్రమైన ఫోటో'} తయారవుతుంది.\n\n'
                '💰 ఖర్చు: ఒక్కో ఫోటోకి 1 AI క్రెడిట్ (ఛార్జింగ్ ఆఫ్ ఉన్నప్పుడు రోజుకి కొన్ని ఉచితం). నచ్చితేనే సేవ్ చేయండి.'
            : askodoxFill('Makes {0} from your own photo of the item.\n\n💰 Cost: 1 AI Credit per picture (a few are free each day while no money is being charged). Save it only if you like it.', [wear ? askodoxWordsFor('a photo of a model wearing it') : askodoxWordsFor('a clean shop-style photo')])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
          OutlinedButton(onPressed: () => Navigator.pop(dialog, 'camera'), child: Text(askodoxWords(te, 'ఫోటో తీయి', 'Take photo'))),
          FilledButton(onPressed: () => Navigator.pop(dialog, 'gallery'), child: Text(askodoxWords(te, 'గ్యాలరీ', 'Gallery'))),
        ],
      ),
    );
    if (go == null || !mounted) return;
    final picked = (await ref.read(askodoxMediaPickerProvider).pick(go)).where((x) => x.isImage).firstOrNull;
    if (picked == null || !mounted) return;
    final name = '${widget.product['name'] ?? ''}';
    final prompt = wear
        ? 'Show this exact garment "$name" worn by a natural-looking Indian model, full view, plain light studio background, '
            'true colours and design of the cloth exactly as in the photo, no text, no logos.'
        : 'Make a clean shop catalogue photo of this exact product "$name": centred, plain white background, soft light, '
            'true colours and labels as in the photo, no extra objects, no text.';
    setState(() => _busy = true);
    try {
      final token = ref.read(authSessionProvider).tokenPlaceholder;
      final out = await ref
          .read(imageStudioServiceProvider)
          .edit(prompt: prompt, images: [picked.bytes], language: te ? 'te' : 'en', authToken: token);
      if (!mounted) return;
      final bytes = out.bytes;
      if (!out.ok || bytes == null) {
        askodoxPosSnack(
            context,
            switch (out.code) {
              'daily_limit' => askodoxWords(te, 'ఈరోజు ఉచిత ఫోటోలు అయిపోయాయి. రేపు మళ్ళీ చూడండి.', "Today's free pictures are used up. Try tomorrow."),
              'credits_low' => askodoxWords(te, 'AI క్రెడిట్స్ సరిపోవు — కొంచెం రీఛార్జ్ చేయండి.', 'Not enough AI Credits — please recharge a little.'),
              'sign_in' => askodoxWords(te, 'ముందు సైన్ ఇన్ చేయండి.', 'Please sign in first.'),
              _ => askodoxWords(te, 'ఈసారి ఫోటో రాలేదు. మళ్ళీ ప్రయత్నించండి.', 'The picture could not be made this time. Please try again.'),
            });
        return;
      }
      final keep = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          content: Image.memory(bytes, fit: BoxFit.contain),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(askodoxWords(te, 'వద్దు', 'No'))),
            FilledButton(
                key: const Key('askodoxPosStudioUse'),
                onPressed: () => Navigator.pop(dialog, true),
                child: Text(askodoxWords(te, 'ఈ ఫోటో వాడు', 'Use this photo'))),
          ],
        ),
      );
      if (keep != true || !mounted) return;
      final data = await askodoxPosShrinkPhoto(bytes);
      if (data == null || !mounted) return;
      await ref.read(askodoxPosRepositoryProvider).setPhoto(widget.businessId, '${widget.product['id']}', data);
      if (!mounted) return;
      askodoxPosSnack(context, askodoxWords(te, 'ఫోటో సేవ్ అయింది.', 'Photo saved.'));
      widget.onSaved();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _photoButton(String key, IconData icon, String label, VoidCallback onTap) => OutlinedButton(
        key: Key(key),
        style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 44),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
        onPressed: _busy ? null : onTap,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 18), const SizedBox(width: 6), Text(label)]),
        ),
      );

  /// No selling price stands: said so, with the two ways to one.
  List<Widget> _noPrice(bool te, AskodoxJson p) => [
        Text(
            p['ask_price'] == true
                ? askodoxWords(te, 'కొనేవాళ్ళు ఈ ధర అడుగుతారు', 'Customers ask you this price')
                : p['buy_only'] == true
                    ? askodoxWords(te, 'మీరు కొనే ఐటమ్ ఇది, అమ్మే ధర లేదు', 'You buy this item; it has no selling price')
                    : askodoxWords(te, 'ఈ ఐటమ్‌కి ఇంకా ధర లేదు', 'This item has no price yet'),
            key: const Key('askodoxPosNoPrice'),
            style: const TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (askodoxNeedsPrice(p))
            FilledButton(
              key: const Key('askodoxPosNoPriceFill'),
              onPressed: _busy
                  ? null
                  : () {
                      final go = GoRouter.of(context);
                      widget.onSaved();
                      go.push('/pos/${widget.businessId}/ready');
                    },
              child: Text(askodoxWords(te, 'నువ్వే నింపు', 'You fill it')),
            ),
          OutlinedButton(
            key: const Key('askodoxPosNoPriceOwn'),
            onPressed: _busy ? null : _ownPrice,
            child: Text(askodoxWords(te, 'ధర నేను రాస్తా', 'I will write the price')),
          ),
        ]),
        const SizedBox(height: 10),
      ];

  Future<void> _ownPrice() async {
    final paise = await askodoxAskNewPrice(context, 0);
    if (paise == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(askodoxPosRepositoryProvider).updateProduct(widget.businessId, '${widget.product['id']}', {'price_paise': paise});
      if (!mounted) return;
      askodoxPosSnack(context, askodoxWords(askodoxPosTe(context), 'సేవ్ అయింది ✓', 'Saved ✓'));
      widget.onSaved();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(askodoxPosTe(context)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final p = widget.product;
    final price = askodoxPaise(askodoxPosInt(p['price_paise']));
    final photo = askodoxPosPhotoUrl(ref, widget.businessId, p);
    final none = Container(color: AskodoxLook.adapt(const Color(0xFFFFF6E8)), child: const Icon(Icons.image_outlined));
    return Card(
      key: const Key('askodoxPosRatesCard'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // Three equal buttons beside the picture (owner's phone 2027-01-01: one under another they filled half the screen).
          SizedBox(
            height: 104,
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: SizedBox(
                  width: 104,
                  child: photo.isEmpty ? none : AskodoxNetPicture(photo, width: 104, height: 104, fallback: none, waiting: none),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(
                    child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Expanded(
                          child: _photoButton('askodoxPosPhotoCamera', Icons.photo_camera_outlined, askodoxWords(te, 'ఫోటో తీయండి', 'Take photo'),
                              () => _photo('camera'))),
                      const SizedBox(width: 8),
                      Expanded(
                          child: _photoButton('askodoxPosPhotoGallery', Icons.photo_library_outlined, askodoxWords(te, 'గ్యాలరీ', 'Gallery'),
                              () => _photo('gallery'))),
                    ]),
                  ),
                  const SizedBox(height: 8),
                  // Owner 2026-11-19: AI studio photo (clothes -> worn by a model; anything else -> a clean shop photo).
                  Expanded(
                      child: _photoButton(
                          'askodoxPosPhotoStudio', Icons.auto_awesome_outlined, askodoxWords(te, 'AI స్టూడియో ఫోటో', 'AI studio photo'), _studio)),
                ]),
              ),
            ]),
          ),
          AskodoxTurnRow(businessId: widget.businessId, product: p),
          AskodoxItemPageRow(businessId: widget.businessId, product: p, onSaved: widget.onSaved),
          const Divider(height: 22),
          if (askodoxPosInt(p['price_paise']) <= 0) ..._noPrice(te, p),
          // Worked out from a price: nothing to say here until one stands (kept rates are still shown).
          if (askodoxPosInt(p['price_paise']) > 0 || _rows.isNotEmpty) ...[
          Text(askodoxWords(te, 'పరిమాణం బట్టి ధర', 'Rate by quantity'), style: const TextStyle(fontWeight: FontWeight.w800)),
          RadioGroup<bool>(
            groupValue: _sameRate,
            onChanged: (v) => setState(() {
              _sameRate = v ?? true;
              if (!_sameRate && _rows.isEmpty) _addRow();
            }),
            child: Column(children: [
              RadioListTile<bool>(
                key: const Key('askodoxPosSameRate'),
                contentPadding: EdgeInsets.zero,
                value: true,
                title: Text(te ? 'ఒకే ధర — $price / $_unit నుండి లెక్క' : askodoxFill('One rate — work it out from {0} / {1}', [price, _unit])),
              ),
              RadioListTile<bool>(
                key: const Key('askodoxPosTieredRate'),
                contentPadding: EdgeInsets.zero,
                value: false,
                title: Text(te
                    ? 'ఎక్కువ కొంటే వేరే ధర (${_stepWords(te)})'
                    : askodoxFill('A different rate for more ({0})', [_stepWords(te)])),
              ),
            ]),
          ),
          if (!_sameRate) ...[
            Text(
                askodoxWords(te, 'ఎంత పరిమాణానికి ఎంత ధరో రాయండి. ఎక్కువ కొంటే ఆ వరుసలోని రేటు వాడుతుంది.', 'Write the price for each quantity. Larger amounts use the rate of the biggest row they reach.'),
                style: const TextStyle(fontSize: 12)),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                for (final s in _steps)
                  ActionChip(
                    key: ValueKey('askodoxPosTierStep-$s'),
                    label: Text(askodoxQtyWord(s, _unitKey, te), style: const TextStyle(fontSize: 15)),
                    onPressed: () => _addStep(s),
                  ),
              ]),
            ),
            for (var i = 0; i < _rows.length; i++)
              Row(key: ValueKey('askodoxPosTier-$i'), children: [
                Expanded(
                  child: AskodoxPosField(
                    key: ValueKey('askodoxPosTierQty-$i'),
                    controller: _rows[i].qty,
                    number: true,
                    label: te ? 'పరిమాణం ($_unit)' : askodoxFill('Quantity ({0})', [_unit]),
                    guideEn: _byWeight ? 'How much the customer buys for this rate, in $_unit. A quarter is 0.25.' : 'How many the customer buys for this rate.',
                    guideTe: _byWeight ? 'ఈ ధరకు కస్టమర్ ఎంత కొంటారో ($_unit లో). పావు = 0.25.' : 'ఈ ధరకు కస్టమర్ ఎన్ని కొంటారో.',
                    exampleEn: _byWeight ? '0.25 · 1 · 10' : '3 · 6 · 12',
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: AskodoxPosField(
                    key: ValueKey('askodoxPosTierTotal-$i'),
                    controller: _rows[i].total,
                    number: true,
                    label: askodoxWords(te, 'ఎంత ధర (₹)', 'Price for that (₹)'),
                    guideEn: 'The total price for that quantity, not for one.',
                    guideTe: 'ఆ పరిమాణానికి మొత్తం ధర. ఒక్కదాని ధర కాదు.',
                    exampleEn: '45',
                  ),
                ),
                IconButton(tooltip: askodoxIconTip(Icons.close), 
                  key: ValueKey('askodoxPosTierRemove-$i'),
                  onPressed: () => setState(() => _rows.removeAt(i)),
                  icon: const Icon(Icons.close, size: 18),
                ),
              ]),
            if (_rows.length < 12)
              TextButton.icon(
                key: const Key('askodoxPosTierAdd'),
                onPressed: () => setState(_addRow),
                icon: const Icon(Icons.add),
                label: Text(askodoxWords(te, 'ఇంకో పరిమాణం', 'Add a quantity')),
              ),
          ],
          AskodoxPosField(
            key: const Key('askodoxPosMinQty'),
            controller: _minimum,
            number: true,
            label: te ? 'కనీసం ఎంత అమ్ముతారు ($_unit, ఖాళీ = ఎంతైనా)' : askodoxFill('Smallest quantity you sell ({0}, empty = any)', [_unit]),
            guideEn: 'The smallest amount you sell of this item. The bill refuses less. Leave empty to sell any amount.',
            guideTe: 'ఈ సరుకు కనీసం ఎంత అమ్ముతారో. అంతకంటే తక్కువ బిల్లులో రాదు. ఎంతైనా అమ్మితే ఖాళీగా ఉంచండి.',
            exampleEn: _byWeight ? '0.25' : '1',
          ),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.tonal(
              key: const Key('askodoxPosRatesSave'),
              onPressed: _busy ? null : _save,
              child: Text(askodoxWords(te, 'ధరలు సేవ్', 'Save rates')),
            ),
          ),
          ],
        ]),
      ),
    );
  }
}
