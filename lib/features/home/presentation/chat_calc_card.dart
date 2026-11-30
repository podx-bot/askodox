import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../config/theme/askodox_look.dart';
import '../../pos/data/pos_repository.dart' show AskodoxJson, askodoxPosInt, askodoxPosList;

/// True when the words may be a spoken sum or bill ("310, 410, 513 ఎంత?", "రాము కి: చికెన్ 2 కేజీ ..."), or the
/// one number that answers the open "rate ఎంత?" question. Only a pre-check: the server (`/api/pos/calc-bill`) decides
/// and answers "no card" for ordinary talk.
bool askodoxLooksLikeCalc(String text, {bool pending = false}) {
  final t = text.trim();
  if (t.isEmpty || t.length > 600) return false;
  final numbers = RegExp(r'\d+').allMatches(t).length;
  if (pending && numbers >= 1) return true;
  if (RegExp(r'బిల్లులు|\bbills\b|హిస్టరీ|history', caseSensitive: false).hasMatch(t) && numbers == 0) return true;
  // Standard measures (owner 2026-11-30): "బిర్యానీ 3 ప్లేట్లకి కొలతలు" / "recipe for 10 plates: ...".
  if (numbers >= 1 && RegExp(r'రెసిపీ|recipe|\bsop\b|కొలతలు|కొలత|measures?', caseSensitive: false).hasMatch(t)) return true;
  return numbers >= 2;
}

String _rupees(int paise) {
  final r = paise / 100;
  final whole = r == r.truncateToDouble();
  return '₹${whole ? r.toInt() : r.toStringAsFixed(2)}';
}

/// The bill made from spoken numbers (owner 2026-11-30): already saved in the person's name, so the card only asks
/// the next step -- WhatsApp or the QR. History cards list the saved bills when asked.
class AskodoxCalcBillCard extends StatefulWidget {
  const AskodoxCalcBillCard({super.key, required this.card, required this.te});

  /// Backend `/api/pos/calc-bill` card: {kind: calc_bill, id, customer, lines[{name, qty, unit, amount_paise}],
  /// total_paise, share_text, pay[{upi_link}]} or {kind: calc_history, bills[], total_paise}.
  final AskodoxJson card;
  final bool te;

  @override
  State<AskodoxCalcBillCard> createState() => _AskodoxCalcBillCardState();
}

class _AskodoxCalcBillCardState extends State<AskodoxCalcBillCard> {
  bool _qr = false;

  AskodoxJson get _c => widget.card;

  String? get _upi {
    for (final p in askodoxPosList(_c['pay'])) {
      final link = '${p['upi_link'] ?? ''}';
      if (link.startsWith('upi://')) return link;
    }
    return null;
  }

  Future<void> _whatsApp() async {
    final text = '${_c['share_text'] ?? ''}';
    await launchUrl(Uri.parse('https://wa.me/?text=${Uri.encodeComponent(text)}'), mode: LaunchMode.externalApplication);
  }

  Widget _box(List<Widget> children) => Container(
        key: ValueKey('askodoxCalcCard-${_c['kind']}'),
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
            color: AskodoxLook.sheet,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AskodoxLook.line, width: 1.5)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );

  Widget _row(String left, String right, {bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Expanded(
              child: Text(left,
                  style: TextStyle(fontSize: bold ? 15 : 14, fontWeight: bold ? FontWeight.w800 : FontWeight.w500, color: AskodoxLook.text))),
          Text(right,
              style: TextStyle(fontSize: bold ? 15 : 14, fontWeight: bold ? FontWeight.w800 : FontWeight.w600, color: AskodoxLook.text)),
        ]),
      );

  String _qty(AskodoxJson line) {
    final qty = line['qty'];
    final unit = '${line['unit'] ?? ''}';
    if (qty == null || (qty is num && qty == 1 && unit.isEmpty)) return '';
    final q = qty is num && qty == qty.truncate() ? '${qty.toInt()}' : '$qty';
    return ' $q${unit.isEmpty ? '' : ' $unit'}';
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    if ('${_c['kind']}' == 'sop') {
      // The person's own standard measures, scaled to what they asked (or just saved).
      final lines = askodoxPosList(_c['lines']);
      final steps = '${_c['steps'] ?? ''}';
      String qty(Object? q) {
        final n = q is num ? q : num.tryParse('$q') ?? 0;
        return n == n.truncate() ? '${n.toInt()}' : n.toStringAsFixed(2).replaceAll(RegExp(r'0+$'), '');
      }
      return _box([
        Text('${_c['name']} · ${qty(_c['batch'])} ${_c['batch_unit'] ?? ''} · v${_c['version'] ?? 1}',
            key: const Key('askodoxSopTitle'),
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AskodoxLook.accentText)),
        const SizedBox(height: 6),
        for (final l in lines) _row('${l['name']}', '${qty(l['qty'])} ${l['unit'] ?? ''}'.trim()),
        if (steps.isNotEmpty) ...[
          const Divider(color: AskodoxLook.line),
          Text(steps, style: const TextStyle(fontSize: 13.5, height: 1.5, color: AskodoxLook.muted)),
        ],
      ]);
    }
    if ('${_c['kind']}' == 'calc_history') {
      final bills = askodoxPosList(_c['bills']);
      return _box([
        for (final b in bills)
          _row('${b['at']}${'${b['customer']}'.isEmpty ? '' : ' · ${b['customer']}'}', _rupees(askodoxPosInt(b['total_paise']))),
        if (bills.isNotEmpty) const Divider(color: AskodoxLook.line),
        _row(te ? 'మొత్తం' : 'Total', _rupees(askodoxPosInt(_c['total_paise'])), bold: true),
      ]);
    }
    final lines = askodoxPosList(_c['lines']);
    final upi = _upi;
    return _box([
      if ('${_c['customer'] ?? ''}'.isNotEmpty)
        Text('${_c['customer']}',
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AskodoxLook.accentText)),
      for (final l in lines) _row('${l['name']}${_qty(l)}', _rupees(askodoxPosInt(l['amount_paise']))),
      const Divider(color: AskodoxLook.line),
      _row(te ? 'మొత్తం' : 'Total', _rupees(askodoxPosInt(_c['total_paise'])), bold: true),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(
          child: FilledButton(
            key: const Key('askodoxCalcWhatsApp'),
            style: FilledButton.styleFrom(
                backgroundColor: AskodoxLook.accent,
                foregroundColor: AskodoxLook.onAccent,
                minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            onPressed: _whatsApp,
            child: const Text('WhatsApp', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: OutlinedButton(
            key: const Key('askodoxCalcQr'),
            style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                side: const BorderSide(color: AskodoxLook.line, width: 1.5),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            onPressed: () => setState(() => _qr = !_qr),
            child: Text(te ? 'QR చూపించు' : 'Show QR', style: const TextStyle(color: AskodoxLook.text)),
          ),
        ),
      ]),
      if (_qr)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: upi == null
              ? TextButton(
                  key: const Key('askodoxCalcAddUpi'),
                  onPressed: () => context.push('/me/payment-methods'),
                  child: Text(te ? 'మీ UPI ఇంకా add చేయలేదు — ఇప్పుడు add చేయండి' : 'Add your UPI first'),
                )
              : Center(
                  child: Container(
                    key: const Key('askodoxCalcQrCode'),
                    padding: const EdgeInsets.all(10),
                    color: AskodoxLook.paperWhite,
                    child: QrImageView(data: upi, size: 200, backgroundColor: AskodoxLook.paperWhite),
                  ),
                ),
        ),
    ]);
  }
}
