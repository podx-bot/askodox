import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../services/media_picker.dart';
import '../data/pos_hardware.dart';
import '../data/pos_repository.dart';
import '../domain/pos_money.dart';
import '../domain/pos_scale.dart';
import '../domain/shop_forms.dart';
import '../../../shared/widgets/askodox_field_guide.dart';
import 'pos_common.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../../core/i18n/app_words.dart';


// ------------------------------------------------------------------ items
/// The new-item form (packet photo, barcode, GST, stock / batch / serial tracking). The items list and each item's
/// own page are 3-step pages (lib/features/steps/presentation/items_steps_screens.dart, item_details_steps_screen.dart).
class AskodoxPosItemForm extends ConsumerStatefulWidget {
  const AskodoxPosItemForm({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxPosItemForm> createState() => _AskodoxPosItemFormState();
}

class _AskodoxPosItemFormState extends ConsumerState<AskodoxPosItemForm> {
  final _name = TextEditingController();
  final _nameTe = TextEditingController();
  final _price = TextEditingController();
  final _hsn = TextEditingController();
  final _barcode = TextEditingController();
  final _opening = TextEditingController();
  /// Null until a unit is picked: the shop's own kind says how it sells (owner 2026-12-29: a chicken shop starts with kilos).
  String? _pickedUnit;
  AskodoxShopForms? get _forms => AskodoxShopForms.of(ref.watch(askodoxPosBusinessProvider(widget.businessId)).valueOrNull);
  String get _unit => _pickedUnit ?? _forms?.units.firstOrNull ?? 'pcs';
  bool _allUnits = false;
  int _rate = 0;
  String _category = 'taxable';
  bool _inclusive = true;
  bool _track = false;
  bool _batches = false;
  bool _serials = false;
  bool _imei = false;
  bool _busy = false;
  String? _error;

  static const _units = ['pcs', 'kg', 'g', 'l', 'ml', 'm', 'dozen', 'box', 'plate', 'hour', 'service', 'pack'];
  static const _rates = [0, 10, 25, 100, 150, 300, 500, 600, 1200, 1800, 2800, 4000];

  @override
  void dispose() {
    for (final c in [_name, _nameTe, _price, _hsn, _barcode, _opening]) {
      c.dispose();
    }
    super.dispose();
  }

  bool _readingPhoto = false;
  String _photoExpiry = '';

  /// Owner 2026-11-19: a photo of the packet fills the name, the MRP, the barcode; nothing is typed that the pack shows.
  Future<void> _fromPhoto(String source) async {
    final te = askodoxPosTe(context);
    final picked = (await ref.read(askodoxMediaPickerProvider).pick(source)).where((a) => a.isImage).toList();
    if (picked.isEmpty || !mounted) return;
    if (picked.any((a) => a.bytes.length > 4400000)) {
      askodoxPosSnack(context, askodoxWords(te, 'ఫోటో చాలా పెద్దది. చిన్న ఫోటో వాడండి.', 'That photo is too large. Use a smaller one.'));
      return;
    }
    setState(() => _readingPhoto = true);
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).productPhoto(widget.businessId, [
        for (final a in picked.take(2)) {'data': base64Encode(a.bytes), 'mime': a.mimeType},
      ]);
      if (!mounted) return;
      if (out['read'] != true) {
        askodoxPosSnack(context, askodoxWords(te, 'ఫోటో నుంచి చదవలేకపోయాను. పేరు కనిపించేలా మళ్ళీ తీయండి.', 'Could not read that photo. Take it again with the name visible.'));
        return;
      }
      setState(() {
        _name.text = '${out['name'] ?? ''}';
        final paise = out['price_paise'];
        if (paise is num) _price.text = paise % 100 == 0 ? '${paise ~/ 100}' : (paise / 100).toStringAsFixed(2);
        if ('${out['barcode'] ?? ''}'.isNotEmpty) _barcode.text = '${out['barcode']}';
        if (_units.contains('${out['unit']}')) _pickedUnit = '${out['unit']}';
        _photoExpiry = '${out['expiry_date'] ?? ''}';
        if (_photoExpiry.isNotEmpty) _batches = true; // an item with an expiry date is kept by batch
      });
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    } finally {
      if (mounted) setState(() => _readingPhoto = false);
    }
  }

  // Owner 2026-11-24: a scanned barcode fills the item -- from a shop on ASKODOX that sells the same pack (never its
  // selling price), else open data. The MRP printed on the pack becomes the price only when the box is empty.
  String _masterPhotoRef = '';
  String _barcodeNote = '';

  Future<void> _fillFromBarcode(bool te) async {
    final code = _barcode.text.trim();
    if (code.length < 8) return;
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).barcodeLookup(widget.businessId, code);
      if (!mounted) return;
      final item = askodoxPosMap(out['item']);
      if (out['found'] != true || item.isEmpty) {
        setState(() => _barcodeNote = askodoxWords(te, 'ఈ బార్‌కోడ్ ఇంకా ఎక్కడా లేదు. పేరు రాయండి.', 'This barcode is new. Type the name.'));
        return;
      }
      setState(() {
        if (_name.text.trim().isEmpty) _name.text = '${item['name'] ?? ''}';
        if (_nameTe.text.trim().isEmpty) _nameTe.text = '${item['name_te'] ?? ''}';
        final mrp = item['mrp_paise'];
        if (_price.text.trim().isEmpty && mrp is num && mrp > 0) {
          _price.text = mrp % 100 == 0 ? '${mrp ~/ 100}' : (mrp / 100).toStringAsFixed(2);
        }
        _masterPhotoRef = '${item['photo'] ?? ''}';
        final credit = '${item['credit'] ?? ''}';
        _barcodeNote = te
            ? 'బార్‌కోడ్‌తో నింపాను${credit.isEmpty ? '' : ' ($credit)'}. ఒకసారి చూడండి.'
            : askodoxFill('Filled from the barcode{0}. Check once.', [credit.isEmpty ? '' : ' ($credit)']);
      });
    } catch (_) {}
  }

  Future<void> _save() async {
    final te = askodoxPosTe(context);
    final price = askodoxParsePaise(_price.text);
    final name = _name.text.trim().isEmpty ? _nameTe.text.trim() : _name.text.trim();
    if (name.isEmpty || price == null) {
      setState(() => _error = askodoxWords(te, 'పేరు, ధర తప్పనిసరి.', 'Name and price are required.'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final created = await ref.read(askodoxPosRepositoryProvider).addProduct(widget.businessId, {
        'name': name,
        'name_te': _nameTe.text.trim(),
        'unit': _unit,
        'price_paise': price,
        'price_includes_tax': _inclusive,
        'rate_bp': _rate,
        'category': _category,
        'hsn_sac': _hsn.text.trim(),
        'barcode': _barcode.text.trim(),
        'track_stock': _track || _batches || _serials,
        'track_batches': _batches,
        'track_serials': _serials,
        if (_serials) 'serial_kind': _imei ? 'imei' : '',
        if (_track && !_batches && !_serials) 'opening_stock_milli': askodoxParseMilli(_opening.text) ?? 0,
      });
      final made = '${created['id'] ?? ''}';
      if (_masterPhotoRef.isNotEmpty && made.isNotEmpty) {
        try {  // the pack photo comes along (best effort; the item is already saved)
          final repo = ref.read(askodoxPosRepositoryProvider);
          final photo = await repo.masterPhoto(_masterPhotoRef);
          final data = '${photo['image_base64'] ?? ''}';
          if (data.isNotEmpty) await repo.setPhoto(widget.businessId, made, data);
        } catch (_) {}
      }
      if (mounted) Navigator.of(context).pop(true);
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _error = e.message(te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final categories = {
      'taxable': askodoxWords(te, 'పన్ను వర్తించేది', 'Taxable'),
      'exempt': askodoxWords(te, 'మినహాయింపు (exempt)', 'Exempt'),
      'nil_rated': askodoxWords(te, 'నిల్ రేటు', 'Nil rated'),
      'non_gst': askodoxWords(te, 'GST కాదు', 'Non-GST'),
      'zero_rated_lut': askodoxWords(te, 'ఎగుమతి (LUT)', 'Zero-rated export (LUT)'),
    };
    final forms = _forms;
    final exampleTe = forms?.example(true) ?? '', exampleEn = forms?.example(false) ?? '';
    // This shop's own units, the first one already chosen; "another" opens every unit.
    final units = forms == null || forms.units.isEmpty || _allUnits ? _units : [...{...forms.units, _unit}];
    bool shows(String box) => forms?.shows(box) ?? true;
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'కొత్త సరుకు', 'New item'))),
      body: ListView(key: const Key('askodoxPosItemForm'), padding: const EdgeInsets.all(16), children: [
        Row(children: [
          Expanded(
            child: FilledButton.tonalIcon(
              key: const Key('askodoxPosItemPhoto'),
              onPressed: _readingPhoto || _busy ? null : () => _fromPhoto('camera'),
              icon: _readingPhoto
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.photo_camera_outlined),
              label: Text(_readingPhoto
                  ? (askodoxWords(te, 'చదువుతున్నాను…', 'Reading…'))
                  : (askodoxWords(te, 'ప్యాకెట్ ఫోటో తీయండి — పేరు, ధర నిండుతాయి', 'Photo of the packet — fills name and price'))),
            ),
          ),
          IconButton(
            key: const Key('askodoxPosItemPhotoGallery'),
            tooltip: askodoxWords(te, 'గ్యాలరీ', 'Gallery'),
            onPressed: _readingPhoto || _busy ? null : () => _fromPhoto('photos'),
            icon: const Icon(Icons.photo_library_outlined),
          ),
        ]),
        if (_photoExpiry.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
                te
                    ? 'ప్యాకెట్ మీద ఎక్స్‌పైరీ: $_photoExpiry. స్టాక్ (కొనుగోలు బిల్లు) చేర్చేటప్పుడు ఈ తేదీ పెట్టండి; దగ్గరపడితే ASKODOX చెబుతుంది.'
                    : askodoxFill('Expiry on the pack: {0}. Enter it when you add the stock (purchase bill); ASKODOX warns you before it expires.', [_photoExpiry]),
                key: const Key('askodoxPosItemPhotoExpiry'),
                style: TextStyle(fontSize: 12.5, color: AskodoxLook.adapt(const Color(0xFFC15315)))),
          ),
        const SizedBox(height: 12),
        // A person who reads Telugu starts with the Telugu name; the English one is only if they want it.
        for (final telugu in te ? const [true, false] : const [false, true])
          if (telugu)
            AskodoxPosField(controller: _nameTe, label: askodoxWords(te, 'సరుకు పేరు', 'Telugu name (optional)'), maxLength: 80,
                guideEn: 'The same name in Telugu, so you can search it in Telugu at the counter. Optional.',
                guideTe: 'కస్టమర్లు పిలిచే పేరు. ఇదే బిల్లులో కనిపిస్తుంది.',
                exampleEn: exampleTe, exampleTe: exampleTe)
          else
            AskodoxPosField(controller: _name, label: askodoxWords(te, 'ఇంగ్లీష్ పేరు (తెలియకపోతే వదిలేయండి)', 'Name'), maxLength: 80,
                guideEn: 'The item name customers know, with the size if it matters. It is printed on the bill and shown online.',
                guideTe: 'అదే పేరు ఇంగ్లీష్‌లో. లేకపోయినా పర్వాలేదు.',
                exampleEn: exampleEn, exampleTe: exampleEn),
        Text(askodoxWords(te, 'ఎలా అమ్ముతారు?', 'How is it sold?'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        Wrap(key: const Key('askodoxPosItemSoldBy'), spacing: 8, runSpacing: 6, children: [
          for (final u in units)
            ChoiceChip(
              key: ValueKey('askodoxPosItemUnit-$u'),
              label: Text(askodoxSoldBy(u, te), style: const TextStyle(fontSize: 15)),
              selected: _unit == u,
              onSelected: (_) => setState(() => _pickedUnit = u),
            ),
          if (units.length < _units.length)
            ActionChip(
              key: const Key('askodoxPosItemUnitMore'),
              label: Text(askodoxWords(te, 'వేరేది', 'Another'), style: const TextStyle(fontSize: 15)),
              onPressed: () => setState(() => _allUnits = true),
            ),
        ]),
        const SizedBox(height: 10),
        AskodoxPosField(controller: _price, number: true,
            label: te ? '1 ${askodoxForWord(askodoxUnitWord(_unit, te))} మీ ధర (₹)' : askodoxFill('Your price for 1 {0} (₹)', [askodoxUnitWord(_unit, te)]),
            guideEn: 'Your selling price for ONE of what you chose above. You can set a different online price later.',
            guideTe: 'పైన ఎంచుకున్నదానికి, ఒక్కదానికి మీ అమ్మకం ధర. ఆన్‌లైన్ ధర తర్వాత విడిగా పెట్టొచ్చు.',
            exampleEn: '200', exampleTe: '200'),
        DropdownButtonFormField<String>(
          initialValue: _category,
          isExpanded: true,
          decoration: InputDecoration(labelText: askodoxWords(te, 'పన్ను రకం', 'Tax type'), border: const OutlineInputBorder(), isDense: true),
          items: [for (final e in categories.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
          onChanged: (v) => setState(() => _category = v ?? _category),
        ),
        const SizedBox(height: 10),
        if (_category == 'taxable')
          DropdownButtonFormField<int>(isExpanded: true, 
            key: const Key('askodoxPosRate'),
            initialValue: _rate,
            decoration: InputDecoration(
                labelText: askodoxWords(te, 'GST రేటు (మీ వర్గీకరణ)', 'GST rate (your classification)'),
                border: const OutlineInputBorder(),
                isDense: true,
                suffixIcon: const AskodoxFieldGuideButton(
                    titleEn: 'GST rate', titleTe: 'GST రేటు',
                    en: 'The GST % for this item from your own classification (your accountant / supplier bill). ASKODOX never chooses it for you.',
                    te: 'మీ వర్గీకరణ ప్రకారం ఈ సరుకు GST % (మీ అకౌంటెంట్ / సప్లయర్ బిల్లు). ASKODOX మీ తరఫున ఎంచుకోదు.')),
            items: [for (final r in _rates) DropdownMenuItem(value: r, child: Text(askodoxRate(r)))],
            onChanged: (v) => setState(() => _rate = v ?? _rate),
          ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _inclusive,
          onChanged: (v) => setState(() => _inclusive = v),
          title: Text(askodoxWords(te, 'ధరలో GST కలిసి ఉంది', 'Price includes GST')),
        ),
        AskodoxPosField(controller: _hsn, number: true, decimal: false, label: 'HSN / SAC', maxLength: 8,
            hint: askodoxWords(te, 'మీ అకౌంటెంట్ ఇచ్చిన కోడ్', 'Code from your own classification'),
            guideEn: 'The 4, 6 or 8 digit tax code for this item. Take it from your accountant or your supplier\'s bill — ASKODOX never guesses it. Not needed if you are not GST registered.',
            guideTe: 'ఈ సరుకు 4, 6 లేదా 8 అంకెల పన్ను కోడ్. మీ అకౌంటెంట్ నుండి లేదా సప్లయర్ బిల్లు నుండి తీసుకోండి — ASKODOX ఊహించదు. GST లేనివారికి అవసరం లేదు.'),
        if (shows('barcode') || _barcode.text.isNotEmpty) Row(children: [
          Expanded(
              child: AskodoxPosField(controller: _barcode, label: askodoxWords(te, 'బార్‌కోడ్ (కావాలంటే)', 'Barcode (optional)'), maxLength: 64,
                  guideEn: 'The number under the bars on the pack. Tap the scan button to read it from a photo. Optional.',
                  guideTe: 'ప్యాక్‌పై గీతల కింద ఉన్న నంబర్. ఫోటో నుండి చదవడానికి స్కాన్ బటన్ నొక్కండి. కావాలంటే రాయండి.')),
          IconButton(
            key: const Key('askodoxPosItemScan'),
            tooltip: askodoxWords(te, 'బార్‌కోడ్ స్కాన్', 'Scan barcode'),
            onPressed: () async {
              try {
                final code = await ref.read(askodoxBarcodeScannerProvider).scan(context);
                if (code != null && mounted) {
                  setState(() => _barcode.text = askodoxCleanBarcode(code));
                  unawaited(_fillFromBarcode(te));
                }
              } on AskodoxScanException catch (e) {
                if (context.mounted) askodoxPosSnack(context, e.message(te));
              }
            },
            icon: const Icon(Icons.qr_code_scanner),
          ),
          IconButton(
            key: const Key('askodoxPosItemBarcodeFill'),
            tooltip: askodoxWords(te, 'బార్‌కోడ్‌తో నింపు', 'Fill from the barcode'),
            onPressed: () => _fillFromBarcode(te),
            icon: const Icon(Icons.auto_fix_high_outlined),
          ),
        ]),
        if (_barcodeNote.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(_barcodeNote, key: const Key('askodoxPosItemBarcodeNote'), style: const TextStyle(fontSize: 12.5)),
          ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _track,
          onChanged: (v) => setState(() => _track = v),
          title: Text(askodoxWords(te, 'స్టాక్ లెక్క పెట్టు', 'Track stock')),
        ),
        if (shows('batch') || _batches) SwitchListTile(
          key: const Key('askodoxPosTrackBatches'),
          contentPadding: EdgeInsets.zero,
          value: _batches,
          onChanged: (v) => setState(() => _batches = v),
          title: Text(askodoxWords(te, 'బ్యాచ్ / ఎక్స్‌పైరీ లెక్క (మందులు మొదలైనవి)', 'Track batch / expiry (medicines etc.)')),
          subtitle: Text(askodoxWords(te, 'స్టాక్ కొనుగోలు బిల్లుతో బ్యాచ్ వారీగా వస్తుంది; ఎక్స్‌పైర్ అయినది అమ్మకానికి రాదు.', 'Stock is added batch by batch from purchase bills; expired stock is never sold.')),
        ),
        if (shows('serial') || _serials) SwitchListTile(
          key: const Key('askodoxPosTrackSerials'),
          contentPadding: EdgeInsets.zero,
          value: _serials,
          onChanged: (v) => setState(() => _serials = v),
          title: Text(askodoxWords(te, 'సీరియల్ / IMEI ప్రతి పీస్‌కి (మొబైల్స్, ఎలక్ట్రానిక్స్)', 'Serial / IMEI per piece (mobiles, electronics)')),
          subtitle: Text(askodoxWords(te, 'కొనుగోలు బిల్లుతో నంబర్లు వస్తాయి; అమ్మేటప్పుడు ఏ పీస్ అమ్మారో ఎంచుకోవాలి.', 'Numbers come in with purchase bills; at each sale, pick the exact pieces.')),
        ),
        if (_serials)
          CheckboxListTile(
            key: const Key('askodoxPosImei'),
            contentPadding: EdgeInsets.zero,
            value: _imei,
            onChanged: (v) => setState(() => _imei = v ?? false),
            title: Text(askodoxWords(te, 'ఇవి IMEI నంబర్లు (15 అంకెలు, చెక్ అంకెతో పరీక్ష)', 'These are IMEIs (15 digits, check digit verified)')),
          ),
        if (_track && !_batches && !_serials) AskodoxPosField(controller: _opening, number: true, label: te ? 'ఇప్పుడు ఉన్న స్టాక్ (${askodoxUnitWord(_unit, te)})' : askodoxFill('Opening stock ({0})', [askodoxUnitWord(_unit, te)])),
        if (_error != null) Text(_error!, key: const Key('askodoxPosItemError'), style: TextStyle(color: Theme.of(context).colorScheme.error)),
        FilledButton(key: const Key('askodoxPosSaveItem'), onPressed: _busy ? null : _save, child: Text(askodoxWords(te, 'సేవ్', 'Save'))),
      ]),
    );
  }
}

// -------------------------------------------------------------- customers
/// "Save these?" (owner 2026-11-24): people who ordered or got a bill, one row each, side by side chips -- ✓ saves to
/// the customer list, ✕ never shows that number again. Hidden when there is nobody to suggest.
class AskodoxCustomerSuggestions extends ConsumerStatefulWidget {
  const AskodoxCustomerSuggestions({super.key, required this.businessId, this.onSaved});
  final String businessId;
  final VoidCallback? onSaved;

  @override
  ConsumerState<AskodoxCustomerSuggestions> createState() => _AskodoxCustomerSuggestionsState();
}

class _AskodoxCustomerSuggestionsState extends ConsumerState<AskodoxCustomerSuggestions> {
  List<AskodoxJson> _rows = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = await ref.read(askodoxPosRepositoryProvider).customerSuggestions(widget.businessId);
      if (mounted) setState(() => _rows = rows);
    } catch (_) {
      // Suggestions are extra: no network = no strip.
    }
  }

  final Set<String> _saving = {};

  Future<void> _save(AskodoxJson row) async {
    final te = askodoxPosTe(context);
    final phone = '${row['phone']}';
    if (!_saving.add(phone)) return; // tapped twice: it is on its way
    final name = '${row['name'] ?? ''}'.trim().isEmpty ? phone : '${row['name']}';
    try {
      await ref.read(askodoxPosRepositoryProvider).addCustomer(widget.businessId, {'name': name, 'phone': phone});
      if (!mounted) return;
      setState(() => _rows = [for (final r in _rows) if ('${r['phone']}' != phone) r]);
      askodoxPosSnack(context, te ? '✓ $name కస్టమర్ లిస్ట్‌లో చేరారు.' : askodoxFill('✓ {0} saved to the customer list.', [name]));
      widget.onSaved?.call();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    } finally {
      _saving.remove(phone);
    }
  }

  Future<void> _skip(AskodoxJson row) async {
    final phone = '${row['phone']}';
    setState(() => _rows = [for (final r in _rows) if ('${r['phone']}' != phone) r]);
    try {
      await ref.read(askodoxPosRepositoryProvider).skipCustomerSuggestion(widget.businessId, phone);
    } catch (_) {
      // Shown again next time: harmless.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_rows.isEmpty) return const SizedBox.shrink();
    final te = askodoxPosTe(context);
    return Card(
      key: const Key('askodoxCustomerSuggestions'),
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(te ? 'వీళ్ళని కస్టమర్ లిస్ట్‌లో చేర్చాలా? (${_rows.length})' : askodoxFill('Save these customers? ({0})', [_rows.length]),
              style: Theme.of(context).textTheme.titleSmall),
          Text(askodoxWords(te, 'మీ షాప్‌లో ఆర్డర్ చేసినవాళ్ళు / బిల్లు పంపినవాళ్ళు.', 'People who ordered or got a bill from you.'),
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 6),
          SizedBox(
            height: 58,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _rows.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, i) {
                final r = _rows[i];
                final phone = '${r['phone']}';
                final name = '${r['name'] ?? ''}'.trim();
                return DecoratedBox(
                  key: ValueKey('askodoxCustomerSuggestion-$phone'),
                  decoration: BoxDecoration(
                      border: Border.all(color: Theme.of(context).dividerColor), borderRadius: BorderRadius.circular(12)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Padding(
                      padding: const EdgeInsets.only(left: 10),
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        Text(name.isEmpty ? '••${phone.substring(phone.length - 4)}' : name,
                            style: const TextStyle(fontWeight: FontWeight.w700)),
                        Text(te ? '${r['times']} సార్లు' : askodoxFill('{0} times', [r['times']]), style: Theme.of(context).textTheme.bodySmall),
                      ]),
                    ),
                    IconButton(
                        key: ValueKey('askodoxCustomerSuggestionSave-$phone'),
                        tooltip: askodoxWords(te, 'చేర్చు', 'Save'),
                        onPressed: () => _save(r),
                        icon: Icon(Icons.check_circle_rounded, color: AskodoxLook.adapt(const Color(0xFF29843E)))),
                    IconButton(
                        key: ValueKey('askodoxCustomerSuggestionSkip-$phone'),
                        tooltip: askodoxWords(te, 'వద్దు', 'No'),
                        onPressed: () => _skip(r),
                        icon: const Icon(Icons.close_rounded)),
                  ]),
                );
              },
            ),
          ),
        ]),
      ),
    );
  }
}
