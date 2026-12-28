import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../pos/data/pos_repository.dart';
import '../pos/presentation/pos_common.dart';
import '../steps/presentation/marketplace_widgets.dart' show AskodoxYesNoStop;
import '../steps/presentation/step_kit.dart';
import 'ondc_order_sheet.dart' show askodoxOndcStateWords, askodoxRupees;
import '../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// "నా ONDC ఆర్డర్లు" (owner 2026-12-19; backend /api/ondc/orders). Each order: the shop, the items, the total paid
/// on delivery, where it is now. Refresh asks the shop afresh; cancel (while the shop allows it) asks for one reason
/// and the person's yes.
class AskodoxOndcOrdersScreen extends ConsumerStatefulWidget {
  const AskodoxOndcOrdersScreen({super.key});

  @override
  ConsumerState<AskodoxOndcOrdersScreen> createState() => _OndcOrdersState();
}

class _OndcOrdersState extends ConsumerState<AskodoxOndcOrdersScreen> {
  List<AskodoxJson>? _orders;
  Object? _error;
  String _busy = '';
  String _cancelling = '';
  String _reason = '';

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final o = await _repo.ondcOrders();
      if (mounted) {
        setState(() {
          _orders = o;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  void _put(AskodoxJson order) {
    final list = [...?_orders];
    final i = list.indexWhere((o) => o['id'] == order['id']);
    if (i >= 0) list[i] = order;
    setState(() => _orders = list);
  }

  Future<void> _refresh(String id) async {
    setState(() => _busy = id);
    try {
      _put(await _repo.ondcOrder(id));
    } catch (_) {
    } finally {
      if (mounted) setState(() => _busy = '');
    }
  }

  Future<void> _cancel(String id) async {
    if (_reason.isEmpty) return;
    setState(() => _busy = id);
    try {
      _put(await _repo.ondcCancel(id, _reason));
      setState(() {
        _cancelling = '';
        _reason = '';
      });
    } on AskodoxPosException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message(_te))));
      }
    } finally {
      if (mounted) setState(() => _busy = '');
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final orders = _orders;
    return AskodoxStepScaffold(
      key: const Key('askodoxOndcOrders'),
      title: askodoxWords(te, 'నా ONDC ఆర్డర్లు', 'My ONDC orders'),
      body: _error != null && orders == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : orders == null
              ? const AskodoxPageLoading()
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                    if (orders.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                            askodoxWords(te, 'ఇంకా ONDC ఆర్డర్ లేదు. చాట్‌లో ఏదైనా అడగండి, దగ్గర్లో షాప్‌లు చూపిస్తాను.', 'No ONDC order yet. Ask for anything in the chat to see nearby shops.'),
                            textAlign: TextAlign.center),
                      ),
                    for (final o in orders) _card(o, te),
                  ]),
                ),
    );
  }

  Widget _card(AskodoxJson o, bool te) {
    final id = '${o['id']}';
    final lines = askodoxPosList(o['lines']);
    final state = '${o['state']}';
    return Card(
      key: Key('askodoxOndcOrder-$id'),
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${o['shop'] ?? ''}${o['test'] == true ? (askodoxWords(te, ' · టెస్ట్', ' · test')) : ''}',
              style: TextStyle(color: askodoxStepMuted)),
          for (final l in lines)
            Text('${l['name']} × ${askodoxPosInt(l['qty'])}',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(
              te
                  ? '${askodoxRupees(askodoxPosMap(o['quote'])['total_paise'])} · సరుకు వచ్చినప్పుడు కట్టాలి'
                  : askodoxFill('{0} · pay when it comes', [askodoxRupees(askodoxPosMap(o['quote'])['total_paise'])]),
              style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          AskodoxStepPill(askodoxOndcStateWords(state, '${o['seller_state'] ?? ''}', te),
              kind: state == 'completed'
                  ? 'good'
                  : (state == 'cancelled' || state == 'not_placed')
                      ? 'warn'
                      : 'info'),
          if ('${o['note']}' == 'amount_changed')
            Text(askodoxWords(te, 'షాప్ మొత్తం మార్చింది.', 'The shop changed the total.'),
                style: TextStyle(color: askodoxStepMuted)),
          const SizedBox(height: 6),
          if (_cancelling == id) ...[
            Text(askodoxWords(te, 'ఎందుకు రద్దు?', 'Why cancel?'), style: const TextStyle(fontWeight: FontWeight.w700)),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final r in askodoxPosList(o['cancel_reasons']))
                ChoiceChip(
                  key: Key('askodoxOndcReason-${r['id']}'),
                  showCheckmark: false,
                  selected: _reason == '${r['id']}',
                  onSelected: (_) => setState(() => _reason = '${r['id']}'),
                  label: Text('${r['words']}'),
                ),
            ]),
            const SizedBox(height: 8),
            AskodoxYesNoStop(
              keyPrefix: 'askodoxOndcCancel',
              yesLabel: askodoxWords(te, 'రద్దు చేయి', 'Cancel the order'),
              noLabel: askodoxWords(te, 'వద్దు, ఉంచు', 'Keep it'),
              noEdit: true, // another reason is one tap above
              busy: _busy == id,
              onYes: _reason.isEmpty ? null : () => _cancel(id),
              onEdit: null,
              onNo: () => setState(() => _cancelling = ''),
            ),
          ] else
            Wrap(spacing: 8, children: [
              OutlinedButton.icon(
                key: Key('askodoxOndcRefresh-$id'),
                onPressed: _busy == id ? null : () => _refresh(id),
                icon: const Icon(Icons.refresh_rounded),
                label: Text(askodoxWords(te, 'ఇప్పుడు ఎక్కడ ఉంది?', 'Where is it now?')),
              ),
              if (o['can_cancel'] == true)
                TextButton(
                  key: Key('askodoxOndcCancel-$id'),
                  onPressed: _busy == id
                      ? null
                      : () => setState(() {
                            _cancelling = id;
                            _reason = '';
                          }),
                  child: Text(askodoxWords(te, 'రద్దు చేయి', 'Cancel')),
                ),
            ]),
        ]),
      ),
    );
  }
}
