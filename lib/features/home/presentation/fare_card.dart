import 'package:flutter/material.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';
import '../../../shared/widgets/more_note.dart';

/// A ride / parcel price question ("Vuyyuru nunchi Vijayawada ki auto entha", "tata ace 12 km entha") -- owner
/// 2026-12-01. The server decides; this only keeps ordinary talk away from it.
bool askodoxLooksLikeFare(String text, {bool pending = false}) {
  final t = text.toLowerCase();
  if (t.length > 300) return false;
  final km = RegExp(r'\d+(\.\d+)?\s*(km|కి\.?\s*మీ|కిలోమీటర్)').hasMatch(t);
  if (pending && km) return true;
  final price = RegExp(r'ఎంత|ఖర్చు|రేటు|ధర|ఛార్జ్|fare|price|cost|charge|how much|kitna|कितना|किराया|kiraya|entha').hasMatch(t);
  final vehicle = RegExp(r'bike|బైక్|auto|ఆటో|cab|car|taxi|క్యాబ్|కారు|టాక్సీ|ola|uber|rapido|parcel|పార్సెల్|courier|'
          r'tata ace|ace|mini truck|ట్రక్|లారీ|tempo|టెంపో|goods|గూడ్స్|shifting|suv|innova|रिक्शा|ऑटो|कैब|टैक्सी')
      .hasMatch(t);
  final places = RegExp(r'నుంచి|నుండి|nunchi|nundi|from|से|\bse\b|\bto\b').hasMatch(t);
  return price && vehicle && (places || km);
}

/// Vehicle chips + the chosen vehicle's fair / busy / peak price and minimum, every number marked as an estimate.
class AskodoxFareCard extends StatefulWidget {
  const AskodoxFareCard({super.key, required this.card, required this.te, this.onFind});

  final Map<String, Object?> card;
  final bool te;

  /// Owner 2026-12-01: "find a person now" for the chosen vehicle (the AI dispatcher); null = estimate only.
  final ValueChanged<String>? onFind;

  @override
  State<AskodoxFareCard> createState() => _FareCardState();
}

class _FareCardState extends State<AskodoxFareCard> {
  int _pick = 0;

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    final rows = (widget.card['rows'] as List? ?? const []).whereType<Map>().toList();
    if (rows.isEmpty) return const SizedBox.shrink();
    final row = rows[_pick.clamp(0, rows.length - 1)];
    final from = '${widget.card['from'] ?? ''}', to = '${widget.card['to'] ?? ''}';
    // Owner 2026-12-22: numbers only (no fair / busy / peak words); the server's advised one is bigger.
    final pick = (row['pick'] as num?)?.toInt() ?? 0;
    final hint = '${widget.card['hint'] ?? ''}';
    Widget price(int i, Object? value) => Expanded(
          child: Text('₹$value',
              key: ValueKey('askodoxFarePrice-$i'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: i == pick ? 22 : 17, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
        );
    return Card(
      key: const Key('askodoxFareCard'),
      margin: const EdgeInsets.only(top: 8, bottom: 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: Text(
                [if (from.isNotEmpty && to.isNotEmpty) '$from → $to', '${widget.card['km']} km'].join(' · '),
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: AskodoxLook.line, borderRadius: BorderRadius.circular(10)),
              child: Text(askodoxWords(te, 'అంచనా', 'Estimate'), style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
            ),
          ]),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (var i = 0; i < rows.length; i++)
              ChoiceChip(
                key: ValueKey('askodoxFareVehicle-${rows[i]['vehicle']}'),
                label: Text('${rows[i]['label']}'),
                selected: i == _pick,
                onSelected: (_) => setState(() => _pick = i),
              ),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            price(0, row['p1'] ?? row['fair']),
            price(1, row['p2'] ?? row['medium']),
            price(2, row['p3'] ?? row['high']),
          ]),
          if (hint.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(hint, key: const Key('askodoxFareHint'), style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
          const SizedBox(height: 8),
          Text(
              te
                  ? 'కనీసం ₹${row['minimum']}${row['max'] != null ? ' · గరిష్ఠం ₹${row['max']}' : ''}'
                  : askodoxFill('Minimum ₹{0}{1}', [row['minimum'], row['max'] != null ? ' · up to ₹${row['max']}' : '']),
              key: const Key('askodoxFareMinimum'), style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          AskodoxMoreNote(te: te, title: askodoxWords(te, 'ఇవి అంచనాలు మాత్రమే', 'These are estimates only'), lines: [
            askodoxWords(te, 'ఇవి Rapido / Ola / Uber / Porter లాంటి యాప్‌లు వాడే పద్ధతిలో (కనీస ధర + కిలోమీటర్‌కి రేటు) వేసిన అంచనాలు. '
                'ASKODOX లో దగ్గర్లో ఉన్నవాళ్ళు తమ రేటు చెబుతారు; ఎవరూ లేకపోతే ఆ మాటే చెప్పి వేరే యాప్ చూపిస్తాం.', 'Estimates made the way apps like Rapido / Ola / Uber / Porter price rides (minimum fare + a rate per km). On ASKODOX nearby people quote their own rate; if nobody is free we say so and show other apps.'),
          ]),
          if (widget.onFind != null) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 56,
              child: FilledButton(
                key: const Key('askodoxFareFind'),
                style: FilledButton.styleFrom(
                    backgroundColor: AskodoxLook.accent,
                    foregroundColor: AskodoxLook.text,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                onPressed: () => widget.onFind!('${row['vehicle']}'),
                child: Text(te ? 'ASKODOX లో ఇప్పుడే వెతుకు · ${row['label']}' : askodoxFill('Find one now on ASKODOX · {0}', [row['label']]),
                    style: const TextStyle(fontWeight: FontWeight.w800)),
              ),
            ),
          ],
        ]),
      ),
    );
  }
}
