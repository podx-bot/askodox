import 'package:flutter/material.dart';

import 'pos_common.dart';

/// Owner 2026-12-04: an item kept as "ask the price" (a shop video showed it with no price) has no fixed price, so
/// the counter asks this sale's price before it goes on the bill -- never billed at Rs 0. Returns paise, or null.
Future<int?> askodoxAskItemPrice(BuildContext context, String name) async {
  final te = askodoxPosTe(context);
  final box = TextEditingController();
  final rupees = await showDialog<double>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(te ? '$name — ఈ అమ్మకం ధర?' : '$name — price for this sale?'),
      content: TextField(
        key: const Key('askodoxPosAskPrice'),
        controller: box,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(prefixText: '₹ ', hintText: te ? 'ఎంతకి ఇస్తున్నారు' : 'What you are selling it for'),
        onSubmitted: (v) => Navigator.of(ctx).pop(double.tryParse(v.trim())),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(te ? 'వద్దు' : 'Cancel')),
        FilledButton(
          key: const Key('askodoxPosAskPriceOk'),
          onPressed: () => Navigator.of(ctx).pop(double.tryParse(box.text.trim())),
          child: Text(te ? 'సరే' : 'OK'),
        ),
      ],
    ),
  );
  box.dispose();
  if (rupees == null || rupees <= 0 || rupees > 1e7) return null;
  return (rupees * 100).round();
}

/// True when [item] has no fixed price (shown to buyers as "ask the price").
bool askodoxAsksPrice(Map<String, Object?> item) => item['ask_price'] == true;
