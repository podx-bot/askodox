import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/pos_repository.dart';
import '../domain/pos_money.dart';
import 'pos_common.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';

const askodoxDeskSteps = <(String, String, String)>[
  ('new', 'New order → who is told', 'కొత్త ఆర్డర్ → ఎవరికి'),
  ('kitchen', 'Kitchen (after accepted)', 'వంటగది (అంగీకరించాక)'),
  ('ready', 'Ready to serve / pick up', 'సిద్ధం (వడ్డించడం / ఇవ్వడం)'),
  ('delivery', 'Ready for delivery', 'డెలివరీకి సిద్ధం'),
];

const askodoxDeskStaffRoles = ['manager', 'cashier', 'kitchen', 'waiter', 'delivery'];

/// Today / this week / this month: bills, sales, how it was paid, dues, best sellers and the latest bills.
class AskodoxDeskSalesScreen extends ConsumerStatefulWidget {
  const AskodoxDeskSalesScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxDeskSalesScreen> createState() => _AskodoxDeskSalesScreenState();
}

class _AskodoxDeskSalesScreenState extends ConsumerState<AskodoxDeskSalesScreen> {
  String _period = 'day';
  AskodoxJson? _data;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final d = await ref.read(askodoxPosRepositoryProvider).shopSales(widget.businessId, period: _period);
      if (mounted) {
        setState(() {
          _data = d;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  String _method(String m, bool te) => switch (m) {
        'cash' => te ? 'క్యాష్' : 'Cash',
        'upi' => 'UPI',
        'card' => te ? 'కార్డ్' : 'Card',
        'bank_transfer' => te ? 'బ్యాంక్' : 'Bank',
        'advance' => te ? 'అడ్వాన్స్' : 'Advance',
        _ => m,
      };

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final d = _data;
    final days = askodoxPosList(d?['days']);
    final maxDay = days.fold<int>(1, (m, x) => askodoxPosInt(x['sales_paise']) > m ? askodoxPosInt(x['sales_paise']) : m);
    return Scaffold(
      appBar: AskodoxAppBar(title: Text(te ? 'అమ్మకాలు' : 'Sales')),
      body: _error != null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : ListView(key: const Key('askodoxDeskSales'), padding: const EdgeInsets.all(14), children: [
              SegmentedButton<String>(
                key: const Key('askodoxDeskSalesPeriod'),
                segments: [
                  ButtonSegment(value: 'day', label: Text(te ? 'ఈరోజు' : 'Today')),
                  ButtonSegment(value: 'week', label: Text(te ? 'ఈ వారం' : 'This week')),
                  ButtonSegment(value: 'month', label: Text(te ? 'ఈ నెల' : 'This month')),
                ],
                selected: {_period},
                onSelectionChanged: (v) {
                  setState(() {
                    _period = v.first;
                    _data = null;
                  });
                  unawaited(_load());
                },
              ),
              const SizedBox(height: 12),
              if (d == null)
                const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
              else ...[
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(askodoxPaise(askodoxPosInt(d['net_paise'])), key: const Key('askodoxDeskSalesTotal'), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900)),
                      Text('${d['bills']} ${te ? 'బిల్లులు' : 'bills'} · ${te ? 'బాకీ' : 'Dues'} ${askodoxPaise(askodoxPosInt(d['dues_paise']))}'),
                      if (askodoxPosInt(d['returns_paise']) > 0) Text('${te ? 'రిటర్న్' : 'Returns'} ${askodoxPaise(askodoxPosInt(d['returns_paise']))}'),
                      if (askodoxPosInt(d['cancelled']) > 0) Text('${te ? 'రద్దు' : 'Cancelled'} ${d['cancelled']}'),
                    ]),
                  ),
                ),
                if (askodoxPosList(d['payments']).isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(te ? 'ఎలా చెల్లించారు' : 'How it was paid', style: const TextStyle(fontWeight: FontWeight.w800)),
                  for (final p in askodoxPosList(d['payments']))
                    ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text(_method('${p['method']}', te)), trailing: Text(askodoxPaise(askodoxPosInt(p['amount_paise'])))),
                ],
                if (_period != 'day') ...[
                  const SizedBox(height: 8),
                  Text(te ? 'రోజు వారీ' : 'Day by day', style: const TextStyle(fontWeight: FontWeight.w800)),
                  for (final x in days)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(children: [
                        SizedBox(width: 44, child: Text('${x['date']}'.substring(5), style: const TextStyle(fontSize: 12))),
                        Expanded(child: LinearProgressIndicator(value: askodoxPosInt(x['sales_paise']) <= 0 ? 0 : askodoxPosInt(x['sales_paise']) / maxDay, minHeight: 8)),
                        SizedBox(width: 84, child: Text(askodoxPaise(askodoxPosInt(x['sales_paise'])), textAlign: TextAlign.right, style: const TextStyle(fontSize: 12))),
                      ]),
                    ),
                ],
                if (askodoxPosList(d['top_items']).isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(te ? 'ఎక్కువ అమ్మినవి' : 'Best sellers', style: const TextStyle(fontWeight: FontWeight.w800)),
                  for (final i in askodoxPosList(d['top_items']))
                    ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text('${i['name']}'),
                        subtitle: Text('× ${(askodoxPosInt(i['qty_milli']) / 1000).toStringAsFixed(askodoxPosInt(i['qty_milli']) % 1000 == 0 ? 0 : 2)}'),
                        trailing: Text(askodoxPaise(askodoxPosInt(i['total_paise'])))),
                ],
                if (askodoxPosList(d['recent']).isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(te ? 'ఇటీవలి బిల్లులు' : 'Latest bills', style: const TextStyle(fontWeight: FontWeight.w800)),
                  for (final b in askodoxPosList(d['recent']))
                    ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text('${b['number']}${'${b['customer']}'.isEmpty ? '' : ' · ${b['customer']}'}'),
                        subtitle: askodoxPosInt(b['balance_paise']) > 0 ? Text('${te ? 'బాకీ' : 'Due'} ${askodoxPaise(askodoxPosInt(b['balance_paise']))}', style: const TextStyle(color: Color(0xFFCF2C17))) : null,
                        trailing: Text(askodoxPaise(askodoxPosInt(b['total_paise'])))),
                ],
                const SizedBox(height: 8),
                Text(te ? 'మీ బిల్లుల నుంచి మాత్రమే. UPI / కార్డ్ మొత్తాలు క్యాషియర్ నమోదు చేసినవి.' : '${d['note']}', style: const TextStyle(fontSize: 12)),
              ],
            ]),
    );
  }
}
