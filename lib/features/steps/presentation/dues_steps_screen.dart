import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../fast_bill/money_said.dart';
import '../../pos/data/due_payment.dart';
import '../../pos/data/pos_repository.dart';
import '../../pos/presentation/pos_bills_screens.dart' show askodoxSettleBill;
import '../../pos/presentation/pos_common.dart';
import '../domain/step_logic.dart';
import '../../../config/theme/askodox_look.dart';
import 'money_faces.dart';
import 'step_kit.dart';
import '../../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../pos/data/seen_before.dart';
import '../../../core/i18n/how_many.dart';

/// `/biz/:id/money/dues` (owner 2026-11-22, "3 steps"): ① who paid? (the total owed on top, contacts-style list)
/// ② how much? (dialer keypad, "all" suggested, cash | online) ③ ✓ with a WhatsApp receipt. One payment is spread
/// over the person's bills oldest first; "bill by bill" marks one chosen bill paid (yes / no / stop). Reminders live
/// on `/pos/:id/dues`. The old page is gone (owner 2026-12-11, tester advice 25).
class AskodoxDuesStepsScreen extends ConsumerStatefulWidget {
  const AskodoxDuesStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxDuesStepsScreen> createState() => _AskodoxDuesStepsScreenState();
}

class _AskodoxDuesStepsScreenState extends ConsumerState<AskodoxDuesStepsScreen> {
  int _step = 1;
  AskodoxJson? _data;

  /// The list of the last time stands here while the new one comes: nothing is collected on it.
  bool _old = false;
  Object? _error;
  final _search = TextEditingController();
  String _q = '';
  AskodoxJson? _person;
  String _typed = '';
  /// The amount on the pad is our suggestion (the whole due): the first digit typed REPLACES it, never joins it
  /// (₹360 shown + "100" typed used to read ₹3,60,100).
  bool _suggested = false;
  String _pay = 'cash';
  bool _busy = false;

  final _payment = AskodoxDuePayment();
  int _received = 0;
  int _left = 0;
  String _shopName = '';

  bool get _te => askodoxPosTe(context);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    unawaited(ref.read(askodoxPosRepositoryProvider).shopState(widget.businessId).then((shop) {
      if (mounted) setState(() => _shopName = '${shop['name'] ?? ''}');
    }, onError: (_) {}));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// True = the page shows what is written now.
  Future<bool> _load() async {
    try {
      final repo = ref.read(askodoxPosRepositoryProvider);
      final now = await askodoxSeenBefore<AskodoxJson>(repo, widget.businessId, 'dues', () => repo.dues(widget.businessId),
          empty: _data == null, show: (d, {required old}) {
        if (!mounted) return;
        setState(() {
          _data = d;
          _old = old;
          _error = null;
        });
      });
      return now && mounted;
    } catch (e) {
      if (mounted) setState(() => _error = e);
      return false;
    }
  }

  /// This person as the freshly read list has them; null = nothing is owed any more.
  AskodoxJson? _now(AskodoxJson person) => AskodoxDuePayment.personIn(_data, person);

  String _nameOf(AskodoxJson p) => '${p['name']}'.trim().isEmpty ? (askodoxWords(_te, 'పేరు లేదు', 'No name')) : '${p['name']}';

  List<AskodoxJson> get _people {
    final q = _q.trim().toLowerCase();
    final all = askodoxPosList(_data?['people']);
    if (q.isEmpty) return all;
    return all.where((p) => '${p['name']}'.toLowerCase().contains(q) || '${p['last4']}'.contains(q)).toList();
  }

  void _open(AskodoxJson p) {
    if (_old) {
      unawaited(_load());
      return askodoxPosSnack(context, askodoxNotNowYet(_te));
    }
    _payment.fresh();
    setState(() {
      _person = p;
      _typed = '${askodoxPosInt(p['due_paise']) ~/ 100}';
      _suggested = true;
      _pay = 'cash';
      _step = 2;
    });
  }

  /// The money in: spread over the bills oldest first ([AskodoxDuePayment]); when a part fails, only what is left is asked.
  Future<void> _collect() async {
    final te = _te;
    final person = _person;
    if (person == null || _busy) return;
    final due = askodoxPosInt(person['due_paise']);
    final amount = askodoxKeypadPaise(_typed);
    if (amount <= 0) {
      askodoxPosSnack(context, askodoxWords(te, 'ఎంత ఇచ్చారో రాయండి.', 'Type how much they paid.'));
      return;
    }
    if (amount > due) {
      askodoxPosSnack(context, te ? 'బాకీ ${askodoxStepRupees(due)} కంటే ఎక్కువ రాయలేం.' : askodoxFill('Cannot be more than the due {0}.', [askodoxStepRupees(due)]));
      return;
    }
    setState(() => _busy = true);
    try {
      final out = await _payment.take(ref.read(askodoxPosRepositoryProvider), widget.businessId, person, amount, _pay,
          again: () async => await _load() ? _data : null);
      if (!mounted) return;
      final failed = out.failed;
      if (failed == null) {
        setState(() {
          _received = out.got;
          _left = out.left;
          _step = 3;
          _old = true; // this list still has what was just paid: nobody pays it twice when the new one does not come
        });
        ref.read(askodoxMoneySaidProvider)(cash: _pay == 'cash' ? out.got : 0, online: _pay == 'cash' ? 0 : out.got);
        unawaited(_load());
        return;
      }
      if (out.read) {
        setState(() {
          _person = out.now;
          if (out.now == null) {
            _typed = '';
            _step = 1;
          } else if (out.got > 0) {
            _typed = '${(amount - out.got) ~/ 100}';
            _suggested = true;
          }
        });
      }
      askodoxPosSnack(
          context,
          out.got > 0
              ? (te
                  ? '${askodoxStepRupees(out.got)} రాశాను, మిగతాది రాయలేకపోయాను: ${failed.message(te)}'
                  : askodoxFill('Saved {0}; these could not be saved: {1}', [askodoxStepRupees(out.got), failed.message(te)]))
              : failed.message(te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _receipt() async {
    final te = _te;
    final person = _person;
    if (person == null) return;
    final shop = _shopName.isEmpty ? 'ASKODOX' : _shopName;
    final text = te
        ? '$shop: ${_nameOf(person)} గారు, ${askodoxStepRupees(_received)} అందింది. మిగిలిన బాకీ ${askodoxStepRupees(_left)}. ధన్యవాదాలు 🙏'
        : askodoxFill('{0}: {1}, we received {2}. Balance due {3}. Thank you 🙏', [shop, _nameOf(person), askodoxStepRupees(_received), askodoxStepRupees(_left)]);
    final opened = await launchUrl(Uri.parse('https://wa.me/?text=${Uri.encodeComponent(text)}'), mode: LaunchMode.externalApplication)
        .catchError((_) => false);
    if (!opened) {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) askodoxPosSnack(context, askodoxWords(te, 'WhatsApp తెరుచుకోలేదు — మెసేజ్ కాపీ చేశాను.', 'WhatsApp did not open — message copied.'));
    }
  }

  /// One chosen bill of this person marked paid in full: the way it came, then yes / no / stop.
  Future<void> _byBill(AskodoxJson person) async {
    final te = _te;
    final bills = askodoxPosList(person['bills'])
      ..sort((a, b) => '${a['local_date']} ${a['number']}'.compareTo('${b['local_date']} ${b['number']}'));
    final bill = await showModalBottomSheet<AskodoxJson>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(key: const Key('askodoxDuesStepsBills'), shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
          Text(askodoxWords(te, 'ఏ బిల్లు కట్టారు?', 'Which bill was paid?'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          for (final b in bills)
            AskodoxStepPersonRow(
              key: Key('askodoxDuesStepsBill-${b['id']}'),
              name: '${b['number']}',
              sub: [
                '${b['local_date'] ?? ''}',
                if (askodoxPosInt(b['total_paise']) > askodoxPosInt(b['due_paise']))
                  te ? 'బిల్లు ${askodoxStepRupees(askodoxPosInt(b['total_paise']))}' : askodoxFill('bill {0}', [askodoxStepRupees(askodoxPosInt(b['total_paise']))]),
              ].where((x) => x.isNotEmpty).join(' · '),
              amount: askodoxStepRupees(askodoxPosInt(b['due_paise'])),
              amountColor: askodoxStepWarn,
              onTap: () => Navigator.pop(ctx, b),
            ),
        ]),
      ),
    );
    if (bill == null || !mounted) return;
    final ok = await askodoxSettleBill(context, ref, widget.businessId, bill, askodoxPosInt(bill['due_paise']));
    if (!ok || !mounted) return;
    _old = true;
    final again = await _load() ? _now(person) : null; // not read = back to the list, which says that it is an old one
    if (!mounted) return;
    setState(() {
      if (again == null) {
        _person = null;
        _typed = '';
        _step = 1;
      } else {
        _person = again;
        _typed = '${askodoxPosInt(again['due_paise']) ~/ 100}';
        _suggested = true;
      }
    });
  }

  void _heardName(String words) {
    final w = words.trim().replaceAll(RegExp(r'[.,!?]'), '');
    if (w.isEmpty) return;
    final all = askodoxPosList(_data?['people']);
    final hit = all.where((p) {
      final n = '${p['name']}'.toLowerCase();
      return n.isNotEmpty && w.toLowerCase().split(RegExp(r'\s+')).any((part) => part.length > 1 && n.contains(part));
    }).toList();
    if (hit.length == 1) {
      _open(hit.single);
      if (_old) return;
      final paise = askodoxSpokenRupees(w);
      if (paise != null && paise > 0 && paise <= askodoxPosInt(hit.single['due_paise'])) setState(() => _typed = '${paise ~/ 100}');
      return;
    }
    setState(() {
      _search.text = w;
      _q = w;
    });
  }

  void _heardAmount(String words) {
    final paise = askodoxSpokenRupees(words);
    if (paise == null) {
      askodoxPosSnack(context, _te ? 'ఎంతో అర్థం కాలేదు: "$words". ఇంకోసారి చెప్పండి.' : askodoxFill('No amount in "{0}"', [words]));
      return;
    }
    final w = words.toLowerCase();
    setState(() {
      _typed = '${paise ~/ 100}';
      if (w.contains('online') || w.contains('ఆన్‌లైన్') || w.contains('upi') || w.contains('phonepe') || w.contains('ఫోన్ పే')) {
        _pay = 'online';
      }
    });
  }

  List<AskodoxStepMore> _more() {
    final te = _te;
    final id = widget.businessId;
    return [
      AskodoxStepMore('askodoxDuesStepsRemind', askodoxWords(te, 'గుర్తులు పంపు (WhatsApp)', 'Send reminders (WhatsApp)'), Icons.notifications_active_rounded,
          () => context.push('/pos/$id/dues')),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final title = askodoxWords(te, 'బాకీలు', 'Dues');
    final person = _person;
    return switch (_step) {
      2 when person != null => AskodoxStepScaffold(
          key: const Key('askodoxDuesSteps2'),
          title: title,
          sub: _shopName,
          step: 2,
          question: askodoxWords(te, 'ఎంత ఇచ్చారు?', 'How much did they pay?'),
          onBack: () => setState(() => _step = 1),
          more: _more(),
          body: _amountStep(te, person),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxDuesStepsGot'),
            label: askodoxWords(te, 'వచ్చింది', 'Received'),
            icon: Icons.check_rounded,
            busy: _busy,
            onPressed: askodoxKeypadPaise(_typed) > 0 ? _collect : null,
            onSpoken: _heardAmount,
          ),
        ),
      3 when person != null => AskodoxStepScaffold(
          key: const Key('askodoxDuesSteps3'),
          title: title,
          sub: _shopName,
          step: 3,
          more: _more(),
          body: _doneStep(te, person),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxDuesStepsNext'),
            label: askodoxWords(te, 'ఇంకొకరు', 'Someone else'),
            icon: Icons.arrow_forward_rounded,
            onPressed: () => setState(() {
              _person = null;
              _typed = '';
              _step = 1;
            }),
          ),
        ),
      _ => AskodoxStepScaffold(
          key: const Key('askodoxDuesSteps1'),
          title: title,
          sub: _shopName,
          step: 1,
          question: askodoxWords(te, 'ఎవరు కట్టారు?', 'Who paid?'),
          // "Send reminders" is this step's big button; it stands under the title only on the later steps.
          body: AskodoxSeenBefore(old: _old, child: _peopleStep(te)),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxDuesStepsRemindAll'),
            label: askodoxWords(te, 'గుర్తులు పంపు', 'Send reminders'),
            icon: Icons.send_rounded,
            outline: true,
            onPressed: () => context.push('/pos/${widget.businessId}/dues'),
            onSpoken: _heardName,
          ),
        ),
    };
  }

  Widget _peopleStep(bool te) {
    if (_error != null && _data == null) return AskodoxPosError(error: _error!, onRetry: _load);
    if (_data == null) return const AskodoxPageLoading();
    final all = askodoxPosList(_data?['people']);
    final people = _people;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: [
        AskodoxStepBigNumber(askodoxStepRupees(askodoxPosInt(_data?['total_paise'])),
            label: te ? '${all.length} మంది బాకీ' : (all.length == 1 ? askodoxWordsFor('1 person owes') : askodoxFill('{0} people owe', [all.length])), color: askodoxStepWarn, size: 40),
        const SizedBox(height: 12),
        if (all.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(askodoxWords(te, 'ఎవరూ బాకీ లేరు 👍', 'Nobody owes anything 👍'),
                key: const Key('askodoxDuesStepsNone'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          )
        else ...[
          AskodoxStepSearch(
            fieldKey: const Key('askodoxDuesStepsSearch'),
            controller: _search,
            hint: askodoxWords(te, 'పేరు చెప్పండి / టైప్', 'Say / type a name'),
            onChanged: (v) => setState(() => _q = v),
          ),
          const SizedBox(height: 4),
          for (final p in people)
            AskodoxStepPersonRow(
              key: Key('askodoxDuesStepsPerson-${p['name']}-${p['last4']}'),
              name: _nameOf(p),
              sub: [
                te ? askodoxHowMany(askodoxPosList(p['bills']).length, 'బిల్లు', 'బిల్లులు') : askodoxFill('{0} bills', [askodoxPosList(p['bills']).length]),
                if ('${p['last4'] ?? ''}'.isNotEmpty) '••${p['last4']}',
                if ('${p['oldest'] ?? ''}'.length >= 10)
                  te
                      ? '${'${p['oldest']}'.substring(8, 10)}/${'${p['oldest']}'.substring(5, 7)} నుంచి'
                      : askodoxFill('since {0}/{1}', ['${p['oldest']}'.substring(8, 10), '${p['oldest']}'.substring(5, 7)]),
              ].join(' · '),
              amount: askodoxStepRupees(askodoxPosInt(p['due_paise'])),
              onTap: () => _open(p),
            ),
          if (people.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(te ? '"$_q" పేరుతో ఎవరూ లేరు' : askodoxFill('No one called "{0}"', [_q]), textAlign: TextAlign.center),
            ),
        ],
      ]),
    );
  }

  Widget _amountStep(bool te, AskodoxJson person) {
    final due = askodoxPosInt(person['due_paise']);
    final rupees = due ~/ 100;
    final quick = <(String, String)>[
      (te ? 'మొత్తం ${askodoxStepRupees(due)}' : askodoxFill('All {0}', [askodoxStepRupees(due)]), '$rupees'),
      if (rupees > 1000) ('₹1,000', '1000'),
      if (rupees > 500) ('₹500', '500'),
    ];
    return ListView(padding: const EdgeInsets.fromLTRB(16, 2, 16, 12), children: [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(color: AskodoxLook.adapt(const Color(0xFFFFF6E8)), borderRadius: BorderRadius.circular(18)),
        child: Row(children: [
          CircleAvatar(
            radius: 22,
            backgroundColor: AskodoxLook.adapt(const Color(0xFFEBD9BF)),
            child: Text(_nameOf(person).characters.first.toUpperCase(),
                style: TextStyle(color: askodoxStepInfo, fontWeight: FontWeight.w800, fontSize: 18)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_nameOf(person), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: askodoxStepInk)),
              Text(te ? 'బాకీ ${askodoxStepRupees(due)}' : askodoxFill('Due {0}', [askodoxStepRupees(due)]),
                  style: TextStyle(fontSize: 12.5, color: askodoxStepMuted)),
            ]),
          ),
        ]),
      ),
      if (askodoxPosList(person['bills']).length > 1)
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            key: const Key('askodoxDuesStepsByBill'),
            onPressed: () => _byBill(person),
            icon: const Icon(Icons.receipt_long_outlined, size: 18),
            label: Text(te
                ? 'బిల్లు వారీగా (${askodoxPosList(person['bills']).length})'
                : askodoxFill('Bill by bill ({0})', [askodoxPosList(person['bills']).length])),
          ),
        ),
      const SizedBox(height: 10),
      AskodoxStepToggle(
        options: [('cash', askodoxWords(te, 'క్యాష్', 'Cash')), ('online', askodoxWords(te, 'ఆన్‌లైన్', 'Online'))],
        value: _pay,
        onChanged: (v) => setState(() => _pay = v),
      ),
      const SizedBox(height: 10),
      AskodoxStepAmountPad(
          value: _typed,
          quick: quick,
          onChanged: (v) => setState(() {
                if (_suggested && v.length > _typed.length && v.startsWith(_typed)) {
                  v = v.substring(_typed.length).replaceFirst(RegExp(r'^0+'), '');
                }
                _suggested = false;
                _typed = v;
              })),
    ]);
  }

  Widget _doneStep(bool te, AskodoxJson person) => ListView(padding: const EdgeInsets.fromLTRB(16, 28, 16, 16), children: [
        if (AskodoxLook.fresh)
          AskodoxStepMoneyFace(
            amount: askodoxStepRupees(_received),
            word: askodoxWords(te, 'వచ్చింది', 'received'),
            sub: '${_nameOf(person)} · ${_pay == 'online' ? askodoxWords(te, 'ఆన్‌లైన్', 'online') : askodoxWords(te, 'క్యాష్', 'cash')}',
          )
        else ...[
          const Center(child: AskodoxStepDoneMark()),
          const SizedBox(height: 26),
          AskodoxStepBigNumber(te ? '${askodoxStepRupees(_received)} వచ్చింది' : askodoxFill('{0} received', [askodoxStepRupees(_received)]),
              label: '${_nameOf(person)} · ${_pay == 'online' ? (te ? 'ఆన్‌లైన్' : 'online') : (te ? 'క్యాష్' : 'cash')}', size: 32),
        ],
        const SizedBox(height: 10),
        Center(
          child: AskodoxStepPill(
              _left > 0
                  ? (te ? 'ఇంకా బాకీ ${askodoxStepRupees(_left)}' : askodoxFill('Still due {0}', [askodoxStepRupees(_left)]))
                  : (askodoxWords(te, 'బాకీ పూర్తిగా తీరింది ✓', 'All dues cleared ✓')),
              kind: _left > 0 ? 'warn' : 'good'),
        ),
        const SizedBox(height: 22),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          AskodoxStepRoundAction(
              key: const Key('askodoxDuesStepsReceipt'),
              icon: Icons.send_rounded,
              label: askodoxWords(te, 'రసీదు పంపు', 'Send receipt'),
              color: AskodoxLook.adapt(const Color(0xFF29843E)),
              onTap: _receipt),
        ]),
      ]);
}
