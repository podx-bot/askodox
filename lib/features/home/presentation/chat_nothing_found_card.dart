import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../core/flags/askodox_remote_flags.dart';
import '../../matching/data/universal_match_repository.dart';
import '../../steps/presentation/marketplace_widgets.dart';
import '../../../core/i18n/talk_lines.dart';
import '../../../core/i18n/app_words.dart';

/// Owner 2026-12-20 ("కట్టు"; design docs/designs/nothing-found section 8): a chat search found NOTHING to buy.
///
/// Step 1 -- the closest similar item (one small server call, never for medicines): yes = a real search for it.
/// Step 2 -- ask nearby ASKODOX shops "someone near you wants it" (subject + area only, never the buyer's
/// name or number). Every answer is అవును / సరిచెయ్యి / కాదు (owner 2026-12-20: no ఆపు).
class AskodoxNothingFoundCard extends ConsumerStatefulWidget {
  const AskodoxNothingFoundCard({
    super.key,
    required this.subject,
    required this.dealId,
    required this.lang,
    required this.onSearchFor,
    this.fromSimilar = false,
    this.signedIn = true,
  });

  final String subject;
  final String? dealId;
  final String lang;

  /// Runs a normal chat search for another name (every source again).
  final void Function(String name) onSearchFor;

  /// This search itself came from a step-1 yes: no second suggestion (no loop).
  final bool fromSimilar;
  final bool signedIn;

  @override
  ConsumerState<AskodoxNothingFoundCard> createState() => _AskodoxNothingFoundCardState();
}

enum _Step { loading, similar, ask, asking, done, none, hidden }

class _AskodoxNothingFoundCardState extends ConsumerState<AskodoxNothingFoundCard> {
  _Step _step = _Step.loading;
  List<String> _names = const [];
  int _shops = 0;

  @override
  void initState() {
    super.initState();
    if (widget.fromSimilar) {
      _step = _Step.ask;
    } else {
      _loadNames();
    }
  }

  Future<void> _loadNames() async {
    var names = const <String>[];
    try {
      final answer = await ref.read(universalMatchRepositoryProvider).similarItems(widget.subject, lang: widget.lang);
      names = answer.names;
    } catch (_) {
      names = const [];
    }
    if (!mounted) return;
    setState(() {
      _names = names;
      _step = names.isEmpty ? _Step.ask : _Step.similar;
    });
  }

  Future<void> _ask() async {
    setState(() => _step = _Step.asking);
    ({int shops, int sent})? answer;
    try {
      answer = await ref.read(universalMatchRepositoryProvider).askSellers(widget.dealId ?? '');
    } catch (_) {
      answer = null;
    }
    if (!mounted) return;
    setState(() {
      _shops = answer?.shops ?? 0;
      _step = answer == null ? _Step.none : _Step.done;
      if (answer == null) _failed = true;
    });
  }

  bool _failed = false;

  String _t(String te, String en, String hi) => switch (widget.lang) {
        'te' => te,
        'hi' => hi,
        _ => en,
      };

  @override
  Widget build(BuildContext context) {
    final flags = ref.watch(askodoxRemoteFlagsProvider).valueOrNull ?? AskodoxRemoteFlags.fallback;
    if (!flags.enabled('results.nothing_found') || _step == _Step.hidden) return const SizedBox.shrink();
    final s = widget.subject;
    final ink = AskodoxLook.text;
    final head = _t("'$s' ASKODOX లో కొనడానికి దొరకలేదు.", askodoxSaid("'{0}' was not found for sale on ASKODOX.", [s]),
        "'$s' ASKODOX पर खरीदने के लिए नहीं मिला।");
    final body = <Widget>[];
    switch (_step) {
      case _Step.loading:
        body.add(const Padding(
            padding: EdgeInsets.all(8), child: SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))));
      case _Step.similar:
        final first = _names.first;
        body
          ..add(Text(_t('ఇలాంటిది: $first. అది వెతకనా?', askodoxSaid('Something close: {0}. Shall I search for it?', [first]),
              'इसके जैसा: $first। क्या वह खोजूँ?'), style: TextStyle(color: ink, fontWeight: FontWeight.w700)))
          ..add(const SizedBox(height: 8))
          ..add(AskodoxYesNoStop(
            keyPrefix: 'askodoxSimilar',
            yesLabel: _t('వెతుకు', askodoxSaid('Search'), 'खोजो'),
            editLabel: _t('ఇంకోటి చూపు', askodoxSaid('Another one'), 'दूसरा दिखाओ'),
            noLabel: _t('ఇది కాదు', askodoxSaid('Not this'), 'यह नहीं'),
            noEdit: _names.length < 2,
            onYes: () {
              setState(() => _step = _Step.ask); // the original need can still go to the shops
              widget.onSearchFor(first);
            },
            // the next close name (round the list)
            onEdit: () => setState(() => _names = [..._names.skip(1), _names.first]),
            onNo: () => setState(() => _step = _Step.ask), // not this one: the shops can still be asked
          ));
        if (_names.length > 1) {
          body.add(Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              for (final (i, name) in _names.skip(1).indexed)
                ActionChip(
                  key: Key('askodoxSimilarName-$i'),
                  label: Text(name),
                  onPressed: () {
                    setState(() => _step = _Step.ask);
                    widget.onSearchFor(name);
                  },
                ),
            ]),
          ));
        }
      case _Step.ask:
      case _Step.asking:
        if (!widget.signedIn || (widget.dealId ?? '').isEmpty) {
          body.add(Text(
              _t('మన ASKODOX షాప్‌లను అడగాలంటే ముందు సైన్ ఇన్ చేయండి.', askodoxSaid('Sign in to ask nearby ASKODOX shops for it.'),
                  'आस-पास की ASKODOX दुकानों से पूछने के लिए साइन इन करें।'),
              key: const Key('askodoxAskSellersSignIn'),
              style: TextStyle(color: ink, fontWeight: FontWeight.w700)));
          break;
        }
        body
          ..add(Text(
              _t("మన ASKODOX షాప్‌లను '$s' కావాలి అని అడగనా? మీ పేరు, నంబర్ వెళ్ళవు.",
                  askodoxSaid("Shall I ask nearby ASKODOX shops for '{0}'? Your name and number are not shared.", [s]),
                  "क्या आस-पास की ASKODOX दुकानों से '$s' के लिए पूछूँ? आपका नाम और नंबर नहीं जाएगा।"),
              style: TextStyle(color: ink, fontWeight: FontWeight.w700)))
          ..add(const SizedBox(height: 8))
          ..add(AskodoxYesNoStop(
            keyPrefix: 'askodoxAskSellers',
            yesLabel: _t('అడుగు', askodoxSaid('Ask'), 'पूछो'),
            editLabel: _t('దగ్గరివి చూపు', askodoxSaid('Show similar'), 'मिलता-जुलता दिखाओ'),
            noLabel: _t('వద్దు', askodoxSaid('No'), 'नहीं'),
            // looked already and nothing is close (a medicine never has one): no button that leads nowhere
            noEdit: _names.isEmpty && !widget.fromSimilar,
            busy: _step == _Step.asking,
            onYes: _ask,
            // look at close items again instead of asking the shops
            onEdit: () {
              if (_names.isNotEmpty) {
                setState(() => _step = _Step.similar);
              } else {
                setState(() => _step = _Step.loading);
                _loadNames();
              }
            },
            onNo: () => setState(() => _step = _Step.hidden),
          ));
      case _Step.done:
        body.add(Text(
            _shops > 0
                ? _t("$_shops షాప్‌లకు తెలిసింది. ఎవరైనా 'ఉంది' అంటే మీ రిక్వెస్ట్‌లోనే కనిపిస్తుంది.",
                    askodoxSaid('{0} shop(s) now know. If one says they have it, you will see it in your request.', [_shops]),
                    "$_shops दुकानों को बता दिया। कोई 'है' कहे तो आपकी रिक्वेस्ट में दिखेगा।")
                : _t('ఇప్పుడు దగ్గర్లో సరిపోయే ASKODOX షాప్ లేదు. మీ రిక్వెస్ట్ సేవ్ అయింది.',
                    askodoxSaid('No matching ASKODOX shop nearby yet. Your request is saved.'),
                    'अभी आस-पास कोई सही ASKODOX दुकान नहीं है। आपकी रिक्वेस्ट सेव हो गई।'),
            key: const Key('askodoxAskSellersDone'),
            style: TextStyle(color: ink, fontWeight: FontWeight.w700)));
      case _Step.none:
        body.add(Text(
            _failed
                ? _t(askodoxTalk('ఇప్పుడు షాప్‌లకు అడగలేకపోయాను. కాసేపయ్యాక మళ్ళీ అడగండి.'),
                    'I could not ask the shops right now. Please try again in a while.',
                    'अभी दुकानों से नहीं पूछ पाया। थोड़ी देर बाद फिर कोशिश करें।')
                : '',
            key: const Key('askodoxAskSellersFailed'),
            style: TextStyle(color: ink, fontWeight: FontWeight.w700)));
      case _Step.hidden:
        break;
    }
    return Container(
      key: const Key('askodoxNothingFound'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: AskodoxLook.raised,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AskodoxLook.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.search_off_rounded, size: 18, color: AskodoxLook.warnStrong),
          const SizedBox(width: 8),
          Expanded(child: Text(head, style: TextStyle(color: ink, fontWeight: FontWeight.w800))),
        ]),
        const SizedBox(height: 8),
        ...body,
      ]),
    );
  }
}
