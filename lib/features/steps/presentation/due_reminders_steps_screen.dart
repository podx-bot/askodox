import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../pos/data/pos_repository.dart';
import '../../pos/domain/marketplace_view.dart';
import '../../pos/domain/pos_money.dart';
import '../../pos/presentation/pos_common.dart';
import 'marketplace_widgets.dart';
import 'step_kit.dart';

/// Owner 2026-12-11: due-date reminders from a paper `/me/due-reminders`. A photo of a card / policy / bill ->
/// the server reads it -> a card lists only what is kept -> అవును saves / కాదు / ఆపు. The list below has
/// కట్టాను (paid, moves to the next date) and ఆపు (no more reminders) on each.
class AskodoxDueRemindersScreen extends ConsumerStatefulWidget {
  const AskodoxDueRemindersScreen({super.key});

  @override
  ConsumerState<AskodoxDueRemindersScreen> createState() => _DueRemindersState();
}

class _DueRemindersState extends ConsumerState<AskodoxDueRemindersScreen> {
  List<AskodoxJson>? _list;
  Object? _error;
  bool _busy = false;

  AskodoxPosRepository get _repo => ref.read(askodoxPosRepositoryProvider);

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final l = await _repo.dueList();
      if (mounted) {
        setState(() {
          _list = l;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _photo({bool camera = true}) async {
    if (_busy) return;
    final images = await askodoxPickPhotos(max: 2, camera: camera);
    if (images.isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      final read = await _repo.dueRead(images);
      if (!mounted) return;
      if ('${read['due_on'] ?? ''}'.isEmpty) {
        askodoxPosSnack(context, '${read['reply'] ?? ''}');
        return;
      }
      final answer = await askodoxAskYesNoStop(context,
          keyPrefix: 'askodoxDueCard', title: 'గుర్తు పెట్టనా? (Remind you?)', text: '${read['reply'] ?? ''}');
      if (answer != 'yes' || !mounted) return;
      await _repo.dueSave(askodoxDueToSave(read));
      if (mounted) askodoxPosSnack(context, 'సేవ్ అయింది (Saved)');
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(true));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _act(AskodoxJson r, String what) async {
    final id = '${r['id']}';
    final sure = await askodoxAskYesNoStop(context,
        keyPrefix: 'askodoxDueAct',
        text: what == 'paid'
            ? '${r['title'] ?? r['kind_te'] ?? ''}: కట్టారా? తర్వాత తేదీకి గుర్తు పెడతాను. (Paid? I move it to the next date.)'
            : '${r['title'] ?? r['kind_te'] ?? ''}: ఇక గుర్తు చేయనా వద్దా? అవును అంటే ఆపుతాను. (Stop reminding?)');
    if (sure != 'yes' || !mounted) return;
    try {
      if (what == 'paid') {
        await _repo.duePaid(id);
      } else {
        await _repo.dueStop(id);
      }
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(true));
    }
  }

  Widget _row(AskodoxJson r) {
    final amount = askodoxPosInt(r['amount_paise']);
    final title = [
      '${r['kind_te'] ?? ''}',
      '${r['title'] ?? ''}',
      if ('${r['last4'] ?? ''}'.isNotEmpty) '…${r['last4']}',
    ].where((t) => t.isNotEmpty).join(' · ');
    final stopped = r['status'] == 'stopped';
    return Card(
      key: Key('askodoxDueRow_${r['id']}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w800, color: askodoxStepInk)),
          Text('తేదీ (Due) ${r['due_on'] ?? ''}${amount > 0 ? ' · ${askodoxPaise(amount)}' : ''}${stopped ? ' · ఆపారు (stopped)' : ''}',
              style: const TextStyle(color: askodoxStepMuted)),
          if (!stopped)
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              TextButton(
                  key: Key('askodoxDuePaid_${r['id']}'), onPressed: () => _act(r, 'paid'), child: const Text('కట్టాను (Paid)')),
              TextButton(
                  key: Key('askodoxDueStop_${r['id']}'),
                  style: TextButton.styleFrom(foregroundColor: askodoxStepBad),
                  onPressed: () => _act(r, 'stop'),
                  child: const Text('ఆపు (Stop)')),
            ]),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    return AskodoxStepScaffold(
      key: const Key('askodoxDueReminders'),
      title: 'గడువు గుర్తులు (Due reminders)',
      step: 1,
      total: 1,
      question: 'కార్డ్ / పాలసీ / బిల్ ఫోటో తీయండి (Photo of the paper)',
      hint: 'చివరి 4 అంకెలు, తేదీ, మొత్తం మాత్రమే ఉంచుతాను (Only last 4, date, amount kept)',
      more: [
        AskodoxStepMore('askodoxDueGallery', 'గ్యాలరీ నుంచి (From gallery)', Icons.photo_library_outlined,
            () => unawaited(_photo(camera: false))),
      ],
      body: _error != null && list == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : list == null
              ? const Center(child: CircularProgressIndicator())
              : list.isEmpty
                  ? const Center(child: Text('ఇంకా ఏమీ లేవు (Nothing yet)', key: Key('askodoxDueEmpty')))
                  : ListView(padding: const EdgeInsets.all(12), children: [for (final r in list) _row(r)]),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxDuePhoto'),
        label: 'ఫోటో తీయి (Take a photo)',
        icon: Icons.photo_camera_outlined,
        busy: _busy,
        onPressed: () => _photo(),
      ),
    );
  }
}
