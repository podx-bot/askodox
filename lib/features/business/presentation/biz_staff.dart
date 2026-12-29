import '../../../config/theme/askodox_look.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../pos/data/pos_repository.dart';
import '../../pos/presentation/pos_common.dart';
import '../../steps/presentation/live_face_screen.dart';
import 'biz_hub.dart';
import 'package:podx/shared/widgets/askodox_app_bar.dart';
import '../../../core/async/shown_at_once.dart';
import '../../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// Staff & attendance (owner 2026-11-18): the staff group page, the shop phone attendance (kiosk) and tasks. Today's
/// attendance, one person's month, salary and the staff list are 3-step pages (steps/presentation); their old pages here
/// were removed 2026-12-11 (tester advice 25).

Color get _purple => AskodoxLook.adapt(const Color(0xFF0F5E63));

Color get _face => AskodoxLook.fresh ? AskodoxLook.dock : const Color(0xFF2B1A0B);

Color get _green => AskodoxLook.adapt(const Color(0xFF2B8251));
Color get _red => AskodoxLook.adapt(const Color(0xFFCF2C17));
Color get _orange => AskodoxLook.adapt(const Color(0xFFC15315));
Color get _muted => AskodoxLook.adapt(const Color(0xFF4F3D2B));

final askodoxAttTodayProvider = FutureProvider.autoDispose.family<AskodoxJson, String>(
    (ref, id) => ref.watch(askodoxPosRepositoryProvider).attendanceToday(id));

String _clock(Object? iso) {
  final t = DateTime.tryParse('${iso ?? ''}')?.toLocal();
  if (t == null) return '—';
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '$h:${t.minute.toString().padLeft(2, '0')}${t.hour < 12 ? ' AM' : ' PM'}';
}

/// P / A / OT / leave / half in words and a colour everyone can read.
(String, Color) askodoxAttLabel(String status, bool te) => switch (status) {
      'P' => (askodoxWords(te, 'వచ్చారు', 'Present'), _green),
      'OT' => (askodoxWords(te, 'ఎక్కువ గంటలు', 'Overtime'), _orange),
      'A' => (askodoxWords(te, 'రాలేదు', 'Absent'), _red),
      'leave' => (askodoxWords(te, 'సెలవు', 'Leave'), _purple),
      'half' => (askodoxWords(te, 'సగం రోజు', 'Half day'), _orange),
      _ => (askodoxWords(te, 'ఇంకా రాలేదు', 'Not yet'), AskodoxLook.adapt(const Color(0xFF5A4530))),
    };

Widget _pill(String text, Color color) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color.withValues(alpha: .12), borderRadius: BorderRadius.circular(9)),
      child: Text(text, style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 11.5)),
    );

/// `/biz/:id/staff` -- the staff group: today, everyday buttons, set-once buttons. A staff member sees their own part.
class AskodoxBizStaffScreen extends ConsumerWidget {
  const AskodoxBizStaffScreen({super.key, required this.businessId});
  final String businessId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final te = askodoxPosTe(context);
    final today = ref.watch(askodoxAttTodayProvider(businessId));
    final tone = askodoxBizTones['staff']!;
    return AskodoxBizScaffold(
      key: const Key('askodoxBizGroupPage-staff'),
      businessId: businessId,
      tone: tone,
      icon: Icons.groups_outlined,
      title: askodoxWords(te, 'సిబ్బంది & హాజరు', 'Staff & attendance'),
      trail: [askodoxWords(te, 'సిబ్బంది & హాజరు', 'Staff & attendance')],
      page: 'staff',
      onRefresh: () async => ref.invalidate(askodoxAttTodayProvider(businessId)),
      askHint: askodoxWords(te, '"చింతయ్యకి 500 అడ్వాన్స్ రాయి"', '"Advance 500 to Chintayya"'),
      children: today.when(
        loading: () => [const Padding(padding: EdgeInsets.all(24), child: AskodoxPageLoading())],
        error: (e, _) => [AskodoxPosError(error: e, onRetry: () => ref.invalidate(askodoxAttTodayProvider(businessId)))],
        data: (d) {
          final boss = d['boss'] == true;
          final people = askodoxPosList(d['people']);
          final counts = askodoxPosMap(d['counts']);
          Widget tile(String key, IconData icon, String title, String sub, String tn, String route, {String? badge}) =>
              AskodoxBizTile(
                key: Key(key),
                icon: icon,
                title: title,
                sub: sub,
                tone: askodoxBizTones[tn]!,
                badge: badge,
                onTap: () async {
                  await context.push(route);
                  ref.invalidate(askodoxAttTodayProvider(businessId));
                },
              );
          return [
            AskodoxBizStrip(cells: [
              (askodoxWords(te, 'వచ్చారు', 'Present'), '${askodoxPosInt(counts['present'])}/${people.length}', _green),
              (askodoxWords(te, 'ఆలస్యం', 'Late'), '${askodoxPosInt(counts['late'])}', _orange),
              (askodoxWords(te, 'దూరంగా', 'Far away'), '${askodoxPosInt(counts['far'])}', _red),
            ]),
            AskodoxBizSection(boss ? (askodoxWords(te, 'ఈ రోజు — నొక్కితే వారి పేజీ', 'Today — tap for their page')) : (askodoxWords(te, 'నా హాజరు', 'My attendance'))),
            if (people.isEmpty)
              Text(askodoxWords(te, 'ఇంకా సిబ్బంది లేరు. "సిబ్బందిని చేర్చు" నొక్కండి.', 'No staff yet. Tap "Add staff".')),
            AskodoxBizGrid(children: [
              for (final p in people)
                _PersonTile(businessId: businessId, person: p),
            ]),
            AskodoxBizSection(askodoxWords(te, 'రోజూ వాడేవి', 'Every day')),
            AskodoxBizGrid(children: [
              tile('askodoxStaffCheckIn', Icons.fingerprint, askodoxWords(te, 'హాజరు వేయి', 'Check in / out'),
                  askodoxWords(te, 'మీ ఫోన్ లాక్‌తో', 'With your phone lock'), 'purple', '/biz/$businessId/staff/checkin'),
              tile('askodoxStaffTasks', Icons.task_alt, askodoxWords(te, 'పనులు', 'Tasks'), askodoxWords(te, 'ఎవరికి ఏ పని', 'Who does what'), 'purple',
                  '/biz/$businessId/staff/tasks'),
              if (boss) ...[
                tile('askodoxStaffToday', Icons.how_to_reg_outlined, askodoxWords(te, 'ఈ రోజు హాజరు', "Today's attendance"),
                    askodoxWords(te, 'ఒక్క నొక్కుతో P / A / OT / సెలవు', 'One tap P / A / OT / leave'), 'green', '/biz/$businessId/staff/today'),
                tile('askodoxStaffKiosk', Icons.camera_front_outlined, askodoxWords(te, 'షాప్ ఫోన్ హాజరు', 'Shop phone attendance'),
                    askodoxWords(te, 'ఫోన్ లేనివారికి — ఫోటోతో', 'For people without a phone — with a photo'), 'teal',
                    '/biz/$businessId/staff/kiosk'),
                tile('askodoxStaffSalary', Icons.payments_outlined, askodoxWords(te, 'జీతాలు & అడ్వాన్స్', 'Salary & advance'),
                    askodoxWords(te, 'ఆటో లెక్క', 'Calculated for you'), 'green', '/biz/$businessId/staff/salary'),
              ],
            ]),
            if (boss) ...[
              AskodoxBizSection(askodoxWords(te, 'ఒకసారి సెట్ చేసేవి', 'Set once')),
              AskodoxBizGrid(children: [
                tile('askodoxStaffAdd', Icons.person_add_alt_1_outlined, askodoxWords(te, 'సిబ్బందిని చేర్చు', 'Add staff'),
                    askodoxWords(te, 'పేరు, నంబర్, పాత్ర', 'Name, number, role'), 'gray', askodoxBizRoute(businessId, 'staff.add')),
                tile('askodoxStaffSetup', Icons.tune, askodoxWords(te, 'హాజరు సెటప్', 'Attendance setup'),
                    askodoxWords(te, 'సమయం, దూరం, పద్ధతి', 'Hours, distance, method'), 'gray', '/biz/$businessId/staff/setup'),
                tile('askodoxStaffSounds', Icons.notifications_active_outlined, askodoxWords(te, 'ఎవరికి ఏ సౌండ్', 'Who hears what'),
                    askodoxWords(te, 'ఒక్క పట్టిక', 'One table'), 'purple', askodoxBizRoute(businessId, 'staff.alerts')),
              ]),
            ],
          ];
        },
      ),
    );
  }
}

class _PersonTile extends StatelessWidget {
  const _PersonTile({required this.businessId, required this.person});
  final String businessId;
  final AskodoxJson person;

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final today = askodoxPosMap(person['today']);
    final status = '${today['status'] ?? ''}';
    var (label, color) = askodoxAttLabel(today.isEmpty ? '' : status, te);
    if (today.isNotEmpty && askodoxPosInt(today['late_min']) > 0 && status == 'P') {
      label = te ? 'ఆలస్యం ${askodoxPosInt(today['late_min'])} ని.' : askodoxFill('Late {0} min', [askodoxPosInt(today['late_min'])]);
      color = _orange;
    }
    final name = '${person['name']}'.isEmpty ? '••${person['ref']}' : '${person['name']}';
    return Material(
      color: askodoxBizTones['staff']!.bg,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        key: Key('askodoxStaffPerson-${person['ref']}'),
        borderRadius: BorderRadius.circular(16),
        onTap: () => context.push('/biz/$businessId/staff/person/${person['ref']}'),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              CircleAvatar(
                  radius: 18,
                  backgroundColor: AskodoxLook.sheet,
                  child: Text(name.characters.first, style: TextStyle(color: _purple, fontWeight: FontWeight.w900))),
              const Spacer(),
              _pill(label, color),
            ]),
            const SizedBox(height: 6),
            Text(name, style: const TextStyle(fontWeight: FontWeight.w800)),
            Text(
                [
                  '${person['role']}',
                  if (today['in_at'] != null) '${te ? 'వచ్చారు' : askodoxWordsFor('in')} ${_clock(today['in_at'])}',
                  if (today['far'] == true) askodoxWords(te, 'షాప్‌కి దూరం', 'far from shop'),
                ].join(' · '),
                style: TextStyle(fontSize: 11.5, color: _muted)),
          ]),
        ),
      ),
    );
  }
}

/// `/biz/:id/staff/kiosk` -- the shop phone / tablet: tap a name, a front-camera photo, in or out.
class AskodoxBizKioskScreen extends ConsumerStatefulWidget {
  const AskodoxBizKioskScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxBizKioskScreen> createState() => _AskodoxBizKioskScreenState();
}

class _AskodoxBizKioskScreenState extends ConsumerState<AskodoxBizKioskScreen> {
  String? _who;
  bool _busy = false;
  String _last = '';

  Future<void> _go(String action) async {
    final te = askodoxPosTe(context);
    final who = _who;
    if (who == null) {
      askodoxPosSnack(context, askodoxWords(te, 'ముందు పేరు నొక్కండి.', 'Tap a name first.'));
      return;
    }
    setState(() => _busy = true);
    try {
      // Owner 2026-11-23: a plain photo is not proof -- the shop phone runs the same live face check (random moves).
      // Owner 2026-12-28: marking somebody else = the back camera points at them, never a selfie of the one who marks.
      final still = await askodoxLiveFaceCheck(context, te: te, someoneElse: true);
      if (still == null) return;
      final out = await ref.read(askodoxPosRepositoryProvider).attendanceCheck(widget.businessId, {
        'action': action,
        'for_ref': who,
        'method': 'face_live',
        'photo': base64Encode(still),
      });
      if (!mounted) return;
      setState(() {
        _last = action == 'in'
            ? (te ? '${_clock(out['in_at'])} కి వచ్చారు ✓' : askodoxFill('In at {0} ✓', [_clock(out['in_at'])]))
            : (askodoxWords(te, 'వెళ్ళినట్టు రాశాం ✓', 'Marked as left ✓'));
        _who = null;
      });
      ref.invalidate(askodoxAttTodayProvider(widget.businessId));
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final people = askodoxPosList(ref.watch(askodoxAttTodayProvider(widget.businessId)).valueOrNull?['people']);
    return Scaffold(
      key: const Key('askodoxBizKiosk'),
      // The shop's own phone on the counter: one dark face (the new look: the counter's teal).
      backgroundColor: _face,
      appBar: AskodoxAppBar(
        backgroundColor: _face,
        foregroundColor: AskodoxLook.mockPage,
        titleTextStyle: (Theme.of(context).textTheme.titleLarge ?? const TextStyle())
            .copyWith(color: AskodoxLook.mockPage, fontSize: 20, fontWeight: FontWeight.w800),
        title: Text(askodoxWords(te, 'హాజరు — షాప్ ఫోన్', 'Attendance — shop phone')),
      ),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Text(askodoxWords(te, '1. మీ పేరు నొక్కండి  2. వచ్చాను / వెళ్తున్నా  3. ఫోటో', '1. Tap your name  2. In / out  3. Photo'),
              style: const TextStyle(color: AskodoxLook.camText, fontSize: 15, fontWeight: FontWeight.w700)),
          const SizedBox(height: 14),
          Wrap(spacing: 10, runSpacing: 10, children: [
            for (final p in people)
              SizedBox(
                width: (MediaQuery.sizeOf(context).width - 52) / 3,
                height: 72,
                child: FilledButton(
                  key: Key('askodoxKioskName-${p['ref']}'),
                  style: FilledButton.styleFrom(
                      backgroundColor: _who == '${p['ref']}' ? const Color(0xFF2B8251) : (AskodoxLook.fresh ? AskodoxLook.dockRaised : _face), foregroundColor: AskodoxLook.mockPage,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                  onPressed: () => setState(() => _who = '${p['ref']}'),
                  child: Text('${p['name']}'.isEmpty ? '••${p['ref']}' : '${p['name']}',
                      textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800)),
                ),
              ),
          ]),
          if (_last.isNotEmpty) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: _green, borderRadius: BorderRadius.circular(14)),
              child: Text(_last, textAlign: TextAlign.center, style: TextStyle(color: AskodoxLook.sheet, fontSize: 17, fontWeight: FontWeight.w900)),
            ),
          ],
          const SizedBox(height: 20),
          Row(children: [
            Expanded(
              child: FilledButton.icon(
                key: const Key('askodoxKioskIn'),
                style: FilledButton.styleFrom(backgroundColor: _green, foregroundColor: AskodoxLook.inkOn(_green), minimumSize: const Size.fromHeight(64)),
                onPressed: _busy ? null : () => _go('in'),
                icon: const Icon(Icons.login),
                label: Text(askodoxWords(te, 'వచ్చాను', 'I am in'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                key: const Key('askodoxKioskOut'),
                style: FilledButton.styleFrom(backgroundColor: _red, foregroundColor: AskodoxLook.inkOn(_red), minimumSize: const Size.fromHeight(64)),
                onPressed: _busy ? null : () => _go('out'),
                icon: const Icon(Icons.logout),
                label: Text(askodoxWords(te, 'వెళ్తున్నా', 'I am leaving'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}

/// `/biz/:id/staff/tasks` -- give a task (it rings their phone); they tap done; it shows in the night report.
class AskodoxBizTasksScreen extends ConsumerStatefulWidget {
  const AskodoxBizTasksScreen({super.key, required this.businessId});
  final String businessId;

  @override
  ConsumerState<AskodoxBizTasksScreen> createState() => _AskodoxBizTasksScreenState();
}

class _AskodoxBizTasksScreenState extends ConsumerState<AskodoxBizTasksScreen> {
  AskodoxJson? _data;
  List<AskodoxJson> _chips = const [];

  Future<void> _loadChips() async {
    try {
      final chips = await ref.read(askodoxPosRepositoryProvider).taskChips(widget.businessId);
      if (mounted) setState(() => _chips = chips);
    } catch (_) {
      // Only owners / managers get chips; others see none.
    }
  }

  Future<void> _chipMenu(AskodoxJson chip) async {
    final te = askodoxPosTe(context);
    final pinned = chip['pinned'] == true;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              key: const Key('askodoxTaskChipPin'),
              leading: Icon(pinned ? Icons.push_pin_outlined : Icons.push_pin),
              title: Text(pinned ? (askodoxWords(te, 'పిన్ తీసేయి', 'Unpin')) : (askodoxWords(te, 'ఎప్పుడూ ముందు ఉంచు (పిన్)', 'Always first (pin)'))),
              onTap: () => Navigator.pop(ctx, pinned ? 'auto' : 'pin')),
          ListTile(
              key: const Key('askodoxTaskChipHide'),
              leading: const Icon(Icons.close_rounded),
              title: Text(askodoxWords(te, 'ఈ చిప్ వద్దు', 'Remove this button')),
              onTap: () => Navigator.pop(ctx, 'hide')),
        ]),
      ),
    );
    if (choice == null) return;
    try {
      await ref.read(askodoxPosRepositoryProvider).setTaskChip(widget.businessId, '${chip['title']}', choice);
    } catch (_) {}
    await _loadChips();
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  /// A tick is seen at once and saved behind it; back again with a word when it was not saved.
  late final _now = AskodoxShownAtOnce<bool>(() {
    if (mounted) setState(() {});
  });

  void _tick(String task, bool done) {
    final repo = ref.read(askodoxPosRepositoryProvider);
    unawaited(_now.tap(task, done, () async {
      await repo.taskDone(widget.businessId, task, undo: !done);
      if (mounted) await _load();
    }, refused: (e) {
      if (!mounted) return;
      askodoxPosSnack(context, (e is AskodoxPosException ? e : const AskodoxPosException('failed')).message(askodoxPosTe(context)));
    }));
  }

  Future<void> _load() async {
    try {
      final d = await ref.read(askodoxPosRepositoryProvider).tasks(widget.businessId);
      if (mounted) setState(() => _data = d);
    } catch (_) {}
    unawaited(_loadChips());
  }

  Future<void> _add(List<AskodoxJson> people, {String initial = '', String usualRef = ''}) async {
    final te = askodoxPosTe(context);
    final title = TextEditingController(text: initial);
    final usual = people.where((p) => '${p['ref']}' == usualRef).firstOrNull;
    String? who = usual != null ? usualRef : (people.isEmpty ? null : '${people.first['ref']}');
    TimeOfDay? due;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(ctx).bottom),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(askodoxWords(te, 'పని కేటాయించు', 'Give a task'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
              const SizedBox(height: 8),
              TextField(
                  key: const Key('askodoxTaskTitle'),
                  controller: title,
                  autofocus: true,
                  decoration: InputDecoration(
                      labelText: askodoxWords(te, 'ఏ పని? (ఉదా: టేబుల్స్ శుభ్రం)', 'What? (e.g. clean the tables)'),
                      border: const OutlineInputBorder())),
              const SizedBox(height: 8),
              // Owner 2026-11-24: the staff side by side with their photo (today's check-in photo when there is one).
              SizedBox(
                height: 86,
                child: ListView(scrollDirection: Axis.horizontal, children: [
                  for (final p in people)
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: InkWell(
                        key: Key('askodoxTaskWho-${p['ref']}'),
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => setS(() => who = '${p['ref']}'),
                        child: Column(children: [
                          AskodoxStaffFace(businessId: widget.businessId, person: p, selected: who == '${p['ref']}'),
                          const SizedBox(height: 4),
                          SizedBox(
                            width: 64,
                            child: Text('${p['name']}'.isEmpty ? '••${p['ref']}' : '${p['name']}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 12, fontWeight: who == '${p['ref']}' ? FontWeight.w900 : FontWeight.w500)),
                          ),
                        ]),
                      ),
                    ),
                ]),
              ),
              TextButton.icon(
                onPressed: () async {
                  final t = await showTimePicker(context: ctx, initialTime: TimeOfDay.now());
                  if (t != null) setS(() => due = t);
                },
                icon: const Icon(Icons.schedule),
                label: Text(due == null ? (askodoxWords(te, 'ఎప్పటిలోపు? (కావాలంటే)', 'By when? (optional)')) : due!.format(ctx)),
              ),
              FilledButton(
                  key: const Key('askodoxTaskSave'),
                  style: FilledButton.styleFrom(backgroundColor: _purple, foregroundColor: AskodoxLook.inkOn(_purple), minimumSize: const Size.fromHeight(48)),
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(askodoxWords(te, 'పంపు — వారి ఫోన్ మోగుతుంది', 'Send — their phone rings'))),
            ]),
          ),
        ),
      ),
    );
    final text = title.text.trim();
    title.dispose();
    if (ok != true || text.isEmpty || who == null) return;
    var dueAt = '';
    if (due != null) {
      final n = DateTime.now();
      dueAt = DateTime(n.year, n.month, n.day, due!.hour, due!.minute).toIso8601String();
    }
    try {
      await ref.read(askodoxPosRepositoryProvider).taskAdd(widget.businessId, text, who!, dueAt: dueAt);
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(te));
    }
  }

  @override
  Widget build(BuildContext context) {
    final te = askodoxPosTe(context);
    final tasks = askodoxPosList(_data?['tasks']);
    final counts = askodoxPosMap(_data?['counts']);
    final today = ref.watch(askodoxAttTodayProvider(widget.businessId)).valueOrNull;
    final boss = today?['boss'] == true;
    final people = askodoxPosList(today?['people']);
    return AskodoxBizScaffold(
      key: const Key('askodoxBizTasks'),
      businessId: widget.businessId,
      tone: askodoxBizTones['staff']!,
      icon: Icons.task_alt,
      title: askodoxWords(te, 'పనులు', 'Tasks'),
      trail: [askodoxWords(te, 'సిబ్బంది & హాజరు', 'Staff & attendance'), askodoxWords(te, 'పనులు', 'Tasks')],
      page: 'staff',
      onRefresh: _load,
      askHint: askodoxWords(te, '"ప్రసాద్‌కి 3 గంటలకు టేబుల్స్ శుభ్రం పని"', '"Prasad: clean the tables at 3"'),
      children: [
        AskodoxBizStrip(cells: [
          (askodoxWords(te, 'జరుగుతున్నవి', 'Still going on'), '${askodoxPosInt(counts['open'])}', _purple),
          (askodoxWords(te, 'పూర్తి', 'Done'), '${askodoxPosInt(counts['done'])}', _green),
          (askodoxWords(te, 'ఆలస్యం', 'Late'), '${askodoxPosInt(counts['late'])}', _red),
        ]),
        const SizedBox(height: 10),
        if (boss)
          OutlinedButton.icon(
            key: const Key('askodoxTaskAdd'),
            style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48), foregroundColor: _purple, side: BorderSide(color: _purple, width: 1.5)),
            onPressed: () => _add(people),
            icon: const Icon(Icons.add),
            label: Text(askodoxWords(te, 'పని కేటాయించు', 'Give a task')),
          ),
        if (boss && _chips.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(askodoxWords(te, 'ఒక్క టచ్‌తో (మీరు ఎక్కువగా ఇచ్చే పనులు)', 'One tap (the tasks you give most)'),
              style: TextStyle(fontSize: 12.5, color: _muted)),
          const SizedBox(height: 4),
          SizedBox(
            key: const Key('askodoxTaskChips'),
            height: 40,
            child: ListView(scrollDirection: Axis.horizontal, children: [
              for (final c in _chips)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: GestureDetector(
                    onLongPress: () => _chipMenu(c),
                    child: ActionChip(
                      key: Key('askodoxTaskChip-${c['chip']}'),
                      avatar: Icon(c['pinned'] == true ? Icons.push_pin : Icons.bolt_rounded, size: 16, color: _purple),
                      label: Text('${c['title']}'),
                      onPressed: () => _add(people, initial: '${c['title']}', usualRef: '${c['ref'] ?? ''}'),
                    ),
                  ),
                ),
            ]),
          ),
        ],
        const SizedBox(height: 8),
        if (_data != null && tasks.isEmpty) Text(askodoxWords(te, 'పనులు లేవు.', 'No tasks.'), textAlign: TextAlign.center),
        if (tasks.isNotEmpty)
          Card(
            margin: EdgeInsets.zero,
            child: Column(children: [
              for (final t in tasks)
                CheckboxListTile(
                  key: Key('askodoxTask-${t['id']}'),
                  value: _now.of('${t['id']}') ?? t['status'] == 'done',
                  onChanged: (v) => _tick('${t['id']}', v == true),
                  title: Text('${t['title']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text([
                    '${t['assignee_name']}'.isEmpty ? '••${t['assignee']}' : '${t['assignee_name']}',
                    if (t['due_at'] != null) _clock(t['due_at']),
                    if (t['late'] == true) te ? 'ఆలస్యం' : 'late',
                  ].join(' · '),
                      style: TextStyle(color: t['late'] == true ? _red : _muted)),
                ),
            ]),
          ),
      ],
    );
  }
}

/// A staff member's face for picking who gets a task: today's check-in photo when the shop has it, else their initial
/// on a colour (owner 2026-11-24: "staff photos" on the Tasks page).
class AskodoxStaffFace extends ConsumerStatefulWidget {
  const AskodoxStaffFace({super.key, required this.businessId, required this.person, this.selected = false, this.size = 56});
  final String businessId;
  final AskodoxJson person;
  final bool selected;
  final double size;

  @override
  ConsumerState<AskodoxStaffFace> createState() => _AskodoxStaffFaceState();
}

class _AskodoxStaffFaceState extends ConsumerState<AskodoxStaffFace> {
  static final _cache = <String, Uint8List>{};
  Uint8List? _photo;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final today = askodoxPosMap(widget.person['today']);
    final id = '${today['id'] ?? ''}';
    if (widget.person['has_photo'] != true || id.isEmpty) return;
    final cached = _cache[id];
    if (cached != null) {
      setState(() => _photo = cached);
      return;
    }
    try {
      final out = await ref.read(askodoxPosRepositoryProvider).attendancePhoto(widget.businessId, id);
      final bytes = base64Decode('${out['image_base64'] ?? ''}');
      if (bytes.isEmpty) return;
      _cache[id] = bytes;
      if (mounted) setState(() => _photo = bytes);
    } catch (_) {
      // No photo: the initial stays.
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = '${widget.person['name'] ?? ''}'.trim();
    final present = askodoxPosMap(widget.person['today'])['status'] != null;
    final ring = widget.selected ? _purple : (present ? _green : AskodoxLook.adapt(const Color(0xFFEBD9BF)));
    return Container(
      width: widget.size,
      height: widget.size,
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: ring, width: widget.selected ? 3 : 2)),
      child: CircleAvatar(
        backgroundColor: AskodoxLook.adapt(const Color(0xFFFCEDD7)),
        backgroundImage: _photo == null ? null : MemoryImage(_photo!),
        child: _photo != null
            ? null
            : Text(name.isEmpty ? '••' : name.characters.first.toUpperCase(),
                style: TextStyle(fontWeight: FontWeight.w900, color: _purple, fontSize: 20)),
      ),
    );
  }
}
