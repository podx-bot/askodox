import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/i18n/app_words.dart';
import '../../pos/data/pos_invoice_pdf.dart' show askodoxShareInvoicePdf;
import '../../pos/data/pos_repository.dart';
import '../../pos/domain/escpos.dart' show askodoxReceiptLines;
import '../../pos/presentation/paper_bill.dart';
import '../../pos/presentation/pos_sale_screen.dart' show askodoxPrintInvoice;

const _device = MethodChannel('com.askodox.app/device');

/// A bill made by talking to the chat (shop_talk.py), drawn under the answer as the shop's own paper bill with Print /
/// PDF / Share (owner 2026-12-29: the bill came as a sentence only, "the bill format is gone"). The bill is already
/// made: nothing here asks or writes.
class AskodoxTalkBill extends ConsumerStatefulWidget {
  const AskodoxTalkBill({super.key, required this.businessId, required this.invoiceId, required this.te});
  final String businessId;
  final String invoiceId;
  final bool te;

  @override
  ConsumerState<AskodoxTalkBill> createState() => _AskodoxTalkBillState();
}

class _AskodoxTalkBillState extends ConsumerState<AskodoxTalkBill> with AutomaticKeepAliveClientMixin {
  AskodoxJson? _paper;
  bool _failed = false;
  bool _busy = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (_failed) setState(() => _failed = false);
    try {
      final paper = await ref.read(askodoxPosRepositoryProvider).billPaper(widget.businessId, widget.invoiceId);
      if (mounted) setState(() => _paper = paper);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _use(Future<void> Function(AskodoxJson invoice) act) async {
    if (_busy) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _busy = true);
    try {
      final invoice = await ref.read(askodoxPosRepositoryProvider).invoice(widget.businessId, widget.invoiceId);
      if (mounted) await act(invoice);
    } on AskodoxPosException catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text(e.message(widget.te))));
    } catch (_) {
      messenger?.showSnackBar(SnackBar(content: Text(askodoxWords(widget.te, 'మళ్ళీ ప్రయత్నించు', 'Try again'))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _button(String key, IconData icon, String label, Future<void> Function(AskodoxJson invoice) act) => Expanded(
        child: OutlinedButton(
          key: Key(key),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48), padding: const EdgeInsets.symmetric(horizontal: 6)),
          onPressed: _busy ? null : () => unawaited(_use(act)),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 18), const SizedBox(width: 6), Text(label)]),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final te = widget.te;
    final paper = _paper;
    if (paper == null) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: _failed
              ? OutlinedButton(
                  key: const Key('askodoxTalkBillAgain'),
                  onPressed: () => unawaited(_load()),
                  child: Text(askodoxWords(te, 'మళ్ళీ ప్రయత్నించు', 'Try again')),
                )
              : const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2)),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        AskodoxPaperBill(paper: paper, te: te),
        const SizedBox(height: 8),
        Row(children: [
          _button('askodoxTalkBillPrint', Icons.print_outlined, askodoxWords(te, 'ప్రింట్', 'Print'),
              (invoice) => askodoxPrintInvoice(context, ref, invoice, businessId: widget.businessId)),
          const SizedBox(width: 6),
          _button('askodoxTalkBillPdf', Icons.picture_as_pdf_outlined, 'PDF', askodoxShareInvoicePdf),
          const SizedBox(width: 6),
          _button('askodoxTalkBillShare', Icons.share_outlined, askodoxWords(te, 'షేర్', 'Share'),
              (invoice) => _device.invokeMethod<bool>('shareText', <String, Object?>{
                    'text': askodoxReceiptLines(invoice, columns: 32, asciiOnly: false).join('\n'),
                    'title': '${invoice['number'] ?? ''}',
                  })),
        ]),
      ]),
    );
  }
}
