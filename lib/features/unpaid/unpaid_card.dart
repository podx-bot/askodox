import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../../core/net/while_in_front.dart';
import '../fast_bill/counter_ask.dart' show askodoxCounterWord;
import '../pos/data/pos_repository.dart';
import '../pos/domain/pos_money.dart';
import '../steps/domain/step_logic.dart';
import '../steps/presentation/marketplace_widgets.dart' show AskodoxYesNoStop;

/// GOODS GIVEN, MONEY NOT IN (owner 2026-12-24, design docs/designs/unpaid-bill): the server found an order that left and
/// was not paid; the owner / cashier is asked above the Home chat. అవును = it came (written on the bill), సరిచెయ్యి = what
/// really happened (UPI, a part, all on credit, not taken), కాదు = still owed. Never spoken in the shop.

/// What a person's words mean while the card asks. Whole messages only; anything else is not for the card.
class AskodoxUnpaidWord {
  const AskodoxUnpaidWord(this.said, {this.how = '', this.method = 'cash', this.paise = 0, this.minutes = 0});

  /// yes | edit | no | wait
  final String said, how, method;
  final int paise, minutes;
}

final _upiWords = RegExp(r'(upi|యూపీఐ|యుపిఐ|phone\s?pe|ఫోన్\s?పే|gpay|g\s?pay|google pay|గూగుల్\s?పే|paytm|పేటీఎం|ఆన్‌?లైన్|online|यूपीआई|ऑनलाइन)');
final _cashWords = RegExp(r'(క్యాష్|నగదు|cash|नकद|कैश)');
final _dueWords = RegExp(r'(బాకీ|బాకి|అప్పు|ఉద్దర|ఖాతా|baaki|baki|credit|\bdue\b|udhaar|उधार|बाकी)');
final _gaveWords = RegExp(r'(ఇచ్చ|వచ్చ|కట్ట|పంప|వేశ|చేశ|అయ్యింది|అయింది|gave|paid|given|came|sent|received|ichad|ichar|vacchin|vachin|दिया|दिए|आया|आ गया)');
final _fillers = RegExp(r'(కస్టమర్|డబ్బులు|డబ్బు|money|paisa|पैसे|పైసలు|అతను|ఆయన|ఆమె|వాళ్ళు|వాళ్లు|వాడు|మొత్తం|అంతా|మిగతాది|మిగతా|మిగిలింది|మిగిలినది|లోనే|లో|గా|కే|కి|రాయి|రాసుకో|పెట్టు|ఇంకా|రూపాయలు|రూపాయల|రూపాయి|రూ\.?|₹|he|she|they|customer|all|full|the|rest|is|on|in|by|it|as|rupees|rs\.?|and|balance|remaining|sab|pura|बाकी|रुपये|पूरा|सब|में|से|ने|है)');

AskodoxUnpaidWord? askodoxUnpaidWordOf(String words) {
  final w = words.trim().toLowerCase().replaceAll(RegExp(r'[.!?,।]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (w.isEmpty || w.length > 70 || words.contains('?')) return null;
  // "did it come?" / "it did not come by UPI" is never "it came"
  if (RegExp(r'(ఇచ్చ|వచ్చ|కట్ట|పంప|వేశ|చేశ|అయ్యింద|అయింద)[^ ]*ా( |$)|(ichada|ichara|vacchinda|vachinda)').hasMatch(w)) return null;
  final bare = askodoxCounterWord(w);
  if (bare != null) return AskodoxUnpaidWord(bare);
  final wait = RegExp(r'^(\d{1,2})\s*(నిమిషాలు|నిమిషాల|నిమిషం|నిమిషాలకు|minutes?|mins?|मिनट)\s*(ఆగి|తర్వాత|తరువాత|కి|later|after|wait|बाद)?\s*(చెప్పు|చెప్పండి|అడుగు|గుర్తు చేయి|tell me|ask|remind me|बताओ)?$')
      .firstMatch(w);
  if (wait != null) return AskodoxUnpaidWord('wait', minutes: int.parse(wait[1]!));
  if (RegExp(r'^(సరుకు |goods |సామాన్లు |పార్సిల్ )?(తీసుకోలేదు|తీసుకెళ్ళలేదు|తీసుకెళ్లలేదు|not taken|did not take|didnt take|नहीं लिया)$').hasMatch(w)) {
    return const AskodoxUnpaidWord('edit', how: 'cancel');
  }
  if (RegExp(r'^(డబ్బు )?(ఇంకా )?(రాలేదు|ఇవ్వలేదు|not yet|not paid|नहीं आया)$').hasMatch(w)) return const AskodoxUnpaidWord('no');
  if (RegExp(r'^(వేరేలా|వేరే విధంగా|another way|दूसरे तरीके से)( (ఇచ్చారు|ఇచ్చాడు|ఇచ్చింది|కట్టారు|दिया))?$').hasMatch(w)) return const AskodoxUnpaidWord('edit');
  final upi = _upiWords.hasMatch(w), cash = _cashWords.hasMatch(w), due = _dueWords.hasMatch(w), gave = _gaveWords.hasMatch(w);
  final numbers = RegExp(r'\d+').allMatches(w.replaceAll(RegExp(r'(?<=\d),(?=\d)'), '')).map((m) => int.parse(m[0]!)).toList();
  // every word must be explained; one unknown word = not for the card (a question, another job)
  final left = [
    for (final part in w.split(' '))
      if (part
          .replaceAll(_upiWords, '')
          .replaceAll(_cashWords, '')
          .replaceAll(_dueWords, '')
          .replaceAll(RegExp('${_gaveWords.pattern}\\S*'), '')
          .replaceAll(_fillers, '')
          .replaceAll(RegExp(r'[\d‌]'), '')
          .isNotEmpty)
        part
  ];
  if (left.isNotEmpty || (upi && cash) || numbers.length > 1) return null;
  if (numbers.length == 1) {
    // "gave 500, rest on credit" -- but "500 on credit" says what is LEFT, not what came
    final at = w.indexOf(RegExp(r'\d')), dueAt = due ? w.indexOf(_dueWords) : -1;
    if (!gave || (dueAt >= 0 && (dueAt < at || w.indexOf(_gaveWords) > dueAt))) return null;
    return AskodoxUnpaidWord('edit', how: 'part', method: upi ? 'upi' : 'cash', paise: numbers.first * 100);
  }
  if (due) return gave || upi || cash ? null : const AskodoxUnpaidWord('edit', how: 'due');
  if (upi) return const AskodoxUnpaidWord('yes', method: 'upi');
  if (cash) return const AskodoxUnpaidWord('yes');
  return gave ? const AskodoxUnpaidWord('yes') : null;
}

/// The open questions of this person's shops (one place: the card, the chat box and the notification use the same one).
class AskodoxUnpaid extends ChangeNotifier {
  AskodoxUnpaid._();
  static final AskodoxUnpaid instance = AskodoxUnpaid._();

  AskodoxPosRepository? _repo;

  /// Only a shop's owner / cashier is asked for again, once a minute while the app is open; everybody else once when it
  /// opens.
  late final _again = AskodoxWhileInFront(const Duration(seconds: 60), () {
    final repo = _repo;
    return repo == null ? Future<void>.value() : refresh(repo);
  });
  List<AskodoxJson> asks = const [];
  bool editing = false, busy = false, open = false;

  /// '' | part (how much?) | who (name / number for the credit)
  String step = '';
  AskodoxUnpaidWord? _pending;
  String method = 'cash';
  String note = '';

  /// A spoken name waits in the box for a yes: other words must never become a customer.
  String heardWho = '';
  DateTime _touched = DateTime.fromMillisecondsSinceEpoch(0);

  /// The last answer's line, shown in the card's place until the next question or a tap.
  String done = '', doneRoute = '';
  DateTime _shownAt = DateTime.fromMillisecondsSinceEpoch(0);
  String _shownId = '';

  AskodoxJson? get ask => asks.isEmpty ? null : asks.first;

  void reset() {
    _again.stop();
    _repo = null;
    asks = const [];
    _clear();
    done = doneRoute = _shownId = '';
    busy = open = false;
  }

  /// Signed out: the last person's questions go and nothing is asked in their name any more.
  void forget() {
    if (_repo == null && asks.isEmpty && done.isEmpty) return;
    reset();
    notifyListeners();
  }

  void _clear() {
    editing = false;
    step = note = heardWho = '';
    method = 'cash';
    _pending = null;
  }

  Future<void> refresh(AskodoxPosRepository repo) async {
    _repo = repo;
    try {
      final out = await repo.unpaid();
      if (!identical(_repo, repo)) return; // another person, or signed out, while the answer was on its way
      final now = askodoxPosList(out['asks']);
      // the question being answered keeps its place, so a new one never slips under the finger
      final at = now.indexWhere((a) => a['id'] == _shownId);
      asks = at > 0 ? [now[at], ...now.where((a) => a['id'] != _shownId)] : now;
      if ('${ask?['id'] ?? ''}' != _shownId) {
        _clear();
        _shownId = '${ask?['id'] ?? ''}';
        _shownAt = DateTime.now();
        if (_shownId.isNotEmpty) done = doneRoute = '';
      }
      out['keeper'] == true ? _again.start() : _again.stop();
      notifyListeners();
    } catch (_) {
      // no net, not signed in, an older server: no card
    }
  }

  void expand() {
    open = true;
    notifyListeners();
  }

  void fold() {
    open = false;
    notifyListeners();
  }

  void edit() {
    editing = !editing;
    _touched = DateTime.now();
    step = note = '';
    notifyListeners();
  }

  void pickMethod(String m) {
    method = m;
    notifyListeners();
  }

  void ask4(String next) {
    step = next;
    heardWho = '';
    _touched = DateTime.now();
    note = '';
    notifyListeners();
  }

  void closeDone() {
    done = doneRoute = '';
    notifyListeners();
  }

  /// Sends one answer and gives the line that says what was really written.
  Future<String> answer(AskodoxUnpaidWord word, {required bool te, String who = ''}) async {
    final a = ask, repo = _repo;
    if (a == null || repo == null || busy) return askodoxWords(te, 'ఒక్క క్షణం.', 'One moment.');
    final total = askodoxPosInt(a['amount_paise']);
    final upi = a['upi'] is Map ? askodoxPosMap(a['upi']) : null;
    if (word.how == 'part' && word.paise > total) {
      note = askodoxWords(te, 'బిల్లు కంటే ఎక్కువ చెప్పారు. ఎంత వచ్చింది?', 'That is more than the bill. How much came?');
      notifyListeners();
      return note;
    }
    if (word.how == 'part' && word.paise == total) word = AskodoxUnpaidWord('yes', method: word.method);
    if (word.how == 'cancel' && a['can_cancel'] != true) {
      note = askodoxWords(te, 'బిల్లు రద్దు ఓనర్ మాత్రమే చేయగలరు.', 'Only the owner can cancel this bill.');
      notifyListeners();
      return note;
    }
    if ((word.how == 'part' || word.how == 'due') && a['customer_known'] != true && who.trim().isEmpty) {
      _pending = word;
      _touched = DateTime.now();
      editing = true;
      step = 'who';
      note = heardWho = '';
      notifyListeners();
      return askodoxWords(te, 'బాకీ ఎవరి పేరు మీద రాయాలి? పేరు లేదా నంబర్ చెప్పండి.', 'Whose credit is it? Say the name or the number.');
    }
    final biz = '${a['business_id']}';
    busy = true;
    note = '';
    notifyListeners();
    try {
      final digits = askodoxTenDigits(who);
      final out = await repo.unpaidAnswer(biz, '${a['id']}', {
        'said': word.said,
        if (word.how.isNotEmpty) 'how': word.how,
        'method': word.method,
        if (word.paise > 0) 'amount_paise': word.paise,
        'total_paise': total,
        if (word.said == 'yes' && word.method == 'upi' && upi != null) 'upi_event_id': '${upi['event_id'] ?? ''}',
        if (digits.isNotEmpty) 'phone': digits else if (who.trim().isNotEmpty) 'name': who.trim(),
      });
      final line = askodoxUnpaidDoneLine(out, te: te);
      asks = asks.where((x) => x['id'] != a['id']).toList();
      _clear();
      open = false;
      done = line;
      doneRoute = '${out['invoice_id'] ?? ''}'.isEmpty ? '' : '/pos/$biz/invoice/${out['invoice_id']}';
      _shownId = '${ask?['id'] ?? ''}';
      _shownAt = DateTime.now();
      return line;
    } on AskodoxPosException catch (e) {
      if (e.code == 'price_changed') {
        final now = askodoxPosInt(e.extra['total_paise']);
        asks = [
          {...a, 'amount_paise': now},
          ...asks.skip(1)
        ];
        note = te
            ? 'మొత్తం ${askodoxStepRupees(now)} కి మారింది. సరైనదైతే మళ్ళీ చెప్పండి.'
            : askodoxFill('The total is now {0}. Say it again if that is right.', [askodoxStepRupees(now)]);
      } else {
        note = e.message(te);
        if (e.code == 'already_answered') asks = asks.where((x) => x['id'] != a['id']).toList();
      }
      return note;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<String> _wait(int minutes, bool te) async {
    final a = ask, repo = _repo;
    if (a == null || repo == null) return '';
    if (a['can_set'] != true) return askodoxWords(te, 'ఈ సమయం ఓనర్ మాత్రమే మార్చగలరు.', 'Only the owner can change this time.');
    final m = minutes.clamp(1, 60);
    try {
      await repo.unpaidSettings('${a['business_id']}', waitMin: m);
      return te ? 'సరే, ఇక నుంచి $m నిమిషాలు ఆగి చెప్తాను.' : askodoxFill('Okay, from now on I will tell you after {0} minutes.', [m]);
    } on AskodoxPosException catch (e) {
      return e.message(te);
    }
  }

  /// The chat box's words, before the AI: ONLY the answer to this card's own question. A bare yes counts only on the empty
  /// Home with this ONE question on the screen for a moment already, or after its సరిచెయ్యి was opened -- a yes meant for
  /// the assistant or for a card that appeared mid-sentence must never write money.
  static Future<String>? hear(String words, {required bool te, required bool chatOpen}) {
    final me = instance, a = instance.ask;
    if (a == null || me.busy) return null;
    final seen = DateTime.now().difference(me._shownAt) >= const Duration(seconds: 2);
    final asking = me.editing && DateTime.now().difference(me._touched) < const Duration(minutes: 3);
    if (!asking && (chatOpen || me.asks.length != 1 || !seen)) return null;
    final word = askodoxUnpaidWordOf(words);
    final pending = me._pending;
    if (asking && me.step == 'who' && pending != null) {
      me._touched = DateTime.now();
      final who = words.trim(), bare = askodoxCounterWord(words);
      if (bare == 'yes' && me.heardWho.isNotEmpty) return me.answer(pending, te: te, who: me.heardWho);
      if (bare != null) {
        me.ask4('');
        return Future.value(askodoxWords(te, 'సరే, పైన కార్డ్‌లో ఎంచుకోండి.', 'Okay, choose on the card above.'));
      }
      if (askodoxTenDigits(who).isNotEmpty) return me.answer(pending, te: te, who: who);
      if (word == null && who.length <= 30 && who.split(RegExp(r'\s+')).length <= 3 && !who.contains('?')) {
        me.heardWho = who;
        me.notifyListeners();
        return Future.value(te ? 'బాకీ "$who" పేరు మీద రాయనా?' : askodoxFill('Write the credit on "{0}"?', [who]));
      }
      return null;
    }
    if (word == null) return null;
    if (word.said == 'wait') return me._wait(word.minutes, te);
    if (a['open_order'] == true) return null; // only the order page knows the amount
    if (word.said == 'edit' && word.how.isEmpty) {
      if (!me.editing) me.edit();
      return Future.value(askodoxWords(te, 'ఏం జరిగింది? UPI లో ఇచ్చారా, కొంత ఇచ్చారా, మొత్తం బాకీయా?', 'What happened? UPI, a part, or all on credit?'));
    }
    final seenUpi = a['upi'] is Map && !_cashWords.hasMatch(words.toLowerCase());
    return me.answer(word.said == 'yes' && seenUpi ? const AskodoxUnpaidWord('yes', method: 'upi') : word, te: te);
  }
}

String askodoxUnpaidDoneLine(AskodoxJson out, {required bool te}) {
  final amount = askodoxStepRupees(askodoxPosInt(out['amount_paise']));
  final due = askodoxPosInt(out['due_paise']);
  final way = out['method'] == 'upi' ? 'UPI' : askodoxWords(te, 'క్యాష్', 'cash');
  switch ('${out['state']}') {
    case 'paid':
      return te ? '$amount $way రాశాను. బిల్లు పూర్తయింది.' : askodoxFill('Wrote {0} {1}. The bill is closed.', [amount, way]);
    case 'credit':
      final came = askodoxPosInt(out['amount_paise']) - due;
      final left = askodoxStepRupees(due);
      if (came > 0) {
        return te ? '${askodoxStepRupees(came)} $way రాశాను. మిగిలిన $left బాకీ.' : askodoxFill('Wrote {0} {1}. The other {2} is on credit.', [askodoxStepRupees(came), way, left]);
      }
      return te ? '$left బాకీగా రాశాను.' : askodoxFill('Wrote {0} on credit.', [left]);
    case 'cancelled':
      return askodoxWords(te, 'బిల్లు రద్దు చేశాను. డబ్బు రావాల్సింది లేదు.', 'Cancelled. No money is due.');
    case 'settled':
      return askodoxWords(te, 'ఈ డబ్బు ఇప్పటికే వచ్చింది.', 'This money has already come.');
    default:
      final ask = te ? 'కస్టమర్‌ని ఇలా అడగండి: "అండీ, $amount బిల్లు మిగిలింది. క్యాష్ ఇస్తారా, UPI చేస్తారా?"' : askodoxFill('You can say: "{0} is left on the bill. Cash or UPI?"', [amount]);
      final again = out['again'] == true
          ? askodoxWords(te, ' 5 నిమిషాల తర్వాత ఇంకొక్కసారి గుర్తు చేస్తాను.', ' I will remind you once more in 5 minutes.')
          : askodoxWords(te, ' రోజు లెక్కలో చూపిస్తాను.', ' It will show in the day-end report.');
      return '$ask$again';
  }
}

class AskodoxUnpaidCard extends ConsumerStatefulWidget {
  const AskodoxUnpaidCard({super.key, this.chatOpen = false});

  /// Words are on the screen: one thin line, a tap opens it.
  final bool chatOpen;

  @override
  ConsumerState<AskodoxUnpaidCard> createState() => _AskodoxUnpaidCardState();
}

class _AskodoxUnpaidCardState extends ConsumerState<AskodoxUnpaidCard> {
  final _amount = TextEditingController(), _who = TextEditingController();
  AskodoxUnpaid get _me => AskodoxUnpaid.instance;
  bool get _te => Localizations.localeOf(context).languageCode == 'te';

  /// A name said by mouth shows in the box before anything is written.
  void _heard() {
    if (_me.heardWho.isNotEmpty && _me.heardWho != _shownWho) _who.text = _me.heardWho;
    _shownWho = _me.heardWho;
  }

  String _shownWho = '';

  @override
  void initState() {
    super.initState();
    _me.addListener(_heard);
  }

  @override
  void dispose() {
    _me.removeListener(_heard);
    _amount.dispose();
    _who.dispose();
    super.dispose();
  }

  Future<void> _say(AskodoxUnpaidWord word, {String who = ''}) async {
    await _me.answer(word, te: _te, who: who);
    if (!mounted) return;
    if (_me.step.isEmpty) {
      _amount.clear();
      _who.clear();
    }
  }

  String _title(AskodoxJson a, bool te) {
    final amount = askodoxPosInt(a['amount_paise']);
    final what = amount > 0 ? askodoxStepRupees(amount) : askodoxWords(te, 'డబ్బు', 'The money');
    return te ? '$what ఇంకా రాలేదు' : askodoxFill('{0} has not come yet', [what]);
  }

  String _where(AskodoxJson a, bool te) {
    final minutes = askodoxPosInt(a['minutes']);
    final token = askodoxPosInt(a['token']);
    final who = '${a['table']}'.isNotEmpty
        ? '${a['table']}'
        : token > 0
            ? (te ? 'టోకెన్ $token' : askodoxFill('Token {0}', [token]))
            : '${a['name'] ?? ''}';
    final when = switch ('${a['why']}') {
      'ready' => te ? 'పార్సిల్ రెడీ అయ్యి $minutes నిమిషాలు' : askodoxFill('parcel ready for {0} min', [minutes]),
      'table' => te ? 'బిల్లు అడిగి $minutes నిమిషాలు' : askodoxFill('bill asked {0} min ago', [minutes]),
      _ => te ? 'సరుకు ఇచ్చి $minutes నిమిషాలు' : askodoxFill('given {0} min ago', [minutes]),
    };
    return ['${a['shop']}', if (who.isNotEmpty) who, when].join(' · ');
  }

  Widget _box({required Key key, required Widget child}) => Container(
      key: key,
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
          color: AskodoxLook.cardA, borderRadius: BorderRadius.circular(16), border: Border.all(color: AskodoxLook.warnStrong)),
      child: child);

  Widget _choice(String key, String title, String under, VoidCallback tap) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: OutlinedButton(
          key: Key(key),
          style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(52), alignment: AlignmentDirectional.centerStart, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8)),
          onPressed: _me.busy ? null : tap,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            Text(under, style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
          ]),
        ),
      );

  Widget _ways(bool te) => Wrap(spacing: 8, children: [
        for (final (id, label) in [('cash', askodoxWords(te, 'క్యాష్', 'Cash')), ('upi', 'UPI')])
          ChoiceChip(
              key: Key('askodoxUnpaidWay-$id'), label: Text(label), selected: _me.method == id, onSelected: (_) => _me.pickMethod(id)),
      ]);

  Widget _edit(AskodoxJson a, bool te) {
    final total = askodoxPosInt(a['amount_paise']);
    if (_me.step == 'part') {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _ways(te),
        const SizedBox(height: 6),
        TextField(
            key: const Key('askodoxUnpaidAmount'),
            controller: _amount,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: askodoxWords(te, 'ఎంత వచ్చింది? (₹)', 'How much came? (₹)'))),
        const SizedBox(height: 8),
        FilledButton(
            key: const Key('askodoxUnpaidPartOk'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: _me.busy
                ? null
                : () {
                    final rupees = double.tryParse(_amount.text.trim()) ?? 0;
                    if (rupees > 0) unawaited(_say(AskodoxUnpaidWord('edit', how: 'part', method: _me.method, paise: (rupees * 100).round())));
                  },
            child: Text(askodoxWords(te, 'మిగతాది బాకీ రాయి', 'Put the rest on credit'))),
      ]);
    }
    if (_me.step == 'who') {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(
            key: const Key('askodoxUnpaidWho'),
            controller: _who,
            decoration: InputDecoration(labelText: askodoxWords(te, 'ఎవరి బాకీ? పేరు లేదా నంబర్', 'Whose credit? Name or number'))),
        const SizedBox(height: 8),
        FilledButton(
            key: const Key('askodoxUnpaidWhoOk'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: _me.busy
                ? null
                : () {
                    final word = _me._pending;
                    if (word != null && _who.text.trim().isNotEmpty) unawaited(_say(word, who: _who.text));
                  },
            child: Text(askodoxWords(te, 'బాకీ రాయి', 'Write the credit'))),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(askodoxWords(te, 'ఏం జరిగింది?', 'What happened?'), style: const TextStyle(fontWeight: FontWeight.w800)),
      _choice('askodoxUnpaidUpi', askodoxWords(te, 'UPI లో ఇచ్చారు', 'Paid by UPI'),
          te ? '${askodoxStepRupees(total)} UPI గా రాస్తాను' : askodoxFill('I will write {0} as UPI', [askodoxStepRupees(total)]),
          () => unawaited(_say(const AskodoxUnpaidWord('yes', method: 'upi')))),
      _choice('askodoxUnpaidPart', askodoxWords(te, 'కొంత ఇచ్చారు', 'Paid a part'),
          askodoxWords(te, 'మిగతాది బాకీ రాస్తాను', 'The rest goes on credit'), () => _me.ask4('part')),
      _choice('askodoxUnpaidDue', askodoxWords(te, 'మొత్తం బాకీ', 'All on credit'),
          askodoxWords(te, 'కస్టమర్ పేరు మీద రాస్తాను', 'On the customer\'s name'),
          () => unawaited(_say(const AskodoxUnpaidWord('edit', how: 'due')))),
      if (a['can_cancel'] == true)
        _choice('askodoxUnpaidCancel', askodoxWords(te, 'సరుకు తీసుకోలేదు', 'Did not take the goods'),
            askodoxWords(te, 'బిల్లు రద్దు చేస్తాను', 'I will cancel the bill'),
            () => unawaited(_say(const AskodoxUnpaidWord('edit', how: 'cancel')))),
      const SizedBox(height: 6),
      Text(askodoxWords(te, 'మాటతో కూడా చెప్పవచ్చు: "500 ఇచ్చారు, మిగతాది బాకీ"', 'You can also say it: "gave 500, rest on credit"'),
          style: TextStyle(fontSize: 13, color: AskodoxLook.muted)),
    ]);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: _me,
      builder: (context, _) {
        final te = _te, a = _me.ask;
        if (a == null) {
          if (_me.done.isEmpty || widget.chatOpen) return const SizedBox.shrink();
          return _box(
              key: const Key('askodoxUnpaidDone'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_me.done, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                Row(children: [
                  if (_me.doneRoute.isNotEmpty)
                    TextButton(
                        key: const Key('askodoxUnpaidBill'),
                        onPressed: () => context.push(_me.doneRoute),
                        child: Text(askodoxWords(te, 'బిల్లు చూడు', 'See the bill'))),
                  const Spacer(),
                  TextButton(key: const Key('askodoxUnpaidOk'), onPressed: _me.closeDone, child: Text(askodoxWords(te, 'సరే', 'Okay'))),
                ]),
              ]));
        }
        if (widget.chatOpen && !_me.open && !_me.editing) {
          return InkWell(
            key: const Key('askodoxUnpaidLine'),
            onTap: _me.expand,
            child: _box(
                key: const Key('askodoxUnpaidLineBox'),
                child: Text('${_title(a, te)} · ${askodoxWords(te, 'చూడండి', 'See')}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800))),
          );
        }
        final upi = a['upi'] is Map ? askodoxPosMap(a['upi']) : null;
        final amount = askodoxStepRupees(askodoxPosInt(a['amount_paise']));
        final items = [
          for (final i in askodoxPosList(a['items'])) '${i['name']} ${askodoxQty(askodoxPosInt(i['qty_milli']), '')}',
        ].join(', ');
        final more = _me.asks.length - 1;
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * (_me.step.isEmpty ? 0.5 : 0.34)),
          child: SingleChildScrollView(
            child: _box(
              key: const Key('askodoxUnpaidCard'),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_title(a, te), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
                if (_me.step.isEmpty) Text(_where(a, te), style: TextStyle(color: AskodoxLook.muted)),
                if (items.isNotEmpty && _me.step.isEmpty) Text(items, maxLines: 2, overflow: TextOverflow.ellipsis),
                if (upi != null && _me.step.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                        te
                            ? '$amount UPI వచ్చినట్టు మెసేజ్ ఉంది. ఈ బిల్లుదేనా?'
                            : askodoxFill('A message says {0} came by UPI. Is it for this bill?', [amount]),
                        key: const Key('askodoxUnpaidUpiSeen'),
                        style: const TextStyle(fontWeight: FontWeight.w800)),
                  ),
                const SizedBox(height: 8),
                if (a['open_order'] == true)
                  FilledButton(
                      key: const Key('askodoxUnpaidOpen'),
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                      onPressed: () => context.push('/desk/${a['business_id']}'),
                      child: Text(askodoxWords(te, 'ఆర్డర్ తెరువు', 'Open the order')))
                else if (_me.step.isNotEmpty) ...[
                  _edit(a, te),
                  Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: TextButton(
                          key: const Key('askodoxUnpaidBack'), onPressed: () => _me.ask4(''), child: Text(askodoxWords(te, 'వెనక్కి', 'Back')))),
                ] else ...[
                  if (upi == null)
                    Text(askodoxWords(te, 'డబ్బు వచ్చిందా?', 'Did the money come?'),
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  AskodoxYesNoStop(
                      keyPrefix: 'askodoxUnpaid',
                      busy: _me.busy,
                      editing: _me.editing,
                      yesLabel: upi == null ? askodoxWords(te, 'క్యాష్ వచ్చింది', 'Cash came') : null,
                      editLabel: upi == null ? askodoxWords(te, 'వేరేలా ఇచ్చారు', 'Another way') : null,
                      noLabel: upi == null ? askodoxWords(te, 'ఇంకా రాలేదు', 'Not yet') : null,
                      onYes: () => unawaited(_say(AskodoxUnpaidWord('yes', method: upi == null ? 'cash' : 'upi'))),
                      onEdit: _me.edit,
                      onNo: () => unawaited(_say(const AskodoxUnpaidWord('no')))),
                  if (_me.editing) ...[const SizedBox(height: 10), _edit(a, te)],
                ],
                if (_me.note.isNotEmpty)
                  Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(_me.note, key: const Key('askodoxUnpaidNote'), style: TextStyle(color: AskodoxLook.warnStrong, fontWeight: FontWeight.w700))),
                const SizedBox(height: 4),
                Text(
                    more > 0
                        ? (te ? 'ఇంకా $more ఉన్నాయి' : askodoxFill('{0} more', [more]))
                        : askodoxWords(te, 'ఇది మీకు, క్యాషియర్‌కు మాత్రమే కనిపిస్తుంది.', 'Only you and the cashier see this.'),
                    style: TextStyle(fontSize: 12, color: AskodoxLook.muted)),
                if (widget.chatOpen)
                  Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: TextButton(key: const Key('askodoxUnpaidFold'), onPressed: () {
                        if (_me.editing) _me.edit();
                        _me.fold();
                      }, child: Text(askodoxWords(te, 'చిన్నగా చెయ్యి', 'Make it small')))),
              ]),
            ),
          ),
        );
      });
}
