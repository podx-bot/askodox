import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../config/theme/askodox_look.dart';
import '../../history/calm_words.dart';
import '../../pos/data/pos_invoice_pdf.dart';
import '../../pos/data/pos_repository.dart';
import '../../pos/domain/escpos.dart';
import '../../pos/domain/pos_money.dart';
import '../../pos/presentation/pos_bills_screens.dart' show askodoxBillRupees, askodoxSendBill, askodoxSettleBill;
import '../../pos/presentation/pos_common.dart';
import '../../pos/presentation/pos_sale_screen.dart' show askodoxPrintInvoice;
import 'step_kit.dart';
import '../../../core/i18n/app_words.dart';

const _device = MethodChannel('com.askodox.app/device');

/// Owner 2026-11-24 (3-step design, batch 9): one bill `/pos/:id/invoice/:iid`. Top = the total, middle = the bill,
/// bottom = ONE big button (Next bill right after billing; "Paid" while the bill has baaki; else Share PDF). Print /
/// text share / return / cancel are in the header menu; the old page was removed 2026-12-11. Stage 2 (tester advice
/// 25): the bill history rows open this page, so it also does what the old history page did -- the baaki line,
/// "Paid" (way of paying + yes / no / stop), send / remind to a number, and the not-printed mark with Print.
/// Returns and cancels keep the record (credit note), money is only recorded.
class AskodoxInvoiceStepsScreen extends ConsumerStatefulWidget {
  const AskodoxInvoiceStepsScreen({super.key, required this.businessId, required this.invoiceId, this.fresh = false});
  final String businessId;
  final String invoiceId;
  final bool fresh;

  @override
  ConsumerState<AskodoxInvoiceStepsScreen> createState() => _InvoiceState();
}

class _InvoiceState extends ConsumerState<AskodoxInvoiceStepsScreen> {
  AskodoxJson? _inv;
  Object? _error;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final i = await _repo.invoice(widget.businessId, widget.invoiceId);
      if (mounted) {
        setState(() {
          _inv = i;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && _inv == null) setState(() => _error = e);
    }
  }

  /// One reason box, shown for a return or a cancel (the record always stays). [yes] says what the button does.
  Future<String?> _reason(String title, String yes) async {
    final te = _te;
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
            key: const Key('askodoxInvoiceStepsReason'),
            controller: c,
            autofocus: true,
            decoration: InputDecoration(labelText: askodoxWords(te, 'కారణం', 'Reason'), border: const OutlineInputBorder())),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(askodoxWords(te, 'వెనక్కి', 'Back'))),
          FilledButton(key: const Key('askodoxInvoiceStepsReasonYes'), onPressed: () => Navigator.pop(ctx, true), child: Text(yes)),
        ],
      ),
    );
    final text = c.text.trim();
    return ok == true && text.isNotEmpty ? text : null;
  }

  Future<void> _creditAll(AskodoxJson inv) async {
    final te = _te;
    final reason = await _reason(askodoxWords(te, 'మొత్తం బిల్లు రిటర్న్ (క్రెడిట్ నోట్)', 'Return the whole bill (credit note)'),
        askodoxWords(te, 'రిటర్న్ చెయ్యి', 'Return it'));
    if (reason == null || !mounted) return;
    final lines = [
      for (final l in askodoxPosList(inv['lines'])) {'line_no': l['line_no'], 'qty_milli': l['qty_milli']},
    ];
    final total = askodoxPosInt(askodoxPosMap(inv['totals'])['grand_total_paise']);
    final refund = inv['customer_id'] == null ? {'method': 'cash', 'amount_paise': total} : null;
    try {
      final note = await _repo.creditNote(widget.businessId, widget.invoiceId, {
        'client_txn_id': askodoxNewTxnId(),
        'reason': reason,
        'lines': lines,
        if (refund != null) 'refund': refund,
      });
      if (mounted) context.pushReplacement('/pos/${widget.businessId}/invoice/${note['id']}');
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  Future<void> _cancel() async {
    final te = _te;
    final reason = await _reason(askodoxWords(te, 'ఈ బిల్లు రద్దు చేయాలా? (రికార్డు ఉంటుంది)', 'Cancel this bill? (the record stays)'),
        askodoxWords(te, 'బిల్లు రద్దు చెయ్యి', 'Cancel the bill'));
    if (reason == null || !mounted) return;
    try {
      await _repo.cancel(widget.businessId, widget.invoiceId, reason);
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  /// Baaki of an issued bill = what was left at billing minus the later "Paid" rows (same as the server's history).
  int _dueOf(AskodoxJson inv) {
    if (inv['status'] != 'issued' || inv['doc_kind'] != 'invoice') return 0;
    final settled = askodoxPosList(inv['payments'])
        .where((p) => p['kind'] == 'bill_settle')
        .fold<int>(0, (s, p) => s + askodoxPosInt(p['amount_paise']));
    final due = askodoxPosInt(inv['balance_paise']) - settled;
    return due > 0 ? due : 0;
  }

  Future<void> _print(AskodoxJson inv) async {
    final ok = await askodoxPrintInvoice(context, ref, inv, businessId: widget.businessId);
    if (ok && mounted) setState(() => _inv = {...inv, 'printed_at': DateTime.now().toUtc().toIso8601String()});
  }

  Future<void> _paid(AskodoxJson inv, int due) async {
    if (await askodoxSettleBill(context, ref, widget.businessId, inv, due)) await _load();
  }

  Future<void> _send(AskodoxJson inv) async {
    final phone = '${askodoxPosMap(inv['customer_snapshot'])['phone'] ?? ''}'.replaceAll(RegExp(r'[^0-9]'), '');
    await askodoxSendBill(context, ref, widget.businessId, widget.invoiceId,
        phone: phone.length >= 10 ? phone.substring(phone.length - 10) : '');
  }

  void _nextBill() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/pos/${widget.businessId}/sale');
    }
  }

  Future<void> _sharePdf(AskodoxJson inv) async {
    final te = _te;
    final messenger = ScaffoldMessenger.of(context);
    final ok = await askodoxShareInvoicePdf(inv);
    if (!ok) {
      messenger.showSnackBar(SnackBar(content: Text(askodoxWords(te, 'PDF పంపలేకపోయాను (యాప్ అప్‌డేట్ చేయండి).', 'Could not share the PDF (update the app).'))));
    }
  }

  /// "రవి · ఈ రోజు ఉదయం 9:24": whose bill and when, above the amount (the new look).
  String _whoWhen(AskodoxJson inv, bool te) => [
        '${askodoxPosMap(inv['customer_snapshot'])['name'] ?? ''}',
        askodoxCalmWords('${inv['issued_at'] ?? inv['local_date'] ?? ''}', te),
      ].where((p) => p.trim().isNotEmpty).join(' · ');

  /// The bill to READ (the new look): items, tax, total and how it was paid, in the page's own letters. The paper itself is
  /// one tap away (print / PDF / text) and is not changed.
  Widget _calmBill(AskodoxJson inv, bool te) {
    final totals = askodoxPosMap(inv['totals']);
    Widget row(String left, String right, {String sub = '', bool big = false, Color? color}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(left,
                    style: TextStyle(
                        fontSize: big ? 18 : 16, height: 1.35, fontWeight: big ? FontWeight.w700 : FontWeight.w400, color: color ?? AskodoxLook.text)),
                if (sub.isNotEmpty) Text(sub, style: TextStyle(fontSize: 14.5, height: 1.35, color: AskodoxLook.muted)),
              ]),
            ),
            const SizedBox(width: 12),
            Text(right,
                style: TextStyle(
                    fontSize: big ? 19 : 16,
                    height: 1.35,
                    fontWeight: big ? FontWeight.w700 : FontWeight.w400,
                    color: color ?? AskodoxLook.text,
                    fontFeatures: AskodoxLook.figures)),
          ]),
        );
    String way(Object? m) => switch ('$m') {
          'cash' => askodoxWords(te, 'క్యాష్', 'Cash'),
          'upi' => 'UPI',
          'card' => askodoxWords(te, 'కార్డ్', 'Card'),
          'bank_transfer' => askodoxWords(te, 'బ్యాంక్', 'Bank'),
          'cheque' => askodoxWords(te, 'చెక్', 'Cheque'),
          _ => '$m',
        };
    final due = _dueOf(inv);
    final taxes = [
      for (final (key, name) in [
        ('cgst_paise', 'CGST'),
        ('sgst_paise', '${totals['state_tax_label'] ?? 'sgst'}'.toUpperCase()),
        ('igst_paise', 'IGST'),
        ('cess_paise', 'Cess'),
        ('round_off_paise', askodoxWords(te, 'రౌండ్ ఆఫ్', 'Round off')),
      ])
        if (askodoxPosInt(totals[key]) != 0) (name, askodoxPosInt(totals[key])),
    ];
    return AskodoxStepCard(
      key: const Key('askodoxInvoiceStepsCalm'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final l in askodoxPosList(inv['lines']))
          row(te && '${l['name_te'] ?? ''}'.isNotEmpty ? '${l['name_te']}' : '${l['name'] ?? ''}', askodoxPaise(askodoxPosInt(l['total_paise'])),
              sub: '${askodoxQty(askodoxPosInt(l['qty_milli']), '${l['unit'] ?? ''}')} × ${askodoxPaise(askodoxPosInt(l['unit_price_paise']))}'),
        Divider(height: 18, color: AskodoxLook.line),
        if (taxes.any((t) => t.$1.contains('GST')) && askodoxPosInt(totals['taxable_paise']) != 0)
          row(askodoxWords(te, 'పన్నుకు ముందు', 'Before tax'), askodoxPaise(askodoxPosInt(totals['taxable_paise'])), color: AskodoxLook.muted),
        for (final (name, paise) in taxes) row(name, askodoxPaise(paise), color: AskodoxLook.muted),
        row(askodoxWords(te, 'మొత్తం', 'Total'), askodoxPaise(askodoxPosInt(totals['grand_total_paise'])), big: true),
        if (askodoxPosInt(totals['gst_by_app_paise']) != 0)
          row(askodoxWords(te, 'ఇందులో ఫుడ్ GST', 'Food GST in it'), askodoxPaise(askodoxPosInt(totals['gst_by_app_paise'])),
              sub: askodoxWords(te, 'ASKODOX కడుతుంది, సెక్షన్ 9(5)', 'Paid by ASKODOX, section 9(5)'), color: AskodoxLook.muted),
        for (final p in askodoxPosList(inv['payments']))
          row('${way(p['method'])} ${inv['doc_kind'] == 'credit_note' ? askodoxWords(te, 'వాపసు ఇచ్చాం', 'paid back') : askodoxWords(te, 'వచ్చింది', 'received')}', askodoxPaise(askodoxPosInt(p['amount_paise'])),
              sub: p['verification'] == 'cashier_confirmed' ? askodoxWords(te, 'క్యాషియర్ రాశారు', 'Entered by the cashier') : '', color: AskodoxLook.good),
        if (due > 0) row(askodoxWords(te, 'ఇంకా రావాల్సింది', 'Still to come'), askodoxPaise(due), color: AskodoxLook.warnStrong),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final title = askodoxWords(te, 'బిల్లు', 'Bill');
    final inv = _inv;
    if (inv == null) {
      return AskodoxStepScaffold(
          key: const Key('askodoxInvoiceSteps'),
          title: title,
          body: _error != null ? AskodoxPosError(error: _error!, onRetry: _load) : const Center(child: CircularProgressIndicator()));
    }
    final business = ref.watch(askodoxPosBusinessProvider(widget.businessId)).valueOrNull ?? const <String, Object?>{};
    final receipt = askodoxReceiptLines(inv, columns: 32, asciiOnly: false);
    final issued = inv['status'] == 'issued';
    final isInvoice = inv['doc_kind'] == 'invoice' && issued;
    final cancelled = inv['status'] == 'cancelled';
    final total = askodoxPosInt(askodoxPosMap(inv['totals'])['grand_total_paise']);
    final due = _dueOf(inv);
    final canPaid = due > 0 && askodoxPosCan(business, 'collect');
    final canSend = isInvoice && askodoxPosCan(business, 'sell');
    final notPrinted = isInvoice && !widget.fresh && '${inv['printed_at'] ?? ''}'.isEmpty;
    return AskodoxStepScaffold(
      key: const Key('askodoxInvoiceSteps'),
      title: title,
      sub: '${inv['number'] ?? ''}',
      more: [
        AskodoxStepMore('askodoxInvoiceStepsPrint', askodoxWords(te, 'ప్రింట్', 'Print'), Icons.print_outlined, () => _print(inv)),
        if (!widget.fresh || !issued)
          AskodoxStepMore('askodoxInvoiceStepsPdf', 'PDF', Icons.picture_as_pdf_outlined, () => _sharePdf(inv)),
        AskodoxStepMore('askodoxInvoiceStepsText', askodoxWords(te, 'టెక్స్ట్‌గా షేర్', 'Share as text'), Icons.share_outlined, () async {
          try {
            await _device.invokeMethod<bool>('shareText', <String, Object?>{'text': receipt.join('\n'), 'title': '${inv['number']}'});
          } catch (_) {}
        }),
        if (isInvoice && askodoxPosCan(business, 'return'))
          AskodoxStepMore('askodoxInvoiceStepsReturn', askodoxWords(te, 'రిటర్న్ / క్రెడిట్ నోట్', 'Return / credit note'), Icons.undo, () => _creditAll(inv)),
        if (isInvoice && askodoxPosCan(business, 'cancel'))
          AskodoxStepMore('askodoxInvoiceStepsCancel', askodoxWords(te, 'బిల్లు రద్దు', 'Cancel bill'), Icons.cancel_outlined, _cancel),
      ],
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
        AskodoxStepBigNumber(askodoxPaise(total),
            label: cancelled ? (askodoxWords(te, 'రద్దు', 'Cancelled')) : AskodoxLook.fresh ? _whoWhen(inv, te) : (askodoxWords(te, 'మొత్తం', 'Total')), color: cancelled ? askodoxStepBad : askodoxStepInk, size: 44),
        if (cancelled)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('${inv['cancel_reason'] ?? ''}', textAlign: TextAlign.center, style: TextStyle(color: askodoxStepBad, fontWeight: FontWeight.w700)),
          ),
        if (due > 0)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(te ? 'బాకీ ${askodoxBillRupees(due)}' : askodoxFill('Baaki {0}', [askodoxBillRupees(due)]),
                key: const Key('askodoxInvoiceStepsDue'),
                textAlign: TextAlign.center,
                style: TextStyle(color: askodoxStepWarn, fontWeight: FontWeight.w800, fontSize: 16)),
          ),
        if (canSend || notPrinted)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Wrap(alignment: WrapAlignment.center, spacing: 8, runSpacing: 8, children: [
              if (notPrinted)
                OutlinedButton.icon(
                  key: const Key('askodoxInvoiceStepsNotPrinted'),
                  onPressed: () => _print(inv),
                  icon: const Icon(Icons.print_outlined, size: 18),
                  label: Text(AskodoxLook.fresh ? askodoxWords(te, 'ప్రింట్ కాలేదు, ప్రింట్ చేయి', 'Not printed yet, print') : askodoxWords(te, 'ప్రింట్ కాలేదు — ప్రింట్ చేయి', 'Not printed yet — print')),
                ),
              if (canSend)
                OutlinedButton.icon(
                  key: const Key('askodoxInvoiceStepsSend'),
                  onPressed: () => _send(inv),
                  icon: const Icon(Icons.share_outlined, size: 18),
                  label: Text(due > 0 ? (askodoxWords(te, 'గుర్తు చేయి / పంపు', 'Remind / send')) : (askodoxWords(te, 'నంబర్‌కి పంపు', 'Send to a number'))),
                ),
            ]),
          ),
        const SizedBox(height: 12),
        if (AskodoxLook.fresh) _calmBill(inv, te) else Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(receipt.join('\n'), key: const Key('askodoxInvoiceStepsReceipt'), style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
          ),
        ),
        for (final p in askodoxPosList(inv['payments']))
          if (!AskodoxLook.fresh && p['verification'] == 'cashier_confirmed')
            Text(te ? '${p['method']}: క్యాషియర్ నమోదు చేశారు' : askodoxFill('{0}: entered by the cashier', [p['method']]), style: const TextStyle(fontSize: 11.5)),
      ]),
      bottom: widget.fresh && issued
          ? AskodoxStepBottom(
              buttonKey: const Key('askodoxInvoiceStepsNext'),
              label: askodoxWords(te, 'తర్వాతి బిల్లు', 'Next bill'),
              icon: Icons.add_circle_outline,
              onPressed: _nextBill)
          : canPaid
              ? AskodoxStepBottom(
                  buttonKey: const Key('askodoxInvoiceStepsPaid'),
                  label: te ? 'కట్టారు (${askodoxBillRupees(due)})' : askodoxFill('Paid ({0})', [askodoxBillRupees(due)]),
                  icon: Icons.payments_outlined,
                  onPressed: () => _paid(inv, due))
              : AskodoxStepBottom(
                  buttonKey: const Key('askodoxInvoiceStepsShare'),
                  label: askodoxWords(te, 'PDF షేర్ చేయి', 'Share PDF'),
                  icon: Icons.picture_as_pdf_outlined,
                  onPressed: () => _sharePdf(inv)),
    );
  }
}
