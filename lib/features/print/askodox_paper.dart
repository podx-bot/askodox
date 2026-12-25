import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../config/theme/askodox_look.dart';
import '../../core/pdf/askodox_pdf_text.dart';
import '../pos/data/pos_raster.dart' show askodoxPaperDots;
import '../pos/domain/escpos.dart';

/// One content, any paper (owner 2026-12-25: "whichever printer they connect, the print fits that printer; no one
/// default size"). What stands on the paper is a list of [AskodoxPaperRow]; how it is laid out comes from the paper:
/// A3, A4, A5, a parcel label, an 80 or 58 mm roll, or any size a printer names.

/// A paper in millimetres. No [height] = a roll: as long as the content.
class AskodoxPrintSize {
  const AskodoxPrintSize(this.width, [this.height]);
  final double width;
  final double? height;

  /// The sizes to pick from, when the phone cannot ask the printer itself.
  static const known = <String, AskodoxPrintSize>{
    'A4': AskodoxPrintSize(210, 297),
    'A3': AskodoxPrintSize(297, 420),
    'A5': AskodoxPrintSize(148, 210),
    '100 x 150 mm': AskodoxPrintSize(100, 150),
    '80 mm': AskodoxPrintSize(80),
    '58 mm': AskodoxPrintSize(58),
  };

  bool get roll => height == null;
  double get margin => width <= 110 ? 3.5 : width * .065;

  /// Points between the margins.
  double get wide => (width - 2 * margin) * PdfPageFormat.mm;
  bool get narrow => wide < 230;

  /// How big the letters are: content drawn for [base] points grows gently on bigger paper, and never gets too small to read.
  double scaleFor(double base) => wide >= base ? math.sqrt(wide / base) : math.max(.8, wide / base);
}

enum _Kind { text, pair, fact, rule, gap, box, barcode }

class AskodoxPaperRow {
  const AskodoxPaperRow.text(this.left, {this.size = 10, this.bold = false})
      : _kind = _Kind.text, right = '', inside = const [];

  /// Name on the left, amount at the right edge.
  const AskodoxPaperRow.pair(this.left, this.right, {this.size = 10, this.bold = false})
      : _kind = _Kind.pair, inside = const [];

  /// Label, then its value in bold.
  const AskodoxPaperRow.fact(this.left, this.right)
      : _kind = _Kind.fact, size = 10, bold = false, inside = const [];
  const AskodoxPaperRow.rule() : _kind = _Kind.rule, left = '', right = '', size = 0, bold = false, inside = const [];
  const AskodoxPaperRow.gap([this.size = 5]) : _kind = _Kind.gap, left = '', right = '', bold = false, inside = const [];

  /// A frame around [inside]; [bold] = a thick one.
  const AskodoxPaperRow.box(this.inside, {this.bold = false}) : _kind = _Kind.box, left = '', right = '', size = 0;
  const AskodoxPaperRow.barcode(this.left) : _kind = _Kind.barcode, right = '', size = 0, bold = false, inside = const [];

  final _Kind _kind;
  final String left;
  final String right;
  final double size;
  final bool bold;
  final List<AskodoxPaperRow> inside;
}

typedef _Say = pw.Widget Function(String words, double size, bool bold, double? width);

/// What is on the paper and how wide its design was drawn. [single] = it must stay on one page (a label).
class AskodoxPaperContent {
  const AskodoxPaperContent(this.rows, {this.base = 363, this.single = false});
  final List<AskodoxPaperRow> rows;
  final double base;
  final bool single;
}

/// The PDF for exactly this paper.
Future<Uint8List> askodoxPaperPdf(AskodoxPaperContent content, AskodoxPrintSize paper, {bool compress = true}) async {
  // Twice: the first round only collects the words the phone must draw (Telugu and the like).
  final drawn = AskodoxPdfText();
  final wanted = <(String, double, bool, double?)>[];
  final first = pw.Document();
  _draw(first, content, paper, (words, size, bold, width) {
    wanted.add((words, size, bold, width));
    return pw.SizedBox();
  });
  await first.save(); // a page is only built when the document is saved
  for (final (words, size, bold, width) in wanted) {
    await drawn.want(words, size, bold: bold, maxWidth: width);
  }
  final doc = pw.Document(compress: compress);
  _draw(doc, content, paper, (words, size, bold, width) {
    final written = drawn.text(words, pw.TextStyle(fontSize: size, fontWeight: bold ? pw.FontWeight.bold : null), bold: bold, maxWidth: width);
    // Its own height, at the start: a drawn word pulled to the full width would leave gaps above and below.
    return width == null ? written : pw.SizedBox(width: width, child: pw.Align(alignment: pw.Alignment.topLeft, heightFactor: 1, child: written));
  });
  return doc.save();
}

void _draw(pw.Document doc, AskodoxPaperContent content, AskodoxPrintSize paper, _Say say) {
  final k = paper.scaleFor(content.base) * (content.single && !paper.roll ? 1.3 : 1); // a label fills its sticker; too much is shrunk below
  List<pw.Widget> rows(List<AskodoxPaperRow> list, double wide) => [
        for (final r in list)
          switch (r._kind) {
            _Kind.text => say(r.left, r.size * k, r.bold, wide),
            _Kind.gap => pw.SizedBox(height: r.size * k),
            _Kind.rule => pw.Divider(thickness: .6, height: 9 * k),
            _Kind.barcode => pw.Padding(
                padding: pw.EdgeInsets.symmetric(vertical: 4 * k),
                child: pw.BarcodeWidget(
                    barcode: pw.Barcode.code128(), data: r.left, width: math.min(wide, 230 * k), height: 44 * k, textStyle: pw.TextStyle(fontSize: 9 * k))),
            _Kind.box => pw.Container(
                width: wide,
                padding: const pw.EdgeInsets.all(6),
                decoration: pw.BoxDecoration(border: pw.Border.all(width: r.bold ? 1.6 : .6)),
                child: pw.Column(mainAxisSize: pw.MainAxisSize.min, crossAxisAlignment: pw.CrossAxisAlignment.start, children: rows(r.inside, wide - 14))),
            _Kind.pair => pw.Padding(
                padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
                child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                  say(r.left, r.size * k, r.bold, wide * .64),
                  say(r.right, r.size * k, r.bold, null),
                ])),
            _Kind.fact => pw.Padding(
                padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
                child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                  say(r.left, r.size * k * .95, false, wide * (paper.narrow ? .42 : .33)),
                  say(r.right, r.size * k, true, wide * (paper.narrow ? .57 : .66)),
                ])),
          },
      ];
  final margin = pw.EdgeInsets.all(paper.margin * PdfPageFormat.mm);
  final format = PdfPageFormat(paper.width * PdfPageFormat.mm, paper.roll ? double.infinity : paper.height! * PdfPageFormat.mm);
  if (!paper.roll && !content.single) {
    doc.addPage(pw.MultiPage(pageFormat: format, margin: margin, build: (_) => rows(content.rows, paper.wide)));
    return;
  }
  doc.addPage(pw.Page(
    pageFormat: format,
    margin: margin,
    build: (_) {
      final all = pw.SizedBox(
          width: paper.wide,
          child: pw.Column(mainAxisSize: pw.MainAxisSize.min, crossAxisAlignment: pw.CrossAxisAlignment.start, children: rows(content.rows, paper.wide)));
      return paper.roll ? all : pw.FittedBox(fit: pw.BoxFit.scaleDown, alignment: pw.Alignment.topCenter, child: all);
    },
  ));
}

/// The same content for a small roll printer that is connected to ASKODOX itself (58 / 80 mm), as ESC/POS bytes.
/// Drawn as a picture, so every script prints.
Future<Uint8List> askodoxPaperRoll(AskodoxPaperContent content, int paperMm) async {
  final dots = askodoxPaperDots(paperMm);
  final paper = AskodoxPrintSize(paperMm >= 80 ? 80 : 58);
  final image = await _drawn(content, dots, paper.scaleFor(content.base) * dots / paper.wide);
  final height = image.height;
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  image.dispose();
  final mono = askodoxMonochrome(data!.buffer.asUint8List(), dots, height);
  final out = AskodoxEscPos().init();
  for (var row = 0; row < mono.height; row += 255) {
    // Bands of 255 rows: some printers cannot buffer a tall single image.
    final rows = math.min(255, mono.height - row);
    out.raster(Uint8List.sublistView(mono.bytes, row * mono.widthBytes, (row + rows) * mono.widthBytes), widthBytes: mono.widthBytes, height: rows);
  }
  return out.feed(3).cut().bytes();
}

/// The same content as one picture (PNG), for a phone: WhatsApp shows it at once, nothing to open.
Future<Uint8List> askodoxPaperPicture(AskodoxPaperContent content) async {
  final image = await _drawn(content, 1080, 1000 / content.base, edge: 40);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

Future<ui.Image> _drawn(AskodoxPaperContent content, int dots, double k, {double edge = 0}) async {
  final paints = <void Function(ui.Canvas canvas)>[];
  TextPainter words(String text, double size, bool bold, double wide) => TextPainter(
      text: TextSpan(
          text: text.isEmpty ? ' ' : text,
          style: TextStyle(color: AskodoxLook.paperInk, fontSize: size * k, fontWeight: bold ? FontWeight.w700 : FontWeight.w500)),
      textDirection: TextDirection.ltr)
    ..layout(maxWidth: math.max(1, wide));
  double lay(List<AskodoxPaperRow> list, double x, double wide, double y) {
    for (final r in list) {
      switch (r._kind) {
        case _Kind.text:
          final p = words(r.left, r.size, r.bold, wide), at = Offset(x, y);
          paints.add((c) => p.paint(c, at));
          y += p.height;
        case _Kind.gap:
          y += r.size * k;
        case _Kind.rule:
          final from = Offset(x, y + 4 * k), to = Offset(x + wide, y + 4 * k);
          paints.add((c) => c.drawLine(from, to, Paint()..color = AskodoxLook.paperInk..strokeWidth = 2));
          y += 9 * k;
        case _Kind.pair:
        case _Kind.fact:
          final fact = r._kind == _Kind.fact;
          final right = words(r.right, r.size, fact || r.bold, fact ? wide * .57 : wide);
          final left = words(r.left, r.size, r.bold, fact ? wide * .41 : wide - right.width - 8);
          final leftAt = Offset(x, y), rightAt = Offset(fact ? x + wide * .43 : x + wide - right.width, y);
          paints.add((c) {
            left.paint(c, leftAt);
            right.paint(c, rightAt);
          });
          y += math.max(left.height, right.height) + 4;
        case _Kind.box:
          final top = y, thick = r.bold ? 4.0 : 2.0;
          y = lay(r.inside, x + 10, wide - 20, y + 8) + 8;
          final frame = Rect.fromLTRB(x + 2, top, x + wide - 2, y);
          paints.add((c) => c.drawRect(frame, Paint()..color = AskodoxLook.paperInk..style = PaintingStyle.stroke..strokeWidth = thick));
        case _Kind.barcode:
          final high = 60.0, at = y + 8;
          for (final bar in pw.Barcode.code128().make(r.left, width: wide, height: high)) {
            if (bar is pw.BarcodeBar && bar.black) {
              final rect = Rect.fromLTWH(x + bar.left, at + bar.top, bar.width, bar.height);
              paints.add((c) => c.drawRect(rect, Paint()..color = AskodoxLook.paperInk..isAntiAlias = false));
            }
          }
          final p = words(r.left, 9, false, wide), under = Offset(x + (wide - p.width) / 2, at + high + 4);
          paints.add((c) => p.paint(c, under));
          y = at + high + 4 + p.height;
      }
    }
    return y;
  }

  final height = (lay(content.rows, edge, dots - 2 * edge, edge) + edge).ceil() + 8;
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)
    ..drawRect(Rect.fromLTWH(0, 0, dots.toDouble(), height.toDouble()), Paint()..color = AskodoxLook.paperWhite);
  for (final paint in paints) {
    paint(canvas);
  }
  return recorder.endRecording().toImage(dots, height);
}

const _system = MethodChannel('com.askodox.app/print');

/// The phone's own print window: any Wi-Fi / USB / office printer, and the PRINTER says its paper; the content is laid
/// out again for that paper each time it changes. null = this app version has no print window yet.
Future<bool?> askodoxSystemPrint(AskodoxPaperContent content, String name) async {
  _system.setMethodCallHandler((call) async {
    if (call.method != 'layout') return null;
    final size = (call.arguments as Map).cast<String, Object?>();
    double mm(String key) => (size[key]! as num) * .0254; // thousandths of an inch
    return askodoxPaperPdf(content, AskodoxPrintSize(mm('width'), mm('height')));
  });
  try {
    return await _system.invokeMethod<bool>('print', {'name': name}) ?? false;
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return false;
  }
}
