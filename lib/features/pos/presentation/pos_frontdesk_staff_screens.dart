import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import 'courier_sheet.dart';
import '../data/pos_repository.dart';
import '../domain/pos_money.dart';
import '../domain/order_steps.dart' show askodoxClockWords;
import 'pos_common.dart';
import 'pos_frontdesk_screens.dart' show askodoxTableAskIcon;
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../../core/net/shop_changes_watch.dart';
import '../../../core/providers/backend_providers.dart';

/// Front desk, shop side (owner 2026-11-15): ONE orders desk for table / shop-QR / counter / reception orders,
/// the spoken menu, and the QR page. Cooks accept + move the stages, a cashier bills; every rule is the server's.

String _stageLabel(String stage, bool te) => const {
      'placed': ('Waiting', 'కొత్త'),
      'accepted': ('Accepted', 'అంగీకరించారు'),
      'preparing': ('Preparing', 'తయారవుతోంది'),
      'ready': ('Ready', 'సిద్ధం'),
      'packed': ('Packed', 'ప్యాక్'),
      'served': ('Served', 'వడ్డించారు'),
      'handed': ('Handed over', 'అందజేశారు'),
      'out_for_delivery': ('On the way', 'డెలివరీకి వెళ్ళింది'),
      'delivered': ('Delivered', 'డెలివరీ అయింది'),
      'done': ('Done', 'పూర్తి'),
      'rejected': ('Rejected', 'వద్దన్నారు'),
      'cancelled': ('Cancelled', 'రద్దు'),
    }[stage]
        ?.let((p) => te ? p.$2 : p.$1) ??
    stage;

extension _Let<T> on T {
  R let<R>(R Function(T) f) => f(this);
}

// =============================================================== orders desk
class AskodoxDeskOrdersScreen extends ConsumerStatefulWidget {
  const AskodoxDeskOrdersScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxDeskOrdersScreen> createState() => _AskodoxDeskOrdersScreenState();
}

class _AskodoxDeskOrdersScreenState extends ConsumerState<AskodoxDeskOrdersScreen> {
  static const _lanes = ['new', 'kitchen', 'ready', 'delivery', 'done'];
  String _lane = 'new';
  AskodoxJson? _data;
  Object? _error;
  Timer? _timer;
  late final AskodoxShopWatch _watch;
  bool _busy = false;
  List<AskodoxJson> _asks = const [];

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
    _timer = Timer.periodic(const Duration(seconds: 6), (_) {
      if (_watch.pollDue()) unawaited(_load());
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _watch.stop();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final d = await ref.read(askodoxPosRepositoryProvider).deskOrders(widget.businessId, lane: _lane);
      if (mounted) {
        setState(() {
          _data = d;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && _data == null) setState(() => _error = e);
    }
    try {
      final r = await ref.read(askodoxPosRepositoryProvider).deskRequests(widget.businessId);
      if (mounted) setState(() => _asks = askodoxPosList(r['requests']));
    } catch (_) {}
  }

  /// Table requests (water / extra gravy / onions / bill / call): the waiter's list, one tap = done.
  Future<void> _openAsks() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => StatefulBuilder(
        builder: (context, setLocal) {
          final te = askodoxPosTe(context);
          return SafeArea(
            child: ListView(key: const Key('askodoxDeskRequests'), shrinkWrap: true, padding: const EdgeInsets.all(14), children: [
              Text(te ? 'టేబుల్ అభ్యర్థనలు' : 'Table requests', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              if (_asks.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text(te ? 'ఏమీ లేవు ✓' : 'Nothing waiting ✓')),
              // Owner 2026-11-17: a big card per request (table, what, how long ago) and one "Brought it ✓" tap.
              for (final r in _asks)
                Container(
                  key: Key('askodoxDeskRequest-${r['id']}'),
                  margin: const EdgeInsets.only(top: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF7ECDA),
                    border: Border.all(color: const Color(0xFF9C6811)),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(children: [
                    Icon(askodoxTableAskIcon('${r['kind']}'), size: 30, color: const Color(0xFFC15315)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('${r['table_name'] ?? ''}'.isEmpty ? (te ? 'టేబుల్' : 'Table') : '${r['table_name']}',
                            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                        Text('${'${r['text']}'.isNotEmpty ? r['text'] : r['label']}${askodoxPosInt(r['qty']) > 1 ? ' × ${r['qty']}' : ''}',
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                        Text(askodoxClockWords(r['created_at'], te), style: const TextStyle(fontSize: 12, color: Color(0xFF54402D))),
                      ]),
                    ),
                    FilledButton(
                      key: Key('askodoxDeskRequestDone-${r['id']}'),
                      style: FilledButton.styleFrom(backgroundColor: const Color(0xFF2B8251), minimumSize: const Size(0, 48)),
                      onPressed: () async {
                        try {
                          final out = await ref.read(askodoxPosRepositoryProvider).deskRequestDone(widget.businessId, '${r['id']}');
                          if (mounted) setState(() => _asks = askodoxPosList(out['requests']));
                          setLocal(() {});
                        } on AskodoxPosException catch (e) {
                          if (mounted) askodoxPosSnack(this.context, e.message(te));
                        }
                      },
                      child: Text(te ? 'తెచ్చాను ✓' : 'Brought it ✓'),
                    ),
                  ]),
                ),
            ]),
          );
        },
      ),
    );
  }

  Future<void> _run(Future<Object?> Function() action) async {
    final te = askodoxPosTe(context);
    setState(() => _busy = true);
    try {
      await action();
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _accept(AskodoxJson order) async {
    final te = askodoxPosTe(context);
    final items = askodoxPosList(order['items']);
    final decisions = <String, bool>{for (final i in items) '${i['product_id']}': true};
    final go = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text(te ? 'ఏవి ఉన్నాయి?' : 'What is available?'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final i in items)
              SwitchListTile(
                key: Key('askodoxDeskAvail-${i['product_id']}'),
                contentPadding: EdgeInsets.zero,
                value: decisions['${i['product_id']}'] ?? true,
                onChanged: (v) => setLocal(() => decisions['${i['product_id']}'] = v),
                title: Text('${i['name']} × ${(i['qty'] as num).round()}'),
              ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: Text(te ? 'వద్దు' : 'Back')),
            FilledButton(
                key: const Key('askodoxDeskAcceptGo'),
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: Text(te ? 'అంగీకరించు' : 'Accept')),
          ],
        ),
      ),
    );
    if (go == true) {
      await _run(() => ref.read(askodoxPosRepositoryProvider).deskConfirm(widget.businessId, '${order['id']}', decisions));
    }
  }

  Future<void> _reject(AskodoxJson order) async {
    final te = askodoxPosTe(context);
    final reason = TextEditingController();
    final go = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(te ? 'ఎందుకు వద్దు?' : 'Why not?'),
        content: TextField(controller: reason, decoration: InputDecoration(hintText: te ? 'కారణం (కస్టమర్‌కి కనిపిస్తుంది)' : 'Reason (the customer sees it)')),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: Text(te ? 'వెనక్కి' : 'Back')),
          FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: Text(te ? 'తిరస్కరించు' : 'Reject')),
        ],
      ),
    );
    final text = reason.text.trim();
    reason.dispose();
    if (go == true) await _run(() => ref.read(askodoxPosRepositoryProvider).deskReject(widget.businessId, '${order['id']}', text));
  }

  /// Pick the staff PERSON an order goes to (they get the alert on their own phone). Returns {id, label} or null.
  /// An empty staff list falls back to the typed name.
  Future<AskodoxJson?> _pickPerson(AskodoxJson order, {String? onlyRole}) async {
    final te = askodoxPosTe(context);
    List<AskodoxJson> people = const [];
    try {
      people = await ref.read(askodoxPosRepositoryProvider).deskPeople(widget.businessId);
    } on AskodoxPosException {
      people = const [];
    }
    if (!mounted) return null;
    if (onlyRole != null) {
      final narrowed = people.where((p) => p['role'] == onlyRole).toList();
      if (narrowed.isNotEmpty) people = narrowed;
    }
    final typed = TextEditingController(text: '${order['assignee'] ?? ''}');
    final picked = await showDialog<AskodoxJson?>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(te ? 'ఎవరికి అసైన్ చేయాలి?' : 'Assign to whom?'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final p in people)
              ListTile(
                key: Key('askodoxDeskPerson-${p['id']}'),
                contentPadding: EdgeInsets.zero,
                title: Text('${p['you'] == true ? (te ? 'నేను' : 'Me') : p['label']}'),
                subtitle: Text('${p['role']}'),
                selected: order['assignee_user'] == p['id'],
                onTap: () => Navigator.of(dialogContext).pop({'id': '${p['id']}', 'label': '${p['label']}'}),
              ),
            TextField(key: const Key('askodoxDeskAssignee'), controller: typed, decoration: InputDecoration(labelText: te ? 'లేదా పేరు రాయండి' : 'Or type a name')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: Text(te ? 'వెనక్కి' : 'Back')),
          FilledButton(
              key: const Key('askodoxDeskAssignTyped'),
              onPressed: () => Navigator.of(dialogContext).pop({'id': '', 'label': typed.text.trim()}),
              child: Text(te ? 'సరే' : 'OK')),
        ],
      ),
    );
    typed.dispose();
    return picked;
  }

  Future<void> _assign(AskodoxJson order) async {
    final who = await _pickPerson(order);
    if (who == null) return;
    await _run(() => ref.read(askodoxPosRepositoryProvider).deskAssign(widget.businessId, '${order['id']}', '${who['label']}', userId: '${who['id']}'));
  }

  Future<void> _advance(AskodoxJson order, String stage) async {
    var who = '';
    var whoId = '';
    var courier = '';
    var awb = '';
    if (stage == 'out_for_delivery' && '${order['assignee'] ?? ''}'.isEmpty) {
      final te = askodoxPosTe(context);
      // Owner 2026-12-04: a person takes it, or it goes by courier with its AWB number.
      final byCourier = await showDialog<bool>(
        context: context,
        builder: (ctx) => SimpleDialog(title: Text(te ? 'ఎలా పంపుతున్నారు?' : 'How does it go?'), children: [
          SimpleDialogOption(
              key: const Key('askodoxDeskSendPerson'),
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(te ? 'డెలివరీ వ్యక్తి' : 'A delivery person')),
          SimpleDialogOption(
              key: const Key('askodoxDeskSendCourier'),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(te ? 'కొరియర్ (AWB నంబర్‌తో)' : 'Courier (with the AWB number)')),
        ]),
      );
      if (byCourier == null || !mounted) return;
      if (byCourier) {
        final sent = await askodoxAskCourier(context, te: te);
        if (sent == null) return;
        (courier, awb) = sent;
      } else {
        final picked = await _pickPerson(order, onlyRole: 'delivery');
        if (picked == null || '${picked['label']}'.isEmpty) return;
        who = '${picked['label']}';
        whoId = '${picked['id']}';
      }
    }
    await _run(() => ref.read(askodoxPosRepositoryProvider).deskAdvance(widget.businessId, '${order['id']}', stage,
        assignee: who, assigneeUser: whoId, courier: courier, awb: awb));
  }

  Future<void> _bill(AskodoxJson order) async {
    final te = askodoxPosTe(context);
    final estimate = askodoxPosInt(order['estimate_paise']);
    var method = 'cash';
    final paid = TextEditingController(text: (estimate / 100).toStringAsFixed(estimate % 100 == 0 ? 0 : 2));
    final go = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text(te ? 'బిల్లు చేయండి' : 'Make the bill'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(order['gst'] == true ? (te ? 'GST బిల్లులో కలుస్తుంది.' : 'GST is added on the bill.') : (te ? 'GST లేని బిల్లు.' : 'Bill without GST.')),
            const SizedBox(height: 8),
            TextField(
                key: const Key('askodoxDeskBillPaid'),
                controller: paid,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: te ? 'ఇప్పటి వరకు కట్టినది ₹ (0 = కట్టలేదు)' : 'Paid so far ₹ (0 = not paid)')),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: [
                ButtonSegment(value: 'cash', label: Text(te ? 'క్యాష్' : 'Cash')),
                ButtonSegment(value: 'upi', label: const Text('UPI')),
                ButtonSegment(value: 'card', label: Text(te ? 'కార్డ్' : 'Card')),
              ],
              selected: {method},
              onSelectionChanged: (s) => setLocal(() => method = s.first),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: Text(te ? 'వెనక్కి' : 'Back')),
            FilledButton(key: const Key('askodoxDeskBillGo'), onPressed: () => Navigator.of(dialogContext).pop(true), child: Text(te ? 'బిల్లు' : 'Bill')),
          ],
        ),
      ),
    );
    final amount = askodoxParsePaise(paid.text) ?? 0;
    paid.dispose();
    if (go != true) return;
    await _run(() => ref.read(askodoxPosRepositoryProvider).deskBill(
          widget.businessId,
          '${order['id']}',
          amount > 0 ? [{'method': method, 'amount_paise': amount}] : const [],
        ));
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final counts = askodoxPosMap(_data?['counts']);
    final orders = askodoxPosList(_data?['orders']);
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(te ? 'ఆర్డర్స్ డెస్క్' : 'Orders desk'), actions: [
        IconButton(
            key: const Key('askodoxDeskMenuBtn'),
            tooltip: te ? 'మెనూ' : 'Menu',
            icon: const Icon(Icons.restaurant_menu),
            onPressed: () => context.push('/desk/${widget.businessId}/menu')),
        IconButton(
            key: const Key('askodoxDeskSalesBtn'),
            tooltip: te ? 'అమ్మకాలు' : 'Sales',
            icon: const Icon(Icons.insights_outlined),
            onPressed: () => context.push('/desk/${widget.businessId}/sales')),
        IconButton(
            key: const Key('askodoxDeskSettingsBtn'),
            tooltip: te ? 'ఆర్డర్ అలర్ట్స్ & సిబ్బంది' : 'Order alerts & staff',
            icon: const Icon(Icons.tune),
            onPressed: () => context.push('/desk/${widget.businessId}/settings')),
        IconButton(
            key: const Key('askodoxDeskQrBtn'),
            tooltip: 'QR',
            icon: const Icon(Icons.qr_code_2),
            onPressed: () => context.push('/desk/${widget.businessId}/qr')),
      ]),
      body: Column(children: [
        if (_asks.isNotEmpty)
          Material(
            color: Theme.of(context).colorScheme.tertiaryContainer,
            child: ListTile(
              key: const Key('askodoxDeskRequestsBanner'),
              dense: true,
              leading: const Icon(Icons.notifications_active),
              title: Text(te ? '${_asks.length} టేబుల్ అభ్యర్థనలు వేచి ఉన్నాయి' : '${_asks.length} table requests waiting',
                  style: const TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text(_asks.take(3).map((r) => '${r['table_name'] ?? ''} ${'${r['text']}'.isNotEmpty ? r['text'] : r['label']}').join(' · '),
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: const Icon(Icons.chevron_right),
              onTap: _openAsks,
            ),
          ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(children: [
            for (final lane in _lanes)
              Padding(
                padding: const EdgeInsets.all(4),
                child: ChoiceChip(
                  key: Key('askodoxDeskLane-$lane'),
                  selected: _lane == lane,
                  label: Text('${const {
                    'new': ('New', 'కొత్త'),
                    'kitchen': ('Kitchen', 'వంటగది'),
                    'ready': ('Ready', 'సిద్ధం'),
                    'delivery': ('Delivery', 'డెలివరీ'),
                    'done': ('Done', 'పూర్తి'),
                  }[lane]!.let((p) => te ? p.$2 : p.$1)} ${counts[lane] ?? 0}'),
                  onSelected: (_) {
                    setState(() => _lane = lane);
                    unawaited(_load());
                  },
                ),
              ),
          ]),
        ),
        Expanded(
          child: _error != null
              ? AskodoxPosError(error: _error!, onRetry: _load)
              : _data == null
                  ? const Center(child: CircularProgressIndicator())
                  : orders.isEmpty
                      ? Center(child: Text(te ? 'ఇక్కడ ఆర్డర్లు లేవు.' : 'No orders here.'))
                      : RefreshIndicator(
                          onRefresh: _load,
                          child: ListView(padding: const EdgeInsets.all(10), children: [for (final o in orders) _card(o, te)])),
        ),
      ]),
    );
  }

  Widget _card(AskodoxJson o, bool te) {
    final stage = '${o['stage']}';
    final next = o['next_stage'] as String?;
    final closed = ['done', 'rejected', 'cancelled'].contains(stage);
    final billed = o['invoice'] is Map;
    final isDelivery = o['kind'] == 'delivery';
    return Card(
      key: Key('askodoxDeskOrder-${o['id']}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
                child: Text(
                    '${o['table_name'] != null ? (te ? 'టేబుల్ ${o['table_name']}' : 'Table ${o['table_name']}') : {'dine_in': te ? 'టేబుల్' : 'Dine in', 'takeaway': te ? 'పార్సిల్' : 'Takeaway', 'delivery': te ? 'డెలివరీ' : 'Delivery'}[o['kind']]}'
                    '${'${o['customer_name']}'.isEmpty ? '' : ' · ${o['customer_name']}'}'
                    // Owner 2026-11-23: an order from the public shop link (askodox.com/s/...) -- phone not OTP-checked.
                    '${o['source'] == 'shop_link' ? (te ? ' · 🔗 లింక్' : ' · 🔗 Link') : ''}',
                    style: const TextStyle(fontWeight: FontWeight.w800))),
            Chip(label: Text(_stageLabel(stage, te))),
          ]),
          if (o['escalated'] == true) Text(te ? '⚠ 1 నిమిషం దాటింది — ఓనర్‌కి చెప్పాం' : '⚠ Waiting over a minute — the owner was told', style: const TextStyle(color: Colors.deepOrange)),
          for (final i in askodoxPosList(o['items']))
            Text('${i['name']} × ${(i['qty'] as num).round()}${'${i['note']}'.isEmpty ? '' : ' (${i['note']})'}',
                style: TextStyle(decoration: i['status'] == 'unavailable' ? TextDecoration.lineThrough : null)),
          if ('${o['notes']}'.isNotEmpty) Text('📝 ${o['notes']}'),
          Text(askodoxPaise(askodoxPosInt(o['estimate_paise'])), style: const TextStyle(fontWeight: FontWeight.w700)),
          // Owner 2026-11-18: the customer's own choice -- cash at the counter / table, or online to the shop's UPI.
          if (o['pay_choice'] == 'cash' || o['pay_choice'] == 'online')
            Text(
                o['pay_choice'] == 'cash' ? (te ? '💵 క్యాష్ కడతారు' : '💵 Will pay cash') : (te ? '📱 ఆన్‌లైన్ (UPI) కడతారు' : '📱 Will pay online (UPI)'),
                key: ValueKey('askodoxDeskPayChoice-${o['id']}'),
                style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF29843E))),
          if (isDelivery) ...[
            Text('${o['address']}${'${o['landmark']}'.isEmpty ? '' : ' · ${o['landmark']}'}'),
            if ('${o['maps_url']}'.isNotEmpty)
              TextButton.icon(
                  key: Key('askodoxDeskMap-${o['id']}'),
                  onPressed: () => launchUrl(Uri.parse('${o['maps_url']}'), mode: LaunchMode.externalApplication),
                  icon: const Icon(Icons.map_outlined),
                  label: Text(te ? 'మ్యాప్‌లో చూడండి' : 'Open in Maps')),
            if ('${o['customer_phone'] ?? ''}'.isNotEmpty)
              TextButton.icon(
                  onPressed: () => launchUrl(Uri.parse('tel:${o['customer_phone']}')),
                  icon: const Icon(Icons.call),
                  label: Text('${o['customer_phone']}')),
          ],
          if (billed) Text('${te ? 'బిల్లు' : 'Bill'} ${(o['invoice'] as Map)['number']} · ${te ? 'బాకీ' : 'Balance'} ${askodoxPaise(askodoxPosInt((o['invoice'] as Map)['balance_paise']))}'),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 4, children: [
            if (stage == 'placed') ...[
              FilledButton(key: Key('askodoxDeskAccept-${o['id']}'), onPressed: _busy ? null : () => _accept(o), child: Text(te ? 'అంగీకరించు' : 'Accept')),
              OutlinedButton(onPressed: _busy ? null : () => _reject(o), child: Text(te ? 'వద్దు' : 'Reject')),
            ] else if (!closed && next != null && !(next == 'done' && !billed))
              FilledButton(
                  key: Key('askodoxDeskNext-${o['id']}'),
                  onPressed: _busy ? null : () => _advance(o, next),
                  child: Text('→ ${_stageLabel(next, te)}')),
            if (!closed && stage != 'placed')
              OutlinedButton.icon(
                  key: Key('askodoxDeskAssign-${o['id']}'),
                  onPressed: _busy ? null : () => _assign(o),
                  icon: const Icon(Icons.person_outline, size: 18),
                  label: Text('${'${o['assignee'] ?? ''}'.isEmpty ? (te ? 'అసైన్' : 'Assign') : o['assignee']}')),
            if (!closed && stage != 'placed' && !billed)
              OutlinedButton(key: Key('askodoxDeskBill-${o['id']}'), onPressed: _busy ? null : () => _bill(o), child: Text(te ? 'బిల్లు' : 'Bill')),
          ]),
        ]),
      ),
    );
  }
}

/// A shared pack photo (`p:<id>` / `m:<barcode>`) fetched once and kept for the screen's life.
class AskodoxMasterThumb extends ConsumerStatefulWidget {
  const AskodoxMasterThumb({super.key, required this.photoRef});
  final String photoRef;

  @override
  ConsumerState<AskodoxMasterThumb> createState() => _AskodoxMasterThumbState();
}

final Map<String, Future<Uint8List?>> _askodoxMasterPhotos = {};

class _AskodoxMasterThumbState extends ConsumerState<AskodoxMasterThumb> {
  late final Future<Uint8List?> _bytes = _askodoxMasterPhotos.putIfAbsent(widget.photoRef, () async {
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).masterPhoto(widget.photoRef);
      final data = '${out['image_base64'] ?? ''}';
      return data.isEmpty ? null : base64Decode(data);
    } catch (_) {
      return null;
    }
  });

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 44,
        height: 44,
        child: FutureBuilder<Uint8List?>(
          future: _bytes,
          builder: (context, snap) => snap.data == null
              ? const Icon(Icons.inventory_2_outlined, color: Color(0xFFFBEAD2))
              : ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.memory(snap.data!, width: 44, height: 44, fit: BoxFit.cover)),
        ),
      );
}
