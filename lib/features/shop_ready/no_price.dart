import 'package:flutter/material.dart';

import '../../core/i18n/app_words.dart';
import '../pos/data/pos_repository.dart';
import '../pos/domain/pos_money.dart' show askodoxPaise, askodoxParsePaise;
import '../pos/presentation/pos_common.dart';

/// Owner's phone 2027-01-01: an item without a price read "One rate, work it out from ₹0 / kg". Nobody sells for ₹0: every page says that
/// the price is missing and offers to fill it (`/pos/:id/ready`).

/// A thing the shop sells, and no price stands yet (not "ask us the price", not something it only buys).
bool askodoxNeedsPrice(AskodoxJson item) =>
    askodoxPosInt(item['price_paise']) <= 0 && item['ask_price'] != true && item['buy_only'] != true;

/// "₹240", or why there is none.
String askodoxItemRate(AskodoxJson item, bool te) {
  final paise = askodoxPosInt(item['price_paise']);
  if (paise > 0) return askodoxPaise(paise);
  if (item['ask_price'] == true) return askodoxWords(te, 'ధర అడగాలి', 'Ask the price');
  return askodoxWords(te, 'ధర లేదు', 'No price');
}

/// The box for one price; null = left as it was.
Future<int?> askodoxAskNewPrice(BuildContext context, int nowPaise) async {
  final te = askodoxPosTe(context);
  final c = TextEditingController(text: nowPaise <= 0 ? '' : askodoxPaise(nowPaise, symbol: false).replaceAll(',', ''));
  final value = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(askodoxWords(te, 'కొత్త ధర', 'New price')),
      content: TextField(
        key: const Key('askodoxItemPriceBox'),
        controller: c,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: const InputDecoration(prefixText: '₹ '),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
        FilledButton(key: const Key('askodoxItemPriceSave'), onPressed: () => Navigator.pop(ctx, c.text), child: Text(askodoxWords(te, 'సేవ్', 'Save'))),
      ],
    ),
  );
  WidgetsBinding.instance.addPostFrameCallback((_) => c.dispose());
  final paise = askodoxParsePaise(value ?? '');
  return paise == null || paise <= 0 ? null : paise;
}
