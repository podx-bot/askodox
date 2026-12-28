import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../../core/pdf/askodox_pdf_share.dart';
import '../pos/data/pos_printer.dart';
import '../print/askodox_paper.dart';
import 'talk_bill_pdf.dart';

/// Hands a printout to the phone's own share sheet (print, WhatsApp, files); a provider, so tests open nothing.
final askodoxTalkPaperProvider = Provider<Future<bool> Function(Uint8List bytes, String name)>((ref) => (bytes, name) => askodoxSharePdf(bytes, name: name));

/// The phone's print window (a provider, so tests open nothing).
final askodoxPrintWindowProvider = Provider<Future<bool?> Function(AskodoxPaperContent paper, String name)>((ref) => askodoxSystemPrint);

/// The full bill, or the paper for the packet, made for the printer they have: the small one connected to ASKODOX by
/// its own width, any other through the phone's print window (the printer says its paper). An app without that window
/// asks the size once and remembers it. [other] = not the last printer: choose again. The answer = one line for the
/// person ('' = nothing to say), null = they went back.
Future<String?> askodoxPrintTalkPaper(BuildContext context, WidgetRef ref, Map<String, Object?> b,
    {required bool label, String place = '', bool other = false}) async {
  final te = Localizations.localeOf(context).languageCode == 'te';
  final paper = label ? askodoxTalkLabelPaper(b, te: te, place: place) : askodoxTalkBillPaper(b, te: te, place: place);
  final name = '${label ? 'label' : 'bill'}_${b['no'] ?? 'demo'}';
  try {
    final small = other ? null : await AskodoxSavedPrinter.load();
    if (small != null) {
      await ref.read(askodoxPrinterTransportProvider).write(small.id, await askodoxPaperRoll(paper, small.paperMm));
      return '${small.name} (${small.paperMm} mm): ${askodoxWords(te, 'ప్రింటర్‌కి పంపాం.', 'Sent to the printer.')}';
    }
    final window = await ref.read(askodoxPrintWindowProvider)(paper, name);
    if (window != null) return '';
    if (!context.mounted) return null;
    final size = await _paperSize(context, te, label: label, ask: other);
    if (size == null || !context.mounted) return null;
    if (await ref.read(askodoxTalkPaperProvider)(await askodoxPaperPdf(paper, AskodoxPrintSize.known[size]!), name)) {
      return '${askodoxWords(te, 'కాగితం సైజ్', 'Paper size')}: $size';
    }
  } on AskodoxPrinterException catch (e) {
    return e.message(te);
  } catch (_) {
    // The line below says it.
  }
  return askodoxWords(te, 'ప్రింట్ కాగితం తయారవలేదు. మళ్ళీ నొక్కండి.', 'The paper could not be made. Tap again.');
}

Future<String?> _paperSize(BuildContext context, bool te, {required bool label, required bool ask}) async {
  final prefs = await SharedPreferences.getInstance();
  final key = 'askodox.print.paper.v1.${label ? 'label' : 'bill'}';
  final kept = prefs.getString(key);
  if (!ask && AskodoxPrintSize.known.containsKey(kept)) return kept;
  if (!context.mounted) return null;
  final size = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(askodoxWords(te, 'మీ ప్రింటర్‌లో ఏ కాగితం ఉంది?', 'Which paper is in your printer?'),
              style: TextStyle(color: AskodoxLook.text, fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          for (final name in AskodoxPrintSize.known.keys)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: OutlinedButton(
                  key: Key('askodoxPaper-$name'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  onPressed: () => Navigator.of(context).pop(name),
                  child: Text(name)),
            ),
        ]),
      ),
    ),
  );
  if (size != null) await prefs.setString(key, size);
  return size;
}
