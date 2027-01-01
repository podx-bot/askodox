import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../../core/net/outbound_clicks.dart';
import '../pos/data/pos_repository.dart';
import '../pos/presentation/pos_common.dart';
import '../steps/presentation/marketplace_widgets.dart' show AskodoxYesNoStop;

/// A trouble about an order stays open until it is settled (owner 2026-12-26; server `order_care.py`). The words, the answers that
/// may be given and every amount come from the server; the shop gives money back, ASKODOX holds none.

/// The keep-it-and-pay-less card shows its own cases: here only what it does not (a person looks, goods go back, money, a cancel).
List<AskodoxJson> askodoxCareToShow(List<AskodoxJson> cases, AskodoxJson fair) => [
      for (final c in cases)
        if (c['by'] != 'fair' || c['state'] == 'no' || c['state'] == 'person' || fair.isEmpty) c,
    ];

const _bold = TextStyle(fontSize: 18, fontWeight: FontWeight.w800);

int _rupeesIn(String words) => int.tryParse(RegExp(r'\d+').firstMatch(words.replaceAll(',', ''))?.group(0) ?? '') ?? 0;

Widget _box({required Key key, required List<Widget> children}) => Container(
      key: key,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: AskodoxLook.sheet, borderRadius: BorderRadius.circular(16), border: Border.all(color: AskodoxLook.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );

/// A few words typed or spoken (the page bar's mic writes where the cursor is), and the button that sends them.
class _Words extends StatelessWidget {
  const _Words({required this.id, required this.controller, required this.label, required this.busy, required this.onSend});
  final String id;
  final TextEditingController controller;
  final String label;
  final bool busy;
  final ValueChanged<String> onSend;

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(children: [
        Expanded(child: TextField(key: Key('$id-box'), controller: controller, minLines: 1, maxLines: 3, maxLength: 300, decoration: InputDecoration(labelText: label, counterText: ''))),
        const SizedBox(width: 8),
        FilledButton(
            key: Key('$id-send'),
            style: FilledButton.styleFrom(minimumSize: const Size(88, 52)),
            onPressed: busy
                ? null
                : () {
                    final words = controller.text.trim();
                    if (words.isNotEmpty) onSend(words);
                  },
            child: Text(askodoxWords(te, 'పంపు', 'Send'))),
      ]),
    );
  }
}

/// The customer's own order: where each trouble stands, its answers, and a box to tell customer care.
class AskodoxOrderCareCard extends ConsumerStatefulWidget {
  const AskodoxOrderCareCard({super.key, required this.orderId, required this.cases, required this.te, required this.onChanged});
  final String orderId;
  final List<AskodoxJson> cases;
  final bool te;
  final Future<void> Function() onChanged;

  @override
  ConsumerState<AskodoxOrderCareCard> createState() => _OrderCareCardState();
}

class _OrderCareCardState extends ConsumerState<AskodoxOrderCareCard> {
  final _edit = TextEditingController(), _tell = TextEditingController();
  bool _can = false, _open = false, _busy = false;
  String _editing = '', _talk = '', _reply = '';

  /// Each complaint's ticket number and where its copy is; they stay after the trouble is settled.
  List<AskodoxJson> _tickets = const [];

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _look();
  }

  @override
  void dispose() {
    _edit.dispose();
    _tell.dispose();
    super.dispose();
  }

  /// Is the care open for this person yet (staff and testers first)?
  Future<void> _look() async {
    try {
      final got = await _repo.orderCare(widget.orderId);
      if (!mounted) return;
      setState(() {
        _can = got['open'] == true;
        _tickets = askodoxPosList(got['tickets']);
      });
    } catch (_) {} // an older server: only what the order itself says is shown
  }

  Future<void> _do(Future<void> Function() call) async {
    setState(() => _busy = true);
    try {
      await call();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(widget.te));
    } catch (_) {
      if (mounted) askodoxPosSnack(context, askodoxWords(widget.te, 'వెళ్ళలేదు. మళ్ళీ నొక్కండి.', 'It was not sent. Tap again.'));
    }
    try {
      await widget.onChanged();
    } catch (_) {}
    if (mounted) await _look();
    if (mounted) setState(() => _busy = false);
  }

  /// The number, when it came, and its copy: the page opens in the browser, where it can be kept, printed or sent on.
  Widget _ticket(AskodoxJson t) {
    final te = widget.te;
    return _box(key: Key('askodoxCareTicket-${t['no']}'), children: [
      Text(askodoxWords(te, 'మీ ఫిర్యాదు', 'Your complaint'), style: TextStyle(color: AskodoxLook.muted, fontWeight: FontWeight.w700)),
      Text('${t[te ? 'te' : 'en'] ?? t['no']}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
      const SizedBox(height: 8),
      OutlinedButton(
          key: Key('askodoxCareCopy-${t['no']}'),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
          onPressed: () => askodoxOpenOutside(context, Uri.parse('${t['url']}?lang=${Localizations.localeOf(context).languageCode}'), source: 'order_care'),
          child: Text(askodoxWords(te, 'ఫిర్యాదు కాపీ చూడండి', 'See the copy of it'))),
    ]);
  }

  void _answer(AskodoxJson c, String answer, {String words = ''}) => _do(() async {
        await _repo.orderCareAnswer('${c['id']}', answer, amount: answer == 'change' ? _rupeesIn(words) * 100 : 0, words: words);
        _editing = '';
        _edit.clear();
      });

  Future<void> _say(String words) => _do(() async {
        final got = await _repo.orderCareTalk(widget.orderId, words, talkId: _talk, language: Localizations.localeOf(context).languageCode);
        _talk = '${got['talk_id'] ?? ''}';
        _reply = '${got['reply'] ?? ''}';
        _tell.clear();
      });

  Widget _case(AskodoxJson c) {
    final te = widget.te, id = '${c['id']}', can = [for (final a in (c['can'] as List? ?? const [])) '$a'];
    final offer = c['state'] == 'offer';
    return _box(key: Key('askodoxCareCase-$id'), children: [
      Text('${c[te ? 'kind_te' : 'kind_en'] ?? ''}', style: TextStyle(color: AskodoxLook.muted, fontWeight: FontWeight.w700)),
      const SizedBox(height: 4),
      Text('${c[te ? 'te' : 'en'] ?? ''}', style: _bold),
      if (can.isNotEmpty) ...[
        const SizedBox(height: 10),
        AskodoxYesNoStop(
            keyPrefix: 'askodoxCare-$id-',
            // Only an offer is something to approve or change; the rest is asked, so the answer stands on the button.
            yesLabel: switch (c['state']) {
              'gave' => askodoxWords(te, 'వచ్చింది', 'It came'),
              'no' => askodoxWords(te, 'అవును, చూడాలి', 'Yes, please'),
              'ok' => askodoxWords(te, 'సరిపోయింది', 'It is fine'),
              'says' => askodoxWords(te, 'సరే', 'OK'),
              _ => null,
            },
            editLabel: c['state'] == 'says' ? askodoxWords(te, 'ఏం సరిపోలేదో చెప్తా', 'I will say what is wrong') : null,
            noLabel: switch (c['state']) {
              'gave' => askodoxWords(te, 'రాలేదు', 'Not come'),
              'no' => askodoxWords(te, 'వద్దు', 'No'),
              'ok' || 'says' => askodoxWords(te, 'సరిపోలేదు', 'Not enough'),
              _ => null,
            },
            noEdit: !can.contains('change'),
            busy: _busy,
            editing: _editing == id,
            onYes: () => _answer(c, 'yes'),
            onEdit: () => setState(() => _editing = _editing == id ? '' : id),
            onNo: () => _answer(c, 'no')),
        if (_editing == id)
          _Words(
              id: 'askodoxCareEdit',
              controller: _edit,
              busy: _busy,
              label: offer ? askodoxWords(te, 'ఎంత తగ్గించాలి? ఉదా: 60', 'How much less? e.g. 60') : askodoxWords(te, 'ఏం సరిపోలేదు? ఉదా: సగమే వచ్చింది', 'What is not right? e.g. only half came'),
              // An offer: their own amount. Anything else: "not settled", with their words for the person who looks.
              onSend: (w) => _answer(c, offer ? 'change' : 'no', words: w)),
      ],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final c in widget.cases) _case(c),
      for (final t in _tickets) _ticket(t),
      if (_can && !_open)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
              key: const Key('askodoxCareOpen'),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => setState(() => _open = true),
              child: Text(askodoxWords(te, 'కస్టమర్ కేర్‌కి చెప్పండి', 'Tell customer care'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
        ),
      if (_can && _open)
        _box(key: const Key('askodoxCareTalk'), children: [
          Text(_reply.isEmpty ? askodoxWords(te, 'ఏమైంది? మీ మాటల్లో చెప్పండి.', 'What happened? Say it in your own words.') : _reply, key: const Key('askodoxCareReply'), style: _bold),
          _Words(id: 'askodoxCareTell', controller: _tell, busy: _busy, label: askodoxWords(te, 'ఉదా: కూర చల్లగా వచ్చింది', 'e.g. the curry came cold'), onSend: _say),
          if (_busy) const LinearProgressIndicator(),
        ]),
    ]);
  }
}

/// The shop's side, on top of its orders: what a customer waits for and no other card here asks.
class AskodoxShopCareStrip extends ConsumerStatefulWidget {
  const AskodoxShopCareStrip({super.key, required this.businessId, required this.te, this.tick = 0});
  final String businessId;
  final bool te;

  /// Any change of it = read again (the orders page was read again).
  final int tick;

  @override
  ConsumerState<AskodoxShopCareStrip> createState() => _ShopCareStripState();
}

class _ShopCareStripState extends ConsumerState<AskodoxShopCareStrip> {
  final _words = TextEditingController();
  List<AskodoxJson> _cases = const [];
  String _asking = '', _answer = '';
  bool _busy = false;

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(AskodoxShopCareStrip old) {
    super.didUpdateWidget(old);
    if (old.tick != widget.tick && !_busy) _load();
  }

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  void _show(AskodoxJson got) {
    if (mounted) setState(() => _cases = [for (final c in askodoxPosList(got['cases'])) if (c['by'] != 'fair') c]);
  }

  Future<void> _load() async {
    try {
      _show(await _repo.shopCare(widget.businessId));
    } catch (_) {} // an older server, or a person who may not see it
  }

  /// "How soon?", "what will you do?": no yes or no answers that, only the shop's own words.
  static bool _ownWords(AskodoxJson c) => c['asks'] == 'words' && c['kind'] != 'cancel' && c['kind'] != 'silent';

  /// "It is on its way" needs words; a part that came needs its amount; the rest is one tap.
  void _tap(AskodoxJson c, String answer) {
    final needsWords = c['asks'] == 'words' && !(answer == 'yes' && (c['kind'] == 'cancel' || c['kind'] == 'silent')) && !(answer == 'no' && c['kind'] == 'silent');
    if (needsWords || answer == 'change') {
      setState(() {
        _asking = _asking == '${c['id']}' && _answer == answer ? '' : '${c['id']}';
        _answer = answer;
      });
    } else {
      _send(c, answer);
    }
  }

  Future<void> _send(AskodoxJson c, String answer, {String words = ''}) async {
    setState(() => _busy = true);
    try {
      _show(await _repo.shopCareAnswer(widget.businessId, '${c['id']}', answer, seen: askodoxPosInt(c['paise']), words: words, amount: _rupeesIn(words) * 100));
      _asking = '';
      _words.clear();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(widget.te));
      await _load();
    } catch (_) {
      if (mounted) askodoxPosSnack(context, askodoxWords(widget.te, 'వెళ్ళలేదు. మళ్ళీ నొక్కండి.', 'It was not sent. Tap again.'));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final c in _cases)
        _box(key: Key('askodoxShopCare-${c['id']}'), children: [
          Text(['#${c['order_no']}', '${c['customer']}', '${c[te ? 'kind_te' : 'kind_en']}', if ('${c['ticket'] ?? ''}'.isNotEmpty) '${c['ticket']}'].join(' · '), style: TextStyle(color: AskodoxLook.muted, fontWeight: FontWeight.w700)),
          Text('${c['items'] ?? ''}'),
          if ('${c['words'] ?? ''}'.isNotEmpty) Text('“${c['words']}”'),
          const SizedBox(height: 4),
          Text('${c[te ? 'te' : 'en'] ?? ''}', style: _bold),
          if (c['with_person'] == true)
            Text(askodoxWords(te, 'ఇప్పుడు ASKODOX మనిషి కూడా చూస్తున్నారు.', 'An ASKODOX person looks at it too now.'), style: TextStyle(color: AskodoxLook.muted)),
          const SizedBox(height: 10),
          if (_ownWords(c))
            FilledButton(
                key: Key('askodoxShopCare-${c['id']}-Yes'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                onPressed: _busy ? null : () => _tap(c, 'yes'),
                child: Text(askodoxWords(te, 'జవాబు చెప్తా', 'I will answer')))
          else
            AskodoxYesNoStop(
              keyPrefix: 'askodoxShopCare-${c['id']}-',
              busy: _busy,
              yesLabel: switch (c['state']) {
                'owed' || 'back' => askodoxWords(te, 'ఇచ్చాను', 'Given'),
                'claimed' => askodoxWords(te, 'వచ్చింది', 'It came'),
                'back_ask' => askodoxWords(te, 'తీసుకుంటా', 'I will take it'),
                _ when c['kind'] == 'paid' => askodoxWords(te, 'వచ్చింది', 'It came'),
                _ => null,
              },
              editLabel: switch (c['state']) {
                'owed' || 'back' => askodoxWords(te, 'కొంతే ఇచ్చాను', 'Only part'),
                'claimed' => askodoxWords(te, 'కొంతే వచ్చింది', 'Only part'),
                _ when c['kind'] == 'paid' => askodoxWords(te, 'కొంతే వచ్చింది', 'Only part'),
                _ => null,
              },
              noLabel: switch (c['state']) {
                'owed' || 'back' => askodoxWords(te, 'ఇవ్వలేదు', 'Not given'),
                'claimed' => askodoxWords(te, 'రాలేదు', 'Not come'),
                'back_ask' => askodoxWords(te, 'తీసుకోను', 'No'),
                _ when c['kind'] == 'paid' => askodoxWords(te, 'రాలేదు', 'Not come'),
                _ => askodoxWords(te, 'వద్దు', 'No'),
              },
              // Take the order / cancel it / take the goods back: yes or no, there is no part of it.
              noEdit: c['state'] == 'back_ask' || c['asks'] == 'words',
              editing: _asking == '${c['id']}' && _answer == 'change',
              onYes: () => _tap(c, 'yes'),
              onEdit: () => _tap(c, 'change'),
              onNo: () => _tap(c, 'no')),
          if (_asking == '${c['id']}')
            _Words(
                id: 'askodoxShopCareWords',
                controller: _words,
                busy: _busy,
                label: c['asks'] == 'words'
                    ? askodoxWords(te, 'కస్టమర్‌కి ఏం చెప్పాలి? ఉదా: 10 నిమిషాల్లో వస్తుంది', 'What shall we tell them? e.g. it comes in 10 minutes')
                    : askodoxWords(te, 'ఎంత వచ్చింది / ఇచ్చారు? ఉదా: 120', 'How much came / was given? e.g. 120'),
                onSend: (w) => _send(c, _answer, words: w)),
        ]),
    ]);
  }
}
