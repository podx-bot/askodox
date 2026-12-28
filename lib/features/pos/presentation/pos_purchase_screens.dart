import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/pos_repository.dart';
import '../domain/pos_money.dart';
import 'pos_common.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../../core/i18n/app_words.dart';

/// New purchase order dialog (the 3-step purchase orders page). True when an order was saved.
Future<bool> askodoxCreatePurchaseOrder(BuildContext context, WidgetRef ref, String businessId) async {
  final te = askodoxPosTe(context);
  final repo = ref.read(askodoxPosRepositoryProvider);
  List<AskodoxJson> suppliers;
  List<AskodoxJson> products;
  try {
    suppliers = await repo.suppliers(businessId);
    products = await repo.products(businessId);
  } on AskodoxPosException catch (e) {
    if (context.mounted) askodoxPosSnack(context, e.message(te));
    return false;
  }
  if (!context.mounted) return false;
  if (suppliers.isEmpty || products.isEmpty) {
    askodoxPosSnack(context, askodoxWords(te, 'ముందు సప్లయర్, సరుకులు జోడించండి.', 'Add a supplier and items first.'));
    return false;
  }
  String supplierId = '${suppliers.first['id']}';
  final lines = <(AskodoxJson, TextEditingController, String?)>[];
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: Text(askodoxWords(te, 'కొత్త కొనుగోలు ఆర్డర్', 'New purchase order')),
        content: SizedBox(
          width: 380,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<String>(
                initialValue: supplierId,
                isExpanded: true,
                items: [for (final s in suppliers) DropdownMenuItem(value: '${s['id']}', child: Text('${s['name']}'))],
                onChanged: (v) => setLocal(() => supplierId = v ?? supplierId),
              ),
              for (var i = 0; i < lines.length; i++)
                Row(children: [
                  Expanded(child: Text('${lines[i].$1['name']}')),
                  SizedBox(width: 90, child: AskodoxPosField(controller: lines[i].$2, number: true, label: lines[i].$3 ?? '${lines[i].$1['unit']}')),
                ]),
              DropdownButton<String>(
                key: const Key('askodoxPosPoAddItem'),
                hint: Text(askodoxWords(te, 'సరుకు జోడించు', 'Add item')),
                isExpanded: true,
                items: [
                  for (final p in products) ...[
                    DropdownMenuItem(value: '${p['id']}|', child: Text('${p['name']} (${p['unit']})')),
                    for (final k in askodoxPosList(p['packs']))
                      DropdownMenuItem(value: '${p['id']}|${k['name']}', child: Text('${p['name']} (${k['name']})')),
                  ],
                ],
                onChanged: (v) {
                  if (v == null) return;
                  final parts = v.split('|');
                  final product = products.firstWhere((p) => p['id'] == parts[0]);
                  setLocal(() => lines.add((product, TextEditingController(text: '1'), parts[1].isEmpty ? null : parts[1])));
                },
              ),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(askodoxWords(te, 'రద్దు', 'Cancel'))),
          FilledButton(key: const Key('askodoxPosPoSave'), onPressed: () => Navigator.pop(ctx, true), child: Text(askodoxWords(te, 'సేవ్', 'Save'))),
        ],
      ),
    ),
  );
  if (ok != true || lines.isEmpty || !context.mounted) return false;
  try {
    await repo.createPurchaseOrder(businessId, {
      'supplier_id': supplierId,
      'lines': [
        for (final l in lines)
          if ((askodoxParseMilli(l.$2.text) ?? 0) > 0)
            {'product_id': l.$1['id'], 'qty_milli': askodoxParseMilli(l.$2.text), if (l.$3 != null) 'pack': l.$3},
      ],
    });
    return true;
  } on AskodoxPosException catch (e) {
    if (context.mounted) askodoxPosSnack(context, e.message(te));
    return false;
  }
}

class AskodoxPosPurchaseOrderScreen extends ConsumerStatefulWidget {
  const AskodoxPosPurchaseOrderScreen({super.key, required this.businessId, required this.poId});
  final String businessId;
  final String poId;

  @override
  ConsumerState<AskodoxPosPurchaseOrderScreen> createState() => _AskodoxPosPurchaseOrderScreenState();
}

class _AskodoxPosPurchaseOrderScreenState extends ConsumerState<AskodoxPosPurchaseOrderScreen> {
  late Future<AskodoxJson> _po;

  @override
  void initState() {
    super.initState();
    _po = ref.read(askodoxPosRepositoryProvider).purchaseOrder(widget.businessId, widget.poId);
  }

  Future<void> _status(String status) async {
    final te = askodoxPosTe(context);
    try {
      final po = await ref.read(askodoxPosRepositoryProvider).setPurchaseOrderStatus(widget.businessId, widget.poId, status);
      if (mounted) setState(() => _po = Future.value(po));
      if (status == 'sent') {
        try {
          await const MethodChannel('com.askodox.app/device')
              .invokeMethod<bool>('shareText', <String, Object?>{'text': '${po['text']}', 'title': '${po['number']}'});
        } catch (_) {}
      }
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  Future<void> _receive(AskodoxJson po) async {
    final te = askodoxPosTe(context);
    final billNo = TextEditingController();
    final open = [for (final l in askodoxPosList(po['lines'])) if (askodoxPosInt(l['received_milli']) < askodoxPosInt(l['qty_milli'])) l];
    final qty = {for (final l in open) l['line_no']: TextEditingController(text: askodoxQty(askodoxPosInt(l['qty_milli']) - askodoxPosInt(l['received_milli']), ''))};
    final cost = {for (final l in open) l['line_no']: TextEditingController(text: l['cost_paise'] == null ? '' : askodoxPaise(askodoxPosInt(l['cost_paise']), symbol: false).replaceAll(',', ''))};
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(askodoxWords(te, 'సరుకు వచ్చింది — బిల్లు నమోదు', 'Goods arrived — record the bill')),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            AskodoxPosField(controller: billNo, label: askodoxWords(te, 'సప్లయర్ బిల్లు నంబర్', 'Supplier bill number')),
            for (final l in open)
              Row(children: [
                Expanded(child: Text('${l['name']} (${l['unit']})')),
                SizedBox(width: 70, child: AskodoxPosField(controller: qty[l['line_no']]!, number: true, label: askodoxWords(te, 'వచ్చింది', 'Got'))),
                const SizedBox(width: 6),
                SizedBox(width: 90, child: AskodoxPosField(controller: cost[l['line_no']]!, number: true, label: askodoxWords(te, 'ధర (GST ముందు)', 'Cost before GST'))),
              ]),
            Text(askodoxWords(te, 'బ్యాచ్ / సీరియల్ ఉన్న సరుకులకు కొనుగోలు బిల్లు స్క్రీన్ వాడండి.', 'For batch / serial items use the purchase bill screen.'),
                style: const TextStyle(fontSize: 11.5)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(askodoxWords(te, 'రద్దు', 'Cancel'))),
          FilledButton(key: const Key('askodoxPosPoReceiveOk'), onPressed: () => Navigator.pop(ctx, true), child: Text(askodoxWords(te, 'నమోదు', 'Record'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).receivePurchaseOrder(widget.businessId, widget.poId, {
        'client_txn_id': askodoxNewTxnId(),
        'supplier_bill_no': billNo.text.trim(),
        'lines': [
          for (final l in open)
            if ((askodoxParseMilli(qty[l['line_no']]!.text) ?? 0) > 0)
              {
                'line_no': l['line_no'],
                'qty_milli': askodoxParseMilli(qty[l['line_no']]!.text),
                if (askodoxParsePaise(cost[l['line_no']]!.text) != null) 'cost_paise': askodoxParsePaise(cost[l['line_no']]!.text),
              },
        ],
      });
      if (mounted) setState(() => _po = Future.value(askodoxPosMap(out['order'])));
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(askodoxWords(te, 'కొనుగోలు ఆర్డర్', 'Purchase order'))),
      body: FutureBuilder<AskodoxJson>(
        future: _po,
        builder: (context, snap) {
          if (snap.hasError) return AskodoxPosError(error: snap.error!);
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final po = snap.data!;
          final status = '${po['status']}';
          return ListView(key: const Key('askodoxPosPurchaseOrder'), padding: const EdgeInsets.all(12), children: [
            Text('${po['number']} · ${po['supplier_name']}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            Text('${askodoxWords(te, 'స్థితి', 'Status')}: $status'),
            for (final l in askodoxPosList(po['lines']))
              ListTile(
                dense: true,
                title: Text('${l['name']}'),
                trailing: Text('${askodoxQty(askodoxPosInt(l['received_milli']), '')} / ${askodoxQty(askodoxPosInt(l['qty_milli']), '${l['unit']}')}'),
              ),
            for (final b in askodoxPosList(po['bills'])) Text('${askodoxWords(te, 'బిల్లు', 'Bill')} ${b['supplier_bill_no']} · ${b['bill_date']}'),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              if (status == 'draft')
                FilledButton.icon(
                    key: const Key('askodoxPosPoSend'),
                    onPressed: () => _status('sent'),
                    icon: const Icon(Icons.send),
                    label: Text(askodoxWords(te, 'సప్లయర్‌కి పంపు', 'Send to supplier'))),
              if (status == 'draft' || status == 'sent' || status == 'partially_received')
                OutlinedButton(key: const Key('askodoxPosPoReceive'), onPressed: () => _receive(po), child: Text(askodoxWords(te, 'సరుకు వచ్చింది', 'Goods arrived'))),
              if (status == 'draft' || status == 'sent' || status == 'partially_received')
                TextButton(onPressed: () => _status('cancelled'), child: Text(askodoxWords(te, 'రద్దు', 'Cancel order'))),
            ]),
          ]);
        },
      ),
    );
  }
}


/// Warranty / theft check: where a serial or IMEI appears in this shop's records.
Future<void> askodoxSerialLookup(BuildContext context, WidgetRef ref, String businessId) async {
  final te = askodoxPosTe(context);
  final c = TextEditingController();
  final query = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(askodoxWords(te, 'సీరియల్ / IMEI', 'Serial / IMEI')),
      content: AskodoxPosField(controller: c, label: askodoxWords(te, 'నంబర్', 'Number'), maxLength: 40),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(askodoxWords(te, 'రద్దు', 'Cancel'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: Text(askodoxWords(te, 'వెతుకు', 'Find'))),
      ],
    ),
  );
  if (query == null || query.isEmpty || !context.mounted) return;
  String text;
  try {
    final r = await ref.read(askodoxPosRepositoryProvider).serialLookup(businessId, query);
    text = [
      for (final rec in askodoxPosList(r['records']))
        '${rec['name']}: ${rec['status']}${rec['invoice'] is Map ? ' · ${askodoxPosMap(rec['invoice'])['number']} (${askodoxPosMap(rec['invoice'])['date']})' : ''}',
    ].join('\n');
  } on AskodoxPosException catch (e) {
    text = e.message(te);
  }
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const Key('askodoxPosSerialResult'),
      title: Text(query),
      content: Text(text),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
    ),
  );
}
