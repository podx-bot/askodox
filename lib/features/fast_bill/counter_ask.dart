import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/theme/askodox_look.dart';
import '../pos/data/pos_repository.dart';
import '../pos/domain/pos_money.dart';

// COUNTER CAMERA, the owner's card (design counter-camera, binding 15-17): the camera phone saw goods put down on the
// bill counter; this card on the counter page asks "బిల్లు వేయనా?". The person says అవును / కాదు / ఆపు (taps or the
// bottom bar). Text buttons only (no new icons: a Shorebird patch can't draw them).

/// What the bottom bar's words mean for the card: 'yes', 'no', 'stop', or null (not for the card).
String? askodoxCounterWord(String words) {
  final w = words.trim().toLowerCase().replaceAll(RegExp(r'[.!?,]'), '').trim();
  const yes = {'అవును', 'ఆ', 'సరే', 'ఓకే', 'వేయి', 'వెయ్యి', 'yes', 'ok', 'okay', 'haan', 'ha', 'avunu', 'sare'};
  const no = {'కాదు', 'వద్దు', 'no', 'kadu', 'vaddu', 'nahi'};
  const stop = {'ఆపు', 'ఆపేయి', 'stop', 'aapu'};
  if (yes.contains(w)) return 'yes';
  if (no.contains(w)) return 'no';
  if (stop.contains(w)) return 'stop';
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

/// Quick amounts for a count question: pieces 1..5, weighed goods in kg.
List<int> askodoxCounterQuickQty(bool weigh) =>
    weigh ? const [250, 500, 1000, 1500, 2000] : const [1000, 2000, 3000, 4000, 5000];

class AskodoxCounterAsk extends ConsumerStatefulWidget {
  const AskodoxCounterAsk({super.key, required this.businessId, this.askId, required this.onOpenBill, this.onBilled});
  final String businessId;

  /// From the push: this ask first.
  final String? askId;

  /// కాదు / బాకీ / an item that needs the bill page: put these lines on the bill (product id, qty_milli).
  final void Function(List<AskodoxJson> lines) onOpenBill;
  final void Function(AskodoxJson invoice)? onBilled;

  @override
  ConsumerState<AskodoxCounterAsk> createState() => AskodoxCounterAskState();
}

class AskodoxCounterAskState extends ConsumerState<AskodoxCounterAsk> {
  Timer? _poll;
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

  AskodoxJson? get _ask => _asks.isEmpty ? null : _asks.first;

  @override
  void initState() {
    super.initState();
    unawaited(_read(first: true));
  }

  @override
  void dispose() {
    _poll?.cancel();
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
      _poll?.cancel();
      if (on) _poll = Timer(const Duration(seconds: 5), _read);
    } catch (_) {
      // no net / older server: try again while the counter camera may be on
      if (mounted && (_on || first)) {
        _poll?.cancel();
        _poll = Timer(const Duration(seconds: 15), _read);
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
  }

  bool get _questions => askodoxPosList(_ask?['questions']).isNotEmpty;

  /// The bottom bar's అవును / కాదు / ఆపు answer the card first. True = the card took the words.
  bool hear(String words) {
    final ask = _ask;
    final said = askodoxCounterWord(words);
    if (ask == null || said == null || _sending) return false;
    if (said == 'stop' && ask['can_stop'] != true) return false;
    unawaited(_answer(said));
    return true;
  }

  Future<void> _priceNow() async {
    final ask = _ask;
    final lines = ask == null ? null : askodoxCounterLines(ask, _picks, _counts);
    if (ask == null || lines == null) return;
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
      setState(() => _note = te ? 'ముందు పై ప్రశ్నకు జవాబు చెప్పండి.' : 'Answer the question above first.');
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
                  : '✓ Bill made · ${askodoxPaise(askodoxPosInt(invoice['grand_total_paise']))}')));
        }
      } else {
        await repo.counterAnswer(widget.businessId, _askId, {'said': said});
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
        setState(() => _note = te ? 'ఇంటర్నెట్ లేదు, మళ్ళీ పంపుతున్నా...' : 'No internet, sending again...');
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
              : 'The total changed: ${askodoxPaise(_total!)}. Say yes again if it is right.';
        } else if (e.code == 'already_answered') {
          _asks = _asks.where((a) => a['id'] != ask['id']).toList();
          _fresh(_ask);
          _note = te ? 'ఈ బిల్లుకు వేరే ఫోన్ నుంచి జవాబు వచ్చింది.' : 'Another phone already answered this one.';
        } else {
          _note = e.message(te);
        }
      });
    }
  }

  String _name(AskodoxJson p) {
    final te = _te;
    final t = '${p['name_te'] ?? ''}';
    return te && t.isNotEmpty ? t : '${p['name'] ?? ''}';
  }

  String _lineText(AskodoxJson l) {
    final qty = askodoxPosInt(l['qty_milli']), unit = '${l['unit'] ?? ''}';
    final pieces = unit.isEmpty || unit == 'pcs' || unit == 'nos';
    return pieces ? '${askodoxQty(qty, '')} × ${_name(l)}' : '${askodoxQty(qty, unit)} ${_name(l)}';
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
    return Card(
      key: Key('askodoxCounterAsk-$_askId'),
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(
              more > 0
                  ? (te ? 'కెమెరా: బిల్లు వేయనా? (ఇంకా $more)' : 'Camera: shall I bill? ($more more)')
                  : (te ? 'కెమెరా: బిల్లు వేయనా?' : 'Camera: shall I bill?'),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
          const SizedBox(height: 4),
          for (final l in lines)
            Text(_lineText(l),
                style: const TextStyle(fontSize: 16)),
          for (final (i, q) in questions.indexed) ...[
            const SizedBox(height: 6),
            if (q['kind'] == 'which') ...[
              Text(askodoxPosInt(q['count']) > 1
                  ? (te ? '${q['count']} ఏవి?' : 'Which ${q['count']}?')
                  : (te ? 'ఏది?' : 'Which one?')),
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
              Text(te ? '${_name(q)}: ఎంత?' : '${_name(q)}: how much?'),
              Wrap(spacing: 6, children: [
                for (final n in askodoxCounterQuickQty(q['weigh'] == true))
                  _chip('askodoxCounterQty-$i-$n', askodoxQty(n, '${q['unit']}'), _counts[i] == n, () {
                    setState(() => _counts[i] = n);
                    unawaited(_priceNow());
                  }),
              ]),
            ],
          ],
          if (open)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(te ? 'ఈ సరుకు బిల్లులో చూడండి.' : 'Look at this item on the bill.',
                  style: const TextStyle(color: AskodoxLook.warnStrong)),
            ),
          if (_total != null && !open) ...[
            const SizedBox(height: 6),
            Text('${te ? 'మొత్తం' : 'Total'} ${askodoxPaise(_total!)}',
                key: const Key('askodoxCounterTotal'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
            if (_upi != null && _pay == 'upi')
              Text(
                  te
                      ? 'నోటిఫికేషన్‌లో ${askodoxPaise(askodoxPosInt(_upi!['amount_paise']))} వచ్చింది${'${_upi!['app'] ?? ''}'.isEmpty ? '' : ' (${_upi!['app']})'}.'
                      : 'A notification says ${askodoxPaise(askodoxPosInt(_upi!['amount_paise']))} came in${'${_upi!['app'] ?? ''}'.isEmpty ? '' : ' (${_upi!['app']})'}.',
                  key: const Key('askodoxCounterUpi'),
                  style: const TextStyle(color: AskodoxLook.muted)),
            Wrap(spacing: 6, children: [
              _chip('askodoxCounterPayCash', te ? 'నగదు' : 'Cash', _pay == 'cash', () => setState(() => _pay = 'cash')),
              _chip('askodoxCounterPayUpi', 'UPI', _pay == 'upi', () => setState(() => _pay = 'upi')),
              _chip('askodoxCounterPayCredit', te ? 'బాకీ?' : 'Credit?', _pay == 'credit',
                  () => setState(() => _pay = 'credit')),
            ]),
          ],
          if (_note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(_note, key: const Key('askodoxCounterNote'), style: const TextStyle(color: AskodoxLook.warnStrong)),
            ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 6, children: [
            if (!open)
              FilledButton(
                key: const Key('askodoxCounterYes'),
                onPressed: _sending || !ready ? null : () => unawaited(_answer('yes')),
                child: Text(_pay == 'credit'
                    ? (te ? 'అవును, బిల్లులో బాకీ' : 'Yes, credit on the bill')
                    : (te ? 'అవును' : 'Yes')),
              ),
            OutlinedButton(
              key: const Key('askodoxCounterNo'),
              onPressed: _sending ? null : () => unawaited(_answer('no')),
              child: Text(open ? (te ? 'బిల్లులో చూడు' : 'Open the bill') : (te ? 'కాదు' : 'No')),
            ),
            if (ask['can_stop'] == true)
              TextButton(
                key: const Key('askodoxCounterStop'),
                onPressed: _sending ? null : () => unawaited(_answer('stop')),
                child: Text(te ? 'ఆపు (ఈ రోజు)' : 'Stop (today)'),
              ),
          ]),
        ]),
      ),
    );
  }
}
