import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/theme/askodox_look.dart';
import '../pos/data/pos_repository.dart';
import '../pos/domain/pos_money.dart';
import '../pos/presentation/pos_common.dart';
import '../steps/presentation/step_kit.dart';
import 'print_logic.dart';
import '../../core/i18n/app_words.dart';

/// QR print on the customer's order track page (design section 15.10): the token BIG (said at the counter), the
/// files, and -- for "pay first" -- the pay box: the EXACT amount with its paise (the shop's collect request; the paise
/// let the shop's payment voice match it), whom it goes to (the shop's own UPI), copy the UPI id, open a UPI app, and
/// "కట్టాను". ASKODOX never holds the money and never claims it arrived: only the shop confirms.
class AskodoxPrintTrackCard extends ConsumerStatefulWidget {
  const AskodoxPrintTrackCard({super.key, required this.orderId, required this.order, this.onChanged});

  final String orderId;
  final AskodoxJson order;
  final VoidCallback? onChanged;

  @override
  ConsumerState<AskodoxPrintTrackCard> createState() => _PrintTrackCardState();
}

class _PrintTrackCardState extends ConsumerState<AskodoxPrintTrackCard> {
  AskodoxJson? _pay;
  bool _busy = false;
  bool _said = false;

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  Future<void> _askPay() async {
    final te = askodoxPosTe(context);
    setState(() => _busy = true);
    try {
      final p = await _repo.printPay(widget.orderId);
      if (mounted) setState(() => _pay = p);
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openUpi(String link) async {
    final uri = Uri.tryParse(link);
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  Future<void> _paid() async {
    final te = askodoxPosTe(context);
    setState(() => _busy = true);
    try {
      await _repo.printSaidPaid(widget.orderId);
      if (!mounted) return;
      setState(() => _said = true);
      askodoxPosSnack(context, askodoxWords(te, 'షాప్‌కి చెప్పాం. వాళ్ళ ఖాతాలో చూసి ప్రింట్ చేస్తారు.', 'The shop is told. They check and print.'));
      widget.onChanged?.call();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final p = askodoxPosMap(widget.order['print']);
    final stage = '${widget.order['stage'] ?? ''}';
    final closed = const ['rejected', 'cancelled', 'done'].contains(stage);
    final token = '${p['token'] ?? widget.order['token'] ?? ''}';
    final state = '${p['state'] ?? ''}';
    final billed = p['billed'] == true;
    final pay = _pay ?? (p['pay'] is Map ? askodoxPosMap(p['pay']) : null);
    final payFirst = p['pay_mode'] == 'first' && !billed && !closed && stage != 'placed';
    final said = _said || p['customer_said_paid'] == true;
    final stateLine = switch (state) {
      'printed' => askodoxWords(te, 'ప్రింట్ అయింది ✓ కౌంటర్‌లో తీసుకోండి', 'Printed ✓ collect it at the counter'),
      'printing' => askodoxWords(te, 'ప్రింట్ అవుతోంది…', 'Printing…'),
      'ready' => askodoxWords(te, 'ప్రింట్ కోసం సిద్ధం', 'Ready to print'),
      _ => billed || p['pay_mode'] == 'counter'
          ? (askodoxWords(te, 'షాప్ ప్రింట్ చేస్తుంది', 'The shop will print it'))
          : (askodoxWords(te, 'డబ్బు కట్టాక ప్రింట్ చేస్తారు', 'Printed once you pay')),
    };
    return Container(
      key: const Key('askodoxPrintTrack'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: AskodoxLook.sheet,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: askodoxStepLine, width: 1.5)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (token.isNotEmpty) ...[
          Text(askodoxWords(te, 'మీ టోకెన్', 'Your token'),
              textAlign: TextAlign.center, style: TextStyle(color: askodoxStepMuted, fontWeight: FontWeight.w700)),
          Text(token,
              key: const Key('askodoxPrintToken'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 48, fontWeight: FontWeight.w900, color: askodoxStepInk)),
        ],
        Text(stateLine,
            key: const Key('askodoxPrintState'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: askodoxStepInfo)),
        const SizedBox(height: 8),
        for (final f in askodoxPosList(p['files']))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text('📄 ${f['name']} · ${askodoxPrintFileLine(f, te)}',
                maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: askodoxStepInk)),
          ),
        if (p['files_gone'] == true)
          Text(askodoxWords(te, 'ఫైళ్ళు ASKODOX నుంచి తీసేశాం', 'Your files are removed from ASKODOX'),
              style: TextStyle(fontSize: 12, color: askodoxStepMuted)),
        const SizedBox(height: 6),
        Row(children: [
          Expanded(child: Text(askodoxWords(te, 'మొత్తం', 'Total'), style: const TextStyle(fontWeight: FontWeight.w800))),
          Text(askodoxPaise(askodoxPosInt(p['total_paise'])),
              key: const Key('askodoxPrintTrackTotal'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
        ]),
        if (billed)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: AskodoxStepPill(askodoxWords(te, 'షాప్‌కి డబ్బు అందింది ✓', 'The shop got the money ✓'), kind: 'good'),
          ),
        if (p['pay_mode'] == 'counter' && !billed && !closed)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(askodoxWords(te, 'ప్రింట్ అయ్యాక కౌంటర్‌లో కట్టండి.', 'Pay at the counter after printing.'),
                style: TextStyle(color: askodoxStepMuted)),
          ),
        if (payFirst && pay == null) ...[
          const SizedBox(height: 10),
          FilledButton.icon(
            key: const Key('askodoxPrintPay'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54), backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen)),
            onPressed: _busy ? null : () => unawaited(_askPay()),
            icon: const Icon(Icons.qr_code_2),
            label: Text(askodoxWords(te, 'ఎంత కట్టాలో చూడు', 'See what to pay')),
          ),
        ],
        if (payFirst && pay != null) ...[
          const Divider(height: 22),
          Text(askodoxWords(te, 'ఇంత కట్టండి (పైసలతో సహా)', 'Pay exactly this (with the paise)'),
              textAlign: TextAlign.center, style: TextStyle(color: askodoxStepMuted, fontWeight: FontWeight.w700)),
          Text(askodoxPaise(askodoxPosInt(pay['amount_paise'])),
              key: const Key('askodoxPrintPayAmount'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 34, fontWeight: FontWeight.w900, color: askodoxStepGreenDark)),
          if ('${pay['payee'] ?? ''}'.isNotEmpty)
            Text('${askodoxWords(te, 'ఎవరికి', 'To whom')}: ${pay['payee']}', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700)),
          if ('${pay['upi_id'] ?? ''}'.isNotEmpty)
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Flexible(child: SelectableText('${pay['upi_id']}', style: TextStyle(color: askodoxStepInk))),
              IconButton(
                key: const Key('askodoxPrintCopyUpi'),
                tooltip: askodoxWords(te, 'UPI ID కాపీ', 'Copy the UPI ID'),
                icon: const Icon(Icons.copy),
                onPressed: () {
                  unawaited(Clipboard.setData(ClipboardData(text: '${pay['upi_id']}')));
                  askodoxPosSnack(context, askodoxWords(te, 'కాపీ అయింది', 'Copied'));
                },
              ),
            ]),
          Text(askodoxWords(te, 'డబ్బు నేరుగా షాప్ UPI కి వెళ్తుంది. ASKODOX దగ్గర ఉంచదు.', 'The money goes straight to the shop\'s UPI. ASKODOX never holds it.'),
              textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: askodoxStepMuted)),
          const SizedBox(height: 8),
          if ('${pay['upi_link'] ?? ''}'.isNotEmpty)
            OutlinedButton.icon(
              key: const Key('askodoxPrintOpenUpi'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
              onPressed: () => unawaited(_openUpi('${pay['upi_link']}')),
              icon: const Icon(Icons.payments_outlined),
              label: Text(askodoxWords(te, 'UPI యాప్ తెరువు', 'Open a UPI app')),
            ),
          const SizedBox(height: 8),
          FilledButton(
            key: const Key('askodoxPrintPaid'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
            onPressed: _busy || said ? null : () => unawaited(_paid()),
            child: Text(said ? (askodoxWords(te, '✓ కట్టాను అని చెప్పాం', '✓ You said you paid')) : (askodoxWords(te, 'కట్టాను', 'I have paid'))),
          ),
        ],
      ]),
    );
  }
}
