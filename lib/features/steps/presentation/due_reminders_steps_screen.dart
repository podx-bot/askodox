import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../config/theme/askodox_look.dart';
import '../../../core/i18n/app_words.dart';
import '../../history/calm_words.dart';
import '../../pos/data/pos_repository.dart';
import '../../pos/domain/marketplace_view.dart';
import '../../pos/domain/pos_money.dart';
import '../../pos/presentation/pos_common.dart';
import 'marketplace_widgets.dart';
import 'step_kit.dart';
import 'package:podx/shared/widgets/page_loading.dart';

/// Owner 2026-12-11: due-date reminders from a paper `/me/due-reminders`. A photo of a card / policy / bill ->
/// the server reads it -> a card lists only what is kept -> అవును saves / సరిచెయ్యి (fix the name, date, amount) /
/// కాదు (owner 2026-12-20: no ఆపు). The list below has కట్టాను (paid, moves to the next date) and
/// ఇక గుర్తు చేయొద్దు (no more reminders) on each.
class AskodoxDueRemindersScreen extends ConsumerStatefulWidget {
  const AskodoxDueRemindersScreen({super.key});

  @override
  ConsumerState<AskodoxDueRemindersScreen> createState() => _DueRemindersState();
}

class _DueRemindersState extends ConsumerState<AskodoxDueRemindersScreen> {
  List<AskodoxJson>? _list;
  Object? _error;
  bool _busy = false;
  bool get _te => askodoxPosTe(context);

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
          keyPrefix: 'askodoxDueCard', title: askodoxBoth(_te, 'గుర్తు పెట్టనా?', 'Shall I remind you?'), text: '${read['reply'] ?? ''}');
      if (!mounted) return;
      var keep = askodoxDueToSave(read);
      if (answer == 'edit') {
        // సరిచెయ్యి: what was read, in boxes to fix; saved only from the sheet's own button.
        final fixed = await _fix(keep);
        if (fixed == null || !mounted) return;
        keep = fixed;
      } else if (answer != 'yes') {
        return;
      }
      await _repo.dueSave(keep);
      if (mounted) askodoxPosSnack(context, askodoxBoth(_te, 'సేవ్ అయింది', 'Saved'));
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The name, due date and amount the server read, in boxes to change. Null = closed, nothing saved.
  Future<AskodoxJson?> _fix(AskodoxJson read) async {
    final title = TextEditingController(text: '${read['title'] ?? ''}');
    final due = TextEditingController(text: '${read['due_on'] ?? ''}');
    final amount = askodoxPosInt(read['amount_paise']);
    final money = TextEditingController(text: amount > 0 ? askodoxPaise(amount, symbol: false) : '');
    final ok = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.of(sheet).viewInsets.bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
              key: const Key('askodoxDueFixTitle'),
              controller: title,
              decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxBoth(_te, 'పేరు', 'Name'))),
          const SizedBox(height: 8),
          TextField(
            key: const Key('askodoxDueFixDate'),
            controller: due,
            readOnly: true,
            decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxBoth(_te, 'తేదీ', 'Due date')),
            onTap: () async {
              final now = DateTime.now();
              final picked = await showDatePicker(
                  context: sheet,
                  firstDate: now.subtract(const Duration(days: 31)),
                  lastDate: now.add(const Duration(days: 3660)),
                  initialDate: DateTime.tryParse(due.text) ?? now);
              if (picked != null) {
                due.text = '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
              }
            },
          ),
          const SizedBox(height: 8),
          TextField(
              key: const Key('askodoxDueFixAmount'),
              controller: money,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(border: const OutlineInputBorder(), labelText: askodoxBoth(_te, 'మొత్తం ₹', 'Amount'))),
          const SizedBox(height: 10),
          FilledButton(
              key: const Key('askodoxDueFixSave'),
              onPressed: () => Navigator.of(sheet).pop(true),
              child: Text(askodoxBoth(_te, 'ఇలా సేవ్ చేయి', 'Save like this'))),
        ]),
      ),
    );
    if (ok != true) return null;
    final paise = askodoxParsePaise(money.text) ?? 0;
    return {
      ...read,
      if (title.text.trim().isNotEmpty) 'title': title.text.trim(),
      if (due.text.trim().isNotEmpty) 'due_on': due.text.trim(),
      if (paise > 0) 'amount_paise': paise else 'amount_paise': null,
    }..removeWhere((k, v) => v == null);
  }

  /// కట్టాను / ఇక గుర్తు చేయొద్దు, asked once. "Paid?" may also be answered with a photo of the new paper (new date / amount).
  Future<void> _act(AskodoxJson r, String what) async {
    final id = '${r['id']}';
    final name = '${r['title'] ?? r['kind_te'] ?? ''}';
    final sure = await askodoxAskYesNoStop(context,
        keyPrefix: 'askodoxDueAct',
        text: what == 'paid'
            ? '$name: ${askodoxBoth(_te, 'కట్టారా? తర్వాత తేదీకి గుర్తు పెడతాను.', 'Paid? I will move it to the next date.')}'
            : '$name: ${askodoxBoth(_te, 'ఇక గుర్తు చేయొద్దా?', 'No more reminders?')}',
        yesLabel: what == 'paid' ? askodoxWords(_te, 'కట్టాను', 'Paid') : askodoxWords(_te, 'గుర్తు చేయొద్దు', 'Do not remind'),
        editLabel: askodoxWords(_te, 'కొత్త కాగితం ఫోటో', 'Photo of the new paper'),
        noLabel: what == 'paid' ? askodoxWords(_te, 'ఇంకా లేదు', 'Not yet') : askodoxWords(_te, 'గుర్తు చేస్తూ ఉండు', 'Keep reminding'),
        noEdit: what != 'paid');
    if (sure == 'edit' && mounted) {
      await _photo();
      return;
    }
    if (sure != 'yes' || !mounted) return;
    try {
      if (what == 'paid') {
        await _repo.duePaid(id);
      } else {
        await _repo.dueStop(id);
      }
      await _load();
    } on AskodoxPosException catch (e) {
      if (mounted) askodoxPosSnack(context, e.message(_te));
    }
  }

  Widget _row(AskodoxJson r) {
    final amount = askodoxPosInt(r['amount_paise']);
    // Tablets, a visit, a service (kept by talk in the chat): its times, and nothing to pay.
    final told = r['kind'] == 'remember';
    final lang = Localizations.localeOf(context).languageCode;
    final when = '${r[_te ? 'when_te' : lang == 'hi' ? 'when_hi' : 'when_en'] ?? ''}';
    final title = [
      if (!told) '${r['kind_te'] ?? ''}',
      '${r['title'] ?? ''}',
      if ('${r['last4'] ?? ''}'.isNotEmpty) '…${r['last4']}',
    ].where((t) => t.isNotEmpty).join(' · ');
    final stopped = r['status'] == 'stopped';
    return Card(
      key: Key('askodoxDueRow_${r['id']}'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: TextStyle(fontWeight: FontWeight.w800, color: askodoxStepInk)),
          Text(
              told
                  ? when
                  : AskodoxLook.fresh
                  ? [
                      askodoxCalmWords('${r['due_on'] ?? ''}', _te),
                      if (amount > 0) askodoxPaise(amount),
                      if (stopped) askodoxWords(_te, 'గుర్తు చేయడం లేదు', 'not reminding'),
                    ].join(' · ')
                  : 'తేదీ (Due) ${r['due_on'] ?? ''}${amount > 0 ? ' · ${askodoxPaise(amount)}' : ''}${stopped ? ' · గుర్తు చేయడం లేదు (stopped)' : ''}',
              style: TextStyle(color: askodoxStepMuted)),
          if (!stopped)
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              if (!told) TextButton(
                  key: Key('askodoxDuePaid_${r['id']}'), onPressed: () => _act(r, 'paid'), child: Text(askodoxBoth(_te, 'కట్టాను', 'Paid'))),
              TextButton(
                  key: Key('askodoxDueStop_${r['id']}'),
                  style: TextButton.styleFrom(foregroundColor: askodoxStepBad),
                  onPressed: () => _act(r, 'stop'),
                  child: Text(askodoxBoth(_te, 'ఇక గుర్తు చేయొద్దు', 'Stop reminding'))),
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
      title: askodoxBoth(_te, 'గుర్తులు', 'Reminders'),
      step: 1,
      total: 1,
      question: list == null || list.isEmpty
          ? askodoxBoth(_te, 'కార్డ్ / పాలసీ / బిల్ ఫోటో తీయండి', 'Photo of the paper')
          : askodoxBoth(_te, 'ఇవి మీకు గుర్తు చేస్తాను', 'I will remind you of these'),
      hint: askodoxBoth(_te, 'మాత్రలు, డాక్టర్, ఇంకేదైనా అయితే చాట్‌లో చెప్పండి చాలు. ఫోటో నుంచి చివరి 4 అంకెలు, తేదీ, మొత్తం మాత్రమే ఉంచుతాను',
          'For tablets, a doctor visit or anything else just tell me in the chat. From a photo only the last 4 digits, date and amount are kept'),
      more: [
        AskodoxStepMore('askodoxDueGallery', askodoxBoth(_te, 'గ్యాలరీ నుంచి', 'From gallery'), Icons.photo_library_outlined,
            () => unawaited(_photo(camera: false))),
      ],
      body: _error != null && list == null
          ? AskodoxPosError(error: _error!, onRetry: _load)
          : list == null
              ? const AskodoxPageLoading()
              : list.isEmpty
                  ? Center(child: Text(askodoxBoth(_te, 'ఇంకా ఏమీ లేవు', 'Nothing yet'), key: Key('askodoxDueEmpty')))
                  : ListView(padding: const EdgeInsets.all(12), children: [for (final r in list) _row(r)]),
      bottom: AskodoxStepBottom(
        buttonKey: const Key('askodoxDuePhoto'),
        label: askodoxBoth(_te, 'ఫోటో తీయి', 'Take a photo'),
        icon: Icons.photo_camera_outlined,
        busy: _busy,
        onPressed: () => _photo(),
      ),
    );
  }
}
