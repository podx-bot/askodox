import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/theme/askodox_look.dart';
import '../fast_bill/fast_bill_widgets.dart' show AskodoxBillPad;
import '../home/presentation/question_mic.dart';
import 'yield_math.dart';
import 'yield_store.dart';
import '../../core/i18n/app_words.dart';
import '../../shared/widgets/card_away.dart';

/// A rough share: a 2 kg bird gives about 1.5 kg WITH skin (250 g a kg goes) and about 1.3 kg WITHOUT skin (350 g a kg
/// goes); one bird can be 100 g up or down (liver, gizzard). Offered as a STARTING ESTIMATE: used only after the owner's
/// yes, then replaced by his own weighed lots. It is always called an estimate, never some shop's experience (owner
/// 2026-12-16: "telling one shop's numbers to another is giving away its secret").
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

/// A lone number said or typed ("120", "120 రూపాయలు") answers the question on the screen: 0 = kg, 1 = rate, 2 = count.
/// A full sentence fills everything it names. Returns the lot with what is now known.
({int count, int liveGrams, int ratePaise}) askodoxLotAnswer(
    ({int count, int liveGrams, int ratePaise}) lot, int asking, String said) {
  final heard = askodoxParseLotWords(said);
  var out = (
    count: heard.count > 0 ? heard.count : lot.count,
    liveGrams: heard.liveGrams > 0 ? heard.liveGrams : lot.liveGrams,
    ratePaise: heard.ratePaise > 0 ? heard.ratePaise : lot.ratePaise,
  );
  final answered = switch (asking) { 0 => heard.liveGrams > 0, 1 => heard.ratePaise > 0, _ => heard.count > 0 };
  final numbers = RegExp(r'\d+(?:\.\d+)?').allMatches(said).toList();
  if (!answered && numbers.length == 1 && heard.count == 0 && heard.liveGrams == 0 && (heard.ratePaise == 0 || asking == 1)) {
    final n = numbers.first.group(0)!;
    out = switch (asking) {
      0 => (count: out.count, liveGrams: askodoxYieldParseGrams(n), ratePaise: out.ratePaise),
      1 => (count: out.count, liveGrams: out.liveGrams, ratePaise: askodoxYieldParsePaise(n)),
      _ => (count: double.parse(n).round(), liveGrams: out.liveGrams, ratePaise: out.ratePaise),
    };
  }
  return out;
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

  static const empty = (count: 0, liveGrams: 0, ratePaise: 0);

  @override
  ConsumerState<AskodoxYieldGuideCard> createState() => _AskodoxYieldGuideCardState();
}

class _AskodoxYieldGuideCardState extends ConsumerState<AskodoxYieldGuideCard> {
  /// Today's lot, one question at a time (owner 2026-12-16: "I said the rate, then I did not know what to do next").
  var _lot = AskodoxYieldGuideCard.empty;
  String _typed = '';
  String _heard = '';
  bool _noCount = false;
  bool _notNow = false;

  /// సరిచెయ్యి on a yield question: the with-skin share being changed with − / + (null = not changing).
  int? _editBp;

  /// 0 how many kilos · 1 the rate · 2 how many birds (may be skipped) · 3 all said.
  int get _asking => _lot.liveGrams <= 0 ? 0 : (_lot.ratePaise <= 0 ? 1 : (_lot.count <= 0 && !_noCount ? 2 : 3));

  void _answer(String said) {
    final next = askodoxLotAnswer(_lot, _asking, said);
    setState(() {
      _heard = next == _lot && said.trim().isNotEmpty ? said.trim() : '';
      _lot = next;
      _typed = '';
    });
  }

  void _clear() => setState(() {
        _lot = AskodoxYieldGuideCard.empty;
        _typed = _heard = '';
        _noCount = false;
      });

  bool get _te => Localizations.localeOf(context).languageCode == 'te';
  String get _today => askodoxYieldDayKey(ref.read(askodoxYieldClockProvider)());

  Widget _card(List<Widget> children, {Key? key}) => Card(
        key: key,
        child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children)),
      );

  /// అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు). [bp] is the with-skin share offered; సరిచెయ్యి shows it
  /// with − / + (1% a tap) and అవును then uses the changed number; కాదు = not now (nothing saved).
  Widget _yesEditNo({required int bp, required void Function(int bp) yes, required String keyPrefix}) {
    final te = _te;
    final edit = _editBp;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (edit != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Wrap(key: Key('${keyPrefix}EditRow'), crossAxisAlignment: WrapCrossAlignment.center, spacing: 4, runSpacing: 4, children: [
            Text(askodoxWords(te, 'స్కిన్‌తో: ', 'With skin: '), style: const TextStyle(fontWeight: FontWeight.w700)),
            OutlinedButton(
                key: Key('${keyPrefix}Less'),
                onPressed: edit > 3000 ? () => setState(() => _editBp = edit - 100) : null,
                child: const Text('−', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900))),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(askodoxYieldPercent(edit),
                  key: Key('${keyPrefix}EditValue'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
            ),
            OutlinedButton(
                key: Key('${keyPrefix}More'),
                onPressed: edit < 9500 ? () => setState(() => _editBp = edit + 100) : null,
                child: const Text('+', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900))),
          ]),
        ),
      Wrap(spacing: 8, runSpacing: 6, children: [
        FilledButton(
            key: Key('${keyPrefix}Yes'),
            onPressed: () {
              final use = _editBp ?? bp;
              setState(() => _editBp = null);
              yes(use);
            },
            child: Text(askodoxWords(te, 'అవును', 'Yes'))),
        OutlinedButton(
            key: Key('${keyPrefix}Edit'),
            onPressed: () => setState(() => _editBp ??= bp),
            child: Text(askodoxWords(te, 'సరిచెయ్యి', 'Change'))),
        OutlinedButton(
            key: Key('${keyPrefix}No'),
            onPressed: () => setState(() {
                  _notNow = true;
                  _editBp = null;
                }),
            child: Text(askodoxWords(te, 'కాదు', 'No'))),
      ]),
    ]);
  }

  /// The guide at [bp] with skin; without skin keeps the same gap as [from].
  static AskodoxYieldGuide _at(AskodoxYieldGuide from, int bp, String source) => AskodoxYieldGuide(
      withSkinBp: bp,
      skinlessBp: askodoxYieldRoundDiv(bp * from.skinlessBp, from.withSkinBp),
      spreadGrams: from.spreadGrams,
      source: source);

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
            askodoxWords(te, 'ఊహించిన లెక్క మాత్రమే: 2 కిలో కోడికి స్కిన్‌తో సుమారు 1.5 కిలో, స్కిన్ లేకుండా 1.3 కిలో రావచ్చు '
                    '(ఒక్కో కోడికి 100 గ్రా అటు ఇటు). దీనితో మొదలుపెట్టనా? మీ కోళ్లు తూకం వేశాక మీ సొంత లెక్కే వాడతాను.', 'Only an estimate: a 2 kg bird may give about 1.5 kg with skin and 1.3 kg without skin (100 g up or '
                    'down a bird). Start with this? It moves to your own numbers once you weigh your lots.'),
            style: const TextStyle(height: 1.4)),
        const SizedBox(height: 10),
        _yesEditNo(
            keyPrefix: 'askodoxYieldTip',
            bp: tip.withSkinBp,
            yes: (bp) => ref
                .read(askodoxYieldProvider.notifier)
                .setGuide(widget.businessId, widget.item, bp == tip.withSkinBp ? tip : _at(tip, bp, 'own'))),
        // For good, in the shop's own yield book; a lot is still written with "New lot came in".
        AskodoxAwayButton(
            id: 'yield-tip', te: te, onPressed: () => unawaited(ref.read(askodoxYieldProvider.notifier).stopGuide(widget.businessId, widget.item))),
      ]);
    }
    final lot = _lot;
    // Today's lot is in: the next job stands on its own card; another lot = "New lot came in".
    final started = book.of(widget.item).any((b) => b.day == _today);
    final learned = _notNow ? null : askodoxLearnedYield(book, widget.item, guide); // కాదు = not now
    final check = askodoxGuideCheck(guide, book, widget.item, _today);
    final min = book.minProfit[widget.item] ?? 0;
    if (started && lot == AskodoxYieldGuideCard.empty && check == null && learned == null) return const SizedBox.shrink();
    return _card(key: const Key('askodoxYieldGuide'), [
      if (!started || lot != AskodoxYieldGuideCard.empty) ..._questions(te, guide, lot, min),
      if (check == 'low')
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text(
              askodoxWords(te, 'ఈరోజు కోళ్లకి రావాల్సిన దానికంటే తక్కువ లెక్క తేలింది (అమ్మింది + మిగిలింది). ఎక్కడో తేడా ఉంది, ఒకసారి చూడండి.', 'Today\'s lots gave less than they should (sold + left). Something is off, please check once.'),
              key: const Key('askodoxYieldLeak'),
              style: TextStyle(color: AskodoxLook.warnText, fontWeight: FontWeight.w700)),
        ),
      if (check == 'ok')
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text(askodoxWords(te, 'ఈరోజు లెక్క సరిపోయింది.', 'Today\'s count adds up.'),
              key: const Key('askodoxYieldCheckOk'), style: TextStyle(color: AskodoxLook.good)),
        ),
      if (learned != null) ...[
        const SizedBox(height: 10),
        Text(
            te
                ? 'మీ గత కోళ్ల తూకం బట్టి మీకు ${askodoxYieldPercent(learned)} వస్తోంది (ఇప్పుడు ${askodoxYieldPercent(guide.withSkinBp)}). ఇదే వాడనా?'
                : askodoxFill('Your own weighed lots give {0} (now {1}). Use yours?', [askodoxYieldPercent(learned), askodoxYieldPercent(guide.withSkinBp)]),
            key: const Key('askodoxYieldLearn')),
        const SizedBox(height: 6),
        _yesEditNo(
          keyPrefix: 'askodoxYieldLearn',
          bp: learned,
          // Skinless keeps the same gap to with-skin as before.
          yes: (bp) => ref.read(askodoxYieldProvider.notifier).setGuide(widget.businessId, widget.item, _at(guide, bp, 'own')),
        ),
      ],
    ]);
  }

  List<Widget> _questions(bool te, AskodoxYieldGuide guide, ({int count, int liveGrams, int ratePaise}) lot, int min) {
    final asking = _asking;
    Widget known(String key, String text, VoidCallback again) => InputChip(
          key: Key(key),
          avatar: Icon(Icons.check_circle, size: 18, color: AskodoxLook.good),
          label: Text(text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          onPressed: again,
        );
    return [
      Text(asking < 3 ? '${asking + 1} / 3 · ${askodoxWords(te, 'ఈరోజు కొన్న కోళ్లు', "Today's lot")}' : (askodoxWords(te, 'ఈరోజు కొన్న కోళ్లు', "Today's lot")),
          style: TextStyle(color: AskodoxLook.muted, fontWeight: FontWeight.w700)),
      if (lot != AskodoxYieldGuideCard.empty)
        Wrap(spacing: 6, children: [
          if (lot.liveGrams > 0)
            known('askodoxYieldSaidKg', '${askodoxYieldKg(lot.liveGrams)} ${te ? 'కిలో' : askodoxWordsFor('kg')}',
                () => setState(() => _lot = (count: lot.count, liveGrams: 0, ratePaise: lot.ratePaise))),
          if (lot.ratePaise > 0)
            known('askodoxYieldSaidRate', '${te ? 'రేటు' : askodoxWordsFor('rate')} ${askodoxYieldRupees(lot.ratePaise)}',
                () => setState(() => _lot = (count: lot.count, liveGrams: lot.liveGrams, ratePaise: 0))),
          if (lot.count > 0)
            known('askodoxYieldSaidCount', '${lot.count} ${te ? 'కోళ్లు' : askodoxWordsFor('birds')}', () => setState(() {
                  _lot = (count: 0, liveGrams: lot.liveGrams, ratePaise: lot.ratePaise);
                  _noCount = false;
                })),
        ]),
      if (asking < 3) ...[
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: Text(
                switch (asking) {
                  0 => askodoxWords(te, 'మొత్తం ఎన్ని కిలోలు?', 'How many kilos in all?'),
                  1 => askodoxWords(te, 'కిలో ఎంతకి కొన్నారు?', 'What did a kilo cost?'),
                  _ => askodoxWords(te, 'ఎన్ని కోళ్లు?', 'How many birds?'),
                },
                key: const Key('askodoxYieldQuestion'),
                style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900)),
          ),
          AskodoxQuestionMic(lang: te ? 'te' : 'en', followCentre: false, onText: _answer),
        ]),
        Text(
            _typed.isEmpty
                ? (askodoxWords(te, 'చెప్పండి లేదా కింద నొక్కండి', 'Say it, or tap below'))
                : (asking == 1 ? '₹$_typed' : '$_typed${asking == 0 ? (te ? ' కిలో' : ' kg') : ''}'),
            key: const Key('askodoxYieldTyped'),
            style: TextStyle(
                fontSize: _typed.isEmpty ? 15 : 30,
                fontWeight: FontWeight.w900,
                color: _typed.isEmpty ? AskodoxLook.muted : AskodoxLook.text)),
        if (_heard.isNotEmpty)
          Text(te ? '"$_heard" అర్థం కాలేదు. ఒక్క నంబర్ చెప్పండి, ఉదా: 120' : askodoxFill('"{0}" was not clear. Say one number, like 120', [_heard]),
              style: TextStyle(color: AskodoxLook.warnText, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        AskodoxBillPad(
            dot: asking < 2,
            onKey: (k) => setState(() {
                  _heard = '';
                  if (k == 'C') {
                    _typed = '';
                  } else if (k == 'del') {
                    _typed = _typed.isEmpty ? '' : _typed.substring(0, _typed.length - 1);
                  } else if (_typed.length < 7 && !(k == '.' && _typed.contains('.'))) {
                    _typed += k;
                  }
                })),
        const SizedBox(height: 8),
        FilledButton(
          key: const Key('askodoxYieldAnswer'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
          onPressed: (double.tryParse(_typed) ?? 0) > 0 ? () => _answer(_typed) : null,
          child: Text(askodoxWords(te, 'తర్వాత', 'Next'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
        ),
        if (asking == 2)
          TextButton(
              key: const Key('askodoxYieldNoCount'),
              onPressed: () => setState(() => _noCount = true),
              child: Text(askodoxWords(te, 'లెక్క పెట్టలేదు, వదిలేయి', 'Not counted, skip'))),
      ] else
        ..._forecast(te, guide, lot, min),
    ];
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
              : askodoxFill('About {0} kg ({1} – {2}) · cost per kg {3}', [askodoxYieldKg(r.mid), askodoxYieldKg(r.low), askodoxYieldKg(r.high), askodoxYieldRupees(cost)])),
          if (min > 0)
            Text(te ? 'మీ లాభంతో అమ్మే రేటు: ${askodoxYieldRupees(cost + min)}' : askodoxFill('Selling rate with your profit: {0}', [askodoxYieldRupees(cost + min)]),
                style: TextStyle(color: AskodoxLook.accentText, fontWeight: FontWeight.w700)),
        ]),
      );
    }

    return [
      const SizedBox(height: 4),
      Text(te ? 'మొత్తం కొనుగోలు: ${askodoxYieldRupees(total)}' : askodoxFill('Bought for: {0}', [askodoxYieldRupees(total)]),
          key: const Key('askodoxYieldGuideTotal'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
      Text(askodoxWords(te, 'ఊహించిన లెక్క (అసలు తూకం కొంచెం వేరుగా ఉండొచ్చు):', 'Estimate (the real weight may differ a little):'),
          style: TextStyle(color: AskodoxLook.muted)),
      form(askodoxWords(te, 'స్కిన్‌తో', 'With skin'), guide.withSkinBp, 'askodoxYieldGuideSkin'),
      form(askodoxWords(te, 'స్కిన్ లేకుండా', 'Without skin'), guide.skinlessBp, 'askodoxYieldGuideSkinless'),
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
          final skinless = askodoxWords(te, 'స్కిన్ లేకుండా', 'Without skin');
          if (book.formsOf(widget.item).every((f) => f.name != skinless)) {
            await store.saveForm(widget.businessId, widget.item, AskodoxYieldForm(
                name: skinless, yieldBp: askodoxYieldRoundDiv(guide.skinlessBp * 10000, guide.withSkinBp)));
          }
          if (!mounted) return;
          _clear();
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
              content: Text(askodoxWords(te, 'సేవ్ అయింది. తర్వాత ఏం చేయాలో పైన ఉంది.', 'Saved. What to do next is at the top.'))));
        },
        child: Text(askodoxWords(te, 'సరే, సేవ్ చేయి', 'OK, save it')),
      ),
    ];
  }
}
