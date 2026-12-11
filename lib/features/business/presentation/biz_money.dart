import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../pos/data/pos_repository.dart';
import '../../pos/domain/pos_money.dart' show askodoxPaise, askodoxParsePaise;
import '../../pos/presentation/pos_common.dart';
import 'biz_hub.dart';

/// Bills & money inner pages (owner 2026-11-18): the cash entry sheet and the dues old page (stage 2 of tester advice 25);
/// the cashbook and bill history are 3-step pages now (lib/features/steps/).

String askodoxCashCategory(String c, bool te) {
  const inTe = {'stock': 'సరుకులు', 'salary': 'జీతాలు', 'rent': 'అద్దె', 'power': 'కరెంట్', 'gas': 'గ్యాస్',
    'transport': 'రవాణా', 'repair': 'రిపేర్', 'other': 'ఇతరాలు', 'sale': 'అమ్మకం', 'advance': 'అడ్వాన్స్',
    'catering': 'క్యాటరింగ్'};
  const en = {'stock': 'Stock', 'salary': 'Salary', 'rent': 'Rent', 'power': 'Power', 'gas': 'Gas',
    'transport': 'Transport', 'repair': 'Repair', 'other': 'Other', 'sale': 'Sales', 'advance': 'Advance',
    'catering': 'Catering'};
  return (te ? inTe[c] : en[c]) ?? c;
}

class AskodoxCashEntrySheet extends ConsumerStatefulWidget {
  const AskodoxCashEntrySheet({super.key, required this.businessId, required this.kind});
  final String businessId;
  final String kind;

  @override
  ConsumerState<AskodoxCashEntrySheet> createState() => AskodoxCashEntrySheetState();
}

class AskodoxCashEntrySheetState extends ConsumerState<AskodoxCashEntrySheet> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  late String _category = widget.kind == 'expense' ? 'stock' : 'advance';
  final _txn = askodoxNewTxnId();
  bool _busy = false;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final te = askodoxPosTe(context);
    final paise = askodoxParsePaise(_amount.text.trim());
    if (paise == null || paise <= 0) {
      askodoxPosSnack(context, te ? 'మొత్తం రాయండి.' : 'Write the amount.');
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(askodoxPosRepositoryProvider).cashbookAdd(widget.businessId, {
        'kind': widget.kind,
        'amount_paise': paise,
        'category': _category,
        'note': _note.text.trim(),
        'client_txn_id': _txn,
      });
      if (mounted) Navigator.pop(context, true);
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final out = widget.kind == 'expense';
    final cats = out
        ? const ['stock', 'salary', 'rent', 'power', 'gas', 'transport', 'repair', 'other']
        : const ['advance', 'catering', 'other'];
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(out ? (te ? '− ఖర్చు రాయండి' : '− Money out') : (te ? '+ ఆదాయం రాయండి' : '+ Money in'),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
          const SizedBox(height: 10),
          TextField(
            key: const Key('askodoxCashAmount'),
            controller: _amount,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
            decoration: const InputDecoration(prefixText: '₹ ', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final c in cats)
              ChoiceChip(
                key: Key('askodoxCashCat-$c'),
                label: Text(askodoxCashCategory(c, te)),
                selected: _category == c,
                onSelected: (_) => setState(() => _category = c),
              ),
          ]),
          const SizedBox(height: 10),
          TextField(
            key: const Key('askodoxCashNote'),
            controller: _note,
            maxLength: 120,
            decoration: InputDecoration(
                labelText: te ? 'ఏమిటి? (ఉదా: కూరగాయలు, గ్యాస్)' : 'What for? (e.g. vegetables, gas)',
                border: const OutlineInputBorder()),
          ),
          FilledButton(
            key: const Key('askodoxCashSave'),
            style: FilledButton.styleFrom(
                backgroundColor: out ? const Color(0xFFCF2C17) : const Color(0xFF2B8251),
                minimumSize: const Size.fromHeight(50)),
            onPressed: _busy ? null : _save,
            child: Text(te ? 'సేవ్' : 'Save'),
          ),
        ]),
      ),
    );
  }
}

/// `/biz/:id/money/dues` -- who still owes money, biggest first; open a person to see their bills, mark one paid,
/// or send the bill again as a reminder.
class AskodoxBizDuesScreen extends ConsumerStatefulWidget {
  const AskodoxBizDuesScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxBizDuesScreen> createState() => _AskodoxBizDuesScreenState();
}

class _AskodoxBizDuesScreenState extends ConsumerState<AskodoxBizDuesScreen> {
  AskodoxJson? _data;
  Object? _error;
  String? _open;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final d = await ref.read(askodoxPosRepositoryProvider).dues(widget.businessId);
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

  Future<void> _paid(AskodoxJson bill) async {
    final te = askodoxPosTe(context);
    final pay = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(te ? '${askodoxPaise(askodoxPosInt(bill['due_paise']))} ఎలా కట్టారు?' : 'How was ${askodoxPaise(askodoxPosInt(bill['due_paise']))} paid?',
                style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
          ),
          ListTile(leading: const Icon(Icons.payments_outlined), title: Text(te ? 'క్యాష్' : 'Cash'), onTap: () => Navigator.pop(ctx, 'cash')),
          ListTile(leading: const Icon(Icons.phone_android), title: Text(te ? 'ఆన్‌లైన్' : 'Online'), onTap: () => Navigator.pop(ctx, 'online')),
        ]),
      ),
    );
    if (pay == null || !mounted) return;
    try {
      await ref.read(askodoxPosRepositoryProvider).billSettle(widget.businessId, '${bill['id']}', pay, askodoxNewTxnId());
      await _load();
      if (mounted) askodoxPosSnack(context, te ? 'కట్టినట్టు రాశాం ✓' : 'Marked paid ✓');
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final people = askodoxPosList(_data?['people']);
    final oldest = people.isEmpty ? '' : people.map((p) => '${p['oldest'] ?? ''}').where((d) => d.isNotEmpty).fold<String>('', (a, b) => a.isEmpty || b.compareTo(a) < 0 ? b : a);
    return AskodoxBizScaffold(
      key: const Key('askodoxBizDues'),
      businessId: widget.businessId,
      tone: askodoxBizTones['money']!,
      icon: Icons.menu_book_outlined,
      title: te ? 'బాకీలు' : 'Dues',
      trail: [te ? 'బిల్లులు & డబ్బు' : 'Bills & money', te ? 'బాకీలు' : 'Dues'],
      page: 'money',
      onRefresh: _load,
      askHint: te ? '"రాజేష్ బాకీ ఎంత?"' : '"How much does Rajesh owe?"',
      children: [
        if (_error != null) AskodoxPosError(error: _error!, onRetry: _load),
        AskodoxBizStrip(cells: [
          (te ? 'మొత్తం బాకీ' : 'Total due', askodoxPaise(askodoxPosInt(_data?['total_paise'])), const Color(0xFFC15315)),
          (te ? 'ఎంత మంది' : 'People', '${people.length}', const Color(0xFF0F5E63)),
          (te ? 'పాత బాకీ' : 'Oldest', oldest.length >= 10 ? '${oldest.substring(8, 10)}/${oldest.substring(5, 7)}' : '—',
              const Color(0xFFCF2C17)),
        ]),
        const SizedBox(height: 10),
        if (_data == null && _error == null) const Center(child: CircularProgressIndicator()),
        if (_data != null && people.isEmpty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(te ? 'ఎవరూ బాకీ లేరు 👍' : 'Nobody owes anything 👍', textAlign: TextAlign.center),
          ),
        for (final p in people)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: Column(children: [
              ListTile(
                key: Key('askodoxDuePerson-${p['name']}-${p['last4']}'),
                leading: CircleAvatar(
                    backgroundColor: const Color(0xFFF7EADA),
                    child: Text('${p['name']}'.isEmpty ? '?' : '${p['name']}'.characters.first,
                        style: const TextStyle(color: Color(0xFFC15315), fontWeight: FontWeight.w900))),
                title: Text('${p['name']}'.isEmpty ? (te ? 'పేరు లేదు' : 'No name') : '${p['name']}',
                    style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text([
                  if ('${p['last4']}'.isNotEmpty) '••${p['last4']}',
                  te ? '${askodoxPosList(p['bills']).length} బిల్లులు' : '${askodoxPosList(p['bills']).length} bills',
                ].join(' · ')),
                trailing: Text(askodoxPaise(askodoxPosInt(p['due_paise'])),
                    style: const TextStyle(fontWeight: FontWeight.w900, color: Color(0xFFC15315), fontSize: 16)),
                onTap: () => setState(() => _open = _open == '${p['name']}|${p['last4']}' ? null : '${p['name']}|${p['last4']}'),
              ),
              if (_open == '${p['name']}|${p['last4']}')
                for (final b in askodoxPosList(p['bills']))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 8, 6),
                    child: Row(children: [
                      Expanded(
                        child: Text('${b['number']} · ${b['local_date']}\n${te ? 'బాకీ' : 'Due'} ${askodoxPaise(askodoxPosInt(b['due_paise']))} / ${askodoxPaise(askodoxPosInt(b['total_paise']))}',
                            style: const TextStyle(fontSize: 12.5)),
                      ),
                      FilledButton.tonal(
                        key: Key('askodoxDuePaid-${b['id']}'),
                        onPressed: () => _paid(b),
                        child: Text(te ? 'కట్టారు' : 'Paid'),
                      ),
                    ]),
                  ),
            ]),
          ),
      ],
    );
  }
}
