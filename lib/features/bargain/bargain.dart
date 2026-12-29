import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/theme/askodox_look.dart';
import '../../shared/widgets/icon_tips.dart';
import '../pos/data/pos_repository.dart';
import '../pos/domain/pos_money.dart';
import '../pos/presentation/pos_common.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../shared/widgets/guess_chips.dart';

/// Price talk with the shop (owner 2026-12-05, problem 10 of the e-commerce list). The buyer offers a price; the
/// owner's own rule (said once in words) answers by itself -- accept, or the best price it allows -- otherwise the
/// owner says yes / no / his price. An agreed price is used once on the buyer's next order (24 h).

/// Status in a few words, both sides.
String askodoxBargainWord(String status, bool te) => switch (status) {
      'asked' => askodoxWords(te, 'షాపు యజమాని చెబుతారు', 'The shop owner will answer'),
      'countered' => askodoxWords(te, 'షాపు తన ధర చెప్పింది', 'The shop gave its price'),
      'accepted' => askodoxWords(te, 'ఒప్పుకున్నారు ✓', 'Agreed ✓'),
      'declined' => askodoxWords(te, 'ఈ ధరకు ఇవ్వలేరు', 'Not at this price'),
      'used' => askodoxWords(te, 'ఆర్డర్‌లో వాడారు', 'Used in an order'),
      'expired' => askodoxWords(te, 'సమయం అయిపోయింది', 'Ended'),
      'cancelled' => askodoxWords(te, 'వద్దన్నారు', 'Cancelled'),
      _ => status,
    };

/// The price an agreed deal gives for [qty] of the item (null = the deal does not cover it).
int? askodoxDealPrice(AskodoxJson? deal, double qty) {
  if (deal == null || '${deal['status']}' != 'accepted') return null;
  final upTo = (deal['qty'] as num?)?.toDouble() ?? 0;
  if (qty <= 0 || qty > upTo) return null;
  return askodoxPosInt(deal['deal_paise']);
}

/// Buyer: ask the shop for a price on one item. Returns the AGREED deal (to use in the cart), or null.
Future<AskodoxJson?> askodoxAskPrice(BuildContext context, WidgetRef ref,
    {required String businessId, required AskodoxJson item, required double qty, required bool te}) {
  return showModalBottomSheet<AskodoxJson?>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _AskPriceSheet(businessId: businessId, item: item, qty: qty, te: te),
  );
}

class _AskPriceSheet extends ConsumerStatefulWidget {
  const _AskPriceSheet({required this.businessId, required this.item, required this.qty, required this.te});
  final String businessId;
  final AskodoxJson item;
  final double qty;
  final bool te;

  @override
  ConsumerState<_AskPriceSheet> createState() => _AskPriceSheetState();
}

class _AskPriceSheetState extends ConsumerState<_AskPriceSheet> {
  final _price = TextEditingController();
  AskodoxJson? _ask;
  bool _busy = false;
  String _note = '';

  @override
  void dispose() {
    _price.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final rupees = double.tryParse(_price.text.trim());
    if (rupees == null || rupees <= 0) {
      setState(() => _note = widget.te ? 'మీరు ఇవ్వాలనుకునే ధర రాయండి.' : 'Type the price you want to pay.');
      return;
    }
    setState(() => _busy = true);
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).bargainOffer(
          widget.businessId, '${widget.item['id']}', widget.qty, (rupees * 100).round());
      if (!mounted) return;
      setState(() => _ask = out);
      if ('${out['status']}' == 'accepted') Navigator.of(context).pop(out);
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _note = e.message(widget.te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _answer(bool yes) async {
    setState(() => _busy = true);
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).bargainAnswer('${_ask!['id']}', yes);
      if (mounted) Navigator.of(context).pop('${out['status']}' == 'accepted' ? out : null);
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _note = e.message(widget.te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    final ask = _ask;
    final status = '${ask?['status'] ?? ''}';
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('🤝 ${widget.item['name'] ?? ''}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
          Text('${askodoxWords(te, 'షాపు ధర', 'Shop price')} ${askodoxPaise(askodoxPosInt(widget.item['price_paise']))} · ×${widget.qty.round()}',
              style: TextStyle(color: AskodoxLook.muted)),
          const SizedBox(height: 12),
          if (ask == null) ...[
            TextField(
              key: const Key('askodoxBargainPrice'),
              controller: _price,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
              decoration: InputDecoration(
                  border: const OutlineInputBorder(),
                  prefixText: '₹ ',
                  labelText: askodoxWords(te, 'ఒక్కోదానికి మీ ధర', 'Your price for one')),
            ),
            const SizedBox(height: 10),
            FilledButton(
              key: const Key('askodoxBargainSend'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: _busy ? null : _send,
              child: Text(askodoxWords(te, 'షాపుని అడుగు', 'Ask the shop')),
            ),
          ] else ...[
            Text(askodoxBargainWord(status, te),
                key: const Key('askodoxBargainStatus'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            if (status == 'countered') ...[
              const SizedBox(height: 6),
              Text('${askodoxWords(te, 'షాపు ధర', 'Shop\'s price')}: ${askodoxPaise(askodoxPosInt(ask['deal_paise']))}',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: AskodoxLook.accentText)),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(
                    child: FilledButton(
                        key: const Key('askodoxBargainYes'),
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                        onPressed: _busy ? null : () => _answer(true),
                        child: Text(askodoxWords(te, 'అవును', 'Yes')))),
                const SizedBox(width: 10),
                Expanded(
                    child: OutlinedButton(
                        key: const Key('askodoxBargainNo'),
                        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                        onPressed: _busy ? null : () => _answer(false),
                        child: Text(askodoxWords(te, 'కాదు', 'No')))),
              ]),
            ] else if (status == 'asked')
              Text(askodoxWords(te, 'జవాబు రాగానే నోటిఫికేషన్ వస్తుంది. ఒప్పుకుంటే ఆ ధర ఈ షాపు ఆర్డర్‌లో వస్తుంది.', 'You get a notification. If they agree, that price comes in your order here.'),
                  style: TextStyle(color: AskodoxLook.muted)),
          ],
          if (_note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_note, style: TextStyle(color: AskodoxLook.warnText))),
        ]),
      ),
    );
  }
}

/// Shop: price asks from buyers + the owner's rule said in words.
class AskodoxShopBargainsScreen extends ConsumerStatefulWidget {
  const AskodoxShopBargainsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxShopBargainsScreen> createState() => _ShopBargainsState();
}

class _ShopBargainsState extends ConsumerState<AskodoxShopBargainsScreen> {
  List<AskodoxJson> _rows = const [];
  AskodoxJson? _rules;
  bool _loading = true;
  String _note = '';
  final _say = TextEditingController();

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _say.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final out = await _repo.shopBargains(widget.businessId);
      if (!mounted) return;
      setState(() {
        _rows = askodoxPosList(out['bargains']);
        _rules = out['rules'] is Map ? Map<String, dynamic>.from(out['rules'] as Map) : null;
        _loading = false;
      });
    } on AskodoxPosException catch (e) {
      if (!mounted) return;
      final te = askodoxPosTe(context);
      setState(() {
        _note = e.message(te);
        _loading = false;
      });
    }
  }

  Future<void> _act(Future<Object?> Function() action) async {
    try {
      await action();
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _note = e.message(askodoxPosTe(context)));
    }
    await _load();
  }

  Future<void> _counter(AskodoxJson r) async {
    final te = askodoxPosTe(context);
    final box = TextEditingController();
    final price = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(askodoxWords(te, 'మీ ధర (ఒక్కోదానికి)', 'Your price (for one)')),
        content: TextField(
          key: const Key('askodoxShopBargainCounterBox'),
          controller: box,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(prefixText: '₹ '),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
          FilledButton(
              key: const Key('askodoxShopBargainCounterSend'),
              onPressed: () => Navigator.pop(ctx, ((double.tryParse(box.text.trim()) ?? 0) * 100).round()),
              child: Text(askodoxWords(te, 'పంపు', 'Send'))),
        ],
      ),
    );
    box.dispose();
    if (price != null && price > 0) await _act(() => _repo.shopBargainDecide(widget.businessId, '${r['id']}', 'counter', price));
  }

  String _rulesLine(bool te) {
    final r = _rules;
    if (r == null) return askodoxWords(te, 'నియమం లేదు: ప్రతి బేరానికి మీరే అవును / కాదు చెబుతారు.', 'No rule: you answer each price request.');
    if (r['enabled'] == false) return askodoxWords(te, 'బేరం లేదు.', 'No bargaining.');
    final parts = <String>[
      if (askodoxPosInt(r['max_off_bp']) > 0) te ? '${askodoxPosInt(r['max_off_bp']) / 100}% వరకు' : askodoxFill('Up to {0}%', [askodoxPosInt(r['max_off_bp']) / 100]),
      if (askodoxPosInt(r['bulk_qty_milli']) > 0)
        te
            ? '${askodoxPosInt(r['bulk_qty_milli']) ~/ 1000} పైన ${askodoxPosInt(r['bulk_off_bp']) / 100}%'
            : askodoxFill('{0}% from {1}', [askodoxPosInt(r['bulk_off_bp']) / 100, askodoxPosInt(r['bulk_qty_milli']) ~/ 1000]),
    ];
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    return Scaffold(
      key: const Key('askodoxShopBargains'),
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'బేరాలు', 'Price requests'))),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(askodoxWords(te, 'మీ బేరం నియమం', 'Your price rule'), style: const TextStyle(fontWeight: FontWeight.w800)),
                Text(_rulesLine(te), key: const Key('askodoxShopBargainRules'), style: TextStyle(color: AskodoxLook.muted)),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('askodoxShopBargainSay'),
                  controller: _say,
                  decoration: InputDecoration(
                    hintText: askodoxWords(te, 'ఉదా: 5% వరకు తగ్గించు / 10 kg పైన 8% / బేరం లేదు', 'e.g. up to 5% off / 8% above 10 kg / no bargaining'),
                    suffixIcon: IconButton(
                      key: const Key('askodoxShopBargainSaySend'),
                      tooltip: askodoxIconTip(Icons.send_rounded),
                      icon: const Icon(Icons.send_rounded),
                      onPressed: () {
                        final text = _say.text.trim();
                        if (text.isEmpty) return;
                        _say.clear();
                        _act(() => _repo.shopBargainRulesSay(widget.businessId, text));
                      },
                    ),
                  ),
                ),
                AskodoxGuessChips(box: _say, te: te, guesses: const [
                  ('5% వరకు తగ్గించు', 'up to 5% off'),
                  ('10 kg పైన 8%', '8% above 10 kg'),
                  ('బేరం లేదు', 'no bargaining'),
                ]),
              ]),
            ),
          ),
          const SizedBox(height: 12),
          if (_note.isNotEmpty) Text(_note, style: TextStyle(color: AskodoxLook.warnText)),
          if (_loading) const AskodoxPageLoading(),
          if (!_loading && _rows.isEmpty) Text(askodoxWords(te, 'బేరాలు ఏవీ లేవు.', 'No price requests.'), style: TextStyle(color: AskodoxLook.muted)),
          for (final r in _rows)
            Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Text('${r['name']} × ${(r['qty'] as num? ?? 0).toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.w800))),
                    Text(askodoxBargainWord('${r['status']}', te), style: TextStyle(color: AskodoxLook.accentText, fontWeight: FontWeight.w700)),
                  ]),
                  Text('${askodoxWords(te, 'మెనూ', 'Menu')} ${askodoxPaise(askodoxPosInt(r['list_paise']))} · ${askodoxWords(te, 'అడిగింది', 'Asked')} ${askodoxPaise(askodoxPosInt(r['offer_paise']))}'
                      '${askodoxPosInt(r['deal_paise']) > 0 ? ' · ${askodoxWords(te, 'ఒప్పందం', 'Deal')} ${askodoxPaise(askodoxPosInt(r['deal_paise']))}' : ''}'),
                  if ('${r['decided_by']}' == 'rules') Text(askodoxWords(te, 'మీ నియమం ప్రకారం ASKODOX జవాబు ఇచ్చింది', 'Answered by your rule'), style: TextStyle(color: AskodoxLook.muted)),
                  if ('${r['status']}' == 'asked') ...[
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      FilledButton(
                          key: Key('askodoxShopBargainYes-${r['id']}'),
                          onPressed: () => _act(() => _repo.shopBargainDecide(widget.businessId, '${r['id']}', 'yes')),
                          child: Text(askodoxWords(te, 'అవును', 'Yes'))),
                      OutlinedButton(
                          key: Key('askodoxShopBargainNo-${r['id']}'),
                          onPressed: () => _act(() => _repo.shopBargainDecide(widget.businessId, '${r['id']}', 'no')),
                          child: Text(askodoxWords(te, 'కాదు', 'No'))),
                      OutlinedButton(
                          key: Key('askodoxShopBargainCounter-${r['id']}'),
                          onPressed: () => _counter(r),
                          child: Text(askodoxWords(te, 'నా ధర', 'My price'))),
                    ]),
                  ],
                ]),
              ),
            ),
        ]),
      ),
    );
  }
}
