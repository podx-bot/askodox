import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../config/theme/askodox_look.dart';
import '../../pos/data/pos_repository.dart';
import '../../pos/domain/pos_money.dart' show askodoxParsePaise;
import '../../pos/presentation/pos_common.dart';
import '../domain/step_logic.dart';
import 'step_kit.dart';
import '../../../core/async/shown_at_once.dart';
import '../../../core/async/within.dart';
import '../../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../../core/i18n/how_many.dart';

/// Owner 2026-11-24 (3-step design, batch 7): one person's month `/biz/:id/staff/person/:ref` and the night report
/// `/biz/:id/reports/settings`. Money is only recorded. Tester advice 25 (owner 2026-12-11): the old pages are gone;
/// the month page shows the salary line by line (days x a day, OT, shop holidays, bonus, advance) and the salary
/// settings (per month / per day, OT rate) change there on a yes / no / stop.

// ============================================================================ one person's month
class AskodoxStaffPersonStepsScreen extends ConsumerStatefulWidget {
  const AskodoxStaffPersonStepsScreen({super.key, required this.businessId, required this.staffRef});
  final String businessId;
  final String staffRef;

  @override
  ConsumerState<AskodoxStaffPersonStepsScreen> createState() => _PersonState();
}

class _PersonState extends ConsumerState<AskodoxStaffPersonStepsScreen> {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  AskodoxJson? _data;
  Object? _error;
  int _step = 0; // 0 = the month, 1 = how much, 3 = done
  String _kind = 'advance';
  String _typed = '';
  bool _busy = false;

  bool get _te => askodoxPosTe(context);
  bool get _mine => widget.staffRef == 'me';
  String get _ym => '${_month.year}-${_month.month.toString().padLeft(2, '0')}';
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  final _latest = AskodoxLatest();

  Future<void> _load() async {
    final turn = _latest.next();
    try {
      final d = await _repo.attendanceMonth(widget.businessId, ref: widget.staffRef, month: _ym);
      if (!mounted || !_latest.isNow(turn)) return;
      setState(() {
        _data = d;
        _error = null;
      });
    } catch (e) {
      if (mounted && _latest.isNow(turn) && _data == null) setState(() => _error = e);
    }
  }

  void _shift(int by) {
    setState(() {
      _month = DateTime(_month.year, _month.month + by);
      _data = _error = null;
    });
    unawaited(_load());
  }

  /// The mark just tapped, seen at once while it is being saved (the salary is worked out by the server).
  late final _now = AskodoxShownAtOnce<String>(() {
    if (mounted) setState(() {});
  });

  Future<void> _mark(String date, String status, {int otMin = 0}) async {
    final repo = _repo;
    await _now.tap(date, status, () async {
      await repo.attendanceMark(widget.businessId, widget.staffRef, date, status, otMin: otMin);
      if (mounted) await _load();
    }, refused: (e) {
      if (mounted) askodoxPosSnack(context, (e is AskodoxPosException ? e : const AskodoxPosException('failed')).message(_te));
    }, lane: date);
  }

  Object? _statusOf(AskodoxJson day) => _now.of('${day['date']}') ?? askodoxPosMap(day['att'])['status'];

  Future<void> _dayMenu(AskodoxJson day) async {
    if (_mine) return;
    final te = _te;
    final date = '${day['date']}';
    var overtime = false;
    var otherHours = false;
    var typedHours = '';
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(ctx).bottom),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(date, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
              const SizedBox(height: 12),
              if (!overtime)
                Wrap(spacing: 10, runSpacing: 10, children: [
                  for (final (s, label, color) in [
                    ('P', askodoxWords(te, 'వచ్చారు', 'Present'), askodoxStepDone),
                    ('A', askodoxWords(te, 'రాలేదు', 'Absent'), askodoxStepBad),
                    ('OT', askodoxWords(te, 'ఎక్కువ గంటలు', 'Overtime'), askodoxStepWarn),
                    ('leave', askodoxWords(te, 'సెలవు', 'Leave'), askodoxStepInfo),
                  ])
                    FilledButton(
                      key: Key('askodoxPersonStepsMark-$date-$s'),
                      style: FilledButton.styleFrom(backgroundColor: color, foregroundColor: AskodoxLook.inkOn(color), minimumSize: const Size(150, 54)),
                      onPressed: () {
                        if (s == 'OT') {
                          setS(() => overtime = true);
                          return;
                        }
                        Navigator.pop(ctx);
                        unawaited(_mark(date, s));
                      },
                      child: Text(label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                    ),
                ])
              else ...[
                Text(askodoxWords(te, 'ఎన్ని గంటలు ఎక్కువ?', 'How many extra hours?'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                Wrap(spacing: 10, runSpacing: 10, children: [
                  for (final h in const [1, 2, 3, 4])
                    FilledButton(
                      key: Key('askodoxPersonStepsOt-$date-$h'),
                      style: FilledButton.styleFrom(backgroundColor: askodoxStepWarn, foregroundColor: AskodoxLook.inkOn(askodoxStepWarn), minimumSize: const Size(80, 54)),
                      onPressed: () {
                        Navigator.pop(ctx);
                        unawaited(_mark(date, 'OT', otMin: h * 60));
                      },
                      child: Text('$h ${te ? 'గం' : 'h'}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    ),
                  // The old page took any hours (1.5, 6 ...): "Other" types them.
                  OutlinedButton(
                    key: Key('askodoxPersonStepsOtOther-$date'),
                    style: OutlinedButton.styleFrom(foregroundColor: askodoxStepWarn, minimumSize: const Size(80, 54)),
                    onPressed: () => setS(() => otherHours = true),
                    child: Text(askodoxWords(te, 'వేరే', 'Other'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  ),
                ]),
                if (otherHours) ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    key: Key('askodoxPersonStepsOtHours-$date'),
                    initialValue: typedHours,
                    autofocus: true,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    onChanged: (v) => typedHours = v,
                    decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(te, 'ఎన్ని గంటలు (ఉదా: 1.5)', 'Hours (e.g. 1.5)')),
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    key: Key('askodoxPersonStepsOtOk-$date'),
                    style: FilledButton.styleFrom(backgroundColor: askodoxStepWarn, foregroundColor: AskodoxLook.inkOn(askodoxStepWarn), minimumSize: const Size.fromHeight(54)),
                    onPressed: () {
                      final hours = double.tryParse(typedHours.trim());
                      if (hours == null || hours <= 0 || hours > 24) return;
                      Navigator.pop(ctx);
                      unawaited(_mark(date, 'OT', otMin: (hours * 60).round()));
                    },
                    child: Text(askodoxWords(te, 'సరే', 'OK'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                  ),
                ],
              ],
            ]),
          ),
        ),
      ),
    );
  }

  Future<void> _giveMoney() async {
    final te = _te;
    final kind = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            FilledButton.icon(
              key: const Key('askodoxPersonStepsAdvance'),
              style: FilledButton.styleFrom(backgroundColor: askodoxStepInfo, foregroundColor: AskodoxLook.inkOn(askodoxStepInfo), minimumSize: const Size.fromHeight(58)),
              onPressed: () => Navigator.pop(ctx, 'advance'),
              icon: const Icon(Icons.currency_rupee),
              label: Text(askodoxWords(te, 'అడ్వాన్స్ ఇచ్చాను', 'Gave an advance'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              key: const Key('askodoxPersonStepsBonus'),
              style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen), minimumSize: const Size.fromHeight(58)),
              onPressed: () => Navigator.pop(ctx, 'bonus'),
              icon: const Icon(Icons.card_giftcard),
              label: Text(askodoxWords(te, 'బోనస్ ఇస్తున్నా', 'Give a bonus'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
          ]),
        ),
      ),
    );
    if (kind == null || !mounted) return;
    setState(() {
      _kind = kind;
      _typed = '';
      _step = 1;
    });
  }

  Future<void> _save() async {
    final paise = askodoxKeypadPaise(_typed);
    if (paise <= 0) return;
    setState(() => _busy = true);
    try {
      if (_kind == 'bonus') {
        await _repo.staffBonus(widget.businessId, widget.staffRef, paise);
      } else {
        await _repo.staffAdvance(widget.businessId, widget.staffRef, paise);
      }
      await _load();
      if (mounted) setState(() => _step = 3);
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _payWords(String kind, int paise, int otPaise, bool te) {
    if (paise <= 0) return askodoxWords(te, 'జీతం లేదు', 'No salary');
    final per = kind == 'day' ? (askodoxWords(te, '/ రోజు', '/ day')) : (askodoxWords(te, '/ నెల', '/ month'));
    final ot = otPaise > 0 ? (te ? ' · OT ${askodoxStepRupees(otPaise)} / గం.' : askodoxFill(' · OT {0} / hour', [askodoxStepRupees(otPaise)])) : '';
    return '${askodoxStepRupees(paise)} $per$ot';
  }

  /// The old page's "Salary settings" (tester advice 25): per month or per day, the amount and the OT rate an hour.
  /// Money changes wait for a yes: no = keep changing, stop = the old salary stays.
  Future<void> _paySettings() async {
    final te = _te;
    final pay = askodoxPosMap(_data?['pay']);
    final oldKind = '${pay['salary_kind'] ?? 'month'}' == 'day' ? 'day' : 'month';
    final oldPaise = askodoxPosInt(pay['salary_paise']);
    final oldOt = askodoxPosInt(pay['ot_rate_paise']);
    var kind = oldKind;
    var amount = oldPaise > 0 ? '${oldPaise ~/ 100}' : '';
    var ot = oldOt > 0 ? '${oldOt ~/ 100}' : '';
    while (true) {
      if (!mounted) return;
      final ok = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (sheet) => StatefulBuilder(
          builder: (sheet, setInner) => Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(sheet).bottom),
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(askodoxWords(te, 'జీతం ఎలా?', 'How is the salary?'),
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: askodoxStepInk)),
                const SizedBox(height: 10),
                AskodoxStepToggle(
                  options: [('month', askodoxWords(te, 'నెలకు', 'Per month')), ('day', askodoxWords(te, 'రోజుకు', 'Per day'))],
                  value: kind,
                  onChanged: (v) => setInner(() => kind = v),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('askodoxPersonStepsPayAmount'),
                  initialValue: amount,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  style: const TextStyle(fontSize: 20),
                  onChanged: (v) => amount = v,
                  decoration: InputDecoration(
                      border: const OutlineInputBorder(),
                      prefixText: '₹ ',
                      labelText: kind == 'day' ? (askodoxWords(te, 'రోజుకు జీతం', 'Salary a day')) : (askodoxWords(te, 'నెల జీతం', 'Salary a month'))),
                ),
                const SizedBox(height: 10),
                TextFormField(
                  key: const Key('askodoxPersonStepsPayOt'),
                  initialValue: ot,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  style: const TextStyle(fontSize: 20),
                  onChanged: (v) => ot = v,
                  decoration: InputDecoration(
                      border: const OutlineInputBorder(), prefixText: '₹ ', labelText: askodoxWords(te, 'ఎక్కువ గంటకు (OT)', 'Per extra hour (OT)')),
                ),
                const SizedBox(height: 6),
                Text(
                    askodoxWords(te, 'నెల జీతం: నెలలో రోజులతో భాగించి, వచ్చిన రోజులకు + షాప్ సెలవులకు. రోజు జీతం: వచ్చిన రోజులకు మాత్రమే.', 'A monthly salary is split by the days of the month and paid for days present + shop holidays. A daily salary is paid for days present only.'),
                    style: TextStyle(fontSize: 12.5, color: askodoxStepMuted)),
                const SizedBox(height: 12),
                FilledButton(
                  key: const Key('askodoxPersonStepsPayOk'),
                  style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen), minimumSize: const Size.fromHeight(54)),
                  onPressed: () => Navigator.of(sheet).pop(true),
                  child: Text(askodoxWords(te, 'సరే', 'OK'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                ),
              ]),
            ),
          ),
        ),
      );
      if (ok != true || !mounted) return;
      final paise = askodoxParsePaise(amount.trim()) ?? 0;
      final otPaise = askodoxParsePaise(ot.trim()) ?? 0;
      if (kind == oldKind && paise == oldPaise && otPaise == oldOt) return;
      final answer = await _askPay(
          askodoxWords(te, 'జీతం మార్చాలా?', 'Change the salary?'),
          te
              ? 'ఇప్పుడు: ${_payWords(oldKind, oldPaise, oldOt, te)}\nకొత్తది: ${_payWords(kind, paise, otPaise, te)}'
              : askodoxFill('Now: {0}\nNew: {1}', [_payWords(oldKind, oldPaise, oldOt, te), _payWords(kind, paise, otPaise, te)]));
      if (!mounted) return;
      if (answer == 'edit') continue;
      if (answer != 'yes') return;
      try {
        await _repo.staffPay(widget.businessId, widget.staffRef, {'salary_kind': kind, 'salary_paise': paise, 'ot_rate_paise': otPaise});
        await _load();
        if (mounted) askodoxPosSnack(context, askodoxWords(te, '✓ జీతం సేవ్ అయింది', '✓ Salary saved'));
      } on AskodoxPosException catch (e) {
        if (mounted) askodoxPosSnack(context, e.message(te));
      }
      return;
    }
  }

  /// అవును / సరిచెయ్యి ('edit' = keep changing) / కాదు ('no' = the old pay stays; the old Stop key is on it too)
  /// (owner 2026-12-20: no ఆపు).
  Future<String?> _askPay(String title, String what) {
    final te = _te;
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(title, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: askodoxStepInk)),
              const SizedBox(height: 8),
              Text(what,
                  key: const Key('askodoxPersonStepsPayWhat'),
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: askodoxStepInk)),
              const SizedBox(height: 14),
              SizedBox(
                height: 54,
                child: FilledButton(
                  key: const Key('askodoxPersonStepsPayYes'),
                  style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen)),
                  onPressed: () => Navigator.of(sheet).pop('yes'),
                  child: Text(askodoxWords(te, 'అవును, మార్చు', 'Yes, change it'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                ),
              ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: OutlinedButton(
                    key: const Key('askodoxPersonStepsPayEdit'),
                    onPressed: () => Navigator.of(sheet).pop('edit'),
                    child: Text(askodoxWords(te, 'సరిచెయ్యి, ఇంకా మారుస్తా', 'Change, keep changing')),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: KeyedSubtree(
                    key: const Key('askodoxPersonStepsPayStop'),
                    child: OutlinedButton(
                      key: const Key('askodoxPersonStepsPayNo'),
                      onPressed: () => Navigator.of(sheet).pop('no'),
                      child: Text(askodoxWords(te, 'కాదు, పాతదే ఉంచు', 'No, keep the old one')),
                    ),
                  ),
                ),
              ]),
            ]),
          ),
        ),
      ),
    );
  }

  /// The month's salary line by line, as the old page showed it: days x a day's pay, OT, paid shop holidays, bonus,
  /// advance, and what is left to give.
  Widget _salaryLines(AskodoxJson salary, bool te) {
    Widget line(String a, String b, {Color? color, bool bold = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            Expanded(
                child: Text(a, style: TextStyle(color: askodoxStepMuted, fontWeight: bold ? FontWeight.w900 : FontWeight.w600))),
            Text(b, style: TextStyle(color: color ?? askodoxStepInk, fontWeight: FontWeight.w900, fontSize: bold ? 17 : 14)),
          ]),
        );
    final perDay = askodoxStepRupees(askodoxPosInt(salary['per_day_paise']));
    return Container(
      key: const Key('askodoxPersonStepsSalaryLines'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
          color: AskodoxLook.sheet, borderRadius: BorderRadius.circular(16), border: Border.all(color: AskodoxLook.line, width: 1.5)),
      child: Column(children: [
        line(te ? 'జీతం (${askodoxHowMany(salary['days'], 'రోజు', 'రోజులు')} × $perDay)' : askodoxFill('Salary ({0} days × {1})', [salary['days'], perDay]),
            askodoxStepRupees(askodoxPosInt(salary['base_paise']))),
        line('OT ${salary['ot_hours'] ?? 0} ${te ? 'గం.' : 'h'}', '+ ${askodoxStepRupees(askodoxPosInt(salary['ot_paise']))}'),
        if (askodoxPosInt(salary['holiday_days']) > 0)
          line(askodoxWords(te, 'షాప్ సెలవు రోజులు (జీతంతో)', 'Shop holidays (paid)'), '${salary['holiday_days']}'),
        if (askodoxPosInt(salary['bonus_paise']) > 0)
          line(askodoxWords(te, 'బోనస్', 'Bonus'), '+ ${askodoxStepRupees(askodoxPosInt(salary['bonus_paise']))}', color: askodoxStepDone),
        line(askodoxWords(te, 'అడ్వాన్స్', 'Advance'), '− ${askodoxStepRupees(askodoxPosInt(salary['advance_paise']))}', color: askodoxStepBad),
        const Divider(),
        line(askodoxWords(te, 'ఇవ్వాల్సింది', 'To give'), askodoxStepRupees(askodoxPosInt(salary['net_paise'])), bold: true, color: askodoxStepDone),
      ]),
    );
  }

  List<AskodoxStepMore> _more() {
    final te = _te;
    return [
      AskodoxStepMore('askodoxPersonStepsPrev', askodoxWords(te, 'ముందు నెల', 'Previous month'), Icons.chevron_left, () => _shift(-1)),
      AskodoxStepMore('askodoxPersonStepsNext', askodoxWords(te, 'తర్వాత నెల', 'Next month'), Icons.chevron_right, () => _shift(1)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final d = _data;
    final name = _mine
        ? (askodoxWords(te, 'నా హాజరు & జీతం', 'My attendance & salary'))
        : '${d?['name'] ?? ''}'.isEmpty
            ? '••${widget.staffRef}'
            : '${d?['name']}';
    if (_step == 1) {
      final adv = _kind != 'bonus';
      return AskodoxStepScaffold(
        key: const Key('askodoxPersonSteps1'),
        title: name,
        step: 1,
        total: 2,
        question: adv ? (askodoxWords(te, 'అడ్వాన్స్ ఎంత?', 'How much advance?')) : (askodoxWords(te, 'బోనస్ ఎంత?', 'How much bonus?')),
        onBack: () => setState(() => _step = 0),
        more: _more(),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
          AskodoxStepAmountPad(value: _typed, onChanged: (v) => setState(() => _typed = v)),
        ]),
        bottom: AskodoxStepBottom(
          buttonKey: const Key('askodoxPersonStepsSave'),
          label: askodoxWords(te, 'సేవ్ ✓', 'Save ✓'),
          icon: Icons.check_rounded,
          busy: _busy,
          onPressed: _busy || askodoxKeypadPaise(_typed) <= 0 ? null : _save,
        ),
      );
    }
    if (_step == 3) {
      final salary = askodoxPosMap(d?['salary']);
      return AskodoxStepScaffold(
        key: const Key('askodoxPersonSteps3'),
        title: name,
        step: 2,
        total: 2,
        more: _more(),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 28, 16, 16), children: [
          const Center(child: AskodoxStepDoneMark()),
          const SizedBox(height: 26),
          AskodoxStepBigNumber(
              _kind == 'bonus'
                  ? (te ? '${askodoxStepRupees(askodoxKeypadPaise(_typed))} బోనస్' : askodoxFill('{0} bonus', [askodoxStepRupees(askodoxKeypadPaise(_typed))]))
                  : (te ? '${askodoxStepRupees(askodoxKeypadPaise(_typed))} అడ్వాన్స్' : askodoxFill('{0} advance', [askodoxStepRupees(askodoxKeypadPaise(_typed))])),
              label: name,
              size: 32),
          if (salary['set'] == true) ...[
            const SizedBox(height: 10),
            Center(child: AskodoxStepPill(te ? 'ఇవ్వాల్సింది ${askodoxStepRupees(askodoxPosInt(salary['net_paise']))}' : askodoxFill('To give {0}', [askodoxStepRupees(askodoxPosInt(salary['net_paise']))]))),
          ],
        ]),
        bottom: AskodoxStepBottom(
          buttonKey: const Key('askodoxPersonStepsBack'),
          label: askodoxWords(te, 'నెలకి', 'Back to the month'),
          icon: Icons.arrow_back_rounded,
          onPressed: () => setState(() {
            _step = 0;
            _typed = '';
          }),
        ),
      );
    }
    final counts = askodoxPosMap(d?['counts']);
    final salary = askodoxPosMap(d?['salary']);
    final days = askodoxPosList(d?['days']).reversed.toList();
    return AskodoxStepScaffold(
      key: const Key('askodoxStaffPersonSteps'),
      title: name,
      sub: _ym,
      more: _more(),
      body: _error != null && d == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : d == null
              ? const AskodoxPageLoading()
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                    if (salary['set'] == true)
                      AskodoxStepBigNumber(askodoxStepRupees(askodoxPosInt(salary['net_paise'])), label: askodoxWords(te, 'ఇవ్వాల్సిన జీతం', 'Salary to give'), size: 40)
                    else
                      AskodoxStepBigNumber('${askodoxPosInt(counts['present'])}', label: askodoxWords(te, 'వచ్చిన రోజులు', 'Days present'), size: 40),
                    Padding(
                      padding: const EdgeInsets.only(top: 4, bottom: 8),
                      child: Text(
                          te
                              ? 'వచ్చారు ${askodoxPosInt(counts['present'])} · రాలేదు ${askodoxPosInt(counts['absent'])} · OT ${_otHours(counts)} గం. · అడ్వాన్స్ ${askodoxStepRupees(askodoxPosInt(d['advance_paise']))}'
                              : askodoxFill('Present {0} · Absent {1} · OT {2} h · Advance {3}', [askodoxPosInt(counts['present']), askodoxPosInt(counts['absent']), _otHours(counts), askodoxStepRupees(askodoxPosInt(d['advance_paise']))]),
                          key: const Key('askodoxPersonStepsSplit'),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: askodoxStepMuted, fontWeight: FontWeight.w700)),
                    ),
                    if (salary['set'] != true)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                            _mine
                                ? (askodoxWords(te, 'ఓనర్ ఇంకా జీతం పెట్టలేదు.', 'The owner has not set a salary yet.'))
                                : (askodoxWords(te, 'జీతం ఇంకా పెట్టలేదు — కింద "జీతం పెట్టు" నొక్కండి.', 'Salary not set yet — tap "Set the salary" below.')),
                            key: const Key('askodoxPersonStepsNoSalary'),
                            textAlign: TextAlign.center),
                      )
                    else
                      _salaryLines(salary, te),
                    if (!_mine)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: OutlinedButton(
                          key: const Key('askodoxStaffPaySettings'),
                          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                          onPressed: _paySettings,
                          child: Text(
                              salary['set'] == true
                                  ? (te
                                      ? 'జీతం సెట్టింగ్: ${_payWords('${askodoxPosMap(d['pay'])['salary_kind']}', askodoxPosInt(askodoxPosMap(d['pay'])['salary_paise']), askodoxPosInt(askodoxPosMap(d['pay'])['ot_rate_paise']), te)}'
                                      : askodoxFill('Salary settings: {0}', [_payWords('${askodoxPosMap(d['pay'])['salary_kind']}', askodoxPosInt(askodoxPosMap(d['pay'])['salary_paise']), askodoxPosInt(askodoxPosMap(d['pay'])['ot_rate_paise']), te)]))
                                  : (askodoxWords(te, 'జీతం పెట్టు', 'Set the salary')),
                              textAlign: TextAlign.center),
                        ),
                      )
                    else
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                            askodoxWords(te, 'షాప్ వేసిన హాజరు: వచ్చారు, రాలేదు, OT, సెలవు. తప్పు ఉంటే ఓనర్‌కి చెప్పండి.', 'As the shop marked it: present, absent, overtime, leave. Wrong? Tell the owner.'),
                            key: const Key('askodoxPersonStepsMineHint'),
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 12.5, color: askodoxStepMuted)),
                      ),
                    for (final day in days)
                      AskodoxStepPersonRow(
                        key: Key('askodoxPersonStepsDay-${day['date']}'),
                        name: '${day['date']}'.length >= 10 ? '${day['date']}'.substring(8, 10) : '${day['date']}',
                        sub: _daySub(day, te),
                        amount: _status(_statusOf(day), te),
                        amountColor: _statusColor(_statusOf(day)),
                        onTap: () => _dayMenu(day),
                      ),
                  ]),
                ),
      bottom: _mine
          ? null
          : AskodoxStepBottom(
              buttonKey: const Key('askodoxPersonStepsGive'),
              label: askodoxWords(te, 'అడ్వాన్స్ / బోనస్', 'Advance / bonus'),
              icon: Icons.currency_rupee,
              onPressed: d == null ? null : _giveMoney,
            ),
    );
  }

  String _otHours(AskodoxJson counts) => (askodoxPosInt(counts['ot_min']) / 60).toStringAsFixed(1);

  /// A day row's line: the weekday, the advance given that day and the shop holiday, as the old calendar showed them.
  String _daySub(AskodoxJson day, bool te) {
    const weekdays = ['సోమ', 'మంగళ', 'బుధ', 'గురు', 'శుక్ర', 'శని', 'ఆది'];
    const weekdaysEn = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final advance = askodoxPosInt(day['advance_paise']);
    final holiday = '${day['holiday'] ?? ''}';
    return [
      (te ? weekdays : weekdaysEn)[askodoxPosInt(day['weekday']).clamp(0, 6)],
      if (advance > 0) te ? 'అడ్వాన్స్ ${askodoxStepRupees(advance)}' : askodoxFill('advance {0}', [askodoxStepRupees(advance)]),
      if (holiday.isNotEmpty && holiday != 'null') te ? 'షాప్ సెలవు: $holiday' : askodoxFill('shop holiday: {0}', [holiday]),
    ].join(' · ');
  }

  String _status(Object? s, bool te) => switch ('$s') {
        'P' => askodoxWords(te, 'వచ్చారు', 'Present'),
        'A' => askodoxWords(te, 'రాలేదు', 'Absent'),
        'OT' => 'OT',
        'leave' => askodoxWords(te, 'సెలవు', 'Leave'),
        'half' => askodoxWords(te, 'సగం', 'Half'),
        _ => '—',
      };

  Color _statusColor(Object? s) => switch ('$s') {
        'P' => askodoxStepDone,
        'A' => askodoxStepBad,
        'OT' => askodoxStepWarn,
        _ => askodoxStepMuted,
      };
}

// ============================================================================ night report
class AskodoxReportSettingsStepsScreen extends ConsumerStatefulWidget {
  const AskodoxReportSettingsStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxReportSettingsStepsScreen> createState() => _NightState();
}

class _NightState extends ConsumerState<AskodoxReportSettingsStepsScreen> {
  AskodoxJson? _s;
  Object? _error;
  int _step = 1; // 1 = every night?, 2 = when?, 3 = done
  bool _busy = false;

  bool get _te => askodoxPosTe(context);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final s = await ref.read(askodoxPosRepositoryProvider).reportSettings(widget.businessId);
      if (mounted) {
        setState(() {
          _s = s;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && _s == null) setState(() => _error = e);
    }
  }

  Future<bool> _save(AskodoxJson change) async {
    setState(() => _busy = true);
    try {
      final s = await ref.read(askodoxPosRepositoryProvider).saveReportSettings(widget.businessId, change);
      if (mounted) setState(() => _s = s);
      return true;
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _hhmm(TimeOfDay t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Future<void> _otherTime() async {
    final cur = '${_s?['send_time'] ?? '23:00'}'.split(':');
    final t = await showTimePicker(
        context: context, initialTime: TimeOfDay(hour: int.tryParse(cur.first) ?? 23, minute: int.tryParse(cur.last) ?? 0));
    if (t != null && await _save({'send_time': _hhmm(t)}) && mounted) setState(() => _step = 3);
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final s = _s;
    final title = askodoxWords(te, 'రాత్రి రిపోర్ట్', 'Night report');
    const more = <AskodoxStepMore>[];
    if (_error != null && s == null) {
      return AskodoxStepScaffold(
          key: const Key('askodoxNightSteps'), title: title, more: more, body: AskodoxPosError(error: _error!, onRetry: _load));
    }
    if (s == null) {
      return AskodoxStepScaffold(key: const Key('askodoxNightSteps'), title: title, more: more, body: const AskodoxPageLoading());
    }
    final on = s['night_push'] == true;
    final time = '${s['send_time'] ?? ''}';
    switch (_step) {
      case 2:
        return AskodoxStepScaffold(
          key: const Key('askodoxNightSteps2'),
          title: title,
          step: 2,
          total: 2,
          question: askodoxWords(te, 'ఎప్పుడు పంపాలి?', 'When should it come?'),
          hint: te ? 'ప్రస్తుతం $time' : askodoxFill('Now {0}', [time]),
          onBack: () => setState(() => _step = 1),
          more: more,
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
            for (final (k, en, tel) in const [
              ('21:00', '9 PM', 'రాత్రి 9'),
              ('22:00', '10 PM', 'రాత్రి 10'),
              ('23:00', '11 PM', 'రాత్రి 11'),
              ('00:00', 'Midnight (the day that just ended)', 'అర్ధరాత్రి 12 (అయిపోయిన రోజు)'),
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: AskodoxStepChoice(
                  key: Key('askodoxNightStepsTime-$k'),
                  icon: Icons.schedule,
                  color: askodoxStepGreen,
                  title: te ? tel : askodoxInWords(en),
                  sub: '',
                  selected: time == k,
                  onTap: _busy
                      ? null
                      : () async {
                          if (await _save({'send_time': k}) && mounted) setState(() => _step = 3);
                        },
                ),
              ),
          ]),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxNightStepsOther'),
            label: askodoxWords(te, 'వేరే సమయం', 'Other time'),
            icon: Icons.schedule,
            outline: true,
            onPressed: _busy ? null : _otherTime,
          ),
        );
      case 3:
        return AskodoxStepScaffold(
          key: const Key('askodoxNightSteps3'),
          title: title,
          step: 2,
          total: 2,
          more: more,
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 28, 16, 16), children: [
            const Center(child: AskodoxStepDoneMark()),
            const SizedBox(height: 26),
            AskodoxStepBigNumber(on ? time : (askodoxWords(te, 'ఆఫ్', 'Off')),
                label: on ? (askodoxWords(te, 'ప్రతి రాత్రి రిపోర్ట్ వస్తుంది', 'The report comes every night')) : (askodoxWords(te, 'రాత్రి రిపోర్ట్ రాదు', 'No night report')),
                size: 40),
          ]),
          bottom: AskodoxStepBottom(
            buttonKey: const Key('askodoxNightStepsDone'),
            label: askodoxWords(te, 'రిపోర్ట్స్‌కి', 'Back to reports'),
            icon: Icons.arrow_back_rounded,
            onPressed: () => context.pop(),
          ),
        );
      default:
        return AskodoxStepScaffold(
          key: const Key('askodoxNightSteps'),
          title: title,
          step: 1,
          total: 2,
          question: askodoxWords(te, 'ప్రతి రాత్రి రిపోర్ట్ పంపాలా?', 'Send the report every night?'),
          hint: askodoxWords(te, 'మీకు, రిపోర్ట్స్ చూడగలిగే మేనేజర్ / అకౌంటెంట్‌కి ఒక నోటిఫికేషన్', 'One notification to you and the manager / accountant who can see reports'),
          more: more,
          body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
            AskodoxStepChoice(
              key: const Key('askodoxNightStepsOn'),
              icon: Icons.nightlight_round,
              color: askodoxStepGreen,
              title: askodoxWords(te, 'అవును, పంపండి', 'Yes, send it'),
              sub: on ? time : '',
              selected: on,
              onTap: _busy
                  ? null
                  : () async {
                      if (await _save({'night_push': true}) && mounted) setState(() => _step = 2);
                    },
            ),
            const SizedBox(height: 10),
            AskodoxStepChoice(
              key: const Key('askodoxNightStepsOff'),
              icon: Icons.notifications_off_outlined,
              color: askodoxStepMuted,
              title: askodoxWords(te, 'వద్దు', 'No'),
              sub: '',
              selected: !on,
              onTap: _busy
                  ? null
                  : () async {
                      if (await _save({'night_push': false}) && mounted) setState(() => _step = 3);
                    },
            ),
          ]),
        );
    }
  }
}
