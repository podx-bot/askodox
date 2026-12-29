import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/flags/early_access.dart';
import '../../core/i18n/app_words.dart';
import '../guide/in_app_guide.dart' show askodoxGuideSpeakerProvider, askodoxHushGuide;
import '../pos/data/pos_payment_alerts.dart';
import '../../shared/widgets/page_loading.dart';
import '../steps/presentation/step_kit.dart';
import '../trips/presentation/trip_card.dart' show askodoxShareText;
import 'wrong_payment_logic.dart';
import 'wrong_payment_store.dart';

const askodoxWrongPayRoute = '/me/wrong-payment';

/// Shown on a payment row only for money this person sent, and only where the page is open for them.
bool askodoxWrongPayOffered(Map<String, Object?> row) =>
    row['direction'] == 'out' && row['excluded'] != true && row['amount_paise'] is num && !askodoxEarlyAccessSoon(askodoxWrongPayRoute);

String askodoxWrongPayAskLabel(bool te) => askodoxWords(te, 'వేరేవాళ్లకి వెళ్ళిందా?', 'Went to a wrong person?');

enum _At { pick, type, what, now, letter, next, follow }

/// Money went to a wrong number: what happened -> the one thing to do now -> the letter -> the rest, one thing a screen.
/// The page is private (`askodoxGuidePrivateRoutes`): no ask bar, so no box of it is ever read or sent.
class AskodoxWrongPaymentScreen extends ConsumerStatefulWidget {
  const AskodoxWrongPaymentScreen({super.key, this.rowId = '', this.caseId = ''});
  final String rowId, caseId;

  @override
  ConsumerState<AskodoxWrongPaymentScreen> createState() => _State();
}

class _State extends ConsumerState<AskodoxWrongPaymentScreen> {
  static const _device = MethodChannel('com.askodox.app/device');

  List<Map<String, Object?>>? _rows; // null = still reading
  var _at = _At.pick;
  AskodoxWrongPay? _what;
  var _facts = const AskodoxWrongPayFacts();
  var _typed = false; // no row: the person wrote the facts
  String? _case;
  final _amount = TextEditingController(), _to = TextEditingController(), _upi = TextEditingController(), _ref = TextEditingController();
  final _bank = TextEditingController(), _number = TextEditingController();
  DateTime? _day;
  var _noAmount = false; // Next was pressed without it

  DateTime get _today => askodoxWrongPayDay(ref.read(askodoxWrongPayClockProvider)());

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    askodoxHushGuide();
    for (final c in [_amount, _to, _upi, _ref, _bank, _number]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    List<Map<String, Object?>> events = const [];
    try {
      events = [for (final e in await ref.read(askodoxPaymentAlertsBridgeProvider).localEvents()) Map<String, Object?>.from(e)];
    } catch (_) {
      // a phone that reads no payments: the person writes it
    }
    final book = ref.read(askodoxWrongPayProvider.notifier);
    await book.ready;
    if (!mounted) return;
    setState(() {
      _rows = askodoxWrongPaySent(events, ref.read(askodoxWrongPayClockProvider)());
      final kept = ref.read(askodoxWrongPayProvider).where((c) => c.id == widget.caseId).firstOrNull;
      final row = widget.rowId.isEmpty ? null : events.where((e) => '${e['local_id']}' == widget.rowId).firstOrNull;
      if (kept != null) {
        _openCase(kept);
      } else if (row != null) {
        _facts = askodoxWrongPayRead(row);
        _at = _At.what;
      } else if (_rows!.isEmpty && ref.read(askodoxWrongPayProvider).isEmpty) {
        _startTyping();
      }
    });
  }

  void _openCase(AskodoxWrongPayCase c) {
    _case = c.id;
    _what = c.what;
    _facts = c.facts;
    _number.text = c.number;
    _at = _At.follow;
  }

  AskodoxWrongPayCase? get _kept => ref.read(askodoxWrongPayProvider).where((c) => c.id == _case).firstOrNull;

  void _fillBoxes() {
    _amount.text = _facts.amountPaise == 0 ? '' : askodoxWrongPayRupees(_facts.amountPaise).replaceAll(RegExp('[₹,]'), '');
    _to.text = _facts.paidTo;
    _upi.text = _facts.upiId;
    _ref.text = _facts.reference;
    _bank.text = _facts.bank;
    _day = _facts.day;
  }

  void _startTyping() {
    _typed = true;
    _day = _today;
    _at = _At.type;
  }

  void _takeBoxes() => _facts = _facts.copyWith(
        amountPaise: askodoxWrongPayAmount(_amount.text),
        day: _day,
        paidTo: _to.text.trim(),
        upiId: _upi.text.trim(),
        reference: _ref.text.trim(),
        bank: _bank.text.trim(),
      );

  void _go(_At at) {
    askodoxHushGuide();
    FocusScope.of(context).unfocus();
    setState(() => _at = at);
  }

  VoidCallback? get _back => switch (_at) {
        _At.pick || _At.follow => null,
        _At.type => (_rows ?? const []).isEmpty && _what == null ? null : () => _go(_what == null ? _At.pick : _At.letter),
        _At.what => widget.rowId.isNotEmpty ? null : () => _go(_typed ? _At.type : _At.pick),
        _At.now => () => _go(_At.what),
        _At.letter => () => _go(_At.now),
        _At.next => () => _go(_kept == null ? _At.letter : _At.follow),
      };

  // -------------------------------------------------------------------------------- what a step does

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    // above the bottom button: it must never cover the next thing to press
    ..showSnackBar(SnackBar(behavior: SnackBarBehavior.floating, margin: EdgeInsets.fromLTRB(16, 0, 16, _bottom(false) == null ? 16 : 96), content: Text(text)));

  Future<void> _open(String url, bool te) async {
    var ok = false;
    try {
      ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!ok && mounted) _say(askodoxWords(te, 'తెరవలేకపోయాను. మీరే ఆ నంబర్ లేదా సైట్ తెరవండి.', 'Could not open it. Please open that number or site yourself.'));
  }

  Future<void> _do(AskodoxWrongPayDo act, bool te) async {
    switch (act) {
      case AskodoxWrongPayDo.call1930:
        await _open('tel:1930', te);
      case AskodoxWrongPayDo.dialer:
        await _open('tel:', te);
      case AskodoxWrongPayDo.cybercrime:
        await _open('https://cybercrime.gov.in', te);
      case AskodoxWrongPayDo.npci:
        await _open('https://www.npci.org.in', te);
      case AskodoxWrongPayDo.rbi:
        await _open('https://cms.rbi.org.in', te);
      case AskodoxWrongPayDo.askThem:
        await askodoxShareText(askodoxWrongPayPolite(_facts, te));
      case AskodoxWrongPayDo.openUpi:
        var ok = false;
        try {
          if (_facts.appPackage.isNotEmpty) ok = await _device.invokeMethod<bool>('openPackage', {'package': _facts.appPackage}) ?? false;
          if (!ok) ok = await _device.invokeMethod<bool>('openUpiApps', {'title': askodoxWords(te, 'డబ్బు పంపిన యాప్', 'The app you paid with')}) ?? false;
        } catch (_) {}
        if (!ok && mounted) _say(askodoxWords(te, 'డబ్బు పంపిన యాప్‌ని మీరే తెరవండి.', 'Please open the app you paid with yourself.'));
      case AskodoxWrongPayDo.none:
    }
  }

  String _actLabel(AskodoxWrongPayDo act, bool te) => switch (act) {
        AskodoxWrongPayDo.call1930 => askodoxWords(te, '1930 కి కాల్', 'Call 1930'),
        AskodoxWrongPayDo.dialer => askodoxWords(te, 'డయలర్ తెరువు', 'Open the dialer'),
        AskodoxWrongPayDo.cybercrime => 'cybercrime.gov.in',
        AskodoxWrongPayDo.npci => 'npci.org.in',
        AskodoxWrongPayDo.rbi => 'cms.rbi.org.in',
        AskodoxWrongPayDo.askThem => askodoxWords(te, 'వాళ్లకి రాసి పంపు', 'Write to them'),
        AskodoxWrongPayDo.openUpi => _facts.app.isNotEmpty
            ? (te ? '${_facts.app} తెరువు' : askodoxFill('Open {0}', [_facts.app]))
            : askodoxWords(te, 'UPI యాప్ తెరువు', 'Open the UPI app'),
        AskodoxWrongPayDo.none => '',
      };

  IconData _actIcon(AskodoxWrongPayDo act) => switch (act) {
        AskodoxWrongPayDo.call1930 => Icons.call_rounded,
        AskodoxWrongPayDo.dialer => Icons.dialpad_rounded,
        AskodoxWrongPayDo.askThem => Icons.share_rounded,
        _ => Icons.open_in_new_rounded,
      };

  /// Kept only here, on their own tap: a copy of the facts, because the payment row itself may be gone by then.
  Future<bool> _keep(bool te, {bool ask = false, DateTime? told, String? number, bool? refused, Set<String>? done, bool create = true}) async {
    final old = _kept;
    if (old == null && !create) return true;
    var c = old ?? AskodoxWrongPayCase(id: '${DateTime.now().microsecondsSinceEpoch}', what: _what!, facts: _facts, made: _today);
    c = c.copyWith(told: told, number: number, refused: refused, done: done);
    if (ask) c = c.copyWith(askOn: askodoxWrongPayAskNext(c, _today));
    try {
      await ref.read(askodoxWrongPayProvider.notifier).save(c);
    } catch (_) {
      if (mounted) _say(askodoxWords(te, 'ఈ ఫోన్‌లో ఉంచలేకపోయాను. మళ్ళీ నొక్కండి.', 'Could not keep it on this phone. Tap again.'));
      return false;
    }
    if (mounted) setState(() => _case = c.id);
    return true;
  }

  Future<void> _remove(String said) async {
    final id = _case;
    if (id != null) await ref.read(askodoxWrongPayProvider.notifier).remove(id);
    if (!mounted) return;
    _say(said);
    context.canPop() ? context.pop() : context.go('/');
  }

  Future<void> _bankTold(bool te) async {
    final day = await showDatePicker(
        context: context,
        initialDate: _today,
        firstDate: DateTime(_today.year, _today.month, _today.day - 90),
        lastDate: _today,
        helpText: askodoxWords(te, 'బ్యాంక్‌కి ఏ రోజు ఇచ్చారు?', 'Which day did you give it to the bank?'));
    if (day == null || !mounted) return;
    if (await _keep(te, told: day, ask: true) && mounted) {
      _say(askodoxWords(te, 'రాసుకున్నాను. మూడు రోజుల తర్వాత యాప్ తెరిచినప్పుడు అడుగుతాను.', 'Noted. I will ask when you open the app after three days.'));
    }
  }

  // -------------------------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final te = Localizations.localeOf(context).languageCode == 'te';
    ref.watch(askodoxWrongPayProvider);
    final (question, hint) = _question(te);
    return AskodoxStepScaffold(
      key: const Key('askodoxWrongPay'),
      title: askodoxWords(te, 'డబ్బు తప్పుగా వెళ్ళింది', 'Money went wrong'),
      step: switch (_at) { _At.now => 1, _At.letter => 2, _At.next => 3, _ => 0 },
      question: _rows == null ? null : question,
      hint: _rows == null ? null : hint,
      onBack: _back,
      body: _rows == null
          ? const AskodoxPageLoading()
          : ListView(key: ValueKey(_at), padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: _body(te)),
      bottom: _rows == null ? null : _bottom(te),
    );
  }

  (String, String?) _question(bool te) => switch (_at) {
        _At.pick => (askodoxWords(te, 'ఏ పేమెంట్?', 'Which payment?'), askodoxWords(te, 'ఈ ఫోన్‌కి వచ్చిన మెసేజ్‌లలో ఉన్నవి', 'From the messages on this phone')),
        _At.type => (askodoxWords(te, 'పేమెంట్ వివరాలు', 'About the payment'), askodoxWords(te, 'తెలిసినవి రాయండి. తెలియనివి వదిలేయండి.', 'Write what you know. Leave the rest.')),
        _At.what => (askodoxWords(te, 'ఏం జరిగింది?', 'What happened?'), _short(te)),
        _At.now => (askodoxWords(te, 'ఇప్పుడు ఇది చేయండి', 'Do this now'), null),
        _At.letter => (askodoxWords(te, 'బ్యాంక్‌కి ఫిర్యాదు రాసి ఉంచాను', 'The complaint for the bank is ready'),
            askodoxWords(te, 'నేను ఎవరికీ పంపను. మీరే ఇవ్వాలి.', 'I send it to nobody. You give it.')),
        _At.next => (askodoxWords(te, 'తర్వాత ఇవి చేయండి', 'Then do these'), null),
        _At.follow => (askodoxWords(te, 'ఏమైనా తెలిసిందా?', 'Did you hear anything?'), _short(te)),
      };

  String _short(bool te) => [
        if (_facts.amountPaise > 0) askodoxWrongPayRupees(_facts.amountPaise),
        if (_facts.paidTo.isNotEmpty) _facts.paidTo else if (_facts.upiId.isNotEmpty) _facts.upiId,
        if (_facts.day != null) askodoxWrongPayDayWords(_facts.day!, te),
      ].join(' · ');

  List<Widget> _body(bool te) => switch (_at) {
        _At.pick => _pickList(te),
        _At.type => _boxes(te),
        _At.what => _whats(te),
        _At.now => _now(te),
        _At.letter => _letter(te),
        _At.next => _next(te),
        _At.follow => _follow(te),
      };

  Widget? _bottom(bool te) => switch (_at) {
        _At.type => AskodoxStepBottom(
            buttonKey: const Key('askodoxWrongPayTyped'),
            label: askodoxWords(te, 'ముందుకు', 'Next'),
            onPressed: () {
              if (askodoxWrongPayAmount(_amount.text) == 0) {
                setState(() => _noAmount = true);
                return;
              }
              _noAmount = false;
              _takeBoxes();
              _go(_what == null ? _At.what : _At.letter);
            }),
        _At.now => AskodoxStepBottom(
            outline: true,
            buttonKey: const Key('askodoxWrongPayToLetter'),
            label: askodoxWords(te, 'తర్వాత: బ్యాంక్ ఫిర్యాదు', 'Next: the bank complaint'),
            onPressed: () => _go(_At.letter)),
        _At.letter => AskodoxStepBottom(
            outline: true,
            buttonKey: const Key('askodoxWrongPayToNext'),
            label: askodoxWords(te, 'తర్వాత ఏం చేయాలి?', 'What comes next?'),
            onPressed: () => _go(_At.next)),
        _ => null,
      };

  Widget _hear(String text, bool te) => Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          key: const Key('askodoxWrongPayHear'),
          onPressed: () => unawaited(ref.read(askodoxGuideSpeakerProvider)(text, te ? 'te' : 'en').catchError((_) {})),
          icon: const Icon(Icons.volume_up_rounded),
          label: Text(askodoxWords(te, 'వినిపించు', 'Read it to me')),
        ),
      );

  TextStyle get _big => TextStyle(fontSize: 18, height: 1.45, fontWeight: FontWeight.w600, color: AskodoxLook.text);
  TextStyle get _small => TextStyle(fontSize: 14.5, height: 1.45, color: AskodoxLook.muted);

  List<Widget> _pickList(bool te) {
    final cases = ref.read(askodoxWrongPayProvider);
    return [
      for (final c in cases)
        AskodoxStepCard(
          key: Key('askodoxWrongPayCase-${c.id}'),
          strong: true,
          onTap: () => setState(() => _openCase(c)),
          child: Text(te ? 'నడుస్తున్న ఫిర్యాదు: ${askodoxWrongPayRupees(c.facts.amountPaise)}' : askodoxFill('Complaint going on: {0}', [askodoxWrongPayRupees(c.facts.amountPaise)]),
              style: _big),
        ),
      for (final e in _rows!)
        AskodoxStepCard(
          key: Key('askodoxWrongPayRow-${e['local_id']}'),
          onTap: () {
            _facts = askodoxWrongPayRead(e);
            _typed = false;
            _go(_At.what);
          },
          child: () {
            final f = askodoxWrongPayRead(e);
            final who = f.paidTo.isNotEmpty ? f.paidTo : f.upiId.isNotEmpty ? f.upiId : askodoxWords(te, 'పేరు మెసేజ్‌లో లేదు', 'No name in the message');
            return Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(who, style: _big),
                  Text([if (f.day != null) askodoxWrongPayDayWords(f.day!, te), if (f.time.isNotEmpty) f.time].join(' · '), style: _small),
                ]),
              ),
              const SizedBox(width: 8),
              Text(askodoxWrongPayRupees(f.amountPaise), style: _big),
            ]);
          }(),
        ),
      TextButton(
          key: const Key('askodoxWrongPayNotHere'),
          onPressed: () => setState(_startTyping),
          child: Text(askodoxWords(te, 'ఇక్కడ లేదు, నేనే రాస్తాను', 'It is not here, I will write it'))),
    ];
  }

  List<Widget> _boxes(bool te) {
    Widget box(String key, TextEditingController c, String label, {String? help, String? wrong, TextInputType? type}) => Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextField(
              key: Key('askodoxWrongPayBox-$key'), controller: c, keyboardType: type, decoration: InputDecoration(labelText: label, errorText: wrong, helperText: help, helperMaxLines: 3)),
        );
    return [
      box('amount', _amount, askodoxWords(te, 'ఎంత డబ్బు (₹)', 'How much (₹)'),
          wrong: _noAmount ? askodoxWords(te, 'ఎంత డబ్బు వెళ్ళిందో రాయండి.', 'Write how much money went.') : null, type: const TextInputType.numberWithOptions(decimal: true)),
      AskodoxStepCard(
        key: const Key('askodoxWrongPayDay'),
        onTap: () async {
          final d = await showDatePicker(
              context: context, initialDate: _day ?? _today, firstDate: DateTime(_today.year - 1, _today.month, _today.day), lastDate: _today);
          if (d != null && mounted) setState(() => _day = d);
        },
        child: Text(te ? 'ఏ రోజు: ${_day == null ? '' : askodoxWrongPayDayWords(_day!, true)}' : askodoxFill('Which day: {0}', [_day == null ? '' : askodoxWrongPayDayWords(_day!, false)]),
            style: _big),
      ),
      box('to', _to, askodoxWords(te, 'ఎవరికి వెళ్ళింది (పేరు)', 'Who got it (name)')),
      box('upi', _upi, askodoxWords(te, 'వాళ్ల UPI ID లేదా నంబర్', 'Their UPI ID or number')),
      box('ref', _ref, askodoxWords(te, 'UPI రిఫరెన్స్ నంబర్', 'UPI reference number'),
          help: askodoxWords(te, 'మీ UPI యాప్ హిస్టరీలో ఈ పేమెంట్ నొక్కితే 12 అంకెల నంబర్ ఉంటుంది.', 'Tap this payment in your UPI app\'s history: it is the 12 digit number.')),
      box('bank', _bank, askodoxWords(te, 'మీ బ్యాంక్ పేరు', 'Your bank\'s name')),
    ];
  }

  List<Widget> _whats(bool te) {
    Widget one(AskodoxWrongPay w, IconData icon, String title, String sub) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: AskodoxStepChoice(
            key: Key('askodoxWrongPayWhat-${w.name}'),
            icon: icon,
            color: askodoxWrongPayUrgent(w) ? AskodoxLook.bad : AskodoxLook.accentText,
            title: title,
            sub: sub,
            selected: _what == w,
            onTap: () {
              _what = w;
              _go(_At.now);
            },
          ),
        );
    return [
      one(AskodoxWrongPay.slip, Icons.swap_horiz_rounded, askodoxWords(te, 'పొరపాటున పంపాను', 'I sent it by mistake'),
          askodoxWords(te, 'వేరే నంబర్‌కి లేదా తప్పు మొత్తం', 'To a wrong number, or a wrong amount')),
      one(AskodoxWrongPay.cheat, Icons.report_rounded, askodoxWords(te, 'నన్ను మోసం చేశారు', 'I was cheated'),
          askodoxWords(te, 'నమ్మించి, భయపెట్టి లేదా లింక్ పంపి తీసుకున్నారు', 'By a story, a threat or a link')),
      one(AskodoxWrongPay.notMe, Icons.block_rounded, askodoxWords(te, 'నేను పంపనే లేదు', 'I did not send it'),
          askodoxWords(te, 'నాకు తెలియకుండా డబ్బు పోయింది', 'The money went without me')),
      one(AskodoxWrongPay.stuck, Icons.hourglass_top_rounded, askodoxWords(te, 'కట్ అయింది, వాళ్లకి రాలేదు', 'Cut, but they did not get it'),
          askodoxWords(te, 'పేమెంట్ మధ్యలో ఆగింది', 'The payment is stuck')),
      one(AskodoxWrongPay.unsure, Icons.help_outline_rounded, askodoxWords(te, 'నాకు సరిగ్గా తెలియదు', 'I am not sure'),
          askodoxWords(te, 'ముందు ఖాతా భద్రం చేద్దాం', 'Let us make the account safe first')),
    ];
  }

  List<Widget> _now(bool te) {
    final step = askodoxWrongPayFirst(_what!, te);
    final code = askodoxWords(te, 'డబ్బు తిరిగి ఇస్తామని కోడ్, స్కాన్ లేదా PIN అడిగేవాళ్లు మోసగాళ్లు. ఎవరికీ చెప్పకండి.',
        'Anyone who asks for a code, a scan or a PIN to return your money is cheating you. Tell nobody.');
    final truth = askodoxWords(te, 'డబ్బు తప్పకుండా తిరిగి వస్తుందని ఎవరూ మాట ఇవ్వలేరు. కానీ త్వరగా చెబితే అవకాశం ఎక్కువ.',
        'Nobody can promise that the money comes back. But the sooner you tell them, the better the chance.');
    return [
      AskodoxStepCard(
        strong: true,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(step.text, style: _big),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: Key('askodoxWrongPayDo-${step.act.name}'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56), backgroundColor: AskodoxLook.accent, foregroundColor: AskodoxLook.onAccent),
            onPressed: () => unawaited(_do(step.act, te)),
            icon: Icon(_actIcon(step.act)),
            label: Text(_actLabel(step.act, te)),
          ),
        ]),
      ),
      AskodoxStepCard(child: Text(code, key: const Key('askodoxWrongPayCode'), style: _big)),
      Text(truth, key: const Key('askodoxWrongPayTruth'), style: _small),
      _hear('${step.text} $code $truth', te),
    ];
  }

  List<Widget> _letter(bool te) {
    final english = askodoxWrongPayLetter(_what!, _facts);
    final own = askodoxWrongPayLetterOwn(_what!, _facts, te);
    return [
      if (_what == AskodoxWrongPay.slip)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Wrap(spacing: 8, children: [
            for (final (wrong, label) in [
              (false, askodoxWords(te, 'వేరేవాళ్లకి పంపాను', 'To a wrong person')),
              (true, askodoxWords(te, 'తప్పు మొత్తం పంపాను', 'A wrong amount')),
            ])
              ChoiceChip(
                  key: Key('askodoxWrongPaySlip-${wrong ? 'amount' : 'person'}'),
                  showCheckmark: false,
                  label: Text(label),
                  selected: _facts.wrongAmount == wrong,
                  onSelected: (_) => setState(() => _facts = _facts.copyWith(wrongAmount: wrong))),
          ]),
        ),
      AskodoxStepCard(child: Text(own, key: const Key('askodoxWrongPayOwn'), style: TextStyle(fontSize: 16, height: 1.5, color: AskodoxLook.text))),
      if (_facts.reference.isEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
              askodoxWords(te, 'రిఫరెన్స్ నంబర్ మెసేజ్‌లో లేదు. UPI యాప్ హిస్టరీలో ఈ పేమెంట్ నొక్కి చూసి, "వివరాలు మార్చు" లో రాయండి.',
                  'The reference number is not in the message. Tap this payment in your UPI app\'s history, then write it under "Change details".'),
              key: const Key('askodoxWrongPayNoRef'),
              style: _small),
        ),
      Wrap(spacing: 8, runSpacing: 8, children: [
        FilledButton.icon(
            key: const Key('askodoxWrongPayCopy'),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: english));
              if (mounted) _say(askodoxWords(te, 'కాపీ అయింది. మీ పేరు, నంబర్ రాసి బ్యాంక్‌కి ఇవ్వండి.', 'Copied. Write your name and number, then give it to the bank.'));
            },
            icon: const Icon(Icons.copy_rounded),
            label: Text(askodoxWords(te, 'కాపీ చేయి', 'Copy it'))),
        OutlinedButton.icon(
            key: const Key('askodoxWrongPayShare'),
            onPressed: () => unawaited(askodoxShareText(english)),
            icon: const Icon(Icons.share_rounded),
            label: Text(askodoxWords(te, 'నేను పంపుతాను', 'I will send it'))),
        OutlinedButton.icon(
            key: const Key('askodoxWrongPayEdit'),
            onPressed: () {
              _fillBoxes();
              _go(_At.type);
            },
            icon: const Icon(Icons.edit_outlined),
            label: Text(askodoxWords(te, 'వివరాలు మార్చు', 'Change details'))),
      ]),
      const SizedBox(height: 14),
      Text(askodoxWords(te, 'బ్యాంక్‌కి ఇచ్చేది ఇంగ్లీష్‌లో ఇలా ఉంటుంది:', 'What the bank gets, in English:'), style: _small),
      const SizedBox(height: 6),
      AskodoxStepCard(child: Text(english, key: const Key('askodoxWrongPayEnglish'), style: TextStyle(fontSize: 14, height: 1.45, color: AskodoxLook.text))),
      Text(askodoxWords(te, 'ఈ పేజీలోని వివరాలు ఈ ఫోన్‌లోనే ఉంటాయి.', 'What is on this page stays on this phone.'), style: _small),
    ];
  }

  List<Widget> _next(bool te) {
    final kept = _kept;
    final done = kept?.done ?? const <String>{};
    final rbi = kept != null && askodoxWrongPayRbiOpen(kept, _today);
    final steps = askodoxWrongPayNext(_what!, _facts, te);
    return [
      for (final (i, s) in (rbi ? [steps.last, ...steps.take(steps.length - 1)] : steps).indexed)
        AskodoxStepCard(
          key: Key('askodoxWrongPayStep-${s.id}'),
          strong: rbi && s.id == 'rbi',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${i + 1}. ${s.text}', style: _big.copyWith(fontSize: 16.5)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              if (s.act != AskodoxWrongPayDo.none)
                OutlinedButton.icon(
                    key: Key('askodoxWrongPayDo-${s.act.name}'),
                    onPressed: () => unawaited(_do(s.act, te)),
                    icon: Icon(_actIcon(s.act), size: 18),
                    label: Text(_actLabel(s.act, te))),
              if (s.id == 'bank')
                kept?.told == null
                    ? TextButton(key: const Key('askodoxWrongPayTold'), onPressed: () => unawaited(_bankTold(te)), child: Text(askodoxWords(te, 'బ్యాంక్‌కి ఇచ్చాను', 'I gave it to the bank')))
                    : Text(te ? 'ఇచ్చిన రోజు: ${askodoxWrongPayDayWords(kept!.told!, true)}' : askodoxFill('Given on: {0}', [askodoxWrongPayDayWords(kept!.told!, false)]), style: _small)
              else if (kept != null)
                TextButton(
                    key: Key('askodoxWrongPayDone-${s.id}'),
                    onPressed: () => unawaited(_keep(te, done: done.contains(s.id) ? ({...done}..remove(s.id)) : {...done, s.id})),
                    child: Text(done.contains(s.id) ? askodoxWords(te, '✓ చేశాను', '✓ Done') : askodoxWords(te, 'ఇది చేశాను', 'I did this'))),
            ]),
          ]),
        ),
      if (kept?.told != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextField(
              key: const Key('askodoxWrongPayNumber'),
              controller: _number,
              onChanged: (v) => unawaited(_keep(te, number: v.trim())),
              decoration: InputDecoration(labelText: askodoxWords(te, 'బ్యాంక్ ఇచ్చిన ఫిర్యాదు నంబర్', 'The complaint number from the bank'))),
        ),
      if (kept?.askOn == null) ...[
        Text(askodoxWords(te, 'మూడు రోజుల తర్వాత యాప్ తెరిచినప్పుడు, ఏమైందో అడగనా? దీని కోసం ఈ వివరాలు ఈ ఫోన్‌లో ఉంచుతాను.',
            'Shall I ask how it went when you open the app after three days? For that I keep these details on this phone.'), style: _big.copyWith(fontSize: 16.5)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          FilledButton(
              key: const Key('askodoxWrongPayRemind'),
              onPressed: () async {
                if (await _keep(te, ask: true) && mounted) _say(askodoxWords(te, 'సరే, మూడు రోజుల తర్వాత అడుగుతాను.', 'All right, I will ask after three days.'));
              },
              child: Text(askodoxWords(te, 'అప్పుడు అడుగు', 'Ask me then'))),
          TextButton(
              key: const Key('askodoxWrongPayNoRemind'),
              onPressed: () => context.canPop() ? context.pop() : context.go('/'),
              child: Text(askodoxWords(te, 'అవసరం లేదు', 'No need'))),
        ]),
      ] else
        Text(te ? '${askodoxWrongPayDayWords(kept!.askOn!, true)} తర్వాత యాప్ తెరిచినప్పుడు అడుగుతాను.' : askodoxFill('I will ask when you open the app from {0}.', [askodoxWrongPayDayWords(kept!.askOn!, false)]),
            key: const Key('askodoxWrongPayAskOn'), style: _small),
    ];
  }

  List<Widget> _follow(bool te) {
    Widget one(String key, IconData icon, String title, String sub, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: AskodoxStepChoice(key: Key('askodoxWrongPay-$key'), icon: icon, color: AskodoxLook.accentText, title: title, sub: sub, onTap: onTap));
    return [
      one('back', Icons.check_circle_rounded, askodoxWords(te, 'డబ్బు తిరిగి వచ్చింది', 'The money came back'), askodoxWords(te, 'ఈ ఫిర్యాదు ముగిసింది', 'This complaint is over'),
          () => unawaited(_remove(askodoxWords(te, 'సంతోషం. ఈ వివరాలు ఫోన్‌లోంచి తీసేశాను.', 'Glad to hear it. I took these details off the phone.')))),
      one('wait', Icons.hourglass_top_rounded, askodoxWords(te, 'ఇంకా జవాబు లేదు', 'No answer yet'), askodoxWords(te, 'తర్వాత ఏం చేయాలో చూపిస్తాను', 'I will show what to do next'), () async {
        if (await _keep(te, ask: true) && mounted) _go(_At.next);
      }),
      one('refused', Icons.block_rounded, askodoxWords(te, 'బ్యాంక్ కాదంది', 'The bank said no'), askodoxWords(te, 'RBI కి చెప్పవచ్చు', 'You can tell RBI'), () async {
        if (await _keep(te, refused: true, ask: true) && mounted) _go(_At.next);
      }),
      TextButton(
          key: const Key('askodoxWrongPay-forget'),
          onPressed: () => unawaited(_remove(askodoxWords(te, 'తీసేశాను. ఇక అడగను.', 'Taken away. I will not ask again.'))),
          child: Text(askodoxWords(te, 'ఇది తీసేయి, ఇక అడగొద్దు', 'Take this away, do not ask again'))),
    ];
  }
}

/// Home: the day to ask has come. No amount and no name here: others hold this phone too.
class AskodoxWrongPayHomeLine extends ConsumerWidget {
  const AskodoxWrongPayHomeLine({super.key, required this.te});
  final bool te;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (askodoxEarlyAccessSoon(askodoxWrongPayRoute)) return const SizedBox.shrink();
    final now = ref.watch(askodoxWrongPayClockProvider)();
    final due = askodoxWrongPayDue(ref.watch(askodoxWrongPayProvider), now);
    if (due.isEmpty) return const SizedBox.shrink();
    final c = due.last;
    return Padding(
      key: const Key('askodoxWrongPayHome'),
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
      child: Material(
        color: AskodoxLook.sheet,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: AskodoxLook.line)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 8, 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(askodoxWords(te, 'మీ ఫిర్యాదు ఎంతవరకు వచ్చిందో చూద్దామా?', 'Shall we see how your complaint is going?'),
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: AskodoxLook.text)),
            Wrap(children: [
              TextButton(
                  key: const Key('askodoxWrongPayHomeOpen'),
                  onPressed: () => context.push('$askodoxWrongPayRoute?case=${c.id}'),
                  child: Text(askodoxWords(te, 'చూద్దాం', 'Let us see'))),
              TextButton(
                  key: const Key('askodoxWrongPayHomeLater'),
                  onPressed: () => unawaited(ref.read(askodoxWrongPayProvider.notifier).save(c.copyWith(askOn: DateTime(now.year, now.month, now.day + 1))).catchError((_) {})),
                  child: Text(askodoxWords(te, 'రేపు అడుగు', 'Ask tomorrow'))),
            ]),
          ]),
        ),
      ),
    );
  }
}
