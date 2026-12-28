import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../config/theme/askodox_look.dart';
import '../../fast_bill/money_said.dart';
import '../../pos/data/pos_repository.dart';
import '../../pos/domain/order_steps.dart' show askodoxClockWords;
import '../../pos/domain/pos_money.dart';
import '../../pos/presentation/courier_sheet.dart';
import '../../pos/presentation/pos_common.dart';
import '../../pos/presentation/pos_counter_orders.dart' show AskodoxCounterDeliverySent, AskodoxReadyChips;
import '../../pos/presentation/pos_frontdesk_screens.dart' show askodoxTableAskIcon;
import '../../pos/presentation/pos_reservation_sheets.dart' show askodoxShowShopReservations;
import '../../pack_check/pack_check.dart';
import '../../print/print_order_card.dart';
import '../domain/step_logic.dart';
import 'marketplace_widgets.dart' show AskodoxYesNoStop;
import '../../change_money/change_money.dart';
import '../../fair_deal/fair_deal.dart';
import '../../order_care/order_care.dart';
import '../../shops/domain/shop_pin.dart' show askodoxPinOf;
import 'step_kit.dart';
import 'link_orders_ask.dart';
import '../../../shared/maps/place_row.dart' show AskodoxStillMap;
import 'supplier_sheet.dart';
import '../../../core/net/outbound_clicks.dart';
import '../../../core/async/shown_at_once.dart';
import '../../../core/async/within.dart';
import '../../../core/net/shop_changes_watch.dart';
import '../../../core/net/while_in_front.dart';
import '../../../core/providers/backend_providers.dart';
import '../../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../pos/data/seen_before.dart';
import '../../../core/i18n/how_many.dart';

/// Owner 2026-11-24 (3-step design, work pages batch 1): Live orders `/desk/:id`, Kitchen `/pos/:id/kitchen`,
/// Tables `/pos/:id/tables`, Suppliers & purchases `/pos/:id/suppliers`. One number on top, one list / tiles in the
/// middle, ONE big button at the bottom; the rest in the header ⋮. The old pages stay at `?full=1`
/// (the kitchen's and the tables' were removed 2026-12-11: add a table, reservations and the open takeaway / delivery
/// orders are on the tables page). Delivery `/pos/:id/deliveries` is already a 3-step page (what -> who -> follow), so it is not rebuilt here.

String _stage(String s, bool te) => switch (s) {
      'placed' => askodoxWords(te, 'కొత్త', 'New'),
      'accepted' => askodoxWords(te, 'ఒప్పుకున్నారు', 'Accepted'),
      'preparing' => askodoxWords(te, 'తయారవుతోంది', 'Preparing'),
      'ready' => askodoxWords(te, 'సిద్ధం', 'Ready'),
      'packed' => askodoxWords(te, 'ప్యాక్', 'Packed'),
      'served' => askodoxWords(te, 'వడ్డించారు', 'Served'),
      'handed' => askodoxWords(te, 'అందజేశారు', 'Handed over'),
      'out_for_delivery' => askodoxWords(te, 'డెలివరీకి వెళ్ళింది', 'On the way'),
      'delivered' => askodoxWords(te, 'డెలివరీ అయింది', 'Delivered'),
      'done' => askodoxWords(te, 'పూర్తి', 'Done'),
      _ => s,
    };

String _kindName(AskodoxJson o, bool te) {
  final table = '${o['table_name'] ?? ''}';
  if (table.isNotEmpty && table != 'null') return te ? 'టేబుల్ $table' : askodoxFill('Table {0}', [table]);
  return switch ('${o['kind']}') {
    'dine_in' => askodoxWords(te, 'టేబుల్', 'Dine in'),
    'takeaway' => askodoxWords(te, 'పార్సిల్', 'Takeaway'),
    'delivery' => askodoxWords(te, 'డెలివరీ', 'Delivery'),
    _ => '${o['kind'] ?? ''}',
  };
}

// ============================================================================ live orders
class AskodoxOrdersStepsScreen extends ConsumerStatefulWidget {
  const AskodoxOrdersStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxOrdersStepsScreen> createState() => _OrdersStepsState();
}

class _OrdersStepsState extends ConsumerState<AskodoxOrdersStepsScreen> {
  AskodoxJson? _data;
  bool _old = false;
  Object? _error;
  late final AskodoxShopWatch _watch;
  late final _again = AskodoxWhileInFront(const Duration(seconds: 6), () => _watch.pollDue() ? _load() : null, page: this);
  /// The orders something is being saved for; the others stay open for a tap.
  final Set<String> _busyIds = {};
  final _latest = AskodoxLatest();

  /// The step that was just tapped, shown before the server has it (never money).
  late final _now = AskodoxShownAtOnce<String>(() {
    if (mounted) setState(() {});
  });

  /// Table requests waiting (water / gravy / bill / call the waiter): a banner on the page, one tap = brought it.
  List<AskodoxJson> _asks = const [];

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    // Speed fix 5: the server says the moment this shop changes; the timer is then only a safety load.
    _watch = AskodoxShopWatch(
        businessId: widget.businessId,
        ask: askodoxShopAsk(ref.read(askodoxSignedApiProvider)),
        onChange: _load)
      ..start();
    _again.start();
  }

  @override
  void dispose() {
    _again.stop();
    _watch.stop();
    super.dispose();
  }

  Future<void> _load() async {
    final turn = _latest.next();
    try {
      await askodoxSeenBefore<AskodoxJson>(_repo, widget.businessId, 'orders', () => _repo.deskOrders(widget.businessId),
          empty: _data == null, show: (d, {required old}) {
        if (!mounted || !_latest.isNow(turn)) return;
        setState(() {
          _data = d;
          _old = old;
          _error = null;
        });
      });
    } catch (e) {
      if (mounted && _data == null) setState(() => _error = e);
    }
    try {
      final r = await _repo.deskRequests(widget.businessId);
      if (mounted) setState(() => _asks = askodoxPosList(r['requests']));
    } catch (_) {}
  }

  /// The waiting table requests: a big row each (table, what, how long ago) and one "Brought it ✓".
  Future<void> _openAsks() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => StatefulBuilder(
        builder: (context, setLocal) {
          final te = _te;
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.8),
              child: ListView(key: const Key('askodoxDeskRequests'), shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
                Text(askodoxWords(te, 'టేబుల్ రిక్వెస్ట్‌లు', 'Table requests'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
                if (_asks.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(askodoxWords(te, 'ఏమీ లేవు ✓', 'Nothing waiting ✓'))),
                for (final r in _asks)
                  Container(
                    key: Key('askodoxDeskRequest-${r['id']}'),
                    margin: const EdgeInsets.only(top: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AskodoxLook.sheet,
                      border: Border.all(color: askodoxStepWarn),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Text(
                          '${'${r['table_name'] ?? ''}'.isEmpty ? (askodoxWords(te, 'టేబుల్', 'Table')) : r['table_name']} · '
                          '${'${r['text'] ?? ''}'.isNotEmpty ? r['text'] : r['label']}${askodoxPosInt(r['qty']) > 1 ? ' × ${r['qty']}' : ''}',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: askodoxStepInk)),
                      Text(askodoxClockWords(r['created_at'], te), style: TextStyle(fontSize: 13, color: askodoxStepMuted)),
                      const SizedBox(height: 8),
                      FilledButton.icon(
                        key: Key('askodoxDeskRequestDone-${r['id']}'),
                        style: FilledButton.styleFrom(backgroundColor: askodoxStepDone, foregroundColor: AskodoxLook.inkOn(askodoxStepDone), minimumSize: const Size.fromHeight(48)),
                        icon: Icon(askodoxTableAskIcon('${r['kind']}'), size: 20),
                        label: Text(askodoxWords(te, 'తెచ్చాను ✓', 'Brought it ✓')),
                        onPressed: () async {
                          try {
                            final out = await _repo.deskRequestDone(widget.businessId, '${r['id']}');
                            if (mounted) setState(() => _asks = askodoxPosList(out['requests']));
                            setLocal(() {});
                          } on AskodoxPosException catch (e) {
                            if (mounted) askodoxPosSnack(this.context, e.message(te));
                          }
                        },
                      ),
                    ]),
                  ),
              ]),
            ),
          );
        },
      ),
    );
  }

  /// Accept with what is really there: a switch per item; turned-off items are named in a yes / no / stop.
  Future<void> _acceptSome(AskodoxJson o) async {
    final te = _te;
    final items = askodoxPosList(o['items']);
    final decisions = <String, bool>{for (final i in items) '${i['product_id']}': true};
    while (true) {
      if (!mounted) return;
      final go = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setLocal) => SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(askodoxWords(te, 'ఏవి ఉన్నాయి?', 'What is available?'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
                for (final i in items)
                  SwitchListTile(
                    key: Key('askodoxDeskAvail-${i['product_id']}'),
                    contentPadding: EdgeInsets.zero,
                    value: decisions['${i['product_id']}'] ?? true,
                    onChanged: (v) => setLocal(() => decisions['${i['product_id']}'] = v),
                    title: Text('${i['name']} × ${(i['qty'] as num?)?.round() ?? 1}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                  ),
                const SizedBox(height: 8),
                FilledButton(
                  key: const Key('askodoxDeskAcceptGo'),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                  onPressed: decisions.values.any((v) => v) ? () => Navigator.pop(ctx, true) : null,
                  child: Text(askodoxWords(te, 'ఒప్పుకో', 'Accept'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                ),
              ]),
            ),
          ),
        ),
      );
      if (go != true || !mounted) return;
      final dropped = [for (final i in items) if (decisions['${i['product_id']}'] == false) '${i['name']}'];
      if (dropped.isEmpty) break;
      // The customer is told these are not there: said back once, అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు).
      // సరిచెయ్యి = the item ticks again; కాదు = nothing sent (the old Stop key lives on కాదు).
      final answer = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          content: Text(te ? '${dropped.join(', ')} లేకుండా ఒప్పుకోవాలా? కస్టమర్‌కి చెబుతాం.' : askodoxFill('Accept without {0}? The customer is told.', [dropped.join(', ')]),
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          actions: [
            KeyedSubtree(
              key: const Key('askodoxOrdersStepsDropStop'),
              child: TextButton(
                  key: const Key('askodoxOrdersStepsDropNo'), onPressed: () => Navigator.pop(ctx, 'no'), child: Text(askodoxWords(te, 'కాదు', 'No'))),
            ),
            TextButton(
                key: const Key('askodoxOrdersStepsDropEdit'),
                onPressed: () => Navigator.pop(ctx, 'edit'),
                child: Text(askodoxWords(te, 'సరిచెయ్యి', 'Change'))),
            FilledButton(key: const Key('askodoxOrdersStepsDropYes'), onPressed: () => Navigator.pop(ctx, 'yes'), child: Text(askodoxWords(te, 'అవును', 'Yes'))),
          ],
        ),
      );
      if (answer == 'yes') break;
      if (answer != 'edit') return; // కాదు / closed: nothing sent
    }
    if (!mounted) return;
    await _run(o, () => _repo.deskConfirm(widget.businessId, '${o['id']}', decisions), shows: 'accepted');
  }

  /// Reject with the reason the customer sees.
  void _payAnswer(BuildContext sheet, AskodoxJson o, String answer) {
    Navigator.pop(sheet);
    unawaited(_run(o, () => _repo.deskPayAnswer(widget.businessId, '${o['id']}', answer)));
  }

  /// Owner 2026-12-22: this order is paid first. The shop looks in its bank and says yes / no; సరిచెయ్యి = this customer is
  /// trusted, send it and take the money later. Nothing leaves the shop before one of these.
  Widget _payFirst(BuildContext sheet, AskodoxJson o, String stage, bool te) {
    final first = askodoxPosMap(o['pay_first']);
    final state = '${first['state'] ?? ''}';
    final amount = askodoxStepPaise(askodoxPosInt(first['amount_paise']));
    if (state == 'wait_shop') {
      return Text(askodoxWords(te, 'ముందే డబ్బు: మీరు ఒప్పుకున్నాక కస్టమర్ కడతారు', 'Pay first: the customer pays after you accept'),
          style: TextStyle(fontWeight: FontWeight.w700, color: askodoxStepInfo));
    }
    if (state == 'paid') {
      return Text(askodoxWords(te, 'ముందే డబ్బు అందింది', 'Pay first: money received'),
          style: TextStyle(fontWeight: FontWeight.w800, color: askodoxStepDone));
    }
    if (!const ['pay', 'said', 'seen'].contains(state)) return const SizedBox.shrink();
    final line = switch (state) {
      'said' => te ? 'కస్టమర్ $amount కట్టానన్నారు' : askodoxFill('The customer says {0} is paid', [amount]),
      'seen' => te ? '$amount వచ్చినట్టు మెసేజ్ వచ్చింది' : askodoxFill('A message says {0} came', [amount]),
      _ => te ? 'కస్టమర్ ఇంకా $amount కట్టాలి' : askodoxFill('The customer still has to pay {0}', [amount]),
    };
    return Container(
      key: Key('askodoxOrdersStepsPayFirst-${o['id']}'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: askodoxStepInfo)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(line, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
        Text(te ? 'మీ బ్యాంక్‌లో చూసి చెప్పండి: $amount వచ్చిందా?' : askodoxFill('Look in your bank: did {0} come?', [amount])),
        const SizedBox(height: 8),
        AskodoxYesNoStop(
          keyPrefix: 'askodoxOrdersStepsPayFirst',
          yesLabel: askodoxWords(te, 'వచ్చింది', 'It came'),
          editLabel: askodoxWords(te, 'డబ్బు తర్వాత, ముందు పంపు', 'Send, money later'),
          noLabel: askodoxWords(te, 'రాలేదు', 'Not come'),
          onYes: () => _payAnswer(sheet, o, 'yes'),
          onEdit: () => _payAnswer(sheet, o, 'later'),
          onNo: () => _payAnswer(sheet, o, 'no'),
        ),
      ]),
    );
  }

  Future<void> _reject(AskodoxJson o) async {
    final te = _te;
    // The typed words live in a plain variable: no controller to dispose while the dialog is still closing.
    var text = '';
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(askodoxWords(te, 'ఎందుకు వద్దు?', 'Why not?')),
        content: TextFormField(
            key: const Key('askodoxOrdersStepsRejectReason'),
            onChanged: (v) => text = v,
            decoration: InputDecoration(hintText: askodoxWords(te, 'కారణం (కస్టమర్‌కి కనిపిస్తుంది)', 'Reason (the customer sees it)'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(askodoxWords(te, 'వెనక్కి', 'Back'))),
          FilledButton(key: const Key('askodoxOrdersStepsRejectGo'), onPressed: () => Navigator.pop(ctx, true), child: Text(askodoxWords(te, 'వద్దు', 'Reject'))),
        ],
      ),
    );
    if (go == true && mounted) await _run(o, () => _repo.deskReject(widget.businessId, '${o['id']}', text.trim()), shows: 'rejected');
  }

  /// Bill with what was really paid: any amount (0 = not paid yet, the rest stays as balance), cash / UPI / card.
  /// [due] > 0 (owner 2026-12-12): the order is billed and this is money received later for that bill.
  Future<void> _billPart(AskodoxJson o, {int due = 0}) async {
    final te = _te;
    final estimate = due > 0 ? due : askodoxPosInt(o['estimate_paise']);
    var method = 'cash';
    var paid = (estimate / 100).toStringAsFixed(estimate % 100 == 0 ? 0 : 2);
    final go = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(ctx).viewInsets.bottom),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(askodoxWords(te, 'ఎంత కట్టారు?', 'How much was paid?'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            Text(
                due > 0
                    ? (te ? 'బాకీ ${askodoxStepPaise(due)}' : askodoxFill('Balance {0}', [askodoxStepPaise(due)]))
                    : (o['gst'] == true ? (askodoxWords(te, 'GST బిల్లులో కలుస్తుంది.', 'GST is added on the bill.')) : (askodoxWords(te, 'GST లేని బిల్లు.', 'Bill without GST.'))),
                style: TextStyle(color: askodoxStepMuted)),
            const SizedBox(height: 10),
            TextFormField(
              key: const Key('askodoxDeskBillPaid'),
              initialValue: paid,
              onChanged: (v) => paid = v,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
              decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(te, '₹ (0 = ఇంకా కట్టలేదు)', '₹ (0 = not paid yet)')),
            ),
            const SizedBox(height: 10),
            Wrap(spacing: 8, children: [
              for (final m in const ['cash', 'upi', 'card'])
                ChoiceChip(
                  key: Key('askodoxOrdersStepsPayWay-$m'),
                  label: Text(m == 'cash' ? (askodoxWords(te, 'క్యాష్', 'Cash')) : (m == 'upi' ? 'UPI' : (askodoxWords(te, 'కార్డ్', 'Card')))),
                  selected: method == m,
                  onSelected: (_) => setLocal(() => method = m),
                ),
            ]),
            const SizedBox(height: 12),
            FilledButton(
              key: const Key('askodoxDeskBillGo'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(due > 0 ? (askodoxWords(te, 'డబ్బు తీసుకున్నాను', 'Money received')) : (askodoxWords(te, 'బిల్లు', 'Bill')),
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            ),
          ]),
        ),
      ),
    );
    final amount = askodoxParsePaise(paid) ?? 0;
    if (go != true || !mounted) return;
    if (due > 0 && amount <= 0) return;
    await _run(o, () => _bill(o, amount > 0 ? [{'method': method, 'amount_paise': amount}] : const []));
  }

  Future<void> _assign(AskodoxJson o) async {
    final p = await _pickPerson(courierToo: false, current: '${o['assignee'] ?? ''}');
    if (p == null || '${p['label'] ?? ''}'.isEmpty || !mounted) return;
    await _run(o, () => _repo.deskAssign(widget.businessId, '${o['id']}', '${p['label']}', userId: '${p['id'] ?? ''}'));
  }

  /// The bill / the money of an order; what was taken is said once the server has it.
  Future<AskodoxJson> _bill(AskodoxJson o, List<AskodoxJson> payments, {String payFull = ''}) async {
    final out = await _repo.deskBill(widget.businessId, '${o['id']}', payments, payFull: payFull);
    var (cash, online) = askodoxMoneyParts(payments);
    if (payFull.isNotEmpty) {
      final total = askodoxPosInt(askodoxPosMap(out['invoice'])['total_paise']);
      final all = total > 0 ? total : _due(o);
      (cash, online) = payFull == 'cash' ? (all, 0) : (0, all);
    }
    if (mounted) ref.read(askodoxMoneySaidProvider)(cash: cash, online: online);
    return out;
  }

  /// One thing at a time for one order. [shows] = the step it is on now, seen at once; it goes back when it was refused.
  Future<void> _run(AskodoxJson o, Future<Object?> Function() action, {String? shows}) async {
    final id = '${o['id']}';
    if (_old) {
      unawaited(_load());
      return askodoxPosSnack(context, askodoxNotNowYet(_te));
    }
    if (!_busyIds.add(id)) return;
    void refused(Object e) {
      if (mounted) askodoxPosSnack(context, (e is AskodoxPosException ? e : const AskodoxPosException('failed')).message(_te));
    }

    var loaded = false;
    if (shows != null) {
      loaded = await _now.tap(id, shows, () async {
        await action();
        await _load();
      }, refused: refused, lane: id);
    } else {
      setState(() {});
      try {
        await action();
      } catch (e) {
        refused(e);
      }
    }
    _busyIds.remove(id);
    if (!mounted) return;
    setState(() {});
    if (!loaded) await _load();
  }

  /// Which person: the people the desk offers (delivery people first when it goes out), or a typed name.
  Future<AskodoxJson?> _pickPerson({bool courierToo = true, String current = ''}) async {
    List<AskodoxJson> people = const [];
    try {
      people = await _repo.deskPeople(widget.businessId);
    } on AskodoxPosException {
      people = const [];
    }
    if (!mounted) return null;
    final delivery = people.where((p) => p['role'] == 'delivery').toList();
    final shown = courierToo && delivery.isNotEmpty ? delivery : people;
    var typed = current;
    final picked = await showModalBottomSheet<AskodoxJson>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(16), children: [
            Text(courierToo ? (askodoxWords(_te, 'ఎవరు తీసుకెళ్తారు?', 'Who takes it?')) : (askodoxWords(_te, 'ఎవరికి ఇవ్వాలి?', 'Who does it?')),
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            // Owner 2026-12-04: or the parcel goes by courier -- its name + AWB stand in for the person.
            if (courierToo)
              ListTile(
                key: const Key('askodoxOrdersStepsCourier'),
                leading: const Icon(Icons.local_shipping_outlined),
                title: Text(askodoxWords(_te, 'కొరియర్‌లో పంపాను (AWB నంబర్‌తో)', 'Sent by courier (with the AWB number)'),
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                onTap: () => Navigator.pop(ctx, {'courier': '1'}),
              ),
            for (final p in shown)
              ListTile(
                key: Key('askodoxOrdersStepsPerson-${p['id']}'),
                title: Text('${p['you'] == true ? (askodoxWords(_te, 'నేను', 'Me')) : p['label']}',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                subtitle: Text('${p['role']}'),
                onTap: () => Navigator.pop(ctx, {'id': '${p['id']}', 'label': '${p['label']}'}),
              ),
            const SizedBox(height: 8),
            // A person without the app (or not on the staff list): their name is written on the order.
            TextFormField(
              key: const Key('askodoxDeskAssignee'),
              initialValue: current,
              onChanged: (v) => typed = v,
              decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(_te, 'లేదా పేరు రాయండి', 'Or type a name')),
            ),
            const SizedBox(height: 8),
            FilledButton(
              key: const Key('askodoxDeskAssignTyped'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: () => Navigator.pop(ctx, {'id': '', 'label': typed.trim()}),
              child: Text(askodoxWords(_te, 'సరే', 'OK')),
            ),
          ]),
        ),
      ),
    );
    return picked;
  }

  Future<void> _tapOrder(AskodoxJson o) async {
    final te = _te;
    final stage = '${o['stage']}';
    final next = o['next_stage'] as String?;
    final billed = o['invoice'] is Map;
    final due = billed ? askodoxPosInt((o['invoice'] as Map)['balance_paise']) : 0;
    final estimate = askodoxPosInt(o['estimate_paise']);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${_kindName(o, te)}${'${o['customer_name'] ?? ''}'.isEmpty ? '' : ' · ${o['customer_name']}'}',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            Text(
                '${_stage(stage, te)}'
                '${o['source'] == 'shop_link' ? (askodoxWords(te, ' · 🔗 లింక్ నుంచి', ' · 🔗 from the shop link')) : ''}'
                '${'${o['assignee'] ?? ''}'.isEmpty ? '' : ' · ${o['assignee']}'}',
                style: TextStyle(fontSize: 14, color: askodoxStepMuted, fontWeight: FontWeight.w700)),
            if (o['escalated'] == true)
              Text(askodoxWords(te, '⚠ 1 నిమిషం దాటింది — ఓనర్‌కి చెప్పాం', '⚠ Waiting over a minute — the owner was told'),
                  key: Key('askodoxOrdersStepsLate-${o['id']}'), style: TextStyle(color: askodoxStepBad, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            for (final i in askodoxPosList(o['items']))
              Text('${i['name']} × ${(i['qty'] as num?)?.round() ?? 1}'
                  '${'${i['note'] ?? ''}'.isEmpty ? '' : ' (${i['note']})'}',
                  style: TextStyle(fontSize: 16, decoration: i['status'] == 'unavailable' ? TextDecoration.lineThrough : null)),
            if ('${o['notes'] ?? ''}'.isNotEmpty) Text('📝 ${o['notes']}'),
            const SizedBox(height: 6),
            Text(askodoxStepPaise(estimate), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            // Owner 2026-11-18: the customer's own choice -- cash at the counter / table, or online to the shop's UPI.
            if (o['pay_choice'] == 'cash' || o['pay_choice'] == 'online')
              Text(o['pay_choice'] == 'cash' ? (askodoxWords(te, '💵 క్యాష్ కడతారు', '💵 Will pay cash')) : (askodoxWords(te, '📱 ఆన్‌లైన్ (UPI) కడతారు', '📱 Will pay online (UPI)')),
                  key: ValueKey('askodoxDeskPayChoice-${o['id']}'), style: TextStyle(fontWeight: FontWeight.w700, color: askodoxStepDone)),
            if (o['change'] is Map)
              AskodoxShopChangeLine(businessId: '${o['business_id']}', orderId: '${o['id']}', change: askodoxPosMap(o['change']), te: te),
            if (billed)
              Text(
                  '${askodoxWords(te, 'బిల్లు', 'Bill')} ${(o['invoice'] as Map)['number']} · ${askodoxWords(te, 'బాకీ', 'Balance')} '
                  '${askodoxStepPaise(askodoxPosInt((o['invoice'] as Map)['balance_paise']))}',
                  key: Key('askodoxOrdersStepsBalance-${o['id']}'),
                  style: const TextStyle(fontWeight: FontWeight.w800)),
            if (o['kind'] == 'delivery' && '${o['address'] ?? ''}'.isNotEmpty)
              Text('${o['address']}${'${o['landmark'] ?? ''}'.isEmpty ? '' : ' · ${o['landmark']}'}'),
            if (o['kind'] == 'delivery')
              if (askodoxPinOf(o['lat'], o['lng']) case final pin?)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: AskodoxStillMap(
                      key: Key('askodoxDeskPlace-${o['id']}'), at: pin, semantics: askodoxWords(te, 'కస్టమర్ చోటు మ్యాప్‌లో', "The customer's place on the map")),
                ),
            if (o['kind'] == 'delivery' && ('${o['maps_url'] ?? ''}'.isNotEmpty || '${o['customer_phone'] ?? ''}'.isNotEmpty))
              Wrap(spacing: 8, children: [
                if ('${o['maps_url'] ?? ''}'.isNotEmpty)
                  TextButton.icon(
                    key: Key('askodoxDeskMap-${o['id']}'),
                    onPressed: () => askodoxOpenOutside(context, Uri.parse('${o['maps_url']}'), source: AskodoxOutSource.other),
                    icon: const Icon(Icons.map_outlined),
                    label: Text(askodoxWords(te, 'మ్యాప్‌లో చూడండి', 'Open in Maps')),
                  ),
                if ('${o['customer_phone'] ?? ''}'.isNotEmpty)
                  TextButton.icon(
                    key: Key('askodoxOrdersStepsCall-${o['id']}'),
                    onPressed: () => askodoxOpenOutside(context, Uri.parse('tel:${o['customer_phone']}'), source: AskodoxOutSource.other),
                    icon: const Icon(Icons.call),
                    label: Text('${o['customer_phone']}'),
                  ),
              ]),
            if (askodoxPosMap(o['pay_first']).isNotEmpty && stage != 'cancelled') _payFirst(ctx, o, stage, te),
            if (askodoxPosMap(o['refund'])['state'] == 'owed') ...[
              const SizedBox(height: 10),
              Text(
                  te
                      ? 'కస్టమర్‌కి ${askodoxStepPaise(askodoxPosInt(askodoxPosMap(o['refund'])['amount_paise']))} తిరిగి ఇవ్వాలి'
                      : askodoxFill('Return {0} to the customer', [askodoxStepPaise(askodoxPosInt(askodoxPosMap(o['refund'])['amount_paise']))]),
                  style: TextStyle(fontWeight: FontWeight.w900, color: askodoxStepBad)),
              const SizedBox(height: 6),
              FilledButton(
                key: Key('askodoxOrdersStepsReturned-${o['id']}'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                onPressed: () => _payAnswer(ctx, o, 'returned'),
                child: Text(askodoxWords(te, 'తిరిగి ఇచ్చాను', 'I returned it')),
              ),
            ],
            const SizedBox(height: 14),
            Wrap(spacing: 10, runSpacing: 10, children: [
              if (stage == 'placed') ...[
                FilledButton(
                  key: Key('askodoxOrdersStepsAccept-${o['id']}'),
                  style: FilledButton.styleFrom(minimumSize: const Size(150, 54)),
                  onPressed: () {
                    Navigator.pop(ctx);
                    final decisions = <String, bool>{
                      for (final i in askodoxPosList(o['items'])) '${i['product_id']}': true,
                    };
                    unawaited(_run(o, () => _repo.deskConfirm(widget.businessId, '${o['id']}', decisions), shows: 'accepted'));
                  },
                  child: Text(askodoxWords(te, 'ఒప్పుకో', 'Accept'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                ),
                if (askodoxPosList(o['items']).isNotEmpty)
                  OutlinedButton(
                    key: Key('askodoxOrdersStepsAcceptSome-${o['id']}'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(150, 54)),
                    onPressed: () {
                      Navigator.pop(ctx);
                      unawaited(_acceptSome(o));
                    },
                    child: Text(askodoxWords(te, 'కొన్ని లేవు', 'Some items are not available')),
                  ),
                OutlinedButton(
                  key: Key('askodoxOrdersStepsReject-${o['id']}'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(110, 54)),
                  onPressed: () {
                    Navigator.pop(ctx);
                    unawaited(_reject(o));
                  },
                  child: Text(askodoxWords(te, 'వద్దు', 'Reject')),
                ),
              ] else if (o['print'] is! Map) ...[
                if (next != null && !(next == 'done' && !billed))
                  FilledButton(
                    key: Key('askodoxOrdersStepsNext-${o['id']}'),
                    style: FilledButton.styleFrom(minimumSize: const Size(150, 54)),
                    onPressed: () async {
                      Navigator.pop(ctx);
                      var who = '';
                      var whoId = '';
                      var courier = '';
                      var awb = '';
                      if (next == 'out_for_delivery' && '${o['assignee'] ?? ''}'.isEmpty) {
                        final p = await _pickPerson();
                        if (p == null || !mounted) return;
                        if (p['courier'] == '1') {
                          final sent = await askodoxAskCourier(context, te: _te);
                          if (sent == null) return;
                          (courier, awb) = sent;
                        } else {
                          who = '${p['label']}';
                          whoId = '${p['id']}';
                        }
                      }
                      await _run(o, () => _repo.deskAdvance(widget.businessId, '${o['id']}', next,
                          assignee: who, assigneeUser: whoId, courier: courier, awb: awb), shows: next);
                    },
                    child: Text('→ ${_stage(next, te)}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                  ),
                // Owner 2026-12-12: steps move by themselves; the shop corrects with one tap.
                if (const ['preparing', 'ready', 'packed'].contains('${o['stage']}'))
                  OutlinedButton(
                    key: Key('askodoxOrdersStepsNotReady-${o['id']}'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(110, 54)),
                    onPressed: () {
                      Navigator.pop(ctx);
                      unawaited(_run(o, () => _repo.deskNotReady(widget.businessId, '${o['id']}')));
                    },
                    child: Text(askodoxWords(te, 'ఇంకా సిద్ధం కాలేదు · +10 ని.', 'Not ready yet · +10 min')),
                  ),
                if (askodoxPackPhotoFits(o))
                  OutlinedButton.icon(
                    key: Key('askodoxOrdersStepsPack-${o['id']}'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(110, 54)),
                    onPressed: () async {
                      Navigator.pop(ctx);
                      String? said;
                      await _run(o, () async => said = await askodoxSendPackPhoto(ref, widget.businessId, '${o['id']}', te: te));
                      if (said != null && mounted) askodoxPosSnack(context, said!);
                    },
                    icon: const Icon(Icons.photo_camera_rounded),
                    label: Text(askodoxWords(te, 'ప్యాకింగ్ ఫోటో', 'Packing photo')),
                  ),
                if (!billed) ...[
                  OutlinedButton(
                    key: Key('askodoxOrdersStepsBillCash-${o['id']}'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(110, 54)),
                    onPressed: () {
                      Navigator.pop(ctx);
                      unawaited(_run(o, () => _repo.deskBill(widget.businessId, '${o['id']}',
                          estimate > 0 ? [{'method': 'cash', 'amount_paise': estimate}] : const [])));
                    },
                    child: Text(askodoxWords(te, 'బిల్లు · క్యాష్', 'Bill · cash')),
                  ),
                  OutlinedButton(
                    key: Key('askodoxOrdersStepsBillUpi-${o['id']}'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(110, 54)),
                    onPressed: () {
                      Navigator.pop(ctx);
                      unawaited(_run(o, () => _repo.deskBill(widget.businessId, '${o['id']}',
                          estimate > 0 ? [{'method': 'upi', 'amount_paise': estimate}] : const [])));
                    },
                    child: const Text('Bill · UPI'),
                  ),
                  OutlinedButton(
                    key: Key('askodoxOrdersStepsBillLater-${o['id']}'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(110, 54)),
                    onPressed: () {
                      Navigator.pop(ctx);
                      unawaited(_run(o, () => _bill(o, const [])));
                    },
                    child: Text(askodoxWords(te, 'బిల్లు · తర్వాత', 'Bill · later')),
                  ),
                  OutlinedButton(
                    key: Key('askodoxOrdersStepsBillPart-${o['id']}'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(110, 54)),
                    onPressed: () {
                      Navigator.pop(ctx);
                      unawaited(_billPart(o));
                    },
                    child: Text(askodoxWords(te, 'బిల్లు · కొంత / కార్డ్', 'Bill · part / card')),
                  ),
                ],
                // Owner 2026-12-12 "ఆ బటన్ కూడా పెట్టు": billed but not paid yet -- one tap records the money, and the
                // order moves to Handed over / Delivered / Done by itself.
                if (billed && due > 0 && !const ['rejected', 'cancelled'].contains(stage)) ...[
                  FilledButton.tonal(
                    key: Key('askodoxOrdersStepsGotMoneyCash-${o['id']}'),
                    style: FilledButton.styleFrom(minimumSize: const Size(110, 54)),
                    onPressed: () {
                      Navigator.pop(ctx);
                      unawaited(_run(o, () => _bill(o, [{'method': 'cash', 'amount_paise': due}])));
                    },
                    child: Text(askodoxWords(te, 'డబ్బు తీసుకున్నాను · క్యాష్', 'Money received · cash')),
                  ),
                  FilledButton.tonal(
                    key: Key('askodoxOrdersStepsGotMoneyUpi-${o['id']}'),
                    style: FilledButton.styleFrom(minimumSize: const Size(110, 54)),
                    onPressed: () {
                      Navigator.pop(ctx);
                      unawaited(_run(o, () => _bill(o, [{'method': 'upi', 'amount_paise': due}])));
                    },
                    child: Text(askodoxWords(te, 'డబ్బు తీసుకున్నాను · UPI', 'Money received · UPI')),
                  ),
                  OutlinedButton(
                    key: Key('askodoxOrdersStepsGotMoneyPart-${o['id']}'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(110, 54)),
                    onPressed: () {
                      Navigator.pop(ctx);
                      unawaited(_billPart(o, due: due));
                    },
                    child: Text(askodoxWords(te, 'కొంత / కార్డ్', 'Part payment / card')),
                  ),
                ],
                if (!const ['done', 'rejected', 'cancelled'].contains(stage))
                  OutlinedButton(
                    key: Key('askodoxOrdersStepsAssign-${o['id']}'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(110, 54)),
                    onPressed: () {
                      Navigator.pop(ctx);
                      unawaited(_assign(o));
                    },
                    child: Text('${o['assignee'] ?? ''}'.isEmpty ? (askodoxWords(te, 'ఎవరికి?', 'Assign')) : (te ? 'మార్చు: ${o['assignee']}' : askodoxFill('Change: {0}', [o['assignee']]))),
                  ),
              ],
            ]),
          ]),
        ),
      ),
    );
  }

  // ---- one tap on the row itself (owner 2026-12-16 18:51: "only Cash is fast, the orders are slow")

  static int _due(AskodoxJson o) => o['due_paise'] is num
      ? askodoxPosInt(o['due_paise'])
      : o['invoice'] is Map ? askodoxPosInt((o['invoice'] as Map)['balance_paise']) : askodoxPosInt(o['estimate_paise']);

  /// "Ready in 10 minutes" on a new order = accepted + the customer and the delivery person know the time; a delivery also
  /// asks the shop's own people by itself.
  Future<void> _takeIn(AskodoxJson o, int minutes) async {
    var taken = false;
    await _run(o, () async {
      await _repo.deskConfirm(widget.businessId, '${o['id']}', {for (final i in askodoxPosList(o['items'])) '${i['product_id']}': true});
      taken = true;
      return _repo.deskNotReady(widget.businessId, '${o['id']}', minutes: minutes);
    }, shows: 'accepted');
    if (taken && o['kind'] == 'delivery') await _ride(o, ready: minutes);
  }

  /// Who takes it: ASKODOX asks the shop's own people; nobody = Porter / Rapido, in the same sheet.
  Future<void> _ride(AskodoxJson o, {int ready = 0}) async {
    AskodoxJson? out;
    await _run(o, () async => out = await _repo.deskRide(widget.businessId, '${o['id']}'));
    if (out == null || !mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => AskodoxCounterDeliverySent(businessId: widget.businessId, result: out!, fromOrders: true, ready: ready),
    );
    if (mounted) await _load();
  }

  /// Given / served / delivered, and the money with the same tap when [method] is said.
  Future<void> _gone(AskodoxJson o, {String? stage, String? method}) => _run(o, () async {
        if (stage != null) await _repo.deskAdvance(widget.businessId, '${o['id']}', stage);
        final due = _due(o);
        if (method != null && o['invoice'] is! Map) {
          await _bill(o, const [], payFull: method); // tax may add to the estimate
        } else if (method != null && due > 0) {
          await _bill(o, [
            {'method': method, 'amount_paise': due}
          ]);
        }
        return null;
      }, shows: method == null ? stage : null);

  /// Given to somebody who is not on the order yet: who, then it is on the way.
  Future<void> _sendOut(AskodoxJson o) async {
    final p = await _pickPerson();
    if (p == null || !mounted) return;
    var courier = '', awb = '';
    if (p['courier'] == '1') {
      final sent = await askodoxAskCourier(context, te: _te);
      if (sent == null) return;
      (courier, awb) = sent;
    } else if ('${p['label'] ?? ''}'.isEmpty) {
      return;
    }
    await _run(o, () => _repo.deskAdvance(widget.businessId, '${o['id']}', 'out_for_delivery',
        assignee: '${p['label'] ?? ''}', assigneeUser: '${p['id'] ?? ''}', courier: courier, awb: awb), shows: 'out_for_delivery');
  }

  /// The new look: one order = one card. Whose it is and the money, what to make, then its one big answer.
  Widget _calmOrder(AskodoxJson o, bool te) {
    final placed = o['stage'] == 'placed';
    final late = o['escalated'] == true && placed;
    final items = askodoxPosList(o['items']);
    final more = items.length - 4;
    final who = '${o['customer_name'] ?? ''}';
    return AskodoxStepCard(
      padding: EdgeInsets.zero,
      strong: placed,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        InkWell(
          key: Key('askodoxOrdersStepsRow-${o['id']}'),
          onTap: () => unawaited(_tapOrder(o)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Text('${_kindName(o, te)}${_tokenOf(o)}${who.isEmpty ? '' : ' · $who'}',
                      style: TextStyle(fontSize: 18, height: 1.45, fontWeight: FontWeight.w700, color: AskodoxLook.text)),
                ),
                const SizedBox(width: 8),
                Text(askodoxStepPaise(askodoxPosInt(o['estimate_paise'])),
                    style: TextStyle(
                        fontSize: 18, height: 1.45, fontWeight: FontWeight.w700, color: AskodoxLook.text, fontFeatures: AskodoxLook.figures)),
              ]),
              Text(
                  [
                    if (late) askodoxWords(te, '1 నిమిషం దాటింది', 'over a minute'),
                    [_stage('${o['stage']}', te), _left(o)].where((s) => s.isNotEmpty).join(' '),
                  ].join(' · '),
                  style: TextStyle(fontSize: 15, height: 1.4, color: late ? AskodoxLook.bad : AskodoxLook.accentText)),
              const SizedBox(height: 4),
              for (final i in items.take(4))
                Text('${(i['qty'] as num?)?.round() ?? 1} × ${i['name']}${'${i['note'] ?? ''}'.isEmpty ? '' : ' (${i['note']})'}',
                    style: TextStyle(fontSize: 16, height: 1.45, color: AskodoxLook.text)),
              if (more > 0)
                Text(te ? 'ఇంకా $more' : askodoxFill('{0} more', [more]), style: TextStyle(fontSize: 15, height: 1.45, color: AskodoxLook.muted)),
            ]),
          ),
        ),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: _rowButtons(o)),
      ]),
    );
  }

  Widget _rowButtons(AskodoxJson o) {
    final te = _te;
    final id = '${o['id']}';
    final busy = _busyIds.contains(id);
    final kind = '${o['kind']}', stage = '${o['stage']}';
    final due = _due(o);
    final rupees = askodoxPaise(due).replaceFirst(RegExp(r'\.00$'), '');
    Widget b(String key, String label, VoidCallback onTap, {bool main = true, int flex = 2}) => Expanded(
          flex: flex,
          child: main
              ? FilledButton(
                  key: Key('askodoxOrdersQuick$key-$id'),
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 50), padding: const EdgeInsets.symmetric(horizontal: 6)),
                  onPressed: busy ? null : onTap,
                  child: FittedBox(
                      child: Text(label, style: TextStyle(fontSize: 17, fontWeight: AskodoxLook.fresh ? FontWeight.w700 : FontWeight.w900))))
              : OutlinedButton(
                  key: Key('askodoxOrdersQuick$key-$id'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 50), padding: const EdgeInsets.symmetric(horizontal: 6)),
                  onPressed: busy ? null : onTap,
                  child: FittedBox(
                      child: Text(label, style: TextStyle(fontSize: 16, fontWeight: AskodoxLook.fresh ? FontWeight.w400 : FontWeight.w800)))),
        );
    // The money of something that is leaving / gone: cash is the big one.
    List<Widget> money(String word, String? to) => due > 0
        ? [
            b('Cash', '$word${te ? 'క్యాష్' : askodoxWordsFor('cash')} $rupees', () => unawaited(_gone(o, stage: to, method: 'cash')), flex: 3),
            b('Upi', 'UPI', () => unawaited(_gone(o, stage: to, method: 'upi')), main: false, flex: 1),
          ]
        : const [];
    final ready = b('Ready', askodoxWords(te, 'రెడీ ✓', 'Ready ✓'), () => unawaited(_run(o, () => _repo.deskAdvance(widget.businessId, id, 'ready'), shows: 'ready')));
    final rider = '${o['assignee'] ?? ''}';
    final cooking = stage == 'accepted' || stage == 'preparing';
    final buttons = <Widget>[
      ...switch ((kind, stage)) {
        (_, 'placed') => const [],
        ('takeaway', 'accepted' || 'preparing' || 'ready' || 'packed') => [
            if (cooking) b('Ready', askodoxWords(te, 'రెడీ ✓', 'Ready ✓'), () => unawaited(_run(o, () => _repo.deskAdvance(widget.businessId, id, 'ready'), shows: 'ready')), main: false, flex: 1),
            if (due > 0)
              ...money(askodoxWords(te, 'ఇచ్చాను · ', 'Given · '), 'handed')
            else
              b('Given', askodoxWords(te, 'ఇచ్చాను ✓', 'Given ✓'), () => unawaited(_gone(o, stage: 'handed'))),
          ],
        ('delivery', 'accepted' || 'preparing' || 'ready' || 'packed') => [
            if (cooking) ready,
            if (rider.isEmpty) ...[
              b('Ride', askodoxWords(te, 'ఎవరు తీసుకెళ్తారు?', 'Who takes it?'), () => unawaited(_ride(o)), main: !cooking),
              if (!cooking) b('SendOut', askodoxWords(te, 'ఇచ్చి పంపాను', 'Given'), () => unawaited(_sendOut(o)), main: false),
            ] else if (!cooking)
              b('Out', te ? '$rider కి ఇచ్చాను ✓' : askodoxFill('Given to {0} ✓', [rider]), () => unawaited(_gone(o, stage: 'out_for_delivery'))),
          ],
        ('delivery', 'out_for_delivery') => due > 0
            ? money(askodoxWords(te, 'అందింది · ', 'Delivered · '), null)
            : [b('Done', askodoxWords(te, 'డెలివరీ అయింది ✓', 'Delivered ✓'), () => unawaited(_gone(o, stage: 'delivered')))],
        ('dine_in', 'accepted' || 'preparing') => [ready],
        ('dine_in', 'ready') => [b('Served', askodoxWords(te, 'వడ్డించాను ✓', 'Served ✓'), () => unawaited(_gone(o, stage: 'served')))],
        (_, 'handed' || 'served' || 'delivered') => money('', null),
        _ => const [],
      },
    ];
    if (stage != 'placed' && buttons.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: stage == 'placed'
          ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(askodoxWords(te, 'ఎన్ని నిమిషాల్లో ఇస్తారు? (నొక్కితే ఒప్పుకున్నట్టే)', 'Ready in how many minutes? (one tap accepts the order)'),
                  style: AskodoxLook.fresh
                      ? TextStyle(fontSize: 15, height: 1.4, color: AskodoxLook.muted)
                      : TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: askodoxStepMuted)),
              SizedBox(height: AskodoxLook.fresh ? 8 : 4),
              AskodoxReadyChips(prefix: 'askodoxOrdersQuickIn-$id', onTap: busy ? null : (m) => unawaited(_takeIn(o, m))),
            ])
          : Row(children: [
              for (final (i, w) in buttons.indexed) ...[if (i > 0) const SizedBox(width: 8), w],
            ]),
    );
  }

  /// "7 min" left until the ready time the shop gave; '' when there is none.
  String _left(AskodoxJson o) {
    final at = DateTime.tryParse('${o['ready_by'] ?? ''}');
    if (at == null) return '';
    final left = at.difference(DateTime.now()).inSeconds;
    if (left <= 0) return '';
    final m = (left / 60).ceil();
    return _te ? '$m ని. లో' : askodoxFill('in {0} min', [m]);
  }

  String _tokenOf(AskodoxJson o) {
    final t = RegExp(r'^Token (\d+)\.').firstMatch('${o['notes'] ?? ''}')?.group(1);
    return t == null ? '' : (_te ? ' · టోకెన్ $t' : askodoxFill(' · Token {0}', [t]));
  }

  List<AskodoxStepMore> _more() => [
        AskodoxStepMore('askodoxOrdersStepsMenu', askodoxWords(_te, 'మెనూ', 'Menu'), Icons.restaurant_menu_rounded,
            () => context.push('/desk/${widget.businessId}/menu')),
        AskodoxStepMore('askodoxOrdersStepsSettings', askodoxWords(_te, 'ఆర్డర్ అలర్ట్స్ & సిబ్బంది', 'Order alerts & staff'), Icons.tune_rounded,
            () => context.push('/desk/${widget.businessId}/settings')),
        AskodoxStepMore('askodoxOrdersStepsQr', 'QR', Icons.qr_code_2_rounded, () => context.push('/desk/${widget.businessId}/qr')),
      ];

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final all = [
      for (final o in askodoxPosList(_data?['orders'])) _now.of('${o['id']}') == null ? o : {...o, 'stage': _now.of('${o['id']}')},
    ]
        .where((o) => !const ['done', 'rejected', 'cancelled'].contains('${o['stage']}'))
        .toList();
    final waiting = all.where((o) => o['stage'] == 'placed').length;
    final shown = [...all.where((o) => o['stage'] == 'placed'), ...all.where((o) => o['stage'] != 'placed')];
    return AskodoxStepScaffold(
      key: const Key('askodoxOrdersSteps'),
      title: askodoxWords(te, 'వచ్చిన ఆర్డర్లు', 'Live orders'),
      question: !AskodoxLook.fresh || _data == null || all.isEmpty
          ? null
          : waiting == 0
              ? askodoxWords(te, 'కొత్త ఆర్డర్లు లేవు', 'No new orders')
              : waiting == 1
                  ? askodoxWords(te, 'ఒక కొత్త ఆర్డర్ వచ్చింది', 'One new order')
                  : (te ? '$waiting కొత్త ఆర్డర్లు వచ్చాయి' : askodoxFill('{0} new orders', [waiting])),
      hint: !AskodoxLook.fresh || _data == null || all.length == waiting
          ? null
          : (te ? '${all.length - waiting} పనిలో ఉన్నాయి' : askodoxFill('{0} in progress', [all.length - waiting])),
      more: _more(),
      body: AskodoxSeenBefore(old: _old, child: _error != null && _data == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : _data == null
              ? const AskodoxPageLoading()
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                    if (!AskodoxLook.fresh) ...[
                      AskodoxStepBigNumber('$waiting', label: askodoxWords(te, 'కొత్త ఆర్డర్లు మీ కోసం', 'New orders waiting'), size: 44),
                      const SizedBox(height: 10),
                    ],
                    // Owner 2026-12-25: a customer with a late / broken / bad order waits for the shop's word.
                    AskodoxShopFairStrip(businessId: widget.businessId, te: te, tick: identityHashCode(_data)),
                    AskodoxShopCareStrip(businessId: widget.businessId, te: te, tick: identityHashCode(_data)),
                    // Many orders of new numbers from the web link: are they real? Not on an older copy of the list.
                    if (!_old && _data?['link_ask'] is Map)
                      AskodoxLinkOrdersAsk(
                          businessId: widget.businessId, ask: Map<String, dynamic>.from(_data!['link_ask'] as Map), te: te, onChanged: () => unawaited(_load())),
                    if (_asks.isNotEmpty)
                      AskodoxStepPersonRow(
                        key: const Key('askodoxDeskRequestsBanner'),
                        name: te ? '🔔 ${_asks.length} టేబుల్ రిక్వెస్ట్‌లు' : askodoxFill('🔔 {0} table requests waiting', [_asks.length]),
                        sub: _asks.take(3).map((r) => '${r['table_name'] ?? ''} ${'${r['text'] ?? ''}'.isNotEmpty ? r['text'] : r['label']}'.trim()).join(' · '),
                        amount: '›',
                        amountColor: askodoxStepWarn,
                        onTap: () => unawaited(_openAsks()),
                      ),
                    if (shown.isEmpty)
                      AskodoxStepEmpty(title: askodoxWords(te, 'ఇప్పుడు ఆర్డర్లు లేవు', 'No orders right now'), titleKey: const Key('askodoxOrdersStepsNone'), why: askodoxWords(te, 'కొత్త ఆర్డర్ రాగానే ఇక్కడ కనిపిస్తుంది, ఫోన్ మోగుతుంది. షాప్ లింక్ కస్టమర్లకు పంపితే ఆర్డర్లు వస్తాయి.', 'A new order shows here and the phone rings. Send customers your shop link to get orders.'), actionLabel: askodoxWords(te, 'షాప్ లింక్ పంపు', 'Send shop link'), actionKey: const Key('askodoxOrdersStepsNoneLink'), onAction: () => context.push('/pos/${widget.businessId}/link')),
                    for (final o in shown)
                      if (o['print'] is Map)
                        AskodoxPrintOrderCard(
                          key: Key('askodoxOrdersStepsPrint-${o['id']}'),
                          businessId: widget.businessId,
                          order: o,
                          onChanged: _load,
                          onOpen: () => unawaited(_tapOrder(o)),
                        )
                      else if (AskodoxLook.fresh)
                        _calmOrder(o, te)
                      else ...[
                      AskodoxStepPersonRow(
                        key: Key('askodoxOrdersStepsRow-${o['id']}'),
                        name: '${_kindName(o, te)}${_tokenOf(o)}${'${o['customer_name'] ?? ''}'.isEmpty ? '' : ' · ${o['customer_name']}'}',
                        sub: [
                          if (o['escalated'] == true && o['stage'] == 'placed') askodoxWords(te, '⚠ 1 నిమిషం దాటింది', '⚠ over a minute'),
                          [_stage('${o['stage']}', te), _left(o)].where((s) => s.isNotEmpty).join(' '),
                          askodoxPosList(o['items']).take(3).map((i) => '${(i['qty'] as num?)?.round() ?? 1} ${i['name']}').join(', '),
                        ].where((s) => s.isNotEmpty).join(' · '),
                        amount: askodoxStepPaise(askodoxPosInt(o['estimate_paise'])),
                        amountColor: o['escalated'] == true && o['stage'] == 'placed'
                            ? askodoxStepBad
                            : (o['stage'] == 'placed' ? askodoxStepWarn : askodoxStepInk),
                        onTap: () => unawaited(_tapOrder(o)),
                      ),
                      _rowButtons(o),
                      ],
                  ]),
                )),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxOrdersStepsNew'),
        label: askodoxWords(te, 'కొత్త ఆర్డర్', 'New order'),
        icon: Icons.add_rounded,
        onPressed: () => context.push('/my-shop/sale'),
      ),
    );
  }
}

// ============================================================================ kitchen
class AskodoxKitchenStepsScreen extends ConsumerStatefulWidget {
  const AskodoxKitchenStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxKitchenStepsScreen> createState() => _KitchenStepsState();
}

class _KitchenStepsState extends ConsumerState<AskodoxKitchenStepsScreen> {
  List<AskodoxJson>? _kots;
  Object? _error;
  late final AskodoxShopWatch _watch;
  late final _again = AskodoxWhileInFront(const Duration(seconds: 10), () => _watch.pollDue() ? _load() : null, page: this);

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    // Speed fix 5: the server says the moment this shop changes; the timer is then only a safety load.
    _watch = AskodoxShopWatch(
        businessId: widget.businessId,
        ask: askodoxShopAsk(ref.read(askodoxSignedApiProvider)),
        onChange: _load)
      ..start();
    _again.start();
  }

  @override
  void dispose() {
    _again.stop();
    _watch.stop();
    super.dispose();
  }

  final _latest = AskodoxLatest();

  /// The step that was just tapped, shown before the server has it.
  late final _now = AskodoxShownAtOnce<String>(() {
    if (mounted) setState(() {});
  });

  Future<void> _load() async {
    final turn = _latest.next();
    try {
      final k = await _repo.kitchen(widget.businessId);
      if (mounted && _latest.isNow(turn)) {
        setState(() {
          _kots = k;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && _kots == null) setState(() => _error = e);
    }
  }

  Future<void> _set(AskodoxJson k, String status) async {
    final id = '${k['id']}';
    final repo = _repo;
    final saved = await _now.tap(id, status, () async {
      await repo.setKotStatus(widget.businessId, id, status);
      await _load();
    }, refused: (e) {
      if (mounted) askodoxPosSnack(context, (e is AskodoxPosException ? e : const AskodoxPosException('failed')).message(_te));
    }, lane: id);
    if (!saved && mounted) await _load();
  }

  String _statusName(String s) => switch (s) {
        'new' => askodoxWords(_te, 'కొత్త', 'New'),
        'preparing' => askodoxWords(_te, 'తయారవుతోంది', 'Preparing'),
        'ready' => askodoxWords(_te, 'రెడీ', 'Ready'),
        'served' => askodoxWords(_te, 'వడ్డించాం', 'Served'),
        _ => s,
      };

  Future<void> _tapKot(AskodoxJson k) async {
    final te = _te;
    final status = '${k['status']}';
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('KOT ${k['number']} · ${k['table_name'] ?? k['kind'] ?? ''}',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            for (final i in askodoxPosList(k['items']))
              Text('• ${askodoxQty(askodoxPosInt(i['qty_milli']), '')} × ${i['name']}'
                  '${'${i['note'] ?? ''}'.isEmpty ? '' : ' — ${i['note']}'}'
                  '${i['status'] == 'void' ? (askodoxWords(te, ' (రద్దు)', ' (VOID)')) : ''}',
                  style: const TextStyle(fontSize: 16)),
            const SizedBox(height: 14),
            Wrap(spacing: 10, runSpacing: 10, children: [
              if (status == 'new')
                OutlinedButton(
                  style: OutlinedButton.styleFrom(minimumSize: const Size(140, 54)),
                  onPressed: () {
                    Navigator.pop(ctx);
                    unawaited(_set(k, 'preparing'));
                  },
                  child: Text(askodoxWords(te, 'తయారవుతోంది', 'Preparing')),
                ),
              if (status == 'new' || status == 'preparing')
                FilledButton(
                  key: Key('askodoxKitchenStepsReady-${k['number']}'),
                  style: FilledButton.styleFrom(minimumSize: const Size(140, 54)),
                  onPressed: () {
                    Navigator.pop(ctx);
                    unawaited(_set(k, 'ready'));
                  },
                  child: Text(askodoxWords(te, 'రెడీ', 'Ready'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                ),
              if (status == 'ready')
                FilledButton(
                  key: Key('askodoxKitchenStepsServed-${k['number']}'),
                  style: FilledButton.styleFrom(minimumSize: const Size(140, 54)),
                  onPressed: () {
                    Navigator.pop(ctx);
                    unawaited(_set(k, 'served'));
                  },
                  child: Text(askodoxWords(te, 'వడ్డించాం', 'Served'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                ),
            ]),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final kots = _kots == null
        ? null
        : [
            for (final k in _kots!)
              if (_now.of('${k['id']}') != 'served') _now.of('${k['id']}') == null ? k : {...k, 'status': _now.of('${k['id']}')},
          ];
    final newOnes = kots?.where((k) => k['status'] == 'new').length ?? 0;
    return AskodoxStepScaffold(
      key: const Key('askodoxKitchenSteps'),
      title: askodoxWords(te, 'వంటగది KOT', 'Kitchen (KOT)'),
      more: const [],
      body: _error != null && kots == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : kots == null
              ? const AskodoxPageLoading()
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                    AskodoxStepBigNumber('$newOnes', label: askodoxWords(te, 'కొత్త టికెట్లు', 'New tickets'), size: 44),
                    const SizedBox(height: 10),
                    if (kots.isEmpty)
                      AskodoxStepEmpty(title: askodoxWords(te, 'పెండింగ్ ఆర్డర్లు లేవు', 'No pending tickets'), titleKey: const Key('askodoxKitchenStepsNone'), why: askodoxWords(te, 'టేబుల్ / పార్సెల్ ఆర్డర్ వస్తే ఇక్కడ వంట టికెట్ వస్తుంది.', 'A table or parcel order brings a kitchen ticket here.')),
                    for (final k in kots)
                      AskodoxStepPersonRow(
                        key: Key('askodoxKitchenStepsRow-${k['number']}'),
                        name: 'KOT ${k['number']} · ${k['table_name'] ?? k['kind'] ?? ''}',
                        sub: [
                          _statusName('${k['status']}'),
                          askodoxPosList(k['items']).take(2).map((i) => '${i['name']}').join(', '),
                        ].where((s) => s.isNotEmpty).join(' · '),
                        amount: '${askodoxPosList(k['items']).length}',
                        amountColor: k['status'] == 'ready' ? askodoxStepDone : askodoxStepWarn,
                        onTap: () => unawaited(_tapKot(k)),
                      ),
                  ]),
                ),
    );
  }
}

// ============================================================================ tables
class AskodoxTablesStepsScreen extends ConsumerStatefulWidget {
  const AskodoxTablesStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxTablesStepsScreen> createState() => _TablesStepsState();
}

class _TablesStepsState extends ConsumerState<AskodoxTablesStepsScreen> {
  List<AskodoxJson>? _tables;
  List<AskodoxJson> _others = const []; // takeaway / delivery orders still open
  Object? _error;
  final _tableName = TextEditingController();

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _tableName.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final t = await _repo.tables(widget.businessId);
      List<AskodoxJson> others = _others;
      try {
        others = (await _repo.openOrders(widget.businessId)).where((o) => o['table_id'] == null).toList();
      } catch (_) {}
      if (mounted) {
        setState(() {
          _tables = t;
          _others = others;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && _tables == null) setState(() => _error = e);
    }
  }

  /// A new table by its name (T1, Family 2 ...).
  Future<void> _addTable() async {
    final te = _te;
    _tableName.clear();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(askodoxWords(te, 'కొత్త టేబుల్', 'New table')),
        content: TextField(
          key: const Key('askodoxTablesStepsTableName'),
          controller: _tableName,
          autofocus: true,
          maxLength: 30,
          decoration: InputDecoration(labelText: askodoxWords(te, 'పేరు (T1, Family 2…)', 'Name (T1, Family 2…)'), border: const OutlineInputBorder()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(askodoxWords(te, 'రద్దు', 'Cancel'))),
          FilledButton(key: const Key('askodoxTablesStepsTableSave'), onPressed: () => Navigator.pop(ctx, true), child: Text(askodoxWords(te, 'సేవ్', 'Save'))),
        ],
      ),
    );
    final name = _tableName.text.trim();
    if (ok != true || name.isEmpty || !mounted) return;
    try {
      await _repo.addTable(widget.businessId, name);
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
      return;
    }
    await _load();
  }

  Future<void> _openOrder(AskodoxJson o) async {
    await context.push('/pos/${widget.businessId}/order/${o['id']}');
    if (mounted) await _load();
  }

  Future<void> _open({String? tableId, String kind = 'dine_in'}) async {
    try {
      final order = await _repo.openOrder(widget.businessId, tableId: tableId, kind: kind);
      if (!mounted) return;
      await context.push('/pos/${widget.businessId}/order/${order['id']}');
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    }
    if (mounted) await _load();
  }

  Future<void> _tapTable(AskodoxJson t) async {
    final order = t['order'];
    if (order is Map) {
      await context.push('/pos/${widget.businessId}/order/${order['id']}');
      if (mounted) await _load();
    } else {
      await _open(tableId: '${t['id']}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final tables = _tables;
    final busy = tables?.where((t) => t['order'] is Map).length ?? 0;
    return AskodoxStepScaffold(
      key: const Key('askodoxTablesSteps'),
      title: askodoxWords(te, 'టేబుల్స్', 'Tables'),
      more: [
        AskodoxStepMore('askodoxTablesStepsAddTable', askodoxWords(te, 'టేబుల్ చేర్చు', 'Add a table'), Icons.table_restaurant_outlined,
            () => unawaited(_addTable())),
        AskodoxStepMore('askodoxTablesStepsReservations', askodoxWords(te, 'రిజర్వేషన్లు', 'Reservations'), Icons.event_seat_outlined,
            () => unawaited(askodoxShowShopReservations(context, ref, widget.businessId).then((_) => _load()))),
        AskodoxStepMore('askodoxTablesStepsWatch', askodoxWords(te, 'టేబుల్ వాచ్ (ఎవరు వేచి ఉన్నారు)', 'Table watch (who is waiting)'),
            Icons.visibility_outlined, () => context.push('/pos/${widget.businessId}/tables/watch')),
        AskodoxStepMore('askodoxTablesStepsKitchen', askodoxWords(te, 'వంటగది', 'Kitchen'), Icons.soup_kitchen_outlined,
            () => context.push('/pos/${widget.businessId}/kitchen')),
      ],
      body: _error != null && tables == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : tables == null
              ? const AskodoxPageLoading()
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                    AskodoxStepBigNumber('$busy', label: askodoxWords(te, 'నిండిన టేబుల్స్', 'Busy tables'), size: 44),
                    const SizedBox(height: 12),
                    if (tables.isEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
                        child: Text(askodoxWords(te, 'ఇంకా టేబుల్స్ లేవు.', 'No tables yet.'),
                            key: const Key('askodoxTablesStepsNone'), textAlign: TextAlign.center),
                      ),
                      OutlinedButton.icon(
                        key: const Key('askodoxTablesStepsAddFirst'),
                        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                        onPressed: () => unawaited(_addTable()),
                        icon: const Icon(Icons.table_restaurant_outlined),
                        label: Text(askodoxWords(te, 'టేబుల్ చేర్చు', 'Add a table'), style: const TextStyle(fontWeight: FontWeight.w800)),
                      ),
                    ],
                    Wrap(spacing: 12, runSpacing: 12, children: [
                      for (final t in tables)
                        ConstrainedBox(
                          // Grows when the "KOT not sent" line shows (Telugu letters are tall).
                          constraints: const BoxConstraints.tightFor(width: 150).copyWith(minHeight: 96),
                          child: InkWell(
                            key: Key('askodoxTablesStepsTable-${t['name']}'),
                            borderRadius: BorderRadius.circular(16),
                            onTap: () => unawaited(_tapTable(t)),
                            child: Ink(
                              decoration: BoxDecoration(
                                color: t['order'] is Map ? AskodoxLook.adapt(const Color(0xFFF8ECDA)) : askodoxStepGreenSoft,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: t['order'] is Map ? askodoxStepWarn : askodoxStepGreen),
                              ),
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                Text('${t['name']}', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: askodoxStepInk)),
                                Text(
                                  t['order'] is Map
                                      ? askodoxPaise(askodoxPosInt(askodoxPosMap(t['order'])['estimate_paise']))
                                      : (askodoxWords(te, 'ఖాళీ', 'Available')),
                                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                                ),
                                if (t['order'] is Map && askodoxPosInt(askodoxPosMap(t['order'])['pending']) > 0)
                                  Text(askodoxWords(te, 'KOT పంపాలి', 'KOT not sent'),
                                      key: Key('askodoxTablesStepsKot-${t['name']}'),
                                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: askodoxStepBad)),
                              ]),
                            ),
                          ),
                        ),
                    ]),
                    if (_others.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      Text(askodoxWords(te, 'పార్సెల్ / డెలివరీ — ఇంకా తెరిచి ఉన్నవి', 'Takeaway / delivery — still open'),
                          style: TextStyle(fontWeight: FontWeight.w900, color: askodoxStepMuted)),
                      const SizedBox(height: 6),
                      for (final o in _others)
                        AskodoxStepPersonRow(
                          key: ValueKey('askodoxTablesStepsOrder-${o['id']}'),
                          name: '${o['kind']}' == 'delivery' ? (askodoxWords(te, 'డెలివరీ', 'Delivery')) : (askodoxWords(te, 'పార్సెల్', 'Takeaway')),
                          sub: [
                            te ? askodoxHowMany(askodoxPosInt(o['item_count']), 'ఐటమ్', 'ఐటమ్స్') : askodoxFill('{0} items', [askodoxPosInt(o['item_count'])]),
                            if (askodoxPosInt(o['pending']) > 0) askodoxWords(te, 'KOT పంపాలి', 'KOT not sent'),
                          ].join(' · '),
                          amount: askodoxPaise(askodoxPosInt(o['estimate_paise'])),
                          onTap: () => unawaited(_openOrder(o)),
                        ),
                    ],
                  ]),
                ),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxTablesStepsTakeaway'),
        label: askodoxWords(te, 'పార్సెల్', 'Takeaway'),
        icon: Icons.takeout_dining_outlined,
        onPressed: () => unawaited(_open(kind: 'takeaway')),
      ),
    );
  }
}

// ============================================================================ suppliers & purchases
class AskodoxSuppliersStepsScreen extends ConsumerStatefulWidget {
  const AskodoxSuppliersStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxSuppliersStepsScreen> createState() => _SuppliersStepsState();
}

class _SuppliersStepsState extends ConsumerState<AskodoxSuppliersStepsScreen> {
  List<AskodoxJson>? _list;
  Object? _error;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final l = await _repo.suppliers(widget.businessId);
      if (mounted) {
        setState(() {
          _list = l;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && _list == null) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final list = _list;
    final owed = list?.fold<int>(0, (s, x) => s + askodoxPosInt(x['owed_paise'])) ?? 0;
    return AskodoxStepScaffold(
      key: const Key('askodoxSuppliersSteps'),
      title: askodoxWords(te, 'కొనుగోళ్లు', 'Purchases'),
      more: [
        AskodoxStepMore('askodoxSuppliersStepsOrders', askodoxWords(te, 'కొనుగోలు ఆర్డర్లు', 'Purchase orders'), Icons.assignment_outlined,
            () => context.push('/pos/${widget.businessId}/purchase-orders')),
      ],
      body: _error != null && list == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : list == null
              ? const AskodoxPageLoading()
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                    AskodoxStepBigNumber(askodoxStepRupees(owed), label: askodoxWords(te, 'సప్లయర్లకు ఇవ్వాల్సింది', 'You owe suppliers'), size: 40),
                    const SizedBox(height: 10),
                    // The add-supplier sheet (GSTIN / State kept for purchase GST) lives on the page (old page removed).
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        key: const Key('askodoxPosAddSupplier'),
                        onPressed: () async {
                          final made = await askodoxAddSupplierSheet(context, ref, widget.businessId);
                          if (made != null && mounted) await _load();
                        },
                        icon: const Icon(Icons.person_add_alt),
                        label: Text(askodoxWords(te, 'కొత్త సప్లయర్', 'New supplier')),
                      ),
                    ),
                    if (list.isEmpty)
                      AskodoxStepEmpty(title: askodoxWords(te, 'సప్లయర్లు లేరు', 'No suppliers yet'), titleKey: const Key('askodoxSuppliersStepsNone'), why: askodoxWords(te, 'సరుకు ఇచ్చేవాళ్లను చేర్చితే కొన్న బిల్లు ఫోటో తీస్తే చాలు, స్టాక్ + బాకీ ASKODOX రాస్తుంది. పైన "కొత్త సప్లయర్" నొక్కండి.', 'Add who supplies you; then a bill photo is enough and ASKODOX writes stock and dues. Tap "New supplier" above.')),
                    for (final s in list)
                      AskodoxStepPersonRow(
                        key: Key('askodoxSuppliersStepsRow-${s['id']}'),
                        name: '${s['name']}',
                        sub: '${s['gstin'] ?? (askodoxWords(te, 'GST లేదు', 'no GSTIN'))}',
                        amount: askodoxPosInt(s['owed_paise']) > 0 ? askodoxStepRupees(askodoxPosInt(s['owed_paise'])) : '✓',
                        amountColor: askodoxPosInt(s['owed_paise']) > 0 ? askodoxStepWarn : askodoxStepDone,
                        onTap: () async {
                          await context.push('/pos/${widget.businessId}/suppliers/${s['id']}');
                          if (mounted) await _load();
                        },
                      ),
                  ]),
                ),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxSuppliersStepsNew'),
        label: askodoxWords(te, 'కొనుగోలు బిల్లు', 'Purchase bill'),
        icon: Icons.add_shopping_cart,
        onPressed: () async {
          await context.push('/pos/${widget.businessId}/purchase/new');
          if (mounted) await _load();
        },
      ),
    );
  }
}
