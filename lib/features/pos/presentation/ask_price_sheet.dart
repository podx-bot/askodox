import 'package:flutter/material.dart';

import 'pos_common.dart';
import '../../../core/i18n/app_words.dart';

/// Owner 2026-12-04: an item kept as "ask the price" (a shop video showed it with no price) has no fixed price, so
/// the counter asks this sale's price before it goes on the bill -- never billed at Rs 0. Returns paise, or null.
Future<int?> askodoxAskItemPrice(BuildContext context, String name) async {
  final rupees = await showDialog<double>(context: context, builder: (_) => _AskPriceDialog(name: name));
  if (rupees == null || rupees <= 0 || rupees > 1e7) return null;
  return (rupees * 100).round();
}

/// True when [item] has no fixed price (shown to buyers as "ask the price").
bool askodoxAsksPrice(Map<String, Object?> item) => item['ask_price'] == true;

/// The dialog owns its box, so the box lives until the dialog's closing animation is over.
class _AskPriceDialog extends StatefulWidget {
  const _AskPriceDialog({required this.name});
  final String name;

  @override
  State<_AskPriceDialog> createState() => _AskPriceDialogState();
}

class _AskPriceDialogState extends State<_AskPriceDialog> {
  final _box = TextEditingController();

  @override
  void dispose() {
    _box.dispose();
    super.dispose();
  }

  void _done() => Navigator.of(context).pop(double.tryParse(_box.text.trim()));

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    return AlertDialog(
      title: Text(te ? '${widget.name} — ఈ అమ్మకం ధర?' : askodoxFill('{0} — price for this sale?', [widget.name])),
      content: TextField(
        key: const Key('askodoxPosAskPrice'),
        controller: _box,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(prefixText: '₹ ', hintText: askodoxWords(te, 'ఎంతకి ఇస్తున్నారు', 'What you are selling it for')),
        onSubmitted: (_) => _done(),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
        FilledButton(key: const Key('askodoxPosAskPriceOk'), onPressed: _done, child: Text(askodoxWords(te, 'సరే', 'OK'))),
      ],
    );
  }
}
