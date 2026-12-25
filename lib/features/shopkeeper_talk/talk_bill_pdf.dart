import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../core/i18n/app_words.dart';
import '../../core/pdf/askodox_pdf_text.dart';

/// The bill on paper (owner 2026-12-25: "print it, stick it on the packet and send it; on the phone it looks another
/// way"). Two papers from the ONE bill record: the full bill (A5) and the packet label (10 x 15 cm: from, to, where it
/// comes back). Nothing is on paper that is not in the record.

typedef _Say = pw.Widget Function(String words, double size, {bool bold, double? width});

String _text(Object? value) => '${value ?? ''}'.trim();

List<Map<String, Object?>> _maps(Object? list) =>
    (list as List?)?.whereType<Map>().map((m) => m.cast<String, Object?>()).toList() ?? const [];

/// "Rs 1,240": the built-in PDF letters have no rupee sign.
String askodoxTalkBillRs(Object? value) {
  final n = value is num ? value.round() : 0;
  var s = '${n.abs()}';
  if (s.length > 3) {
    final tail = s.substring(s.length - 3);
    s = '${s.substring(0, s.length - 3).replaceAllMapped(RegExp(r'(\d)(?=(\d\d)+$)'), (m) => '${m[1]},')},$tail';
  }
  return '${n < 0 ? '- ' : ''}Rs $s';
}

/// Builds twice: the first round only collects the words that must be drawn by the phone (Telugu and the like).
Future<Uint8List> _paper(void Function(pw.Document doc, _Say say) draw, {required bool compress}) async {
  final drawn = AskodoxPdfText();
  final wanted = <(String, double, bool, double?)>[];
  final first = pw.Document();
  draw(first, (words, size, {bold = false, width}) {
    wanted.add((words, size, bold, width));
    return pw.SizedBox();
  });
  await first.save(); // a page is only built when the document is saved
  for (final (words, size, bold, width) in wanted) {
    await drawn.want(words, size, bold: bold, maxWidth: width);
  }
  final doc = pw.Document(compress: compress);
  draw(doc, (words, size, {bold = false, width}) {
    final written = drawn.text(words, pw.TextStyle(fontSize: size, fontWeight: bold ? pw.FontWeight.bold : null), bold: bold, maxWidth: width);
    // Its own height, at the start: a drawn word pulled to the full width would leave gaps above and below.
    return width == null ? written : pw.SizedBox(width: width, child: pw.Align(alignment: pw.Alignment.topLeft, heightFactor: 1, child: written));
  });
  return doc.save();
}

/// [place] = where it goes now (it may have been changed after the yes).
Future<Uint8List> askodoxTalkBillPdf(Map<String, Object?> bill, {required bool te, String place = '', bool compress = true}) {
  const wide = 360.0;
  final buyer = bill['buyer'] is Map ? (bill['buyer']! as Map).cast<String, Object?>() : const <String, Object?>{};
  num n(String key) => bill[key] is num ? bill[key]! as num : 0;
  return _paper((doc, say) {
    pw.Widget pair(String name, String value, {bool bold = false, double size = 10}) => pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
          child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            say(name, size, bold: bold, width: 230),
            say(value, size, bold: bold),
          ]),
        );
    pw.Widget fact(String name, String value) => pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
          child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [say(name, 9.5, width: 120), say(value, 10, bold: true, width: 235)]),
        );
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a5,
      margin: const pw.EdgeInsets.all(28),
      build: (_) => [
        say(_text(bill['shop']), 17, bold: true, width: wide),
        if (_text(bill['shop_address']).isNotEmpty) say(_text(bill['shop_address']), 10, width: wide),
        pw.SizedBox(height: 4),
        say(askodoxWords(te, 'డెమో బిల్లు: నిజమైన ఆర్డర్ కాదు, పన్ను బిల్లు కాదు', 'Demo bill: not a real order, not a tax invoice'), 8.5, width: wide),
        pw.Divider(thickness: 0.7),
        if (_text(bill['no']).isNotEmpty) fact(askodoxWords(te, 'బిల్లు నంబర్', 'Bill number'), _text(bill['no'])),
        if (_text(bill['date']).isNotEmpty) fact(askodoxWords(te, 'తేదీ', 'Date'), _text(bill['date'])),
        if (_text(buyer['name']).isNotEmpty) fact(askodoxWords(te, 'కస్టమర్ పేరు', 'Customer'), _text(buyer['name'])),
        if (_text(buyer['phone']).isNotEmpty) fact(askodoxWords(te, 'ఫోన్', 'Phone'), _text(buyer['phone'])),
        if (place.isNotEmpty) fact(askodoxWords(te, 'అడ్రస్', 'Address'), place),
        for (final d in _maps(bill['details']))
          if (_text(d['value']).isNotEmpty) fact(_text(d['label']), _text(d['value'])),
        if (_text(bill['note']).isNotEmpty) fact(askodoxWords(te, 'గమనిక', 'Note'), _text(bill['note'])),
        pw.Divider(thickness: 0.7),
        for (final line in _maps(bill['lines'])) ...[
          pair([_text(line['name']), _text(line['option'])].where((t) => t.isNotEmpty).join(', '), askodoxTalkBillRs(line['amount']), bold: true),
          pw.Text('${line['qty'] ?? 1} x ${askodoxTalkBillRs(line['price'])}', style: const pw.TextStyle(fontSize: 9)),
          pw.SizedBox(height: 3),
        ],
        pw.Divider(thickness: 0.4),
        if (n('off') > 0) pair(_text(bill['offer']), askodoxTalkBillRs(-n('off'))),
        if (bill['delivery'] == true)
          pair(askodoxWords(te, 'డెలివరీ', 'Delivery'),
              n('delivery_fee') == 0 ? askodoxWords(te, 'ఉచితం', 'Free') : askodoxTalkBillRs(n('delivery_fee'))),
        pair(askodoxWords(te, 'కట్టాల్సింది', 'To pay'), askodoxTalkBillRs(n('total')), bold: true, size: 13),
        if (n('saved_all') > 0) pair(askodoxWords(te, 'మొత్తం తగ్గింది', 'Saved in all'), askodoxTalkBillRs(n('saved_all'))),
        if (_text(bill['rules']).isNotEmpty) ...[
          pw.Divider(thickness: 0.4),
          say(askodoxWords(te, 'షాప్ నియమాలు', 'Shop rules'), 9, bold: true, width: wide),
          say(_text(bill['rules']), 9, width: wide),
        ],
      ],
    ));
  }, compress: compress);
}

/// The paper stuck on the packet: big enough to read from a hand's distance. FROM / TO / RETURN stand in English too,
/// because a parcel passes through hands that may not read the shop's language.
Future<Uint8List> askodoxTalkLabelPdf(Map<String, Object?> bill, {required bool te, String place = '', bool compress = true}) {
  const wide = 248.0;
  final buyer = bill['buyer'] is Map ? (bill['buyer']! as Map).cast<String, Object?>() : const <String, Object?>{};
  final pin = RegExp(r'(?<!\d)[1-9]\d{5}(?!\d)').allMatches(place).lastOrNull?.group(0) ?? '';
  final shop = _text(bill['shop']), from = _text(bill['shop_address']), no = _text(bill['no']);
  // How many, never what: medicines and private things are nobody's business on the way. The bill goes inside.
  final count = _maps(bill['lines']).fold<int>(0, (sum, l) => sum + (l['qty'] is num ? (l['qty']! as num).round() : 1));
  String both(String telugu, String english) => te ? '$english / $telugu' : english;
  return _paper((doc, say) {
    pw.Widget part(List<pw.Widget> inside, {bool strong = false}) => pw.Container(
          width: 263,
          padding: const pw.EdgeInsets.all(7),
          decoration: pw.BoxDecoration(border: pw.Border.all(width: strong ? 1.6 : 0.6)),
          child: pw.Column(mainAxisSize: pw.MainAxisSize.min, crossAxisAlignment: pw.CrossAxisAlignment.start, children: inside),
        );
    doc.addPage(pw.Page(
      pageFormat: const PdfPageFormat(100 * PdfPageFormat.mm, 150 * PdfPageFormat.mm),
      margin: const pw.EdgeInsets.all(10),
      build: (_) => pw.FittedBox(
        fit: pw.BoxFit.scaleDown,
        alignment: pw.Alignment.topCenter,
        child: pw.SizedBox(
          width: 263,
          child: pw.Column(mainAxisSize: pw.MainAxisSize.min, crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            part([
              say(both('ఎవరికి', 'TO'), 9, width: wide),
              say(_text(buyer['name']), 17, bold: true, width: wide),
              pw.SizedBox(height: 2),
              say(place, 13, width: wide),
              pw.SizedBox(height: 4),
              if (pin.isNotEmpty) say('PIN $pin', 20, bold: true),
              if (_text(buyer['phone']).isNotEmpty) say('Phone ${buyer['phone']}', 14, bold: true),
            ], strong: true),
            pw.SizedBox(height: 6),
            part([
              say(both('ఎవరి నుంచి', 'FROM'), 9, width: wide),
              say(shop, 12, bold: true, width: wide),
              if (from.isNotEmpty) say(from, 10, width: wide),
            ]),
            pw.SizedBox(height: 6),
            part([
              say(both('చేరకపోతే, తిరిగి పంపాలంటే', 'RETURN TO'), 9, width: wide),
              say([shop, from].where((t) => t.isNotEmpty).join(', '), 10, width: wide),
              if (_text(bill['rules']).isNotEmpty) say(_text(bill['rules']), 8, width: wide),
            ]),
            pw.SizedBox(height: 6),
            say('${askodoxWords(te, 'వస్తువులు (వివరాలు లోపలి బిల్లులో)', 'Items (details on the bill inside)')}: $count', 9.5, width: wide),
            if (_text(bill['date']).isNotEmpty) say(_text(bill['date']), 9),
            if (no.isNotEmpty) ...[
              pw.SizedBox(height: 6),
              pw.Center(child: pw.BarcodeWidget(barcode: pw.Barcode.code128(), data: no, width: 210, height: 44, textStyle: const pw.TextStyle(fontSize: 9))),
            ],
            pw.SizedBox(height: 4),
            say(askodoxWords(te, 'డెమో: నిజమైన పార్సిల్ కాదు', 'DEMO: not a real parcel'), 9, bold: true, width: wide),
          ]),
        ),
      ),
    ));
  }, compress: compress);
}
