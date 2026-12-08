import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/theme/askodox_look.dart';
import '../home/presentation/question_mic.dart';
import 'yield_math.dart';
import 'yield_store.dart';

/// Owner 2026-12-09 (his own chicken shop): a 2 kg bird gives about 1.5 kg WITH skin (250 g a kg goes) and about
/// 1.3 kg WITHOUT skin (350 g a kg goes); one bird can be 100 g up or down (liver, gizzard). Offered to every shop
/// selling that item as a STARTING TIP: used only after the owner's yes, then replaced by his own weighed lots.
/// Data only -- a new item's tip is one more row, never new code.
const askodoxYieldTips = <String, AskodoxYieldGuide>{
  'chicken': AskodoxYieldGuide(withSkinBp: 7500, skinlessBp: 6500, spreadGrams: 100),
};

/// The words said for a lot ("50 కోళ్ళు, 100 కిలో, రేటు 120" / "50 birds 100 kg rate 120"). Zero = not said.
({int count, int liveGrams, int ratePaise}) askodoxParseLotWords(String text) {
  final t = text.toLowerCase().replaceAll(',', ' ');
  int count = 0, live = 0, rate = 0;
  final c = RegExp(r'(\d+)\s*(?:కోళ్ళు|కోళ్లు|కోడి|కోళ్|కోడిపిల్ల|birds?|hens?|pieces?|ముక్కలు)').firstMatch(t);
  if (c != null) count = int.parse(c.group(1)!);
  final k = RegExp(r'(\d+(?:\.\d+)?)\s*(?:కిలోలు|కిలో|కేజీలు|కేజీ|kgs?|kilo)').firstMatch(t);
  if (k != null) live = askodoxYieldParseGrams(k.group(1)!);
  final r = RegExp(r'(?:రేటు|రేట్|rate|ధర)\s*₹?\s*(\d+(?:\.\d+)?)').firstMatch(t) ??
      RegExp(r'₹\s*(\d+(?:\.\d+)?)').firstMatch(t) ??
      RegExp(r'(\d+(?:\.\d+)?)\s*(?:రూపాయలు|రూ|rs|rupees)').firstMatch(t);
  if (r != null) rate = askodoxYieldParsePaise(r.group(1)!);
  return (count: count, liveGrams: live, ratePaise: rate);
}

/// What should come out of [liveGrams] at [bp], give or take [spreadGrams] a piece ([count] pieces; with no count,
/// one piece is taken as 2 kg).
({int mid, int low, int high}) askodoxGuideRange(int liveGrams, int count, int bp, int spreadGrams) {
  final mid = askodoxYieldRoundDiv(liveGrams * bp, 10000);
  final guessed = liveGrams <= 0 ? 0 : askodoxYieldRoundDiv(liveGrams, 2000);
  final pieces = count > 0 ? count : (liveGrams > 0 && guessed < 1 ? 1 : guessed);
  final spread = pieces * spreadGrams;
  return (mid: mid, low: mid - spread > 0 ? mid - spread : 0, high: mid + spread);
}

/// The evening check: sold + left on the scale - the morning stock = what today's lots gave. 'low' when it is under
/// the guide's lowest (something went missing), 'ok' inside, 'high' above; null when there is nothing to check.
String? askodoxGuideCheck(AskodoxYieldGuide guide, AskodoxYieldBook book, String item, String day) {
  final close = book.dayOf(item, day);
  final lots = [for (final b in book.of(item)) if (b.day == day) b];
  if (close == null || lots.isEmpty) return null;
  final live = lots.fold(0, (s, b) => s + b.liveGrams), count = lots.fold(0, (s, b) => s + b.count);
  final range = askodoxGuideRange(live, count, guide.withSkinBp, guide.spreadGrams);
  final accounted = close.soldGrams + close.actualGrams - close.openingGrams;
  if (accounted <= 0) return null;
  return accounted < range.low ? 'low' : (accounted > range.high ? 'high' : 'ok');
}

/// The owner's own share from his last weighed lots (at least 5), when it is 2% or more away from the guide.
int? askodoxLearnedYield(AskodoxYieldBook book, String item, AskodoxYieldGuide guide) {
  final mine = book.yields(item, count: 7);
  if (mine.length < 5) return null;
  final avg = askodoxYieldRoundDiv(mine.fold(0, (s, y) => s + y), mine.length);
  return (avg - guide.withSkinBp).abs() >= 200 ? avg : null;
}

/// The card on top of the yield page: the tip (yes / no / stop), then "say today's lot" with the forecast for both
/// forms, the evening check and what the owner's own lots teach.
class AskodoxYieldGuideCard extends ConsumerStatefulWidget {
  const AskodoxYieldGuideCard({super.key, required this.businessId, required this.item});
  final String businessId, item;

  @override
  ConsumerState<AskodoxYieldGuideCard> createState() => _AskodoxYieldGuideCardState();
}

class _AskodoxYieldGuideCardState extends ConsumerState<AskodoxYieldGuideCard> {
  final _words = TextEditingController();
  bool _notNow = false;

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  String get _today => askodoxYieldDayKey(ref.read(askodoxYieldClockProvider)());

  Widget _card(List<Widget> children, {Key? key}) => Card(
        key: key,
        child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children)),
      );

  Widget _yesNoStop({required VoidCallback yes, required String keyPrefix}) {
    final te = _te;
    return Wrap(spacing: 8, runSpacing: 6, children: [
      FilledButton(key: Key('${keyPrefix}Yes'), onPressed: yes, child: Text(te ? 'అవును' : 'Yes')),
      OutlinedButton(
          key: Key('${keyPrefix}No'), onPressed: () => setState(() => _notNow = true), child: Text(te ? 'కాదు' : 'No')),
      OutlinedButton(
          key: Key('${keyPrefix}Stop'),
          onPressed: () => ref.read(askodoxYieldProvider.notifier).stopGuide(widget.businessId, widget.item),
          child: Text(te ? 'ఆపు' : 'Stop')),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final book = ref.watch(askodoxYieldProvider).book(widget.businessId);
    final guide = book.guides[widget.item];
    final tip = askodoxYieldTips[widget.item];
    if (guide == null) {
      if (tip == null || _notNow || book.guideOff.contains(widget.item)) return const SizedBox.shrink();
      return _card(key: const Key('askodoxYieldTip'), [
        Text(
            te
                ? 'ఒక చికెన్ షాప్ అనుభవం: 2 కిలో కోడికి స్కిన్ తో సుమారు 1.5 కిలో, స్కిన్ లేకుండా 1.3 కిలో వస్తుంది '
                    '(ఒక్కో కోడికి 100 గ్రా అటు ఇటు). ఈ లెక్క వాడనా? మీ కోళ్లు తూకం వేశాక మీ లెక్కకి మారుతుంది.'
                : 'From a chicken shop: a 2 kg bird gives about 1.5 kg with skin and 1.3 kg without skin (100 g up or '
                    'down a bird). Use this? It moves to your own numbers once you weigh your lots.',
            style: const TextStyle(height: 1.4)),
        const SizedBox(height: 10),
        _yesNoStop(
            keyPrefix: 'askodoxYieldTip',
            yes: () => ref.read(askodoxYieldProvider.notifier).setGuide(widget.businessId, widget.item, tip)),
      ]);
    }
    final lot = askodoxParseLotWords(_words.text);
    final learned = askodoxLearnedYield(book, widget.item, guide);
    final check = askodoxGuideCheck(guide, book, widget.item, _today);
    final min = book.minProfit[widget.item] ?? 0;
    return _card(key: const Key('askodoxYieldGuide'), [
      Text(te ? 'ఈరోజు కొన్న కోళ్లు చెప్పండి' : 'Say today\'s lot', style: const TextStyle(fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      Row(children: [
        Expanded(
          child: TextField(
            key: const Key('askodoxYieldLotWords'),
            controller: _words,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(hintText: te ? '50 కోళ్ళు, 100 కిలో, రేటు 120' : '50 birds, 100 kg, rate 120'),
          ),
        ),
        AskodoxQuestionMic(
            lang: te ? 'te' : 'en', followCentre: false, onText: (t) => setState(() => _words.text = t)),
      ]),
      if (lot.liveGrams > 0 && lot.ratePaise > 0) ..._forecast(te, guide, lot, min),
      if (check == 'low')
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text(
              te
                  ? 'ఈరోజు కోళ్లకి రావాల్సిన దానికంటే తక్కువ లెక్క తేలింది (అమ్మింది + మిగిలింది). ఎక్కడో తేడా ఉంది, ఒకసారి చూడండి.'
                  : 'Today\'s lots gave less than they should (sold + left). Something is off, please check once.',
              key: const Key('askodoxYieldLeak'),
              style: const TextStyle(color: AskodoxLook.warnText, fontWeight: FontWeight.w700)),
        ),
      if (check == 'ok')
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text(te ? 'ఈరోజు లెక్క సరిపోయింది.' : 'Today\'s count adds up.',
              key: const Key('askodoxYieldCheckOk'), style: const TextStyle(color: AskodoxLook.good)),
        ),
      if (learned != null) ...[
        const SizedBox(height: 10),
        Text(
            te
                ? 'మీ గత కోళ్ల తూకం బట్టి మీకు ${askodoxYieldPercent(learned)} వస్తోంది (ఇప్పుడు ${askodoxYieldPercent(guide.withSkinBp)}). ఇదే వాడనా?'
                : 'Your own weighed lots give ${askodoxYieldPercent(learned)} (now ${askodoxYieldPercent(guide.withSkinBp)}). Use yours?',
            key: const Key('askodoxYieldLearn')),
        const SizedBox(height: 6),
        _yesNoStop(
          keyPrefix: 'askodoxYieldLearn',
          yes: () => ref.read(askodoxYieldProvider.notifier).setGuide(
              widget.businessId,
              widget.item,
              AskodoxYieldGuide(
                  withSkinBp: learned,
                  // Skinless keeps the same gap to with-skin as before.
                  skinlessBp: askodoxYieldRoundDiv(learned * guide.skinlessBp, guide.withSkinBp),
                  spreadGrams: guide.spreadGrams,
                  source: 'own')),
        ),
      ],
    ]);
  }

  List<Widget> _forecast(bool te, AskodoxYieldGuide guide, ({int count, int liveGrams, int ratePaise}) lot, int min) {
    final total = askodoxYieldGoods(lot.liveGrams, lot.ratePaise);
    Widget form(String name, int bp, String key) {
      final r = askodoxGuideRange(lot.liveGrams, lot.count, bp, guide.spreadGrams);
      final cost = askodoxYieldCostPerKg(total, 0, r.mid) ?? 0;
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(key: Key(key), crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(name, style: const TextStyle(fontWeight: FontWeight.w800)),
          Text(te
              ? 'సుమారు ${askodoxYieldKg(r.mid)} కిలో (${askodoxYieldKg(r.low)} – ${askodoxYieldKg(r.high)}) · కిలో ఖర్చు ${askodoxYieldRupees(cost)}'
              : 'About ${askodoxYieldKg(r.mid)} kg (${askodoxYieldKg(r.low)} – ${askodoxYieldKg(r.high)}) · cost a kg ${askodoxYieldRupees(cost)}'),
          if (min > 0)
            Text(te ? 'మీ లాభంతో అమ్మే రేటు: ${askodoxYieldRupees(cost + min)}' : 'Selling rate with your profit: ${askodoxYieldRupees(cost + min)}',
                style: const TextStyle(color: AskodoxLook.accentText, fontWeight: FontWeight.w700)),
        ]),
      );
    }

    return [
      const SizedBox(height: 4),
      Text(te ? 'మొత్తం కొనుగోలు: ${askodoxYieldRupees(total)}' : 'Bought for: ${askodoxYieldRupees(total)}',
          key: const Key('askodoxYieldGuideTotal')),
      form(te ? 'స్కిన్ తో' : 'With skin', guide.withSkinBp, 'askodoxYieldGuideSkin'),
      form(te ? 'స్కిన్ లేకుండా' : 'Without skin', guide.skinlessBp, 'askodoxYieldGuideSkinless'),
      const SizedBox(height: 10),
      FilledButton(
        key: const Key('askodoxYieldGuideSave'),
        onPressed: () async {
          final store = ref.read(askodoxYieldProvider.notifier);
          final now = ref.read(askodoxYieldClockProvider)();
          await store.saveBatch(
              widget.businessId,
              AskodoxYieldBatch(
                  id: 'lot_${now.microsecondsSinceEpoch}', item: widget.item, day: _today, liveGrams: lot.liveGrams,
                  ratePaise: lot.ratePaise, count: lot.count));
          final book = ref.read(askodoxYieldProvider).book(widget.businessId);
          final skinless = te ? 'స్కిన్ లేకుండా' : 'Without skin';
          if (book.formsOf(widget.item).every((f) => f.name != skinless)) {
            await store.saveForm(widget.businessId, widget.item, AskodoxYieldForm(
                name: skinless, yieldBp: askodoxYieldRoundDiv(guide.skinlessBp * 10000, guide.withSkinBp)));
          }
          if (!mounted) return;
          _words.clear();
          setState(() {});
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
              content: Text(te ? 'లాట్ సేవ్ అయింది. తూకం వేశాక అసలు బరువు రాయండి.' : 'Lot saved. Enter the real weight once weighed.')));
        },
        child: Text(te ? 'అవును, ఈ లాట్ సేవ్ చేయి' : 'Yes, save this lot'),
      ),
    ];
  }
}
