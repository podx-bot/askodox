import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../pos/data/pos_repository.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../core/i18n/how_many.dart';

/// "ASKODOX గమనించింది" for one shop (owner 2026-11-25, automations 3 + 4): items running low grouped by the supplier
/// they were last bought from, and regular customers who have not come for a while. DRAFTS ONLY: a purchase order is
/// made as a draft the owner checks and sends; a customer message opens in WhatsApp for the owner to send himself.
/// Every card has "వద్దు" (not now) and "ఇక చూపించకు" (never again).
final askodoxShopAutomationsProvider = FutureProvider.autoDispose.family<AskodoxJson, String>(
    (ref, shop) => ref.watch(askodoxPosRepositoryProvider).shopAutomations(shop));

/// "2.5" / "3" from milli-units.
String askodoxQtyText(Object? milli) {
  final qty = ((milli as num?) ?? 0) / 1000;
  return qty == qty.roundToDouble() ? '${qty.toInt()}' : qty.toStringAsFixed(qty * 10 == (qty * 10).roundToDouble() ? 1 : 2);
}

/// One order line (owner 2026-12-18, stock loop): what is on the shelf, when it runs out by the shop's own sales
/// speed, and how much to order.
String askodoxStockLineText(AskodoxJson l, bool te) {
  final unit = '${l['unit'] ?? ''}';
  final have = '${askodoxQtyText(l['stock_milli'])} $unit'.trim();
  final order = '${askodoxQtyText(l['qty_milli'])} $unit'.trim();
  final days = l['days_left'];
  final String when;
  if (days is! num) {
    when = '';
  } else if (days <= 0) {
    when = askodoxWords(te, ' · అయిపోయింది', ' · ran out');
  } else if (days < 1.5) {
    when = askodoxWords(te, ' · రేపటికి అయిపోతుంది', ' · runs out by tomorrow');
  } else {
    when = te ? ' · ${days.toInt()} రోజుల్లో అయిపోతుంది' : askodoxFill(' · runs out in {0} days', [days.toInt()]);
  }
  return te ? '${l['name']}: ఉన్నది $have$when · ఆర్డర్ $order' : askodoxFill('{0}: have {1}{2} · order {3}', [l['name'], have, when, order]);
}

/// A fast mover: how much goes a day and how long the shelf lasts.
String askodoxFastText(AskodoxJson f, bool te) {
  final unit = '${f['unit'] ?? ''}';
  final day = '${askodoxQtyText(f['per_day_milli'])} $unit'.trim();
  final days = f['days_left'];
  final last = days is num
      ? (te ? ' · ${days.toInt()} రోజులకు సరిపోతుంది' : askodoxFill(' · lasts {0} days', [days.toInt()]))
      : '';
  return te ? '${f['name']}: రోజుకు $day$last' : askodoxFill('{0}: {1} a day{2}', [f['name'], day, last]);
}

/// An item that did not sell at all in the window: what sits on the shelf and its worth; an offer is only suggested.
String askodoxSlowText(AskodoxJson s, int days, bool te) {
  final unit = '${s['unit'] ?? ''}';
  final have = '${askodoxQtyText(s['stock_milli'])} $unit'.trim();
  final rupees = askodoxPosInt(s['value_paise']) ~/ 100;
  return te
      ? '${s['name']}: $days రోజులుగా ఒక్కటీ అమ్ముడుపోలేదు. $have ఉన్నాయి (₹$rupees). ధర తగ్గించి ఆఫర్ పెట్టొచ్చు.'
      : askodoxFill('{0}: not one sold in {1} days. {2} on the shelf (₹{3}). A lower price could help sell it.', [s['name'], days, have, rupees]);
}

/// The 10-digit number as a WhatsApp link with the draft text; null when the number cannot be dialled.
Uri? askodoxWinbackLink(String phone, String text) {
  final digits = phone.replaceAll(RegExp(r'\D'), '');
  final ten = digits.length >= 10 ? digits.substring(digits.length - 10) : '';
  if (ten.isEmpty) return null;
  return Uri.parse('https://wa.me/91$ten?text=${Uri.encodeComponent(text)}');
}

class AskodoxShopAutomationsScreen extends ConsumerStatefulWidget {
  const AskodoxShopAutomationsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxShopAutomationsScreen> createState() => _AskodoxShopAutomationsScreenState();
}

class _AskodoxShopAutomationsScreenState extends ConsumerState<AskodoxShopAutomationsScreen> {
  final _message = TextEditingController();
  bool _messageSet = false;
  bool _busy = false;

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  void _say(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _putAway(String kind, String card, {required bool forever}) async {
    try {
      await ref.read(askodoxPosRepositoryProvider).automationDismiss(kind, card, forever: forever);
    } catch (_) {}
    ref.invalidate(askodoxShopAutomationsProvider(widget.businessId));
  }

  Future<void> _draft(AskodoxJson group, bool te) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(askodoxPosRepositoryProvider).lowStockDraft(widget.businessId, '${group['supplier_id']}');
      if (!mounted) return;
      _say(askodoxWords(te, 'ఆర్డర్ డ్రాఫ్ట్ సిద్ధం. కొనుగోలు ఆర్డర్లలో చూసి మీరే పంపండి.', 'Order draft is ready. Check it in Purchase orders and send it yourself.'));
      ref.invalidate(askodoxShopAutomationsProvider(widget.businessId));
    } on AskodoxPosException catch (e) {
      if (mounted) _say(e.message(te));
    } catch (_) {
      if (mounted) _say(askodoxWords(te, 'ఇంటర్నెట్ చూసి మళ్ళీ నొక్కండి', 'Check the internet and tap again'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _whatsapp(AskodoxJson person, bool te) async {
    final link = askodoxWinbackLink('${person['phone'] ?? ''}', _message.text.trim());
    final opened = link != null && await launchUrl(link, mode: LaunchMode.externalApplication);
    if (!opened && mounted) _say(askodoxWords(te, 'WhatsApp తెరవలేకపోయాం', 'Could not open WhatsApp'));
  }

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    final state = ref.watch(askodoxShopAutomationsProvider(widget.businessId));
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'ASKODOX గమనించింది', 'ASKODOX noticed'))),
      body: state.when(
        loading: () => const AskodoxPageLoading(),
        error: (e, _) => Center(
            child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(e is AskodoxPosException ? e.message(te) : (askodoxWords(te, 'ఇప్పుడు చూపలేకపోయాం', 'Could not load now')),
              key: const Key('askodoxAutoError'), textAlign: TextAlign.center),
        )),
        data: (data) {
          final low = askodoxPosMap(data['low_stock']);
          final back = askodoxPosMap(data['winback']);
          final suppliers = askodoxPosList(low['suppliers']);
          final loose = askodoxPosList(low['no_supplier']);
          final people = askodoxPosList(back['people']);
          final speed = askodoxPosMap(data['stock_speed']);
          final fast = askodoxPosList(speed['fast']);
          final slow = askodoxPosList(speed['slow']);
          final window = askodoxPosInt(speed['days']);
          if (!_messageSet && back['draft'] is Map) {
            _message.text = '${(back['draft'] as Map)[te ? 'te' : 'en'] ?? ''}';
            _messageSet = true;
          }
          if (suppliers.isEmpty && loose.isEmpty && people.isEmpty && fast.isEmpty && slow.isEmpty) {
            return Center(
                child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(askodoxWords(te, 'ఇప్పుడు చెప్పడానికి ఏమీ లేదు. అన్నీ బాగున్నాయి.', 'Nothing to tell you now. All good.'),
                  key: const Key('askodoxAutoEmpty'), textAlign: TextAlign.center),
            ));
          }
          return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
            if (suppliers.isNotEmpty || loose.isNotEmpty)
              Text(askodoxWords(te, 'స్టాక్ తక్కువ', 'Running low'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            for (final g in suppliers) _supplierCard(g, te),
            if (loose.isNotEmpty)
              Card(
                key: const Key('askodoxAutoNoSupplier'),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(te
                      ? 'ఇవి తక్కువ ఉన్నాయి, కానీ ఎవరి దగ్గర కొన్నారో తెలియదు: '
                          '${loose.map((l) => '${l['name']}').join(', ')}. ఒకసారి కొనుగోలు బిల్లు ఎక్కిస్తే తర్వాత డ్రాఫ్ట్ వస్తుంది.'
                      : askodoxFill('Stock is low, but the supplier is not known yet: {0}. Record one purchase bill and the next order draft will come by itself.', [loose.map((l) => '${l['name']}').join(', ')])),
                ),
              ),
            if (fast.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(askodoxWords(te, 'వేగంగా అమ్ముడవుతున్నవి', 'Selling fast'),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              Card(
                key: const Key('askodoxAutoFast'),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    for (final f in fast)
                      Padding(padding: const EdgeInsets.only(top: 4), child: Text(askodoxFastText(f, te))),
                  ]),
                ),
              ),
            ],
            if (slow.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(askodoxWords(te, 'నెమ్మదిగా అమ్ముడవుతున్నవి', 'Not selling'),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              for (final s in slow) _slowCard(s, window, te),
            ],
            if (people.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                  te
                      ? '${back['days']} రోజులుగా రాని రెగ్యులర్ కస్టమర్లు'
                      : askodoxFill('Regular customers not seen for {0} days', [back['days']]),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              TextField(
                  key: const Key('askodoxWinbackMessage'),
                  controller: _message,
                  maxLines: 3,
                  maxLength: 300,
                  decoration: InputDecoration(
                      border: const OutlineInputBorder(),
                      labelText: askodoxWords(te, 'మెసేజ్ డ్రాఫ్ట్ (మార్చుకోవచ్చు)', 'Message draft (you can change it)'),
                      helperText: askodoxWords(te, 'ASKODOX తనంతట పంపదు. WhatsApp లో తెరుస్తాం, మీరే పంపాలి.', 'ASKODOX never sends it. It opens in WhatsApp for you to send.'))),
              for (final p in people) _personCard(p, te),
            ],
          ]);
        },
      ),
    );
  }

  Widget _supplierCard(AskodoxJson group, bool te) {
    final lines = askodoxPosList(group['lines']);
    return Card(
      key: ValueKey('askodoxAutoSupplier-${group['supplier_id']}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${group['supplier']}', style: const TextStyle(fontWeight: FontWeight.w800)),
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(askodoxStockLineText(l, te)),
            ),
          const SizedBox(height: 8),
          FilledButton(
              key: ValueKey('askodoxAutoDraft-${group['supplier_id']}'),
              onPressed: _busy ? null : () => _draft(group, te),
              child: Text(askodoxWords(te, 'ఆర్డర్ డ్రాఫ్ట్ చేయి (పంపదు)', 'Make an order draft (not sent)'))),
          _putAwayRow('low_stock', '${group['ref']}', te),
        ]),
      ),
    );
  }

  Widget _slowCard(AskodoxJson item, int days, bool te) {
    return Card(
      key: ValueKey('askodoxAutoSlow-${item['product_id']}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(askodoxSlowText(item, days, te)),
          const SizedBox(height: 6),
          FilledButton.tonal(
              key: ValueKey('askodoxAutoSlowPrice-${item['product_id']}'),
              onPressed: () => context.push('/pos/${widget.businessId}/items'),
              child: Text(askodoxWords(te, 'ధర మార్చు', 'Change the price'))),
          _putAwayRow('slow_stock', '${item['ref']}', te),
        ]),
      ),
    );
  }

  Widget _personCard(AskodoxJson person, bool te) {
    return Card(
      key: ValueKey('askodoxAutoPerson-${person['customer_id']}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${person['name']}', style: const TextStyle(fontWeight: FontWeight.w800)),
          Text(te
              ? '${person['days']} రోజులుగా రాలేదు · ముందు ${askodoxHowMany(person['bills'], 'బిల్లు', 'బిల్లులు')}'
              : askodoxFill('Not seen for {0} days · {1} bills before', [person['days'], person['bills']])),
          const SizedBox(height: 6),
          FilledButton.tonalIcon(
              key: ValueKey('askodoxAutoWhatsApp-${person['customer_id']}'),
              onPressed: () => _whatsapp(person, te),
              icon: const Icon(Icons.send_rounded),
              label: Text(askodoxWords(te, 'WhatsApp లో తెరువు', 'Open in WhatsApp'))),
          _putAwayRow('winback', '${person['ref']}', te),
        ]),
      ),
    );
  }

  Widget _putAwayRow(String kind, String card, bool te) => Row(children: [
        TextButton(
            key: ValueKey('askodoxAutoNotNow-$card'),
            onPressed: () => _putAway(kind, card, forever: false),
            child: Text(askodoxWords(te, 'వద్దు', 'Not now'))),
        TextButton(
            key: ValueKey('askodoxAutoNever-$card'),
            onPressed: () => _putAway(kind, card, forever: true),
            child: Text(askodoxWords(te, 'ఇక చూపించకు', 'Do not show again'))),
      ]);
}
