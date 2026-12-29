import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../business/presentation/biz_staff.dart' show askodoxAttTodayProvider;
import '../../pos/data/pos_repository.dart';
import '../../pos/domain/pos_money.dart';
import '../../pos/presentation/pos_common.dart';
import 'said_attendance_card.dart';
import 'step_kit.dart';
import 'package:podx/config/theme/askodox_look.dart';
import '../../../core/async/shown_at_once.dart';
import '../../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';
import '../../../core/i18n/how_many.dart';

/// Owner 2026-11-24 (3-step design, work pages batch 3): Today's attendance `/biz/:id/staff/today` and Salary
/// `/biz/:id/staff/salary`. One number on top, one list in the middle, ONE big button at the bottom. The Tasks page
/// already gives a task with one tap (chips + staff photos), so it is not rebuilt. Tester advice 25 (owner 2026-12-11):
/// the old pages are gone. Each attendance row shows in / out, how it was marked (live face, shop phone, owner ...),
/// at the shop or far, late, "from outside" and "old app -- no face check" (rule attendance.md: never hidden); a salary
/// row shows days, OT and advance, and any person's salary can be marked given.

String _todayDate() {
  final n = DateTime.now();
  return '${n.year}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}';
}

String _clockOf(Object? iso) {
  final t = DateTime.tryParse('${iso ?? ''}')?.toLocal();
  if (t == null) return '';
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '$h:${t.minute.toString().padLeft(2, '0')}${t.hour < 12 ? ' AM' : ' PM'}';
}

// ============================================================================ today's attendance
class AskodoxAttendanceStepsScreen extends ConsumerStatefulWidget {
  const AskodoxAttendanceStepsScreen({super.key, required this.businessId, this.said = ''});
  final String businessId;

  /// The chat's words ("Sujatha came today, mark attendance"): a card on top marks / adds that person.
  final String said;

  @override
  ConsumerState<AskodoxAttendanceStepsScreen> createState() => _AttendanceStepsState();
}

class _AttendanceStepsState extends ConsumerState<AskodoxAttendanceStepsScreen> {
  bool get _te => askodoxPosTe(context);

  /// The mark just tapped, seen at once while it is being saved.
  late final _now = AskodoxShownAtOnce<AskodoxJson>(() {
    if (mounted) setState(() {});
  });

  Future<void> _mark(String person, String status, {int otMin = 0}) async {
    final repo = ref.read(askodoxPosRepositoryProvider);
    await _now.tap(person, {'status': status, 'method': 'owner', 'ot_min': otMin}, () async {
      await repo.attendanceMark(widget.businessId, person, _todayDate(), status, otMin: otMin);
      if (!mounted) return;
      ref.invalidate(askodoxAttTodayProvider(widget.businessId));
      try {
        await ref.read(askodoxAttTodayProvider(widget.businessId).future);
      } catch (_) {} // it is saved; the list comes with the next look
    }, refused: (e) {
      if (mounted) askodoxPosSnack(context, (e is AskodoxPosException ? e : const AskodoxPosException('failed')).message(_te));
    }, lane: person);
  }

  static bool _here(Object? status) => const ['P', 'OT', 'half'].contains('$status');

  /// The page that adds a person, not a list whose own "Add staff" must be tapped again.
  Future<void> _addStaff() async {
    await context.push('/pos/${widget.businessId}/staff');
    if (mounted) ref.invalidate(askodoxAttTodayProvider(widget.businessId));
  }

  Future<void> _openMonth(String ref0) async {
    await context.push('/biz/${widget.businessId}/staff/person/$ref0');
    if (mounted) ref.invalidate(askodoxAttTodayProvider(widget.businessId));
  }

  Future<void> _tapPerson(AskodoxJson p) async {
    final te = _te;
    final ref0 = '${p['ref']}';
    final name = '${p['name']}'.isEmpty ? '••$ref0' : '${p['name']}';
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
              Text(name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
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
                      key: Key('askodoxAttStepsMark-$ref0-$s'),
                      style: FilledButton.styleFrom(backgroundColor: color, foregroundColor: AskodoxLook.inkOn(color), minimumSize: const Size(150, 54)),
                      onPressed: () {
                        if (s == 'OT') {
                          setS(() => overtime = true);
                          return;
                        }
                        Navigator.pop(ctx);
                        unawaited(_mark(ref0, s));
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
                      key: Key('askodoxAttStepsOt-$ref0-$h'),
                      style: FilledButton.styleFrom(backgroundColor: askodoxStepWarn, foregroundColor: AskodoxLook.inkOn(askodoxStepWarn), minimumSize: const Size(80, 54)),
                      onPressed: () {
                        Navigator.pop(ctx);
                        unawaited(_mark(ref0, 'OT', otMin: h * 60));
                      },
                      child: Text('$h ${te ? 'గం' : 'h'}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    ),
                  // The old page took any hours (1.5, 6 ...): "Other" types them.
                  OutlinedButton(
                    key: Key('askodoxAttStepsOtOther-$ref0'),
                    style: OutlinedButton.styleFrom(foregroundColor: askodoxStepWarn, minimumSize: const Size(80, 54)),
                    onPressed: () => setS(() => otherHours = true),
                    child: Text(askodoxWords(te, 'వేరే', 'Other'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  ),
                ]),
                if (otherHours) ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    key: Key('askodoxAttStepsOtHours-$ref0'),
                    initialValue: typedHours,
                    autofocus: true,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    onChanged: (v) => typedHours = v,
                    decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(te, 'ఎన్ని గంటలు (ఉదా: 1.5)', 'Hours (e.g. 1.5)')),
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                    key: Key('askodoxAttStepsOtOk-$ref0'),
                    style: FilledButton.styleFrom(backgroundColor: askodoxStepWarn, foregroundColor: AskodoxLook.inkOn(askodoxStepWarn), minimumSize: const Size.fromHeight(54)),
                    onPressed: () {
                      final hours = double.tryParse(typedHours.trim());
                      if (hours == null || hours <= 0 || hours > 24) return;
                      Navigator.pop(ctx);
                      unawaited(_mark(ref0, 'OT', otMin: (hours * 60).round()));
                    },
                    child: Text(askodoxWords(te, 'సరే', 'OK'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                  ),
                ],
              ],
              if (!overtime) ...[
                const SizedBox(height: 10),
                OutlinedButton(
                  key: Key('askodoxAttStepsMonth-$ref0'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                  onPressed: () {
                    Navigator.pop(ctx);
                    unawaited(_openMonth(ref0));
                  },
                  child: Text(askodoxWords(te, 'వారి నెల, జీతం లెక్క', 'Their month and salary lines')),
                ),
              ],
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final data = ref.watch(askodoxAttTodayProvider(widget.businessId));
    return AskodoxStepScaffold(
      key: const Key('askodoxAttendanceSteps'),
      title: askodoxWords(te, 'ఈ రోజు హాజరు', "Today's attendance"),
      more: [
        AskodoxStepMore('askodoxAttendanceStepsKiosk', askodoxWords(te, 'షాప్ ఫోన్ హాజరు', 'Shop phone attendance'), Icons.phone_android_rounded,
            () => context.push('/biz/${widget.businessId}/staff/kiosk')),
        AskodoxStepMore('askodoxAttendanceStepsSetup', askodoxWords(te, 'హాజరు సెటప్', 'Attendance setup'), Icons.schedule_rounded,
            () => context.push('/biz/${widget.businessId}/staff/setup')),
      ],
      body: data.when(
        loading: () => const AskodoxPageLoading(),
        error: (e, _) => AskodoxPosError(error: e, onRetry: () => ref.invalidate(askodoxAttTodayProvider(widget.businessId))),
        data: (d) {
          final counts = askodoxPosMap(d['counts']);
          var present = askodoxPosInt(counts['present']), absent = _absent(counts, askodoxPosList(d['people']).length);
          final people = [
            for (final p in askodoxPosList(d['people']))
              if (_now.of('${p['ref']}') case final mark?) {...p, 'today': {...askodoxPosMap(p['today']), ...mark}} else p,
          ];
          for (final p in askodoxPosList(d['people'])) {
            final mark = _now.of('${p['ref']}');
            if (mark == null) continue;
            final (was, now) = (askodoxPosMap(p['today'])['status'], mark['status']);
            present += (_here(now) ? 1 : 0) - (_here(was) ? 1 : 0);
            absent += (_here(now) || now == 'leave' ? 0 : 1) - (_here(was) || was == 'leave' ? 0 : 1);
          }
          return RefreshIndicator(
            onRefresh: () async => ref.invalidate(askodoxAttTodayProvider(widget.businessId)),
            child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
              if (widget.said.trim().isNotEmpty)
                AskodoxSaidAttendanceCard(
                  businessId: widget.businessId,
                  said: widget.said,
                  people: people,
                  date: _todayDate(),
                  onChanged: () => ref.invalidate(askodoxAttTodayProvider(widget.businessId)),
                ),
              AskodoxStepBigNumber('$present / ${people.length}', label: askodoxWords(te, 'ఈ రోజు వచ్చారు', 'Here today'), size: 44),
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                    te
                        ? 'రాలేదు $absent · ఆలస్యం ${askodoxPosInt(counts['late'])} · దూరంగా ${askodoxPosInt(counts['far'])}'
                        : askodoxFill('Absent {0} · Late {1} · Far away {2}', [absent, askodoxPosInt(counts['late']), askodoxPosInt(counts['far'])]),
                    key: const Key('askodoxAttendanceStepsCounts'),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: askodoxStepMuted, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(height: 10),
              if (people.isEmpty)
                AskodoxStepEmpty(title: askodoxWords(te, 'సిబ్బంది లేరు', 'No staff yet'), titleKey: const Key('askodoxAttendanceStepsNone'), why: askodoxWords(te, 'పని వాళ్లను నంబర్‌తో చేర్చితే హాజరు, జీతం ASKODOX లెక్కపెడుతుంది.', 'Add workers by number and ASKODOX keeps attendance and salary.'), actionLabel: askodoxWords(te, 'సిబ్బందిని చేర్చు', 'Add staff'), actionKey: const Key('askodoxAttendanceStepsNoneAdd'), onAction: () => unawaited(_addStaff())),
              for (final p in people) _row(p, te),
            ]),
          );
        },
      ),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxAttendanceStepsCheckin'),
        label: askodoxWords(te, 'నా హాజరు వేయి', 'Check in / out'),
        icon: Icons.fingerprint_rounded,
        onPressed: () => context.push('/biz/${widget.businessId}/staff/checkin'),
      ),
    );
  }

  Widget _row(AskodoxJson p, bool te) {
    final t = askodoxPosMap(p['today']);
    final status = t.isEmpty ? '' : '${t['status']}';
    final name = '${p['name']}'.isEmpty ? '••${p['ref']}' : '${p['name']}';
    final (mark, color) = switch (status) {
      'P' => ('P', askodoxStepDone),
      'A' => ('A', askodoxStepBad),
      'OT' => ('OT', askodoxStepWarn),
      'leave' => (askodoxWords(te, 'సె', 'L'), askodoxStepInfo),
      _ => ('—', askodoxStepMuted),
    };
    final inAt = _clockOf(t['in_at']);
    final outAt = _clockOf(t['out_at']);
    final ref0 = '${p['ref']}';
    final note = '${t['note'] ?? ''}';
    final how = switch ('${t['method'] ?? ''}') {
      'face_live' => askodoxWords(te, 'ముఖం లైవ్ ✓', 'Live face ✓'),
      'kiosk_live' => askodoxWords(te, 'షాప్ ఫోన్ · ముఖం లైవ్ ✓', 'Shop phone · live face ✓'),
      'device_lock' => askodoxWords(te, 'ఫోన్ లాక్', 'Phone lock'),
      'photo' || 'kiosk' => askodoxWords(te, 'ఫోటో', 'Photo'),
      'owner' => askodoxWords(te, 'ఓనర్ రాశారు', 'By owner'),
      _ => '',
    };
    final distance = t['distance_m'] == null ? -1 : askodoxPosInt(t['distance_m']);
    // Owner 2026-11-23 (attendance rule): far, field work and an old app are shown on the row, never hidden.
    final marks = <Widget>[
      if (how.isNotEmpty) AskodoxStepPill(how, key: Key('askodoxAttendanceStepsHow-$ref0'), kind: 'info'),
      if (distance >= 0)
        AskodoxStepPill(
            t['far'] == true
                ? (te ? 'షాప్‌కి దూరం · $distance మీ.' : askodoxFill('Far from the shop · {0} m', [distance]))
                : (te ? 'షాప్ దగ్గర · $distance మీ.' : askodoxFill('At the shop · {0} m', [distance])),
            key: Key('askodoxAttendanceStepsWhere-$ref0'),
            kind: t['far'] == true ? 'bad' : 'good'),
      if (askodoxPosInt(t['late_min']) > 0)
        AskodoxStepPill(te ? 'ఆలస్యం ${askodoxPosInt(t['late_min'])} ని.' : askodoxFill('Late {0} min', [askodoxPosInt(t['late_min'])]), kind: 'warn'),
      if (note.contains('outside'))
        AskodoxStepPill(askodoxWords(te, 'బయట నుంచి — మీరు ఒప్పుకోవాలి', 'From outside — your call'),
            key: Key('askodoxAttTodayOutside-$ref0'), kind: 'warn'),
      if (note.contains('old_app'))
        AskodoxStepPill(askodoxWords(te, 'పాత యాప్ — ముఖం చెక్ లేదు', 'Old app — no face check'), key: Key('askodoxAttTodayOldApp-$ref0'), kind: 'bad'),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AskodoxStepPersonRow(
        key: Key('askodoxAttendanceStepsRow-$ref0'),
        name: name,
        sub: [
          '${p['role'] ?? ''}',
          if (inAt.isNotEmpty) '${te ? 'వచ్చారు' : askodoxWordsFor('in')} $inAt',
          if (outAt.isNotEmpty) '${te ? 'వెళ్ళారు' : askodoxWordsFor('out')} $outAt',
        ].where((s) => s.isNotEmpty).join(' · '),
        amount: mark,
        amountColor: color,
        onTap: () => unawaited(_tapPerson(p)),
      ),
      if (marks.isNotEmpty)
        Padding(
          key: Key('askodoxAttendanceStepsMarks-$ref0'),
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
          child: Wrap(spacing: 6, runSpacing: 6, children: marks),
        ),
    ]);
  }

  /// Absent today = the server's count (leave is not absent); an older server without it: everyone not present.
  int _absent(AskodoxJson counts, int people) =>
      counts['absent'] == null ? (people - askodoxPosInt(counts['present'])).clamp(0, 999) : askodoxPosInt(counts['absent']);
}

// ============================================================================ salary
class AskodoxSalaryStepsScreen extends ConsumerStatefulWidget {
  const AskodoxSalaryStepsScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxSalaryStepsScreen> createState() => _SalaryStepsState();
}

class _SalaryStepsState extends ConsumerState<AskodoxSalaryStepsScreen> {
  AskodoxJson? _data;
  Object? _error;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final d = await _repo.teamSalary(widget.businessId);
      if (mounted) {
        setState(() {
          _data = d;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && _data == null) setState(() => _error = e);
    }
  }

  Future<void> _addStaff() async {
    await context.push('/pos/${widget.businessId}/staff');
    if (mounted) await _load();
  }

  int _net(AskodoxJson p) => askodoxPosInt(askodoxPosMap(p['salary'])['net_paise']);
  bool _set(AskodoxJson p) => askodoxPosMap(p['salary'])['set'] == true;
  bool _due(AskodoxJson p) => p['paid'] == null && _set(p);

  Future<void> _paid(AskodoxJson p) async {
    final te = _te;
    final net = askodoxPaise(_net(p));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(te ? '${p['name']} కి $net ఇచ్చారా?' : askodoxFill('Gave {0} to {1}?', [net, p['name']])),
        content: Text(askodoxWords(te, 'క్యాష్‌బుక్‌లో జీతం ఖర్చుగా రాస్తాం.', 'It is written in the cashbook as salary.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
          FilledButton(
              key: const Key('askodoxSalaryStepsConfirm'), onPressed: () => Navigator.pop(ctx, true), child: Text(askodoxWords(te, 'ఇచ్చేశాను ✓', 'Given ✓'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _repo.salaryPaid(widget.businessId, '${p['ref']}', '${_data?['month']}');
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
    await _load();
  }

  /// Days worked, OT hours and the advance taken, as the old salary page showed them.
  String _salarySub(AskodoxJson p, bool te) {
    final s = askodoxPosMap(p['salary']);
    final advance = askodoxPaise(askodoxPosInt(s['advance_paise']));
    return te
        ? '${askodoxHowMany(s['days'], 'రోజు', 'రోజులు')} · OT ${s['ot_hours'] ?? 0} గం. · అడ్వాన్స్ $advance'
        : askodoxFill('{0} days · OT {1} h · advance {2}', [s['days'], s['ot_hours'] ?? 0, advance]);
  }

  /// A row: a salary still to give -> "Gave ₹X" (any person, not only the first) or their month; else their month (where
  /// the salary is set).
  Future<void> _tapRow(AskodoxJson p) async {
    final month = '/biz/${widget.businessId}/staff/person/${p['ref']}';
    if (!_due(p)) {
      await context.push(month);
      if (mounted) await _load();
      return;
    }
    final te = _te;
    final ref0 = '${p['ref']}';
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${p['name']}'.isEmpty ? '••$ref0' : '${p['name']}',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: askodoxStepInk)),
            Text(_salarySub(p, te), style: TextStyle(color: askodoxStepMuted)),
            const SizedBox(height: 12),
            FilledButton(
              key: Key('askodoxSalaryPaid-$ref0'),
              style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen), minimumSize: const Size.fromHeight(54)),
              onPressed: () => Navigator.pop(ctx, 'paid'),
              child: Text(te ? '${askodoxPaise(_net(p))} ఇచ్చేశాను' : askodoxFill('Gave {0}', [askodoxPaise(_net(p))]),
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              key: Key('askodoxSalaryStepsMonth-$ref0'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
              onPressed: () => Navigator.pop(ctx, 'month'),
              child: Text(askodoxWords(te, 'వారి నెల, జీతం లెక్క', 'Their month and salary lines')),
            ),
          ]),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'paid') {
      await _paid(p);
    } else {
      await context.push(month);
      if (mounted) await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final data = _data;
    final people = askodoxPosList(data?['people']);
    final due = people.where(_due).toList();
    final toGive = due.fold<int>(0, (s, p) => s + _net(p));
    return AskodoxStepScaffold(
      key: const Key('askodoxSalarySteps'),
      title: te ? 'జీతాలు ${data?['month'] ?? ''}' : askodoxFill('Salary {0}', [data?['month'] ?? '']),
      more: const [],
      body: _error != null && data == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : data == null
              ? const AskodoxPageLoading()
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
                    AskodoxStepBigNumber(askodoxPaise(toGive), label: askodoxWords(te, 'ఇవ్వాల్సిన జీతాలు', 'Salaries to give'), size: 40),
                    const SizedBox(height: 10),
                    if (people.isEmpty)
                      AskodoxStepEmpty(title: askodoxWords(te, 'సిబ్బంది లేరు', 'No staff yet'), titleKey: const Key('askodoxSalaryStepsNone'), why: askodoxWords(te, 'సిబ్బందిని చేర్చితే హాజరు బట్టి జీతం ఇక్కడ లెక్క వస్తుంది.', 'Add staff and their salary is worked out here from attendance.'), actionLabel: askodoxWords(te, 'సిబ్బందిని చేర్చు', 'Add staff'), actionKey: const Key('askodoxSalaryStepsNoneAdd'), onAction: () => unawaited(_addStaff())),
                    for (final p in people)
                      AskodoxStepPersonRow(
                        key: Key('askodoxSalaryStepsRow-${p['ref']}'),
                        name: '${p['name']}'.isEmpty ? '••${p['ref']}' : '${p['name']}',
                        sub: _set(p) ? _salarySub(p, te) : (askodoxWords(te, 'జీతం పెట్టలేదు — నొక్కి పెట్టండి', 'Salary not set — tap to set')),
                        amount: p['paid'] != null ? '✓' : (_set(p) ? askodoxPaise(_net(p)) : '—'),
                        amountColor: p['paid'] != null ? askodoxStepDone : askodoxStepWarn,
                        onTap: () => unawaited(_tapRow(p)),
                      ),
                    if (people.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                            askodoxWords(te, '"ఇచ్చేశాను" నొక్కితే క్యాష్‌బుక్‌లో జీతం ఖర్చుగా ఆటోగా పడుతుంది.', '"Given" writes it into the cashbook as salary.'),
                            key: const Key('askodoxSalaryStepsCashbookLine'),
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 12.5, color: askodoxStepMuted)),
                      ),
                  ]),
                ),
      bottom: due.isEmpty
          ? null
          : AskodoxStepBottom(
              buttonKey: const Key('askodoxSalaryStepsGive'),
              label: te ? '${due.first['name']} కి ఇచ్చాను' : askodoxFill('Gave {0}', [due.first['name']]),
              icon: Icons.check_rounded,
              onPressed: () => unawaited(_paid(due.first)),
            ),
    );
  }
}
