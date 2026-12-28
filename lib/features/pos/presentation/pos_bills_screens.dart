import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/pos_repository.dart';
import 'pos_common.dart';
import '../../../core/i18n/app_words.dart';

/// Bills after the counter (owner 2026-11-16): money names, and the two jobs a bill page does after the counter --
/// "money came for this baaki" and "send this bill to a number". The bill history and the one-bill page are 3-step
/// pages (lib/features/steps/); the old history page was removed 2026-12-11 (tester advice 25, stage 2).

String askodoxBillRupees(int paise) {
  final whole = paise ~/ 100;
  final rest = paise % 100;
  return rest == 0 ? '₹$whole' : '₹$whole.${rest.toString().padLeft(2, '0')}';
}

/// (English, Telugu) name of a way of paying as the history stores it.
(String, String) askodoxBillModeLabel(String mode) => switch (mode) {
      'cash' => ('Cash', 'క్యాష్'),
      'phonepe' => ('PhonePe', 'PhonePe'),
      'gpay' => ('Google Pay', 'Google Pay'),
      'paytm' => ('Paytm', 'Paytm'),
      'bhim' => ('BHIM', 'BHIM'),
      'other_upi' => ('Other UPI', 'ఇతర UPI'),
      'card' => ('Card', 'కార్డ్'),
      'bank_transfer' => ('Bank', 'బ్యాంక్'),
      'cheque' => ('Cheque', 'చెక్'),
      _ => (mode, mode),
    };

/// The ways money can come for a bill that still has baaki (the same list the old history page had).
const askodoxBillSettleWays = <String>['cash', 'phonepe', 'gpay', 'paytm', 'other_upi', 'card'];

/// Money came for a bill that still has [duePaise] baaki: the person picks how it came, then says అవును / సరిచెయ్యి /
/// కాదు (సరిచెయ్యి = pick the way again, కాదు = leave it; owner 2026-12-20: no ఆపు). Only a yes records it
/// (`billSettle`, the whole baaki). True = recorded. The keys stay: ...SettleNo is the సరిచెయ్యి button (pick again),
/// ...SettleStop is the కాదు button (leave it), as tests and older notes know them.
Future<bool> askodoxSettleBill(BuildContext context, WidgetRef ref, String businessId, AskodoxJson bill, int duePaise) async {
  final te = askodoxPosTe(context);
  final number = '${bill['number'] ?? ''}';
  final rupees = askodoxBillRupees(duePaise);
  while (true) {
    if (!context.mounted) return false;
    final pay = await showModalBottomSheet<String>(
        context: context,
        builder: (sheet) => SafeArea(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                ListTile(
                    title: Text('${askodoxWords(te, 'బిల్లు', 'Bill')} $number · $rupees ${askodoxWords(te, 'ఎలా వచ్చింది?', '— how did it come?')}',
                        style: const TextStyle(fontWeight: FontWeight.w800))),
                for (final m in askodoxBillSettleWays)
                  ListTile(
                    key: Key('askodoxBillSettle-$m'),
                    title: Text(te ? askodoxBillModeLabel(m).$2 : askodoxWordsFor(askodoxBillModeLabel(m).$1)),
                    onTap: () => Navigator.of(sheet).pop(m),
                  ),
              ]),
            ));
    if (pay == null || !context.mounted) return false;
    final way = te ? askodoxBillModeLabel(pay).$2 : askodoxWordsFor(askodoxBillModeLabel(pay).$1);
    final answer = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(te ? 'బిల్లు $number కి $rupees $way లో వచ్చింది — రాయనా?' : askodoxFill('{0} came by {1} for bill {2} — record it?', [rupees, way, number])),
        actions: [
          TextButton(key: const Key('askodoxBillSettleStop'), onPressed: () => Navigator.of(dialog).pop('stop'), child: Text(askodoxWords(te, 'కాదు', 'No'))),
          TextButton(key: const Key('askodoxBillSettleNo'), onPressed: () => Navigator.of(dialog).pop('no'), child: Text(askodoxWords(te, 'సరిచెయ్యి', 'Change'))),
          FilledButton(key: const Key('askodoxBillSettleYes'), onPressed: () => Navigator.of(dialog).pop('yes'), child: Text(askodoxWords(te, 'అవును', 'Yes'))),
        ],
      ),
    );
    if (answer == 'no') continue;
    if (answer != 'yes' || !context.mounted) return false;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(askodoxPosRepositoryProvider).billSettle(businessId, '${bill['id']}', pay, askodoxNewTxnId());
      messenger.showSnackBar(SnackBar(content: Text(askodoxWords(te, 'కట్టారు అని రాశాం ✓', 'Marked paid ✓'))));
      return true;
    } on AskodoxPosException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message(te))));
      return false;
    }
  }
}

/// Sends the bill (again) to a number: the customer's ASKODOX app, or WhatsApp opened on that number (ASKODOX sends
/// nothing by itself). [phone] fills the box first. True = sent.
Future<bool> askodoxSendBill(BuildContext context, WidgetRef ref, String businessId, String invoiceId, {String phone = ''}) async {
  final te = askodoxPosTe(context);
  final messenger = ScaffoldMessenger.of(context);
  final digits = await showDialog<String>(context: context, builder: (_) => _BillSendDialog(phone: phone, te: te));
  if (digits == null) return false;
  if (digits.length < 10) {
    messenger.showSnackBar(SnackBar(content: Text(askodoxWords(te, '10 అంకెల నంబర్ రాయండి.', 'Type a 10-digit number.'))));
    return false;
  }
  try {
    final out = await ref.read(askodoxPosRepositoryProvider).billSend(businessId, invoiceId, digits);
    if ('${out['channel']}' == 'askodox') {
      messenger.showSnackBar(SnackBar(
          content: Text(askodoxWords(te, 'కస్టమర్ ASKODOX యాప్‌లోకి వెళ్ళింది ✓', "Sent to the customer's ASKODOX app ✓"))));
      return true;
    }
    final text = '${out['text'] ?? ''}';
    final uri = Uri.parse('https://wa.me/${out['whatsapp_to']}?text=${Uri.encodeComponent(text)}');
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication).catchError((_) => false);
    if (!ok) {
      await Clipboard.setData(ClipboardData(text: text));
      messenger.showSnackBar(SnackBar(
          content: Text(askodoxWords(te, 'WhatsApp తెరుచుకోలేదు — మెసేజ్ కాపీ చేశాను.', 'WhatsApp did not open — message copied.'))));
    }
    return true;
  } on AskodoxPosException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.message(te))));
    return false;
  }
}

/// The "which number?" box. It owns its controller, so the box is freed only after the dialog has closed.
class _BillSendDialog extends StatefulWidget {
  const _BillSendDialog({required this.phone, required this.te});
  final String phone;
  final bool te;

  @override
  State<_BillSendDialog> createState() => _BillSendDialogState();
}

class _BillSendDialogState extends State<_BillSendDialog> {
  late final _box = TextEditingController(text: widget.phone);

  @override
  void dispose() {
    _box.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    return AlertDialog(
      title: Text(askodoxWords(te, 'ఏ నంబర్‌కి పంపాలి?', 'Send to which number?')),
      content: TextField(
        key: const Key('askodoxBillSendPhone'),
        controller: _box,
        autofocus: true,
        keyboardType: TextInputType.phone,
        decoration: InputDecoration(labelText: askodoxWords(te, 'కస్టమర్ మొబైల్ నంబర్', 'Customer mobile number'), border: const OutlineInputBorder()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
        FilledButton(
            key: const Key('askodoxBillSendGo'),
            onPressed: () => Navigator.of(context).pop(_box.text.replaceAll(RegExp(r'[^0-9]'), '')),
            child: Text(askodoxWords(te, 'పంపు', 'Send'))),
      ],
    );
  }
}
