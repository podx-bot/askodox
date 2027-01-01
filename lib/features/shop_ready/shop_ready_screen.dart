import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../business/presentation/biz_menu.dart' show askodoxBizMenuProvider;
import '../pos/data/pos_repository.dart';
import '../pos/domain/pos_money.dart';
import '../pos/domain/shop_forms.dart';
import '../pos/presentation/pos_common.dart';
import '../steps/presentation/step_kit.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// `/pos/:id/ready` (owner 2027-01-01: "nobody will upload each product and fill all this; we fill it, they change a rate").
/// The shop-ready agent's list for this kind of shop: every item with a rate estimate and its details. ONE yes puts all of it
/// into the shop; a tap on an item changes its rate or leaves it out. Nothing is in the shop before the yes.
class AskodoxShopReadyScreen extends ConsumerStatefulWidget {
  const AskodoxShopReadyScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxShopReadyScreen> createState() => _ShopReadyState();
}

const _gst = [0, 500, 1800];

class _ShopReadyState extends ConsumerState<AskodoxShopReadyScreen> {
  AskodoxJson? _data;
  Object? _error;
  Timer? _again;
  int _asked = 0;
  bool _busy = false;
  int? _rate;
  AskodoxJson? _done;

  /// What the person changed: the rate of an item, and the ones left out.
  final _prices = <String, int>{};
  final _out = <String>{};
  final _abouts = <String, String>{};

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);
  List<AskodoxJson> get _items => askodoxPosList(_data?['items']);
  bool get _making => '${_data?['state']}' == 'making' && _asked < 40;
  List<AskodoxJson> get _chosen => [for (final i in _items) if (!_out.contains('${i['key']}')) i];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _again?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await _repo.shopReady(widget.businessId);
      if (!mounted) return;
      setState(() {
        _data = d;
        _error = null;
      });
    } catch (e) {
      if (mounted && _data == null) setState(() => _error = e);
    }
    _again?.cancel();
    // Rates of a kind of shop nobody had before take a little: looked at again until they are here (2 minutes at most).
    if (mounted && _making && ++_asked < 40) _again = Timer(const Duration(seconds: 3), () => unawaited(_load()));
  }

  int _price(AskodoxJson i) => _prices['${i['key']}'] ?? askodoxPosInt(i['price_paise']);
  bool _mine(AskodoxJson i) => '${i['product_id'] ?? ''}'.isNotEmpty;
  String _name(AskodoxJson i) => _te && '${i['name_te'] ?? ''}'.isNotEmpty ? '${i['name_te']}' : '${i['name']}';

  String _amount(AskodoxJson i) {
    if (_out.contains('${i['key']}')) return askodoxWords(_te, 'వద్దు', 'No');
    final price = _price(i);
    if (price > 0) return askodoxPaise(price);
    if (_mine(i) && askodoxPosInt(i['price_now']) > 0) return askodoxPaise(askodoxPosInt(i['price_now']));
    return _making && i['ask_price'] != true ? '…' : askodoxWords(_te, 'ధర అడగండి', 'Ask the price');
  }

  List<String> _facts(AskodoxJson i) => [
        for (final f in askodoxPosList(i['facts'])) '${(f['value'] as Map?)?[_te ? 'te' : 'en'] ?? ''}',
      ].where((s) => s.isNotEmpty).toList();

  /// "1 kg": how much of it the rate is for.
  String _unit(AskodoxJson i) => '${const {'kg', 'l', 'm', 'dozen'}.contains(i['unit']) ? '1 ' : ''}${askodoxUnitWord('${i['unit']}', _te)}';

  String _about(AskodoxJson i) => _abouts['${i['key']}'] ?? '${i['about'] ?? ''}';

  /// The two lines a buyer will read; an item without them shows its facts.
  String _sub(AskodoxJson i) => [_unit(i), if (_about(i).isNotEmpty) _about(i) else ..._facts(i)].join(' · ');

  Future<void> _edit(AskodoxJson i) async {
    final te = _te;
    final key = '${i['key']}';
    final own = _mine(i) && askodoxPosInt(i['price_now']) > 0;
    final box = TextEditingController(text: _price(i) > 0 ? askodoxPaise(_price(i), symbol: false).replaceAll(',', '') : '');
    final lines = TextEditingController(text: _about(i));
    final said = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(ctx).bottom),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Text(_name(i), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            for (final f in askodoxPosList(i['facts']))
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('${(f['label'] as Map?)?[te ? 'te' : 'en'] ?? ''}: ${(f['value'] as Map?)?[te ? 'te' : 'en'] ?? ''}',
                    style: TextStyle(fontSize: 16, color: AskodoxLook.muted)),
              ),
            for (final q in askodoxPosList(i['questions']))
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                    te
                        ? 'కొనేవాళ్ళని అడుగుతుంది: ${'${q['name_te'] ?? ''}'.isEmpty ? q['name'] : q['name_te']}'
                        : askodoxFill('Buyers are asked: {0}', ['${q['name']}']),
                    style: TextStyle(fontSize: 16, color: AskodoxLook.muted)),
              ),
            const SizedBox(height: 14),
            if (!own)
              TextField(
                key: const Key('askodoxShopReadyPrice'),
                controller: box,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
                decoration: InputDecoration(
                    prefixText: '₹ ', labelText: te ? 'రేటు (${askodoxUnitWord('${i['unit']}', true)})' : askodoxFill('Rate ({0})', [askodoxUnitWord('${i['unit']}', false)])),
              ),
            if ('${i['about'] ?? ''}'.isNotEmpty) ...[
              const SizedBox(height: 14),
              TextField(
                key: const Key('askodoxShopReadyAbout'),
                controller: lines,
                minLines: 2,
                maxLines: 4,
                maxLength: 200,
                decoration: InputDecoration(labelText: askodoxWords(te, 'కొనేవాళ్ళకి కనిపించే వివరణ', 'What buyers read about it')),
              ),
            ],
            const SizedBox(height: 14),
            FilledButton(
                key: const Key('askodoxShopReadyKeep'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56), backgroundColor: AskodoxLook.accent, foregroundColor: AskodoxLook.onAccent),
                onPressed: () => Navigator.pop(ctx, 'keep'),
                child: Text(askodoxWords(te, 'సరే', 'OK'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
            TextButton(
                key: const Key('askodoxShopReadyLeave'),
                style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                onPressed: () => Navigator.pop(ctx, 'leave'),
                child: Text(askodoxWords(te, 'నేను ఇది అమ్మను', 'I do not sell this'))),
          ]),
        ),
      ),
    );
    final typed = askodoxParsePaise(box.text.trim());
    // The sheet is still sliding away with the box in it.
    final wrote = lines.text.trim();
    Future<void>.delayed(const Duration(seconds: 1), () {
      box.dispose();
      lines.dispose();
    });
    if (!mounted || said == null) return;
    setState(() {
      if (said == 'leave') {
        _out.add(key);
      } else {
        _out.remove(key);
        if (wrote != _about(i)) _abouts[key] = wrote;
        if (!own && typed != null && typed >= 0) _prices[key] = typed;
        if (!own && box.text.trim().isEmpty) _prices[key] = 0;
      }
    });
  }

  Future<void> _yes() async {
    if (_busy || _making) return;
    if (_data?['registered'] == true && _rate == null && _chosen.any((i) => !_mine(i))) {
      askodoxPosSnack(context, askodoxWords(_te, 'పైన మీ GST % నొక్కండి.', 'Tap your GST % at the top.'));
      return;
    }
    setState(() => _busy = true);
    try {
      final out = await _repo.shopReadyYes(widget.businessId, [
        for (final i in _chosen) {'key': i['key'], 'price_paise': _price(i), if (_about(i).isNotEmpty) 'about': _about(i)},
      ], rateBp: _rate);
      if (!mounted) return;
      ref.invalidate(askodoxBizMenuProvider(widget.businessId));
      setState(() => _done = out);
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final title = askodoxWords(te, 'షాప్ అంతా నింపు', 'Fill my shop');
    final id = widget.businessId;
    if (_done != null) {
      final n = askodoxPosList(_done!['added']).length, filled = askodoxPosList(_done!['filled']).length, left = askodoxPosList(_done!['left']).length;
      return AskodoxStepScaffold(
        title: title,
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(children: [
              const AskodoxStepDoneMark(),
              const SizedBox(height: 16),
              Text(te ? '$n కొత్త ఐటమ్స్ షాపులో పెట్టాను.' : askodoxFill('{0} new items are in your shop.', [n]),
                  key: const Key('askodoxShopReadyDone'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
              if (filled > 0)
                Text(te ? '$filled పాత ఐటమ్స్‌లో ఖాళీగా ఉన్నవి నింపాను.' : askodoxFill('Filled what was empty in {0} older items.', [filled]),
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 17, color: AskodoxLook.muted)),
              if (left > 0)
                Text(te ? '$left పెట్టలేకపోయాను. మళ్ళీ ప్రయత్నించండి.' : askodoxFill('{0} could not be added. Try again.', [left]),
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 17, color: askodoxStepWarn)),
            ]),
          ),
        ),
        bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxShopReadyList'), label: askodoxWords(te, 'ఐటమ్స్ చూడు', 'See the items'), onPressed: () => context.pushReplacement('/biz/$id/menu')),
      );
    }
    if (_error != null && _data == null) {
      return AskodoxStepScaffold(
          title: title,
          body: AskodoxPosError(
              error: _error!,
              onRetry: () {
                setState(() => _error = null);
                unawaited(_load());
              }));
    }
    if (_data == null) return AskodoxStepScaffold(title: title, body: const AskodoxPageLoading());
    final items = _items;
    if (items.isEmpty) {
      return AskodoxStepScaffold(
        title: title,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(askodoxWords(te, 'అన్నీ నిండే ఉన్నాయి. ఖాళీగా ఏమీ లేదు.', 'Everything is filled. Nothing is empty.'),
                key: const Key('askodoxShopReadyNothing'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          ),
        ),
        bottom: AskodoxStepBottom(label: askodoxWords(te, 'ఐటమ్స్ చూడు', 'See the items'), onPressed: () => context.pushReplacement('/biz/$id/menu')),
      );
    }
    final chosen = _chosen.length;
    return AskodoxStepScaffold(
      key: const Key('askodoxShopReady'),
      title: title,
      question: askodoxWords(te, 'ఇవన్నీ మీ షాపులో పెట్టనా?', 'Shall I put all these in your shop?'),
      hint: _making
          ? askodoxWords(te, 'మీ వైపు రేట్లు చూస్తున్నాను. అర నిమిషం ఆగండి.', 'Looking up rates in your area. Half a minute.')
          : askodoxWords(te, 'రేట్లు అంచనా మాత్రమే. మార్చాలంటే ఐటమ్ నొక్కండి.', 'The rates are only an estimate. Tap an item to change it.'),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
        if (_data?['registered'] == true && items.any((i) => !_mine(i)))
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text(askodoxWords(te, 'ఎక్కువ ఐటమ్స్‌కి GST:', 'GST of most items:'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              for (final r in _gst)
                ChoiceChip(
                    key: Key('askodoxShopReadyGst-$r'),
                    showCheckmark: false,
                    label: Text('${r ~/ 100}%'),
                    selected: _rate == r,
                    onSelected: (_) => setState(() => _rate = r)),
            ]),
          ),
        for (final i in items)
          Opacity(
            opacity: _out.contains('${i['key']}') ? 0.45 : 1,
            child: AskodoxStepPersonRow(
              key: Key('askodoxShopReadyItem-${i['key']}'),
              name: _name(i),
              sub: _sub(i),
              amount: _amount(i),
              onTap: () => unawaited(_edit(i)),
            ),
          ),
      ]),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxShopReadyYes'),
        label: te ? 'అవును, $chosen పెట్టు' : askodoxFill('Yes, add {0}', [chosen]),
        busy: _busy,
        onPressed: _making || _busy || chosen == 0 ? null : () => unawaited(_yes()),
      ),
    );
  }
}
