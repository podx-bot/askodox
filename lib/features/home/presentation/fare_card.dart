import 'package:flutter/material.dart';

import '../../../config/theme/askodox_look.dart';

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
  const AskodoxFareCard({super.key, required this.card, required this.te});

  final Map<String, Object?> card;
  final bool te;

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
    Widget price(String label, Object? value, {bool big = false}) => Expanded(
          child: Column(children: [
            Text('₹$value',
                style: TextStyle(fontSize: big ? 22 : 17, fontWeight: FontWeight.w800, color: AskodoxLook.text)),
            Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11.5, color: AskodoxLook.muted)),
          ]),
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
              child: Text(te ? 'అంచనా' : 'Estimate', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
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
            price(te ? 'సరైన ధర' : 'Fair', row['fair'], big: true),
            price(te ? 'రద్దీలో' : 'Busy', row['medium']),
            price(te ? 'పీక్ సమయం' : 'Peak', row['high']),
          ]),
          const SizedBox(height: 8),
          Text('${te ? 'కనీస ధర' : 'Minimum'}: ₹${row['minimum']}',
              key: const Key('askodoxFareMinimum'), style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(
            te
                ? 'ఇవి Rapido / Ola / Uber / Porter లాంటి యాప్‌లు వాడే పద్ధతిలో (కనీస ధర + కిలోమీటర్‌కి రేటు) వేసిన అంచనాలు. '
                    'అసలు ధర బుక్ చేసే యాప్‌లో చూడండి; ASKODOX ఇంకా రైడ్ బుక్ చేయదు.'
                : 'Estimates in the way apps like Rapido / Ola / Uber / Porter price rides (minimum fare + a rate per km). '
                    'The real price is in the app you book with; ASKODOX does not book rides yet.',
            style: const TextStyle(fontSize: 12, height: 1.35, color: AskodoxLook.muted),
          ),
        ]),
      ),
    );
  }
}
