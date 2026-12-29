import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../pos/data/pos_repository.dart';
import '../../pos/domain/pos_staff_tools.dart';
import '../../pos/presentation/my_payment_alerts_screen.dart' show askodoxStaffRoleLabel;
import '../../pos/presentation/pos_common.dart';
import 'step_kit.dart';
import 'package:podx/config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';
import 'package:podx/shared/widgets/page_loading.dart';

const _roles = ['manager', 'cashier', 'waiter', 'kitchen', 'accountant', 'attendant', 'delivery'];

/// Owner 2026-11-24 (3-step design, batch 14): the shop's people `/pos/:id/staff`. Top = how many people accept orders,
/// middle = ONE list (tap = pause / change role / name & what they can open / remove), bottom = ONE big button (add a
/// person: number + name -> role -> done). Tester advice 25 (owner 2026-12-11): the old page is gone; the name and the
/// ticks of what each person may open (payment sound is one) live in the person's sheet and change only on a yes.
class AskodoxPosStaffStepsScreen extends ConsumerStatefulWidget {
  const AskodoxPosStaffStepsScreen({super.key, required this.businessId, this.startAdd = false});
  final String businessId;

  /// `?add=1` (the payment sound list's "Add a person"): open straight on step 1.
  final bool startAdd;

  @override
  ConsumerState<AskodoxPosStaffStepsScreen> createState() => _StaffState();
}

class _StaffState extends ConsumerState<AskodoxPosStaffStepsScreen> {
  List<AskodoxJson>? _members;
  Object? _error;
  int _step = 0; // 0 = the list, 1 = who, 2 = role, 3 = done, 4 = payment sound yes / no
  bool? _hears; // owner 2026-12-14: step 3 asks it (null = not answered yet -> the role's start tools decide)
  final _phone = TextEditingController();
  final _name = TextEditingController();
  String _role = 'waiter';
  bool _busy = false;

  bool get _te => askodoxPosTe(context);
  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    if (widget.startAdd) _step = 1;
    unawaited(_load());
  }

  /// Owner 2026-12-14: the TRUE payment-sound state (server `hears_payments`; an older server: the payment sound tick).
  bool _hearsOf(AskodoxJson m) =>
      m['role'] == 'owner' || (m['hears_payments'] is bool ? m['hears_payments'] == true : _toolsOf(m).contains('payalerts'));

  /// New-person tools: the job's start tools, with payment sound exactly as the owner answered on step 3.
  List<String> _newTools() {
    final base = askodoxStaffStartTools(_role).where((t) => t != 'payalerts').toList();
    final hears = _hears ?? askodoxStaffStartTools(_role).contains('payalerts');
    return [if (hears) 'payalerts', ...base];
  }

  /// The person sheet's switch: saves at once (the owner's yes / no), Undo puts it back.
  Future<void> _setHears(AskodoxJson m, bool on) async {
    final te = _te;
    final last4 = '${m['phone_last4']}';
    final ok = await _do(() => _repo.setPaymentSoundHears(widget.businessId, last4, on));
    if (!ok || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      duration: const Duration(seconds: 8),
      content: Text(on
          ? (te ? '🔊 ${_nameOf(m)} ఫోన్‌లో పేమెంట్ సౌండ్ ఆన్' : askodoxFill("🔊 Payment sound ON on {0}'s phone", [_nameOf(m)]))
          : (te ? '🔇 ${_nameOf(m)} ఫోన్‌లో పేమెంట్ సౌండ్ ఆఫ్' : askodoxFill("🔇 Payment sound OFF on {0}'s phone", [_nameOf(m)]))),
      action: SnackBarAction(
          label: askodoxWords(te, 'వెనక్కి', 'Undo'),
          onPressed: () => unawaited(_do(() => _repo.setPaymentSoundHears(widget.businessId, last4, !on)))),
    ));
  }

  @override
  void dispose() {
    _phone.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final rows = await _repo.members(widget.businessId);
      if (mounted) {
        setState(() {
          _members = rows;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && _members == null) setState(() => _error = e);
    }
  }

  Future<bool> _do(Future<Object?> Function() action) async {
    try {
      await action();
      await _load();
      return true;
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
      return false;
    }
  }

  String _nameOf(AskodoxJson m) => '${m['label'] ?? ''}'.isNotEmpty ? '${m['label']}' : (m['role'] == 'owner' ? (askodoxWords(_te, 'మీరు', 'You')) : '••${m['phone_last4']}');

  Future<void> _person(AskodoxJson m) async {
    if (m['role'] == 'owner') return;
    final te = _te;
    final last4 = '${m['phone_last4']}';
    final active = m['active'] == true;
    final paused = m['paused'] == true;
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_nameOf(m), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            Text('${askodoxStaffRoleLabel('${m['role']}', te)} · ••••$last4', style: TextStyle(color: askodoxStepMuted)),
            if (active) ...[
              const SizedBox(height: 8),
              // Owner 2026-12-14: payment sound = ONE switch, the first thing in the sheet (never a hidden tick).
              Material(
                color: _hearsOf(m) ? askodoxStepGreen.withValues(alpha: 0.10) : askodoxStepMuted.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(14),
                child: SwitchListTile(
                  key: Key('askodoxPosStaffStepsSound-$last4'),
                  value: _hearsOf(m),
                  onChanged: (v) => Navigator.pop(ctx, v ? 'sound:on' : 'sound:off'),
                  secondary: Icon(_hearsOf(m) ? Icons.volume_up_rounded : Icons.volume_off_rounded,
                      color: _hearsOf(m) ? askodoxStepGreen : askodoxStepMuted),
                  title: Text(askodoxWords(te, 'పేమెంట్ సౌండ్', 'Payment sound'), style: const TextStyle(fontWeight: FontWeight.w800)),
                  subtitle: Text(_hearsOf(m)
                      ? (askodoxWords(te, 'ఆన్ — డబ్బు వస్తే వీళ్ల ఫోన్ చెబుతుంది', 'ON — their phone says the shop\'s payments'))
                      : (askodoxWords(te, 'ఆఫ్ — వీళ్ల ఫోన్ చెప్పదు', 'OFF — their phone stays quiet'))),
                ),
              ),
              const SizedBox(height: 6),
              Text(_canOpenLine(m, te),
                  key: Key('askodoxPosStaffStepsCanOpen-$last4'), style: TextStyle(color: askodoxStepInk, fontWeight: FontWeight.w600)),
            ],
            const SizedBox(height: 12),
            if (!active)
              FilledButton(
                  key: Key('askodoxPosStaffStepsRestore-$last4'),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                  onPressed: () => Navigator.pop(ctx, 'restore'),
                  child: Text(askodoxWords(te, 'తిరిగి తెచ్చు', 'Bring back')))
            else ...[
              FilledButton(
                  key: Key('askodoxPosStaffStepsPause-$last4'),
                  style: FilledButton.styleFrom(backgroundColor: askodoxStepWarn, foregroundColor: AskodoxLook.inkOn(askodoxStepWarn), minimumSize: const Size.fromHeight(54)),
                  onPressed: () => Navigator.pop(ctx, 'pause'),
                  child: Text(paused ? (askodoxWords(te, 'మళ్లీ మొదలుపెట్టు', 'Resume')) : (askodoxWords(te, 'విరామం (ఆర్డర్లు రావు)', 'Pause (no orders reach them)')))),
              const SizedBox(height: 10),
              FilledButton(
                  key: Key('askodoxPosStaffStepsAccepts-$last4'),
                  style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen), minimumSize: const Size.fromHeight(54)),
                  onPressed: () => Navigator.pop(ctx, 'accepts'),
                  child: Text(m['accepts_orders'] == true ? (askodoxWords(te, 'ఆర్డర్లు ఒప్పుకోవద్దు', 'Stop accepting orders')) : (askodoxWords(te, 'ఆర్డర్లు ఒప్పుకోవచ్చు', 'May accept orders')))),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                  key: Key('askodoxStaffEdit-$last4'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                  onPressed: () => Navigator.pop(ctx, 'edit'),
                  icon: const Icon(Icons.edit_outlined),
                  label: Text(askodoxWords(te, 'పేరు & ఏవి తెరవచ్చు', 'Name & what they can open'))),
              const SizedBox(height: 10),
              Text(askodoxWords(te, 'పాత్ర మార్చు', 'Change role'), style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final r in _roles)
                  ChoiceChip(
                    key: Key('askodoxPosStaffStepsRole-$last4-$r'),
                    label: Text(askodoxStaffRoleLabel(r, te)),
                    selected: '${m['role']}' == r,
                    onSelected: (_) => Navigator.pop(ctx, 'role:$r'),
                  ),
              ]),
              const SizedBox(height: 14),
              OutlinedButton(
                  key: Key('askodoxPosStaffStepsRemove-$last4'),
                  style: OutlinedButton.styleFrom(foregroundColor: askodoxStepBad, minimumSize: const Size.fromHeight(50)),
                  onPressed: () => Navigator.pop(ctx, 'remove'),
                  child: Text(askodoxWords(te, 'తీసేయి', 'Remove'))),
            ],
          ]),
        ),
      ),
    );
    if (action == null || !mounted) return;
    if (action.startsWith('sound:')) {
      await _setHears(m, action == 'sound:on');
    } else if (action == 'edit') {
      await _edit(m);
    } else if (action == 'pause') {
      await _do(() => _repo.editMember(widget.businessId, last4, paused: !paused));
    } else if (action == 'accepts') {
      await _do(() => _repo.editMember(widget.businessId, last4, acceptsOrders: m['accepts_orders'] != true));
    } else if (action == 'restore') {
      await _do(() => _repo.editMember(widget.businessId, last4, role: '${m['role']}'));
    } else if (action.startsWith('role:')) {
      // Owner 2026-12-14: a new job never flips the payment sound -- a row with no ticks yet gets them written now
      // (everything the new job allows, payment sound exactly as it is today).
      final next = action.substring(5);
      await _do(() => _repo.editMember(widget.businessId, last4,
          role: next,
          tools: m['tools'] is List
              ? null
              : [if (_hearsOf(m)) 'payalerts', ...askodoxStaffToolsFor(next).where((t) => t != 'payalerts')]));
    } else if (action == 'remove') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(te ? '${_nameOf(m)} ని తీసేయాలా?' : askodoxFill('Remove {0}?', [_nameOf(m)])),
          content: Text(askodoxWords(te, 'ఈ షాప్ వాళ్లకి కనపడదు. పాత బిల్లుల్లో పేరు అలాగే ఉంటుంది. తర్వాత తిరిగి తేవచ్చు.', 'They lose this shop. Old bills keep the name. You can bring them back.')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(askodoxWords(te, 'వద్దు', 'Cancel'))),
            FilledButton(style: askodoxDangerStyle(), key: const Key('askodoxPosStaffStepsRemoveYes'), onPressed: () => Navigator.pop(ctx, true), child: Text(askodoxWords(te, 'తీసేయి', 'Remove'))),
          ],
        ),
      );
      if (ok == true && await _do(() => _repo.removeMember(widget.businessId, last4)) && mounted) {
        // The old page's "Undo": a removed person comes back with one tap (their row also says "Bring back").
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          duration: const Duration(seconds: 8),
          content: Text(te ? '${_nameOf(m)} ని తీసేశాం' : askodoxFill('{0} removed', [_nameOf(m)])),
          action: SnackBarAction(
              label: askodoxWords(te, 'తిరిగి తెచ్చు', 'Undo'),
              onPressed: () => unawaited(_do(() => _repo.editMember(widget.businessId, last4, role: '${m['role']}')))),
        ));
      }
    }
  }

  /// The tools this person has now (the server's `tools`; an older row without them = everything the role allows).
  Set<String> _toolsOf(AskodoxJson m) =>
      <String>{...((m['tools'] as List?)?.map((e) => '$e') ?? askodoxStaffToolsFor('${m['role']}'))};

  String _toolNames(Iterable<String> ids, bool te) =>
      [for (final t in askodoxStaffTools) if (ids.contains(t.$1)) te ? t.$3 : askodoxInWords(t.$2)].join(', ');

  String _canOpenLine(AskodoxJson m, bool te) {
    final names = _toolNames(_toolsOf(m).where((t) => t != 'payalerts'), te);
    if (names.isEmpty) return askodoxWords(te, 'ఏవీ తెరవలేరు', 'Can open nothing yet');
    return te ? 'తెరవచ్చు: $names' : askodoxFill('Can open: {0}', [names]);
  }

  /// Owner 2026-11-20 + tester advice 25: the person's name and what they may open (only what is ticked; payment
  /// sound is one tick). Saved only on a yes: no = keep changing, stop = everything stays as it was.
  Future<void> _edit(AskodoxJson m) async {
    final te = _te;
    final last4 = '${m['phone_last4']}';
    final role = '${m['role']}';
    final oldName = '${m['label'] ?? ''}'.trim();
    // The tools as they really are: payment sound exactly as the server says it is (never the role's guess).
    final oldTools = {..._toolsOf(m).where((t) => t != 'payalerts'), if (_hearsOf(m)) 'payalerts'};
    final allowed = askodoxStaffToolsFor(role);
    var name = oldName;
    final tools = <String>{...oldTools};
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
                Text(askodoxWords(te, 'పేరు & ఏవి తెరవచ్చు', 'Name & what they can open'),
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: askodoxStepInk)),
                Text('${askodoxStaffRoleLabel(role, te)} · ••••$last4', style: TextStyle(color: askodoxStepMuted)),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('askodoxStaffName'),
                  initialValue: name,
                  maxLength: 40,
                  onChanged: (v) => name = v,
                  decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(te, 'పేరు', 'Name')),
                ),
                Text(askodoxWords(te, 'వీళ్లు ఏవి తెరవచ్చు? (మీరు టిక్ చేసినవి మాత్రమే)', 'What can they open? (only what you tick)'),
                    style: const TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final t in askodoxStaffTools)
                    // Owner 2026-12-14: payment sound has its own switch in the person sheet, never a second tick here.
                    if (allowed.contains(t.$1) && t.$1 != 'payalerts')
                      FilterChip(
                        key: Key('askodoxStaffTool-${t.$1}'),
                        label: Text(te ? t.$3 : askodoxInWords(t.$2)),
                        selected: tools.contains(t.$1),
                        onSelected: (on) => setInner(() => on ? tools.add(t.$1) : tools.remove(t.$1)),
                      ),
                ]),
                const SizedBox(height: 6),
                Text(
                    askodoxWords(te, 'పేమెంట్ సౌండ్‌కి వేరే స్విచ్ ఉంది (ఈ వ్యక్తి షీట్ పైన).', 'Payment sound has its own switch (top of this person\'s sheet).'),
                    style: TextStyle(fontSize: 12.5, color: askodoxStepMuted)),
                const SizedBox(height: 12),
                FilledButton(
                  key: const Key('askodoxPosSaveMember'),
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
      final newName = name.trim();
      final added = [for (final t in askodoxStaffTools) if (tools.contains(t.$1) && !oldTools.contains(t.$1)) t.$1];
      final dropped = [for (final t in askodoxStaffTools) if (!tools.contains(t.$1) && oldTools.contains(t.$1)) t.$1];
      if (newName == oldName && added.isEmpty && dropped.isEmpty) return;
      final lines = [
        if (newName != oldName)
          te ? 'పేరు: ${oldName.isEmpty ? '—' : oldName} → ${newName.isEmpty ? '—' : newName}' : askodoxFill('Name: {0} → {1}', [oldName.isEmpty ? '—' : oldName, newName.isEmpty ? '—' : newName]),
        if (added.isNotEmpty) te ? 'కొత్తగా తెరవచ్చు: ${_toolNames(added, te)}' : askodoxFill('Can now open: {0}', [_toolNames(added, te)]),
        if (dropped.isNotEmpty) te ? 'ఇక తెరవలేరు: ${_toolNames(dropped, te)}' : askodoxFill('Can no longer open: {0}', [_toolNames(dropped, te)]),
      ];
      final answer = await _askSave(te ? '${_nameOf(m)} కి ఈ మార్పు సేవ్ చేయాలా?' : askodoxFill('Save this change for {0}?', [_nameOf(m)]), lines.join('\n'));
      if (!mounted) return;
      if (answer == 'edit') continue;
      if (answer != 'yes') return;
      final saved = await _do(() => _repo.editMember(widget.businessId, last4,
          label: newName == oldName ? null : newName,
          tools: added.isEmpty && dropped.isEmpty ? null : [for (final t in askodoxStaffTools) if (tools.contains(t.$1)) t.$1]));
      if (saved && mounted) askodoxPosSnack(context, askodoxWords(te, '✓ సేవ్ అయింది', '✓ Saved'));
      return;
    }
  }

  /// People changes wait for a yes (owner rule: అవును / సరిచెయ్యి / కాదు; owner 2026-12-20: no ఆపు).
  /// 'edit' = keep changing, 'no' = nothing changes (the old Stop key lives on కాదు).
  Future<String?> _askSave(String title, String what) {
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
                  key: const Key('askodoxStaffEditWhat'),
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: askodoxStepInk)),
              const SizedBox(height: 14),
              SizedBox(
                height: 54,
                child: FilledButton(
                  key: const Key('askodoxStaffEditYes'),
                  style: FilledButton.styleFrom(backgroundColor: askodoxStepGreen, foregroundColor: AskodoxLook.inkOn(askodoxStepGreen)),
                  onPressed: () => Navigator.of(sheet).pop('yes'),
                  child: Text(askodoxWords(te, 'అవును, సేవ్ చేయి', 'Yes, save it'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                ),
              ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: OutlinedButton(
                    key: const Key('askodoxStaffEditEdit'),
                    onPressed: () => Navigator.of(sheet).pop('edit'),
                    child: Text(askodoxWords(te, 'సరిచెయ్యి, ఇంకా మారుస్తా', 'Change, keep changing')),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: KeyedSubtree(
                    key: const Key('askodoxStaffEditStop'),
                    child: OutlinedButton(
                      key: const Key('askodoxStaffEditNo'),
                      onPressed: () => Navigator.of(sheet).pop('no'),
                      child: Text(askodoxWords(te, 'కాదు, పాతదే ఉంచు', 'No, keep it as it was')),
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

  /// The person just added (found on the reloaded list by the last 4 digits of the number typed).
  AskodoxJson? _added() {
    final digits = _phone.text.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 4) return null;
    final last4 = digits.substring(digits.length - 4);
    return _members?.where((m) => '${m['phone_last4']}' == last4 && m['active'] == true).firstOrNull;
  }

  Future<void> _save() async {
    final te = _te;
    final digits = _phone.text.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 10) {
      askodoxPosSnack(context, askodoxWords(te, '10 అంకెల నంబర్ రాయండి.', 'Enter a 10-digit number.'));
      setState(() => _step = 1);
      return;
    }
    setState(() => _busy = true);
    final ok = await _do(() => _repo.setMember(widget.businessId, digits.substring(digits.length - 10), _role,
        label: _name.text.trim(), acceptsOrders: true, tools: _newTools()));
    if (mounted) {
      setState(() {
        _busy = false;
        if (ok) _step = 3;
      });
    }
  }

  List<AskodoxStepMore> _more() {
    final te = _te;
    return [
      AskodoxStepMore('askodoxPosStaffStepsSoundPage', askodoxWords(te, 'పేమెంట్ సౌండ్: ఎవరు వింటారు', 'Payment sound: who hears it'), Icons.volume_up_rounded,
          () => context.push('/me/payment-alerts/${widget.businessId}/who')),
      AskodoxStepMore('askodoxPosStaffStepsAlerts', askodoxWords(te, 'ఆర్డర్ అలర్ట్స్: ఏ స్టెప్ ఎవరికి', 'Order alerts: who hears each step'), Icons.notifications_active_rounded,
          () => context.push('/desk/${widget.businessId}/settings')),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final te = _te;
    final title = askodoxWords(te, 'సిబ్బంది', 'Staff');
    if (_step == 1) {
      return AskodoxStepScaffold(
        key: const Key('askodoxPosStaffSteps1'),
        title: title,
        step: 1,
        total: 3,
        question: askodoxWords(te, 'ఎవరిని చేర్చాలి?', 'Who do you want to add?'),
        hint: askodoxWords(te, 'వాళ్లు అదే నంబర్‌తో ASKODOX లో సైన్ ఇన్ చేస్తే ఈ షాప్ కనిపిస్తుంది.', 'They see this shop after signing in to ASKODOX with that number.'),
        onBack: () => setState(() => _step = 0),
        more: _more(),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
          TextField(
              key: const Key('askodoxPosStaffStepsPhone'),
              controller: _phone,
              keyboardType: TextInputType.phone,
              maxLength: 13,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(te, 'ఫోన్ నంబర్ (10 అంకెలు)', 'Phone number (10 digits)'))),
          const SizedBox(height: 8),
          TextField(
              key: const Key('askodoxPosStaffStepsName'),
              controller: _name,
              maxLength: 40,
              decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxWords(te, 'పేరు', 'Name'))),
        ]),
        bottom: AskodoxStepBottom(
          buttonKey: const Key('askodoxPosStaffStepsNext1'),
          label: askodoxWords(te, 'తర్వాత', 'Next'),
          icon: Icons.arrow_forward_rounded,
          onPressed: _phone.text.replaceAll(RegExp(r'\D'), '').length < 10 ? null : () => setState(() => _step = 2),
        ),
      );
    }
    if (_step == 2) {
      return AskodoxStepScaffold(
        key: const Key('askodoxPosStaffSteps2'),
        title: title,
        step: 2,
        total: 3,
        question: askodoxWords(te, 'ఏ పని?', 'Their job'),
        hint: askodoxWords(te, 'పని = ఏ పేజీలు తెరవచ్చు. పేమెంట్ సౌండ్ తర్వాతి స్టెప్‌లో మీరే చెప్తారు.', 'The job decides which pages they can open. You choose the payment sound in the next step.'),
        onBack: () => setState(() => _step = 1),
        more: _more(),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
          for (final r in _roles)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: AskodoxStepChoice(
                key: Key('askodoxPosStaffStepsPick-$r'),
                icon: Icons.badge_outlined,
                color: askodoxStepGreen,
                title: askodoxStaffRoleLabel(r, te),
                sub: '',
                selected: _role == r,
                onTap: () => setState(() => _role = r),
              ),
            ),
        ]),
        bottom: AskodoxStepBottom(
          buttonKey: const Key('askodoxPosStaffStepsNext2'),
          label: askodoxWords(te, 'తర్వాత', 'Next'),
          icon: Icons.arrow_forward_rounded,
          onPressed: () => setState(() => _step = 4),
        ),
      );
    }
    if (_step == 4) {
      // Owner 2026-12-14: payment sound is asked plainly, the same for every job (cashier or attendant alike).
      final hears = _hears ?? askodoxStaffStartTools(_role).contains('payalerts');
      return AskodoxStepScaffold(
        key: const Key('askodoxPosStaffStepsSoundStep'),
        title: title,
        step: 3,
        total: 3,
        question: askodoxWords(te, 'డబ్బు వస్తే వీళ్ల ఫోన్ కూడా చెప్పాలా?', 'Should their phone also say when money comes?'),
        hint: askodoxWords(te, 'తర్వాత ఎప్పుడైనా ఒక్క స్విచ్‌తో మార్చవచ్చు.', 'You can change it any time with one switch.'),
        onBack: () => setState(() => _step = 2),
        more: _more(),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
          AskodoxStepChoice(
            key: const Key('askodoxPosStaffStepsSoundYes'),
            icon: Icons.volume_up_rounded,
            color: askodoxStepGreen,
            title: askodoxWords(te, 'అవును, చెప్పాలి', 'Yes, it should'),
            sub: askodoxWords(te, 'షాపుకి వచ్చే ప్రతి పేమెంట్ వీళ్ల ఫోన్ చెబుతుంది', 'Their phone says every shop payment'),
            selected: hears,
            onTap: () => setState(() => _hears = true),
          ),
          const SizedBox(height: 10),
          AskodoxStepChoice(
            key: const Key('askodoxPosStaffStepsSoundNo'),
            icon: Icons.volume_off_rounded,
            color: askodoxStepMuted,
            title: askodoxWords(te, 'కాదు, వద్దు', 'No'),
            sub: askodoxWords(te, 'వీళ్ల ఫోన్ పేమెంట్లు చెప్పదు', 'Their phone stays quiet about payments'),
            selected: !hears,
            onTap: () => setState(() => _hears = false),
          ),
        ]),
        bottom: AskodoxStepBottom(
          buttonKey: const Key('askodoxPosStaffStepsSave'),
          label: askodoxWords(te, 'చేర్చు ✓', 'Add ✓'),
          icon: Icons.check_rounded,
          busy: _busy,
          onPressed: _busy ? null : _save,
        ),
      );
    }
    if (_step == 3) {
      return AskodoxStepScaffold(
        key: const Key('askodoxPosStaffSteps3'),
        title: title,
        step: 3,
        total: 3,
        more: _more(),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 28, 16, 16), children: [
          const Center(child: AskodoxStepDoneMark()),
          const SizedBox(height: 26),
          AskodoxStepBigNumber(_name.text.trim().isEmpty ? '••${_phone.text.replaceAll(RegExp(r'\D'), '').characters.takeLast(4)}' : _name.text.trim(),
              label: te ? 'చేరారు · ${askodoxStaffRoleLabel(_role, te)}' : askodoxFill('Added · {0}', [askodoxStaffRoleLabel(_role, te)]), size: 32),
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(askodoxWords(te, 'వాళ్లు అదే నంబర్‌తో ASKODOX లో సైన్ ఇన్ చేయాలి.', 'They sign in to ASKODOX with that number.'), textAlign: TextAlign.center),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Text(
                [
                  _newTools().contains('payalerts')
                      ? (askodoxWords(te, '🔊 పేమెంట్ సౌండ్ వింటారు', '🔊 They hear the payment sound'))
                      : (askodoxWords(te, '🔇 పేమెంట్ సౌండ్ వినరు', '🔇 No payment sound')),
                  if (_newTools().any((t) => t != 'payalerts'))
                    te
                        ? 'తెరవచ్చు: ${_toolNames(_newTools().where((t) => t != 'payalerts'), te)}'
                        : askodoxFill('They can open: {0}', [_toolNames(_newTools().where((t) => t != 'payalerts'), te)]),
                ].join('\n'),
                key: const Key('askodoxPosStaffStepsDoneTools'),
                textAlign: TextAlign.center,
                style: TextStyle(color: askodoxStepMuted, fontWeight: FontWeight.w700)),
          ),
          if (_added() case final m?)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: OutlinedButton(
                key: const Key('askodoxPosStaffStepsDoneEdit'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                onPressed: () => unawaited(_edit(m)),
                child: Text(askodoxWords(te, 'ఏవి తెరవచ్చు మార్చు', 'Change what they can open')),
              ),
            ),
        ]),
        bottom: AskodoxStepBottom(
          buttonKey: const Key('askodoxPosStaffStepsDone'),
          label: askodoxWords(te, 'లిస్ట్‌కి', 'Back to the list'),
          icon: Icons.arrow_back_rounded,
          onPressed: () => setState(() {
            _step = 0;
            _hears = null;
            _phone.clear();
            _name.clear();
          }),
        ),
      );
    }
    final rows = _members;
    if (rows == null) {
      return AskodoxStepScaffold(
          key: const Key('askodoxPosStaffSteps'),
          title: title,
          more: _more(),
          body: _error != null ? AskodoxPosError(error: _error!, onRetry: _load) : const AskodoxPageLoading());
    }
    final current = [for (final m in rows) if (m['active'] == true) m]..sort((a, b) => (a['role'] == 'owner' ? 0 : 1).compareTo(b['role'] == 'owner' ? 0 : 1));
    final removed = [for (final m in rows) if (m['active'] != true) m];
    final accepting = current.where((m) => m['role'] == 'owner' || (m['accepts_orders'] == true && m['paused'] != true)).length;
    // Short word on the right (the row has little room); the longer wording sits under the name.
    String status(AskodoxJson m) {
      if (m['role'] == 'owner') return askodoxWords(te, 'ఎప్పుడూ', 'Always');
      if (m['active'] != true) return askodoxWords(te, 'తీసేశారు', 'Removed');
      if (m['paused'] == true) return askodoxWords(te, 'విరామంలో', 'Paused');
      return m['accepts_orders'] == true ? (askodoxWords(te, 'ఆన్', 'On')) : (askodoxWords(te, 'లేదు', 'No'));
    }

    return AskodoxStepScaffold(
      key: const Key('askodoxPosStaffSteps'),
      title: title,
      more: _more(),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 16), children: [
          AskodoxStepBigNumber('$accepting', label: askodoxWords(te, 'మంది ఆర్డర్లు ఒప్పుకుంటారు', 'people accept orders'), size: 44),
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 8),
            child: Text(
                askodoxWords(te, 'కొత్త ఆర్డర్ వస్తే వీళ్ల ఫోన్లలో మోగుతుంది. ఎవరో ఒకరు నొక్కితే చాలు.', 'A new order rings these phones; one tap from any is enough.'),
                key: const Key('askodoxPosStaffStepsAccepting'),
                textAlign: TextAlign.center,
                style: TextStyle(color: askodoxStepMuted)),
          ),
          for (final m in [...current, ...removed])
            AskodoxStepPersonRow(
              key: Key('askodoxPosStaffStepsRow-${m['phone_last4']}'),
              name: _nameOf(m),
              sub: '${askodoxStaffRoleLabel('${m['role']}', te)} · ••${m['phone_last4']}'
                  '${m['active'] == true ? (_hearsOf(m) ? ' · 🔊' : ' · 🔇') : ''}',
              amount: status(m),
              amountColor: m['active'] != true || m['paused'] == true ? askodoxStepMuted : askodoxStepDone,
              onTap: () => _person(m),
            ),
        ]),
      ),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxPosStaffStepsAdd'),
        label: askodoxWords(te, 'వ్యక్తిని చేర్చు', 'Add a person'),
        icon: Icons.person_add_alt_1,
        onPressed: () => setState(() => _step = 1),
      ),
    );
  }
}
