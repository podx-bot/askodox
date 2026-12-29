
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../config/theme/askodox_look.dart';
import '../../core/i18n/app_words.dart';
import '../pos/data/pos_repository.dart';
import '../pos/domain/pos_money.dart';
import '../pos/presentation/pos_common.dart';
import '../steps/presentation/marketplace_widgets.dart' show AskodoxYesNoStop;
import '../../core/net/while_in_front.dart';

/// Change at the door (owner 2026-12-25; server `change_money.py`): the customer says with the order which amount they will
/// hand over, the delivery person brings the change, and at the door both phones show the same figures. Nobody is blamed,
/// nothing here blocks an order or a delivery, and ASKODOX holds no money.

/// "Exactly the bill" -- a choice, so it stays right when the bill changes (the server's `EXACT`).
const askodoxCashExact = -1;

/// The customer pays by UPI: no change to bring.
const askodoxCashUpi = -2;

/// The round amounts people hand over for this bill, in paise (twin of the server's `chips`).
List<int> askodoxCashNotes(int due) {
  final out = <int>{};
  for (final step in const [10000, 50000, 100000]) {
    final up = (due + step - 1) ~/ step * step;
    if (up > due) {
      out.add(up);
    } else if (step != 100000) {
      out.add(up + step);
    }
  }
  return (out.toList()..sort()).take(3).toList();
}

/// Notes and coins are said in whole rupees: "₹600", never "₹600.00".
String _rupees(int paise) => paise % 100 == 0 ? askodoxPaise(paise).replaceFirst(RegExp(r'\.00$'), '') : askodoxPaise(paise);

int _n(AskodoxJson c, String key) => askodoxPosInt(c[key]);

List<int> _chipsOf(AskodoxJson c) =>
    c['chips'] is List ? [for (final v in c['chips'] as List) if (v is num) v.toInt()] : askodoxCashNotes(_n(c, 'due_paise'));

/// "Which amount will you give?" as chips. [value] 0 = nothing said yet.
class AskodoxCashNoteChips extends StatelessWidget {
  const AskodoxCashNoteChips(
      {super.key, required this.notes, required this.value, required this.onPick, required this.te, this.upi = false, this.busy = false});
  final List<int> notes;
  final int value;
  final ValueChanged<int> onPick;
  final bool te;
  final bool upi;
  final bool busy;

  @override
  Widget build(BuildContext context) => Wrap(spacing: 8, runSpacing: 8, children: [
        for (final v in [askodoxCashExact, ...notes, if (upi) askodoxCashUpi])
          ChoiceChip(
            key: Key('askodoxCashNote-$v'),
            showCheckmark: false,
            selected: value == v,
            selectedColor: AskodoxLook.accent,
            labelPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            labelStyle: TextStyle(
                fontSize: 17,
                fontWeight: AskodoxLook.fresh ? FontWeight.w700 : FontWeight.w800,
                color: value == v ? AskodoxLook.onAccent : AskodoxLook.text),
            label: Text(switch (v) {
              askodoxCashExact => askodoxWords(te, 'సరిగ్గా ఇస్తా', 'Exact amount'),
              askodoxCashUpi => askodoxWords(te, 'యూపీఐ చేస్తా', 'By UPI'),
              _ => _rupees(v),
            }),
            onSelected: busy ? null : (_) => onPick(v),
          ),
      ]);
}

Widget _sum(String words, int paise, {bool big = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(children: [
        Expanded(child: Text(words, style: TextStyle(fontSize: big ? 18 : 16, fontWeight: big ? FontWeight.w800 : FontWeight.w500))),
        Text(_rupees(paise),
            style: TextStyle(fontSize: big ? 22 : 17, fontWeight: FontWeight.w900, color: big ? AskodoxLook.good : AskodoxLook.text)),
      ]),
    );

Widget _box({required Key key, required List<Widget> children}) => Container(
      key: key,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: AskodoxLook.sheet, borderRadius: BorderRadius.circular(16), border: Border.all(color: AskodoxLook.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );

const _bold = TextStyle(fontSize: 18, fontWeight: FontWeight.w800);

/// The customer's own order: "how much will you give?" before, "is the change in your hand?" at the door.
class AskodoxChangeCard extends ConsumerStatefulWidget {
  const AskodoxChangeCard({super.key, required this.orderId, required this.change, required this.te, required this.onChanged});
  final String orderId;
  final AskodoxJson change;
  final bool te;

  /// The order is read again (the same figures stand on other places of the page).
  final Future<void> Function() onChanged;

  @override
  ConsumerState<AskodoxChangeCard> createState() => _ChangeCardState();
}

class _ChangeCardState extends ConsumerState<AskodoxChangeCard> {
  bool _busy = false;
  bool _edit = false;

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  Future<void> _do(Future<Object?> Function() call) async {
    setState(() => _busy = true);
    try {
      await call();
      _edit = false;
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(widget.te));
    } catch (_) {
      if (mounted) askodoxPosSnack(context, askodoxWords(widget.te, 'వెళ్ళలేదు. మళ్ళీ నొక్కండి.', 'It was not sent. Tap again.'));
    }
    try {
      await widget.onChanged();
    } catch (_) {}
    if (mounted) setState(() => _busy = false);
  }

  void _answer(String answer, {int given = 0}) => _do(() => _repo.changeAnswer(widget.orderId, answer,
      seenGiven: _n(widget.change, 'given_paise'), seenBack: _n(widget.change, 'back_paise'), given: given));

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    final c = widget.change;
    final door = '${c['door'] ?? ''}';
    final due = _n(c, 'due_paise'), back = _n(c, 'back_paise'), given = _n(c, 'given_paise');
    const key = Key('askodoxChangeCard');
    if (door.isEmpty) {
      if (c['can_note'] != true) return const SizedBox.shrink();
      final note = _n(c, 'note_paise');
      final has = '${c['has'] ?? ''}';
      return _box(key: key, children: [
        Text(askodoxWords(te, 'క్యాష్ ఎంత ఇస్తారు?', 'How much cash will you give?'), style: _bold),
        const SizedBox(height: 2),
        Text(askodoxWords(te, 'ముందే చెబితే డెలివరీ మనిషి చిల్లర తెస్తారు.', 'Say it now and the delivery person brings the change.'),
            style: TextStyle(color: AskodoxLook.muted)),
        const SizedBox(height: 10),
        AskodoxCashNoteChips(
            notes: _chipsOf(c),
            value: c['exact'] == true ? askodoxCashExact : note,
            te: te,
            upi: true,
            busy: _busy,
            onPick: (v) => _do(() => v == askodoxCashUpi ? _repo.deskPayChoice(widget.orderId, 'online') : _repo.cashNote(widget.orderId, v))),
        if (note > due) ...[
          const SizedBox(height: 10),
          _sum(askodoxWords(te, 'మీకు తిరిగి వచ్చేది', 'You get back'), note - due, big: true),
        ],
        if (has == 'yes' || has == 'shop')
          Text(askodoxWords(te, 'చిల్లర తెస్తున్నారు ✓', 'They are bringing your change money ✓'),
              key: const Key('askodoxChangeComing'), style: TextStyle(color: AskodoxLook.good, fontWeight: FontWeight.w800)),
        if (has == 'no')
          Text(askodoxWords(te, 'చిల్లర దొరకలేదు. యూపీఐ చేస్తారా?', 'No small change was found. Can you pay by UPI?'),
              key: const Key('askodoxChangeNone'), style: TextStyle(color: AskodoxLook.warnText, fontWeight: FontWeight.w800)),
      ]);
    }
    if (door == 'agreed') return const SizedBox.shrink();
    final figures = [
      _sum(askodoxWords(te, 'బిల్లు', 'Bill'), due),
      _sum(askodoxWords(te, 'మీరు ఇచ్చింది', 'You gave'), given),
      if (back > 0) _sum(askodoxWords(te, 'మీకు రావాల్సింది', 'Back to you'), back, big: true),
      const SizedBox(height: 8),
    ];
    final others = [
      const SizedBox(height: 10),
      Text(askodoxWords(te, 'మీరు ఎంత ఇచ్చారు?', 'How much did you give?'), style: _bold),
      const SizedBox(height: 8),
      AskodoxCashNoteChips(
          notes: _chipsOf(c), value: 0, te: te, busy: _busy, onPick: (v) => _answer('change', given: v == askodoxCashExact ? due : v)),
    ];
    if (door == 'exact') {
      return _box(key: key, children: [
        ...figures,
        TextButton(
            key: const Key('askodoxChangeExactEdit'),
            onPressed: _busy ? null : () => setState(() => _edit = !_edit),
            child: Text(askodoxWords(te, 'సరిచెయ్యి', 'Change'))),
        if (_edit) ...others,
      ]);
    }
    if (door == 'not_yet' || door == 'owed') {
      return _box(key: key, children: [
        ...figures,
        Text(
            door == 'owed'
                ? askodoxWords(te, 'ఈ డబ్బు షాప్ మీకు ఇవ్వాలి. షాప్‌కి తెలుసు.', 'The shop owes you this money. The shop knows.')
                : askodoxWords(te, 'డెలివరీ మనిషికి చెప్పాం. వచ్చాక నొక్కండి.', 'The delivery person was told. Tap when you get it.'),
            style: const TextStyle(fontSize: 16)),
        const SizedBox(height: 8),
        FilledButton(
            key: const Key('askodoxChangeGot'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: _busy ? null : () => _answer('yes'),
            child: Text(askodoxWords(te, 'వచ్చాయి', 'I got it'))),
      ]);
    }
    final later = door == 'owed_ask', came = door == 'settled' || (!later && back > 0);
    return _box(key: key, children: [
      ...figures,
      Text(
          switch (door) {
            'owed_ask' => askodoxWords(te, 'చిల్లర లేదు. షాప్ తర్వాత ఇస్తుంది, సరేనా?', 'No small change now. The shop will give it later, OK?'),
            'settled' => askodoxWords(te, 'షాప్ ఇచ్చేశామంటోంది. వచ్చిందా?', 'The shop says it gave it. Did you get it?'),
            _ when back > 0 => askodoxWords(te, 'చిల్లర మీ చేతికి వచ్చిందా?', 'Is the cash change in your hand?'),
            _ => askodoxWords(te, 'ఈ లెక్క సరిగ్గా ఉందా?', 'Is this right?'),
          },
          style: _bold),
      const SizedBox(height: 10),
      AskodoxYesNoStop(
          keyPrefix: 'askodoxChange',
          // "Is this right?" is ours to approve; did the money come / is later OK is theirs to say.
          yesLabel: later
              ? askodoxWords(te, 'సరే', 'OK')
              : came
                  ? askodoxWords(te, 'వచ్చింది', 'Got it')
                  : null,
          editLabel: later || came ? askodoxWords(te, 'నేను ఇచ్చింది వేరే', 'I gave another amount') : null,
          noLabel: later
              ? askodoxWords(te, 'వద్దు', 'No')
              : came
                  ? askodoxWords(te, 'ఇంకా రాలేదు', 'Not yet')
                  : null,
          busy: _busy,
          editing: _edit,
          onYes: () => _answer('yes'),
          onEdit: () => setState(() => _edit = !_edit),
          onNo: () => _answer('no')),
      if (_edit) ...others,
    ]);
  }
}

/// The delivery person's job: what the customer will give, the change to carry, "do you have it?".
class AskodoxRiderChange extends ConsumerStatefulWidget {
  const AskodoxRiderChange({super.key, required this.jobId, required this.change, required this.te});
  final String jobId;
  final AskodoxJson change;
  final bool te;

  @override
  ConsumerState<AskodoxRiderChange> createState() => _RiderChangeState();
}

class _RiderChangeState extends ConsumerState<AskodoxRiderChange> {
  late AskodoxJson _c = widget.change;
  bool _busy = false;

  @override
  void didUpdateWidget(AskodoxRiderChange old) {
    super.didUpdateWidget(old);
    if (!_busy) _c = widget.change;
  }

  Future<void> _say(String has) async {
    setState(() => _busy = true);
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).riderChange(widget.jobId, has);
      if (mounted) setState(() => _c = askodoxPosMap(out['change']));
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(widget.te));
    } catch (_) {}
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    final carry = _n(_c, 'carry_paise');
    if ('${_c['door'] ?? ''}'.isNotEmpty || carry <= 0) return const SizedBox.shrink();
    final has = '${_c['has'] ?? ''}';
    Widget pick(String id, String words) => ChoiceChip(
          key: Key('askodoxRiderChange-$id'),
          showCheckmark: false,
          selected: has == id,
          selectedColor: AskodoxLook.accent,
          labelStyle: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: has == id ? AskodoxLook.onAccent : AskodoxLook.text),
          label: Text(words),
          onSelected: _busy ? null : (_) => _say(id),
        );
    return _box(key: const Key('askodoxRiderChange'), children: [
      _sum(askodoxWords(te, 'కస్టమర్ ఇచ్చేది', 'Customer gives'), _n(_c, 'note_paise')),
      _sum(askodoxWords(te, 'మీరు తీసుకెళ్ళాల్సిన చిల్లర', 'Cash change to carry'), carry, big: true),
      const SizedBox(height: 8),
      Text(askodoxWords(te, 'చిల్లర ఉందా?', 'Do you have the cash change?'), style: _bold),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        pick('yes', askodoxWords(te, 'ఉంది', 'I have it')),
        pick('shop', askodoxWords(te, 'షాప్ దగ్గర తీసుకుంటా', 'I take it from the shop')),
        pick('no', askodoxWords(te, 'ఎక్కడా లేదు', 'Nowhere')),
      ]),
    ]);
  }
}

/// Cash at the door: "how much did they give?" -> the customer's phone shows it the same second. Returns true = go on and
/// finish the delivery, false = the person went back. A failure never stops the delivery.
Future<bool> askodoxCashAtDoor(BuildContext context, {required String jobId, required AskodoxJson change, required bool te}) async {
  final out = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _DoorSheet(jobId: jobId, change: change, te: te),
  );
  return out ?? false;
}

class _DoorSheet extends ConsumerStatefulWidget {
  const _DoorSheet({required this.jobId, required this.change, required this.te});
  final String jobId;
  final AskodoxJson change;
  final bool te;

  @override
  ConsumerState<_DoorSheet> createState() => _DoorSheetState();
}

class _DoorSheetState extends ConsumerState<_DoorSheet> {
  late AskodoxJson _c = widget.change;
  bool _busy = false;
  AskodoxWhileInFront? _poll;

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);
  String get _door => '${_c['door'] ?? ''}';

  @override
  void initState() {
    super.initState();
    if (_door.isNotEmpty) _watch();
  }

  @override
  void dispose() {
    _poll?.stop();
    super.dispose();
  }

  void _watch() {
    _poll ??= AskodoxWhileInFront(const Duration(seconds: 3), () async {
      try {
        final d = await _repo.myDeliveryJobs(only: widget.jobId);
        for (final j in [...askodoxPosList(d['running']), ...askodoxPosList(d['change_open'])]) {
          if ('${j['id']}' == widget.jobId && j['change'] is Map && mounted && !_busy) {
            setState(() => _c = askodoxPosMap(j['change']));
          }
        }
      } catch (_) {}
    }, page: this)..start();
  }

  Future<void> _write(int given, {bool noChange = false}) async {
    setState(() => _busy = true);
    try {
      final out = await _repo.cashAtDoor(widget.jobId, given, noChange: noChange);
      if (!mounted) return;
      final c = askodoxPosMap(out['change']);
      if (c['door'] == 'exact') {
        Navigator.pop(context, true);
        return;
      }
      setState(() {
        _c = c;
        _busy = false;
      });
      _watch();
    } on AskodoxPosException catch (e) {
      if (!mounted) return;
      askodoxPosSnack(context, e.message(widget.te));
      setState(() => _busy = false);
    } catch (_) {
      if (mounted) Navigator.pop(context, true); // no net here: the delivery is finished as before, the customer is asked then
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    final due = _n(_c, 'due_paise'), back = _n(_c, 'back_paise'), given = _n(_c, 'given_paise'), claim = _n(_c, 'claim_paise');
    final note = _n(_c, 'note_paise');
    final picked = _door.isEmpty ? (note > due ? note : 0) : 0;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _sum(askodoxWords(te, 'బిల్లు', 'Bill'), due),
          if (_door.isEmpty || _door == 'not_yet') ...[
            if (_door == 'not_yet')
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: claim > 0
                    ? _sum(askodoxWords(te, 'కస్టమర్ ఇచ్చామన్న డబ్బు', 'The customer says they paid'), claim)
                    : Text(askodoxWords(te, 'చిల్లర ఇంకా చేతికి రాలేదంటున్నారు. ఇచ్చాక మళ్ళీ నొక్కండి.', 'They say they have not got the change money yet. Give it and tap again.'),
                        key: const Key('askodoxDoorNotYet'), style: _bold),
              ),
            const SizedBox(height: 8),
            Text(askodoxWords(te, 'కస్టమర్ ఎంత ఇచ్చారు?', 'How much did the customer give?'), style: _bold),
            const SizedBox(height: 10),
            AskodoxCashNoteChips(
                notes: {..._chipsOf(_c), if (note > due) note, if (claim > due) claim, if (given > due) given}.toList()..sort(),
                value: claim > due ? claim : picked,
                te: te,
                busy: _busy,
                onPick: _write),
          ] else ...[
            _sum(askodoxWords(te, 'కస్టమర్ ఇచ్చింది', 'Customer gave'), given),
            _sum(askodoxWords(te, 'మీరు ఇవ్వాల్సిన చిల్లర', 'Give back'), back, big: true),
            const SizedBox(height: 10),
            Text(
                switch (_door) {
                  'agreed' => askodoxWords(te, 'కస్టమర్ ఒప్పుకున్నారు ✓', 'The customer agreed ✓'),
                  'owed' => askodoxWords(te, 'షాప్ తర్వాత ఇస్తుంది. కస్టమర్ ఒప్పుకున్నారు ✓', 'The shop gives it later. The customer agreed ✓'),
                  _ => askodoxWords(te, 'కస్టమర్ ఫోన్‌లో ఇదే లెక్క కనిపిస్తోంది. చిల్లర ఇవ్వండి.', 'The customer sees the same figures. Give back the change money.'),
                },
                key: Key('askodoxDoor-$_door'),
                style: _bold),
            const SizedBox(height: 12),
            FilledButton(
                key: const Key('askodoxDoorFinish'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                onPressed: _busy ? null : () => Navigator.pop(context, true),
                child: Text(_door == 'asked'
                    ? askodoxWords(te, 'చిల్లర ఇచ్చాను', 'I gave the cash change')
                    : askodoxWords(te, 'అయింది', 'Done'))),
            if (_door == 'asked' && back > 0)
              TextButton(
                  key: const Key('askodoxDoorNoChange'),
                  onPressed: _busy ? null : () => _write(given, noChange: true),
                  child: Text(askodoxWords(te, 'చిల్లర లేదు, షాప్ తర్వాత ఇస్తుంది', 'No small change, the shop will give it later'))),
          ],
        ]),
      ),
    );
  }
}

/// The shop's own line on an order: nothing unless the customer is still waiting for change.
class AskodoxShopChangeLine extends ConsumerStatefulWidget {
  const AskodoxShopChangeLine({super.key, required this.businessId, required this.orderId, required this.change, required this.te});
  final String businessId;
  final String orderId;
  final AskodoxJson change;
  final bool te;

  @override
  ConsumerState<AskodoxShopChangeLine> createState() => _ShopChangeLineState();
}

class _ShopChangeLineState extends ConsumerState<AskodoxShopChangeLine> {
  bool _busy = false;
  bool _done = false;

  Future<void> _gave() async {
    setState(() => _busy = true);
    try {
      await ref.read(askodoxPosRepositoryProvider).changePaid(widget.businessId, widget.orderId);
      if (mounted) setState(() => _done = true);
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(widget.te));
    } catch (_) {}
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final te = widget.te;
    final c = widget.change;
    final door = '${c['door'] ?? ''}';
    final carry = _n(c, 'carry_paise'), back = _n(c, 'back_paise');
    if (door.isEmpty && carry > 0) {
      return _box(key: Key('askodoxShopChange-${widget.orderId}'), children: [
        _sum(askodoxWords(te, 'కస్టమర్ ఇచ్చేది', 'Customer gives'), _n(c, 'note_paise')),
        _sum(askodoxWords(te, 'పంపాల్సిన చిల్లర', 'Cash change to send'), carry, big: true),
      ]);
    }
    if (back <= 0 || (door != 'owed' && door != 'not_yet')) return const SizedBox.shrink();
    return _box(key: Key('askodoxShopChange-${widget.orderId}'), children: [
      _sum(askodoxWords(te, 'కస్టమర్‌కి ఇవ్వాల్సిన చిల్లర', 'Cash change to give the customer'), back, big: true),
      const SizedBox(height: 8),
      if (_done)
        Text(askodoxWords(te, 'కస్టమర్‌ని అడిగాం ✓', 'The customer was asked ✓'), style: TextStyle(color: AskodoxLook.good, fontWeight: FontWeight.w800))
      else
        FilledButton(
            key: Key('askodoxShopChangeGave-${widget.orderId}'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
            onPressed: _busy ? null : _gave,
            child: Text(askodoxWords(te, 'ఇచ్చేశాను', 'I gave it'))),
    ]);
  }
}
