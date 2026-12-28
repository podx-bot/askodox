import 'package:flutter/material.dart';
import 'package:podx/config/theme/askodox_look.dart';

import '../../core/flags/askodox_release_phase.dart';
import 'askodox_mascot.dart';
import '../../core/i18n/app_words.dart';

/// The small "?" next to a field: one press and ASKO explains what to type
/// there, with an example (English / Telugu from the app language). Used on
/// every form so a first-time user never has to guess.
class AskodoxFieldGuideButton extends StatelessWidget {
  const AskodoxFieldGuideButton({
    super.key,
    required this.titleEn,
    required this.titleTe,
    required this.en,
    required this.te,
    this.exampleEn,
    this.exampleTe,
  });

  final String titleEn;
  final String titleTe;
  final String en;
  final String te;
  final String? exampleEn;
  final String? exampleTe;

  @override
  Widget build(BuildContext context) {
    final telugu = Localizations.maybeLocaleOf(context)?.languageCode == 'te';
    return IconButton(
      tooltip: telugu ? 'ఇక్కడ ఏం రాయాలి?' : 'What goes here?',
      icon: Icon(Icons.help_outline, size: 20, color: AskodoxLook.adapt(const Color(0xFF0F5E63))),
      onPressed: () => askodoxShowFieldGuide(
        context,
        title: telugu ? titleTe : askodoxInWords(titleEn),
        text: telugu ? te : askodoxInWords(en),
        example: telugu ? exampleTe : askodoxInWords(exampleEn),
      ),
    );
  }
}

Future<void> askodoxShowFieldGuide(BuildContext context, {required String title, required String text, String? example}) {
  final telugu = Localizations.maybeLocaleOf(context)?.languageCode == 'te';
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Padding(
        key: const Key('askodoxFieldGuideSheet'),
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            if (askodoxGuidesOn)
              const AskodoxMascot(size: 34)
            else
              Icon(Icons.lightbulb_outline_rounded, color: AskodoxLook.adapt(const Color(0xFF0F5E63)), size: 28),
            const SizedBox(width: 10),
            Expanded(child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
          ]),
          const SizedBox(height: 10),
          Text(text, style: const TextStyle(fontSize: 14.5, height: 1.4)),
          if (example != null && example.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: AskodoxLook.adapt(const Color(0xFFEBD9BF)), borderRadius: BorderRadius.circular(10)),
              child: Text('${telugu ? 'ఉదాహరణ' : 'Example'}: $example', style: const TextStyle(fontSize: 13.5)),
            ),
          ],
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(onPressed: () => Navigator.pop(ctx), child: Text(telugu ? 'అర్థమైంది' : 'Got it')),
          ),
        ]),
      ),
    ),
  );
}

/// Guide text for a catalogue detail (attribute spec from the server), built from
/// its own label, kind, options, unit and required flag -- same words for every
/// category, no per-category scripts.
({String en, String te, String? exampleEn, String? exampleTe}) askodoxAttributeGuide(Map spec) {
  final label = (spec['label'] as Map?) ?? const {};
  final en = '${label['en'] ?? spec['key']}';
  final te = '${label['te'] ?? en}';
  final options = [for (final o in (spec['options'] as List? ?? const [])) '$o'];
  final unit = '${spec['unit'] ?? ''}';
  // The person's own words for an answer ("కర్రీ కట్"), never the key it is kept under.
  String said(String option, String lang) {
    final words = (spec['option_words'] as Map?)?[option];
    final word = words is Map ? '${words[lang] ?? ''}' : '';
    return word.isEmpty ? option : word;
  }

  final multi = spec['multi'] == true;
  final required = spec['required'] == true;
  final kind = '${spec['kind'] ?? 'text'}';
  final needEn = required ? 'Customers need this before they buy — please fill it.' : 'Optional, but customers find and trust filled items more.';
  final needTe = required ? 'కొనేవాళ్ళు ముందు ఇదే అడుగుతారు.' : 'తెలియకపోతే వదిలేయండి.';
  switch (kind == 'text' && options.isNotEmpty ? 'choice' : kind) {
    case 'choice':
      return (
        en: '${multi ? 'Tick every one that is true' : 'Pick the one that is true'} for this item: $en. $needEn',
        te: '${multi ? 'మీ దగ్గర ఉన్నవన్నీ నొక్కండి' : 'మీ సరుకుకు సరిపోయేది ఒకటి నొక్కండి'}. $needTe',
        exampleEn: options.isEmpty ? null : options.take(3).join(' / '),
        exampleTe: options.isEmpty ? null : options.take(3).map((o) => said(o, 'te')).join(' / '),
      );
    case 'number':
      return (
        en: 'Type the number for "$en"${unit.isEmpty ? '' : ' in $unit'} — only the number, from the item itself. $needEn',
        te: '$te ఎంతో అంకె రాయండి${unit.isEmpty ? '' : ' ($unit)'}. $needTe',
        exampleEn: unit.isEmpty ? '2' : '2 $unit',
        exampleTe: unit.isEmpty ? '2' : '2 $unit',
      );
    default:
      return (
        en: 'Write "$en" in a few words, as it is on the item or its box. No phone numbers or links. $needEn',
        te: 'సరుకు మీద ఉన్నట్టే రెండు మూడు మాటల్లో రాయండి. $needTe',
        exampleEn: null,
        exampleTe: null,
      );
  }
}
