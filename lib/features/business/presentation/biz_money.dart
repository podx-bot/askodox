import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../pos/data/pos_repository.dart';
import '../../pos/domain/pos_money.dart' show askodoxParsePaise;
import '../../pos/presentation/pos_common.dart';
import 'package:podx/config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';

/// Bills & money inner pages (owner 2026-11-18): the cash entry sheet. The cashbook, dues and bill history are 3-step
/// pages now (lib/features/steps/); their old pages were removed 2026-12-11 (tester advice 25).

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
      askodoxPosSnack(context, askodoxWords(te, 'మొత్తం రాయండి.', 'Write the amount.'));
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
          Text(out ? (askodoxWords(te, '− ఖర్చు రాయండి', '− Money out')) : (askodoxWords(te, '+ ఆదాయం రాయండి', '+ Money in')),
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
                labelText: askodoxWords(te, 'ఏమిటి? (ఉదా: కూరగాయలు, గ్యాస్)', 'What for? (e.g. vegetables, gas)'),
                border: const OutlineInputBorder()),
          ),
          FilledButton(
            key: const Key('askodoxCashSave'),
            style: FilledButton.styleFrom(
                backgroundColor: out ? AskodoxLook.adapt(const Color(0xFFCF2C17)) : AskodoxLook.adapt(const Color(0xFF2B8251)), foregroundColor: AskodoxLook.sheet,
                minimumSize: const Size.fromHeight(50)),
            onPressed: _busy ? null : _save,
            child: Text(askodoxWords(te, 'సేవ్', 'Save')),
          ),
        ]),
      ),
    );
  }
}
