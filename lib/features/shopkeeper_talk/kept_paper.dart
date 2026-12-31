import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../../core/share/askodox_image_share.dart';
import '../../shared/widgets/askodox_app_bar.dart';
import '../print/askodox_paper.dart';
import 'shopkeeper_talk_screen.dart' show askodoxTalkRupees;
import 'talk_bill_pdf.dart';
import 'talk_print.dart';

/// Sends a paper as a picture to WhatsApp (the person picks who gets it); a provider, so tests open nothing.
final askodoxPaperSendProvider = Provider<Future<bool> Function(AskodoxPaperContent paper, String name)>((ref) =>
    (paper, name) async => askodoxShareImage(await askodoxPaperPicture(paper), name: name, packages: askodoxWhatsAppPackages));

/// "OP slip", "ticket", or the bill: the trade's own word.
String askodoxPaperTitle(Map<String, Object?> bill, bool te) {
  final called = '${bill['paper_called'] ?? ''}'.trim();
  return called.isNotEmpty ? called : askodoxWords(te, 'బిల్లు', 'Bill');
}

/// Where it goes, as written on the bill.
String askodoxPaperPlace(Map<String, Object?> bill) =>
    ['${bill['address'] ?? ''}', '${bill['pin'] ?? ''}'].where((t) => t.trim().isNotEmpty).join(' - ');

/// One of the person's own papers, big enough to hold out at a counter (owner 2026-12-25: a patient has no printer, a
/// patient has a phone). WhatsApp is the one big button; printing is only there for who asks for it.
class AskodoxKeptPaperScreen extends ConsumerStatefulWidget {
  const AskodoxKeptPaperScreen({super.key, required this.bill, this.place = ''});
  final Map<String, Object?> bill;
  final String place;

  @override
  ConsumerState<AskodoxKeptPaperScreen> createState() => _AskodoxKeptPaperScreenState();
}

class _AskodoxKeptPaperScreenState extends ConsumerState<AskodoxKeptPaperScreen> {
  String _note = '';
  bool _busy = false;

  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  String get _place => widget.place.isNotEmpty ? widget.place : askodoxPaperPlace(widget.bill);

  Future<void> _send() async {
    final te = _te;
    setState(() {
      _busy = true;
      _note = '';
    });
    var sent = false;
    try {
      sent = await ref.read(askodoxPaperSendProvider)(askodoxTalkBillPaper(widget.bill, te: te, place: _place), 'bill_${widget.bill['no'] ?? ''}');
    } catch (_) {
      // The line below says it.
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!sent) _note = askodoxWords(te, 'పంపడం కుదరలేదు. మళ్ళీ నొక్కండి.', 'It could not be sent. Tap again.');
    });
  }

  Future<void> _print() async {
    final note = await askodoxPrintTalkPaper(context, ref, widget.bill, label: false, place: _place);
    if (mounted && note != null) setState(() => _note = note);
  }

  @override
  Widget build(BuildContext context) {
    final te = _te, b = widget.bill;
    final turn = b['turn'] is Map ? (b['turn']! as Map).cast<String, Object?>() : null;
    final buyer = b['buyer'] is Map ? (b['buyer']! as Map).cast<String, Object?>() : const <String, Object?>{};
    final called = '${b['person_called'] ?? ''}';
    Widget line(String words, double size, {bool bold = false, Color? color}) => words.trim().isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(words,
                textAlign: TextAlign.center,
                style: TextStyle(color: color ?? AskodoxLook.text, fontSize: size, height: 1.3, fontWeight: bold ? FontWeight.w800 : null)));
    Widget fact(String name, Object? value) => '${value ?? ''}'.trim().isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(flex: 2, child: Text(name, style: TextStyle(color: AskodoxLook.muted, fontSize: 16))),
              const SizedBox(width: 8),
              Expanded(flex: 3, child: Text('$value', style: TextStyle(color: AskodoxLook.text, fontSize: 18, fontWeight: FontWeight.w700))),
            ]));
    List<Map<String, Object?>> maps(Object? list) => (list as List?)?.whereType<Map>().map((m) => m.cast<String, Object?>()).toList() ?? const [];
    return Scaffold(
      backgroundColor: AskodoxLook.sheet,
      appBar: AskodoxAppBar(
        title: Text(askodoxPaperTitle(b, te)),
        actions: [
          TextButton(
              key: const Key('askodoxKeptPaperPrint'),
              onPressed: () => unawaited(_print()),
              child: Text(askodoxWords(te, 'ప్రింట్', 'Print'), style: TextStyle(color: AskodoxLook.accentText))),
        ],
      ),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: ListView(key: const Key('askodoxKeptPaper'), padding: const EdgeInsets.fromLTRB(20, 16, 20, 16), children: [
              if (b['cancelled'] == true) line(askodoxWords(te, 'రద్దయింది', 'Cancelled'), 20, bold: true, color: AskodoxLook.bad),
              line('${b['shop'] ?? ''}', 22, bold: true),
              line('${b['shop_address'] ?? ''}', 14, color: AskodoxLook.muted),
              if ('${b['shop_phone'] ?? ''}'.isNotEmpty) line('${askodoxWords(te, 'ఫోన్', 'Phone')} ${b['shop_phone']}', 14, color: AskodoxLook.muted),
              if ('${b['status'] ?? ''}'.isNotEmpty && b['cancelled'] != true) line('${b['status']}', 17, bold: true, color: AskodoxLook.good),
              const SizedBox(height: 10),
              if (turn != null) ...[
                line('${turn['called'] ?? ''}', 16, color: AskodoxLook.muted),
                line('${turn['number'] ?? ''}', 64, bold: true),
                line('${askodoxWords(te, 'అంచనా విజిటింగ్ టైం', 'Estimated visiting time')}: ${turn['at'] ?? ''}', 17, bold: true),
                line(askodoxTalkEstimateLine(te), 13, color: AskodoxLook.muted),
              ],
              line('${buyer['name'] ?? ''}', 24, bold: true),
              if ('${buyer['name'] ?? ''}'.isNotEmpty) line(called.isNotEmpty ? called : askodoxWords(te, 'కస్టమర్ పేరు', 'Customer'), 14, color: AskodoxLook.muted),
              const Divider(),
              for (final d in maps(b['details'])) fact('${d['label']}', d['value']),
              fact(askodoxWords(te, 'ఫోన్', 'Phone'), buyer['phone']),
              for (final l in maps(b['lines']))
                fact(['${l['name'] ?? ''}', if ('${l['option'] ?? ''}'.isNotEmpty) '${l['option']}', '× ${l['qty'] ?? 1}'].join('  '), askodoxTalkRupees(l['amount'])),
              if (b['real'] == true)
                for (final (name, value) in askodoxTalkPaperMoney(b, te, askodoxTalkRupees)) fact(name, value)
              else
                fact(askodoxWords(te, 'మొత్తం', 'Total'), askodoxTalkRupees(b['total'])),
              fact(askodoxWords(te, 'అడ్రస్', 'Address'), _place),
              fact(askodoxWords(te, 'బిల్లు నంబర్', 'Bill number'), b['no']),
              fact(askodoxWords(te, 'షాపు బిల్లు నంబర్', 'The shop\'s bill number'), b['invoice_no']),
              fact(askodoxWords(te, 'తేదీ', 'Date'), b['date']),
              fact(askodoxWords(te, 'నియమాలు', 'Rules'), b['rules']),
              const SizedBox(height: 8),
              line(b['real'] == true ? askodoxTalkPaperKind(b, te) : askodoxWords(te, 'డెమో: నిజమైన ఆర్డర్ కాదు', 'Demo: not a real order'), 13, color: AskodoxLook.muted),
            ]),
          ),
          if (_note.isNotEmpty) Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text(_note, style: TextStyle(color: AskodoxLook.muted))),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
            child: FilledButton(
                key: const Key('askodoxKeptPaperWhatsApp'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                onPressed: _busy ? null : () => unawaited(_send()),
                child: Text(askodoxWords(te, 'WhatsApp లో పంపు', 'Send on WhatsApp'))),
          ),
        ]),
      ),
    );
  }
}
