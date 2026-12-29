import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../shared/widgets/page_boxes.dart';

import '../../guide/guide_watch.dart';
import '../data/pos_repository.dart';
import '../../../core/i18n/app_words.dart';
import '../../../config/theme/askodox_look.dart';

bool askodoxPosTe(BuildContext context) => Localizations.localeOf(context).languageCode == 'te';

String askodoxPosT(BuildContext context, String en, String te) => askodoxPosTe(context) ? te : en;

/// The business the screens below work on (role + permissions come from the server).
final askodoxPosBusinessProvider = FutureProvider.autoDispose.family<AskodoxJson, String>(
    (ref, id) => ref.watch(askodoxPosRepositoryProvider).business(id));

/// Where an item is offered: the item's own choice, else the shop default (pos / online / both).
String askodoxPosChannel(AskodoxJson product, Object? shopDefault) {
  const known = {'pos', 'online', 'both'};
  final own = '${product['channel'] ?? ''}';
  if (known.contains(own)) return own;
  final fallback = '${shopDefault ?? ''}';
  return known.contains(fallback) ? fallback : 'pos';
}

String askodoxPosChannelLabel(String channel, bool te) => switch (channel) {
      'online' => askodoxWords(te, 'ఆన్‌లైన్ మాత్రమే', 'Online only'),
      'both' => askodoxWords(te, 'రెండూ', 'Both'),
      _ => askodoxWords(te, 'షాపులో మాత్రమే', 'POS only'),
    };

bool askodoxPosCan(AskodoxJson business, String permission) =>
    (business['permissions'] as List? ?? const []).map((e) => '$e').contains(permission);

/// Owner 2026-11-20: a staff member sees only the shop tools the owner ticked for them (`tools`; null = all their role
/// allows). The owner always sees everything.
bool askodoxPosToolAllowed(AskodoxJson business, String tool) {
  final tools = business['tools'];
  if (tools is! List || '${business['my_role'] ?? ''}' == 'owner') return true;
  return tools.map((e) => '$e').contains(tool);
}

String askodoxPosToday([DateTime? now]) {
  final d = (now ?? DateTime.now()).toLocal();
  return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

/// A sample answer for a box, by what the box asks (one table for every POS form, en + te), so the
/// example always sits inside the box. Field TYPES, never categories; first match wins.
const _askodoxPosExamples = <(List<String>, String, String)>[
  (['gstin'], '36ABCDE1234F1Z5', '36ABCDE1234F1Z5'),
  (['hsn'], 'the 4-8 digit code on your purchase bill', 'కొనుగోలు బిల్లుపై ఉన్న 4-8 అంకెల కోడ్'),
  (['barcode', 'బార్‌కోడ్'], '8901234567890', '8901234567890'),
  (['batch', 'బ్యాచ్'], 'B2410', 'B2410'),
  (['expiry', 'ఎక్స్‌పైరీ'], '2027-03-31', '2027-03-31'),
  (['phone', 'mobile', 'ఫోన్', 'మొబైల్'], '9876543210', '9876543210'),
  (['utr', 'reference', 'రిఫరెన్స్'], '412345678901', '412345678901'),
  (['bill number', 'బిల్లు నంబర్'], 'INV-2041', 'INV-2041'),
  (['prefix', 'ముందు అక్షరాలు'], 'LK', 'LK'),
  (['telugu name', 'తెలుగు పేరు'], 'కంది పప్పు', 'కంది పప్పు'),
  (['shop name', 'షాపు పేరు'], 'Lakshmi Kirana', 'లక్ష్మీ కిరాణా'),
  (['address', 'చిరునామా'], 'Main Road, near bus stand', 'మెయిన్ రోడ్, బస్టాండ్ దగ్గర'),
  (['reason', 'కారణం'], 'packet was damaged', 'ప్యాకెట్ పగిలింది'),
  (['note', 'నోట్'], 'less spicy', 'తక్కువ కారం'),
  (['tare', 'ట్రే'], '0.150', '0.150'),
  (['weight', 'బరువు'], '1.250', '1.250'),
  (['how many', 'ఎన్ని'], '12', '12'),
  (['stock', 'స్టాక్'], '25', '25'),
  (['credit limit', 'బాకీ పరిమితి'], '5000', '5000'),
  (['quantity', 'qty', 'సంఖ్య', 'పరిమాణం'], '2', '2'),
  (['₹', 'price', 'amount', 'cash', 'cost', 'ధర', 'మొత్తం', 'క్యాష్'], '250', '250'),
  (['name', 'పేరు'], 'Ramesh Stores', 'రమేష్ స్టోర్స్'),
];

(String, String)? askodoxPosFieldExample(String label) {
  final l = label.toLowerCase();
  for (final (keys, en, te) in _askodoxPosExamples) {
    if (keys.any(l.contains)) return (en, te);
  }
  return null;
}

class AskodoxPosField extends StatelessWidget {
  const AskodoxPosField({
    super.key,
    required this.controller,
    required this.label,
    this.number = false,
    this.decimal = true,
    this.hint,
    this.maxLength,
    this.onChanged,
    this.guideEn,
    this.guideTe,
    this.exampleEn,
    this.exampleTe,
  });

  final TextEditingController controller;
  final String label;
  final bool number;
  final bool decimal;
  final String? hint;
  final int? maxLength;
  final ValueChanged<String>? onChanged;

  /// The "?" guide for this field (what to type + example).
  final String? guideEn;
  final String? guideTe;
  final String? exampleEn;
  final String? exampleTe;

  String? _example(BuildContext context) {
    final te = askodoxPosTe(context);
    final en = exampleEn;
    if (en != null && en.isNotEmpty) return te ? 'ఉదా: ${exampleTe ?? en}' : askodoxFill('e.g. {0}', [en]);
    final generic = askodoxPosFieldExample(label);
    if (generic == null) return null;
    return te ? 'ఉదా: ${generic.$2}' : askodoxFill('e.g. {0}', [generic.$1]);
  }

  @override
  Widget build(BuildContext context) {
    // Owner 2026-12-04: every POS box is known to the ONE Ask button, which can fill the page from spoken words.
    final field = AskodoxPageBox(
      controller: controller,
      label: label,
      kind: number ? 'number' : 'text',
      child: Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: controller,
        maxLength: maxLength,
        onChanged: onChanged,
        keyboardType: number ? TextInputType.numberWithOptions(decimal: decimal) : TextInputType.text,
        inputFormatters: number ? [FilteringTextInputFormatter.allow(RegExp(decimal ? r'[0-9.]' : r'[0-9]'))] : null,
        // The example sits INSIDE the box (grey) so nobody has to ask what to write.
        decoration: InputDecoration(
            labelText: label,
            hintText: hint ?? _example(context),
            floatingLabelBehavior: (hint ?? _example(context)) == null ? null : FloatingLabelBehavior.always,
            border: const OutlineInputBorder(),
            isDense: true,
            counterText: ''),
      ),
    ),
    );
    // No "?" icon: the guide on the left offers this text when the person stops on the empty box.
    if (guideEn == null) return field;
    return AskodoxFieldGuideInfo(
      titleEn: label, titleTe: label, en: guideEn!, te: guideTe ?? guideEn!,
      exampleEn: exampleEn, exampleTe: exampleTe ?? exampleEn,
      child: field,
    );
  }
}

class AskodoxPosError extends StatelessWidget {
  const AskodoxPosError({super.key, required this.error, this.onRetry});
  final Object error;
  final VoidCallback? onRetry;

  /// Why it happened + what to do, in one short line (design rule 2026-12-22: an empty / error page always says why
  /// and gives ONE next step).
  static String why(Object error, bool te) {
    final kind = error is AskodoxPosException ? error.kind : '';
    return switch (kind) {
      'network' => askodoxWords(te, 'నెట్ వచ్చాక మళ్ళీ నొక్కండి. మీరు చేసింది పోదు.', 'Tap again when the internet is back. Nothing is lost.'),
      'permission' => askodoxWords(te, 'షాప్ ఓనర్‌ని ఈ పని మీకు ఇవ్వమని అడగండి.', 'Ask the shop owner to give you this job.'),
      'not_found' => askodoxWords(te, 'తీసేసి ఉండొచ్చు లేదా కోడ్ తప్పు అయి ఉండొచ్చు.', 'It may be removed, or the code may be wrong.'),
      'sign_in' => askodoxWords(te, 'మీ నంబర్‌తో సైన్ ఇన్ అయితే కనిపిస్తుంది.', 'Sign in with your number to see it.'),
      _ => askodoxWords(te, 'మళ్ళీ నొక్కండి. అయినా రాకపోతే కింద చాట్‌లో అడగండి.', 'Tap again. If it still fails, ask in the chat below.'),
    };
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final text = error is AskodoxPosException ? (error as AskodoxPosException).message(te) : (askodoxWords(te, 'లోడ్ కాలేదు.', 'Could not load.'));
    final reason = why(error, te);
    final canBack = Navigator.of(context).canPop();
    final tile = ListTile(
      key: const Key('askodoxPosError'),
      leading: const Icon(Icons.error_outline),
      title: Text(text),
      subtitle: Text(reason, style: TextStyle(color: AskodoxLook.muted)),
      trailing: onRetry == null
          ? null
          : ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 110), // long words of some languages took the whole line
              child: TextButton(onPressed: onRetry, child: FittedBox(child: Text(askodoxWords(te, 'మళ్ళీ', 'Retry'))))),
    );
    // Screen Auditor 2026-12-05: inside another list (the business pages) a ListView here had no height and the
    // whole page broke when loading failed. The full empty state only when the space is bounded.
    return LayoutBuilder(
      builder: (context, box) {
        if (!box.hasBoundedHeight) return tile;
        return ListView(padding: const EdgeInsets.fromLTRB(24, 40, 24, 24), children: [
          Column(key: const Key('askodoxPosError'), children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(color: AskodoxLook.raised, shape: BoxShape.circle),
              child: Icon(Icons.error_outline, size: 36, color: AskodoxLook.accentText),
            ),
            const SizedBox(height: 14),
            Text(text, textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            Text(reason, textAlign: TextAlign.center, style: TextStyle(fontSize: 15, color: AskodoxLook.muted, height: 1.4)),
            const SizedBox(height: 18),
            if (onRetry != null)
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                    key: const Key('askodoxPosErrorRetry'),
                    onPressed: onRetry,
                    child: Text(askodoxWords(te, 'మళ్ళీ ప్రయత్నించు', 'Try again'))),
              ),
            if (canBack) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                    key: const Key('askodoxPosErrorBack'),
                    onPressed: () => Navigator.of(context).maybePop(),
                    child: Text(askodoxWords(te, 'వెనక్కి', 'Go back'))),
              ),
            ],
          ]),
        ]);
      },
    );
  }
}

void askodoxPosSnack(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
