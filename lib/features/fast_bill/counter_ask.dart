import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/theme/askodox_look.dart';
import '../pos/data/pos_repository.dart';
import '../pos/domain/pos_money.dart';
import '../../core/i18n/app_words.dart';
import '../../core/net/while_in_front.dart';
import '../../core/i18n/how_many.dart';

// COUNTER CAMERA, the owner's card (design counter-camera, binding 15-17): the camera phone saw goods put down on the
// bill counter; this card on the counter page asks "బిల్లు వేయనా?". The person says అవును / సరిచెయ్యి / కాదు (taps or
// the bottom bar; owner 2026-12-20: no ఆపు). అవును = the bill; సరిచెయ్యి = the counted lines go on the bill page to
// change ("ఒక టీ తీసేయి" by voice there, or the bill editor); కాదు = not billed (the owner's కాదు also rests the camera
// for today, what the old Stop (today) did). Text buttons only (no new icons: a Shorebird patch can't draw them).

/// What the bottom bar's words mean for the card: 'yes', 'edit', 'no', or null (not for the card).
String? askodoxCounterWord(String words) {
  final w = words.trim().toLowerCase().replaceAll(RegExp(r'[.!?,]'), '').trim();
  const yes = {'అవును', 'ఆ', 'సరే', 'ఓకే', 'వేయి', 'వెయ్యి', 'yes', 'ok', 'okay', 'haan', 'ha', 'avunu', 'sare'};
  const edit = {'సరిచెయ్యి', 'సరిచేయి', 'మార్చు', 'edit', 'change', 'बदलो', 'बदलें', 'saricheyyi', 'marchu'};
  const no = {'కాదు', 'వద్దు', 'no', 'kadu', 'vaddu', 'nahi', 'नहीं'};
  const stop = {'ఆపు', 'ఆపేయి', 'stop', 'aapu'}; // heard-word: people may still say it; it means కాదు
  if (yes.contains(w)) return 'yes';
  if (edit.contains(w)) return 'edit';
  if (no.contains(w) || stop.contains(w)) return 'no';
  return null;
}

/// The lines the person settled: what the camera was sure of, plus each question's answer ([picks]: question index ->
/// product id, [counts]: question index -> qty_milli). Null while a question is still open.
List<AskodoxJson>? askodoxCounterLines(AskodoxJson ask, Map<int, String> picks, Map<int, int> counts) {
  final out = <AskodoxJson>[
    for (final l in askodoxPosList(ask['lines'])) {'product_id': '${l['product_id']}', 'qty_milli': askodoxPosInt(l['qty_milli'])}
  ];
  final questions = askodoxPosList(ask['questions']);
  for (final (i, q) in questions.indexed) {
    if (q['kind'] == 'which') {
      final pick = picks[i];
      if (pick == null) return null;
      final count = askodoxPosInt(q['count']);
      final qty = counts[i] ?? (count > 0 ? count * 1000 : null);
      if (qty == null || qty <= 0) return null;
      out.add({'product_id': pick, 'qty_milli': qty});
    } else {
      final qty = counts[i];
      if (qty == null || qty <= 0) return null;
      out.add({'product_id': '${q['product_id']}', 'qty_milli': qty});
    }
  }
  return out;
}

/// Board 11: the pieces the card bills (lines and settled questions), or null when a weighed line makes pieces
/// meaningless. Compared gently with the moving count; never changes the bill.
int? askodoxCounterPieces(AskodoxJson ask, Map<int, String> picks, Map<int, int> counts) {
  var n = 0;
  bool pieces(String unit) => unit.isEmpty || unit == 'pcs' || unit == 'nos';
  for (final l in askodoxPosList(ask['lines'])) {
    if (!pieces('${l['unit'] ?? ''}')) return null;
    n += askodoxPosInt(l['qty_milli']) ~/ 1000;
  }
  for (final (i, q) in askodoxPosList(ask['questions']).indexed) {
    if (q['weigh'] == true) return null;
    final qty = counts[i] ?? (askodoxPosInt(q['count']) > 0 ? askodoxPosInt(q['count']) * 1000 : null);
    if (qty == null) return null;
    n += qty ~/ 1000;
  }
  return n;
}

/// Board 12: the words for a thing the shop never sold ("looks like onion, remember it at Rs 40 a kilo?").
String askodoxCounterNewText(AskodoxJson item, {required bool te}) {
  final name = '${item['name'] ?? ''}';
  final guess = item['guess_paise'] == null ? 0 : askodoxPosInt(item['guess_paise']);
  if (guess <= 0) return te ? 'కొత్త సరుకు: $name. ధర ఎంత?' : askodoxFill('New item: {0}. What is the price?', [name]);
  final unit = '${item['unit'] ?? ''}';
  final rs = guess % 100 == 0 ? '₹${guess ~/ 100}' : askodoxPaise(guess);
  final per = unit == 'kg'
      ? (askodoxWords(te, 'కిలో', 'a kilo'))
      : (unit == 'l' ? (askodoxWords(te, 'లీటరు', 'a litre')) : (te ? 'ఒక్కటి' : 'each'));
  return te
      ? 'ఇది $name లాగా ఉంది. $per $rs అని గుర్తుంచుకోనా?'
      : askodoxFill('This looks like {0}. Remember it at {1} {2}?', [name, rs, per]);
}

/// Quick amounts for a count question: pieces 1..5, weighed goods in kg.
List<int> askodoxCounterQuickQty(bool weigh) =>
    weigh ? const [250, 500, 1000, 1500, 2000] : const [1000, 2000, 3000, 4000, 5000];

class AskodoxCounterAsk extends ConsumerStatefulWidget {
  const AskodoxCounterAsk({super.key, required this.businessId, this.askId, required this.onOpenBill, this.onBilled});
  final String businessId;

  /// From the push: this ask first.
  final String? askId;

  /// సరిచెయ్యి / బాకీ / an item that needs the bill page: put these lines on the bill (product id, qty_milli).
  final void Function(List<AskodoxJson> lines) onOpenBill;
  final void Function(AskodoxJson invoice)? onBilled;

  @override
  ConsumerState<AskodoxCounterAsk> createState() => AskodoxCounterAskState();
}

class AskodoxCounterAskState extends ConsumerState<AskodoxCounterAsk> {
  late final _poll = AskodoxWhileInFront(const Duration(seconds: 5), _read, page: this);
  bool _on = false;
  List<AskodoxJson> _asks = const [];
  final Map<int, String> _picks = {};
  final Map<int, int> _counts = {};
  String _askId = '';
  int? _total;
  AskodoxJson? _upi;
  String _pay = 'cash';
  bool _sending = false;
  String _note = '';
  int _tries = 0;
  final Map<String, TextEditingController> _prices = {};

  AskodoxJson? get _ask => _asks.isEmpty ? null : _asks.first;

  @override
  void initState() {
    super.initState();
    unawaited(_read(first: true));
  }

  @override
  void dispose() {
    _poll.stop();
    for (final c in _prices.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _read({bool first = false}) async {
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).counterAsks(widget.businessId, ask: first ? widget.askId ?? '' : '');
      if (!mounted) return;
      final on = out['on'] == true && out['stopped_today'] != true;
      var asks = [
        for (final a in askodoxPosList(out['asks']))
          if ('${a['status']}' == 'pending' || '${a['status']}' == 'answering') a
      ];
      // the push's ask first
      final want = first ? widget.askId : _askId;
      if (want != null && want.isNotEmpty) {
        asks = [...asks.where((a) => a['id'] == want), ...asks.where((a) => a['id'] != want)];
      }
      setState(() {
        _on = on;
        _asks = asks;
        final top = _ask;
        if (top == null || top['id'] != _askId) _fresh(top);
      });
      _poll.every = const Duration(seconds: 5);
      on ? _poll.start() : _poll.stop();
    } catch (_) {
      // no net / older server: try again while the counter camera may be on
      if (mounted && (_on || first)) {
        _poll.every = const Duration(seconds: 15);
        _poll.start();
      }
    }
  }

  void _fresh(AskodoxJson? ask) {
    _askId = '${ask?['id'] ?? ''}';
    _picks.clear();
    _counts.clear();
    _total = ask == null || ask['total_paise'] == null ? null : askodoxPosInt(ask['total_paise']);
    _upi = ask == null ? null : (ask['upi'] is Map ? askodoxPosMap(ask['upi']) : null);
    _pay = _upi != null ? 'upi' : 'cash';
    _note = '';
    _tries = 0;
    if (_prices.isNotEmpty) {
      // the price boxes may still be on screen this frame: let them go after it
      final old = _prices.values.toList();
      _prices.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        for (final c in old) {
          c.dispose();
        }
      });
    }
  }

  bool get _questions => askodoxPosList(_ask?['questions']).isNotEmpty;

  /// The bottom bar's అవును / సరిచెయ్యి / కాదు answer the card first. True = the card took the words.
  bool hear(String words) {
    final ask = _ask;
    final said = askodoxCounterWord(words);
    if (ask == null || said == null || _sending) return false;
    unawaited(_answer(_said(said, ask)));
    return true;
  }

  /// The card's word -> what the server is told: సరిచెయ్యి = 'no' + the lines on the bill page (the old కాదు);
  /// కాదు = 'stop' (camera rests today) for the owner, else just 'no' for this one (nothing billed, nothing opened).
  static String _said(String word, AskodoxJson ask) => switch (word) {
        'yes' => 'yes',
        'edit' => 'no',
        _ => ask['can_stop'] == true ? 'stop' : 'skip',
      };

  Future<void> _priceNow() async {
    final ask = _ask;
    final lines = ask == null ? null : askodoxCounterLines(ask, _picks, _counts);
    if (ask == null || lines == null || lines.isEmpty) return;
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).counterPrice(widget.businessId, _askId, lines);
      if (!mounted || ask['id'] != _askId) return;
      setState(() {
        _total = askodoxPosInt(out['total_paise']);
        _upi = out['upi'] is Map ? askodoxPosMap(out['upi']) : null;
        _pay = _upi != null ? 'upi' : 'cash';
      });
    } on AskodoxPosException catch (e) {
      if (mounted) setState(() => _note = e.message(_te));
    }
  }

  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  Future<void> _answer(String said) async {
    final ask = _ask;
    if (ask == null || _sending) return;
    final repo = ref.read(askodoxPosRepositoryProvider);
    final te = _te;
    final lines = askodoxCounterLines(ask, _picks, _counts);
    if (said == 'yes' && (ask['open_bill'] == true || _pay == 'credit')) {
      said = 'no'; // the bill page decides (an item to look at, or a customer for బాకీ)
    }
    if (said == 'yes' && (lines == null || _total == null)) {
      setState(() => _note = askodoxWords(te, 'ముందు పై ప్రశ్నకు జవాబు చెప్పండి.', 'Answer the question above first.'));
      return;
    }
    setState(() {
      _sending = true;
      _note = '';
    });
    try {
      if (said == 'yes') {
        final out = await repo.counterAnswer(widget.businessId, _askId, {
          'said': 'yes',
          if (_questions) 'lines': lines,
          'total_paise': _total,
          'pay': _pay == 'upi' ? 'upi' : 'cash',
          if (_pay == 'upi' && _upi != null) 'upi_event_id': '${_upi!['event_id']}',
        });
        final invoice = askodoxPosMap(out['invoice']);
        widget.onBilled?.call(invoice);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(te
                  ? '✓ బిల్లు అయింది · ${askodoxPaise(askodoxPosInt(invoice['grand_total_paise']))}'
                  : askodoxFill('✓ Bill made · {0}', [askodoxPaise(askodoxPosInt(invoice['grand_total_paise']))]))));
        }
      } else {
        await repo.counterAnswer(widget.businessId, _askId, {'said': said == 'skip' ? 'no' : said});
        if (said == 'no') {
          final put = lines ??
              [
                for (final l in askodoxPosList(ask['lines']))
                  {'product_id': '${l['product_id']}', 'qty_milli': askodoxPosInt(l['qty_milli'])}
              ];
          if (put.isNotEmpty) widget.onOpenBill(put);
        }
      }
      if (!mounted) return;
      setState(() {
        _sending = false;
        _asks = _asks.where((a) => a['id'] != ask['id']).toList();
        _fresh(_ask);
        if (said == 'stop') _on = false;
      });
      if (said != 'stop') unawaited(_read());
    } on AskodoxPosException catch (e) {
      if (!mounted) return;
      if (e.retryable && said == 'yes' && _tries < 5) {
        // the SAME ask again (never the offline queue): one yes is one bill on the server
        _tries++;
        setState(() => _note = askodoxWords(te, 'ఇంటర్నెట్ లేదు, మళ్ళీ పంపుతున్నా...', 'No internet, sending again...'));
        await Future<void>.delayed(const Duration(seconds: 3));
        if (!mounted) return;
        setState(() => _sending = false);
        return _answer('yes');
      }
      setState(() {
        _sending = false;
        if (e.code == 'price_changed') {
          _total = askodoxPosInt(e.extra['total_paise']);
          _note = te
              ? 'మొత్తం మారింది: ${askodoxPaise(_total!)}. సరేనంటే మళ్ళీ అవును.'
              : askodoxFill('The total changed: {0}. Say yes again if it is right.', [askodoxPaise(_total!)]);
        } else if (e.code == 'already_answered') {
          _asks = _asks.where((a) => a['id'] != ask['id']).toList();
          _fresh(_ask);
          _note = askodoxWords(te, 'ఈ బిల్లుకు వేరే ఫోన్ నుంచి జవాబు వచ్చింది.', 'Another phone already answered this one.');
        } else {
          _note = e.message(te);
        }
      });
    }
  }

  /// Board 12: అవును = this thing joins the shop's list at the guessed (or typed) price; కాదు = never asked again.
  Future<void> _teach(AskodoxJson item, String said) async {
    final ask = _ask;
    if (ask == null || _sending) return;
    final te = _te;
    final name = '${item['name']}';
    int? price;
    if (said == 'yes') {
      final rupees = double.tryParse((_prices[name]?.text ?? '').trim());
      if (rupees == null || rupees <= 0) {
        setState(() => _note = askodoxWords(te, 'ముందు ధర చెప్పండి.', 'Say the price first.'));
        return;
      }
      price = (rupees * 100).round(); // the guess, or the price the owner typed over it
    }
    setState(() {
      _sending = true;
      _note = '';
    });
    try {
      await ref.read(askodoxPosRepositoryProvider).counterNewItem(widget.businessId, _askId, name, said, pricePaise: price);
      if (!mounted) return;
      setState(() {
        _sending = false;
        _total = null; // the card changed: price it again
      });
      await _read();
      if (mounted) unawaited(_priceNow());
    } on AskodoxPosException catch (e) {
      if (mounted) {
        setState(() {
          _sending = false;
          _note = e.message(te);
        });
      }
    }
  }

  static String _rupees(Object? paise) {
    final p = paise == null ? 0 : askodoxPosInt(paise);
    if (p <= 0) return '';
    return p % 100 == 0 ? '${p ~/ 100}' : (p / 100).toStringAsFixed(2);
  }

  String _name(AskodoxJson p) {
    final te = _te;
    final t = '${p['name_te'] ?? ''}';
    return te && t.isNotEmpty ? t : '${p['name'] ?? ''}';
  }

  String _lineText(AskodoxJson l) {
    final qty = askodoxPosInt(l['qty_milli']), unit = '${l['unit'] ?? ''}';
    final pieces = unit.isEmpty || unit == 'pcs' || unit == 'nos';
    final text = pieces ? '${askodoxQty(qty, '')} × ${_name(l)}' : '${askodoxQty(qty, unit)} ${_name(l)}';
    return l['by_code'] == true ? '$text  ✓ ${_te ? 'బార్‌కోడ్' : askodoxWordsFor('barcode')}' : text;
  }

  Widget _chip(String key, String label, bool on, VoidCallback tap) => ChoiceChip(
        key: Key(key),
        label: Text(label),
        selected: on,
        onSelected: _sending ? null : (_) => tap(),
      );

  @override
  Widget build(BuildContext context) {
    final ask = _ask;
    if (ask == null) return const SizedBox.shrink();
    final te = _te;
    final lines = askodoxPosList(ask['lines']);
    final questions = askodoxPosList(ask['questions']);
    final open = ask['open_bill'] == true;
    final ready = !open && askodoxCounterLines(ask, _picks, _counts) != null && _total != null;
    final more = _asks.length - 1;
    final news = askodoxPosList(ask['new_items']);
    final teach = ask['can_teach'] == true;
    bool guessed(AskodoxJson n) => askodoxPosInt(n['guess_paise'] ?? 0) > 0;
    final onlyNew = lines.isEmpty && questions.isEmpty && news.isNotEmpty;
    final moving = askodoxPosInt(ask['moving']);
    final pieces = moving > 0 ? askodoxCounterPieces(ask, _picks, _counts) : null;
    return Card(
      key: Key('askodoxCounterAsk-$_askId'),
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(
              onlyNew
                  ? (askodoxWords(te, 'కెమెరా: కొత్త సరుకు', 'Camera: a new item'))
                  : more > 0
                      ? (te ? 'కెమెరా: బిల్లు వేయనా? (ఇంకా $more)' : askodoxFill('Camera: shall I bill? ({0} more)', [more]))
                      : (askodoxWords(te, 'కెమెరా: బిల్లు వేయనా?', 'Camera: shall I bill?')),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
          if (moving > 0)
            Text(
                pieces != null && pieces > 0 && pieces != moving
                    ? (te
                        ? '${askodoxHowMany(moving, 'సరుకు గీత దాటింది', 'సరుకులు గీత దాటాయి')}, బిల్లులో $pieces. ఒకసారి చూడండి.'
                        : askodoxFill('{0} things crossed the line, the bill has {1}. Please look once.', [moving, pieces]))
                    : (te ? askodoxHowMany(moving, 'సరుకు గీత దాటింది', 'సరుకులు గీత దాటాయి') : askodoxFill('{0} things crossed the line', [moving])),
                key: const Key('askodoxCounterMoving'),
                style: TextStyle(
                    color: pieces != null && pieces > 0 && pieces != moving ? AskodoxLook.warnStrong : AskodoxLook.muted)),
          const SizedBox(height: 4),
          for (final l in lines)
            Text(_lineText(l),
                style: const TextStyle(fontSize: 16)),
          for (final (i, q) in questions.indexed) ...[
            const SizedBox(height: 6),
            if (q['kind'] == 'which') ...[
              Text(askodoxPosInt(q['count']) > 1
                  ? (te ? '${q['count']} ఏవి?' : askodoxFill('Which {0}?', [q['count']]))
                  : (askodoxWords(te, 'ఏది?', 'Which one?'))),
              Wrap(spacing: 6, children: [
                for (final o in askodoxPosList(q['options']))
                  _chip('askodoxCounterPick-$i-${o['product_id']}', _name(o), _picks[i] == '${o['product_id']}', () {
                    setState(() => _picks[i] = '${o['product_id']}');
                    unawaited(_priceNow());
                  }),
              ]),
              if (askodoxPosInt(q['count']) <= 0)
                Wrap(spacing: 6, children: [
                  for (final n in askodoxCounterQuickQty(false))
                    _chip('askodoxCounterWhichQty-$i-$n', askodoxQty(n, ''), _counts[i] == n, () {
                      setState(() => _counts[i] = n);
                      unawaited(_priceNow());
                    }),
                ]),
            ] else ...[
              Text(te ? '${_name(q)}: ఎంత?' : askodoxFill('{0}: how much?', [_name(q)])),
              Wrap(spacing: 6, children: [
                for (final n in askodoxCounterQuickQty(q['weigh'] == true))
                  _chip('askodoxCounterQty-$i-$n', askodoxQty(n, '${q['unit']}'), _counts[i] == n, () {
                    setState(() => _counts[i] = n);
                    unawaited(_priceNow());
                  }),
              ]),
            ],
          ],
          for (final (i, n) in news.indexed) ...[
            const SizedBox(height: 8),
            if (!teach)
              Text(te ? 'కొత్త సరుకు: ${n['name']}. యజమాని ధర చెప్పాలి.' : askodoxFill('New item: {0}. The owner sets its price.', [n['name']]),
                  key: Key('askodoxCounterNew-$i'), style: TextStyle(color: AskodoxLook.muted))
            else ...[
              Text(askodoxCounterNewText(n, te: te),
                  key: Key('askodoxCounterNew-$i'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              SizedBox(
                  width: 160,
                  child: TextField(
                    key: Key('askodoxCounterNewPrice-$i'),
                    controller: _prices.putIfAbsent('${n['name']}', () => TextEditingController(text: _rupees(n['guess_paise']))),
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                        prefixText: '₹ ', hintText: n['unit'] == 'kg' ? (askodoxWords(te, 'కిలో ధర', 'price a kilo')) : (te ? 'ధర' : 'price')),
                  ),
                ),
              if (n['from_buy'] == true && askodoxPosInt(n['guess_paise'] ?? 0) > 0)
                Text(askodoxWords(te, 'ధర మీ చివరి కొనుగోలు బిల్లు నుంచి అంచనా వేశా. తప్పయితే ధర మార్చండి.', 'I guessed the price from your last purchase bill. If it is wrong, change it.'),
                    style: TextStyle(color: AskodoxLook.muted, fontSize: 13)),
              Wrap(spacing: 8, children: [
                FilledButton.tonal(
                  key: Key('askodoxCounterNewYes-$i'),
                  onPressed: _sending ? null : () => unawaited(_teach(n, 'yes')),
                  // "Remember it at ₹40?" is approved; "what is the price?" has no yes.
                  child: Text(guessed(n) ? askodoxWords(te, 'అవును', 'Yes') : askodoxWords(te, 'ఈ ధర పెట్టు', 'Set this price')),
                ),
                OutlinedButton(
                  key: Key('askodoxCounterNewNo-$i'),
                  onPressed: _sending ? null : () => unawaited(_teach(n, 'no')),
                  child: Text(guessed(n) ? askodoxWords(te, 'కాదు', 'No') : askodoxWords(te, 'ఇప్పుడు వద్దు', 'Not now')),
                ),
              ]),
            ],
          ],
          if (open)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(askodoxWords(te, 'ఈ సరుకు బిల్లులో చూడండి.', 'Look at this item on the bill.'),
                  style: TextStyle(color: AskodoxLook.warnStrong)),
            ),
          if (_total != null && !open) ...[
            const SizedBox(height: 6),
            Text('${askodoxWords(te, 'మొత్తం', 'Total')} ${askodoxPaise(_total!)}',
                key: const Key('askodoxCounterTotal'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
            if (_upi != null && _pay == 'upi')
              Text(
                  te
                      ? 'నోటిఫికేషన్‌లో ${askodoxPaise(askodoxPosInt(_upi!['amount_paise']))} వచ్చింది${'${_upi!['app'] ?? ''}'.isEmpty ? '' : ' (${_upi!['app']})'}.'
                      : askodoxFill('A notification says {0} came in{1}.', [askodoxPaise(askodoxPosInt(_upi!['amount_paise'])), '${_upi!['app'] ?? ''}'.isEmpty ? '' : ' (${_upi!['app']})']),
                  key: const Key('askodoxCounterUpi'),
                  style: TextStyle(color: AskodoxLook.muted)),
            Wrap(spacing: 6, children: [
              _chip('askodoxCounterPayCash', askodoxWords(te, 'క్యాష్', 'Cash'), _pay == 'cash', () => setState(() => _pay = 'cash')),
              _chip('askodoxCounterPayUpi', 'UPI', _pay == 'upi', () => setState(() => _pay = 'upi')),
              _chip('askodoxCounterPayCredit', askodoxWords(te, 'బాకీ?', 'Credit?'), _pay == 'credit',
                  () => setState(() => _pay = 'credit')),
            ]),
          ],
          if (_note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(_note, key: const Key('askodoxCounterNote'), style: TextStyle(color: AskodoxLook.warnStrong)),
            ),
          if (!onlyNew) const SizedBox(height: 8),
          // అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు)
          if (!onlyNew) Wrap(spacing: 8, runSpacing: 6, children: [
            if (!open)
              FilledButton(
                key: const Key('askodoxCounterYes'),
                onPressed: _sending || !ready ? null : () => unawaited(_answer('yes')),
                child: Text(_pay == 'credit'
                    ? (askodoxWords(te, 'అవును, బిల్లులో బాకీ', 'Yes, credit on the bill'))
                    : (askodoxWords(te, 'అవును', 'Yes'))),
              ),
            OutlinedButton(
              key: const Key('askodoxCounterEdit'),
              onPressed: _sending ? null : () => unawaited(_answer(_said('edit', ask))),
              child: Text(open ? (askodoxWords(te, 'బిల్లులో చూడు', 'Open the bill')) : (askodoxWords(te, 'సరిచెయ్యి', 'Change'))),
            ),
            TextButton(
              key: const Key('askodoxCounterNo'),
              onPressed: _sending ? null : () => unawaited(_answer(_said('no', ask))),
              child: Text(ask['can_stop'] == true ? (askodoxWords(te, 'కాదు (ఈ రోజు)', 'No (today)')) : (askodoxWords(te, 'కాదు', 'No'))),
            ),
          ]),
        ]),
      ),
    );
  }
}
